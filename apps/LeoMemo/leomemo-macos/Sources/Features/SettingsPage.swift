import SwiftUI
import StoreKit
import UserNotifications
import LeoUI
import LeoCore
import LeogotoMemoKit

private enum InfoPage: String, Identifiable {
    case about, support, privacy, terms
    var id: Self { self }
    var title: String {
        switch self {
        case .about: return T("关于 LeoMemo")
        case .support: return T("支持 LeoMemo")
        case .privacy: return T("隐私政策")
        case .terms: return T("用户协议")
        }
    }
    var body: String {
        switch self {
        case .about: return T("用素材本整理单词、句子和段落。按间隔计划复习，在卡片上按空格翻面，按 1、2、3 评分。")
        case .support: return T("赞赏完全自愿，不影响任何功能的使用。")
        case .privacy: return T("卡片和学习进度保存在本机。绑定文件夹后，只读取所选文本文件。使用 AI 协助时，原文会发给你选择的服务商。密钥保存在钥匙串。购买和评分由 Apple 处理。")
        case .terms: return T("仅导入有权使用的素材。请自行备份学习数据。使用云端模型时适用服务商的条款和收费标准。AI 提示可能有误，请核对原文。")
        }
    }
}

struct SettingsPage: View {
    @EnvironmentObject private var store: MemoStore
    @State private var info: InfoPage?
    @State private var checking = false
    @State private var update: URL?
    @State private var offerUpdate = false
    @State private var contact = false
    @State private var confirmReset = false
    private let email = "leogotocool@qq.com"
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }

    private var modelSummary: String {
        guard let profile = store.profile else { return T("未配置") }
        if profile.isFileModel {
            let name = profile.localFilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? profile.model
            return T("本地") + " " + (name.isEmpty ? T("未配置") : name)
        }
        let name = profile.model.isEmpty ? T("未配置") : profile.model
        return (profile.localService == true ? T("本机服务") : T("手动配置")) + " " + name
    }

    var body: some View {
        MacSettingsPage(canvas: MemoTheme.canvas) {
            MacLocalizedGeneralSettings(T("通用"), store: memoLanguage, background: MemoTheme.canvas,
                                        surface: MemoTheme.surface, accent: MemoTheme.accent, hairline: MemoTheme.line,
                                        cache: ByteCountFormatter.string(fromByteCount: store.cacheBytes, countStyle: .file)) {
                store.clearHints()
            }
            MacSettingsCard(T("模型配置"), surface: MemoTheme.surface) {
                Button { store.showModel = true } label: {
                    MacSettingRow(T("选择模型")) {
                        Text(modelSummary).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            MacSettingsCard(T("Memo 设置"), surface: MemoTheme.surface) {
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(T("掌握后归入已掌握卡片")).font(.system(size: 15))
                        Text(T("开启则移入「已掌握」分组；关闭则留在原素材本并标绿"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(T("切换归档"), isOn: Binding(get: { store.library.plan.archiveMastered }, set: { value in
                        store.edit { $0.plan.archiveMastered = value }
                    })).labelsHidden().toggleStyle(.switch)
                }
            }
            #if DEBUG
            MacSettingsCard(T("学习进度"), surface: MemoTheme.surface) {
                Button { confirmReset = true } label: {
                    MacSettingRow(T("重置今日学习")) {
                        Image(systemName: "arrow.counterclockwise").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Text(T("清除今日的复习与新学记录，可重新开始当日学习循环；不影响历史素材。"))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            #endif
            ReminderSettings()
            MacOtherSettings(surface: MemoTheme.surface, accent: MemoTheme.accent,
                             about: T("关于 LeoMemo"), support: T("支持 LeoMemo"),
                             contact: T("发邮件"), version: "v" + version, text: T, handle: action)
        }
        .sheet(item: $info) { page in
            VStack(alignment: .leading, spacing: 20) {
                SheetHeader(page.title)
                Text(page.body).lineSpacing(5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if page == .support { TipsView() }
                if page == .about { Text("LeoMemo · v" + version).foregroundStyle(.secondary) }
            }.padding(24).frame(width: 490).allowsAppTermination()
        }
        .alert(T("有新版本"), isPresented: $offerUpdate) {
            Button("App Store") { if let update { NSWorkspace.shared.open(update) } }
            Button(T("取消"), role: .cancel) {}
        }
        .dialogAllowsAppTermination()
        .alert(T("联系作者"), isPresented: $contact) {
            Button(T("复制")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(email, forType: .string)
            }
            Button(T("关闭"), role: .cancel) {}
        } message: { Text(email) }
        .dialogAllowsAppTermination()
        .alert(T("重置今日学习"), isPresented: $confirmReset) {
            Button(T("重置"), role: .destructive) {
                store.edit { $0.resetToday() }
            }
            Button(T("取消"), role: .cancel) {}
        } message: { Text(T("将清除今日的复习与新学记录，确定继续？")) }
        .dialogAllowsAppTermination()
    }

    private func action(_ action: MacOtherSettings.Action) {
        switch action {
        case .about: info = .about
        case .support: info = .support
        case .privacy: info = .privacy
        case .terms: info = .terms
        case .contact:
            if let url = URL(string: "mailto:\(email)?subject=LeoMemo"), NSWorkspace.shared.open(url) { return }
            contact = true
        case .review:
            Task {
                guard let result = try? await AppTransaction.shared, case .verified(let app) = result,
                      let id = app.appID, id > 0,
                      let url = URL(string: "https://apps.apple.com/app/id\(id)?action=write-review"),
                      NSWorkspace.shared.open(url) else { store.message = T("暂时无法打开评分"); return }
            }
        case .update: Task { await checkUpdate() }
        }
    }

    private func checkUpdate() async {
        guard !checking, let id = Bundle.main.bundleIdentifier,
              let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(id)&entity=macSoftware") else { return }
        checking = true
        defer { checking = false }
        struct Lookup: Decodable {
            struct Item: Decodable { let bundleId: String; let version: String; let trackId: Int }
            let results: [Item]
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let response = try JSONDecoder().decode(Lookup.self, from: data)
            guard let item = response.results.first(where: { $0.bundleId == id }) else {
                store.message = T("暂时无法检查更新"); return
            }
            if item.version.compare(version, options: .numeric) == .orderedDescending {
                update = URL(string: "https://apps.apple.com/app/id\(item.trackId)")
                offerUpdate = true
            } else { store.message = T("已是最新版本") }
        } catch { store.message = T("暂时无法检查更新") }
    }
}

private enum MemoTips: TipConfiguration {
    static let productIDs = (1...5).map { "com.leogotomemo.tip.\($0)" }
    static let cachePrefix = "memo"
}

private struct TipsView: View {
    @StateObject private var tips = TipStore<MemoTips>()
    var body: some View {
        VStack(spacing: 9) {
            ForEach(Array(tips.tiers.enumerated()), id: \.element.id) { index, tier in
                Button { Task { await tips.purchase(id: tier.id) } } label: {
                    HStack {
                        Image(systemName: "heart.fill").foregroundStyle(MemoTheme.accent)
                        Text(String(format: T("赞赏 %d"), index + 1))
                        Spacer()
                        if tips.purchasingID == tier.id { ProgressView().controlSize(.small) }
                        Text(tier.isLive ? tier.priceText : "—").bold()
                    }.padding(12).memoPanel(10).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!tier.isLive || tips.purchasingID != nil)
            }
            if tips.isLoading { ProgressView().controlSize(.small) }
            else if !tips.isComplete {
                HStack {
                    Text(T("赞赏暂未开放")).foregroundStyle(.secondary)
                    Button(T("重试")) { Task { await tips.load() } }
                }
            }
        }
        .task { await tips.start() }
        .alert(T("感谢你的支持"), isPresented: $tips.thanked) { Button(T("关闭"), role: .cancel) {} }
        .alert(T("购买未完成，请稍后再试"), isPresented: $tips.failed) { Button(T("关闭"), role: .cancel) {} }
    }
}
