import AppKit
import PhotosUI
import SwiftUI
import LeogotoPlayCore

struct MacAccentToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.20 : 0.12))
            )
            .contentShape(Capsule(style: .continuous))
    }
}
