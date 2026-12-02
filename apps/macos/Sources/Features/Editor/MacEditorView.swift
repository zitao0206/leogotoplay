import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

/// macOS 剪辑页：左边「视频列表 + 编辑区 / 时间轴」，右边播放器（导出在播放器右上角）。
struct MacEditorView: View {
    @EnvironmentObject private var library: LibraryStore

    @StateObject private var model: MacEditorModel

    @State private var toast: String?
    @State private var isImporting = false
    /// 时间轴的横向滚动位置（由下面的滑杆控制）
    @State private var timelineOffset: CGFloat = 0
    /// 时间轴可视宽度（时间轴上报，缩放时用于夹取偏移）
    @State private var timelineWidth: CGFloat = 0
    /// 素材区里选中的素材（V2.8.5：支持 ⌘ 多选后删除）
    @State private var selectedMaterialIDs: Set<UUID> = []
    /// 导出配置弹框（V2.9.0：先填标题/目录/分辨率/格式，再进进度弹框）
    @State private var isExportConfigPresented = false
    @State private var exportDraft = MacExportOptions.defaultOptions(title: "")
    /// 导出进度弹框
    @State private var isExportSheetPresented = false
    /// 导出失败文案（弹框内展示，不走全局 alert）
    @State private var exportErrorText: String?
    /// 这次导出的配置：跳过损坏片段后按同一套参数重导
    @State private var lastExportOptions: MacExportOptions?
    /// 正在跑的导出任务：只有拿着它才能真的「取消导出」
    @State private var exportTask: Task<Void, Never>?
    /// 空编辑区是否正被拖拽悬停
    @State private var isDropTargeted = false
    /// 素材区是否正被 Finder 里的文件拖拽悬停
    @State private var isMaterialDropTargeted = false

    init(project: MacProjectRecord) {
        _model = StateObject(wrappedValue: MacEditorModel(project: project))
    }

