import AppKit
import AVFoundation
import LeogotoPlayCore
import Speech
import SwiftUI
import Vision

/// MacTextExtract 的页面层：只放 SwiftUI 视图；抽帧/识别/导出的逻辑仍在 MacTextExtract.swift。

struct MacTextExtractView: View {
    var onClose: () -> Void
    var debugURL: URL?

    @AppStorage(MacTextExtractPrefs.framesKey) private var includeScreen = true
    @AppStorage(MacTextExtractPrefs.speechKey) private var includeSpeech = true

    @State private var sourceURL: URL?
    @State private var isPreparing = false
    @State private var showConfirm = false
    @State private var estimateText = ""
    @State private var sourceDuration: Double = 0
    @State private var isProcessing = false
    @State private var progress: Double = 0
    @State private var phaseText = T("准备中…")
    @State private var result: MacTextExtractResult?
    @State private var toast: String?
    @State private var toastToken = 0
    @State private var errorMessage: String?
    @State private var showCancelAlert = false
    /// V6.9：未订阅时点「复制全部文字 / 导出 txt」弹付费墙
    @State private var showProAlert = false
    @State private var runTask: Task<Void, Never>?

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
        .alert(T("提取失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(T("知道了"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(T("停止提取？"), isPresented: $showCancelAlert) {
            Button(T("停止提取"), role: .destructive) { cancelProcessing() }
            Button(T("继续"), role: .cancel) {}
        } message: {
            Text(T("已经识别出来的文字会一并丢弃，视频本身不受影响。"))
        }
        // V6.9：复制 / 导出是高级功能的付费墙
        .proGateAlert(isPresented: $showProAlert)
    }

    // MARK: 选片页

