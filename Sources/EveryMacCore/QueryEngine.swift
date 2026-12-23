import Foundation

public enum SortField: String, CaseIterable, Codable, Sendable {
    case relevance
    case name
    case path
    case size
    case modifiedDate
}

public struct SearchRequest: Sendable, Equatable {
    public var query: String
    public var category: FileCategory
    public var matchPath: Bool
    public var sortField: SortField
    public var ascending: Bool
    public var maxResults: Int

    public init(
        query: String = "",
        category: FileCategory = .all,
        matchPath: Bool = false,
        sortField: SortField = .relevance,
        ascending: Bool = false,
        maxResults: Int = 5000
    ) {
        self.query = query
        self.category = category
        self.matchPath = matchPath
        self.sortField = sortField
        self.ascending = ascending
        self.maxResults = maxResults
    }
}

public struct SearchResponse: Sendable {
    public let items: [FileEntry]
    public let totalMatches: Int
    public let elapsedMs: Double

    public init(items: [FileEntry], totalMatches: Int, elapsedMs: Double) {
        self.items = items
        self.totalMatches = totalMatches
        self.elapsedMs = elapsedMs
    }
}

/// Everything-style query parser and high-speed in-memory search engine.
///
/// Supported syntax:
/// - Space-separated AND terms: `invoice 2026`
/// - Negation with `!`: `report !draft`
/// - Extension filter: `ext:pdf;docx` or `*.pdf`
/// - Path match: `path:downloads` or any term containing `/`
/// - Wildcards `*` and `?`: `IMG_2026*.jpg`
/// - Regex `/pattern/`: `/^report_\d+\.pdf$/`
public enum QueryEngine {
    private enum TermMatcher {
        case substring(String, matchPath: Bool)
        case extensions(Set<String>)
        case regex(NSRegularExpression, matchPath: Bool)
        case foldersOnly
        case filesOnly
    }

    private struct ParsedQuery {
        let positive: [TermMatcher]
        let negative: [TermMatcher]
        let primaryKeywords: [String]
    }

    public static func search(entries: [FileEntry], request: SearchRequest) -> SearchResponse {
        let start = CFAbsoluteTimeGetCurrent()
        let trimmed = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = parse(query: trimmed, defaultMatchPath: request.matchPath)

        var matched: [FileEntry] = []
        matched.reserveCapacity(min(request.maxResults, 2048))

        let hasFilters = !parsed.positive.isEmpty || !parsed.negative.isEmpty
        let category = request.category

        for entry in entries {
            if category != .all && entry.category != category {
                continue
            }

            if hasFilters {
                if !matchesAll(entry: entry, matchers: parsed.positive) {
                    continue
                }
                if !parsed.negative.isEmpty && matchesAny(entry: entry, matchers: parsed.negative) {
                    continue
                }
            }

            matched.append(entry)
        }

        let totalMatches = matched.count
        let sorted = sortAndLimit(
            matched: matched,
            request: request,
            primaryKeywords: parsed.primaryKeywords,
            hasQuery: !trimmed.isEmpty
        )

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        return SearchResponse(items: sorted, totalMatches: totalMatches, elapsedMs: elapsedMs)
    }

    private static func parse(query: String, defaultMatchPath: Bool) -> ParsedQuery {
        guard !query.isEmpty else {
            return ParsedQuery(positive: [], negative: [], primaryKeywords: [])
        }

        let rawTokens = tokenize(query)
        var positive: [TermMatcher] = []
        var negative: [TermMatcher] = []
        var keywords: [String] = []

        for raw in rawTokens {
            var token = raw
            var isNegated = false
            if token.hasPrefix("!") && token.count > 1 {
                isNegated = true
                token = String(token.dropFirst())
            }

            let lower = token.lowercased()

            if lower == "folder:" || lower == "dir:" {
                if isNegated { negative.append(.foldersOnly) } else { positive.append(.foldersOnly) }
                continue
            }
            if lower == "file:" {
                if isNegated { negative.append(.filesOnly) } else { positive.append(.filesOnly) }
                continue
            }

            if lower.hasPrefix("ext:") {
                let extPart = String(lower.dropFirst(4))
                let exts = Set(
                    extPart.split(whereSeparator: { $0 == ";" || $0 == "," })
                        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
                        .filter { !$0.isEmpty }
                )
                if !exts.isEmpty {
                    let matcher = TermMatcher.extensions(exts)
                    if isNegated { negative.append(matcher) } else { positive.append(matcher) }
                }
                continue
            }

            if lower.hasPrefix("path:") {
                let pathTerm = String(lower.dropFirst(5))
                if !pathTerm.isEmpty {
                    let matcher = TermMatcher.substring(pathTerm, matchPath: true)
                    if isNegated { negative.append(matcher) } else { positive.append(matcher) }
                }
                continue
            }

            // Simple `*.ext` shorthand -> fast extension lookup.
            if lower.hasPrefix("*."), !lower.dropFirst(2).contains("*"), !lower.dropFirst(2).contains("?"), !lower.contains("/") {
                let ext = String(lower.dropFirst(2))
                if !ext.isEmpty {
                    let matcher = TermMatcher.extensions([ext])
                    if isNegated { negative.append(matcher) } else { positive.append(matcher) }
                    continue
                }
            }

            // Regex literal `/pattern/`
            if token.count >= 3 && token.hasPrefix("/") && token.hasSuffix("/") {
                let pattern = String(token.dropFirst().dropLast())
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                    let matcher = TermMatcher.regex(regex, matchPath: defaultMatchPath)
                    if isNegated { negative.append(matcher) } else { positive.append(matcher) }
                    continue
                }
            }

            let forcePath = defaultMatchPath || lower.contains("/")

            // Wildcard `*` or `?`
            if lower.contains("*") || lower.contains("?") {
                let regexPattern = wildcardToRegex(lower)
                if let regex = try? NSRegularExpression(pattern: regexPattern, options: [.caseInsensitive]) {
                    let matcher = TermMatcher.regex(regex, matchPath: forcePath)
                    if isNegated { negative.append(matcher) } else { positive.append(matcher) }
                    continue
                }
            }

            let matcher = TermMatcher.substring(lower, matchPath: forcePath)
            if isNegated {
                negative.append(matcher)
            } else {
                positive.append(matcher)
                keywords.append(lower)
            }
        }

