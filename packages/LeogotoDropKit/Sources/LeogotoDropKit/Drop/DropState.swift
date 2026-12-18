import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// 池子的持久状态。
///
/// 三件事必须落盘，否则会「双方都以为对方还有」：
/// 1. `receipts` —— 本机当前持有哪些相对路径，删除后要撤回并回传给对端；
/// 2. `archived` —— 哪些 .md 是文字归档产物，列表里显示「已归档」；
/// 3. `conflicts` —— 同名冲突保留的第二份。
public struct DropState: Codable, Sendable {
    public var deviceID: String
    public var deviceName: String
    public var receipts: [String]
    public var archived: [String]
    public var conflicts: [DropConflict]
    public var manifestVersion: Int
    /// 接收根里的文件是谁送来的：相对路径 → deviceID。列表要按设备分组，靠它。
    public var receivedFrom: [String: String]
    /// Share 里的文件第一次确认送达的时间：相对路径 → 时间。保留策略按它算。
    public var sharedAt: [String: Date]
    /// 已投递台账：deviceID → 已确认送达的相对路径。重启后仍能按设备展示「已投递」。
    public var deliveredTo: [String: [String]]
    /// 待投递队列：deviceID → 已加入这台设备「已发送」、但还没送达的相对路径。
    /// 设备离线时先落盘，等上线后的心跳自动补发，重启也不丢。
    public var pendingTo: [String: [String]]
    /// 用户右键删掉的接收目录。设备记录还在，但目录不再自动重建，直到它再次发来文件。
    public var hiddenIncomingFolders: [String]

    public init(
        deviceID: String,
        deviceName: String,
        receipts: [String] = [],
        archived: [String] = [],
        conflicts: [DropConflict] = [],
        manifestVersion: Int = 0,
        receivedFrom: [String: String] = [:],
        sharedAt: [String: Date] = [:],
        deliveredTo: [String: [String]] = [:],
        pendingTo: [String: [String]] = [:],
        hiddenIncomingFolders: [String] = []
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.receipts = receipts
        self.archived = archived
        self.conflicts = conflicts
        self.manifestVersion = manifestVersion
        self.receivedFrom = receivedFrom
        self.sharedAt = sharedAt
        self.deliveredTo = deliveredTo
        self.pendingTo = pendingTo
        self.hiddenIncomingFolders = hiddenIncomingFolders
    }

    /// 老状态文件里没有 `receivedFrom`，缺字段不能当成坏文件。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try container.decode(String.self, forKey: .deviceID)
        deviceName = try container.decode(String.self, forKey: .deviceName)
        receipts = try container.decodeIfPresent([String].self, forKey: .receipts) ?? []
        archived = try container.decodeIfPresent([String].self, forKey: .archived) ?? []
        conflicts = try container.decodeIfPresent([DropConflict].self, forKey: .conflicts) ?? []
        manifestVersion = try container.decodeIfPresent(Int.self, forKey: .manifestVersion) ?? 0
        receivedFrom = try container.decodeIfPresent([String: String].self, forKey: .receivedFrom) ?? [:]
        sharedAt = try container.decodeIfPresent([String: Date].self, forKey: .sharedAt) ?? [:]
        deliveredTo = try container.decodeIfPresent([String: [String]].self, forKey: .deliveredTo) ?? [:]
        pendingTo = try container.decodeIfPresent([String: [String]].self, forKey: .pendingTo) ?? [:]
        hiddenIncomingFolders = try container.decodeIfPresent([String].self, forKey: .hiddenIncomingFolders) ?? []
    }

    public static func makeFresh() -> DropState {
        DropState(deviceID: UUID().uuidString, deviceName: defaultDeviceName)
    }

    /// `Host` 只在 macOS 有；iOS 上退到系统给设备起的名字。
    static var defaultDeviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #elseif canImport(UIKit)
        UIDevice.current.name
        #else
        "Device"
        #endif
    }
}

/// 池子的本机配置，放 UserDefaults。
public struct DropSettings: Codable, Sendable, Equatable {
    /// 关掉后允许跨网段直连；默认只在同一局域网内传。
    public var localNetworkOnly: Bool
    /// 冲突时保留两份。关掉则用较新的一份覆盖，旧版本留 7 天。
    public var keepBothOnConflict: Bool
    /// 同步隐藏文件与 .DS_Store。
    public var syncHiddenFiles: Bool
    /// 拖进来按后缀自动归位。
    public var autoGroupByType: Bool
    /// 收到消息就自动归档一份到 Docs。
    public var autoArchiveMessages: Bool
    /// 后台检查待取并提醒。默认关：同步是手动动作，不做静默轮询。
    public var checkForPickupsInBackground: Bool
    /// 传输开始后熄屏也继续（background session 语义）。
    public var continueInBackground: Bool

    public init(
        localNetworkOnly: Bool = true,
        keepBothOnConflict: Bool = true,
        syncHiddenFiles: Bool = false,
        autoGroupByType: Bool = true,
        autoArchiveMessages: Bool = false,
        checkForPickupsInBackground: Bool = false,
        continueInBackground: Bool = true
    ) {
        self.localNetworkOnly = localNetworkOnly
        self.keepBothOnConflict = keepBothOnConflict
        self.syncHiddenFiles = syncHiddenFiles
        self.autoGroupByType = autoGroupByType
        self.autoArchiveMessages = autoArchiveMessages
        self.checkForPickupsInBackground = checkForPickupsInBackground
        self.continueInBackground = continueInBackground
    }

    public static let `default` = DropSettings()
}
