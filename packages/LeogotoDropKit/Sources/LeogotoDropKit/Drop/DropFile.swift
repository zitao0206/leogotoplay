import Foundation

/// 池内的一件文件。
///
/// 池内文件是**只读快照**：App 不提供打开与编辑入口，只能整文件删除或移出。
/// 不可变带来一个红利——同步永远不需要内容变更检测，也不需要冲突合并。
public struct DropFile: Identifiable, Hashable, Sendable {
    /// 相对池根的路径，也就是文件名本身。跨设备唯一，所以直接当 id。
    public var id: String { relativePath }

    public let relativePath: String
    public let name: String
    public let byteCount: Int64
    public let modifiedAt: Date
    /// SHA-256 指纹。大文件按需计算，未算时为 nil。
    public let fingerprint: String?
    /// 哪台设备最早把这件东西放进池子。本机放的为 nil。
    public let originDeviceID: String?
    public let status: DropFileStatus

    public init(
        relativePath: String,
        name: String,
        byteCount: Int64,
        modifiedAt: Date,
        fingerprint: String? = nil,
        originDeviceID: String? = nil,
        status: DropFileStatus
    ) {
        self.relativePath = relativePath
        self.name = name
        self.byteCount = byteCount
        self.modifiedAt = modifiedAt
        self.fingerprint = fingerprint
        self.originDeviceID = originDeviceID
        self.status = status
    }

    public var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    public var isNote: Bool {
        fileExtension == "md" || fileExtension == "txt"
    }

    public var systemImage: String {
        switch fileExtension {
        case "mp4", "mov", "m4v", "mkv", "avi":
            return "film"
        case "jpg", "jpeg", "png", "heic", "gif", "webp", "svg":
            return "photo"
        case "mp3", "m4a", "wav", "aiff", "flac":
            return "waveform"
        case "md", "txt":
            return "note.text"
        case "zip", "dmg", "pkg", "tar", "gz":
            return "shippingbox"
        default:
            return "doc"
        }
    }
}

/// 文件在列表里显示的状态，六种，全部显式表达，不靠猜。
public enum DropFileStatus: Hashable, Sendable {
    /// 本机有，且已知的设备都拿到同一份。
    case synced(deviceCount: Int)
    /// 正在传输，0…1。
    case transferring(progress: Double)
    /// 对端有、本机还没点同步取回。
    case awaitingPickup(deviceCount: Int)
    /// 本机没有，别的设备持有完整副本。
    case localMissing(deviceID: String)
    /// 已经归档成文件（文字转存）。
    case archived
    /// 同名冲突，保留两份，谁也没覆盖谁。
    case conflict(copyName: String)

    public var label: String {
        switch self {
        case .synced(let count):
            // 只有本机持有不算「同步」——池子不是镜像，得把这件事说清楚。
            if count <= 1 { return DropText("仅本机持有") }
            return DropText("已同步到 %lld 台设备", count: count)
        case .transferring(let progress):
            return DropText("传输中 %lld%%", Int(progress * 100))
        case .awaitingPickup:
            return DropText("待取")
        case .localMissing:
            return DropText("本机无 · 其他设备有")
        case .archived:
            return DropText("已归档")
        case .conflict:
            return DropText("冲突副本")
        }
    }

    /// 列表里的短标签，给状态列用。
    public var shortLabel: String {
        switch self {
        case .synced(let count):
            return count <= 1 ? DropText("仅本机") : DropText("已同步")
        case .transferring:
            return DropText("传输中")
        case .awaitingPickup:
            return DropText("待取")
        case .localMissing:
            return DropText("本机无")
        case .archived:
            return DropText("已归档")
        case .conflict:
            return DropText("冲突副本")
        }
    }

    public var isWarning: Bool {
        switch self {
        case .awaitingPickup, .localMissing, .conflict:
            return true
        case .synced, .transferring, .archived:
            return false
        }
    }
}
