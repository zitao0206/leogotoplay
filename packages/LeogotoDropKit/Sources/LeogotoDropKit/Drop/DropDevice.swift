import Foundation

/// 池子里的一台设备。Mac 可以是常驻节点，iPhone/iPad 只在 App 前台在线。
public struct DropDevice: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case mac
        case phone
        case pad

        public var systemImage: String {
            switch self {
            case .mac: return "laptopcomputer"
            case .phone: return "iphone"
            case .pad: return "ipad"
            }
        }
    }

    public let id: String
    public var name: String
    public let kind: Kind
    /// 展示用的本机路径，Mac 是 `~/LeoCool`，iOS 是 `/LeoCool`。
    public var rootPath: String
    public var isLocal: Bool
    public var isOnline: Bool
    public var lastSeenAt: Date?
    /// 本机给这台设备起的备注名。对端自报的名字叫 `name`，会随对方改名而变；
    /// 备注名只在本机生效，不会被对端覆盖。
    public var localName: String?
    /// 与本机相对路径结构的匹配情况，例如 `4 / 4 一致` 或 `3 / 4 缺 Docs`。
    public var directorySummary: String
    /// 最近一次由对端自己报上来的地址。mDNS 被路由器挡住时，回推就靠它。
    public var lastKnownHost: String?
    public var lastKnownPort: UInt16?
    /// 用户手动置顶的时间。非空 = 置顶，且时间早的排在前面（先钉的在上）。
    ///
    /// 用可选时间而不是 Bool：老快照里没有这个键也能正常解码。
    public var pinnedAt: Date?

    public init(
        id: String,
        name: String,
        kind: Kind,
        rootPath: String,
        isLocal: Bool = false,
        isOnline: Bool = false,
        lastSeenAt: Date? = nil,
        directorySummary: String = "",
        localName: String? = nil,
        lastKnownHost: String? = nil,
        lastKnownPort: UInt16? = nil,
        pinnedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.rootPath = rootPath
        self.isLocal = isLocal
        self.isOnline = isOnline
        self.lastSeenAt = lastSeenAt
        self.directorySummary = directorySummary
        self.localName = localName
        self.lastKnownHost = lastKnownHost
        self.lastKnownPort = lastKnownPort
        self.pinnedAt = pinnedAt
    }

    /// 用户手动钉住了，排序时压过「在线」优先级。
    public var isPinned: Bool { pinnedAt != nil }

    /// 界面和目录名用这个：有备注名就用备注名，否则用对端自报的名字。
    public var displayName: String {
        if let localName = localName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !localName.isEmpty {
            return localName
        }
        return name
    }

    /// 在线状态文案。离线要写清「什么时候见过」，别只写灰色圆点。
    public func presenceText(now: Date = Date()) -> String {
        if isLocal { return "本机" }
        if isOnline { return "在线" }
        guard let lastSeenAt else { return "离线 · 未连接" }
        let interval = now.timeIntervalSince(lastSeenAt)
        if interval < 60 { return "离线 · 刚刚还在" }
        if interval < 3600 { return "离线 · \(Int(interval / 60)) 分钟前" }
        if interval < 86_400 { return "离线 · \(Int(interval / 3600)) 小时前" }
        return "离线 · \(Int(interval / 86_400)) 天前"
    }

    /// 同步前提：双端开机且在同一局域网。不满足时按钮要置灰并写明原因。
    public var canSyncNow: Bool {
        isLocal || isOnline
    }

    /// 是否支持清单交换与反向拉取。
    ///
    /// 手机端只做「接收投递」：它没有 `manifest` / `fetchFile` 服务，
    /// 拿它当同步目标会让整轮同步以「对方拒绝了清单请求」失败。
    /// 所以清单类操作必须先看这个标记。
    public var supportsManifest: Bool {
        kind == .mac
    }
}

/// 局域网里广播出去的一台设备摘要，不含任何文件内容。
public struct DropDeviceAdvert: Codable, Hashable, Sendable {
    public var deviceID: String
    public var displayName: String
    public var kind: String
    public var rootPath: String
    public var manifestVersion: Int
    public var sentAt: Date

    public init(
        deviceID: String,
        displayName: String,
        kind: String,
        rootPath: String,
        manifestVersion: Int,
        sentAt: Date = Date()
    ) {
        self.deviceID = deviceID
        self.displayName = displayName
        self.kind = kind
        self.rootPath = rootPath
        self.manifestVersion = manifestVersion
        self.sentAt = sentAt
    }
}
