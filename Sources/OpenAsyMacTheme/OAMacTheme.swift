import AppKit
import SwiftUI

/// A theme's colours, 0xAARRGGBB (the format of the generated OAMacTokens.swift). The names follow the kit's roles;
/// tools/gen-tokens.py maps them to @openasy/ui tokens.
public struct OAMacPalette: Sendable, Equatable {
    public var chrome, bg, panel2, panel, workspace, field, border, border2, muted, text2, text, accent, accentHover, accentInk,
               accentText, accentBg, accentLine, ok, warn, danger, dangerBg, warnBg, overlay: UInt32
    public init(chrome: UInt32, bg: UInt32, panel2: UInt32, panel: UInt32, workspace: UInt32, field: UInt32, border: UInt32,
                border2: UInt32, muted: UInt32, text2: UInt32, text: UInt32, accent: UInt32, accentHover: UInt32, accentInk: UInt32,
                accentText: UInt32, accentBg: UInt32, accentLine: UInt32, ok: UInt32, warn: UInt32, danger: UInt32, dangerBg: UInt32,
                warnBg: UInt32, overlay: UInt32) {
        self.chrome = chrome; self.bg = bg; self.panel2 = panel2; self.panel = panel; self.workspace = workspace; self.field = field
        self.border = border; self.border2 = border2; self.muted = muted; self.text2 = text2; self.text = text; self.accent = accent
        self.accentHover = accentHover; self.accentInk = accentInk; self.accentText = accentText; self.accentBg = accentBg
        self.accentLine = accentLine; self.ok = ok; self.warn = warn; self.danger = danger; self.dangerBg = dangerBg
        self.warnBg = warnBg; self.overlay = overlay
    }
}

/// Code colours, 0xAARRGGBB (derived from @openasy/ui tokens by tools/gen-tokens.py)
public struct OAMacSyntax: Sendable, Equatable {
    public var keyword, type, reference, string, number, comment: UInt32
    public init(keyword: UInt32, type: UInt32, reference: UInt32, string: UInt32, number: UInt32, comment: UInt32) {
        self.keyword = keyword; self.type = type; self.reference = reference; self.string = string; self.number = number; self.comment = comment
    }
}

/// The app's colours in both themes. Every colour is an NSColor that resolves itself for the appearance (dark or
/// light); a `Color` in SwiftUI. No colour is written by hand in the UI: everything is read from
/// `@Environment(\.oaMac)` or `OAMacTheme.current`.
public struct OAMacTheme: Sendable, Equatable {
    public let id: String
    public let dark: OAMacPalette
    public let light: OAMacPalette
    public let darkSyntax: OAMacSyntax
    public let lightSyntax: OAMacSyntax

    public init(id: String, dark: OAMacPalette, light: OAMacPalette, darkSyntax: OAMacSyntax, lightSyntax: OAMacSyntax) {
        self.id = id; self.dark = dark; self.light = light; self.darkSyntax = darkSyntax; self.lightSyntax = lightSyntax
    }

    /// The app's theme (set once in App.init)
    nonisolated(unsafe) public static var current = OAMacTheme.openasy

