#if os(macOS)
import Combine
import Foundation
import SwiftUI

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

/// 语言选择面板（macOS）。
///
/// 与 iOS 共用 `AppLanguage.selectionOrder`；颜色和标题由调用方注入。
public struct InterfaceLanguageSheet: View {
    public struct Style {
        public var background: Color
        public var rowBackground: Color
        public var primaryText: Color
        public var secondaryText: Color
        public var accent: Color
        public var hairline: Color
        public var title: String
        public var doneTitle: String
        public var note: String?
        /// 「当前」标签；语言面板顶部用它标出选中项
        public var currentTitle: String

        public init(background: Color,
                    rowBackground: Color,
                    primaryText: Color,
                    secondaryText: Color,
                    accent: Color,
                    hairline: Color,
                    title: String,
                    doneTitle: String,
                    note: String? = nil,
                    currentTitle: String = "Current") {
            self.background = background
            self.rowBackground = rowBackground
            self.primaryText = primaryText
            self.secondaryText = secondaryText
            self.accent = accent
            self.hairline = hairline
            self.title = title
            self.doneTitle = doneTitle
            self.note = note
            self.currentTitle = currentTitle
        }
    }

    @ObservedObject private var store: InterfaceLanguageStore
    private let style: Style

    @Environment(\.dismiss) private var dismiss

    public init(store: InterfaceLanguageStore, style: Style) {
        self.store = store
        self.style = style
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(style.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(style.primaryText)
                Spacer()
                Button(style.doneTitle) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            VStack(spacing: 0) {
                ForEach(Array(AppLanguage.selectionOrder.enumerated()), id: \.element.id) { index, option in
                    if index > 0 {
                        Divider().padding(.leading, 14)
                    }
                    Button {
                        store.set(option)
                    } label: {
                        HStack(spacing: 8) {
                            Text(option.displayName)
                                .font(.system(size: 13))
                                .foregroundStyle(style.primaryText)
                            Spacer()
                            if store.current == option {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(style.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(style.rowBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(style.hairline, lineWidth: 1)
            )

            if let note = style.note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(style.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 10)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .frame(width: 360, height: 344)
        .background(style.background)
    }
}
#endif
