import SwiftUI
import UIKit
import LeogotoPoolKit

/// 单页结构：Pool 是唯一主页面，设置走右上角，设备管理走设备菜单。
struct PoolRootView: View {
    @EnvironmentObject private var model: PoolAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var toastText: String?
    @State private var keyboardVisible = false

    var body: some View {
        PoolShareView()
        .background(Color.poolBg.ignoresSafeArea())
        .tint(Color.poolAccent)
        .preferredColorScheme(.dark)
        .onChange(of: model.hasUnreadPoolFiles) { _, unread in
            if unread { model.markPoolRead() }
        }
        .onAppear {
            model.markPoolRead()
        }
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .alert(
            "建立连接",
            isPresented: Binding(
                get: { model.pendingPairRequest != nil },
                set: { if !$0 { model.respondToPairRequest(accept: false) } }
            ),
            presenting: model.pendingPairRequest
        ) { _ in
            Button("确认") { model.respondToPairRequest(accept: true) }
            Button("拒绝", role: .cancel) { model.respondToPairRequest(accept: false) }
        } message: { request in
            Text("\(request.deviceName) 想要与你建立连接")
        }
        .overlay(alignment: .bottom) {
            toast
                .padding(.bottom, keyboardVisible ? 18 : 40)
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
