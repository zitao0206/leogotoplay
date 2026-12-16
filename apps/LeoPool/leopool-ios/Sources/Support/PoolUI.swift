import SwiftUI
import UIKit
import LeogotoPoolKit

// MARK: - 视觉

/// 与 LeoCool 共用同一套深色视觉：炭黑画布、浮起卡片、珊瑚橙主色。
enum PoolTheme {
    static let accent = Color(poolHex: 0xFF5C3D)
    static let accentSecondary = Color(poolHex: 0xFF9A6B)
    static let canvas = Color(poolHex: 0x0F0F11)
    static let surface = Color(poolHex: 0x1A1B20)
    static let surfaceElevated = Color(poolHex: 0x212228)
    static let stroke = Color.white.opacity(0.07)
    static let textPrimary = Color(poolHex: 0xF5F5F7)
    static let textSecondary = Color(poolHex: 0xB1B1B8)
    static let textTertiary = Color(poolHex: 0x7C7C85)

    /// 系统导航栏 / 列表底色也拉齐到画布色，避免深色页面顶部泛灰。
    static func configureUIKitAppearance() {
        let canvas = UIColor(canvas)
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = canvas
        nav.shadowColor = UIColor.white.withAlphaComponent(0.06)
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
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
    static let poolCardElevated = PoolTheme.surfaceElevated
    static let poolInk = PoolTheme.textPrimary
    static let poolInk2 = PoolTheme.textSecondary
    static let poolInk3 = PoolTheme.textTertiary
    static let poolGreen = Color(poolHex: 0x4CC38A)
    static let poolRed = Color(poolHex: 0xFF6B6B)
    static let poolLine = PoolTheme.stroke
}

struct PoolCard<Content: View>: View {
    var content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.poolCard)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.poolLine, lineWidth: 0.5)
            )
    }
}

// MARK: - 文件行

struct PoolFileRow: View {
    let entry: PoolEntry
    /// 真文件位置，用来画图片/视频首帧。
    var url: URL? = nil
    var onRetry: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                thumb

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.poolInk)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(metaLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.poolInk3)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 8)

                statusView
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            if case .sending(let progress) = entry.transfer {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Color.clear
                        Color.poolAccent
                            .frame(width: max(0, min(1, progress)) * geo.size.width)
                    }
                }
                .frame(height: 2.5)
            }
        }
        .background(Color.poolCard)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.poolLine, lineWidth: 0.5)
        )
    }

    private var thumb: some View {
        PoolFileThumbnail(
            url: url,
            fallbackIcon: iconName,
            fallbackColor: iconColor,
            size: CGSize(width: 42, height: 42),
            cornerRadius: 9
        )
    }

    private var iconName: String {
        switch entry.ext {
        case "jpg", "jpeg", "png", "heic", "gif", "webp":
            return "photo"
        case "mp3", "m4a", "wav", "aiff", "flac":
            return "waveform"
        case "mp4", "mov", "m4v", "mkv", "avi":
            return "play.rectangle"
        case "pdf", "doc", "docx", "md", "txt", "rtf", "pages", "key", "numbers":
            return "doc.text"
        default:
            return "shippingbox"
        }
    }

    private var iconColor: Color {
        switch entry.ext {
        case "jpg", "jpeg", "png", "heic", "gif", "webp":
            return Color(red: 0.52, green: 0.39, blue: 0.75)
        case "mp3", "m4a", "wav", "aiff", "flac", "mp4", "mov", "m4v", "mkv", "avi":
            return Color(red: 0.20, green: 0.52, blue: 0.72)
        case "pdf", "doc", "docx", "md", "txt", "rtf", "pages", "key", "numbers":
            return Color(red: 0.55, green: 0.42, blue: 0.22)
        default:
            return Color.poolInk2
        }
    }

    private var metaLine: String {
        "\(entry.ext.uppercased()) · \(entry.sizeText)"
    }

    @ViewBuilder
    private var statusView: some View {
        if entry.kind == .accept {
            EmptyView()
        } else {
            switch entry.transfer {
            case .idle:
                Text("待发送")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.poolInk3)
            case .sending(let progress):
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.poolAccent)
            case .sent:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                    Text("已发送")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Color.poolGreen)
            case .failed:
                Button(action: onRetry) {
                    Text("重试")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.poolRed)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.poolRed.opacity(0.10))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 小组件

struct PoolSectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.poolInk3)
            .textCase(nil)
            .padding(.leading, 4)
    }
}

struct PoolPill: View {
    let text: String
    var color: Color = .poolAccent
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}

struct PoolEmptyHint: View {
    let icon: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Color.poolInk3)
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.poolInk2)
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(Color.poolInk3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }
}
