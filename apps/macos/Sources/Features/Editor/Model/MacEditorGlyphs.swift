import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

// MARK: - 编辑工具图标按钮

/// V2.5：工具栏图标按剪映的样子来 —— 只有图标、没有文字，悬停时淡淡一层底
struct MacToolIconButton: View {
    let title: String
    let icon: String
    let enabled: Bool
    var emphasized: Bool = false
    var symbolWeight: Font.Weight = .regular
    var symbolSize: CGFloat = 15
    var symbolOffsetY: CGFloat = 0
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: symbolSize, weight: symbolWeight))
                .offset(y: symbolOffsetY)
                .foregroundStyle(enabled ? Color.white.opacity(hovering ? 1 : (emphasized ? 0.95 : 0.82)) : Color.white.opacity(0.22))
                .frame(width: 34, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            hovering && enabled
                                ? Color.white.opacity(0.12)
                                : Color.white.opacity(emphasized ? 0.07 : 0)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.white.opacity(emphasized ? 0.12 : 0), lineWidth: 1)
                )
                .overlay(alignment: .top) {
                    if hovering && enabled {
                        MacHoverLabel(text: title)
                            .offset(y: -27)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.1), value: hovering)
        .accessibilityLabel(title)
    }
}

/// 鼠标落到工具按钮上时，图标上方即时浮出名称；替代系统延迟弹出的原生 tooltip
private struct MacHoverLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.92))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.black.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .fixedSize()
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

// MARK: - 自绘工具图标

/// V2.7.2：撤销 / 重置 / 分割 / 向左分割 / 向右分割 / 删除 六个图标全部按参考图自绘。
/// 26pt 设计栅格、方头粗线（主线条 3.0、垃圾桶 2.4），尺寸与形体对齐剪映那套图标：
/// - 撤销 / 重置 = 半圆回转箭头 + 顶端单根斜刺（不是双撇 chevron）
/// - 分割 = 两个短脚括号 `][`
/// - 向左 / 向右分割 = 一个括号 + 一列方块虚线（虚线侧为被裁掉的部分）
/// - 删除 = 满宽桶盖 + 顶部小提手 + 近满宽方形桶身
struct MacEditorGlyph: View {
    enum Kind {
        case undo
        case reset
        case split
        case keepLeft
        case keepRight
        case trash
    }

    let kind: Kind
    var tint: Color = .white

