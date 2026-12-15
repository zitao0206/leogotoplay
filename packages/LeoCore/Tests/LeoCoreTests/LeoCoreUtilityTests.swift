import XCTest
@testable import LeoCore

final class LeoCoreUtilityTests: XCTestCase {
    func testTextTemplateFillAndSingularization() {
        XCTAssertEqual(TextTemplate.fill("{1} items in {2}", [1, "Pool"]), "1 items in Pool")
        XCTAssertEqual(TextTemplate.singularizeEnglish("1 items in Pool"), "1 item in Pool")
        XCTAssertEqual(TextTemplate.fill("{0} {3}", ["A"]), "{0} {3}")
    }

    func testLanguageOrderIsStable() {
        XCTAssertEqual(AppLanguage.selectionOrder, [.en, .de, .fr, .es, .zh])
        XCTAssertEqual(AppLanguage.zh.displayName, "中文")
    }

    func testDateTextUsesStableFormat() {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 15
        components.timeZone = TimeZone(secondsFromGMT: 0)
        let date = Calendar(identifier: .gregorian).date(from: components)!
        XCTAssertEqual(DateText.ymd(date), "2026-12-15")
    }

    func testSubscriptionConfigurationPreservesProductIdentity() {
        let configuration = SubscriptionConfiguration(
            productID: "com.example.pool.yearly",
            fallbackPrice: "$9.99"
        )
        XCTAssertEqual(configuration.productID, "com.example.pool.yearly")
        XCTAssertEqual(configuration.fallbackPrice, "$9.99")
        XCTAssertFalse(configuration.messages.productMissing.isEmpty)
    }
}
