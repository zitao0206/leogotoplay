import AVFoundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import LeogotoPlayCore

extension MacEditorView {
    // MARK: - 编辑区

    var editingPanel: some View {
        VStack(spacing: 0) {
            if !model.clips.isEmpty {
                toolRow
                    .onHover { inside in
                        // 工具条按钮依赖选中态（删除 / 裁剪 / 变速等），按下时不能先清选中
                        pointerTracker.isOverProtectedControl = inside
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)

                Spacer(minLength: 8)

                MacTimelineView(
                    clips: model.clips,
                    frames: model.filmstrip,
                    posters: model.materialThumbnails,
                    audioSourceIDs: model.audioMaterialIDs,
                    missingSourceIDs: model.missingMaterialIDs,
                    thumbnailInterval: model.thumbnailInterval,
                    selectedIndex: model.currentClipIndex,
                    outputDuration: model.outputDuration,
                    currentTime: model.currentTime,
                    pixelsPerSecond: Double(model.pixelsPerSecond),
                    scrollOffset: $timelineOffset,
                    onSeek: { time in
                        // V2.8.16：点时间轴空白 = 取消所有片段选中，再定位播放头
                        selectedMaterialIDs.removeAll()
                        model.isClipSelected = false
                        model.seek(to: time)
                    },
                    onSelectClip: { time in
                        selectedMaterialIDs.removeAll()
                        model.isClipSelected = true
                        model.seek(to: time)
                    },
                    onSetThumbnailInterval: { interval in
                        zoomTimeline(toThumbnailInterval: interval)
                    },
                    onViewportChange: { width in
                        timelineWidth = width
                        model.timelineViewportWidth = width
                        // 从「最近编辑」进来：把上次的播放头位置滚进视野（只消费一次）
                        if let t = model.restoredScrollTime, width > 1 {
                            model.restoredScrollTime = nil
                            timelineOffset = max(0, timelineInset + CGFloat(t) * model.pixelsPerSecond - width / 3)
                        }
                        model.updateVisibleWindow(offset: timelineOffset)
                    },
                    onDeselect: {
                        model.isClipSelected = false
                    },
                    onHoverClip: { isHovering in
                        pointerTracker.isOverSelectableItem = isHovering
                    },
                    onDropPayload: { payload, x in
                        handleTimelineDrop(payload: payload, x: x)
                    },
                    onOpenCover: { isCoverSheetPresented = true },
                    onRemoveCover: { model.clearCover() },
                    coverImage: coverThumb,
                    hasCustomCover: model.coverFileName != nil
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)
                .onChange(of: timelineOffset) { newOffset in
                    // 拖动查看时间轴时按需补可视窗口内的缩略图
                    model.updateVisibleWindow(offset: newOffset)
                }
            } else {
                emptyTimelineState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // 整块编辑区都接素材拖放：片段行、刻度尺、轨道上下的空白都能落
        // （以前只有片段行那一条 118pt 高，用户在轨道下方大片空白松手就「拖不进去」）
        .onDrop(of: ["public.text"], delegate: MacTimelineDropDelegate(onPayload: { payload, x in
            handleTimelineDrop(payload: payload, x: x)
        }, isTargeted: $isPanelDropTargeted))
        // 拖动素材掠过编辑区任意位置都给一条边提示：落点不再只是中间那条虚线框
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isPanelDropTargeted ? MacTheme.accent : Color.clear, lineWidth: 1)
        )
        // V2.7.8：点时间轴以外的空白处取消选中
        .background(
            MacTheme.canvas
                .contentShape(Rectangle())
                .onTapGesture { clearSelections() }
        )
    }

