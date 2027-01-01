import AppKit
import EveryMacCore
import QuickLookUI
import SwiftUI

/// Floating Everything-style search window.
/// - Does NOT disappear when clicking another app or dragging files into WeChat/Finder
/// - Supports Always-on-Top pinning
/// - Integrates native macOS QuickLook (`QLPreviewPanel`)
@MainActor
final class FloatingSearchWindowController: NSWindowController, NSWindowDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private let viewModel: SearchViewModel
    private var previewURLs: [URL] = []
    private var appObservers: [NSObjectProtocol] = []

    init(viewModel: SearchViewModel) {
        self.viewModel = viewModel

        let panel = EveryMacWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        panel.title = "EveryMac"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.minSize = NSSize(width: 680, height: 420)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.setFrameAutosaveName("EveryMacMainWindowFrame")

        super.init(window: panel)

        panel.delegate = self
        panel.quickLookController = self

        let rootView = SearchRootView(
            viewModel: viewModel,
            onTogglePin: { [weak self] pinned in
                self?.applyPinnedState(pinned)
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        panel.contentViewController = hosting
        if UserDefaults.standard.string(forKey: "NSWindow Frame EveryMacMainWindowFrame") == nil {
            panel.setContentSize(NSSize(width: 880, height: 560))
        }

        applyPinnedState(viewModel.preferences.isPinned)
        centerWindowIfFirstLaunch()

        viewModel.onRequestQuickLook = { [weak self] in
            self?.toggleQuickLook()
        }
        viewModel.onRequestRefreshQuickLook = { [weak self] in
            self?.refreshQuickLookIfVisible()
        }
        viewModel.onHideWindow = { [weak self] in
            self?.hideWindow()
        }

        let nc = NotificationCenter.default
        appObservers.append(
            nc.addObserver(forName: NSApplication.didHideNotification, object: NSApp, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.viewModel.setWindowVisible(false)
                }
            }
        )
        appObservers.append(
            nc.addObserver(forName: NSApplication.didUnhideNotification, object: NSApp, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncWindowVisibility()
                }
            }
        )
    }

    deinit {
        for obs in appObservers {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyPinnedState(_ pinned: Bool) {
        window?.level = pinned ? .floating : .normal
    }

    func toggleWindow() {
        guard let window else { return }
        if window.isVisible && NSApp.isActive {
            hideWindow()
        } else {
            showWindowAndFocusSearch()
        }
    }

    func showWindowAndFocusSearch() {
        guard let window else { return }
        viewModel.setWindowVisible(true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            self?.viewModel.onFocusSearchField?()
        }
    }

    func focusSearchField() {
        viewModel.onFocusSearchField?()
    }

    func hideWindow() {
        if let ql = QLPreviewPanel.shared(), ql.isVisible {
            ql.orderOut(nil)
        }
        window?.orderOut(nil)
        viewModel.setWindowVisible(false)
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        viewModel.setWindowVisible(false)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        viewModel.setWindowVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        syncWindowVisibility()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        syncWindowVisibility()
    }

    private func syncWindowVisibility() {
        guard let window else {
            viewModel.setWindowVisible(false)
            return
        }
        let actuallyVisible = window.isVisible
            && !window.isMiniaturized
            && !NSApp.isHidden
            && window.occlusionState.contains(.visible)
        viewModel.setWindowVisible(actuallyVisible)
    }

    // MARK: - QuickLook

    func toggleQuickLook() {
        guard let ql = QLPreviewPanel.shared() else { return }
        if ql.isVisible {
            ql.orderOut(nil)
            return
        }

        let urls = viewModel.selectedEntries.map(\.url)
        guard !urls.isEmpty else { return }
        previewURLs = urls
        ql.dataSource = self
        ql.delegate = self
        ql.reloadData()
        ql.makeKeyAndOrderFront(nil)
    }

    func refreshQuickLookIfVisible() {
        guard let ql = QLPreviewPanel.shared(), ql.isVisible else { return }
        let urls = viewModel.selectedEntries.map(\.url)
        guard !urls.isEmpty else { return }
        previewURLs = urls
        ql.reloadData()
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            previewURLs.count
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard index >= 0 && index < previewURLs.count else {
                return NSURL(fileURLWithPath: "/")
            }
            return previewURLs[index] as NSURL
        }
    }

    private func centerWindowIfFirstLaunch() {
        guard let window else { return }
        if UserDefaults.standard.string(forKey: "NSWindow Frame EveryMacMainWindowFrame") == nil {
            window.center()
        }
    }
}

final class EveryMacWindow: NSWindow {
    weak var quickLookController: FloatingSearchWindowController?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            if let chars = event.charactersIgnoringModifiers?.lowercased() {
                if chars == "y" {
                    quickLookController?.toggleQuickLook()
                    return true
                }
                if chars == "f" {
                    quickLookController?.focusSearchField()
                    return true
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = quickLookController
        panel.delegate = quickLookController
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }
}
