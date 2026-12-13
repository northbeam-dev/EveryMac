import AppKit
import EveryMacCore
import SwiftUI

struct SearchRootView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject var preferences: AppPreferences = .shared
    var onTogglePin: (Bool) -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                headerSearchBar
                Divider()
                categoryBar
                Divider()
                resultsArea
                Divider()
                footerStatusBar
            }

            if let toast = viewModel.toastMessage {
                toastBanner(toast)
                    .padding(.bottom, 42)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(minWidth: 680, idealWidth: 880, maxWidth: .infinity, minHeight: 420, idealHeight: 560, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.18), value: viewModel.toastMessage)
        .sheet(isPresented: $viewModel.showSettings) {
            SettingsView(viewModel: viewModel, preferences: preferences)
        }
    }

    // MARK: - Search Bar

    private var headerSearchBar: some View {
        HStack(spacing: 10) {
            // Extra leading space to clear traffic light buttons cleanly
            Spacer().frame(width: 66)

            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.accentColor)

            SearchFieldView(
                text: $viewModel.query,
                placeholder: "搜索任意文件…（支持空格多词、*.pdf、!排除、直接拖出发送）",
                onMoveSelection: { delta in
                    viewModel.onMoveSelection?(delta)
                },
                onSubmit: {
                    viewModel.openEntries()
                },
                onReveal: {
                    viewModel.revealInFinder()
                },
                onQuickLook: {
                    viewModel.onRequestQuickLook?()
                },
                onEscape: {
                    if !viewModel.query.isEmpty {
                        viewModel.query = ""
                    } else {
                        viewModel.onHideWindow?()
                    }
                },
                onRegisterFocusHandler: { handler in
                    viewModel.onFocusSearchField = handler
                }
            )
            .frame(height: 26)

            if !viewModel.query.isEmpty {
                Button {
                    viewModel.query = ""
                    viewModel.onFocusSearchField?()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空搜索")
            }

            Divider()
                .frame(height: 18)

            // Match full path toggle
            Button {
                viewModel.matchPath.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder.badge.questionmark")
                        .font(.system(size: 12))
                    Text("含路径")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(viewModel.matchPath ? Color.accentColor.opacity(0.18) : Color.clear)
                )
                .foregroundColor(viewModel.matchPath ? .accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help("开启后同时匹配文件夹路径（而不仅是文件名）")

            // Pin always-on-top toggle
            Button {
                preferences.isPinned.toggle()
                onTogglePin(preferences.isPinned)
                viewModel.showToast(preferences.isPinned ? "已开启窗口置顶（方便拖拽文件到微信）" : "已取消窗口置顶")
            } label: {
                Image(systemName: preferences.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(preferences.isPinned ? Color.accentColor.opacity(0.18) : Color.clear)
                    )
                    .foregroundColor(preferences.isPinned ? .accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help(preferences.isPinned ? "窗口已置顶（点击取消）" : "置顶窗口（拖拽文件到微信时不被遮挡）")

            // Rebuild index
            Button {
                viewModel.rebuildIndex()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 26)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isIndexing)
            .help("立即重新扫描文件索引")

            // Settings
            Button {
                viewModel.showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 26)
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("索引与快捷键设置")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Category Filter Pills

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(FileCategory.allCases) { category in
                    let selected = viewModel.selectedCategory == category
                    Button {
                        viewModel.selectedCategory = category
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: category.systemImage)
                                .font(.system(size: 11))
                            Text(category.displayName)
                                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                        )
                        .foregroundColor(selected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 12)

                Label("直接拖拽任意行即可发送到微信 / 访达 / 浏览器", systemImage: "hand.draw")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.leading, 8)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    // MARK: - Results Area

    private var resultsArea: some View {
        ZStack {
            ResultsTableView(viewModel: viewModel)

            if viewModel.results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: viewModel.isIndexing ? "sparkle.magnifyingglass" : "doc.text.magnifyingglass")
                        .font(.system(size: 38))
                        .foregroundColor(.secondary.opacity(0.6))

                    if viewModel.isIndexing && viewModel.totalIndexed == 0 {
                        Text("正在高速建立首次文件索引…")
                            .font(.system(size: 15, weight: .medium))
                        Text("首次扫描通常仅需数秒，之后每次打开都会秒速就绪")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    } else {
                        Text("没有找到匹配的文件")
                            .font(.system(size: 15, weight: .medium))
                        Text("试试减少关键词、切换「全部」分类，或开启右上角「含路径」")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }
                .padding()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Footer Status & Quick Action Bar

    private var footerStatusBar: some View {
        HStack(spacing: 10) {
            if viewModel.isIndexing {
                ProgressView()
                    .controlSize(.small)
                Text("正在索引… 已扫描 \(viewModel.totalIndexed.formatted()) 项")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            } else {
                Text("\(viewModel.totalMatches.formatted()) 项匹配")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.primary)

                Text("·")
                    .foregroundColor(.secondary)

                Text(String(format: "%.1f ms", viewModel.searchElapsedMs))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundColor(.secondary)

                Text("·")
                    .foregroundColor(.secondary)

                Text("共索引 \(viewModel.totalIndexed.formatted()) 项")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }

            if viewModel.skippedProtectedCount > 0 {
                Button {
                    viewModel.openFullDiskAccessSettings()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "lock.shield")
                        Text("授权全盘访问")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.orange.opacity(0.16)))
                    .foregroundColor(.orange)
                }
                .buttonStyle(.plain)
                .help("有 \(viewModel.skippedProtectedCount) 个受系统保护的目录未扫描，点击打开系统设置添加 EveryMac 到「完全磁盘访问权限」")
            }

            Spacer()

            // One-click action buttons for mouse/trackpad convenience
            if !viewModel.selectedEntries.isEmpty {
                HStack(spacing: 6) {
                    quickActionButton(title: "预览", icon: "eye", helpText: "快速预览选中文件（Space）") {
                        viewModel.onRequestQuickLook?()
                    }
                    quickActionButton(title: "复制文件", icon: "doc.on.doc", helpText: "复制文件到剪贴板，可直接粘贴到微信（⌘C）") {
                        viewModel.copyFilesToPasteboard()
                    }
                    quickActionButton(title: "访达显示", icon: "folder", helpText: "在访达中定位选中文件（⌘Return）") {
                        viewModel.revealInFinder()
                    }
                    quickActionButton(title: "打开", icon: "arrow.up.forward.app", helpText: "用默认应用打开（Return）") {
                        viewModel.openEntries()
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func quickActionButton(
        title: String,
        icon: String,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.07))
            )
            .foregroundColor(.primary)
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private func toastBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.82))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
            )
    }
}
