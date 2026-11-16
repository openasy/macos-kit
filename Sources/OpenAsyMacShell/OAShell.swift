import SwiftUI
import OpenAsyMacTheme

/// Connection state pill
public struct OAStatusPill: View {
    public enum State: Sendable { case connected, connecting, disconnected, failed, production }
    let state: State
    let text: String
    @Environment(\.oaMac) private var t
    public init(_ state: State, _ text: String) { self.state = state; self.text = text }
    public var body: some View {
        let c: Color = switch state {
        case .connected: t.ok
        case .connecting: t.warn
        case .disconnected: t.muted
        case .failed, .production: t.danger
        }
        HStack(spacing: 6) {
            if state != .production {
                Circle().fill(state == .disconnected ? .clear : c).overlay(Circle().strokeBorder(c, lineWidth: 1.5)).frame(width: 8, height: 8)
            }
            Text(text).font(OAMacFont.sans(state == .production ? 10.5 : 12, .medium)).foregroundStyle(state == .production ? t.danger : t.text2)
        }
        .padding(.horizontal, 9).frame(height: state == .production ? 18 : 24)
        .background(state == .production ? t.dangerBg : t.panel2, in: Capsule())
        .overlay(Capsule().strokeBorder(state == .production ? t.danger.opacity(0.4) : t.border))
        .accessibilityElement(children: .combine)
    }
}

/// Source list row (sidebar): icon, name, a count or badge on the right; the selected row has an accent background and
/// edge
public struct OASourceRow<Trailing: View>: View {
    let icon: String
    let title: String
    let selected: Bool
    let indent: Int
    let trailing: Trailing
    let mono: Bool
    @Environment(\.oaMac) private var t
    public init(icon: String, title: String, selected: Bool = false, indent: Int = 0, mono: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon; self.title = title; self.selected = selected; self.indent = indent; self.mono = mono; self.trailing = trailing()
    }
    public var body: some View {
        HStack(spacing: 7) {
            OAMacIcon.image(icon).font(.system(size: 12)).foregroundStyle(selected ? t.accentText : t.text2).frame(width: 16)
            Text(title).font(mono ? OAMacFont.mono(12.5) : OAMacFont.sans(13)).foregroundStyle(t.text).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            trailing
        }
        .padding(.leading, CGFloat(8 + indent * 12)).padding(.trailing, 8)
        .frame(height: OAMacMetrics.sidebarRow)
        .background(selected ? t.accentBg : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? t.accentLine : .clear))
        .contentShape(Rectangle())
    }
}

public extension OASourceRow where Trailing == EmptyView {
    init(icon: String, title: String, selected: Bool = false, indent: Int = 0, mono: Bool = false) {
        self.init(icon: icon, title: title, selected: selected, indent: indent, mono: mono) { EmptyView() }
    }
}

/// Sidebar section header
public struct OASectionHeader: View {
    let text: String
    @Environment(\.oaMac) private var t
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text).font(OAMacFont.sans(11.5, .semibold)).foregroundStyle(t.text2)
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Tab bar inside the window. A dot means unsaved or pending changes.
public struct OATab: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var icon: String
    public var dirty: Bool
    public init(id: String, title: String, icon: String, dirty: Bool = false) { self.id = id; self.title = title; self.icon = icon; self.dirty = dirty }
}

public struct OATabBar: View {
    let tabs: [OATab]
    @Binding var selection: String?
    let onClose: (String) -> Void
    let onAdd: () -> Void
    let addLabel: String
    let closeLabel: String
    @Environment(\.oaMac) private var t
    public init(tabs: [OATab], selection: Binding<String?>, addLabel: String, closeLabel: String, onClose: @escaping (String) -> Void, onAdd: @escaping () -> Void) {
        self.tabs = tabs; _selection = selection; self.onClose = onClose; self.onAdd = onAdd; self.addLabel = addLabel; self.closeLabel = closeLabel
    }
    public var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        let on = tab.id == selection
                        HStack(spacing: 7) {
                            OAMacIcon.image(tab.icon).font(.system(size: 11)).foregroundStyle(on ? t.accentText : t.muted)
                            Text(tab.title).font(OAMacFont.sans(12.5, on ? .medium : .regular)).foregroundStyle(on ? t.text : t.text2).lineLimit(1)
                            if tab.dirty { Circle().fill(t.text2).frame(width: 6, height: 6).accessibilityHidden(true) }
                            Button { onClose(tab.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                                .buttonStyle(.plain).foregroundStyle(t.muted).accessibilityLabel("\(closeLabel) \(tab.title)")
                        }
                        .padding(.horizontal, 12).frame(height: 34)
                        .frame(maxWidth: 220)
                        .background(on ? t.bg : .clear)
                        .overlay(alignment: .top) { Rectangle().fill(on ? t.accent : .clear).frame(height: 2) }
                        .overlay(alignment: .trailing) { Rectangle().fill(t.border).frame(width: 1) }
                        .contentShape(Rectangle())
                        .onTapGesture { selection = tab.id }
                        .accessibilityElement(children: .contain)
                        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
                        .accessibilityLabel(tab.title)
                    }
                }
            }
            Button(action: onAdd) { Image(systemName: "plus").font(.system(size: 12)) }
                .buttonStyle(.plain).foregroundStyle(t.text2).frame(width: 34, height: 34).accessibilityLabel(addLabel)
            Spacer(minLength: 0)
        }
        .frame(height: 34)
        .background(t.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(t.border).frame(height: 1) }
    }
}

