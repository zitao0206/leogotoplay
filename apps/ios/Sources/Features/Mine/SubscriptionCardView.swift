import StoreKit
import SwiftUI
import LeogotoPlayCore

/// V6.3：Me 页最上方的订阅卡片（LeoCool Pro · 年订阅）。
/// 未订阅 = 介绍 + 订阅规则 + 订阅按钮 + 恢复/条款/隐私；
/// 已订阅 = ✓ 已激活 + 下次续费日期 + 管理订阅 / 恢复购买。
struct SubscriptionCardView: View {
    @ObservedObject var store: SubscriptionStore
    var onTerms: () -> Void
    var onPrivacy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.isActive {
                activeBlock
            } else {
                pitchBlock
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.accent.opacity(store.isActive ? 0 : 0.25), lineWidth: 1)
        )
    }

    // MARK: - 未订阅

    private var pitchBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("你的订阅是它前行的动力。"))
                .font(.system(size: 16, weight: .semibold))
            Text(L("无广告 · 无追踪 · 无打扰 · 极简 · Mac & iOS"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("订阅规则"))
                    .font(.system(size: 13, weight: .semibold))
                Text(L("· {1}/年（按年付费一次，无月付打扰）", store.priceText))
                Text(L("· 订阅到期后自动续费，可随时在 App Store 账户设置中取消"))
                Text(L("· 付款由 Apple 处理，开发者不接触你的支付信息"))
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await store.purchase() }
            } label: {
                Text(store.isBusy ? L("正在处理…")
                     : (store.isLoadingProduct ? L("正在连接 App Store…") : L("订阅")))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(store.isBusy || store.isLoadingProduct)

            #if DEBUG
            // 真机排查用：商品没拉到时直接把原因摊在卡片上，免得只看到一句「请稍后再试」。
            if store.product == nil, let failure = store.productLoadFailure {
                Text("DEBUG 商品未就绪：\(failure)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            #endif

            HStack(spacing: 6) {
                link(L("恢复购买")) { Task { await store.restore() } }
                Text("·").foregroundStyle(.tertiary)
                link(L("条款"), action: onTerms)
                Text("·").foregroundStyle(.tertiary)
                link(L("隐私政策"), action: onPrivacy)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
        }
    }

    // MARK: - 已订阅

    private var activeBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(L("LeoCool 已激活"))
                    .font(.system(size: 16, weight: .semibold))
            }

            if let renewal = store.renewalText {
                Text(L("年订阅 · 下次续费 {1}", renewal))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                Button {
                    openManage()
                } label: {
                    HStack(spacing: 2) {
                        Text(L("管理订阅"))
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)

                link(L("恢复购买")) { Task { await store.restore() } }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
        }
    }

    /// 苹果要求的订阅管理入口：优先用系统订阅管理页，取不到场景时退回 App Store 网页
    private func openManage() {
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) {
            Task { try? await AppStore.showManageSubscriptions(in: scene) }
            return
        }
        if let url = store.manageURL() { UIApplication.shared.open(url) }
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title) }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
    }
}
