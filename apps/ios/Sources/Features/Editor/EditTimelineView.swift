import SwiftUI
import LeogotoPlayCore

/// 剪辑时间轴（V6.6.6 起仿 Mac 的锚定式布局）：
/// - 上方一条时间刻度尺，刻度按「标签不挤」自动挑档；
/// - 内容左端钉死在时间轴起点，播放头按时间画在对应 x 上、从刻度尺顶贯穿到轨道底；
/// - 拖动轨道 = 拖播放头；拖刻度尺 = 平移时间轴（缩放到 1 倍以上时才需要平移）；
/// - 每秒点数只跟「首次拿到的一屏时长」和缩放倍数有关，切割 / 删除不重排尺度，所以时间轴不会跳。
struct EditTimelineView: View {
    /// 胶片帧：按成片时间直接查缓存，未命中先画占位
    let frameAt: (Double) -> UIImage?
    /// 可视窗口里缺帧时回调，交给 ViewModel 懒加载；
    /// 第二个参数是当前档位一格代表的成片秒数，换档时 ViewModel 据此作废在途批次（P0.5）
    var onRequestFrames: ([Double], Double) -> Void = { _, _ in }
    /// 每补一帧自增，驱动时间轴重绘
    let frameRevision: Int
    /// 成片总时长（已算进倍速、已去掉被删的片段）
    let outputDuration: Double
    /// 一屏尺度（首次拿到的总时长）；缩放下限 / 上限按它算，不随切割 / 删除跳
    @Binding var baseSpan: Double
    let clips: [EditorViewModel.Clip]
    let selectedClipID: UUID?
    /// 播放头（成片时间）
    let playhead: Double
    /// 只有播放时才让时间轴自动跟随指针；点选 / 拖动定位不滚动整条时间轴
    var isPlaying: Bool = false
    /// 时间轴缩放倍数：1 = 一屏放完整条片子，越大每秒占的点数越多
    var zoom: Double = 1
    var onScrub: (Double) -> Void
    var onSelect: (UUID?) -> Void
    var onViewportWidth: (CGFloat) -> Void = { _ in }
    /// 纯音频素材：胶片抽不出帧，整条轨道画黑底音符条
    var isAudio: Bool = false
    /// 时间轴最左边那一格封面按钮上的图（没设过封面就是空的）
    var coverImage: UIImage? = nil
    var hasCustomCover: Bool = false
    var onOpenCover: () -> Void = {}
    var onRemoveCover: () -> Void = {}
    /// 手指一落到时间轴上开始拖就回调：剪辑页据此先停下播放，
    /// 否则「边播边拖」会同时有两条逻辑改播放头和偏移，画面来回跳。
    var onInteract: () -> Void = {}

    @State private var scrollOffset: CGFloat = 0
    @State private var panBase: CGFloat?
    @State private var isScrubbing = false
    @State private var trackDragMode: TrackDragMode?
    /// 点选后禁用自动跟随，直到下一次真正开始播放；避免 seek 回写晚于手势时把时间轴滚走
    @State private var suppressFollow = false
    /// 惯性滚动自己驱动（而不是 withAnimation）：手指一落就能立刻停住，
    /// 不会出现「已经在拖了、旧动画还在把偏移往后拽」的打架感。
    @State private var flingTask: Task<Void, Never>?
    @State private var flingID = 0

    private enum TrackDragMode {
        case pan
        case scrub
    }

    /// V6.6.4：轨道高度 84 → 74；V6.7.3 再缩 5pt；本轮再缩 10pt，缩略图跟着 trackHeight 一起变正方形
    private let trackHeight: CGFloat = 59
    private let rulerHeight: CGFloat = 22
    private let rulerGap: CGFloat = 6
    private let clipGap: CGFloat = 2
    private let trailingInset: CGFloat = 36

    private var totalHeight: CGFloat { rulerHeight + rulerGap + trackHeight }

    var body: some View {
        canvas
    }

    // MARK: - 时间轴最左边的封面按钮

    /// 方块边长：跟轨道高度（69）成比例，和 Mac 端 coverBadge 一个比例；
    /// V6.16：按 UI 反馈再放大 5pt（46 → 51），coverInset 会跟着一起变，时间 0 仍从它右边起算。
    private static let coverSide: CGFloat = 51
    private static let coverGap: CGFloat = 10
    /// 封面块占掉的时间轴内容宽度（方块 + 与首帧的间距）：时间 0 从它右边开始
    private static var coverInset: CGFloat { coverSide + coverGap }

    /// 右上角圆叉的判定范围：从封面块左上角量起，跟画出来的叉差不多大，点偏一点也算中
    private static let coverRemoveZone: CGFloat = 24

    /// 点在右上角那一小块里 = 删封面
    private static func isCoverRemoveHit(_ point: CGPoint) -> Bool {
        point.x >= coverSide - coverRemoveZone && point.y <= coverRemoveZone
    }

