import SwiftUI
import UIKit
import LeogotoDropKit

@main
struct LeoDropApp: App {
    @StateObject private var model = DropAppModel()
    @State private var showsLaunchSplash = true

    init() {
        DropTheme.configureUIKitAppearance()
        // Kit 里抛出的错误、同步摘要都只给「键」，取词交给 App。
        DropL10n.localize = {
            // 取词的同时刷新语言，字节单位、排序这类系统格式化也跟着切。
            DropL10n.locale = Locale(identifier: DropLocalization.current.bundleCode)
            return DropLocalization.text($0)
        }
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
            .statusBarHidden(showsLaunchSplash)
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

/// 与系统 LaunchScreen 完全一致的深色背景 + 186×404 启动图，避免冷启动交接时闪动。
private struct DropLaunchSplash: View {
    private let designSize = CGSize(width: 186, height: 404)

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(red: 14.0 / 255, green: 6.0 / 255, blue: 5.0 / 255)

                Image("LaunchImage")
                    .resizable()
                    .scaledToFit()
                    .frame(width: designSize.width, height: designSize.height)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2 - 36.666667)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
