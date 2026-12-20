import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoCoolKit

extension MacEditorModel {
    // MARK: 帧缓存（V2.8.17）：以「素材 + 量化时间」为键，跨缩放档位复用

    /// 素材时间量化到 1/60s：不同档位取到同一时刻时共用一张图
    static let frameQuantum = 1.0 / 60
    /// 内存上限（200×200 的 CGImage ≈ 160KB，500 张 ≈ 80MB）
    static let frameCacheLimit = 500
    static let frameCacheTrimCount = 100

    struct SourceFrameKey: Hashable {
        let sourceID: UUID
        let tick: Int
    }


    private static func frameTick(_ seconds: Double) -> Int {
        Int((max(0, seconds) / frameQuantum).rounded())
    }

    func cachedSourceFrame(_ sourceID: UUID, time: Double) -> CGImage? {
        let key = SourceFrameKey(sourceID: sourceID, tick: Self.frameTick(time))
        guard let image = sourceFrames[key] else { return nil }
        // V2.11.1（P2.1）：命中即记为最近使用（近似 LRU）——
        // 以前按插入顺序剪枝，换档复用的热点帧反而最先被误删，缓存命中率崩塌
        if let idx = sourceFrameOrder.firstIndex(of: key) {
            sourceFrameOrder.remove(at: idx)
            sourceFrameOrder.append(key)
        }
        return image
    }

    func storeSourceFrame(_ image: CGImage, sourceID: UUID, time: Double, persistToDisk: Bool = true) {
        let key = SourceFrameKey(sourceID: sourceID, tick: Self.frameTick(time))
        if sourceFrames[key] == nil {
            sourceFrameOrder.append(key)
            if sourceFrameOrder.count > Self.frameCacheLimit {
                let overflow = min(Self.frameCacheTrimCount, sourceFrameOrder.count - Self.frameCacheLimit)
                for stale in sourceFrameOrder.prefix(overflow) { sourceFrames[stale] = nil }
                sourceFrameOrder.removeFirst(overflow)
            }
        }
        sourceFrames[key] = image
        // V2.11.2（P2.2）：新解出的帧异步落盘（同一路径只排一次），跨会话 / 极限缩放复用；
        // 从磁盘回填的帧（persistToDisk = false）不用再写回去
        if persistToDisk {
            FilmstripDiskCache.shared.scheduleStore(
                image, sourceID: sourceID,
                sourceURL: materialTracks[sourceID]?.asset.url,
                tick: key.tick)
        }
    }

    /// 距 time 最近的已缓存帧（±tolerance 内，最多探 8 个刻度），用作换档时的占位图。
    /// V2.11.1（P1）：探测从 40 降到 8——容差本来就是 step/2，40 次纯属过度，深缩放时白烧主线程。
    func nearestSourceFrame(_ sourceID: UUID, time: Double, tolerance: Double) -> CGImage? {
        if let exact = cachedSourceFrame(sourceID, time: time) { return exact }
        let maxProbe = min(8, max(1, Int(tolerance / Self.frameQuantum)))
        for offset in 1...maxProbe {
            let delta = Double(offset) * Self.frameQuantum
            if let image = cachedSourceFrame(sourceID, time: time + delta) { return image }
            if let image = cachedSourceFrame(sourceID, time: time - delta) { return image }
        }
        return nil
    }

    /// 打开时的现场（load() 里消费）
    /// V2.8.14：缩略图基准（第一次拖进时间轴的视频时长）


    var hasClips: Bool { !clips.isEmpty }
    var hasMaterials: Bool { !materials.isEmpty }
}

extension MacEditorModel {
    // MARK: - 时间轴缩放（V2.7.6：全部由缩略图间隔驱动）

