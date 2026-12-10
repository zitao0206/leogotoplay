import SwiftUI

/// 自定义左滑删除容器。
///
/// 不用系统 `swipeActions`：系统在按钮被点中的瞬间就会收回滑开的行，
/// 行宽和 List 布局随之重算，看起来必闪一下，而且 SwiftUI 没有 API 能保持滑开。
/// 这里行只做横向 `offset`，删除按钮固定在行背后：
/// - 点删除按钮只回调 `onDelete`，不改 `offset`，列表一帧都不动；
/// - 取消后行保持滑开，再右滑可以收回；
/// - 确认删除后由数据源移除这一行。
struct SwipeDeleteRow<Content: View>: View {
    let id: UUID
    @Binding var openRow: UUID?
    let onDelete: () -> Void
    let onTap: () -> Void
    @ViewBuilder let content: () -> Content

    /// 滑开后露出的操作区宽度；按钮 56 + 右侧 10 + 与卡片之间 10。
    private let actionWidth: CGFloat = 76
    private let horizontalSlop: CGFloat = 28

    @State private var offset: CGFloat = 0
    @State private var dragAxis: DragAxis?
    @State private var dragStartOffset: CGFloat = 0

    private enum DragAxis {
        case horizontal
        case vertical
    }

    init(
        id: UUID,
        openRow: Binding<UUID?>,
        onDelete: @escaping () -> Void,
        onTap: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.id = id
        self._openRow = openRow
        self.onDelete = onDelete
        self.onTap = onTap
        self.content = content
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            deleteButton
            content()
                .contentShape(Rectangle())
                .onTapGesture {
                    // 滑开时点行内容先收回，不误触播放。
                    if offset != 0 {
                        openRow = nil
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { offset = 0 }
                    } else {
                        onTap()
                    }
                }
                .offset(x: offset)
                .simultaneousGesture(dragGesture)
        }
        .clipped()
        .onChange(of: openRow) { newValue in
            // 别的行走开了，这一行收回。绝不在删除按钮回调里触发。
            guard newValue != id, offset != 0 else { return }
            withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                offset = 0
            }
        }
    }

    private var deleteButton: some View {
        Button(action: onDelete) {
            Image(systemName: "trash")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(
                    Circle().fill(Color(red: 1.0, green: 0.231, blue: 0.188))
                )
        }
        .buttonStyle(.plain)
        .padding(.trailing, 10)
        .accessibilityLabel(L("删除"))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: horizontalSlop, coordinateSpace: .local)
            .onChanged { value in
                if dragAxis == nil {
                    let dx = abs(value.translation.width)
                    let dy = abs(value.translation.height)
                    guard max(dx, dy) >= horizontalSlop else { return }
                    dragAxis = dx > dy ? .horizontal : .vertical
                    if dragAxis == .horizontal {
                        dragStartOffset = offset
                        if openRow != id { openRow = id }
                    }
                }

                // 纵向手势留给 List 自己滚，行不参与。
                guard dragAxis == .horizontal else { return }
                offset = min(0, max(-actionWidth - 20, dragStartOffset + value.translation.width))
            }
            .onEnded { value in
                defer { dragAxis = nil }
                guard dragAxis == .horizontal else { return }
                let projected = offset + value.predictedEndTranslation.width * 0.25
                let shouldOpen = projected < -actionWidth / 2
                if shouldOpen {
                    openRow = id
                } else if openRow == id {
                    openRow = nil
                }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    offset = shouldOpen ? -actionWidth : 0
                }
            }
    }
}
