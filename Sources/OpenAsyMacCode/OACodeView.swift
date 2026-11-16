import AppKit
import SwiftUI
import CodeEditTextView
import OpenAsyMacTheme

/// Code editor: a wrapper around CodeEditTextView (MIT; its own layout engine instead of TextKit 2, fast on large
/// texts). Line numbers, a syntax colouring hook (the app brings its own tokenizer), error underlines and a completion
/// list. Text, selection and focus are driven from outside with `OACodeController`.
public struct OACodeToken: Sendable {
    /// `type`, `reference`, `doc`, `meta`: for schema languages (OpenAsy Schema); the colours come from OAMacSyntax
    public enum Style: Sendable { case keyword, identifier, string, number, comment, op, quoted, parameter, type, reference, doc, meta }
    public var range: NSRange
    public var style: Style
    public init(_ range: NSRange, _ style: Style) { self.range = range; self.style = style }
}

/// Diagnostic (error, warning, info): a dotted underline in the text, a mark in the gutter
public struct OACodeDiagnostic: Hashable, Sendable {
    public enum Severity: Int, Sendable, Comparable {
        case info, warning, error
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }
    public var range: NSRange
    public var severity: Severity
    /// The line (from 1) the gutter mark goes on; by default the line where the range starts
    public var line: Int?
    public init(_ range: NSRange, _ severity: Severity, line: Int? = nil) { self.range = range; self.severity = severity; self.line = line }
}

/// Line highlight: the code of what is selected in another view (`selection`) or a line written from outside (`added`,
/// briefly)
public struct OACodeHighlight: Hashable, Sendable {
    public enum Kind: Sendable { case selection, added }
    public var range: NSRange
    public var kind: Kind
    public init(_ range: NSRange, _ kind: Kind) { self.range = range; self.kind = kind }
}

public struct OACompletion: Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable { case column = "C", table = "T", keyword = "K", function = "F", schema = "S" }
    public var id: String { kind.rawValue + text + detail }
    public var text: String
    public var detail: String
    public var kind: Kind
    public init(_ text: String, detail: String = "", kind: Kind) { self.text = text; self.detail = detail; self.kind = kind }
}

@MainActor
public final class OACodeController: ObservableObject {
    weak var textView: TextView?
    public init() {}
    public var text: String { textView?.string ?? "" }
    public var selectedRange: NSRange { textView?.selectionManager.textSelections.first?.range ?? NSRange(location: 0, length: 0) }
    public func select(_ r: NSRange) {
        textView?.selectionManager.setSelectedRange(r)
        textView?.scrollSelectionToVisible()
    }
    public func focus() { if let tv = textView { tv.window?.makeFirstResponder(tv) } }
    /// Scrolls a range into view (the cursor stays where it is)
    public func reveal(_ r: NSRange) {
        guard let tv = textView, NSMaxRange(r) <= (tv.string as NSString).length else { return }
        tv.scrollToRange(r, center: true)
    }
    /// Whether the editor has focus
    public var isFocused: Bool { textView.map { $0.window?.firstResponder === $0 } ?? false }
    public func insert(_ s: String) {
        guard let tv = textView else { return }
        tv.replaceCharacters(in: selectedRange, with: s)
    }
    public func replaceAll(_ s: String) {
        guard let tv = textView else { return }
        tv.replaceCharacters(in: NSRange(location: 0, length: (tv.string as NSString).length), with: s)
    }
    /// Comments or uncomments the selected lines (⌘/)
    public func toggleComment(prefix: String = "-- ") {
        guard let tv = textView else { return }
        let ns = tv.string as NSString
        let lines = ns.lineRange(for: selectedRange)
        let block = ns.substring(with: lines)
        let parts = block.components(separatedBy: "\n")
        let allCommented = parts.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix.trimmingCharacters(in: .whitespaces)) }
        let out = parts.enumerated().map { i, l -> String in
            if l.isEmpty && i == parts.count - 1 { return l }
            if allCommented {
                if let r = l.range(of: prefix) { return l.replacingCharacters(in: r, with: "") }
                if let r = l.range(of: prefix.trimmingCharacters(in: .whitespaces)) { return l.replacingCharacters(in: r, with: "") }
                return l
            }
            return prefix + l
        }.joined(separator: "\n")
        tv.replaceCharacters(in: lines, with: out)
    }
}

