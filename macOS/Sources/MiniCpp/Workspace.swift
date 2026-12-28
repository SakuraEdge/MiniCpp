import AppKit
import SwiftUI

struct Preferences: Codable {
    enum Appearance: String, Codable, CaseIterable {
        case system = "跟随系统", light = "浅色", dark = "深色"

        var theme: NSAppearance? {
            switch self {
            case .system: return nil
            case .light: return NSAppearance(named: .aqua)
            case .dark: return NSAppearance(named: .darkAqua)
            }
        }
    }

    var appearance = Appearance.system
    var compiler = BuildOptions.clang
    var standard = "14"
    var optimize = false
    var mode = InputMode.auto
    var sampling = false
    var collapsed = false
    var panelHeight = 210.0
    var fonts = Fonts()
    var snippets = Snippet.defaults

    struct Fonts: Codable {
        var family = ""
        var code = 15.0
        var interface = 13.0
        var console = 14.0
        var log = 12.0
        var issues = 13.0
        var variables = 12.0

        func native(_ size: CGFloat) -> NSFont {
            NSFont(name: family, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }

    static let key = "MiniCpp.preferences.v1"

    static func load(_ defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(Self.self, from: data),
              (try? Snippet.validate(settings.snippets)) != nil else { return Self() }
        return settings
    }
}

enum Panel: String, CaseIterable {
    case console = "运行输出", log = "编译日志", issues = "问题"

    var icon: String {
        switch self {
        case .console: return "terminal"
        case .log: return "list.bullet.rectangle"
        case .issues: return "exclamationmark.triangle"
        }
    }
}

@MainActor
final class Document: ObservableObject, Identifiable {
    let id = UUID()
    let editor: CodeEditor
    let number: Int
    @Published var source: SourceFile
    @Published var modified = false
    @Published var line = 1
    @Published var column = 1
    @Published var status = "就绪"
    @Published var log = ""
    @Published var issues = [Diagnostic]()
    @Published var input = ""
    @Published var nextLine = ""
    @Published var interactive = false
    @Published var page = OutputPage()
    @Published var stderr = false
    @Published var folded = true
    @Published var fileIO = false
    @Published var variables = [DebugVariable]()
    var files: SessionFiles?
    var title: String { source.url?.lastPathComponent ?? "未命名\(number)" }
    var code: String { editor.text.string }

    init(source: SourceFile, number: Int, preferences: Preferences) {
        self.source = source
        self.number = number
        let initial = source.url == nil ? preferences.snippets[0].expanded : (text: source.savedText, caret: 0)
        editor = CodeEditor(code: initial.text, caret: initial.caret, font: preferences.fonts.native(preferences.fonts.code))
        editor.text.snippets = preferences.snippets
        let prefix = (initial.text as NSString).substring(to: initial.caret)
        line = editor.currentLine
        column = (prefix.components(separatedBy: "\n").last?.utf16.count ?? 0) + 1
        editor.changed = { [weak self] content in
            guard let self else { return }
            self.modified = !content.utf8.elementsEqual(self.source.savedText.utf8)
            if !self.issues.isEmpty { self.issues = [] }
        }
        editor.moved = { [weak self] line, column in
            if self?.line != line { self?.line = line }
            if self?.column != column { self?.column = column }
        }
    }

    func readOutput(_ index: Int? = nil) {
        guard let files else { return }
        do {
            let result = try OutputPage(url: stderr ? files.error : files.output,
                                        page: index ?? page.index, folded: folded)
            if result != page { page = result }
        } catch {
            status = "读取输出失败：\(error.localizedDescription)"
        }
    }
}

@MainActor
final class Workspace: ObservableObject {
    enum Phase { case idle, building, running, formatting, launching, debugging, paused }
    enum Action { case compile, run, compileRun, rebuild, debug, format }

