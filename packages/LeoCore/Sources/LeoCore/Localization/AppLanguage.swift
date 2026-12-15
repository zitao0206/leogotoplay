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
}
