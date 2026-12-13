import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

/// macOS 剪辑页：左边「视频列表 + 编辑区 / 时间轴」，右边播放器（导出在播放器右上角）。
struct MacEditorView: View {
    @EnvironmentObject var library: LibraryStore

    @ObservedObject var model: MacEditorModel

    @State var toast: String?
    @State var isImporting = false
    /// 时间轴的横向滚动位置（由下面的滑杆控制）
    @State var timelineOffset: CGFloat = 0
    /// 时间轴可视宽度（时间轴上报，缩放时用于夹取偏移）
    @State var timelineWidth: CGFloat = 0
    /// 素材区里选中的素材（V2.8.5：支持 ⌘ 多选后删除）
    @State var selectedMaterialIDs: Set<UUID> = []
    /// 鼠标是否停在可选中对象（素材 cell / 时间轴片段）上：点其他区域时据此清空选中
    @State var pointerTracker = EditorPointerTracker()
    /// 导出弹框：配置页和进度页共用同一个 sheet 窗口，靠 `exportPhase` 切换内容。
    /// 以前挂了两个 `.sheet`，Mac 上两个 sheet 抢同一个窗口，点「导出」时会出现配置页被吞掉 / 进度页不弹的情况。
    @State var isExportFlowPresented = false
    /// 用户已经点了「取消导出」：这时要允许弹框立刻关掉，不能再被「导出中禁止关闭」挡住
    @State var isCancellingExport = false
    @State var exportPhase: MacExportPhase = .config
    @State var exportDraft = MacExportOptions.defaultOptions(title: "")
    /// 导出失败文案（弹框内展示，不走全局 alert）
    @State var exportErrorText: String?
    /// 这次导出的配置：跳过损坏片段后按同一套参数重导
    @State var lastExportOptions: MacExportOptions?
    /// 正在跑的导出任务：只有拿着它才能真的「取消导出」
    @State var exportTask: Task<Void, Never>?
    /// V6.13：封面设置页
    @State var isCoverSheetPresented = false
    /// 时间轴左边「封面」按钮里露的那张图（存一份，别每次重绘都去读盘）
    @State var coverThumb: NSImage?
    /// 空编辑区是否正被拖拽悬停
    @State var isDropTargeted = false
    /// 整个编辑区（不止中间那条虚线框）是否正被拖拽悬停
    @State var isPanelDropTargeted = false
    /// 素材区是否正被 Finder 里的文件拖拽悬停
    @State var isMaterialDropTargeted = false
    /// 工具栏「变速」面板
    @State var isSpeedPanelPresented = false
    @State var speedDraft: Double = 1
    /// 画面裁剪页
    @State var isCropSheetPresented = false

    init(model: MacEditorModel) {
        self.model = model
    }

