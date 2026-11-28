import Foundation
import LeogotoPlayCore

// MARK: - 语言（iOS，V5.0：默认英文，可在 Me 里切换中文）

/// 语言模型与两端共用，iOS 侧只保留别名和本地化名称。
typealias IOSLanguage = AppLanguage

extension AppLanguage {
    /// 语言名称也跟随当前界面语言（中文界面显示「德语」，德语界面显示 „Deutsch“）
    var label: String {
        switch self {
        case .en: return L("英语")
        case .zh: return L("中文")
        case .de: return L("德语")
        case .fr: return L("法语")
        case .es: return L("西班牙语")
        }
    }
}

/// Thread-safe current language, readable from any thread / background task.
enum IOSLang {
    private static let lock = NSLock()
    private static var raw: String = UserDefaults.standard.string(forKey: IOSLangKey) ?? IOSLanguage.en.rawValue

    static var current: IOSLanguage {
        get {
            lock.lock(); defer { lock.unlock() }
            return IOSLanguage(rawValue: raw) ?? .en
        }
        set {
            lock.lock(); raw = newValue.rawValue; lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: IOSLangKey)
        }
    }

    static func toggle(to lang: IOSLanguage) { current = lang }
}

let IOSLangKey = "app.language"

/// Observable wrapper for views (drives live refresh).
final class IOSLanguageStore: ObservableObject {
    static let shared = IOSLanguageStore()
    @Published var current: IOSLanguage = IOSLang.current

    func set(_ lang: IOSLanguage) {
        guard lang != current else { return }
        IOSLang.current = lang
        current = lang
    }
}

// MARK: - 取词

/// 取本地化文案。key 是中文原文，用 `{1}` `{2}` 占位。
func L(_ key: String, _ args: Any...) -> String {
    let localized: String? = switch IOSLang.current {
    case .en: IOSStrings.en[key]
    case .zh: nil   // 中文是源语言，直接用 key
    case .de: IOSStrings.de[key] ?? IOSStrings.en[key]
    case .fr: IOSStrings.fr[key] ?? IOSStrings.en[key]
    case .es: IOSStrings.es[key] ?? IOSStrings.en[key]
    }
    let text = TextTemplate.fill(localized ?? key, args)
    return IOSLang.current == .en ? TextTemplate.singularizeEnglish(text) : text
}
