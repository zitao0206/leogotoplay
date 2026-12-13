import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

struct MacExportConfigSheet: View {
    /// 面板里两行说明（原始视频参数 / 时长·大小·导出时间）共用这一个字号。
    /// 以前上面那行还挂了 `minimumScaleFactor(0.7)`：源参数一长就被压到 10pt 左右，
    /// 和下面那行并排看一高一低，所以现在统一按这一档排，放不下就折行，不再缩字。
    private let exportInfoFontSize: CGFloat = 11.5
    /// 两行共用的正文字形：同字号、同数字宽度（之前只有下面那行是等宽数字）
    private var exportInfoFont: Font {
        .system(size: exportInfoFontSize).monospacedDigit()
    }
    /// 行首小标题（「视频原始参数：」）比正文稍重，但字号一致
    private var exportInfoLabelFont: Font {
        .system(size: exportInfoFontSize, weight: .medium).monospacedDigit()
    }
    @ObservedObject var model: MacEditorModel
    @Binding var options: MacExportOptions
    let onCancel: () -> Void
    let onSubmit: (MacExportOptions) -> Void

    @State private var hoveringFolder = false
    @State private var hoveringTitlePicker = false
    @State private var audioExpanded = false
    /// 面板里要判断「时间轴有没有声音」。合成一次不便宜，别放在 body 里跟着每次重绘算，
    /// 打开面板时算一次就够。
    @State private var timelineHasAudio = true

    private var durationText: String {
        let total = Int(model.outputDuration.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return T("{1} 时 {2} 分 {3} 秒", h, m, s) }
        if m > 0 { return T("{1} 分 {2} 秒", m, s) }
        return T("{1} 秒", s)
    }

    private var sizeText: String {
        let bytes = model.estimatedExportBytes(quality: options.quality,
                                              duration: model.outputDuration,
                                              options: options)
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = Double(bytes) / 1_000_000
        return String(format: "%.0f MB", mb)
    }

    /// 导出耗时预估（秒 → 用户可读文本），随分辨率 / 帧率 / 码率切换实时变化
    private var estimatedTimeText: String {
        let seconds = model.estimatedExportSeconds(quality: options.quality,
                                                   duration: model.outputDuration,
                                                   options: options)
        let total = max(1, Int(seconds.rounded()))
        if total < 60 { return T("{1} 秒", total) }
        let m = total / 60
        let s = total % 60
        return s == 0 ? T("{1} 分钟", m) : T("{1} 分 {2} 秒", m, s)
    }

