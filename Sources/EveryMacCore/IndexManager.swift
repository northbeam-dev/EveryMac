import Foundation

/// Coordinates disk cache loading, parallel `FastScanner` indexing,
/// real-time `FSEventsWatcher` incremental updates, and thread-safe search queries.
public final class IndexManager: @unchecked Sendable {
    public struct Status: Sendable, Equatable {
        public let isIndexing: Bool
        public let totalIndexed: Int
        public let lastScanDuration: Double?
        public let skippedProtectedPaths: [String]
        public let loadedFromCache: Bool
    }

    private let lock = NSLock()
    private var entries: [FileEntry] = []
    private var pathToIndex: [String: Int] = [:]
    private var configuration: IndexConfiguration
    private var cachedPathFilter: FastScanner.PathFilter
    private let cache: IndexCache
    private let scanner = FastScanner()
    private var watcher: FSEventsWatcher?

    private var isIndexing = false
    private var cancelCurrentScan = false
    private var lastScanDuration: Double?
    private var skippedProtectedPaths: [String] = []
    private var loadedFromCache = false
    private var cacheDirty = false
    private var pendingCacheSaveWorkItem: DispatchWorkItem?
    private var lastIncrementalStatusNotifyTime: CFAbsoluteTime = 0

    // Coalescing buffer for high-frequency FSEvents bursts
    private let fsEventProcessQueue = DispatchQueue(label: "com.everymac.fsevents.process", qos: .background)
    private let subScanQueue = DispatchQueue(label: "com.everymac.fsevents.subscan", qos: .background)
    private var pendingEventPaths: Set<String> = []
    private var fsEventFlushScheduled = false
    private static let maxPathsPerFSEventFlush = 1500
    private static let fsEventCoalesceSeconds: TimeInterval = 0.6
    private static let incrementalCacheSaveInterval: TimeInterval = 300.0

    private let workQueue = DispatchQueue(label: "com.everymac.indexmanager", qos: .userInitiated)

    public var onStatusChanged: (@Sendable (Status) -> Void)?
    public var onIndexMutated: (@Sendable () -> Void)?

    public init(configuration: IndexConfiguration = .default(), cache: IndexCache = IndexCache()) {
        self.configuration = configuration
        self.cachedPathFilter = FastScanner.PathFilter(configuration: configuration)
        self.cache = cache
    }

