import Foundation
import SwiftUI
import LeoCore
import LeoAgent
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
    @Published private(set) var profile: ModelProfile?
    @Published var today = Date()
    private let repository: MemoRepository
    private var readFailed = false
    private let keychain = KeychainStore(service: "com.leogotomemo.app.models")
    private let account = "chat.v1"
    private let localProfileKey = "memo.localModel.v1"
    private var activeCoach: MemoCoach?
    private var modelRevision = 0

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
        // A broken or removed file must never silently reactivate a cloud provider.
        if let data = UserDefaults.standard.data(forKey: localProfileKey) {
            profile = try? JSONDecoder().decode(ModelProfile.self, from: data)
        } else {
            profile = keychain.loadCodable(Credentials.self, forKey: account)?.profile
        }
        if let profile, profile.isFileModel,
           let file = try? profile.fileReference().resolved() {
            let current = ModelProfile(file: file)
            if current != profile { _ = save(current, key: "") }
        }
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

    func save(_ config: ModelProfile, key: String, testedCoach: MemoCoach? = nil) -> Bool {
        if config.isFileModel || config.localService == true {
            guard let data = try? JSONEncoder().encode(config) else { return false }
            UserDefaults.standard.set(data, forKey: localProfileKey)
        } else {
            let credentials = Credentials(profile: config, key: key)
            keychain.saveCodable(credentials, forKey: account)
            let saved = keychain.loadCodable(Credentials.self, forKey: account)
            guard saved?.profile == config, saved?.key == key else { return false }
            UserDefaults.standard.removeObject(forKey: localProfileKey)
        }
        modelRevision += 1
        clearHints()
        activeCoach = testedCoach
        profile = config
        return true
    }

    func disconnect() {
        if profile?.isFileModel == true || profile?.localService == true {
            // Keep previously stored cloud credentials inactive until explicitly selected.
            UserDefaults.standard.set(Data(), forKey: localProfileKey)
        } else {
            keychain.delete(forKey: account)
        }
        modelRevision += 1
        clearHints()
        activeCoach = nil
        profile = nil
    }

    func modelError(_ error: Error) -> String {
        if let local = error as? GGUFError {
            switch local {
            case .inaccessible: return T("找不到模型或授权已失效，请重新选择文件。")
            case .unsupported: return T("请使用完整且兼容的 GGUF 对话模型。")
            case .contextLimit: return T("原文过长，请分段后重试。")
            case .generationFailed: return T("本地生成失败，请尝试更小的模型。")
            }
        }
        if let agent = error as? AgentError {
            switch agent {
            case .http(let status): return T("连接失败") + " (HTTP \(status))"
            case .invalidReply: return T("模型未返回有效内容，请重试。")
            case .invalidConfiguration: return T("请检查模型配置。")
            }
        }
        return T("连接失败")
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
        let revision = modelRevision
        let text = try await coach().hint(for: card, language: language)
        try Task.checkCancellation()
        guard revision == modelRevision else { throw CancellationError() }
        if hints.count >= 100 { hints.removeAll() }
        hints[card.id] = (card.front, language, text)
        return text
    }

    func translate(text: String) async throws -> String {
        let revision = modelRevision
        let value = try await coach().translate(text, to: memoLanguage.currentCode)
        try Task.checkCancellation()
        guard revision == modelRevision else { throw CancellationError() }
        return value
    }

    private func coach() throws -> MemoCoach {
        if let activeCoach { return activeCoach }
        guard let config = profile else { throw AgentError.invalidConfiguration }
        let key = config.isFileModel || config.localService == true ? "" : storedKey(for: config) ?? ""
        let coach = try MemoCoach(agent: config.client(key: key))
        activeCoach = coach
        return coach
    }
}
