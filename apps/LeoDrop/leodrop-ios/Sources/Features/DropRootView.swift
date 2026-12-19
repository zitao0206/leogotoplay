import SwiftUI
import UIKit
import LeogotoDropKit

/// 单页结构：Drop 是唯一主页面，设置走右上角，设备管理走设备菜单。
struct DropRootView: View {
    @EnvironmentObject private var model: DropAppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var toastText: String?
    @State private var keyboardVisible = false

    // 设备菜单、设置和配对页可能覆盖根视图。由最上层页面呈现同一份请求。
    @MainActor private func presentApproval(_ request: DropPairRequest) async {
        let name = DropLibrary.alias(for: request.deviceID) ?? request.deviceName
        let alert = UIAlertController(title: DropL("建立连接"),
                                      message: DropL("%@ 想要与你建立连接", name), preferredStyle: .alert)
        for approve in [false, true] {
            alert.addAction(UIAlertAction(title: DropL(approve ? "确认" : "拒绝"),
                                          style: approve ? .default : .cancel) { _ in
                guard model.pendingPairRequest?.id == request.id else { return }
                model.respondToPairRequest(accept: approve)
            })
        }
        defer { if alert.presentingViewController != nil { alert.dismiss(animated: true) } }
        while !Task.isCancelled, model.pendingPairRequest?.id == request.id {
            if alert.presentingViewController == nil,
               let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
               var top = scene.keyWindow?.rootViewController {
                while let next = top.presentedViewController { top = next }
                if !(top is UIAlertController), !top.isBeingDismissed, !top.isBeingPresented,
                   top.viewIfLoaded?.window != nil {
                    top.present(alert, animated: true)
                }
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
    }

    var body: some View {
        DropShareView()
        .background(Color.dropBg.ignoresSafeArea())
        .tint(Color.dropAccent)
        .preferredColorScheme(.dark)
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .task(id: model.pendingPairRequest?.id) {
            if let request = model.pendingPairRequest { await presentApproval(request) }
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
