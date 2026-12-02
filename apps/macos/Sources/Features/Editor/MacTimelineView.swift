import AppKit
import CoreGraphics
import SwiftUI

/// 剪映 / App 风格的时间轴（V2.7.6）：
/// - 刻度尺固定贴顶（挨着上方工具区），轨道在剩余空间居中后再整体上移 50pt，拖动条贴底；
/// - 播放指针从刻度尺顶贯穿到拖动条上沿；
/// - 缩略图全部为正方形（边长 = 轨道高度），一张图正好占「一个间隔」的宽度，胶片严丝合缝；
/// - 缩放由缩略图间隔驱动（默认 t/8＝整段 8 张，放大分母 ×1.5，最小 1/30s，缩小 ×2 → t/4、t/2），
///   按钮走档位、捏合走连续，都以播放头为锚点；
/// - 编辑区可滑动时间轴：轨道上方的空白带支持鼠标拖拽平移，面板内任意位置的横向滚动 / 两指滑动也能平移。
struct MacTimelineView: View {
    let clips: [MacClip]
    /// 缩略图缓存：key = 片段 id + 槽位序号（多素材时间轴同一秒可能来自不同素材）
    let frames: [MacFilmKey: CGImage]
    /// 当前缩略图间隔（秒），由缩放档位决定的「全局尺度」，只用于每秒像素与刻度
    let thumbnailInterval: Double
    let selectedIndex: Int?
    let outputDuration: Double
    let currentTime: Double
    let pixelsPerSecond: Double
    @Binding var scrollOffset: CGFloat
    /// 空白处定位：不选中任何片段
    let onSeek: (Double) -> Void
    /// 点在片段上定位：同时把这一段选中
    let onSelectClip: (Double) -> Void
    /// 缩放（捏合手势），参数为新的缩略图间隔（已按区间夹好）
    let onSetThumbnailInterval: (Double) -> Void
    /// 上报可视宽度，供模型计算缩放下限
    let onViewportChange: (CGFloat) -> Void
    /// 点轨道外的空白带（不是刻度尺、也不是片段）时取消选中
    let onDeselect: () -> Void
    /// 拖放载荷（"mat:…" 素材 / "clip:…" 片段）落到时间轴上的 x（视图内坐标）
    let onDropPayload: (String, CGFloat) -> Void

    private let trackHeight: CGFloat = CGFloat(MacEditorModel.thumbnailSide)
    /// 左侧不留余量：时间轴起点永远贴住面板左边（滑杆拖到最左、内容不足一屏都不出现空白）
    static let leadingInset: CGFloat = 0
    /// 右侧留 100pt 余量：滚到最右时末帧后面还有些空间，播放指针贴末尾也不会被裁
    static let trailingInset: CGFloat = 100
    /// V2.7.17：片段之间留缝（V2.7.20 起 3pt）。缝宽从每个片段自己的宽度里扣，而不是加到后面去，
    /// 所以第 i 段左边缘仍等于「前面所有时长 × pps」，播放指针、刻度尺不会随段数往后漂。
    private let clipGap: CGFloat = 3
    /// 同一素材被 Cut 切开的两段之间只留 2px：看得出是两段，又不让缩略图明显错位
    private let cutGap: CGFloat = 2
    private let rulerHeight: CGFloat = 26
    /// 底部拖动条区域总高（6 间距 + 10 条 + 2 底边距）
    private let bottomBarSpace: CGFloat = 18


    private var pps: CGFloat { CGFloat(pixelsPerSecond) }
    private var ppsD: Double { pixelsPerSecond }
    private var duration: Double { max(outputDuration, 0) }

    /// 内容轨道的净宽（不含两侧余量）
    private func trackWidth(pps: CGFloat) -> CGFloat {
        max(CGFloat(duration) * pps, 1)
    }

    /// 内容 x=0 的落点：左端 0，时间轴 00:00 就贴在面板左边
    private func inset(for width: CGFloat, pps: CGFloat) -> CGFloat { Self.leadingInset }