    /// 标题后的下拉按钮：列出时间轴用到的视频素材原始名称，点选后直接填进标题。
    private var titlePickerMenu: some View {
        Menu {
            ForEach(model.timelineVideoTitles, id: \.self) { title in
                Button(title) {
                    options.title = title
                }
            }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MacTheme.accent)
                .frame(width: 34, height: 32)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 34, height: 32)
        .background(
            Color.white.opacity(hoveringTitlePicker ? 0.14 : 0.07),
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hoveringTitlePicker = $0 }
        .disabled(model.timelineVideoTitles.isEmpty)
        .help(T("选择标题"))
        .accessibilityLabel(T("选择标题"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(T("导出"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.bottom, 16)

            row(T("标题")) {
                HStack(spacing: 8) {
                    TextField("", text: $options.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    titlePickerMenu
                }
            }

            row(T("导出至")) {
                HStack(spacing: 8) {
                    Text(options.directory.path)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Button {
                        chooseDirectory()
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(MacTheme.accent)
                            .frame(width: 34, height: 32)
                            .background(Color.white.opacity(hoveringFolder ? 0.14 : 0.07),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringFolder = $0 }
                    .help(T("选择导出目录"))
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(T("原始视频："))
                    .font(exportInfoLabelFont)
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize()
                Text(configSummary)
                    .font(exportInfoFont)
                    .foregroundStyle(.white.opacity(0.8))
                    // 放不下就折到第二行，不缩小字号（缩了就和下面那行不一样大）
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 16)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.bottom, 8)

            sectionHeader(T("视频导出"), isOn: $options.exportsVideo)

            Group {
                optionRow(T("分辨率"), topic: .resolution) {
                menuField(resolutionTitle(options.quality)) {
                    ForEach(MacExportResolution.allCases) { resolution in
                        Button(resolutionTitle(resolution)) { options.quality = resolution }
                    }
                }

            }

            optionRow(T("帧率"), topic: .frameRate) {
                menuField(frameRateTitle) {
                    Button(T("跟随源（{1}）", MacExportFrameRate.label(model.sourceFrameRate))) {
                        options.frameRate = .followSource
                    }
                    ForEach(frameRateChoices, id: \.self) { value in
                        Button(MacExportFrameRate.label(value)) { options.frameRate = .fps(value) }
                    }
                }
                .disabled(isPassthrough)
                .opacity(isPassthrough ? 0.45 : 1)
            }

            optionRow(T("码率"), topic: .bitrate) {
                menuField(bitrateTitle) {
                    Button(T("推荐（{1}）", formatMbps(model.recommendedBitrateMbps(for: options.quality,
                                                                                 codec: options.codec)))) {
                        options.bitrate = .recommended
                    }
                    Button(T("更低")) { options.bitrate = .lower }
                    Button(T("更高")) { options.bitrate = .higher }
                    Button(T("自定义…")) {
                        options.bitrate = .custom
                        if options.customMbps <= 0 {
                            options.customMbps = (model.recommendedBitrateMbps(for: options.quality,
                                                                              codec: options.codec) * 10).rounded() / 10
                        }
                    }
                }
                .disabled(isPassthrough)
                .opacity(isPassthrough ? 0.45 : 1)
            }

            if options.bitrate == .custom {
                row(T("码率值")) {
                    HStack(spacing: 8) {
                        TextField("", value: $options.customMbps, format: .number.precision(.fractionLength(0...2)))
                            .textFieldStyle(.plain)
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(.white)
                            .frame(width: 90)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .disabled(isPassthrough)
                        Text("Mbps")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.45))
                        Spacer(minLength: 0)
                    }
                }
            }

            optionRow(T("格式"), topic: .format) {
                menuField(options.format.title) {
                    ForEach(MacExportFormat.allCases) { format in
                        Button(format.title) { options.format = format }
                    }
                }
            }

            optionRow(T("编码"), topic: .codec) {
                menuField(options.codec.title) {
                    ForEach(MacExportCodec.allCases) { codec in
                        Button(codec.title) { options.codec = codec }
                    }
                }
                .disabled(isPassthrough)
                .opacity(isPassthrough ? 0.45 : 1)
            }

            if isPassthrough {
                Text(T("「原始」档不重编码，帧率、码率与编码直接沿用源片，上面三项不生效"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.leading, 84)
                    .padding(.bottom, 12)
            }

            }
            .disabled(!options.exportsVideo)
            .opacity(options.exportsVideo ? 1 : 0.4)

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "film")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
                Text(T("时长：{1} ｜ 大小：{2}（估计） ｜ 导出时间：约 {3}",
                       durationText, sizeText, estimatedTimeText))
                    // 和上面「原始视频」那行同一字号，同样只折行不缩字
                    .font(exportInfoFont)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .padding(.bottom, 16)

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.top, 4)
                .padding(.bottom, 8)

            collapsibleSectionHeader(
                T("音频导出"),
                isOn: $options.exportsAudio,
                isExpanded: $audioExpanded,
                summary: audioSummaryText
            )
            if audioExpanded {
                Group {
                    optionRow(T("格式"), topic: .audioFormat) {
                        menuField(options.audioFormat.title) {
                            ForEach(MacAudioExportFormat.allCases) { format in
                                Button(format.title) { options.audioFormat = format }
                            }
                        }
                    }

                    optionRow(T("比特率"), topic: .audioBitrate) {
                        menuField(options.audioBitrate.title) {
                            ForEach(MacAudioExportBitrate.allCases) { rate in
                                Button(rate.title) { options.audioBitrate = rate }
                            }
                        }
                    }

                    optionRow(T("采样率"), topic: .audioSampleRate) {
                        menuField(options.audioSampleRate.title) {
                            ForEach(MacAudioExportSampleRate.allCases) { rate in
                                Button(rate.title) { options.audioSampleRate = rate }
                            }
                        }
                    }
                }
                .disabled(!options.exportsAudio)
                .opacity(options.exportsAudio ? 1 : 0.4)

                if !timelineHasAudio {
                    Text(T("此时间轴没有声音轨道，勾选后，将导出静音音频文件。"))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
            }

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
                .padding(.vertical, 16)

            HStack(spacing: 10) {
                Spacer(minLength: 12)
                Button {
                    onCancel()
                } label: {
                    Text(T("取消"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(Color.white.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    onSubmit(options)
                } label: {
                    Text(T("导出"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(MacTheme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!options.exportsVideo && !options.exportsAudio)
                .opacity((options.exportsVideo || options.exportsAudio) ? 1 : 0.4)
            }
        }
        .onAppear {
            // 时间轴没有音轨时仍允许勾选「音频导出」，导出侧会生成与视频等长的静音音频
            timelineHasAudio = model.hasExportableAudio
            audioExpanded = options.exportsAudio
            // 纯音频时间轴：视频段没有可导的东西，直接只留音频段
            if model.isAudioOnlyTimeline {
                options.exportsVideo = false
                options.exportsAudio = true
            } else if !options.exportsVideo && !options.exportsAudio {
                options.exportsVideo = true
            }
        }
        .onChange(of: options.exportsAudio) { isOn in
            if isOn { audioExpanded = true }
        }
        // 每改一项就落盘：下次打开面板、下次导出都沿用这次的选择
        .onChange(of: options) { newValue in
            MacExportOptions.rememberChoices(newValue)
        }
        .padding(24)
        .frame(width: 660)
        .background(MacTheme.surface)
    }

    /// 真正的「不重编码」：选了「原始」并且没有封面首帧要烧进去。
    /// 设过封面（含未设封面时退回的素材首帧）就一定重编码，这时帧率 / 码率 / 编码都算数，不能置灰。

    private var isPassthrough: Bool {
        options.quality == .original && model.effectiveCoverImage == nil
    }

    /// 收起音频段时仍能一眼看到当前音频设置
    private var audioSummaryText: String {
        "\(options.audioFormat.title) · \(options.audioBitrate.title) · \(options.audioSampleRate.title)"
    }

    /// 原始视频参数，描述导入的源片本身，不随后面四项变
    private var configSummary: String {
        let size = model.sourcePixelSize
        let resolution = "\(Int(size.width))×\(Int(size.height))"
        let fps = "\(MacExportFrameRate.label(model.sourceFrameRate))fps"
        let mbps = String(format: "%.2f Mbps", model.sourceBitrateMbps)
        let format = "\(model.sourceFormat.shortTitle)（\(model.sourceCodecLabel)）"
        return T("大小：{1}，分辨率：{2}，帧率：{3}，码率：{4}，格式：{5}",
                 T("约 {1}", compactSizeText(model.sourceSizeBytes)), resolution, fps, mbps, format)
    }

    /// 源片大小用紧凑写法（879M / 1.2G），和参数行其余项更协调
    private func compactSizeText(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "—" }
        let mb = Double(bytes) / 1_000_000
        if mb >= 1_000 { return String(format: "%.1fG", mb / 1_000) }
        if mb >= 10 { return String(format: "%.0fM", mb) }
        if mb >= 1 { return String(format: "%.1fM", mb) }
        return String(format: "%.0fK", Double(bytes) / 1_000)
    }

    private var frameRateTitle: String {
        if let value = options.frameRate.value { return MacExportFrameRate.label(value) }
        return T("跟随源（{1}）", MacExportFrameRate.label(model.sourceFrameRate))
    }

    private var bitrateTitle: String {
        switch options.bitrate {
        case .recommended:
            return T("推荐（{1}）", formatMbps(model.recommendedBitrateMbps(for: options.quality,
                                                                         codec: options.codec)))
        case .lower: return T("更低")
        case .higher: return T("更高")
        case .custom:
            return options.customMbps > 0 ? T("自定义（{1}）", formatMbps(options.customMbps)) : T("自定义")
        }
    }

    /// 只列比源低（含相同）的档位：不插帧，选更高的没有意义
    private var frameRateChoices: [Double] {
        let source = model.sourceFrameRate
        return MacExportFrameRate.choices.filter { $0 <= source + 0.5 }
    }

    private func formatMbps(_ value: Double) -> String {
        value >= 10 ? String(format: "%.1f Mbps", value) : String(format: "%.2f Mbps", value)
    }

    private func resolutionTitle(_ quality: MacExportResolution) -> String {
        switch quality {
        case .original:
            let plan = model.exportPlan(for: .original)
            return T("原始（{1}×{2}）", plan.width, plan.height)
        case .p1080: return "1920×1080p"
        case .p720: return "1280×720p"
        case .p480: return "854×480p"
        }
    }

    /// 和参考图一致的下拉框：一个灰底圆角条，左边当前值、右边 chevron
    @ViewBuilder
    private func menuField<Content: View>(_ current: String, @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack {
                Text(current)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    @ViewBuilder
    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 92, alignment: .leading)
                .lineLimit(1)
            content()
        }
        .padding(.bottom, 12)
    }

    /// 带「?」说明按钮的一行：点问号弹一段这个参数到底影响什么
    @ViewBuilder
    private func optionRow<Content: View>(_ label: String, topic: ExportHelpTopic? = nil,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 92, alignment: .leading)
                .lineLimit(1)
            content()
                .frame(width: 230)
            if let topic {
                ExportHelpButton(topic: topic)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 12)
    }

    /// 段落标题：左侧勾选框 + 标题（点标题也能切换），照剪映的「视频导出 / 音频导出」
    @ViewBuilder
    private func sectionHeader(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Button {
                isOn.wrappedValue.toggle()
            } label: {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? MacTheme.accent : Color.white.opacity(0.35))
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(isOn.wrappedValue ? 0.95 : 0.5))
                .contentShape(Rectangle())
                .onTapGesture { isOn.wrappedValue.toggle() }

            Spacer(minLength: 0)
        }
        .padding(.bottom, 12)
    }

    /// 音频段标题：可勾选，也可用右侧箭头收起参数，收起时仍显示当前格式摘要
    @ViewBuilder
    private func collapsibleSectionHeader(_ title: String, isOn: Binding<Bool>,
                                          isExpanded: Binding<Bool>, summary: String) -> some View {
        HStack(spacing: 8) {
            Button {
                isOn.wrappedValue.toggle()
                if isOn.wrappedValue { isExpanded.wrappedValue = true }
            } label: {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? MacTheme.accent : Color.white.opacity(0.35))
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(isOn.wrappedValue ? 0.95 : 0.5))
                .contentShape(Rectangle())
                .onTapGesture {
                    isOn.wrappedValue.toggle()
                    if isOn.wrappedValue { isExpanded.wrappedValue = true }
                }

            Spacer(minLength: 8)

            if !isExpanded.wrappedValue {
                Text(summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.38))
                    .lineLimit(1)
            }

            Button {
                isExpanded.wrappedValue.toggle()
            } label: {
                Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 12)
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = T("选择")
        panel.message = T("选择导出视频保存的位置")
        panel.directoryURL = options.directory
        if panel.runModal() == .OK, let url = panel.url {
            options.directory = url
            // 存书签而不只是路径：沙盒授权的有效期只到本次会话
            MacExportOptions.rememberDirectory(url)
        }
    }
}