    /// 正方形缩略图边长（= 轨道高度，MacTimelineView 的 trackHeight 用同一个常量）
    static let thumbnailSide: Double = 87
    /// 默认档：整段 t 秒取 8 张，即每 t/8 秒一张（从第一帧起算）
    static let thumbnailsAtDefault: Double = 8
    /// 缩小一档间隔 ×2：t/4、t/2（t/2 已是最小密度；再放大仍按 1.5 递进，逻辑不变）
    static let zoomOutStep: Double = 2
    static let maxZoomOutLevels: Double = 2
    /// 剪辑后为了保持「每秒像素不变」允许停到更稀的档位（界面上的缩小按钮仍只到 2 档）
    static let maxScaleOutLevels: Double = 5
    /// 放大一档按「当前档位 × 1.5」继续缩：t/(16·1.5)、t/(16·1.5²)…
    static let zoomInStep: Double = 1.5
    /// 最密：1/30s，即每秒 30 帧——到这一档就是极限
    static let minThumbnailInterval: Double = 1.0 / 30

    /// 时间轴可视宽度（由 MacTimelineView 上报，用于算可视窗口与内容落点）
    /// 还原现场时希望时间轴滚到的播放头时间，视图拿到可视宽度后消费一次

    /// 默认间隔：整段时长除以 8（只用于「每秒像素」这条全局尺度）
    /// V2.8.14：缩略图基准 —— 第一次拖进时间轴的那条视频的时长 t1，间隔固定为 t1/8；
    /// 之后拖进来的段按同一个间隔算张数（t2/(t1/8)），不再按整条时间轴摊 8 张

    var baseThumbnailInterval: Double {
        let anchor = filmAnchorDuration ?? clips.first?.outputDuration ?? outputDuration
        return max(anchor / Self.thumbnailsAtDefault, Self.minThumbnailInterval)
    }

    /// 当前间隔（秒）：由档位和整段时长算出来，不单独存，避免裁完片段后还留着旧时长的间隔
    var thumbnailInterval: Double {
        let base = baseThumbnailInterval
        let raw: Double
        if zoomLevel >= 0 {
            raw = base / pow(Self.zoomInStep, zoomLevel)
        } else {
            raw = base * pow(Self.zoomOutStep, -zoomLevel)
        }
        // 上限留宽一点：剪辑后为了「每秒像素不变」可能短暂越过按钮的缩小边界
        return min(max(raw, Self.minThumbnailInterval), base * pow(Self.zoomOutStep, Self.maxScaleOutLevels))
    }

    /// 每秒像素由间隔反推：一张正方形缩略图正好占一个间隔的宽度，胶片才严丝合缝
    var pixelsPerSecond: CGFloat { CGFloat(Self.thumbnailSide / thumbnailInterval) }
    var pps: Double { Self.thumbnailSide / thumbnailInterval }

    var canZoomIn: Bool { thumbnailInterval > Self.minThumbnailInterval + 1e-9 }
    var canZoomOut: Bool { zoomLevel > -Self.maxZoomOutLevels + 1e-6 }

    /// 唯一缩放入口：档位与捏合都走这里
    func setZoomLevel(_ level: Double) {
        let base = baseThumbnailInterval
        // 剪辑后可能停在比按钮更稀的档位，捏合/按钮都不应该把它硬拽回来
        var lv = min(max(level, -max(Self.maxZoomOutLevels, -zoomLevel)), 0)
        if level > 0 {
            // 放大到 1/30s 就是极限，档位再高也夹住
            let ceiling = base > Self.minThumbnailInterval
                ? log(base / Self.minThumbnailInterval) / log(Self.zoomInStep)
                : 0
            lv = min(level, ceiling)
        }
        guard abs(lv - zoomLevel) > 1e-6 else { return }
        zoomLevel = lv
        updateVisibleWindow(offset: timelineScrollOffset)
    }

    /// 捏合手势给的是间隔本身：先吸附到最近的离散档位，再换算回档位。
    /// V2.11.1（P0）：档位离散化后 token 只在真正跨档时变一次，
    /// 捏合过程中不再逐帧作废缩略图缓存——闪烁的大头在此消除。
    func setThumbnailInterval(_ value: Double) {
        let base = baseThumbnailInterval
        guard value > 0, base > 0 else { return }
        let snapped = Self.snappedThumbnailInterval(value, base: base)
        let level = snapped <= base
            ? log(base / snapped) / log(Self.zoomInStep)
            : -log(snapped / base) / log(Self.zoomOutStep)
        setZoomLevel(level)
    }

