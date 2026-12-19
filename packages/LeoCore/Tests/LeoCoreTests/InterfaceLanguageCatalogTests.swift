import XCTest
@testable import LeoCore

final class InterfaceLanguageCatalogTests: XCTestCase {
    func testCatalogMatchesTheLanguageScreen() {
        XCTAssertEqual(InterfaceLanguageCatalog.languages.count, 59)
        XCTAssertEqual(Set(InterfaceLanguageCatalog.languages.map(\.code)).count, 59)
        XCTAssertEqual(InterfaceLanguageCatalog.all.count, 60)
        XCTAssertEqual(InterfaceLanguageCatalog.all.first?.code, InterfaceLanguageOption.systemCode)
    }

    func testDisplayOrderPutsEnglishFirstAndChineseLast() {
        let codes = InterfaceLanguageCatalog.all.map(\.code)
        XCTAssertEqual(codes.prefix(2), [InterfaceLanguageOption.systemCode, "en"])
        XCTAssertEqual(Array(codes.suffix(3)), ["zh-TW", "zh-HK", "zh-Hans"])
        // 中间部分按英文名升序
        let middle = Array(codes.dropFirst(2).dropLast(3))
        XCTAssertEqual(middle, middle.sorted { lhs, rhs in
            let l = InterfaceLanguageCatalog.option(for: lhs)?.englishName ?? lhs
            let r = InterfaceLanguageCatalog.option(for: rhs)?.englishName ?? rhs
            return l < r
        })
    }

    func testChineseCodesNormalizeToSimplified() {
        XCTAssertEqual(InterfaceLanguageCatalog.normalize("zh"), "zh-Hans")
        XCTAssertEqual(InterfaceLanguageCatalog.normalize("zh-CN"), "zh-Hans")
        XCTAssertEqual(InterfaceLanguageCatalog.normalize("zh-Hant"), "zh-TW")
        XCTAssertEqual(InterfaceLanguageCatalog.baseCode(of: "pt-BR"), "pt")
        XCTAssertEqual(InterfaceLanguageCatalog.baseCode(of: "sr-Latn"), "sr")
    }

    func testSystemLanguageMatching() {
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["pt-BR"]), "pt-BR")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["pt-AO"]), "pt-PT")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["zh-Hant"]), "zh-TW")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["sr-RS"]), "sr-Latn")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["sv-SE"]), "sv")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["xx-YY"]), "en")
    }

    func testUnknownSelectionFallsBackToEnglish() {
        XCTAssertEqual(InterfaceLanguageCatalog.resolve("klingon"), "en")
        XCTAssertEqual(InterfaceLanguageCatalog.resolve("system", preferred: ["de-AT"]), "de")
        XCTAssertEqual(InterfaceLanguageCatalog.resolve("zh"), "zh-Hans")
    }

    func testSearchMatchesNativeEnglishAndCode() {
        let german = InterfaceLanguageCatalog.option(for: "de")
        XCTAssertEqual(german?.matches("deu"), true)
        XCTAssertEqual(german?.matches("GER"), true)
        XCTAssertEqual(german?.matches("Deutsch"), true)
        XCTAssertEqual(InterfaceLanguageCatalog.option(for: "zh-HK")?.matches("香港"), true)
        XCTAssertEqual(InterfaceLanguageCatalog.option(for: "vi")?.matches("viet"), true)
    }

    func testStoreKeepsWorkingAcrossCodes() {
        let defaults = UserDefaults(suiteName: "leocore.language.tests")!
        let key = "test.language"
        defaults.removeObject(forKey: key)
        let preference = InterfaceLanguagePreference(defaultsKey: key)
        let controller = InterfaceLanguageController(preference: preference, defaults: defaults)

        XCTAssertEqual(controller.currentCode, "en")
        XCTAssertTrue(controller.set(code: "pt-BR"))
        XCTAssertEqual(controller.currentCode, "pt-BR")
        XCTAssertEqual(controller.selectionCode, "pt-BR")
        XCTAssertEqual(defaults.string(forKey: key), "pt-BR")
        XCTAssertEqual(controller.current, .en)

        XCTAssertTrue(controller.set(code: "de"))
        XCTAssertEqual(controller.current, .de)

        XCTAssertTrue(controller.set(code: "system"))
        XCTAssertEqual(controller.selectionCode, "system")
        XCTAssertEqual(defaults.string(forKey: key), "system")
    }

    func testLegacyValuesStillResolve() {
        let defaults = UserDefaults(suiteName: "leocore.language.legacy")!
        let key = "legacy.language"
        defaults.set("中文", forKey: key)
        let preference = InterfaceLanguagePreference(defaultsKey: key)
        XCTAssertEqual(preference.load(from: defaults), .zh)
        XCTAssertEqual(InterfaceLanguageCatalog.resolve(preference.loadSelection(from: defaults)), "zh-Hans")
    }
}
