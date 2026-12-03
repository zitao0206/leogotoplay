import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

/// 封面设置页（V6.13）：上面是当前这一帧的操作台（预览 + 裁剪 / 撤销 / 重置），
/// 下面是逐帧条（默认每 5 秒一张），最左边「+」可导入本地图片。
struct MacCoverSheet: View {
    @ObservedObject var model: MacEditorModel
    let onCancel: () -> Void

    @StateObject var session = MacCoverSession()
    @State var isHoveringAdd = false
    @State var isImporting = false

    private let thumbSide: CGFloat = 54
    private let previewRadius: CGFloat = 8

    var body: some View {
        VStack(spacing: 0) {
            preview
                .padding(.horizontal, 24)
                .padding(.top, 22)

            toolbar
                .padding(.horizontal, 24)
                .padding(.top, 12)

            strip
                .padding(.horizontal, 24)
                .padding(.top, 10)

            footer
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 20)
        }
        .frame(width: 1020, height: 720)
        .background(MacTheme.surface)
        .task {
            await session.start(editor: model, restoreTime: model.coverTime)
        }
        .alert(T("提示"), isPresented: Binding(
            get: { session.errorText != nil },
            set: { if !$0 { session.errorText = nil } }
        )) {
            Button(T("好")) { session.errorText = nil }
        } message: {
            Text(session.errorText ?? "")
        }
    }

    // MARK: - 预览（操作台）

    private var preview: some View {
        GeometryReader { geo in
            let frame = displayFrame(in: geo.size)
            ZStack {
                RoundedRectangle(cornerRadius: previewRadius, style: .continuous)
                    .fill(Color.black)
                if let image = session.image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                    if session.isCropping {
                        MacCoverCropView(rect: $session.cropRect, imageFrame: frame)
                    }
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.7))
                }
            }
            .overlay(alignment: .topLeading) {
                if let time = session.selectedTime {
                    Text(time.timecode)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if session.isLoadingImage {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.7))
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: previewRadius, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 图片按比例塞进预览区，裁剪框跟着这块矩形走
    private func displayFrame(in area: CGSize) -> CGRect {
        guard let image = session.image, image.size.width > 1, image.size.height > 1,
              area.width > 1, area.height > 1
        else { return CGRect(origin: .zero, size: area) }
        let scale = min(area.width / image.size.width, area.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return CGRect(
            x: (area.width - size.width) / 2,
            y: (area.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    // MARK: - 操作台按钮

    private var toolbar: some View {
        HStack(spacing: 8) {
            toolButton("arrow.uturn.backward", title: T("撤销"), enabled: session.canUndo) {
                session.undo()
            }
            toolButton("arrow.uturn.forward", title: T("重做"), enabled: session.canRedo) {
                session.redo()
            }
            toolButton("crop", title: T("裁剪"), enabled: session.image != nil, highlighted: session.isCropping) {
                session.beginCrop()
            }
            toolButton("arrow.counterclockwise", title: T("重置"), enabled: session.image != nil && session.canReset) {
                session.reset()
            }

            if session.isCropping {
                Text(T("拖动裁剪框选择要保留的画面"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.leading, 4)
            }

            Spacer(minLength: 0)

            if session.isCropping {
                Button {
                    session.cancelCrop()
                } label: {
                    Text(T("取消裁剪"))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    session.commitCrop()
                } label: {
                    Text(T("完成裁剪"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(MacTheme.accentGradient, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 34)
    }

    private func toolButton(_ icon: String, title: String, enabled: Bool,
                            highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(enabled ? (highlighted ? 1 : 0.86) : 0.25))
                .frame(width: 34, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(highlighted ? Color.white.opacity(0.16) : Color.white.opacity(0.001))
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(title)
    }

    // MARK: - 逐帧条

    private var strip: some View {
        HStack(spacing: 8) {
            importButton
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(Array(session.thumbs.enumerated()), id: \.element.id) { index, thumb in
                            thumbCell(index: index, thumb: thumb)
                                .id(index)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .onChange(of: session.selectedIndex) { newValue in
                    guard let newValue else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
        }
        .frame(height: thumbSide + 6)
    }

    private var importButton: some View {
        Button {
            importLocalImage()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white.opacity(isHoveringAdd ? 0.95 : 0.7))
                .frame(width: 46, height: thumbSide)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(isHoveringAdd ? 0.12 : 0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(isImporting)
        .onHover { isHoveringAdd = $0 }
        .overlay(alignment: .top) {
            // 鼠标一进来就提示（系统 .help 要等一秒，参考图里是即时气泡）
            if isHoveringAdd {
                Text(T("可导入本地图片"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )
                    .fixedSize()
                    .offset(y: -30)
                    .allowsHitTesting(false)
            }
        }
    }

    private func thumbCell(index: Int, thumb: MacCoverSession.Thumb) -> some View {
        let isSelected = session.selectedIndex == index && !session.isImportedImage
        // 用 Button 而不是 onTapGesture：ScrollView 里的 tap 手势偶尔收不到点击
        return Button {
            Task { await session.select(index: index, editor: model) }
        } label: {
            ZStack {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                if let image = thumb.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: thumbSide, height: thumbSide)
            .clipped()
            .overlay(
                Rectangle()
                    .strokeBorder(Color.white.opacity(isSelected ? 1 : 0), lineWidth: 2)
            )
            .opacity(isSelected ? 1 : 0.82)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(thumb.time.timecode)
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: 10) {
            if session.isImportedImage {
                Text(T("当前使用导入的图片"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer(minLength: 0)
            Button(action: onCancel) {
                Text(T("取消"))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                if session.save(editor: model) { onCancel() }
            } label: {
                Text(T("设为封面"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 8)
                    .background(MacTheme.accentGradient, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(session.image == nil || session.isLoadingImage)
            .opacity(session.image == nil || session.isLoadingImage ? 0.5 : 1)
        }
    }

    // MARK: - 导入

    private func importLocalImage() {
        isImporting = true
        let panel = NSOpenPanel()
        panel.title = T("选择封面图片")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        let response = panel.runModal()
        isImporting = false
        guard response == .OK, let url = panel.url else { return }
        session.importImage(url: url)
    }
}