    private let defaults: UserDefaults
    @Published var preferences: Preferences {
        didSet {
            if oldValue.appearance != preferences.appearance { NSApp.appearance = preferences.appearance.theme }
            if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: Preferences.key) }
        }
    }
    @Published private(set) var documents: [Document]
    @Published private(set) var current: Document
    @Published var panel = Panel.console
    @Published var showSettings = false
    @Published var phase = Phase.idle
    @Published var owner: Document?
    var job: Job?
    var debugger: Debugger?
    var monitor: Timer?
    var nextSample = Date.distantFuture
    var busy: Bool { phase != .idle }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let settings = Preferences.load(defaults)
        preferences = settings
        let first = Document(source: SourceFile(), number: 1, preferences: settings)
        documents = [first]
        current = first
        connect(first)
    }

    private func connect(_ document: Document) {
        document.editor.text.zoom = { [weak self] delta in
            guard let self else { return }
            self.preferences.fonts.code = min(24, max(8, self.preferences.fonts.code + delta))
        }
        document.editor.breakpointChanged = { [weak self, weak document] lines in
            if self?.owner === document { self?.debugger?.setBreakpoints(lines) }
        }
    }

    func select(_ document: Document) {
        guard documents.contains(where: { $0 === document }) else { return }
        current = document
        document.editor.focus()
    }

    private func insert(_ source: SourceFile, replaceBlank: Bool = false) {
        let taken = Set(documents.filter { $0.source.url == nil }.map(\.number))
        let number = (1...(taken.count + 1)).first { !taken.contains($0) } ?? 1
        let document = Document(source: source, number: number, preferences: preferences)
        connect(document)
        if replaceBlank, documents.count == 1, current.source.url == nil, !current.modified,
           owner !== current, current.input.isEmpty, current.editor.breakpoints.isEmpty {
            documents = [document]
        } else {
            let index = documents.firstIndex { $0 === current } ?? -1
            documents.insert(document, at: index + 1)
        }
        select(document)
    }

    func newFile() { insert(SourceFile()) }

    func chooseFiles() {
        let dialog = NSOpenPanel()
        dialog.allowsMultipleSelection = true
        dialog.canChooseDirectories = false
        if dialog.runModal() == .OK { open(dialog.urls) }
    }

    func open(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            let canonical = url.standardizedFileURL.resolvingSymlinksInPath()
            if let existing = documents.first(where: { $0.source.url == canonical }) {
                select(existing)
                continue
            }
            do {
                insert(try SourceFile(url: canonical), replaceBlank: true)
            } catch { present(error) }
        }
    }

    @discardableResult
    func save(_ document: Document, asNew: Bool = false) -> Bool {
        guard owner !== document else { return false }
        var destination = document.source.url
        if asNew || destination == nil {
            let dialog = NSSavePanel()
            dialog.nameFieldStringValue = destination?.lastPathComponent ?? "\(document.title).cpp"
            dialog.directoryURL = destination?.deletingLastPathComponent()
            dialog.title = asNew ? "另存为 UTF-8" : "保存 C++ 源文件"
            guard dialog.runModal() == .OK, let url = dialog.url else { return false }
            destination = url.standardizedFileURL.resolvingSymlinksInPath()
        }
        guard let destination else { return false }
        if documents.contains(where: { $0 !== document && $0.source.url == destination }) {
            present(MiniError("该文件已在其他标签中打开，请选择不同的路径。"))
            return false
        }
        if document.source.hasConflict(at: destination) {
            let response = prompt("磁盘上的「\(document.title)」已更改或被删除。", "覆盖将使用当前编辑器中的内容。", ["覆盖", "取消"])
            guard response == .alertFirstButtonReturn else { return false }
        } else if !asNew && !document.modified && document.source.url != nil {
            return true
        }
        do {
            try document.source.write(document.code, to: destination, asUTF8: asNew)
            document.modified = false
            document.status = "已保存"
            return true
        } catch {
            present(error)
            return false
        }
    }

    func close(_ document: Document) {
        guard owner !== document else {
            present(MiniError("请先停止此文件的任务。"))
            return
        }
        guard confirmChanges(document), let index = documents.firstIndex(where: { $0 === document }) else { return }
        documents.remove(at: index)
        if documents.isEmpty { newFile() }
        else if current === document { select(documents[min(index, documents.count - 1)]) }
    }

    func canQuit() -> Bool {
        if busy {
            guard prompt("当前任务仍在进行", "退出会结束编译、运行或调试。", ["停止并退出", "取消"]) == .alertFirstButtonReturn else { return false }
            stop()
        }
        return documents.allSatisfy { confirmChanges($0) }
    }

    private func confirmChanges(_ document: Document) -> Bool {
        guard document.modified else { return true }
        select(document)
        let response = prompt("要保存对「\(document.title)」的更改吗？", "不保存将丢失本次修改。", ["保存", "取消", "不保存"])
        if response == .alertFirstButtonReturn { return save(document) }
        return response == .alertThirdButtonReturn
    }

    private func prompt(_ title: String, _ detail: String, _ buttons: [String]) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        for name in buttons { alert.addButton(withTitle: name) }
        alert.buttons[1].keyEquivalent = "\u{1b}"
        return alert.runModal()
    }

    private func present(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Mini C++"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    func reveal(_ panel: Panel) {
        self.panel = panel
        if preferences.collapsed { preferences.collapsed = false }
    }

    func locate(_ issue: Diagnostic, original: Bool = false) {
        guard issue.line > 0 else { reveal(.log); return }
        if current.source.url?.path != issue.file.path { open([issue.file]) }
        guard current.source.url?.path == issue.file.path else { return }
        current.editor.jump(to: original ? issue.line : issue.hintLine, column: original ? issue.column : issue.hintColumn)
    }
}
