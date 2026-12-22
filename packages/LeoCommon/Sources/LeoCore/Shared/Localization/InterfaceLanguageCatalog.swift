import Foundation

/// 一门可选界面语言。
///
/// 老接口 `AppLanguage` 只有五门语言，LeoCool 等产品还在用；这里给出完整的
/// 语言目录（与 LocalSend 的语言页一致，59 行 + 跟随系统），新增产品直接用它，
/// 老产品不用改一行代码。
public struct InterfaceLanguageOption: Identifiable, Hashable, Sendable {
    /// 「跟随系统」的保留码
    public static let systemCode = "system"

    /// BCP-47 风格的语言码，同时用作 `.lproj` 目录名（不能带地区时退回基础语言）
    public let code: String
    /// 英文名，用于搜索
    public let englishName: String
    /// 本地写法，直接显示在列表里
    public let nativeName: String

    public var id: String { code }
    public var isSystem: Bool { code == Self.systemCode }
    public var displayName: String { nativeName }

    public init(code: String, englishName: String, nativeName: String) {
        self.code = code
        self.englishName = englishName
        self.nativeName = nativeName
    }

    /// 搜索用：英文名、本地名、语言码都能命中，忽略大小写和变音符。
    public func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        let folded = q.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        for field in [englishName, nativeName, code] {
            let value = field.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            if value.contains(folded) { return true }
        }
        return false
    }
}

/// 界面语言的完整目录：59 个语言及地区选项 + 「跟随系统」。
///
/// 顺序按英文名排列，和 LocalSend 的语言页对应；中文、葡萄牙语、塞尔维亚语、
/// 英语（印度）这类带地区或书写系统的，各占一行，语言码就是 `.lproj` 名。
public enum InterfaceLanguageCatalog {
    public static let systemOption = InterfaceLanguageOption(
        code: InterfaceLanguageOption.systemCode,
        englishName: "System",
        nativeName: "跟随系统"
    )

    /// 59 个语言及地区选项
    public static let languages: [InterfaceLanguageOption] = [
        .init(code: "ar", englishName: "Arabic", nativeName: "العربية"),
        .init(code: "hy", englishName: "Armenian", nativeName: "Հայերեն"),
        .init(code: "az", englishName: "Azerbaijani", nativeName: "Azərbaycanca"),
        .init(code: "eu", englishName: "Basque", nativeName: "Euskara"),
        .init(code: "be", englishName: "Belarusian", nativeName: "Беларуская"),
        .init(code: "bn", englishName: "Bengali", nativeName: "বাংলা"),
        .init(code: "bg", englishName: "Bulgarian", nativeName: "Български"),
        .init(code: "ca", englishName: "Catalan", nativeName: "Català"),
        .init(code: "zh-HK", englishName: "Chinese (Hong Kong)", nativeName: "繁體中文（香港）"),
        .init(code: "zh-Hans", englishName: "Chinese (Simplified)", nativeName: "简体中文"),
        .init(code: "zh-TW", englishName: "Chinese (Taiwan)", nativeName: "繁體中文（台灣）"),
        .init(code: "cs", englishName: "Czech", nativeName: "Česky"),
        .init(code: "da", englishName: "Danish", nativeName: "Dansk"),
        .init(code: "nl", englishName: "Dutch", nativeName: "Nederlands"),
        .init(code: "en", englishName: "English", nativeName: "English"),
        .init(code: "en-IN", englishName: "English (India)", nativeName: "English (India)"),
        .init(code: "et", englishName: "Estonian", nativeName: "Eesti keel"),
        .init(code: "fil", englishName: "Filipino", nativeName: "Filipino"),
        .init(code: "fi", englishName: "Finnish", nativeName: "Suomi"),
        .init(code: "fr", englishName: "French", nativeName: "Français"),
        .init(code: "gl", englishName: "Galician", nativeName: "Galego"),
        .init(code: "de", englishName: "German", nativeName: "Deutsch"),
        .init(code: "el", englishName: "Greek", nativeName: "Ελληνικά"),
        .init(code: "gu", englishName: "Gujarati", nativeName: "ગુજરાતી"),
        .init(code: "he", englishName: "Hebrew", nativeName: "עברית"),
        .init(code: "hi", englishName: "Hindi", nativeName: "हिन्दी"),
        .init(code: "hu", englishName: "Hungarian", nativeName: "Magyar"),
        .init(code: "id", englishName: "Indonesian", nativeName: "Bahasa Indonesia"),
        .init(code: "ga", englishName: "Irish", nativeName: "Gaeilge"),
        .init(code: "it", englishName: "Italian", nativeName: "Italiano"),
        .init(code: "ja", englishName: "Japanese", nativeName: "日本語"),
        .init(code: "ko", englishName: "Korean", nativeName: "한국어"),
        .init(code: "ky", englishName: "Kyrgyz", nativeName: "Кыргызча"),
        .init(code: "lo", englishName: "Lao", nativeName: "ລາວ"),
        .init(code: "lo-LA", englishName: "Lao (Laos)", nativeName: "ພາສາລາວ"),
        .init(code: "ms", englishName: "Malay", nativeName: "Bahasa Melayu"),
        .init(code: "ml", englishName: "Malayalam", nativeName: "മലയാളം"),
        .init(code: "mn", englishName: "Mongolian", nativeName: "Монгол"),
        .init(code: "ne", englishName: "Nepali", nativeName: "नेपाली"),
        .init(code: "fa", englishName: "Persian", nativeName: "فارسی"),
        .init(code: "pl", englishName: "Polish", nativeName: "Polski"),
        .init(code: "pt-BR", englishName: "Portuguese (Brazil)", nativeName: "Português (Brasil)"),
        .init(code: "pt-PT", englishName: "Portuguese (Portugal)", nativeName: "Português (Portugal)"),
        .init(code: "ro", englishName: "Romanian", nativeName: "Română"),
        .init(code: "ru", englishName: "Russian", nativeName: "Русский"),
        .init(code: "sr-Cyrl", englishName: "Serbian (Cyrillic)", nativeName: "Српски (ћирилица)"),
        .init(code: "sr-Latn", englishName: "Serbian (Latin)", nativeName: "Srpski (latinica)"),
        .init(code: "si", englishName: "Sinhala", nativeName: "සිංහල"),
        .init(code: "sk", englishName: "Slovak", nativeName: "Slovenčina"),
        .init(code: "sl", englishName: "Slovenian", nativeName: "Slovenščina"),
        .init(code: "es", englishName: "Spanish", nativeName: "Español"),
        .init(code: "sv", englishName: "Swedish", nativeName: "Svenska"),
        .init(code: "ta", englishName: "Tamil", nativeName: "தமிழ்"),
        .init(code: "th", englishName: "Thai", nativeName: "ไทย"),
        .init(code: "tr", englishName: "Turkish", nativeName: "Türkçe"),
        .init(code: "uk", englishName: "Ukrainian", nativeName: "Українська"),
        .init(code: "ur", englishName: "Urdu", nativeName: "اردو"),
        .init(code: "uz", englishName: "Uzbek", nativeName: "O'zbekcha"),
        .init(code: "vi", englishName: "Vietnamese", nativeName: "Tiếng Việt"),
    ]

