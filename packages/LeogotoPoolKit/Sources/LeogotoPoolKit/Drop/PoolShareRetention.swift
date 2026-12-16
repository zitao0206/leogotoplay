import Foundation

/// 发送池的保留策略：发出去之后，原件在 Share 里还留多久。
public enum PoolShareRetention: String, CaseIterable, Sendable {
    /// 不自动删，完全手动。
    case never
    /// 送达即删。
    case immediate
    /// 送达 3 天后删。
    case after3Days
    /// 送达 7 天后删。
    case after7Days

    public static let defaultsKey = "leopool.share.retention.v1"

    public var title: String {
        switch self {
        case .never: return "不自动删除"
        case .immediate: return "发送后立即删除"
        case .after3Days: return "发送后 3 天删除"
        case .after7Days: return "发送后 7 天删除"
        }
    }

    public var detail: String {
        switch self {
        case .never: return "Share 里的原件一直留着，只在你手动删除时消失。"
        case .immediate: return "最后一个配对设备收下后马上从 Share 删掉，池子只当中转站。"
        case .after3Days: return "送达后保留 3 天，给别的设备留出补收的时间。"
        case .after7Days: return "送达后保留 7 天，适合设备不常同时在线的情况。"
        }
    }

    /// nil 表示不按时间清理。
    public var retentionInterval: TimeInterval? {
        switch self {
        case .never, .immediate: return nil
        case .after3Days: return 3 * 24 * 60 * 60
        case .after7Days: return 7 * 24 * 60 * 60
        }
    }

    public static var current: PoolShareRetention {
        get {
            guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
                  let value = PoolShareRetention(rawValue: raw) else { return .never }
            return value
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}

/// 判断一件已经发出去的文件该不该清掉。
public enum PoolShareCleanup {
    public static func shouldRemove(
        sentAt: Date?,
        policy: PoolShareRetention,
        now: Date = Date()
    ) -> Bool {
        guard let sentAt else { return false }
        switch policy {
        case .never:
            return false
        case .immediate:
            return true
        case .after3Days, .after7Days:
            guard let interval = policy.retentionInterval else { return false }
            return now.timeIntervalSince(sentAt) >= interval
        }
    }
}
