import LeogotoPoolKit
import SwiftUI

/// 界面语言。文案以中文为源 key，`Localizable.xcstrings` 里补英文。
enum PoolLanguage: String, CaseIterable, Identifiable {
    case en
    case de
    case fr
    case es
    case zh

    var id: String { rawValue }

    var locale: Locale {
        switch self {
        case .zh: return Locale(identifier: "zh-Hans")
        case .en: return Locale(identifier: "en")
        case .de: return Locale(identifier: "de")
        case .fr: return Locale(identifier: "fr")
        case .es: return Locale(identifier: "es")
        }
    }

    var label: String {
        switch self {
        case .zh: return "中文"
        case .en: return "English"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    var bundleCode: String {
        switch self {
        case .zh: return "zh-Hans"
        case .en: return "en"
        case .de: return "de"
        case .fr: return "fr"
        case .es: return "es"
        }
    }
}

/// 语言选择落在本机，默认英文。
final class PoolLanguageStore: ObservableObject {
    static let shared = PoolLanguageStore()

    private static let key = "pool.language"

    @Published var current: PoolLanguage

    private init() {
        if let raw = UserDefaults.standard.string(forKey: Self.key),
           let saved = PoolLanguage(rawValue: raw) {
            current = saved
        } else {
            current = .en
        }
    }

    func set(_ language: PoolLanguage) {
        guard language != current else { return }
        current = language
        UserDefaults.standard.set(language.rawValue, forKey: Self.key)
        NotificationCenter.default.post(name: .poolLanguageChanged, object: nil)
    }
}

extension Notification.Name {
    static let poolLanguageChanged = Notification.Name("pool.language.changed")
}

/// 给 `Text(String)`、标题、按钮等非 LocalizedStringKey 场景用。
/// 中文直接返回 key；其他语言从对应 lproj 取。
func PoolL(_ key: String) -> String {
    let code = PoolLanguageStore.shared.current.bundleCode
    guard code != "zh-Hans" else { return key }
    guard let path = Bundle.main.path(forResource: code, ofType: "lproj"),
          let bundle = Bundle(path: path) else { return key }
    return bundle.localizedString(forKey: key, value: key, table: nil)
}

/// 带占位符的版本，避免在业务代码里拼中文。
func PoolL(_ key: String, _ args: CVarArg...) -> String {
    String(format: PoolL(key), arguments: args)
}

/// 「未发送」是这次新增的状态，旧版 xcstrings 里还没有对应条目；
/// 先按当前界面语言直接给文案，避免英文界面回退成中文。
func PoolUnsentText() -> String {
    switch PoolLanguageStore.shared.current {
    case .zh: return "未发送"
    case .en: return "Not sent"
    case .de: return "Nicht gesendet"
    case .fr: return "Non envoyé"
    case .es: return "No enviado"
    }
}

func PoolUnsentCountText(_ count: Int) -> String {
    switch PoolLanguageStore.shared.current {
    case .zh: return "未发送 \(count) 个"
    case .en: return "Not sent: \(count)"
    case .de: return "Nicht gesendet: \(count)"
    case .fr: return "Non envoyés : \(count)"
    case .es: return "No enviados: \(count)"
    }
}

/// 「接收」是这次改的栏位名，旧语言包里没有对应条目。
func PoolReceiveText() -> String {
    switch PoolLanguageStore.shared.current {
    case .zh: return "接收"
    case .en: return "Receive"
    case .de: return "Empfangen"
    case .fr: return "Recevoir"
    case .es: return "Recibir"
    }
}

/// Pool 第三栏顶部三个视角的标题。
func PoolBoardTabTitle(_ tab: PoolBoardTab) -> String {
    switch tab {
    case .deliver: return PoolL("发送")
    case .accept: return PoolReceiveText()
    case .message: return PoolL("消息")
    }
}

/// 设备在线状态：Kit 里只给中文，这里按当前语言重写。
func PoolPresenceText(_ device: PoolDevice, now: Date = Date()) -> String {
    if device.isLocal { return PoolL("本机") }
    if device.isOnline { return PoolL("在线") }
    guard let lastSeenAt = device.lastSeenAt else { return PoolL("离线 · 未连接") }
    let interval = now.timeIntervalSince(lastSeenAt)
    if interval < 60 { return PoolL("离线 · 刚刚还在") }
    if interval < 3_600 { return PoolL("离线 · %lld 分钟前", Int(interval / 60)) }
    if interval < 86_400 { return PoolL("离线 · %lld 小时前", Int(interval / 3_600)) }
    return PoolL("离线 · %lld 天前", Int(interval / 86_400))
}

/// 文件状态：Kit 的 `label` 带数量，按当前语言重写。
func PoolStatusLabel(_ status: PoolFileStatus) -> String {
    switch status {
    case .synced(let count):
        return count <= 1 ? PoolL("仅本机持有") : PoolL("已同步到 %lld 台设备", count)
    case .transferring(let progress):
        return PoolL("传输中 %lld%%", Int(progress * 100))
    case .awaitingPickup:
        return PoolL("待取")
    case .localMissing:
        return PoolL("本机无 · 其他设备有")
    case .archived:
        return PoolL("已归档")
    case .conflict:
        return PoolL("冲突副本")
    }
}

/// 语言选择页：和 LeoCool 一样，列表 + 勾选，切换立即生效。
struct PoolLanguageSheet: View {
    @ObservedObject var language: PoolLanguageStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(PoolL("界面语言"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(PoolL("完成")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            VStack(spacing: 0) {
                ForEach(Array(PoolLanguage.allCases.enumerated()), id: \.element.id) { index, option in
                    if index > 0 {
                        Divider().padding(.leading, 14)
                    }
                    Button {
                        language.set(option)
                    } label: {
                        HStack(spacing: 8) {
                            Text(option.label)
                                .font(.system(size: 13))
                            Spacer()
                            if language.current == option {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(PoolTheme.accent)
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
                    .fill(PoolTheme.surfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(PoolTheme.hairline, lineWidth: 1)
            )

            Text(PoolL("切换后整个 App 立即生效，语言会记在本机。"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .frame(width: 360, height: 344)
        .background(PoolTheme.canvas)
    }
}
