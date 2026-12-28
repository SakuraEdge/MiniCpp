import SwiftUI

struct SettingsView: View {
    @ObservedObject var workspace: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Preferences
    @State private var selected = 0
    @State private var error = ""
    private let installed = BuildOptions.installed
    private let families = NSFontManager.shared.availableFontFamilies.sorted()

    init(workspace: Workspace) {
        self.workspace = workspace
        _draft = State(initialValue: workspace.preferences)
    }

    var body: some View {
        VStack(spacing: 14) {
            TabView {
                general.tabItem { Label("通用与工具链", systemImage: "gearshape") }
                fontSettings.tabItem { Label("字体与字号", systemImage: "textformat.size") }
                templates.tabItem { Label("框架与快捷指令", systemImage: "chevron.left.forwardslash.chevron.right") }
            }
            HStack {
                Text(error).foregroundStyle(.red).font(.callout)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 630, height: 495)
    }

    private var general: some View {
        Form {
            Picker("外观", selection: $draft.appearance) {
                ForEach(Preferences.Appearance.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented)
            Picker("编译器", selection: $draft.compiler) {
                ForEach(installed, id: \.self) { Text($0) }
                if !installed.contains(draft.compiler) { Text(draft.compiler).tag(draft.compiler) }
            }
            Button("选择其他编译器…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = false
                panel.showsHiddenFiles = true
                if panel.runModal() == .OK, let url = panel.url { draft.compiler = url.path }
            }
            Picker("输入输出模式", selection: $draft.mode) {
                ForEach(InputMode.allCases, id: \.self) { Text($0.rawValue) }
            }
            Toggle("运行中采样局部变量", isOn: $draft.sampling)
            Text("调试使用 LLDB 和独立的 -g3 -O0 构建。采样会短暂暂停程序；请预填输入，或在逐行输入后发送 EOF 以启用采样。")
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("默认使用 Apple Clang。需要 GNU 扩展时可选择 Homebrew 的 g++。")
                .foregroundStyle(.secondary).font(.callout)
        }.formStyle(.grouped)
    }

    private var fontSettings: some View {
        Form {
            Picker("代码与输出字体", selection: $draft.fonts.family) {
                Text("系统等宽字体").tag("")
                ForEach(families, id: \.self) { Text($0) }
            }
            Text("int main() { return 42; }  // 示例")
                .font(Font(draft.fonts.native(draft.fonts.code)))
            sizePicker("界面", $draft.fonts.interface)
            sizePicker("代码和行号", $draft.fonts.code)
            sizePicker("运行输入与输出", $draft.fonts.console)
            sizePicker("问题与建议", $draft.fonts.issues)
            sizePicker("编译日志", $draft.fonts.log)
            sizePicker("调试变量", $draft.fonts.variables)
            Button("恢复默认字体") { draft.fonts = Preferences.Fonts() }
        }.formStyle(.grouped)
    }

    private func sizePicker(_ title: String, _ size: Binding<Double>) -> some View {
        Stepper(value: size, in: 8...24) {
            HStack { Text(title); Spacer(); Text("\(Int(size.wrappedValue)) pt").monospacedDigit() }
        }
    }

    private var templates: some View {
        HStack(spacing: 16) {
            VStack(spacing: 6) {
                List(draft.snippets.indices, id: \.self, selection: $selected) { index in
                    Text(draft.snippets[index].name).tag(index)
                }
                HStack {
                    Button {
                        var number = 1
                        while draft.snippets.contains(where: { $0.name == "/code\(number)" }) { number += 1 }
                        draft.snippets.append(Snippet(name: "/code\(number)", code: "${cursor}"))
                        selected = draft.snippets.count - 1
                    } label: { Image(systemName: "plus") }
                    Button {
                        let index = selected
                        selected = max(0, index - 1)
                        draft.snippets.remove(at: index)
                    } label: { Image(systemName: "minus") }.disabled(selected == 0)
                    Spacer()
                }
            }.frame(width: 144)
            if draft.snippets.indices.contains(selected) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        if selected == 0 { Text("新建文件时自动插入"); Spacer() }
                        else { TextField("指令名称", text: $draft.snippets[selected].name) }
                        Button("恢复当前默认") {
                            if selected == 0 { draft.snippets[0] = Snippet.defaults[0] }
                            else {
                                let name = draft.snippets[selected].name
                                draft.snippets[selected].code = Snippet.defaults.first { $0.name == name }?.code ?? ""
                            }
                        }
                    }
                    TextEditor(text: $draft.snippets[selected].code)
                        .font(.system(size: 13, design: .monospaced)).id(draft.snippets[selected].id)
                        .overlay { RoundedRectangle(cornerRadius: 4).stroke(.quaternary) }
                    Text("输入指令后按回车展开。用 ${cursor} 标记光标位置。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }.padding(14)
    }

    private func save() {
        do {
            try Snippet.validate(draft.snippets)
            guard FileManager.default.isExecutableFile(atPath: draft.compiler) else {
                throw MiniError("请选择可以执行的 C++ 编译器。")
            }
            workspace.preferences = draft
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
