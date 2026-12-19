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

import SwiftUI

/// 语言选择弹层（iOS）。
///
/// 列表直接来自 `AppLanguage.selectionOrder`，两端与设置项顺序一致；
/// 颜色、标题、按钮文字由调用方注入，LeoCore 不绑定任何 App 的主题与文案。
public struct InterfaceLanguageChoiceSheet: View {
    public struct Style {
        public var background: Color
        public var rowBackground: Color
        public var primaryText: Color
        public var secondaryText: Color
        public var accent: Color
        /// 已经本地化好的标题
        public var title: String
        /// 已经本地化好的副标题
        public var subtitle: String?
        /// 「当前」标记，已本地化
        public var currentTitle: String
        /// 底部按钮，已本地化
        public var cancelTitle: String

        public init(background: Color,
                    rowBackground: Color,
                    primaryText: Color,
                    secondaryText: Color,
                    accent: Color,
                    title: String,
                    subtitle: String? = nil,
                    currentTitle: String,
                    cancelTitle: String) {
            self.background = background
            self.rowBackground = rowBackground
            self.primaryText = primaryText
            self.secondaryText = secondaryText
            self.accent = accent
            self.title = title
            self.subtitle = subtitle
            self.currentTitle = currentTitle
            self.cancelTitle = cancelTitle
        }
    }

    @ObservedObject private var store: InterfaceLanguageStore
    private let style: Style
    private let onSelect: (AppLanguage) -> Void

    @Environment(\.dismiss) private var dismiss

    public init(store: InterfaceLanguageStore,
                style: Style,
                onSelect: @escaping (AppLanguage) -> Void) {
        self.store = store
        self.style = style
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            options
            cancelButton
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(style.background)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(style.title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(style.primaryText)
            if let subtitle = style.subtitle {
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(style.secondaryText)
                    .lineSpacing(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private var options: some View {
        VStack(spacing: 0) {
            ForEach(Array(AppLanguage.selectionOrder.enumerated()), id: \.element.id) { index, language in
                Button {
                    select(language)
                } label: {
                    row(language, showsDivider: index < AppLanguage.selectionOrder.count - 1)
                }
                .buttonStyle(.plain)
            }
        }
        .background(style.rowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func row(_ language: AppLanguage, showsDivider: Bool) -> some View {
        HStack(spacing: 12) {
            Text(language.displayName)
                .font(.system(size: 14))
                .foregroundStyle(style.primaryText)
            Spacer(minLength: 0)
            if store.current == language {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                    Text(style.currentTitle)
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(style.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(style.accent.opacity(0.10))
                .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.5)
            }
        }
    }

    private var cancelButton: some View {
        Button {
            dismiss()
        } label: {
            Text(style.cancelTitle)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(style.secondaryText)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 46)
                .background(style.rowBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    /// 先关弹层再回调，避免切换语言后整个 App 重绘把 sheet 卡住。
    private func select(_ language: AppLanguage) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            onSelect(language)
        }
    }
}
#endif
