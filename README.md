# LeogotoPlay

LeogotoPlay is the umbrella shell for the Leo family of cross-platform products. It currently includes two apps, with shared Swift packages behind them.

- **LeoCool** — a cross-platform video toolkit for iOS and macOS. It covers local video library management, playback, timeline trimming, basic editing, and export.
- **LeoDrop** — a local network transfer app for iOS and macOS. Pair nearby devices to send files, photos, videos, and text.

## Open in Xcode

| Workspace | App schemes |
| --- | --- |
| `apps/LeoCool/LeoCool.xcworkspace` | `LeoCool-iOS`, `LeoCool-MacOS` |
| `apps/LeoDrop/LeoDrop.xcworkspace` | `LeoDrop-iOS`, `LeoDrop-MacOS` |
| `apps/LeogotoPlay.xcworkspace` | All four app schemes |

Each workspace references the existing projects and their local Swift packages. Run `python3 scripts/generate_xcodeproj.py --workspaces-only` to regenerate the workspaces without rewriting any projects.

## Shared Swift package

[`LeoCommon`](packages/LeoCommon/Package.swift) provides two libraries. Both product kits use `LeoCore` for shared logic. The four app targets link `LeoUI` for reusable SwiftUI components, including the language picker. `LeoUI` depends on `LeoCore`.
