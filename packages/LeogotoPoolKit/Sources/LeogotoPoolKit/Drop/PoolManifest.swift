import Foundation

/// 一台设备对外声明的池子内容清单。
///
/// 只有元信息：相对路径、大小、时间、指纹。**不含文件内容**。
/// 「点同步」时先换清单，再按差集拉文件——这样版本没变就不必传任何字节。
public struct PoolManifest: Codable, Sendable, Hashable {
    public struct Entry: Codable, Sendable, Hashable {
        public var relativePath: String
        public var byteCount: Int64
        public var modifiedAt: Date
        public var fingerprint: String?

        public init(relativePath: String, byteCount: Int64, modifiedAt: Date, fingerprint: String? = nil) {
            self.relativePath = relativePath
            self.byteCount = byteCount
            self.modifiedAt = modifiedAt
            self.fingerprint = fingerprint
        }
    }

    public var deviceID: String
    public var version: Int
    public var generatedAt: Date
    public var entries: [Entry]

    public init(deviceID: String, version: Int, generatedAt: Date = Date(), entries: [Entry]) {
        self.deviceID = deviceID
        self.version = version
        self.generatedAt = generatedAt
        self.entries = entries
    }

    public var totalByteCount: Int64 {
        entries.reduce(0) { $0 + $1.byteCount }
    }

    /// 与本机清单的差集：对方有、我没有的（待取），我有、对方没有的（可推送）。
    public func diff(against local: PoolManifest) -> (missingLocally: [Entry], missingRemotely: [Entry]) {
        let localPaths = Set(local.entries.map(\.relativePath))
        let remotePaths = Set(entries.map(\.relativePath))
        return (
            entries.filter { !localPaths.contains($0.relativePath) },
            local.entries.filter { !remotePaths.contains($0.relativePath) }
        )
    }
}

/// 同名冲突的处理结果：两份都留，谁也没覆盖谁。
public struct PoolConflict: Codable, Hashable, Sendable {
    public var relativePath: String
    /// 保留下来的第二份，形如 `封面-final (iPhone 15 Pro 冲突).psd`。
    public var copyRelativePath: String
    public var detectedAt: Date
    public var remoteDeviceID: String

    public init(relativePath: String, copyRelativePath: String, detectedAt: Date = Date(), remoteDeviceID: String) {
        self.relativePath = relativePath
        self.copyRelativePath = copyRelativePath
        self.detectedAt = detectedAt
        self.remoteDeviceID = remoteDeviceID
    }
}
