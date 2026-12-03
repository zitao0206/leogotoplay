import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

/// 操作面板里的一行按钮（自带 hover 高亮）
struct MacActionPanelRow: View {
    let title: String
    let systemImage: String
    var isDestructive = false
    let action: () -> Void

    @State var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 14))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isDestructive ? Color.red : Color.white)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .contentShape(Rectangle())
            .background(Color.white.opacity(hovering ? 0.08 : 0))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// 工具栏按钮：App 主题色描边 + 半透明填充，hover / 按下变亮
