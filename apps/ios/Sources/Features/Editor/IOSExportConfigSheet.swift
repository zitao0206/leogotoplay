import AVFoundation
import SwiftUI
import LeogotoPlayCore

/// 导出参数面板（V6.6.1）：照 Mac 端的导出面板做，iOS 上换成底部卡片。
///
/// 顺序：名称 → 当前视频配置 → 分辨率 / 帧率 / 码率 / 格式 → 时长与体积预估 → 取消 / 导出。
/// V6.6.3：保存位置以「保存位置」下拉行的形式回到面板里，名称下面一行，默认相册。
/// 打开时四项参数都按源片来（原始档位、跟随源帧率、按源码率折算的推荐码率、源容器）。
struct IOSExportConfigSheet: View {

    @ObservedObject var model: EditorViewModel
    @Binding var options: IOSExportOptions
    /// 有视频库页时才给「视频库」这个落点
    let allowsLibrary: Bool
    let onCancel: () -> Void
    let onSubmit: (IOSExportOptions) -> Void

    @State private var helpTopic: IOSExportHelpTopic?
    /// 两个 section 各自折叠：默认展开视频段；音频段没勾时先收起，勾上自动展开
    @State private var videoExpanded = true
    @State private var audioExpanded = false

    /// 参数控件统一宽度
    private static let fieldWidth: CGFloat = 230

    /// 「原始」且编码没改，才是真的不重编码；改了编码照样要重编，帧率 / 码率仍然生效
    private var isPassthrough: Bool {
        options.resolution == .original
            && options.codec == IOSExportCodec(sourceCodec: model.sourceInfo?.codec ?? "h264")
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleRow
                    optionRow(L("保存位置"), topic: nil) {
                        menuField(options.destination.title) {
                            Button(IOSExportDestination.album.title) { options.destination = .album }
                            if allowsLibrary {
                                Button(IOSExportDestination.library.title) { options.destination = .library }
                            }
                        }
                    }
                    configRow
                    // 这条线到下面「分辨率」那一行的距离再大一点（线上方仍是 18pt）
                    divider
                        .padding(.bottom, 8)

                    sectionHeader(L("视频导出"), isOn: $options.exportsVideo, isExpanded: $videoExpanded)
                    if videoExpanded {
                    Group {
                        optionRow(L("分辨率"), topic: .resolution) {
                            menuField(model.resolutionTitle(options.resolution)) {
                                ForEach(IOSExportResolution.allCases, id: \.self) { resolution in
                                    Button(model.resolutionTitle(resolution)) { options.resolution = resolution }
                                }
                            }
                        }

                        optionRow(L("帧率"), topic: .frameRate) {
                            menuField(model.frameRateTitle(options.frameRate)) {
                                Button(L("跟随源（{1}）", IOSExportFrameRate.label(model.sourceInfo?.frameRate ?? 30))) {
                                    options.frameRate = .followSource
                                }
                                ForEach(frameRateChoices, id: \.self) { value in
                                    Button(IOSExportFrameRate.label(value)) { options.frameRate = .fps(value) }
                                }
                            }
                            .disabled(isPassthrough)
                            .opacity(isPassthrough ? 0.45 : 1)
                        }

                        optionRow(L("码率"), topic: .bitrate) {
                            menuField(model.bitrateTitle(options.bitrate,
                                                         resolution: options.resolution,
                                                         codec: options.codec,
                                                         customMbps: options.customMbps)) {
                                Button(L("推荐（{1}）", formatMbps(model.recommendedBitrateMbps(for: options.resolution,
                                                                                              codec: options.codec)))) {
                                    options.bitrate = .recommended
                                }
                                Button(L("更低")) { options.bitrate = .lower }
                                Button(L("更高")) { options.bitrate = .higher }
                                Button(L("自定义…")) {
                                    options.bitrate = .custom
                                    if options.customMbps <= 0 {
                                        options.customMbps = (model.recommendedBitrateMbps(for: options.resolution,
                                                                                           codec: options.codec) * 10).rounded() / 10
                                    }
                                }
                            }
                            .disabled(isPassthrough)
                            .opacity(isPassthrough ? 0.45 : 1)
                        }

                        if options.bitrate == .custom {
                            HStack(spacing: 8) {
                                Spacer(minLength: 0)
                                TextField("", value: $options.customMbps, format: .number.precision(.fractionLength(0...2)))
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing)
                                    .font(.system(size: 14).monospacedDigit())
                                    .frame(width: 80)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(fieldBackground)
                                Text("Mbps")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.45))
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 10)
                        }