    private var coverSlot: some View {
        ZStack {
            if let coverImage {
                Image(uiImage: coverImage)
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: Self.coverSide, height: Self.coverSide)
        .clipped()
        .background(Color.white.opacity(0.05))
        .overlay(
            LinearGradient(
                colors: [Color.black.opacity(0), Color.black.opacity(0.55)],
                startPoint: .center,
                endPoint: .bottom
            )
            .opacity(coverImage == nil ? 0 : 1)
        )
        // 空状态才是虚线框 + 铅笔 + 「封面」；已经有封面就只铺图，不再压字
        .overlay(
            VStack(spacing: 2) {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .semibold))
                Text(L("封面"))
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
            .opacity(coverImage == nil ? 1 : 0)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    Color.white.opacity(coverImage == nil ? 0.35 : 0.14),
                    style: StrokeStyle(lineWidth: 1, dash: coverImage == nil ? [3, 3] : [])
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        // 方块只负责画：点击统一由画布那层的「点空白定位」手势按位置分流（见 coverTap），
        // 这里再挂手势永远抢不到 —— 那一层是 highPriorityGesture，压在它上面的子视图都收不到点击。
        .allowsHitTesting(false)
        // 圆叉只画在方块右上角，点击交给位置判定
        .overlay(alignment: .topTrailing) {
            if hasCustomCover {
                coverRemoveGlyph
                    .offset(x: 3, y: -3)
            }
        }
        .accessibilityHidden(true)
    }

    private enum CoverTap {
        case open
        case remove
    }

    /// 点是不是落在封面块上（轨道层自身坐标：y 从轨道顶算起，x 同样跟着平移走）。
    /// 右上角圆叉那块 = 删封面，其余 = 打开封面设置（对齐 Mac 端 coverBadge 的位置判定）。
    private func coverTap(at point: CGPoint, offset: CGFloat) -> CoverTap? {
        let rect = CGRect(
            x: -offset,
            y: (trackHeight - Self.coverSide) / 2,
            width: Self.coverSide,
            height: Self.coverSide
        )
        guard rect.contains(point) else { return nil }
        let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
        if hasCustomCover, Self.isCoverRemoveHit(local) { return .remove }
        return .open
    }

    /// 封面块右上角的小圆叉（跟 Mac 端 coverRemoveGlyph 同款：15pt，压一圈半透明白描边）
    private var coverRemoveGlyph: some View {
        Image(systemName: "xmark")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 15, height: 15)
            .background(Circle().fill(Color.black.opacity(0.78)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5)
    }

    /// 一次取帧需要的几何参数（V6.52）
    private final class FetchGeometry {
        var width: CGFloat = 1
        var total: Double = 0.01
        var pps: CGFloat = 1
        var offset: CGFloat = 0
        var step: Double = 0.01
        /// 片段列表和取帧回调也一起存：泵是长活任务，若捕获 self，就会一直用
        /// 「任务启动那一刻」的空 clips（首次 onAppear 时素材还没加载），算出 0 个时间点。
        var clips: [EditorViewModel.Clip] = []
        var send: ([Double], Double) -> Void = { _, _ in }
        /// 有没有「新的一屏」还没被泵取走
        var dirty = true

        func update(
            width: CGFloat,
            total: Double,
            pps: CGFloat,
            offset: CGFloat,
            step: Double,
            clips: [EditorViewModel.Clip],
            send: @escaping ([Double], Double) -> Void
        ) {
            self.clips = clips
            self.send = send
            // 只在几何真的变了才记脏：frameRevision 每来一帧都会让 body 重算，
            // 若每次都记脏，取帧泵会被自己的回帧无限触发。
            if abs(offset - self.offset) >= 4
                || total != self.total
                || width != self.width
                || step != self.step {
                dirty = true
            }
            self.width = width
            self.total = total
            self.pps = pps
            self.offset = offset
            self.step = step
        }
    }

    /// 几何用引用盒存「最新一次 body 的值」，不放进 @State。
    /// 之前把几何当参数传给 onChange 闭包，SwiftUI 保留的是旧闭包：
    /// 素材还在加载时（total=0.01）注册的那个闭包，在 total 变成 650 后仍带着 0.01，
    /// 于是请求的是 0 个时间点，屏幕永远空白 —— 黑格的主因。
    @State private var fetchGeo = FetchGeometry()
    @State private var fetchPump: Task<Void, Never>?
    /// 取帧节流泵（V6.52）。
    /// 旧写法是 `.task(id: 几何) + sleep(120ms)`：拖动时每 8pt 就换一次 id，任务被反复取消重启，
    /// sleep 永远走不完 —— 滚动过程中一个帧都不会请求，松手后才开始加载，新滚进来的格子先空着。
    /// 现在改成「单泵 + 每次读最新几何」：最多每 48ms 发一次，发出去的一定是当下这一屏的时间点，
    /// 滚动中也能持续把屏幕外两三格预热出来。
    private func scheduleFrameFetch() {
        guard fetchPump == nil else { return }
        fetchPump = Task { @MainActor in
            while fetchGeo.dirty, !Task.isCancelled {
                fetchGeo.dirty = false
                let width = fetchGeo.width
                let total = fetchGeo.total
                let pps = fetchGeo.pps
                let offset = fetchGeo.offset
                let step = fetchGeo.step
                let times = visibleFrameTimes(
                    width: width,
                    total: total,
                    pps: pps,
                    offset: offset,
                    clips: fetchGeo.clips
                )
                if !times.isEmpty { fetchGeo.send(times, step) }
                try? await Task.sleep(nanoseconds: 48_000_000)
            }
            fetchPump = nil
            // 收尾竞态：刚好在 sleep 结束与清 fetchPump 之间又有新几何，补一次
            if fetchGeo.dirty { scheduleFrameFetch() }
        }
    }

    /// 时间轴本体（原 body 里那层 GeometryReader）
    private var canvas: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let total = max(outputDuration, 0.01)
            let span = baseSpan > 0.1 ? baseSpan : total
            let pps = width / CGFloat(max(span, 0.01)) * CGFloat(max(zoom, 0.01))
            // P0：zoom 是按钮 ×2 的离散档，pps 随之 ×2，所以「一格 69pt 代表的成片秒数」
            // step 天然也是 ×2 离散。把取样点吸附到 k·step 后，相邻档的格点集合严格嵌套，
            // 换档时旧帧直接命中，不再整屏 miss 重解码（闪烁 + 越放大越卡的根因）。
            let step = frameStep(pps: pps)
            let inset = Self.coverInset
            let contentWidth = inset + CGFloat(total) * pps + trailingInset
            let maxOffset = max(0, contentWidth - width)
            let offset = min(max(scrollOffset, 0), maxOffset)
            // 记下最新一屏的几何，取帧泵每轮现读（不在闭包里捕获，见 FetchGeometry 注释）
            let _ = fetchGeo.update(
                width: width,
                total: total,
                pps: pps,
                offset: offset,
                step: step,
                clips: clips,
                send: onRequestFrames
            )
            let time = min(max(playhead, 0), total)
            let playheadX = inset + CGFloat(time) * pps - offset
            // V6.7.6：刻度尺钉在区域最上方；V6.7.7：轨道在「减去刻度尺后的剩余区域」里上下居中
            let regionHeight = max(geo.size.height, totalHeight)
            let trackY = max(
                rulerHeight + rulerGap,
                rulerHeight + (regionHeight - rulerHeight - trackHeight) / 2
            )

            ZStack(alignment: .topLeading) {
                // V6.7.17：空白带轻点定位；横拖滑动。点击用高优先级，避免被根视图的
                //「点空白清选中」手势吃掉；拖动由下面的 simultaneous pan 接管。
                Color.clear
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        SpatialTapGesture()
                            .onEnded { value in
                                seekTapMoveOnly(
                                    x: value.location.x,
                                    total: total,
                                    pps: pps,
                                    offset: offset
                                )
                            }
                    )
                    .simultaneousGesture(panOnlyGesture(offset: offset, maxOffset: maxOffset))

                // 刻度尺（上方）：点按定位，拖动平移时间轴
                ruler(width: width, total: total, pps: pps, offset: offset)
                    .frame(width: width, height: rulerHeight)
                    .contentShape(Rectangle())
                    .gesture(panGesture(total: total, pps: pps, offset: offset, maxOffset: maxOffset))

                content(
                    width: width,
                    total: total,
                    pps: pps,
                    offset: offset,
                    maxOffset: maxOffset,
                    playheadX: playheadX
                )
                .offset(y: trackY)

                // 封面格：跟轨道一起左右平移。
                // 这里只负责画（coverSlot 自己 allowsHitTesting(false)）—— 这块区域的触摸
                // 实际被轨道层的整条拖动识别器拿走，所以点击在那一层按位置分流（见 coverTap）。
                coverSlot
                    .position(
                        x: Self.coverSide / 2 - offset,
                        y: trackY + trackHeight / 2
                    )

                // 播放头：顶部小帽 + 通长指针，从刻度尺顶贯穿到轨道底
                playheadShape
                    // V6.7.20：指针整体向下加长 5pt
                    .frame(width: 10, height: trackY + trackHeight + 5, alignment: .top)
                    .offset(x: playheadX - 5, y: 0)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: regionHeight, alignment: .topLeading)
            // 封面格随滚动滑出可视区时要真的被裁掉，不能压在左边距上
            .clipped()
            .contentShape(Rectangle())
            .onAppear {
                onViewportWidth(width)
                // 素材在打开剪辑页前就已加载好时不会再触发 onChange，这里补记基准时长
                if baseSpan <= 0.1, total > 0.1 { baseSpan = total }
                // V6.52：首屏立刻要帧，不等用户先动一下
                fetchGeo.dirty = true
                scheduleFrameFetch()
            }
            .onChange(of: width) { newWidth in
                onViewportWidth(newWidth)
            }
            // 几何变化（平移 / 换档 / 时长变化）统一走这里叫泵；泵读的是 body 刚写进 geo 的最新值，
            // 闭包里的 width/pps/offset 是旧值，一个字都不能用（见 FetchGeometry 注释）。
            .onChange(of: frameRequestKey(width: width, total: total, pps: pps, offset: offset)) { _ in
                scheduleFrameFetch()
            }
            .onChange(of: playhead) { _ in
                followPlayhead(width: width, total: total, pps: pps, maxOffset: maxOffset)
            }
            .onChange(of: isPlaying) { playing in
                // 用户重新按播放后，恢复边缘自动跟随
                if playing { suppressFollow = false }
            }
            .onChange(of: outputDuration) { newDuration in
                // 基准时长只在第一次拿到有效素材时记录；之后切割 / 删除只夹偏移，画面才不会跳
                if baseSpan <= 0.1, newDuration > 0.1 { baseSpan = newDuration }
                scrollOffset = min(max(scrollOffset, 0), maxOffset)
            }
            .onDisappear {
                fetchPump?.cancel()
                fetchPump = nil
                stopFling()
            }
            .onChange(of: zoom) { newZoom in
                // 缩放锚点（V6.54）：锚在「正在看的那一点」上，而不是无脑把播放头挪到屏幕中间。
                // - 播放头在视口里 → 锚在它现在的屏幕位置，缩放时指针不跳；
                // - 播放头已经滑出视口（用户翻到别处去了）→ 锚在视口中心，
                //   否则一按放大就被拽回播放头所在的位置，等于刚翻过去的内容全丢了。
                // 注意闭包里拿到的 pps / offset / width 是「缩放前」那次 body 的值，
                // 这里正需要旧值来算锚点，新值只用传进来的 newZoom 重新推一遍。
                stopFling()
                let span = baseSpan > 0.1 ? baseSpan : total
                let newPPS = width / CGFloat(max(span, 0.01)) * CGFloat(max(newZoom, 0.01))
                let newContentWidth = Self.coverInset + CGFloat(total) * newPPS + trailingInset
                let newMaxOffset = max(0, newContentWidth - width)
                let playheadScreenX = Self.coverInset + CGFloat(time) * pps - offset
                let anchorScreenX = (playheadScreenX >= 0 && playheadScreenX <= width)
                    ? playheadScreenX
                    : width / 2
                // 锚点下的内容位置在两种尺度之间换算：内容 0 点从封面块右边起算
                let anchorTimeInset = max(0, anchorScreenX + offset - Self.coverInset)
                let anchorSeconds = Double(anchorTimeInset) / max(pps, 0.0001)
                let newAnchorContentX = Self.coverInset + CGFloat(anchorSeconds) * newPPS
                scrollOffset = min(max(0, newAnchorContentX - anchorScreenX), newMaxOffset)
            }
        }
    }

    // MARK: - 手势

    /// 轨道：轻点定位 / 选中；从指针附近起拖 = 擦洗指针，其他地方横拖 = 滑动时间轴。
    private func trackGesture(
        total: Double,
        pps: CGFloat,
        offset: CGFloat,
        maxOffset: CGFloat,
        playheadX: CGFloat
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let dx = value.translation.width
                if trackDragMode == nil {
                    guard abs(dx) >= 4 else { return }
                    // 起点离指针帽 18pt 内才当擦洗，避免整条轨道都被擦洗独占
                    if abs(value.startLocation.x - playheadX) <= 18 {
                        trackDragMode = .scrub
                        isScrubbing = true
                    } else {
                        trackDragMode = .pan
                        panBase = offset
                    }
                    noteDragBegan()
                }
                switch trackDragMode {
                case .scrub:
                    let target = clamp(timeAt(x: value.location.x, pps: pps, offset: offset), total: total)
                    if abs(target - playhead) > 0.0005 {
                        onScrub(target)
                    }
                case .pan:
                    let base = panBase ?? offset
                    scrollOffset = min(max(base - dx, 0), maxOffset)
                case .none:
                    break
                }
            }
            .onEnded { value in
                let mode = trackDragMode
                trackDragMode = nil
                // 轻点封面块：删封面 / 开封面设置。方块本身画在轨道左边那一格里，
                // 这一层的整条拖动识别器才拿得到这里的手势，所以按位置在这儿分流。
                if mode == nil,
                   let tap = coverTap(at: value.location, offset: offset) {
                    if tap == .remove { onRemoveCover() } else { onOpenCover() }
                    return
                }
                panBase = nil
                isScrubbing = false
                if mode == .pan {
                    scrollOffset = min(max(scrollOffset, 0), maxOffset)
                    // 惯性滚动：松手后按系统预测的落点继续滑一段再减速
                    fling(
                        predictedExtra: value.predictedEndTranslation.width - value.translation.width,
                        maxOffset: maxOffset
                    )
                    return
                }
                let tapped = clamp(timeAt(x: value.location.x, pps: pps, offset: offset), total: total)
                suppressFollow = true
                onScrub(tapped)
                // 只有点中真实片段（不是段间缝隙 / 轨道空白）才选中
                onSelect(clipID(atContentX: value.location.x + offset, pps: pps))
            }
    }

    /// 只负责横向平移，不处理轻点（留给同时挂着的 SpatialTapGesture）
    private func panOnlyGesture(offset: CGFloat, maxOffset: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard abs(value.translation.width) >= 3 else { return }
                if panBase == nil {
                    panBase = offset
                    noteDragBegan()
                }
                let base = panBase ?? offset
                scrollOffset = min(max(base - value.translation.width, 0), maxOffset)
            }
            .onEnded { value in
                panBase = nil
                fling(
                    predictedExtra: value.predictedEndTranslation.width - value.translation.width,
                    maxOffset: maxOffset
                )
            }
    }

    /// 刻度尺：拖动平移，轻点定位
    private func panGesture(total: Double, pps: CGFloat, offset: CGFloat, maxOffset: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard abs(value.translation.width) >= 3 else { return }
                if panBase == nil {
                    panBase = offset
                    noteDragBegan()
                }
                let base = panBase ?? offset
                scrollOffset = min(max(base - value.translation.width, 0), maxOffset)
            }
            .onEnded { value in
                panBase = nil
                let dx = value.translation.width
                guard abs(dx) < 3 else {
                    fling(
                        predictedExtra: value.predictedEndTranslation.width - dx,
                        maxOffset: maxOffset
                    )
                    return
                }
                seekTapMoveOnly(x: value.location.x, total: total, pps: pps, offset: offset)
            }
    }

    /// 惯性滚动：自绘时间轴没有 ScrollView 的减速，用系统给的
    /// predictedEndTranslation 补出「松手后还会滑多远」，再按 60Hz 逐帧 easeOutCubic 衰减。
    ///
    /// 为什么不用 withAnimation：`scrollOffset` 是 @State，交给隐式动画时没有任何办法中途停住。
    /// 手指刚落下来拖的时候，旧动画还在继续写这个值，两股力量打架 —— 表现就是拖动前几百毫秒发涩、
    /// 甚至被拽回去。改成自己驱动一个 Task，下一次触摸 / 换档立刻 cancel，位置就定在原地。
    private func fling(predictedExtra: CGFloat, maxOffset: CGFloat) {
        stopFling()
        guard abs(predictedExtra) > 14 else { return }
        let start = scrollOffset
        let target = min(max(start - predictedExtra, 0), maxOffset)
        let distance = target - start
        guard abs(distance) > 4 else { return }
        let duration = min(0.85, max(0.22, Double(abs(distance) / 900)))
        let id = flingID
        flingTask = Task { @MainActor in
            let clock = ContinuousClock()
            let begin = clock.now
            while !Task.isCancelled {
                let elapsed = clock.now - begin
                let seconds = Double(elapsed.components.seconds)
                    + Double(elapsed.components.attoseconds) / 1e18
                let progress = min(1, seconds / duration)
                if progress >= 1 {
                    if flingID == id { scrollOffset = target }
                    break
                }
                let eased = 1 - pow(1 - progress, 3)
                if flingID == id { scrollOffset = start + distance * CGFloat(eased) }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            if flingID == id { flingTask = nil }
        }
    }

    /// 停掉在跑的惯性滑动。id 递增让旧任务的收尾写不回状态。
    private func stopFling() {
        flingID &+= 1
        flingTask?.cancel()
        flingTask = nil
    }

    /// 一次拖动真正开始（超过阈值）时调用：停惯性、通知外面暂停播放。
    private func noteDragBegan() {
        stopFling()
        onInteract()
    }

    /// 轨道外点按：只把指针挪到点击 x，不动选中态（清掉原有选中）
    private func seekTapMoveOnly(x: CGFloat, total: Double, pps: CGFloat, offset: CGFloat) {
        let tapped = clamp(timeAt(x: x, pps: pps, offset: offset), total: total)
        suppressFollow = true
        onScrub(tapped)
        onSelect(nil)
    }

    /// 点击 x 是否压在某段真实胶片上（考虑段间 2pt 缝隙与末尾空白）
    private func clipID(atContentX x: CGFloat, pps: CGFloat) -> UUID? {
        for block in layout(pps: pps) where x >= block.drawX && x <= block.drawX + block.drawWidth {
            return block.id
        }
        return nil
    }

    private func followPlayhead(width: CGFloat, total: Double, pps: CGFloat, maxOffset: CGFloat) {
        // 点选 / 拖动定位都不滚时间轴，只有真正播放到边缘才跟随
        guard isPlaying, !isScrubbing, !suppressFollow else { return }
        let x = Self.coverInset + CGFloat(min(max(playhead, 0), total)) * pps
        // 只在指针滑出可视范围时把时间轴跟过去，留 1/7 屏的缓冲
        let margin: CGFloat = width / 7
        if x - scrollOffset > width - margin {
            scrollOffset = min(max(0, x - (width - margin)), maxOffset)
        } else if x - scrollOffset < margin {
            scrollOffset = min(max(0, x - margin), maxOffset)
        }
    }

    // MARK: - 刻度尺

    /// 主刻度间隔：挑一档让两个标签之间至少留 58pt
    private func majorTickInterval(pps: CGFloat) -> Double {
        let candidates: [Double] = [0.1, 0.2, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300]
        var step = candidates.first { CGFloat($0) * max(pps, 0.0001) >= 58 } ?? candidates[candidates.count - 1]
        while CGFloat(step) * max(pps, 0.0001) < 58 { step *= 2 }
        return step
    }

    private func tickLabel(_ t: Double, interval: Double) -> String {
        if interval < 1 {
            let tenths = Int((max(0, t) * 10).rounded())
            return String(format: "%02d:%02d.%d", tenths / 600, (tenths / 10) % 60, tenths % 10)
        }
        let total = Int(max(0, t).rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func ruler(width: CGFloat, total: Double, pps: CGFloat, offset: CGFloat) -> some View {
        Canvas { ctx, size in
            let inset = Self.coverInset
            let origin = inset - offset
            let interval = majorTickInterval(pps: pps)
            let minorCount = interval >= 60 ? 4 : 5
            let minorStep = interval / Double(minorCount)
            let drawMinor = CGFloat(minorStep) * pps >= 7

            // 时间 0 落在封面块右边，所以可视起点要减掉这段占位
            let startT = max(0, (Double(max(0, offset - inset) / pps) / interval).rounded(.down) * interval)
            let endT = Double(max(0, offset + width - inset) / pps) + interval

            var t = startT
            while t <= endT {
                let x = origin + CGFloat(t) * pps
                if drawMinor, t > 0.0001, t <= total {
                    for i in 1..<minorCount {
                        let mt = t + Double(i) * minorStep
                        guard mt <= total else { continue }
                        let mx = origin + CGFloat(mt) * pps
                        var minor = Path()
                        minor.move(to: CGPoint(x: mx, y: size.height))
                        minor.addLine(to: CGPoint(x: mx, y: size.height - 5))
                        ctx.stroke(minor, with: .color(.white.opacity(0.22)), lineWidth: 1)
                    }
                }

                if t <= total + 0.0001 {
                    var major = Path()
                    major.move(to: CGPoint(x: x, y: size.height))
                    major.addLine(to: CGPoint(x: x, y: size.height - 9))
                    ctx.stroke(major, with: .color(.white.opacity(0.45)), lineWidth: 1)

                    let label = Text(tickLabel(t, interval: interval))
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundColor(.white.opacity(0.55))
                    // V6.7.5：刻度尺贴区顶后，标签留 4pt 呼吸位，避免贴边看着被裁
                    ctx.draw(label, at: CGPoint(x: x + 3, y: 8), anchor: .topLeading)
                }
                t += interval
            }
        }
    }

    // MARK: - 内容（胶片 + 分段 + 把手）

    @MainActor
    @ViewBuilder
    private func content(
        width: CGFloat,
        total: Double,
        pps: CGFloat,
        offset: CGFloat,
        maxOffset: CGFloat,
        playheadX: CGFloat
    ) -> some View {
        ZStack(alignment: .topLeading) {
            // 空轨道底色（V6.8：跟编辑页其它区域一样用纯黑，不再是一块浅灰）
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black)
                .frame(width: width, height: trackHeight)

            ForEach(layout(pps: pps)) { block in
                let isSelected = block.id == selectedClipID
                let firstTile = tileRange(for: block, viewportWidth: width, offset: offset)?.lowerBound ?? 0

                if block.index > 0 {
                    Rectangle()
                        .fill(Color.black)
                        .frame(width: clipGap, height: trackHeight)
                        .offset(x: block.x - offset - clipGap / 2, y: 0)
                        .allowsHitTesting(false)
                }

                // 每个片段从自己的左边缘重新起格，选中框与画面严格对齐。
                // 只把「可见的那几格」偏移到位，视图本身始终只有一屏宽（见 filmstrip 注释）。
                filmstrip(for: block, viewportWidth: width, total: total, pps: pps, offset: offset)
                    .offset(x: block.drawX + CGFloat(firstTile) * trackHeight - offset, y: 0)

                blockFrame(block, isSelected: isSelected, viewportWidth: width, offset: offset)
                    .allowsHitTesting(false)
            }

            // 选中外框最后画，盖在相邻片段的 2pt 黑色分隔线上，四边都能完整包住片段
            if let selected = layout(pps: pps).first(where: { $0.id == selectedClipID }) {
                blockOutline(
                    drawX: selected.drawX,
                    drawWidth: selected.drawWidth,
                    offset: offset,
                    viewportWidth: width,
                    color: Color.white,
                    lineWidth: 1.5
                )
                .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: trackHeight, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(trackGesture(
            total: total,
            pps: pps,
            offset: offset,
            maxOffset: maxOffset,
            playheadX: playheadX
        ))
    }

    @MainActor
    private func blockFrame(
        _ block: Block,
        isSelected: Bool,
        viewportWidth: CGFloat,
        offset: CGFloat
    ) -> some View {
        ZStack(alignment: .topLeading) {
            blockOutline(
                drawX: block.drawX,
                drawWidth: block.drawWidth,
                offset: offset,
                viewportWidth: viewportWidth,
                color: isSelected ? Color.clear : Color.white.opacity(0.18),
                lineWidth: 1
            )
            clipLabel(block, showsSpeed: shouldShowSpeedBadge(block))
                .padding(.leading, 3)
                .padding(.top, 4)
                .offset(x: block.drawX - offset, y: 0)
        }
        .frame(width: viewportWidth, height: trackHeight, alignment: .topLeading)
    }

    /// 片段描边：用 Canvas 按视口尺寸画一条可能很宽的圆角矩形，
    /// 只提交一屏大小的图层，放大到 ×16 也不会撑爆图层上限（V6.53）。
    @MainActor
    private func blockOutline(
        drawX: CGFloat,
        drawWidth: CGFloat,
        offset: CGFloat,
        viewportWidth: CGFloat,
        color: Color,
        lineWidth: CGFloat
    ) -> some View {
        Canvas { ctx, size in
            let rect = CGRect(
                x: drawX - offset + lineWidth / 2,
                y: lineWidth / 2,
                width: max(0, drawWidth - lineWidth),
                height: trackHeight - lineWidth
            )
            guard rect.maxX >= 0, rect.minX <= size.width else { return }
            ctx.stroke(
                Path(roundedRect: rect, cornerRadius: 6, style: .continuous),
                with: .color(color),
                lineWidth: lineWidth
            )
        }
        .frame(width: viewportWidth, height: trackHeight)
        .allowsHitTesting(false)
    }

    /// 片段太短、时长 + 变速标签放不下时，红色变速提示整体隐藏，避免压住画面和时长
    @MainActor
    private func shouldShowSpeedBadge(_ block: Block) -> Bool {
        guard abs(block.speed - 1) > 0.001 else { return false }
        let duration = EditorViewModel.durationLabel(block.outputDuration) as NSString
        let speed = EditorViewModel.speedLabel(block.speed) as NSString
        let durationFont = UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        let speedFont = UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold)
        let durationWidth = duration.size(withAttributes: [.font: durationFont]).width
        let speedWidth = speed.size(withAttributes: [.font: speedFont]).width
        // 时长 + 4pt 间距 + 变速徽标（左右各 4pt 内边距）+ 胶囊左右各 3pt
        let required = ceil(durationWidth) + 4 + ceil(speedWidth) + 8 + 6
        return block.drawWidth >= required
    }

    @MainActor
    private func clipLabel(_ block: Block, showsSpeed: Bool) -> some View {
        HStack(spacing: 4) {
            Text(EditorViewModel.durationLabel(block.outputDuration))
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
            if showsSpeed && abs(block.speed - 1) > 0.001 {
                Text(EditorViewModel.speedLabel(block.speed))
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .background(Theme.accent.opacity(0.9), in: Capsule())
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .background(Color.black.opacity(0.35), in: Capsule())
    }


    private var playheadShape: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.white)
                .frame(width: 10, height: 6)
            Rectangle()
                .fill(Color.white)
                .frame(width: 2)
        }
        .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
    }

    // MARK: - 布局

    struct Block: Identifiable {
        var clip: EditorViewModel.Clip
        var index: Int
        var x: CGFloat
        var width: CGFloat
        var drawX: CGFloat
        var drawWidth: CGFloat
        var outputDuration: Double
        var speed: Double
        var id: UUID { clip.id }
    }

    private func layout(pps: CGFloat, clips source: [EditorViewModel.Clip]? = nil) -> [Block] {
        let items = source ?? clips
        var blocks: [Block] = []
        var acc: Double = 0
        let count = items.count
        let inset = Self.coverInset
        for (index, clip) in items.enumerated() {
            let fullX = inset + CGFloat(acc) * pps
            let fullWidth = CGFloat(clip.outputDuration) * pps
            let leading: CGFloat = index > 0 ? clipGap / 2 : 0
            let trailing: CGFloat = index < count - 1 ? clipGap / 2 : 0
            blocks.append(
                Block(
                    clip: clip,
                    index: index,
                    x: fullX,
                    width: fullWidth,
                    drawX: fullX + leading,
                    drawWidth: max(2, fullWidth - leading - trailing),
                    outputDuration: clip.outputDuration,
                    speed: clip.speed
                )
            )
            acc += clip.outputDuration
        }
        return blocks
    }

    private func timeAt(x: CGFloat, pps: CGFloat, offset: CGFloat) -> Double {
        Double((x + offset - Self.coverInset) / pps)
    }

    private func clamp(_ value: Double, total: Double) -> Double {
        min(max(value, 0), total)
    }

    private func clipID(at outputTime: Double) -> UUID? {
        var acc: Double = 0
        for clip in clips {
            if outputTime <= acc + clip.outputDuration { return clip.id }
            acc += clip.outputDuration
        }
        return clips.last?.id
    }

    // MARK: - 胶片

    /// 一格 69pt 代表的成片秒数。zoom ×2 → pps ×2 → step ÷2，
    /// 所以 step 本身就是离散档位值；相邻档的 k·step 格点是严格的倍数关系。
    private func frameStep(pps: CGFloat) -> Double {
        Double(trackHeight) / Double(max(pps, 0.0001))
    }

    /// 把「片段内第 index 格的几何位置」换算成吸附到 k·step 的成片时间（P0）。
    /// k = (contentX - inset)/side 与 pps 无关，只由格子几何决定；再乘 step 得到时间：
    /// 换档时同一成片时间 t 的 k 恰好翻倍，格点严格嵌套，旧帧缓存直接复用。
    /// 显示查询与懒加载请求共用它，保证「请求的帧」正好是「显示的帧」；
    /// 顺手减掉 coverInset —— 原来不减，整条胶片会整整偏移 61/pps 秒。
    private func snappedSampleTime(contentX: CGFloat, pps: CGFloat, total: Double) -> Double {
        let k = ((Double(contentX) - Double(Self.coverInset)) / Double(trackHeight)).rounded()
        let snapped = k * frameStep(pps: pps)
        return min(max(snapped, 0), max(total - 0.001, 0))
    }

    private func frameRequestKey(width: CGFloat, total: Double, pps: CGFloat, offset: CGFloat) -> String {
        // 平移按 8pt 合并，避免一次拖动触发几十次取帧；片段边界变化也要重新取帧。
        // 用档位 token 取代 Int(pps)：同一档内 pps 恒定，只有换档才重启取帧批次（P1）。
        let clipKey = clips.map { "\(Int($0.outputDuration * 1000))" }.joined(separator: ",")
        let token = Int((frameStep(pps: pps) * 1000).rounded())
        return "\(clips.count)-\(clipKey)-\(Int(total * 1000))-\(Int(offset / 8))-\(token)-\(Int(width))"
    }

    /// 只请求当前可视窗口附近的帧；格子按固定 69pt 切，一屏永远 6～8 格，
    /// 请求量不随放大增长。左右各多预热 2 格（P1），滑动时新格先有图再滚进视野。
    private func visibleFrameTimes(
        width: CGFloat,
        total: Double,
        pps: CGFloat,
        offset: CGFloat,
        clips source: [EditorViewModel.Clip]? = nil
    ) -> [Double] {
        let side = trackHeight
        var times: [Double] = []
        for block in layout(pps: pps, clips: source) {
            guard let range = tileRange(for: block, viewportWidth: width, offset: offset) else { continue }
            for index in range {
                times.append(snappedSampleTime(
                    contentX: block.drawX + CGFloat(index) * side,
                    pps: pps,
                    total: total
                ))
            }
        }
        return times
    }

    /// 一个片段里当前该铺的格子下标区间（含左右各 2 格预热）。
    /// 显示、预热、请求三处共用同一份几何，保证「画的」和「取的」永远对齐。
    private func tileRange(
        for block: Block,
        viewportWidth: CGFloat,
        offset: CGFloat
    ) -> ClosedRange<Int>? {
        let side = trackHeight
        let span = max(block.drawWidth, side)
        let tiles = max(1, Int(ceil(span / side)))
        // 视口相对本片段左边缘的偏移；只铺看得见的几格
        let localStart = max(0, offset - block.drawX)
        let first = max(0, Int(floor(localStart / side)) - 2)
        let last = min(tiles - 1, Int(floor((localStart + viewportWidth) / side)) + 2)
        guard first <= last else { return nil }
        return first...last
    }

    /// 胶片条（V6.53）。
    /// 关键约束：这个视图的宽度只能是「可见格数 × 69」，不能是片段总宽。
    /// 之前把整条胶片铺成 block.drawWidth，放大到 ×16 时这一层有六千多点、三倍图快两万像素，
    /// 超过 Core Animation 单层上限，整条轨道直接渲染不出来 —— 就是「放大后一片黑」的真因。
    @MainActor
    @ViewBuilder
    private func filmstrip(
        for block: Block,
        viewportWidth: CGFloat,
        total: Double,
        pps: CGFloat,
        offset: CGFloat
    ) -> some View {
        let _ = frameRevision
        let side = trackHeight
        if let range = tileRange(for: block, viewportWidth: viewportWidth, offset: offset) {
            // 从可见首格到片段末尾还剩多少宽：HStack 只铺这么宽再裁掉，
            // 既不会铺到片段之外（末尾那格可能只露出一半），也不会把整条片段铺满。
            // 上限再按「本屏格数 × 格宽」夹一次：长片放到最大档时 drawWidth 能有十万点，
            // 直接拿它当 frame 宽度会让这一层的 backing store 超过 CA 单层上限，整条胶片消失。
            let remaining = min(
                CGFloat(range.count) * side,
                max(side, block.drawWidth - CGFloat(range.lowerBound) * side)
            )
            if isAudio {
                HStack(spacing: 0) {
                    ForEach(range, id: \.self) { index in
                        ZStack {
                            Color(white: 0.12)
                            Image(systemName: "music.note")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.32))
                        }
                        .frame(width: side, height: side)
                        .clipShape(
                            UnevenRoundedRectangle(
                                topLeadingRadius: index == range.lowerBound && range.lowerBound == 0 ? 6 : 0,
                                bottomLeadingRadius: index == range.lowerBound && range.lowerBound == 0 ? 6 : 0,
                                bottomTrailingRadius: index == range.upperBound
                                    && CGFloat(range.upperBound + 1) * side <= block.drawWidth + 0.5 ? 6 : 0,
                                topTrailingRadius: index == range.upperBound
                                    && CGFloat(range.upperBound + 1) * side <= block.drawWidth + 0.5 ? 6 : 0,
                                style: .continuous
                            )
                        )
                    }
                }
                .frame(width: remaining, height: side, alignment: .leading)
                .clipped()
            } else {
            HStack(spacing: 0) {
                ForEach(range, id: \.self) { index in
                    let time = snappedSampleTime(
                        contentX: block.drawX + CGFloat(index) * side,
                        pps: pps,
                        total: total
                    )
                    FilmstripTile(
                        image: frameAt(time),
                        side: side,
                        roundLeft: index == range.lowerBound && range.lowerBound == 0,
                        roundRight: index == range.upperBound
                            && CGFloat(range.upperBound + 1) * side <= block.drawWidth + 0.5
                    )
                }
            }
            .frame(width: remaining, height: side, alignment: .leading)
            .clipped()
            }
        }
    }

    private struct FilmstripTile: View {
        let image: UIImage?
        let side: CGFloat
        /// 片段首/尾那一格才需要圆角，中间格保持直角，避免把片段中间的缝切成圆角
        var roundLeft = false
        var roundRight = false

        var body: some View {
            ZStack {
                // 占位色和轨道底色一致，极短空档不会闪出一块亮灰
                Color.white.opacity(0.05)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: side, height: side)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: roundLeft ? 6 : 0,
                    bottomLeadingRadius: roundLeft ? 6 : 0,
                    bottomTrailingRadius: roundRight ? 6 : 0,
                    topTrailingRadius: roundRight ? 6 : 0,
                    style: .continuous
                )
            )
        }
    }

}
