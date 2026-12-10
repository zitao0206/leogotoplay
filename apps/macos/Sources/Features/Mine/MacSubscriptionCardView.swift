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
            Text(T("升级 LeoCool Pro，解锁全部工具。"))
                .font(.system(size: 14, weight: .semibold))
            Text(T("极简 · 无广告 · 无追踪 · 无打扰 · Mac & iOS"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Text(T("订阅解锁批量压缩、一键分割、人脸打码、人脸提取、文字提取，并可保存、导出或复制全部结果。"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 5) {
                Text(T("年订阅（自动续期）")).font(.system(size: 12, weight: .semibold))
                Text(T("· {1}/年（年付）", store.priceText))
                Text(T("· 订阅到期自动续费，可在 App Store 中取消"))
                Text(T("· 付款完全由 Apple 处理"))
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
                if let url = store.manageURL() {
                    link(T("管理订阅")) { NSWorkspace.shared.open(url) }
                    Text("·").foregroundStyle(.tertiary)
                }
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
