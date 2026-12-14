import AppKit
import AVFoundation
import LeogotoPlayCore
import Speech
import SwiftUI
import Vision

/// MacTextExtract 的页面层：只放 SwiftUI 视图；抽帧/识别/导出的逻辑仍在 MacTextExtract.swift。
struct MacTextExtractView: View {
    var onClose: () -> Void
    var debugURL: URL?

    @AppStorage(MacTextExtractPrefs.framesKey) var includeScreen = true
    @AppStorage(MacTextExtractPrefs.speechKey) var includeSpeech = true
    @AppStorage(MacTextExtractPrefs.dedupeKey) var dedupeText = false

    @State var sourceURL: URL?
    @State var isPreparing = false
    @State var showConfirm = false
    @State var estimateText = ""
    @State var sourceDuration: Double = 0
    @State var isProcessing = false
    @State var progress: Double = 0
    @State var phaseText = T("准备中…")
    @State var result: MacTextExtractResult?
    /// 结果页里被勾选、准备批量删除的文字条目
    @State var selectedLineIDs: Set<UUID> = []
    @State var toast: String?
    @State var toastToken = 0
    @State var errorMessage: String?
    @State var showCancelAlert = false
    /// V6.9：未订阅时点「复制全部文字 / 导出 txt」弹付费墙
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
        .alert(T("提取失败"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(T("知道了"), role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .alert(T("停止提取？"), isPresented: $showCancelAlert) {
            Button(T("停止提取"), role: .destructive) { cancelProcessing() }
            Button(T("继续"), role: .cancel) {}
        } message: {
            Text(T("已经识别出来的文字会一并丢弃，视频本身不受影响。"))
        }
        // V6.9：复制 / 导出是高级功能的付费墙
        .proGateAlert(isPresented: $showProAlert)
    }
}