    /// P0：把连续的间隔吸附到最近的离散格点（base/1.5^k 或 base·2^m）
    static func snappedThumbnailInterval(_ raw: Double, base: Double) -> Double {
        guard raw > 0, base > 0 else { return raw }
        if raw <= base {
            let level = log(base / raw) / log(Self.zoomInStep)
            return base / pow(Self.zoomInStep, max(0, level.rounded()))
        }
        let level = -log(raw / base) / log(Self.zoomOutStep)
        return base * pow(Self.zoomOutStep, max(0, level.rounded()))
    }

    func zoomIn() { setZoomLevel(zoomLevel + 1) }
    func zoomOut() { setZoomLevel(zoomLevel - 1) }
    func resetZoom() { setZoomLevel(0) }
}

extension MacEditorModel {
    // MARK: - 时间轴缩略图（V2.7.4：密度随缩放档位，只生成可视窗口）

    /// 视图上报可视窗口变化（滚动 / 缩放 / 窗口尺寸变化后调用），防抖后补帧
    func updateVisibleWindow(offset: CGFloat) {
        timelineScrollOffset = offset
        guard timelineViewportWidth > 1, outputDuration > 0.1 else { return }
        let interval = thumbnailInterval
        if abs(interval - filmstripInterval) > 1e-9 {
            filmstripInterval = interval
            requestFilmstrip(resetCache: true)
            return
        }
        requestFilmstrip()
    }

    /// 与 MacTimelineView 相同的内容落点规则：左端 0，片段起点就贴在面板左边
    func timelineInset(pps: Double) -> CGFloat { MacTimelineView.leadingInset }

    /// 可视窗口 ± 一屏余量（时间轴秒）。V2.11.1（P1）：补帧与热身共用这一把尺
    func visibleSlotWindow() -> (start: Double, end: Double)? {
        guard timelineViewportWidth > 1, outputDuration > 0.1 else { return nil }
        let viewport = Double(timelineViewportWidth)
        let margin = max(2 * viewport / pps, 5)
        let visibleStart = Double(timelineScrollOffset - timelineInset(pps: pps)) / pps
        let visibleEnd = visibleStart + viewport
        return (max(0, visibleStart - margin), visibleEnd + margin)
    }

    /// P2.1：档位格点（step 升序）——放大按 1.5 递进、缩小按 ×2，token 去重后返回
    static func thumbnailLattice(base: Double) -> [(token: Int, step: Double)] {
        guard base > 0 else { return [] }
        var steps: [Int: Double] = [:]
        let ceiling = base > Self.minThumbnailInterval
            ? log(base / Self.minThumbnailInterval) / log(Self.zoomInStep)
            : 0.0
        for k in 0...max(0, Int(ceiling.rounded(.up))) {
            let step = base / pow(Self.zoomInStep, Double(k))
            guard step >= Self.minThumbnailInterval - 1e-12 else { break }
            steps[MacFilmKey.token(step)] = step
        }
        for m in 1...Int(Self.maxScaleOutLevels) {
            let step = base * pow(Self.zoomOutStep, Double(m))
            steps[MacFilmKey.token(step)] = step
        }
        return steps.map { ($0.key, $0.value) }.sorted { $0.step < $1.step }
    }

    /// P2.1：当前 step 在格点上的左右邻居（token + step），供换档借用与保留
    static func adjacentLatticeSteps(current step: Double, base: Double) -> [(token: Int, step: Double)] {
        let token = MacFilmKey.token(step)
        let lattice = thumbnailLattice(base: base)
        guard let idx = lattice.firstIndex(where: { $0.token == token }) else { return [] }
        var out: [(token: Int, step: Double)] = []
        if idx > 0 { out.append(lattice[idx - 1]) }
        if idx + 1 < lattice.count { out.append(lattice[idx + 1]) }
        return out
    }

