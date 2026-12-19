import SwiftUI
import UIKit
import LeogotoDropKit

// MARK: - 本地化

/// SwiftUI 的 Text 本地化跟随 Bundle 的当前语言，单靠 environment locale 不会切换
/// 已打包的中文 key。这里按用户选择直接取对应 .lproj，保证切换后立即生效。
///
/// 语言列表、偏好存储、取词与旧值迁移都在 LeoCore；这里只给出本 App 的偏好键。
enum DropLocalization {
    static let store = InterfaceLanguageStore(
        preference: InterfaceLanguagePreference(
            defaultsKey: "leodrop.interface.language.v1",
            fallback: .en
        )
    )

    static var current: AppLanguage { store.current }

    /// 实际生效的语言码（`system` 已换成系统语言）
    static var currentCode: String { store.currentCode }

    /// 存下来的原始选择，可能是 `system`
    static var selectionCode: String { store.selectionCode }

    /// 当前选择用于显示的名称
    static var displayName: String {
        store.currentOption?.displayName ?? store.current.displayName
    }

    static var locale: Locale { store.locale }

    static func set(code: String) { store.set(code: code) }

    static func text(_ key: String) -> String { store.text(key) }

    static func receiveText() -> String { text("收件箱") }
}

func DropL(_ key: String) -> String {
    DropLocalization.text(key)
}

/// 字节数按界面语言格式化（避免德语界面显示英文单位）。
func DropByteCountText(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .file).locale(DropL10n.locale))
}

/// 单个数量：模板是复数格式，用 `String(format:)` 才能按 1/多 选变体。
func DropL(_ key: String, count: Int) -> String {
    String(format: DropLocalization.text(key), count)
}

/// 带占位符的版本：模板从词表取，参数按 C 格式填。
func DropL(_ key: String, _ args: CVarArg...) -> String {
    let template = DropLocalization.text(key)
    guard !args.isEmpty else { return template }
    return String(format: template, arguments: args)
}

// MARK: - 视觉

/// 与设计稿 `leodrop-ios-final-v3` 对齐的深色 token。
enum DropTheme {
    static let accent = Color(dropHex: 0xFF5C3D)
    /// 压暗一档的橘红：工具栏里的小图标用它，避免在深底上过亮抢视线。
    static let accentDeep = Color(dropHex: 0xBF4430)
    static let canvas = Color(dropHex: 0x0F0F11)
    static let surface = Color(dropHex: 0x1A1B20)
    static let surfaceElevated = Color(dropHex: 0x202127)
    static let sheet = Color(dropHex: 0x1B1C21)
    static let sheetRow = Color(dropHex: 0x24252B)
    static let tabBar = Color(dropHex: 0x15161B)
    static let selected = Color(dropHex: 0x1D1E24)
    static let stroke = Color.white.opacity(0.07)
    static let textPrimary = Color(dropHex: 0xF5F5F7)
    static let textSecondary = Color(dropHex: 0xB1B1B8)
    static let textTertiary = Color(dropHex: 0x7C7C85)
    static let textMuted = Color(dropHex: 0x66666E)
    static let label = Color(dropHex: 0x8B8B94)

    static func configureUIKitAppearance() {
        let canvas = UIColor(DropTheme.canvas)
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = canvas
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UITableView.appearance().backgroundColor = canvas
        UICollectionView.appearance().backgroundColor = canvas
    }
}

extension Color {
    init(dropHex hex: UInt32, alpha: Double = 1) {
        let r = Double((hex & 0xFF0000) >> 16) / 255
        let g = Double((hex & 0x00FF00) >> 8) / 255
        let b = Double(hex & 0x0000FF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static let dropAccent = DropTheme.accent
    static let dropAccentDeep = DropTheme.accentDeep
    static let dropBg = DropTheme.canvas
    static let dropCard = DropTheme.surface
    static let dropCard2 = DropTheme.surfaceElevated
    static let dropSheet = DropTheme.sheet
    static let dropSheetRow = DropTheme.sheetRow
    static let dropTabBar = DropTheme.tabBar
    static let dropSelected = DropTheme.selected
    static let dropInk = DropTheme.textPrimary
    static let dropInk2 = DropTheme.textSecondary
    static let dropInk3 = DropTheme.textTertiary
    static let dropMuted = DropTheme.textMuted
    static let dropLabel = DropTheme.label
    static let dropGreen = Color(dropHex: 0x4CC38A)
    static let dropRed = Color(dropHex: 0xFF7664)
    static let dropLine = DropTheme.stroke
}

// MARK: - 顶部栏

struct DropTopBar<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        ZStack {
            Text(DropL(title))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.dropInk)

            HStack {
                Spacer(minLength: 0)
                trailing
            }
        }
        .frame(height: 46)
        .padding(.horizontal, 16)
    }
}

extension DropTopBar where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

