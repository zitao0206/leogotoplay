import SwiftUI
import UIKit
import LeogotoPoolKit

// MARK: - 本地化

/// SwiftUI 的 Text 本地化跟随 Bundle 的当前语言，单靠 environment locale 不会切换
/// 已打包的中文 key。这里按用户选择直接取对应 .lproj，保证切换后立即生效。
enum PoolLocalization {
    static var selectedLanguage: String {
        UserDefaults.standard.string(forKey: "leopool.interface.language.v1") ?? "English"
    }

    static var languageCode: String? {
        switch selectedLanguage {
        case "English": return "en"
        case "简体中文": return "zh-Hans"
        default: return nil
        }
    }

    static func text(_ key: String) -> String {
        if let code = languageCode,
           let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: "Localizable")
        }
        return NSLocalizedString(key, value: key, comment: "")
    }

    /// 「接收」是这次改的栏位名，旧语言包里没有这个 key；
    /// 先按语言直接给文案，避免英文界面回退中文。
    static func receiveText() -> String {
        selectedLanguage == "简体中文" ? "收件箱" : "Inbox"
    }
}

func PoolL(_ key: String) -> String {
    PoolLocalization.text(key)
}

// MARK: - 视觉

/// 与设计稿 `leopool-ios-final-v3` 对齐的深色 token。
enum PoolTheme {
    static let accent = Color(poolHex: 0xFF5C3D)
    static let canvas = Color(poolHex: 0x0F0F11)
    static let surface = Color(poolHex: 0x1A1B20)
    static let surfaceElevated = Color(poolHex: 0x202127)
    static let sheet = Color(poolHex: 0x1B1C21)
    static let sheetRow = Color(poolHex: 0x24252B)
    static let tabBar = Color(poolHex: 0x15161B)
    static let selected = Color(poolHex: 0x1D1E24)
    static let stroke = Color.white.opacity(0.07)
    static let textPrimary = Color(poolHex: 0xF5F5F7)
    static let textSecondary = Color(poolHex: 0xB1B1B8)
    static let textTertiary = Color(poolHex: 0x7C7C85)
    static let textMuted = Color(poolHex: 0x66666E)
    static let label = Color(poolHex: 0x8B8B94)

    static func configureUIKitAppearance() {
        let canvas = UIColor(PoolTheme.canvas)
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
    init(poolHex hex: UInt32, alpha: Double = 1) {
        let r = Double((hex & 0xFF0000) >> 16) / 255
        let g = Double((hex & 0x00FF00) >> 8) / 255
        let b = Double(hex & 0x0000FF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static let poolAccent = PoolTheme.accent
    static let poolBg = PoolTheme.canvas
    static let poolCard = PoolTheme.surface
    static let poolCard2 = PoolTheme.surfaceElevated
    static let poolSheet = PoolTheme.sheet
    static let poolSheetRow = PoolTheme.sheetRow
    static let poolTabBar = PoolTheme.tabBar
    static let poolSelected = PoolTheme.selected
    static let poolInk = PoolTheme.textPrimary
    static let poolInk2 = PoolTheme.textSecondary
    static let poolInk3 = PoolTheme.textTertiary
    static let poolMuted = PoolTheme.textMuted
    static let poolLabel = PoolTheme.label
    static let poolGreen = Color(poolHex: 0x4CC38A)
    static let poolRed = Color(poolHex: 0xFF7664)
    static let poolLine = PoolTheme.stroke
}

// MARK: - 顶部栏

struct PoolTopBar<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        ZStack {
            Text(PoolL(title))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.poolInk)

            HStack {
                Spacer(minLength: 0)
                trailing
            }
        }
        .frame(height: 46)
        .padding(.horizontal, 16)
    }
}

extension PoolTopBar where Trailing == EmptyView {
    init(title: String) {
        self.init(title: title) { EmptyView() }
    }
}

struct PoolOnlineBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(count > 0 ? Color.poolGreen : Color.poolMuted)
                .frame(width: 6, height: 6)
            Text(String(format: PoolL("%lld 在线"), count))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.poolInk3)
        }
    }
}

// MARK: - 底部 Tab

enum PoolTab: String, CaseIterable, Identifiable {
    case pool
    case devices
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pool: return PoolL("传输")
        case .devices: return PoolL("设备")
        case .settings: return PoolL("设置")
        }
    }

    var systemImage: String {
        switch self {
        case .pool: return "folder"
        case .devices: return "laptopcomputer"
        case .settings: return "gearshape"
        }
    }
}

