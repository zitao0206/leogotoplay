import Foundation
import LeogotoCoolKit

// MARK: - 界面语言（iOS）

/// 老接口：五语枚举仍在，语言列表、取词和偏好读写都交给 LeoCore，
/// 与 LeoDrop 共用同一套语言目录（59 门 + 跟随系统）。
typealias IOSLanguage = AppLanguage

extension InterfaceLanguageStore {
    /// LeoCool 的偏好键沿用 `app.language`，老版本存的 `en` / `zh` / `de` / `fr` / `es`
    /// 由 `AppLanguage.resolve` 直接认出来，不需要迁移。
    static let cool = InterfaceLanguageStore(
        preference: InterfaceLanguagePreference(defaultsKey: "app.language", fallback: .en)
    )
}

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

/// 当前语言的便捷读取口（后台任务也可以直接用）。
enum IOSLang {
    static var current: AppLanguage { InterfaceLanguageStore.cool.current }
    static var currentCode: String { InterfaceLanguageStore.cool.currentCode }

    static func toggle(to lang: AppLanguage) {
        InterfaceLanguageStore.cool.set(lang)
    }
}

/// 兼容旧名字：视图里 `@ObservedObject private var language = IOSLanguageStore.shared`
/// 走的就是 LeoCore 的共享语言 Store。
typealias IOSLanguageStore = InterfaceLanguageStore

/// 取词入口
enum IOSL10n {
    static var store: InterfaceLanguageStore { .cool }

    /// 实际生效的语言码（`system` 已换成系统语言）
    static var currentCode: String { InterfaceLanguageStore.cool.currentCode }

    static func text(_ key: String) -> String { InterfaceLanguageStore.cool.text(key) }
}

// MARK: - 取词

/// 取本地化文案。key 是中文原文，用 `{1}` `{2}` 占位；译文来自打包的 String Catalog。
func L(_ key: String, _ args: Any...) -> String {
    let text = TextTemplate.fill(IOSL10n.text(key), args)
    return IOSL10n.currentCode.hasPrefix("en") ? TextTemplate.singularizeEnglish(text) : text
}