struct DropOnlineBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(count > 0 ? Color.dropGreen : Color.dropMuted)
                .frame(width: 6, height: 6)
            Text(String(format: DropL("%lld 在线"), count))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.dropInk3)
        }
    }
}

// MARK: - 底部 Tab

enum DropTab: String, CaseIterable, Identifiable {
    case drop
    case devices
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .drop: return DropL("传输")
        case .devices: return DropL("设备")
        case .settings: return DropL("设置")
        }
    }

    var systemImage: String {
        switch self {
        case .drop: return "folder"
        case .devices: return "laptopcomputer"
        case .settings: return "gearshape"
        }
    }
}

struct DropTabBar: View {
    @Binding var selection: DropTab
    var dropBadge = false
    var onSelect: ((DropTab) -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(DropTab.allCases) { tab in
                Button {
                    onSelect?(tab)
                    guard selection != tab else { return }
                    withAnimation(.easeOut(duration: 0.16)) { selection = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 21, weight: .regular))
                            .frame(height: 23)
                            .overlay(alignment: .topTrailing) {
                                if showsBadge(tab) {
                                    Circle()
                                        .fill(Color.dropRed)
                                        .frame(width: 7, height: 7)
                                        .overlay(Circle().stroke(Color.dropBg, lineWidth: 1.5))
                                        .offset(x: 4, y: -2)
                                }
                            }
                        Text(tab.title)
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(selection == tab ? Color.dropAccent : Color.dropMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab ? [.isSelected] : [])
            }
        }
        .frame(height: 56)
        .padding(.bottom, 2)
        .background(Color.dropBg.opacity(0.98))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.dropLine)
                .frame(height: 0.5)
        }
    }

    private func showsBadge(_ tab: DropTab) -> Bool {
        switch tab {
        case .drop: return dropBadge
        default: return false
        }
    }
}

// MARK: - 设备

struct DropDeviceGlyph: View {
    let name: String
    var size: CGFloat = 42
    var accented = true

    static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("ipad") { return "ipad" }
        if lower.contains("mac") || lower.contains("book") || lower.contains("imac") { return "laptopcomputer" }
        return "iphone"
    }

    private var icon: String { Self.symbol(for: name) }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(accented ? Color.dropAccent.opacity(0.12) : Color.white.opacity(0.055))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: icon)
                    .font(.system(size: size * 0.39, weight: .regular))
                    .foregroundStyle(accented ? Color(dropHex: 0xFF8A72) : Color.dropInk2)
            )
    }
}

/// 设备类型小标：跟在设备名称前面，和设备徽标配套，统一用主题珊瑚橙。
struct DropDeviceKindMark: View {
    let symbol: String
    var size: CGFloat = 11.5

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Color(dropHex: 0xFF5C3D))
            .accessibilityHidden(true)
    }
}

struct DropStatusDot: View {
    let online: Bool

    var body: some View {
        Circle()
            .fill(online ? Color.dropGreen : Color.dropMuted)
            .frame(width: 6, height: 6)
            .shadow(color: online ? Color.dropGreen.opacity(0.25) : .clear, radius: 3)
    }
}

/// 设备码：由 deviceID 派生的 4 位短码，用来在列表里认出具体哪一台。
/// 对端地址：`192.168.10.4:54473`；没拿到地址就不显示这一段。
func dropPeerEndpoint(_ peer: DropPeer) -> String? {
    DropHostAddress.endpoint(host: peer.host, port: peer.port)
}

func dropDeviceCode(_ peer: DropPeer) -> String {
    DropDeviceBadge.code(for: peer.peerID ?? peer.id)
}

// MARK: - 文件

enum DropFileKind {
    case image, pdf, doc, audio, video, sheet, archive, other

    init(ext: String) {
        switch ext.lowercased() {
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tiff", "tif":
            self = .image
        case "pdf":
            self = .pdf
        case "doc", "docx", "pages", "rtf", "txt", "md", "key", "ppt", "pptx":
            self = .doc
        case "mp3", "m4a", "wav", "aiff", "flac", "aac":
            self = .audio
        case "mp4", "mov", "m4v", "mkv", "avi", "webm":
            self = .video
        case "xls", "xlsx", "csv", "numbers":
            self = .sheet
        case "zip", "rar", "7z", "tar", "gz":
            self = .archive
        default:
            self = .other
        }
    }

    var symbol: String {
        switch self {
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .doc: return "doc.text"
        case .audio: return "waveform"
        case .video: return "play.rectangle"
        case .sheet: return "tablecells"
        case .archive: return "archivebox"
        case .other: return "shippingbox"
        }
    }

    var label: String {
        switch self {
        case .image: return DropL("图片")
        case .pdf: return "PDF"
        case .doc: return DropL("文档")
        case .audio: return DropL("音频")
        case .video: return DropL("视频")
        case .sheet: return DropL("表格")
        case .archive: return DropL("压缩包")
        case .other: return DropL("文件")
        }
    }