        return ParsedQuery(positive: positive, negative: negative, primaryKeywords: keywords)
    }

    private static func tokenize(_ query: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false

        for ch in query {
            if ch == "\"" {
                inQuotes.toggle()
                continue
            }
            if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func wildcardToRegex(_ pattern: String) -> String {
        var result = "^"
        for ch in pattern {
            switch ch {
            case "*": result += ".*"
            case "?": result += "."
            default:
                result += NSRegularExpression.escapedPattern(for: String(ch))
            }
        }
        result += "$"
        return result
    }

    private static func matchesAll(entry: FileEntry, matchers: [TermMatcher]) -> Bool {
        for matcher in matchers {
            if !matches(entry: entry, matcher: matcher) {
                return false
            }
        }
        return true
    }

    private static func matchesAny(entry: FileEntry, matchers: [TermMatcher]) -> Bool {
        for matcher in matchers {
            if matches(entry: entry, matcher: matcher) {
                return true
            }
        }
        return false
    }

    private static func matches(entry: FileEntry, matcher: TermMatcher) -> Bool {
        switch matcher {
        case .substring(let needle, let matchPath):
            if matchPath {
                return fastContains(entry.lowerName, needle) || fastContains(entry.path.lowercased(), needle)
            } else {
                return fastContains(entry.lowerName, needle)
            }
        case .extensions(let exts):
            return !entry.isDirectory && exts.contains(entry.extensionLower)
        case .regex(let regex, let matchPath):
            let target = matchPath ? entry.path : entry.name
            let range = NSRange(target.startIndex..., in: target)
            return regex.firstMatch(in: target, options: [], range: range) != nil
        case .foldersOnly:
            return entry.isDirectory
        case .filesOnly:
            return !entry.isDirectory
        }
    }

    private static func sortAndLimit(
        matched: [FileEntry],
        request: SearchRequest,
        primaryKeywords: [String],
        hasQuery: Bool
    ) -> [FileEntry] {
        var result = matched

        switch request.sortField {
        case .relevance:
            if !hasQuery || primaryKeywords.isEmpty {
                // When no search keyword is entered, show most recently modified files first.
                // Use O(N log K) bounded top-K selection when the candidate set is large
                // instead of sorting hundreds of thousands of entries every time.
                return selectTopK(result, limit: request.maxResults) { lhs, rhs in
                    if lhs.modifiedTimestamp != rhs.modifiedTimestamp {
                        return lhs.modifiedTimestamp > rhs.modifiedTimestamp
                    }
                    return lhs.lowerName < rhs.lowerName
                }
            } else {
                let firstKey = primaryKeywords[0]
                // Score only once per entry to avoid recomputation inside sort comparator.
                let scored = result.map { entry -> (Int, FileEntry) in
                    let score = relevanceScore(entry: entry, primary: firstKey, allKeywords: primaryKeywords)
                    return (score, entry)
                }
                let topScored = selectTopK(scored, limit: request.maxResults) { a, b in
                    if a.0 != b.0 { return a.0 > b.0 }
                    if a.1.modifiedTimestamp != b.1.modifiedTimestamp {
                        return a.1.modifiedTimestamp > b.1.modifiedTimestamp
                    }
                    return a.1.lowerName < b.1.lowerName
                }
                return topScored.map { $0.1 }
            }

        case .name:
            result.sort {
                request.ascending
                    ? $0.lowerName.localizedStandardCompare($1.lowerName) == .orderedAscending
                    : $0.lowerName.localizedStandardCompare($1.lowerName) == .orderedDescending
            }

        case .path:
            result.sort {
                request.ascending
                    ? $0.parentPath.localizedStandardCompare($1.parentPath) == .orderedAscending
                    : $0.parentPath.localizedStandardCompare($1.parentPath) == .orderedDescending
            }

        case .size:
            return selectTopK(result, limit: request.maxResults) {
                if $0.size == $1.size { return $0.lowerName < $1.lowerName }
                return request.ascending ? ($0.size < $1.size) : ($0.size > $1.size)
            }

        case .modifiedDate:
            return selectTopK(result, limit: request.maxResults) {
                if $0.modifiedTimestamp == $1.modifiedTimestamp { return $0.lowerName < $1.lowerName }
                return request.ascending
                    ? ($0.modifiedTimestamp < $1.modifiedTimestamp)
                    : ($0.modifiedTimestamp > $1.modifiedTimestamp)
            }
        }

        if result.count > request.maxResults {
            return Array(result.prefix(request.maxResults))
        }
        return result
    }

    /// Returns the best `limit` items according to `areInIncreasingOrder` in O(N log K) time
    /// using a bounded binary heap when `items.count > limit * 2`, falling back to standard sort otherwise.
    static func selectTopK<T>(
        _ items: [T],
        limit: Int,
        by areInIncreasingOrder: (T, T) -> Bool
    ) -> [T] {
        guard limit > 0, !items.isEmpty else { return [] }
        if items.count <= limit * 2 {
            var copy = items
            copy.sort(by: areInIncreasingOrder)
            if copy.count > limit {
                return Array(copy.prefix(limit))
            }
            return copy
        }

        // Max-heap wrt `areInIncreasingOrder`: heap[0] is the WORST element currently kept,
        // i.e. for any child c, `areInIncreasingOrder(c, parent)` is true (child is better than parent,
        // so parent sits at top to be evicted first when a better candidate arrives).
        var heap = Array(items.prefix(limit))

        func siftDown(_ start: Int, count: Int) {
            var root = start
            while true {
                let left = (root << 1) + 1
                if left >= count { break }
                let right = left + 1
                // Pick the WORSE child (the one that should sit closer to the heap root).
                var worst = root
                if areInIncreasingOrder(heap[worst], heap[left]) {
                    worst = left
                }
                if right < count && areInIncreasingOrder(heap[worst], heap[right]) {
                    worst = right
                }
                if worst == root { break }
                heap.swapAt(root, worst)
                root = worst
            }
        }

        // Heapify in O(K)
        var idx = (limit >> 1) - 1
        while idx >= 0 {
            siftDown(idx, count: limit)
            idx -= 1
        }

        // Scan remaining elements in O((N - K) log K)
        for i in limit..<items.count {
            let candidate = items[i]
            if areInIncreasingOrder(candidate, heap[0]) {
                heap[0] = candidate
                siftDown(0, count: limit)
            }
        }

        heap.sort(by: areInIncreasingOrder)
        return heap
    }

    private static func relevanceScore(entry: FileEntry, primary: String, allKeywords: [String]) -> Int {
        var score = 0
        let name = entry.lowerName
        let stem = entry.extensionLower.isEmpty ? name : String(name.dropLast(entry.extensionLower.count + 1))

        if name == primary || stem == primary {
            score += 1000
        } else if name.hasPrefix(primary) {
            score += 650
        } else if fastContains(name, primary) {
            score += 350
        }

        for kw in allKeywords.dropFirst() {
            if fastContains(name, kw) {
                score += 150
            }
        }

        // Prefer shorter, cleaner filenames slightly
        score += max(0, 80 - name.count)

        // Slight boost for Applications and user Documents/Desktop/Downloads
        if entry.category == .application {
            score += 60
        }
        if fastContains(entry.parentPath, "/Desktop")
            || fastContains(entry.parentPath, "/Downloads")
            || fastContains(entry.parentPath, "/Documents") {
            score += 30
        }

        return score
    }

    /// Case-sensitive UTF-8 substring search that bypasses Foundation's localized
    /// `String.contains`, which is 10-15x slower when filtering hundreds of
    /// thousands of entries (roughly 130ms vs 12ms per 500k names).
    @inline(__always)
    static func fastContains(_ haystack: String, _ needle: String) -> Bool {
        if needle.isEmpty { return true }
        var haystack = haystack
        var needle = needle
        return haystack.withUTF8 { haystackBuffer in
            needle.withUTF8 { needleBuffer in
                let haystackCount = haystackBuffer.count
                let needleCount = needleBuffer.count
                guard needleCount <= haystackCount,
                      let haystackBase = haystackBuffer.baseAddress,
                      let needleBase = needleBuffer.baseAddress else {
                    return false
                }
                let firstByte = needleBase[0]
                let lastStart = haystackCount - needleCount
                var start = 0
                while start <= lastStart {
                    if haystackBase[start] == firstByte {
                        var offset = 1
                        while offset < needleCount, haystackBase[start + offset] == needleBase[offset] {
                            offset += 1
                        }
                        if offset == needleCount { return true }
                    }
                    start += 1
                }
                return false
            }
        }
    }
}