    func dyn(_ k: KeyPath<OAMacPalette, UInt32>) -> NSColor {
        let d = dark[keyPath: k], l = light[keyPath: k]
        return NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(oaARGB: d) : NSColor(oaARGB: l)
        }
    }

    func syn(_ k: KeyPath<OAMacSyntax, UInt32>) -> NSColor {
        let d = darkSyntax[keyPath: k], l = lightSyntax[keyPath: k]
        return NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(oaARGB: d) : NSColor(oaARGB: l)
        }
    }

    // Code colours (the editor, read-only code and SQL views)
    public var nsSynKeyword: NSColor { syn(\.keyword) }
    public var nsSynType: NSColor { syn(\.type) }
    public var nsSynReference: NSColor { syn(\.reference) }
    public var nsSynString: NSColor { syn(\.string) }
    public var nsSynNumber: NSColor { syn(\.number) }
    public var nsSynComment: NSColor { syn(\.comment) }

    // NSColor (AppKit: grid, text view)
    public var nsChrome: NSColor { dyn(\.chrome) }
    public var nsBg: NSColor { dyn(\.bg) }
    public var nsPanel: NSColor { dyn(\.panel) }
    public var nsPanel2: NSColor { dyn(\.panel2) }
    public var nsWorkspace: NSColor { dyn(\.workspace) }
    public var nsField: NSColor { dyn(\.field) }
    public var nsBorder: NSColor { dyn(\.border) }
    public var nsBorder2: NSColor { dyn(\.border2) }
    public var nsMuted: NSColor { dyn(\.muted) }
    public var nsText: NSColor { dyn(\.text) }
    public var nsText2: NSColor { dyn(\.text2) }
    public var nsAccent: NSColor { dyn(\.accent) }
    public var nsAccentText: NSColor { dyn(\.accentText) }
    public var nsAccentInk: NSColor { dyn(\.accentInk) }
    public var nsAccentBg: NSColor { dyn(\.accentBg) }
    public var nsAccentLine: NSColor { dyn(\.accentLine) }
    public var nsOk: NSColor { dyn(\.ok) }
    public var nsWarn: NSColor { dyn(\.warn) }
    public var nsDanger: NSColor { dyn(\.danger) }
    public var nsDangerBg: NSColor { dyn(\.dangerBg) }
    public var nsWarnBg: NSColor { dyn(\.warnBg) }
    /// `--hover`: a transparent tint of the text
    public var nsHover: NSColor { nsText.withAlphaComponent(0.08) }
    public var nsPressed: NSColor { nsText.withAlphaComponent(0.14) }

    // SwiftUI
    public var chrome: Color { Color(nsColor: nsChrome) }
    public var bg: Color { Color(nsColor: nsBg) }
    public var panel: Color { Color(nsColor: nsPanel) }
    public var panel2: Color { Color(nsColor: nsPanel2) }
    public var workspace: Color { Color(nsColor: nsWorkspace) }
    public var field: Color { Color(nsColor: nsField) }
    public var border: Color { Color(nsColor: nsBorder) }
    public var border2: Color { Color(nsColor: nsBorder2) }
    public var muted: Color { Color(nsColor: nsMuted) }
    public var text: Color { Color(nsColor: nsText) }
    public var text2: Color { Color(nsColor: nsText2) }
    public var accent: Color { Color(nsColor: nsAccent) }
    public var accentText: Color { Color(nsColor: nsAccentText) }
    public var accentInk: Color { Color(nsColor: nsAccentInk) }
    public var accentBg: Color { Color(nsColor: nsAccentBg) }
    public var accentLine: Color { Color(nsColor: nsAccentLine) }
    public var ok: Color { Color(nsColor: nsOk) }
    public var warn: Color { Color(nsColor: nsWarn) }
    public var danger: Color { Color(nsColor: nsDanger) }
    public var dangerBg: Color { Color(nsColor: nsDangerBg) }
    public var warnBg: Color { Color(nsColor: nsWarnBg) }
    public var hover: Color { Color(nsColor: nsHover) }
    public var pressed: Color { Color(nsColor: nsPressed) }
    /// Success background
    public var okBg: Color { Color(nsColor: nsOk.withAlphaComponent(0.16)) }
}

public extension NSColor {
    convenience init(oaARGB v: UInt32) {
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: CGFloat((v >> 24) & 0xFF) / 255)
    }
}

private struct OAMacThemeKey: EnvironmentKey {
    static let defaultValue = OAMacTheme.openasy
}

public extension EnvironmentValues {
    var oaMac: OAMacTheme {
        get { self[OAMacThemeKey.self] }
        set { self[OAMacThemeKey.self] = newValue }
    }
}

/// Theme choice: System, Light, Dark (`openasy.theme`). Sets NSApp.appearance.
public enum OAMacAppearance: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public var id: String { rawValue }
    static let key = "openasy.theme"

    @MainActor public static var saved: OAMacAppearance {
        get { OAMacAppearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key); apply(newValue) }
    }

    @MainActor public static func apply(_ a: OAMacAppearance) {
        switch a {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

public extension View {
    /// Sets the app's theme and accent colour
    func oaMacTheme(_ t: OAMacTheme) -> some View {
        environment(\.oaMac, t).tint(t.accent)
    }
}
