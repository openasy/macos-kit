import AppKit
import SwiftUI
import OpenAsyMacTheme

/// Data grid: NSTableView (view-based, cells reused; only visible rows are drawn). The row number column is fixed.
/// Inline editing (Return or double click), NULL shown, pending changes painted (an edited cell --warn, an added row
/// --ok, a deleted row --danger and struck through), sorting (click a header), more rows loaded near the end, ⌘C copies
/// tab-separated text. Data and behaviour come from `OADataGridSource`.
public struct OAGridColumn: Hashable, Sendable {
    public var title: String
    /// Type (written faintly in the header)
    public var subtitle: String
    public var numeric: Bool
    public var width: CGFloat
    public init(title: String, subtitle: String = "", numeric: Bool = false, width: CGFloat = 140) {
        self.title = title; self.subtitle = subtitle; self.numeric = numeric; self.width = width
    }
}

public enum OAGridCellState: Sendable { case normal, edited, inserted, deleted }

@MainActor
public protocol OADataGridSource: AnyObject {
    var gridColumns: [OAGridColumn] { get }
    var gridRowCount: Int { get }
    func gridValue(row: Int, column: Int) -> (text: String, isNull: Bool)
    func gridCellState(row: Int, column: Int) -> OAGridCellState
    /// Whether this cell can be edited (table data yes, query results no)
    func gridCanEdit(row: Int, column: Int) -> Bool
    func gridEdit(row: Int, column: Int, text: String)
    func gridSelectionChanged(rows: IndexSet, column: Int?)
    var gridSort: (column: Int, ascending: Bool)? { get }
    func gridSortRequested(column: Int)
    /// The last visible row is near the end (endless scrolling)
    func gridNearEnd()
    func gridMenu(rows: IndexSet, column: Int?) -> NSMenu?
    /// ⌫ / ⌦
    func gridDeleteRequested(rows: IndexSet)
    /// A selection asked for from outside (for example from the inspector or a test); nil: the grid's own selection
    var gridRequestedSelection: IndexSet? { get }
}

public extension OADataGridSource {
    func gridCellState(row: Int, column: Int) -> OAGridCellState { .normal }
    func gridCanEdit(row: Int, column: Int) -> Bool { false }
    func gridEdit(row: Int, column: Int, text: String) {}
    func gridSelectionChanged(rows: IndexSet, column: Int?) {}
    var gridSort: (column: Int, ascending: Bool)? { nil }
    func gridSortRequested(column: Int) {}
    func gridNearEnd() {}
    func gridMenu(rows: IndexSet, column: Int?) -> NSMenu? { nil }
    func gridDeleteRequested(rows: IndexSet) {}
    var gridRequestedSelection: IndexSet? { nil }
}

/// The rows' text: tab-separated (⌘C), with headers
@MainActor
public func oaGridTSV(_ s: OADataGridSource, rows: IndexSet, header: Bool = false) -> String {
    var lines: [String] = []
    if header { lines.append(s.gridColumns.map(\.title).joined(separator: "\t")) }
    for r in rows where r < s.gridRowCount {
        lines.append((0..<s.gridColumns.count).map { c in
            let v = s.gridValue(row: r, column: c)
            return v.isNull ? "" : v.text.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ")
        }.joined(separator: "\t"))
    }
    return lines.joined(separator: "\n")
}

public struct OADataGrid: NSViewRepresentable {
    let source: OADataGridSource
    /// When it changes the table reloads (the columns or the rows changed)
    let version: Int
    let nullText: String
    let accessibilityLabel: String

