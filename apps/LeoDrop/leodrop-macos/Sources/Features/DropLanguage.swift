import LeogotoDropKit
import LeoUI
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

/// 单个数量：模板是复数格式，用 `String(format:)` 才能按 1/多 选变体。
func DropL(_ key: String, count: Int) -> String {
    String(format: InterfaceLanguageStore.drop.text(key), count)
}

/// 带占位符的版本，避免在业务代码里拼中文。
func DropL(_ key: String, _ args: CVarArg...) -> String {
    String(format: DropL(key), arguments: args)
}

/// 「未发送」：旧语言包里没有这条，现在统一走词表。
func DropUnsentText() -> String { DropL("未发送") }

func DropUnsentCountText(_ count: Int) -> String { DropL("未发送 %lld 个", count: count) }

/// 「接收」是这次改的栏位名。
func DropReceiveText() -> String { DropL("收件箱") }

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
    if interval < 3_600 { return DropL("离线 · %lld 分钟前", count: Int(interval / 60)) }
    if interval < 86_400 { return DropL("离线 · %lld 小时前", count: Int(interval / 3_600)) }
    return DropL("离线 · %lld 天前", count: Int(interval / 86_400))
}

/// 文件状态：Kit 的 `label` 带数量，按当前语言重写。
func DropStatusLabel(_ status: DropFileStatus) -> String { status.label }

/// 语言选择页：面板本体在 LeoUI，这里只把本 App 的颜色与文案传进去。
struct DropLanguageSheet: View {
    @ObservedObject var language: DropLanguageStore

    var body: some View {
        InterfaceLanguageListSheet(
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
                note: DropL("切换后整个 App 立即生效。"),
                currentTitle: DropL("当前")
            ),
            searchPlaceholder: DropL("搜索语言"),
            systemTitle: DropL("跟随系统")
        )
    }
}
