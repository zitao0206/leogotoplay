import CryptoKit
import Foundation

/// 账号服务协议：当前用本地实现，接入后端时只替换实现，UI 与 AuthStore 不用改。
public protocol AuthServicing {
    func register(nickname: String, email: String, password: String) async throws -> AuthSession
    func login(email: String, password: String) async throws -> AuthSession
    func logout(token: String) async
}

/// 本地账号实现：账号数据带盐哈希后存放在沙盒，token 由 Keychain 保存。
/// 仅用于基础架构联调，生产环境请替换为服务端认证。
public actor LocalAuthService: AuthServicing {

    private struct StoredAccount: Codable {
        var id: UUID
        var nickname: String
        var email: String
        var salt: String
        var passwordHash: String
        var createdAt: Date
    }

    private let fileURL: URL
    private var accounts: [StoredAccount]

    public init(root: URL? = nil) {
        let resolvedRoot = root ?? VideoFileStore.shared.root
        fileURL = resolvedRoot.appendingPathComponent("accounts.json")
        accounts = LocalAuthService.load(from: fileURL)
    }

    public func register(nickname: String, email: String, password: String) async throws -> AuthSession {
        try await simulateLatency()
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isValidEmail(normalizedEmail) else { throw AuthError.invalidEmail }
        guard password.count >= 6 else { throw AuthError.passwordTooShort }
        guard !accounts.contains(where: { $0.email == normalizedEmail }) else { throw AuthError.emailTaken }

        let salt = UUID().uuidString
        let trimmedName = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = StoredAccount(
            id: UUID(),
            nickname: trimmedName.isEmpty ? "Leo" : trimmedName,
            email: normalizedEmail,
            salt: salt,
            passwordHash: Self.hash(password: password, salt: salt),
            createdAt: Date()
        )
        accounts.append(account)
        persist()

        return makeSession(for: account)
    }

    public func login(email: String, password: String) async throws -> AuthSession {
        try await simulateLatency()
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let account = accounts.first(where: { $0.email == normalizedEmail }) else {
            throw AuthError.accountNotFound
        }
        guard Self.hash(password: password, salt: account.salt) == account.passwordHash else {
            throw AuthError.wrongPassword
        }
        return makeSession(for: account)
    }

    public func logout(token: String) async {
        // 本地实现无服务端会话；真实实现中在这里调用登出接口。
    }

    // MARK: - Private

    private func makeSession(for account: StoredAccount) -> AuthSession {
        AuthSession(
            token: UUID().uuidString,
            user: UserAccount(
                id: account.id,
                nickname: account.nickname,
                email: account.email,
                createdAt: account.createdAt
            ),
            issuedAt: Date()
        )
    }

    private func simulateLatency() async throws {
        try await Task.sleep(nanoseconds: 350_000_000)
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    private static func load(from url: URL) -> [StoredAccount] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([StoredAccount].self, from: data)) ?? []
    }

    private static func isValidEmail(_ email: String) -> Bool {
        let pattern = "^[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$"
        return email.range(of: pattern, options: .regularExpression) != nil
    }

    private static func hash(password: String, salt: String) -> String {
        let digest = SHA256.hash(data: Data((salt + password).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