    public init(source: OADataGridSource, version: Int, nullText: String = "NULL", accessibilityLabel: String) {
        self.source = source; self.version = version; self.nullText = nullText; self.accessibilityLabel = accessibilityLabel
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> NSScrollView {
        let table = OAGridTableView()
        table.coordinator = context.coordinator
        table.usesAlternatingRowBackgroundColors = false
        table.style = .plain
        table.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.rowHeight = OAMacMetrics.gridRow
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        table.allowsColumnResizing = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.headerView = NSTableHeaderView()
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked(_:))
        table.setAccessibilityLabel(accessibilityLabel)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        context.coordinator.table = table
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.scrolled(_:)),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.update(source: source, version: version, nullText: nullText, force: true)
        return scroll
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        nsView.backgroundColor = OAMacTheme.current.nsPanel2
        context.coordinator.update(source: source, version: version, nullText: nullText, force: false)
    }

    @MainActor
    public final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
        weak var source: OADataGridSource?
        weak var table: OAGridTableView?
        var version = -1
        var nullText = "NULL"
        var columnSignature: [OAGridColumn] = []
        var clickedColumn: Int?
        let rowNumberID = NSUserInterfaceItemIdentifier("__row")

        func update(source: OADataGridSource, version: Int, nullText: String, force: Bool) {
            self.source = source
            self.nullText = nullText
            guard let table, force || version != self.version else { return }
            self.version = version
            let cols = source.gridColumns
            let theme = OAMacTheme.current
            table.backgroundColor = theme.nsPanel2
            table.gridColor = theme.nsBorder
            if cols != columnSignature {
                columnSignature = cols
                for c in table.tableColumns { table.removeTableColumn(c) }
                let rn = NSTableColumn(identifier: rowNumberID)
                rn.title = ""
                rn.width = 44
                rn.minWidth = 36
                rn.resizingMask = []
                table.addTableColumn(rn)
                for (i, c) in cols.enumerated() {
                    let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(i)"))
                    col.headerCell = OAGridHeaderCell(title: c.title, subtitle: c.subtitle)
                    col.width = c.width
                    col.minWidth = 40
                    col.maxWidth = 2000
                    table.addTableColumn(col)
                }
            }
            updateSortIndicator()
            let sel = table.selectedRowIndexes
            table.reloadData()
            let want = source.gridRequestedSelection ?? sel
            let valid = want.filteredIndexSet { $0 < source.gridRowCount }
            if !valid.isEmpty { table.selectRowIndexes(valid, byExtendingSelection: false) }
        }

        func updateSortIndicator() {
            guard let table, let source else { return }
            for (i, col) in table.tableColumns.enumerated() where i > 0 {
                let on = source.gridSort?.column == i - 1
                table.setIndicatorImage(on ? NSImage(named: source.gridSort!.ascending ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil, in: col)
            }
        }

        func columnIndex(_ c: NSTableColumn?) -> Int? {
            guard let id = c?.identifier.rawValue, id.hasPrefix("c") else { return nil }
            return Int(id.dropFirst())
        }

        public func numberOfRows(in tableView: NSTableView) -> Int { source?.gridRowCount ?? 0 }

        public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let source else { return nil }
            let theme = OAMacTheme.current
            if tableColumn?.identifier == rowNumberID {
                let f = (tableView.makeView(withIdentifier: rowNumberID, owner: nil) as? NSTextField) ?? Self.label(rowNumberID)
                f.stringValue = "\(row + 1)"
                f.font = OAMacFont.nsMono(11)
                f.textColor = theme.nsMuted
                f.alignment = .right
                return f
            }
            guard let c = columnIndex(tableColumn), c < source.gridColumns.count else { return nil }
            let id = NSUserInterfaceItemIdentifier("cell")
            let f = (tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField) ?? Self.label(id)
            let v = source.gridValue(row: row, column: c)
            let state = source.gridCellState(row: row, column: c)
            f.isEditable = source.gridCanEdit(row: row, column: c)
            f.delegate = self
            f.tag = row * 10_000 + c
            let para = NSMutableParagraphStyle()
            para.alignment = source.gridColumns[c].numeric ? .right : .left
            para.lineBreakMode = .byTruncatingTail
            if v.isNull {
                let font = NSFontManager.shared.convert(OAMacFont.nsMono(12), toHaveTrait: .italicFontMask)
                f.attributedStringValue = NSAttributedString(string: nullText, attributes: [.font: font, .foregroundColor: theme.nsMuted, .paragraphStyle: para])
            } else {
                var attrs: [NSAttributedString.Key: Any] = [.font: OAMacFont.nsMono(12), .foregroundColor: theme.nsText, .paragraphStyle: para]
                if state == .deleted { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue; attrs[.foregroundColor] = theme.nsText2 }
                let s = v.text.count > 400 ? String(v.text.prefix(400)) + "…" : v.text
                f.attributedStringValue = NSAttributedString(string: s.replacingOccurrences(of: "\n", with: "↵"), attributes: attrs)
            }
            f.alignment = source.gridColumns[c].numeric ? .right : .left
            f.drawsBackground = state != .normal
            f.backgroundColor = switch state {
            case .edited: theme.nsWarnBg
            case .inserted: theme.nsOk.withAlphaComponent(0.14)
            case .deleted: theme.nsDangerBg
            case .normal: .clear
            }
            f.setAccessibilityLabel("\(source.gridColumns[c].title): \(v.isNull ? nullText : v.text)")
            return f
        }

        static func label(_ id: NSUserInterfaceItemIdentifier) -> NSTextField {
            let f = NSTextField()
            f.identifier = id
            f.isBordered = false
            f.isBezeled = false
            f.lineBreakMode = .byTruncatingTail
            f.cell?.truncatesLastVisibleLine = true
            f.usesSingleLineMode = true
            f.maximumNumberOfLines = 1
            f.focusRingType = .none
            (f.cell as? NSTextFieldCell)?.wraps = false
            return f
        }

        public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let v = OAGridRowView()
            return v
        }

        public func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            guard let c = columnIndex(tableColumn) else { return }
            source?.gridSortRequested(column: c)
            updateSortIndicator()
        }

        public func tableViewSelectionDidChange(_ notification: Notification) {
            guard let table else { return }
            source?.gridSelectionChanged(rows: table.selectedRowIndexes, column: clickedColumn)
        }

        func clicked(column: Int?) {
            clickedColumn = column
            if let table { source?.gridSelectionChanged(rows: table.selectedRowIndexes, column: column) }
        }

        @objc func doubleClicked(_ sender: NSTableView) {
            let row = sender.clickedRow, col = sender.clickedColumn
            guard row >= 0, col > 0, let c = columnIndex(sender.tableColumns[col]), source?.gridCanEdit(row: row, column: c) == true else { return }
            sender.editColumn(col, row: row, with: nil, select: true)
        }

        /// Return: edit the clicked column (or the first) of the selected row
        func editSelected() {
            guard let table, table.selectedRow >= 0 else { return }
            let c = clickedColumn ?? 0
            guard source?.gridCanEdit(row: table.selectedRow, column: c) == true else { return }
            table.editColumn(c + 1, row: table.selectedRow, with: nil, select: true)
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            guard let f = obj.object as? NSTextField else { return }
            let row = f.tag / 10_000, c = f.tag % 10_000
            guard let source, row < source.gridRowCount else { return }
            let old = source.gridValue(row: row, column: c)
            let new = f.stringValue
            if old.isNull ? new != nullText : new != old.text { source.gridEdit(row: row, column: c, text: new) }
        }

        @objc func scrolled(_ n: Notification) {
            guard let table, let source, source.gridRowCount > 0 else { return }
            let visible = table.rows(in: table.visibleRect)
            if visible.location + visible.length >= source.gridRowCount - 50 { source.gridNearEnd() }
        }

        func menu(for event: NSEvent) -> NSMenu? {
            guard let table, let source else { return nil }
            let p = table.convert(event.locationInWindow, from: nil)
            let row = table.row(at: p), col = table.column(at: p)
            if row >= 0, !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
            clickedColumn = col > 0 ? columnIndex(table.tableColumns[col]) : nil
            return source.gridMenu(rows: table.selectedRowIndexes, column: clickedColumn)
        }

        func copySelection() {
            guard let table, let source, !table.selectedRowIndexes.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(oaGridTSV(source, rows: table.selectedRowIndexes), forType: .string)
        }

        func deleteSelection() {
            guard let table, !table.selectedRowIndexes.isEmpty else { return }
            source?.gridDeleteRequested(rows: table.selectedRowIndexes)
        }
    }
}