    var body: some View {
        GeometryReader { geo in
            // V2.3：左右按 64 : 36 分（左侧素材 + 时间轴、右侧播放器），和剪映专业版一致
            let leftWidth = min(max(560, geo.size.width * 0.64), geo.size.width - 420)
            VStack(spacing: 0) {
                header
                Divider()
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
        .onReceive(NotificationCenter.default.publisher(for: .macProjectRenamed)) { note in
            guard let id = note.userInfo?["id"] as? UUID, id == model.projectID,
                  let title = note.userInfo?["title"] as? String else { return }
            model.applyRenamedTitle(title)
        }
        .onChange(of: model.scrollToStartToken) { _ in
            // 向左分割后剩下一段从 00:00 开始，把时间轴滚回最左跟着走
            timelineOffset = timelineInset
        }
        .task {
            await model.load()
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
            // 调试参数 `-openExportSheet YES`：加载完直接弹导出配置面板，方便多语言截图检查
            if UserDefaults.standard.bool(forKey: "openExportSheet") {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                exportDraft = model.defaultExportOptions(title: model.title)
                isExportConfigPresented = true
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
            // 调试参数 `-quickExportTest YES`：模拟点「导出」，检查是否只弹进度框
            if UserDefaults.standard.bool(forKey: "quickExportTest") {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                startQuickExport()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                let line = "configSheet=\(isExportConfigPresented) progressSheet=\(isExportSheetPresented) exporting=\(model.isExporting)\n"
                try? line.write(to: URL(fileURLWithPath: "/tmp/mac_quick_export_report.txt"), atomically: true, encoding: .utf8)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                cancelExport()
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
            if cancelAfter > 0 {
                // 主队列定时器：不跟 .task 生命周期绑定，视图重建也不会把「取消」这一步吞掉
                DispatchQueue.main.asyncAfter(deadline: .now() + cancelAfter) {
                    let wasExporting = model.isExporting
                    let progressThen = model.exportProgress
                    cancelExport()
                    let stamp = Date()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        let stopAfter = Date().timeIntervalSince(stamp)
                        let line = "wasExporting=\(wasExporting) progress=\(String(format: "%.2f", progressThen)) stillExporting=\(model.isExporting) progressNow=\(String(format: "%.2f", model.exportProgress)) sheetShown=\(isExportSheetPresented) stoppedIn=\(String(format: "%.1f", stopAfter))s\n"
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
        .sheet(isPresented: $isExportConfigPresented) {
            MacExportConfigSheet(
                model: model,
                options: $exportDraft,
                onCancel: { isExportConfigPresented = false },
                onSubmit: { options in
                    exportDraft = options
                    isExportConfigPresented = false
                    // 两个弹框不能同时挂，等配置弹框收完再顶进度弹框
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 220_000_000)
                        startExport(options: options)
                    }
                }
            )
        }
        .sheet(isPresented: $isExportSheetPresented) {
            MacExportSheet(model: model,
                           errorText: exportErrorText,
                           onSkipClip: skipBrokenClipAndExport,
                           onCancel: cancelExport) {
                isExportSheetPresented = false
            }
            .interactiveDismissDisabled(model.isExporting)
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

    // MARK: - 顶栏

    /// 点空白处：素材选中态、时间轴片段选中态一起清掉
    private func clearSelections() {
        if !selectedMaterialIDs.isEmpty {
            selectedMaterialIDs.removeAll()
        }
        if model.isClipSelected {
            model.isClipSelected = false
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            // V3.0.0：项目名只在窗口标题栏显示，这行不再重复

            if !model.hasClips {
                Text(T("空白项目"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MacTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MacTheme.accent.opacity(0.14), in: Capsule())
            }

            if model.hasClips {
                Text("\(model.currentTime.timecode) / \(model.outputDuration.timecode)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if model.isLoading {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { clearSelections() }
    }

    // MARK: - 左栏

    private var leftColumn: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                mediaPanel
                    .frame(height: max(270, geo.size.height * 0.44))
                Divider()
                editingPanel
            }
        }
    }

    // MARK: - 素材区（V2.8.5：正方形 cell + 首帧缩略图 + 添加 / 单选多选删除）

    /// 素材区：本项目导入过的视频按正方形 cell 排列，默认窄列宽 128pt，最后一格是「添加视频」
    private var mediaPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(T("素材"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)

                if !selectedMaterialIDs.isEmpty {
                    Button {
                        confirmDeleteSelectedMaterials()
                    } label: {
                        Label(T("删除 {1}", selectedMaterialIDs.count), systemImage: "trash")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Color.red.opacity(0.55),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(T("删除选中的素材（也可以按 Delete 键）"))
                }

                Spacer(minLength: 0)

                if isImporting {
                    Text(T("正在读取…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: materialSide, maximum: materialSide), spacing: 12, alignment: .top)],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(model.materials) { material in
                        materialCell(material)
                    }
                    addMaterialCell
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        .background(
            MacTheme.surface
                .contentShape(Rectangle())
                .onTapGesture { clearSelections() }
        )
        // V6.x：素材区直接接 Finder 拖进来的视频文件（以前只能点「添加视频」进系统选择框）
        .onDrop(of: [.fileURL], isTargeted: $isMaterialDropTargeted) { providers in
            handleMaterialFileDrop(providers)
        }
        .overlay { materialDropHint }
        .animation(.easeOut(duration: 0.12), value: isMaterialDropTargeted)
    }

    /// 拖文件悬停在素材区时的提示层
    @ViewBuilder
    private var materialDropHint: some View {
        if isMaterialDropTargeted {
            ZStack {
                MacTheme.surface.opacity(0.78)
                VStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 22, weight: .medium))
                    Text(T("松手导入到素材"))
                        .font(.callout.weight(.medium))
                }
                .foregroundStyle(MacTheme.accent)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        MacTheme.accent.opacity(0.85),
                        style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                    )
                    .padding(4)
            )
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private var materialSide: CGFloat { 128 }

    private func materialCell(_ material: MacProjectMaterial) -> some View {
        let picked = selectedMaterialIDs.contains(material.id)
        // 不用 Button：Button 会把鼠标按下攥在手里，拖拽起不来。点用 onTapGesture，拖用 onDrag
        return VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                materialThumbnail(material)
                    .frame(width: materialSide, height: materialSide)
                    .clipped()

                Text(material.duration.timecode)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                    .padding(6)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        picked ? MacTheme.accent : Color.white.opacity(0.08),
                        lineWidth: picked ? 2 : 1
                    )
            )

            Text(material.title)
                .font(.caption)
                .foregroundStyle(picked ? Color.white : Color.white.opacity(0.62))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .contentShape(Rectangle())
        .padding(2)
        .background(
            picked ? Color.white.opacity(0.06) : Color.clear,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .onTapGesture {
            handleMaterialTap(material)
        }
        // V2.8.6：素材要靠拖进时间轴才会上轨道；⌘ 多选后可一次拖一组
        .onDrag {
            NSItemProvider(object: dragPayload(for: material) as NSString)
        }
        .help(T("拖到时间轴添加；选中后按 Delete 键删除"))
    }

    /// 正方形首帧缩略图（取不到就显示占位图标）
    @ViewBuilder
    private func materialThumbnail(_ material: MacProjectMaterial) -> some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image = model.materialThumbnails[material.id] {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "film")
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.30))
            }
        }
    }

    private var addMaterialCell: some View {
        Button {
            addVideo()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                Text(T("添加视频"))
                    .font(.caption)
            }
            .foregroundStyle(MacTheme.accent)
            .frame(width: materialSide, height: materialSide)
            .background(
                MacTheme.accent.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(MacTheme.accent.opacity(0.30), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isImporting)
        .help(T("导入一条本地视频"))
    }

    /// V2.8.13：点 cell 只选这一个（一次只能选中一个视频）；点空白取消选中
    private func handleMaterialTap(_ material: MacProjectMaterial) {
        selectedMaterialIDs = [material.id]
    }

    private func confirmDeleteSelectedMaterials() {
        guard !selectedMaterialIDs.isEmpty else { return }
        deleteSelectedMaterials()
    }

    /// 删素材：从项目里移除，引用它的片段一起从时间轴消失
    private func deleteSelectedMaterials() {
        let ids = selectedMaterialIDs
        guard !ids.isEmpty else { return }
        selectedMaterialIDs.removeAll()
        model.removeMaterials(ids)
    }

    // MARK: - 编辑区

    private var editingPanel: some View {
        VStack(spacing: 0) {
            if !model.clips.isEmpty {
                toolRow
                    .padding(.horizontal, 12)
                    .padding(.top, 10)

                Spacer(minLength: 8)

                MacTimelineView(
                    clips: model.clips,
                    frames: model.filmstrip,
                    thumbnailInterval: model.thumbnailInterval,
                    selectedIndex: model.currentClipIndex,
                    outputDuration: model.outputDuration,
                    currentTime: model.currentTime,
                    pixelsPerSecond: Double(model.pixelsPerSecond),
                    scrollOffset: $timelineOffset,
                    onSeek: { time in
                        // V2.8.16：点时间轴空白 = 取消所有片段选中，再定位播放头
                        selectedMaterialIDs.removeAll()
                        model.isClipSelected = false
                        model.seek(to: time)
                    },
                    onSelectClip: { time in
                        selectedMaterialIDs.removeAll()
                        model.isClipSelected = true
                        model.seek(to: time)
                    },
                    onSetThumbnailInterval: { interval in
                        model.setThumbnailInterval(interval)
                    },
                    onViewportChange: { width in
                        timelineWidth = width
                        model.timelineViewportWidth = width
                        // 从「最近编辑」进来：把上次的播放头位置滚进视野（只消费一次）
                        if let t = model.restoredScrollTime, width > 1 {
                            model.restoredScrollTime = nil
                            timelineOffset = max(0, timelineInset + CGFloat(t) * model.pixelsPerSecond - width / 3)
                        }
                        model.updateVisibleWindow(offset: timelineOffset)
                    },
                    onDeselect: {
                        model.isClipSelected = false
                    },
                    onDropPayload: { payload, x in
                        handleTimelineDrop(payload: payload, x: x)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
                .onChange(of: timelineOffset) { newOffset in
                    // 拖动查看时间轴时按需补可视窗口内的缩略图
                    model.updateVisibleWindow(offset: newOffset)
                }
            } else {
                emptyTimelineState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // V2.7.8：点时间轴以外的空白处取消选中
        .background(
            MacTheme.canvas
                .contentShape(Rectangle())
                .onTapGesture { clearSelections() }
        )
    }

    /// 还没拖进视频时的编辑区（V2.7.9）：置灰的工具条 + 空刻度尺 + 虚线拖入区
    private var emptyTimelineState: some View {
        VStack(spacing: 0) {
            toolRow
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .disabled(true)
                .opacity(0.40)

            emptyRuler
                .frame(height: 26)
                .padding(.top, 6)
                .padding(.horizontal, 12)
                .overlay(alignment: .bottomLeading) {
                    Rectangle()
                        .fill(Color.white.opacity(0.55))
                        .frame(width: 1)
                        .padding(.leading, 12 + 26)
                }

            Spacer(minLength: 0)

            HStack(spacing: 12) {
                Image(systemName: "film")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.white.opacity(0.55))
                Text(T("把左侧素材拖到这条时间轴上，开始你的大作吧～"))
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.62))
                Spacer(minLength: 0)
            }
            .padding(.leading, 26)
            .frame(maxWidth: .infinity)
            .frame(height: 118)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.015))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(0.10),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
            )
            .padding(.horizontal, 12)
            .onDrop(of: [.text], isTargeted: $isDropTargeted) { providers in
                appendDroppedMaterials(providers)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? MacTheme.accent : Color.clear,
                        lineWidth: 1
                    )
                    .padding(.horizontal, 12)
            )

            Spacer(minLength: 0)
        }
    }

    /// 空状态下的一条静态刻度尺（没有素材时没有 pps，按 1 秒 = 160pt 画）
    private var emptyRuler: some View {
        Canvas { ctx, size in
            let pps: CGFloat = 260
            let inset: CGFloat = 26
            var t = 0.0
            while inset + CGFloat(t) * pps <= size.width {
                let x = inset + CGFloat(t) * pps
                for i in 1..<5 {
                    let mx = x + CGFloat(Double(i) * 0.2) * pps
                    guard mx <= size.width else { continue }
                    var minor = Path()
                    minor.move(to: CGPoint(x: mx, y: size.height))
                    minor.addLine(to: CGPoint(x: mx, y: size.height - 5))
                    ctx.stroke(minor, with: .color(.white.opacity(0.22)), lineWidth: 1)
                }
                var major = Path()
                major.move(to: CGPoint(x: x, y: size.height))
                major.addLine(to: CGPoint(x: x, y: size.height - 10))
                ctx.stroke(major, with: .color(.white.opacity(0.45)), lineWidth: 1)

                let label = Text(t.timecode)
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundColor(.white.opacity(0.55))
                ctx.draw(label, at: CGPoint(x: x + 3, y: 3), anchor: .topLeading)
                t += 1
            }
        }
    }

    private var toolRow: some View {
        // V2.7.15：按钮间距 10pt → 15pt（1.5 倍）；左右分割两个按键互换位置
        HStack(spacing: 15) {
            MacGlyphButton(title: T("撤销"), kind: .undo, enabled: model.canUndo) {
                model.undo()
            }
            // 重置 = 撤销的反操作：没撤过的时候灰掉，撤过几次就能恢复几次
            MacGlyphButton(title: T("重置"), kind: .reset, enabled: model.canRedo) {
                model.redo()
            }
            MacGlyphButton(title: T("分割"), kind: .split, enabled: true) {
                model.splitAtPlayhead()
            }
            // V2.7.16：两个裁剪按钮按位置对齐语义——左边这个删左、右边这个删右；
            // 图标也跟着动作走：虚线那一侧就是要被删掉的那一侧
            MacGlyphButton(title: T("向左裁剪"), kind: .keepRight, enabled: model.canTrimBefore) {
                model.trimBeforePlayhead()
            }
            MacGlyphButton(title: T("向右裁剪"), kind: .keepLeft, enabled: model.canTrimAfter) {
                model.trimAfterPlayhead()
            }
            MacGlyphButton(
                title: T("删除"),
                kind: .trash,
                enabled: model.currentClipIndex != nil,
                emphasized: model.currentClipIndex != nil
            ) {
                model.deleteClipAtPlayhead()
            }

            Spacer(minLength: 0)

            MacToolIconButton(title: T("时间轴缩小"), icon: "minus.magnifyingglass", enabled: model.canZoomOut) {
                zoomTimeline(zoomIn: false)
            }
            MacToolIconButton(title: T("时间轴放大"), icon: "plus.magnifyingglass", enabled: model.canZoomIn) {
                zoomTimeline(zoomIn: true)
            }
        }
    }

    // MARK: - 右栏

    private var playerColumn: some View {
        ZStack(alignment: .topTrailing) {
            Color.black

            VStack(spacing: 0) {
                canvas
                if model.hasClips {
                    playerBar
                }
            }

            exportButton
                .padding(.top, 8)
                .padding(.trailing, 12)
        }
    }

    private var canvas: some View {
        ZStack {
            Color.black
                .contentShape(Rectangle())
                .onTapGesture { clearSelections() }
            if model.hasClips {
                MacPlayerSurface(player: model.player)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.22))
                    Text(T("还没有载入视频"))
                        .font(.callout)
                        .foregroundStyle(Color.white.opacity(0.4))
                }
                .onTapGesture { clearSelections() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var playerBar: some View {
        // V2.8.0：播放 / 暂停键居中放大（52pt 圆钮 + 品牌色渐变），时间码靠左、回到开头靠右
        ZStack {
            HStack(spacing: 10) {
                Text(model.currentTime.timecode)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
                Text("/")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.3))
                Text(model.outputDuration.timecode)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))

                Spacer(minLength: 0)

                Button(T("回到开头")) { model.seek(to: 0) }
                    .buttonStyle(.link)
                    .font(.system(size: 12, weight: .medium))
            }