    var body: some View {
        GeometryReader { geo in
            // V2.3：左右按 64 : 36 分（左侧素材 + 时间轴、右侧播放器），和剪映专业版一致
            let leftWidth = min(max(560, geo.size.width * 0.64), geo.size.width - 420)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    leftColumn
                        .frame(width: leftWidth)
                    Divider()
                    playerColumn
                }
            }
        }
        .background(MacTheme.canvas)
        .task { runDropTestIfNeeded() }
        .modifier(DeleteKeyMonitor { handleDeleteKey() })
        .modifier(SpaceKeyMonitor { model.togglePlay() })
        .modifier(EditorArrowKeyMonitor(
            onSeek: { model.seek(to: model.currentTime + $0) },
            onJumpStart: { model.seek(to: 0) },
            onJumpEnd: { model.seek(to: model.outputDuration) }
        ))
        // 点素材 cell / 片段以外的任何区域（空白、播放器、工具条等）都取消选中
        .modifier(EditorClickAwayMonitor(
            isOverSelectableItem: { pointerTracker.isOverSelectableItem },
            isOverProtectedControl: { pointerTracker.isOverProtectedControl },
            onClickAway: { clearSelections() }
        ))
        .onReceive(NotificationCenter.default.publisher(for: .macProjectRenamed)) { note in
            guard let id = note.userInfo?["id"] as? UUID, id == model.projectID,
                  let title = note.userInfo?["title"] as? String else { return }
            model.applyRenamedTitle(title)
        }
        // 素材只记原文件路径：在 Finder / 视频库里删了或放回来，回到 App 就重算一次
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let before = model.missingMaterialIDs
            model.refreshMissingMaterials()
            guard before != model.missingMaterialIDs else { return }
            Task { await model.reloadSources() }
        }
        .onChange(of: model.scrollToStartToken) { _ in
            // 向左分割后剩下一段从 00:00 开始，把时间轴滚回最左跟着走
            timelineOffset = timelineInset
        }
        .task {
            await model.load()
            coverThumb = model.timelineCoverImage
            #if DEBUG
            // 调试参数 `-editorTest split|delete|undo`：在播放头中段跑一遍核心编辑动作，结果写 /tmp/mac_editor_report.txt
            if let action = UserDefaults.standard.string(forKey: "editorTest") {
                try? await Task.sleep(nanoseconds: 800_000_000)
                model.seek(to: model.outputDuration / 2)
                switch action {
                case "split":
                    model.splitAtPlayhead()
                case "delete":
                    model.splitAtPlayhead()
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    model.deleteClipAtPlayhead()
                case "undo":
                    model.splitAtPlayhead()
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    model.undo()
                case "redo":
                    // 切一刀 → 撤销（重置应该亮起）→ 重置（现场恢复）
                    model.splitAtPlayhead()
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    model.undo()
                    let afterUndo = "clips=\(model.clipCount) canUndo=\(model.canUndo) canRedo=\(model.canRedo)\n"
                    try? afterUndo.write(to: URL(fileURLWithPath: "/tmp/mac_redo_report.txt"), atomically: true, encoding: .utf8)
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    model.redo()
                    let afterRedo = "clips=\(model.clipCount) canUndo=\(model.canUndo) canRedo=\(model.canRedo) spans=\(model.clips.map { String(format: "%.1f-%.1f", $0.start, $0.end) }.joined(separator: ","))\n"
                    try? afterRedo.write(to: URL(fileURLWithPath: "/tmp/mac_redo_report2.txt"), atomically: true, encoding: .utf8)
                case "play":
                    model.togglePlay()
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    model.togglePlay()
                default:
                    break
                }
                let line = "action=\(action) clips=\(model.clipCount) duration=\(String(format: "%.2f", model.outputDuration)) t=\(String(format: "%.2f", model.currentTime)) canUndo=\(model.canUndo) canRedo=\(model.canRedo)\n"
                try? line.write(to: URL(fileURLWithPath: "/tmp/mac_editor_report.txt"), atomically: true, encoding: .utf8)
                print("[editorTest] \(line)")
            }
            // 调试参数 `-openCoverSheet YES`：加载完直接弹封面设置页，方便截图 / 联调
            if UserDefaults.standard.bool(forKey: "openCoverSheet") {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                isCoverSheetPresented = true
            }
            // 调试参数 `-openExportSheet YES`：加载完直接弹导出配置面板，方便多语言截图检查
            if UserDefaults.standard.bool(forKey: "openExportSheet") {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                exportDraft = model.defaultExportOptions(title: model.title)
                exportPhase = .config
                isExportFlowPresented = true
            }
            // 调试参数 `-autoExport YES`：直接导出到 /tmp 并回报结果，验证编码/落盘链路
            if UserDefaults.standard.bool(forKey: "autoExport") {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                var options = model.defaultExportOptions(title: "export-test")
                options.directory = URL(fileURLWithPath: "/tmp")
                let url = options.destinationURL
                let savedDir = MacExportOptions.savedDirectory()
                startExport(options: options)
                // 测试实例和正式 App 共用一个 defaults，别把临时目录 /tmp 记成用户的选择
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if let savedDir { MacExportOptions.rememberDirectory(savedDir) }
                }
                Task { @MainActor in
                    // 等到导出真的结束再回报，30 秒一刀切经常还没导完
                    var waited = 0.0
                    while model.isExporting, waited < 300 {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        waited += 2
                    }
                    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
                    let line = "exists=\(FileManager.default.fileExists(atPath: url.path)) path=\(url.path) size=\(size ?? 0) error=\(exportErrorText ?? "none") notice=\(model.exportNotice ?? "none") elapsed=\(Int(waited))\n"
                    try? line.write(to: URL(fileURLWithPath: "/tmp/mac_export_report.txt"), atomically: true, encoding: .utf8)
                    print("[autoExport] \(line)")
                }
            }
            // 调试参数 `-exportFlowTest YES`：弹配置页 → 模拟点「导出」→（-autoCancelExportAfter 秒后）取消
            if UserDefaults.standard.bool(forKey: "exportFlowTest") {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                presentExportConfig()
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let configLine = "configSheet=\(isExportFlowPresented) phase=\(exportPhase) exporting=\(model.isExporting)\n"
                try? configLine.write(to: URL(fileURLWithPath: "/tmp/mac_export_flow_report.txt"), atomically: true, encoding: .utf8)

                // 配置页提交：走和 onSubmit 完全一样的路径
                var options = model.defaultExportOptions(title: "flow-test")
                options.directory = URL(fileURLWithPath: "/tmp")
                switch UserDefaults.standard.string(forKey: "exportQuality") {
                case "original": options.quality = .original
                case "p1080": options.quality = .p1080
                default: break
                }
                startExport(options: options)
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                let progressLine = "sheetShown=\(isExportFlowPresented) phase=\(exportPhase) exporting=\(model.isExporting) progress=\(String(format: "%.2f", model.exportProgress))\n"
                try? progressLine.write(to: URL(fileURLWithPath: "/tmp/mac_export_flow_report2.txt"), atomically: true, encoding: .utf8)

                let cancelAfter = UserDefaults.standard.double(forKey: "autoCancelExportAfter")
                if cancelAfter > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(cancelAfter * 1_000_000_000))
                    let progressThen = model.exportProgress
                    cancelExport()
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    let line = "wasExporting=true progressThen=\(String(format: "%.2f", progressThen)) stillExporting=\(model.isExporting) progressNow=\(String(format: "%.2f", model.exportProgress)) sheetShown=\(isExportFlowPresented)\n"
                    try? line.write(to: URL(fileURLWithPath: "/tmp/mac_export_cancel_report.txt"), atomically: true, encoding: .utf8)
                }
            }
            // 调试参数 `-autoSplitAt 3`：定位后切一刀，立刻统计左右两段已有的缩略图数量
            let splitAt = UserDefaults.standard.double(forKey: "autoSplitAt")
            if splitAt > 0 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let zoom = UserDefaults.standard.double(forKey: "autoSplitZoom")
                if zoom != 0 { model.setZoomLevel(zoom) }
                try? await Task.sleep(nanoseconds: 500_000_000)
                model.seek(to: splitAt)
                try? await Task.sleep(nanoseconds: 300_000_000)
                model.splitAtPlayhead()
                let leftID = model.clips.first?.id
                let rightID = model.clips.count > 1 ? model.clips[1].id : nil
                let count: (UUID?) -> Int = { id in
                    guard let id else { return -1 }
                    return model.filmstrip.keys.filter { $0.clipID == id }.count
                }
                // 可选：切完再在 trimAt 处点「向右裁剪」，验证碎条会被整段删掉
                let trimAt = UserDefaults.standard.double(forKey: "autoTrimAfterAt")
                if trimAt > 0 {
                    model.seek(to: trimAt)
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    let before = model.currentTime
                    let ppsBefore = model.pixelsPerSecond
                    model.trimAfterPlayhead()
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    let spans = model.clips.map { "\(String(format: "%.2f", $0.start))-\(String(format: "%.2f", $0.end))" }.joined(separator: ",")
                    let report = "clips=\(model.clips.count) spans=\(spans) before=\(String(format: "%.3f", before)) time=\(String(format: "%.3f", model.currentTime)) pps=\(String(format: "%.2f", ppsBefore))->\(String(format: "%.2f", model.pixelsPerSecond))\n"
                    try? report.write(to: URL(fileURLWithPath: "/tmp/mac_trim_report.txt"), atomically: true, encoding: .utf8)
                }
                let immediate = "left=\(count(leftID)) right=\(count(rightID)) clips=\(model.clips.count) canTrimBefore=\(model.canTrimBefore) canTrimAfter=\(model.canTrimAfter)\n"
                try? immediate.write(to: URL(fileURLWithPath: "/tmp/mac_split_report.txt"), atomically: true, encoding: .utf8)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                let later = "left=\(count(leftID)) right=\(count(rightID)) clips=\(model.clips.count) canTrimBefore=\(model.canTrimBefore) canTrimAfter=\(model.canTrimAfter) time=\(String(format: "%.2f", model.currentTime))\n"
                try? later.write(to: URL(fileURLWithPath: "/tmp/mac_split_report.txt"), atomically: true, encoding: .utf8)
            }
            // 调试参数 `-autoCancelExportAfter 6`：导出 N 秒后自动按「取消导出」，验证取消真的能停
            let cancelAfter = UserDefaults.standard.double(forKey: "autoCancelExportAfter")
            if cancelAfter > 0, !UserDefaults.standard.bool(forKey: "exportFlowTest") {
                // 主队列定时器：不跟 .task 生命周期绑定，视图重建也不会把「取消」这一步吞掉
                DispatchQueue.main.asyncAfter(deadline: .now() + cancelAfter) {
                    let wasExporting = model.isExporting
                    let progressThen = model.exportProgress
                    cancelExport()
                    let stamp = Date()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        let stopAfter = Date().timeIntervalSince(stamp)
                        let line = "wasExporting=\(wasExporting) progress=\(String(format: "%.2f", progressThen)) stillExporting=\(model.isExporting) progressNow=\(String(format: "%.2f", model.exportProgress)) sheetShown=\(isExportFlowPresented) stoppedIn=\(String(format: "%.1f", stopAfter))s\n"
                        try? line.write(to: URL(fileURLWithPath: "/tmp/mac_export_cancel_report.txt"), atomically: true, encoding: .utf8)
                    }
                }
            }
            #endif
        }
        .onDisappear { model.persist() }
        .alert(T("提示"), isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button(T("好")) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .sheet(isPresented: $isCoverSheetPresented) {
            MacCoverSheet(model: model) {
                // 取消 / 存好都从这里收尾：存好了顺手刷新按钮里的缩略图
                isCoverSheetPresented = false
                coverThumb = model.timelineCoverImage
            }
        }
        .sheet(isPresented: $isCropSheetPresented) {
            MacVideoCropSheet(
                model: model,
                existingCrop: model.currentCropRect,
                onCancel: { isCropSheetPresented = false },
                onDone: { rect in
                    model.applyCrop(rect)
                    isCropSheetPresented = false
                    toast = model.hasPreviewCrop ? T("已按裁剪画面更新预览") : T("已恢复完整画面")
                }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .macProjectCoverChanged)) { note in
            // 时间轴上点 ✕ 删封面不会经过 sheet，接一下通知让按钮里的缩略图当场跟着变
            guard let id = note.userInfo?["id"] as? UUID, id == model.projectID else { return }
            coverThumb = model.timelineCoverImage
        }
        .sheet(isPresented: $isExportFlowPresented) {
            // 一个 sheet 里切换「配置 → 进度」，不重建窗口：点「导出」不会把配置页弄丢
            Group {
                switch exportPhase {
                case .config:
                    MacExportConfigSheet(
                        model: model,
                        options: $exportDraft,
                        onCancel: { isExportFlowPresented = false },
                        onSubmit: { options in
                            exportDraft = options
                            startExport(options: options)
                        }
                    )
                case .progress:
                    MacExportSheet(model: model,
                                   errorText: exportErrorText,
                                   directory: lastExportOptions?.directory ?? MacExportPaths.downloads,
                                   onSkipClip: skipBrokenClipAndExport,
                                   onCancel: cancelExport) {
                        isExportFlowPresented = false
                    }
                }
            }
            .interactiveDismissDisabled(model.isExporting && !isCancellingExport)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.callout)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.82), in: Capsule())
                    .padding(.bottom, 20)
            }
        }
    }

    // MARK: - 左栏

    var leftColumn: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                mediaPanel
                    .frame(height: max(270, geo.size.height * 0.44))
                Divider()
                editingPanel
            }
        }
    }
}
