import Foundation

// MARK: - 语言（iOS，V5.0：默认英文，可在 Settings 里切换中文）

enum IOSLanguage: String, CaseIterable, Identifiable {
    case en
    case zh
    case de
    case fr
    case es

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .en: return "English"
        case .zh: return "中文"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    /// 语言列表顺序：英文最上、中文最下，其余按欧洲用户规模排在中间
    static var selectionOrder: [IOSLanguage] { [.en, .de, .fr, .es, .zh] }
}

/// 线程安全的当前语言，后台任务里也能读。
enum IOSLang {
    private static let lock = NSLock()
    private static var raw: String = UserDefaults.standard.string(forKey: iosLangKey) ?? IOSLanguage.en.rawValue

    static var current: IOSLanguage {
        get {
            lock.lock(); defer { lock.unlock() }
            return IOSLanguage(rawValue: raw) ?? .en
        }
        set {
            lock.lock(); raw = newValue.rawValue; lock.unlock()
            UserDefaults.standard.set(newValue.rawValue, forKey: iosLangKey)
        }
    }
}

let iosLangKey = "app.language"

/// 供 SwiftUI 监听的包装，用来即时刷新界面。
final class IOSLanguageStore: ObservableObject {
    static let shared = IOSLanguageStore()
    @Published var current: IOSLanguage = IOSLang.current

    func set(_ lang: IOSLanguage) {
        guard lang != current else { return }
        IOSLang.current = lang
        current = lang
    }
}

// MARK: - 取词

/// 取本地化文案。key 是中文原文，用 `{1}` `{2}` 占位。
func L(_ key: String, _ args: Any...) -> String {
    let localized: String? = switch IOSLang.current {
    case .en: iosStringsEN[key]
    case .zh: nil   // 中文是源语言，直接用 key
    case .de: iosStringsDE[key] ?? iosStringsEN[key]
    case .fr: iosStringsFR[key] ?? iosStringsEN[key]
    case .es: iosStringsES[key] ?? iosStringsEN[key]
    }
    let template = localized ?? key
    let text = iosFill(template, args)
    return IOSLang.current == .en ? iosSingularize(text) : text
}

/// 当前语言的小表；德语 / 法语 / 西语只覆盖常用文案，缺的条目回退英文

/// 英文里 "1 videos" 很扎眼，统一改单数。
private func iosSingularize(_ text: String) -> String {
    guard text.contains("1 ") else { return text }
    let forms = [
        "videos": "video", "folders": "folder", "parts": "part", "images": "image",
        "clips": "clip", "projects": "project", "results": "result", "people": "person",
        "files": "file", "items": "item", "lines": "line", "faces": "face"
    ]
    var out = text
    for (plural, singular) in forms {
        out = out.replacingOccurrences(of: "1 \(plural)", with: "1 \(singular)")
    }
    return out
}

private func iosFill(_ template: String, _ args: [Any]) -> String {
    guard !args.isEmpty, template.contains("{") else { return template }
    var result = ""
    var index = template.startIndex
    while let open = template[index...].firstIndex(of: "{") {
        let afterOpen = template.index(after: open)
        guard afterOpen < template.endIndex, template[afterOpen].isNumber else {
            result += template[index...open]
            result.append("{")
            index = afterOpen
            continue
        }
        var digits = ""
        var cursor = afterOpen
        while cursor < template.endIndex, template[cursor].isNumber {
            digits.append(template[cursor])
            cursor = template.index(after: cursor)
        }
        guard cursor < template.endIndex, template[cursor] == "}", let n = Int(digits),
              n >= 1, n <= args.count else {
            result += template[index...open]
            result.append("{")
            index = afterOpen
            continue
        }
        result += template[index..<open]
        result += iosArgText(args[n - 1])
        index = template.index(after: cursor)
    }
    result += template[index...]
    return result
}

private func iosArgText(_ value: Any) -> String {
    if let s = value as? String { return s }
    if let i = value as? Int { return String(i) }
    if let i = value as? Int64 { return String(i) }
    if let d = value as? Double { return String(format: "%g", d) }
    return String(describing: value)
}

// MARK: - 隐私政策 / 用户协议 / 联系方式

enum IOSLegal {
    static let contactEmail = "634376133@qq.com"

    static var privacyPolicy: String { IOSLang.current == .zh ? privacyPolicyZH : privacyPolicyEN }
    static var terms: String { IOSLang.current == .zh ? termsZH : termsEN }

    private static let privacyPolicyZH = """
    LeoCool 隐私政策
    更新日期：2026 年 11 月 28 日

    一、我们不收集什么
    LeoCool 的视频导入、播放、剪辑、分割、人脸打码、文字提取全部在你的 iPhone / iPad 本地完成。我们不上传你的视频、图片或识别文字，App 内也没有接入任何第三方统计、广告或行为追踪 SDK。

    二、数据存在哪里
    · 视频与缩略图：App 沙盒内的 LeoCool 目录（你随时可在 App 内删除）
    · 剪辑草稿：同一目录下的草稿文件
    · 分割、打码的中间成片：App 临时目录，关闭页面即自动删除
    · 相册访问：仅在你主动「保存到相册」时写入

    三、系统权限
    · 相册：读取你在选片时挑中的视频；保存时只写入你确认导出的成片
    · 语音识别：仅在「一键提取文字」做声音转写时使用，识别在本机完成，音频不会离开设备

    四、你的控制权
    你可以在 Settings 里一键清理本地缓存；删除 App 即删除全部本地数据。

    五、联系我们
    对本政策有任何疑问，请发邮件至 \(contactEmail)。
    """

    private static let privacyPolicyEN = """
    LeoCool Privacy Policy
    Last updated: November 28, 2026

    1. What we don't collect
    Importing, playback, editing, splitting, face blurring and text extraction all run locally on your iPhone / iPad. We never upload your videos, images or recognized text, and the app bundles no third-party analytics, advertising or tracking SDKs.

    2. Where your data lives
    · Videos and thumbnails: the LeoCool folder inside the app sandbox (you can delete them in the app at any time)
    · Editing drafts: draft files in the same folder
    · Intermediate split / blurred outputs: the app temp folder, deleted automatically when the page closes
    · Photo library: written only when you tap "Save to Photos"

    3. System permissions
    · Photos: reads the video you pick; writes only the clips you confirm saving
    · Speech recognition: used only by "Extract Text" for audio transcription; recognition runs on this device and audio never leaves it

    4. Your control
    Clear the local cache from Settings in one click; deleting the app removes all local data.

    5. Contact us
    Questions about this policy? Email \(contactEmail).
    """

    private static let termsZH = """
    LeoCool 用户协议
    更新日期：2026 年 11 月 28 日

    一、服务内容
    LeoCool 提供本地视频管理、播放、剪辑、一键分割、人脸打码、文字提取、人脸提取等功能，全部在本机离线运行。

    二、素材与版权
    你导入、编辑、导出的视频与图片须为你有合法使用权的内容。因素材侵权、肖像权或隐私争议产生的责任由你自行承担。

    三、使用限制
    不得使用本工具制作或传播违法违规内容；不得在未经他人同意的情况下，将他人影像处理后公开发布。

    四、数据与备份
    所有处理都在你的设备上完成。清理缓存、删除 App 会移除本地数据，请自行备份重要素材。

    五、免责
    因设备故障、系统异常、断电等导致的文件损坏或数据丢失，本 App 不承担赔偿责任，但会在实现上尽量避免写入中断。

    六、条款变更
    条款更新后会在 App 内展示，你继续使用即视为接受更新后的条款。

    七、联系方式
    邮件：\(contactEmail)
    """

    private static let termsEN = """
    LeoCool Terms of Use
    Last updated: November 28, 2026

    1. What the app does
    Local video management, playback, editing, one-tap splitting, face blurring, text extraction and face extraction — all offline on this device.

    2. Content and copyright
    You must own the rights to any video or image you import, edit or export. You are responsible for infringement, portrait-rights or privacy disputes caused by your material.

    3. Restrictions
    Do not use this tool to create or distribute unlawful content, and do not publish other people's footage after processing without their consent.

    4. Data and backup
    Everything is processed on your device. Clearing the cache or deleting the app removes local data — back up what matters.

    5. Disclaimer
    We are not liable for file damage or data loss caused by device failure, system errors or power loss, though we do our best to avoid interrupted writes.

    6. Changes
    Updated terms are shown in the app; continuing to use it means you accept them.

    7. Contact
    Email: \(contactEmail)
    """
}

// MARK: - 中文 → 英文对照表

