#if os(macOS)
import SwiftUI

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
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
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
