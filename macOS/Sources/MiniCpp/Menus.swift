import AppKit

@MainActor
private final class CommandItem: NSMenuItem, NSMenuItemValidation {
    var handler: () -> Void = {}
    var canPerform: () -> Bool = { true }

    @objc func invoke(_ sender: Any?) {
        if canPerform() { handler() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { canPerform() }
}

@MainActor
private extension NSMenu {
    func section(_ title: String) -> NSMenu {
        let item = addItem(withTitle: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        return menu
    }

    func command(_ title: String, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command,
                 when enabled: @escaping () -> Bool = { true }, perform: @escaping () -> Void) {
        let item = CommandItem(title: title, action: #selector(CommandItem.invoke(_:)), keyEquivalent: key)
        item.target = item
        item.keyEquivalentModifierMask = flags
        item.handler = perform
        item.canPerform = enabled
        addItem(item)
    }

    func responder(_ title: String, _ selector: String, _ key: String, _ flags: NSEvent.ModifierFlags = .command) {
        let item = addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        item.keyEquivalentModifierMask = flags
    }
}

extension Application {
    func makeMenu() -> NSMenu {
        let model = workspace
        let idle = { !model.busy }
        let editable = { model.current !== model.owner }
        let debug = { !model.busy || model.phase == .paused }
        let main = NSMenu()
        let app = main.section("Mini C++")
        app.command("关于 Mini C++") { NSApp.orderFrontStandardAboutPanel(nil) }
        app.command("设置…", ",") { model.showSettings = true }
        app.addItem(.separator())
        app.responder("隐藏 Mini C++", "hide:", "h")
        app.responder("隐藏其他", "hideOtherApplications:", "h", [.option, .command])
        app.responder("全部显示", "unhideAllApplications:", "")
        app.addItem(.separator())
        app.responder("退出 Mini C++", "terminate:", "q")

        let file = main.section("文件")
        file.command("新建", "n") { model.newFile() }
        file.command("打开…", "o") { model.chooseFiles() }
        file.command("关闭标签页", "w") { model.close(model.current) }
        file.addItem(.separator())
        file.command("保存", "s", when: editable) { model.save(model.current) }
        file.command("另存为 UTF-8…", "s", [.command, .shift], when: editable) { model.save(model.current, asNew: true) }

        let edit = main.section("编辑")
        edit.responder("撤销", "undo:", "z")
        edit.responder("重做", "redo:", "z", [.command, .shift])
        edit.addItem(.separator())
        edit.responder("剪切", "cut:", "x")
        edit.responder("复制", "copy:", "c")
        edit.responder("粘贴", "paste:", "v")
        edit.responder("全选", "selectAll:", "a")
        edit.addItem(.separator())
        edit.command("查找…", "f") { model.current.editor.find(replace: false) }
        edit.command("替换…", "f", [.option, .command], when: editable) { model.current.editor.find(replace: true) }
        edit.command("格式化选区或全文", "\t", .control, when: idle) { model.perform(.format) }

        let view = main.section("视图")
        view.command("显示或隐藏底部面板", "j") { model.preferences.collapsed.toggle() }
        for panel in Panel.allCases {
            view.command(panel.rawValue) { model.reveal(panel) }
        }
        view.addItem(.separator())
        view.command("放大代码", "=") { model.current.editor.text.zoom(1) }
        view.command("缩小代码", "-") { model.current.editor.text.zoom(-1) }
        view.command("重置代码字号", "0") { model.preferences.fonts.code = 15 }

        func functionKey(_ number: Int) -> String { String(UnicodeScalar(0xf703 + number)!) }
        let run = main.section("运行")
        run.command("编译", functionKey(9), [], when: idle) { model.perform(.compile) }
        run.command("运行已有程序", functionKey(10), [], when: idle) { model.perform(.run) }
        run.command("编译并运行", functionKey(11), [], when: idle) { model.perform(.compileRun) }
        run.command("全部重新编译", functionKey(12), [], when: idle) { model.perform(.rebuild) }
        run.addItem(.separator())
        run.command("编译并运行", "r", when: idle) { model.perform(.compileRun) }
        run.command("编译当前文件", "b", when: idle) { model.perform(.compile) }
        run.command("停止任务", ".", when: { model.busy }) { model.stop() }

        let debugging = main.section("调试")
        debugging.command("切换断点", functionKey(2), []) {
            let editor = model.current.editor
            editor.toggleBreakpoint(editor.currentLine)
        }
        debugging.command("清除所有断点") { model.current.editor.breakpoints = [] }
        debugging.addItem(.separator())
        debugging.command("开始或继续", functionKey(5), [], when: debug) { model.perform(.debug) }
        debugging.command("单步", functionKey(8), [], when: { model.phase == .paused }) { model.debugger?.resume(step: true) }
        debugging.command("暂停", "p", [.control, .command], when: { model.phase == .debugging }) { model.debugger?.pause() }
        debugging.command("停止", functionKey(5), .shift, when: { model.busy }) { model.stop() }

        let windowMenu = main.section("窗口")
        windowMenu.responder("最小化", "performMiniaturize:", "m")
        windowMenu.responder("缩放", "performZoom:", "")
        NSApp.windowsMenu = windowMenu
        let help = main.section("帮助")
        help.command("Mini C++ 项目主页") { NSWorkspace.shared.open(URL(string: "https://github.com/SakuraEdge/MiniCpp")!) }
        help.command("查看发行版本…") { NSWorkspace.shared.open(URL(string: "https://github.com/SakuraEdge/MiniCpp/releases")!) }
        return main
    }
}
