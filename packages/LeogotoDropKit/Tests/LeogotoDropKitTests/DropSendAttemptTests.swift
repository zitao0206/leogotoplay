import XCTest
@testable import LeogotoDropKit

final class DropSendAttemptTests: XCTestCase {
    func testCancelledSendCannotStartAnotherChannelOrCancelRetry() throws {
        let first = DropSendAttempt(id: "file", deviceID: "phone")
        let retry = DropSendAttempt(id: "file", deviceID: "phone")
        first.cancel()
        first.cancel()
        XCTAssertThrowsError(try first.track([]))
        try retry.track([])
        XCTAssertFalse(retry.interrupted)
        XCTAssertNil(DropSendAttempt.current)
    }

    func testMissingAcknowledgementInterruptsAttempt() async throws {
        let send = DropSendAttempt(id: "text", deviceID: "mac", idleTimeout: 0.05)
        try send.track([])
        send.didSend()
        for _ in 0..<100 where !send.interrupted {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(send.interrupted)
        XCTAssertThrowsError(try send.track([]))
    }
}
