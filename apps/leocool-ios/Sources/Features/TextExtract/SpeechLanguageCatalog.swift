import Foundation
@preconcurrency import Speech

/// 一条语种选项。全部来自系统 `SFSpeechRecognizer`，不打包任何模型。
struct SpeechLanguageChoice: Identifiable, Hashable {
    /// "auto" 或 BCP-47 标识（如 "es-ES"）
    let id: String
    /// 系统给出的本地化名，如「西班牙语（西班牙）」/ "Spanish (Spain)"
    let name: String
    /// 只有在线识别可用（端上没有这个语种的听写模型）
    let needsNetwork: Bool

    static let auto = SpeechLanguageChoice(id: SpeechLanguageStore.autoID, name: "", needsNetwork: false)

    /// 行内显示的短名：去掉括号里的地区，避免一行被撑成两行
    var shortName: String {
        guard let index = name.firstIndex(of: "(") else { return name }
        let trimmed = name[..<index].trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? name : trimmed
    }
}

/// 语种选择与记忆：存一个标识符 + 最近使用列表，全部放 UserDefaults。
enum SpeechLanguageStore {
    static let autoID = "auto"
    /// 视图用 @AppStorage 直接绑这个 key，保持和 TextExtractPrefs.speechLocaleKey 一致
    static let storageKey = "text.extract.locale"
    private static let currentKey = storageKey
    private static let recentsKey = "text.extract.recentLocales"
    private static let maxRecents = 5

    /// 老版本存的是 zh / en / auto，升级后映射成 BCP-47，别让选择丢掉
    static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: currentKey) else { return }
        let mapped: String
        switch raw {
        case "zh", "zh-Hans": mapped = "zh-CN"
        case "en": mapped = "en-US"
        case "auto", "": mapped = autoID
        default: mapped = raw
        }
        if mapped != raw {
            defaults.set(mapped, forKey: currentKey)
        }
    }

    static var currentID: String {
        get {
            migrateIfNeeded()
            return UserDefaults.standard.string(forKey: currentKey) ?? autoID
        }
        set {
            UserDefaults.standard.set(newValue, forKey: currentKey)
            remember(newValue)
        }
    }

    static var recents: [String] {
        UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
    }

    static func remember(_ id: String) {
        guard id != autoID else { return }
        var list = recents.filter { $0 != id }
        list.insert(id, at: 0)
        if list.count > maxRecents { list = Array(list.prefix(maxRecents)) }
        UserDefaults.standard.set(list, forKey: recentsKey)
    }

    /// 语种名跟随 App 界面语言，而不是系统语言：
    /// App 是英文界面时显示 "Japanese (Japan)"，中文界面时显示「日语（日本）」。
    static func name(for id: String) -> String {
        if id == autoID { return L("自动") }
        let display = Locale(identifier: IOSLang.current.rawValue)
        return display.localizedString(forIdentifier: id) ?? id
    }
}

/// 可用语种清单：`supportedLocales()` 是服务器支持的全集，再按「在线或端上任一可用」过滤。
enum SpeechLanguageCatalog {
    /// 在后台算，别阻塞首屏
    static func load() -> [SpeechLanguageChoice] {
        var result: [SpeechLanguageChoice] = []
        for locale in SFSpeechRecognizer.supportedLocales() {
            let id = locale.identifier
            guard let recognizer = SFSpeechRecognizer(locale: locale) else { continue }
            let online = recognizer.isAvailable
            let onDevice = recognizer.supportsOnDeviceRecognition
            guard online || onDevice else { continue }
            result.append(SpeechLanguageChoice(
                id: id,
                name: SpeechLanguageStore.name(for: id),
                needsNetwork: !onDevice
            ))
        }
        result.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return result
    }

    /// 最近使用里仍然可用的那些，按记忆顺序
    static func recents(from choices: [SpeechLanguageChoice]) -> [SpeechLanguageChoice] {
        let index = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
        return SpeechLanguageStore.recents.compactMap { index[$0] }
    }
}