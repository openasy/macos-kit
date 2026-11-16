import AppKit
import CoreText
import SwiftUI

/// The interface font is IBM Plex Sans and Mono (OFL), bundled. Menus, alerts and window titles stay in the system font
/// (SF Pro), as macOS expects. Japanese and Korean characters missing from Plex fall back to the system font through
/// CoreText.
public enum OAMacFont {
    nonisolated(unsafe) private static var registered = false

    /// Once at launch (App.init)
    public static func register() {
        guard !registered else { return }
        registered = true
        guard let dir = Bundle.module.url(forResource: "Fonts", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "ttf" { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }

    public enum Weight: Sendable { case regular, medium, semibold, bold }

    static func sansName(_ w: Weight) -> String {
        switch w {
        case .regular: "IBMPlexSans"
        case .medium: "IBMPlexSans-Medm"
        case .semibold: "IBMPlexSans-SmBld"
        case .bold: "IBMPlexSans-Bold"
        }
    }
    static func monoName(_ w: Weight) -> String { w == .regular ? "IBMPlexMono" : "IBMPlexMono-Medm" }

    /// Plex Sans (the macOS body size is 13)
    public static func sans(_ size: CGFloat = 13, _ w: Weight = .regular) -> Font { .custom(sansName(w), fixedSize: size) }
    /// Plex Mono: SQL, grid values, types
    public static func mono(_ size: CGFloat = 12.5, _ w: Weight = .regular) -> Font { .custom(monoName(w), fixedSize: size) }

    public static func nsSans(_ size: CGFloat = 13, _ w: Weight = .regular) -> NSFont {
        NSFont(name: sansName(w), size: size) ?? .systemFont(ofSize: size)
    }
    public static func nsMono(_ size: CGFloat = 12.5, _ w: Weight = .regular) -> NSFont {
        NSFont(name: monoName(w), size: size) ?? .monospacedSystemFont(ofSize: size, weight: w == .regular ? .regular : .medium)
    }
}

/// Metrics
public enum OAMacMetrics {
    public static let toolbarButton: CGFloat = 28
    public static let sidebarRow: CGFloat = 26
    public static let control: CGFloat = 26
    public static let controlSmall: CGFloat = 22
    public static let controlLarge: CGFloat = 32
    public static let gridRow: CGFloat = 24
    public static let gridHeader: CGFloat = 26
    public static let statusBar: CGFloat = 26
    public static let radius: CGFloat = 6
    public static let minWindow = CGSize(width: 900, height: 600)
    public static let defaultWindow = CGSize(width: 1440, height: 900)
}

/// Icons: SF Symbols (matching what the system draws), mapped from the web library's icon names.
public enum OAMacIcon {
    public static let map: [String: String] = [
        "play": "play.fill", "database": "cylinder", "table": "tablecells", "key": "key", "share": "square.and.arrow.up",
        "diff": "arrow.left.arrow.right", "filter": "line.3.horizontal.decrease", "clock": "clock", "lock": "lock",
        "users": "person.2", "refresh": "arrow.clockwise", "plus": "plus", "trash": "trash", "code": "chevron.left.forwardslash.chevron.right",
        "view": "eye", "function": "function", "folder": "folder", "star": "star", "bookmark": "bookmark", "file": "doc",
        "settings": "gearshape", "keyboard": "keyboard", "archive": "archivebox", "sidebar": "sidebar.left", "inspector": "sidebar.right",
        "stop": "stop.fill", "plan": "chart.bar.doc.horizontal", "layers": "square.stack.3d.up", "check": "checkmark",
        "warning": "exclamationmark.triangle", "info": "info.circle", "user": "person", "shield": "shield", "edit": "pencil",
        "search": "magnifyingglass", "import": "square.and.arrow.down", "export": "square.and.arrow.up.on.square",
    ]
    public static func symbol(_ name: String) -> String { map[name] ?? name }
    public static func image(_ name: String) -> Image { Image(systemName: symbol(name)) }
}
