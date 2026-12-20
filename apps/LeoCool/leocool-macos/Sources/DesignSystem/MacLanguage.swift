import AppKit
import Foundation
import LeogotoCoolKit

// MARK: - Language

/// 老接口：五语枚举仍在，语言列表、取词和偏好读写都交给 LeoCore，
/// 与 LeoDrop 共用同一套语言目录（59 门 + 跟随系统）。
typealias MacLanguage = AppLanguage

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
        case .en: return T("英语")
        case .zh: return T("中文")
        case .de: return T("德语")
        case .fr: return T("法语")
        case .es: return T("西班牙语")
        }
    }
}

/// 当前语言的便捷读取口（后台任务也可以直接用）。
enum MacLang {
    static var current: MacLanguage { InterfaceLanguageStore.cool.current }
    static var currentCode: String { InterfaceLanguageStore.cool.currentCode }

    static func toggle(to lang: MacLanguage) {
        InterfaceLanguageStore.cool.set(lang)
    }
}

/// 兼容旧名字：视图里 `@ObservedObject var language = MacLanguageStore.shared`
/// 走的就是 LeoCore 的 LeoCool 语言 Store。
typealias MacLanguageStore = InterfaceLanguageStore

// MARK: - Translation lookup

/// Localized string. `key` is the Chinese source text with `{1}`, `{2}`… placeholders；
/// 译文来自打包的 String Catalog，没有译文的语言回退英文。
func T(_ key: String, _ args: Any...) -> String {
    let text = TextTemplate.fill(InterfaceLanguageStore.cool.text(key), args)
    return MacLang.currentCode.hasPrefix("en") ? TextTemplate.singularizeEnglish(text) : text
}


// MARK: - 窗口标题随语言刷新

/// 语言切换后，已经打开的窗口标题栏不会自己重算（标题是创建那一刻算好的字符串），
/// 于是会出现「正文已经变成英文、标题还是中文」的割裂。
/// 这里把标题的本地化 key 记在窗口上，语言一变统一重设。
@MainActor
enum MacWindowTitles {
    private struct Entry {
        weak var window: NSWindow?
        let key: String
    }

    private static var entries: [Entry] = []
    private static var observer: NSObjectProtocol?

    /// 创建窗口时用这个代替 `window.title = T(...)`。
    static func set(_ window: NSWindow, key: String) {
        window.title = T(key)
        entries.removeAll { $0.window == nil }
        if let index = entries.firstIndex(where: { $0.window === window }) {
            entries[index] = Entry(window: window, key: key)
        } else {
            entries.append(Entry(window: window, key: key))
        }
        installObserverIfNeeded()
    }

    /// 语言变了：把所有还活着的窗口标题重新算一遍。
    static func refresh() {
        entries.removeAll { $0.window == nil }
        for entry in entries {
            entry.window?.title = T(entry.key)
        }
    }

    private static func installObserverIfNeeded() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: InterfaceLanguageController.didChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                MacWindowTitles.refresh()
            }
        }
    }
}

extension Notification.Name {
    /// 界面语言发生变化（由 `MacLanguageStore.set` 转发 LeoCore 的通知）
    static let macLanguageChanged = Notification.Name("mac.language.changed")
}
