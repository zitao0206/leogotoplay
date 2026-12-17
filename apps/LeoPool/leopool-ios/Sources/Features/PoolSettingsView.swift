import SwiftUI
import StoreKit
import UIKit
import LeogotoPoolKit

struct PoolSettingsView: View {
    @EnvironmentObject private var model: PoolAppModel

    @State private var sheet: SettingsSheet?
    @State private var cacheBytes = 0

    private enum SettingsSheet: Identifiable {
        case language
        case afterSend
        case tabOrder
        case legal(SupportDocument)
        case about

        var id: String {
            switch self {
            case .language: return "language"
            case .afterSend: return "afterSend"
            case .tabOrder: return "tabOrder"
            case .legal(let doc): return "legal-\(doc.rawValue)"
            case .about: return "about"
            }
        }
    }

    fileprivate enum SupportDocument: String, Identifiable {
        case privacy
        case terms

        var id: String { rawValue }

        var title: String {
            switch self {
            case .privacy: return "隐私政策"
            case .terms: return "使用条款"
            }
        }

        var paragraphs: [String] {
            switch self {
            case .privacy:
                return [
                    "LeoPool 的文件传输只在你确认配对的设备之间、同一局域网内进行。文件保存在设备本机，不经过 LeoPool 服务器。",
                    "为了发现附近设备，App 会使用本地网络权限，并读取当前网络中的设备名称与地址。我们不会上传文件内容、文件名或设备标识。",
                    "你可以随时在「设备」中解除配对，解除后不会继续建立连接。"
                ]
            case .terms:
                return [
                    "LeoPool 按现状提供，用于在可信局域网内传输你自己的文件。",
                    "请勿发送违法、侵权或恶意内容；因设备丢失、网络配置或误删造成的文件损失，需由你自行承担。",
                    "使用即表示你同意遵守当地法律和 App Store 的相关条款。"
                ]
            }
        }
    }

    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            VStack(spacing: 0) {
                PoolTopBar(title: "Me")

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        generalGroup
                        sendGroup
                        supportGroup
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
            }
        }
        .onAppear {
            if model.shareRetention != .immediate && model.shareRetention != .never {
                model.shareRetention = .never
            }
            refreshCache()
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            refreshCache()
        }
        .task {
            let args = ProcessInfo.processInfo.arguments
            guard let index = args.firstIndex(of: "-openSettingsSheet"),
                  index + 1 < args.count else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            switch args[index + 1] {
            case "language": sheet = .language
            case "afterSend": sheet = .afterSend
            case "privacy": sheet = .legal(.privacy)
            case "terms": sheet = .legal(.terms)
            case "about": sheet = .about
            default: break
            }
        }
        .sheet(item: $sheet) { item in
            settingsSheet(item)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(22)
                .presentationBackground(Color.poolSheet)
        }
    }

    // MARK: - General

    private var generalGroup: some View {
        PoolSettingsGroup(label: "通用") {
            PoolSettingRow(title: "界面语言", action: { sheet = .language }) {
                HStack(spacing: 6) {
                    Text(model.appLanguage)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.poolInk3)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.poolInk3)
                }
            }

            PoolSettingRow(title: tabOrderTitle, action: { sheet = .tabOrder }) {
                HStack(spacing: 6) {
                    Text(tabOrderSummary)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.poolInk3)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.poolInk3)
                }
            }

            PoolSettingRow(showsDivider: false) {
                HStack(spacing: 10) {
                    Text(PoolL("本地缓存"))
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.poolInk)
                    Spacer(minLength: 0)
                    Text(cacheText)
                        .font(.system(size: 13.5).monospacedDigit())
                        .foregroundStyle(Color.poolInk3)
                    Button(PoolL("清除")) {
                        clearCache()
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(Color.poolAccent)
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 54)
            }
        }
    }

    // MARK: - 发送

    private var sendGroup: some View {
        PoolSettingsGroup(label: "发送") {
            PoolSettingRow(title: "发送后处理", action: { sheet = .afterSend }) {
                HStack(spacing: 6) {
                    Text(PoolL(afterSendTitle))
                        .font(.system(size: 13.5))
                        .foregroundStyle(Color.poolInk3)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.poolInk3)
                }
            }
        }
    }

    private var afterSendTitle: String {
        model.shareRetention == .immediate ? "立即删除" : "不处理"
    }

    // MARK: - Support

    private var supportGroup: some View {
        PoolSettingsGroup(label: "支持") {
            supportLink("隐私政策") { sheet = .legal(.privacy) }
            supportLink("使用条款") { sheet = .legal(.terms) }
            supportLink("给 LeoPool 评分") { rateApp() }

            PoolSettingRow {
                HStack(spacing: 8) {
                    Text(PoolL("版本"))
                        .font(.system(size: 14.5))
                        .foregroundStyle(Color.poolInk)
                    Spacer(minLength: 0)
                    Text(versionText)
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(Color.poolInk3)
                    Button(PoolL("检查更新")) {
                        model.toast = "已是最新版本 \(versionText)"
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Color.poolInk)
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 54)
            }

            supportLink("关于 LeoPool", showsDivider: false) { sheet = .about }
        }
    }

    private func supportLink(
        _ title: String,
        showsDivider: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        PoolSettingRow(action: action, showsDivider: showsDivider) {
            Text(PoolL(title))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.poolInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 54)
        }
    }

    // MARK: - 本地缓存

    private var cacheText: String {
        if cacheBytes < 1024 { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file)
    }

    private func refreshCache() {
        cacheBytes = PoolThumbnailLoader.shared.byteCount
    }

    private func clearCache() {
        let old = cacheText
        guard cacheBytes >= 1024 else {
            model.toast = "缓存已经是空的"
            refreshCache()
            return
        }
        PoolThumbnailLoader.shared.clear()
        URLCache.shared.removeAllCachedResponses()
        refreshCache()
        model.toast = "已清除 \(old) 本地缓存"
    }

    // MARK: - 版本

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "v\(short) (\(build))"
    }

    private func rateApp() {
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) {
            SKStoreReviewController.requestReview(in: scene)
        } else {
            model.toast = "暂时无法打开评分"
        }
    }

    // MARK: - Sheet 内容

    @ViewBuilder
    private func settingsSheet(_ item: SettingsSheet) -> some View {
        switch item {
        case .language:
            PoolChoiceSheet(
                title: "语言",
                subtitle: "切换后立即生效；部分界面文案仍在补齐。",
                options: [
                    .init(title: "跟随系统", detail: "使用 iOS 的语言设置"),
                    .init(title: "简体中文", detail: nil),
                    .init(title: "English", detail: nil)
                ],
                selected: model.appLanguage
            ) { value in
                model.appLanguage = value
                sheet = nil
                model.toast = "语言已设为 \(value)"
            }
            .presentationDetents([.fraction(0.44)])

        case .afterSend:
            PoolChoiceSheet(
                title: "发送后处理",
                subtitle: "文件成功送达后，本机发送池里的文件如何处理。",
                options: [
                    .init(title: "立即删除", detail: "送达配对设备后，自动从本机发送池移除"),
                    .init(title: "不处理", detail: "保留在本机发送池，由你手动清理")
                ],
                selected: afterSendTitle
            ) { value in
                model.shareRetention = value == "立即删除" ? .immediate : .never
                sheet = nil
                model.toast = "发送后处理：\(value)"
            }
            .presentationDetents([.fraction(0.47)])

        case .legal(let doc):
            PoolLegalSheet(document: doc)
                .presentationDetents([.fraction(0.48)])

        case .about:
            PoolAboutSheet(version: versionText)
                .presentationDetents([.fraction(0.52)])

        case .tabOrder:
            PoolTabOrderSheet(order: $model.segmentOrder) {
                sheet = nil
                model.toast = model.appLanguage == "简体中文" ? "标签顺序已更新" : "Tab order updated"
            }
            .presentationDetents([.fraction(0.5)])
        }
    }

    private var tabOrderTitle: String {
        model.appLanguage == "简体中文" ? "标签顺序" : "Tab Order"
    }

    private var tabOrderSummary: String {
        model.segmentOrder.compactMap { raw -> String? in
            switch raw {
            case "share": return PoolL("Send")
            case "accept": return PoolL("Receive")
            case "message": return PoolL("Messages")
            default: return nil
            }
        }.joined(separator: " · ")
    }
}

