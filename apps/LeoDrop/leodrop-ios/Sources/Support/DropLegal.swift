import Foundation

/// 隐私政策与用户协议：与 LeoCool 同一套结构（分条正文 + 更新日期），
/// 内容换成 LeoDrop 的实际行为（局域网 / 点对点直连、不经服务器）。
/// 正文按当前界面语言分中文、英文两份，其余语言回退英文。
enum DropLegal {
    static let contactEmail = DropSettingsView.supportEmail

    static var isChinese: Bool { DropLocalization.currentCode.hasPrefix("zh") }

    static var privacy: String { isChinese ? privacyZH : privacyEN }
    static var terms: String { isChinese ? termsZH : termsEN }

    private static let privacyZH = """
    LeoDrop 隐私政策
    更新日期：2026 年 12 月 20 日

    一、我们不收集什么
    LeoDrop 的文件与消息只在已配对的设备之间通过局域网或点对点 Wi-Fi 直连传输，不经过任何服务器。我们不上传你的文件内容、文件名、目录路径、消息或设备标识，App 内也没有接入任何第三方统计、广告或崩溃上报 SDK，且不需要注册账号。

    二、数据存在哪里
    · 收件箱文件：App 沙盒内的收件目录（你随时可在 App 内或 Finder 中删除）
    · 共享文件：你指定的共享目录，仅对已配对设备可见
    · 配对记录、设备备注名、配对码、界面语言：本机偏好设置
    · 缩略图缓存：本机缓存目录，可在设置页一键清理

    三、系统权限
    · 本地网络：用于广播并发现同一局域网内的已配对设备；广播内容只有设备名称与端口
    · 照片 / 文件：仅在你主动选择发送时读取你挑中的内容
    · 通知：仅用于提示传输完成，可随时在系统设置里关闭

    四、你的控制权
    你可以随时在「设备」中解除配对；在设置页清理本地缓存；删除 App 即删除全部本地数据与配对记录。

    五、联系我们
    对本政策有任何疑问，请发邮件至 \(contactEmail)。
    """

    private static let privacyEN = """
    LeoDrop Privacy Policy
    Last updated: December 20, 2026

    1. What we don't collect
    Files and messages travel directly between paired devices over a local network or peer-to-peer Wi-Fi — never through a server. We do not upload your file contents, file names, folder paths, messages or device identifiers, the app bundles no third-party analytics, advertising or crash-reporting SDKs, and no account is required.

    2. Where your data lives
    · Received files: the inbox folder inside the app sandbox (delete them in the app or in Finder at any time)
    · Shared files: the folder you choose, visible only to paired devices
    · Pairing records, device aliases, pairing code and interface language: local preferences on this device
    · Thumbnail cache: a local cache folder, clearable from Settings in one tap

    3. System permissions
    · Local network: to broadcast and discover paired devices on the same network; the broadcast carries only the device name and port
    · Photos / Files: read only the items you pick when you choose to send something
    · Notifications: used only for transfer-completed alerts and can be turned off in System Settings

    4. Your control
    Unpair devices from "Devices" at any time, clear the local cache in Settings, and deleting the app removes all local data and pairing records.

    5. Contact us
    Questions about this policy? Email \(contactEmail).
    """

    private static let termsZH = """
    LeoDrop 用户协议
    更新日期：2026 年 12 月 20 日

    一、服务内容
    LeoDrop 在局域网或点对点 Wi-Fi 上，为你已配对的设备之间传输文件与短消息，全部在本机与设备直连之间完成，不依赖任何云端服务。

    二、内容与版权
    你发送的文件与消息须为你有合法使用权的内容。因内容侵权、肖像权或隐私争议产生的责任由你自行承担。

    三、使用限制
    请只配对你自己控制或信任的设备；不得使用本工具发送或传播违法违规、恶意或他人隐私内容。

    四、数据与备份
    传输不经过服务器，文件保存在收发双方本机。清理缓存、删除 App 会移除本地数据与配对记录，请自行备份重要素材。

    五、免责
    因设备故障、系统异常、网络中断或误删导致的传输失败、文件损坏或数据丢失，本 App 不承担赔偿责任，但会在实现上尽量避免写入中断。

    六、条款变更
    条款更新后会在 App 内展示，你继续使用即视为接受更新后的条款。

    七、联系方式
    邮件：\(contactEmail)
    """

    private static let termsEN = """
    LeoDrop Terms of Use
    Last updated: December 20, 2026

    1. What the app does
    LeoDrop transfers files and short messages between devices you have paired, over a local network or peer-to-peer Wi-Fi. Everything happens on your devices and on the direct connection between them — no cloud service is involved.

    2. Content and copyright
    You must own the rights to any file or message you send. You are responsible for infringement, portrait-rights or privacy disputes caused by your content.

    3. Restrictions
    Pair only devices you control or trust, and do not use this tool to send or distribute unlawful, malicious or privacy-infringing content.

    4. Data and backup
    Transfers bypass any server and files stay on the sending and receiving devices. Clearing the cache or deleting the app removes local data and pairing records — back up what matters.

    5. Disclaimer
    We are not liable for failed transfers, file damage or data loss caused by device failure, system errors, network interruptions or accidental deletion, though we do our best to avoid interrupted writes.

    6. Changes
    Updated terms are shown in the app; continuing to use it means you accept them.

    7. Contact
    Email: \(contactEmail)
    """
}