    private func contentWidth(for width: CGFloat, pps: CGFloat) -> CGFloat {
        trackWidth(pps: pps) + Self.leadingInset + Self.trailingInset
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let maxOffset = max(0, contentWidth(for: width, pps: pps) - width)
            let offset = min(max(0, scrollOffset), maxOffset)
            let ins = inset(for: width, pps: pps)

            // V2.7.5：刻度尺固定贴顶（挨着上方工具区），轨道在剩余空间居中后再整体上移 50pt，拖动条贴底
            let rulerTop: CGFloat = 4
            let available = max(geo.size.height - rulerTop - rulerHeight - bottomBarSpace, 0)
            let trackTopGap = max(6, (available - trackHeight - 8) / 2 - 50)

            // 可视窗口对应的时间范围，缩略图只渲染这段内的槽位
            // V2.8.11：夹一次，保证 ClosedRange 一定合法（pps 未就绪或位移为负时不会构造出倒置区间）
            let visibleStart = max(0, Double(offset - ins) / max(ppsD, 0.0001))
            let visibleEnd = max(visibleStart, Double(offset + width - ins) / max(ppsD, 0.0001))

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ruler(width: width, offset: offset, inset: ins)
                        .frame(height: rulerHeight)
                        .padding(.top, rulerTop)
                        .contentShape(Rectangle())
                        .gesture(seekGesture(offset: offset, inset: ins))

                    // V2.7.6：轨道上方的空白带可以直接拖拽平移时间轴
                    Color.clear.frame(height: trackTopGap)
                        .contentShape(Rectangle())
                        .simultaneousGesture(seekTap(offset: offset, inset: ins))
                        .gesture(panGesture(offset: offset, maxOffset: maxOffset))
                        .onHover { inside in
                            if inside {
                                NSCursor.openHand.push()
                            } else {
                                NSCursor.pop()
                            }
                        }

                    track(width: width, offset: offset, inset: ins,
                          visibleRange: visibleStart...visibleEnd)
                        .frame(height: trackHeight + 8)

                    // 轨道下方到拖动条之间的空白也能拖拽平移
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .frame(minHeight: 6)
                        .contentShape(Rectangle())
                        .simultaneousGesture(seekTap(offset: offset, inset: ins))
                        .gesture(panGesture(offset: offset, maxOffset: maxOffset))
                        .onHover { inside in
                            if inside {
                                NSCursor.openHand.push()
                            } else {
                                NSCursor.pop()
                            }
                        }

                    scrollBar(width: width, maxOffset: maxOffset, offset: offset)
                        .padding(.bottom, 2)
                }

