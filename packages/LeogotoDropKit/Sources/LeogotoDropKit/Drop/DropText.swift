import Foundation

/// Kit 不持有词表：这里只给出「词表键」（就是中文源文案），
/// App 启动时注入取词实现，屏上文案才会跟随界面语言。
///
/// 之所以不用 `String(localized:)`：Kit 是 SPM 包，取不到 App 的
/// `Localizable.xcstrings`，而且 macOS / iOS 两端的语言偏好是各自存的。
public enum DropL10n {
    /// App 注入的取词函数。未注入时原样返回键，至少不会崩。
    public nonisolated(unsafe) static var localize: (@Sendable (String) -> String)?

    /// App 注入的界面语言，用于字节单位、文件名排序这类交给系统格式化的场景。
    public nonisolated(unsafe) static var locale: Locale = .current
}

/// 给 Kit 内部用的取词 + 占位符填充。
public func DropText(_ key: String, _ args: CVarArg...) -> String {
    let template = DropL10n.localize?(key) ?? key
    guard !args.isEmpty else { return template }
    return String(format: template, arguments: args)
}

/// 数量版本：模板是 `%#@…@` 复数格式，必须用 `String(format:)` 才会按 1/多 选变体
/// （`localizedStringWithFormat` 在这里只会拿到 `other`，实测会输出「1 Geräte」）。
public func DropText(_ key: String, count: Int) -> String {
    let template = DropL10n.localize?(key) ?? key
    return String(format: template, count)
}

/// 两段数量（`3 个文件 · 1 个已发送`）也走复数规则。
public func DropText(_ key: String, count: Int, second: Int) -> String {
    let template = DropL10n.localize?(key) ?? key
    return String(format: template, count, second)
}

/// 设备还没报名字时的占位名。它会被写进配对记录和接收目录名，
/// 所以既要能按界面语言显示，也要能跨语言识别出来。
public let DropUnknownDeviceName = "另一台设备"

/// 本地化排序：带数字感知，按界面语言比较。
public func dropLocalizedLess(_ lhs: String, _ rhs: String) -> Bool {
    lhs.compare(rhs, options: [.caseInsensitive, .numeric], locale: DropL10n.locale) == .orderedAscending
}

public func isUnknownDeviceName(_ name: String) -> Bool {
    name.isEmpty || name == DropUnknownDeviceName || name == DropText("另一台设备")
}
