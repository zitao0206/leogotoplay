import SwiftUI

/// 视觉规范。侧栏对齐 LeoCool：200 / 196 / 280。
enum PoolTheme {
    static let railWidth: CGFloat = 200
    static let treeWidth: CGFloat = 196
    static let inspectorWidth: CGFloat = 240
    static let rowHeight: CGFloat = 29
    static let headerHeight: CGFloat = 52

    /// LeoCool 同款珊瑚橙，标题/开关/图钉共用。
    static let accent = Color(
        light: NSColor(srgbRed: 1.0, green: 0.361, blue: 0.239, alpha: 1),
        dark: NSColor(srgbRed: 1.0, green: 0.361, blue: 0.239, alpha: 1)
    )

    static let positive = Color(
        light: NSColor(srgbRed: 0.239, green: 0.788, blue: 0.478, alpha: 1),
        dark: NSColor(srgbRed: 0.239, green: 0.788, blue: 0.478, alpha: 1)
    )

    static let warning = Color(
        light: NSColor(srgbRed: 1.0, green: 0.690, blue: 0.161, alpha: 1),
        dark: NSColor(srgbRed: 1.0, green: 0.690, blue: 0.161, alpha: 1)
    )

    static let danger = Color(
        light: NSColor(srgbRed: 1.0, green: 0.361, blue: 0.361, alpha: 1),
        dark: NSColor(srgbRed: 1.0, green: 0.361, blue: 0.361, alpha: 1)
    )

    // MARK: - 底色（对齐 LeoCool：近黑画布 + 一级/二级表面）

    /// #0D0D0E，LeoCool 画布色。
    static let canvas = Color(
        light: NSColor(srgbRed: 0.051, green: 0.051, blue: 0.055, alpha: 1),
        dark: NSColor(srgbRed: 0.051, green: 0.051, blue: 0.055, alpha: 1)
    )

    /// #141518，卡片 / 列表容器。
    static let surface = Color(
        light: NSColor(srgbRed: 0.078, green: 0.082, blue: 0.094, alpha: 1),
        dark: NSColor(srgbRed: 0.078, green: 0.082, blue: 0.094, alpha: 1)
    )

    /// #212228，需要再抬一层的卡（配对码、选中块）。
    static let surfaceElevated = Color(
        light: NSColor(srgbRed: 0.129, green: 0.133, blue: 0.157, alpha: 1),
        dark: NSColor(srgbRed: 0.129, green: 0.133, blue: 0.157, alpha: 1)
    )

    static let sidebarBackground = canvas
    /// 侧栏外的窗口底色：与 LeoCool 一致，和画布同色。
    static let windowBackdrop = Color(
        light: NSColor(srgbRed: 0.051, green: 0.051, blue: 0.055, alpha: 1),
        dark: NSColor(srgbRed: 0.051, green: 0.051, blue: 0.055, alpha: 1)
    )
    /// LeoCool 的侧栏细边框，1pt。
    static let sidebarBorder = Color.white.opacity(0.14)
    static let inspectorBackground = canvas
    static let hairline = Color.white.opacity(0.07)
    /// LeoCool 的选中是中性灰块，不用强调色铺满。
    static let selectionFill = Color.white.opacity(0.085)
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

/// 侧栏面板的圆角：右上、左下、右下保持 22pt，左上收小，
/// 给窗口左上角那三颗系统按钮留出完整的框内空间。
struct PoolRailShape: InsettableShape {
    var cornerRadius: CGFloat = 22
    var topLeadingRadius: CGFloat = 4
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> PoolRailShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let r = min(cornerRadius, min(box.width, box.height) / 2)
        let tl = min(topLeadingRadius, min(box.width, box.height) / 2)
        var path = Path()

        path.move(to: CGPoint(x: box.minX, y: box.minY + tl))
        path.addQuadCurve(
            to: CGPoint(x: box.minX + tl, y: box.minY),
            control: CGPoint(x: box.minX, y: box.minY)
        )
        path.addLine(to: CGPoint(x: box.maxX - r, y: box.minY))
        path.addQuadCurve(
            to: CGPoint(x: box.maxX, y: box.minY + r),
            control: CGPoint(x: box.maxX, y: box.minY)
        )
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: box.maxX - r, y: box.maxY),
            control: CGPoint(x: box.maxX, y: box.maxY)
        )
        path.addLine(to: CGPoint(x: box.minX + r, y: box.maxY))
        path.addQuadCurve(
            to: CGPoint(x: box.minX, y: box.maxY - r),
            control: CGPoint(x: box.minX, y: box.maxY)
        )
        path.addLine(to: CGPoint(x: box.minX, y: box.minY + tl))
        path.closeSubpath()
        return path
    }
}

/// 小标签，用在设备页和检查器。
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