public struct OACodeView: NSViewRepresentable {
    @Binding var text: String
    let controller: OACodeController
    let fontSize: CGFloat
    let highlight: (String) -> [OACodeToken]
    let complete: ((String, Int) -> (items: [OACompletion], replace: NSRange))?
    /// Error position (UTF-16 range): underlined
    let errorRange: NSRange?
    let onCursor: ((Int, Int) -> Void)?
    let accessibilityLabel: String
    /// Diagnostics (underlined ranges plus gutter marks)
    let diagnostics: [OACodeDiagnostic]
    /// Line highlights
    let highlights: [OACodeHighlight]
    /// The editor's own undo stack. When off, ⌘Z belongs to the app (when the text also changes from outside: one
    /// history).
    let undoable: Bool
    /// When the cursor position (UTF-16) changes
    let onSelection: ((Int) -> Void)?

    public init(text: Binding<String>, controller: OACodeController, fontSize: CGFloat = 12.5, errorRange: NSRange? = nil,
                diagnostics: [OACodeDiagnostic] = [], highlights: [OACodeHighlight] = [], undoable: Bool = true,
                accessibilityLabel: String, highlight: @escaping (String) -> [OACodeToken],
                complete: ((String, Int) -> (items: [OACompletion], replace: NSRange))? = nil, onCursor: ((Int, Int) -> Void)? = nil,
                onSelection: ((Int) -> Void)? = nil) {
        _text = text; self.controller = controller; self.fontSize = fontSize; self.errorRange = errorRange
        self.diagnostics = diagnostics; self.highlights = highlights; self.undoable = undoable; self.onSelection = onSelection
        self.accessibilityLabel = accessibilityLabel; self.highlight = highlight; self.complete = complete; self.onCursor = onCursor
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Line (from 1) to its most severe diagnostic
    static func marks(_ list: [OACodeDiagnostic], _ text: String) -> [Int: OACodeDiagnostic.Severity] {
        guard !list.isEmpty else { return [:] }
        let ns = text as NSString
        var out: [Int: OACodeDiagnostic.Severity] = [:]
        for d in list {
            let line = d.line ?? (ns.substring(to: min(d.range.location, ns.length)).components(separatedBy: "\n").count)
            if let cur = out[line], cur >= d.severity { continue }
            out[line] = d.severity
        }
        return out
    }

    public func makeNSView(context: Context) -> OACodeContainer {
        let t = OAMacTheme.current
        let tv = TextView(string: text, font: OAMacFont.nsMono(fontSize), textColor: t.nsText, lineHeightMultiplier: 1.35,
                          wrapLines: false, isEditable: true, letterSpacing: 1.0, useSystemCursor: true, delegate: context.coordinator)
        tv.selectionManager.insertionPointColor = t.nsAccent
        tv.selectionManager.selectionBackgroundColor = t.nsAccentBg
        tv.selectionManager.selectedLineBackgroundColor = t.nsHover
        tv.selectionManager.highlightSelectedLine = true
        tv.allowsUndo = undoable
        tv.setAccessibilityLabel(accessibilityLabel)
        tv.setAccessibilityRole(.textArea)
        controller.textView = tv
        let box = OACodeContainer(textView: tv)
        context.coordinator.container = box
        box.gutter.marks = Self.marks(diagnostics, text)
        context.coordinator.rehighlight()
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.selectionChanged(_:)),
                                               name: TextSelectionManager.selectionChangedNotification, object: tv.selectionManager)
        return box
    }

    public func updateNSView(_ box: OACodeContainer, context: Context) {
        context.coordinator.parent = self
        let tv = box.textView
        if tv.string != text {
            // A change from outside (diagram, undo): only the changed range is replaced; scrolling and the cursor stay
            let old = tv.string as NSString, new = text as NSString
            let n = min(old.length, new.length)
            var a = 0
            while a < n, old.character(at: a) == new.character(at: a) { a += 1 }
            var b = 0
            while b < n - a, old.character(at: old.length - 1 - b) == new.character(at: new.length - 1 - b) { b += 1 }
            context.coordinator.applyingExternal = true
            tv.replaceCharacters(in: NSRange(location: a, length: old.length - a - b), with: new.substring(with: NSRange(location: a, length: new.length - a - b)))
            context.coordinator.applyingExternal = false
            context.coordinator.rehighlight()
            context.coordinator.applyHighlights()
        }
        if context.coordinator.lastError != errorRange || context.coordinator.lastDiagnostics != diagnostics {
            context.coordinator.lastError = errorRange
            context.coordinator.lastDiagnostics = diagnostics
            box.gutter.marks = Self.marks(diagnostics, text)
            box.gutter.needsDisplay = true
            context.coordinator.rehighlight()
        }
        if context.coordinator.lastHighlights != highlights {
            context.coordinator.lastHighlights = highlights
            context.coordinator.applyHighlights()
        }
        tv.allowsUndo = undoable
        if tv.font.pointSize != fontSize { tv.font = OAMacFont.nsMono(fontSize); box.gutter.needsDisplay = true }
        box.applyTheme()
    }

    @MainActor
    public final class Coordinator: NSObject, TextViewDelegate {
        var parent: OACodeView
        weak var container: OACodeContainer?
        var lastError: NSRange?
        var lastDiagnostics: [OACodeDiagnostic] = []
        var lastHighlights: [OACodeHighlight] = []
        var applyingExternal = false
        var popup: OACompletionPopup?
        var monitor: Any?
        var pending: DispatchWorkItem?

        init(_ p: OACodeView) { parent = p }

        nonisolated public func textView(_ textView: TextView, didReplaceContentsIn range: NSRange, with string: String) {
            MainActor.assumeIsolated {
                parent.text = textView.string
                pending?.cancel()
                let w = DispatchWorkItem { [weak self] in self?.rehighlight() }
                pending = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
                container?.gutter.needsDisplay = true
                if applyingExternal { return }
                // Completion while typing: a letter or a dot
                if let c = string.last, string.count == 1, c.isLetter || c == "." || c == "_" { showCompletions() } else if popup != nil, string.count != 1 || !(string.last?.isLetter ?? false) { hidePopup() }
            }
        }

        func rehighlight() {
            guard let tv = container?.textView, let storage = tv.textStorage else { return }
            let t = OAMacTheme.current
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes([.font: tv.font, .foregroundColor: t.nsText], range: full)
            for tok in parent.highlight(tv.string) where NSMaxRange(tok.range) <= storage.length {
                let color: NSColor = switch tok.style {
                case .keyword: t.nsAccentText
                case .string: t.nsWarn
                case .number: t.nsOk
                case .comment: t.nsMuted
                case .quoted, .identifier: t.nsText
                case .op: t.nsText2
                case .parameter: t.nsDanger
                case .type: t.nsSynType
                case .reference: t.nsSynReference
                case .doc: t.nsSynComment
                case .meta: t.nsSynType
                }
                var attrs: [NSAttributedString.Key: Any] = [.foregroundColor: color]
                if tok.style == .keyword { attrs[.font] = OAMacFont.nsMono(tv.font.pointSize, .medium) }
                if tok.style == .comment || tok.style == .meta { attrs[.font] = NSFontManager.shared.convert(tv.font, toHaveTrait: .italicFontMask) }
                storage.addAttributes(attrs, range: tok.range)
            }
            var marks = parent.diagnostics
            if let e = parent.errorRange { marks.append(OACodeDiagnostic(e, .error)) }
            for d in marks.sorted(by: { $0.severity < $1.severity }) where NSMaxRange(d.range) <= storage.length {
                let c: NSColor = switch d.severity { case .error: t.nsDanger; case .warning: t.nsWarn; case .info: t.nsAccentText }
                // An empty range (a missing word at the end of a line): the character before it is marked
                var r = d.range
                if r.length == 0 { r = r.location > 0 ? NSRange(location: r.location - 1, length: 1) : NSRange(location: 0, length: min(1, storage.length)) }
                storage.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue | NSUnderlineStyle.patternDot.rawValue, .underlineColor: c], range: r)
            }
            storage.endEditing()
            tv.layoutManager.invalidateLayoutForRange(full)
            tv.needsDisplay = true
        }

        /// Line highlights (CodeEditTextView highlight layers; a transparent background in front of the text)
        func applyHighlights() {
            guard let tv = container?.textView, let em = tv.emphasisManager else { return }
            let t = OAMacTheme.current
            let len = (tv.string as NSString).length
            let list = parent.highlights.filter { NSMaxRange($0.range) <= len && $0.range.length > 0 }.map { h -> Emphasis in
                let c = (h.kind == .added ? t.nsOk : t.nsAccent).withAlphaComponent(0.16)
                return Emphasis(range: h.range, style: .outline(color: c, fill: true))
            }
            em.replaceEmphases(list, for: "oa.highlights")
        }

        @objc func selectionChanged(_ n: Notification) {
            guard let tv = container?.textView else { return }
            let loc = tv.selectionManager.textSelections.first?.range.location ?? 0
            if !applyingExternal { parent.onSelection?(loc) }
            let ns = tv.string as NSString
            let before = ns.substring(to: min(loc, ns.length))
            let line = before.components(separatedBy: "\n").count
            let col = (before.components(separatedBy: "\n").last?.utf16.count ?? 0) + 1
            parent.onCursor?(line, col)
        }

        // MARK: Completion

        func showCompletions() {
            guard let complete = parent.complete, let tv = container?.textView,
                  let loc = tv.selectionManager.textSelections.first?.range.location else { return }
            let r = complete(tv.string, loc)
            guard !r.items.isEmpty, let rect = tv.layoutManager.rectForOffset(loc) else { hidePopup(); return }
            let p = popup ?? OACompletionPopup()
            popup = p
            p.show(items: r.items, replace: r.replace, at: tv.convert(NSPoint(x: rect.minX, y: rect.maxY + 2), to: nil), in: tv.window) { [weak self] item, range in
                self?.accept(item, range)
            }
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                    guard let self, let p = self.popup, p.isVisible else { return e }
                    switch e.keyCode {
                    case 125: p.move(1); return nil          // ↓
                    case 126: p.move(-1); return nil         // ↑
                    case 36, 48: p.acceptCurrent(); return nil // Return, Tab
                    case 53: self.hidePopup(); return nil    // Esc
                    default: return e
                    }
                }
            }
        }

        func accept(_ item: OACompletion, _ range: NSRange) {
            guard let tv = container?.textView else { return }
            hidePopup()
            tv.replaceCharacters(in: range, with: item.text)
        }

        func hidePopup() {
            popup?.hide()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        }
    }
}

