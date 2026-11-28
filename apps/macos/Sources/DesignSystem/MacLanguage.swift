import Foundation
import LeogotoPlayCore

// MARK: - Language

/// 语言模型与两端共用，macOS 侧只保留别名和本地化名称。
typealias MacLanguage = AppLanguage

extension AppLanguage {
    /// 语言名称也跟随当前界面语言（中文界面显示「德语」，德语界面显示 „Deutsch“）
    var label: String {
        switch self {
        case .en: return T("英语")
        case .zh: return T("中文")
        case .de: return T("德语")
        case .fr: return T("法语")
        case .es: return T("西班牙语")
        }
    }
}

/// Thread-safe current language, readable from any thread / background task.
enum MacLang {
    private static let lock = NSLock()
    private static var raw: String = UserDefaults.standard.string(forKey: MacLangKey) ?? MacLanguage.en.rawValue

    static var current: MacLanguage {
        get {
            lock.lock(); defer { lock.unlock() }
            return MacLanguage(rawValue: raw) ?? .en
        }
        set {
            lock.lock(); raw = newValue.rawValue; lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: MacLangKey)
        }
    }

    static func toggle(to lang: MacLanguage) { current = lang }
}

let MacLangKey = "app.language"

/// Observable wrapper for views (drives live refresh).
final class MacLanguageStore: ObservableObject {
    static let shared = MacLanguageStore()
    @Published var current: MacLanguage = MacLang.current

    func set(_ lang: MacLanguage) {
        guard lang != current else { return }
        MacLang.current = lang
        current = lang
    }
}

// MARK: - Translation lookup

/// Localized string. `key` is the Chinese source text with `{1}`, `{2}`… placeholders.
func T(_ key: String, _ args: Any...) -> String {
    let localized: String? = switch MacLang.current {
    case .en: MacStrings.en[key]
    case .zh: nil   // 中文是源语言，直接用 key
    case .de: MacStrings.de[key] ?? MacStrings.en[key]
    case .fr: MacStrings.fr[key] ?? MacStrings.en[key]
    case .es: MacStrings.es[key] ?? MacStrings.en[key]
    }
    let text = TextTemplate.fill(localized ?? key, args)
    return MacLang.current == .en ? TextTemplate.singularizeEnglish(text) : text
}
