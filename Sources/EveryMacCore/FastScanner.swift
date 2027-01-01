import Darwin
import Foundation

/// High-throughput parallel macOS directory scanner powered by POSIX `getattrlistbulk`.
/// Reads filenames, object types, modification timestamps, and file sizes in bulk kernel batches
/// without per-file `stat()` syscalls.
public final class FastScanner: @unchecked Sendable {
    public struct ScanResult: Sendable {
        public let entries: [FileEntry]
        public let skippedProtectedPaths: [String]
        public let durationSeconds: Double
    }

    private static let bundleExtensions: Set<String> = [
        "app", "photoslibrary", "framework", "kext", "bundle", "plugin",
        "xcarchive", "xcodeproj", "xcworkspace", "playground", "pkg", "rtfd", "appex"
    ]

    public static func isBundlePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return bundleExtensions.contains(ext)
    }

    public init() {}

    /// Scans all configured roots in parallel and returns all discovered `FileEntry` records.
    public func scan(
        configuration: IndexConfiguration,
        isCancelled: @escaping @Sendable () -> Bool = { false },
        onProgress: (@Sendable (_ indexedCount: Int) -> Void)? = nil
    ) -> ScanResult {
        let startTime = CFAbsoluteTimeGetCurrent()

        let excludedNames = Set(configuration.excludedDirectoryNames)
        let excludedPrefixes = configuration.excludedPathPrefixes.map { Self.normalizePath($0) }
        let skipBundles = configuration.skipBundleContents
        let includeHidden = configuration.includeHiddenFiles

        let condition = NSCondition()
        var pendingDirs: [String] = []
        var visitedDirs = Set<String>()
        var allEntries: [FileEntry] = []
        allEntries.reserveCapacity(120_000)
        var skippedProtected: [String] = []
        var activeWorkers = 0
        var lastReportedCount = 0

        for rawRoot in configuration.roots {
            let root = Self.normalizePath(rawRoot)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue {
                if visitedDirs.insert(root).inserted {
                    pendingDirs.append(root)
                }
            }
        }

        let workerCount = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount))
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.everymac.scanner", qos: .userInitiated, attributes: .concurrent)

        for _ in 0..<workerCount {
            group.enter()
            queue.async {
                var attrList = attrlist()
                attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
                attrList.commonattr =
                    attrgroup_t(ATTR_CMN_RETURNED_ATTRS) |
                    attrgroup_t(ATTR_CMN_NAME) |
                    attrgroup_t(ATTR_CMN_OBJTYPE) |
                    attrgroup_t(ATTR_CMN_MODTIME)
                attrList.fileattr = attrgroup_t(ATTR_FILE_DATALENGTH)

                let bufferSize = 64 * 1024
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
                defer { buffer.deallocate() }

                var localEntries: [FileEntry] = []
                localEntries.reserveCapacity(4096)
                var localSubdirs: [String] = []
                var localSkipped: [String] = []

                while true {
                    if isCancelled() { break }

                    condition.lock()
                    while pendingDirs.isEmpty && activeWorkers > 0 && !isCancelled() {
                        condition.wait(until: Date(timeIntervalSinceNow: 0.25))
                    }
                    if isCancelled() {
                        condition.broadcast()
                        condition.unlock()
                        break
                    }
                    guard let currentDir = pendingDirs.popLast() else {
                        condition.broadcast()
                        condition.unlock()
                        break
                    }
                    activeWorkers += 1
                    condition.unlock()

                    localSubdirs.removeAll(keepingCapacity: true)
                    let openResult = Self.scanSingleDirectory(
                        dirPath: currentDir,
                        attrList: &attrList,
                        buffer: buffer,
                        bufferSize: bufferSize,
                        excludedNames: excludedNames,
                        excludedPrefixes: excludedPrefixes,
                        includeHidden: includeHidden,
                        skipBundles: skipBundles,
                        entriesOut: &localEntries,
                        subdirsOut: &localSubdirs
                    )

                    if openResult == EACCES || openResult == EPERM {
                        localSkipped.append(currentDir)
                    }

                    condition.lock()
                    activeWorkers -= 1
                    var addedWork = false
                    for sub in localSubdirs {
                        if visitedDirs.insert(sub).inserted {
                            pendingDirs.append(sub)
                            addedWork = true
                        }
                    }
                    if addedWork || (pendingDirs.isEmpty && activeWorkers == 0) {
                        condition.broadcast()
                    }
                    if localEntries.count >= 4096 {
                        allEntries.append(contentsOf: localEntries)
                        localEntries.removeAll(keepingCapacity: true)
                        if allEntries.count - lastReportedCount >= 8000 {
                            lastReportedCount = allEntries.count
                            let countSnapshot = lastReportedCount
                            condition.unlock()
                            onProgress?(countSnapshot)
                            continue
                        }
                    }
                    condition.unlock()
                }

                if !localEntries.isEmpty || !localSkipped.isEmpty {
                    condition.lock()
                    allEntries.append(contentsOf: localEntries)
                    skippedProtected.append(contentsOf: localSkipped)
                    let finalCount = allEntries.count
                    condition.unlock()
                    onProgress?(finalCount)
                }

                group.leave()
            }
        }

        group.wait()

        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        return ScanResult(
            entries: allEntries,
            skippedProtectedPaths: skippedProtected.sorted(),
            durationSeconds: elapsed
        )
    }

    /// Scans a single directory (non-recursively) using `getattrlistbulk`.
    /// Returns 0 on success or POSIX `errno` on failure to open.
    @discardableResult
    private static func scanSingleDirectory(
        dirPath: String,
        attrList: inout attrlist,
        buffer: UnsafeMutableRawPointer,
        bufferSize: Int,
        excludedNames: Set<String>,
        excludedPrefixes: [String],
        includeHidden: Bool,
        skipBundles: Bool,
        entriesOut: inout [FileEntry],
        subdirsOut: inout [String]
    ) -> Int32 {
        let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_NONBLOCK)
        if fd < 0 {
            return errno
        }
        defer { close(fd) }

        let parentPrefix = dirPath == "/" ? "/" : dirPath + "/"

        while true {
            let count = getattrlistbulk(fd, &attrList, buffer, bufferSize, 0)
            if count <= 0 {
                break
            }

            var entryPtr = buffer
            for _ in 0..<Int(count) {
                let entryLength = Int(entryPtr.loadUnaligned(as: UInt32.self))
                guard entryLength >= MemoryLayout<UInt32>.size + MemoryLayout<attribute_set_t>.size else {
                    break
                }

                var cursor = entryPtr.advanced(by: MemoryLayout<UInt32>.size)
                let returned = cursor.loadUnaligned(as: attribute_set_t.self)
                cursor = cursor.advanced(by: MemoryLayout<attribute_set_t>.size)

                var name: String?
                if (returned.commonattr & attrgroup_t(ATTR_CMN_NAME)) != 0 {
                    let nameRef = cursor.loadUnaligned(as: attrreference_t.self)
                    let nameStart = cursor.advanced(by: Int(nameRef.attr_dataoffset))
                    let cStr = nameStart.assumingMemoryBound(to: CChar.self)
                    name = String(cString: cStr)
                    cursor = cursor.advanced(by: MemoryLayout<attrreference_t>.size)
                }

                var objType: UInt32 = 0
                if (returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE)) != 0 {
                    objType = cursor.loadUnaligned(as: UInt32.self)
                    cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                }

                var modSeconds: Int64 = 0
                if (returned.commonattr & attrgroup_t(ATTR_CMN_MODTIME)) != 0 {
                    let ts = cursor.loadUnaligned(as: timespec.self)
                    modSeconds = Int64(ts.tv_sec)
                    cursor = cursor.advanced(by: MemoryLayout<timespec>.size)
                }

                var fileSize: Int64 = 0
                if (returned.fileattr & attrgroup_t(ATTR_FILE_DATALENGTH)) != 0 {
                    fileSize = cursor.loadUnaligned(as: Int64.self)
                }

                entryPtr = entryPtr.advanced(by: entryLength)

                guard let fileName = name, !fileName.isEmpty, fileName != ".", fileName != ".." else {
                    continue
                }

                if !includeHidden && fileName.hasPrefix(".") {
                    continue
                }

                let isDir = (objType == UInt32(VDIR.rawValue))
                let fullPath = parentPrefix + fileName

                if isDir {
                    if excludedNames.contains(fileName) {
                        continue
                    }
                    if isPrefixExcluded(path: fullPath, prefixes: excludedPrefixes) {
                        continue
                    }
                }

                let entry = FileEntry(
                    path: fullPath,
                    name: fileName,
                    parentPath: dirPath,
                    isDirectory: isDir,
                    size: isDir ? 0 : fileSize,
                    modifiedTimestamp: modSeconds
                )
                entriesOut.append(entry)

                if isDir {
                    if skipBundles && bundleExtensions.contains(entry.extensionLower) {
                        continue
                    }
                    subdirsOut.append(fullPath)
                }
            }
        }

        return 0
    }

    /// Reads metadata for a single path (used by FSEvents incremental updates).
    /// Pure Swift UTF-8 path splitting avoids `NSString` bridging overhead on hot FSEvents paths.
    public static func statEntry(atPath path: String) -> FileEntry? {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            return nil
        }

        let isDir = (st.st_mode & S_IFMT) == S_IFDIR
        let normalized = normalizePath(path)
        guard !normalized.isEmpty, normalized != "/" else { return nil }

        let name: String
        let parent: String
        if let slashIdx = normalized.lastIndex(of: "/") {
            let afterSlash = normalized.index(after: slashIdx)
            name = String(normalized[afterSlash...])
            parent = slashIdx == normalized.startIndex ? "/" : String(normalized[..<slashIdx])
        } else {
            name = normalized
            parent = ""
        }
        guard !name.isEmpty else { return nil }

        return FileEntry(
            path: normalized,
            name: name,
            parentPath: parent,
            isDirectory: isDir,
            size: isDir ? 0 : Int64(st.st_size),
            modifiedTimestamp: Int64(st.st_mtimespec.tv_sec)
        )
    }

    /// Precomputed, allocation-free UTF-8 path filter for high-volume FSEvents batches.
    public struct PathFilter: Sendable {
        private let excludedNamesUTF8: [[UInt8]]
        private let excludedNameFirstBytes: Set<UInt8>
        private let excludedNameLengths: Set<Int>
        private let excludedPrefixesUTF8: [[UInt8]]
        private let bundleExtensionsUTF8: [[UInt8]]
        private let bundleExtLengths: Set<Int>
        private let includeHiddenFiles: Bool
        private let skipBundleContents: Bool

        public init(configuration: IndexConfiguration) {
            let uniqueNames = Array(Set(configuration.excludedDirectoryNames)).filter { !$0.isEmpty }
            let nameBytes = uniqueNames.map { Array($0.utf8) }
            self.excludedNamesUTF8 = nameBytes
            self.excludedNameFirstBytes = Set(nameBytes.compactMap(\.first))
            self.excludedNameLengths = Set(nameBytes.map(\.count))
            self.excludedPrefixesUTF8 = configuration.excludedPathPrefixes.compactMap { raw in
                let norm = FastScanner.normalizePath(raw)
                return norm.isEmpty ? nil : Array(norm.utf8)
            }
            let extBytes = FastScanner.bundleExtensions.map { Array($0.utf8) }
            self.bundleExtensionsUTF8 = extBytes
            self.bundleExtLengths = Set(extBytes.map(\.count))
            self.includeHiddenFiles = configuration.includeHiddenFiles
            self.skipBundleContents = configuration.skipBundleContents
        }

        public func shouldSkip(_ path: String) -> Bool {
            var mutablePath = path
            return mutablePath.withUTF8 { buf -> Bool in
                var count = buf.count
                guard count > 0 else { return true }
                while count > 1 && buf[count - 1] == 0x2F { // trim trailing '/'
                    count -= 1
                }

                // 1. Fast prefix match on raw UTF-8 bytes (rejects high-churn Library/cache subtrees in O(1))
                for prefix in excludedPrefixesUTF8 {
                    let pLen = prefix.count
                    if count >= pLen && (count == pLen || buf[pLen] == 0x2F) {
                        var match = true
                        for i in 0..<pLen where buf[i] != prefix[i] {
                            match = false
                            break
                        }
                        if match { return true }
                    }
                }

                // 2. Single-pass zero-allocation UTF-8 scan over path components
                var idx = 0
                while idx < count {
                    while idx < count && buf[idx] == 0x2F { idx += 1 }
                    if idx >= count { break }
                    let compStart = idx
                    var lastDot = -1
                    while idx < count && buf[idx] != 0x2F {
                        if buf[idx] == 0x2E { lastDot = idx }
                        idx += 1
                    }
                    let compLen = idx - compStart
                    let isLastComponent = (idx >= count)

                    // Hidden file/folder check
                    if !includeHiddenFiles && buf[compStart] == 0x2E {
                        return true
                    }

                    // Excluded directory name check (only compare bytes when first byte + length match)
                    if excludedNameFirstBytes.contains(buf[compStart]) && excludedNameLengths.contains(compLen) {
                        for name in excludedNamesUTF8 where name.count == compLen && name[0] == buf[compStart] {
                            var match = true
                            for j in 1..<compLen where buf[compStart + j] != name[j] {
                                match = false
                                break
                            }
                            if match { return true }
                        }
                    }

                    // Skip files strictly inside a bundle, while keeping the bundle itself
                    if skipBundleContents && !isLastComponent && lastDot > compStart && lastDot + 1 < idx {
                        let extStart = lastDot + 1
                        let extLen = idx - extStart
                        if bundleExtLengths.contains(extLen) {
                            for ext in bundleExtensionsUTF8 where ext.count == extLen {
                                var match = true
                                for j in 0..<extLen {
                                    var b = buf[extStart + j]
                                    if b >= 0x41 && b <= 0x5A { b &+= 32 } // ASCII lowercase
                                    if b != ext[j] {
                                        match = false
                                        break
                                    }
                                }
                                if match { return true }
                            }
                        }
                    }
                }

                return false
            }
        }
    }

    public static func shouldSkipPath(_ path: String, configuration: IndexConfiguration) -> Bool {
        PathFilter(configuration: configuration).shouldSkip(path)
    }

    private static func isPrefixExcluded(path: String, prefixes: [String]) -> Bool {
        for prefix in prefixes {
            if path == prefix || path.hasPrefix(prefix + "/") {
                return true
            }
        }
        return false
    }

    private static func normalizePath(_ path: String) -> String {
        if path.count > 1 && path.hasSuffix("/") {
            return String(path.dropLast())
        }
        return path
    }
}
