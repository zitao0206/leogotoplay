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
public struct PoolState: Codable, Sendable {
    public var deviceID: String
    public var deviceName: String
    public var receipts: [String]
    public var archived: [String]
    public var conflicts: [PoolConflict]
    public var manifestVersion: Int

    public init(
        deviceID: String,
        deviceName: String,
        receipts: [String] = [],
        archived: [String] = [],
        conflicts: [PoolConflict] = [],
        manifestVersion: Int = 0
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.receipts = receipts
        self.archived = archived
        self.conflicts = conflicts
        self.manifestVersion = manifestVersion
    }

    public static func makeFresh() -> PoolState {
        PoolState(deviceID: UUID().uuidString, deviceName: defaultDeviceName)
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
public struct PoolSettings: Codable, Sendable, Equatable {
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

    public static let `default` = PoolSettings()
}