/// Editor plus the line number gutter
public final class OACodeContainer: NSView {
    let textView: TextView
    let scroll = NSScrollView()
    let gutter: OAGutterView

    init(textView: TextView) {
        self.textView = textView
        gutter = OAGutterView(textView: textView)
        super.init(frame: .zero)
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(gutter)
        addSubview(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        applyTheme()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc func scrolled() { gutter.needsDisplay = true }

    func applyTheme() {
        let t = OAMacTheme.current
        scroll.backgroundColor = t.nsPanel2
        textView.textColor = t.nsText
        textView.selectionManager.insertionPointColor = t.nsAccent
        gutter.needsDisplay = true
    }

    override public func layout() {
        super.layout()
        let gw: CGFloat = 46
        gutter.frame = NSRect(x: 0, y: 0, width: gw, height: bounds.height)
        scroll.frame = NSRect(x: gw, y: 0, width: bounds.width - gw, height: bounds.height)
        textView.updateFrameIfNeeded()
    }
}

final class OAGutterView: NSView {
    weak var textView: TextView?
    /// Line (from 1) to its mark (error a red dot, warning a yellow diamond, info a ring)
    var marks: [Int: OACodeDiagnostic.Severity] = [:]
    init(textView: TextView) { self.textView = textView; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let t = OAMacTheme.current
        t.nsPanel2.setFill()
        bounds.fill()
        guard let tv = textView, let scroll = tv.enclosingScrollView else { return }
        let visible = scroll.documentVisibleRect
        let caret = tv.selectionManager.textSelections.first?.range.location ?? -1
        let attrs: [NSAttributedString.Key: Any] = [.font: OAMacFont.nsMono(max(9, tv.font.pointSize - 1.5)), .foregroundColor: t.nsMuted]
        let attrsOn: [NSAttributedString.Key: Any] = [.font: OAMacFont.nsMono(max(9, tv.font.pointSize - 1.5)), .foregroundColor: t.nsText2]
        var y = max(0, visible.minY)
        var guardCount = 0
        while y <= visible.maxY, let line = tv.layoutManager.textLineForPosition(y), guardCount < 2000 {
            guardCount += 1
            let on = caret >= line.range.location && caret <= NSMaxRange(line.range)
            let s = NSAttributedString(string: "\(line.index + 1)", attributes: on ? attrsOn : attrs)
            let size = s.size()
            let ly = line.yPos - visible.minY
            s.draw(at: NSPoint(x: bounds.width - size.width - 10, y: ly + (line.height - size.height) / 2))
            if let m = marks[line.index + 1] {
                let c = NSPoint(x: 7, y: ly + line.height / 2)
                switch m {
                case .error:
                    t.nsDanger.setFill()
                    NSBezierPath(ovalIn: NSRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)).fill()
                case .warning:
                    t.nsWarn.setFill()
                    let p = NSBezierPath()
                    p.move(to: NSPoint(x: c.x, y: c.y - 4)); p.line(to: NSPoint(x: c.x + 4, y: c.y)); p.line(to: NSPoint(x: c.x, y: c.y + 4)); p.line(to: NSPoint(x: c.x - 4, y: c.y)); p.close()
                    p.fill()
                case .info:
                    t.nsText2.setStroke()
                    let p = NSBezierPath(ovalIn: NSRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6))
                    p.lineWidth = 1.3
                    p.stroke()
                }
            }
            y = line.yPos + max(line.height, 1)
        }
    }
}

