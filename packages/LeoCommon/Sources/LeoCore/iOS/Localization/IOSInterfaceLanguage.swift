#if os(iOS)
import Combine
import Foundation

/// 界面语言的观察入口（iOS）。
///
/// 真正的读写、迁移和取词都在 `InterfaceLanguageController`；这里只负责
/// 把变化推给 SwiftUI。非 SwiftUI 的地方（后台任务、通知回调）直接用
/// `controller.text(_:)`，不要依赖 `@Published`。
public final class InterfaceLanguageStore: ObservableObject {
    /// 通用实例：键为 `leocore.interface.language.v1`，供没有历史包袱的 App 直接用
    public static let shared = InterfaceLanguageStore(
        preference: InterfaceLanguagePreference(defaultsKey: "leocore.interface.language.v1")
    )

    private let controller: InterfaceLanguageController

    @Published public private(set) var current: AppLanguage
    /// 实际生效的语言码，地区变体（`pt-BR`）也在
    @Published public private(set) var currentCode: String

    public init(preference: InterfaceLanguagePreference, defaults: UserDefaults = .standard) {
        let controller = InterfaceLanguageController(preference: preference, defaults: defaults)
        self.controller = controller
        self.current = controller.current
        self.currentCode = controller.currentCode
    }

    public var preference: InterfaceLanguagePreference { controller.preference }

    /// 交给 SwiftUI environment 的 locale
    public var locale: Locale { controller.locale }

    /// 存下来的选择，可能是 `system`
    public var selectionCode: String { controller.selectionCode }

    /// 当前选择的显示名，跟随系统时也给出实际语言
    public var currentOption: InterfaceLanguageOption? {
        InterfaceLanguageCatalog.option(for: currentCode)
    }

    public func set(_ language: AppLanguage) {
        guard controller.set(language) else { return }
        current = controller.current
        currentCode = controller.currentCode
    }

    /// 按语言码切换，`system` 表示跟随系统
    public func set(code: String) {
        guard controller.set(code: code) else { return }
        current = controller.current
        currentCode = controller.currentCode
    }

    /// 取本地化文案（中文是源语言，直接回 key）
    public func text(_ key: String, bundle: Bundle = .main, table: String? = nil) -> String {
        controller.text(key, bundle: bundle, table: table)
    }
}
#endif