/// Inspector section
public struct OAInspectorSection<Content: View>: View {
    let title: String
    let content: Content
    @Environment(\.oaMac) private var t
    public init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(OAMacFont.sans(11.5, .semibold)).foregroundStyle(t.text2).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Key and value row (inspector)
public struct OAKeyValue: View {
    let key: String
    let value: String
    let mono: Bool
    @Environment(\.oaMac) private var t
    public init(_ key: String, _ value: String, mono: Bool = true) { self.key = key; self.value = value; self.mono = mono }
    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key).font(OAMacFont.sans(12.5)).foregroundStyle(t.text2).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(mono ? OAMacFont.mono(12.5) : OAMacFont.sans(12.5)).foregroundStyle(t.text).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Status bar (26 pt)
public struct OAStatusBar<Leading: View, Trailing: View>: View {
    let leading: Leading
    let trailing: Trailing
    @Environment(\.oaMac) private var t
    public init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) { self.leading = leading(); self.trailing = trailing() }
    public var body: some View {
        HStack(spacing: 14) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .font(OAMacFont.sans(11.5))
        .foregroundStyle(t.text2)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: OAMacMetrics.statusBar)
        .background(t.chrome)
        .overlay(alignment: .top) { Rectangle().fill(t.border).frame(height: 1) }
    }
}

/// Empty state: icon, title, description, buttons
public struct OAEmptyState<Actions: View>: View {
    let icon: String
    let title: String
    let text: String
    let actions: Actions
    @Environment(\.oaMac) private var t
    public init(icon: String, title: String, text: String, @ViewBuilder actions: () -> Actions) {
        self.icon = icon; self.title = title; self.text = text; self.actions = actions()
    }
    public var body: some View {
        VStack(spacing: 10) {
            OAMacIcon.image(icon).font(.system(size: 28)).foregroundStyle(t.accentText)
            Text(title).font(OAMacFont.sans(15, .semibold)).foregroundStyle(t.text)
            Text(text).font(OAMacFont.sans(12.5)).foregroundStyle(t.text2).multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 8) { actions }.padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Notice box (info, warning, error, success)
public struct OANotice: View {
    public enum Kind: Sendable { case info, warn, error, ok }
    let kind: Kind
    let text: String
    @Environment(\.oaMac) private var t
    public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
    public var body: some View {
        let (fg, bg, icon): (Color, Color, String) = switch kind {
        case .info: (t.accentText, t.accentBg, "info.circle")
        case .warn: (t.warn, t.warnBg, "exclamationmark.triangle")
        case .error: (t.danger, t.dangerBg, "xmark.octagon")
        case .ok: (t.ok, t.okBg, "checkmark.circle")
        }
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(fg)
            Text(text).font(OAMacFont.sans(12.5)).foregroundStyle(t.text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(bg, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(fg.opacity(0.35)))
        .accessibilityElement(children: .combine)
    }
}

/// A passing notification (at the bottom of the window, without pushing the layout)
@Observable
public final class OAToastCenter {
    public struct Item: Identifiable, Equatable { public let id = UUID(); public var text: String; public var kind: OANotice.Kind }
    public private(set) var current: Item?
    public init() {}
    @MainActor public func show(_ text: String, _ kind: OANotice.Kind = .ok) {
        let item = Item(text: text, kind: kind)
        current = item
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: kind == .error ? 6_000_000_000 : 3_000_000_000)
            if current?.id == item.id { current = nil }
        }
    }
}

public struct OAToastOverlay: ViewModifier {
    let center: OAToastCenter
    public func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let item = center.current {
                OANotice(item.kind, item.text).frame(maxWidth: 520).padding(.bottom, 40).shadow(radius: 8, y: 3)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: center.current)
    }
}

public extension View {
    func oaToasts(_ c: OAToastCenter) -> some View { modifier(OAToastOverlay(center: c)) }
}

/// The window shell: the app's toolbar instead of a title bar (52 pt, the traffic lights stay on the left) plus
/// sidebar, content and inspector (NSSplitView; dividers can be dragged). Surfaces are flat --chrome and --panel, with
/// no system translucency. The window opens with `.windowStyle(.hiddenTitleBar)` and is dragged by the toolbar.
public struct OAMacWindow<Header: View, Sidebar: View, Content: View, Inspector: View>: View {
    let showSidebar: Bool
    let showInspector: Bool
    let header: Header
    let sidebar: Sidebar
    let content: Content
    let inspector: Inspector
    @Environment(\.oaMac) private var t

    public init(showSidebar: Bool, showInspector: Bool, @ViewBuilder header: () -> Header, @ViewBuilder sidebar: () -> Sidebar,
                @ViewBuilder content: () -> Content, @ViewBuilder inspector: () -> Inspector) {
        self.showSidebar = showSidebar; self.showInspector = showInspector
        self.header = header(); self.sidebar = sidebar(); self.content = content(); self.inspector = inspector()
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) { header }
                .padding(.leading, 80).padding(.trailing, 12)
                .frame(height: 52)
                .frame(maxWidth: .infinity)
                .background(t.chrome)
                .overlay(alignment: .bottom) { Rectangle().fill(t.border).frame(height: 1) }
                .background(OAWindowMover())
            HSplitView {
                if showSidebar {
                    sidebar.frame(minWidth: 200, idealWidth: 248, maxWidth: 380).background(t.chrome)
                }
                content.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                if showInspector {
                    inspector.frame(minWidth: 240, idealWidth: 290, maxWidth: 440).background(t.panel)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(t.bg)
    }
}

/// Dragging the window from the toolbar's empty space, and zooming it with a double click (like the system title bar)
struct OAWindowMover: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { MoverView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
    final class MoverView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
        override var mouseDownCanMoveWindow: Bool { true }
    }
}
