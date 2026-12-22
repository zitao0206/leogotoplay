import Foundation


// MARK: - 隐私政策 / 用户协议 / 联系方式

enum IOSLegal {
    static let contactEmail = "leogotocool@qq.com"

    static var privacyPolicy: String { IOSLang.current == .zh ? privacyPolicyZH : privacyPolicyEN }
    static var terms: String { IOSLang.current == .zh ? termsZH : termsEN }

    private static let privacyPolicyZH = """
    LeoCool 隐私政策
    更新日期：2026 年 12 月 21 日

    一、我们不收集什么
    LeoCool 的视频导入、播放、剪辑、分割、人脸打码、文字提取全部在你的 iPhone / iPad 本地完成。我们不上传你的视频、图片或识别文字，App 内也没有接入任何第三方统计、广告或行为追踪 SDK。

    二、数据存在哪里
    · 视频与缩略图：App 沙盒内的 LeoCool 目录（你随时可在 App 内删除）
    · 剪辑草稿：同一目录下的草稿文件
    · 分割、打码的中间成片：App 临时目录，关闭页面即自动删除
    · 相册访问：仅在你主动「保存到相册」时写入

    三、人脸数据（Face Data）
    · 我们采集什么：人脸打码与人脸提取只在你的设备上用系统 Vision 框架的「人脸矩形检测」（VNDetectFaceRectanglesRequest）找出画面中脸的位置。我们只得到「脸在画面中的矩形坐标」，不提取、不生成、也不保存任何人脸特征模板（faceprint）、特征值或身份识别数据。
    · 用途：仅用于按你选中的脸做打码（模糊 / 马赛克）或把人脸区域裁剪导出。检测结果只在处理过程中留在内存，处理结束即释放。
    · 共享与第三方：人脸数据不会上传、不会发送给任何第三方，App 内没有任何第三方 SDK、统计或广告组件。
    · 存储位置：只在你的设备上。人脸提取的结果图片仅在你点击「保存」时写入你指定的相册或 App 沙盒目录。
    · 保留期限：我们不保留任何人脸数据。App 临时目录中的中间文件在页面关闭时即删除；你保存到相册或库中的成品由你自行删除，删除 App 会一并清除 App 内的全部数据。

    四、系统权限
    · 相册：读取你在选片时挑中的视频；保存时只写入你确认导出的成片
    · 语音识别：仅在「一键提取文字」做声音转写时使用，识别在本机完成，音频不会离开设备

    五、你的控制权
    你可以在 Settings 里一键清理本地缓存；删除 App 即删除全部本地数据。

    六、联系我们
    对本政策有任何疑问，请发邮件至 \(contactEmail)。
    """

    private static let privacyPolicyEN = """
    LeoCool Privacy Policy
    Last updated: December 21, 2026

    1. What we don't collect
    Importing, playback, editing, splitting, face blurring and text extraction all run locally on your iPhone / iPad. We never upload your videos, images or recognized text, and the app bundles no third-party analytics, advertising or tracking SDKs.

    2. Where your data lives
    · Videos and thumbnails: the LeoCool folder inside the app sandbox (you can delete them in the app at any time)
    · Editing drafts: draft files in the same folder
    · Intermediate split / blurred outputs: the app temp folder, deleted automatically when the page closes
    · Photo library: written only when you tap "Save to Photos"

    3. Face data
    · What we use: face masking and face extraction locate faces on your device with the system Vision framework's face rectangle detection (VNDetectFaceRectanglesRequest). We only obtain face bounding boxes within a frame. We never extract, derive or store any faceprint, face template, facial feature vector or identity data, and we do not use face data to identify anyone.
    · How it is used: only to blur or pixelate the faces you selected, or to crop and export the face areas you asked for. Detection results stay in memory for the duration of the processing run and are released when it ends.
    · Sharing and third parties: face data is never uploaded and never shared with any third party. The app contains no third-party SDK, analytics, advertising or tracking component.
    · Where it is stored: on your device only. Face extraction results are written to the album or app folder you choose, and only when you tap Save.
    · Retention: we retain no face data. Intermediate files in the app temp folder are deleted when the operation page closes; exports you save are removed by you, and deleting the app removes all data inside the app.

    4. System permissions
    · Photos: reads the video you pick; writes only the clips you confirm saving
    · Speech recognition: used only by "Extract Text" for audio transcription; recognition runs on this device and audio never leaves it

    5. Your control
    Clear the local cache from Settings in one click; deleting the app removes all local data.

    6. Contact us
    Questions about this policy? Email \(contactEmail).
    """

    private static let termsZH = """
    LeoCool 用户协议
    更新日期：2026 年 12 月 21 日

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
    Last updated: December 21, 2026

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