    public func currentConfiguration() -> IndexConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return configuration
    }

    public func currentStatus() -> Status {
        lock.lock()
        defer { lock.unlock() }
        return Status(
            isIndexing: isIndexing,
            totalIndexed: entries.count,
            lastScanDuration: lastScanDuration,
            skippedProtectedPaths: skippedProtectedPaths,
            loadedFromCache: loadedFromCache
        )
    }

    /// Loads cached index immediately (if present), starts FSEvents, and triggers a fresh background scan.
    public func start() {
        workQueue.async { [weak self] in
            guard let self = self else { return }

            if let cached = self.cache.load(), !cached.isEmpty {
                self.replaceEntries(cached, duration: nil, skipped: [], fromCache: true)
                self.notifyStatus()
                self.onIndexMutated?()
            }

            self.startWatching()
            self.rebuildIndex()
        }
    }

    public func updateConfiguration(_ newConfig: IndexConfiguration, rebuild: Bool = true) {
        let newFilter = FastScanner.PathFilter(configuration: newConfig)
        lock.lock()
        configuration = newConfig
        cachedPathFilter = newFilter
        lock.unlock()

        startWatching()
        if rebuild {
            rebuildIndex()
        }
    }

    public func rebuildIndex() {
        workQueue.async { [weak self] in
            guard let self = self else { return }
            self.performFullScan()
        }
    }

    public func search(_ request: SearchRequest) -> SearchResponse {
        let snapshot: [FileEntry]
        lock.lock()
        snapshot = entries
        lock.unlock()
        return QueryEngine.search(entries: snapshot, request: request)
    }

    public func stop() {
        lock.lock()
        cancelCurrentScan = true
        let pendingSave = pendingCacheSaveWorkItem
        pendingCacheSaveWorkItem = nil
        let shouldFlush = cacheDirty && !entries.isEmpty
        let snapshot = shouldFlush ? entries : []
        cacheDirty = false
        lock.unlock()

        pendingSave?.cancel()
        watcher?.stop()
        watcher = nil

        if shouldFlush {
            try? cache.save(entries: snapshot)
        }
    }

    // MARK: - Private

    private func performFullScan() {
        lock.lock()
        if isIndexing {
            lock.unlock()
            return
        }
        isIndexing = true
        cancelCurrentScan = false
        let config = configuration
        lock.unlock()
        notifyStatus()

        let result = scanner.scan(
            configuration: config,
            isCancelled: { [weak self] in
                guard let self = self else { return true }
                self.lock.lock()
                let cancelled = self.cancelCurrentScan
                self.lock.unlock()
                return cancelled
            },
            onProgress: { [weak self] count in
                guard let self = self else { return }
                self.lock.lock()
                let currentTotal = max(self.entries.count, count)
                let status = Status(
                    isIndexing: true,
                    totalIndexed: currentTotal,
                    lastScanDuration: self.lastScanDuration,
                    skippedProtectedPaths: self.skippedProtectedPaths,
                    loadedFromCache: self.loadedFromCache
                )
                self.lock.unlock()
                self.onStatusChanged?(status)
            }
        )

        lock.lock()
        let wasCancelled = cancelCurrentScan
        isIndexing = false
        lock.unlock()

        if !wasCancelled {
            replaceEntries(
                result.entries,
                duration: result.durationSeconds,
                skipped: result.skippedProtectedPaths,
                fromCache: false
            )
            notifyStatus()
            onIndexMutated?()

            let snapshot = result.entries
            DispatchQueue.global(qos: .background).async { [cache] in
                try? cache.save(entries: snapshot)
            }
        } else {
            notifyStatus()
        }
    }

    private func replaceEntries(_ newEntries: [FileEntry], duration: Double?, skipped: [String], fromCache: Bool) {
        var map: [String: Int] = [:]
        map.reserveCapacity(newEntries.count)
        for (idx, item) in newEntries.enumerated() {
            map[item.path] = idx
        }

        lock.lock()
        self.entries = newEntries
        self.pathToIndex = map
        if let duration { self.lastScanDuration = duration }
        self.skippedProtectedPaths = skipped
        self.loadedFromCache = fromCache
        self.cacheDirty = false
        lock.unlock()
    }

    private func startWatching() {
        let roots: [String]
        lock.lock()
        roots = configuration.roots
        lock.unlock()

        watcher?.stop()
        let newWatcher = FSEventsWatcher { [weak self] events in
            self?.enqueueFSEvents(events)
        }
        newWatcher.start(paths: roots)
        self.watcher = newWatcher
    }

    /// Filters noisy paths using the cached allocation-free `PathFilter`, then merges
    /// surviving paths into a coalesced set so rapid bursts only trigger one background flush.
    private func enqueueFSEvents(_ events: [FSEventsWatcher.FileEvent]) {
        lock.lock()
        let filter = cachedPathFilter
        let currentlyIndexing = isIndexing
        lock.unlock()

        // While a full scan is in flight, incremental updates will be superseded anyway.
        if currentlyIndexing { return }

        var filtered: [String] = []
        filtered.reserveCapacity(min(events.count, 256))
        for event in events {
            let raw = event.path
            let path = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
            if filter.shouldSkip(path) { continue }
            filtered.append(path)
        }
        guard !filtered.isEmpty else { return }

        fsEventProcessQueue.async { [weak self] in
            guard let self else { return }
            for p in filtered {
                self.pendingEventPaths.insert(p)
            }
            guard !self.fsEventFlushScheduled else { return }
            self.fsEventFlushScheduled = true
            self.fsEventProcessQueue.asyncAfter(deadline: .now() + Self.fsEventCoalesceSeconds) { [weak self] in
                self?.flushPendingFSEvents()
            }
        }
    }

    private func flushPendingFSEvents() {
        fsEventFlushScheduled = false
        guard !pendingEventPaths.isEmpty else { return }

        let batch: [String]
        if pendingEventPaths.count <= Self.maxPathsPerFSEventFlush {
            batch = Array(pendingEventPaths)
            pendingEventPaths.removeAll(keepingCapacity: true)
        } else {
            batch = Array(pendingEventPaths.prefix(Self.maxPathsPerFSEventFlush))
            for p in batch {
                pendingEventPaths.remove(p)
            }
            // Schedule follow-up flush for remaining paths without pegging CPU
            fsEventFlushScheduled = true
            fsEventProcessQueue.asyncAfter(deadline: .now() + Self.fsEventCoalesceSeconds) { [weak self] in
                self?.flushPendingFSEvents()
            }
        }

        // Perform all lstat() syscalls OUTSIDE the index lock so searches never stall.
        var statResults: [(String, FileEntry?)] = []
        statResults.reserveCapacity(batch.count)
        for path in batch {
            statResults.append((path, FastScanner.statEntry(atPath: path)))
        }

        let config = currentConfiguration()
        var mutated = false
        var countChanged = false
        var newDirectoriesToScan: [String] = []
        var removedDirectoryPrefixes: [String] = []

        lock.lock()
        let beforeCount = entries.count
        let currentlyIndexing = isIndexing

        for (path, updatedOpt) in statResults {
            if let updated = updatedOpt {
                let isNewDirectory = updated.isDirectory && pathToIndex[path] == nil
                if let existingIndex = pathToIndex[path] {
                    if entries[existingIndex] != updated {
                        entries[existingIndex] = updated
                        mutated = true
                    }
                } else {
                    pathToIndex[path] = entries.count
                    entries.append(updated)
                    mutated = true
                }

                if isNewDirectory && !currentlyIndexing && !(config.skipBundleContents && FastScanner.isBundlePath(path)) {
                    newDirectoriesToScan.append(path)
                }
            } else if let existingIndex = pathToIndex.removeValue(forKey: path) {
                let removedEntry = entries[existingIndex]
                let lastIdx = entries.count - 1
                if existingIndex != lastIdx {
                    let moved = entries[lastIdx]
                    entries[existingIndex] = moved
                    pathToIndex[moved.path] = existingIndex
                }
                entries.removeLast()
                mutated = true

                if removedEntry.isDirectory {
                    removedDirectoryPrefixes.append(path + "/")
                }
            }
        }

        // Prune descendants of removed directories in a single pass over pathToIndex (instead of one pass per dir).
        if !removedDirectoryPrefixes.isEmpty {
            var childPaths: [String] = []
            for key in pathToIndex.keys {
                for prefix in removedDirectoryPrefixes where key.hasPrefix(prefix) {
                    childPaths.append(key)
                    break
                }
            }
            for childPath in childPaths {
                if let childIdx = pathToIndex.removeValue(forKey: childPath) {
                    let curLast = entries.count - 1
                    if childIdx != curLast {
                        let moved = entries[curLast]
                        entries[childIdx] = moved
                        pathToIndex[moved.path] = childIdx
                    }
                    entries.removeLast()
                }
            }
        }

        countChanged = (entries.count != beforeCount)
        lock.unlock()

        // Scan newly created directories asynchronously on background QoS (capped to avoid storms).
        if !newDirectoriesToScan.isEmpty {
            let rootsToScan = Array(newDirectoriesToScan.prefix(8))
            subScanQueue.async { [weak self] in
                guard let self else { return }
                let subConfig = IndexConfiguration(
                    roots: rootsToScan,
                    excludedDirectoryNames: config.excludedDirectoryNames,
                    excludedPathPrefixes: config.excludedPathPrefixes,
                    includeHiddenFiles: config.includeHiddenFiles,
                    skipBundleContents: config.skipBundleContents
                )
                let subResult = self.scanner.scan(configuration: subConfig)
                guard !subResult.entries.isEmpty else { return }

                self.lock.lock()
                let prevCount = self.entries.count
                for subEntry in subResult.entries {
                    if let idx = self.pathToIndex[subEntry.path] {
                        self.entries[idx] = subEntry
                    } else {
                        self.pathToIndex[subEntry.path] = self.entries.count
                        self.entries.append(subEntry)
                    }
                }
                let added = self.entries.count != prevCount
                self.lock.unlock()

                if added {
                    self.notifyStatusThrottled()
                }
                self.onIndexMutated?()
                self.scheduleThrottledCacheSave()
            }
        }

        if mutated {
            if countChanged {
                notifyStatusThrottled()
            }
            onIndexMutated?()
            scheduleThrottledCacheSave()
        }
    }

    private func notifyStatusThrottled() {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let elapsed = now - lastIncrementalStatusNotifyTime
        if elapsed < 2.0 {
            lock.unlock()
            return
        }
        lastIncrementalStatusNotifyTime = now
        lock.unlock()
        notifyStatus()
    }

    private func scheduleThrottledCacheSave() {
        lock.lock()
        cacheDirty = true
        guard pendingCacheSaveWorkItem == nil else {
            lock.unlock()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            self.pendingCacheSaveWorkItem = nil
            let shouldSave = self.cacheDirty && !self.isIndexing
            self.cacheDirty = false
            let snapshot = shouldSave ? self.entries : []
            self.lock.unlock()
            if shouldSave {
                try? self.cache.save(entries: snapshot)
            }
        }
        pendingCacheSaveWorkItem = item
        lock.unlock()
        // Persist incremental changes at most once every 5 minutes (also flushed cleanly on quit).
        DispatchQueue.global(qos: .background).asyncAfter(
            deadline: .now() + Self.incrementalCacheSaveInterval,
            execute: item
        )
    }

    private func notifyStatus() {
        onStatusChanged?(currentStatus())
    }
}
