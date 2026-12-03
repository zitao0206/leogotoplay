import AppKit
import CoreGraphics
import SwiftUI

extension MacTimelineView {
    // MARK: - 时间刻度尺

    /// 主刻度间隔：按「间距 ≈ 80pt」自动挑一档（0.1s ~ 1h）
    /// 主刻度间隔：不再死守 80pt，而是按「最长标签的实际像素宽度 + 间距」动态挑一档比例尺，
    /// 再小也保证两个标签之间留得下（V2.8.15：缩小到几小时量级时不再叠字）
    func majorTickInterval(pps: CGFloat) -> Double {
        let candidates: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 90, 120, 180, 300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400]
        let widest = max(labelWidth(tickLabel(duration, interval: 3600)), labelWidth("00:00"))
        let need = widest + 18
        var step = candidates.first { CGFloat($0) * max(pps, 0.0001) >= need } ?? candidates[candidates.count - 1]
        while CGFloat(step) * max(pps, 0.0001) < need { step *= 2 }
        return step
    }

    /// 9pt 等宽数字字体的实际宽度，用来判断标签挤不挤
    func labelWidth(_ text: String) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// 刻度标签：<1s 补一位小数；<1h 用 mm:ss；≥1h 用 h:mm:ss（`01:00:00` 这种，和参考图一致）
    func tickLabel(_ t: Double, interval: Double) -> String {
        if interval < 1 {
            // 先按「十分之一秒」整体取整，再做进位，避免 1.9999 → 「00:01.10」这种错误标签
            let tenths = Int((max(0, t) * 10).rounded())
            let minutes = tenths / 600
            let seconds = (tenths / 10) % 60
            return String(format: "%02d:%02d.%d", minutes, seconds, tenths % 10)
        }
        let total = Int(max(0, t).rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%02d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }

    /// 拖拽平移：按下时记住起点 offset，拖动时按位移反向推内容
    func panGesture(offset: CGFloat, maxOffset: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                if panBaseline == nil {
                    panBaseline = offset
                }
                let base = panBaseline ?? offset
                scrollOffset = min(max(0, base - value.translation.width), maxOffset)
            }
            .onEnded { _ in panBaseline = nil }
    }

    /// 单击定位：编辑区任何位置点一下，播放指针就跳到该 x 对应的时间（同样取消片段选中）
    func seekTap(offset: CGFloat, inset: CGFloat) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                onDeselect()
                onSeek(Double(max(0, value.location.x + offset - inset)) / pixelsPerSecond)
            }
    }

    /// 刻度尺、轨道空白、上下空白带：点一下先取消所有片段的选中态，再定位播放头；
    /// 只有点在片段本身上才会重新选中（片段用的是 SpatialTapGesture，不走这里）
    func seekGesture(offset: CGFloat, inset: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                onDeselect()
                onSeek(Double(max(0, value.location.x + offset - inset)) / pixelsPerSecond)
            }
    }

    func ruler(width: CGFloat, offset: CGFloat, inset ins: CGFloat) -> some View {
        Canvas { ctx, size in
            let interval = majorTickInterval(pps: pps)
            // 次刻度：分钟以上按 4 等分（15 分钟一格），秒级按 5 等分；太密就不画，免得变成一片灰
            let minorCount = interval >= 60 ? 4 : 5
            let minorStep = interval / Double(minorCount)
            let drawMinor = CGFloat(minorStep) * pps >= 9

            // 只画可视窗口内的刻度（时间轴可能宽达几十万 pt）
            let startT = max(0, ((Double(offset - ins) / ppsD) / interval).rounded(.down) * interval)
            let endT = (Double(offset + width - ins) / ppsD) + interval

            var t = startT
            while t <= endT {
                let x = ins + CGFloat(t) * pps - offset
                let time = t

                if drawMinor, time > 0.0001, time <= duration {
                    // 次刻度
                    for i in 1..<minorCount {
                        let minorTime = time + Double(i) * minorStep
                        guard minorTime <= duration else { continue }
                        let mx = x + CGFloat(Double(i) * minorStep) * pps
                        var minor = Path()
                        minor.move(to: CGPoint(x: mx, y: size.height))
                        minor.addLine(to: CGPoint(x: mx, y: size.height - 5))
                        ctx.stroke(minor, with: .color(.white.opacity(0.22)), lineWidth: 1)
                    }
                }

                if time <= duration + 0.0001 {
                    // 主刻度 + 时间标签
                    var major = Path()
                    major.move(to: CGPoint(x: x, y: size.height))
                    major.addLine(to: CGPoint(x: x, y: size.height - 10))
                    ctx.stroke(major, with: .color(.white.opacity(0.45)), lineWidth: 1)

                    let label = Text(tickLabel(time, interval: interval))
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundColor(.white.opacity(0.55))
                    ctx.draw(label, at: CGPoint(x: x + 3, y: 3), anchor: .topLeading)
                }

                t += interval
            }
        }
    }
}
