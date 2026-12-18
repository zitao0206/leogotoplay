# LeoCore / iOS

只放 **所有 Leo iOS App 通用、macOS 不需要** 的实现，例如 UIKit 触感、分享桥接、iOS 专属权限弹窗等。

典型候选：

- General：语言选择器、语言偏好 Store、本地缓存行/清理面板。
- Support：隐私政策/用户协议阅读页、评分请求、版本与检查更新行、关于页。
- 设置页可复用的 Section/Card/Row 容器（前提是各 App 共用同一套视觉）。

规则：

- 每个 Swift 文件整体包在 `#if os(iOS)` / `#endif` 里，保证 macOS 构建不会读到这里。
- 不出现某个具体 App 的商品 ID、Bundle ID、目录名或业务文案；只服务一个 App 的代码仍放在对应的 Kit。
- 能被 iOS 和 macOS 同时使用的代码必须放到 `Shared/`，不要留在本目录。例如缓存目录枚举与大小计算、`SupportConfiguration` 这类纯模型应进 `Shared/`，本目录只放 SwiftUI/UIKit 表现层。
- 视觉主题不要硬编码。颜色、圆角、行高通过配置或环境值由 App 注入，避免 LeoCore 绑定 LeoCool 或 LeoDrop 的主题。
- 法务正文、翻译词表、App Store 数字 ID、评分/更新跳转地址由 App 侧配置传入；LeoCore 不内置任何 App 的具体文案。
