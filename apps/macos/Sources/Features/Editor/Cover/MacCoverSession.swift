import AppKit
import SwiftUI

/// 封面设置页的现场（V6.13）：帧条 + 当前操作台上的图 + 裁剪 / 撤销 / 重做
@MainActor
final class MacCoverSession: ObservableObject {
    struct Thumb: Identifiable, Equatable {
        let id: Int
        let time: Double
        var image: CGImage?

        static func == (lhs: Thumb, rhs: Thumb) -> Bool {
            lhs.id == rhs.id && lhs.time == rhs.time
        }
    }

    /// 帧条一格的目标宽度：条子按容器宽度均分整条时间轴，格数随窗口宽度走
    static let cellWidth: CGFloat = 56
    static let maxCells = 240

    @Published var thumbs: [Thumb] = []
    /// 选中的时间点（成片时间轴上的秒）。帧条既是预览也是进度条，点哪儿就是哪一秒
    @Published var selectedTime: Double = 0
    /// 操作台上的图（裁剪后就是裁好的那张）
    @Published var image: NSImage?
    /// 这一步选择的原图（「重置」回到它）
    @Published var baseImage: NSImage?
    @Published var isLoadingImage = false
    /// 当前图是导入的本地图片（不是视频帧），存封面时不记时间点
    @Published var isImportedImage = false
    @Published var isCropping = false
    /// 裁剪框（归一化，原点在图片左上）
    @Published var cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    @Published var errorText: String?

    var undoStack: [NSImage] = []
    var redoStack: [NSImage] = []
    var loadToken = 0
    var duration: Double = 1
    var preparedCount = 0
    var generationID = 0

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var canReset: Bool { !isImportedImage && image !== baseImage }

    // MARK: - 载入

    /// 打开页面：先把默认那一帧（首帧 / 上次选的秒 / 已有封面的时间）放上操作台
    func start(editor: MacEditorModel, restoreTime: Double?) async {
        duration = max(editor.outputDuration, 0.01)
        // 默认选中：上次设封面用的那一秒 → 否则首帧
        selectedTime = min(max(0, restoreTime ?? 0), max(0, duration - 0.01))
        isImportedImage = false
        await loadImage(at: selectedTime, editor: editor)
    }

    /// 帧条铺满：把整条时间轴等分成 count 格，每格取正中间那一帧（宽度变了就重铺）
    func prepareStrip(cellCount: Int, editor: MacEditorModel) async {
        let count = max(4, min(cellCount, Self.maxCells))
        guard count != preparedCount || thumbs.isEmpty else { return }
        preparedCount = count
        let step = duration / Double(count)
        thumbs = (0..<count).map { index in
            Thumb(id: index, time: min((Double(index) + 0.5) * step, max(0, duration - 0.01)), image: nil)
        }

        generationID += 1
        let gid = generationID
        let times = thumbs.map(\.time)
        // 条子：边出边上屏，不挡操作台
        Task { [weak self] in
            await editor.coverThumbs(atTimeline: times, maxSize: 128) { index, cgImage in
                guard let self, self.generationID == gid, self.thumbs.indices.contains(index) else { return }
                self.thumbs[index].image = cgImage
            }
        }
    }

    /// 点 / 拖帧条：`commit == false` 时先拿最近那一格的成图顶上（拖动不卡），
    /// 松手（commit）再去解这一秒的完整帧投到操作台
    func scrub(to time: Double, commit: Bool, editor: MacEditorModel) async {
        let clamped = min(max(0, time), max(0, duration - 0.001))
        selectedTime = clamped
        isImportedImage = false
        isCropping = false
        if !commit {
            if let thumb = nearestThumb(to: clamped)?.image {
                image = NSImage(cgImage: thumb, size: NSSize(width: thumb.width, height: thumb.height))
            }
            return
        }
        await loadImage(at: clamped, editor: editor)
    }

    private func nearestThumb(to time: Double) -> Thumb? {
        guard !thumbs.isEmpty else { return nil }
        let ratio = duration > 0 ? time / duration : 0
        let index = min(thumbs.count - 1, max(0, Int(ratio * Double(thumbs.count))))
        return thumbs[index]
    }