            Button {
                model.togglePlay()
            } label: {
                ZStack {
                    Circle()
                        .fill(MacTheme.accentGradient)
                        .frame(width: 52, height: 52)
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(T("播放 / 暂停（空格键）"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(height: 68)
        .background(Color.black)
    }

    private var exportButton: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 6) {
                // 主按钮：沿用上次的分辨率/码率/格式直接开跑，只弹进度框
                Button {
                    startQuickExport()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14, weight: .semibold))
                        Text(T("导出"))
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(MacTheme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
                    .opacity(model.hasClips && !model.isExporting ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .disabled(!model.hasClips || model.isExporting)

                // 小箭头：改分辨率 / 帧率 / 码率 / 格式时才打开配置面板
                Button {
                    presentExportConfig()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.white.opacity(0.12), in: Circle())
                        .contentShape(Circle())
                        .opacity(model.hasClips && !model.isExporting ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .disabled(!model.hasClips || model.isExporting)
                .help(T("导出设置（分辨率 / 帧率 / 码率 / 格式）"))
            }

            if model.isExporting {
                ProgressView(value: model.exportProgress)
                    .frame(width: 96)
                Text("\(Int(model.exportProgress * 100))%")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 动作

    /// V2.7.6：按钮档位式缩放（放大一档分母 ×1.5、缩小一档间隔 ×2，由模型执行），以播放指针为锚点——
    /// 缩放前后指针在屏上的位置不动，同时把偏移夹进新内容范围。
    private func zoomTimeline(zoomIn: Bool) {
        if zoomIn {
            model.zoomIn()
        } else {
            model.zoomOut()
        }

        // V2.7.8：缩放以时间轴 00:00 为锚，左边固定不动，只把滚动偏移夹回新范围
        let newPPS = model.pixelsPerSecond
        let maxOffset = max(0, CGFloat(model.outputDuration) * newPPS + timelineInset * 2 - timelineWidth)
        timelineOffset = min(max(0, timelineOffset), maxOffset)
        // 偏移可能没变（onChange 不触发），显式上报一次让缩略图按新档位重建
        model.updateVisibleWindow(offset: timelineOffset)
    }

    /// 内容落点：左端不留余量，片段起点（0.00）永远贴住面板左边，不随缩放漂移
    private var timelineInset: CGFloat { MacTimelineView.leadingInset }

    /// Delete 键（V2.8.5）：素材区有选中就先删素材，否则删时间轴上选中的片段
    private func handleDeleteKey() {
        if !selectedMaterialIDs.isEmpty {
            deleteSelectedMaterials()
            return
        }
        guard model.isClipSelected, model.currentClipIndex != nil else { return }
        model.deleteClipAtPlayhead()
    }

    /// 添加本地视频：一次可以选多条，全部进素材列表（上不上时间轴由用户拖决定）
    private func addVideo() {
        // V2.8.13：一次只能导入一个视频
        guard let url = MacAlerts.chooseVideoFile() else { return }
        importVideos(from: [url])
    }

    /// 逐个把选中的本地文件拷进项目目录，只进素材列表；全部导入后一起选中，方便一次拖上时间轴
    private func importVideos(from urls: [URL]) {
        Task {
            isImporting = true
            defer { isImporting = false }
            var imported: [UUID] = []
            var failure: String?
            for url in urls {
                if let material = await model.importMaterial(from: url) {
                    imported.append(material.id)
                } else if failure == nil {
                    failure = model.errorMessage
                }
                model.errorMessage = nil
            }
            // V2.8.10：导入只进素材列表，不上时间轴；要上轨一律靠手动拖（多选后整组一次拖）
            selectedMaterialIDs = Set(imported)
            if !imported.isEmpty {
                show(T("已添加 1 个视频，拖到时间轴即可"))
            }
            if let failure {
                let failed = urls.count - imported.count
                show(failed == urls.count ? failure : T("{1} 个视频导入失败", failed))
            }
        }
    }

    /// Debug 启动参数 `-dropTest <path>`：用 NSItemProvider 模拟一次 Finder 拖入，
    /// 走的就是素材区的 onDrop 处理器（验证 file-url 解析 + 导入链路）。
    private func runDropTestIfNeeded() {
        #if DEBUG
        guard let path = UserDefaults.standard.string(forKey: "dropTest") else { return }
        let url = URL(fileURLWithPath: path)
        let provider = NSItemProvider(item: url as NSURL,
                                      typeIdentifier: UTType.fileURL.identifier)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            let accepted = self.handleMaterialFileDrop([provider])
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                let line = "accepted=\(accepted) materials=\(self.model.materials.count) "
                    + "titles=\(self.model.materials.map { $0.title })\n"
                let out = URL(fileURLWithPath: "/tmp/drop_report.txt")
                let old = (try? String(contentsOf: out, encoding: .utf8)) ?? ""
                try? (old + line).write(to: out, atomically: true, encoding: .utf8)
                NSLog("%@", line)
            }
        }
        #endif
    }

    // MARK: - 拖进素材区（Finder 文件）

    /// 素材区接 Finder 文件：只认视频，逐个拷进项目目录（跟「添加视频」走同一条导入路径）
    private func handleMaterialFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let direct = item as? URL {
                    url = direct
                }
                guard let url else { return }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            let videos = urls.filter { isVideoFile($0) }
            guard !videos.isEmpty else {
                show(T("只支持拖入视频文件"))
                return
            }
            importVideos(from: videos)
        }
        return true
    }

    /// 按扩展名判类型：movie 已经覆盖 mp4 / mov / m4v，mkv 之类交给导入器自己报错
    private func isVideoFile(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .audiovisualContent)
    }

