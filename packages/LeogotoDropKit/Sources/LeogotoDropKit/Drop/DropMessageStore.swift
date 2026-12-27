import Combine
import Foundation

/// 消息流里的一条文字。
///
/// 文字**只进消息流**，不落成 .md、不进目录树。只有显式归档才会变成文件。
public struct DropMessage: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var text: String
    public var senderDeviceID: String
    public var senderName: String
    /// 是不是我发的。决定气泡靠哪边、以及显示「已收到」还是来源设备。
    public var isMine: Bool
    public var sentAt: Date
    /// 收到的那条是否已经看过。自己发的永远算已读。
    public var isRead: Bool
    /// 归档过的消息，即使超过保留期也不会被清理。
    public var isArchived: Bool
    /// 已确认收到的设备数（不含本机）。
    public var deliveredCount: Int
    /// 还没拿到这条的设备 ID，用于「离线，回网补发」。
    public var pendingDeviceIDs: [String]
    /// 已经确认收到的设备 ID，避免重复推同一条。
    public var deliveredDeviceIDs: [String]

    public init(
        id: UUID = UUID(),
        text: String,
        senderDeviceID: String,
        senderName: String,
        isMine: Bool,
        sentAt: Date = Date(),
        isRead: Bool = true,
        isArchived: Bool = false,
        deliveredCount: Int = 0,
        pendingDeviceIDs: [String] = [],
        deliveredDeviceIDs: [String] = []
    ) {
        self.id = id
        self.text = text
        self.senderDeviceID = senderDeviceID
        self.senderName = senderName
        self.isMine = isMine
        self.sentAt = sentAt
        self.isRead = isRead
        self.isArchived = isArchived
        self.deliveredCount = deliveredCount
        self.pendingDeviceIDs = pendingDeviceIDs
        self.deliveredDeviceIDs = deliveredDeviceIDs
    }

    /// 补拉只投递仍待接收的消息，不把已送达的历史或收件人的原文回传。
    /// 未指定收件人的旧广播仍可补拉。
    func isAvailableForPull(by recipient: String) -> Bool {
        guard isMine, senderDeviceID != recipient, !deliveredDeviceIDs.contains(recipient) else {
            return false
        }
        return pendingDeviceIDs.contains(recipient)
            || (pendingDeviceIDs.isEmpty && deliveredDeviceIDs.isEmpty)
    }

    /// 老文件里没有这两个字段，缺就按空处理；`pendingDeviceNames` 是旧名，忽略。
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        senderDeviceID = try container.decodeIfPresent(String.self, forKey: .senderDeviceID) ?? ""
        senderName = try container.decodeIfPresent(String.self, forKey: .senderName) ?? "另一台设备"
        isMine = try container.decodeIfPresent(Bool.self, forKey: .isMine) ?? false
        sentAt = try container.decodeIfPresent(Date.self, forKey: .sentAt) ?? Date()
        // 升级前的历史消息没有已读字段，一律当成已读，避免一装新版本满屏红点。
        isRead = try container.decodeIfPresent(Bool.self, forKey: .isRead) ?? true
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        deliveredDeviceIDs = try container.decodeIfPresent([String].self, forKey: .deliveredDeviceIDs) ?? []
        pendingDeviceIDs = try container.decodeIfPresent([String].self, forKey: .pendingDeviceIDs) ?? []
        deliveredCount = deliveredDeviceIDs.count
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, senderDeviceID, senderName, isMine, sentAt, isRead, isArchived
        case deliveredCount, pendingDeviceIDs, deliveredDeviceIDs
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encode(senderDeviceID, forKey: .senderDeviceID)
        try container.encode(senderName, forKey: .senderName)
        try container.encode(isMine, forKey: .isMine)
        try container.encode(sentAt, forKey: .sentAt)
        try container.encode(isRead, forKey: .isRead)
        try container.encode(isArchived, forKey: .isArchived)
        try container.encode(deliveredDeviceIDs, forKey: .deliveredDeviceIDs)
        try container.encode(pendingDeviceIDs, forKey: .pendingDeviceIDs)
        try container.encode(deliveredCount, forKey: .deliveredCount)
    }

    /// 三种固定格式各备一个实例：消息列表每渲染一行都要用它，不能每行新建一个。
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    private static let yesterdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "'昨天' HH:mm"
        return formatter
    }()
    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    public var timeText: String {
        if Calendar.current.isDateInToday(sentAt) {
            return Self.clockFormatter.string(from: sentAt)
        }
        if Calendar.current.isDateInYesterday(sentAt) {
            return Self.yesterdayFormatter.string(from: sentAt)
        }
        return Self.monthDayFormatter.string(from: sentAt)
    }
}

/// 消息的本地存储。
///
/// 保留 30 天 / 500 条，超了从最旧丢；**归档过的先落盘，不随清理消失**。
/// 不做已读回执——这类工具里，回执只会制造压力。
@MainActor
public final class DropMessageStore: ObservableObject {
    @Published public private(set) var messages: [DropMessage] = []
    @Published public private(set) var errorMessage: String?

    public let retentionDays: Int
    public let retentionCount: Int

    private let storeFile: URL
    private let paths: DropPaths
    private let deviceID: String
    private let deviceName: String