    func loadImage(at time: Double, editor: MacEditorModel) async {
        loadToken += 1
        let token = loadToken
        isLoadingImage = true
        let cgImage = await editor.coverFrame(atTimeline: time, maxSize: 1920)
        guard token == loadToken else { return }
        isLoadingImage = false
        guard let cgImage else {
            errorText = T("这一帧读不出来，换一帧试试")
            return
        }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        image = nsImage
        baseImage = nsImage
        undoStack.removeAll()
        redoStack.removeAll()
        cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    }

    func importImage(url: URL) {
        guard let nsImage = NSImage(contentsOf: url) else {
            errorText = T("这张图片打不开，换一张试试")
            return
        }
        loadToken += 1
        isImportedImage = true
        isCropping = false
        // 大图先压到 1920 以内：封面本来就不用原尺寸，省内存也省盘
        image = nsImage.resized(toMaxSide: 1920)
        baseImage = image
        undoStack.removeAll()
        redoStack.removeAll()
        cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    }

    /// 删掉导入的封面后回到「取帧」模式：用当前选中的那一秒重新载入完整画面
    func revertToFrame(editor: MacEditorModel) async {
        isImportedImage = false
        isCropping = false
        undoStack.removeAll()
        redoStack.removeAll()
        let clamped = min(max(0, selectedTime), max(0, duration - 0.01))
        await loadImage(at: clamped, editor: editor)
    }

    // MARK: - 裁剪 / 撤销 / 重置

    func beginCrop() {
        guard image != nil else { return }
        cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        isCropping = true
    }

    func cancelCrop() {
        isCropping = false
    }

    func commitCrop() {
        guard isCropping, let current = image else { return }
        let rect = cropRect.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        // 太小当误触，直接忽略
        guard rect.width > 0.02, rect.height > 0.02, let cropped = current.cropped(toNormalized: rect) else {
            isCropping = false
            return
        }
        pushUndo(current)
        image = cropped
        isCropping = false
    }

    /// 裁完的图就是新的基准：撤销回去的是裁剪前的完整图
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

    /// 重置：回到这次选择的原图（视频帧 / 导入的图片），裁剪全撤掉
    func reset() {
        guard let base = baseImage, let current = image else { return }
        guard current !== base else { return }
        pushUndo(current)
        image = base
        isCropping = false
    }

    private func pushUndo(_ state: NSImage) {
        undoStack.append(state)
        // 大图很占地方，堆到 12 步就够用了
        if undoStack.count > 12 { undoStack.removeFirst(undoStack.count - 12) }
        redoStack.removeAll()
    }

    // MARK: - 保存

    func save(editor: MacEditorModel) -> Bool {
        guard let image else { return false }
        let time = isImportedImage ? nil : selectedTime
        return editor.saveCover(image, at: time)
    }
}

// MARK: - 图片工具

extension NSImage {
    func cgImageCopy() -> CGImage? {
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// 按归一化矩形（原点左上）裁一刀
    func cropped(toNormalized rect: CGRect) -> NSImage? {
        guard let cg = cgImageCopy() else { return nil }
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        let pixelRect = CGRect(
            x: (rect.minX * width).rounded(),
            y: (rect.minY * height).rounded(),
            width: (rect.width * width).rounded(),
            height: (rect.height * height).rounded()
        ).intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard pixelRect.width >= 2, pixelRect.height >= 2, let cropped = cg.cropping(to: pixelRect) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }

    /// 长边压到 maxSide 以内（导入 4K 大图时用）
    func resized(toMaxSide maxSide: CGFloat) -> NSImage {
        guard let cg = cgImageCopy() else { return self }
        let longest = CGFloat(max(cg.width, cg.height))
        guard longest > maxSide else { return self }
        let scale = maxSide / longest
        let target = CGSize(width: (CGFloat(cg.width) * scale).rounded(), height: (CGFloat(cg.height) * scale).rounded())
        guard let context = CGContext(
            data: nil,
            width: Int(target.width),
            height: Int(target.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return self }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(origin: .zero, size: target))
        guard let scaled = context.makeImage() else { return self }
        return NSImage(cgImage: scaled, size: target)
    }
}
