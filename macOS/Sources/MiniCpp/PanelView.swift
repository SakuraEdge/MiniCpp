import SwiftUI

struct PanelView: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var document: Document
    var height: CGFloat
    var narrow: Bool

    var body: some View {
        let collapsed = workspace.preferences.collapsed
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                ForEach(Panel.allCases, id: \.self) { panel in
                    let active = !collapsed && workspace.panel == panel
                    Button { workspace.reveal(panel) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: panel.icon)
                            Text(panel.rawValue)
                            if panel == .issues {
                                Text("\(document.issues.count)").monospacedDigit()
                                    .padding(.horizontal, 5).background(.quaternary, in: Capsule())
                            }
                        }
                        .font(.system(size: 12, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? .primary : .secondary)
                        .frame(height: 34).padding(.horizontal, 3).contentShape(Rectangle())
                        .overlay(alignment: .bottom) { if active { Color.accentColor.frame(height: 2) } }
                    }.buttonStyle(.plain).focusable(false)
                }
                Spacer(minLength: 4)
                Picker("输入输出", selection: $workspace.preferences.mode) {
                    ForEach(InputMode.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().controlSize(.small).frame(width: 120).disabled(workspace.busy)
                ToolButton("slider.horizontal.3", "字体与设置") { workspace.showSettings = true }
                ToolButton(collapsed ? "chevron.up" : "chevron.down", "展开或收起  ⌘J") {
                    workspace.preferences.collapsed.toggle()
                }
            }
            .padding(.horizontal, 12)
            if !collapsed {
                Divider()
                Group {
                    switch workspace.panel {
                    case .console: ConsoleView(document: document, narrow: narrow)
                    case .log:
                        OutputText(text: document.log, placeholder: "按 F9 编译，在此查看完整命令和编译日志。",
                                   size: workspace.preferences.fonts.log)
                    case .issues: IssuesView(document: document)
                    }
                }.frame(height: height).background(Color(nsColor: .textBackgroundColor))
            }
        }
    }
}

private struct ConsoleView: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var document: Document
    var narrow: Bool
    @FocusState private var focused: Bool

    var body: some View {
        let layout = narrow ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            if workspace.owner === document ? !document.fileIO : workspace.preferences.mode != .files {
                input.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
            }
            output.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: document.interactive, initial: true) { _, value in focused = value }
    }

    private var input: some View {
        let fonts = workspace.preferences.fonts
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("标准输入").fontWeight(.medium)
                Spacer()
                if document.interactive { Text("回车发送 · EOF 结束输入") }
                else if workspace.owner === document { Text("只读") }
                else {
                    Button("清空") { document.input = "" }.buttonStyle(.link).disabled(document.input.isEmpty)
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, 14).frame(height: 29)
            if workspace.owner === document {
                OutputText(text: document.input, placeholder: document.interactive ? "" : "无预置输入", size: fonts.console)
            } else {
                ZStack(alignment: .topLeading) {
                    if document.input.isEmpty {
                        Text("粘贴样例后运行，或留空在运行时逐行输入。")
                            .font(.system(size: 12)).foregroundStyle(.tertiary).padding(.horizontal, 14).padding(.top, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $document.input)
                        .font(Font(fonts.native(fonts.console)))
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                }
            }
            if document.interactive {
                HStack {
                    TextField("输入一行", text: $document.nextLine)
                        .font(Font(fonts.native(fonts.console))).focused($focused)
                        .onSubmit { workspace.send(eof: false) }
                    Button("发送") { workspace.send(eof: false); focused = true }
                    Button("EOF") { workspace.send(eof: true) }.help("发送剩余输入并关闭标准输入")
                }.padding(.horizontal, 10).padding(.bottom, 7)
            }
        }
    }

    private var output: some View {
        let page = document.page
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Picker("输出流", selection: $document.stderr) {
                    Text("标准输出").tag(false)
                    Text("stderr").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                .onChange(of: document.stderr) { _, _ in document.readOutput(0) }
                Spacer(minLength: 0)
                if page.count > 1 {
                    Button { document.readOutput(page.index - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(page.index == 0)
                    Text("\(page.index + 1) / \(page.count)").monospacedDigit()
                    Button { document.readOutput(page.index + 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(page.index + 1 >= page.count)
                } else if page.canFold {
                    Button(document.folded ? "展开" : "收起") {
                        document.folded.toggle()
                        document.readOutput()
                    }.buttonStyle(.link)
                }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(page.text, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .help("复制当前显示内容").disabled(page.text.isEmpty)
            }
            .font(.system(size: 11)).buttonStyle(.plain)
            .padding(.horizontal, 13).frame(height: 29)
            OutputText(text: page.text, placeholder: placeholder, size: workspace.preferences.fonts.console)
                .id("\(page.index)-\(document.stderr)")
        }
    }

    private var placeholder: String {
        if document.stderr { return "没有标准错误输出" }
        if document.files == nil { return "按 ⌘R 或 F11 编译并运行" }
        if document.fileIO { return workspace.owner === document ? "使用源文件目录中的输入输出文件" : document.status }
        return workspace.owner === document ? "等待程序输出…" : "没有标准输出"
    }
}

private struct OutputText: View {
    @EnvironmentObject private var workspace: Workspace
    let text: String
    let placeholder: String
    let size: CGFloat

    var body: some View {
        ScrollView {
            if text.isEmpty {
                Text(placeholder).font(.system(size: 12)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(verbatim: text).font(Font(workspace.preferences.fonts.native(size)))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct IssuesView: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var document: Document

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if document.issues.isEmpty {
                    Label("暂无问题", systemImage: "checkmark.circle").foregroundStyle(.secondary).padding(14)
                }
                ForEach(document.issues) { issue in
                    Button { workspace.locate(issue) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: issue.isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(issue.isError ? Color.red : issue.severity == "note" ? .secondary : .orange)
                            VStack(alignment: .leading, spacing: 4) {
                                if issue.hintLine > 0 {
                                    Text("\(issue.file.lastPathComponent):\(issue.hintLine):\(issue.hintColumn)")
                                        .foregroundStyle(.secondary).monospacedDigit()
                                }
                                if !issue.hint.isEmpty { Text(issue.hint).fontWeight(.medium) }
                                Text("\(issue.severity): \(issue.message)").foregroundStyle(.secondary)
                            }
                            Spacer()
                        }.padding(.horizontal, 14).padding(.vertical, 9).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("定位到编译器报告位置") { workspace.locate(issue, original: true) }
                        Button("复制诊断信息") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(issue.message, forType: .string)
                        }
                    }
                    Divider()
                }
            }
        }.font(.system(size: workspace.preferences.fonts.issues)).frame(maxWidth: .infinity)
    }
}

struct VariablesView: View {
    @EnvironmentObject private var workspace: Workspace
    @ObservedObject var document: Document

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Label("局部变量", systemImage: "list.bullet.indent").fontWeight(.medium).padding(12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if document.variables.isEmpty { Text("暂无变量").foregroundStyle(.secondary) }
                    ForEach(Array(document.variables.enumerated()), id: \.offset) { _, variable in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(variable.type).foregroundStyle(.secondary)
                            (Text(variable.name).bold() + Text(" = \(variable.value)")).textSelection(.enabled)
                        }
                        Divider()
                    }
                }
                .font(Font(workspace.preferences.fonts.native(workspace.preferences.fonts.variables)))
                .padding(12)
            }.frame(maxWidth: .infinity)
        }
    }
}
