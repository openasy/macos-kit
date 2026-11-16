import SwiftUI
import OpenAsyMacTheme

/// Button style (26, 22 or 32 pt, corner radius 6). `primary` on the accent, `danger` for destructive actions, `plain`
/// without a frame.
public struct OAButtonStyle: ButtonStyle {
    public enum Kind: Sendable { case primary, secondary, danger, plain }
    public enum Size: Sendable { case small, regular, large }
    let kind: Kind
    let size: Size
    @Environment(\.oaMac) private var t
    @Environment(\.isEnabled) private var enabled

    public init(_ kind: Kind = .secondary, size: Size = .regular) { self.kind = kind; self.size = size }

    public func makeBody(configuration c: Configuration) -> some View {
        let h: CGFloat = size == .small ? OAMacMetrics.controlSmall : size == .large ? OAMacMetrics.controlLarge : OAMacMetrics.control
        let fg: Color = switch kind {
        case .primary: t.accentInk
        case .danger: t.danger
        case .secondary: t.text
        case .plain: t.text2
        }
        let bg: Color = switch kind {
        case .primary: c.isPressed ? t.accent.opacity(0.85) : t.accent
        case .danger: c.isPressed ? t.dangerBg.opacity(0.8) : t.dangerBg
        case .secondary: c.isPressed ? t.pressed : t.panel2
        case .plain: c.isPressed ? t.pressed : .clear
        }
        return c.label
            .font(OAMacFont.sans(size == .small ? 11.5 : 12.5, kind == .primary ? .semibold : .medium))
            .lineLimit(1)
            .foregroundStyle(fg)
            .padding(.horizontal, size == .small ? 8 : 12)
            .frame(minHeight: h)
            .background(bg, in: RoundedRectangle(cornerRadius: OAMacMetrics.radius))
            .overlay(RoundedRectangle(cornerRadius: OAMacMetrics.radius).strokeBorder(kind == .secondary ? t.border2 : .clear))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

public extension ButtonStyle where Self == OAButtonStyle {
    static var oaPrimary: OAButtonStyle { OAButtonStyle(.primary) }
    static var oaSecondary: OAButtonStyle { OAButtonStyle(.secondary) }
    static var oaDanger: OAButtonStyle { OAButtonStyle(.danger) }
    static var oaPlain: OAButtonStyle { OAButtonStyle(.plain) }
    static func oa(_ k: OAButtonStyle.Kind, _ s: OAButtonStyle.Size = .regular) -> OAButtonStyle { OAButtonStyle(k, size: s) }
}

/// Text field style: --field background, --border-2 edge, --accent-line when focused
public struct OAFieldStyle: TextFieldStyle {
    var mono: Bool
    @Environment(\.oaMac) private var t
    @FocusState private var focused: Bool
    public init(mono: Bool = false) { self.mono = mono }
    public func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(mono ? OAMacFont.mono(12.5) : OAMacFont.sans(12.5))
            .foregroundStyle(t.text)
            .focused($focused)
            .padding(.horizontal, 8)
            .frame(height: OAMacMetrics.control)
            .background(t.field, in: RoundedRectangle(cornerRadius: OAMacMetrics.radius))
            .overlay(RoundedRectangle(cornerRadius: OAMacMetrics.radius).strokeBorder(focused ? t.accentLine : t.border2, lineWidth: focused ? 2 : 1))
    }
}

public extension TextFieldStyle where Self == OAFieldStyle {
    static var oa: OAFieldStyle { OAFieldStyle() }
    static var oaMono: OAFieldStyle { OAFieldStyle(mono: true) }
}

/// Form row: a right-aligned label and a control (a macOS form). `labelWidth` can grow for longer languages.
public struct OAFormRow<Content: View>: View {
    let label: String
    let width: CGFloat
    let content: Content
    @Environment(\.oaMac) private var t
    public init(_ label: String, width: CGFloat = 130, @ViewBuilder content: () -> Content) {
        self.label = label; self.width = width; self.content = content()
    }
    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).font(OAMacFont.sans(12.5)).foregroundStyle(t.text2)
                .frame(width: width, alignment: .trailing).multilineTextAlignment(.trailing)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Password field, with a note that it is kept in the keychain
public struct OASecureField: View {
    let title: String
    @Binding var text: String
    let keychainNote: String?
    @Environment(\.oaMac) private var t
    public init(_ title: String, text: Binding<String>, keychainNote: String? = nil) {
        self.title = title; _text = text; self.keychainNote = keychainNote
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SecureField(title, text: $text).textFieldStyle(.oa)
            if let keychainNote {
                Label(keychainNote, systemImage: "lock").font(OAMacFont.sans(11)).foregroundStyle(t.accentText).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Segmented picker (Data, Structure, SQL; PostgreSQL, MySQL ...)
public struct OASegmented<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    @Environment(\.oaMac) private var t
    public init(_ options: [(T, String)], selection: Binding<T>) { self.options = options; _selection = selection }
    public var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                Button { selection = o.0 } label: {
                    Text(o.1).font(OAMacFont.sans(12, selection == o.0 ? .semibold : .regular))
                        .foregroundStyle(selection == o.0 ? t.text : t.text2)
                        .padding(.horizontal, 12).frame(minHeight: 24).frame(maxWidth: .infinity)
                        .background(selection == o.0 ? t.panel : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == o.0 ? .isSelected : [])
            }
        }
        .padding(2)
        .background(t.panel2, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(t.border))
    }
}

/// Sheet container: title, description, content, buttons at the bottom
public struct OASheet<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String?
    let content: Content
    let footer: Footer
    @Environment(\.oaMac) private var t
    public init(_ title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.title = title; self.subtitle = subtitle; self.content = content(); self.footer = footer()
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(OAMacFont.sans(15, .semibold)).foregroundStyle(t.text)
                if let subtitle { Text(subtitle).font(OAMacFont.sans(12)).foregroundStyle(t.text2).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
            content.padding(.horizontal, 20)
            Divider().overlay(t.border).padding(.top, 14)
            HStack(spacing: 8) { footer }.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(t.panel)
    }
}

/// Card or box (a form group)
public struct OABox<Content: View>: View {
    let title: String?
    let content: Content
    @Environment(\.oaMac) private var t
    public init(_ title: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(OAMacFont.sans(12, .semibold)).foregroundStyle(t.text2) }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.panel2, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(t.border))
    }
}