    // MARK: - 拖进时间轴

    /// 素材 cell 的拖拽载荷：V2.8.13 起一次只带这一个视频
    private func dragPayload(for material: MacProjectMaterial) -> String {
        "mat:" + material.id.uuidString
    }

    /// 空编辑区接收拖入（无位置概念，直接按顺序追加）
    private func appendDroppedMaterials(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = object as? NSString else { return }
                let ids = self.materialIDs(from: payload as String)
                guard !ids.isEmpty else { return }
                let groupID: UUID? = ids.count > 1 ? UUID() : nil
                DispatchQueue.main.async {
                    self.selectedMaterialIDs = Set(ids)
                    self.model.appendMaterials(ids, groupID: groupID)
                }
            }
        }
        return true
    }

    /// 时间轴里的落点：素材按顺序追加；片段按 x 算插入位置。
    /// V2.8.10：改片段表统一放到下一个 runloop 再动 —— drop 回调里直接改 @Published 的 clips /
    /// 换 AVPlayerItem，会在 SwiftUI 更新视图的过程中重入（多片段时最容易崩），这里先算好落点再异步执行。
    private func handleTimelineDrop(payload: String, x: CGFloat) {
        if payload.hasPrefix("clip:") {
            guard let id = UUID(uuidString: String(payload.dropFirst(5))) else { return }
            let pps = Double(model.pixelsPerSecond)
            guard pps > 0 else { return }
            let time = Double(max(0, x + timelineOffset - timelineInset)) / pps
            var insertion = 0
            var cursor = 0.0
            for clip in model.clips {
                if time > cursor + clip.duration / 2 { insertion += 1 }
                cursor += clip.duration
            }
            Task { @MainActor in
                self.model.moveClip(id: id, toInsertionIndex: insertion)
            }
            return
        }
        let ids = materialIDs(from: payload)
        guard !ids.isEmpty else { return }
        let groupID: UUID? = ids.count > 1 ? UUID() : nil
        Task { @MainActor in
            self.selectedMaterialIDs = Set(ids)
            self.model.appendMaterials(ids, groupID: groupID)
        }
    }

    private func materialIDs(from payload: String) -> [UUID] {
        let body = payload.hasPrefix("mat:") ? String(payload.dropFirst(4)) : payload
        return body.split(separator: "|").compactMap { UUID(uuidString: String($0)) }
    }

    // MARK: - 导出（V2.8.0 起带进度弹框，默认落到「下载」文件夹）

    /// 点导出：先弹配置面板（标题 / 目录 / 分辨率 / 格式）
    /// 点「导出」直接开跑：用上次记住的分辨率/码率/格式，只弹进度框，不再先弹配置面板
    private func startQuickExport() {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        startExport(options: model.defaultExportOptions(title: model.title))
    }

    private func presentExportConfig() {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        exportDraft = model.defaultExportOptions(title: model.title)
        isExportConfigPresented = true
    }

    /// 确认配置后：进度弹框顶上来，后台按所选分辨率/封装渲染时间轴
    private func startExport(options: MacExportOptions) {
        guard !model.clips.isEmpty, !model.isExporting else { return }
        lastExportOptions = options
        MacExportOptions.remember(options)
        model.pause()
        model.exportedURL = nil
        exportErrorText = nil
        isExportSheetPresented = true
        exportTask?.cancel()
        exportTask = Task {
            await runExport(options: options)
            exportTask = nil
        }
    }

    /// 取消导出：真的取消 Task（读写循环里会立刻退出），不是只把弹框关掉
    @MainActor
    private func cancelExport() {
        guard model.isExporting else {
            isExportSheetPresented = false
            return
        }
        model.cancelExport()
        exportTask?.cancel()
    }

    /// 坏画面自动恢复失败后：用户确认跳过该片段，用同一套导出参数重跑
    private func skipBrokenClipAndExport() {
        guard let clipID = model.pendingExportFailure?.clipID,
              let options = lastExportOptions,
              !model.isExporting else { return }
        model.pendingExportFailure = nil
        exportErrorText = nil
        model.exportedURL = nil
        exportTask?.cancel()
        exportTask = Task {
            await runExport(options: options, excludingClipID: clipID)
            exportTask = nil
        }
    }

    @MainActor
    private func runExport(options: MacExportOptions, excludingClipID: UUID? = nil) async {
        guard let exported = await model.export(quality: options.quality,
                                                fileType: options.format.fileType,
                                                options: options,
                                                excludingClipID: excludingClipID) else {
            if model.exportCancelled {
                // 用户自己取消的，不要报错，直接把弹框收掉
                model.exportCancelled = false
                exportErrorText = nil
                isExportSheetPresented = false
                return
            }
            // 失败信息放进弹框里，同时清掉全局 alert 的文案，避免两层弹窗叠一起
            exportErrorText = model.errorMessage ?? T("导出失败，请稍后再试")
            model.errorMessage = nil
            model.exportedURL = nil
            return
        }

        let destination = options.destinationURL
        do {
            try moveExportWithScope(exported, to: destination, directory: options.directory)
            model.exportedURL = destination
            exportErrorText = nil
        } catch {
            // 写不进去就别谎报完成：清掉临时路径当成功结果，改成失败态
            model.exportedURL = nil
            exportErrorText = T("无法写入「{1}」：{2}", options.directory.lastPathComponent,
                                error.localizedDescription)
            // 兜底：文件已经渲染好了，让用户当场另存一个位置
            if let saved = saveExportedFile(exported, suggestedName: destination.lastPathComponent) {
                model.exportedURL = saved
                exportErrorText = nil
            }
        }
    }

    /// 沙盒里写「用户选过的目录」要显式开权限，否则会报「没有访问权限」
    @MainActor
    @discardableResult
    private func moveExportWithScope(_ exported: URL, to destination: URL, directory: URL) throws -> Bool {
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        try VideoExporter.moveExport(exported, to: destination)
        return scoped
    }

    /// 备用保存面板：目录没权限时把渲染好的临时文件搬到用户此刻选的位置
    @MainActor
    private func saveExportedFile(_ source: URL, suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        panel.message = T("选择保存位置")
        panel.prompt = T("保存")
        guard panel.runModal() == .OK, let target = panel.url else { return nil }
        do {
            try VideoExporter.moveExport(source, to: target)
            MacExportOptions.rememberDirectory(target.deletingLastPathComponent())
            return target
        } catch {
            exportErrorText = error.localizedDescription
            return nil
        }
    }

    private func show(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == text { toast = nil }
        }
    }
}