// MARK: - 设置卡片

private struct PoolSettingsGroup<Content: View>: View {
    let label: String
    let content: Content

    init(label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(PoolL(label))
                .font(.system(size: 13, weight: .semibold))
                .tracking(0.2)
                .foregroundStyle(Color.poolLabel)
                .padding(.horizontal, 6)

            VStack(spacing: 0) { content }
                .background(Color.poolCard2)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.poolLine, lineWidth: 0.5)
                )
        }
    }
}

private struct PoolSettingRow<Content: View>: View {
    var action: (() -> Void)? = nil
    var showsDivider = true
    private let content: AnyView

    init(
        title: String,
        action: (() -> Void)? = nil,
        showsDivider: Bool = true,
        @ViewBuilder trailing: () -> Content
    ) {
        self.action = action
        self.showsDivider = showsDivider
        self.content = AnyView(
            HStack(spacing: 0) {
                Text(PoolL(title))
                    .font(.system(size: 14.5))
                    .foregroundStyle(Color.poolInk)
                Spacer(minLength: 12)
                trailing()
            }
            .frame(minHeight: 54)
        )
    }

    init(
        action: (() -> Void)? = nil,
        showsDivider: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.action = action
        self.showsDivider = showsDivider
        self.content = AnyView(content())
    }

