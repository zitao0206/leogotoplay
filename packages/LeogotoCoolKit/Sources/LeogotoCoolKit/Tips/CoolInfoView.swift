import Combine
import SwiftUI
import StoreKit

/// 设置页里「关于 LeoCool」和「支持 LeoCool」两个弹页。
///
/// 结构与 LeoDrop 的同名页保持一致：关于页按功能分条介绍，支持页给出 5 档打赏。
/// 文案全部走调用方传入的本地化闭包（App 侧是 `T` / `L`）。
public enum CoolInfoPage: String, Identifiable {
    case about, support
    public var id: String { rawValue }

    /// 评分链接：从 App Store 回执里取 App ID，拿不到时返回 nil，由界面兜底提示。
    public static func reviewURL() async -> URL? {
        guard let result = try? await AppTransaction.shared,
              case let .verified(app) = result, let id = app.appID, id > 0 else { return nil }
        return URL(string: "https://apps.apple.com/app/id\(id)?action=write-review")
    }
}

public struct CoolInfoView: View {
    let page: CoolInfoPage
    let localize: (String) -> String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var tips = CoolTipStore.shared
    @State private var alert: TipAlert?

    /// 某个档位还拿不到商品时展示的占位金额（与商店定价一致），仅维持版式。
    private static let placeholderAmounts = ["0.99", "1.99", "4.99", "9.99", "19.99"]

    private enum TipAlert: Int, Identifiable {
        case unavailable, thanks, failed
        var id: Int { rawValue }
    }

    public init(_ page: CoolInfoPage, localize: @escaping (String) -> String) {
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
        .frame(width: 480, height: page == .about ? 520 : 530)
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
            Text(localize(page == .about ? "关于 LeoCool" : "支持 LeoCool")).font(.title2.bold())
            Spacer()
            Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(localize("关闭"))
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("internaldrive", "本地优先", "视频全部留在本机：Library 直接读取 Documents，导入、文件夹收纳、搜索、排序、移动、重命名与删除都在本地完成。")
            section("play.rectangle", "播放", "进度拖动、倍速、循环、画面填充；支持后台与小窗口播放，并记住上次看到的位置。")
            section("scissors", "剪辑台", "时间轴双手柄裁剪、静音、画面裁剪、封面、人像打码、人脸提取、文字提取、分割与压缩。")
            section("square.and.arrow.up", "导出", "可导出到相册、视频库或指定位置，支持 MP4 / MOV 视频与 AAC / MP3 音频。")
            section("lock", "隐私", "无账号、无广告、无追踪，所有处理都在设备本地完成。")
            Text("© 2026 LeoCool").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var support: some View {
        VStack(spacing: 16) {
            Text(localize("如果 LeoCool 让你的视频管理和剪辑更轻松，欢迎支持后续开发。"))
                .font(.body).multilineTextAlignment(.center).lineSpacing(4)
                .frame(maxWidth: 360).padding(.top, 30).padding(.bottom, 20)

            ForEach(Array(CoolTipStore.productIDs.enumerated()), id: \.element) { index, id in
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
