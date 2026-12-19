import SwiftUI
import UIKit

/// 多行输入框。
///
/// SwiftUI 的 `TextEditor` 在 sheet 里设置 `@FocusState` 常常抢不到第一响应者，
/// 键盘不弹；这里直接包一层 `UITextView`，出现时自己 `becomeFirstResponder`。
struct DropTextEditor: UIViewRepresentable {
    @Binding var text: String
    var focusOnAppear = true

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.font = .systemFont(ofSize: 15)
        view.textColor = UIColor(Color.dropInk)
        view.tintColor = UIColor(Color.dropAccent)
        view.keyboardDismissMode = .interactive
        view.delegate = context.coordinator
        view.isScrollEnabled = true
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
        guard focusOnAppear, !context.coordinator.requestedFocus else { return }
        context.coordinator.requestedFocus = true
        // 等 sheet 的呈现动画走完，否则 becomeFirstResponder 会被系统丢掉。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak view] in
            view?.becomeFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        private let parent: DropTextEditor
        var requestedFocus = false

        init(_ parent: DropTextEditor) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
        }
    }
}
