import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

/// 批量压缩窗口：整窗可拖入视频 → 统一选档位和目标目录 → 逐条串行压缩 → 结果。
/// 状态全在 MacBatchCompressViewModel，视图只负责呈现与交互。
struct MacBatchCompressView: View {
    var onClose: () -> Void

    @StateObject var vm = MacBatchCompressViewModel()
    /// 未订阅时点「开始压缩」弹付费墙
    @State var showProAlert = false
    /// 拖拽悬停高亮
    @State var isDropTargeted = false
    @State var toast: String?

    var body: some View {
        ZStack {
            MacTheme.canvas.ignoresSafeArea()

            mainContent

            // 拖拽悬停提示层（覆盖整窗）
            if isDropTargeted && !vm.isRunning {
                dropOverlay
            }

            // 运行中禁止改配置，用进度页覆盖
            if vm.isRunning || (vm.finished && !vm.jobs.isEmpty) {
                progressScreen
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
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
                .animation(.easeOut(duration: 0.18), value: toast)
            }
        }
        // 整窗只有一个落点：Finder 视频拖进来直接追加到队列
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .proGateAlert(isPresented: $showProAlert)
        .onChange(of: vm.errorMessage) { msg in
            if let msg { showToast(msg) }
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 16) {
                    importCard
                    if !vm.jobs.isEmpty {
                        configCard
                    }
                }
                .padding(.horizontal, MacTheme.pagePadding)
                .padding(.vertical, 16)
            }
            bottomBar
        }
    }

    private func showToast(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == message { toast = nil }
        }
    }
}