    var foreground: Color {
        switch self {
        case .image: return Color(dropHex: 0x6CD6A0)
        case .pdf: return Color(dropHex: 0xFF8A72)
        case .doc: return Color.dropInk2
        case .audio: return Color(dropHex: 0xA5A5FF)
        case .video: return Color(dropHex: 0xFFC46B)
        case .sheet: return Color(dropHex: 0x6CD6A0)
        case .archive: return Color.dropInk2
        case .other: return Color.dropInk2
        }
    }

    var background: Color {
        switch self {
        case .image, .sheet: return Color.dropGreen.opacity(0.12)
        case .pdf: return Color.dropAccent.opacity(0.13)
        case .audio: return Color(dropHex: 0x7878FF).opacity(0.13)
        case .video: return Color(dropHex: 0xFFB450).opacity(0.13)
        case .doc, .archive, .other: return Color.white.opacity(0.06)
        }
    }
}

struct DropFileIcon: View {
    let ext: String
    var url: URL? = nil
    var size: CGFloat = 38

    private var kind: DropFileKind { DropFileKind(ext: ext) }

    var body: some View {
        if let url, DropThumbnailLoader.supports(url) {
            DropFileThumbnail(url: url, fallbackIcon: kind.symbol, fallbackColor: kind.foreground,
                              size: CGSize(width: size, height: size), cornerRadius: size * 0.26)
        } else {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(kind.background)
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: kind.symbol)
                        .font(.system(size: size * 0.42, weight: .regular))
                        .foregroundStyle(kind.foreground)
                )
        }
    }
}

/// 文本条目的类型图标：绿色底 + 三条绿色横线，对应「发送文字」入口的图形。
struct DropTextIcon: View {
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(Color(dropHex: 0x11301F))
            .frame(width: size, height: size)
            .overlay(
                VStack(alignment: .leading, spacing: size * 0.1) {
                    Capsule()
                        .fill(Color(dropHex: 0x63E08C))
                        .frame(width: size * 0.46, height: size * 0.07)
                    Capsule()
                        .fill(Color(dropHex: 0x63E08C))
                        .frame(width: size * 0.42, height: size * 0.07)
                    Capsule()
                        .fill(Color(dropHex: 0x63E08C))
                        .frame(width: size * 0.3, height: size * 0.07)
                }
            )
    }
}

struct DropFileMetaText {
    static func line(for entry: DropEntry) -> String {
        "\(DropFileKind(ext: entry.ext).label) · \(entry.sizeText) · \(time(entry.modified))"
    }

    private static func time(_ date: Date) -> String {
        let now = Date()
        let interval = now.timeIntervalSince(date)
        if interval < 60 { return DropL("刚刚") }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return DropL("昨天")
        }
        return date.formatted(.dateTime.month().day())
    }
}

/// 文本条目的复制按钮：只用图标，点击后短暂变成对勾。
struct DropCopyIconButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(copied ? Color.dropGreen : Color.dropInk2)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(DropL("复制"))
    }
}

/// 收发列表统一行高与分割线。
enum DropRowMetrics {
    static let height: CGFloat = 76
    static let divider = Color.white.opacity(0.14)
    static let dividerHeight: CGFloat = 0.8
}

struct DropWorkspaceFileRow: View {
    let url: URL
    let entry: DropEntry
    var showsDivider = true
    var onRetry: () -> Void = {}
    var onActions: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 11) {
            DropFileIcon(ext: entry.ext, url: url)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Color.dropInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(DropFileMetaText.line(for: entry))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.dropInk3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 6)

            trailing
        }
        .padding(.horizontal, 2)
        .frame(height: DropRowMetrics.height)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(DropRowMetrics.divider)
                    .frame(height: DropRowMetrics.dividerHeight)
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let onActions {
            Button(action: onActions) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.dropInk3)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(DropL("文件操作"))
        } else {
            switch entry.transfer {
            case .idle:
                Text(DropL("待发送"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.dropInk3)
            case .sending(let progress):
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(Int(min(1, max(0, progress)) * 100))%")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(dropHex: 0xFF8A72))
                    ProgressView(value: min(1, max(0, progress)))
                        .progressViewStyle(.linear)
                        .tint(Color(dropHex: 0xFF8A72))
                        .frame(width: 64)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.dropAccent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            case .sent:
                HStack(spacing: 3) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                    Text(DropL("已送达"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.dropGreen)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.dropGreen.opacity(0.10))
                .clipShape(Capsule())
            case .failed:
                Button(action: onRetry) {
                    Text(DropL("重试"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.dropRed)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.dropRed.opacity(0.10))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 空态与提示

struct DropEmptyState: View {
    let icon: String
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.dropInk3.opacity(0.45))
                .padding(.bottom, 14)
            Text(DropL(title))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.dropInk2)
            Text(DropL(detail))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.dropInk3)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 6)
                .padding(.horizontal, 24)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(DropL(actionTitle))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.dropAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, 18)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

