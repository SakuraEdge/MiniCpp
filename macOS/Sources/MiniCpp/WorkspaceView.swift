import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            Toolbar(document: workspace.current)
            Divider()
            TabStrip()
            EditorArea(document: workspace.current).id(workspace.current.id)
            Divider()
            StatusBar(document: workspace.current)
        }
        .font(.system(size: workspace.preferences.fonts.interface))
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 660, minHeight: 460)
        .sheet(isPresented: $workspace.showSettings) { SettingsView(workspace: workspace) }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            workspace.open(files)
            return !files.isEmpty
        }
        .environmentObject(workspace)
    }
}

struct ToolButton: View {
    let icon: String
    let title: String
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    init(_ icon: String, _ title: String, action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 28)
                .background(.primary.opacity(hovering && enabled ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityLabel(title)
        .help(title)
        .onHover { hovering = $0 }
    }
}

private struct Toolbar: View {
    @EnvironmentObject private var workspace: Workspace
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var document: Document

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            HStack(spacing: 2) {
                if width > 740 {
                    ToolButton("doc.badge.plus", "新建  ⌘N") { workspace.newFile() }
                    ToolButton("folder", "打开  ⌘O") { workspace.chooseFiles() }
                }
                ToolButton("square.and.arrow.down", "保存  ⌘S") { workspace.save(document) }
                    .disabled(workspace.owner === document)
                if width > 970 {
                    separator
                    Group {
                        ToolButton("arrow.uturn.backward", "撤销  ⌘Z") { document.editor.text.undoManager?.undo() }
                        ToolButton("arrow.uturn.forward", "重做  ⇧⌘Z") { document.editor.text.undoManager?.redo() }
                    }.disabled(workspace.owner === document)
                    ToolButton("magnifyingglass", "查找  ⌘F") { document.editor.find(replace: false) }
                    ToolButton("text.alignleft", "格式化  ⌃⇥") { workspace.perform(.format) }.disabled(workspace.busy)
                }
                separator
                Group {
                    ToolButton("hammer", "编译  F9") { workspace.perform(.compile) }
                    ToolButton("play", "运行已有程序  F10") { workspace.perform(.run) }
                    Button { workspace.perform(.compileRun) } label: {
                        Label("编译运行", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .semibold)).frame(height: 21)
                    }
                    .buttonStyle(.borderedProminent)
                    .focusable(false)
                    .help("编译并运行  F11 / ⌘R")
                    .padding(.horizontal, 5)
                    ToolButton("arrow.triangle.2.circlepath", "全部重新编译  F12") { workspace.perform(.rebuild) }
                }.disabled(workspace.busy)
                separator
                ToolButton(workspace.phase == .paused ? "play.fill" : "ladybug", "启动或继续调试  F5") {
                    workspace.perform(.debug)
                }.disabled(workspace.busy && workspace.phase != .paused)
                if width > 860 || workspace.debugger != nil {
                    ToolButton("arrow.turn.down.right", "单步  F8") { workspace.debugger?.resume(step: true) }
                        .disabled(workspace.phase != .paused)
                    ToolButton("pause", "暂停  ⌃⌘P") { workspace.debugger?.pause() }
                        .disabled(workspace.phase != .debugging)
                }
                ToolButton("stop.fill", "停止  ⇧F5") { workspace.stop() }
                    .foregroundStyle(workspace.busy ? Color.red : .secondary).disabled(!workspace.busy)
                Spacer(minLength: 2)
                if width > 805 {
                    ToolButton("circle.lefthalf.filled", "切换明暗主题") {
                        workspace.preferences.appearance = scheme == .dark ? .light : .dark
                    }
                }
                Picker("语言标准", selection: $workspace.preferences.standard) {
                    ForEach(BuildOptions.standards, id: \.self) { Text("C++\($0)") }
                }
                .frame(width: 94).labelsHidden().disabled(workspace.busy)
                Toggle("O2", isOn: $workspace.preferences.optimize)
                    .toggleStyle(.switch).controlSize(.small).padding(.horizontal, 7)
                    .help("启用 -O2 优化（调试时固定 -O0）").disabled(workspace.busy)
                ToolButton("gearshape", "设置  ⌘,") { workspace.showSettings = true }
            }
            .padding(.horizontal, 12)
            .frame(height: proxy.size.height)
        }.frame(height: 46)
    }

    private var separator: some View {
        Divider().frame(height: 18).padding(.horizontal, 5)
    }
}