    /// 还没拖进视频时的编辑区（V2.7.9）：置灰的工具条 + 空刻度尺 + 虚线拖入区
    /// V6.13.5：空刻度尺和虚线框的上下位置跟真时间轴（刻度尺 + 轨道）用同一套公式算，
    /// 拖进第一个素材时这一块不会上下跳
    var emptyTimelineState: some View {
        VStack(spacing: 0) {
            toolRow
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .disabled(true)
                .opacity(0.40)

            // 有时间轴时工具条和时间轴之间也是这条 8pt 间距
            Spacer(minLength: 8)

            GeometryReader { geo in
                // 虚线框落在轨道的那条水平线上
                let trackGap = MacTimelineView.trackTopGap(
                    areaHeight: geo.size.height,
                    trackHeight: CGFloat(MacEditorModel.thumbnailSide)
                )
                VStack(spacing: 0) {
                    emptyRuler
                        .frame(height: 26)
                        .padding(.top, MacTimelineView.rulerTopInset)
                        .padding(.horizontal, 12)
                        .overlay(alignment: .bottomLeading) {
                            Rectangle()
                                .fill(Color.white.opacity(0.55))
                                .frame(width: 1)
                                .padding(.leading, 12 + 26)
                        }

                    Color.clear
                        .frame(height: trackGap)

                    HStack(spacing: 12) {
                        Image(systemName: "film")
                            .font(.system(size: 18, weight: .regular))
                            .foregroundStyle(.white.opacity(0.55))
                        Text(T("把左侧素材拖到这条时间轴上，开始你的大作吧～"))
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.62))
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 26)
                    .frame(maxWidth: .infinity)
                    .frame(height: 118)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.015))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                Color.white.opacity(0.10),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                    )
                    .padding(.horizontal, 12)
                    .onDrop(of: [.text], isTargeted: $isDropTargeted) { providers in
                        appendDroppedMaterials(providers)
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                isDropTargeted ? MacTheme.accent : Color.clear,
                                lineWidth: 1
                            )
                            .padding(.horizontal, 12)
                    )

                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// 空状态下的一条静态刻度尺（没有素材时没有 pps，按 1 秒 = 160pt 画）
    var emptyRuler: some View {
        Canvas { ctx, size in
            let pps: CGFloat = 260
            let inset: CGFloat = 26
            var t = 0.0
            while inset + CGFloat(t) * pps <= size.width {
                let x = inset + CGFloat(t) * pps
                for i in 1..<5 {
                    let mx = x + CGFloat(Double(i) * 0.2) * pps
                    guard mx <= size.width else { continue }
                    var minor = Path()
                    minor.move(to: CGPoint(x: mx, y: size.height))
                    minor.addLine(to: CGPoint(x: mx, y: size.height - 5))
                    ctx.stroke(minor, with: .color(.white.opacity(0.22)), lineWidth: 1)
                }
                var major = Path()
                major.move(to: CGPoint(x: x, y: size.height))
                major.addLine(to: CGPoint(x: x, y: size.height - 10))
                ctx.stroke(major, with: .color(.white.opacity(0.45)), lineWidth: 1)

                let label = Text(t.timecode)
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundColor(.white.opacity(0.55))
                ctx.draw(label, at: CGPoint(x: x + 3, y: 3), anchor: .topLeading)
                t += 1
            }
        }
    }

    var toolRow: some View {
        // V2.7.15：按钮间距 10pt → 15pt（1.5 倍）；左右分割两个按键互换位置
        HStack(spacing: 15) {
            MacGlyphButton(title: T("撤销"), kind: .undo, enabled: model.canUndo) {
                model.undo()
            }
            // 重置 = 撤销的反操作：没撤过的时候灰掉，撤过几次就能恢复几次
            MacGlyphButton(title: T("重置"), kind: .reset, enabled: model.canRedo) {
                model.redo()
            }
            MacGlyphButton(title: T("分割"), kind: .split, enabled: true) {
                model.splitAtPlayhead()
            }
            // V2.7.16：两个裁剪按钮按位置对齐语义——左边这个删左、右边这个删右；
            // 图标也跟着动作走：虚线那一侧就是要被删掉的那一侧
            MacGlyphButton(title: T("向左裁剪"), kind: .keepRight, enabled: model.canTrimBefore) {
                model.trimBeforePlayhead()
            }
            MacGlyphButton(title: T("向右裁剪"), kind: .keepLeft, enabled: model.canTrimAfter) {
                model.trimAfterPlayhead()
            }
            MacGlyphButton(
                title: T("删除"),
                kind: .trash,
                enabled: model.currentClipIndex != nil
            ) {
                model.deleteClipAtPlayhead()
            }
            // 顺时针旋转当前片段 90°：只转画面，播放区域和时间轴缩略图都不动；
            // 没有选中片段时和删除按钮一样置灰
            MacToolIconButton(
                title: T("旋转"),
                icon: "rotate.right",
                enabled: model.currentClipIndex != nil,
                symbolWeight: .semibold,
                symbolSize: 22,
                symbolOffsetY: -2
            ) {
                model.rotateCurrentClip()
            }
            // 画面裁剪：作用在当前播放头所在片段，不改变时间轴长度
            MacToolIconButton(
                title: T("裁剪"),
                icon: "crop",
                enabled: model.canCrop,
                symbolWeight: .semibold,
                symbolSize: 20,
                symbolOffsetY: -1
            ) {
                model.pause()
                isCropSheetPresented = true
            }
            MacToolIconButton(
                title: T("变速"),
                icon: "speedometer",
                enabled: model.currentClipIndex != nil,
                symbolSize: 21,
                symbolOffsetY: 1
            ) {
                speedDraft = model.selectedClip?.rate ?? 1
                isSpeedPanelPresented = true
            }
            .popover(isPresented: $isSpeedPanelPresented, arrowEdge: .bottom) {
                MacEditorSpeedPanel(
                    speed: $speedDraft,
                    sourceDuration: model.selectedClip?.duration ?? 0,
                    onCommit: { model.setSpeed($0) },
                    onClose: { isSpeedPanelPresented = false }
                )
            }

            Spacer(minLength: 0)

            MacToolIconButton(title: T("时间轴缩小"), icon: "minus.magnifyingglass", enabled: model.canZoomOut) {
                zoomTimeline(zoomIn: false)
            }
            MacToolIconButton(title: T("时间轴放大"), icon: "plus.magnifyingglass", enabled: model.canZoomIn) {
                zoomTimeline(zoomIn: true)
            }
        }
    }
}
import SwiftUI

