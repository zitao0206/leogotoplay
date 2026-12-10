import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// 右上角“添加”菜单的两个分支。
enum LibraryAddChoice {
    case newFolder
    case photoImport
}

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

/// 居中的“添加”选择框：没有锚点箭头，点遮罩或选完即关闭。
struct LibraryAddDialog: View {
    let allowsPhotoImport: Bool
    let onDismiss: () -> Void
    let onPick: (LibraryAddChoice) -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 10) {
                Text(L("添加"))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.bottom, 4)

                if allowsPhotoImport {
                    optionButton(L("从相册添加视频"), choice: .photoImport)
                }
                optionButton(L("新建文件夹"), choice: .newFolder)
            }
            .padding(18)
            .frame(width: 300)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
        }
        .ignoresSafeArea()
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private func optionButton(_ title: String, choice: LibraryAddChoice) -> some View {
        Button {
            onPick(choice)
        } label: {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Theme.surfaceElevated, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// 相册导入弹框：确认状态显示数量与取消/添加，开始后原地变成进度条。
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
