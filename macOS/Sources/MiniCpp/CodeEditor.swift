import AppKit
import SwiftUI

struct EditorView: NSViewRepresentable {
    let editor: CodeEditor
    let title: String
    let font: NSFont
    let snippets: [Snippet]
    let editable: Bool

    func makeNSView(context: Context) -> CodeEditor { editor }

    func updateNSView(_ view: CodeEditor, context: Context) {
        if view.documentTitle != title { view.documentTitle = title }
        if view.text.font != font { view.setFont(font) }
        view.text.snippets = snippets
        if view.text.isEditable != editable { view.text.isEditable = editable }
    }
}

final class CodeEditor: NSView, NSTextViewDelegate {
    let text: CodeText
    private let scroll = NSScrollView()
    private let margin = LineGutter()
    private var gutterWidth: NSLayoutConstraint!
    private var highlightWork: DispatchWorkItem?
    private var offsets = [0]
    private var priorSelection = NSRange()
    var documentTitle = "" { didSet { updateTitle() } }
    var changed: (String) -> Void = { _ in }
    var moved: (Int, Int) -> Void = { _, _ in }
    var breakpointChanged: (Set<Int>) -> Void = { _ in }
    var breakpoints = Set<Int>() {
        didSet {
            margin.needsDisplay = true
            if breakpoints != oldValue { breakpointChanged(breakpoints) }
        }
    }
    var errors = Set<Int>() { didSet { redraw() } }
    var executionLine: Int? { didSet { redraw() } }
    var currentLine: Int { lineNumber(at: text.selectedRange().location) }

