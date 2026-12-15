import Combine
import Foundation

/// 登录态管理：登录 / 注册 / 退出；登录态写入 Keychain，启动时自动恢复。
@MainActor
public final class AuthStore: ObservableObject {
    @Published public private(set) var session: AuthSession?
    @Published public private(set) var isBusy = false
    @Published public var lastErrorMessage: String?

    private let service: AuthServicing
    private let keychain = KeychainStore(service: "com.leogotoplay.app")
    private let sessionKey = "leogotoplay.auth.session"

    public init(service: AuthServicing = LocalAuthService()) {
        self.service = service
        if let stored = keychain.loadCodable(AuthSession.self, forKey: "leogotoplay.auth.session") {
            session = stored
        }
    }

    public var isLoggedIn: Bool { session != nil }

    public var displayName: String { session?.user.nickname ?? "未登录" }

    public func login(email: String, password: String) async {
        await perform {
            let session = try await self.service.login(email: email, password: password)
            self.persist(session)
        }
    }

    public func register(nickname: String, email: String, password: String) async {
        await perform {
            let session = try await self.service.register(nickname: nickname, email: email, password: password)
            self.persist(session)
        }
    }

    public func logout() {
        if let token = session?.token {
            Task { await service.logout(token: token) }
        }
        session = nil
        lastErrorMessage = nil
        keychain.delete(forKey: sessionKey)
    }

    // MARK: - Private

    private func perform(_ action: @escaping () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        lastErrorMessage = nil
        defer { isBusy = false }
        do {
            try await action()
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    private func persist(_ session: AuthSession) {
        self.session = session
        keychain.saveCodable(session, forKey: sessionKey)
    }
}
