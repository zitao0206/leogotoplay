import Foundation
import LeoCore

#if os(macOS)
import SwiftUI

public extension View {
    /// 手动选语时，控件格式和阅读方向也要随之切换，不能沿用系统语言。
    func interfaceLanguage(_ locale: Locale) -> some View {
        environment(\.locale, locale)
            .environment(\.layoutDirection, locale.language.characterDirection == .rightToLeft
                         ? .rightToLeft : .leftToRight)
    }
}

/// 完整语言目录的选择面板（macOS）。
///
/// 和五语版的 `InterfaceLanguageSheet` 并存：老产品继续用五语版，
/// 需要「全部语言」的产品换成这一个，列表数据全部来自 `InterfaceLanguageCatalog`。
public struct InterfaceLanguageListSheet: View {
    @ObservedObject private var store: InterfaceLanguageStore
    private let style: InterfaceLanguageSheet.Style
    private let searchPlaceholder: String
    private let systemTitle: String
    private let supportedCodes: Set<String>?

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    public init(store: InterfaceLanguageStore,
                style: InterfaceLanguageSheet.Style,
                searchPlaceholder: String = "Search",
                systemTitle: String = "System",
                supportedCodes: Set<String>? = nil) {
        self.store = store
        self.style = style
        self.searchPlaceholder = searchPlaceholder
        self.systemTitle = systemTitle
        self.supportedCodes = supportedCodes
    }

    private func title(of option: InterfaceLanguageOption) -> String {
        option.isSystem ? systemTitle : option.displayName
    }

    private var options: [InterfaceLanguageOption] {
        InterfaceLanguageCatalog.options(matching: query, systemTitle: systemTitle, supportedCodes: supportedCodes)
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(style.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(style.primaryText)
                    Spacer()
                    Button(style.doneTitle) { dismiss() }
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.defaultAction)
                }
                Text(style.currentTitle + " · " + store.selectionTitle(systemTitle: systemTitle))
                    .font(.system(size: 11))
                    .foregroundStyle(style.secondaryText)
            }
            .padding(16)

            searchField
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        if index > 0 {
                            Divider().padding(.leading, 14)
                        }
                        row(option)
                    }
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
            .padding(.horizontal, 14)

            if let note = style.note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(style.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }

            Spacer(minLength: 0)
        }
        .padding(.bottom, 18)
        .frame(width: 360, height: 480)
        .background(style.background)
        .interfaceLanguage(store.locale)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(style.secondaryText)
            TextField(searchPlaceholder, text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(style.primaryText)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(style.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(style.hairline, lineWidth: 1)
        )
    }

    private func row(_ option: InterfaceLanguageOption) -> some View {
        Button {
            store.set(code: option.code)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(of: option))
                        .font(.system(size: 13))
                        .foregroundStyle(style.primaryText)
                    if option.isSystem {
                        Text(InterfaceLanguageCatalog.option(for: InterfaceLanguageCatalog.matchSystem())?.displayName ?? "")
                            .font(.system(size: 10))
                            .foregroundStyle(style.secondaryText)
                    }
                }
                Spacer()
                if store.selectionCode == option.code {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(style.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif

#if os(iOS)
import SwiftUI

/// 完整语言目录的选择弹层（iOS）。
///
/// 顶部固定「跟随系统」，其余按英文名排列，支持搜索；选中即关闭并回调语言码。
public struct InterfaceLanguageListChoiceSheet: View {
    @ObservedObject private var store: InterfaceLanguageStore
    private let style: InterfaceLanguageChoiceSheet.Style
    private let onSelect: (String) -> Void
    private let searchPlaceholder: String
    private let systemTitle: String

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    public init(store: InterfaceLanguageStore,
                style: InterfaceLanguageChoiceSheet.Style,
                searchPlaceholder: String = "Search",
                systemTitle: String = "System",
                onSelect: @escaping (String) -> Void) {
        self.store = store
        self.style = style
        self.searchPlaceholder = searchPlaceholder
        self.systemTitle = systemTitle
        self.onSelect = onSelect
    }

    private func title(of option: InterfaceLanguageOption) -> String {
        option.isSystem ? systemTitle : option.displayName
    }

    private var options: [InterfaceLanguageOption] {
        InterfaceLanguageCatalog.options(matching: query, systemTitle: systemTitle)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            searchField
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        Button {
                            select(option)
                        } label: {
                            row(option, showsDivider: index < options.count - 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .background(style.rowBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
            )
            .padding(.horizontal, 16)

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
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(style.secondaryText)
            TextField(searchPlaceholder, text: $query)
                .font(.system(size: 13))
                .foregroundStyle(style.primaryText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(style.rowBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func row(_ option: InterfaceLanguageOption, showsDivider: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title(of: option))
                    .font(.system(size: 14))
                    .foregroundStyle(style.primaryText)
                if option.isSystem {
                    Text(InterfaceLanguageCatalog.languages
                        .first { $0.code == store.currentCode }?.displayName ?? "")
                        .font(.system(size: 10.5))
                        .foregroundStyle(style.secondaryText)
                }
            }
            Spacer(minLength: 0)
            if store.selectionCode == option.code {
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
        .frame(minHeight: 46)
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
    private func select(_ option: InterfaceLanguageOption) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            onSelect(option.code)
        }
    }
}
#endif
