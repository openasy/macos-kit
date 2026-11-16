import AppKit
import SwiftUI
import OpenAsyMacTheme
import OpenAsyMacStrings
import OpenAsyMacForms

/// OpenAsy's addresses. A Mac app links to its own repository; these are the ones every app shares.
public enum OAMacLinks {
    public static let website = URL(string: "https://openasy.github.io")!
    public static let organization = URL(string: "https://github.com/openasy")!
    /// `<repository>/issues`
    public static func issues(_ repository: URL) -> URL { repository.appendingPathComponent("issues") }
    /// `<repository>/releases/tag/v<version>`
    public static func release(_ repository: URL, version: String) -> URL {
        repository.appendingPathComponent("releases/tag/v\(version)")
    }
}

/// Share: the operating system's share menu (NSSharingServicePicker). What is shared is the user's own file.
@MainActor
public enum OAMacShare {
    /// Writes the file to a temporary folder and opens the share picker next to `view`
    public static func share(data: Data, fileName: String, from view: NSView?) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName)
        guard (try? data.write(to: url)) != nil else { return }
        share(items: [url], from: view)
    }

    public static func share(items: [Any], from view: NSView?) {
        guard let view = view ?? NSApp.keyWindow?.contentView else { return }
        let picker = NSSharingServicePicker(items: items)
        let p = view.window?.mouseLocationOutsideOfEventStream ?? .zero
        let local = view.convert(p, from: nil)
        picker.show(relativeTo: NSRect(origin: local, size: CGSize(width: 1, height: 1)), of: view, preferredEdge: .minY)
    }

    /// The Share submenu (File, Share): the system's sharing services
    public static func menuItems(for items: [Any]) -> [NSMenuItem] {
        NSSharingService.sharingServices(forItems: items).map { s in
            let mi = NSMenuItem(title: s.menuItemTitle, action: nil, keyEquivalent: "")
            mi.image = s.image
            mi.representedObject = s
            return mi
        }
    }
}

/// One piece of open-source software the app is built on (About › Open-source licences)
public struct OAMacLicense: Codable, Identifiable, Hashable {
    public var name: String
    /// SPDX identifier, such as MIT, or "Public domain"
    public var license: String
    public var url: String?
    public var id: String { name }
    public init(name: String, license: String, url: String? = nil) { self.name = name; self.license = license; self.url = url }
}

public struct OAMacAboutInfo {
    public var name: String
    public var version: String
    public var build: String
    /// The app's own licence, such as AGPL-3.0-only
    public var license: String
    /// The source code, such as https://github.com/openasy/database-client
    public var repository: URL
    public var icon: NSImage?
    public var licenses: [OAMacLicense]
    public var note: String
    public init(name: String, version: String, build: String, license: String, repository: URL, icon: NSImage?,
                licenses: [OAMacLicense], note: String) {
        self.name = name; self.version = version; self.build = build; self.license = license; self.repository = repository
        self.icon = icon; self.licenses = licenses; self.note = note
    }

    public static func fromBundle(repository: URL, license: String, note: String, licenses: [OAMacLicense] = []) -> OAMacAboutInfo {
        let b = Bundle.main
        return OAMacAboutInfo(name: b.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "",
                              version: b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                              build: b.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
                              license: license, repository: repository, icon: NSApp.applicationIconImage, licenses: licenses, note: note)
    }

    /// "AGPL-3.0" for the SPDX ids of the AGPL, as the web About page writes it
    public var licenseName: String { license.hasPrefix("AGPL-3.0") ? "AGPL-3.0" : license }
}

/// About window: icon, name, version, the app's licence, a note, its source code, issues, the OpenAsy website and
/// the open-source software it is built on (ADR 0008: every product names its version and licence and links its source).
public struct OAMacAboutView: View {
    let info: OAMacAboutInfo
    let l10n: OAMacL10n
    @State private var showLicenses = false
    @Environment(\.oaMac) private var t
    public init(info: OAMacAboutInfo, l10n: OAMacL10n) { self.info = info; self.l10n = l10n }

    public var body: some View {
        VStack(spacing: 10) {
            if let icon = info.icon { Image(nsImage: icon).resizable().frame(width: 72, height: 72).accessibilityHidden(true) }
            Text(info.name).font(OAMacFont.sans(18, .semibold)).foregroundStyle(t.text)
            Text(l10n.t("kit_about_version") + " \(info.version) (\(info.build)) · " + l10n.t("kit_free_software", info.licenseName))
                .font(OAMacFont.sans(12)).foregroundStyle(t.text2).textSelection(.enabled)
            Text(info.note).font(OAMacFont.sans(12)).foregroundStyle(t.text2).multilineTextAlignment(.center).frame(maxWidth: 360)
            HStack(spacing: 8) {
                Button(l10n.t("kit_source_code")) { NSWorkspace.shared.open(info.repository) }.buttonStyle(.oa(.secondary, .small))
                Button(l10n.t("kit_report_issue")) { NSWorkspace.shared.open(OAMacLinks.issues(info.repository)) }.buttonStyle(.oa(.secondary, .small))
                Button(l10n.t("kit_licenses")) { showLicenses.toggle() }.buttonStyle(.oa(.secondary, .small))
            }
            Button(l10n.t("kit_website")) { NSWorkspace.shared.open(OAMacLinks.website) }.buttonStyle(.oa(.plain, .small))
            if showLicenses {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(info.licenses) { l in
                            HStack {
                                Text(l.name).font(OAMacFont.mono(11.5)).foregroundStyle(t.text)
                                Spacer()
                                Text(l.license).font(OAMacFont.sans(11.5)).foregroundStyle(t.text2)
                            }
                        }
                    }.padding(10)
                }
                .frame(height: 160)
                .background(t.panel2, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(24)
        .frame(width: 440)
        .background(t.panel)
    }
}

/// Settings, General: appearance and language (the app's own rows in `extra`)
public struct OAMacGeneralSettings<Extra: View>: View {
    let l10n: OAMacL10n
    let extra: Extra
    @State private var appearance = OAMacAppearance.system
    @Environment(\.oaMac) private var t
    public init(l10n: OAMacL10n, @ViewBuilder extra: () -> Extra) { self.l10n = l10n; self.extra = extra() }

    public var body: some View {
        Form {
            Picker(l10n.t("kit_appearance"), selection: $appearance) {
                Text(l10n.t("kit_theme_system")).tag(OAMacAppearance.system)
                Text(l10n.t("kit_theme_light")).tag(OAMacAppearance.light)
                Text(l10n.t("kit_theme_dark")).tag(OAMacAppearance.dark)
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { _, v in OAMacAppearance.saved = v }
            Picker(l10n.t("kit_language"), selection: Binding(get: { l10n.code }, set: { l10n.select($0) })) {
                ForEach(l10n.available) { Text($0.nativeName).tag($0.code) }
            }
            Text(l10n.t("kit_language_note")).font(OAMacFont.sans(11)).foregroundStyle(t.text2)
            extra
        }
        .formStyle(.grouped)
        .onAppear { appearance = OAMacAppearance.saved }
    }
}
