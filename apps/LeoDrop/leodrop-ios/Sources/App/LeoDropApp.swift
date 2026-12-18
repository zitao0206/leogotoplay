import SwiftUI
import UIKit
import LeogotoDropKit

@main
struct LeoDropApp: App {
    @StateObject private var model = DropAppModel()
    @State private var showsLaunchSplash = true

    init() {
        DropTheme.configureUIKitAppearance()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                DropRootView()
                    .environmentObject(model)
                    .environment(\.locale, model.interfaceLocale)

                if showsLaunchSplash {
                    DropLaunchSplash()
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

/// 与系统 LaunchScreen 完全一致的黑底 + 440×956 启动图，避免冷启动交接时闪动。
private struct DropLaunchSplash: View {
    private let designSize = CGSize(width: 440, height: 956)

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black

                Image("LaunchImage")
                    .resizable()
                    .frame(width: designSize.width, height: designSize.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
