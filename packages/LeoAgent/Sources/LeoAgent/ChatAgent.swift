import Foundation

public protocol TextAgent: Sendable {
    func reply(instruction: String, input: String) async throws -> String
}

public enum AgentError: Error, Equatable {
    case invalidConfiguration, invalidReply
    case http(Int)
}

/// Base URL is the service root including its optional version path.
public struct ChatAgent: TextAgent {
    private let endpoint: URL
    private let model: String
    private let key: String

    public init(baseURL: String, model: String, key: String) throws {
        guard let url = URL(string: baseURL),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw AgentError.invalidConfiguration }
        let scheme = url.scheme?.lowercased()
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && isLocal) else { throw AgentError.invalidConfiguration }
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty, trimmedKey.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            throw AgentError.invalidConfiguration
        }
        self.endpoint = url.appendingPathComponent("chat/completions")
        self.model = model
        self.key = trimmedKey
    }

    private struct Response: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message
        }
        let choices: [Choice]
    }

    func request(instruction: String, input: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
        request.httpMethod = "POST"
        if !key.isEmpty {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": model, "messages": [
                ["role": "system", "content": instruction],
                ["role": "user", "content": input]
            ]
        ])
        return request
    }

    static func parse(_ data: Data, status: Int) throws -> String {
        guard (200..<300).contains(status) else { throw AgentError.http(status) }
        guard let reply = try? JSONDecoder().decode(Response.self, from: data),
              let text = reply.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { throw AgentError.invalidReply }
        return text
    }

    public func reply(instruction: String, input: String) async throws -> String {
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request(instruction: instruction, input: input))
        guard let http = response as? HTTPURLResponse else { throw AgentError.invalidReply }
        return try Self.parse(data, status: http.statusCode)
    }
}

// Never forward credentials or prompts to a redirect target.
private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
