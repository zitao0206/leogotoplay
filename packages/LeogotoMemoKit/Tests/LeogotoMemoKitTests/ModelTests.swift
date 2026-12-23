import Foundation
import XCTest
import LeoAgent
@testable import LeogotoMemoKit

final class ModelTests: XCTestCase {
    func testOldConfigurationStillUsesItsService() throws {
        let data = Data(#"{"provider":"custom","baseURL":"http://localhost:11434/v1","model":"local"}"#.utf8)
        let profile = try JSONDecoder().decode(ModelProfile.self, from: data)
        XCTAssertTrue(try profile.client(key: "") is ChatAgent)
    }

    func testLocalProfileNeverFallsBackToRemote() throws {
        var profile = ModelProfile()
        profile.builtIn = true
        XCTAssertThrowsError(try profile.client(key: "ignore"))
        profile.builtIn = false
        profile.localService = true
        XCTAssertThrowsError(try profile.client(key: "ignore"))
    }

    #if os(macOS)
    func testInvalidModelDoesNotMakeARequest() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gguf")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("version https://git-lfs.github.com/spec/v1".utf8).write(to: file)
        var profile = ModelProfile(file: GGUFReference(url: file))
        profile.baseURL = "https://example.org/v1"
        let client = try profile.client(key: "ignore")
        XCTAssertTrue(client is GGUFAgent)
        do {
            _ = try await client.reply(instruction: "translate", input: "hello")
            XCTFail("A Git LFS pointer must not load as a GGUF")
        } catch { XCTAssertEqual(error as? GGUFError, .unsupported) }
        try FileManager.default.removeItem(at: file)
        do {
            _ = try await client.reply(instruction: "translate", input: "hello")
            XCTFail("Missing file should require re-selection")
        } catch { XCTAssertEqual(error as? GGUFError, .inaccessible) }
    }

    func testRealLocalModel() async throws {
        guard let path = ProcessInfo.processInfo.environment["LEOMEMO_TEST_GGUF"] else {
            throw XCTSkip("Set LEOMEMO_TEST_GGUF to a local instruct model")
        }
        let file = URL(fileURLWithPath: path)
        let profile = ModelProfile(file: GGUFReference(url: file))
        let saved = try JSONEncoder().encode(profile)
        let restored = try JSONDecoder().decode(ModelProfile.self, from: saved)
        let client = try restored.client(key: "")
        let coach = MemoCoach(agent: client)
        let translation = try await coach.translate("Good morning!", to: "zh-Hans")
        print("LeoMemo translation:", translation)
        XCTAssertNotNil(translation.range(of: "[一-龥]", options: .regularExpression))
        let card = MemoCard(bookID: UUID(), front: "apple", back: "PRIVATE-TEST")
        let hint = try await coach.hint(for: card, language: "zh-Hans")
        print("LeoMemo hint:", hint)
        XCTAssertFalse(hint.isEmpty)
        XCTAssertFalse(hint.contains("PRIVATE-TEST"))
        let second = try await coach.translate("I love reading books.", to: "zh-Hans")
        print("LeoMemo second translation:", second)
        XCTAssertFalse(second.isEmpty)
        XCTAssertNotEqual(second, translation)
    }
    #endif
}
