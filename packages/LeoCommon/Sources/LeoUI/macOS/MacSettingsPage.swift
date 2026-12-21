#if os(macOS)
import SwiftUI

public struct MacSettingsPage<Content: View>: View {
    private let canvas: Color
    private let padding: CGFloat
    private let content: Content

    public init(canvas: Color, padding: CGFloat = 24, @ViewBuilder content: () -> Content) {
        self.canvas = canvas
        self.padding = padding
        self.content = content()
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(canvas)
    }
}
#endif
