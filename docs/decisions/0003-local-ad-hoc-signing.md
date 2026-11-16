# 0003. Local builds sign themselves ad hoc

- **Decision:** Proposed
- **Implementation:** Implemented
- **Where:** the apps' `scripts/adhoc-sign.sh` and `project.yml` (`CODE_SIGNING_ALLOWED`, `OA_ADHOC_SIGN`)
- **Area:** Engineering

## Context

An app group needs a provisioning profile when Xcode signs, and macOS refuses to open an ad-hoc signed app that
carries `keychain-access-groups`. Contributors and CI have no OpenAsy certificates, but should still build, run and
test the sandboxed app.

## Decision

- Local builds are not signed by Xcode (`CODE_SIGNING_ALLOWED=NO`); a build phase signs them ad hoc with their
  entitlements. Test builds add only the exceptions Xcode's own test signature has.
- Debug builds leave `keychain-access-groups` out; `OAKeychain` then works without a group.
- Releases are Developer ID signed and notarized by team `47QC6LXXDZ`, the maintainer's Apple account, overriding
  both settings. The app group and keychain group ids start with this team id, so every app that shares connections
  is signed by the same team. No certificate or credential is kept in a
  repository.

## Consequences

- Anyone can clone, build and test without an Apple account.
- A local release build carries the full entitlements and does not open; it is a build check only.