/// Keyboard: Return edits, ⌫ deletes, ⌘C copies; the clicked column is tracked for the inspector
final class OAGridTableView: NSTableView {
    weak var coordinator: OADataGrid.Coordinator?

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let col = column(at: p)
        super.mouseDown(with: event)
        coordinator?.clicked(column: col > 0 ? coordinator?.columnIndex(tableColumns[col]) : nil)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: coordinator?.editSelected()                 // Return
        case 51, 117: coordinator?.deleteSelection()             // ⌫ ⌦
        case 123, 124:                                           // ← → : change the column (inspector)
            let n = (coordinator?.source?.gridColumns.count ?? 1)
            let cur = coordinator?.clickedColumn ?? 0
            coordinator?.clicked(column: max(0, min(n - 1, cur + (event.keyCode == 124 ? 1 : -1))))
        default: super.keyDown(with: event)
        }
    }

    @objc func copy(_ sender: Any?) { coordinator?.copySelection() }

    override func menu(for event: NSEvent) -> NSMenu? { coordinator?.menu(for: event) ?? super.menu(for: event) }

    override func drawGrid(inClipRect clipRect: NSRect) {
        // Grid lines only on filled rows (no lines in the empty area)
        let last = numberOfRows > 0 ? rect(ofRow: numberOfRows - 1) : .zero
        super.drawGrid(inClipRect: clipRect.intersection(NSRect(x: clipRect.minX, y: 0, width: clipRect.width, height: last.maxY)))
    }
}

final class OAGridRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        let t = OAMacTheme.current
        t.nsAccentBg.setFill()
        bounds.fill()
        t.nsAccentLine.setStroke()
        let p = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        p.lineWidth = 1
        p.stroke()
    }
    override var isEmphasized: Bool { get { false } set {} }
}

/// Header: the name and a faint type ("id int4")
final class OAGridHeaderCell: NSTableHeaderCell {
    var subtitle = ""
    init(title: String, subtitle: String) {
        super.init(textCell: title)
        self.subtitle = subtitle
        let t = OAMacTheme.current
        let s = NSMutableAttributedString(string: title, attributes: [.font: OAMacFont.nsSans(12, .semibold), .foregroundColor: t.nsText])
        if !subtitle.isEmpty {
            s.append(NSAttributedString(string: "  " + subtitle, attributes: [.font: OAMacFont.nsMono(10.5), .foregroundColor: t.nsMuted]))
        }
        attributedStringValue = s
        lineBreakMode = .byTruncatingTail
    }
    required init(coder: NSCoder) { super.init(coder: coder) }
}
