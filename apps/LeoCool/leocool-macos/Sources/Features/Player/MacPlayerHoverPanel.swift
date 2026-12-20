import AVFoundation
import AppKit
import SwiftUI
import LeogotoCoolKit

extension MacPlayerView {
    // MARK: - 悬浮控制面板

    /// 面板显隐：鼠标在播放器区域就出现，移出窗口就消失（拖动中保持）
    var showControls: Bool {
        if dragStartPoint != nil || dragStartOffset != nil { return true }
        return pointerInside && !controlsIdleHidden
    }

    /// 面板容器：鼠标进入整体淡入、离开整体淡出；面板底色可按住拖动，限制在窗口内
    func controlPanelLayer(in size: CGSize) -> some View {
        ZStack {
            // 隐形命中层：面板淡出后仍然保留 hover 区域，鼠标回来能重新唤起
            Color.clear
                .frame(width: Self.panelSize.width, height: Self.panelSize.height)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.001))
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .allowsHitTesting(showControls)

            controlPanel(in: size)
                .allowsHitTesting(showControls)
                .opacity(showControls ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.2), value: showControls)
    }

    /// 每 60ms 读一次鼠标位置：是否在播放器区域内，决定「操作面板 + 钉子」的显隐
    func pollPointer() {
        guard let window, let content = window.contentView else { return }
        let bounds = content.bounds.size
        if containerSize != bounds { containerSize = bounds }
        // 屏幕坐标 → 窗口坐标 → 内容视图坐标，最后翻成「左上原点、y 朝下」
        let inWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let inContent = content.convert(inWindow, from: nil)
        // SwiftUI 的宿主视图是 flipped 的，y 已经朝下，不能再翻
        let yDown = content.isFlipped ? inContent.y : bounds.height - inContent.y
        let point = CGPoint(x: inContent.x, y: yDown)
        let inside = point.x >= 0 && point.y >= 0
            && point.x <= bounds.width && point.y <= bounds.height

        // 全屏状态（窗口切换全屏有动画，靠轮询同步最快）
        let fullscreen = window.styleMask.contains(.fullScreen)
        if fullscreen != isFullscreen { isFullscreen = fullscreen }

        // 鼠标移动算「有活动」，静止就累计空闲时间
        if inside {
            let moved = hypot(point.x - lastPointerPoint.x, point.y - lastPointerPoint.y) > 1
            if moved || lastPointerPoint.x < 0 { lastActivity = Date() }
            lastPointerPoint = point
        } else {
            lastPointerPoint = CGPoint(x: -1, y: -1)
        }

        // 不分全屏与否：空闲满 3 秒就收起；鼠标不在窗口内或正在拖动则立刻恢复
        if inside, dragStartPoint == nil, dragStartOffset == nil {
            let idle = Date().timeIntervalSince(lastActivity) >= 3
            if idle != controlsIdleHidden {
                withAnimation(.easeOut(duration: 0.2)) { controlsIdleHidden = idle }
            }
            setCursorHidden(idle)
        } else if controlsIdleHidden {
            controlsIdleHidden = false
        }

        // 失焦时把指针还回去，免得隐藏计数带到别的 App
        if cursorHidden, !NSApp.isActive { setCursorHidden(false) }
        setCursorHidden(controlsIdleHidden)

        // 拖动过程中冻结 hover 轮询：每 60ms 改状态会打断 SwiftUI 的拖动手势
        if dragStartPoint != nil || dragStartOffset != nil {
            if inside != pointerInside { pointerInside = inside }
            return
        }
        if inside != pointerInside { setPointerInside(inside) }
        guard inside else {
            if pinHovering { withAnimation(.easeOut(duration: 0.15)) { pinHovering = false } }
            return
        }
        updatePinHover(at: point)
    }

    /// 钉子悬停（同样不依赖 SwiftUI hover）
    func updatePinHover(at point: CGPoint) {
        guard pinVisible, containerSize.width > 0 else {
            if pinHovering { withAnimation(.easeOut(duration: 0.15)) { pinHovering = false } }
            return
        }
        let rect = CGRect(
            x: containerSize.width - 56,
            y: 4,
            width: 52,
            height: 44
        )
        let hovering = rect.contains(point)
        if hovering != pinHovering {
            withAnimation(.easeInOut(duration: 0.15)) { pinHovering = hovering }
        }
    }

    /// 藏 / 显鼠标指针。
    /// 不能用「每帧重设透明光标」：窗口自身的 cursor rect 会不停把箭头设回来，
    /// 两边每 60ms 抢一次，指针就一直闪 / 抖。改成系统的 hide 计数（光标矩形改不回来），
    /// 只在状态切换的瞬间换一次光标图像。
    func setCursorHidden(_ hidden: Bool) {
        guard hidden != cursorHidden else { return }
        cursorHidden = hidden
        if hidden {
            NSCursor.hide()
        } else {
            NSCursor.unhide()
        }
    }

    func setPointerInside(_ inside: Bool) {
        guard inside != pointerInside else { return }
        withAnimation(.easeOut(duration: 0.18)) { pointerInside = inside }
    }

    /// 面板拖动：只挂在底部圆角底色上，按钮 / 滑杆照常点击
    func panelDragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.playerSpace))
            .onChanged { drag in
                if dragStartPoint == nil {
                    dragStartPoint = drag.startLocation
                    dragStartOffset = panelOffset
                }
                guard let start = dragStartPoint, let base = dragStartOffset else { return }
                panelOffset = clampedPanelOffset(
                    CGSize(
                        width: base.width + (drag.location.x - start.x),
                        height: base.height + (drag.location.y - start.y)
                    ),
                    in: size
                )
            }
            .onEnded { _ in
                dragStartPoint = nil
                dragStartOffset = nil
            }
    }

    func clampedPanelOffset(_ proposed: CGSize, in size: CGSize) -> CGSize {
        let maxX = max(0, (size.width - Self.panelSize.width) / 2 - 12)
        let maxUp = max(0, size.height - 28 - Self.panelSize.height - 12)
        let maxDown: CGFloat = 12
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxUp), maxDown)
        )
    }

    func toggleFullscreen() {
        window?.toggleFullScreen(nil)
    }

    func controlPanel(in size: CGSize) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Button {
                    volume = volume > 0 ? 0 : 1
                } label: {
                    Image(systemName: volumeIcon)
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 20)
                }
                .buttonStyle(.plain)

                Slider(value: $volume, in: 0...1)
                    .controlSize(.mini)
                    .tint(Color.white.opacity(0.85))
                    .frame(width: 96)

                Spacer(minLength: 0)

                transportButton("backward.end.fill", size: 15, tip: T("上一个")) { step(by: -1) }
                transportButton(isPlaying ? "pause.fill" : "play.fill", size: 20, tip: isPlaying ? T("暂停") : T("播放")) {
                    isPlaying ? pause() : play()
                }
                transportButton("forward.end.fill", size: 15, tip: T("下一个")) { step(by: 1) }

                Spacer(minLength: 0)

                transportButton("camera", size: 15, tip: T("截取当前帧")) { captureFrame() }

                Button {
                    showSettings.toggle()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(showSettings ? MacTheme.accent : .white.opacity(0.9))
                }
                .buttonStyle(.plain)
                .help(T("播放设置"))

                Button {
                    showPlaylist.toggle()
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(showPlaylist ? MacTheme.accent : .white.opacity(0.9))
                }
                .buttonStyle(.plain)
                .help(T("播放列表"))
            }

            HStack(spacing: 10) {
                Text(Self.hms(progress))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 62, alignment: .leading)

                MacPlayerProgressBar(value: progress, duration: max(duration, 0.01)) { target, ended in
                    if streaming == nil {
                        if !ended { seek(to: target) }
                    } else if ended {
                        scrubPreview = nil
                        seek(to: target)
                        if isPlaying { player.rate = Float(rate) }
                    } else {
                        if scrubPreview == nil { player.pause() }
                        scrubPreview = target
                        progress = target
                    }
                }

                Text(Self.hms(duration))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 62, alignment: .trailing)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 13)
        .frame(width: Self.panelSize.width)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.14).opacity(0.92))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .gesture(panelDragGesture(in: size))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
        .foregroundStyle(.white)
    }

    /// 钉子显隐：跟随控制面板（鼠标进出 / 全屏空闲自动隐藏）。
    /// 播放列表展开时暂时收起，避免「在最前」钉子盖在列表右上角；
    /// 关闭列表后自动恢复原来的显隐规则（pinButton 已有 0.2s 淡入淡出）。
    var pinVisible: Bool {
        !showPlaylist && showControls
    }

    var volumeIcon: String {
        if volume <= 0.001 { return "speaker.slash" }
        if volume < 0.4 { return "speaker.wave.1" }
        if volume < 0.8 { return "speaker.wave.2" }
        return "speaker.wave.3"
    }

    func transportButton(_ symbol: String, size: CGFloat, tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }
}
