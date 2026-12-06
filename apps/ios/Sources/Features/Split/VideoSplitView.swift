import AVFoundation
import LeogotoPlayCore
import Photos
import PhotosUI
import SwiftUI
import UIKit

/// V5.1：一键分割视频（iOS）
/// 第一步：说明 + 选段数（滑杆 2–20，默认 2）+ 从相册选片；
/// 选片后弹预估耗时确认；确认后进入蒙层进度页（复用提取人脸的进度样式）；
/// 完成后进入结果页：列表可逐段点开用视频库播放器浏览，右上角一键导出到相册。
struct VideoSplitView: View {
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    private let debugURL: URL?

    init(debugURL: URL? = nil) {
        self.debugURL = debugURL
    }

    @State private var photoItem: PhotosPickerItem?
    @State private var tempURL: URL?
    @State private var sourceTitle = ""
    @State private var duration: Double = 0
    @State private var isPreparing = false

    /// 默认 2 段，滑杆 2–20
    @State private var parts: Double = 2
    @State private var showConfirm = false

    @State private var isProcessing = false
    @State private var progress: Double = 0
    @State private var phaseText = ""
    @State private var showCancelProcessing = false

    @State private var result: SplitResult?
    @State private var resultItems: [UUID: VideoItem] = [:]
    @State private var previewItem: VideoItem?
    /// 临时片段预览用的原始文件 URL；未入库结果不经过视频库目录解析。
    @State private var previewURL: URL?
    /// 已存入视频库（付费动作完成后置真）
    @State private var librarySaved = false
    @State private var isSaving = false

    @State private var toastMessage: String?
    @State private var errorMessage: String?
    @State private var isExporting = false
    @State private var hasExported = false
    @State private var exportDone = 0
    @State private var exportTotal = 0
    @State private var showExportSuccess = false
    /// V6.8：相册写入权限被拒 / 导出失败都用弹窗说清楚，不再只漂一条 toast
    @State private var showPermissionAlert = false
    @State private var exportErrorMessage: String?
    /// V6.9：未订阅时点「导出」弹付费墙
    @State private var showProAlert = false

    @State private var taskBox = ProcessingTaskBox()

