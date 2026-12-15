import SwiftUI
import LeogotoPoolKit

// MARK: - 视觉

extension Color {
    static let poolAccent = Color(red: 0.851, green: 0.537, blue: 0.122)
    static let poolBg = Color(red: 0.980, green: 0.973, blue: 0.961)
    static let poolCard = Color.white
    static let poolInk = Color(red: 0.110, green: 0.102, blue: 0.090)
    static let poolInk2 = Color(red: 0.435, green: 0.416, blue: 0.384)
    static let poolInk3 = Color(red: 0.627, green: 0.604, blue: 0.565)
    static let poolGreen = Color(red: 0.290, green: 0.604, blue: 0.416)
    static let poolRed = Color(red: 0.788, green: 0.333, blue: 0.247)
    static let poolLine = Color(red: 0.780, green: 0.760, blue: 0.730).opacity(0.28)
}

struct PoolCard<Content: View>: View {
    var content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.poolCard)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.poolLine, lineWidth: 0.5)
            )
    }
}

// MARK: - 文件行

struct PoolFileRow: View {
    let entry: PoolEntry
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
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.poolLine, lineWidth: 0.5)
        )
    }

    private var thumb: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(iconColor.opacity(0.12))
            .frame(width: 42, height: 42)
            .overlay(
                Image(systemName: iconName)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(iconColor)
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
