import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

/// MacFaceMask 的页面层：只放 SwiftUI 视图；检测/打码/导出的逻辑仍在 MacFaceMask.swift。

struct MacFaceMaskView: View {
    @ObservedObject var library: LibraryStore
    var onClose: () -> Void
    var debugURL: URL?

    @AppStorage(MacFaceMaskPrefs.styleKey) private var styleRaw = MacFaceMaskStyle.pixelate.rawValue

    @State private var sourceURL: URL?
    @State private var sourceDuration: Double = 0
    @State private var isPreparing = false
    @State private var showConfirm = false
    @State private var estimateText = ""
    @State private var isProcessing = false
    @State private var progress: Double = 0
    @State private var phaseText = T("正在定位人脸")
    @State private var result: MacFaceMaskResult?
    @State private var showCancelAlert = false
    @State private var toast: String?
    @State private var toastToken = 0
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var isExporting = false
    /// V6.9：未订阅时点「存入视频库 / 另存为」弹付费墙
    @State private var showProAlert = false
    @State private var runTask: Task<Void, Never>?

    private var style: MacFaceMaskStyle {
        MacFaceMaskStyle(rawValue: styleRaw) ?? .pixelate
    }

    var body: some View {
        ZStack {
            MacTheme.canvas.ignoresSafeArea()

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
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.callout)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.82), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
                        .padding(.bottom, 22)
                }
            }
        }
        .task { await autoStartIfNeeded() }
        // 关窗（含窗口红点）自动删掉临时打码视频，只有用户主动存入视频库 / 导出才留文件
        .onDisappear {
            if let result { try? FileManager.default.removeItem(at: result.url) }
        }
        .alert(T("打码失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(T("知道了"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(T("停止打码？"), isPresented: $showCancelAlert) {
            Button(T("停止打码"), role: .destructive) { cancelProcessing() }
            Button(T("继续"), role: .cancel) {}
        } message: {
            Text(T("这一段处理进度会丢弃，原视频不受影响。"))
        }
        // V6.9：保存是高级功能的付费墙
        .proGateAlert(isPresented: $showProAlert)
    }

    // MARK: 选片页

    private var setupScreen: some View {
        VStack(spacing: 0) {
            header(title: T("一键人脸打码"), trailing: nil)

            ScrollView {
                VStack(spacing: 16) {
                    introCard
                    pickCard
                    styleCard
                    noteCard
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.vertical, 16)
            }
        }
    }

    private func header(title: String, trailing: AnyView?) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            if let trailing { trailing }
        }
        .padding(.horizontal, MacTheme.pagePadding)
        .padding(.vertical, 12)
        .background(MacTheme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
        }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "face.dashed")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 38, height: 38)
                    .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(T("自动把画面里的人脸遮住"))
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(T("逐帧找人脸，整段重新编码，出一个打码新片"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                bullet(T("逐帧检测人脸位置，整段视频里的人都会被遮住"))
                bullet(T("四种遮挡方式，块大小和模糊半径都跟着脸宽走"))
                bullet(T("全程在本机处理，原视频不动，也不会上传"))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(MacTheme.accent.opacity(0.6))
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var pickCard: some View {
        Button {
            Task { @MainActor in pickVideo() }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: isPreparing ? "hourglass" : "plus")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 54, height: 54)
                    .background(MacTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(isPreparing ? T("读取视频中…") : T("选择一个视频文件"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(T("选本地视频，处理好后生成一个打了码的新片"))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
            .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(MacTheme.accent.opacity(0.28), lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
        .disabled(isPreparing || isProcessing)
    }

    private var styleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(T("打码方式"), systemImage: "paintbrush")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text(T("会记住上次的选择"))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.4))
            }

            VStack(spacing: 0) {
                ForEach(MacFaceMaskStyle.allCases) { option in
                    Button {
                        styleRaw = option.rawValue
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: option.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(option == style ? MacTheme.accent : Color.white.opacity(0.45))
                                .frame(width: 30, height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill((option == style ? MacTheme.accent : Color.white).opacity(0.1))
                                )
                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Text(option.detail)
                                    .font(.caption2)
                                    .foregroundStyle(Color.white.opacity(0.5))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: option == style ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(option == style ? MacTheme.accent : Color.white.opacity(0.25))
                                .padding(.top, 4)
                        }
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if option != MacFaceMaskStyle.allCases.last {
                        Rectangle()
                            .fill(Color.white.opacity(0.06))
                            .frame(height: 1)
                            .padding(.leading, 42)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(T("说明"), systemImage: "info.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.55))
            Text(T("打码要重新编码整段视频，画质会有轻微损失。侧脸、被手挡住的脸、画面里很小的人脸可能漏检，重要素材建议先看一遍结果。处理期间窗口不要关，关了会中断。"))
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: 确认 / 处理

    private var confirmOverlay: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture {}

            VStack(spacing: 14) {
                Text(T("开始打码？"))
                    .font(.headline)
                    .foregroundStyle(.white)

                Text(T("时长 {1} · {2}", sourceDuration.timecode, style.title))
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.55))

                VStack(spacing: 2) {
                    Text(T("预计需要"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.5))
                    Text(estimateText.isEmpty ? T("几秒") : estimateText)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(MacTheme.accent)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)

                Text(T("要重新编码整段视频，越长的片子越久。"))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.42))

                HStack(spacing: 10) {
                    Button {
                        showConfirm = false
                        sourceURL = nil
                    } label: {
                        Text(T("取消"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showConfirm = false
                        start()
                    } label: {
                        Text(T("开始打码"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .frame(width: 350)
            .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.4), radius: 26, y: 10)
        }
    }

    private var processingMask: some View {
        ZStack {
            Color(red: 0.052, green: 0.052, blue: 0.058)
                .ignoresSafeArea()
            VStack(spacing: 24) {
                ProgressView()
                    .controlSize(.large)
                    .tint(MacTheme.accent)
                Text(T("人脸打码中 {1}%", Int(progress * 100)))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text(phaseText)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.42))

                ProgressView(value: progress)
                    .frame(width: 280)
                    .tint(MacTheme.accent)

                Button(T("停止打码")) { showCancelAlert = true }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .transition(.opacity)
    }

    // MARK: 结果页

    private func resultScreen(_ result: MacFaceMaskResult) -> some View {
        VStack(spacing: 0) {
            header(
                title: T("打码完成"),
                trailing: AnyView(
                    HStack(spacing: 10) {
                        Button(isSaving ? T("保存中…") : T("存入视频库")) {
                            // V6.9：存入视频库是高级功能，未订阅先引导订阅
                            guard requireSubscription($showProAlert) else { return }
                            saveToLibrary(result)
                        }
                        .buttonStyle(MacMaskAccentButtonStyle())
                        .disabled(isSaving || isExporting)
                        Button(isExporting ? T("导出中…") : T("另存为…")) {
                            // V6.9：另存为同样属于「拿走结果」，一并门禁
                            guard requireSubscription($showProAlert) else { return }
                            exportCopy(result)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSaving || isExporting)
                        Button(T("关闭")) { closeCleanup(result) }
                            .buttonStyle(.bordered)
                    }
                )
            )

            HStack(spacing: 10) {
                infoChip(icon: "person.crop.circle", text: T("检测到 {1} 个人", result.faceCount))
                infoChip(icon: "clock", text: T("时长 {1}", result.duration.timecode))
                infoChip(icon: "paintbrush", text: result.style.title)
                Spacer()
                Button(T("再打一次")) {
                    // 先把上一轮临时成片删掉，再回到选片页
                    try? FileManager.default.removeItem(at: result.url)
                    self.result = nil
                    sourceURL = nil
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.6))
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.vertical, 10)

            MacMaskPreview(url: result.url)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.bottom, 16)
        }
    }

    private func infoChip(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption2.weight(.semibold))
            Text(text).font(.caption2)
        }
        .foregroundStyle(Color.white.opacity(0.6))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    // MARK: 流程

    private func autoStartIfNeeded() async {
        guard let debugURL, result == nil, !isProcessing, !isPreparing, sourceURL == nil else { return }
        if let styleRawDebug = UserDefaults.standard.string(forKey: "faceMaskStyle"),
           MacFaceMaskStyle(rawValue: styleRawDebug) != nil {
            styleRaw = styleRawDebug
        }
        await configure(url: debugURL, autoStart: UserDefaults.standard.bool(forKey: "faceMaskSkipConfirm"))
    }

    @MainActor
    private func pickVideo() {
        guard let url = MacAlerts.chooseVideoFile() else { return }
        Task { await configure(url: url, autoStart: false) }
    }

    @MainActor
    private func configure(url: URL, autoStart: Bool) async {
        isPreparing = true
        sourceURL = url
        let asset = AVURLAsset(url: url)
        sourceDuration = (try? await asset.load(.duration).seconds) ?? 0
        estimateText = MacFaceMasker.estimateLabel(
            MacFaceMasker.estimate(duration: sourceDuration, style: style)
        )
        isPreparing = false
        if autoStart {
            start()
        } else {
            showConfirm = true
        }
    }

    private func start() {
        guard let url = sourceURL else { return }
        isProcessing = true
        progress = 0
        phaseText = T("正在定位并遮挡人脸")
        runTask = Task {
            do {
                let res = try await MacFaceMasker.run(url: url, style: style) { value in
                    Task { @MainActor in
                        progress = value
                        phaseText = value > 0.55 ? T("正在重新编码画面") : T("正在定位并遮挡人脸")
                    }
                }
                await MainActor.run {
                    isProcessing = false
                    result = res
                }
            } catch {
                await MainActor.run {
                    isProcessing = false
                    if let maskError = error as? MacFaceMaskError, case .cancelled = maskError { return }
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func cancelProcessing() {
        runTask?.cancel()
        runTask = nil
        isProcessing = false
        progress = 0
    }

    private func saveToLibrary(_ result: MacFaceMaskResult) {
        isSaving = true
        let title = T("{1}-打码", result.sourceTitle)
        Task { @MainActor in
            do {
                try await library.importExport(fileURL: result.url, title: title)
                isSaving = false
                showToast(T("已存入视频库"))
            } catch {
                isSaving = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func exportCopy(_ result: MacFaceMaskResult) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = T("{1}-打码.mp4", result.sourceTitle)
        panel.canCreateDirectories = true
        panel.title = T("导出打码视频")
        panel.prompt = T("导出")
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        isExporting = true
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: result.url, to: dest)
            isExporting = false
            showToast(T("已导出到 {1}", dest.lastPathComponent))
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            isExporting = false
            errorMessage = error.localizedDescription
        }
    }

    private func closeCleanup(_ result: MacFaceMaskResult) {
        try? FileManager.default.removeItem(at: result.url)
        onClose()
    }

    private func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if toastToken == token { toast = nil }
        }
    }
}

/// 结果页主色按钮
private struct MacMaskAccentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(MacTheme.accent.opacity(configuration.isPressed ? 0.8 : 1))
            )
            .contentShape(Rectangle())
    }
}

