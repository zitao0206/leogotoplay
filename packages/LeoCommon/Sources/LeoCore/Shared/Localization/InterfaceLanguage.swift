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
    /// 没有任何记录时的选择码，可以是 `system`
    public let fallbackCode: String

    public init(defaultsKey: String,
                legacyKeys: [String] = [],
                fallback: AppLanguage = .en,
                fallbackCode: String? = nil) {
        self.defaultsKey = defaultsKey
        self.legacyKeys = legacyKeys
        self.fallback = fallback
        self.fallbackCode = fallbackCode ?? fallback.bundleCode
    }

    /// 读原始选择：语言码或 `system`。老版本存的是五语的 rawValue，这里照原样返回，
    /// 由 `InterfaceLanguageCatalog.resolve` 统一解释。
    public func loadSelection(from defaults: UserDefaults = .standard) -> String {
        if let raw = defaults.string(forKey: defaultsKey), !raw.isEmpty {
            return raw
        }
        for key in legacyKeys {
            if let raw = defaults.string(forKey: key), !raw.isEmpty {
                // 老键的取值搬过来，之后只认新键
                defaults.set(raw, forKey: defaultsKey)
                return raw
            }
        }
        return fallbackCode
    }

    public func load(from defaults: UserDefaults = .standard) -> AppLanguage {
        AppLanguage.resolve(loadSelection(from: defaults)) ?? fallback
    }

    public func save(_ language: AppLanguage, to defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: defaultsKey)
    }

    public func save(code: String, to defaults: UserDefaults = .standard) {
        defaults.set(code, forKey: defaultsKey)
    }
}

/// 线程安全的语言开关与取词，供 iOS / macOS 各自的 Store 包一层。
///
/// 取词要能被后台任务调用，所以状态放在锁里，不全靠主线程的 `@Published`。
/// 支持完整语言目录（59 项 + 跟随系统），没有随包译文的语言回退英文。
public final class InterfaceLanguageController: @unchecked Sendable {
    /// 语言变化时广播，供非 SwiftUI 的地方（菜单、通知、后台任务）跟着刷新
    public static let didChangeNotification = Notification.Name("leocore.interface.language.didChange")

    private let lock = NSLock()
    private var selection: String
    private var code: String
    private let defaults: UserDefaults
    private struct Resource: Hashable {
        let root: URL
        let code: String
    }
    private var bundleCache: [Resource: Bundle?] = [:]

    public let preference: InterfaceLanguagePreference

    public init(preference: InterfaceLanguagePreference,
                defaults: UserDefaults = .standard,
                preferred: [String] = Locale.preferredLanguages) {
        self.preference = preference
        self.defaults = defaults
        let selection = preference.loadSelection(from: defaults)
        self.selection = selection
        self.code = InterfaceLanguageCatalog.resolve(selection, preferred: preferred)
    }

    /// 存下来的原始选择：语言码或 `system`
    public var selectionCode: String {
        lock.lock(); defer { lock.unlock() }
        return selection
    }

    /// 实际生效的语言码（`system` 已经换成系统语言）
    public var currentCode: String {
        lock.lock(); defer { lock.unlock() }
        return code
    }

    /// 老接口：五语枚举。目录里的新语言统一映射成最接近的一门。
    public var current: AppLanguage {
        AppLanguage.resolve(currentCode)
            ?? AppLanguage.resolve(InterfaceLanguageCatalog.baseCode(of: currentCode))
            ?? preference.fallback
    }

    /// 交给 SwiftUI environment 的 locale；地区变体（`pt-BR`）也能用于数字和日期
    public var locale: Locale { Locale(identifier: currentCode) }

    /// 切换语言（语言码或 `system`）：落盘 + 广播。没有变化时不发通知。
    @discardableResult
    public func set(code newSelection: String) -> Bool {
        let normalized = newSelection == InterfaceLanguageOption.systemCode
            ? newSelection
            : InterfaceLanguageCatalog.normalize(newSelection)
        let resolved = InterfaceLanguageCatalog.resolve(normalized)
        lock.lock()
        let selectionChanged = normalized != selection
        let resolvedChanged = resolved != code
        selection = normalized
        code = resolved
        lock.unlock()
        guard selectionChanged || resolvedChanged else { return false }
        preference.save(code: normalized, to: defaults)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        return true
    }

    /// 老接口：按五语枚举切换
    @discardableResult
    public func set(_ new: AppLanguage) -> Bool {
        set(code: new.bundleCode)
    }

    /// 取本地化文案。中文（源语言）直接返回 key；其他语言按
    /// `选中语言 → 基础语言 → 英文` 逐级回退，全都没有才回 key。
    public func text(_ key: String, bundle: Bundle = .main, table: String? = nil) -> String {
        let code = currentCode
        if code.hasPrefix("zh-Hans") { return key }
        let base = InterfaceLanguageCatalog.baseCode(of: code)
        var candidates = [code]
        if base != code { candidates.append(base) }
        if base != "en" { candidates.append("en") }
        // 繁简中文或日文译文可以和原文恰好相同，例如「完成」。
        let missing = "__LeoCore_missing_translation__"
        for candidate in candidates {
            guard let localized = localizedBundle(for: candidate, in: bundle) else { continue }
            let value = localized.localizedString(forKey: key, value: missing, table: table)
            if value != missing && !value.isEmpty { return value }
        }
        return key
    }

    /// `.lproj` 查找结果按语言码缓存，列表滚动时不必反复开 Bundle。
    private func localizedBundle(for code: String, in root: Bundle) -> Bundle? {
        let resource = Resource(root: root.bundleURL, code: code)
        lock.lock()
        let cached = bundleCache[resource]
        lock.unlock()
        if let cached { return cached }
        let found: Bundle?
        if let path = root.path(forResource: code, ofType: "lproj") {
            found = Bundle(path: path)
        } else {
            found = nil
        }
        lock.lock()
        bundleCache[resource] = found
        lock.unlock()
        return found
    }
}
