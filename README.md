# macos-kit

[![CI](https://github.com/openasy/macos-kit/actions/workflows/ci.yml/badge.svg)](https://github.com/openasy/macos-kit/actions/workflows/ci.yml)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)](./Package.swift)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue)](./LICENSE)

The shared library of [OpenAsy](https://github.com/openasy)'s native macOS apps: **what a Mac app needs once, built
once**. Swift, SwiftUI and AppKit, as a Swift package for macOS 14 or newer. It is the Mac counterpart of
[@openasy/ui](https://github.com/openasy/ui): the same colours, from the same tokens, in light and dark, and the same
words for the same things. A part two apps need moves here; it is not copied.

Its first users are [OpenAsy Database Client](https://github.com/openasy/database-client) and
[OpenAsy Schema](https://github.com/openasy/schema).

```
@openasy/ui theme.css ──tools/gen-tokens.py──▶ OpenAsyMacTheme ──▶ every window, grid and editor, light and dark
                                               OpenAsyMacDB    ──▶ PostgreSQL, Redshift, MySQL, MariaDB, SQLite
                                               OpenAsyMacNet   ──▶ SSH tunnels, TLS, the keychain
```

## Use it in an app

Apps build the kit from source; there is no published release. The folders sit side by side: `macos-kit` and the app.

```yaml
# project.yml (XcodeGen)
packages:
  OpenAsyMacKit:
    path: ../macos-kit
targets:
  DatabaseClient:
    dependencies:
      - package: OpenAsyMacKit
        product: OpenAsyMacKit      # everything; or one by one: OpenAsyMacTheme, OpenAsyMacDB ...
```

```swift
import OpenAsyMacKit

OAMacFont.register()                                   // App.init
OAMacTheme.current = .openasy                          // the AppKit parts (grid, editor) read this theme
let l10n = OAMacL10n(bundle: .main, directory: "i18n") // the app's texts plus the kit's kit_* texts, 11 languages
WindowGroup { RootView().oaMacTheme(.openasy) }.windowStyle(.hiddenTitleBar)
```

## Modules

| Module | What is in it |
|---|---|
| `OpenAsyMacTheme` | `OAMacTheme.openasy` (light and dark, **generated** in `OAMacTokens.swift`; every colour is a dynamic `NSColor` that follows the window's appearance, a `Color` in SwiftUI), `@Environment(\.oaMac)`, `OAMacSyntax` (code colours), `OAMacAppearance` (System, Light, Dark; `openasy.theme`), `OAMacFont` (IBM Plex Sans and Mono, OFL), `OAMacMetrics`, `OAMacIcon` |
| `OpenAsyMacStrings` | `OAMacL10n` (the language inside the app; `t("k", "x")` in printf style and `t("k", ["name": x])` in the web's `{name}` style, plurals, `Intl`-like formats; choosing a language also writes `AppleLanguages` so the menus follow), `OAMacLocale.all` (11 languages), `OAMacPlural` (CLDR), `OAMacShortcut`, the kit's texts (`kit_*`) |
| `OpenAsyMacShell` | `OAMacWindow` (toolbar plus sidebar, content and inspector; flat surfaces, no system translucency), `OAStatusPill`, `OASourceRow`, `OASectionHeader`, `OATabBar` and `OATab`, `OAInspectorSection`, `OAKeyValue`, `OAStatusBar`, `OAEmptyState`, `OANotice`, `OAToastCenter` and `.oaToasts` |
| `OpenAsyMacForms` | `OAButtonStyle` (`.oaPrimary`, secondary, danger, plain; 22, 26 and 32 pt), `OAFieldStyle` (`.oa`, `.oaMono`), `OAFormRow` (right-aligned label), `OASecureField` (keychain note), `OASegmented`, `OASheet`, `OABox` |
| `OpenAsyMacGrid` | `OADataGrid` (view-based `NSTableView` that only builds visible rows; row numbers, NULL, edited, added and deleted rows painted, sorting, endless scrolling, Return to edit, Delete, Copy), `OADataGridSource`, `oaGridTSV` |
| `OpenAsyMacCode` | `OACodeView` (a CodeEditTextView wrapper: line numbers, a syntax colouring hook, diagnostics with underlines and gutter marks, line highlights, completion list), `OACodeController` (text, selection, focus, comment toggling) |
| `OpenAsyMacCanvas` | `OACanvasView` (drawing in world coordinates, scrolling, zoom, selection rectangle, grid and snapping, fit, PNG and PDF export) and `OACanvasMinimap` |
| `OpenAsyMacNet` | `OASSHTunnel` (Citadel and SwiftNIO SSH: Ed25519, RSA, ECDSA PEM, password; a direct TCP/IP channel, no local port), `OAKnownHosts` (fingerprint confirmation, `SHA256:...`), `OATLSConfig` (off, required, verify; custom CA, client certificate), `OAKeychain` (generic passwords, never synced; `accessGroup` for a shared group when the app is entitled, `move` for a one-time move) |
| `OpenAsyMacData` | `OAMacBackup<T>` (a `.<app>-backup` ZIP), `OAMacZip`, `OAMacJsonStore<T>`, `OAMacBookmark` (security-scoped bookmarks), `OAMacWrite.toUserFile` (writes to a file the user picked without side files in the sandbox), `OAMacAppGroup`, `OAMacEntitlements`, `OAMacCoordinatedFile` (read, change and write across processes), `OAMacDarwinNotify`, `OAJSON` |
| `OpenAsyMacMore` | `OAMacAboutView` and `OAMacAboutInfo` (version, licence, source code, issues, the open-source software the app is built on, as ADR 0008 asks of every product), `OAMacLicense`, `OAMacGeneralSettings` (appearance, language and the app's own rows), `OAMacShare` (`NSSharingServicePicker`), `OAMacLinks` |
| `OpenAsyMacDB` | Pluggable database engines: `DBEngine`, `DBSession`, `SQLDialect` and the `DBEngines` registry. PostgreSQL and Redshift (PostgresNIO), MySQL and MariaDB (MySQLNIO), SQLite (the system's libsqlite3). Schema reading (`listSchemas`, `listObjects`, `introspect`, `describe`, `createSQL`), DDL (`createTable`, `alterTable`, rebuilt tables on SQLite), data editing SQL (`editSQL`: by primary key, then a hidden row id, then all columns), filters and paging, `DBDiff` (schema differences with risk and a script), `DBUserAdmin` (accounts and roles, grants, masked password SQL), `DBExplain` (plan trees), `SQLText` (statement splitting, the statement under the cursor), `SQLLexer` (colouring and completion). The shared connection list: `OADBConnection` (unknown fields are kept), `OADBConnectionStore`, `OADBConnectionBookmarks` |
| `OpenAsyMacKit` | Everything at once (`@_exported import`) |

### A new database system

The UI only knows the protocols. A new system brings a `DBEngine` (connects and returns a `DBSession`), a `DBSession`
(`execute`, `cancel`, `close`), a `SQLDialect` (quoting, literals, schema reading, DDL; editing, filtering and paging SQL
come from a protocol extension and can be overridden) and, if it has accounts, a `DBUserAdmin`. One case in `DBKind`,
one line in `DBEngines.dialect(for:)`, and `DBEngines.register(_:)`. The UI does not change.

### Changed third-party packages (`Vendor/`)

`postgres-nio` (results as text, column names on an empty result), `mysql-nio` (a connection over the SSH channel, a
text protocol query), `CodeEditTextView` (SwiftLint plugin removed). Details and how to upgrade: `Vendor/VENDOR.md`.

## Theme

Colours are never written by hand. `tools/gen-tokens.py` reads `ui/src/styles/theme.css` from a checkout of
[openasy/ui](https://github.com/openasy/ui) next to this repository, resolves `var()` and `color-mix()` (oklab and
srgb, as browsers do), maps the tokens to the roles the kit draws with and writes `OAMacTokens.swift`. It refuses to
write a table where text or code colours fall under 4.5:1 on the surfaces they are drawn on.

| Kit role | Light | Dark |
|---|---|---|
| `chrome` (toolbar, sidebar, status bar) | `--oa-subtle` | `--oa-topbar` |
| `bg` | `--oa-canvas` | `--oa-canvas` |
| `panel2`, `field` | `--oa-surface` | `--oa-surface` |
| `panel` | surface and canvas, half and half (oklab) | surface and subtle, half and half (oklab) |
| `workspace` (behind grids and documents) | subtle and line, half and half (oklab) | `--oa-subtle` |
| `border`, `border2` | `--oa-line`, `--oa-line-strong` | same |
| `muted`, `text2`, `text` | `--oa-fg-subtle`, `--oa-fg-muted`, `--oa-fg` | same |
| `accent`, `accentHover`, `accentInk`, `accentText`, `accentBg` | `--oa-accent`, `--oa-accent-hover`, `--oa-accent-contrast`, `--oa-accent-text`, `--oa-accent-soft` | same |
| `accentLine` (focus and selection outlines) | accent 45% into surface (oklab) | same |
| `ok`, `warn`, `danger`, `dangerBg`, `warnBg` | `--oa-success`, `--oa-warning`, `--oa-danger`, `--oa-danger-soft`, `--oa-warning-soft` | same |
| `overlay` (behind sheets) | `rgb(17 22 29 / 0.4)` | `rgb(0 0 0 / 0.55)` |

What the web palette does not have is derived and written down here:

- **The window frame.** The web top bar is dark in both themes. On the Mac the toolbar and sidebar follow the
  system appearance, so light uses `--oa-subtle` and dark the top bar's navy, one step darker than the canvas.
- **Panels and the workspace** are half-way mixes of neighbouring surfaces, so a sidebar, a panel and a grid stay
  apart in both themes.
- **Code colours.** @openasy/ui has no syntax tokens yet: keywords use `--oa-accent-text`, types `--oa-chart-3` (teal)
  and strings `--oa-success` mixed toward `--oa-fg`, references `--oa-warning-text`, numbers `--oa-chart-4` (violet)
  mixed toward `--oa-fg`, comments `--oa-fg-subtle`. When the library adds code colours, the generator reads them
  instead.
- **Overlay.** No token; the shadow colour of each theme at a dialog's strength.

A white-labelled accent (`--oa-accent` from `BrandProvider`) is not read on the Mac yet: the apps use OpenAsy's own.

## Shared connections

OpenAsy Database Client and OpenAsy Schema keep one connection list. The file is `connections.json` in the app group
container `47QC6LXXDZ.com.openasy.db` (debug builds: `47QC6LXXDZ.com.openasy.db.dev`):

```json
{"format": "openasy-db-connections", "version": 1, "updatedAt": "...", "updatedBy": "database-client", "connections": [...]}
```

- `version` grows only with an incompatible change; a new field needs no new version, and fields an app does not
  know are written back as they were (`OADBConnection`).
- Reads and writes are coordinated across processes, and a Darwin notification tells the other app to read again
  (`OADBConnectionStore`).
- Passwords are in the keychain's shared access group, the same id, service `com.openasy.db`, accounts
  `conn:<id>:db` and `conn:<id>:ssh`. They are never synced to iCloud and never in a backup.
- File bookmarks (SQLite files, SSH keys, certificate authorities) cannot be shared between apps: each app keeps its
  own by connection id, and the other app asks for the file once.
- An app names its group in Info.plist (`OADBAppGroup`); the kit does not make one up. Without the entitlement
  `OADBConnectionStore.appGroup(_:app:fallback:)` falls back to the app's own folder.

## Network and the sandbox

The kit never goes online by itself. `OpenAsyMacNet` and `OpenAsyMacDB` connect only when the app asks, only to the
server the user gave. Nothing listens: the SSH tunnel is a channel inside the process, so `network.server` is not
needed. There is no analytics.

The sandbox entitlements belong to the app: `app-sandbox`, `network.client`, `files.user-selected.read-write`,
`files.bookmarks.app-scope`, `print`, and for the shared connections `application-groups` and
`keychain-access-groups`. Xcode does not sign an app group without a provisioning profile, and macOS does not open an
ad-hoc signed app with `keychain-access-groups`; so local builds sign themselves ad hoc after the build (see
`database-client/scripts/adhoc-sign.sh`) and debug builds leave the keychain group out (`OAKeychain` then works
without a group).

## Develop

```bash
tools/check-all.sh          # generated files current, swift build, swift test, the sample app, every app next to the kit
tools/db-test.sh            # OpenAsyMacDB against real servers (Docker: PostgreSQL 16, MySQL 8.4, MariaDB 11, OpenSSH)
python3 tools/gen-tokens.py # after a change to @openasy/ui's theme.css
```

The scripts use Xcode (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` by default, since `xcode-select`
may point at the Command Line Tools) and XcodeGen. `Sample/` is a small app with the kit's parts in both themes
(`cd Sample && xcodegen generate`).

## Licence

Apache-2.0, like every library the OpenAsy products embed (platform decision 0008); the apps built on it are
AGPL-3.0. The vendored packages keep their own licences (MIT, see `Vendor/`), and IBM Plex is under the SIL Open
Font License (`Sources/OpenAsyMacTheme/Resources/Fonts/OFL.txt`).
