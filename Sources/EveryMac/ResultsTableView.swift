import AppKit
import EveryMacCore
import SwiftUI
import UniformTypeIdentifiers

/// Native AppKit `NSTableView` wrapper providing:
/// - Smooth virtualized scrolling over thousands of matches
/// - Rock-solid native macOS single & multi-file Drag-and-Drop (to WeChat, Telegram, Finder, browsers, Mail, etc.)
/// - Cached `NSWorkspace` file icons
/// - Right-click context menu & keyboard shortcuts
struct ResultsTableView: NSViewRepresentable {
    @ObservedObject var viewModel: SearchViewModel

    func makeCoordinator() -> Coordinator {
        Coordinator(viewModel: viewModel)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let tableView = DraggableTableView()
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.coordinator = context.coordinator
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.rowHeight = 28
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.style = .inset
        tableView.columnAutoresizingStyle = .sequentialColumnAutoresizingStyle
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick)
        tableView.setDraggingSourceOperationMask([.copy, .link, .generic], forLocal: false)
        tableView.setDraggingSourceOperationMask(.every, forLocal: true)

        let nameCol = NSTableColumn(identifier: Coordinator.ColumnID.name)
        nameCol.title = "名称"
        nameCol.width = 270
        nameCol.minWidth = 140
        nameCol.resizingMask = [.userResizingMask, .autoresizingMask]
        tableView.addTableColumn(nameCol)

        let pathCol = NSTableColumn(identifier: Coordinator.ColumnID.path)
        pathCol.title = "路径"
        pathCol.width = 320
        pathCol.minWidth = 140
        pathCol.resizingMask = [.userResizingMask, .autoresizingMask]
        tableView.addTableColumn(pathCol)

        let sizeCol = NSTableColumn(identifier: Coordinator.ColumnID.size)
        sizeCol.title = "大小"
        sizeCol.width = 86
        sizeCol.minWidth = 64
        sizeCol.maxWidth = 130
        sizeCol.resizingMask = .userResizingMask
        tableView.addTableColumn(sizeCol)

        let modCol = NSTableColumn(identifier: Coordinator.ColumnID.modified)
        modCol.title = "修改时间"
        modCol.width = 132
        modCol.minWidth = 100
        modCol.maxWidth = 180
        modCol.resizingMask = .userResizingMask
        tableView.addTableColumn(modCol)

        let menu = NSMenu()
        menu.delegate = context.coordinator
        tableView.menu = menu

