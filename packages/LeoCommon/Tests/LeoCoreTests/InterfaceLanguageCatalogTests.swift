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
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["zh-Hant-HK"]), "zh-HK")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["zh_Hant_TW"]), "zh-TW")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["sr-Cyrl-RS"]), "sr-Cyrl")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["pt-BR"]), "pt-BR")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["pt-AO"]), "pt-PT")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["zh-Hant"]), "zh-TW")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["sr-RS"]), "sr-Latn")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["sv-SE"]), "sv")
        XCTAssertEqual(InterfaceLanguageCatalog.matchSystem(preferred: ["xx-YY"]), "en")
    }

    func testLanguagePickerShowsAllVariantsAndSearchesLocalizedSystemTitle() {
        let all = InterfaceLanguageCatalog.options(matching: "", systemTitle: "Följ systemet")
        XCTAssertEqual(all, InterfaceLanguageCatalog.all)
        XCTAssertEqual(Set(all.dropFirst().map(\.code)), InterfaceLanguageCatalog.shippedCodes)
        let result = InterfaceLanguageCatalog.options(matching: "följ", systemTitle: "Följ systemet")
        XCTAssertEqual(result, [InterfaceLanguageCatalog.systemOption])
        let subset = InterfaceLanguageCatalog.options(matching: "", systemTitle: "System", supportedCodes: ["sv"])
        XCTAssertEqual(subset.map(\.code), ["system", "sv"])
    }

    func testTranslationMatchingSourceAndSeparateResourceBundles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func bundle(_ name: String, _ translation: String) throws -> Bundle {
            let url = root.appendingPathComponent(name + ".bundle")
            for (language, value) in ["zh-TW": translation, "en": "Done"] {
                let folder = url.appendingPathComponent(language + ".lproj")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try "\"完成\" = \"\(value)\";".write(to: folder.appendingPathComponent("Localizable.strings"),
                                                  atomically: true, encoding: .utf8)
            }
            return try XCTUnwrap(Bundle(url: url))
        }
        let controller = InterfaceLanguageController(
            preference: .init(defaultsKey: UUID().uuidString, fallbackCode: "zh-TW")
        )
        XCTAssertEqual(controller.text("完成", bundle: try bundle("First", "完成")), "完成")
        XCTAssertEqual(controller.text("完成", bundle: try bundle("Second", "已完成")), "已完成")
    }

    #if os(macOS)
    func testStorePreservesSystemChoiceAndProductIsolation() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preference = InterfaceLanguagePreference(defaultsKey: "memo", fallbackCode: "system")
        let memo = InterfaceLanguageStore(preference: preference, defaults: defaults)
        let other = InterfaceLanguageStore(preference: .init(defaultsKey: "other"), defaults: defaults)
        XCTAssertTrue(memo.selectionTitle(systemTitle: "System").hasPrefix("System · "))
        memo.set(code: "sv")
        XCTAssertEqual(memo.selectionTitle(systemTitle: "System"), "Svenska")
        XCTAssertEqual(InterfaceLanguageStore(preference: preference, defaults: defaults).currentCode, "sv")
        XCTAssertEqual(other.currentCode, "en")
        memo.set(code: "system")
        XCTAssertEqual(defaults.string(forKey: "memo"), "system")
    }
    #endif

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
