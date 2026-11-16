import SwiftUI
import OpenAsyMacKit

@main
struct SampleApp: App {
    init() { OAMacFont.register(); OAMacTheme.current = .openasy }
    var body: some Scene {
        WindowGroup { SampleView().oaMacTheme(.openasy) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1100, height: 720)
    }
}

/// The kit's parts together
struct SampleView: View {
    @State private var sidebar = true
    @State private var inspector = true
    @State private var seg = 0
    @State private var text = "SELECT id, name\nFROM customers\nWHERE city = 'İzmir';\n"
    @State private var tab: String? = "q"
    @State private var field = "db.example.com"
    @State private var secret = ""
    @Environment(\.oaMac) private var t
    let code = OACodeController()
    let grid = SampleGrid()
    let toasts = OAToastCenter()

    var body: some View {
        OAMacWindow(showSidebar: sidebar, showInspector: inspector) {
            Button { sidebar.toggle() } label: { Image(systemName: "sidebar.left") }.buttonStyle(.plain)
            Text("macos-kit").font(OAMacFont.sans(13, .semibold))
            OAStatusPill(.connected, "Connected")
            OAStatusPill(.production, "PRODUCTION")
            Spacer()
            Button("Run") { toasts.show("Done") }.buttonStyle(.oa(.primary, .small))
            Button { inspector.toggle() } label: { Image(systemName: "sidebar.right") }.buttonStyle(.plain)
        } sidebar: {
            VStack(alignment: .leading, spacing: 2) {
                OASectionHeader("Connections")
                OASourceRow(icon: "database", title: "ornek-magaza", selected: true) { Text("PG").font(OAMacFont.mono(10.5)) }
                OASourceRow(icon: "table", title: "orders", indent: 1) { Text("24k").font(OAMacFont.mono(11)).foregroundStyle(t.muted) }
                OASourceRow(icon: "table", title: "customers", indent: 1)
                Spacer()
            }.padding(8)
        } content: {
            VStack(spacing: 0) {
                OATabBar(tabs: [OATab(id: "q", title: "Sorgu 1", icon: "code", dirty: true), OATab(id: "t", title: "orders", icon: "table")],
                         selection: $tab, addLabel: "Yeni", closeLabel: "Kapat", onClose: { _ in }, onAdd: {})
                OACodeView(text: $text, controller: code, accessibilityLabel: "SQL", highlight: { s in
                    SQLLexer.tokenize(s).compactMap { tok, r in tok == .keyword ? OACodeToken(r, .keyword) : tok == .string ? OACodeToken(r, .string) : nil }
                }).frame(height: 160)
                HStack(spacing: 8) {
                    OASegmented([(0, "Data"), (1, "Structure"), (2, "SQL")], selection: $seg).frame(width: 260)
                    Button("Uygula") {}.buttonStyle(.oaPrimary)
                    Button("Discard") {}.buttonStyle(.oaSecondary)
                    Button("Sil") {}.buttonStyle(.oaDanger)
                    Button("Small") {}.buttonStyle(.oa(.secondary, .small))
                }.padding(10)
                OADataGrid(source: grid, version: 0, accessibilityLabel: "Sample grid")
                OAStatusBar { Text("Connected") } trailing: { Text("3 rows · 4 ms") }
            }
        } inspector: {
            ScrollView {
                OAInspectorSection("Alanlar") {
                    OAFormRow("Sunucu", width: 70) { TextField("", text: $field).textFieldStyle(.oaMono) }
                    OAFormRow("Parola", width: 70) { OASecureField("", text: $secret, keychainNote: "Anahtar Zinciri'nde") }
                    OAKeyValue("Type", "jsonb")
                    OANotice(.warn, "Schema changes cannot be rolled back on MySQL.")
                    OANotice(.ok, "Connection succeeded")
                }
            }
        }
        .oaToasts(toasts)
    }
}

@MainActor
final class SampleGrid: OADataGridSource {
    let rows: [[String?]] = [["1", "Ayşe Demir", "1249.90", nil], ["2", "Mehmet Kaya", "86.50", "{\"channel\":\"web\"}"], ["3", "Elif Şahin", "2349.00", "{}"]]
    var gridColumns: [OAGridColumn] { [OAGridColumn(title: "id", subtitle: "int4", numeric: true, width: 60), OAGridColumn(title: "name", subtitle: "text"),
                                       OAGridColumn(title: "total", subtitle: "numeric", numeric: true), OAGridColumn(title: "meta", subtitle: "jsonb", width: 200)] }
    var gridRowCount: Int { rows.count }
    func gridValue(row: Int, column: Int) -> (text: String, isNull: Bool) { (rows[row][column] ?? "", rows[row][column] == nil) }
    func gridCellState(row: Int, column: Int) -> OAGridCellState { row == 1 && column == 2 ? .edited : row == 2 ? .inserted : .normal }
}