// MARK: - 结果预览（播放 + 可拖动进度条）

private struct MacMaskPreview: View {
    let url: URL

    @State private var player = AVPlayer()
    @State private var duration: Double = 0
    @State private var time: Double = 0
    @State private var isPlaying = false
    @State private var isScrubbing = false
    @State private var timeObserver: Any?

    var body: some View {
        VStack(spacing: 8) {
            MacPlayerSurface(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)

            HStack(spacing: 12) {
                Button {
                    togglePlay()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(MacTheme.accent, in: Circle())
                }
                .buttonStyle(.plain)

                VStack(spacing: 2) {
                    Slider(
                        value: Binding(
                            get: { min(time, max(duration, 0.01)) },
                            set: { newValue in
                                time = newValue
                                seek(to: newValue)
                            }
                        ),
                        in: 0...max(duration, 0.01),
                        onEditingChanged: { editing in
                            isScrubbing = editing
                            if editing {
                                player.pause()
                                isPlaying = false
                            }
                        }
                    )
                    .tint(MacTheme.accent)

                    HStack {
                        Text(time.timecode)
                        Spacer()
                        Text(duration.timecode)
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.45))
                }
            }
        }
        .padding(10)
        .background(MacTheme.surface)
        .onAppear {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            let asset = AVURLAsset(url: url)
            Task {
                let seconds = (try? await asset.load(.duration).seconds) ?? 0
                await MainActor.run { duration = seconds }
            }
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                queue: .main
            ) { current in
                guard !isScrubbing else { return }
                time = current.seconds
                if let item = player.currentItem, item.duration.seconds > 0,
                   current.seconds >= item.duration.seconds - 0.05 {
                    isPlaying = false
                }
            }
        }
        .onDisappear {
            if let timeObserver { player.removeTimeObserver(timeObserver) }
            player.pause()
        }
    }

    private func togglePlay() {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            if duration > 0, time >= duration - 0.1 {
                seek(to: 0)
                time = 0
            }
            player.play()
            isPlaying = true
        }
    }

    private func seek(to seconds: Double) {
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
