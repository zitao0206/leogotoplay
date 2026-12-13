import AppKit
import CoreGraphics
import SwiftUI

/// 剪映 / App 风格的时间轴（V2.7.6）：
/// - 刻度尺固定贴顶（挨着上方工具区），轨道在剩余空间居中后再整体上移 50pt，拖动条贴底；
/// - 播放指针从刻度尺顶贯穿到拖动条上沿；
/// - 缩略图全部为正方形（边长 = 轨道高度），一张图正好占「一个间隔」的宽度，胶片严丝合缝；
/// - 缩放由缩略图间隔驱动（默认 t/8＝整段 8 张，放大分母 ×1.5，最小 1/30s，缩小 ×2 → t/4、t/2），
///   按钮与捏合都走离散档位（V2.11.1：捏合原始值由模型吸附到格点），都以播放头为锚点；
/// - 编辑区可滑动时间轴：轨道上方的空白带支持鼠标拖拽平移，面板内任意位置的横向滚动 / 两指滑动也能平移。
struct MacTimelineView: View {
    let clips: [MacClip]
    /// 缩略图缓存：key = 片段 id + 槽位序号（多素材时间轴同一秒可能来自不同素材）
    let frames: [MacFilmKey: CGImage]
    /// 每条素材的首帧：某一段的胶片帧还没到时用它兜底，避免整段显示成灰格
    let posters: [UUID: CGImage]
    /// 纯音频素材的 id：时间轴没有帧可取，画成音符条而不是一片灰格
    var audioSourceIDs: Set<UUID> = []
    /// 原文件已经不在了的素材 id：这些片段的胶片位换成「媒体丢失」暗红条
    let missingSourceIDs: Set<UUID>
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
    /// 鼠标是否落在某个片段上：用于「点其他区域取消选中」时区分片段本身和空白
    let onHoverClip: (Bool) -> Void
    /// 拖放载荷（"mat:…" 素材 / "clip:…" 片段）落到时间轴上的 x（视图内坐标）
    let onDropPayload: (String, CGFloat) -> Void
    /// V6.13：时间轴最左边那个「封面」按钮（打开封面设置页）
    let onOpenCover: () -> Void
    /// V6.13.4：封面按钮右上角的 ✕，一键去掉自定义封面
    let onRemoveCover: () -> Void
    /// 按钮里顺手露一眼当前封面（没设过就是首帧）
    let coverImage: NSImage?
    /// 是不是真的设过自定义封面：只有设过才显示 ✕
    let hasCustomCover: Bool

    let trackHeight: CGFloat = CGFloat(MacEditorModel.thumbnailSide)
    /// V6.13.2：封面按钮按缩略图的 0.6 倍，别比胶片格还抢眼
    static let coverSide: CGFloat = (CGFloat(MacEditorModel.thumbnailSide) * 0.6).rounded()
    /// V6.13.3：封面按钮跟着时间轴一起滚，所以给它留一格内容宽度（封面 + 12pt 间隙），
    /// 00:00 落在封面右边，往右平移时封面跟着片段一起滑出去
    static let coverGap: CGFloat = 12
    /// 封面左边留一点呼吸位，别贴着面板边缘
    static let coverLead: CGFloat = 10
    static let leadingInset: CGFloat = coverLead + coverSide + coverGap
    /// 右侧留 30pt 安全边距：滚到最右时播放指针停在视口右侧约 30pt 处，
    /// 继续放大也只会在这一条线上固定住，不会贴边或被推出视口
    static let trailingInset: CGFloat = 30
    /// V2.7.17：片段之间留缝（V2.7.20 起 3pt）。缝宽从每个片段自己的宽度里扣，而不是加到后面去，
    /// 所以第 i 段左边缘仍等于「前面所有时长 × pps」，播放指针、刻度尺不会随段数往后漂。
    let clipGap: CGFloat = 3
    /// 同一素材被 Cut 切开的两段之间只留 2px：看得出是两段，又不让缩略图明显错位
    let cutGap: CGFloat = 2
    let rulerHeight: CGFloat = 26
    /// 底部拖动条区域总高（6 间距 + 10 条 + 2 底边距）
    let bottomBarSpace: CGFloat = 18

