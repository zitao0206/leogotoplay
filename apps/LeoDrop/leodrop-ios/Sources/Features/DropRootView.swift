import SwiftUI
import UIKit
import LeogotoDropKit

/// 单页结构：Drop 是唯一主页面，设置走右上角，设备管理走设备菜单。
struct DropRootView: View {
    @EnvironmentObject private var model: DropAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var toastText: String?
    @State private var keyboardVisible = false

    var body: some View {
        DropShareView()
        .background(Color.dropBg.ignoresSafeArea())
        .tint(Color.dropAccent)
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .pairApproval(model, inSheet: false)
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
            withAnimation(.easeOut(duration: 0.2)) { toastText = DropL(value) }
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
                .foregroundStyle(Color.dropInk)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    Capsule().fill(Color(dropHex: 0x24252B))
                        .shadow(color: .black.opacity(0.45), radius: 14, x: 0, y: 6)
                )
                .overlay(Capsule().stroke(Color.dropLine, lineWidth: 0.5))
                .padding(.horizontal, 24)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }
}

extension DropTab {
    /// 截图和联调时直开某个 tab：`-startTab devices`。
    static var launchDefault: DropTab {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-startTab"), index + 1 < args.count {
            if args[index + 1] == "messages" { return .drop }
            if let parsed = DropTab(rawValue: args[index + 1]) {
                return parsed
            }
        }
        return .drop
    }
}

extension View {
    func pairApproval(_ model: DropAppModel, inSheet: Bool) -> some View {
        self
        .alert(
            "建立连接",
            isPresented: Binding(
                get: { model.pairingSheetVisible == inSheet && model.pendingPairRequest != nil },
                set: { if !$0 { model.respondToPairRequest(accept: false) } }
            ),
            presenting: model.pendingPairRequest
        ) { _ in
            Button("确认") { model.respondToPairRequest(accept: true) }
            Button("拒绝", role: .cancel) { model.respondToPairRequest(accept: false) }
        } message: { request in
            Text("\(DropLibrary.alias(for: request.deviceID) ?? request.deviceName) 想要与你建立连接")
        }
    }
}
