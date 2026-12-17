import SwiftUI
import UIKit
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

/// 与系统 LaunchScreen 完全一致的黑底 + 440×956 启动图，避免冷启动交接时闪动。
private struct PoolLaunchSplash: View {
    private let designSize = CGSize(width: 440, height: 956)

    var body: some View {
        ZStack {
            Color.black

            Image("LaunchImage")
                .resizable()
                .frame(width: designSize.width, height: designSize.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .offset(y: Self.screenCenterOffset)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// RootTabView 的 overlay 拿到的中心比整屏中心低 (top - bottom) / 2。
    private static var screenCenterOffset: CGFloat {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) else { return 0 }
        let insets = window.safeAreaInsets
        return (insets.bottom - insets.top) / 2
    }
}