    var body: some View {
        Group {
            if let action {
                Button(action: action) { rowContent }
                    .buttonStyle(.plain)
            } else {
                rowContent
            }
        }
    }

    private var rowContent: some View {
        content
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if showsDivider {
                    Rectangle()
                        .fill(Color.poolLine)
                        .frame(height: 0.5)
                }
            }
    }
}

// MARK: - 标签顺序

/// 池子顶部 Send / Receive / Messages 的顺序调整。
/// 用上移/下移按钮而不是拖拽：三项目标很小，按钮更稳，也避免和 sheet 的下拉手势打架。
private struct PoolTabOrderSheet: View {
    @Binding var order: [String]
    let onDone: () -> Void
    @EnvironmentObject private var model: PoolAppModel

    private static let labels: [(raw: String, zh: String, en: String)] = [
        ("share", "Send", "Send"),
        ("accept", "Receive", "Receive"),
        ("message", "Messages", "Messages"),
    ]

    private var orderedItems: [(raw: String, title: String)] {
        order.compactMap { raw in
            Self.labels.first { $0.raw == raw }.map {
                (raw: $0.raw, title: model.appLanguage == "简体中文" ? $0.zh : $0.en)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(
                title: model.appLanguage == "简体中文" ? "标签顺序" : "Tab Order",
                subtitle: model.appLanguage == "简体中文"
                    ? "调整池子顶部三个标签的显示顺序，左右滑动也会跟随这个顺序。"
                    : "Change the order of the three tabs at the top of Pool. Swipe navigation follows this order too."
            )

            VStack(spacing: 0) {
                ForEach(Array(orderedItems.enumerated()), id: \.element.raw) { index, item in
                    HStack(spacing: 12) {
                        Text("\(index + 1)")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.poolInk3)
                            .frame(width: 18)

                        Text(item.title)
                            .font(.system(size: 14))
                            .foregroundStyle(Color.poolInk)

                        Spacer(minLength: 0)

                        Button {
                            move(at: index, offset: -1)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(index == 0 ? Color.poolInk3.opacity(0.4) : Color.poolInk2)
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(index == 0)

                        Button {
                            move(at: index, offset: 1)
                        } label: {
                            Image(systemName: "arrow.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(index == orderedItems.count - 1
                                    ? Color.poolInk3.opacity(0.4)
                                    : Color.poolInk2)
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.05))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(index == orderedItems.count - 1)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 50)
                    .overlay(alignment: .bottom) {
                        if index < orderedItems.count - 1 {
                            Rectangle()
                                .fill(Color.white.opacity(0.06))
                                .frame(height: 0.5)
                        }
                    }
                }
            }
            .background(Color.poolCard)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
            )
            .padding(.horizontal, 16)
            .padding(.top, 2)

            PoolSheetActions {
                PoolSheetButton(title: model.appLanguage == "简体中文" ? "完成" : "Done", style: .primary) {
                    onDone()
                }
            }

            Spacer(minLength: 0)
        }
    }

    private func move(at index: Int, offset: Int) {
        let target = index + offset
        guard order.indices.contains(index), order.indices.contains(target) else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            order.swapAt(index, target)
        }
    }
}