/// Completion list (a small panel attached to the window)
@MainActor
final class OACompletionPopup: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let panel: NSPanel
    private let table = NSTableView()
    private var items: [OACompletion] = []
    private var replace = NSRange()
    private var onAccept: ((OACompletion, NSRange) -> Void)?
    var isVisible: Bool { panel.isVisible }

    override init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 180), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        super.init()
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let col = NSTableColumn(identifier: .init("c"))
        col.width = 330
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClick)
        table.setAccessibilityLabel("Completions")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 8
        scroll.layer?.borderWidth = 1
        panel.contentView = scroll
    }

    func show(items: [OACompletion], replace: NSRange, at windowPoint: NSPoint, in window: NSWindow?, onAccept: @escaping (OACompletion, NSRange) -> Void) {
        guard let window else { return }
        self.items = Array(items.prefix(60)); self.replace = replace; self.onAccept = onAccept
        let t = OAMacTheme.current
        table.backgroundColor = t.nsPanel
        (panel.contentView as? NSScrollView)?.layer?.borderColor = t.nsBorder2.cgColor
        (panel.contentView as? NSScrollView)?.backgroundColor = t.nsPanel
        table.reloadData()
        table.selectRowIndexes([0], byExtendingSelection: false)
        let h = min(CGFloat(self.items.count) * 22 + 4, 220)
        let screenPoint = window.convertPoint(toScreen: windowPoint)
        panel.setFrame(NSRect(x: screenPoint.x, y: screenPoint.y - h, width: 340, height: h), display: true)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hide() {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    func move(_ d: Int) {
        let r = max(0, min(items.count - 1, table.selectedRow + d))
        table.selectRowIndexes([r], byExtendingSelection: false)
        table.scrollRowToVisible(r)
    }

    func acceptCurrent() {
        let r = table.selectedRow
        guard r >= 0, r < items.count else { hide(); return }
        onAccept?(items[r], replace)
    }

    @objc func doubleClick() { acceptCurrent() }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let t = OAMacTheme.current
        let it = items[row]
        let f = NSTextField(labelWithString: "")
        let s = NSMutableAttributedString(string: " \(it.kind.rawValue)  ", attributes: [.font: OAMacFont.nsMono(10.5, .medium), .foregroundColor: t.nsAccentText])
        s.append(NSAttributedString(string: it.text, attributes: [.font: OAMacFont.nsMono(12.5), .foregroundColor: t.nsText]))
        if !it.detail.isEmpty { s.append(NSAttributedString(string: "   " + it.detail, attributes: [.font: OAMacFont.nsSans(11), .foregroundColor: t.nsMuted])) }
        f.attributedStringValue = s
        f.lineBreakMode = .byTruncatingTail
        f.setAccessibilityLabel("\(it.text) \(it.detail)")
        return f
    }
}
