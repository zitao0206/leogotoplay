import Combine
import Foundation

/// 一条定时投递。
///
/// 架构是**提前传 + 延迟揭示**，不是延迟传输——iOS 没有准点后台任务。
/// 文件提前放进 `.timed/`，到点由 Mac 端 move 进池。关机或睡眠错过了，
/// 下次开机补做，但不再补发通知（迟到的提醒比不提醒更烦）。
public struct DropTimedItem: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// `.timed/` 里的实际文件名。
    public var sealedFileName: String
    /// 进池后的相对路径，例如 `Medias/报价单.pdf`。
    public var relativePath: String
    public var revealAt: Date
    /// 按**接收设备**所在时区解释，UI 必须写清楚。
    public var timeZoneID: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        sealedFileName: String,
        relativePath: String,
        revealAt: Date,
        timeZoneID: String = TimeZone.current.identifier,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sealedFileName = sealedFileName
        self.relativePath = relativePath
        self.revealAt = revealAt
        self.timeZoneID = timeZoneID
        self.createdAt = createdAt
    }

    public var name: String {
        (relativePath as NSString).lastPathComponent
    }

    public var timeZone: TimeZone {
        TimeZone(identifier: timeZoneID) ?? .current
    }

    /// 例如 `12月18日 09:00（斯德哥尔摩时间）`。
    private static let revealFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    public var revealText: String {
        let formatter = Self.revealFormatter
        formatter.timeZone = timeZone

        let zoneName = timeZone.localizedName(for: .shortStandard, locale: Locale(identifier: "zh_CN"))
            ?? timeZone.identifier
        return "\(formatter.string(from: revealAt))（\(zoneName)）"
    }
}

/// 定时信箱：密封、到点揭示。
@MainActor
public final class DropTimedQueue: ObservableObject {
    @Published public private(set) var items: [DropTimedItem] = []
    @Published public private(set) var errorMessage: String?

    /// 到点揭示时回调，交给 App 层发本地通知。
    public var onReveal: ((DropTimedItem, Bool) -> Void)?

    private let paths: DropPaths
    private let indexFile: URL
    private var timer: Timer?

    /// 超过这个秒数才算「迟到」，迟到的只补做动作、不补通知。
    private let lateThreshold: TimeInterval = 300

    public init(paths: DropPaths) {
        self.paths = paths
        self.indexFile = paths.timedDirectory.appendingPathComponent("queue.json")
        load()
    }

    /// 目录树只在存在密封条目时才显示「定时信箱」分组。
    public var hasSealedItems: Bool {
        !items.isEmpty
    }

    public func start() {
        try? FileManager.default.createDirectory(at: paths.timedDirectory, withIntermediateDirectories: true)
        // 启动先补做一次：关机期间到点的，开机立刻揭示。
        revealDue(catchUp: true)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.revealDue(catchUp: false)
            }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// 把文件提前放进密封区。
    @discardableResult
    public func seal(
        source: URL,
        relativePath: String,
        revealAt: Date,
        timeZoneID: String = TimeZone.current.identifier
    ) throws -> DropTimedItem {
        try FileManager.default.createDirectory(at: paths.timedDirectory, withIntermediateDirectories: true)

        let sealedName = "\(UUID().uuidString)-\(source.lastPathComponent)"
        let sealedURL = paths.timedDirectory.appendingPathComponent(sealedName)
        try FileManager.default.copyItem(at: source, to: sealedURL)

        let item = DropTimedItem(
            sealedFileName: sealedName,
            relativePath: relativePath,
            revealAt: revealAt,
            timeZoneID: timeZoneID
        )
        items.append(item)
        items.sort { $0.revealAt < $1.revealAt }
        save()
        return item
    }

    /// 取消一条还没揭示的投递，密封文件一起删掉。
    public func cancel(_ item: DropTimedItem) {
        let sealedURL = paths.timedDirectory.appendingPathComponent(item.sealedFileName)
        try? FileManager.default.removeItem(at: sealedURL)
        items.removeAll { $0.id == item.id }
        save()
    }

    /// 把到点的搬进池子。
    public func revealDue(catchUp: Bool) {
        let now = Date()
        let due = items.filter { $0.revealAt <= now }
        guard !due.isEmpty else { return }

        for item in due {
            let sealedURL = paths.timedDirectory.appendingPathComponent(item.sealedFileName)
            let destination = paths.url(forRelativePath: item.relativePath)

            guard FileManager.default.fileExists(atPath: sealedURL.path) else {
                // 密封文件不见了（被手动删过），只清索引，别假装揭示成功。
                items.removeAll { $0.id == item.id }
                continue
            }

            do {
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                if FileManager.default.fileExists(atPath: destination.path) {
                    // 同名不覆盖，加时间戳后缀。
                    let base = destination.deletingPathExtension().lastPathComponent
                    let ext = destination.pathExtension
                    let stamp = DateFormatter.timedStamp.string(from: now)
                    let renamed = destination.deletingLastPathComponent()
                        .appendingPathComponent(ext.isEmpty ? "\(base) \(stamp)" : "\(base) \(stamp).\(ext)")
                    try FileManager.default.moveItem(at: sealedURL, to: renamed)
                } else {
                    try FileManager.default.moveItem(at: sealedURL, to: destination)
                }

                items.removeAll { $0.id == item.id }

                // 迟到的不补通知：比如昨晚 9 点该揭示、今天早上才开机。
                let isLate = now.timeIntervalSince(item.revealAt) > lateThreshold
                onReveal?(item, catchUp || isLate)
            } catch {
                errorMessage = DropText("“%@” 没能揭示：%@", item.name, error.localizedDescription)
            }
        }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexFile),
              let decoded = try? JSONDecoder.drop.decode([DropTimedItem].self, from: data) else {
            return
        }
        items = decoded.sorted { $0.revealAt < $1.revealAt }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: paths.timedDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder.drop.encode(items)
            try data.write(to: indexFile, options: .atomic)
        } catch {
            errorMessage = DropText("定时信箱没存下来：%@", error.localizedDescription)
        }
    }
}

/// FileName 里的时间戳，格式固定；建一次就够了，别每个文件都新建。
extension DateFormatter {
    static let timedStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HHmm"
        return formatter
    }()
}