    var body: some View {
        ZStack {
            if let result {
                resultScreen(result)
            } else {
                setupScreen
            }
            if isProcessing {
                processingMask
            }
            if showConfirm {
                confirmOverlay
            }
            if isExporting {
                exportMask
            }
        }
        .modifier(SheetBackground(isDark: isProcessing))
        .toast($toastMessage)
        // V6.9：高级功能的统一付费墙
        .proGateAlert(isPresented: $showProAlert)
        .alert(L("导出完成"), isPresented: $showExportSuccess) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(L("已把 {1} 段视频写入相册", exportDone))
        }
        .alert(L("需要相册权限"), isPresented: $showPermissionAlert) {
            Button(L("去设置")) {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button(L("稍后"), role: .cancel) {}
        } message: {
            Text(L("请到系统设置里打开「照片 · 添加照片」权限，分好的片段才能存进相册。"))
        }
        .alert(L("导出失败"), isPresented: Binding(
            get: { exportErrorMessage != nil },
            set: { if !$0 { exportErrorMessage = nil } }
        )) {
            Button(L("知道了"), role: .cancel) { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "")
        }
        .alert(L("分割失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(L("知道了"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .fullScreenCover(item: $previewItem) { item in
            // 队列在弹出这一刻现算，避免和 previewItem 的状态写入抢时序
            VideoPlayerView(item: item, queue: [item], mode: debugPlaybackMode, previewURL: previewURL)
                .environmentObject(library)
        }
        .onAppear { debugAutoRunIfNeeded() }
    }

    // MARK: - 选片页

    private var setupScreen: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    introCard
                    partsCard
                    addCard
                    noteCard
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.vertical, 14)
            }
            .background(Theme.canvas)
            .navigationTitle(L("一键分割视频"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }
                }
            }
            .onChange(of: photoItem) { item in
                guard let item else { return }
                photoItem = nil
                Task { await prepare(item) }
            }
            .onDisappear {
                if !isProcessing { cleanupTemp() }
            }
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "scissors")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 38, height: 38)
                    .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("一键分割视频"))
                        .font(.headline)
                    Text(L("按时间把一段视频均分成多段，方便逐段发"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                bullet(L("按累计边界均分，最后一段吃掉取整余量，首尾严丝合缝"))
                bullet(L("先走无损透传（不重编码、画质体积不变），失败才退回高质量重编码"))
                bullet(L("全程在本机处理，原视频不动，也不会上传"))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(Theme.accent.opacity(0.6))
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var partsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(L("分成几段"), systemImage: "square.split.2x1")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(L("{1} 段", Int(parts)))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .monospacedDigit()
            }

            Slider(value: $parts, in: 2...20, step: 1)
                .tint(Theme.accent)
                .disabled(isPreparing || isProcessing)

            HStack {
                Text(L("2 段"))
                Spacer()
                Text(L("20 段"))
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
    }

    private var addCard: some View {
        PhotosPicker(selection: $photoItem, matching: .videos, photoLibrary: .shared()) {
            VStack(spacing: 10) {
                Image(systemName: isPreparing ? "hourglass" : "plus")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 54, height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Theme.accent.opacity(0.12))
                    )
                Text(isPreparing ? L("读取视频中…") : L("从相册中选片"))
                    .font(.subheadline.weight(.semibold))
                Text(L("选一段视频，按上面的段数切成新片段"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(0.28), lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
        .disabled(isPreparing || isProcessing)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L("说明"), systemImage: "info.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(L("每段至少 1 秒，时长不够时能分的段数会自动收窄。分段只在关闭本页时删除临时文件；点右上角导出会把每一段写进相册。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
    }

    /// 选完片后的确认弹层：把预估耗时放大、上主色
    private var confirmOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 14) {
                Text(L("开始分割？"))
                    .font(.headline)

                Text(L("「{1}」分 {2} 段，每段约 {3}", sourceTitle, Int(parts), splitStamp(duration / max(parts, 1))))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                VStack(spacing: 2) {
                    Text(L("按本机速度预计需要"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(VideoSplitter.estimateLabel(VideoSplitter.estimate(duration: duration, parts: Int(parts))))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 10) {
                    Button {
                        showConfirm = false
                        cleanupTemp()
                        tempURL = nil
                        duration = 0
                    } label: {
                        Text(L("取消"))
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                Theme.surfaceElevated,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)

                    Button {
                        showConfirm = false
                        Task { @MainActor in start() }
                    } label: {
                        Text(L("开始分割"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                Theme.accent,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .frame(maxWidth: 320)
            .background(
                Theme.surface,
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .shadow(color: .black.opacity(0.18), radius: 26, y: 10)
            .padding(.horizontal, 30)
        }
    }

    // MARK: - 处理蒙版

    private var processingMask: some View {
        ZStack {
            Color(red: 0.052, green: 0.052, blue: 0.058)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 0) {
                HStack {
                    Button {
                        showCancelProcessing = true
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    Spacer()
                }
                .padding(.leading, 6)
                .padding(.top, 4)

                Spacer(minLength: 0)

                VStack(spacing: 30) {
                    ProcessingOrb()

                    VStack(spacing: 12) {
                        Text(L("视频分割中 {1}%", Int(progress * 100)))
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                        Text(phaseText.isEmpty ? L("正在切分视频，请不要锁屏或切换程序") : phaseText)
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.42))
                            .multilineTextAlignment(.center)
                    }
                }
                .offset(y: -36)

                Spacer(minLength: 0)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
        .alert(L("停止分割？"), isPresented: $showCancelProcessing) {
            Button(L("停止分割"), role: .destructive) {
                Task { @MainActor in cancelProcessing() }
            }
            Button(L("继续"), role: .cancel) {}
        } message: {
            Text(L("已经切出的片段会丢弃，原视频不受影响。"))
        }
    }

    // MARK: - 结果页

    private func resultScreen(_ result: SplitResult) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button(L("关闭")) { closeResult() }
                    .font(.subheadline)
                Spacer()
                Text(L("分割完成"))
                    .font(.headline)
                Spacer()
                HStack(spacing: 12) {
                    Button {
                        // V6.9：存入视频库是高级功能，未订阅先引导订阅
                        guard requireSubscription($showProAlert) else { return }
                        Task { await saveToLibrary(result) }
                    } label: {
                        Text(isSaving ? L("保存中…") : (librarySaved ? L("已存入视频库") : L("存入视频库")))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    .disabled(isSaving)

                    Button {
                        // V6.9：导出是高级功能，未订阅先引导订阅
                        guard requireSubscription($showProAlert) else { return }
                        Task { await exportToAlbum(result) }
                    } label: {
                        Text(isExporting ? L("导出中…") : (hasExported ? L("已导出") : L("导出")))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(minWidth: 34, alignment: .trailing)
                    }
                    .disabled(isExporting || hasExported)
                }
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.vertical, 12)

            HStack(spacing: 10) {
                infoChip(icon: "square.split.2x1", text: L("{1} 段", result.parts.count))
                infoChip(icon: "clock", text: L("总时长 {1}", result.totalDuration.timecode))
                infoChip(icon: "arrow.left.arrow.right", text: L("每段约 {1}", splitStamp(result.totalDuration / Double(max(result.parts.count, 1)))))
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 10)
            .padding(.horizontal, Theme.pagePadding)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(result.parts) { part in
                        partRow(part)
                    }
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.bottom, 24)
            }
        }
        .background(Theme.canvas)
    }

    private func partRow(_ part: SplitPart) -> some View {
        Button {
            openPreview(part)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.accent.opacity(0.14))
                        .frame(width: 44, height: 44)
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(L("第 {1} 段", part.index))")
                        .font(.subheadline.weight(.semibold))
                    Text("\(part.timeLabel) · \(part.fileSize.fileSizeText)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.surface)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func infoChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
            Text(text)
                .font(.caption2)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Theme.surfaceElevated, in: Capsule())
    }

    /// 导出时的进度框：逐段写入相册，显示 3 / 20
    private var exportMask: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 14) {
                Text(L("正在导出"))
                    .font(.headline)
                Text(L("{1} / {2} 段", min(exportDone + 1, exportTotal), exportTotal))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.accent)
                ProgressView(value: Double(exportDone), total: Double(max(exportTotal, 1)))
                    .tint(Theme.accent)
                    .frame(width: 180)
                Text(L("正在把片段写入系统相册，请不要退出"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(22)
            .frame(maxWidth: 300)
            .background(
                Theme.surface,
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
            .padding(.horizontal, 30)
        }
    }

    // MARK: - 流程

    private func prepare(_ item: PhotosPickerItem) async {
        isPreparing = true
        defer { isPreparing = false }
        do {
            let url = try await VideoImporter.prepare(from: item)
            tempURL = url
            sourceTitle = L("相册视频")
            let asset = AVURLAsset(url: url)
            let seconds = try await asset.load(.duration).seconds
            guard seconds.isFinite, seconds > 0 else { throw VideoSplitError.noVideoTrack }
            duration = seconds
            parts = min(parts, Double(VideoSplitter.maxPartsAllowed(duration: seconds)))
            showConfirm = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func start() {
        guard let tempURL, !isProcessing else { return }
        isProcessing = true
        progress = 0
        phaseText = L("准备中…")
        let count = Int(parts)

        let task = Task {
            do {
                let split = try await VideoSplitter.run(url: tempURL, parts: count) { value, text in
                    progress = value
                    phaseText = text
                }
                if Task.isCancelled {
                    VideoSplitter.cleanUp(split)
                    throw CancellationError()
                }
                // 1.0.1：分割结果先留在临时目录，不自动写入 App 视频库；
                // 只有用户在结果页点「存入视频库」（订阅校验通过后）才入库。取消订阅不会污染视频库。
                result = split
                resultItems = [:]
                librarySaved = false
                isProcessing = false
            } catch is CancellationError {
                isProcessing = false
                errorMessage = L("已取消分割")
            } catch {
                isProcessing = false
                errorMessage = error.localizedDescription
            }
        }
        taskBox.task = task
    }

    private func cancelProcessing() {
        taskBox.cancelledFlag = true
        taskBox.task?.cancel()
        taskBox.task = nil
        isProcessing = false
        cleanupTemp()
        tempURL = nil
        duration = 0
    }

    private func openPreview(_ part: SplitPart) {
        // 已入库的片段直接用库里的条目播
        if let item = resultItems[part.id] {
            previewItem = item
            previewURL = nil
            return
        }
        // 未入库的临时片段：只挂元数据，用原始临时 URL 直接播放，不写视频库
        guard let url = part.url else { return }
        let item = VideoItem(
            title: L("第 {1} 段", part.index),
            fileName: url.lastPathComponent,
            duration: part.duration,
            fileSize: part.fileSize,
            source: .editor
        )
        previewItem = item
        previewURL = url
    }

    /// 调试用：`-splitPlaybackMode listOnce|listLoop` 直接以该模式打开播放器
    private var debugPlaybackMode: PlaybackMode {
        #if DEBUG
        if let raw = UserDefaults.standard.string(forKey: "splitPlaybackMode"),
           let mode = PlaybackMode(rawValue: raw) {
            return mode
        }
        #endif
        // V6.41：没有调试 flag 时沿用播放器的持久化默认（与正常入口一致）。
        return PlaybackPrefs.currentPlaybackMode
    }

    /// 订阅校验通过后，把分割片段写入 App 视频库（付费动作）。
    private func saveToLibrary(_ result: SplitResult) async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        var saved = 0
        for part in result.parts {
            guard let url = part.url else { continue }
            do {
                let item = try await library.importExport(
                    fileURL: url,
                    title: "\(result.baseName)-\(part.index)"
                )
                resultItems[part.id] = item
                saved += 1
            } catch {
                exportErrorMessage = L("第 {1} 段存入失败：{2}", part.index, error.localizedDescription)
                break
            }
        }
        if saved > 0 {
            librarySaved = true
            toastMessage = L("已存入视频库 {1} 段", saved)
        }
    }

    private func exportToAlbum(_ result: SplitResult) async {
        guard !isExporting, !hasExported else { return }
        isExporting = true
        exportDone = 0
        exportTotal = result.parts.count
        // V6.8：先确认权限，没权限直接弹窗引导去设置，不再逐段静默失败
        guard await VideoSplitter.ensureAddPermission() else {
            isExporting = false
            showPermissionAlert = true
            return
        }
        // 短片只有一个片段时写入几乎瞬间完成，遮罩会一闪而过。
        // 记录起点，循环结束后补足到至少 1 秒再收起「正在导出」遮罩。
        let started = Date()
        var saved = 0
        var failure: String?
        for part in result.parts {
            guard let url = part.url else { continue }
            do {
                try await VideoSplitter.saveToPhotos(url)
                saved += 1
                exportDone = saved
            } catch {
                failure = error.localizedDescription
                break
            }
        }
        let elapsed = Date().timeIntervalSince(started)
        if elapsed < 1 {
            try? await Task.sleep(nanoseconds: UInt64((1 - elapsed) * 1_000_000_000))
        }
        isExporting = false
        if let failure {
            // 部分成功时也告知已写入几段，避免用户以为全丢
            exportDone = saved
            exportErrorMessage = saved > 0
                ? L("已导出 {1} 段到相册，其余失败：{2}", saved, failure)
                : failure
        } else {
            hasExported = true
            exportDone = saved
            showExportSuccess = true
        }
    }

    private func closeResult() {
        result.map(VideoSplitter.cleanUp)
        dismiss()
    }

    private func cleanupTemp() {
        if let tempURL {
            VideoImporter.cleanTemporaryFile(at: tempURL)
        }
    }

    // MARK: - Debug

    private func debugAutoRunIfNeeded() {
        guard let debugURL else { return }
        tempURL = debugURL
        sourceTitle = debugURL.lastPathComponent
        Task {
            if let seconds = try? await AVURLAsset(url: debugURL).load(.duration).seconds, seconds.isFinite {
                duration = seconds
                let wanted = UserDefaults.standard.integer(forKey: "splitParts")
                let target = wanted > 0 ? wanted : 2
                parts = Double(min(target, VideoSplitter.maxPartsAllowed(duration: seconds)))
            }
            if UserDefaults.standard.bool(forKey: "splitConfirmOnly") {
                showConfirm = true
            } else {
                start()
            }
        }
    }
}
