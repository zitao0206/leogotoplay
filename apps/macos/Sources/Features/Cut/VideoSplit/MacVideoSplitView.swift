import AppKit
import AVFoundation
import LeogotoPlayCore
import SwiftUI

/// MacVideoSplit 的页面层：只放 SwiftUI 视图；拆分/合并与落盘的逻辑仍在 MacVideoSplit.swift。
struct MacVideoSplitView: View {
    @ObservedObject var library: LibraryStore
    var onClose: () -> Void
    var debugURL: URL?

    @AppStorage(MacVideoSplitPrefs.partsKey) var parts = 2

    @State var sourceURL: URL?
    @State var sourceDuration: Double = 0
    @State var isPreparing = false
    @State var showConfirm = false
    @State var estimateText = ""
    @State var isProcessing = false
    @State var progress: Double = 0
    @State var phaseText = T("准备中…")
    @State var result: MacSplitResult?
    @State var previewPart: MacSplitPart?
    @State var player: AVPlayer?
    @State var toast: String?
    @State var toastToken = 0
    @State var errorMessage: String?
    @State var showCancelAlert = false
    @State var isSaving = false
    /// V6.9：未订阅时点「存入视频库 / 导出到文件夹」弹付费墙
    @State var showProAlert = false
    @State var runTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            MacTheme.canvas.ignoresSafeArea()

            if let result {
                resultScreen(result)
            } else {
                setupScreen
            }

            if isProcessing {
                processingMask
            }
            if showConfirm {
                confirmOverlay
            }
            if previewPart != nil {
                previewOverlay
            }
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.callout)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.82), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
                        .padding(.bottom, 22)
                }
            }
        }
        .task { await autoStartIfNeeded() }
        // 不管用「关闭」按钮还是窗口红点关，临时分段文件都清掉：除非用户导出，本地不留任何成品
        .onDisappear { MacVideoSplitter.cleanUp(result) }
        .alert(T("分割失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(T("知道了"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(T("停止分割？"), isPresented: $showCancelAlert) {
            Button(T("停止分割"), role: .destructive) { cancelProcessing() }
            Button(T("继续"), role: .cancel) {}
        } message: {
            Text(T("已经切好的片段会一并丢掉，原视频不受影响。"))
        }
        // V6.9：保存 / 导出是高级功能的付费墙
        .proGateAlert(isPresented: $showProAlert)
    }
}
