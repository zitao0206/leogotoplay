import Foundation

/// 界面语言（iOS / macOS 共用）。
///
/// 两端原本各维护一份完全相同的语言枚举，V6.5.1 收敛到这里：
/// 语言列表、显示名、选择顺序只有一处定义，各端只保留取词函数和本地化名称。
public enum AppLanguage: String, CaseIterable, Identifiable, Hashable, Sendable {
    case en
    case zh
    case de
    case fr
    case es

    public var id: String { rawValue }

    /// 原生名称，用于语言选择页的英文形态
    public var displayName: String {
        switch self {
        case .en: return "English"
        case .zh: return "中文"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    /// 语言列表顺序：英文最上、中文最下，其余按欧洲用户规模排在中间
    public static var selectionOrder: [AppLanguage] { [.en, .de, .fr, .es, .zh] }

    /// 交给 SwiftUI environment 的 locale
    public var locale: Locale {
        switch self {
        case .zh: return Locale(identifier: "zh-Hans")
        case .en: return Locale(identifier: "en")
        case .de: return Locale(identifier: "de")
        case .fr: return Locale(identifier: "fr")
        case .es: return Locale(identifier: "es")
        }
    }

    /// 打包资源里对应的 `.lproj` 目录名
    public var bundleCode: String {
        switch self {
        case .zh: return "zh-Hans"
        case .en: return "en"
        case .de: return "de"
        case .fr: return "fr"
        case .es: return "es"
        }
    }

    /// 中文是文案源语言：取词时直接用 key，不必查表
    public var isSourceLanguage: Bool { self == .zh }

    /// 兼容历史写法：早期版本把语言名（`English`、`简体中文`）直接存进 UserDefaults。
    public static func resolve(_ raw: String) -> AppLanguage? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = AppLanguage(rawValue: trimmed) { return exact }
        switch trimmed {
        case "English": return .en
        case "中文", "简体中文", "zh-Hans": return .zh
        case "Deutsch": return .de
        case "Français": return .fr
        case "Español": return .es
        default: return nil
        }
    }
}
