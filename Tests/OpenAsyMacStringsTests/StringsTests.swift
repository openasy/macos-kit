import XCTest
@testable import OpenAsyMacStrings

final class StringsTests: XCTestCase {
    func testKitStringsIn11Languages() {
        for code in ["tr", "en", "de", "es", "fr", "pt-BR", "it", "nl", "ru", "ja", "ko"] {
            let l = OAMacL10n(bundle: .module, directory: "none", forced: code)
            XCTAssertNotEqual(l.t("kit_theme"), "kit_theme", code)
        }
    }
    func testFillAndNamed() {
        XCTAssertEqual(OAMacL10n.fill("%s, free software", ["AGPL-3.0"]), "AGPL-3.0, free software")
        XCTAssertEqual(OAMacL10n.fill("%2$s %1$s %%", ["a", "b"]), "b a %")
        let l = OAMacL10n(bundle: .module, directory: "none", forced: "tr")
        XCTAssertEqual(l.t("kit_about", "Schema"), "Schema Hakkında")
    }
    func testPlurals() {
        XCTAssertEqual(OAMacPlural.category(1, "ru"), "one")
        XCTAssertEqual(OAMacPlural.category(3, "ru"), "few")
        XCTAssertEqual(OAMacPlural.category(11, "ru"), "many")
        XCTAssertEqual(OAMacPlural.category(0, "fr"), "one")
        XCTAssertEqual(OAMacPlural.category(5, "ja"), "other")
    }
}
