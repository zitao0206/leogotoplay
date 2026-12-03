import AppKit
import AVFoundation
import CoreImage
import LeogotoPlayCore
import SwiftUI
import Vision

/// MacFaceMask 的页面层：只放 SwiftUI 视图；检测/打码/导出的逻辑仍在 MacFaceMask.swift。
struct MacFaceMaskView: View {
    @ObservedObject var library: LibraryStore
    var onClose: () -> Void
    var debugURL: URL?

    @AppStorage(MacFaceMaskPrefs.styleKey) var styleRaw = MacFaceMaskStyle.pixelate.rawValue

    @State var sourceURL: URL?
    @State var sourceDuration: Double = 0
    @State var isPreparing = false
    @State var showConfirm = false
    @State var estimateText = ""
    @State var isProcessing = false
    @State var progress: Double = 0
    @State var phaseText = T("正在定位人脸")
    @State var result: MacFaceMaskResult?
    @State var showCancelAlert = false
    @State var toast: String?
    @State var toastToken = 0
    @State var errorMessage: String?
    @State var isSaving = false
    @State var isExporting = false
    /// V6.9：未订阅时点「存入视频库 / 另存为」弹付费墙
    @State var showProAlert = false
    @State var runTask: Task<Void, Never>?

    var style: MacFaceMaskStyle {
        MacFaceMaskStyle(rawValue: styleRaw) ?? .pixelate
    }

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
        // 关窗（含窗口红点）自动删掉临时打码视频，只有用户主动存入视频库 / 导出才留文件
        .onDisappear {
            if let result { try? FileManager.default.removeItem(at: result.url) }
        }
        .alert(T("打码失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(T("知道了"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(T("停止打码？"), isPresented: $showCancelAlert) {
            Button(T("停止打码"), role: .destructive) { cancelProcessing() }
            Button(T("继续"), role: .cancel) {}
        } message: {
            Text(T("这一段处理进度会丢弃，原视频不受影响。"))
        }
        // V6.9：保存是高级功能的付费墙
        .proGateAlert(isPresented: $showProAlert)
    }
}
