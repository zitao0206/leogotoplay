import AVFoundation
import AppKit
import SwiftUI
import LeogotoPlayCore

extension MacPlayerView {
    // MARK: - 设置面板（对齐参考稿：速度 / 循环 / 旋转）

    var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(T("速度"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(String(format: T("%.1f 倍"), rate))
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.top, 4)

            Slider(value: $rate, in: 0.5...2.0)
                .tint(MacTheme.accent)
                .padding(.top, 10)

            HStack {
                ForEach([0.5, 1.0, 1.5, 2.0], id: \.self) { value in
                    Button {
                        rate = value
                    } label: {
                        Text(String(format: "%.1fx", value))
                            .font(.system(size: 12))
                            .foregroundStyle(rate == value ? Color.white : Color.white.opacity(0.45))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 14)

            Divider().opacity(0.25)

            Toggle(isOn: $autoLoop) {
                Text(T("循环播放"))
                    .font(.system(size: 15, weight: .semibold))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 12)

            Divider().opacity(0.25)

            Text(T("旋转"))
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 12)
                .padding(.bottom, 10)

            HStack(spacing: 10) {
                rotationButton("arrow.counterclockwise", tip: T("向左旋转")) { rotate(by: -90) }
                rotationButton("arrow.clockwise", tip: T("向右旋转")) { rotate(by: 90) }
                rotationButton("arrow.left.and.right", tip: T("水平翻转"), active: flipH) { flipH.toggle() }
                rotationButton("arrow.up.and.down", tip: T("垂直翻转"), active: flipV) { flipV.toggle() }
            }
            .padding(.bottom, 12)

            Divider().opacity(0.25)

            HStack {
                Spacer()
                Button {
                    resetTransform()
                } label: {
                    Text(T("重置"))
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 10)
        }
        .padding(15)
        .frame(width: 300)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
    }

    func rotationButton(_ symbol: String, tip: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(active ? MacTheme.accent : .white.opacity(0.9))
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(active ? 0.16 : 0.08))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    func rotate(by degrees: Int) {
        rotation = ((rotation + degrees) % 360 + 360) % 360
    }

    func resetTransform() {
        rotation = 0
        flipH = false
        flipV = false
    }
}
