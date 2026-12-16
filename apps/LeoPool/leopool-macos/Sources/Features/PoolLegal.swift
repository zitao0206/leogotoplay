import AppKit
import SwiftUI

/// 隐私政策和用户协议：LeoPool 不上传任何内容，文本随界面语言切换。
enum PoolLegalText {
    static var isEnglish: Bool { PoolLanguageStore.shared.current == .en }

    static var privacyTitle: String { isEnglish ? "Privacy Policy" : "隐私政策" }
    static var termsTitle: String { isEnglish ? "Terms of Use" : "用户协议" }

    static var privacy: String {
        if isEnglish {
            return """
            LeoPool is a local-network delivery tool. It does not require an account and does not send your files, messages, device names, or folder paths to any server.

            What stays on this Mac
            · The folder you choose, the files in Share and Accept, and the messages you send are stored only on this Mac.
            · Pairing records, device aliases, the current pairing code, and your language choice are stored in the app's local preferences.
            · The app broadcasts a Bonjour service on the local network so paired devices can find it. The broadcast contains the device name and port only.

            Network access
            · Transfers go directly between devices on the same local network over TCP.
            · No cloud relay, analytics SDK, advertising SDK, or crash-reporting service is included.
            · The app does not request access to contacts, photos, the microphone, or the camera.

            Deleting data
            · Remove files in Finder or from inside the app. Removing the app and its preferences clears pairing records and settings.

            Contact
            If you have questions about privacy, email leogotocool@qq.com.
            """
        }
        return """
        LeoPool 是局域网投递工具，不需要账号，也不会把文件、消息、设备名称或目录路径上传到任何服务器。

        留在这台 Mac 上的内容
        · 你选择的根目录、Share 与 Accept 里的文件、发出的消息，只存在这台 Mac 上。
        · 配对记录、设备备注名、当前配对码、界面语言保存在 App 的本地偏好里。
        · App 会在局域网广播 Bonjour 服务，方便已配对设备发现；广播内容只有设备名称和端口。

        网络访问
        · 传输只在同一局域网内的设备之间通过 TCP 直连。
        · 没有云端中转、统计 SDK、广告 SDK 或崩溃上报服务。
        · 不会请求通讯录、照片、麦克风或相机权限。

        删除数据
        · 文件可在 Finder 或 App 内删除。删除 App 及其偏好后，配对记录和设置一并清除。

        联系
        隐私相关问题可发邮件到 leogotocool@qq.com。
        """
    }

    static var terms: String {
        if isEnglish {
            return """
            LeoPool delivers files and short messages between devices you have paired on the same local network.

            Your responsibilities
            · Only pair devices you control or trust.
            · You are responsible for the files and messages you send, and for keeping backups of anything important.
            · Do not use the app to distribute content you have no right to share.

            How it works
            · Files placed in Share are visible to paired devices. Files received from a device are stored under Accept/<device name>/.
            · Transfers require both devices to be powered on, online, and on the same local network.
            · Pool files are read-only snapshots: they can be removed or moved out, but not edited in place.

            No warranty
            LeoPool is provided as is, without warranty of any kind. The author is not liable for data loss, transfer failure, or any damage arising from use of the app.

            Changes
            These terms may be updated with the app. Continued use means you accept the current version.

            Contact
            leogotocool@qq.com
            """
        }
        return """
        LeoPool 在同一局域网内、已配对的设备之间投递文件和短消息。

        你需要负责
        · 只配对你自己控制或信任的设备。
        · 对你发送的文件和消息负责，重要内容请自行备份。
        · 不要用它分发你无权分享的内容。

        工作方式
        · 放进 Share 的文件对已配对设备可见；从某台设备收到的文件放在 Accept/<设备名>/ 下。
        · 传输要求双端开机、在线，并处在同一局域网。
        · 池内文件是只读快照：可以删除或移出，不能在原地编辑。

        免责
        LeoPool 按现状提供，不附带任何明示或默示担保。作者不对数据丢失、传输失败或使用本 App 造成的损失承担责任。

        变更
        这些条款可能随 App 更新。继续使用即表示接受当前版本。

        联系
        leogotocool@qq.com
        """
    }
}

/// 内置法律文本阅读页。
struct PoolLegalSheet: View {
    let title: String
    let bodyText: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(PoolL("完成")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            ScrollView {
                Text(bodyText)
                    .font(.system(size: 12.5))
                    .lineSpacing(4)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(18)
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(PoolTheme.surfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(PoolTheme.hairline, lineWidth: 1)
            )
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .frame(width: 560, height: 520)
        .background(PoolTheme.canvas)
    }
}
