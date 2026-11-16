# Vendor: changed third-party packages

Two database drivers live here with their source, because a database client needs two things upstream does not have.
Both are MIT licensed (changes are allowed; the copyright and licence text are kept). Test targets and documentation
were removed; the rest of the source is as upstream. To upgrade: copy the new upstream release and apply the changes
below again (`grep -rn OpenAsy Vendor/`).

| Package | Version | Licence | Change |
|---|---|---|---|
| `postgres-nio` (vapor/postgres-nio) | 1.33.3 | MIT | Results are requested **as text** (`.binary` to `.text` in `ExtendedQueryStateMachine` and `PostgresFrontendMessageEncoder`): every type arrives as the server writes it (numeric, interval, arrays, jsonb, inet, enums ...), with no binary decoder per type. `queryStream` `private` to `internal`. New file `OpenAsyTextQuery.swift`: `openAsyTextQuery(_:maxRows:logger:)` (column names on an empty result too, the command tag). |
| `mysql-nio` (vapor/mysql-nio) | 1.9.3 | MIT | New file `OpenAsyAdditions.swift`: `connect(establishedChannel:...)` (over the SSH tunnel's channel; no local port is opened) and `openAsyTextQuery(_:maxRows:)` over the text protocol (column names, rows affected, a flag for binary columns). |
| `CodeEditTextView` (CodeEditApp/CodeEditTextView) | 0.12.1 | MIT | Source unchanged; the SwiftLint build plugin (it stops the build when it cannot load sourcekitd, and asks for plugin approval in xcodebuild) and the test target were removed from `Package.swift`. |

Authentication: MySQLNIO supports `mysql_native_password` and `caching_sha2_password` (fast authentication; for full
authentication the password goes in plain text over TLS, or encrypted with the server's RSA key without TLS).
MariaDB's `client_ed25519` plugin is not supported; MariaDB's default `mysql_native_password` works.

## Licences

The kit is Apache-2.0; the vendored packages stay under their own licences, which allow that: `postgres-nio`,
`mysql-nio` and `CodeEditTextView` are MIT, and each folder keeps its `LICENSE` (and `postgres-nio` its `NOTICE.txt`)
unchanged. The packages resolved from GitHub are MIT (Citadel, BigInt) or Apache-2.0 (SwiftNIO, SwiftNIO SSL, SwiftNIO
SSH, swift-crypto and the other Apple packages). IBM Plex is under the SIL Open Font License
(`Sources/OpenAsyMacTheme/Resources/Fonts/OFL.txt`).

Upstream comments in `postgres-nio` and `CodeEditTextView` had em dashes; they were replaced with hyphens (comments
only), as OpenAsy's repositories keep no em dashes. Apply the same after an upgrade.