/// macOS 变速面板：0.25x…10x，拖动结束提交一次，避免边拖边重建合成。
struct MacEditorSpeedPanel: View {
    @Binding var speed: Double
    let sourceDuration: Double
    let onCommit: (Double) -> Void
    let onClose: () -> Void

    @State private var speedText = ""
    @State private var durationText = ""

    private var outputDuration: Double {
        guard sourceDuration > 0 else { return 0 }
        return sourceDuration / min(max(speed, 0.25), 10)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(T("倍数"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)

                HStack(spacing: 12) {
                    MacSpeedSlider(
                        value: $speed,
                        range: 0.25...10,
                        step: 0.05,
                        accent: MacTheme.accent,
                        onCommit: onCommit
                    )

                    MacSpeedNumberField(
                        text: $speedText,
                        onCommit: { commitSpeedInput() },
                        onStep: { applySpeed(speed + $0 * 0.1) }
                    )
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(T("时长"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)

                HStack(spacing: 10) {
                    Text(secondsLabel(sourceDuration))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.46))

                    Image(systemName: "arrow.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.30))

                    Spacer(minLength: 0)

                    MacSpeedNumberField(
                        text: $durationText,
                        onCommit: { commitDurationInput() },
                        onStep: { applyDuration(outputDuration + $0 * 0.1) }
                    )
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack {
                Button {
                    applySpeed(1)
                } label: {
                    Text(T("恢复原速"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MacTheme.accent)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    onClose()
                } label: {
                    Text(T("完成"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(width: 380)
        .background(Color(red: 0.08, green: 0.08, blue: 0.09))
        .onAppear { syncFields() }
        .onChange(of: speed) { _ in syncFields() }
    }

    private func syncFields() {
        speedText = MacEditorModel.speedLabel(speed)
        durationText = secondsLabel(outputDuration)
    }

    private func applySpeed(_ raw: Double) {
        let clamped = min(max((raw * 100).rounded() / 100, 0.25), 10)
        speed = clamped
        syncFields()
        onCommit(clamped)
    }

    private func applyDuration(_ raw: Double) {
        guard sourceDuration > 0 else { return }
        let minimum = sourceDuration / 10
        let maximum = sourceDuration / 0.25
        let clamped = min(max(raw, minimum), maximum)
        applySpeed(sourceDuration / clamped)
    }

    private func commitSpeedInput() {
        let cleaned = speedText
            .replacingOccurrences(of: "x", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value.isFinite else {
            syncFields()
            return
        }
        applySpeed(value)
    }

    private func commitDurationInput() {
        let cleaned = durationText
            .replacingOccurrences(of: "s", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), value.isFinite else {
            syncFields()
            return
        }
        applyDuration(value)
    }

    private func secondsLabel(_ seconds: Double) -> String {
        String(format: "%.1fs", max(0, seconds))
    }
}

/// 右侧数值框：可直接输入，也可用上下箭头以固定步长微调。
private struct MacSpeedNumberField: View {
    @Binding var text: String
    let onCommit: () -> Void
    let onStep: (Double) -> Void

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .focused($focused)
                .onSubmit(onCommit)
                .padding(.leading, 9)
                .padding(.trailing, 4)

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 1, height: 18)

            VStack(spacing: 2) {
                stepButton("chevron.up", value: 1)
                stepButton("chevron.down", value: -1)
            }
            .frame(width: 20)
        }
        .frame(width: 88, height: 28)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .onChange(of: focused) { isFocused in
            if !isFocused { onCommit() }
        }
    }

    private func stepButton(_ icon: String, value: Double) -> some View {
        Button {
            onStep(value)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 20, height: 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 变速面板滑杆：自绘轨道，避免 macOS 原生 Slider 在深色面板里出现近黑色底轨和白色焦点虚线。
private struct MacSpeedSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let accent: Color
    let onCommit: (Double) -> Void

    private let inset: CGFloat = 7
    private let trackHeight: CGFloat = 4
    private let knobSize: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let trackWidth = max(1, geo.size.width - inset * 2)
            let fraction = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let knobX = inset + trackWidth * min(max(fraction, 0), 1)

            ZStack(alignment: .leading) {
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { tick in
                    RoundedRectangle(cornerRadius: 0.5)
                        .fill(Color.white.opacity(0.22))
                        .frame(width: 1, height: 10)
                        .offset(x: inset + trackWidth * CGFloat(tick) - 0.5)
                }

                Capsule()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: trackWidth, height: trackHeight)
                    .offset(x: inset)

                Capsule()
                    .fill(accent)
                    .frame(width: max(0, trackWidth * min(max(fraction, 0), 1)), height: trackHeight)
                    .offset(x: inset)

                Circle()
                    .fill(Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: Color.black.opacity(0.25), radius: 2, y: 1)
                    .offset(x: knobX - knobSize / 2)
            }
            .frame(width: geo.size.width, height: 20, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let p = min(max((gesture.location.x - inset) / trackWidth, 0), 1)
                        let raw = range.lowerBound + Double(p) * (range.upperBound - range.lowerBound)
                        let stepped = (raw / step).rounded() * step
                        value = min(max(stepped, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in
                        onCommit(value)
                    }
            )
        }
        .frame(height: 20)
        .focusable(false)
        .accessibilityLabel(T("变速"))
        .accessibilityValue(MacEditorModel.speedLabel(value))
    }
}
