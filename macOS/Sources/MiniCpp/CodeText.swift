import AppKit

final class CodeText: NSTextView {
    weak var editor: CodeEditor?
    private let history = UndoManager()
    private let pairs = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'", "<": ">"]
    private var closers: [Int: String] = [:]
    var snippets = Snippet.defaults
    var variables: [DebugVariable] = []
    var zoom: (Double) -> Void = { _ in }
    override var undoManager: UndoManager? { history }

    @objc func undo(_ sender: Any?) {
        if isEditable { history.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if isEditable { history.redo() }
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)): return isEditable && history.canUndo
        case #selector(redo(_:)): return isEditable && history.canRedo
        default: return super.validateMenuItem(menuItem)
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let editor else { return }
        let current = editor.currentLine
        editor.visibleLines { line, fragment in
            let color: NSColor
            if line == editor.executionLine { color = .systemOrange.withAlphaComponent(0.17) }
            else if editor.errors.contains(line) { color = .systemRed.withAlphaComponent(0.10) }
            else if line == current { color = .controlAccentColor.withAlphaComponent(0.055) }
            else { return }
            color.setFill()
            NSRect(x: rect.minX, y: fragment.minY, width: rect.width, height: fragment.height).fill()
        }
        if string.isEmpty && isEditable {
            let hint = "输入 /main 并按回车，插入 C++ 框架" as NSString
            hint.draw(at: .init(x: textContainerOrigin.x + 8, y: textContainerOrigin.y),
                      withAttributes: [.foregroundColor: NSColor.placeholderTextColor,
                                       .font: font ?? NSFont.systemFont(ofSize: 15)])
        }
    }

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else { return false }
        if let replacementString {
            let delta = replacementString.utf16.count - affectedCharRange.length
            var updated = [Int: String]()
            for (offset, symbol) in closers {
                if offset < affectedCharRange.location { updated[offset] = symbol }
                else if offset >= NSMaxRange(affectedCharRange) { updated[offset + delta] = symbol }
            }
            closers = updated
        }
        return true
    }

    private func beforeCaret(_ position: Int) -> String {
        let text = string as NSString
        let start = text.lineRange(for: NSRange(location: position, length: 0)).location
        return text.substring(with: NSRange(location: start, length: position - start))
    }

    func replace(_ range: NSRange, with code: String, caret: Int, length: Int = 0) {
        guard isEditable, shouldChangeText(in: range, replacementString: code) else { return }
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: code, attributes: typingAttributes))
        didChangeText()
        let selection = NSRange(location: range.location + caret, length: length)
        setSelectedRange(selection)
        scrollRangeToVisible(selection)
    }

    override func insertText(_ value: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        let range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        guard let key = value as? String, !hasMarkedText(), key.utf16.count == 1,
              pairs[key] != nil || pairs.values.contains(key) else {
            if let code = value as? String, code.contains("\r") {
                super.insertText(code.normalizedLines, replacementRange: replacementRange)
            } else { super.insertText(value, replacementRange: replacementRange) }
            return
        }
        let position = range.location
        let code = string as NSString
        let before = beforeCaret(position)
        if range.length == 0 && closers[position] == key && position < code.length &&
            code.substring(with: .init(location: position, length: 1)) == key {
            closers[position] = nil
            setSelectedRange(NSRange(location: position + 1, length: 0))
            return
        }
        guard let close = pairs[key],
              key != "<" || before.matches(#"^\s*#\s*include(?:_next)?\s*$"#),
              key != "'" || before.last?.isNumber != true,
              !before.contains("//"), !before.hasSuffix("\\"),
              !before.matches(#"(^|[^\\])"([^"\\]|\\.)*$"#) else {
            super.insertText(value, replacementRange: replacementRange)
            return
        }
        let selected = code.substring(with: range)
        replace(range, with: key + selected + close, caret: 1, length: range.length)
        closers[position + range.length + 1] = close
    }

    override func deleteBackward(_ sender: Any?) {
        let range = selectedRange()
        let position = range.location
        if range.length == 0 && position > 0 && position < string.utf16.count, let closer = closers[position] {
            let pair = (string as NSString).substring(with: NSRange(location: position - 1, length: 2))
            if pair.last.map(String.init) == closer && pairs[String(pair.prefix(1))] == closer {
                replace(NSRange(location: position - 1, length: 2), with: "", caret: 0)
                return
            }
        }
        super.deleteBackward(sender)
    }

    override func insertNewline(_ sender: Any?) {
        let range = selectedRange()
        let before = beforeCaret(range.location)
        let code = string as NSString
        let atEnd = range.location == code.length || code.character(at: range.location) == 10
        if atEnd && range.length == 0, let snippet = snippets.dropFirst().first(where: { $0.name == before.trimmed }) {
            let expansion = snippet.expanded
            replace(NSRange(location: range.location - before.utf16.count, length: before.utf16.count),
                    with: expansion.text, caret: expansion.caret)
            return
        }
        let indentation = String(before.prefix { $0 == " " || $0 == "\t" })
        let opening = before.trimmed.hasSuffix("{")
        let first = "\n" + indentation + (opening ? "    " : "")
        let second = opening && range.location < code.length && code.character(at: range.location) == 125 ? "\n" + indentation : ""
        replace(range, with: first + second, caret: first.utf16.count)
    }

    override func insertTab(_ sender: Any?) {
        if selectedRange().length > 0 { indent(remove: false) }
        else { replace(selectedRange(), with: "    ", caret: 4) }
    }

    override func insertBacktab(_ sender: Any?) { indent(remove: true) }

    private func indent(remove: Bool) {
        let code = string as NSString
        var range = code.lineRange(for: selectedRange())
        if range.length > 0 && code.character(at: NSMaxRange(range) - 1) == 10 { range.length -= 1 }
        let lines = code.substring(with: range).components(separatedBy: "\n")
        let result = lines.map { line in
            if !remove { return "    " + line }
            return String(line.dropFirst(line.hasPrefix("\t") ? 1 : line.prefix(4).prefix { $0 == " " }.count))
        }.joined(separator: "\n")
        if selectedRange().length == 0 {
            let position = max(0, selectedRange().location - range.location + result.utf16.count - range.length)
            replace(range, with: result, caret: position)
        } else {
            replace(range, with: result, caret: 0, length: result.utf16.count)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) && event.scrollingDeltaY != 0 {
            zoom(event.scrollingDeltaY > 0 ? 1 : -1)
        } else { super.scrollWheel(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard !variables.isEmpty else { toolTip = nil; return }
        let position = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        guard position < string.utf16.count else { toolTip = nil; return }
        let range = selectionRange(forProposedRange: .init(location: position, length: 0), granularity: .selectByWord)
        let name = (string as NSString).substring(with: range)
        toolTip = variables.first { $0.name == name }.map { "\($0.type) \($0.name) = \($0.value)" }
    }
}