    private var setupScreen: some View {
        VStack(spacing: 0) {
            header(title: T("一键提取文字"), trailing: nil)

            ScrollView {
                VStack(spacing: 16) {
                    introCard
                    pickCard
                    optionCard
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
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                    .frame(width: 38, height: 38)
                    .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(T("把视频里的文字全拿出来"))
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(T("画面字幕 + 说话内容，一次转成可以复制的文本"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                bullet(T("逐 0.5 秒抽帧，识别画面里出现的字幕与贴片文字"))
                bullet(T("声音按 30 秒切片转写，分出句子并带上时间码"))
                bullet(T("两种来源可以只取一种，也可以都要"))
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
                Text(T("只做识别，不改动原视频，也不会上传"))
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

    private var optionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(T("提取内容"), systemImage: "checklist")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Text(T("至少保留一项"))
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.4))
            }

            VStack(spacing: 0) {
                optionRow(
                    isOn: Binding(
                        get: { includeScreen },
                        set: { value in
                            if !value && !includeSpeech { return }
                            includeScreen = value
                        }
                    ),
                    title: T("画面字幕文字"),
                    detail: T("识别画面里出现的字幕与贴片文字"),
                    symbol: "textformat"
                )

                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 1)
                    .padding(.leading, 2)

                optionRow(
                    isOn: Binding(
                        get: { includeSpeech },
                        set: { value in
                            if !value && !includeScreen { return }
                            includeSpeech = value
                        }
                    ),
                    title: T("声音转文字"),
                    detail: T("把说话内容转写出来，带时间码"),
                    symbol: "waveform"
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(T("这个设置会记在这台 Mac 上，下次进来还是这次的选择。"))
                .font(.caption2)
                .foregroundStyle(Color.white.opacity(0.4))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MacTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func optionRow(isOn: Binding<Bool>, title: String, detail: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? MacTheme.accent : Color.white.opacity(0.4))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((isOn.wrappedValue ? MacTheme.accent : Color.white).opacity(0.1))
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(MacTheme.accent)
        }
        .padding(.vertical, 7)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(T("说明"), systemImage: "info.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.55))
            Text(T("只认画面里看得见的字，视频自带的独立字幕轨道读不到；音乐、多人抢话、方言会降低声音转写的准确度，结果建议再核对一遍。声音转写要重新导出音轨，长片会等得久一些。"))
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
                Text(T("开始提取？"))
                    .font(.headline)
                    .foregroundStyle(.white)

                Text(T("时长 {1} · {2}", sourceDuration.timecode, optionSummary))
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

                Text(T("声音转写要用系统语音识别，第一次会弹权限请求。"))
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
                        Text(T("开始提取"))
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

    private var optionSummary: String {
        switch (includeScreen, includeSpeech) {
        case (true, true): return T("画面 + 声音")
        case (true, false): return T("只取画面文字")
        case (false, true): return T("只转写声音")
        default: return T("画面 + 声音")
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
                Text(T("文字提取中 {1}%", Int(progress * 100)))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text(phaseText)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.white.opacity(0.42))

                ProgressView(value: progress)
                    .frame(width: 280)
                    .tint(MacTheme.accent)

                Button(T("停止提取")) { showCancelAlert = true }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(Color.white.opacity(0.6))
            }
        }
        .transition(.opacity)
    }

    // MARK: 结果页

    private func resultScreen(_ result: MacTextExtractResult) -> some View {
        VStack(spacing: 0) {
            header(
                title: T("提取结果"),
                trailing: AnyView(
                    HStack(spacing: 10) {
                        Button(T("复制全部文字")) {
                            // V6.9：复制全部文字是高级功能，未订阅先引导订阅
                            guard requireSubscription($showProAlert) else { return }
                            copyAll(result)
                        }
                        .buttonStyle(MacTextAccentButtonStyle())
                        .disabled(result.lines.isEmpty)
                        Button(T("导出 txt…")) {
                            // V6.9：导出 txt 同样属于「拿走结果」
                            guard requireSubscription($showProAlert) else { return }
                            exportTxt(result)
                        }
                        .buttonStyle(.bordered)
                        .disabled(result.lines.isEmpty)
                        Button(T("关闭")) { onClose() }
                            .buttonStyle(.bordered)
                    }
                )
            )

            HStack(spacing: 10) {
                infoChip(icon: "text.alignleft", text: T("共 {1} 条", result.lines.count))
                infoChip(icon: "textformat", text: T("画面 {1}", result.screenCount))
                infoChip(icon: "waveform", text: T("语音 {1}", result.speechCount))
                Spacer()
                Button(T("再提一次")) {
                    self.result = nil
                    sourceURL = nil
                }
                .buttonStyle(.plain)
                .font(.footnote)
                .foregroundStyle(Color.white.opacity(0.6))
            }
            .padding(.horizontal, MacTheme.pagePadding)
            .padding(.vertical, 10)

            if !result.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(result.warnings, id: \.self) { warning in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(MacTheme.accent)
                            Text(warning)
                                .font(.caption2)
                                .foregroundStyle(Color.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.bottom, 6)
            }

            if result.lines.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Color.white.opacity(0.3))
                    Text(T("没提取到文字"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(T("这个视频里没有识别到可见的字幕，声音也没转出内容。"))
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(result.lines) { line in
                            lineRow(line)
                        }
                    }
                    .padding(.horizontal, MacTheme.pagePadding)
                    .padding(.bottom, 20)
                }
            }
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

    private func lineRow(_ line: MacExtractedLine) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(line.timeLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.45))
                Text(line.source.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(line.source == .screen ? MacTheme.accent : Color(red: 0.45, green: 0.68, blue: 1))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (line.source == .screen ? MacTheme.accent : Color(red: 0.45, green: 0.68, blue: 1)).opacity(0.14),
                        in: Capsule()
                    )
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line.text, forType: .string)
                    showToast(T("已复制这一条"))
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption2)
                        .foregroundStyle(Color.white.opacity(0.4))
                }
                .buttonStyle(.plain)
                .help(T("复制这一条"))
            }
            Text(line.text)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: 流程

    private func autoStartIfNeeded() async {
        guard let debugURL, result == nil, !isProcessing, !isPreparing, sourceURL == nil else { return }
        if UserDefaults.standard.bool(forKey: "textExtractScreenOnly") {
            includeScreen = true
            includeSpeech = false
        }
        await configure(url: debugURL, autoStart: UserDefaults.standard.bool(forKey: "textExtractSkipConfirm"))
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
        estimateText = MacTextExtractor.estimateLabel(
            MacTextExtractor.estimate(
                duration: sourceDuration,
                includeScreen: includeScreen,
                includeSpeech: includeSpeech
            )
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
        phaseText = T("准备中…")
        runTask = Task {
            do {
                let res = try await MacTextExtractor.run(
                    url: url,
                    includeScreen: includeScreen,
                    includeSpeech: includeSpeech
                ) { value, phase in
                    Task { @MainActor in
                        progress = value
                        phaseText = phase
                    }
                }
                await MainActor.run {
                    isProcessing = false
                    result = res
                }
            } catch is CancellationError {
                await MainActor.run { isProcessing = false }
            } catch {
                await MainActor.run {
                    isProcessing = false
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

    private func copyAll(_ result: MacTextExtractResult) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result.plainText, forType: .string)
        showToast(T("已复制 {1} 条文字", result.lines.count))
    }

    private func exportTxt(_ result: MacTextExtractResult) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = T("文字提取.txt")
        panel.canCreateDirectories = true
        panel.title = T("导出文字")
        panel.prompt = T("导出")
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try result.stampedText.write(to: dest, atomically: true, encoding: .utf8)
            showToast(T("已导出到 {1}", dest.lastPathComponent))
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if toastToken == token { toast = nil }
        }
    }
}

private struct MacTextAccentButtonStyle: ButtonStyle {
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
