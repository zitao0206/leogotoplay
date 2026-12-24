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

    func testAcceptsLocalHTTPAndEmptyKey() throws {
        let agent = try ChatAgent(baseURL: "http://localhost:11434/v1", model: "qwen2.5:7b", key: "")
        let request = try agent.request(instruction: "teach", input: "apple")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testReply() throws {
        let data = Data(#"{"choices":[{"message":{"content":" ok "}}]}"#.utf8)
        XCTAssertEqual(try ChatAgent.parse(data, status: 200), "ok")
        XCTAssertThrowsError(try ChatAgent.parse(data, status: 401))
        XCTAssertThrowsError(try ChatAgent.parse(Data(), status: 200))
    }

    func testHTTPErrorIncludesSanitizedProviderMessage() {
        let data = Data(#"{"error":{"message":"Authentication Fails, Your api key: ****1234 is invalid"}}"#.utf8)
        XCTAssertThrowsError(try ChatAgent.parse(data, status: 401)) { error in
            guard case .http(let status, let message) = error as? AgentError else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(status, 401)
            XCTAssertEqual(message, "Authentication Fails, Your api key: [hidden] is invalid")
            XCTAssertFalse(message?.contains("1234") == true)
        }
        let openAI = Data(#"{"error":{"message":"Incorrect API key provided: abc123. Check your key."}}"#.utf8)
        XCTAssertEqual(ChatAgent.serverMessage(openAI), "Incorrect API key: [hidden] Check your key.")
    }
}

extension ChatAgentTests {
    func testServiceIsOnlyLoopbackAndDoesNotSendKey() throws {
        for badValue in ["https://example.com/v1", "http://localhost@example.com",
                         "http://localhost.evil", "http://127.0.0.1/?key=secret"] {
            XCTAssertThrowsError(try LocalChatService(badValue))
        }
        let service = try LocalChatService("http://127.0.0.1:1234")
        let request = try service.client(model: "x").request(instruction: "test", input: "test")
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:1234/v1/chat/completions")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testDiscovery() throws {
        let data = Data(#"{"data":[{"id":"B"},{"id":"A"},{"id":"B"},{"id":""}]}"#.utf8)
        XCTAssertEqual(try LocalChatService.modelIDs(data, status: 200), ["A", "B"])
        XCTAssertThrowsError(try LocalChatService.modelIDs(data, status: 403))
        XCTAssertThrowsError(try LocalChatService.modelIDs(Data(), status: 200))
    }
}
