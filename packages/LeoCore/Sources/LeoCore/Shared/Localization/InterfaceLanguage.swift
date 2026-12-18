import Foundation

/// 界面语言落在本机的那份设置：键名、旧值迁移、读写。
///
/// 各 App 只需要给出自己的键，剩下的读写、迁移、默认值都由这里决定，
/// 保证 iOS / macOS 两端关掉 App 再打开得到同一个结果。
public struct InterfaceLanguagePreference: Sendable {
    /// 当前使用的键
    public let defaultsKey: String
    /// 历史上用过的键，按顺序找，找到就搬到 `defaultsKey`
    public let legacyKeys: [String]
    /// 没有任何记录时的语言
    public let fallback: AppLanguage

    public init(defaultsKey: String, legacyKeys: [String] = [], fallback: AppLanguage = .en) {
        self.defaultsKey = defaultsKey
        self.legacyKeys = legacyKeys
        self.fallback = fallback
    }

    public func load(from defaults: UserDefaults = .standard) -> AppLanguage {
        if let raw = defaults.string(forKey: defaultsKey),
           let language = AppLanguage.resolve(raw) {
            return language
        }
        for key in legacyKeys {
            if let raw = defaults.string(forKey: key),
               let language = AppLanguage.resolve(raw) {
                // 老键的取值搬过来，之后只认新键
                defaults.set(language.rawValue, forKey: defaultsKey)
                return language
            }
        }
        return fallback
    }

    public func save(_ language: AppLanguage, to defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: defaultsKey)
    }
}

/// 线程安全的语言开关与取词，供 iOS / macOS 各自的 Store 包一层。
///
/// 取词要能被后台任务调用，所以状态放在锁里，不全靠主线程的 `@Published`。
public final class InterfaceLanguageController: @unchecked Sendable {
    /// 语言变化时广播，供非 SwiftUI 的地方（菜单、通知、后台任务）跟着刷新
    public static let didChangeNotification = Notification.Name("leocore.interface.language.didChange")

    private let lock = NSLock()
    private var language: AppLanguage
    private let defaults: UserDefaults

    public let preference: InterfaceLanguagePreference

    public init(preference: InterfaceLanguagePreference,
                defaults: UserDefaults = .standard) {
        self.preference = preference
        self.defaults = defaults
        self.language = preference.load(from: defaults)
    }

    public var current: AppLanguage {
        lock.lock(); defer { lock.unlock() }
        return language
    }

    /// 切换语言：落盘 + 广播。同一个语言重复设置不会重复通知。
    @discardableResult
    public func set(_ new: AppLanguage) -> Bool {
        lock.lock()
        let changed = new != language
        language = new
        lock.unlock()
        guard changed else { return false }
        preference.save(new, to: defaults)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        return true
    }

    /// 取本地化文案。中文是源语言，直接返回 key；其他语言从对应 `.lproj` 取，缺词回退 key。
    public func text(_ key: String, bundle: Bundle = .main, table: String? = nil) -> String {
        let language = current
        guard !language.isSourceLanguage else { return key }
        guard let path = bundle.path(forResource: language.bundleCode, ofType: "lproj"),
              let localizedBundle = Bundle(path: path) else { return key }
        return localizedBundle.localizedString(forKey: key, value: key, table: table)
    }
}
