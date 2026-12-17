import SwiftUI
import LeogotoPoolKit

@main
struct LeoPoolApp: App {
    @StateObject private var model = PoolAppModel()
    @State private var showsLaunchSplash = true

    init() {
        PoolTheme.configureUIKitAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                PoolRootView()
                    .environmentObject(model)
                    .environment(\.locale, model.interfaceLocale)

                if showsLaunchSplash {
                    PoolLaunchSplash()
                        .transition(.opacity)
                        .zIndex(10)
                }
            }
            .preferredColorScheme(.dark)
            .task {
                model.start()
                guard showsLaunchSplash else { return }
                try? await Task.sleep(nanoseconds: 850_000_000)
                withAnimation(.easeOut(duration: 0.28)) {
                    showsLaunchSplash = false
                }
            }
        }
    }
}

/// 和系统 LaunchScreen 使用同一套标记，避免冷启动时出现空白帧。
private struct PoolLaunchSplash: View {
    var body: some View {
        ZStack {
            Color.poolBg.ignoresSafeArea()

            Image("LaunchMark")
                .resizable()
                .scaledToFit()
                .frame(width: 256, height: 256)

            Text("LeoPool")
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(Color.poolInk)
                .tracking(0.2)
                .offset(y: 170)
        }
        .accessibilityHidden(true)
    }
}
