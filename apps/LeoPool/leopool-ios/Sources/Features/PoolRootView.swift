import SwiftUI
import LeogotoPoolKit

enum PoolTab: String, Hashable {
    case pool, messages, devices, settings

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

struct PoolRootView: View {
    @EnvironmentObject private var model: PoolAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: PoolTab = .launchDefault
    @State private var toastText: String?

    var body: some View {
        TabView(selection: $tab) {
            PoolShareView()
                .tabItem { Label("池子", systemImage: "tray.full") }
                .tag(PoolTab.pool)

            PoolMessagesView()
                .tabItem { Label("消息", systemImage: "bubble.left.and.bubble.right") }
                .tag(PoolTab.messages)

            PoolDevicesView()
                .tabItem { Label("设备", systemImage: "laptopcomputer.and.iphone") }
                .tag(PoolTab.devices)

            PoolSettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(PoolTab.settings)
        }
        .tint(Color.poolAccent)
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
    private var toast: some View {
        if let toastText {
            Text(toastText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.poolInk)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(Color.poolCard)
                        .shadow(color: .black.opacity(0.10), radius: 10, x: 0, y: 4)
                )
                .overlay(Capsule().stroke(Color.poolLine, lineWidth: 0.5))
                .padding(.top, 6)
                .transition(.opacity)
        }
    }
}
