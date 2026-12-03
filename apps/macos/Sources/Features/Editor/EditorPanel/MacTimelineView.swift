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
    /// 拖放载荷（"mat:…" 素材 / "clip:…" 片段）落到时间轴上的 x（视图内坐标）
    let onDropPayload: (String, CGFloat) -> Void
    /// V6.13：时间轴最左边那个「封面」按钮（打开封面设置页）
    let onOpenCover: () -> Void
    /// 按钮里顺手露一眼当前封面（没设过就是首帧）
    let coverImage: NSImage?

    let trackHeight: CGFloat = CGFloat(MacEditorModel.thumbnailSide)
    /// V6.13.2：封面按钮按缩略图的 0.6 倍，别比胶片格还抢眼
    let coverSide: CGFloat = (CGFloat(MacEditorModel.thumbnailSide) * 0.6).rounded()
    /// 左侧不留余量：时间轴起点永远贴住面板左边（滑杆拖到最左、内容不足一屏都不出现空白）
    static let leadingInset: CGFloat = 0
    /// 右侧留 100pt 余量：滚到最右时末帧后面还有些空间，播放指针贴末尾也不会被裁
    static let trailingInset: CGFloat = 100
    /// V2.7.17：片段之间留缝（V2.7.20 起 3pt）。缝宽从每个片段自己的宽度里扣，而不是加到后面去，
    /// 所以第 i 段左边缘仍等于「前面所有时长 × pps」，播放指针、刻度尺不会随段数往后漂。
    let clipGap: CGFloat = 3
    /// 同一素材被 Cut 切开的两段之间只留 2px：看得出是两段，又不让缩略图明显错位
    let cutGap: CGFloat = 2
    let rulerHeight: CGFloat = 26
    /// 底部拖动条区域总高（6 间距 + 10 条 + 2 底边距）
    let bottomBarSpace: CGFloat = 18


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
        // V6.13：左边留一条和缩略图同宽的封面栏，时间轴 00:00 从它右边开始（和参考图一致）
        HStack(spacing: 0) {
            coverRail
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
    }

    /// 时间轴最左边的封面按钮：与胶片带里的缩略图同尺寸、上下对齐整条时间轴
    private var coverRail: some View {
        GeometryReader { geo in
            let rulerTop: CGFloat = 4
            let available = max(geo.size.height - rulerTop - rulerHeight - bottomBarSpace, 0)
            let trackTopGap = max(6, (available - trackHeight - 8) / 2 - 50)
            // V6.13.2：按 0.6 倍收一档；仍以胶片带的中线为准，上下照样对齐时间轴
            let side = coverSide
            let bandTop = rulerTop + rulerHeight + trackTopGap + 8
            let top = bandTop + (trackHeight - side) / 2

            Button(action: onOpenCover) {
                // V6.13.1：图片单独装进定尺的 ZStack 再裁，图标/文字放在 overlay 里，
                // 这样 scaledToFill 撑大布局时也不会把铅笔图标顶出 44×50 的裁切框（之前时隐时现的根因）
                ZStack {
                    if let coverImage {
                        Image(nsImage: coverImage)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: side, height: side)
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
            }
            .buttonStyle(.plain)
            .help(T("设置封面"))
            .frame(width: side, height: side)
            .position(x: geo.size.width / 2, y: top + side / 2)
        }
        .frame(width: coverSide + 24)
    }

    @State var magnifyBaseline: CGFloat?
    @State var panBaseline: CGFloat?
    @State var didInitialScroll = false
}
