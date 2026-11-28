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
                .fill(Color(uiColor: .secondarySystemGroupedBackground))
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
            Text(L("无广告 · 无追踪 · 无打扰 · 极简"))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 12, weight: .medium))
                Text(L("一次订阅，Mac 与 iOS 双端同时解锁。"))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.accent)

            VStack(alignment: .leading, spacing: 6) {
                Text(L("订阅规则"))
                    .font(.system(size: 13, weight: .semibold))
                Text(L("· $9.99/年（按年付费一次，无月付打扰）"))
                Text(L("· 订阅到期后自动续费，可随时在 App Store 账户设置中取消"))
                Text(L("· 付款由 Apple 处理，开发者不接触你的支付信息"))
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await store.purchase() }
            } label: {
                Text(store.isBusy ? L("正在处理…") : L("订阅"))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(store.isBusy)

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

            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 11, weight: .medium))
                Text(L("一次订阅，Mac 与 iOS 双端同时解锁。"))
            }
            .font(.system(size: 11))
            .foregroundStyle(Theme.accent)

            HStack(spacing: 14) {
                Button {
                    if let url = store.manageURL() { UIApplication.shared.open(url) }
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

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title) }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
    }
}