        scrollView.documentView = tableView
        context.coordinator.tableView = tableView
        context.coordinator.bindViewModelCallbacks()
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.viewModel = viewModel
        coordinator.updateEntries(viewModel.results)
        coordinator.updateSortIndicators(field: viewModel.sortField, ascending: viewModel.sortAscending)
    }

    // MARK: - Custom NSTableView Subclass

    final class DraggableTableView: NSTableView {
        weak var coordinator: Coordinator?

        override func keyDown(with event: NSEvent) {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            switch event.keyCode {
            case 36, 76: // Return / Enter
                if flags.contains(.command) {
                    coordinator?.revealSelected()
                } else {
                    coordinator?.openSelected()
                }
                return

            case 49: // Spacebar -> QuickLook
                if flags.isEmpty {
                    coordinator?.toggleQuickLook()
                    return
                }

            case 51, 117: // Delete / Backspace
                if flags.contains(.command) {
                    coordinator?.moveSelectedToTrash()
                    return
                }

            case 16: // Y -> Cmd+Y QuickLook
                if flags == .command {
                    coordinator?.toggleQuickLook()
                    return
                }

            case 8: // C -> Cmd+C copy file, Cmd+Shift+C copy path
                if flags == .command {
                    coordinator?.copySelectedFiles()
                    return
                } else if flags == [.command, .shift] {
                    coordinator?.copySelectedPaths()
                    return
                }

            case 53: // Escape -> return focus to search field
                coordinator?.focusSearchField()
                return

            default:
                break
            }

            super.keyDown(with: event)
        }

        /// Allows dragging immediately even when clicking on a row while another app is active.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        /// Handles Edit -> Copy (`⌘C`) when the table has focus so selected files are copied directly.
        @objc func copy(_ sender: Any?) {
            coordinator?.copySelectedFiles()
        }
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        enum ColumnID {
            static let name = NSUserInterfaceItemIdentifier("name")
            static let path = NSUserInterfaceItemIdentifier("path")
            static let size = NSUserInterfaceItemIdentifier("size")
            static let modified = NSUserInterfaceItemIdentifier("modified")
        }

        var viewModel: SearchViewModel
        weak var tableView: NSTableView?
        private var entries: [FileEntry] = []
        private var lastResultSignature: Int = 0
        private let homePath = NSHomeDirectory()

        private let iconCache: NSCache<NSString, NSImage> = {
            let cache = NSCache<NSString, NSImage>()
            cache.countLimit = 512
            return cache
        }()

        private lazy var folderIcon: NSImage = {
            let img = NSWorkspace.shared.icon(for: .folder)
            img.size = NSSize(width: 18, height: 18)
            return img
        }()

        private lazy var genericFileIcon: NSImage = {
            let img = NSWorkspace.shared.icon(for: .data)
            img.size = NSSize(width: 18, height: 18)
            return img
        }()

        private lazy var genericAppIcon: NSImage = {
            let img = NSWorkspace.shared.icon(for: .applicationBundle)
            img.size = NSSize(width: 18, height: 18)
            return img
        }()

        private let byteFormatter: ByteCountFormatter = {
            let f = ByteCountFormatter()
            f.countStyle = .file
            f.allowsNonnumericFormatting = false
            return f
        }()

        private let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "yyyy/MM/dd HH:mm"
            return f
        }()

        init(viewModel: SearchViewModel) {
            self.viewModel = viewModel
        }

        func bindViewModelCallbacks() {
            viewModel.onMoveSelection = { [weak self] delta in
                self?.moveSelection(by: delta)
            }
            viewModel.onFocusTable = { [weak self] in
                guard let table = self?.tableView else { return }
                table.window?.makeFirstResponder(table)
                if table.selectedRow < 0 && !self!.entries.isEmpty {
                    table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                }
            }
        }

        func updateEntries(_ newEntries: [FileEntry]) {
            // Fast check to avoid unnecessary full table reloads when unrelated @Published state changes (like toastMessage).
            var hasher = Hasher()
            hasher.combine(newEntries.count)
            if let first = newEntries.first {
                hasher.combine(first.path)
                hasher.combine(first.modifiedTimestamp)
            }
            if let last = newEntries.last {
                hasher.combine(last.path)
            }
            if newEntries.count > 2 {
                hasher.combine(newEntries[newEntries.count / 2].path)
            }
            let sig = hasher.finalize()
            guard sig != lastResultSignature || newEntries.count != entries.count else {
                return
            }

            lastResultSignature = sig
            entries = newEntries
            guard let tableView else { return }
            tableView.reloadData()

            if !entries.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                tableView.scrollRowToVisible(0)
                viewModel.updateSelection([entries[0]])
            } else {
                viewModel.updateSelection([])
            }
        }

        func updateSortIndicators(field: SortField, ascending: Bool) {
            guard let tableView else { return }
            let activeID: NSUserInterfaceItemIdentifier?
            switch field {
            case .relevance: activeID = nil
            case .name: activeID = ColumnID.name
            case .path: activeID = ColumnID.path
            case .size: activeID = ColumnID.size
            case .modifiedDate: activeID = ColumnID.modified
            }

            let arrowImage = ascending
                ? NSImage(systemSymbolName: "chevron.up", accessibilityDescription: "升序")
                : NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "降序")

            for col in tableView.tableColumns {
                if col.identifier == activeID {
                    tableView.setIndicatorImage(arrowImage, in: col)
                } else {
                    tableView.setIndicatorImage(nil, in: col)
                }
            }
        }

        func moveSelection(by delta: Int) {
            guard let tableView, !entries.isEmpty else { return }
            let current = tableView.selectedRow
            let next: Int
            if current < 0 {
                next = 0
            } else {
                next = max(0, min(entries.count - 1, current + delta))
            }
            tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
            tableView.scrollRowToVisible(next)
            syncSelectionToViewModel()
        }

        // MARK: - NSTableViewDataSource

        func numberOfRows(in tableView: NSTableView) -> Int {
            entries.count
        }

        /// Native macOS Drag-and-Drop provider: returns `NSURL` for every dragged row.
        /// Works seamlessly with WeChat, Telegram, DingTalk, Finder, Mail, Chrome, Slack, etc.
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard row >= 0, row < entries.count else { return nil }
            return URL(fileURLWithPath: entries[row].path) as NSURL
        }

        // MARK: - NSTableViewDelegate

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let colID = tableColumn?.identifier, row >= 0, row < entries.count else {
                return nil
            }
            let entry = entries[row]

            switch colID {
            case ColumnID.name:
                let cellID = NSUserInterfaceItemIdentifier("NameCell")
                let cell: NSTableCellView
                if let reused = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView {
                    cell = reused
                } else {
                    cell = NSTableCellView()
                    cell.identifier = cellID

                    let iconView = NSImageView()
                    iconView.translatesAutoresizingMaskIntoConstraints = false
                    iconView.imageScaling = .scaleProportionallyDown

                    let label = NSTextField(labelWithString: "")
                    label.translatesAutoresizingMaskIntoConstraints = false
                    label.lineBreakMode = .byTruncatingMiddle
                    label.font = .systemFont(ofSize: 13, weight: .regular)

                    cell.addSubview(iconView)
                    cell.addSubview(label)
                    cell.imageView = iconView
                    cell.textField = label

                    NSLayoutConstraint.activate([
                        iconView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                        iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                        iconView.widthAnchor.constraint(equalToConstant: 18),
                        iconView.heightAnchor.constraint(equalToConstant: 18),

                        label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 7),
                        label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                        label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                    ])
                }

                cell.textField?.stringValue = entry.name
                cell.imageView?.image = cachedIcon(for: entry)
                cell.toolTip = "\(entry.path)\n提示：可直接按住拖到微信、访达或浏览器发送"
                return cell

            case ColumnID.path:
                let cell = reusableTextCell(tableView: tableView, identifier: "PathCell", alignment: .left, color: .secondaryLabelColor)
                cell.textField?.stringValue = displayPath(entry.parentPath)
                cell.toolTip = entry.parentPath
                return cell

            case ColumnID.size:
                let cell = reusableTextCell(tableView: tableView, identifier: "SizeCell", alignment: .right, color: .secondaryLabelColor)
                cell.textField?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                cell.textField?.stringValue = entry.isDirectory ? "—" : byteFormatter.string(fromByteCount: entry.size)
                return cell

            case ColumnID.modified:
                let cell = reusableTextCell(tableView: tableView, identifier: "ModCell", alignment: .right, color: .secondaryLabelColor)
                cell.textField?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                cell.textField?.stringValue = dateFormatter.string(from: entry.modifiedDate)
                return cell

            default:
                return nil
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            syncSelectionToViewModel()
        }

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            switch tableColumn.identifier {
            case ColumnID.name: viewModel.toggleSort(field: .name)
            case ColumnID.path: viewModel.toggleSort(field: .path)
            case ColumnID.size: viewModel.toggleSort(field: .size)
            case ColumnID.modified: viewModel.toggleSort(field: .modifiedDate)
            default: break
            }
        }

        // MARK: - Context Menu

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView else { return }

            let clickedRow = tableView.clickedRow
            if clickedRow >= 0 && !tableView.selectedRowIndexes.contains(clickedRow) {
                tableView.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
                syncSelectionToViewModel()
            }

            let targets = targetEntries()
            guard !targets.isEmpty else { return }

            let openItem = NSMenuItem(title: "打开", action: #selector(openSelected), keyEquivalent: "\r")
            openItem.target = self
            menu.addItem(openItem)

            let previewItem = NSMenuItem(title: "快速预览 (QuickLook)", action: #selector(toggleQuickLook), keyEquivalent: " ")
            previewItem.keyEquivalentModifierMask = []
            previewItem.target = self
            menu.addItem(previewItem)

            let revealItem = NSMenuItem(title: "在访达中显示", action: #selector(revealSelected), keyEquivalent: "\r")
            revealItem.keyEquivalentModifierMask = [.command]
            revealItem.target = self
            menu.addItem(revealItem)

            menu.addItem(.separator())

            let copyFileTitle = targets.count > 1 ? "复制 \(targets.count) 个文件（可直接粘贴到微信）" : "复制文件（可直接粘贴到微信）"
            let copyFileItem = NSMenuItem(title: copyFileTitle, action: #selector(copySelectedFiles), keyEquivalent: "c")
            copyFileItem.keyEquivalentModifierMask = [.command]
            copyFileItem.target = self
            menu.addItem(copyFileItem)

            let copyPathItem = NSMenuItem(title: "复制完整路径", action: #selector(copySelectedPaths), keyEquivalent: "C")
            copyPathItem.keyEquivalentModifierMask = [.command, .shift]
            copyPathItem.target = self
            menu.addItem(copyPathItem)

            let copyNameItem = NSMenuItem(title: "复制文件名", action: #selector(copySelectedNames), keyEquivalent: "")
            copyNameItem.target = self
            menu.addItem(copyNameItem)

            menu.addItem(.separator())

            let trashItem = NSMenuItem(title: "移到废纸篓", action: #selector(moveSelectedToTrash), keyEquivalent: "\u{8}")
            trashItem.keyEquivalentModifierMask = [.command]
            trashItem.target = self
            menu.addItem(trashItem)
        }

        // MARK: - Actions

        @objc func handleDoubleClick() {
            openSelected()
        }

        @objc func openSelected() {
            viewModel.openEntries(targetEntries())
        }

        @objc func revealSelected() {
            viewModel.revealInFinder(targetEntries())
        }

        @objc func copySelectedFiles() {
            viewModel.copyFilesToPasteboard(targetEntries())
        }

        @objc func copySelectedPaths() {
            viewModel.copyPaths(targetEntries())
        }

        @objc func copySelectedNames() {
            viewModel.copyNames(targetEntries())
        }

        @objc func moveSelectedToTrash() {
            viewModel.moveToTrash(targetEntries())
        }

        @objc func toggleQuickLook() {
            viewModel.onRequestQuickLook?()
        }

        func focusSearchField() {
            viewModel.onFocusSearchField?()
        }

        // MARK: - Helpers

        private func targetEntries() -> [FileEntry] {
            guard let tableView else { return [] }
            let indexes = tableView.selectedRowIndexes
            if !indexes.isEmpty {
                return indexes.compactMap { idx in
                    (idx >= 0 && idx < entries.count) ? entries[idx] : nil
                }
            }
            let clicked = tableView.clickedRow
            if clicked >= 0 && clicked < entries.count {
                return [entries[clicked]]
            }
            return []
        }

        private func syncSelectionToViewModel() {
            viewModel.updateSelection(targetEntries())
        }

        private func reusableTextCell(
            tableView: NSTableView,
            identifier: String,
            alignment: NSTextAlignment,
            color: NSColor
        ) -> NSTableCellView {
            let cellID = NSUserInterfaceItemIdentifier(identifier)
            if let reused = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView {
                return reused
            }
            let cell = NSTableCellView()
            cell.identifier = cellID

            let label = NSTextField(labelWithString: "")
            label.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingHead
            label.alignment = alignment
            label.textColor = color
            label.font = .systemFont(ofSize: 12)

            cell.addSubview(label)
            cell.textField = label

            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }

        private func cachedIcon(for entry: FileEntry) -> NSImage {
            // IMPORTANT: Avoid `NSWorkspace.shared.icon(forFile:)` for regular files and folders.
            // Calling `icon(forFile:)` on rapidly changing/transient files hits `iconservicesd`
            // per path and can bloat `/Library/Caches/com.apple.iconservices.store` to hundreds of GB.
            if entry.category == .application {
                let key = ("app:" + entry.path) as NSString
                if let cached = iconCache.object(forKey: key) {
                    return cached
                }
                guard !Self.isTransientAppPath(entry.path),
                      FileManager.default.fileExists(atPath: entry.path) else {
                    return genericAppIcon
                }
                let icon = NSWorkspace.shared.icon(forFile: entry.path)
                icon.size = NSSize(width: 18, height: 18)
                iconCache.setObject(icon, forKey: key)
                return icon
            }

            if entry.isDirectory {
                return folderIcon
            }

            let ext = entry.extensionLower
            guard !ext.isEmpty, ext.count <= 16 else {
                return genericFileIcon
            }

            let key = ("ext:" + ext) as NSString
            if let cached = iconCache.object(forKey: key) {
                return cached
            }

            // Use pure in-memory UTType lookup; ignore dynamic (`dyn.*`) types produced by
            // random/temporary extensions so we never spam `iconservicesd` or evict real icons.
            guard let utType = UTType(filenameExtension: ext), !utType.isDynamic else {
                return genericFileIcon
            }

            let icon = NSWorkspace.shared.icon(for: utType)
            icon.size = NSSize(width: 18, height: 18)
            iconCache.setObject(icon, forKey: key)
            return icon
        }

        private static func isTransientAppPath(_ path: String) -> Bool {
            let lower = path.lowercased()
            return lower.contains("/caches/")
                || lower.contains("/private/var/")
                || lower.contains("/tmp/")
                || lower.contains(".code_sign_clone")
                || lower.contains("/deriveddata/")
        }

        private func displayPath(_ path: String) -> String {
            if path == homePath {
                return "~"
            }
            if path.hasPrefix(homePath + "/") {
                return "~" + path.dropFirst(homePath.count)
            }
            return path
        }
    }
}
