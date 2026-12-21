import XCTest
@testable import LeoAgent

final class ChatAgentTests: XCTestCase {
    func testRejectsUnsafeURLs() {
        for url in ["http://example.com", "https://user@example.com", "https://example.com/?key=foo", ""] {
            XCTAssertThrowsError(try ChatAgent(baseURL: url, model: "m", key: "test"))
        }
    }

    func testRequest() throws {
        let agent = try ChatAgent(baseURL: "https://example.org/v1/", model: "a", key: "secret")
        let request = try agent.request(instruction: "teach", input: "apple")
        XCTAssertEqual(request.url?.absoluteString, "https://example.org/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        let body = try XCTUnwrap(request.httpBody)
        XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("secret"))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((obj["messages"] as? [[String: String]])?.last?["content"], "apple")
    }

    func testReply() throws {
        let data = Data(#"{"choices":[{"message":{"content":" ok "}}]}"#.utf8)
        XCTAssertEqual(try ChatAgent.parse(data, status: 200), "ok")
        XCTAssertThrowsError(try ChatAgent.parse(data, status: 401))
        XCTAssertThrowsError(try ChatAgent.parse(Data(), status: 200))
    }
}