    /// 语言页的展示顺序：跟随系统 → English → 其余按英文名排列 → 三种中文垫底。
    ///
    /// 数据本身在 `languages` 里仍按英文名排好，这里只调展示次序，方便中文用户
    /// 在自己最常用的几种写法之间快速切换。
    public static var all: [InterfaceLanguageOption] {
        let tailCodes = ["zh-TW", "zh-HK", "zh-Hans"]
        let head = languages.filter { $0.code == "en" }
        let tail = tailCodes.compactMap { code in languages.first { $0.code == code } }
        let middle = languages.filter { $0.code != "en" && !tailCodes.contains($0.code) }
        return [systemOption] + head + middle + tail
    }

    /// 完整目录使用的选择码。地区或书写变体可以共用基础语言的译文。
    public static let shippedCodes = Set(languages.map(\.code))

    /// 面板统一搜索语言名、语言码和本地化的「跟随系统」。
    public static func options(matching query: String, systemTitle: String,
                               supportedCodes: Set<String>? = nil) -> [InterfaceLanguageOption] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.filter { option in
            if option.isSystem {
                return option.matches(term) || systemTitle.localizedStandardContains(term)
            }
            return supportedCodes?.contains(option.code) != false && option.matches(term)
        }
    }

    public static func option(for code: String) -> InterfaceLanguageOption? {
        all.first { $0.code == code || $0.code == normalize(code) }
    }

    /// 老枚举的 `zh` 对应 `zh-Hans`；其余保持原样。
    public static func normalize(_ code: String) -> String {
        let code = code.replacingOccurrences(of: "_", with: "-")
        switch code {
        case "zh", "zh-CN", "zh-Hans-CN": return "zh-Hans"
        case "zh-Hant-HK", "zh-Hant-MO", "zh-MO": return "zh-HK"
        case "zh-TW-Hant", "zh-Hant", "zh-Hant-TW": return "zh-TW"
        case "sr": return "sr-Latn"
        case "pt": return "pt-PT"
        default: return code
        }
    }

    /// 带地区的语言码退回基础语言（`pt-BR` → `pt`，`sr-Latn` → `sr`）。
    public static func baseCode(of code: String) -> String {
        let normalized = normalize(code)
        guard let dash = normalized.firstIndex(of: "-") else { return normalized }
        return String(normalized[normalized.startIndex..<dash])
    }

    /// 同一种基础语言有多个地区/书写变体时，不知道该往哪边落就用这张表。
    private static let ambiguityPreference: [String: String] = [
        "en": "en", "es": "es", "pt": "pt-PT", "sr": "sr-Latn", "zh": "zh-Hans"
    ]

    /// 把系统首选语言（`Locale.preferredLanguages`）落到目录里最接近的一项。
    public static func matchSystem(preferred: [String] = Locale.preferredLanguages) -> String {
        for identifier in preferred {
            let normalized = normalize(identifier)
            if let exact = languages.first(where: { $0.code == normalized }) { return exact.code }
            // 系统可能附带地区，优先保留书写系统（例如 sr-Cyrl-RS）。
            if let variant = languages.first(where: { $0.code.contains("-") && normalized.hasPrefix($0.code + "-") }) {
                return variant.code
            }
            let base = baseCode(of: normalized)
            if let sameBase = languages.first(where: { $0.code == base }) { return sameBase.code }
            // 只剩地区或书写系统不同：走约定，避免 pt-AO 落到巴西、sr-RS 落到西里尔
            if let preferredVariant = ambiguityPreference[base] { return preferredVariant }
            if let sameScript = languages.first(where: { baseCode(of: $0.code) == base }) { return sameScript.code }
        }
        return "en"
    }

    /// 解析存下来的选择：`system` 走系统语言，未知语言回退英文。
    public static func resolve(_ selection: String, preferred: [String] = Locale.preferredLanguages) -> String {
        if selection == InterfaceLanguageOption.systemCode { return matchSystem(preferred: preferred) }
        let normalized = normalize(selection)
        if languages.contains(where: { $0.code == normalized }) { return normalized }
        if let legacy = AppLanguage.resolve(selection) { return legacy.bundleCode }
        return "en"
    }
}