    /// 归档文件名里的时间戳，格式固定，建一次就够。
    private static let archiveFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return formatter
    }()

    public init(
        paths: DropPaths,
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
        self.storeFile = paths.messagesFile
        migrateLegacyStoreIfNeeded()
        load()
    }

    /// 未读别人的消息数，给模块栏红点用。
    public var incomingCount: Int {
        messages.filter { !$0.isMine && !$0.isRead }.count
    }

    /// 某台设备发来的未读数，给按设备分栏用。
    public func unreadCount(from deviceID: String) -> Int {
        messages.filter {
            !$0.isMine && !$0.isRead && $0.senderDeviceID == deviceID
        }.count
    }

    /// 只把某台设备发来的消息标成已读。
    public func markRead(from deviceID: String) {
        var changed = false
        for index in messages.indices {
            guard !messages[index].isMine,
                  !messages[index].isRead,
                  messages[index].senderDeviceID == deviceID else { continue }
            messages[index].isRead = true
            changed = true
        }
        guard changed else { return }
        save()
    }

    /// 进入消息页时把收到的消息全部标成已读。
    public func markAllRead() {
        var changed = false
        for index in messages.indices where !messages[index].isMine && !messages[index].isRead {
            messages[index].isRead = true
            changed = true
        }
        guard changed else { return }
        save()
    }

    /// 发一条。发送零动作：打开就是输入框，回车即发。
    @discardableResult
    public func send(_ text: String, pendingDeviceIDs: [String] = []) -> DropMessage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let message = DropMessage(
            text: trimmed,
            senderDeviceID: deviceID,
            senderName: deviceName,
            isMine: true,
            pendingDeviceIDs: pendingDeviceIDs
        )
        messages.append(message)
        trim()
        save()
        return message
    }

    /// 收到对方发来的一条。带原消息 ID，重复拉取不会变成两条。
    public func receive(id: UUID, text: String, from deviceID: String, deviceName: String, sentAt: Date) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !messages.contains(where: { $0.id == id }) else { return }
        messages.append(
            DropMessage(
                id: id,
                text: trimmed,
                senderDeviceID: deviceID,
                senderName: deviceName,
                isMine: false,
                sentAt: sentAt,
                isRead: false
            )
        )
        trim()
        save()
    }

    /// 对端确认收到：从待发里摘掉，记进已送达。
    func recordDelivery(_ message: DropMessage, to deviceID: String) {
        if !contains(id: message.id) {
            messages.append(message)
            trim()
        }
        markDelivered(message.id, to: deviceID)
    }

    public func markDelivered(_ messageID: UUID, to deviceID: String) {
        guard let index = messages.firstIndex(where: { $0.id == messageID }) else { return }
        messages[index].pendingDeviceIDs.removeAll { $0 == deviceID }
        if !messages[index].deliveredDeviceIDs.contains(deviceID) {
            messages[index].deliveredDeviceIDs.append(deviceID)
            messages[index].deliveredCount = messages[index].deliveredDeviceIDs.count
        }
        save()
    }

    /// 还没有送达某台设备的、我自己发的消息。
    public func messagesPending(for deviceID: String) -> [DropMessage] {
        messages.filter { $0.isMine && !$0.isArchived && $0.pendingDeviceIDs.contains(deviceID) }
    }

    public func contains(id: UUID) -> Bool {
        messages.contains { $0.id == id }
    }

    public func delete(_ message: DropMessage) {
        messages.removeAll { $0.id == message.id }
        save()
    }

    public func clearAll() {
        messages.removeAll()
        save()
    }

    /// 归档：写成 `2026-12-15 1432 · iPhone 15 Pro.md`，直接落在共享根里。
    ///
    /// 首行就是正文，末尾只附一行来源注释。归档后这条消息不再受保留期清理。
    @discardableResult
    public func archive(_ message: DropMessage) throws -> String {
        let directory = paths.root
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let stamp = Self.archiveFormatter.string(from: message.sentAt)
        let source = message.isMine ? deviceName : message.senderName
        var fileName = "\(stamp) · \(source).md"

        var destination = directory.appendingPathComponent(fileName)
        var index = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            fileName = "\(stamp) · \(source) \(index).md"
            destination = directory.appendingPathComponent(fileName)
            index += 1
        }

        let body = "\(message.text)\n\n<!-- 来自 \(source) · \(message.timeText) · 由 LeoDrop 归档 -->\n"
        try body.write(to: destination, atomically: true, encoding: .utf8)

        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index].isArchived = true
            save()
        }

        return fileName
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

    /// 老版本的 `.messages.json` 在共享根里，升级后搬进 `State/`。
    private func migrateLegacyStoreIfNeeded() {
        let fm = FileManager.default
        let legacy = paths.legacyMessagesFile
        try? fm.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
        guard !fm.fileExists(atPath: storeFile.path),
              fm.fileExists(atPath: legacy.path) else { return }
        if (try? fm.moveItem(at: legacy, to: storeFile)) == nil {
            try? fm.copyItem(at: legacy, to: storeFile)
            try? fm.removeItem(at: legacy)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeFile),
              let decoded = try? JSONDecoder.drop.decode([DropMessage].self, from: data) else {
            return
        }
        messages = decoded
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: paths.stateDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder.drop.encode(messages)
            try data.write(to: storeFile, options: .atomic)
        } catch {
            errorMessage = DropText("消息没存下来：%@", error.localizedDescription)
        }
    }
}

/// 删除或裁剪本地收件箱时只保留 UUID，避免旧设备重推或离线补拉恢复已删除的文字。
@MainActor
public final class DropMessageTombstones {
    private static let key = "leodrop.messages.removed.v1"
    private let defaults: UserDefaults
    private var removed: Set<String>

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        removed = Set(defaults.stringArray(forKey: Self.key) ?? [])
    }

    public func contains(_ id: UUID) -> Bool {
        removed.contains(id.uuidString)
    }

    public func record(_ ids: Set<String>) {
        let previous = removed.count
        removed.formUnion(ids.compactMap { UUID(uuidString: $0)?.uuidString })
        if removed.count != previous {
            defaults.set(Array(removed), forKey: Self.key)
        }
    }
}
