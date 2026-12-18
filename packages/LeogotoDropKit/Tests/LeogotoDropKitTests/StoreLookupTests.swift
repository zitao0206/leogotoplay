import XCTest
@testable import LeogotoDropKit

final class StoreLookupTests: XCTestCase {
    func testVersionAndPlatform() throws {
        let url = try XCTUnwrap(URL(string: "https://apps.apple.com/app/id123"))
        let lookup = DropStoreLookup(results: [
            .init(bundleId: "test", kind: "software", version: "1.10", trackViewUrl: url)
        ])
        XCTAssertEqual(lookup.result(bundle: "test", kind: "software", installed: "1.9"), .newer("1.10", url))
        XCTAssertEqual(lookup.result(bundle: "test", kind: "software", installed: "1.10.0"), .current)
        XCTAssertEqual(lookup.result(bundle: "test", kind: "mac-software", installed: "1"), .unavailable)
        XCTAssertEqual(lookup.result(bundle: "other", kind: "software", installed: "1"), .unavailable)
        XCTAssertEqual(lookup.result(bundle: "test", kind: "software", installed: "unknown"), .unavailable)
    }
}
