import LeogotoDropKit
import SwiftUI

/// 界面语言。语言集合、偏好读写、旧值迁移、取词都在 LeoCore，
/// 这里只保留本 App 的偏好键和文案辅助。
typealias DropLanguage = AppLanguage
typealias DropLanguageStore = InterfaceLanguageStore

extension InterfaceLanguageStore {
    /// LeoDrop 的偏好键。老版本存的也是 rawValue，可以直接沿用。
    static let drop = InterfaceLanguageStore(
        preference: InterfaceLanguagePreference(defaultsKey: "drop.language", legacyKeys: ["leocore.interface.language.v1"], fallback: .en)
    )
}

/// 给 `Text(String)`、标题、按钮等非 LocalizedStringKey 场景用。
/// 中文直接返回 key；其他语言从对应 lproj 取。
func DropL(_ key: String) -> String {
    InterfaceLanguageStore.drop.text(key)
}

/// 带占位符的版本，避免在业务代码里拼中文。
func DropL(_ key: String, _ args: CVarArg...) -> String {
    String(format: DropL(key), arguments: args)
}

/// 「未发送」是这次新增的状态，旧版 xcstrings 里还没有对应条目；
/// 先按当前界面语言直接给文案，避免英文界面回退成中文。
func DropUnsentText() -> String {
    switch InterfaceLanguageStore.drop.current {
    case .zh: return "未发送"
    case .en: return "Not sent"
    case .de: return "Nicht gesendet"
    case .fr: return "Non envoyé"
    case .es: return "No enviado"
    }
}

func DropUnsentCountText(_ count: Int) -> String {
    switch InterfaceLanguageStore.drop.current {
    case .zh: return "未发送 \(count) 个"
    case .en: return "Not sent: \(count)"
    case .de: return "Nicht gesendet: \(count)"
    case .fr: return "Non envoyés : \(count)"
    case .es: return "No enviados: \(count)"
    }
}

/// 「接收」是这次改的栏位名，旧语言包里没有对应条目。
func DropReceiveText() -> String {
    switch InterfaceLanguageStore.drop.current {
    case .zh: return "收件箱"
    case .en: return "Inbox"
    case .de: return "Posteingang"
    case .fr: return "Boîte de réception"
    case .es: return "Bandeja de entrada"
    }
}

/// Drop 第三栏顶部三个视角的标题。
func DropBoardTabTitle(_ tab: DropBoardTab) -> String {
    switch tab {
    case .deliver: return DropL("发件箱")
    case .accept: return DropReceiveText()
    }
}

/// 设备在线状态：Kit 里只给中文，这里按当前语言重写。
func DropPresenceText(_ device: DropDevice, now: Date = Date()) -> String {
    if device.isLocal { return DropL("本机") }
    if device.isOnline { return DropL("在线") }
    guard let lastSeenAt = device.lastSeenAt else { return DropL("离线 · 未连接") }
    let interval = now.timeIntervalSince(lastSeenAt)
    if interval < 60 { return DropL("离线 · 刚刚还在") }
    if interval < 3_600 { return DropL("离线 · %lld 分钟前", Int(interval / 60)) }
    if interval < 86_400 { return DropL("离线 · %lld 小时前", Int(interval / 3_600)) }
    return DropL("离线 · %lld 天前", Int(interval / 86_400))
}

/// 文件状态：Kit 的 `label` 带数量，按当前语言重写。
func DropStatusLabel(_ status: DropFileStatus) -> String {
    switch status {
    case .synced(let count):
        return count <= 1 ? DropL("仅本机持有") : DropL("已同步到 %lld 台设备", count)
    case .transferring(let progress):
        return DropL("传输中 %lld%%", Int(progress * 100))
    case .awaitingPickup:
        return DropL("待取")
    case .localMissing:
        return DropL("本机无 · 其他设备有")
    case .archived:
        return DropL("已归档")
    case .conflict:
        return DropL("冲突副本")
    }
}

/// 语言选择页：面板本体在 LeoCore，这里只把本 App 的颜色与文案传进去。
struct DropLanguageSheet: View {
    @ObservedObject var language: DropLanguageStore

    var body: some View {
        InterfaceLanguageSheet(
            store: language,
            style: .init(
                background: DropTheme.canvas,
                rowBackground: DropTheme.surfaceElevated,
                primaryText: .primary,
                secondaryText: .secondary,
                accent: DropTheme.accent,
                hairline: DropTheme.hairline,
                title: DropL("界面语言"),
                doneTitle: DropL("完成"),
                note: DropL("切换后整个 App 立即生效，语言会记在本机。")
            )
        )
    }
}