    /// 刻度尺原来贴顶 4pt；V6.13.5 起整块（刻度尺 + 轨道）再往下挪 10pt，别挤在工具条底下
    static let rulerTopBase: CGFloat = 4
    static let topShift: CGFloat = 10
    static let rulerTopInset: CGFloat = rulerTopBase + topShift

    /// 刻度尺和轨道之间那段可拖拽的空白：轨道在剩余空间里居中后再上移 50pt。
    /// 空状态（还没拖素材）也调这个，保证虚线框和真正的轨道落在同一条水平线上。
    static func trackTopGap(areaHeight: CGFloat, trackHeight: CGFloat,
                            rulerHeight: CGFloat = 26, bottomBarSpace: CGFloat = 18) -> CGFloat {
        let available = max(areaHeight - rulerTopBase - rulerHeight - bottomBarSpace, 0)
        return max(6, (available - trackHeight - 8) / 2 - 50)
    }


    var pps: CGFloat { CGFloat(pixelsPerSecond) }
    var ppsD: Double { pixelsPerSecond }
    var duration: Double { max(outputDuration, 0) }

    /// 内容轨道的净宽（不含两侧余量）
    func trackWidth(pps: CGFloat) -> CGFloat {
        max(CGFloat(duration) * pps, 1)
    }

    /// 内容 x=0 的落点：左端 0，时间轴 00:00 就贴在面板左边
    func inset(for width: CGFloat, pps: CGFloat) -> CGFloat { Self.leadingInset }

    func contentWidth(for width: CGFloat, pps: CGFloat) -> CGFloat {
        trackWidth(pps: pps) + Self.leadingInset + Self.trailingInset
    }

