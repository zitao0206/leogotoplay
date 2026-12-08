import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacBatchCompressView {
    // MARK: - 选片 / 选目录 / 执行

    /// 系统多选面板 → 追加到队列
    func pickFiles() {
        let urls = MacAlerts.chooseVideoFiles()
        guard !urls.isEmpty else { return }
        Task { await vm.add(urls: urls) }
    }

    /// 整窗拖拽落点：解析 fileURL → 过滤视频 → 追加到队列
    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !fileProviders.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let direct = item as? URL {
                    url = direct
                }
                guard let url else { return }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            Task { @MainActor in await self.vm.add(urls: urls) }
        }
        return true
    }

    func chooseDestination() {
        guard let url = MacAlerts.chooseOutputDirectory() else { return }
        vm.destination = url
    }

    /// 开始压缩：未订阅先弹付费墙（和其余高级工具一致，拦在执行这一步）
    func beginCompress() {
        guard requireSubscription($showProAlert) else { return }
        vm.start()
    }

    // MARK: - 拖拽悬停层

    var dropOverlay: some View {
        ZStack {
            MacTheme.canvas.opacity(0.86)
            VStack(spacing: 10) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(MacTheme.accent)
                Text(T("松手添加到压缩队列"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                Text(T("支持多个视频"))
                    .font(.caption)
                    .foregroundStyle(Color.white.opacity(0.5))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(MacTheme.accent.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
                .padding(10)
        )
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}
