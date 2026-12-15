import AppKit
import CoreGraphics
import SwiftUI

extension MacTimelineView {
    // MARK: - 逐帧胶片（V2.7.16：整条胶片按「素材时间 → 像素」绝对定位，切割只是换个裁剪窗口）

    /// 缩略图按「每 thumbnailInterval 秒一张」取帧，槽位 k 覆盖素材时间 [k·interval, (k+1)·interval)。
    /// 一段胶片就是同一条「素材尺」的一段裁剪：槽位 x = (k·interval − clip.start) · pps，
    /// 槽宽恰好 interval·pps（= 一张正方形边长），所以两个片段共用同一套槽位、边界像素严丝合缝，
    /// 切割后右侧片段只是从更靠后的裁剪窗口开始，不会重复也不会跳帧。
    /// 只建可视窗口内（±1 个槽位）的那几十个视图。
    func filmstrip(for clip: MacClip, timelineStart: Double, visibleRange: ClosedRange<Double>) -> some View {
        // V2.8.14：所有段共用同一个间隔（第一次拖入的视频 t1 → t1/8，其它段按 t2/(t1/8) 出张数）
        let step = max(thumbnailInterval, 1.0 / 30)
        let width = max(CGFloat(clip.outputDuration) * pps, 4)
        // 变速后源片里的 step 秒，在时间轴上只占 step / rate
        let slotWidth = CGFloat(step / clip.rate) * pps
        let token = MacFilmKey.token(step)

        // 槽位按「素材时间」绝对编号（第 k 格 = k·step 秒），与片段起点无关：
        // 同一条素材切成两段后共用同一条刻度，刀口处只是把缩略图切断，不会重新起一格
        let ownFirst = max(0, Int(floor(clip.start / step + 1e-9)))
        let ownLast = max(ownFirst, Int(ceil(clip.end / step - 1e-9)) - 1)

        // 可视窗口先夹回本段自己的区间，再夹索引，保证 renderFirst < renderLast（绝不构造倒置区间）
        // 可视窗口换算回源片时间：输出时间 * rate
        let localStart = max(0, visibleRange.lowerBound - timelineStart) * clip.rate
        let localEnd = min(clip.duration, max(localStart, (visibleRange.upperBound - timelineStart) * clip.rate))
        let renderFirst = max(ownFirst, Int(floor((clip.start + localStart) / step)) - 1)
        let renderLast = max(renderFirst + 1, min(ownLast + 1, Int(ceil((clip.start + localEnd) / step)) + 1))

        // V2.10.1：这一段一张帧都还没到（解码失败 / 正在补）时，用素材首帧铺满整块，
        // 不要让第二段显示成一片灰格——看起来就像"缩略图加载不出来"
        let hasFrames = (renderFirst..<renderLast).contains { slot in
            frames[MacFilmKey(clipID: clip.id, slot: slot, step: token)] != nil
        }
        let poster = clip.sourceID.flatMap { posters[$0] }

        return ZStack(alignment: .topLeading) {
            if !hasFrames, let poster {
                Image(decorative: poster, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: trackHeight, alignment: .topLeading)
                    .clipped()
                    .overlay(Color.black.opacity(0.10))
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.08))

                ForEach(renderFirst..<renderLast, id: \.self) { slot in
                    let slotKey = MacFilmKey(clipID: clip.id, slot: slot, step: token)
                    ZStack {
                        Rectangle()
                            .fill(Color.white.opacity(0.10))
                        if let image = frames[slotKey] {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFill()
                                // V2.11.1（P3）：帧上屏时淡入 150ms，消除「灰块 ↔ 图片」的硬切闪烁
                                .transition(.opacity)
                        }
                    }
                    .frame(width: slotWidth, height: trackHeight)
                    .clipped()
                    // 槽位 x 由「素材时间 → 像素」算出来，首格压在片段左边（负偏移）时被外层裁掉
                    .offset(x: CGFloat((Double(slot) * step - clip.start) / clip.rate) * pps)
                    .animation(.easeIn(duration: 0.15), value: frames[slotKey] != nil)
                }
            }
        }
        // 必须 topLeading：默认居中对齐会在「只渲染了一部分槽位」时把胶片整体挪位
        .frame(width: width, height: trackHeight, alignment: .topLeading)
        .clipped()
    }
}
