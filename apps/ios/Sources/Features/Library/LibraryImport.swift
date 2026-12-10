import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// 一次待导入的相册视频。只持有 PhotosPicker 的选择结果，真正的导出推迟到点击“添加”之后。
struct LibraryImportCandidate: Identifiable {
    let id = UUID()
    let title: String
    let photoItem: PhotosPickerItem
}

/// 持有本轮导入过程中产生的临时文件，直到取消、失败或导入走完。
final class LibraryImportBatch: Identifiable {
    let id = UUID()
    let candidates: [LibraryImportCandidate]
    private(set) var temporaryURLs: [URL] = []

    init(candidates: [LibraryImportCandidate]) {
        self.candidates = candidates
    }

    func registerTemporary(_ url: URL) {
        temporaryURLs.append(url)
    }

    func cleanup() {
        for url in temporaryURLs {
            VideoImporter.cleanTemporaryFile(at: url)
        }
        temporaryURLs.removeAll()
    }
}

/// 相册导入弹框：确认状态显示数量与取消/添加，开始后原地变成进度条。
/// 右上角的“添加”图标：同一套顶层加号徽标，避免系统 badge 落点不一致。
struct LibraryToolbarAddIcon: View {
    let systemName: String
    var verticalOffset: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: systemName)
                .font(.system(size: 17.6, weight: .semibold))
                .frame(width: 22, height: 22)

            ZStack {
                Circle()
                    .fill(Theme.canvas)
                    .frame(width: 12.5, height: 12.5)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 9.5, weight: .bold))
            }
            .offset(x: 5, y: -5)
        }
        .offset(y: verticalOffset)
    }
}

struct PhotoImportDialog: View {
    let count: Int
    let progress: Double?
    let onCancel: () -> Void
    let onAdd: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                if let progress {
                    Text(L("正在导入…"))
                        .font(.headline)

                    ProgressView(value: progress)
                        .tint(Theme.accent)
                        .frame(width: 220)

                    Text("\(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(L("已经选择 {1} 个视频文件", count))
                        .font(.headline)
                        .multilineTextAlignment(.center)

                    HStack(spacing: 0) {
                        Button(L("取消"), action: onCancel)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)

                        Divider()
                            .frame(height: 22)

                        Button(L("添加"), action: onAdd)
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .frame(width: 300)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.surfaceElevated)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }
}
