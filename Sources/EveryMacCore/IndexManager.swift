import Foundation

/// Coordinates disk cache loading, parallel `FastScanner` indexing,
/// real-time `FSEventsWatcher` incremental updates, and thread-safe search queries.
public final class IndexManager: @unchecked Sendable {
    public struct Status: Sendable {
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
    private let cache: IndexCache
    private let scanner = FastScanner()
    private var watcher: FSEventsWatcher?

    private var isIndexing = false
    private var cancelCurrentScan = false
    private var lastScanDuration: Double?
    private var skippedProtectedPaths: [String] = []
    private var loadedFromCache = false
    private var pendingCacheSaveWorkItem: DispatchWorkItem?
    private let workQueue = DispatchQueue(label: "com.everymac.indexmanager", qos: .userInitiated)

    public var onStatusChanged: (@Sendable (Status) -> Void)?
    public var onIndexMutated: (@Sendable () -> Void)?

    public init(configuration: IndexConfiguration = .default(), cache: IndexCache = IndexCache()) {
        self.configuration = configuration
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
        lock.lock()
        configuration = newConfig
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
        lock.unlock()
        watcher?.stop()
        watcher = nil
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
            DispatchQueue.global(qos: .utility).async { [cache] in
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
        lock.unlock()
    }

    private func startWatching() {
        let roots: [String]
        lock.lock()
        roots = configuration.roots
        lock.unlock()

        watcher?.stop()
        let newWatcher = FSEventsWatcher { [weak self] events in
            self?.handleFSEvents(events)
        }
        newWatcher.start(paths: roots)
        self.watcher = newWatcher
    }

    private func handleFSEvents(_ events: [FSEventsWatcher.FileEvent]) {
        let config = currentConfiguration()
        var mutated = false

        lock.lock()
        for event in events {
            let path = event.path.count > 1 && event.path.hasSuffix("/")
                ? String(event.path.dropLast())
                : event.path

            if FastScanner.shouldSkipPath(path, configuration: config) {
                continue
            }

            if let updated = FastScanner.statEntry(atPath: path) {
                let isNewDirectory = updated.isDirectory && pathToIndex[path] == nil
                if let existingIndex = pathToIndex[path] {
                    entries[existingIndex] = updated
                } else {
                    pathToIndex[path] = entries.count
                    entries.append(updated)
                }
                mutated = true

                // If a newly created/moved directory appeared, also index its immediate subtree.
                if isNewDirectory && !(config.skipBundleContents && FastScanner.isBundlePath(path)) {
                    let subConfig = IndexConfiguration(
                        roots: [path],
                        excludedDirectoryNames: config.excludedDirectoryNames,
                        excludedPathPrefixes: config.excludedPathPrefixes,
                        includeHiddenFiles: config.includeHiddenFiles,
                        skipBundleContents: config.skipBundleContents
                    )
                    lock.unlock()
                    let subResult = scanner.scan(configuration: subConfig)
                    lock.lock()
                    for subEntry in subResult.entries {
                        if let idx = pathToIndex[subEntry.path] {
                            entries[idx] = subEntry
                        } else {
                            pathToIndex[subEntry.path] = entries.count
                            entries.append(subEntry)
                        }
                    }
                }
            } else {
                // Path no longer exists -> remove entry (swap-remove in O(1))
                if let existingIndex = pathToIndex.removeValue(forKey: path) {
                    let removedEntry = entries[existingIndex]
                    let lastIdx = entries.count - 1
                    if existingIndex != lastIdx {
                        let moved = entries[lastIdx]
                        entries[existingIndex] = moved
                        pathToIndex[moved.path] = existingIndex
                    }
                    entries.removeLast()
                    mutated = true

                    // If a directory was removed or moved away, prune stale descendants.
                    if removedEntry.isDirectory {
                        let prefix = path + "/"
                        let childPaths = pathToIndex.keys.filter { $0.hasPrefix(prefix) }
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
                }
            }
        }
        lock.unlock()

        if mutated {
            notifyStatus()
            onIndexMutated?()
            scheduleDebouncedCacheSave()
        }
    }

    private func scheduleDebouncedCacheSave() {
        pendingCacheSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let snapshot = self.entries
            self.lock.unlock()
            try? self.cache.save(entries: snapshot)
        }
        pendingCacheSaveWorkItem = item
        DispatchQueue.global(qos: .background).asyncAfter(deadline: .now() + 8.0, execute: item)
    }

    private func notifyStatus() {
        onStatusChanged?(currentStatus())
    }
}
