# LeoCore / macOS

只放 **所有 Leo macOS App 通用、iOS 不需要** 的实现，例如 AppKit 窗口/面板桥接、菜单栏行为、macOS 专属文件能力等。

规则：

- 每个 Swift 文件整体包在 `#if os(macOS)` / `#endif` 里，保证 iOS 构建不会读到这里。
- 不出现某个具体 App 的商品 ID、Bundle ID、目录名或业务文案；只服务一个 App 的代码仍放在对应的 Kit。
- 能被 iOS 和 macOS 同时使用的代码必须放到 `Shared/`，不要留在本目录。