    /// 补帧入口：`resetCache` 只用于间隔变化（作废旧槽位、掐掉在飞的取帧）；
    /// 滚动只做防抖补帧，不打断已经在跑的批，避免来回滚动时反复取消重来
    func requestFilmstrip(resetCache: Bool = false) {
        if resetCache {
            // V2.8.17：换档不再整块作废缓存——先用已缓存的素材帧（或最近邻帧）把新档位的槽位铺满，
            // 缺的那几张再异步补，所以缩小时看到的是旧图替换成新图，而不是一片空白闪烁
            filmstripGenerator?.cancelAllCGImageGeneration()
            pendingSlots.removeAll()
            provisionalSlots.removeAll()
            frameBuffer.removeAll()
            flushTask?.cancel()
            flushTask = nil
            let step = max(thumbnailInterval, Self.minThumbnailInterval)
            warmFilmstrip(fromCache: step)
            pruneFilmstrip(step: step)
            filmstripGenerationID += 1
            filmstripRetryCount = 0
        }
        let id = filmstripGenerationID
        filmstripTask?.cancel()
        filmstripTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await self?.generateFilmstrip(generationID: id)
        }
    }

    /// 换档时把新档位「可视窗口内」的槽位尽量用缓存帧填满（命中就立刻上屏）。
    /// V2.11.1（P1）：只遍历可视窗口 ± 一屏余量的槽位，不再全轴扫描——
    /// 深缩放时主线程成本从 O(全轴槽位×探测) 降到 O(可视槽位×探测)，捏合期间不再被吃满。
    func warmFilmstrip(fromCache step: Double) {
        guard !clips.isEmpty, !sourceFrames.isEmpty, let window = visibleSlotWindow() else { return }
        let token = MacFilmKey.token(step)
        // P2.1：素材帧缓存没命中时，先借相邻档位的同刻缩略图垫着（密度差 ≤1.5×，观感可接受），精确帧后台再补
        let neighbors = Self.adjacentLatticeSteps(current: step, base: baseThumbnailInterval)
        var merged = filmstrip
        var filled = 0
        var cursor = 0.0
        for clip in clips {
            let clipStart = cursor
            let clipEnd = cursor + clip.outputDuration
            cursor = clipEnd
            let from = max(window.start, clipStart)
            let to = min(window.end, clipEnd)
            guard to > from, let sourceID = clip.sourceID else { continue }
            let absFrom = clip.start + (from - clipStart) * clip.rate
            let absTo = clip.start + (to - clipStart) * clip.rate
            let ownFirst = Self.firstSourceSlot(clip.start, step: step)
            let ownLast = Self.lastSourceSlot(clip.end, step: step)
            let first = max(ownFirst, Int(floor(absFrom / step)))
            let last = min(ownLast, Int(ceil(absTo / step)))
            guard last >= first else { continue }
            for slot in first...last {
                let key = MacFilmKey(clipID: clip.id, slot: slot, step: token)
                guard merged[key] == nil else { continue }
                let time = Double(slot) * step
                if let exact = cachedSourceFrame(sourceID, time: time) {
                    merged[key] = exact
                    filled += 1
                } else if let near = nearestSourceFrame(sourceID, time: time, tolerance: step / 2) {
                    merged[key] = near
                    provisionalSlots.insert(key)
                    filled += 1
                } else if let borrowed = borrowedNeighborFrame(clipID: clip.id, slot: slot, step: step, neighbors: neighbors) {
                    merged[key] = borrowed
                    provisionalSlots.insert(key)
                    filled += 1
                }
            }
        }
        if filled > 0 { filmstrip = merged }
    }

    /// P2.1：从相邻档位的胶片里借「同一素材时刻」的缩略图（slot 按素材绝对时间换算）
    func borrowedNeighborFrame(clipID: UUID, slot: Int, step: Double,
                               neighbors: [(token: Int, step: Double)]) -> CGImage? {
        let time = Double(slot) * step
        for neighbor in neighbors {
            guard neighbor.step > 0 else { continue }
            let mapped = Int((time / neighbor.step).rounded())
            if let image = filmstrip[MacFilmKey(clipID: clipID, slot: mapped, step: neighbor.token)] {
                return image
            }
        }
        return nil
    }

    /// 结构性编辑（切割 / 向左裁剪）后按「素材时间」把旧槽位搬到新槽位：
    /// 同一张画面在新片段的哪一格，就填到那一格，避免大片灰块和随后的闪烁。
    func remapFilmstrip(clipID: UUID, oldStart: Double, newClip: MacClip, to newID: UUID? = nil) {
        let targetID = newID ?? newClip.id
        var moved: [MacFilmKey: CGImage] = [:]
        // 槽位按「素材时间」编号（slot·step 是源片里的绝对秒数），切割/裁剪不用重新编号，
        // 换到新片段的 id 下即可：两侧共用同一条刻度，缩略图在刀口处刚好被切断，不会错位。
        for (key, image) in filmstrip where key.clipID == clipID && key.step > 0 {
            let step = Double(key.step) / 1000
            let time = Double(key.slot) * step
            guard time >= newClip.start - step, time < newClip.end + step else { continue }
            moved[MacFilmKey(clipID: targetID, slot: key.slot, step: key.step)] = image
        }
        guard !moved.isEmpty else { return }
        var merged = filmstrip
        merged.merge(moved) { current, _ in current }
        filmstrip = merged
    }

    /// 槽位按素材绝对时间编号：第 k 格覆盖 [k·step, (k+1)·step)，与片段起点无关
    static func firstSourceSlot(_ start: Double, step: Double) -> Int {
        max(0, Int(floor(start / step + 1e-9)))
    }

    static func lastSourceSlot(_ end: Double, step: Double) -> Int {
        max(firstSourceSlot(end - 1e-9, step: step), Int(ceil(end / step - 1e-9)) - 1)
    }

    /// 旧档位的键已经没人渲染，条数过多时清掉：保留当前档 ±1 档
    /// （V2.11.1 / P2.1：相邻档留着，下次换档 warm 能直接借图，缩放过渡零灰块），其余整批丢掉
    func pruneFilmstrip(step: Double) {
        guard filmstrip.count > 900 else { return }
        let token = MacFilmKey.token(step)
        var keep: Set<Int> = [token]
        for neighbor in Self.adjacentLatticeSteps(current: step, base: baseThumbnailInterval) {
            keep.insert(neighbor.token)
        }
        let kept = filmstrip.filter { keep.contains($0.key.step) }
        if kept.count != filmstrip.count { filmstrip = kept }
    }

    /// 只解可视窗口 ± 一屏余量内的槽位；同档位下滚动复用缓存，不重复解码。
    /// 多素材（V2.8.6）：每个片段按自己的素材取帧，槽位键带上片段 id。
    func generateFilmstrip(generationID: Int) async {
        guard timelineViewportWidth > 1, !clips.isEmpty, let window = visibleSlotWindow() else { return }
        let windowStart = window.start
        let windowEnd = window.end

        var cursor = 0.0
        var groups: [UUID: (asset: AVURLAsset, keys: [MacFilmKey], times: [Double])] = [:]
        for clip in clips {
            let clipStart = cursor
            let clipEnd = cursor + clip.outputDuration
            cursor = clipEnd
            let from = max(windowStart, clipStart)
            let to = min(windowEnd, clipEnd)
            guard to > from, let sourceID = clip.sourceID,
                  let tracks = materialTracks[sourceID], tracks.videoTrack != nil else { continue }
            // V2.8.14：所有段共用同一个间隔（基准 t1/8，缩放档位在它上面乘倍数）
            let step = max(thumbnailInterval, Self.minThumbnailInterval)
            let token = MacFilmKey.token(step)
            // 槽位编号取「素材时间」绝对刻度：同一条素材切成的两段共用同一套槽位，
            // 刀口处不会重新起一格，缩略图是连续被切开的
            let absFrom = clip.start + (from - clipStart) * clip.rate
            let absTo = clip.start + (to - clipStart) * clip.rate
            let ownFirst = Self.firstSourceSlot(clip.start, step: step)
            let ownLast = Self.lastSourceSlot(clip.end, step: step)
            let first = max(ownFirst, Int(floor(absFrom / step)))
            let last = min(ownLast, Int(ceil(absTo / step)))
            guard last >= first else { continue }
            var group = groups[sourceID] ?? (asset: tracks.asset, keys: [], times: [])
            for slot in first...last {
                let key = MacFilmKey(clipID: clip.id, slot: slot, step: token)
                guard !pendingSlots.contains(key) else { continue }
                guard filmstrip[key] == nil || provisionalSlots.contains(key) else { continue }
                let time = Double(slot) * step
                // 缓存命中就直接上屏，不再走解码
                if let image = cachedSourceFrame(sourceID, time: time) {
                    provisionalSlots.remove(key)
                    frameBuffer[key] = image
                    continue
                }
                group.keys.append(key)
                group.times.append(time)
            }
            groups[sourceID] = group
        }
        guard !groups.isEmpty else { return }

        // V2.11.2（P2.2）：内存 miss 的槽位先批量查磁盘缓存（后台读盘，不阻塞主线程）；
        // 命中的回填内存并直接上屏，剩下真正 miss 的才进解码队列——
        // 重开项目 / 深缩放首次刷帧不再全量重新解码。重建 groups，避免边遍历边改字典。
        var rebuilt: [UUID: (asset: AVURLAsset, keys: [MacFilmKey], times: [Double])] = [:]
        for (sourceID, group) in groups {
            guard !group.keys.isEmpty else { continue }
            if Task.isCancelled { return }
            pendingSlots.formUnion(group.keys)
            let resolved = await FilmstripDiskCache.shared.loadImages(
                sourceID: sourceID,
                sourceURL: materialTracks[sourceID]?.asset.url,
                times: group.times)
            guard !Task.isCancelled, filmstripGenerationID == generationID else { return }
            var keptKeys: [MacFilmKey] = []
            var keptTimes: [Double] = []
            for (key, time) in zip(group.keys, group.times) {
                if let image = resolved[Self.frameTick(time)] {
                    storeSourceFrame(image, sourceID: sourceID, time: time, persistToDisk: false)
                    provisionalSlots.remove(key)
                    pendingSlots.remove(key)
                    frameBuffer[key] = image
                } else {
                    keptKeys.append(key)
                    keptTimes.append(time)
                }
            }
            if !keptKeys.isEmpty {
                rebuilt[sourceID] = (asset: group.asset, keys: keptKeys, times: keptTimes)
            }
        }
        groups = rebuilt
        // 磁盘命中的帧先冲上屏，不等解码
        scheduleFrameFlush()
        flushFrames()
        guard !groups.isEmpty else {
            filmstripRetryCount = 0
            return
        }

        // V2.10.1：这一轮请求了哪些槽位，跑完检查有没有空着的
        var requested: [MacFilmKey] = []

        for (sourceID, group) in groups {
            guard !group.keys.isEmpty else { continue }
            if Task.isCancelled { return }
            pendingSlots.formUnion(group.keys)
            requested.append(contentsOf: group.keys)

            // 同一素材、同一时间可能被两个片段同时请求（复制成两段），同一次取帧要回填所有键
            var keysByTime: [String: [MacFilmKey]] = [:]
            var sourcesByKey: [MacFilmKey: (sourceID: UUID, time: Double)] = [:]
            var values: [NSValue] = []
            var seen: Set<String> = []
            for (key, seconds) in zip(group.keys, group.times) {
                sourcesByKey[key] = (sourceID: sourceID, time: seconds)
                let time = CMTime(seconds: max(0, seconds), preferredTimescale: 1800)
                let signature = "\(time.value)-\(time.timescale)"
                keysByTime[signature, default: []].append(key)
                guard !seen.contains(signature) else { continue }
                seen.insert(signature)
                values.append(NSValue(time: time))
            }

            if let media = decoding[sourceID] {
                defer { pendingSlots.subtract(group.keys) }
                for (key, time) in zip(group.keys, group.times) {
                    guard !Task.isCancelled else { return }
                    guard let image = try? await media.thumbnails.thumbnail(at: time) else { continue }
                    storeSourceFrame(image, sourceID: sourceID, time: time)
                    if key.step == MacFilmKey.token(max(thumbnailInterval, Self.minThumbnailInterval)) {
                        provisionalSlots.remove(key)
                        frameBuffer[key] = image
                        scheduleFrameFlush()
                    }
                }
                continue
            }
            let generator = AVAssetImageGenerator(asset: group.asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 200, height: 200)
            // 间隔可以细到 1/30s，容差跟着缩，避免相邻帧取重
            let tolerance = CMTime(seconds: min(0.05, thumbnailInterval / 3), preferredTimescale: 1800)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            filmstripGenerator = generator

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let lock = NSLock()
                var remaining = values.count
                var finished = false
                // 只许 resume 一次：回调、超时两条路都可能先到
                func finish() {
                    lock.lock()
                    guard !finished else { lock.unlock(); return }
                    finished = true
                    lock.unlock()
                    continuation.resume()
                }
                generator.generateCGImagesAsynchronously(forTimes: values) { requestedTime, image, _, _, _ in
                    let signature = "\(requestedTime.value)-\(requestedTime.timescale)"
                    if let keys = keysByTime[signature] {
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.pendingSlots.subtract(keys)
                            guard let image else { return }
                            // 素材帧缓存不受档位作废影响：即便这一批已经过期，解出来的帧也留着给下次换档用
                            for key in keys {
                                if let source = sourcesByKey[key] {
                                    self.storeSourceFrame(image, sourceID: source.sourceID, time: source.time)
                                }
                            }
                            // V2.10.1：档位没变的帧一律收下——以前这一批只要"过期"就整批丢掉，
                            // 而丢掉之后这些槽位已经不在 pendingSlots 里，没人会再补，第二段就一直是灰块
                            let currentToken = MacFilmKey.token(max(self.thumbnailInterval, Self.minThumbnailInterval))
                            for key in keys where key.step == currentToken {
                                self.provisionalSlots.remove(key)
                                self.frameBuffer[key] = image
                            }
                            self.scheduleFrameFlush()
                        }
                    }
                    lock.lock()
                    remaining -= 1
                    let done = remaining <= 0
                    lock.unlock()
                    if done { finish() }
                }
                // 兜底：个别素材的 generator 卡住不再回调时，整条补帧链以前会永远停在这里，
                // 后面所有片段（尤其是第二段）的缩略图就再也补不上。超时先放行，空槽下一轮再补。
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 6) {
                    finish()
                }
            }
        }
        flushFrames()

        // 还有空槽（解码失败 / 超时放弃）就再来一轮，最多 3 次；都失败就交给"用素材首帧兜底"
        let missing = requested.filter { filmstrip[$0] == nil }
        guard !missing.isEmpty, !Task.isCancelled, filmstripGenerationID == generationID else {
            filmstripRetryCount = 0
            return
        }
        guard filmstripRetryCount < 3 else { return }
        filmstripRetryCount += 1
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled, filmstripGenerationID == generationID else { return }
        await generateFilmstrip(generationID: generationID)
    }

    /// 每 40ms 把缓冲里的帧一次性并进 filmstrip（一次发布 = 一次重绘）
    func scheduleFrameFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard let self else { return }
            self.flushTask = nil
            self.flushFrames()
        }
    }

    func flushFrames() {
        guard !frameBuffer.isEmpty else { return }
        var merged = filmstrip
        for (key, image) in frameBuffer { merged[key] = image }
        frameBuffer.removeAll()
        filmstrip = merged
    }

    /// 现场里的片段按素材时长校验，边界不对的一律丢掉
    func validated(_ stored: [MacClip]) -> [MacClip] {
        var out: [MacClip] = []
        for clip in stored {
            let sourceID = clip.sourceID ?? materials.first?.id
            guard let sourceID else { continue }
            // 缺源的素材没有轨道可读，但片段要留在时间轴上（显示成「媒体丢失」），
            // 时长退回存档里记的那个，用户把原文件放回去就能接着用
            let duration = materialTracks[sourceID]?.duration
                ?? materials.first { $0.id == sourceID }?.duration
                ?? 0
            guard duration > 0.05 else { continue }
            let start = min(max(clip.start, 0), duration)
            let end = min(max(clip.end, 0), duration)
            guard end - start > 0.05 else { continue }
            out.append(MacClip(id: clip.id, sourceID: sourceID, start: start, end: end,
                               groupID: clip.groupID, rotationTurns: clip.rotationTurns, speed: clip.speed))
        }
        return out
    }
}