private struct TabStrip: View {
    @EnvironmentObject private var workspace: Workspace

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(workspace.documents) { document in
                        FileTab(document: document).id(document.id)
                    }
                    ToolButton("plus", "新建文件  ⌘N") { workspace.newFile() }.padding(.horizontal, 4)
                }
            }
            .onChange(of: workspace.current.id) { _, selected in reader.scrollTo(selected) }
        }
        .frame(height: 36)
        .background(.primary.opacity(0.035))
    }
}

private struct FileTab: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var document: Document
    @State private var hovering = false

    var body: some View {
        let active = workspace.current === document
        HStack(spacing: 7) {
            Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : .secondary)
            Text(document.title).fontWeight(active ? .medium : .regular).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: 200)
            Button { workspace.close(document) } label: {
                Image(systemName: document.modified && !hovering ? "circle.fill" : "xmark")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 17, height: 17).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusable(false)
            .help(document.modified ? "未保存 · 关闭" : "关闭")
            .onHover { hovering = $0 }
        }
        .padding(.leading, 14).padding(.trailing, 8)
        .frame(height: 36)
        .background(active ? Color(nsColor: .textBackgroundColor) : .clear)
        .overlay(alignment: .top) { if active { Color.accentColor.frame(height: 2) } }
        .overlay(alignment: .trailing) { Divider() }
        .contentShape(Rectangle())
        .onTapGesture { workspace.select(document) }
        .help(document.source.url?.path ?? document.title)
        .contextMenu {
            Button("保存") { workspace.save(document) }.disabled(workspace.owner === document)
            if let url = document.source.url {
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Divider()
            Button("关闭标签页") { workspace.close(document) }
        }
    }
}

private struct EditorArea: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var document: Document
    @State private var startHeight: CGFloat?

    var body: some View {
        let fonts = workspace.preferences.fonts
        GeometryReader { proxy in
            let maximum = max(105, proxy.size.height - 165)
            let height = min(maximum, workspace.preferences.panelHeight)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    EditorView(editor: document.editor, title: document.title, font: fonts.native(fonts.code),
                               snippets: workspace.preferences.snippets, editable: workspace.owner !== document)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if workspace.owner === document && workspace.debugger != nil {
                        Divider()
                        VariablesView(document: document).frame(width: min(280, proxy.size.width * 0.31))
                    }
                }
                Divider()
                    .overlay {
                        if !workspace.preferences.collapsed {
                            Color.clear.frame(height: 7).contentShape(Rectangle())
                                .onHover { inside in (inside ? NSCursor.resizeUpDown : .arrow).set() }
                                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                    .onChanged { value in
                                        if startHeight == nil { startHeight = height }
                                        workspace.preferences.panelHeight = max(105, min(maximum, (startHeight ?? height) - value.translation.height))
                                    }
                                    .onEnded { _ in startHeight = nil })
                        }
                    }.zIndex(1)
                PanelView(document: document, height: height, narrow: proxy.size.width < 760)
            }
        }
    }
}

private struct StatusBar: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var document: Document

    var body: some View {
        HStack(spacing: 13) {
            if let owner = workspace.owner {
                ProgressView().controlSize(.small)
                if owner !== document {
                    Button("\(owner.title) · 返回任务") { workspace.select(owner) }.buttonStyle(.link)
                }
            } else {
                Image(systemName: document.status.contains("失败") ? "xmark.circle" : "checkmark.circle")
                    .foregroundStyle(document.status.contains("失败") ? Color.red : .secondary)
            }
            Text(document.status).lineLimit(1)
            Spacer(minLength: 2)
            Text("行 \(document.line)，列 \(document.column)").monospacedDigit()
            Text("空格: 4")
            Text(document.source.encoding.rawValue)
            Text(document.source.newline == "\n" ? "LF" : document.source.newline == "\r" ? "CR" : "CRLF")
            Text((workspace.preferences.compiler as NSString).lastPathComponent)
                .help(workspace.preferences.compiler)
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .padding(.horizontal, 14).frame(height: 26)
    }
}
