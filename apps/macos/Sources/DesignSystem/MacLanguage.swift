import AppKit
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
        // 已打开的独立窗口标题不会跟着重算，交给 MacWindowTitles 统一刷新
        NotificationCenter.default.post(name: .macLanguageChanged, object: nil)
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
            forName: .macLanguageChanged,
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
    /// 界面语言发生变化（由 `MacLanguageStore.set` 发出）
    static let macLanguageChanged = Notification.Name("mac.language.changed")
}