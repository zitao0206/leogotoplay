import Combine
import SwiftUI
import StoreKit

public enum DropInfoPage: String, Identifiable {
    case about, support
    public var id: String { rawValue }

    public static func reviewURL() async -> URL? {
        guard let result = try? await AppTransaction.shared,
              case let .verified(app) = result, let id = app.appID, id > 0 else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(id)?action=write-review")
    }
}

public struct DropInfoView: View {
    let page: DropInfoPage
    let localize: (String) -> String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var tips = DropTipStore.shared
    @State private var alert: TipAlert?

    /// 某个档位还拿不到商品时展示的占位金额（与商店定价一致），仅维持版式。
    private static let placeholderAmounts = ["0.99", "1.99", "4.99", "9.99", "19.99"]

    private enum TipAlert: Int, Identifiable {
        case unavailable, thanks, failed
        var id: Int { rawValue }
    }

    public init(_ page: DropInfoPage, localize: @escaping (String) -> String) {
        self.page = page
        self.localize = localize
    }

    public var body: some View {
        VStack(spacing: 16) {
            #if os(iOS)
            if page == .about { header }
            #else
            header
            #endif
            ScrollView {
                if page == .about {
                    about
                } else {
                    support
                }
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 480, height: page == .about ? 490 : 530)
        #endif
        .alert(item: $alert) { item in
            switch item {
            case .unavailable:
                return Alert(
                    title: Text(localize("赞赏暂未开放")),
                    dismissButton: .cancel(Text(localize("关闭")))
                )
            case .thanks:
                return Alert(
                    title: Text(localize("感谢你的支持")),
                    message: Text(localize("赞赏完全自愿，不影响任何功能的使用。")),
                    dismissButton: .default(Text(localize("关闭")))
                )
            case .failed:
                return Alert(
                    title: Text(localize("购买未完成，请稍后再试")),
                    dismissButton: .cancel(Text(localize("关闭")))
                )
            }
        }
        .onReceive(tips.$thanked) { value in
            guard value else { return }
            tips.thanked = false
            alert = .thanks
        }
        .onReceive(tips.$failed) { value in
            guard value else { return }
            tips.failed = false
            alert = .failed
        }
        .task {
            guard page == .support else { return }
            await tips.start()
        }
    }

    private var header: some View {
        HStack {
            Text(localize(page == .about ? "关于 LeoDrop" : "支持 LeoDrop")).font(.title2.bold())
            Spacer()
            Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(localize("关闭"))
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("paperplane", "设备间互传", "在 Mac、iPhone 和 iPad 之间传送文字、文件、照片和视频。可在 Mac 上拖放文件或粘贴剪贴板内容。")
            section("wifi", "传输方式", "发送端可选择智能、局域网或点对点传输。智能模式自动选择可用路径。近距离直连时，请在双方设备上开启 Wi-Fi 和蓝牙。")
            section("clock", "待发送", "设备离线时，待发送内容保存在本机。双方打开 LeoDrop 并恢复连接后会尝试自动发送。你可以查看进度、重试或删除任务。")
            section("tray", "接收", "按设备查看收到的文字和文件，支持筛选、复制和批量管理。传输内容不经过 LeoDrop 云端。")
            section("lock", "配对与隐私", "只与信任的设备配对。解除配对会阻止后续投递，已收到的文件仍留在本机。删除接收目录不会解除配对。")
            Text("© 2026 Leogoto").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var support: some View {
        VStack(spacing: 16) {
            Text(localize("如果 LeoDrop 让你在设备间传文件更方便，欢迎支持后续开发。"))
                .font(.body).multilineTextAlignment(.center).lineSpacing(4)
                .frame(maxWidth: 360).padding(.top, 30).padding(.bottom, 20)

            ForEach(Array(DropTipStore.productIDs.enumerated()), id: \.element) { index, id in
                if let product = tips.products.first(where: { $0.id == id }) {
                    Button {
                        Task { await tips.purchase(product) }
                    } label: {
                        tipLabel(localize("赞赏") + " " + product.displayPrice,
                                 busy: tips.purchasingID == product.id)
                    }
                    .buttonStyle(.plain)
                    .disabled(tips.purchasingID != nil)
                } else {
                    // 商店尚未返回这一档（常见于新商品生效延迟）：保留档位但不可点。
                    Button {
                        guard !tips.isLoading else { return }
                        alert = .unavailable
                    } label: {
                        tipLabel(tips.isLoading
                                 ? localize("赞赏")
                                 : localize("赞赏") + " US$" + Self.placeholderAmounts[index],
                                 busy: false)
                    }
                    .buttonStyle(.plain)
                    .disabled(tips.isLoading)
                    .opacity(tips.isLoading ? 1 : 0.55)
                }
            }

            Text(localize("赞赏完全自愿，不影响任何功能的使用。"))
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .padding(.top, 10)
        }.frame(maxWidth: .infinity)
    }

    private func tipLabel(_ text: String, busy: Bool) -> some View {
        HStack(spacing: 10) {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "heart.fill").accessibilityHidden(true)
            }
            Text(text).monospacedDigit()
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(Color(red: 1, green: 0.81, blue: 0.77))
        .padding(.horizontal, 18).padding(.vertical, 8)
        .frame(minWidth: 188, minHeight: 46)
        .background {
            Capsule().fill(Color(red: 0.22, green: 0.14, blue: 0.14))
                .overlay(Capsule().strokeBorder(.tint.opacity(0.26), lineWidth: 1))
        }
        .contentShape(Capsule())
    }

    private func section(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(localize(title), systemImage: icon).font(.headline)
            Text(localize(detail)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        }
    }
}
