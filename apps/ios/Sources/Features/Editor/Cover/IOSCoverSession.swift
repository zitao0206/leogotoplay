import SwiftUI
import LeogotoPlayCore

/// iOS 封面设置页的现场（V6.14）：帧条 + 操作台上的图 + 裁剪 / 撤销 / 重做 / 重置 / 导入本地图片。
@MainActor
final class IOSCoverSession: ObservableObject {
    struct Thumb: Identifiable, Equatable {
        let id: Int
        let time: Double
        var image: UIImage?

        static func == (lhs: Thumb, rhs: Thumb) -> Bool {
            lhs.id == rhs.id && lhs.time == rhs.time
        }
    }

    /// 帧条最多铺这么多格
    static let maxStripCount = 30

    @Published var thumbs: [Thumb] = []
    /// 选中的时间点（成片时间轴上的秒）
    @Published var selectedTime: Double = 0
    /// 操作台上的图（裁剪后就是裁好的那张）
    @Published var image: UIImage?
    /// 这一步选择的原图（撤销栈回到它）
    @Published var baseImage: UIImage?
    @Published var isLoadingImage = false
    /// 当前图是导入的本地图片（不是视频帧），存封面时不记时间点
    @Published var isImportedImage = false
    /// 导入的那张本地图片本身：选了视频帧也不丢，帧条的「+」格保留它，滑回去还能再用
    @Published var importedImage: UIImage?
    @Published var isCropping = false
    /// 裁剪框（归一化，原点在图片左上）
    @Published var cropRect = IOSCoverSession.defaultCrop
    @Published var errorText: String?

