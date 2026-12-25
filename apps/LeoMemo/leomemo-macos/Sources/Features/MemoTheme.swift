import SwiftUI
import LeoUI
import LeogotoMemoKit

enum MemoTheme {
    static let canvas = Color(red: 0.089, green: 0.089, blue: 0.10)
    static let surface = Color(red: 0.127, green: 0.132, blue: 0.15)
    static let popover = Color(red: 0.11, green: 0.113, blue: 0.128)
    static let accent = Color(red: 0.95, green: 0.405, blue: 0.289)
    static let linkAccent = Color(red: 1.0, green: 0.53, blue: 0.38)
    static let line = Color.white.opacity(0.075)
}

extension View {
    func memoPanel(_ radius: CGFloat = 14) -> some View {
        background(MemoTheme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(MemoTheme.line))
    }
    func primaryAction() -> some View {
        buttonStyle(MemoActionStyle())
    }
    func memoBadge(_ color: Color) -> some View {
        font(.caption.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
    func memoPopoverPanel(_ radius: CGFloat = 12) -> some View {
        background(MemoTheme.popover, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(MemoTheme.line))
    }
}

struct MemoActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.white).padding(.horizontal, 16).frame(minHeight: 35)
            .background(MemoTheme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
    }
}

extension MemoCard.Kind {
    var label: String {
        switch self {
        case .word: return T("单词")
        case .sentence: return T("句子")
        case .paragraph: return T("段落")
        }
    }
    var color: Color {
        switch self {
        case .word: return Color(red: 0.57, green: 0.61, blue: 1)
        case .sentence: return .green
        case .paragraph: return .orange
        }
    }
}

extension Recall {
    var label: String {
        switch self {
        case .missed: return T("不认识")
        case .unsure: return T("模糊")
        case .known: return T("认识")
        }
    }
    var color: Color {
        switch self {
        case .missed: return .red
        case .unsure: return .orange
        case .known: return .green
        }
    }
}

struct SheetHeader: View {
    let title: String
    @Environment(\.dismiss) private var dismiss
    let onClose: (() -> Void)?
    init(_ title: String, onClose: (() -> Void)? = nil) {
        self.title = title
        self.onClose = onClose
    }
    var body: some View {
        HStack {
            Text(title).font(.title2.bold())
            Spacer()
            Button {
                if let onClose { onClose() } else { dismiss() }
            } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .keyboardShortcut(.cancelAction).help(T("关闭"))
        }
    }
}
