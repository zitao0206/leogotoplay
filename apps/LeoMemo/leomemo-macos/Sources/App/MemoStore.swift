import Foundation
import SwiftUI
import LeoCore
import LeogotoMemoKit

let memoLanguage = InterfaceLanguageStore(
    preference: .init(defaultsKey: "memo.interface.language.v1", fallbackCode: "system")
)

func T(_ key: String) -> String { memoLanguage.text(key) }

enum SectionID: String, CaseIterable, Identifiable {
    case review, library, strategy, settings
    var id: Self { self }
    var title: String {
        switch self {
        case .review: return T("复习")
        case .library: return T("资料库")
        case .strategy: return T("策略")
        case .settings: return T("我的")
        }
    }
    var icon: String {
        switch self {
        case .review: return "house"
        case .library: return "square.3.layers.3d"
        case .strategy: return "clock"
        case .settings: return "person"
        }
    }
}

extension MemoCard {
    var title: String { String(front.prefix(while: { !$0.isNewline })) }
}

@MainActor
final class MemoStore: ObservableObject {
    @Published private(set) var library: MemoLibrary
    @Published var section: SectionID = .review
    @Published var message: String?
    @Published var showModel = false
    @Published var profile: ModelProfile?
    @Published var today = Date()
    private let repository: MemoRepository
    private var readFailed = false
    private let keychain = KeychainStore(service: "com.leogotomemo.app.models")
    private let account = "chat.v1"

    private struct Credentials: Codable {
        let profile: ModelProfile
        let key: String
    }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        repository = MemoRepository(url: dir.appendingPathComponent("LeoMemo/library.json"))
        do {
            library = try repository.load()
            if !FileManager.default.fileExists(atPath: repository.url.path) { try repository.save(library) }
        } catch {
            library = MemoLibrary()
            readFailed = true
            message = T("无法读取资料库，已暂停写入以保护数据。")
        }
        profile = keychain.loadCodable(Credentials.self, forKey: account)?.profile
    }

    var queue: StudyQueue { library.queue(at: today) }

    @discardableResult
    func edit(_ change: (inout MemoLibrary) -> Void) -> Bool {
        guard !readFailed else {
            message = T("无法读取资料库，已暂停写入以保护数据。")
            return false
        }
        var next = library
        change(&next)
        do {
            try repository.save(next)
            library = next
            today = Date()
            return true
        } catch {
            message = T("保存失败，请检查磁盘空间和权限。")
            return false
        }
    }

    func storedKey(for config: ModelProfile) -> String? {
        guard let credentials = keychain.loadCodable(Credentials.self, forKey: account),
              credentials.profile.baseURL == config.baseURL else { return nil }
        return credentials.key
    }

    func save(_ config: ModelProfile, key: String) -> Bool {
        clearHints()
        let credentials = Credentials(profile: config, key: key)
        keychain.saveCodable(credentials, forKey: account)
        let saved = keychain.loadCodable(Credentials.self, forKey: account)
        profile = saved?.profile
        return saved?.profile == config && saved?.key == key
    }

    func disconnect() {
        clearHints()
        keychain.delete(forKey: account)
        profile = keychain.loadCodable(Credentials.self, forKey: account)?.profile
    }

    private var hints: [UUID: (front: String, language: String, text: String)] = [:]
    var cacheBytes: Int64 { hints.values.reduce(0) { $0 + Int64($1.text.utf8.count) } }

    func clearHints() {
        objectWillChange.send()
        hints.removeAll()
    }

    func hint(for card: MemoCard) async throws -> String {
        let language = memoLanguage.currentCode
        if let cached = hints[card.id], cached.front == card.front, cached.language == language { return cached.text }
        let text = try await coach().hint(for: card, language: language)
        try Task.checkCancellation()
        if hints.count >= 100 { hints.removeAll() }
        hints[card.id] = (card.front, language, text)
        return text
    }

    func translate(text: String) async throws -> String {
        let language = memoLanguage.currentCode
        return try await coach().translate(text, to: language)
    }

    private func coach() throws -> MemoCoach {
        guard let config = profile else {
            throw CocoaError(.fileReadNoPermission)
        }
        let key = storedKey(for: config) ?? ""
        return try MemoCoach(agent: config.client(key: key))
    }
}