let iosStringsEN: [String: String] = [
    "支持": "Support",
    "清理": "Clear",
    "%.1f 倍": "%.1f×",
    "%.1f 秒": "%.1f s",
    "0 秒": "0 s",
    "1 秒取 1 帧最不容易漏掉人脸，耗时也最长；往后每加 1 秒，抽检帧数和耗时约少一成，一闪而过的脸就更容易漏。": "One frame per second is the safest for missing faces, and also the slowest; each extra second drops sampled frames and time by roughly 10%, so quick faces are easier to miss.",
    "1 秒（最细）": "1 s (finest)",
    "10 秒（最省）": "10 s (fastest)",
    "3:4 裁切": "3:4 crop",
    "Cut · 剪辑台": "Cut · Editor",
    "LeoCool": "LeoCool",
    "LeoCool 反馈（{1}）": "LeoCool feedback ({1})",
    "Library · 视频库": "Library · Video Library",
    "clips": "clip",
    "files": "file",
    "folders": "folder",
    "images": "image",
    "items": "item",
    "lines": "line",
    "parts": "part",
    "people": "person",
    "projects": "project",
    "results": "result",
    "videos": "video",
    "{1} · macOS 端开发中": "{1} · coming soon on macOS",
    "{1} · {2} 帧": "{1} · {2} frames",
    "{1} · 开发中": "{1} · Coming soon",
    "{1} 个 · {2}": "{1} items · {2}",
    "{1} 个文件夹": "{1} folders",
    "{1} 个结果": "{1} results",
    "{1} 个视频": "{1} videos",
    "{1} 个视频 · {2}": "{1} videos · {2}",
    "{1} 个视频 · {2} 个文件夹": "{1} videos · {2} folders",
    "{1} 个视频导入失败": "{1} video(s) failed to import",
    "{1} 个视频文件会一并从磁盘删除，不可恢复": "{1} video files will be deleted from disk and can't be recovered.",
    "{1} 个项目": "{1} projects",
    "{1} 份": "{1} parts",
    "{1} 分 {2} 秒": "{1}m {2}s",
    "{1} 分钟": "{1} min",
    "{1} 剪辑版": "{1} · Edited",
    "{1} 时 {2} 分 {3} 秒": "{1}h {2}m {3}s",
    "{1} 段": "{1} clips",
    "{1} 秒": "{1} s",
    "{1}-打码": "{1}-masked",
    "{1}-打码.mp4": "{1}-masked.mp4",
    "{1}，请不要锁屏或切换程序": "{1}. Keep the screen on and stay in the app.",
    "「原始」档不重编码，帧率与码率直接沿用源片，上面两项不生效": "The Original preset doesn't re-encode: frame rate and bitrate follow the source, so the two options above don't apply.",
    "一秒允许编码器写多少数据，同时决定清晰度和文件大小。\\\\\\\\n· 体积 = 码率 × 时长 ÷ 8，码率翻倍，文件就翻倍。\\\\\\\\n· 推荐档：按源片码率 × 目标像素比例折算，并且不超过源片码率。\\\\\\\\n· 更低（0.6×）更省空间，细节略减；更高（1.6×）细节更足，但超过源片码率也不会真的变清晰；自定义直接填 Mbps。\\\\\\\\n· 码率给太少时，运动段和大面积纹理先出块、发糊。": "How much data the encoder may write per second — this sets both sharpness and file size.\\\\\\\\n· Size = bitrate × duration ÷ 8. Double the bitrate and the file doubles.\\\\\\\\n· Recommended: derived from the source bitrate by target pixel ratio, capped at the source rate.\\\\\\\\n· Lower (0.6×) saves space with slightly less detail; higher (1.6×) keeps more detail, though going above the source rate won't add real sharpness. Custom takes Mbps directly.\\\\\\\\n· Too little bitrate shows blocking in motion and large flat areas first.",
    "一秒记录多少张画面，管的是动作顺不顺，不管清晰度。\\\\\\\\n· 提高帧率不会直接把文件变大：码率固定时帧率翻倍，每帧分到的数据减半，快速运动处更容易糊。\\\\\\\\n· 只能往下选：不插帧，选比源片更高的档位没有实际意义。\\\\\\\\n· 取舍：社交发布 30 一般够用；运动、游戏、要做慢动作才需要 60。": "How many frames are recorded per second — this controls motion smoothness, not sharpness.\\\\\\\\n· A higher frame rate doesn't inflate the file: with a fixed bitrate, doubling the rate halves the data per frame, so fast motion blurs more easily.\\\\\\\\n· You can only pick lower values: there is no frame interpolation, so anything above the source is pointless.\\\\\\\\n· Trade-off: 30 is fine for social posts; 60 matters for sports, games and slow motion.",
    "一键人脸打码": "Blur Faces",
    "一键分割视频": "Split Video",
    "一键提取人脸": "Extract Faces",
    "一键提取文字": "Extract Text",
    "一键提取视频里的文字": "Extract text from a video",
    "一键视频增强": "Enhance video",
    "上一个": "Previous",
    "下一个": "Next",
    "两个都勾就一次处理完，全程在本机，原视频不动": "Check both to do it in one pass — all on device, original untouched.",
    "两种来源可以只取一种，也可以都要": "Pick either source, or both",
    "亮度": "Brightness",
    "人脸打码中 {1}%": "Blurring faces {1}%",
    "人脸提取-{1}": "Faces-{1}",
    "人脸提取中 {1}%": "Extracting faces {1}%",
    "仅删除文件夹（视频留在未分类）": "Delete folder only (videos go to Uncategorized)",
    "从本地导入": "Import from Mac",
    "从相册中选片": "Pick from Photos",
    "从相册导入": "Import from Photos",
    "从相册添加视频到当前文件夹": "Add a video from Photos to this folder",
    "从相册选片": "Pick from Photos",
    "从视频库选片": "Pick from library",
    "会记住上次的选择": "Your last choice is remembered",
    "会连同视频库里的文件、缩略图和草稿一起删掉，相册里的原片不受影响。": "Removes the file in your library, its thumbnail and draft. The original in Photos is untouched.",
    "会连同项目里导入的素材文件、缩略图和整条时间轴现场一起删掉。": "This also deletes the project's imported media, thumbnails and full timeline state.",
    "例如：旅行、娃、工作": "e.g. Travel, Kids, Work",
    "例如：旅行片段": "e.g. Trip clips",
    "例如：第一天、花絮": "e.g. Day one, Behind the scenes",
    "侧脸、被手挡住的脸、画面里很小的路人脸可能抓不到。视频里出现的人越多、换人越频繁，提取出来的张数越多，最多保留 80 张；同一张脸只留质量最好的一帧。原视频不会被修改。": "Profile views, faces behind hands and tiny background faces may be missed. More people and more switching means more stills — up to 80, one best frame per face. The original is never modified.",
    "侧脸、被手挡住的脸、画面里很小的路人脸可能抓不到。视频里出现的人越多、换人越频繁，提取出来的张数越多，最多保留 80 张；同一张脸只留质量最好的一帧。原视频不会被修改。提取完可以导出到一个文件夹里。": "Profile faces, faces covered by hands and tiny background faces may be missed. More people and more cuts mean more images — up to 80 are kept, one best frame per face. The original video is never modified, and results can be exported to a folder.",
    "保存": "Save",
    "保存中…": "Saving…",
    "保存到相册": "Save to Photos",
    "保存失败：{1}": "Save failed: {1}",
    "保存导出视频": "Save exported video",
    "倒退 10 秒": "Back 10s",
    "停止分割": "Stop",
    "停止分割？": "Stop splitting?",
    "停止增强": "Stop enhancing",
    "停止增强？": "Stop enhancing?",
    "停止打码": "Stop",
    "停止打码？": "Stop blurring?",
    "停止提取": "Stop",
    "停止提取？": "Stop extracting?",
    "先从相册选一个视频剪一次，它就会出现在这里。": "Pick a video from Photos and edit it once — it will show up here.",
    "先在 List 页导入视频，再回来剪辑。": "Import a video in Library first, then come back to edit.",
    "先选一个视频，这里会列出切完的每一段。": "Pick a video first — the finished parts will be listed here.",
    "全程在本机处理，原视频不动，也不会上传": "Everything runs on this Mac; the original stays untouched and is never uploaded.",
    "全部视频": "All videos",
    "共 {1} 张": "{1} images",
    "共 {1} 条": "{1} lines",
    "共 {1} 条 · 画面 {2} / 语音 {3}": "{1} lines · screen {2} / speech {3}",
    "共 {1} 段": "{1} parts",
    "共 {1} 段，预计 {2}": "{1} parts, about {2}",
    "关于": "About",
    "联系作者": "Contact the author",
    "发邮件": "Send email",
    "关闭": "Close",
    "再打一次": "Blur again",
    "再提一次": "Extract again",
    "写入器长时间不接受数据": "The writer stopped accepting data",
    "写入未完成": "Write didn't finish",
    "写出视频失败：{1}": "Writing the video failed: {1}",
    "准备中…": "Preparing…",
    "几秒": "seconds",
    "分割": "Split",
    "分割失败": "Split failed",
    "分割失败：{1}": "Split failed: {1}",
    "分割完成": "Split finished",
    "分割完成 · {1} 段": "Split complete · {1} parts",
    "分割结果": "Split result",
    "分成 {1} 段？": "Split into {1} parts?",
    "分成几份": "How many parts",
    "分成几段": "Parts",
    "分段预览": "Part preview",
    "分辨率": "Resolution",
    "分辨率：{1}，帧率：{2}，码率：{3}，格式：{4}": "Resolution: {1} · Frame rate: {2} · Bitrate: {3} · Format: {4}",
    "切割按关键帧对齐，个别位置会差一两帧（0.1 秒以内）；每段都会保留原片的画面和声音。切完的文件要「存入视频库」或「导出到文件夹」才会留下来。": "Cuts land on keyframes, so a few spots may be off by a frame or two (under 0.1 s). Every part keeps the original picture and audio. Parts stay only if you save them to the Video Library or export to a folder.",
    "切换宫格 / 列表": "Grid / list view",
    "列表播放": "List playback",
    "创建": "Create",
    "删除": "Delete",
    "删除 {1}": "Delete {1}",
    "删除…": "Delete…",
    "删除「{1}」？": "Delete “{1}”?",
    "删除文件夹": "Delete folder",
    "删除文件夹「{1}」": "Delete folder “{1}”",
    "删除文件夹「{1}」？": "Delete folder \\\"{1}\\\"?",
    "删除文件夹和其中的视频": "Delete folder and its videos",
    "删除文件夹和里面的视频": "Delete folder and its videos",
    "删除视频": "Delete video",
    "删除视频？": "Delete video?",
    "删除选中的素材（也可以按 Delete 键）": "Delete selected media (or press Delete)",
    "前进 10 秒": "Forward 10s",
    "剪辑": "Edit",
    "剪辑台": "Editor",
    "功能选择": "Sections",
    "动画": "Animation",
    "半径同样跟脸宽走，观感更像新闻里的处理方式。": "The radius also scales with face width — closer to how news broadcasts handle it.",
    "单击播放": "Click to play",
    "单击播放，右键更多操作": "Click to play · right-click for more",
    "单击看大图": "Click to enlarge",
    "单曲停止": "Stop after one",
    "单曲循环": "Loop one",
    "占用空间": "Space used",
    "压掉空调声、风声这类底噪，滤掉低频轰鸣，顺手压一下混响尾巴，最后把整段音量拉到同一水平。": "Kills steady hiss like AC or wind, rolls off low rumble, tames reverb tails, then levels the whole clip.",
    "原始（{1}×{2}）": "Original ({1}×{2})",
    "原样切割：不重新编码，画质和清晰度不变": "Straight cut: no re-encode, identical quality",
    "原片 {1}": "Source {1}",
    "原片不会被修改；分割产物只在关闭页面时自动删除": "The original is untouched; split files are deleted when you leave this page.",
    "原视频不会被改动，分段先落在临时目录。": "The original stays untouched; parts land in a temporary folder first.",
    "去评分": "Rate now",
    "双击打开文件夹": "Double-click to open folder",
    "取帧间隔": "Frame interval",
    "取消": "Cancel",
    "取消分割": "Cancel split",
    "取消最前": "Unpin",
    "变速": "Speed",
    "变速 · 当前段": "Speed · this clip",
    "另存为…": "Save as…",
    "只做识别，不会改动原视频，也不会上传": "Recognition only. The original is untouched and nothing is uploaded.",
    "只做识别，不改动原视频，也不会上传": "Recognition only — the original isn't modified or uploaded",
    "只删文件夹，视频移到根目录": "Delete the folder only; videos move to the root",
    "只取画面文字": "On-screen text only",
    "只清理缩略图，不会删除任何视频。": "Only thumbnails are cleared — your videos stay untouched.",
    "只认画面里看得见的字，视频自带的独立字幕轨道读不到；音乐、多人抢话、方言会降低声音转写的准确度，结果建议再核对一遍。声音转写要重新导出音轨，长片会等得久一些。": "Only visible on-screen text is read; separate subtitle tracks can't be reached. Music, overlapping speakers and dialects reduce speech accuracy, so check the results. Speech needs the audio track re-exported, which takes longer on long videos.",
    "只读取，不改动原视频": "Read-only; the original is untouched",
    "只转写声音": "Speech only",
    "可以两个都勾，也可以只做其中一个；会记住上次的选择": "Check both, or just one — your last choice is remembered.",
    "可以只取其中一种，也可以两种一起要": "Take one, or both.",
    "名称": "Name",
    "向右旋转": "Rotate right",
    "向右裁剪": "Crop right",
    "向左旋转": "Rotate left",
    "向左裁剪": "Crop left",
    "四种任选一种，会记住上次的选择": "Pick one of four; your choice is remembered.",
    "四种遮挡方式，块大小和模糊半径都跟着脸宽走": "Four styles; block size and blur radius both scale with face width",
    "回到 List 页，点右上角「相册」图标导入第一个视频，或从文件导入。": "Go to Library and tap the photo icon in the top right to import your first video, or import from Files.",
    "回到开头": "Go to start",
    "在当前文件夹下新建一个子文件夹": "Create a subfolder inside the current folder",
    "在当前文件夹新建子文件夹": "New subfolder in this folder",
    "在最前": "Pin to front",
    "在视频库根目录新建文件夹": "New folder at library root",
    "在访达中显示": "Show in Finder",
    "块大小跟着脸宽走（约脸宽 1/12），大脸不会糊成一片，小脸也不会等于没打。": "Block size scales with face width (about 1/12 of it): big faces don't turn to mush, and small faces still get blurred.",
    "垂直翻转": "Flip vertical",
    "增强失败": "Enhancement failed",
    "增强完成": "Enhancement complete",
    "增强方式": "Enhancement",
    "增强要重新编码整段视频，画质会有轻微损失，声音也会重新压一遍。降噪对持续底噪（空调、风声）效果明显，对别人说话的人声回叠不太行得通；重度混响、极低码率的老素材，提升有限。": "Enhancing re-encodes the whole clip, so expect a slight quality cost and a re-compressed audio track. Denoise helps steady hiss (AC, wind) but struggles with overlapping voices; heavily reverberant or very low-bitrate old footage gains little.",
    "声音和画面可以分开增强，也可以一起做": "Audio and video can be enhanced separately or together.",
    "声音按 30 秒切片转写，分出句子并带上时间码": "Audio is transcribed in 30-second slices, split into sentences with timecodes",
    "声音转写要用系统语音识别，第一次会弹权限请求。": "Speech transcription uses the system recognizer; macOS asks for permission the first time.",
    "声音转文字": "Speech to text",
    "处理声音失败：{1}": "Audio processing failed: {1}",
    "复制全部文字": "Copy all text",
    "复制文件夹路径": "Copy folder path",
    "复制这一条": "Copy this line",
    "好": "OK",
    "字幕": "Captions",
    "存储": "Storage",
    "存入视频库": "Save to Video Library",
    "完成": "Done",
    "密码（至少 6 位）": "Password (6+ characters)",
    "导入一条本地视频": "Import a local video",
    "导入失败：{1}": "Import failed: {1}",
    "导入的视频可再移动进文件夹": "Imported videos can be moved into folders later",
    "导入视频": "Import video",
    "导入视频…": "Import video…",
    "导出": "Export",
    "导出 txt…": "Export txt…",
    "导出与播放": "Export & playback",
    "导出中…": "Exporting…",
    "导出到文件夹…": "Export to folder…",
    "导出到这里": "Export here",
    "导出剪辑结果": "Export edit",
    "导出失败": "Export failed",
    "导出失败，请稍后再试": "Export failed, please try again later",
    "导出完成": "Export finished",
    "导出打码视频": "Export blurred video",
    "导出文字": "Export text",
    "导出没有完成": "Export didn't finish",
    "导出清晰度": "Export quality",
    "导出的视频无法正常读取，请重试": "The exported video can't be read — please try again.",
    "导出的视频没有声音轨道，请重试": "The exported video has no audio track — please try again.",
    "导出至": "Export to",
    "封装失败": "Muxing failed",
    "封装容器，决定哪些平台和软件认它": "Container format — decides which platforms and apps accept it",
    "封装容器，画面编码都是 H.264，两者画质与体积基本一致，差别在\\\\\\\\\\\\\\\"外壳\\\\\\\\\\\\\\\"。\\\\\\\\n· MP4：通用性最好，微信、抖音、B 站、网页、Windows 播放器都直接认。\\\\\\\\n· MOV：苹果生态顺手，Final Cut / QuickTime 更友好，但部分平台或网页不认。\\\\\\\\n· 需要上传或发给别人，选 MP4；只在 Mac 上留着继续剪，MOV 更顺。": "Container format: both use H.264, so picture quality and file size are nearly identical — only the \\\\\\\\\\\\\\\"wrapper\\\\\\\\\\\\\\\" differs.\\\\\\\\n· MP4: the widest compatibility — WeChat, Douyin, Bilibili, web pages and Windows players all open it.\\\\\\\\n· MOV: native to Apple, friendlier for Final Cut / QuickTime, but some platforms and web pages reject it.\\\\\\\\n· Uploading or sharing? Pick MP4. Keeping it on the Mac for more editing? MOV is smoother.",
    "已保存": "Saved",
    "已保存 {1} 张到相册": "Saved {1} images to Photos",
    "已保存到 图片/LeoCool/{1}": "Saved to Photos/LeoCool/{1}",
    "已保存到相册": "Saved to Photos",
    "已创建文件夹「{1}」": "Created folder “{1}”",
    "已删除文件夹「{1}」及其中的视频": "Deleted folder “{1}” and its videos",
    "已删除文件夹「{1}」，视频已移到根目录": "Deleted folder “{1}”; its videos moved to the root",
    "已删除文件夹及其视频": "Folder and its videos deleted",
    "已取消": "Canceled",
    "已取消分割": "Split cancelled",
    "已复制 {1} 条文字": "Copied {1} lines",
    "已复制这一条": "Line copied",
    "已存入视频库": "Added to Video Library",
    "已存入视频库 {1} 段": "Added {1} parts to Video Library",
    "已导入「{1}」": "Imported “{1}”",
    "已导入视频库": "Imported to library",
    "已导出": "Exported",
    "已导出 {1} 个文件": "Exported {1} files",
    "已导出 {1} 张到 {2}": "Exported {1} images to {2}",
    "已导出 {1} 张到「{2}」": "Exported {1} images to “{2}”",
    "已导出到 {1}": "Exported to {1}",
    "已添加 1 个视频，拖到时间轴即可": "1 video added — drag it to the timeline",
    "已添加到「{1}」": "Added to \\\"{1}\\\"",
    "已移动": "Moved",
    "已移动到{1}": "Moved to {1}",
    "已移动文件夹「{1}」": "Moved folder “{1}”",
    "已经切好的片段会一并丢掉，原视频不受影响。": "Finished parts are discarded too; the original is unaffected.",
    "已经扫过的部分会丢弃，原视频不受影响。": "Scan progress is discarded; the original is unaffected.",
    "已经识别出来的文字会一并丢弃，视频本身不受影响。": "Recognized text is discarded; the video itself is unaffected.",
    "已重命名": "Renamed",
    "已重命名文件夹": "Folder renamed",
    "已锁定，点击锁图标解锁": "Locked — tap the lock to unlock",
    "布局": "Layout",
    "帧率": "Frame rate",
    "帧率（fps）": "Frame rate (fps)",
    "开始分割": "Start splitting",
    "开始增强": "Start enhancing",
    "开始增强？": "Start enhancing?",
    "开始打码": "Start blurring",
    "开始打码？": "Start blurring?",
    "开始提取": "Start extracting",
    "开始提取人脸？": "Start extracting faces?",
    "开始提取？": "Start extracting?",
    "开始编辑": "Start editing",
    "当前为本地账号实现（密码加盐哈希 + Keychain 保存登录态），接入后端只需替换 AuthServicing 实现。": "Accounts are local-only for now (salted password hash + Keychain session). Connect a backend by swapping the AuthServicing implementation.",
    "当前已是最新版本 {1}": "You're on the latest version {1}",
    "当前机器没有可用的语音识别语种": "No speech recognition language is available on this Mac",
    "当前没有可导出的内容": "Nothing to export right now",
    "当前版本 {1} 已是最新": "You're on the latest version ({1})",
    "当前设备没有可用的语音识别语种": "No speech recognition language available on this device",
    "循环播放": "Loop playback",
    "循环模式：{1}": "Loop mode: {1}",
    "总时长": "Total duration",
    "恢复原速": "Reset speed",
    "成片太短，至少需要 0.1 秒": "The result is too short — at least 0.1s",
    "成片时长 {1}": "Result length {1}",
    "截取当前帧": "Capture current frame",
    "截图-{1}.png": "Screenshot-{1}.png",
    "截帧失败：{1}": "Frame capture failed: {1}",
    "手动份数": "Custom parts",
    "打开": "Open",
    "打码失败": "Blur failed",
    "打码完成": "Blur finished",
    "打码方式": "Blur style",
    "打码要重新编码整段视频，画质会有轻微损失。侧脸、被手挡住的脸、画面里很小的人脸可能漏检，重要素材建议先看一遍结果。": "Blurring re-encodes the whole clip with a slight quality cost. Profile views, faces behind hands and tiny faces may be missed — check the result before using it.",
    "打码要重新编码整段视频，画质会有轻微损失。侧脸、被手挡住的脸、画面里很小的人脸可能漏检，重要素材建议先看一遍结果。处理期间窗口不要关，关了会中断。": "Blurring re-encodes the whole video, so quality drops slightly. Profile faces, covered faces and very small faces may be missed — review the result for important footage. Keep this window open while it runs; closing interrupts it.",
    "扫出视频里出现过的每一张脸，裁成图片": "Find every face in the video and save each as an image",
    "扫完一段视频，按人分好，裁成可以直接用的图片": "Scans a video, groups faces by person and crops images ready to use",
    "把一条长视频切成几段": "Cut one long video into several parts",
    "把一段视频按时间均分成 N 段，先走无损透传，失败再退回重编码。": "Splits one video into N equal parts by time — passthrough first, re-encode only if needed.",
    "把左侧素材拖到这条时间轴上，开始你的大作吧～": "Drag media from the left onto this timeline and start creating.",
    "把画面里出现的字幕、贴片文字逐帧识别出来": "Read on-screen captions and overlay text frame by frame",
    "把视频里的文字全拿出来": "Pull all the text out of a video",
    "把视频里的每张脸单独挑出来": "Pick out every face in the video",
    "把视频里的说话内容转成文字，带时间码": "Turn speech into text with timecodes",
    "把说话内容转写出来，带时间码": "Transcribe speech with timecodes",
    "投屏": "AirPlay",
    "拖到时间轴添加；选中后按 Delete 键删除": "Drag to the timeline to add; select and press Delete to remove",
    "拖动可调整这段在时间轴上的顺序": "Drag to reorder this clip on the timeline",
    "按 3:4 竖图裁切，自带一点额头和头发，可以直接当头像用": "Cropped as a 3:4 portrait with a bit of forehead and hair — ready to use as an avatar",
    "按体积": "By size",
    "按名称": "By name",
    "按时长均分，每段都是能单独播放的文件": "Split evenly by duration; each part plays on its own",
    "按本机速度预计需要": "Estimated on this Mac",
    "按设定的取帧间隔扫完整段视频，同一张脸只留最清楚的一张": "Scans the whole video at the chosen interval, keeping one sharp frame per face",
    "换个关键词试试，或者清空搜索条件。": "Try another keyword, or clear the search.",
    "推荐": "Recommended",
    "推荐（{1}）": "Recommended ({1})",
    "提亮、去灰、锐化": "Lift shadows, cut the haze, sharpen",
    "提取内容": "Extract from",
    "提取失败": "Extraction failed",
    "提取完成": "Extraction finished",
    "提取结果": "Extraction result",
    "提示": "Note",
    "搜索": "Search",
    "搜索结果": "Search results",
    "搜索视频名称": "Search videos",
    "搜索视频库视频": "Search video library",
    "搜索视频库里的视频": "Search videos in the library",
    "搜索视频标题": "Search video titles",
    "撤销": "Undo",
    "播放": "Play",
    "播放 / 暂停（空格键）": "Play / pause (Space)",
    "播放列表": "Playlist",
    "播放设置": "Playback settings",
    "播放速度": "Playback speed",
    "播放速度 {1}": "Playback speed {1}",
    "支持从本地文件、系统相册导入；导入后即可播放、剪辑、分文件夹管理。": "Import from local files or Photos; then play, edit and organize into folders.",
    "改完倍速，时间轴按新的时长重排": "Changing speed re-lays the timeline to the new length",
    "整段视频没有检测到人脸": "No faces detected in the whole video",
    "整段视频没有检测到清晰的人脸": "No clear faces detected in the whole video",
    "文件位置：{1}": "File location: {1}",
    "文件夹": "Folders",
    "文件夹内的视频会回到「未分类」，视频文件不会被删除。": "Videos in this folder return to Uncategorized; no files are deleted.",
    "文件夹删掉，{1} 个视频保留在未分类里": "Folder removed; {1} videos stay in Unsorted",
    "文件夹已删除，视频已归入未分类": "Folder deleted, videos moved to Uncategorized",
    "文件夹循环": "Loop folder",
    "文件夹本身删除，不可恢复": "The folder itself is deleted and can't be recovered",
    "文字提取.txt": "Text extract.txt",
    "文字提取中 {1}%": "Extracting text {1}%",
    "新建": "New",
    "新建子文件夹": "New subfolder",
    "新建文件夹": "New folder",
    "新建第一个文件夹，把视频分类管理": "Create your first folder to organize videos",
    "旋转": "Rotate",
    "无法写入视频轨道": "Can't write the video track",
    "无法写入音轨": "Can't write the audio track",
    "无法创建导出会话": "Can't create the export session",
    "无法创建封装会话": "Can't create a muxing session",
    "无法封装视频轨": "Can't mux the video track",
    "无法开始": "Can't start",
    "无法开始写音轨": "Can't start writing the audio track",
    "无法开始读取": "Can't start reading",
    "无法组装画面轨道": "Can't build the video track",
    "无法读取声音": "Can't read audio",
    "无法读取声音轨道": "Can't read the audio track",
    "无法读取视频轨道": "Can't read the video track",
    "时长": "Duration",
    "时长 {1}": "Duration {1}",
    "时长 {1} · {2}": "Duration {1} · {2}",
    "时长 {1} · 每段约 {2}": "Duration {1} · about {2} per part",
    "时长 {1} · 点一下换别的视频": "Duration {1} · click to pick another video",
    "时长：{1} ｜ 大小：{2}（估计）": "Duration: {1}  |  Size: {2} (estimated)",
    "时间轴上还没有视频": "No clips on the timeline yet",
    "时间轴放大": "Zoom timeline in",
    "时间轴缩小": "Zoom timeline out",
    "时间轴里没有可导出的片段": "No clips on the timeline to export",
    "昵称（可留空）": "Nickname (optional)",
    "暂停": "Pause",
    "更低": "Lower",
    "更多": "More",
    "更高": "Higher",
    "最保险，但不好看，适合正式场合。": "Safest but least pretty — good for formal material.",
    "最多 {1} 份": "Up to {1} parts",
    "最新导入": "Newest import",
    "最早上传": "Oldest upload",
    "最近编辑": "Recent",
    "未分类": "Unsorted",
    "未命名项目": "Untitled project",
    "本地缓存": "Local cache",
    "本地视频管理与剪辑 · iPhone / iPad": "Local video library & cutter · iPhone / iPad",
    "本地视频管理与剪辑 · macOS": "Local video library & cutter · macOS",
    "查看": "View",
    "查看全部视频": "View all videos",
    "标题": "Title",
    "根目录": "Root",
    "根目录还没有视频": "No videos at the root yet",
    "格式": "Format",
    "检查更新": "Check for updates",
    "检测到 {1} 个人": "{1} people detected",
    "模糊 + 轻噪点": "Blur + light grain",
    "模糊再叠一层轻噪点，抗「人脸还原」工具的效果稍好一点。": "Blur plus a light grain layer resists face-restoration tools a bit better.",
    "横屏播放": "Landscape playback",
    "正在分割，请不要锁屏或切换 App": "Splitting — don't lock the screen or switch apps.",
    "正在切第 {1} / {2} 段": "Splitting part {1} of {2}",
    "正在处理声音": "Processing audio",
    "正在处理画面": "Processing video",
    "正在存入视频库 {1} / {2}": "Saving part {1} of {2} to the library",
    "正在定位人脸": "Locating faces",
    "正在定位并遮挡人脸": "Locating and covering faces",
    "正在导入…": "Importing…",
    "正在导出": "Exporting",
    "正在导出 {1}%": "Exporting {1}%",
    "正在渲染时间轴…": "Rendering timeline…",
    "正在评估耗时…": "Estimating time…",
    "正在识别画面文字": "Reading on-screen text",
    "正在读取…": "Reading…",
    "正在转写声音": "Transcribing audio",
    "正在逐帧扫描人脸": "Scanning faces frame by frame",
    "正在逐帧扫描人脸，请不要锁屏或切换程序": "Scanning faces frame by frame — keep the screen on and stay in the app.",
    "正在重新编码画面": "Re-encoding video",
    "段 {1}/{2} · {3}": "Part {1}/{2} · {3}",
    "每 {1} 秒 1 帧": "1 frame every {1}s",
    "每段不到 1 秒时会拦住，建议去剪辑页面手动改": "Parts under 1 s are blocked; fine-tune them manually in the Editor",
    "每段约 {1}": "About {1} per part",
    "每秒画多少张，影响动作流畅度": "Frames per second; affects motion smoothness",
    "每秒给多少数据，影响清晰度和文件大小": "Data per second; affects sharpness and file size",
    "水平翻转": "Flip horizontal",
    "没提取到文字": "No text found",
    "没有可保存的图片": "No images to save",
    "没有可用的邮件客户端，请直接发到 {1}": "No mail app available — please email {1} directly",
    "没有找到匹配的视频": "No matching videos",
    "没有标题包含「{1}」的视频，换个关键词或检查拼写。": "No video title contains “{1}”. Try another keyword or check the spelling.",
    "没有相册写入权限，请到系统设置里允许后再试": "No permission to save to Photos — allow it in Settings and try again.",
    "没有语音识别权限": "No speech recognition permission",
    "注册": "Sign up",
    "注册并登录": "Sign up & sign in",
    "添加视频": "Add video",
    "清晰度越高文件越大；循环播放只影响播放器。": "Higher quality means larger files; loop only affects playback.",
    "清理缓存": "Clear cache",
    "清空": "Clear",
    "滤镜": "Filters",
    "点上面的 AirPlay 按钮，选择电视或音箱；选中后播放会转到大屏，手机上的进度条依旧可以控制。": "Tap the AirPlay button above and pick a TV or speaker. Playback moves to the big screen and the phone still controls it.",
    "点上面的「开始编辑」，把素材拖进时间轴，剪完就会留在这里。": "Click “Start editing” above and drag media to the timeline — finished edits show up here.",
    "点击右上角，新建文件夹就会出现在这里。": "Tap the top right corner and a new folder will appear here.",
    "点右上角「+」建子文件夹，点右侧相册图标可直接把视频添加到当前文件夹。": "Tap \\\"+\\\" in the top right to add a subfolder, or the photo icon to add a video straight into this folder.",
    "点右上角相册图标导入，视频就会出现在这里。": "Tap the photo icon in the top right to import — videos will show up here.",
    "热门工具": "Popular tools",
    "片段 {1} · {2}": "Clip {1} · {2}",
    "版本": "Version",
    "版本号": "Version",
    "用户协议": "Terms of Use",
    "画面 + 声音": "Picture & sound",
    "画面 {1}": "Video {1}",
    "画面优化": "Video enhance",
    "画面优化：提亮暗部、拉回对比、轻微锐化，发灰发闷的素材变通透": "Video enhance: lift shadows, restore contrast and sharpen slightly — flat footage looks clearer.",
    "画面字幕 + 声音，一次全部转成文本": "On-screen text + speech, all turned into text in one pass",
    "画面字幕 + 说话内容，一次转成可以复制的文本": "On-screen text plus speech, turned into copyable text in one go",
    "画面字幕文字": "On-screen text",
    "画面尺寸，决定清晰度的上限和文件大小": "Output size — sets the sharpness ceiling and file size",
    "画面改为填充": "Fill the screen",
    "画面改为适应": "Fit the screen",
    "画面文字": "On-screen text",
    "界面语言": "Interface language",
    "登录": "Sign in",
    "登录后同步你的账号状态": "Sign in to sync your account state",
    "登录时间 {1}": "Signed in {1}",
    "相册视频": "Videos in Photos",
    "知道了": "Got it",
    "码率": "Bitrate",
    "码率值": "Bitrate value",
    "确定": "OK",
    "确认删除": "Delete",
    "移动": "Move",
    "移动 / 移出文件夹": "Move / Remove from folder",
    "移动到": "Move to",
    "移动到文件夹": "Move to folder",
    "移动文件夹": "Move folder",
    "空白项目": "Blank project",
    "第 {1} 段": "Part {1}",
    "第 {1} 段存入失败：{2}": "Part {1} failed to save: {2}",
    "第 {1} 段导出失败：{2}": "Part {1} failed to export: {2}",
    "第 {1} 段预览": "Part {1} preview",
    "系统里没有允许语音识别（可在 系统设置 › 隐私与安全性 › 语音识别 里打开）": "Speech recognition isn't allowed (enable it in System Settings › Privacy & Security › Speech Recognition)",
    "素材": "Media",
    "约 {1} 分 {2} 秒": "About {1}m {2}s",
    "约 {1} 分钟": "About {1} min",
    "约 {1} 秒": "About {1}s",
    "纯色 / 黑块": "Solid / black block",
    "组装视频轨失败：{1}": "Building the video track failed: {1}",
    "给 App 评分": "Rate this app",
    "继续": "Continue",
    "继续上次的时间轴现场": "Resume last timeline",
    "编辑": "Edit",
    "缩略图缓存已清理": "Thumbnail cache cleared",
    "联系我们": "Contact us",
    "自动找到画面里的人脸，按你选的方式遮住": "Finds faces automatically and covers them the way you choose",
    "自动把画面里的人脸遮住": "Blur every face on screen automatically",
    "自定义": "Custom",
    "自定义…": "Custom…",
    "自定义（{1}）": "Custom ({1})",
    "至少保留一个功能；关掉的那个不会出现在左侧栏。": "Keep at least one section; the one you turn off disappears from the sidebar.",
    "至少保留一个：关掉的那个不会出现在底部标签栏。": "Keep at least one — anything you turn off disappears from the tab bar.",
    "至少保留一项": "Keep at least one",
    "至少要保留一个入口": "Keep at least one section",
    "至少要勾一个，才能开始增强": "Check at least one option first",
    "草稿": "Draft",
    "要重新编码整段视频，越长的片子越久。": "The whole video is re-encoded; longer videos take longer.",
    "视频": "Videos",
    "视频 {1} · {2} · {3} 帧": "Video {1} · {2} · {3} frames",
    "视频分割中 {1}%": "Splitting video {1}%",
    "视频原始参数：": "Source video specs:",
    "视频增强中 {1}%": "Enhancing {1}%",
    "视频太短，不能这么分": "The video is too short to split this way",
    "视频太短，分出来每段不到 1 秒了": "The video is too short — parts would be under 1 s",
    "视频已删除": "Video deleted",
    "视频库": "Video Library",
    "视频库是空的": "Your library is empty",
    "视频库还是空的": "Your library is still empty",
    "视频文件会从 App 视频库中移除，操作不可撤销。": "The file will be removed from the app library. This can't be undone.",
    "视频文件会从视频库中移除，且不可恢复。": "The video file is removed from the library and can't be recovered.",
    "视频格式": "Video format",
    "视频码率": "Video bitrate",
    "视频长度太短：{1} 分成 {2} 份，每段不到 1 秒。建议去剪辑页面手动编辑。": "Video too short: {1} split into {2} parts would be under 1 s each. Fine-tune it manually in the Editor.",
    "解锁": "Unlock",
    "设置": "Settings",
    "评分窗口稍后可用": "Review prompt will be available shortly",
    "识别只认画面里看得见的字，视频里自带的独立字幕轨道读不到；音乐、多人抢话、方言会降低声音转写的准确度，结果建议再核对一遍。": "Recognition only reads text visible on screen — separate subtitle tracks can't be read. Music, crosstalk and dialects lower transcription accuracy, so double-check the result.",
    "识别画面里出现的字幕与贴片文字": "Read subtitles and burned-in text on screen",
    "该视频没有可用的视频轨道": "This video has no usable video track",
    "语言": "Language",
    "语音 {1}": "Speech {1}",
    "语音识别不可用：{1}": "Speech recognition unavailable: {1}",
    "语音转写": "Speech transcription",
    "说明": "About",
    "读取中…": "Loading…",
    "读取中断": "Reading interrupted",
    "读取视频中…": "Reading video…",
    "读取视频失败：{1}": "Failed to read the video: {1}",
    "谢谢支持！如果没弹出评分框，说明当前是开发版，上架 App Store 后才会出现。": "Thanks for the support! If no rating prompt appeared, this is a development build — it shows up once the app is on the App Store.",
    "贴纸": "Stickers",
    "跟随源（{1}）": "Match source ({1})",
    "路径已复制": "Path copied",
    "转场": "Transitions",
    "输入名称": "Enter a name",
    "输入片名关键词即可，文件夹里的视频也能搜到。": "Type a title keyword — videos inside folders are searched too.",
    "输出画面的像素尺寸（宽×高），是清晰度的天花板。\\\\\\\\n· 只能缩不能提：放大会靠插值补像素，画面只会更软，不会更清晰；选比源大的档位没有意义。\\\\\\\\n· 体积大致随像素数线性涨：1080p 的面积是 720p 的 2.25 倍。\\\\\\\\n· 取舍：要存档或留剪辑余量选「原始」或 1080p；只发社交平台，720p 也够。": "Pixel dimensions of the output (width×height) — the ceiling on sharpness.\\\\\\\\n· Down only: upscaling interpolates pixels, so the picture gets softer, never sharper; picking anything above the source is pointless.\\\\\\\\n· Size scales roughly with pixel count: 1080p covers 2.25× the area of 720p.\\\\\\\\n· Trade-off: choose Original or 1080p for archiving and more editing; 720p is enough for social platforms.",
    "返回视频库": "Back to library",
    "还没有文件夹": "No folders yet",
    "还没有编辑过的项目": "No edited projects yet",
    "还没有视频": "No videos yet",
    "还没有载入视频": "No video loaded yet",
    "这一段处理进度会丢弃，原视频不受影响。": "Progress for this part is discarded; the original is unaffected.",
    "这一段太短，没法再分割": "This clip is too short to split again",
    "这个文件夹还是空的": "This folder is still empty",
    "这个文件夹里有 {1} 个视频，选择怎么处理：": "This folder holds {1} videos. Choose what to do:",
    "这个文件夹里没有视频，删除后不可恢复。": "No videos in this folder; deleting can't be undone.",
    "这个文件里没有视频画面": "This file has no video track",
    "这个视频没有可分割的画面轨道": "This video has no splittable video track",
    "这个视频没有可识别的画面轨道": "This video has no readable video track",
    "这个视频没有音轨，无法做声音转文字": "This video has no audio track, so speech can't be transcribed",
    "这个视频里没有识别到可见的字幕，声音也没转出内容。": "No visible subtitles were found, and speech produced nothing either.",
    "这个设置会记在这台 Mac 上，下次进来还是这次的选择。": "This setting is stored on this Mac and remembered next time.",
    "这个设置会记在这台手机上，下次进来还是你的选择。": "This setting is saved on this device.",
    "这台机器不支持这种编码": "This Mac doesn't support that codec",
    "这台设备不支持这种编码": "This device doesn't support that codec",
    "这是个空文件夹": "This folder is empty",
    "追加声音失败": "Failed to append audio",
    "追加画面失败": "Failed to append video",
    "退出横屏": "Exit landscape",
    "退出登录": "Sign out",
    "选一个文件夹，人脸图会放进里面的子文件夹": "Pick a folder; face images go into a subfolder inside it",
    "选一段视频，处理好后把每张脸列出来": "Pick a video and list every face after processing",
    "选一段视频，处理好后生成一个打码新片": "Pick a video to produce a blurred copy",
    "选一段视频，按勾选的方式生成一个增强新片": "Pick a video to produce an enhanced copy",
    "选择": "Choose",
    "选择一个视频文件": "Choose a video file",
    "选择保存文件夹": "Choose a save folder",
    "选择导出目录": "Choose an export folder",
    "选择导出视频保存的位置": "Choose where to save the exported video",
    "选择素材": "Choose source",
    "选择要导入的视频": "Choose videos to import",
    "选本地视频，处理好后把每张脸列出来": "Pick a local video; every face is listed afterwards",
    "选本地视频，处理好后生成一个打了码的新片": "Pick a local video; a blurred copy is produced",
    "逐 0.5 秒抽帧，识别画面里出现的字幕与贴片文字": "Samples every 0.5 s to read subtitles and burned-in text",
    "逐帧微调亮度、对比度和饱和度，再叠一层轻锐化，暗部发灰、画面发闷的素材会通透一些。": "Fine-tune brightness, contrast and saturation with a light sharpen pass — murky, flat footage looks clearer.",
    "逐帧找人脸，整段重新编码，出一个打码新片": "Finds faces frame by frame, re-encodes the whole video and outputs a blurred copy",
    "逐帧检测人脸位置，整段视频里的人都会被遮住": "Detects face positions frame by frame; everyone in the video gets covered",
    "速度": "Speed",
    "邮件反馈": "Email feedback",
    "邮箱": "Email",
    "重命名": "Rename",
    "重命名 / 删除": "Rename / delete",
    "重命名文件夹": "Rename folder",
    "重命名视频": "Rename video",
    "重命名项目": "Rename project",
    "重新分割": "Split again",
    "重置": "Reset",
    "重选": "Change",
    "锁定": "Lock",
    "降噪 / 去混响": "Denoise / dereverb",
    "隐私政策": "Privacy Policy",
    "音质优化": "Audio enhance",
    "音质优化：降噪、去混响，压掉底噪和低频轰鸣，音量拉到同一水平": "Audio enhance: denoise, dereverb, roll off rumble and level the clip.",
    "音轨写入未完成": "Audio track write incomplete",
    "音轨写入长时间无响应": "Audio track write stalled",
    "音轨导出失败": "Audio track export failed",
    "音量": "Volume",
    "音量 · 当前段": "Volume · this clip",
    "音频封装失败": "Audio muxing failed",
    "项目名称": "Project name",
    "项目已删除": "Project deleted",
    "预览这一段": "Preview this part",
    "预计需要": "Estimated",
    "预计需要{1}。处理期间会保持屏幕常亮，请不要锁屏或切换 App。": "About {1}. The screen stays on — please don't lock it or switch apps.",
    "预计需要{1}。处理期间请不要锁屏或切换 App，否则会中断。": "About {1}. Please don't lock the screen or switch apps, or it will be interrupted.",
    "马赛克": "Mosaic",
    "高斯模糊": "Gaussian blur",
    "默认 English，切换后整个 App 立即生效。": "English by default. Switching applies instantly across the app.",
    "默认切 2–6 份，也可以手动分到 20 份": "Splits into 2–6 by default; you can go up to 20",
    "默认导出到「下载」文件夹：{1}": "Exports to the Downloads folder by default: {1}",
    "默认循环播放": "Loop by default",
    "2 段": "2 parts",
    "20 段": "20 parts",
    "「{1}」分 {2} 段，每段约 {3}": "“{1}” will be split into {2} parts, about {3} each",
    "先走无损透传（不重编码、画质体积不变），失败才退回高质量重编码": "Passthrough first (no re-encoding, same quality and size); falls back to high-quality re-encode only if needed",
    "已导出 {1} 段到相册": "Exported {1} parts to Photos",
    "已经切出的片段会丢弃，原视频不受影响。": "Parts already cut will be discarded. The original video is untouched.",
    "开始分割？": "Start splitting?",
    "总时长 {1}": "Total {1}",
    "按时间把一段视频均分成多段，方便逐段发": "Split one video into equal time segments, handy for posting piece by piece",
    "按累计边界均分，最后一段吃掉取整余量，首尾严丝合缝": "Even cuts by cumulative boundaries; the last part absorbs rounding so nothing is dropped",
    "正在切分视频，请不要锁屏或切换程序": "Cutting the video — please keep the screen on and stay in the app",
    "正在存入视频库…": "Saving to your library…",
    "每段至少 1 秒，时长不够时能分的段数会自动收窄。分段只在关闭本页时删除临时文件；点右上角导出会把每一段写进相册。": "Each part must be at least 1 second; if the video is short, the part count is lowered automatically. Temporary files are removed when you close this page — tap Export to write every part into Photos.",
    "这一段暂时无法打开": "This part can’t be opened right now",
    "选一段视频，按上面的段数切成新片段": "Pick one video and cut it into the number of parts above",
    "{1} / {2} 段": "{1} / {2} parts",
    "已导出 {1} 段到相册，其余失败：{2}": "Exported {1} parts to Photos; the rest failed: {2}",
    "已把 {1} 段视频写入相册": "Saved {1} parts to your Photos library",
    "正在把片段写入系统相册，请不要退出": "Writing the clips into Photos — please don’t quit",
    "切换后整个 App 立即生效，语言会记在本机。": "Applies to the whole app instantly; the choice is remembered on this device.",
    "我的": "Me",
    "订阅规则": "Subscription terms",
    "· {1}/年（按年付费一次，无月付打扰）": "· {1}/year — one payment a year, no monthly nagging",
    "· 订阅到期后自动续费，可随时在 App Store 账户设置中取消": "· Renews automatically; cancel anytime in your App Store account settings",
    "· 付款由 Apple 处理，开发者不接触你的支付信息": "· Payment is handled by Apple — the developer never sees your payment details",
    "你的订阅是它前行的动力。": "Your subscription keeps it moving.",
    "无广告 · 无追踪 · 无打扰 · 极简 · Mac & iOS": "No ads · No tracking · No interruptions · Minimal · Mac & iOS",
    "订阅": "Subscribe",
    "订阅 LeoCool Pro": "Subscribe to LeoCool Pro",
    "恢复购买": "Restore purchases",
    "条款": "Terms",
    "LeoCool 已激活": "LeoCool is active",
    "年订阅 · 下次续费 {1}": "Yearly · renews {1}",
    "管理订阅": "Manage subscription",
    "正在处理…": "Working…",
    "订阅已开启，感谢支持！": "Subscription active — thank you!",
    "暂时无法连接 App Store，请稍后再试。": "Can’t reach the App Store right now. Please try again later.",
    "购买待处理，完成后会自动激活。": "Your purchase is pending and will activate automatically.",
    "已恢复购买": "Purchases restored",
    "没有找到可恢复的订阅": "No subscription to restore",
]