                        if isPassthrough {
                            Text(L("「原始」档不重编码，帧率与码率直接沿用源片，上面两项不生效"))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.4))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 94)
                                .padding(.bottom, 10)
                        }

                        optionRow(L("格式"), topic: .format) {
                            menuField(options.format.title) {
                                ForEach(IOSExportFormat.allCases) { format in
                                    Button(format.title) { options.format = format }
                                }
                            }
                        }

                        optionRow(L("编码"), topic: .codec) {
                            menuField(options.codec.title) {
                                ForEach(IOSExportCodec.allCases) { codec in
                                    Button(codec.title) { options.codec = codec }
                                }
                            }
                        }

                        if model.hasCustomCover {
                            Text(L("已设置封面：封面会作为成片第一帧写进去，所以本片需要重新编码（选「原始」也一样）"))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.4))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, 94)
                                .padding(.bottom, 10)
                        }
                    }
                    .disabled(!options.exportsVideo || model.isAudioSource)
                    .opacity(options.exportsVideo && !model.isAudioSource ? 1 : 0.4)
                    }

                    divider
                        .padding(.top, 4)

                    sectionHeader(L("音频导出"), isOn: $options.exportsAudio, isExpanded: $audioExpanded)
                    if audioExpanded {
                    Group {
                        optionRow(L("格式"), topic: .audioFormat) {
                            menuField(options.audioFormat.title) {
                                ForEach(IOSAudioExportFormat.allCases) { format in
                                    Button(format.title) { options.audioFormat = format }
                                }
                            }
                        }

                        optionRow(L("比特率"), topic: .audioBitrate) {
                            menuField(options.audioBitrate.title) {
                                ForEach(IOSAudioExportBitrate.allCases) { rate in
                                    Button(rate.title) { options.audioBitrate = rate }
                                }
                            }
                        }

                        optionRow(L("采样率"), topic: .audioSampleRate) {
                            menuField(options.audioSampleRate.title) {
                                ForEach(IOSAudioExportSampleRate.allCases) { rate in
                                    Button(rate.title) { options.audioSampleRate = rate }
                                }
                            }
                        }
                    }
                    .disabled(!options.exportsAudio)
                    .opacity(options.exportsAudio ? 1 : 0.4)
                    }

                    divider

                    summaryRow
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
            }

            actionBar
        }
        .background(Color(hex: 0x0B0B0D))
        .onAppear {
            // 纯音频时间轴没有画面可导，视频段强制置灰，音频段默认勾上
            if model.isAudioSource {
                options.exportsVideo = false
                options.exportsAudio = true
            } else if !options.exportsVideo && !options.exportsAudio {
                options.exportsVideo = true
            }
            videoExpanded = options.exportsVideo
            audioExpanded = options.exportsAudio
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #if DEBUG
        // 截图钩子：`-exportHelpTopic resolution|format` 直接弹帮助卡片
        .task {
            let raw = UserDefaults.standard.string(forKey: "exportHelpTopic") ?? ""
            if let topic = IOSExportHelpTopic.allCases.first(where: { $0.rawValue == raw }) {
                try? await Task.sleep(nanoseconds: 600_000_000)
                helpTopic = topic
            }
        }
        #endif
        .sheet(item: $helpTopic) { topic in
            helpCard(topic)
                .presentationDetents([.height(340)])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack {
            Text(L("导出设置"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            Button {
                onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    // MARK: - 名称 / 保存位置 / 当前配置

    private var titleRow: some View {
        HStack(spacing: 12) {
            Text(L("名称"))
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 78, alignment: .leading)
            TextField("", text: $options.title)
                .font(.system(size: 14))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(fieldBackground)
        }
        .padding(.bottom, 12)
    }

    /// 标注 `.system(size: 14)` / 白 0.75，跟「分辨率 / 帧率 …」那些行同一号字同一灰度；
    /// V6.12：源片信息行比原来再小一号（13pt → 12pt），加了文件大小后整行更长，
    /// 仍保留等宽数字与 `lineLimit(1) + minimumScaleFactor` 让它在一行内自适应，不撑破面板。
    /// 信息行到分割线累计收了 6pt（3x 下约 18px），文字贴着线不再发飘。
    private var configRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("当前视频配置："))
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
            Text(model.sourceConfigSummary)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 6)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
            .padding(.vertical, 6)
    }

    // MARK: - 四项参数

    /// 段落标题：勾选框负责启用，标题和右侧箭头负责折叠，照剪映的「视频导出 / 音频导出」
    @ViewBuilder
    private func sectionHeader(_ title: String, isOn: Binding<Bool>, isExpanded: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Button {
                isOn.wrappedValue.toggle()
                if isOn.wrappedValue { isExpanded.wrappedValue = true }
            } label: {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? Theme.accent : Color.white.opacity(0.35))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(isOn.wrappedValue ? 0.95 : 0.5))

            Spacer(minLength: 0)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                    .rotationEffect(.degrees(isExpanded.wrappedValue ? 0 : -90))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func optionRow<Content: View>(_ label: String, topic: IOSExportHelpTopic?,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 78, alignment: .leading)
            content()
                .frame(width: Self.fieldWidth, alignment: .leading)
            if let topic {
                Button {
                    helpTopic = topic
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.42))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 12)
    }

    private func menuField<Content: View>(_ current: String, @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 6) {
                Text(current)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(fieldBackground)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            // Menu 只按内容的理想宽度排版，这里钉死宽度，四行才会左右对齐
            .frame(width: Self.fieldWidth)
        }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(0.08))
    }

    // MARK: - 预估与按钮

    private var summaryRow: some View {
        HStack(spacing: 8) {
            Text(L("时长：{1} ｜ 约 {2} ｜ 导出时间：约 {3} 秒", durationText, sizeText, timeText))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // V6.10：离分割线 12pt，跟上面参数行到分割线的距离一致（原来是 6）
        .padding(.top, 12)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                onCancel()
            } label: {
                Text(L("取消"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(.white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)

            Button {
                IOSExportSettingsStore.save(options)
                onSubmit(options)
            } label: {
                Text(L("导出"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Theme.accentGradient, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!options.exportsVideo && !options.exportsAudio)
            .opacity((options.exportsVideo || options.exportsAudio) ? 1 : 0.4)
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .background(Color.black.opacity(0.35))
    }

    // MARK: - 帮助卡片

    private func helpCard(_ topic: IOSExportHelpTopic) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(topic.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    helpTopic = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 10)

            ScrollView {
                Text(topic.body)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0x0B0B0D))
    }

    // MARK: - 文案

    private var durationText: String {
        let total = Int(model.outputDuration.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }

    private var sizeText: String {
        let bytes = model.estimatedExportBytes(resolution: options.resolution,
                                              duration: model.outputDuration,
                                              options: options)
        let gb = Double(bytes) / 1_000_000_000
        // 单位只用一位字母（约 55M），「约」由外面那句文案带
        if gb >= 1 { return String(format: "%.1fG", gb) }
        let mb = Double(bytes) / 1_000_000
        // 小片不要四舍五入成 0M
        if mb < 10 { return String(format: "%.1fM", mb) }
        return String(format: "%.0fM", mb)
    }

    private var timeText: String {
        let seconds = model.estimatedExportSeconds(duration: model.outputDuration, options: options)
        return String(Int(seconds.rounded()))
    }

    private func formatMbps(_ value: Double) -> String {
        value >= 10 ? String(format: "%.1f Mbps", value) : String(format: "%.2f Mbps", value)
    }

    /// 只列比源低（含相同）的档位：不插帧，选更高的没有意义
    private var frameRateChoices: [Double] {
        let source = model.sourceInfo?.frameRate ?? 30
        return IOSExportFrameRate.choices.filter { $0 <= source + 0.5 }
    }
}
