import Foundation

public protocol TextAgent: Sendable {
    func reply(instruction: String, input: String) async throws -> String
}

public enum AgentError: Error, Equatable {
    case invalidConfiguration, invalidReply
    case http(Int, message: String?)
}

/// Base URL is the service root including its optional version path.
public struct ChatAgent: TextAgent {
    private let endpoint: URL
    private let timeout: TimeInterval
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
        self.timeout = isLocal ? 180 : 35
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
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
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
        guard (200..<300).contains(status) else {
            throw AgentError.http(status, message: serverMessage(data))
        }
        guard let reply = try? JSONDecoder().decode(Response.self, from: data),
              let text = reply.choices.first?.message.content.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { throw AgentError.invalidReply }
        return text
    }

    static func serverMessage(_ data: Data) -> String? {
        struct ErrorResponse: Decodable {
            struct Detail: Decodable { let message: String? }
            let error: Detail?
            let message: String?
        }
        guard let response = try? JSONDecoder().decode(ErrorResponse.self, from: data),
              var message = response.error?.message ?? response.message else { return nil }
        // Never surface credentials echoed by a provider's error response.
        message = message.replacingOccurrences(
            of: #"(?i)(api[ _-]?key|key)(?:\s+provided)?\s*[:=]\s*[^\s,;]+"#,
            with: "$1: [hidden]",
            options: .regularExpression
        )
        message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? nil : String(message.prefix(500))
    }

    fileprivate static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }

    public func reply(instruction: String, input: String) async throws -> String {
        let session = Self.session()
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

/// For separately managed local runtimes (e.g. Ollama, MLX LM or LM Studio).
/// Neither a cloud credential nor an arbitrary remote host is accepted here.
public struct LocalChatService: Sendable {
    public let baseURL: URL

    public init(_ value: String) throws {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), ["localhost", "127.0.0.1"].contains(url.host?.lowercased()),
              ["http", "https"].contains(url.scheme?.lowercased()),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            throw AgentError.invalidConfiguration
        }
        self.baseURL = url.path.isEmpty || url.path == "/" ? url.appendingPathComponent("v1") : url
    }

    public func client(model: String) throws -> ChatAgent {
        try ChatAgent(baseURL: baseURL.absoluteString, model: model, key: "")
    }

    public func models() async throws -> [String] {
        let request = URLRequest(url: baseURL.appendingPathComponent("models"),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let session = ChatAgent.session()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AgentError.invalidReply }
        return try Self.modelIDs(data, status: http.statusCode)
    }

    static func modelIDs(_ data: Data, status: Int) throws -> [String] {
        struct Catalog: Decodable {
            struct Model: Decodable { let id: String }
            let data: [Model]
        }
        guard (200..<300).contains(status) else {
            throw AgentError.http(status, message: ChatAgent.serverMessage(data))
        }
        guard let result = try? JSONDecoder().decode(Catalog.self, from: data) else { throw AgentError.invalidReply }
        return Set(result.data.map { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) }
                   .filter { !$0.isEmpty }).sorted()
    }
}