    private let design: CGFloat = 26

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / design

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * scale, y: y * scale)
            }

            /// 用折线拼半圆，避开 Path.addArc 在不同坐标系下的方向歧义
            func addArc(
                _ path: inout Path,
                center: CGPoint,
                radius: CGFloat,
                from startDeg: CGFloat,
                to endDeg: CGFloat,
                scale: CGFloat
            ) {
                let steps = 24
                let r = radius * scale
                for step in 1...steps {
                    let t = startDeg + (endDeg - startDeg) * CGFloat(step) / CGFloat(steps)
                    let rad = t * .pi / 180
                    path.addLine(to: CGPoint(x: center.x + r * cos(rad), y: center.y + r * sin(rad)))
                }
            }

            func stroke(_ path: Path, width: CGFloat, dash: [CGFloat]? = nil) {
                context.stroke(
                    path,
                    with: .color(tint),
                    style: StrokeStyle(
                        lineWidth: width * scale,
                        lineCap: dash == nil ? .square : .butt,
                        lineJoin: .miter,
                        dash: (dash ?? []).map { $0 * scale }
                    )
                )
            }

            var solid = Path()
            var dashed = Path()

            switch kind {
            case .undo:
                solid.move(to: point(2, 22.5))
                solid.addLine(to: point(17, 22.5))
                addArc(&solid, center: point(17, 14.5), radius: 8.0, from: 90, to: -90, scale: scale)
                solid.addLine(to: point(2, 6.5))
                solid.move(to: point(2, 6.5))
                solid.addLine(to: point(6, 1.5))
                stroke(solid, width: 3.4)

            case .reset:
                solid.move(to: point(24, 22.5))
                solid.addLine(to: point(9, 22.5))
                addArc(&solid, center: point(9, 14.5), radius: 8.0, from: 90, to: 270, scale: scale)
                solid.addLine(to: point(24, 6.5))
                solid.move(to: point(24, 6.5))
                solid.addLine(to: point(20, 1.5))
                stroke(solid, width: 3.4)

            case .split:
                // 左「]」右「[」，短脚
                solid.move(to: point(8, 0.6))
                solid.addLine(to: point(8, 25.4))
                solid.move(to: point(8, 1))
                solid.addLine(to: point(3.5, 1))
                solid.move(to: point(8, 25))
                solid.addLine(to: point(3.5, 25))

                solid.move(to: point(18, 0.6))
                solid.addLine(to: point(18, 25.4))
                solid.move(to: point(18, 1))
                solid.addLine(to: point(22.5, 1))
                solid.move(to: point(18, 25))
                solid.addLine(to: point(22.5, 25))
                stroke(solid, width: 3.4)

            case .keepLeft:
                // 保留左侧：左边括号「]」，右边虚线
                solid.move(to: point(9, 0.6))
                solid.addLine(to: point(9, 25.4))
                solid.move(to: point(9, 1))
                solid.addLine(to: point(4.5, 1))
                solid.move(to: point(9, 25))
                solid.addLine(to: point(4.5, 25))

                dashed.move(to: point(18.5, 1))
                dashed.addLine(to: point(18.5, 25))
                stroke(solid, width: 3.4)
                stroke(dashed, width: 3.4, dash: [3.0, 2.0])

            case .keepRight:
                // 保留右侧：左边虚线，右边括号「[」
                solid.move(to: point(17, 0.6))
                solid.addLine(to: point(17, 25.4))
                solid.move(to: point(17, 1))
                solid.addLine(to: point(21.5, 1))
                solid.move(to: point(17, 25))
                solid.addLine(to: point(21.5, 25))

                dashed.move(to: point(7.5, 1))
                dashed.addLine(to: point(7.5, 25))
                stroke(solid, width: 3.4)
                stroke(dashed, width: 3.4, dash: [3.0, 2.0])

            case .trash:
                // 满宽桶盖 + 中央小提手 + 近满宽方形桶身
                solid.move(to: point(1, 3.4))
                solid.addLine(to: point(25, 3.4))
                solid.move(to: point(13, 3.4))
                solid.addLine(to: point(13, 0.6))
                solid.move(to: point(4.5, 3.4))
                solid.addLine(to: point(4.5, 24.6))
                solid.addLine(to: point(21.5, 24.6))
                solid.addLine(to: point(21.5, 3.4))
                stroke(solid, width: 2.7)
            }
        }
        .frame(width: 22, height: 22)
    }
}
/// 自绘图标按钮：尺寸、悬停底色、禁用态与其它工具按钮完全一致
struct MacGlyphButton: View {
    let title: String
    let kind: MacEditorGlyph.Kind
    let enabled: Bool
    var emphasized: Bool = false
    let action: () -> Void

    @State private var hovering = false

    private var tint: Color {
        guard enabled else { return Color.white.opacity(0.30) }
        if hovering { return .white }
        return Color.white.opacity(emphasized ? 0.95 : 0.82)
    }

    var body: some View {
        Button(action: action) {
            MacEditorGlyph(kind: kind, tint: tint)
                .frame(width: 34, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            hovering && enabled
                                ? Color.white.opacity(0.12)
                                : Color.white.opacity(emphasized && enabled ? 0.07 : 0)
                        )
                )
                .overlay(alignment: .top) {
                    if hovering && enabled {
                        MacHoverLabel(text: title)
                            .offset(y: -27)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}
