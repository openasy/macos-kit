# 0002. Mac apps that work on the same databases share one connection list

- **Decision:** Proposed
- **Implementation:** Implemented
- **Where:** `OpenAsyMacDB` (`OADBConnection`, `OADBConnectionStore`, `OADBConnectionBookmarks`), `OpenAsyMacNet` (`OAKeychain`)
- **Area:** Data

## Context

OpenAsy Database Client and OpenAsy Schema both connect to the user's databases. Asking for every host, user and
password twice, and keeping two lists that drift apart, is work the apps can do for people.

## Decision

- One file, `connections.json` in the app group container `47QC6LXXDZ.com.openasy.db` (debug builds use a `.dev`
  group), with `{"format": "openasy-db-connections", "version": 1, ...}`. `version` grows only with an incompatible
  change; fields an app does not know are written back unchanged.
- Every change is a coordinated read, change and write, then a Darwin notification, so two apps open at once never
  overwrite each other's records.
- Passwords stay in the keychain's shared access group (service `com.openasy.db`), never in the file and never in a
  backup, and are never synced to iCloud.
- Security-scoped bookmarks cannot cross apps: each app keeps its own by connection id and asks for a file once.
- Without the entitlement the store falls back to the app's own folder and nothing is shared.

## Consequences

- Both apps must be signed by the same team and carry the same app group and keychain group.
- A newer file format makes older apps read the list without writing it.