                // 播放指针：顶部小圆帽 + 通长指针，从刻度尺顶贯穿到拖动条上沿
                playhead
                    .frame(height: max(geo.size.height - bottomBarSpace - rulerTop, 20), alignment: .top)
                    .offset(x: ins + CGFloat(currentTime) * pps - 5 - offset, y: rulerTop)
            }
            .frame(width: width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .gesture(
                // 捏合（触控板双指开合）连续缩放，锚点固定在播放指针
                MagnificationGesture()
                    .onChanged { value in
                        let base = magnifyBaseline ?? 1
                        let delta = Double(value / base)
                        magnifyBaseline = value
                        guard delta != 1 else { return }
                        applyZoom(multiplying: delta)
                    }
                    .onEnded { _ in magnifyBaseline = nil }
            )
            .background(
                // V2.7.6：面板内任意位置的横向滚动 / 两指滑动都能平移时间轴
                ScrollWheelPanReader { delta in
                    scrollOffset = min(max(0, offset - delta), maxOffset)
                }
            )
            .onAppear {
                onViewportChange(width)
                // 默认停在最左：片段起点贴住面板左边（只夹一次范围）
                if !didInitialScroll {
                    didInitialScroll = true
                    scrollOffset = min(max(0, scrollOffset), maxOffset)
                }
            }
            .onChange(of: geo.size.width) { newWidth in
                onViewportChange(newWidth)
                scrollOffset = min(max(0, scrollOffset), maxOffset)
            }
            .onChange(of: outputDuration) { _ in
                // V2.7.13：切割 / 删除 / 撤销后只把偏移夹回新范围，不再强行拉回 100
                // （之前每次时长变化都会把时间轴「顶」到最左边，正在看的位置全丢）
                scrollOffset = min(max(0, scrollOffset), maxOffset)
            }
            .onChange(of: pixelsPerSecond) { _ in
                // 按钮缩放和捏合缩放都会改每像素时长，把偏移夹进新内容宽度，避免停在空白区
                scrollOffset = min(max(0, scrollOffset), maxOffset)
            }
            .onChange(of: maxOffset) { _ in
                // 时长 / 档位 / 窗口宽度任何一个变了都会重算可滚范围，状态里的旧偏移跟着夹一遍
                scrollOffset = min(max(0, scrollOffset), maxOffset)
            }
        }
    }

    @State private var magnifyBaseline: CGFloat?
    @State private var panBaseline: CGFloat?
    @State private var didInitialScroll = false

    // MARK: - 缩放

    /// 以时间轴 00:00 为锚点缩放：左边保持不动，偏移由 `.onChange(of: pixelsPerSecond)` 统一夹回新范围
    private func applyZoom(multiplying factor: Double) {
        guard factor > 0, factor.isFinite else { return }
        // 放大 = 间隔变小（分母 ×1.5）；缩小 = 间隔变大（×2）；下限 1/30s，上限由模型按 t/4 夹住
        let newInterval = max(thumbnailInterval / factor, MacEditorModel.minThumbnailInterval)
        guard abs(newInterval - thumbnailInterval) > 1e-9 else { return }
        onSetThumbnailInterval(newInterval)
    }

    // MARK: - 时间刻度尺

    /// 主刻度间隔：按「间距 ≈ 80pt」自动挑一档（0.1s ~ 1h）
    /// 主刻度间隔：不再死守 80pt，而是按「最长标签的实际像素宽度 + 间距」动态挑一档比例尺，
    /// 再小也保证两个标签之间留得下（V2.8.15：缩小到几小时量级时不再叠字）
    private func majorTickInterval(pps: CGFloat) -> Double {
        let candidates: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 90, 120, 180, 300, 600, 900, 1800, 3600, 7200, 10800, 21600, 43200, 86400]
        let widest = max(labelWidth(tickLabel(duration, interval: 3600)), labelWidth("00:00"))
        let need = widest + 18
        var step = candidates.first { CGFloat($0) * max(pps, 0.0001) >= need } ?? candidates[candidates.count - 1]
        while CGFloat(step) * max(pps, 0.0001) < need { step *= 2 }
        return step
    }

    /// 9pt 等宽数字字体的实际宽度，用来判断标签挤不挤
    private func labelWidth(_ text: String) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        return (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// 刻度标签：<1s 补一位小数；<1h 用 mm:ss；≥1h 用 h:mm:ss（`01:00:00` 这种，和参考图一致）
    private func tickLabel(_ t: Double, interval: Double) -> String {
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
    private func panGesture(offset: CGFloat, maxOffset: CGFloat) -> some Gesture {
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
    private func seekTap(offset: CGFloat, inset: CGFloat) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                onDeselect()
                onSeek(Double(max(0, value.location.x + offset - inset)) / pixelsPerSecond)
            }
    }

    /// 刻度尺、轨道空白、上下空白带：点一下先取消所有片段的选中态，再定位播放头；
    /// 只有点在片段本身上才会重新选中（片段用的是 SpatialTapGesture，不走这里）
    private func seekGesture(offset: CGFloat, inset: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                onDeselect()
                onSeek(Double(max(0, value.location.x + offset - inset)) / pixelsPerSecond)
            }
    }

    private func ruler(width: CGFloat, offset: CGFloat, inset ins: CGFloat) -> some View {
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

    // MARK: - 轨道

    private func track(width: CGFloat, offset: CGFloat, inset ins: CGFloat, visibleRange: ClosedRange<Double>) -> some View {
        // V2.7.13：手势装在没有 offset 的透明层上，坐标空间永远是 0…width，
        // 直接叠在位移过的片段行上算「x + 偏移 - 余量」，滚动后也不会点哪跳哪
        ZStack(alignment: .topLeading) {
            // 空白区域：点一下定位播放头
            Color.clear
                .contentShape(Rectangle())
                .gesture(seekGesture(offset: offset, inset: ins))

            // 片段在上层：既能点（定位播放头），也能拖（调整顺序）
            clipRow(visibleRange: visibleRange, offset: offset, inset: ins)
                .padding(.top, 8)
                .offset(x: ins - offset)
        }
        .frame(width: width, height: trackHeight + 8, alignment: .topLeading)
        .clipped()
        .onDrop(of: ["public.text"], delegate: MacTimelineDropDelegate(onPayload: onDropPayload))
    }

    private func clipRow(visibleRange: ClosedRange<Double>, offset: CGFloat, inset ins: CGFloat) -> some View {
        let starts = timelineStarts()
        // V2.8.9：同一次拖入的一组素材组内不留缝（连成一条「一个视频」），组与组之间仍是 clipGap
        return HStack(spacing: 0) {
            ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                clipBlock(
                    clip,
                    index: index,
                    timelineStart: starts[index],
                    visibleRange: visibleRange,
                    offset: offset,
                    inset: ins,
                    leadingGap: gapBefore(index)
                )
            }
        }
        .frame(height: trackHeight, alignment: .topLeading)
    }

    /// 这一段左边的缝：组内相邻为 0；同一素材被切开的接口（首尾正好相接）留 cutGap（2px），
    /// 其余 clipGap
    private func gapBefore(_ index: Int) -> CGFloat {
        guard index > 0, index < clips.count else { return 0 }
        let prev = clips[index - 1]
        let cur = clips[index]
        if let gid = cur.groupID, gid == prev.groupID { return 0 }
        if let a = prev.sourceID, let b = cur.sourceID, a == b, abs(prev.end - cur.start) < 0.02 { return cutGap }
        return clipGap
    }

    /// 组内序号（「段 k/n」），不在组里就返回 nil
    private func groupSlot(_ index: Int) -> (slot: Int, total: Int)? {
        guard let gid = clips[index].groupID else { return nil }
        let members = clips.filter { $0.groupID == gid }
        guard members.count > 1, let slot = members.firstIndex(where: { $0.id == clips[index].id }) else { return nil }
        return (slot + 1, members.count)
    }

    /// 每个片段在时间轴上的起点（按先后顺次累加时长；素材入点 clip.start 只用于取帧）
    private func timelineStarts() -> [Double] {
        var out: [Double] = []
        var cursor = 0.0
        for clip in clips {
            out.append(cursor)
            cursor += clip.duration
        }
        return out
    }

    /// 片段角标文案：组内标「段 k/n」，独立片段仍是「片段 i」
    private func label(for index: Int, clip: MacClip) -> String {
        if let g = groupSlot(index) {
            return T("段 {1}/{2} · {3}", g.slot, g.total, clip.duration.timecode)
        }
        return T("片段 {1} · {2}", index + 1, clip.duration.timecode)
    }

    private func clipBlock(
        _ clip: MacClip,
        index: Int,
        timelineStart: Double,
        visibleRange: ClosedRange<Double>,
        offset: CGFloat,
        inset ins: CGFloat,
        leadingGap: CGFloat
    ) -> some View {
        // 缝宽从片段宽度里扣：外层再补上这段的缝，第 i 段的左边缘仍精确落在时间点上
        let width = max(CGFloat(clip.duration) * pps - leadingGap, 6)
        let selected = index == selectedIndex
        let drawWidth = max(width, 4)

        return ZStack(alignment: .topLeading) {
            filmstrip(for: clip, timelineStart: timelineStart, visibleRange: visibleRange)
                .frame(width: drawWidth, height: trackHeight, alignment: .topLeading)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            // 未选中：细白框；选中：白色粗框（和 App 的选中框一致）
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(
                    selected ? Color.white : Color.white.opacity(0.18),
                    lineWidth: selected ? 3 : 1
                )

            if drawWidth > 64 {
                Text(label(for: index, clip: clip))
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.45), in: Capsule())
                    .padding(.leading, 7)
                    .padding(.top, 5)
            }
        }
        .frame(width: drawWidth, height: trackHeight, alignment: .topLeading)
        .padding(.leading, leadingGap)
        .contentShape(Rectangle())
        // 拖这一段可以换顺序（落点由时间轴统一算插入位置）
        .onDrag {
            NSItemProvider(object: "clip:\(clip.id.uuidString)" as NSString)
        }
        // 点在片段上照样定位播放头
        .simultaneousGesture(
            SpatialTapGesture()
                .onEnded { value in
                    onSelectClip(timelineStart + Double(max(0, value.location.x)) / pixelsPerSecond)
                }
        )
        .help(T("拖动可调整这段在时间轴上的顺序"))
    }

    // MARK: - 逐帧胶片（V2.7.16：整条胶片按「素材时间 → 像素」绝对定位，切割只是换个裁剪窗口）

    /// 缩略图按「每 thumbnailInterval 秒一张」取帧，槽位 k 覆盖素材时间 [k·interval, (k+1)·interval)。
    /// 一段胶片就是同一条「素材尺」的一段裁剪：槽位 x = (k·interval − clip.start) · pps，
    /// 槽宽恰好 interval·pps（= 一张正方形边长），所以两个片段共用同一套槽位、边界像素严丝合缝，
    /// 切割后右侧片段只是从更靠后的裁剪窗口开始，不会重复也不会跳帧。
    /// 只建可视窗口内（±1 个槽位）的那几十个视图。
    private func filmstrip(for clip: MacClip, timelineStart: Double, visibleRange: ClosedRange<Double>) -> some View {
        // V2.8.14：所有段共用同一个间隔（第一次拖入的视频 t1 → t1/8，其它段按 t2/(t1/8) 出张数）
        let step = max(thumbnailInterval, 1.0 / 30)
        let width = max(CGFloat(clip.duration) * pps, 4)
        let slotWidth = CGFloat(step) * pps
        let token = MacFilmKey.token(step)

        // 槽位按「素材时间」绝对编号（第 k 格 = k·step 秒），与片段起点无关：
        // 同一条素材切成两段后共用同一条刻度，刀口处只是把缩略图切断，不会重新起一格
        let ownFirst = max(0, Int(floor(clip.start / step + 1e-9)))
        let ownLast = max(ownFirst, Int(ceil(clip.end / step - 1e-9)) - 1)

        // 可视窗口先夹回本段自己的区间，再夹索引，保证 renderFirst < renderLast（绝不构造倒置区间）
        let localStart = max(0, visibleRange.lowerBound - timelineStart)
        let localEnd = min(clip.duration, max(localStart, visibleRange.upperBound - timelineStart))
        let renderFirst = max(ownFirst, Int(floor((clip.start + localStart) / step)) - 1)
        let renderLast = max(renderFirst + 1, min(ownLast + 1, Int(ceil((clip.start + localEnd) / step)) + 1))

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.white.opacity(0.08))

            ForEach(renderFirst..<renderLast, id: \.self) { slot in
                ZStack {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                    if let image = frames[MacFilmKey(clipID: clip.id, slot: slot, step: token)] {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: slotWidth, height: trackHeight)
                .clipped()
                // 槽位 x 由「素材时间 → 像素」算出来，首格压在片段左边（负偏移）时被外层裁掉
                .offset(x: CGFloat(Double(slot) * step - clip.start) * pps)
            }
        }
        // 必须 topLeading：默认居中对齐会在「只渲染了一部分槽位」时把胶片整体挪位
        .frame(width: width, height: trackHeight, alignment: .topLeading)
        .clipped()
    }

    // MARK: - 横向滑杆

    private func scrollBar(width: CGFloat, maxOffset: CGFloat, offset: CGFloat) -> some View {
        let content = contentWidth(for: width, pps: pps)
        let visibleRatio = content > 0 ? min(1, width / content) : 1
        let thumbWidth = max(44, width * visibleRatio)
        let travel = max(width - thumbWidth, 1)
        let ratio = maxOffset > 0 ? min(max(offset / maxOffset, 0), 1) : 0

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.10))
                .frame(height: 8)

            Capsule()
                .fill(Color.white.opacity(0.42))
                .frame(width: thumbWidth, height: 8)
                .offset(x: travel * ratio)
                .allowsHitTesting(false)

            // V2.7.13：拖拽落点按整条滑杆算。之前手势挂在偏移过的滑块上，
            // 拿到的 location 是滑块内部坐标（0…44），一按就跳到最左且几乎拖不动。
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let location = min(max(0, value.location.x - thumbWidth / 2), travel)
                            scrollOffset = (location / travel) * maxOffset
                        }
                )
                .onHover { inside in
                    if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
                }
        }
        .frame(height: 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 播放指针

    /// 顶部小圆帽 + 通长指针，从刻度尺顶贯穿到拖动条上沿
    private var playhead: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.white)
                .frame(width: 10, height: 7)
            Rectangle()
                .fill(Color.white)
                .frame(width: 2)
        }
        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
        .allowsHitTesting(false)
    }
}