    var body: some View {
        // V6.13.3：封面不再钉在左边一栏，而是画在时间轴内容里（00:00 左边那一格），
        // 平移时间轴时它跟着片段一起滑动、一起被裁掉
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let maxOffset = max(0, contentWidth(for: width, pps: pps) - width)
            let offset = min(max(0, scrollOffset), maxOffset)
            let ins = inset(for: width, pps: pps)

            // V2.7.5：刻度尺固定贴顶（挨着上方工具区），轨道在剩余空间居中后再整体上移 50pt，拖动条贴底
            // V6.13.5：刻度尺 + 轨道整体下移 10pt；gap 仍按原始留白算，所以轨道实打实跟着下移 10pt
            let rulerTop = Self.rulerTopInset
            let trackTopGap = Self.trackTopGap(areaHeight: geo.size.height, trackHeight: trackHeight,
                                               rulerHeight: rulerHeight, bottomBarSpace: bottomBarSpace)

            // 可视窗口对应的时间范围，缩略图只渲染这段内的槽位
            // V2.8.11：夹一次，保证 ClosedRange 一定合法（pps 未就绪或位移为负时不会构造出倒置区间）
            let visibleStart = max(0, Double(offset - ins) / max(ppsD, 0.0001))
            let visibleEnd = max(visibleStart, Double(offset + width - ins) / max(ppsD, 0.0001))
            let playheadTime = min(max(currentTime, 0), duration)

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

                // 封面格：画在内容层里（00:00 左边那一格），跟着时间轴一起平移、一起被裁掉
                coverBadge
                    .frame(width: Self.coverSide, height: Self.coverSide)
                    .offset(
                        x: Self.coverLead - offset,
                        y: rulerTop + rulerHeight + trackTopGap + 8 + (trackHeight - Self.coverSide) / 2
                    )

                // 播放指针：顶部小圆帽 + 通长指针，从刻度尺顶贯穿到拖动条上沿
                playhead
                    .frame(height: max(geo.size.height - bottomBarSpace - rulerTop, 20), alignment: .top)
                    .offset(x: ins + CGFloat(playheadTime) * pps - 5 - offset, y: rulerTop)
            }
            .frame(width: width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .gesture(
                // 捏合（触控板双指开合）缩放，锚点固定在播放指针。
                // V2.11.1（P0）：用手势起点间隔 × 累计倍率作为原始间隔传给模型，
                // 模型吸附到离散档位后才提交——小幅捏合能跨手势帧自然累积，
                // token 只在真正跨档时变一次，缩略图缓存不再被逐帧作废。
                MagnificationGesture()
                    .onChanged { value in
                        guard value > 0.05 else { return }
                        let start = pinchStartInterval ?? thumbnailInterval
                        if pinchStartInterval == nil { pinchStartInterval = thumbnailInterval }
                        let raw = start / Double(value)
                        guard abs(raw - thumbnailInterval) > 1e-9 else { return }
                        onSetThumbnailInterval(raw)
                    }
                    .onEnded { _ in pinchStartInterval = nil }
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
                let newMax = max(0, contentWidth(for: newWidth, pps: pps) - newWidth)
                scrollOffset = min(max(0, scrollOffset), newMax)
            }
            .onChange(of: outputDuration) { _ in
                // V2.7.13：切割 / 删除 / 撤销后只把偏移夹回新范围，不再强行拉回 100
                // （之前每次时长变化都会把时间轴「顶」到最左边，正在看的位置全丢）
                let newMax = max(0, contentWidth(for: width, pps: pps) - width)
                scrollOffset = min(max(0, scrollOffset), newMax)
            }
            .onChange(of: maxOffset) { newMax in
                // 时长 / 档位 / 窗口宽度任何一个变了都会重算可滚范围，状态里的旧偏移跟着夹一遍。
                // 这里必须用回调带进来的新上限：缩放瞬间若拿旧上限去夹，
                // 会把刚按指针锚点算好的新偏移压回旧档位的位置，指针直接飞出视口。
                scrollOffset = min(max(0, scrollOffset), newMax)
            }
        }
    }

    /// 时间轴 00:00 左边的封面按钮：位置由内容层决定，平移时间轴时它跟着片段一起走
    private var coverBadge: some View {
        // 整块可点 + 位置判定：右上角那块算「删除封面」，其余算「打开封面设置」。
        // 不叠两个 Button —— 外层还有 clipped / 缩放手势时，里面那个 Button 点不动。
        ZStack {
            // V6.13.1：图片单独装进定尺的 ZStack 再裁，图标/文字放在 overlay 里，
            // 这样 scaledToFill 撑大布局时也不会把铅笔图标顶出裁切框（之前时有时无的根因）
            if let coverImage {
                Image(nsImage: coverImage)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: Self.coverSide, height: Self.coverSide)
        .clipped()
        .background(Color.white.opacity(0.05))
        .overlay(Color.black.opacity(coverImage == nil ? 0 : 0.28))
        .overlay(
            // 缩略图深浅不一，图标/文字自己带一层压暗 + 阴影，避免「时有时无」地糊在画面里
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.55)],
                startPoint: .center,
                endPoint: .bottom
            )
            .opacity(coverImage == nil ? 0 : 1)
        )
        .overlay(
            VStack(spacing: 2) {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .semibold))
                Text(T("封面"))
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onEnded { value in
                if hasCustomCover,
                   value.location.x >= Self.coverSide - 20,
                   value.location.y <= 18 {
                    onRemoveCover()
                } else {
                    onOpenCover()
                }
            }
        )
        .overlay(alignment: .topTrailing) {
            // 去封面：小圆叉压在按钮右上角，点它不会误开设置页（点击由上面的位置判定接管）
            if hasCustomCover {
                coverRemoveGlyph
                    .offset(x: 3, y: -3)
                    .allowsHitTesting(false)
            }
        }
        .help(hasCustomCover ? T("点右上角圆叉删除封面") : T("设置封面"))
    }

    private var coverRemoveGlyph: some View {
        Image(systemName: "xmark")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 15, height: 15)
            .background(Circle().fill(Color.black.opacity(0.78)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
    }

    @State var pinchStartInterval: Double?
    @State var panBaseline: CGFloat?
    @State var didInitialScroll = false
}
