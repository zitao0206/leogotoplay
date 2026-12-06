import AVFoundation
import CoreGraphics
import Foundation

/// 时间轴胶片的常驻解码会话（V6.52）。
///
/// 之前每一批取帧都新建一次 `AVURLAsset` + `AVAssetImageGenerator`：对长视频说，
/// 「打开容器 → 解析 moov → 建轨道读解器」本身就比真正解那 8 张小图贵得多，
/// 而滚动时这种批次每秒要发好几次，于是解码队列永远在重新初始化，
/// 可视区里就会出现解码跟不上、格子空着 / 闪一下的现象。
///
/// 这里把 asset 和 generator 常驻下来，一批一批复用：
/// - 同一个视频只解析一次容器；
/// - 批次结束不销毁会话，下一次滚动直接提交新的时间点；
/// - 呼叫方随时可以 `cancel()` 丢掉不再需要的一批（换档 / 离开页面）。
///
/// 线程模型：`cancelled` / `batchToken` 用锁保护；系统回调线程里只读 token 做丢弃判断，
/// 不碰任何 UI。真正的 `onFrame` 回调由调用方自己切回主线程。
public final class FrameStripSession: @unchecked Sendable {

    private let lock = NSLock()
    private let url: URL
    /// 只解析一次的容器 —— 这是「每批新建 asset」时代最贵的那一步，必须全程复用
    private let asset: AVURLAsset
    private let maximumSize: CGSize
    /// generator 可换：真正取消一批时换一个新的，旧的那个连同它的回调一起丢掉。
    private var generator: AVAssetImageGenerator
    private var batchToken = 0
    private var isCancelled = false

    public init(url: URL, maximumSize: CGSize) {
        self.url = url
        self.maximumSize = maximumSize
        // 不要求精确时长：胶片只按时间点取帧，无需精确 duration，省掉一次全表扫描
        let asset = AVURLAsset(
            url: url,
            options: [AVURLAssetPreferPreciseDurationAndTimingKey: false]
        )
        self.asset = asset
        self.generator = Self.makeGenerator(asset: asset, maximumSize: maximumSize)
    }

    private static func makeGenerator(asset: AVURLAsset, maximumSize: CGSize) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        // 容差由每批请求按档位给（见 request）
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return generator
    }

    /// 提交一批时间点。
    /// - Parameters:
    ///   - secondsList: 源素材时间（秒）
    ///   - tolerance: 允许系统就近取关键帧的容差（秒）。粗档放大容差能直接命中最邻近的关键帧，
    ///                省掉「从关键帧解码到精确帧」这一步，长视频上这是最大的一笔开销。
    ///   - onFrame: 每解出一帧回调一次，index 对应 secondsList 下标，可能不在主线程
    ///   - onFinish: 整批结束（含失败 / 被取消）回调一次，一定在 onFrame 之后
    public func request(
        times secondsList: [Double],
        tolerance: TimeInterval,
        onFrame: @escaping (Int, CGImage) -> Void,
        onFinish: @escaping () -> Void
    ) {
        guard !secondsList.isEmpty else {
            onFinish()
            return
        }

        let token: Int
        let generator: AVAssetImageGenerator
        let tol = CMTime(seconds: max(0, tolerance), preferredTimescale: 600)
        lock.lock()
        batchToken &+= 1
        token = batchToken
        // 上一批可能被 cancel() 打断过，新一批重新激活会话，容器 / generator 都不重建
        isCancelled = false
        generator = self.generator
        // 容差是 generator 上的可变属性：跟取 generator 放在同一把锁里改，
        // 避免和 cancel() 换 generator 撞在一起
        generator.requestedTimeToleranceBefore = tol
        generator.requestedTimeToleranceAfter = tol
        lock.unlock()

        var times: [NSValue] = []
        // 同一时刻只请求一次，但下标可能不止一个：末尾那几格会被夹到同一个时间点，
        // 以前只把图交给第一个下标，剩下的格子永远等不到帧（尾部一直空着）。
        var indexesByKey: [String: [Int]] = [:]
        for (index, seconds) in secondsList.enumerated() {
            let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
            let key = "\(time.value)-\(time.timescale)"
            if indexesByKey[key] != nil {
                indexesByKey[key]?.append(index)
                continue
            }
            indexesByKey[key] = [index]
            times.append(NSValue(time: time))
        }

        let total = times.count
        let counter = Counter(total: total)

        generator.generateCGImagesAsynchronously(forTimes: times) { [weak self] requested, image, _, _, _ in
            guard let self else { return }
            self.lock.lock()
            let current = (token == self.batchToken) && !self.isCancelled
            self.lock.unlock()

            if current,
               let image,
               let indexes = indexesByKey["\(requested.value)-\(requested.timescale)"] {
                for index in indexes { onFrame(index, image) }
            }
            if counter.finishOne() { onFinish() }
        }
    }

    /// 丢掉当前这一批。换档 / 关闭页面时调用：旧时间点已经不代表屏幕上的格子了。
    ///
    /// V6.53：真正取消要换一个新的 generator 再 cancel 旧的。
    /// - 不能只是「标记作废」：在飞的那批仍占着解码器，651s 的长视频上一批能跑 4 秒，
    ///   新的一屏永远排在它后面（放大后一片占位的真因）。
    /// - 也不能对**复用的** generator 直接 `cancelAllCGImageGeneration()`：实测 iOS 26 上
    ///   调过一次之后，后续 `generateCGImagesAsynchronously` 的回调再也不来，整条时间轴死掉。
    /// 换新 generator 很便宜（asset 已解析好），代价只有一次对象创建。
    public func cancel() {
        lock.lock()
        batchToken &+= 1
        isCancelled = true
        let stale = generator
        generator = Self.makeGenerator(asset: asset, maximumSize: maximumSize)
        lock.unlock()
        stale.cancelAllCGImageGeneration()
    }

    /// 收尾计数：保证 onFinish 恰好一次（系统回调在取消时也会逐条回来）。
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var remaining: Int
        init(total: Int) { remaining = total }
        func finishOne() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            remaining -= 1
            return remaining <= 0
        }
    }
}