let iosStringsDE: [String: String] = [
    "语言": "Sprache",
    "界面语言": "Oberflächensprache",
    "订阅规则": "Abo-Bedingungen",
    "恢复购买": "Käufe wiederherstellen",
    "隐私政策": "Datenschutz",
    "关于": "Über",
    "清理": "Leeren",
    "正在处理…": "Wird verarbeitet…",
    "订阅": "Abonnieren",
    "管理订阅": "Abo verwalten",
    "你的订阅是它前行的动力。": "Dein Abo hält es am Laufen.",
    "无广告 · 无追踪 · 无打扰 · 极简 · Mac & iOS": "Keine Werbung · Kein Tracking · Keine Unterbrechungen · Minimal · Mac & iOS",
    "· {1}/年（按年付费一次，无月付打扰）": "· {1}/Jahr – einmal jährlich zahlen, keine monatlichen Störungen",
    "· 订阅到期后自动续费，可随时在 App Store 账户设置中取消": "· Verlängert sich automatisch; jederzeit in den App-Store-Kontoeinstellungen kündbar",
    "· 付款由 Apple 处理，开发者不接触你的支付信息": "· Zahlung über Apple – der Entwickler sieht deine Zahlungsdaten nie",
    "LeoCool 已激活": "LeoCool ist aktiv",
    "年订阅 · 下次续费 {1}": "Jahresabo · verlängert am {1}",
    "功能选择": "Funktionen",
    "本地缓存": "Lokaler Cache",
    "给 App 评分": "App bewerten",
    "版本号": "Version",
    "检查更新": "Nach Updates suchen",
    "切换后整个 App 立即生效，语言会记在本机。": "Gilt sofort für die ganze App; die Auswahl bleibt auf diesem Gerät gespeichert.",
    "至少要保留一个入口": "Mindestens einen Eintrag behalten",
    "缩略图缓存已清理": "Vorschaubilder-Cache geleert",
    "只清理缩略图，不会删除任何视频。": "Nur Vorschaubilder werden gelöscht – deine Videos bleiben.",
    "存储": "Speicher",
    "导出与播放": "Export & Wiedergabe",
    "导出清晰度": "Exportqualität",
    "默认循环播放": "Standardmäßig wiederholen",
    "订阅已开启，感谢支持！": "Abo aktiv – danke!",
    "暂时无法连接 App Store，请稍后再试。": "Der App Store ist gerade nicht erreichbar. Bitte später erneut versuchen.",
    "购买待处理，完成后会自动激活。": "Kauf wird bearbeitet und automatisch aktiviert.",
    "已恢复购买": "Käufe wiederhergestellt",
    "没有找到可恢复的订阅": "Kein Abo zum Wiederherstellen gefunden",
    "条款": "AGB",
    "查看": "Anzeigen",
    "完成": "Fertig",
    "去评分": "Jetzt bewerten",
    "发邮件": "E-Mail senden",
    "联系作者": "Autor kontaktieren",
    "默认 English，切换后整个 App 立即生效。": "Standardmäßig Englisch; die Änderung gilt sofort für die ganze App.",
    "至少保留一个：关掉的那个不会出现在底部标签栏。": "Mindestens einen behalten – was du abschaltest, verschwindet aus der Tab-Leiste.",
    "至少保留一个功能；关掉的那个不会出现在左侧栏。": "Mindestens eine Funktion behalten – was du abschaltest, verschwindet aus der Seitenleiste.",
    "设置": "Einstellungen",
    "用户协议": "Nutzungsbedingungen",
    "本地视频管理与剪辑 · macOS": "Videos verwalten & schneiden · macOS",
    "没有可用的邮件客户端，请直接发到 {1}": "Kein E-Mail-Client verfügbar – bitte direkt an {1} schreiben.",
    "谢谢支持！如果没弹出评分框，说明当前是开发版，上架 App Store 后才会出现。": "Danke! Ohne Bewertungsdialog: In der Entwicklungsversion erscheint er erst im App Store.",
    "当前已是最新版本 {1}": "Bereits aktuellste Version {1}",
]
let iosStringsFR: [String: String] = [
    "语言": "Langue",
    "界面语言": "Langue de l’interface",
    "订阅规则": "Conditions d’abonnement",
    "恢复购买": "Restaurer les achats",
    "隐私政策": "Confidentialité",
    "关于": "À propos",
    "清理": "Effacer",
    "正在处理…": "Traitement…",
    "订阅": "S’abonner",
    "管理订阅": "Gérer l’abonnement",
    "你的订阅是它前行的动力。": "Votre abonnement le fait avancer.",
    "无广告 · 无追踪 · 无打扰 · 极简 · Mac & iOS": "Pas de pub · Pas de suivi · Pas d’interruptions · Minimal · Mac & iOS",
    "· {1}/年（按年付费一次，无月付打扰）": "· {1}/an – un paiement par an, sans relance mensuelle",
    "· 订阅到期后自动续费，可随时在 App Store 账户设置中取消": "· Renouvellement automatique ; annulable à tout moment dans les réglages de votre compte App Store",
    "· 付款由 Apple 处理，开发者不接触你的支付信息": "· Paiement géré par Apple – le développeur ne voit jamais vos données de paiement",
    "LeoCool 已激活": "LeoCool est activé",
    "年订阅 · 下次续费 {1}": "Abonnement annuel · prochain renouvellement le {1}",
    "功能选择": "Fonctionnalités",
    "本地缓存": "Cache local",
    "给 App 评分": "Noter l’app",
    "版本号": "Version",
    "检查更新": "Rechercher des mises à jour",
    "切换后整个 App 立即生效，语言会记在本机。": "Appliqué immédiatement à toute l’app ; le choix est mémorisé sur cet appareil.",
    "至少要保留一个入口": "Conservez au moins une entrée",
    "缩略图缓存已清理": "Cache des vignettes effacé",
    "只清理缩略图，不会删除任何视频。": "Seules les vignettes sont effacées – vos vidéos restent intactes.",
    "存储": "Stockage",
    "导出与播放": "Export et lecture",
    "导出清晰度": "Qualité d’export",
    "默认循环播放": "Lecture en boucle par défaut",
    "订阅已开启，感谢支持！": "Abonnement activé, merci !",
    "暂时无法连接 App Store，请稍后再试。": "App Store est injoignable pour le moment. Réessayez plus tard.",
    "购买待处理，完成后会自动激活。": "Achat en attente, activation automatique dès validation.",
    "已恢复购买": "Achats restaurés",
    "没有找到可恢复的订阅": "Aucun abonnement à restaurer",
    "条款": "Conditions",
    "查看": "Afficher",
    "完成": "Terminé",
    "去评分": "Noter",
    "发邮件": "Envoyer un e-mail",
    "联系作者": "Contacter l’auteur",
    "默认 English，切换后整个 App 立即生效。": "Anglais par défaut ; le changement s’applique immédiatement à toute l’app.",
    "至少保留一个：关掉的那个不会出现在底部标签栏。": "Conservez au moins un onglet : celui que vous coupez disparaît de la barre.",
    "至少保留一个功能；关掉的那个不会出现在左侧栏。": "Conservez au moins une fonction : celle que vous coupez disparaît de la barre latérale.",
    "设置": "Réglages",
    "用户协议": "Conditions d’utilisation",
    "本地视频管理与剪辑 · macOS": "Gérer et monter des vidéos · macOS",
    "没有可用的邮件客户端，请直接发到 {1}": "Aucun client e-mail disponible – écrivez directement à {1}.",
    "谢谢支持！如果没弹出评分框，说明当前是开发版，上架 App Store 后才会出现。": "Merci ! Pas de fenêtre de notation : elle n’apparaît qu’après publication sur l’App Store.",
    "当前已是最新版本 {1}": "Déjà la dernière version {1}",
]
let iosStringsES: [String: String] = [
    "语言": "Idioma",
    "界面语言": "Idioma de la interfaz",
    "订阅规则": "Condiciones de suscripción",
    "恢复购买": "Restaurar compras",
    "隐私政策": "Privacidad",
    "关于": "Acerca de",
    "清理": "Borrar",
    "正在处理…": "Procesando…",
    "订阅": "Suscribirse",
    "管理订阅": "Gestionar suscripción",
    "你的订阅是它前行的动力。": "Tu suscripción lo mantiene en marcha.",
    "无广告 · 无追踪 · 无打扰 · 极简 · Mac & iOS": "Sin anuncios · Sin rastreo · Sin interrupciones · Minimal · Mac & iOS",
    "· {1}/年（按年付费一次，无月付打扰）": "· {1}/año – un pago al año, sin cobros mensuales",
    "· 订阅到期后自动续费，可随时在 App Store 账户设置中取消": "· Se renueva automáticamente; cancela cuando quieras en los ajustes de tu cuenta de App Store",
    "· 付款由 Apple 处理，开发者不接触你的支付信息": "· El pago lo gestiona Apple: el desarrollador nunca ve tus datos de pago",
    "LeoCool 已激活": "LeoCool está activo",
    "年订阅 · 下次续费 {1}": "Suscripción anual · próxima renovación {1}",
    "功能选择": "Funciones",
    "本地缓存": "Caché local",
    "给 App 评分": "Valorar la app",
    "版本号": "Versión",
    "检查更新": "Buscar actualizaciones",
    "切换后整个 App 立即生效，语言会记在本机。": "Se aplica al instante en toda la app; la elección se guarda en este dispositivo.",
    "至少要保留一个入口": "Mantén al menos una entrada",
    "缩略图缓存已清理": "Caché de miniaturas borrada",
    "只清理缩略图，不会删除任何视频。": "Solo se borran las miniaturas: tus vídeos siguen intactos.",
    "存储": "Almacenamiento",
    "导出与播放": "Exportar y reproducir",
    "导出清晰度": "Calidad de exportación",
    "默认循环播放": "Reproducción en bucle por defecto",
    "订阅已开启，感谢支持！": "Suscripción activa, ¡gracias!",
    "暂时无法连接 App Store，请稍后再试。": "No se puede conectar con App Store ahora. Inténtalo más tarde.",
    "购买待处理，完成后会自动激活。": "Compra pendiente; se activará automáticamente.",
    "已恢复购买": "Compras restauradas",
    "没有找到可恢复的订阅": "No hay suscripciones que restaurar",
    "条款": "Términos",
    "查看": "Ver",
    "完成": "Hecho",
    "去评分": "Valorar",
    "发邮件": "Enviar correo",
    "联系作者": "Contactar con el autor",
    "默认 English，切换后整个 App 立即生效。": "Inglés por defecto; el cambio se aplica al instante en toda la app.",
    "至少保留一个：关掉的那个不会出现在底部标签栏。": "Mantén al menos una pestaña: la que desactives desaparece de la barra.",
    "至少保留一个功能；关掉的那个不会出现在左侧栏。": "Mantén al menos una función: la que desactives desaparece de la barra lateral.",
    "设置": "Ajustes",
    "用户协议": "Términos de uso",
    "本地视频管理与剪辑 · macOS": "Gestionar y editar vídeos · macOS",
    "没有可用的邮件客户端，请直接发到 {1}": "No hay cliente de correo disponible; escribe directamente a {1}.",
    "谢谢支持！如果没弹出评分框，说明当前是开发版，上架 App Store 后才会出现。": "¡Gracias! Si no aparece la valoración, es la versión de desarrollo; aparecerá tras publicar en App Store.",
    "当前已是最新版本 {1}": "Ya tienes la última versión {1}",
]
