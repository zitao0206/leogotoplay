import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import Vision

struct MacFaceExtractView: View {
    var onClose: () -> Void
    /// Debug 钩子：启动参数 `-faceExtractTestURL /path/x.mp4` 时直接跑这一条，省去驱动 NSOpenPanel。
    var debugURL: URL?

    @State var fileURL: URL?
    @State var isPreparing = false
    @State var estimate: MacFaceExtractor.Estimate?
    @State var showConfirm = false
    @State var frameInterval: Double = MacFaceExtractPrefs.frameInterval
    @State var isProcessing = false
    @State var progress: Double = 0
    @State var result: MacFaceExtractResult?
    @State var previewFace: MacExtractedFace?
    @State var toast: String?
    @State var toastToken = 0
    @State var errorMessage: String?
    @State var isExporting = false
    @State var exportedCount: Int?
    @State var showCancelAlert = false
    /// V6.9：未订阅时点「导出到文件夹…」弹付费墙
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
            if let previewFace {
                previewOverlay(previewFace)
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
        .alert(T("提取失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(T("知道了"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .task { await autoStartIfNeeded() }
        .alert(T("停止提取？"), isPresented: $showCancelAlert) {
            Button(T("停止提取"), role: .destructive) { cancelProcessing() }
            Button(T("继续"), role: .cancel) {}
        } message: {
            Text(T("已经扫过的部分会丢弃，原视频不受影响。"))
        }
        // V6.9：导出是高级功能的付费墙
        .proGateAlert(isPresented: $showProAlert)
    }
}