    init(code: String, caret: Int, font: NSFont) {
        let size = NSSize(width: 1_000_000, height: 10_000_000)
        let container = NSTextContainer(size: size)
        let layout = NSLayoutManager()
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        text = CodeText(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        super.init(frame: NSRect(x: 0, y: 0, width: 450, height: 400))
        text.editor = self
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.usesFindBar = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isAutomaticTextCompletionEnabled = false
        text.isGrammarCheckingEnabled = false
        text.isHorizontallyResizable = true
        text.isVerticallyResizable = true
        text.minSize = .zero
        text.maxSize = size
        text.autoresizingMask = [.width, .height]
        text.textContainerInset = NSSize(width: 12, height: 12)
        container.widthTracksTextView = false
        text.backgroundColor = .textBackgroundColor
        text.insertionPointColor = .controlAccentColor
        text.string = code
        text.setSelectedRange(NSRange(location: min(caret, code.utf16.count), length: 0))
        text.delegate = self
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = text
        margin.editor = self
        for view in [scroll, margin] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        gutterWidth = margin.widthAnchor.constraint(equalToConstant: 50)
        NSLayoutConstraint.activate([
            gutterWidth, margin.leadingAnchor.constraint(equalTo: leadingAnchor),
            margin.topAnchor.constraint(equalTo: topAnchor), margin.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: margin.trailingAnchor), scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(redraw),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        updateLines()
        setFont(font)
    }

    required init?(coder: NSCoder) { nil }

    func setFont(_ font: NSFont) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.tabStops = []
        paragraph.defaultTabInterval = ("    " as NSString).size(withAttributes: [.font: font]).width
        text.defaultParagraphStyle = paragraph
        text.font = font
        text.textStorage?.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.string.utf16.count))
        text.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
        resizeGutter()
        highlight()
        redraw()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTitle()
        focus()
    }

    private func updateTitle() {
        window?.title = "\(documentTitle) — Mini C++"
    }

    func focus() { window?.makeFirstResponder(text) }

    func find(replace: Bool) {
        focus()
        let sender = NSMenuItem()
        sender.tag = (replace ? NSTextFinder.Action.showReplaceInterface : .showFindInterface).rawValue
        text.performTextFinderAction(sender)
    }

    func jump(to line: Int, column: Int = 1) {
        guard offsets.indices.contains(line - 1) else { return }
        let start = offsets[line - 1]
        let end = line < offsets.count ? offsets[line] - 1 : text.string.utf16.count
        let position = min(end, start + max(0, column - 1))
        let range = NSRange(location: position, length: 0)
        text.setSelectedRange(range)
        text.scrollRangeToVisible(range)
        focus()
    }

    func toggleBreakpoint(_ line: Int) {
        guard offsets.indices.contains(line - 1) else { return }
        if !breakpoints.insert(line).inserted { breakpoints.remove(line) }
    }

    @objc private func redraw() {
        margin.needsDisplay = true
        text.needsDisplay = true
    }

    private func lineNumber(at position: Int) -> Int {
        var lower = 0
        var upper = offsets.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if offsets[middle] <= position { lower = middle + 1 } else { upper = middle }
        }
        return max(1, lower)
    }

    private func resizeGutter() {
        let digits = max(2, String(offsets.count).count)
        gutterWidth.constant = CGFloat(digits) * (text.font?.pointSize ?? 15) * 0.65 + 30
    }

    private func updateLines() {
        let oldCount = offsets.count
        let first = lineNumber(at: priorSelection.location)
        let last = lineNumber(at: NSMaxRange(priorSelection))
        let shiftFirst = priorSelection.location == offsets[first - 1] && priorSelection.length == 0
        offsets = [0]
        for (index, unit) in text.string.utf16.enumerated() where unit == 10 { offsets.append(index + 1) }
        let delta = offsets.count - oldCount
        if delta != 0 && !breakpoints.isEmpty {
            breakpoints = Set(breakpoints.compactMap { number in
                if number < first || (number == first && !shiftFirst) { return number }
                if number > first && number < last { return nil }
                let updated = number + delta
                return (1...offsets.count).contains(updated) ? updated : nil
            })
        }
        resizeGutter()
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        priorSelection = affectedCharRange
        return true
    }

    func textDidChange(_ notification: Notification) {
        updateLines()
        errors = []
        changed(text.string)
        updateCursor()
        highlightWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.highlight() }
        highlightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: work)
    }

    func textViewDidChangeSelection(_ notification: Notification) { updateCursor() }

    private func updateCursor() {
        let line = currentLine
        moved(line, text.selectedRange().location - offsets[line - 1] + 1)
        redraw()
    }

    func visibleLines(_ draw: (Int, NSRect) -> Void) {
        guard let layout = text.layoutManager, let container = text.textContainer else { return }
        let origin = text.textContainerOrigin
        let visible = text.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
        let start = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location
        let limit = text.string.utf16.count
        for index in (lineNumber(at: start) - 1)..<offsets.count {
            let offset = offsets[index]
            if offset > limit { break }
            var fragment = offset == limit ? layout.extraLineFragmentRect :
                layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: offset), effectiveRange: nil)
            if fragment.height == 0 { fragment.size.height = layout.defaultLineHeight(for: text.font ?? .systemFont(ofSize: 15)) }
            if fragment.minY > visible.maxY { break }
            fragment.origin.y += origin.y
            draw(index + 1, fragment)
        }
    }

    private static let syntax = try! NSRegularExpression(pattern: [
        #"//[^\n]*|/\*[\s\S]*?(?:\*/|\z)"#,
        #"^\h*#\h*\w+(?:\h*<[^>\n]*>)?"#,
        #""(?:\\.|[^"\\\n])*"?|'(?:\\.|[^'\\\n])*'?"#,
        #"\b(?:alignas|alignof|and|asm|auto|bool|break|case|catch|char|class|concept|const|constexpr|consteval|constinit|continue|decltype|default|delete|do|double|else|enum|explicit|extern|false|float|for|friend|if|inline|int|long|mutable|namespace|new|noexcept|not|nullptr|operator|or|private|protected|public|register|requires|return|short|signed|sizeof|static|static_assert|static_cast|struct|switch|template|this|throw|true|try|typedef|typename|union|unsigned|using|virtual|void|volatile|while|xor)\b"#,
        #"\b(?:0x[\da-fA-F]+|\d[\d']*(?:\.\d+)?(?:e[+-]?\d+)?)[uUlLfF]*\b"#,
        #"[+\-*/%&|^~!=<>?:;,.()\[\]{}]+"#
    ].map { "(\($0))" }.joined(separator: "|"), options: .anchorsMatchLines)

    private func highlight() {
        guard let layout = text.layoutManager, let font = text.font, !text.hasMarkedText() else { return }
        let content = text.string
        let range = NSRange(location: 0, length: content.utf16.count)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        layout.removeTemporaryAttribute(.font, forCharacterRange: range)
        let colors: [NSColor] = [.secondaryLabelColor, .systemGreen, .systemOrange, .systemPurple, .systemBlue, .systemRed]
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        Self.syntax.enumerateMatches(in: content, range: range) { match, _, _ in
            guard let match else { return }
            for index in colors.indices where match.range(at: index + 1).location != NSNotFound {
                layout.addTemporaryAttribute(.foregroundColor, value: colors[index], forCharacterRange: match.range)
                if index == 3 { layout.addTemporaryAttribute(.font, value: bold, forCharacterRange: match.range) }
            }
        }
    }
}

private final class LineGutter: NSView {
    weak var editor: CodeEditor?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let font = editor.text.font else { return }
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()
        let current = editor.currentLine
        editor.visibleLines { line, fragment in
            let center = convert(fragment, from: editor.text).midY
            let breakpoint = editor.breakpoints.contains(line)
            let executing = editor.executionLine == line
            let error = editor.errors.contains(line)
            let rect = NSRect(x: 5, y: center - fragment.height / 2, width: bounds.width - 10, height: fragment.height)
            if breakpoint || executing || error {
                (breakpoint ? NSColor.systemRed : executing ? .systemOrange : .systemRed.withAlphaComponent(0.14)).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            let label = "\(line)" as NSString
            let color: NSColor = breakpoint || executing ? .white : error ? .systemRed : line == current ? .controlAccentColor : .secondaryLabelColor
            let style: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let size = label.size(withAttributes: style)
            label.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: center - size.height / 2), withAttributes: style)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        let point = editor.text.convert(event.locationInWindow, from: nil)
        editor.visibleLines { line, fragment in
            if point.y >= fragment.minY && point.y < fragment.maxY { editor.toggleBreakpoint(line) }
        }
    }
}
