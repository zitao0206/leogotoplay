import AppKit
import SwiftUI
import LeogotoPlayCore

/// V6.3：Mac「Me」页最上方的订阅卡片，与 iOS 同构（LeoCool Pro · 年订阅）。
struct MacSubscriptionCardView: View {
    @ObservedObject var store: SubscriptionStore
    var onTerms: () -> Void
    var onPrivacy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.isActive { activeBlock } else { pitchBlock }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(MacTheme.accent.opacity(store.isActive ? 0 : 0.22), lineWidth: 1)
        )
    }

    private var pitchBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(T("你的订阅是它前行的动力。"))
                .font(.system(size: 14, weight: .semibold))
            Text(T("无广告 · 无追踪 · 无打扰 · 极简"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 11, weight: .medium))
                Text(T("一次订阅，Mac 与 iOS 双端同时解锁。"))
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.accent)

            VStack(alignment: .leading, spacing: 5) {
                Text(T("订阅规则")).font(.system(size: 12, weight: .semibold))
                Text(T("· $9.99/年（按年付费一次，无月付打扰）"))
                Text(T("· 订阅到期后自动续费，可随时在 App Store 账户设置中取消"))
                Text(T("· 付款由 Apple 处理，开发者不接触你的支付信息"))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await store.purchase() }
            } label: {
                Text(store.isBusy ? T("正在处理…") : T("订阅"))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(store.isBusy)

            HStack(spacing: 6) {
                link(T("恢复购买")) { Task { await store.restore() } }
                Text("·").foregroundStyle(.tertiary)
                link(T("条款"), action: onTerms)
                Text("·").foregroundStyle(.tertiary)
                link(T("隐私政策"), action: onPrivacy)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11))
        }
    }

    private var activeBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MacTheme.accent)
                Text(T("LeoCool 已激活"))
                    .font(.system(size: 14, weight: .semibold))
            }
            if let renewal = store.renewalText {
                Text(T("年订阅 · 下次续费 {1}", renewal))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.system(size: 10, weight: .medium))
                Text(T("一次订阅，Mac 与 iOS 双端同时解锁。"))
            }
            .font(.system(size: 10))
            .foregroundStyle(MacTheme.accent)

            HStack(spacing: 14) {
                Button {
                    if let url = store.manageURL() { NSWorkspace.shared.open(url) }
                } label: {
                    HStack(spacing: 2) {
                        Text(T("管理订阅"))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(.link)
                link(T("恢复购买")) { Task { await store.restore() } }
                Spacer(minLength: 0)
            }
            .font(.system(size: 12))
        }
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.link)
    }
}