struct PoolTabBar: View {
    @Binding var selection: PoolTab
    var poolBadge = false
    var onSelect: ((PoolTab) -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(PoolTab.allCases) { tab in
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
                                        .fill(Color.poolRed)
                                        .frame(width: 7, height: 7)
                                        .overlay(Circle().stroke(Color.poolBg, lineWidth: 1.5))
                                        .offset(x: 4, y: -2)
                                }
                            }
                        Text(tab.title)
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(selection == tab ? Color.poolAccent : Color.poolMuted)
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
        .background(Color.poolBg.opacity(0.98))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.poolLine)
                .frame(height: 0.5)
        }
    }

    private func showsBadge(_ tab: PoolTab) -> Bool {
        switch tab {
        case .pool: return poolBadge
        default: return false
        }
    }
}

// MARK: - 设备

struct PoolDeviceGlyph: View {
    let name: String
    var size: CGFloat = 42
    var accented = true

    private var icon: String {
        let lower = name.lowercased()
        if lower.contains("ipad") { return "ipad" }
        if lower.contains("mac") || lower.contains("book") || lower.contains("imac") { return "laptopcomputer" }
        return "iphone"
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(accented ? Color.poolAccent.opacity(0.12) : Color.white.opacity(0.055))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: icon)
                    .font(.system(size: size * 0.39, weight: .regular))
                    .foregroundStyle(accented ? Color(poolHex: 0xFF8A72) : Color.poolInk2)
            )
    }
}

struct PoolStatusDot: View {
    let online: Bool

    var body: some View {
        Circle()
            .fill(online ? Color.poolGreen : Color.poolMuted)
            .frame(width: 6, height: 6)
            .shadow(color: online ? Color.poolGreen.opacity(0.25) : .clear, radius: 3)
    }
}

func poolFingerprint(_ peer: PoolPeer) -> String {
    let raw = (peer.peerID ?? peer.id)
        .replacingOccurrences(of: "-", with: "")
        .uppercased()
    let chars = Array(raw.filter { $0.isHexDigit })
    guard chars.count >= 12 else { return peer.fingerprint }
    return stride(from: 0, to: 12, by: 2)
        .map { String(chars[$0..<min($0 + 2, chars.count)]) }
        .joined(separator: ":")
}

// MARK: - 文件

enum PoolFileKind {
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
        case .image: return PoolL("图片")
        case .pdf: return "PDF"
        case .doc: return PoolL("文档")
        case .audio: return PoolL("音频")
        case .video: return PoolL("视频")
        case .sheet: return PoolL("表格")
        case .archive: return PoolL("压缩包")
        case .other: return PoolL("文件")
        }
    }

    var foreground: Color {
        switch self {
        case .image: return Color(poolHex: 0x6CD6A0)
        case .pdf: return Color(poolHex: 0xFF8A72)
        case .doc: return Color.poolInk2
        case .audio: return Color(poolHex: 0xA5A5FF)
        case .video: return Color(poolHex: 0xFFC46B)
        case .sheet: return Color(poolHex: 0x6CD6A0)
        case .archive: return Color.poolInk2
        case .other: return Color.poolInk2
        }
    }

    var background: Color {
        switch self {
        case .image, .sheet: return Color.poolGreen.opacity(0.12)
        case .pdf: return Color.poolAccent.opacity(0.13)
        case .audio: return Color(poolHex: 0x7878FF).opacity(0.13)
        case .video: return Color(poolHex: 0xFFB450).opacity(0.13)
        case .doc, .archive, .other: return Color.white.opacity(0.06)
        }
    }
}

struct PoolFileIcon: View {
    let ext: String
    var size: CGFloat = 38

    private var kind: PoolFileKind { PoolFileKind(ext: ext) }

    var body: some View {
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

/// 文本条目的类型图标：绿色底 + 三条绿色横线，对应「发送文字」入口的图形。
struct PoolTextIcon: View {
    var size: CGFloat = 38

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(Color(poolHex: 0x11301F))
            .frame(width: size, height: size)
            .overlay(
                VStack(alignment: .leading, spacing: size * 0.1) {
                    Capsule()
                        .fill(Color(poolHex: 0x63E08C))
                        .frame(width: size * 0.46, height: size * 0.07)
                    Capsule()
                        .fill(Color(poolHex: 0x63E08C))
                        .frame(width: size * 0.42, height: size * 0.07)
                    Capsule()
                        .fill(Color(poolHex: 0x63E08C))
                        .frame(width: size * 0.3, height: size * 0.07)
                }
            )
    }
}

struct PoolFileMetaText {
    static func line(for entry: PoolEntry) -> String {
        "\(PoolFileKind(ext: entry.ext).label) · \(entry.sizeText) · \(time(entry.modified))"
    }