// MARK: - 选项面板

private struct PoolChoiceSheet: View {
    struct Option: Identifiable {
        let title: String
        let detail: String?
        var id: String { title }
    }

    let title: String
    let subtitle: String
    let options: [Option]
    let selected: String
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(title: title, subtitle: subtitle)

            PoolActionCard {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    Button {
                        onSelect(option.title)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(PoolL(option.title))
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.poolInk)
                                if let detail = option.detail {
                                    Text(PoolL(detail))
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.poolInk3)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            Spacer(minLength: 0)
                            if selected == option.title {
                                HStack(spacing: 3) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8, weight: .bold))
                                    Text(PoolL("当前"))
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(Color.poolGreen)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.poolGreen.opacity(0.10))
                                .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) {
                            if index < options.count - 1 {
                                Rectangle()
                                    .fill(Color.white.opacity(0.06))
                                    .frame(height: 0.5)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            PoolSheetActions {
                PoolSheetButton(title: "取消", style: .soft) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - 法务与关于

private struct PoolLegalSheet: View {
    let document: PoolSettingsView.SupportDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PoolSheetHeader(
                title: document.title,
                subtitle: "最后更新：2026-12-17"
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(document.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.poolInk2)
                            .lineSpacing(5)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.hidden)

            PoolSheetActions {
                PoolSheetButton(title: "关闭", style: .soft) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }
}

private struct PoolAboutSheet: View {
    let version: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.poolAccent.opacity(0.12))
                    .frame(width: 56, height: 56)
                    .overlay(
                        Image(systemName: "tray.full")
                            .font(.system(size: 27, weight: .regular))
                            .foregroundStyle(Color(poolHex: 0xFF8A72))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("LeoPool")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.poolInk)
                    Text(PoolL("局域网里的文件池"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.poolInk3)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 15)

            VStack(spacing: 0) {
                aboutMetaRow("版本", version)
                aboutMetaRow("开发者", "Leogoto")
                aboutMetaRow("传输方式", "局域网 · 直连", showsDivider: false)
            }
            .background(Color.poolSheetRow)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.5)
            )
            .padding(.horizontal, 20)

            Text(PoolL("把文件放进池子，只投递给当前配对的设备。不上传云端，不经过第三方服务器。"))
                .font(.system(size: 12))
                .foregroundStyle(Color.poolInk2)
                .lineSpacing(5)
                .padding(.horizontal, 20)
                .padding(.top, 14)

            Text("© 2026 Leogoto")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.poolLabel)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.045))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.horizontal, 20)
                .padding(.top, 12)

            PoolSheetActions {
                PoolSheetButton(title: "关闭", style: .soft) { dismiss() }
            }

            Spacer(minLength: 0)
        }
    }

    private func aboutMetaRow(_ title: String, _ value: String, showsDivider: Bool = true) -> some View {
        HStack {
            Text(PoolL(title))
                .font(.system(size: 12))
                .foregroundStyle(Color.poolInk3)
            Spacer()
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(Color.poolInk2)
        }
        .padding(.horizontal, 13)
        .frame(height: 40)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Rectangle()
                    .fill(Color.white.opacity(0.055))
                    .frame(height: 0.5)
            }
        }
    }
}
