import XCTest
@testable import LeogotoDropKit

final class FileAccessTests: XCTestCase {
    func testRevocationSurvivesReloadAndClearsOnPair() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        DropFileAccess.record("B", revoked: true, defaults: defaults)
        let reloaded = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(DropFileAccess.denial(for: "B", paired: false, defaults: reloaded), .revoked)
        XCTAssertEqual(DropFileAccess.denial(for: "C", paired: false, defaults: reloaded), .unpaired)
        XCTAssertNil(DropFileAccess.denial(for: "B", paired: true, defaults: reloaded))
        DropFileAccess.record("B", revoked: false, defaults: defaults)
        XCTAssertEqual(DropFileAccess.denial(for: "B", paired: false, defaults: defaults), .unpaired)
    }

    func testFileProbeAndLegacyHello() throws {
        let decoder = JSONDecoder()
        let hello = try decoder.decode(SyncRequest.self, from: Data(#"{"method":"hello"}"#.utf8))
        XCTAssertNil(hello.checkFileAccess)
        XCTAssertNil(try decoder.decode(SyncResponse.self, from: Data(#"{"ok":true}"#.utf8)).fileAccess)
        let response = SyncResponse(fileAccess: .revoked, ok: false)
        let data = try JSONEncoder().encode(response)
        let reply = try decoder.decode(SyncResponse.self, from: data)
        XCTAssertEqual(reply.fileAccess?.localizedDescription, "对方已经解除与你的配对，无法发送")
    }
}
