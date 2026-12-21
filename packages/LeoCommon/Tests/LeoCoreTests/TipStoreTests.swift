import XCTest
@testable import LeoCore

final class TipStoreTests: XCTestCase {
    private enum TipsA: TipConfiguration {
        static let productIDs = ["a.1", "a.2"]
        static let cachePrefix = "test.tips.a"
    }
    private enum TipsB: TipConfiguration {
        static let productIDs = ["b.1"]
        static let cachePrefix = "test.tips.b"
    }

    @MainActor func testIndependentProductsAndPriceCaches() async {
        let key = TipsA.cachePrefix + ".tips.prices.v1"
        UserDefaults.standard.set(["a.1":"€1"], forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let a = TipStore<TipsA>()
        let b = TipStore<TipsB>()
        XCTAssertEqual(a.tiers.map(\.id), TipsA.productIDs)
        XCTAssertEqual(a.tiers.first?.priceText, "€1")
        XCTAssertEqual(b.tiers.map(\.id), TipsB.productIDs)
        XCTAssertTrue(b.cachedPrices.isEmpty)
        XCTAssertFalse(a.tiers.contains(where: \.isLive))
    }
}