struct DropCaption: View {
    let text: String
    var body: some View {
        Text(DropL(text))
            .font(.system(size: 11))
            .foregroundStyle(Color.dropInk3)
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Sheet 基础件

struct DropGrabber: View {
    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.18))
            .frame(width: 36, height: 4)
            .padding(.top, 8)
            .padding(.bottom, 11)
    }
}

struct DropSheetHeader: View {
    let title: String
    var subtitle: String? = nil
    /// 输入配对码页把标题居中；其余弹层保持左对齐。
    var centered: Bool = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            Text(DropL(title))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.dropInk)
                .multilineTextAlignment(centered ? .center : .leading)
            if let subtitle {
                Text(DropL(subtitle))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.dropInk3)
                    .lineSpacing(2)
                    .multilineTextAlignment(centered ? .center : .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }
}

struct DropSheetNote: View {
    let text: String

    var body: some View {
        Text(DropL(text))
            .font(.system(size: 10.5))
            .foregroundStyle(Color.dropLabel)
            .lineSpacing(2)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.045))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 20)
            .padding(.top, 12)
    }
}

struct DropActionCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.dropSheetRow)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
    }
}

struct DropActionRow: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var role: Role = .normal
    var showsDivider = true
    var action: () -> Void

    enum Role {
        case normal, danger
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(role == .danger ? Color.dropRed : Color(dropHex: 0x9A9AA2))
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(DropL(title))
                        .font(.system(size: 14))
                        .foregroundStyle(role == .danger ? Color.dropRed : Color.dropInk)
                    if let subtitle {
                        Text(DropL(subtitle))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.dropInk3)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if showsDivider {
                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct DropSheetButton: View {
    enum Style {
        case primary, ghost, danger, soft
    }

    let title: String
    var style: Style = .ghost
    var isLoading = false
    var isDisabled = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isLoading { ProgressView().controlSize(.small).tint(.white) }
                Text(DropL(title))
                    .font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 46)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(border, lineWidth: 0.5)
            )
            .opacity(isDisabled ? 0.38 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
    }

    private var foreground: Color {
        switch style {
        case .primary: return .white
        case .danger: return Color.dropRed
        case .ghost, .soft: return Color.dropInk2
        }
    }

    private var background: Color {
        switch style {
        case .primary: return Color.dropAccent
        case .danger: return Color.dropAccent.opacity(0.09)
        case .soft: return Color.dropSheetRow
        case .ghost: return .clear
        }
    }

    private var border: Color {
        switch style {
        case .primary: return Color.dropAccent
        case .danger: return Color.dropAccent.opacity(0.18)
        case .ghost: return Color.white.opacity(0.10)
        case .soft: return Color.white.opacity(0.08)
        }
    }
}

struct DropSheetActions<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 8) { content }
            .padding(.horizontal, 16)
            .padding(.top, 10)
    }
}

// MARK: - 导出

struct DropExportSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        DropExportPicker(url: url) { dismiss() }
            .ignoresSafeArea()
    }
}

struct DropExportPicker: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish()
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish()
        }
    }
}

struct DropPlainToolbarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    @ViewBuilder let content: () -> Content

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement) { content().buttonStyle(.plain).foregroundStyle(Color.dropAccent) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) { content() }
        }
    }
}

// MARK: - Navigation

extension View {
    func dropBackButton(hidden: Bool = false) -> some View {
        modifier(DropBackButton(hidden: hidden))
    }
}

private struct DropBackButton: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    let hidden: Bool

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(true)
            .toolbar {
                if !hidden {
                    DropPlainToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.backward")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color.dropInk)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(DropL("返回"))
                    }
                }
            }
            .background {
                if !hidden { DropSwipeBack() }
            }
    }
}

/// Hiding the native history button can also disable interactive pop.
/// Borrow the gesture only while this destination is visible.
private struct DropSwipeBack: UIViewControllerRepresentable {
    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        private weak var gesture: UIGestureRecognizer?
        private weak var originalDelegate: UIGestureRecognizerDelegate?
        private var wasEnabled = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let pop = navigationController?.interactivePopGestureRecognizer,
                  pop.delegate !== self else { return }
            gesture = pop
            originalDelegate = pop.delegate
            wasEnabled = pop.isEnabled
            pop.delegate = self
            pop.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let nav = navigationController else { return false }
            return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            restore()
        }

        func restore() {
            guard let gesture, gesture.delegate === self else { return }
            gesture.delegate = originalDelegate
            gesture.isEnabled = wasEnabled
            self.gesture = nil
        }
    }

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.restore()
    }
}
