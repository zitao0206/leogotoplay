#if os(macOS)
import SwiftUI

/// 自绘中性选中背景，避免系统列表点击时使用窗口强调色。
public struct MacSidebarButton: View {
    private let title: String
    private let systemImage: String
    private let selected: Bool
    private let accent: Color
    private let titleSize: CGFloat
    private let verticalPadding: CGFloat
    private let inset: CGFloat
    private let action: () -> Void

    public init(
        _ title: String, systemImage: String, selected: Bool, accent: Color,
        titleSize: CGFloat = 16, verticalPadding: CGFloat = 7, inset: CGFloat = 4,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.selected = selected
        self.accent = accent
        self.titleSize = titleSize
        self.verticalPadding = verticalPadding
        self.inset = inset
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.primary : accent)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: titleSize, weight: .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.vertical, verticalPadding)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected
                          ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
                          : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, inset)
    }
}
#endif
