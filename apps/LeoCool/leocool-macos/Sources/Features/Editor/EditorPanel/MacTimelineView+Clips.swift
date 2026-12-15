import AppKit
import CoreGraphics
import SwiftUI

extension MacTimelineView {
    // MARK: - 轨道

    func track(width: CGFloat, offset: CGFloat, inset ins: CGFloat, visibleRange: ClosedRange<Double>) -> some View {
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

    func clipRow(visibleRange: ClosedRange<Double>, offset: CGFloat, inset ins: CGFloat) -> some View {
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
    func gapBefore(_ index: Int) -> CGFloat {
        guard index > 0, index < clips.count else { return 0 }
        let prev = clips[index - 1]
        let cur = clips[index]
        if let gid = cur.groupID, gid == prev.groupID { return 0 }
        if let a = prev.sourceID, let b = cur.sourceID, a == b, abs(prev.end - cur.start) < 0.02 { return cutGap }
        return clipGap
    }

    /// 组内序号（「段 k/n」），不在组里就返回 nil
    func groupSlot(_ index: Int) -> (slot: Int, total: Int)? {
        guard let gid = clips[index].groupID else { return nil }
        let members = clips.filter { $0.groupID == gid }
        guard members.count > 1, let slot = members.firstIndex(where: { $0.id == clips[index].id }) else { return nil }
        return (slot + 1, members.count)
    }

    /// 每个片段在时间轴上的起点（按先后顺次累加时长；素材入点 clip.start 只用于取帧）
    func timelineStarts() -> [Double] {
        var out: [Double] = []
        var cursor = 0.0
        for clip in clips {
            out.append(cursor)
            cursor += clip.outputDuration
        }
        return out
    }

    /// 片段角标只保留时长与倍速，不再标「片段 i / 段 k/n」
    func label(for index: Int, clip: MacClip) -> String {
        let speed = abs(clip.rate - 1) > 0.001 ? " · \(MacEditorModel.speedLabel(clip.rate))" : ""
        return clip.outputDuration.timecode + speed
    }

    func clipBlock(
        _ clip: MacClip,
        index: Int,
        timelineStart: Double,
        visibleRange: ClosedRange<Double>,
        offset: CGFloat,
        inset ins: CGFloat,
        leadingGap: CGFloat
    ) -> some View {
        // 缝宽从片段宽度里扣：外层再补上这段的缝，第 i 段的左边缘仍精确落在时间点上
        let width = max(CGFloat(clip.outputDuration) * pps - leadingGap, 6)
        let selected = index == selectedIndex
        let drawWidth = max(width, 4)

        return ZStack(alignment: .topLeading) {
            // 缺源：胶片位没有帧可取，整条换成「媒体丢失」暗红条（剪映同款）
            if let sourceID = clip.sourceID, audioSourceIDs.contains(sourceID) {
                audioStrip(width: drawWidth)
            } else if let sourceID = clip.sourceID, missingSourceIDs.contains(sourceID) {
                MacMissingMedia(size: .compact)
                    .frame(width: drawWidth, height: trackHeight, alignment: .topLeading)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                filmstrip(for: clip, timelineStart: timelineStart, visibleRange: visibleRange)
                    .frame(width: drawWidth, height: trackHeight, alignment: .topLeading)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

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
        // 悬停在片段上时不清选中；只有点到片段以外的区域才取消
        .onHover { inside in
            onHoverClip(inside)
        }
        .help(T("拖动可调整这段在时间轴上的顺序"))
    }

    /// 音频片段：没有画面可截，画一条黑底 + 音符，既不误导也不像加载失败
    func audioStrip(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(Color(white: 0.12))
            Canvas { context, size in
                let spacing: CGFloat = 26
                let point = CGPoint(x: 0, y: size.height / 2)
                var x: CGFloat = 13
                let symbol = context.resolve(Image(systemName: "music.note"))
                while x < size.width - 6 {
                    context.draw(symbol, at: CGPoint(x: x, y: point.y), anchor: .center)
                    x += spacing
                }
            }
            .foregroundStyle(Color.white.opacity(0.32))
        }
        .frame(width: width, height: trackHeight, alignment: .topLeading)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
