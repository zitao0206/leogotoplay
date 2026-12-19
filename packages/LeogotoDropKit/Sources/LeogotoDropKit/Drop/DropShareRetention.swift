import Foundation

/// 发送池的保留策略：发出去之后，原件在 Share 里还留多久。
public enum DropShareRetention: String, CaseIterable, Sendable {
    /// 不自动删，完全手动。
    case never
    /// 送达即删。
    case immediate
    /// 送达 3 天后删。
    case after3Days
    /// 送达 7 天后删。
    case after7Days

    public static let defaultsKey = "leodrop.share.retention.v1"

    public var title: String {
        switch self {
        case .never: return "不处理"
        case .immediate: return "立即删除"
        case .after3Days: return "发送后 3 天删除"
        case .after7Days: return "发送后 7 天删除"
        }
    }

    public var detail: String {
        switch self {
        case .never: return "发送后不自动删除，原件一直留在 Share。"
        case .immediate: return "文件送达后立即从 Share 删除。"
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

    public static var current: DropShareRetention {
        get {
            guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
                  let value = DropShareRetention(rawValue: raw) else { return .never }
            return value
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }
}

/// 判断一件已经发出去的文件该不该清掉。
public enum DropShareCleanup {
    /// - Parameter hasPendingDelivery: 还有设备在等这份文件（`pendingTo` 里仍挂着）。
    ///   「送达即删」只在没有任何设备排队时成立，否则先删原件会让离线设备永远收不到。
    public static func shouldRemove(
        sentAt: Date?,
        policy: DropShareRetention,
        now: Date = Date(),
        hasPendingDelivery: Bool = false
    ) -> Bool {
        guard let sentAt else { return false }
        switch policy {
        case .never:
            return false
        case .immediate:
            return !hasPendingDelivery
        case .after3Days, .after7Days:
            guard let interval = policy.retentionInterval else { return false }
            return now.timeIntervalSince(sentAt) >= interval
        }
    }
}
