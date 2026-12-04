import SwiftUI
import LeogotoPlayCore

/// iOS 封面设置页的现场（V6.15）：帧条 + 操作台上的图 + 常驻裁剪框 + 撤销 / 重做 / 重置 / 导入本地图片。
/// 裁剪不再是单独的「裁剪模式」：预览上一直挂着裁剪框，拖完即生效，撤销 / 重做只在裁剪框上回退。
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

    /// 帧条默认每隔 5 秒一张
    static let step: Double = 5

    /// 不裁：整帧就是封面
    static let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)

    @Published var thumbs: [Thumb] = []
    /// 选中的时间点（成片时间轴上的秒）
    @Published var selectedTime: Double = 0
    /// 操作台上的原图（裁剪在保存 / 预览时按 cropRect 现场裁，不改这张图）
    @Published var image: UIImage?
    @Published var isLoadingImage = false
    /// 当前图是导入的本地图片（不是视频帧），存封面时不记时间点
    @Published var isImportedImage = false
    /// 裁剪框（归一化，原点在图片左上）
    @Published var cropRect = IOSCoverSession.fullCrop
    @Published var errorText: String?

    private var undoRects: [CGRect] = []
    private var redoRects: [CGRect] = []
    private var preDragRect: CGRect?
    private var loadToken = 0
    private(set) var duration: Double = 1
    private var stripGeneration = 0

    var canUndo: Bool { !undoRects.isEmpty }
    var canRedo: Bool { !redoRects.isEmpty }
    var canReset: Bool { cropRect != Self.fullCrop }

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
            return
        }
        isImportedImage = false
        await loadImage(at: selectedTime, editor: editor)
        await prepareStrip(editor: editor)
    }

    /// 帧条按固定 5 秒步长铺，从 0 秒开始：第一格就是首帧，也是默认选中的那一格
    func prepareStrip(editor: EditorViewModel) async {
        let count = max(1, Int((duration / Self.step).rounded(.up)))
        guard thumbs.count != count else { return }
        stripGeneration += 1
        let generation = stripGeneration
        thumbs = (0..<count).map { index in
            let time = min(Double(index) * Self.step, max(0, duration - 0.01))
            return Thumb(id: index, time: time, image: nil)
        }
        let times = thumbs.map(\.time)
        await editor.coverStripImages(times: times, maxSide: 200) { [weak self] index, image in
            guard let self, self.stripGeneration == generation, self.thumbs.indices.contains(index) else { return }
            self.thumbs[index].image = image
        }
    }

    /// 点某一格：选中那一秒并把完整帧放上操作台
    func select(_ thumb: Thumb, editor: EditorViewModel) async {
        selectedTime = thumb.time
        isImportedImage = false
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
        resetCropHistory()
    }

    // MARK: - 导入图片

    func importImage(_ imported: UIImage) {
        loadToken += 1
        let big = imported.downsampled(maxSide: 1920) ?? imported
        setImported(big)
    }

    private func setImported(_ imported: UIImage) {
        isImportedImage = true
        image = imported
        resetCropHistory()
    }

    private func resetCropHistory() {
        cropRect = Self.fullCrop
        undoRects.removeAll()
        redoRects.removeAll()
        preDragRect = nil
    }

    /// 删封面后回到首帧
    func resetAfterCoverDeleted(editor: EditorViewModel) async {
        selectedTime = 0
        isImportedImage = false
        if let first = thumbs.first {
            await select(first, editor: editor)
        } else {
            await loadImage(at: 0, editor: editor)
        }
    }

    // MARK: - 裁剪 / 撤销

    /// 拖动开始：记下拖之前的框，松手时框真的变了才压一条撤销
    func beginCropDrag() {
        preDragRect = cropRect
    }

    func endCropDrag() {
        guard let start = preDragRect else { return }
        preDragRect = nil
        guard start != cropRect else { return }
        pushUndo(start)
    }

    /// 直接改裁剪框（调试 / 代码里置位），同样进撤销栈
    func setCrop(_ rect: CGRect) {
        let clamped = rect.standardized.intersection(Self.fullCrop)
        guard clamped != cropRect, clamped.width > 0.02, clamped.height > 0.02 else { return }
        pushUndo(cropRect)
        cropRect = clamped
    }

    /// 重置：裁剪框回到整帧
    func reset() {
        guard canReset else { return }
        pushUndo(cropRect)
        cropRect = Self.fullCrop
    }

    func undo() {
        guard let previous = undoRects.popLast() else { return }
        redoRects.append(cropRect)
        cropRect = previous
    }

    func redo() {
        guard let next = redoRects.popLast() else { return }
        undoRects.append(cropRect)
        cropRect = next
    }

    private func pushUndo(_ rect: CGRect) {
        undoRects.append(rect)
        // 只是一串矩形，留 30 步够用了
        if undoRects.count > 30 { undoRects.removeFirst(undoRects.count - 30) }
        redoRects.removeAll()
    }

    // MARK: - 保存

    /// 保存时按裁剪框裁一次，落盘的封面就是裁好的画面
    func save(editor: EditorViewModel) -> Bool {
        guard let image else { return false }
        let rect = cropRect.standardized.intersection(Self.fullCrop)
        let output: UIImage
        if rect == Self.fullCrop {
            output = image
        } else {
            output = image.cropped(toNormalized: rect) ?? image
        }
        let time: Double? = isImportedImage ? nil : selectedTime
        return editor.saveCover(output, at: time)
    }
}