// MARK: - 横向滚动平移（V2.7.6）

/// 装一个「命中测试返回 nil」的透明 NSView 做本地事件监听：
/// 不抢点击（时间轴的点选 / 拖拽照旧），只在光标落在时间轴面板内时消费横向滚动，
/// 把触控板两指左右滑、鼠标左右滚、Shift + 竖滚 都换算成时间轴的横向平移。
private struct ScrollWheelPanReader: NSViewRepresentable {
    let onPan: (CGFloat) -> Void

    func makeNSView(context: Context) -> NSView {
        PanCatcher(onPan: onPan)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? PanCatcher)?.onPan = onPan
    }

    final class PanCatcher: NSView {
        var onPan: (CGFloat) -> Void
        private var monitor: Any?

        init(onPan: @escaping (CGFloat) -> Void) {
            self.onPan = onPan
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                    guard let self, let window = self.window, event.window === window else { return event }
                    let point = self.convert(event.locationInWindow, from: nil)
                    guard self.bounds.contains(point) else { return event }

                    var delta = event.scrollingDeltaX
                    if abs(delta) < 0.5, event.modifierFlags.contains(.shift) {
                        delta = event.scrollingDeltaY
                    }
                    guard abs(delta) > 0.5 else { return event }
                    self.onPan(delta)
                    return nil
                }
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}


// MARK: - 时间轴拖放（V2.8.6：素材拖进来上轨道，片段拖动能换顺序）

/// 读拖放载荷并把落点 x 交给上层：素材按顺序追加，片段按 x 算插入位置
private struct MacTimelineDropDelegate: DropDelegate {
    let onPayload: (String, CGFloat) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: ["public.text"])
    }

    func performDrop(info: DropInfo) -> Bool {
        let location = info.location
        let providers = info.itemProviders(for: ["public.text"])
        guard !providers.isEmpty else { return false }
        for provider in providers {
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = object as? NSString else { return }
                let text = payload as String
                Task { @MainActor in
                    onPayload(text, location.x)
                }
            }
        }
        return true
    }
}
