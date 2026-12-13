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
        /// 顺时针 90° 的次数（0…3）；旧草稿没有这个字段时按不旋转处理
        var rotation: Int? = nil
        /// 该段自己的裁剪框；旧草稿没有这个字段按不裁剪处理
        var crop: CropData? = nil
    }

    /// 项目级画面裁剪框（归一化、原点左上）。旧草稿没有这一项按不裁剪处理。
    struct CropData: Codable, Equatable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        /// 裁剪框是在「旋转后」还是「未旋转」的画面上画的；旧草稿没这个字段时按当前方向推断。
        var rotated: Bool? = nil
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

    /// V6.15：项目自定义封面在 VideoCoverStore 里的 key。
    /// 相册草稿恢复后 source.url 变成草稿副本路径，只按路径哈希算 key 会读不到原先设的封面；
    /// 存草稿时把 key 一起快照下来（视频库来源是 item-<id>，本来就稳定）。
    var coverKey: String? = nil

    /// 项目级画面裁剪框；旧草稿按 nil（不裁剪）处理。
    var crop: CropData? = nil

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

    /// 草稿卡片快照下来的缩略图名：清孤儿缩略图时要把它们排除在外。
    static func thumbnailNames() -> Set<String> {
        Set(all().values.compactMap { $0.thumbnailName })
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

    /// 最近编辑：按最近一次保存草稿的时间倒序。
    /// V6.13：默认不再截断到 8 条 —— 之前写死 8 条导致 ScrollView 里"拖到底也没更多"，
    /// 必须删掉一条第 9 条才露出来。现在全部展示，由页面自己滚动 / 懒加载。
    /// 相册草稿若副本已丢失（旧 bug 遗留的坏记录），直接不显示——它无法再继续编辑。
    static func recent(limit: Int = .max) -> [(id: UUID, draft: EditorDraft)] {
        let files = VideoFileStore.shared
        return all()
            .compactMap { key, draft -> (UUID, EditorDraft)? in
                guard let id = UUID(uuidString: key) else { return nil }
                if let name = draft.sourceFileName,
                   !FileManager.default.fileExists(atPath: files.draftVideoURL(for: name).path) {
                    return nil
                }
                return (id, draft)
            }
            .sorted { $0.1.updatedAt > $1.1.updatedAt }
            .prefix(limit)
            .map { $0 }
    }

    /// 自愈：清掉「相册草稿副本已丢失」的坏记录（旧 bug 的遗留）及其缩略图。
    /// 只有真的删了东西才写盘 + 广播，避免 Cut 页 onAppear 反复触发造成重建循环。
    static func pruneBrokenDrafts() {
        var drafts = all()
        let files = VideoFileStore.shared
        let broken = drafts.filter { _, draft in
            guard let name = draft.sourceFileName else { return false }
            return !FileManager.default.fileExists(atPath: files.draftVideoURL(for: name).path)
        }
        guard !broken.isEmpty else { return }
        for (key, draft) in broken {
            drafts.removeValue(forKey: key)
            // V6.15：源片已经不在了，自定义封面也别留着（卡片会挂一张对不上号的图）
            if let id = UUID(uuidString: key) {
                discardCoverFiles(for: draft, id: id)
            } else {
                files.deleteThumbnail(named: draft.thumbnailName)
            }
        }
        guard let data = try? JSONEncoder().encode(drafts) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
        EditorDraftCenter.shared.bump()
    }

    /// 新项目的默认名字：当天日期 - 当天第几个项目，形如 `1205-01`。
    /// 编号只增不回收，删掉一条记录也不会让后来的项目复用旧号。
    static func nextProjectName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMdd"
        let prefix = formatter.string(from: now)

        // 计数器按天存在 UserDefaults 里：翻新前的老草稿没有编号也能接着往后排
        let counterKey = "leogotoplay.editor.projectCounter.\(prefix)"
        var used = UserDefaults.standard.integer(forKey: counterKey)

        // V6.11：老草稿是 1205(01)、新草稿是 1205-01，两种格式都算进最大编号
        let pattern = try? NSRegularExpression(pattern: #"^\#(prefix)[(-](\d+)\)?$"#)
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
        return "\(prefix)-\(String(format: "%02d", next))"
    }

    /// V6.11：老草稿名字 `1205(08)` 在卡片上统一显示成 `1205-08`；
    /// 用户自己改过的名字原样返回，不改写已存的数据。
    static func normalizedProjectName(_ raw: String) -> String {
        let pattern = try? NSRegularExpression(pattern: #"^(\d{4})\((\d+)\)$"#)
        let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        guard let match = pattern?.firstMatch(in: raw, range: range),
              let dateRange = Range(match.range(at: 1), in: raw),
              let numberRange = Range(match.range(at: 2), in: raw),
              let number = Int(raw[numberRange])
        else { return raw }
        return "\(raw[dateRange])-\(String(format: "%02d", number))"
    }

    /// V6.11：只改这条编辑记录的名字。不动剪辑现场、不动 updatedAt（卡片排序不跳），
    /// 视频库里的文件名 / 原片都不受影响。
    static func rename(id: UUID, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var drafts = all()
        guard var draft = drafts[key(for: id)], (draft.title ?? "") != trimmed else { return }
        draft.title = trimmed
        drafts[key(for: id)] = draft
        write(drafts)
    }

    /// V6.13：封面自愈用 —— 只把重新抽好的封面名写回这条草稿，不动剪辑现场 / 名字 / updatedAt。
    /// 写盘会广播 revision，Cut 页的卡片随之重建，ThumbnailView 会重新读盘出图。
    static func setThumbnail(_ name: String?, for id: UUID) {
        guard let name, !name.isEmpty else { return }
        var drafts = all()
        guard var draft = drafts[key(for: id)], (draft.thumbnailName ?? "") != name else { return }
        draft.thumbnailName = name
        drafts[key(for: id)] = draft
        write(drafts)
    }

    /// V6.15：项目已经没有可用源片 / 记录被移除时，把它专属的封面资源一起删掉。
    /// 自定义封面在 VideoCoverStore（按 coverKey）；缩略图只有相册草稿是专属文件，
    /// 视频库草稿的 thumbnailName 指向库封面、是共享的，绝对不能删。
    /// 老草稿没存 coverKey，这里把 library(id) 和 temporary(副本路径) 两种历史 key 都试一遍。
    private static func discardCoverFiles(for draft: EditorDraft, id: UUID) {
        let files = VideoFileStore.shared
        var keys: Set<String> = [VideoCoverKeys.library(id)]
        if let key = draft.coverKey, !key.isEmpty { keys.insert(key) }
        if let name = draft.sourceFileName {
            keys.insert(VideoCoverKeys.temporary(files.draftVideoURL(for: name)))
        }
        let covers = VideoCoverStore.shared
        for key in keys where covers.record(for: key) != nil {
            covers.remove(for: key)
        }
        if draft.sourceFileName != nil {
            files.deleteThumbnail(named: draft.thumbnailName)
        }
    }

    /// V6.15：清掉封面文件 + 草稿里的封面快照（写盘会广播 revision，卡片立刻刷新）。
    /// - 源片被删 / 时间轴上没有任何视频时调用：记录保留，卡片回退到首帧或「找不到源视频」。
    /// - `removeRecord == true` 时连草稿记录一起删（Remove 菜单用），相册草稿副本也一并清掉。
    static func clearCovers(forDraftID id: UUID, removeRecord: Bool = false) {
        var drafts = all()
        guard let draft = drafts[key(for: id)] else { return }
        discardCoverFiles(for: draft, id: id)
        if removeRecord {
            drafts.removeValue(forKey: key(for: id))
        } else {
            var updated = draft
            updated.thumbnailName = nil
            updated.coverKey = nil
            drafts[key(for: id)] = updated
        }
        write(drafts)
        if removeRecord {
            VideoFileStore.shared.deleteDraftVideo(named: draft.sourceFileName)
        }
    }

    /// V6.10：只删这条编辑记录，视频库里的文件不动。
    /// V6.15：连项目自定义封面、相册草稿专属源视频/缩略图一起清，避免残留对不上号的封面。
    static func remove(id: UUID) {
        clearCovers(forDraftID: id, removeRecord: true)
    }
}
