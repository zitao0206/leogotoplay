#if os(macOS)
import Combine
import Foundation

/// 界面语言的观察入口（macOS）。
///
/// 读写、迁移、取词都在 `InterfaceLanguageController`；这里只把变化推给 SwiftUI。
public final class InterfaceLanguageStore: ObservableObject {
    /// 通用实例：键为 `leocore.interface.language.v1`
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

    public var locale: Locale { controller.locale }

    /// 存下来的选择，可能是 `system`
    public var selectionCode: String { controller.selectionCode }

    /// 当前选择的显示名，跟随系统时也给出实际语言
    public var currentOption: InterfaceLanguageOption? {
        InterfaceLanguageCatalog.option(for: currentCode)
    }

    /// 设置行与语言面板显示同一选择，区分跟随系统和手动选择同一种语言。
    public func selectionTitle(systemTitle: String) -> String {
        let title = currentOption?.displayName ?? current.displayName
        return selectionCode == InterfaceLanguageOption.systemCode ? systemTitle + " · " + title : title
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

    public func text(_ key: String, bundle: Bundle = .main, table: String? = nil) -> String {
        controller.text(key, bundle: bundle, table: table)
    }
}
#endif
