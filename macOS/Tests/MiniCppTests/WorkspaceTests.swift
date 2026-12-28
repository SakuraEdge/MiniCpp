import AppKit
import SwiftUI
import Testing
@testable import MiniCpp

@MainActor
@Suite(.serialized)
struct WorkspaceTests {
    private func model() -> Workspace {
        _ = NSApplication.shared
        return Workspace(defaults: UserDefaults(suiteName: "MiniCpp.Tests.\(UUID().uuidString)")!)
    }

    @Test func tabsAndEditing() throws {
        let workspace = model()
        let first = workspace.current
        workspace.newFile()
        let second = workspace.current
        workspace.select(first)
        workspace.newFile()
        #expect(workspace.documents.map(\.title) == ["未命名1", "未命名3", "未命名2"])
        workspace.close(second)
        workspace.newFile()
        #expect(workspace.current.title == "未命名2")
        let editor = workspace.current.editor
        let text = editor.text
        func enter(_ code: String) {
            text.insertText(code, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        enter("(")
        #expect(text.string == "()")
        #expect(text.font?.pointSize == CGFloat(workspace.preferences.fonts.code))
        enter(")")
        #expect(text.selectedRange().location == 2)
        text.selectAll(nil)
        enter("/main")
        text.insertNewline(nil)
        #expect(text.string == Snippet.defaults[1].expanded.text)
        #expect(text.selectedRange().location == Snippet.defaults[1].expanded.caret)
        #expect(workspace.current.modified)
        #expect(editor.currentLine == 4)
        editor.toggleBreakpoint(4)
        editor.jump(to: 1)
        enter("// 中文😀\n")
        #expect(editor.breakpoints == [5])
        workspace.select(first)
        #expect(first.code == "")
        #expect(!first.modified)
        #expect(text.string.hasPrefix("// 中文😀"))
    }

    @Test func menuAndPreferences() throws {
        _ = NSApplication.shared
        let application = Application()
        let menu = application.makeMenu()
        let file = try #require(menu.item(withTitle: "文件")?.submenu)
        let index = file.indexOfItem(withTitle: "新建")
        try #require(index >= 0)
        file.performActionForItem(at: index)
        #expect(application.workspace.documents.count == 2)
        let suite = "MiniCpp.Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = Workspace(defaults: defaults)
        workspace.preferences.snippets[0].code = "😀\n${cursor}return 0;"
        workspace.preferences.fonts.code = 20
        workspace.preferences.optimize = true
        let restored = Workspace(defaults: defaults)
        #expect(restored.current.code == "😀\nreturn 0;")
        #expect(restored.current.editor.text.selectedRange().location == 3)
        #expect(restored.current.editor.text.font?.pointSize == 20)
        #expect(restored.preferences.optimize)
    }

    @Test func interactiveDebug() async throws {
        let workspace = model()
        let files = try SessionFiles()
        let file = files.directory.appendingPathComponent("输入测试.cpp")
        try """
        #include <cstdio>
        int main() {
            int value = 0;
            scanf("%d", &value);
            value *= 2;
            printf("%d\\n", value);
            return 0;
        }
        """.write(to: file, atomically: true, encoding: .utf8)
        workspace.open([file])
        let document = workspace.current
        defer { workspace.stop() }
        await workspace.perform(.debug)?.value
        for _ in 0..<200 where workspace.busy && workspace.phase != .paused {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(workspace.phase == .paused, "\(document.log)")
        #expect(document.editor.executionLine != nil)
        #expect(document.interactive)
        document.editor.toggleBreakpoint(5)
        workspace.perform(.debug)
        document.nextLine = "21"
        workspace.send(eof: false)
        workspace.send(eof: true)
        for _ in 0..<200 where workspace.busy && workspace.phase != .paused {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(workspace.phase == .paused, "\(document.log)")
        #expect(document.editor.executionLine == 5)
        #expect(document.variables.first { $0.name == "value" }?.value == "21")
        workspace.perform(.debug)
        for _ in 0..<200 where workspace.busy { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!workspace.busy, "\(document.log)")
        #expect(document.page.text == "42\n")
        #expect(document.editor.executionLine == nil)
    }

    @Test func samplePauseAndStop() async throws {
        _ = NSApplication.shared
        let suite = "MiniCpp.Tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let workspace = Workspace(defaults: defaults)
        workspace.preferences.sampling = true
        let files = try SessionFiles()
        let file = files.directory.appendingPathComponent("pause.cpp")
        try """
        #include <cstdio>
        #include <unistd.h>
        int main() {
            int value = 42;
            puts("ready");
            fflush(stdout);
            for (int iteration = 0; iteration < 1000; ++iteration) usleep(10000);
            return value;
        }
        """.write(to: file, atomically: true, encoding: .utf8)
        workspace.open([file])
        let document = workspace.current
        defer { workspace.stop() }
        await workspace.perform(.debug)?.value
        for _ in 0..<200 where workspace.busy && workspace.phase != .paused {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(workspace.phase == .paused, "\(document.log)")
        workspace.perform(.debug)
        for _ in 0..<100 where document.page.text.isEmpty && workspace.busy {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(document.page.text == "ready\n", "\(document.log)")
        try #require(document.interactive)
        workspace.send(eof: true)
        for _ in 0..<100 where document.variables.first(where: { $0.name == "value" })?.value != "42" && workspace.busy {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(document.variables.first { $0.name == "value" }?.value == "42")
        try #require(workspace.phase == .debugging, "\(document.log)")
        workspace.debugger?.pause()
        for _ in 0..<100 where workspace.busy && workspace.phase != .paused {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(workspace.phase == .paused, "\(document.log)")
        #expect(document.editor.executionLine == 7)
        workspace.stop()
        #expect(!workspace.busy)
        #expect(document.status == "已停止")
        #expect(document.variables.isEmpty)
        #expect(document.editor.text.isEditable)
    }

    @Test func windowAndBuild() async throws {
        let workspace = model()
        let files = try SessionFiles()
        let file = files.directory.appendingPathComponent("main.cpp")
        try """
        #include <iostream>
        using namespace std;

        // 读入两个整数，输出它们的和
        int main() {
            int left, right;
            cin >> left >> right;
            cout << left + right << endl;
            return 0;
        }
        """.write(to: file, atomically: true, encoding: .utf8)
        workspace.open([file, file])
        #expect(workspace.documents.count == 1)
        let document = workspace.current
        let view = NSHostingView(rootView: WorkspaceView(workspace: workspace))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        #expect(document.editor.window === window)
        #expect(window.title == "main.cpp — Mini C++")
        #expect(window.firstResponder === document.editor.text)
        #expect(document.editor.bounds.width > 1000)
        #expect(document.editor.text.bounds.height > 200)
        document.editor.jump(to: 7, column: 5)
        document.editor.toggleBreakpoint(7)
        document.input = "19 23\n"
        let build = try #require(workspace.perform(.compileRun))
        #expect(workspace.perform(.compile) == nil)
        await build.value
        #expect(document.page.text == "42\n", "\(document.log)")
        #expect(document.status.contains("退出码 0"))
        #expect(document.editor.text.isEditable)
        try await snapshot(view, named: "editor")
        workspace.newFile()
        try await Task.sleep(for: .milliseconds(80))
        #expect(workspace.current.editor.window === window)
        #expect(window.title == "未命名1 — Mini C++")
        #expect(window.firstResponder === workspace.current.editor.text)
        #expect(document.editor.window == nil)
        let draft = workspace.current.editor.text
        draft.insertText("abc", replacementRange: .init(location: 0, length: 0))
        draft.breakUndoCoalescing()
        try await Task.sleep(for: .milliseconds(50))
        #expect(draft.undoManager?.canUndo == true)
        #expect(draft.tryToPerform(NSSelectorFromString("undo:"), with: nil))
        #expect(draft.string.isEmpty)
        #expect(draft.tryToPerform(NSSelectorFromString("redo:"), with: nil))
        #expect(draft.string == "abc")
        workspace.select(document)
        try await Task.sleep(for: .milliseconds(80))
        #expect(document.page.text == "42\n")
        #expect(document.editor.window === window)
        #expect(window.title == "main.cpp — Mini C++")
        #expect(document.editor.text.undoManager?.canUndo == false)
        #expect(document.editor.currentLine == 7)
        let text = document.editor.text
        let range = (text.string as NSString).range(of: "return 0;")
        text.replace(range, with: "return 0", caret: 8)
        #expect(document.modified)
        await workspace.perform(.compileRun)?.value
        #expect(workspace.panel == .issues)
        #expect(!document.modified)
        #expect(document.editor.errors == [9])
        #expect(document.issues.first?.hint.contains("分号") == true)
        #expect(try String(contentsOf: file) == document.code)
        window.setContentSize(.init(width: 700, height: 580))
        window.appearance = NSAppearance(named: .darkAqua)
        try await snapshot(view, named: "errors")
        #expect(document.editor.bounds.width <= 700)
        text.replace(.init(location: range.location + 8, length: 0), with: ";", caret: 1)
        #expect(document.editor.errors.isEmpty)
        #expect(document.issues.isEmpty)
        document.input = ""
        let run = try #require(workspace.perform(.run))
        for _ in 0..<100 where !document.interactive { try await Task.sleep(for: .milliseconds(20)) }
        guard document.interactive else {
            workspace.stop()
            Issue.record("运行未进入交互状态")
            return
        }
        document.nextLine = "11 22"
        workspace.send(eof: false)
        workspace.send(eof: true)
        await run.value
        #expect(document.input == "11 22\n")
        #expect(document.page.text == "33\n")
        #expect(document.modified)
        document.input = ""
        let waiting = try #require(workspace.perform(.run))
        try await Task.sleep(for: .milliseconds(150))
        workspace.stop()
        await waiting.value
        #expect(!workspace.busy)
        #expect(document.status == "已停止")
    }

    private func snapshot(_ view: NSView, named name: String) async throws {
        try await Task.sleep(for: .milliseconds(150))
        guard let directory = ProcessInfo.processInfo.environment["MINICPP_SNAPSHOTS"] else { return }
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = try #require(bitmap.representation(using: .png, properties: [:]))
        try image.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }
}
