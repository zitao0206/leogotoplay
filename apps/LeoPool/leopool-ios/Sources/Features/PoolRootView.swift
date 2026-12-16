import SwiftUI
import LeogotoPoolKit

enum PoolTab: String, CaseIterable, Hashable, Identifiable {
    case pool, messages, devices, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pool: return "池子"
        case .messages: return "消息"
        case .devices: return "设备"
        case .settings: return "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .pool: return "tray.full"
        case .messages: return "bubble.left.and.bubble.right"
        case .devices: return "laptopcomputer.and.iphone"
        case .settings: return "gearshape"
        }
    }

    /// 截图和联调时直开某个 tab：`-startTab devices`。
    static var launchDefault: PoolTab {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-startTab"), index + 1 < args.count,
           let parsed = PoolTab(rawValue: args[index + 1]) {
            return parsed
        }
        return .pool
    }
}

/// 仿 LeoCool 的底部栏：页面常驻、只切换显隐，不重建导航栈和滚动位置。
struct PoolRootView: View {
    @EnvironmentObject private var model: PoolAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: PoolTab = .launchDefault
    @State private var toastText: String?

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

            tabBar
        }
        .background(Color.poolBg.ignoresSafeArea())
        .tint(Color.poolAccent)
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .overlay(alignment: .top) { toast }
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
        case .messages: PoolMessagesView()
        case .devices: PoolDevicesView()
        case .settings: PoolSettingsView()
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(PoolTab.allCases) { tab in
                Button {
                    guard tab != selection else { return }
                    selection = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 20, weight: .regular))
                            .frame(height: 26)
                        Text(tab.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(tab == selection ? Color.poolAccent : Color.poolInk3)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(tab == selection ? [.isSelected] : [])
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
        .background {
            Rectangle()
                .fill(Color.poolBg)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.poolLine)
                        .frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let toastText {
            Text(toastText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.poolInk)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(Color.poolCardElevated)
                        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 4)
                )
                .overlay(Capsule().stroke(Color.poolLine, lineWidth: 0.5))
                .padding(.top, 6)
                .transition(.opacity)
        }
    }
}
