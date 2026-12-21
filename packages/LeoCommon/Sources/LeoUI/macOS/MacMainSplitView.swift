#if os(macOS)
import SwiftUI

/// 系统管理分栏宽度和工具栏折叠按钮。内容区和侧栏各自决定滚动范围。
public struct MacMainSplitView<Sidebar: View, Detail: View>: View {
    private let name: String
    private let canvas: Color
    private let sidebar: Sidebar
    private let detail: Detail

    public init(
        _ name: String, canvas: Color,
        @ViewBuilder sidebar: () -> Sidebar,
        @ViewBuilder detail: () -> Detail
    ) {
        self.name = name
        self.canvas = canvas
        self.sidebar = sidebar()
        self.detail = detail()
    }

    public var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 18) {
                Text(name)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                sidebar
            }
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .scrollContentBackground(.hidden)
            .navigationSplitViewColumnWidth(min: 180, ideal: 208, max: 260)
            .background(canvas)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(canvas)
        }
    }
}
#endif
