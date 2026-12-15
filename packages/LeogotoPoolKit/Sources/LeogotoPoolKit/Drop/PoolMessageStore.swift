import Combine
import Foundation

/// 消息流里的一条文字。
///
/// 文字**只进消息流**，不落成 .md、不进目录树。只有显式归档才会变成文件。
public struct PoolMessage: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var text: String
    public var senderDeviceID: String
    public var senderName: String
    /// 是不是我发的。决定气泡靠哪边、以及显示「已收到」还是来源设备。
    public var isMine: Bool
    public var sentAt: Date
    /// 归档过的消息，即使超过保留期也不会被清理。
    public var isArchived: Bool
    /// 已确认收到的设备数（不含本机）。
    public var deliveredCount: Int
    /// 还没拿到这条的设备名，用于「1 台离线，回网补发」。
    public var pendingDeviceNames: [String]

    public init(
        id: UUID = UUID(),
        text: String,
        senderDeviceID: String,
        senderName: String,
        isMine: Bool,
        sentAt: Date = Date(),
        isArchived: Bool = false,
        deliveredCount: Int = 0,
        pendingDeviceNames: [String] = []
    ) {
        self.id = id
        self.text = text
        self.senderDeviceID = senderDeviceID
        self.senderName = senderName
        self.isMine = isMine
        self.sentAt = sentAt
        self.isArchived = isArchived
        self.deliveredCount = deliveredCount
        self.pendingDeviceNames = pendingDeviceNames
    }

    public var timeText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        if Calendar.current.isDateInToday(sentAt) {
            formatter.dateFormat = "HH:mm"
        } else if Calendar.current.isDateInYesterday(sentAt) {
            formatter.dateFormat = "'昨天' HH:mm"
        } else {
            formatter.dateFormat = "M月d日 HH:mm"
        }
        return formatter.string(from: sentAt)
    }
}

/// 消息的本地存储。
///
/// 保留 30 天 / 500 条，超了从最旧丢；**归档过的先落盘，不随清理消失**。
/// 不做已读回执——这类工具里，回执只会制造压力。
@MainActor
public final class PoolMessageStore: ObservableObject {
    @Published public private(set) var messages: [PoolMessage] = []
    @Published public private(set) var errorMessage: String?

    public let retentionDays: Int
    public let retentionCount: Int

    private let storeFile: URL
    private let paths: PoolPaths
    private let deviceID: String
    private let deviceName: String

    public init(
        paths: PoolPaths,
        deviceID: String,
        deviceName: String,
        retentionDays: Int = 30,
        retentionCount: Int = 500
    ) {
        self.paths = paths
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.retentionDays = retentionDays
        self.retentionCount = retentionCount
        self.storeFile = paths.root.appendingPathComponent(".messages.json")
        load()
    }

    /// 未读别人的消息数，给模块栏红点用。
    public var incomingCount: Int {
        messages.filter { !$0.isMine }.count
    }

    /// 发一条。发送零动作：打开就是输入框，回车即发。
    @discardableResult
    public func send(_ text: String, pendingDeviceNames: [String] = []) -> PoolMessage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let message = PoolMessage(
            text: trimmed,
            senderDeviceID: deviceID,
            senderName: deviceName,
            isMine: true,
            pendingDeviceNames: pendingDeviceNames
        )
        messages.append(message)
        trim()
        save()
        return message
    }

    /// 收到对方发来的一条。
    public func receive(text: String, from deviceID: String, deviceName: String, sentAt: Date) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        messages.append(
            PoolMessage(
                text: trimmed,
                senderDeviceID: deviceID,
                senderName: deviceName,
                isMine: false,
                sentAt: sentAt
            )
        )
        trim()
        save()
    }

    public func delete(_ message: PoolMessage) {
        messages.removeAll { $0.id == message.id }
        save()
    }

    public func clearAll() {
        messages.removeAll()
        save()
    }

    /// 归档：写成 `Docs/2026-12-15 1432 · iPhone 15 Pro.md`。
    ///
    /// 首行就是正文，末尾只附一行来源注释。归档后这条消息不再受保留期清理。
    @discardableResult
    public func archive(_ message: PoolMessage, into subdirectory: String = "Docs") throws -> String {
        let directory = paths.root.appendingPathComponent(subdirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        let stamp = formatter.string(from: message.sentAt)
        let source = message.isMine ? deviceName : message.senderName
        var fileName = "\(stamp) · \(source).md"

        var destination = directory.appendingPathComponent(fileName)
        var index = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            fileName = "\(stamp) · \(source) \(index).md"
            destination = directory.appendingPathComponent(fileName)
            index += 1
        }

        let body = "\(message.text)\n\n<!-- 来自 \(source) · \(message.timeText) · 由 LeoPool 归档 -->\n"
        try body.write(to: destination, atomically: true, encoding: .utf8)

        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index].isArchived = true
            save()
        }

        return "\(subdirectory)/\(fileName)"
    }

    // MARK: - 保留策略

    private func trim() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -retentionDays, to: Date()) ?? .distantPast
        // 归档过的留着，没归档的按天数和条数裁。
        messages.removeAll { !$0.isArchived && $0.sentAt < cutoff }
        if messages.count > retentionCount {
            let overflow = messages.count - retentionCount
            var removed = 0
            messages.removeAll { message in
                guard removed < overflow, !message.isArchived else { return false }
                removed += 1
                return true
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeFile),
              let decoded = try? JSONDecoder.pool.decode([PoolMessage].self, from: data) else {
            return
        }
        messages = decoded
    }

    private func save() {
        do {
            let data = try JSONEncoder.pool.encode(messages)
            try data.write(to: storeFile, options: .atomic)
        } catch {
            errorMessage = "消息没存下来：\(error.localizedDescription)"
        }
    }
}
