#if os(macOS)
import SwiftUI
import LeoCore

public struct MacSettingsCard<Content: View>: View {
    private let title: String
    private let surface: Color
    private let content: Content

    public init(_ title: String, surface: Color, @ViewBuilder content: () -> Content) {
        self.title = title
        self.surface = surface
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

public struct MacSettingRow<Content: View>: View {
    private let title: String
    private let content: Content
    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        HStack {
            Text(title).font(.system(size: 15)).foregroundStyle(.primary)
            Spacer()
            content
        }.padding(.vertical, 10)
    }
}

public struct MacGeneralSettings: View {
    private let title: String
    private let surface: Color
    private let accent: Color
    private let language: String
    private let cache: String
    private let text: (String) -> String
    private let select: () -> Void
    private let clear: () -> Void

    public init(_ title: String, surface: Color, accent: Color, language: String,
                cache: String, text: @escaping (String) -> String,
                select: @escaping () -> Void, clear: @escaping () -> Void) {
        self.title = title
        self.surface = surface
        self.accent = accent
        self.language = language
        self.cache = cache
        self.text = text
        self.select = select
        self.clear = clear
    }

    public var body: some View {
        MacSettingsCard(title, surface: surface) {
            MacSettingRow(text("界面语言")) {
                Button(action: select) {
                    HStack(spacing: 8) {
                        Text(language).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.forward").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
            }
            Divider()
            MacSettingRow(text("本地缓存")) {
                HStack(spacing: 10) {
                    Text(cache).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                    Button(text("清理"), action: clear).buttonStyle(.plain).foregroundStyle(accent)
                }
            }
        }
    }
}

/// 通用设置和语言选择面板。语言偏好、主题与清理操作仍由各 App 提供。
public struct MacLocalizedGeneralSettings: View {
    @ObservedObject private var store: InterfaceLanguageStore
    @State private var isSelecting = false
    private let presentation: Binding<Bool>?
    private let title: String
    private let background: Color
    private let surface: Color
    private let rowBackground: Color
    private let accent: Color
    private let hairline: Color
    private let cache: String
    private let clear: () -> Void

    public init(_ title: String, store: InterfaceLanguageStore, background: Color, surface: Color,
                rowBackground: Color? = nil, accent: Color, hairline: Color, cache: String,
                isSelecting: Binding<Bool>? = nil, clear: @escaping () -> Void) {
        self.title = title
        self.store = store
        self.background = background
        self.surface = surface
        self.rowBackground = rowBackground ?? surface
        self.accent = accent
        self.hairline = hairline
        self.cache = cache
        self.presentation = isSelecting
        self.clear = clear
    }

    public var body: some View {
        let presented = presentation ?? $isSelecting
        let systemTitle = store.text("跟随系统")
        MacGeneralSettings(title, surface: surface, accent: accent,
                           language: store.selectionTitle(systemTitle: systemTitle),
                           cache: cache, text: { store.text($0) },
                           select: { presented.wrappedValue = true }, clear: clear)
            .sheet(isPresented: presented) {
                InterfaceLanguageListSheet(
                    store: store,
                    style: .init(background: background, rowBackground: rowBackground,
                                 primaryText: .primary, secondaryText: .secondary, accent: accent,
                                 hairline: hairline, title: store.text("界面语言"), doneTitle: store.text("完成"),
                                 note: store.text("切换后整个 App 立即生效，语言会记在本机。"),
                                 currentTitle: store.text("当前")),
                    searchPlaceholder: store.text("搜索语言"), systemTitle: systemTitle
                )
            }
    }
}

public struct MacOtherSettings: View {
    public enum Action { case about, support, contact, review, privacy, terms, update }
    private let surface: Color
    private let accent: Color
    private let about: String
    private let support: String
    private let contact: String
    private let version: String
    private let text: (String) -> String
    private let handle: (Action) -> Void

    public init(surface: Color, accent: Color, about: String, support: String,
                contact: String, version: String, text: @escaping (String) -> String,
                handle: @escaping (Action) -> Void) {
        self.surface = surface
        self.accent = accent
        self.about = about
        self.support = support
        self.contact = contact
        self.version = version
        self.text = text
        self.handle = handle
    }

    public var body: some View {
        MacSettingsCard(text("其他"), surface: surface) {
            row(about, text("查看"), .about)
            Divider()
            row(support, text("赞赏"), .support)
            Divider()
            row(text("联系作者"), contact, .contact)
            Divider()
            row(text("给 App 打分"), "App Store", .review)
            Divider()
            row(text("隐私政策"), text("查看"), .privacy)
            Divider()
            row(text("用户协议"), text("查看"), .terms)
            Divider()
            row(text("版本号"), text("检查更新"), .update)
        }
    }

    private func row(_ title: String, _ label: String, _ action: Action) -> some View {
        MacSettingRow(title) {
            HStack(spacing: 10) {
                if action == .update { Text(version).font(.caption.weight(.semibold).monospacedDigit()) }
                Button(label) { handle(action) }.buttonStyle(.plain).foregroundStyle(accent)
            }
        }
    }
}
#endif
