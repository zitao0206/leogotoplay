import SwiftUI

// MARK: - 隐私政策 / 用户协议（内置文本，App Store 审核要求可在应用内查看）

enum MacLegal {
    /// V6.2：开发者邮箱（App 内只用于收件，不对外展示给用户）
    static let contactEmail = "leogotocool@qq.com"

    static var privacyPolicy: String { MacLang.current == .zh ? privacyPolicyZH : privacyPolicyEN }
    static var terms: String { MacLang.current == .zh ? termsZH : termsEN }

    private static let privacyPolicyZH = """
    LeoCool 隐私政策
    更新日期：2026 年 12 月 10 日

    一、我们不收集什么
    LeoCool 的视频导入、播放、剪辑、分割、人脸打码、文字提取全部在你的 Mac 本地完成。我们不上传你的视频、图片或识别文字，App 内也没有接入任何第三方统计、广告或行为追踪 SDK。

    二、数据存在哪里
    · 视频文件：~/Library/Containers/com.leogotocool.app/Data/Media/Library/（沙盒 App 的本地容器，你随时可在 App 内删除）
    · 库索引、剪辑草稿与缩略图：~/Library/Application Support/LeoCool/
    · 分割、打码的中间成片：系统临时目录，关闭窗口即自动删除

    三、系统权限
    · 语音识别：使用 Apple 的 Speech 框架。为提高准确度会优先尝试 Apple 的在线识别，此时音频片段会发送给 Apple 处理；无网络或在线识别不可用时改用本机识别。我们不会把音频或识别文字上传到自己的服务器，也不做留存。
    · 文件访问：只访问你在「导入视频」「导出到文件夹」时主动选择的文件或目录

    四、你的控制权
    你可以在「Settings · 设置」里一键清理本地缓存；删除 App 即删除全部本地数据。本 App 没有账号系统，不存在需要注销的账号数据。

    五、联系我们
    对本政策有任何疑问，请发邮件至 \(contactEmail)。
    """

    private static let privacyPolicyEN = """
    LeoCool Privacy Policy
    Last updated: December 10, 2026

    1. What we don't collect
    Importing, playback, editing, splitting, face blurring and text extraction all run locally on your Mac. We never upload your videos, images or recognized text, and the app bundles no third-party analytics, advertising or tracking SDKs.

    2. Where your data lives
    · Videos: ~/Library/Containers/com.leogotocool.app/Data/Media/Library/ (the sandboxed app container; you can delete them in the app at any time)
    · Library index, editing drafts and thumbnails: ~/Library/Application Support/LeoCool/
    · Intermediate split / blurred outputs: the system temp folder, deleted automatically when the window closes

    3. System permissions
    · Speech recognition: uses Apple's Speech framework. For better accuracy it first tries Apple's online recognition, in which case short audio segments are sent to Apple for processing; it falls back to on-device recognition when offline or unavailable. We never upload your audio or recognized text to our own servers, and we do not retain it.
    · File access: only the files and folders you pick via "Import video" or "Export to folder"

    4. Your control
    Clear the local cache from "Settings" in one click; deleting the app removes all local data. The app has no account system, so there is no account data to erase.

    5. Contact us
    Questions about this policy? Email \(contactEmail).
    """

    private static let termsZH = """
    LeoCool 用户协议
    更新日期：2026 年 12 月 10 日

    一、服务内容
    LeoCool 提供本地视频管理、播放、剪辑、一键分割、人脸打码、文字提取、人脸提取等功能，核心处理均在本机完成；App Store 订阅购买与恢复购买需要联网。

    二、素材与版权
    你导入、编辑、导出的视频与图片须为你有合法使用权的内容。因素材侵权、肖像权或隐私争议产生的责任由你自行承担。

    三、使用限制
    不得使用本工具制作或传播违法违规内容；不得在未经他人同意的情况下，将他人影像处理后公开发布。

    四、数据与备份
    所有处理都在你的设备上完成。清理缓存、删除 App 或卸载会移除本地数据，请自行备份重要素材。

    五、免责
    因设备故障、系统异常、断电等导致的文件损坏或数据丢失，本 App 不承担赔偿责任，但会在实现上尽量避免写入中断。

    六、条款变更
    条款更新后会在 App 内展示，你继续使用即视为接受更新后的条款。

    七、联系方式
    邮件：\(contactEmail)
    """

    private static let termsEN = """
    LeoCool Terms of Use
    Last updated: December 10, 2026

    1. The service
    LeoCool offers a local video library, playback, editing, one-click splitting, face blurring, text extraction and face extraction. Core processing runs locally on this Mac; App Store purchases and restoring purchases require a network connection.

    2. Media and copyright
    You must hold the rights to any video or image you import, edit or export. You are responsible for any claim arising from copyright, portrait rights or privacy disputes.

    3. Acceptable use
    Don't use this tool to create or distribute unlawful content, and don't publish footage of other people without their consent.

    4. Data and backups
    All processing happens on your device. Clearing the cache, deleting or uninstalling the app removes local data — back up important media yourself.

    5. Disclaimer
    We are not liable for file damage or data loss caused by device failure, system errors or power loss, although the implementation does its best to avoid interrupted writes.

    6. Changes
    Updated terms are shown inside the app; continued use means you accept them.

    7. Contact
    Email: \(contactEmail)
    """
}

struct MacLegalSheet: View {
    let title: String
    let bodyText: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline).foregroundStyle(.white)
                Spacer()
                Button(T("完成")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            Divider().opacity(0.3)

            ScrollView {
                Text(bodyText)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .foregroundStyle(Color.white.opacity(0.82))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(18)
            }
        }
        .frame(width: 620, height: 560)
        .background(MacTheme.canvas)
    }
}
