import SwiftUI
import UIKit
import LeogotoPoolKit

/// 页面常驻、只切换显隐，保留各页滚动位置和弹层状态。
struct PoolRootView: View {
    @EnvironmentObject private var model: PoolAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: PoolTab = PoolTab.launchDefault
    @State private var toastText: String?
    @State private var keyboardVisible = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(PoolTab.allCases) { tab in
                    tabContent(tab)
                        .opacity(tab == selection ? 1 : 0)
                        .allowsHitTesting(tab == selection)
                        .accessibilityHidden(tab != selection)
                        .zIndex(tab == selection ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .zIndex(2)

            if !keyboardVisible {
                PoolTabBar(
                    selection: $selection,
                    poolBadge: model.hasUnreadPoolFiles || model.hasUnreadMessages,
                    onSelect: { tab in
                        if tab == .pool { model.markPoolRead() }
                    }
                )
                .background(Color.poolBg.ignoresSafeArea(edges: .bottom))
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(0)
            }
        }
        .background(Color.poolBg.ignoresSafeArea())
        .tint(Color.poolAccent)
        .preferredColorScheme(.dark)
        .onChange(of: model.hasUnreadPoolFiles) { _, unread in
            if unread, selection == .pool { model.markPoolRead() }
        }
        .onAppear {
            if selection == .pool { model.markPoolRead() }
        }
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .overlay(alignment: .bottom) {
            toast
                .padding(.bottom, keyboardVisible ? 18 : 104)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.easeOut(duration: 0.18)) { keyboardVisible = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.18)) { keyboardVisible = false }
        }
        .onChange(of: model.toast) { _, value in
            guard let value, !value.isEmpty else { return }
            withAnimation(.easeOut(duration: 0.2)) { toastText = value }
            model.toast = nil
            Task {
                try? await Task.sleep(nanoseconds: 1_900_000_000)
                withAnimation(.easeIn(duration: 0.2)) { toastText = nil }
            }
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: PoolTab) -> some View {
        switch tab {
        case .pool: PoolShareView()
        case .devices: PoolDevicesView()
        case .settings: PoolSettingsView()
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let toastText {
            Text(toastText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.poolInk)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(Color(poolHex: 0x24252B))
                        .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
                )
                .overlay(Capsule().stroke(Color.poolLine, lineWidth: 0.5))
                .padding(.horizontal, 24)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }
}

extension PoolTab {
    /// 截图和联调时直开某个 tab：`-startTab devices`。
    static var launchDefault: PoolTab {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-startTab"), index + 1 < args.count {
            if args[index + 1] == "messages" { return .pool }
            if let parsed = PoolTab(rawValue: args[index + 1]) {
                return parsed
            }
        }
        return .pool
    }
}
