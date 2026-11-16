# 0001. Mac colours are generated from the web tokens

- **Decision:** Proposed
- **Implementation:** Implemented
- **Where:** `tools/gen-tokens.py`, `Sources/OpenAsyMacTheme/OAMacTokens.swift`
- **Area:** Styling

## Context

Platform decision 0007 asks for system, light and dark in every product, and UI 0001 keeps every colour as a token
with a light and a dark value. A Mac app drawn with hand-picked colours would drift from the web products, and AppKit
cannot read CSS variables.

## Decision

- `tools/gen-tokens.py` reads `ui/src/styles/theme.css` from a checkout of @openasy/ui next to the kit, resolves
  `var()` and `color-mix()` in oklab and srgb, and writes one Swift table with both themes. The file is never edited by
  hand; CI checks that it is current.
- Every colour is a dynamic `NSColor` that resolves for the window's appearance, so system, light and dark follow
  `NSApp.appearance` (`OAMacAppearance`) without redrawing code.
- Roles the web palette has no token for (the window frame, panels between surfaces, code colours, the overlay
  behind sheets) are derived from tokens with `color-mix()` in the generator, and the mapping is written in the README.
- The generator refuses a table where text or code colours fall under 4.5:1 on the surfaces they are drawn on.

## Consequences

- A change to the web palette reaches the Mac apps with one command and one review of the generated file.
- When @openasy/ui adds code colours, the generator reads them instead of deriving them.
- A white-labelled accent (`BrandProvider`) is not read on the Mac yet.
