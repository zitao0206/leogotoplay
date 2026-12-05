import Combine
import Foundation
import LeogotoPlayCore

/// V4.0：剪辑草稿。
///
/// 把用户离开剪辑页时的现场（分段区间、每段的倍速/音量、播放头位置）存到本机，
/// 下次从「最近编辑」点同一个视频回来，就直接还原到那一刻，而不是一条从头开始的完整片段。
/// 只有视频库里的视频才有草稿（相册/文件的临时视频离开就删，没地方存）。
struct EditorDraft: Codable, Equatable {
    struct ClipData: Codable, Equatable {
        var start: Double
        var end: Double
        var speed: Double
        var volume: Double
    }

    var clips: [ClipData]
    var playhead: Double
    var isAspectFill: Bool
    var updatedAt: Date

    // V6.10：「最近编辑」改成独立于视频库的记录，库里把源视频删了也要能继续占位，
    // 所以把卡片需要的标题 / 时长 / 缩略图在存草稿时一起快照下来。旧草稿没有这几个字段，按 nil 处理。
    var title: String? = nil
    var duration: Double? = nil
    var thumbnailName: String? = nil

    /// 相册来源草稿的源视频：落盘到草稿目录后的文件名（仅 temporary 来源有值）。
    /// 视频库来源的草稿用 item.id 直接指向库文件，不需要这个字段。旧草稿按 nil 处理。
    var sourceFileName: String? = nil

    /// 成片时长，用来在「最近编辑」卡片上标草稿的时长
    var outputDuration: Double {
        clips.reduce(0) { $0 + max(0, $1.end - $1.start) / max($1.speed, 0.01) }
    }
}

/// V6.10：草稿变化的广播。
/// Cut / Library / Me 三个 Tab 常驻，从一个 Tab 存了草稿，另一个 Tab 的「最近编辑」
/// 不会自己重建，看上去就像记录丢了。这里给草稿存储加一个可观察的版本号，
/// 任何一处写入都 +1，Cut 页订阅它就能立刻重读。
final class EditorDraftCenter: ObservableObject {
    static let shared = EditorDraftCenter()

    @Published private(set) var revision = 0

    func bump() {
        if Thread.isMainThread {
            revision &+= 1
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.revision &+= 1
            }
        }
    }
}

enum EditorDraftStore {
    private static let storageKey = "leogotoplay.editor.drafts"

    private static func all() -> [String: EditorDraft] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let drafts = try? JSONDecoder().decode([String: EditorDraft].self, from: data)
        else { return [:] }
        return drafts
    }

    private static func write(_ drafts: [String: EditorDraft]) {
        guard let data = try? JSONEncoder().encode(drafts) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
        EditorDraftCenter.shared.bump()
    }

    private static func key(for id: UUID) -> String { id.uuidString }

    /// 按草稿 id 读取。视频库来源的草稿 id 就是 item.id；相册来源是独立生成的 id。
    static func draft(forDraftID id: UUID) -> EditorDraft? {
        all()[key(for: id)]
    }

    /// 按草稿 id 保存（temporary 来源用）。
    static func save(_ draft: EditorDraft, draftID: UUID) {
        var drafts = all()
        drafts[key(for: draftID)] = draft
        write(drafts)
    }

    // 以下按 VideoItem 的接口保留给视频库来源：草稿 id 就是 item.id
    static func draft(for item: VideoItem) -> EditorDraft? {
        draft(forDraftID: item.id)
    }

    static func hasDraft(for item: VideoItem) -> Bool {
        draft(for: item) != nil
    }

    static func save(_ draft: EditorDraft, for item: VideoItem) {
        save(draft, draftID: item.id)
    }

    static func clear(for item: VideoItem) {
        var drafts = all()
        drafts.removeValue(forKey: key(for: item.id))
        write(drafts)
    }

    /// 最近编辑：按最近一次保存草稿的时间倒序
    static func recent(limit: Int = 8) -> [(id: UUID, draft: EditorDraft)] {
        all()
            .compactMap { key, draft in UUID(uuidString: key).map { ($0, draft) } }
            .sorted { $0.1.updatedAt > $1.1.updatedAt }
            .prefix(limit)
            .map { $0 }
    }

    /// 新项目的默认名字：当天日期 + 当天第几个项目，形如 `1205(01)`。
    /// 编号只增不回收，删掉一条记录也不会让后来的项目复用旧号。
    static func nextProjectName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMdd"
        let prefix = formatter.string(from: now)

        // 计数器按天存在 UserDefaults 里：翻新前的老草稿没有编号也能接着往后排
        let counterKey = "leogotoplay.editor.projectCounter.\(prefix)"
        var used = UserDefaults.standard.integer(forKey: counterKey)

        let pattern = try? NSRegularExpression(pattern: "^\(prefix)\\((\\d+)\\)$")
        for draft in all().values {
            guard let title = draft.title else { continue }
            let range = NSRange(title.startIndex..<title.endIndex, in: title)
            guard let match = pattern?.firstMatch(in: title, range: range),
                  let numberRange = Range(match.range(at: 1), in: title),
                  let value = Int(title[numberRange])
            else { continue }
            used = max(used, value)
        }

        let next = used + 1
        UserDefaults.standard.set(next, forKey: counterKey)
        return "\(prefix)(\(String(format: "%02d", next)))"
    }

    /// V6.10：只删这条编辑记录，视频库里的文件不动。
    /// 相册来源的草稿有专属源视频/缩略图，随记录一起清掉，避免垃圾堆积。
    static func remove(id: UUID) {
        var drafts = all()
        let removed = drafts.removeValue(forKey: key(for: id))
        write(drafts)
        guard let removed, removed.sourceFileName != nil else { return }
        // 只有相册草稿才落专属文件；缩略图名是草稿专属生成的，不会与视频库共用
        let files = VideoFileStore.shared
        files.deleteDraftVideo(named: removed.sourceFileName)
        files.deleteThumbnail(named: removed.thumbnailName)
    }
}
