import AppKit
import Combine
import EveryMacCore
import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var query: String = "" {
        didSet { scheduleSearch() }
    }
    @Published var selectedCategory: FileCategory = .all {
        didSet { scheduleSearch(immediate: true) }
    }
    @Published var matchPath: Bool = false {
        didSet { scheduleSearch(immediate: true) }
    }
    @Published var sortField: SortField = .relevance {
        didSet { scheduleSearch(immediate: true) }
    }
    @Published var sortAscending: Bool = false {
        didSet { scheduleSearch(immediate: true) }
    }

    @Published private(set) var results: [FileEntry] = []
    @Published private(set) var totalMatches: Int = 0
    @Published private(set) var searchElapsedMs: Double = 0
    @Published private(set) var isIndexing: Bool = false
    @Published private(set) var totalIndexed: Int = 0
    @Published private(set) var lastScanDuration: Double?
    @Published private(set) var skippedProtectedCount: Int = 0

    @Published var selectedEntries: [FileEntry] = []
    @Published var toastMessage: String?
    @Published var showSettings: Bool = false

    let indexManager: IndexManager
    let preferences: AppPreferences

    var onRequestQuickLook: (() -> Void)?
    var onRequestRefreshQuickLook: (() -> Void)?
    var onMoveSelection: ((Int) -> Void)?
    var onFocusTable: (() -> Void)?
    var onFocusSearchField: (() -> Void)?
    var onHideWindow: (() -> Void)?

    private let searchQueue = DispatchQueue(label: "com.everymac.search", qos: .userInteractive)
    private let searchGate = SearchGate()
    private var pendingSearchItem: DispatchWorkItem?
    private var toastDismissItem: DispatchWorkItem?
    private var pendingIndexRefreshItem: DispatchWorkItem?
    private var isWindowVisible: Bool = true
    private var hasPendingIndexRefresh: Bool = false
    private var pendingStatus: IndexManager.Status?

    init(indexManager: IndexManager, preferences: AppPreferences = .shared) {
        self.indexManager = indexManager
        self.preferences = preferences

        indexManager.onStatusChanged = { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.isWindowVisible && !status.isIndexing {
                    // Defer UI updates while the window is hidden/occluded so SwiftUI
                    // performs zero background layout or CoreAnimation commits.
                    self.pendingStatus = status
                    return
                }
                self.applyStatus(status)
            }
        }

        indexManager.onIndexMutated = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.scheduleIndexRefreshSearch()
            }
        }
    }

    private func applyStatus(_ status: IndexManager.Status) {
        if self.isIndexing != status.isIndexing {
            self.isIndexing = status.isIndexing
        }
        if self.totalIndexed != status.totalIndexed {
            self.totalIndexed = status.totalIndexed
        }
        if self.lastScanDuration != status.lastScanDuration {
            self.lastScanDuration = status.lastScanDuration
        }
        let skippedCount = status.skippedProtectedPaths.count
        if self.skippedProtectedCount != skippedCount {
            self.skippedProtectedCount = skippedCount
        }
    }

    func start() {
        indexManager.start()
        scheduleSearch(immediate: true)
    }

    func rebuildIndex() {
        indexManager.rebuildIndex()
        showToast("正在重新扫描索引…")
    }

    func applyConfiguration(_ config: IndexConfiguration) {
        preferences.indexConfiguration = config
        indexManager.updateConfiguration(config, rebuild: true)
        showToast("索引配置已更新，正在重新扫描…")
    }

    func toggleSort(field: SortField) {
        if sortField == field {
            sortAscending.toggle()
        } else {
            sortField = field
            sortAscending = (field == .name || field == .path)
        }
    }

    func updateSelection(_ entries: [FileEntry]) {
        selectedEntries = entries
        onRequestRefreshQuickLook?()
    }

    // MARK: - File Actions

    func openEntries(_ entries: [FileEntry]? = nil) {
        let targets = entries ?? selectedEntries
        guard !targets.isEmpty else { return }
        for entry in targets {
            NSWorkspace.shared.open(entry.url)
        }
    }

    func revealInFinder(_ entries: [FileEntry]? = nil) {
        let targets = entries ?? selectedEntries
        guard !targets.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(targets.map(\.url))
    }

    func copyFilesToPasteboard(_ entries: [FileEntry]? = nil) {
        let targets = entries ?? selectedEntries
        guard !targets.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        let nsURLs = targets.map { URL(fileURLWithPath: $0.path) as NSURL }
        pb.writeObjects(nsURLs)
        let msg = targets.count == 1
            ? "已复制文件，可直接粘贴到微信/访达"
            : "已复制 \(targets.count) 个文件，可直接粘贴发送"
        showToast(msg)
    }

    func copyPaths(_ entries: [FileEntry]? = nil) {
        let targets = entries ?? selectedEntries
        guard !targets.isEmpty else { return }
        let text = targets.map(\.path).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("已复制路径")
    }

    func copyNames(_ entries: [FileEntry]? = nil) {
        let targets = entries ?? selectedEntries
        guard !targets.isEmpty else { return }
        let text = targets.map(\.name).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("已复制文件名")
    }

    func moveToTrash(_ entries: [FileEntry]? = nil) {
        let targets = entries ?? selectedEntries
        guard !targets.isEmpty else { return }
        let urls = targets.map(\.url)
        NSWorkspace.shared.recycle(urls) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    self.showToast("删除失败：\(error.localizedDescription)")
                } else {
                    self.showToast("已移到废纸篓")
                    self.scheduleSearch(immediate: true)
                }
            }
        }
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func showToast(_ message: String) {
        toastDismissItem?.cancel()
        toastMessage = message
        let item = DispatchWorkItem { [weak self] in
            self?.toastMessage = nil
        }
        toastDismissItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: item)
    }

    func setWindowVisible(_ visible: Bool) {
        guard isWindowVisible != visible else { return }
        isWindowVisible = visible
        if visible {
            if let deferred = pendingStatus {
                pendingStatus = nil
                applyStatus(deferred)
            }
            if hasPendingIndexRefresh {
                hasPendingIndexRefresh = false
                scheduleSearch(immediate: true)
            }
        } else {
            pendingIndexRefreshItem?.cancel()
            pendingIndexRefreshItem = nil
        }
    }

    // MARK: - Search Scheduling

    /// Coalesces bursts of FSEvents-driven index mutations into at most one
    /// refresh search per interval while the window is visible. When the window
    /// is hidden, refreshes are deferred until it re-opens so idle CPU stays near 0%.
    private func scheduleIndexRefreshSearch() {
        guard isWindowVisible else {
            hasPendingIndexRefresh = true
            return
        }
        guard pendingIndexRefreshItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingIndexRefreshItem = nil
            guard self.isWindowVisible else {
                self.hasPendingIndexRefresh = true
                return
            }
            self.scheduleSearch(immediate: true)
        }
        pendingIndexRefreshItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    private func scheduleSearch(immediate: Bool = false) {
        pendingSearchItem?.cancel()
        let generation = searchGate.issueToken()

        let request = SearchRequest(
            query: query,
            category: selectedCategory,
            matchPath: matchPath,
            sortField: sortField,
            ascending: sortAscending,
            maxResults: 3000
        )

        let execute = { [weak self] in
            guard let self else { return }
            self.searchQueue.async { [weak self] in
                // A newer query has already been scheduled: drop this stale job
                // immediately instead of building an unbounded queue backlog.
                guard let self, self.searchGate.isCurrent(generation) else { return }
                let response = self.indexManager.search(request)
                Task { @MainActor [weak self] in
                    guard let self, self.searchGate.isCurrent(generation) else { return }
                    self.results = response.items
                    self.totalMatches = response.totalMatches
                    self.searchElapsedMs = response.elapsedMs
                    if let first = response.items.first, self.selectedEntries.isEmpty {
                        self.selectedEntries = [first]
                    } else if response.items.isEmpty {
                        self.selectedEntries = []
                    }
                }
            }
        }

        if immediate {
            execute()
        } else {
            let item = DispatchWorkItem(block: execute)
            pendingSearchItem = item
            // Tiny 15ms coalesce so rapid typing feels instant while skipping wasted intermediate scans.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015, execute: item)
        }
    }
}

/// Thread-safe token gate for coalescing search jobs.
///
/// FSEvents keeps mutating the index while hundreds of thousands of files live
/// in the workspace, so a 0.2s debounce can enqueue search jobs faster than the
/// serial queue drains them. Every queued job checks this gate before doing any
/// work, so only the newest request actually scans the index.
private final class SearchGate: @unchecked Sendable {
    private let lock = NSLock()
    private var latestToken: UInt64 = 0

    func issueToken() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        latestToken &+= 1
        return latestToken
    }

    func isCurrent(_ token: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return latestToken == token
    }
}
