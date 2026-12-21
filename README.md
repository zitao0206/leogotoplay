# LeogotoPlay

LeogotoPlay is the umbrella shell for the Leo family of cross-platform products. It currently includes three apps, with shared Swift packages behind them.

- **LeoCool** — a cross-platform video toolkit for iOS and macOS. It covers local video library management, playback, timeline trimming, basic editing, and export.
- **LeoDrop** — a local network transfer app for iOS and macOS. Pair nearby devices to send files, photos, videos, and text.
- **LeoMemo** — a native macOS spaced-repetition app with local notebooks, review sessions, custom schedules and optional AI hints.

## Open in Xcode

| Workspace | App schemes |
| --- | --- |
| `apps/LeoCool/LeoCool.xcworkspace` | `LeoCool-iOS`, `LeoCool-MacOS` |
| `apps/LeoDrop/LeoDrop.xcworkspace` | `LeoDrop-iOS`, `LeoDrop-MacOS` |
| `apps/LeoMemo/LeoMemo.xcworkspace` | `LeoMemo-MacOS` |
| `apps/LeogotoPlay.xcworkspace` | All five app schemes |

Each workspace references the existing projects and their local Swift packages. Run `python3 scripts/generate_xcodeproj.py --workspaces-only` to regenerate the workspaces without rewriting any projects.

## Shared Swift package

[`LeoCommon`](packages/LeoCommon/Package.swift) provides two libraries. All three product kits use `LeoCore` for shared logic. The five app targets link `LeoUI` for reusable SwiftUI components, including the language picker. `LeoUI` depends on `LeoCore`.


## LeoMemo

Open [LeoMemo.xcworkspace](apps/LeoMemo/LeoMemo.xcworkspace) and run `LeoMemo-MacOS` on macOS 13 or later. Regenerate this project with `python3 scripts/generate_xcodeproj.py --memo-only` after adding or removing app source files.

- `LeogotoMemoKit` owns study plans, scheduling, notebooks, persistence and the tutoring prompt. `LeoAgent` handles the HTTPS chat interface. Offline study needs no account or key.
- A new library starts with five due cards, six new cards and four mastered cards. Press Space to reveal a translation and 1, 2 or 3 to grade. Use ⌘1 through ⌘4 to navigate.
- Run `swift test --package-path packages/LeogotoMemoKit`, `swift test --package-path packages/LeoAgent`, `swift test --package-path packages/LeoCommon` and `python3 scripts/test_localization.py`.