    private static func time(_ date: Date) -> String {
        let now = Date()
        let interval = now.timeIntervalSince(date)
        if interval < 60 { return PoolL("刚刚") }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return PoolL("昨天")
        }
        return date.formatted(.dateTime.month().day())
    }
}

/// 文本条目的复制按钮：只用图标，点击后短暂变成对勾。
struct PoolCopyIconButton: View {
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
                .foregroundStyle(copied ? Color.poolGreen : Color.poolInk2)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PoolL("复制"))
    }
}

/// 收发列表统一行高与分割线。
enum PoolRowMetrics {
    static let height: CGFloat = 76
    static let divider = Color.white.opacity(0.14)
    static let dividerHeight: CGFloat = 0.8
}

struct PoolWorkspaceFileRow: View {
    let entry: PoolEntry
    var showsDivider = true
    var onRetry: () -> Void = {}
    var onActions: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 11) {
            PoolFileIcon(ext: entry.ext)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Color.poolInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(PoolFileMetaText.line(for: entry))
                    .font(.system(size: 11))
                    .foregroundStyle(Color.poolInk3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 6)

            trailing
        }
        .padding(.horizontal, 2)
        .frame(height: PoolRowMetrics.height)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(PoolRowMetrics.divider)
                    .frame(height: PoolRowMetrics.dividerHeight)
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let onActions {
            Button(action: onActions) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.poolInk3)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PoolL("文件操作"))
        } else {
            switch entry.transfer {
            case .idle:
                Text(PoolL("待发送"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.poolInk3)
            case .sending(let progress):
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(Int(min(1, max(0, progress)) * 100))%")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(poolHex: 0xFF8A72))
                    ProgressView(value: min(1, max(0, progress)))
                        .progressViewStyle(.linear)
                        .tint(Color(poolHex: 0xFF8A72))
                        .frame(width: 64)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Color.poolAccent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            case .sent:
                HStack(spacing: 3) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                    Text(PoolL("已送达"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.poolGreen)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.poolGreen.opacity(0.10))
                .clipShape(Capsule())
            case .failed:
                Button(action: onRetry) {
                    Text(PoolL("重试"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.poolRed)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.poolRed.opacity(0.10))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 空态与提示

struct PoolEmptyState: View {
    let icon: String
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.poolInk3.opacity(0.45))
                .padding(.bottom, 14)
            Text(PoolL(title))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.poolInk2)
            Text(PoolL(detail))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.poolInk3)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 6)
                .padding(.horizontal, 24)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(PoolL(actionTitle))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.poolAccent)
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

struct PoolCaption: View {
    let text: String
    var body: some View {
        Text(PoolL(text))
            .font(.system(size: 11))
            .foregroundStyle(Color.poolInk3)
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Sheet 基础件

struct PoolGrabber: View {
    var body: some View {
        Capsule()
            .fill(Color.white.opacity(0.18))
            .frame(width: 36, height: 4)
            .padding(.top, 8)
            .padding(.bottom, 11)
    }
}

struct PoolSheetHeader: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(PoolL(title))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.poolInk)
            if let subtitle {
                Text(PoolL(subtitle))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.poolInk3)
                    .lineSpacing(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }
}

struct PoolSheetNote: View {
    let text: String

    var body: some View {
        Text(PoolL(text))
            .font(.system(size: 10.5))
            .foregroundStyle(Color.poolLabel)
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

struct PoolActionCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.poolSheetRow)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
    }
}

struct PoolActionRow: View {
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
                        .foregroundStyle(role == .danger ? Color.poolRed : Color(poolHex: 0x9A9AA2))
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(PoolL(title))
                        .font(.system(size: 14))
                        .foregroundStyle(role == .danger ? Color.poolRed : Color.poolInk)
                    if let subtitle {
                        Text(PoolL(subtitle))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.poolInk3)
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

struct PoolSheetButton: View {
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
                Text(PoolL(title))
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
        case .danger: return Color.poolRed
        case .ghost, .soft: return Color.poolInk2
        }
    }

    private var background: Color {
        switch style {
        case .primary: return Color.poolAccent
        case .danger: return Color.poolAccent.opacity(0.09)
        case .soft: return Color.poolSheetRow
        case .ghost: return .clear
        }
    }

    private var border: Color {
        switch style {
        case .primary: return Color.poolAccent
        case .danger: return Color.poolAccent.opacity(0.18)
        case .ghost: return Color.white.opacity(0.10)
        case .soft: return Color.white.opacity(0.08)
        }
    }
}

struct PoolSheetActions<Content: View>: View {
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

struct PoolExportSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PoolExportPicker(url: url) { dismiss() }
            .ignoresSafeArea()
    }
}

struct PoolExportPicker: UIViewControllerRepresentable {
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
