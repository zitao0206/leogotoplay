import AppKit
import CoreGraphics
import SwiftUI

struct MacTimelineDropDelegate: DropDelegate {
    let onPayload: (String, CGFloat) -> Void
    /// 可选：拖放进 / 出时回写「现在是不是悬在落点上」，用来画提示描边
    var isTargeted: Binding<Bool>? = nil

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: ["public.text"])
    }

    func dropEntered(info: DropInfo) {
        isTargeted?.wrappedValue = true
    }

    func dropExited(info: DropInfo) {
        isTargeted?.wrappedValue = false
    }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted?.wrappedValue = false
        let location = info.location
        let providers = info.itemProviders(for: ["public.text"])
        guard !providers.isEmpty else { return false }
        for provider in providers {
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = object as? NSString else { return }
                let text = payload as String
                Task { @MainActor in
                    onPayload(text, location.x)
                }
            }
        }
        return true
    }
}
