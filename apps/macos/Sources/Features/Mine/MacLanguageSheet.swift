import SwiftUI

/// V6.1：macOS 界面语言选择页（列表式，英文最上、中文最下）
struct MacLanguageSheet: View {
    @ObservedObject var language: MacLanguageStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(T("界面语言")).font(.headline)
                Spacer()
                Button(T("完成")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)

            VStack(spacing: 0) {
                ForEach(Array(MacLanguage.selectionOrder.enumerated()), id: \.element) { index, option in
                    if index > 0 {
                        Divider().padding(.leading, 14)
                    }
                    Button {
                        language.set(option)
                    } label: {
                        HStack(spacing: 8) {
                            Text(option.label)
                                .font(.callout)
                            Spacer()
                            if language.current == option {
                                Image(systemName: "checkmark")
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(MacTheme.accent)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.secondary.opacity(0.15), lineWidth: 1)
            )

            Text(T("切换后整个 App 立即生效，语言会记在本机。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 10)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .frame(width: 380, height: 292)
        .background(MacTheme.canvas)
    }
}
