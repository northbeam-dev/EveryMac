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
    private var searchGeneration: UInt64 = 0
    private var pendingSearchItem: DispatchWorkItem?
    private var toastDismissItem: DispatchWorkItem?
    private var pendingIndexRefreshItem: DispatchWorkItem?

    init(indexManager: IndexManager, preferences: AppPreferences = .shared) {
        self.indexManager = indexManager
        self.preferences = preferences

        indexManager.onStatusChanged = { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isIndexing = status.isIndexing
                self.totalIndexed = status.totalIndexed
                self.lastScanDuration = status.lastScanDuration
                self.skippedProtectedCount = status.skippedProtectedPaths.count
            }
        }

        indexManager.onIndexMutated = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.scheduleIndexRefreshSearch()
            }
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

    // MARK: - Search Scheduling

    private func scheduleIndexRefreshSearch() {
        pendingIndexRefreshItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.scheduleSearch(immediate: true)
        }
        pendingIndexRefreshItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
    }

    private func scheduleSearch(immediate: Bool = false) {
        pendingSearchItem?.cancel()
        searchGeneration &+= 1
        let generation = searchGeneration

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
                guard let self else { return }
                let response = self.indexManager.search(request)
                Task { @MainActor [weak self] in
                    guard let self, self.searchGeneration == generation else { return }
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
