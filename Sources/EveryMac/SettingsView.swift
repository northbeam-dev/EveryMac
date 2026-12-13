import AppKit
import EveryMacCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: SearchViewModel
    @ObservedObject var preferences: AppPreferences
    @Environment(\.dismiss) private var dismiss

    @State private var draftRoots: [String] = []
    @State private var includeHidden: Bool = false
    @State private var skipBundleContents: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("EveryMac 设置", systemImage: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Button("完成") {
                    saveAndClose()
                }
                .keyboardShortcut(.defaultAction)
            }

            Divider()

            Form {
                Section("常规与呼出方式") {
                    Toggle("全局快捷键呼出（Option ⌥ + Space）", isOn: $preferences.hotKeyEnabled)
                    Toggle("在程序坞（Dock）显示图标", isOn: $preferences.showDockIcon)
                    Toggle("默认窗口置顶（拖拽文件到微信时不被遮挡）", isOn: $preferences.isPinned)
                }

                Section("索引选项") {
                    Toggle("包含隐藏文件（以 . 开头的文件）", isOn: $includeHidden)
                    Toggle("跳过 .app 等软件包内部文件（推荐，结果更干净）", isOn: $skipBundleContents)
                }

                Section("索引目录") {
                    List {
                        ForEach(draftRoots, id: \.self) { root in
                            HStack {
                                Image(systemName: "folder.fill")
                                    .foregroundColor(.accentColor)
                                Text(root)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    draftRoots.removeAll { $0 == root }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundColor(.red.opacity(0.8))
                                }
                                .buttonStyle(.plain)
                                .help("移除此目录")
                            }
                        }
                    }
                    .frame(height: 135)

                    HStack {
                        Button {
                            pickFolder()
                        } label: {
                            Label("添加目录", systemImage: "plus")
                        }

                        Button("恢复默认目录") {
                            let def = IndexConfiguration.default()
                            draftRoots = def.roots
                            includeHidden = def.includeHiddenFiles
                            skipBundleContents = def.skipBundleContents
                        }

                        Spacer()

                        Button {
                            viewModel.openFullDiskAccessSettings()
                        } label: {
                            Label("完全磁盘访问权限", systemImage: "lock.shield")
                        }
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Text("搜索语法：空格多词 · *.pdf · ext:png;jpg · !排除词 · path:目录 · /正则/")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
        .padding(18)
        .frame(width: 560, height: 500)
        .onAppear {
            let cfg = preferences.indexConfiguration
            draftRoots = cfg.roots
            includeHidden = cfg.includeHiddenFiles
            skipBundleContents = cfg.skipBundleContents
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "添加到索引"
        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.path
                if !draftRoots.contains(path) {
                    draftRoots.append(path)
                }
            }
        }
    }

    private func saveAndClose() {
        var newCfg = preferences.indexConfiguration
        newCfg.roots = draftRoots.isEmpty ? IndexConfiguration.default().roots : draftRoots
        newCfg.includeHiddenFiles = includeHidden
        newCfg.skipBundleContents = skipBundleContents

        if newCfg != preferences.indexConfiguration {
            viewModel.applyConfiguration(newCfg)
        }
        dismiss()
    }
}