    static let defaultCrop = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)

    private var undoStack: [UIImage] = []
    private var redoStack: [UIImage] = []
    private var loadToken = 0
    private(set) var duration: Double = 1
    private var stripGeneration = 0

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    // MARK: - 载入

    /// 打开页面：默认首帧 / 上次设封面用的那一秒 / 已有的导入封面
    func start(editor: EditorViewModel) async {
        duration = max(editor.outputDuration, 0.01)
        let record = VideoCoverStore.shared.record(for: editor.coverKey)
        selectedTime = min(max(0, record?.time ?? 0), max(0, duration - 0.01))

        // 当前封面本来就是「导入的本地图片」：直接带着它进页面，别退回视频帧
        if record?.time == nil, record != nil,
           let data = VideoCoverStore.shared.imageData(for: editor.coverKey),
           let imported = UIImage(data: data) {
            setImported(imported)
            // 封面是导入图，帧条还是要铺：视频帧一样能点、能换回某一帧
            await prepareStrip(editor: editor)
            return
        }
        isImportedImage = false
        await loadImage(at: selectedTime, editor: editor)
        await prepareStrip(editor: editor)
    }

    /// 帧条取样：30 秒以上的视频全程均分 30 格（首尾都占）；不足 30 秒的按每 1 秒一格
    /// （5 秒 5 张、4 秒 4 张、1 秒 1 张）
    static func stripTimes(for duration: Double) -> [Double] {
        let safe = max(duration, 0.01)
        let last = max(0, safe - 0.01)
        guard safe >= Double(maxStripCount) else {
            let count = max(1, Int(safe.rounded(.up)))
            return (0..<count).map { min(Double($0), last) }
        }
        // 均分：首格 0 秒、末格贴片尾，中间等距
        let step = last / Double(maxStripCount - 1)
        return (0..<maxStripCount).map { index in
            min(Double(index) * step, last)
        }
    }

    /// 帧条铺格子：时间点由 `stripTimes` 决定，横向可滚，点哪格换哪一帧
    func prepareStrip(editor: EditorViewModel) async {
        let times = Self.stripTimes(for: duration)
        // 只是重进页面、取样点一点没变才沿用已解好的图；
        // 剪辑页剪过（分割 / 删除）后总时长变了，取样点跟着变，必须重铺，否则还是原片的帧
        if thumbs.count == times.count, thumbs.map(\.time) == times { return }
        stripGeneration += 1
        let generation = stripGeneration
        thumbs = times.enumerated().map { index, time in
            Thumb(id: index, time: time, image: nil)
        }
        await editor.coverStripImages(times: times, maxSide: 200) { [weak self] index, image in
            guard let self, self.stripGeneration == generation, self.thumbs.indices.contains(index) else { return }
            self.thumbs[index].image = image
        }
    }

    /// 点某一格：选中那一秒并把完整帧放上操作台
    func select(_ thumb: Thumb, editor: EditorViewModel) async {
        selectedTime = thumb.time
        isImportedImage = false
        isCropping = false
        // 先拿格子上的小图顶着，完整帧到了再换，点哪一格立刻有反馈
        if let small = thumb.image { image = small }
        await loadImage(at: thumb.time, editor: editor)
    }

    private func loadImage(at time: Double, editor: EditorViewModel) async {
        loadToken += 1
        let token = loadToken
        isLoadingImage = true
        let loaded = await editor.coverFrame(atOutputTime: time, maxSide: 1920)
        guard token == loadToken else { return }
        isLoadingImage = false
        guard let loaded else {
            errorText = L("这一帧读不出来，换一帧试试")
            return
        }
        image = loaded
        baseImage = loaded
        undoStack.removeAll()
        redoStack.removeAll()
        cropRect = Self.defaultCrop
    }

    // MARK: - 导入图片 / 重置

    func importImage(_ imported: UIImage) {
        loadToken += 1
        let big = imported.downsampled(maxSide: 1920) ?? imported
        setImported(big)
    }

    private func setImported(_ imported: UIImage) {
        isImportedImage = true
        importedImage = imported
        isCropping = false
        image = imported
        baseImage = imported
        undoStack.removeAll()
        redoStack.removeAll()
        cropRect = Self.defaultCrop
    }

    /// 帧条指针滑回「+」格：重新用回导入的那张本地图片
    func selectImported() {
        guard let imported = importedImage else { return }
        loadToken += 1
        isLoadingImage = false
        isImportedImage = true
        isCropping = false
        image = imported
        baseImage = imported
        undoStack.removeAll()
        redoStack.removeAll()
        cropRect = Self.defaultCrop
    }

    /// 删掉导入的封面后回到「从画面取帧」（对齐 Mac 端 `revertToFrame`）：
    /// 操作台换回当前时间点那一帧，「+」格退回空态，底部也不再说「当前使用导入的图片」。
    func revertToFrame(editor: EditorViewModel) async {
        importedImage = nil
        isImportedImage = false
        isCropping = false
        undoStack.removeAll()
        redoStack.removeAll()
        let clamped = min(max(0, selectedTime), max(0, duration - 0.01))
        await loadImage(at: clamped, editor: editor)
    }

    // MARK: - 裁剪 / 撤销

    func beginCrop() {
        guard image != nil else { return }
        cropRect = Self.defaultCrop
        isCropping = true
    }

    func cancelCrop() {
        isCropping = false
    }

    func commitCrop() {
        guard isCropping, let current = image else { return }
        let rect = cropRect.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard rect.width > 0.02, rect.height > 0.02, let cropped = current.cropped(toNormalized: rect) else {
            isCropping = false
            return
        }
        pushUndo(current)
        image = cropped
        isCropping = false
    }

    func undo() {
        guard let previous = undoStack.popLast(), let current = image else { return }
        redoStack.append(current)
        image = previous
        isCropping = false
    }

    func redo() {
        guard let next = redoStack.popLast(), let current = image else { return }
        undoStack.append(current)
        image = next
        isCropping = false
    }

    private func pushUndo(_ state: UIImage) {
        undoStack.append(state)
        // 大图很占地方，堆到 12 步就够用了
        if undoStack.count > 12 { undoStack.removeFirst(undoStack.count - 12) }
        redoStack.removeAll()
    }

    // MARK: - 保存

    func save(editor: EditorViewModel) -> Bool {
        guard let image else { return false }
        let time: Double? = isImportedImage ? nil : selectedTime
        return editor.saveCover(image, at: time)
    }
}
