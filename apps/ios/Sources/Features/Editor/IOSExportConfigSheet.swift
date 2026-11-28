import AVFoundation
import SwiftUI
import LeogotoPlayCore

/// 导出参数面板（V6.6.1）：照 Mac 端的导出面板做，iOS 上换成底部卡片。
///
/// 顺序和 Mac 一致：名称 → 保存位置 → 当前视频配置 → 分辨率 / 帧率 / 码率 / 格式 → 时长与体积预估 → 取消 / 导出。
/// 打开时四项参数都按源片来（原始档位、跟随源帧率、按源码率折算的推荐码率、源容器）。
struct IOSExportConfigSheet: View {

    @ObservedObject var model: EditorViewModel
    @Binding var options: IOSExportOptions
    let allowsLibrary: Bool
    let onCancel: () -> Void
    let onSubmit: (IOSExportOptions) -> Void

    @State private var helpTopic: IOSExportHelpTopic?

    private var isPassthrough: Bool { options.quality == .highest }

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    titleRow
                    locationRow
                    configRow
                    divider

                    optionRow(L("分辨率"), topic: .resolution) {
                        menuField(model.resolutionTitle(options.quality)) {
                            ForEach(VideoExporter.Quality.allCases, id: \.self) { quality in
                                Button(model.resolutionTitle(quality)) { options.quality = quality }
                            }
                        }
                    }

                    optionRow(L("帧率"), topic: nil) {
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

                    optionRow(L("码率"), topic: nil) {
                        menuField(model.bitrateTitle(options.bitrate, quality: options.quality, customMbps: options.customMbps)) {
                            Button(L("推荐（{1}）", formatMbps(model.recommendedBitrateMbps(for: options.quality)))) {
                                options.bitrate = .recommended
                            }
                            Button(L("更低")) { options.bitrate = .lower }
                            Button(L("更高")) { options.bitrate = .higher }
                            Button(L("自定义…")) {
                                options.bitrate = .custom
                                if options.customMbps <= 0 {
                                    options.customMbps = (model.recommendedBitrateMbps(for: options.quality) * 10).rounded() / 10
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

                    divider

                    summaryRow
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
            }

            actionBar
        }
        .background(Color(hex: 0x0B0B0D))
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

    private var locationRow: some View {
        HStack(spacing: 12) {
            Text(L("保存位置"))
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 78, alignment: .leading)
            if allowsLibrary {
                Picker("", selection: $options.destination) {
                    ForEach(IOSExportDestination.allCases) { destination in
                        Text(destination.title).tag(destination)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                Text(IOSExportDestination.album.title)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(fieldBackground)
            }
        }
        .padding(.bottom, 12)
    }

    private var configRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("当前视频配置"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
            Text(model.sourceConfigSummary)
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
        .padding(.bottom, 12)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
            .padding(.vertical, 6)
    }

    // MARK: - 四项参数

    @ViewBuilder
    private func optionRow<Content: View>(_ label: String, topic: IOSExportHelpTopic?,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 78, alignment: .leading)
            content()
                .frame(width: 230, alignment: .leading)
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
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(fieldBackground)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.white.opacity(0.08))
    }

    // MARK: - 预估与按钮

    private var summaryRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "film")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.45))
            Text(L("时长：{1} ｜ 大小：{2}（估计）", durationText, sizeText))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.white.opacity(0.62))
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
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
        let bytes = model.estimatedExportBytes(quality: options.quality,
                                              duration: model.outputDuration,
                                              options: options)
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.2f GB", gb) }
        let mb = Double(bytes) / 1_000_000
        // 小片不要四舍五入成 0 MB
        if mb < 10 { return String(format: "%.1f MB", mb) }
        return String(format: "%.0f MB", mb)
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
