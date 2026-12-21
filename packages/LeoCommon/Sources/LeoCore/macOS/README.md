# LeoCore / macOS

本目录放跨产品复用的 macOS 专属逻辑，例如语言偏好的观察入口 `InterfaceLanguageStore`。每个 Swift 文件整体使用 `#if os(macOS)` 和 `#endif` 包裹。

- 两端共用的逻辑放在 `Sources/LeoCore/Shared/`。
- macOS 专属的通用视图放在 `Sources/LeoUI/macOS/`，例如 `InterfaceLanguageSheet`。
- 产品自己的配置、文案和主题由 App 提供。业务逻辑保留在对应的业务 Kit。
