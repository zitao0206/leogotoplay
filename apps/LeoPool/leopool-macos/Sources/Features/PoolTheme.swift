import SwiftUI

/// 视觉规范。侧栏对齐 LeoCool：200 / 196 / 280。
enum PoolTheme {
    static let railWidth: CGFloat = 200
    static let treeWidth: CGFloat = 196
    static let inspectorWidth: CGFloat = 240
    static let rowHeight: CGFloat = 29
    static let headerHeight: CGFloat = 52

    /// #d9891f，深色下提亮到 #e6a03c。
    static let accent = Color(
        light: NSColor(srgbRed: 0.851, green: 0.537, blue: 0.122, alpha: 1),
        dark: NSColor(srgbRed: 0.902, green: 0.627, blue: 0.235, alpha: 1)
    )

    static let positive = Color(
        light: NSColor(srgbRed: 0.184, green: 0.620, blue: 0.267, alpha: 1),
        dark: NSColor(srgbRed: 0.290, green: 0.816, blue: 0.478, alpha: 1)
    )

    static let warning = Color(
        light: NSColor(srgbRed: 0.878, green: 0.565, blue: 0.165, alpha: 1),
        dark: NSColor(srgbRed: 0.941, green: 0.718, blue: 0.290, alpha: 1)
    )

    static let danger = Color(
        light: NSColor(srgbRed: 0.898, green: 0.282, blue: 0.302, alpha: 1),
        dark: NSColor(srgbRed: 1.0, green: 0.420, blue: 0.420, alpha: 1)
    )

    static let sidebarBackground = Color(nsColor: .controlBackgroundColor)
    static let inspectorBackground = Color(nsColor: .windowBackgroundColor)
    static let hairline = Color.primary.opacity(0.08)
    static let selectionFill = accent.opacity(0.13)
}

extension Color {
    /// 深浅色各给一个值，避免在 View 里散落 appearance 判断。
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

/// 一个圆点。状态只用颜色表达，且颜色永远配文字，不单靠颜色。
struct PoolDot: View {
    enum Tone {
        case online, warning, offline
    }

    var tone: Tone = .online
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }

    private var color: Color {
        switch tone {
        case .online: return PoolTheme.positive
        case .warning: return PoolTheme.warning
        case .offline: return Color.secondary.opacity(0.45)
        }
    }
}

/// 计数徽标。
struct PoolBadge: View {
    var count: Int
    var highlighted: Bool = false

    var body: some View {
        Text("\(count)")
            .font(.system(size: 11, weight: highlighted ? .semibold : .regular))
            .foregroundStyle(highlighted ? PoolTheme.accent : Color.secondary)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 17)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(highlighted ? PoolTheme.accent.opacity(0.16) : Color.secondary.opacity(0.14))
            )
    }
}

/// 小标签，用在设备页和检查器。
/// 手动置顶的标记：只画一枚图钉，说明这条排前面是用户钉的，不是碰巧在线。
struct PoolPinBadge: View {
    var body: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(PoolTheme.accent)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(PoolTheme.accent.opacity(0.13))
            )
            .fixedSize()
            .help("已置顶")
            .accessibilityLabel("已置顶")
    }
}

struct PoolTag: View {
    var text: String
    var tone: PoolDot.Tone = .online

    var body: some View {
        HStack(spacing: 4) {
            PoolDot(tone: tone, size: 6)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }
}
