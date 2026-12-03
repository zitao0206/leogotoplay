import AppKit
import SwiftUI

/// 封面设置页的现场（V6.13）：缩略图条 + 当前操作台上的图 + 裁剪 / 撤销 / 重做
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

    /// 默认每隔 5 秒取一张；超长片子（> 20 分钟）按等分放宽，条子里不会出现上千张
    static let defaultStep: Double = 5
    static let maxThumbs = 240

    @Published var thumbs: [Thumb] = []
    @Published var selectedIndex: Int?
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

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var canReset: Bool { !isImportedImage && image !== baseImage }
    var selectedTime: Double? {
        guard let index = selectedIndex, thumbs.indices.contains(index) else { return nil }
        return thumbs[index].time
    }

    // MARK: - 载入

    /// 条子里的时间点：成片 0 秒起，每 5 秒一张
    static func thumbTimes(duration: Double) -> [Double] {
        guard duration > 0 else { return [0] }
        let step = max(defaultStep, duration / Double(maxThumbs))
        var times: [Double] = []
        var t = 0.0
        while t < duration - 0.05 {
            times.append((t * 1000).rounded() / 1000)
            t += step
        }
        if times.isEmpty { times = [0] }
        return times
    }

    /// 打开页面：先把条子铺出来，再把默认那一帧（首帧 / 上次选的帧 / 已有封面）放上操作台
    func start(editor: MacEditorModel, restoreTime: Double?) async {
        let duration = max(editor.outputDuration, 0.01)
        let times = Self.thumbTimes(duration: duration)
        thumbs = times.enumerated().map { Thumb(id: $0.offset, time: $0.element, image: nil) }

        // 默认选中：上次设封面用的那一秒 → 否则首帧
        let target = min(max(0, restoreTime ?? 0), max(0, duration - 0.01))
        selectedIndex = times.indices.min { abs(times[$0] - target) < abs(times[$1] - target) }
        isImportedImage = false
        await loadImage(at: target, editor: editor)

        // 条子：边出边上屏，不挡操作台
        Task { [weak self] in
            await editor.coverThumbs(atTimeline: times, maxSize: 128) { index, cgImage in
                guard let self, self.thumbs.indices.contains(index) else { return }
                self.thumbs[index].image = cgImage
            }
        }
    }

    /// 点条子里的某一帧
    func select(index: Int, editor: MacEditorModel) async {
        guard thumbs.indices.contains(index), index != selectedIndex || isImportedImage else { return }
        selectedIndex = index
        isImportedImage = false
        isCropping = false
        await loadImage(at: thumbs[index].time, editor: editor)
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
        selectedIndex = nil
        isImportedImage = true
        isCropping = false
        // 大图先压到 1920 以内：封面本来就不用原尺寸，省内存也省盘
        image = nsImage.resized(toMaxSide: 1920)
        baseImage = image
        undoStack.removeAll()
        redoStack.removeAll()
        cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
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
