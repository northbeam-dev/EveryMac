import AppKit
import Combine
import EveryMacCore
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var windowController: FloatingSearchWindowController?
    private var viewModel: SearchViewModel?
    private let hotKey = GlobalHotKey()
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let prefs = AppPreferences.shared
        applyDockPolicy(showDockIcon: prefs.showDockIcon)
        setupMainMenu()

        let indexManager = IndexManager(configuration: prefs.indexConfiguration)
        let vm = SearchViewModel(indexManager: indexManager, preferences: prefs)
        self.viewModel = vm

        let wc = FloatingSearchWindowController(viewModel: vm)
        self.windowController = wc

        setupStatusBarItem()
        observePreferences(prefs)
        updateHotKey(enabled: prefs.hotKeyEnabled)

        vm.start()
        wc.showWindowAndFocusSearch()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        windowController?.showWindowAndFocusSearch()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey.unregister()
        viewModel?.indexManager.stop()
    }

    // MARK: - Menu Bar Status Icon

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "magnifyingglass.circle.fill", accessibilityDescription: "EveryMac")
                ?? NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "EveryMac")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "EveryMac（左键打开/隐藏搜索，右键菜单，快捷键 ⌥Space）"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            windowController?.toggleWindow()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showStatusContextMenu(anchor: sender)
        } else {
            windowController?.toggleWindow()
        }
    }

    private func showStatusContextMenu(anchor: NSStatusBarButton) {
        let menu = NSMenu()

        let openItem = NSMenuItem(title: "打开搜索窗口 (⌥Space)", action: #selector(openSearchWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let pinTitle = AppPreferences.shared.isPinned ? "取消窗口置顶" : "窗口置顶（方便拖拽文件）"
        let pinItem = NSMenuItem(title: pinTitle, action: #selector(togglePinnedFromMenu), keyEquivalent: "")
        pinItem.target = self
        menu.addItem(pinItem)

        menu.addItem(.separator())

        let rebuildItem = NSMenuItem(title: "重新扫描文件索引", action: #selector(rebuildIndexFromMenu), keyEquivalent: "")
        rebuildItem.target = self
        menu.addItem(rebuildItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 EveryMac", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 4), in: anchor)
    }

    @objc private func openSearchWindow() {
        windowController?.showWindowAndFocusSearch()
    }

    @objc private func togglePinnedFromMenu() {
        AppPreferences.shared.isPinned.toggle()
        windowController?.applyPinnedState(AppPreferences.shared.isPinned)
    }

    @objc private func rebuildIndexFromMenu() {
        viewModel?.rebuildIndex()
    }

    @objc private func openSettingsFromMenu() {
        windowController?.showWindowAndFocusSearch()
        viewModel?.showSettings = true
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Preferences Observation

    private func observePreferences(_ prefs: AppPreferences) {
        prefs.$showDockIcon
            .dropFirst()
            .sink { [weak self] show in
                self?.applyDockPolicy(showDockIcon: show)
            }
            .store(in: &cancellables)

        prefs.$hotKeyEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                self?.updateHotKey(enabled: enabled)
            }
            .store(in: &cancellables)

        prefs.$isPinned
            .dropFirst()
            .sink { [weak self] pinned in
                self?.windowController?.applyPinnedState(pinned)
            }
            .store(in: &cancellables)
    }

    private func applyDockPolicy(showDockIcon: Bool) {
        NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
    }

    private func updateHotKey(enabled: Bool) {
        if enabled {
            hotKey.registerOptionSpace { [weak self] in
                Task { @MainActor [weak self] in
                    self?.windowController?.toggleWindow()
                }
            }
        } else {
            hotKey.unregister()
        }
    }

    // MARK: - Standard macOS Main Menu (enables Cmd+C/V/X/A/Z/W/Q)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "EveryMac")
        appMenu.addItem(withTitle: "关于 EveryMac", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsMenuItem = NSMenuItem(title: "设置…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsMenuItem.target = self
        appMenu.addItem(settingsMenuItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 EveryMac", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出 EveryMac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit Menu (essential for copy/paste/select-all in search field)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
