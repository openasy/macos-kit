# Changelog

The kit follows [semantic versioning](https://semver.org). Apps build it from source; the version is a record.

## 0.1.0 (unreleased)

- First release as OpenAsy's Mac library, from the code of an earlier private library, with a fresh history.
  Apache-2.0, as platform decision 0008 asks of the libraries the products embed.
- `OpenAsyMacTheme`: OpenAsy's light and dark themes generated from @openasy/ui `theme.css` (`tools/gen-tokens.py`,
  oklab `color-mix()`, a contrast check), code colours derived from the chart and status tokens.
- `OpenAsyMacStrings`: 11 languages, `{name}` and printf formats, CLDR plurals.
- `OpenAsyMacShell`, `OpenAsyMacForms`, `OpenAsyMacGrid`, `OpenAsyMacCode` (CodeEditTextView with diagnostics,
  highlights and completion), `OpenAsyMacCanvas` (canvas and minimap).
- `OpenAsyMacNet`: SSH tunnels, known hosts, TLS, the keychain with shared access groups.
- `OpenAsyMacData`: backup ZIPs, JSON stores, bookmarks, app groups, coordinated files, Darwin notifications.
- `OpenAsyMacMore`: About with version, licence, source code, issues and open-source licences; general settings; share.
- `OpenAsyMacDB`: PostgreSQL and Redshift, MySQL and MariaDB, SQLite; schema reading, DDL, data editing SQL, schema
  differences, users and grants, EXPLAIN; the shared connection list (`openasy-db-connections`, app group and keychain
  group `47QC6LXXDZ.com.openasy.db`, keychain service `com.openasy.db`).
- `Vendor/`: changed postgres-nio (text results), mysql-nio (SSH channel, text query), CodeEditTextView.
- `tools/check-all.sh`, `tools/db-test.sh`, `Sample/`.
