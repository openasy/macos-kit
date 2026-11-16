import XCTest
@testable import OpenAsyMacTheme

final class ThemeTests: XCTestCase {
    func testColorsMatchOpenAsyTokens() {
        // @openasy/ui theme.css: --oa-accent dark #7096ff, light #1f4fd8; --oa-canvas dark #0f1a2e, light #f5f6f8
        let k = OAMacTheme.openasy
        XCTAssertEqual(k.id, "openasy")
        XCTAssertEqual(k.dark.accent, 0xFF7096FF)
        XCTAssertEqual(k.light.accent, 0xFF1F4FD8)
        XCTAssertEqual(k.dark.bg, 0xFF0F1A2E)
        XCTAssertEqual(k.light.bg, 0xFFF5F6F8)
        XCTAssertEqual(k.light.text, 0xFF11161D)
        XCTAssertEqual(k.dark.text, 0xFFE8EEF7)
    }

    func testDynamicColorFollowsAppearance() {
        let k = OAMacTheme.openasy
        var dark: NSColor?, light: NSColor?
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance { dark = k.nsAccent.usingColorSpace(.sRGB) }
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance { light = k.nsAccent.usingColorSpace(.sRGB) }
        XCTAssertEqual(Int((dark!.redComponent * 255).rounded()), 0x70)
        XCTAssertEqual(Int((light!.redComponent * 255).rounded()), 0x1F)
    }
}
