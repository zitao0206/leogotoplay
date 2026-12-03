import AppKit
import CoreGraphics
import SwiftUI

struct MacTimelineDropDelegate: DropDelegate {
    let onPayload: (String, CGFloat) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: ["public.text"])
    }

    func performDrop(info: DropInfo) -> Bool {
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
