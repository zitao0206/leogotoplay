# Leo 家族架构说明

## 三个产品、五个 App Target、五个 Swift Package

| 本地 Package | 可导入的模块 | 职责 | 依赖的公共模块 |
| --- | --- | --- | --- |
| `packages/LeoCommon` | `LeoCore` | 语言偏好与取词、日期和文本工具、Keychain、订阅和可配置的打赏逻辑 | 无 |
| `packages/LeoCommon` | `LeoUI` | 可复用的 SwiftUI 视图，包含跨平台语言选择器及 macOS 主窗口样式、侧栏按钮和设置页容器 | `LeoCore` |
| `packages/LeogotoCoolKit` | `LeogotoCoolKit` | 视频库、导入导出、缩略图、账号等 LeoCool 业务 | `LeoCore` |
| `packages/LeogotoDropKit` | `LeogotoDropKit` | 素材索引、设备配对、局域网传输等 LeoDrop 业务 | `LeoCore` |
| `packages/LeogotoMemoKit` | `LeogotoMemoKit` | 素材本、排期、持久化、提示词 | `LeoCore`、`LeoAgent` |
| `packages/LeoAgent` | `LeoAgent` | 可注入的文本模型接口和兼容 Chat Completions 的 HTTPS 客户端 | 无 |

`LeoCommon` 提供 `LeoCore` 和 `LeoUI`。三个业务 Kit 只从公共包引入 `LeoCore`。LeoCool 和 LeoDrop 沿用原有的类型导出方式。LeoMemo 的 macOS Target 显式依赖自己的业务 Kit、`LeoCore`、`LeoUI` 和 `LeoAgent`。

`Sources/LeoCore` 和 `Sources/LeoUI` 都按 `Shared/`、`iOS/`、`macOS/` 组织。平台专属 Swift 文件整体使用 `#if os(iOS)` 或 `#if os(macOS)`。产品专属的商品 ID、Bundle ID、目录名和业务文案保留在各自产品中。

### 通用设置的边界

| 功能 | `LeoCore` | `LeoUI` | App |
| --- | --- | --- | --- |
| 语言设置（已拆分） | `AppLanguage`、语言目录、`InterfaceLanguageStore` 与偏好存储 | 语言列表、搜索与选择面板 | 偏好键、翻译词表、文案和主题 |
| 本地缓存 | — | 显示用量、清理按钮 | LeoMemo 管理内存中的 AI 提示，LeoCool 管理缩略图 |
| 支持与关于 | 可配置的 StoreKit 打赏逻辑 | 通用设置行与动作回调 | 商品 ID、法务正文、评分和更新地址 |

### macOS 窗口与导航

- `MacMainWindowChrome` 统一透明标题栏，保留系统关闭行为。LeoCool 与 LeoDrop 使用 `MacPalette` 的窗口和卡片底色。App 定义场景、尺寸和工具栏，辅助窗口独立配置。
- `MacSidebarButton` 负责图标、标题和选中样式。App 持有路由和选择状态，三个产品共用 `MacMainSplitView` 的系统分栏、标题、折叠按钮和宽度范围。LeoDrop 在侧栏中嵌入设备树。
- `MacSettingsPage` 提供滚动、间距和背景。App 通过 `ViewBuilder` 组合业务卡片，管理数据、弹窗与生命周期。

## 分层

```
SwiftUI Views (Features)
        ↓ 只读状态、调用方法
Stores (ObservableObject, @MainActor)     ← Core
        ↓
Services (文件 / 媒体 / 导出 / 账号)      ← Core
        ↓
AVFoundation · Photos · CryptoKit · Keychain · FileManager
```

- **View 层**不做文件 IO、不直接操作 `AVAsset`，只负责交互和展示。
- **Store 层**持有内存状态并负责持久化，所有 UI 变更都在 `@MainActor` 上落地。Core 里用 `Combine`（`@Published`）而非 SwiftUI 的 `withAnimation`，两端订阅方式一致。
- **Service 层**是无状态工具箱（除 `LocalAuthService` 是 actor，串行化账号读写）。

## 三大功能的调用链

两端流程一致，差异只在「选片入口」和「画面承载」两处。

### 1. 导入与管理

```
iOS  PhotosPicker / fileImporter
macOS NSOpenPanel / PhotosPicker
        → VideoImporter.prepare(...)       // 复制到 tmp
        → LibraryStore.importVideo(...)    // 复制到 Media、读时长、生成封面
        → library.json 持久化
```

- `VideoImporter` 暴露 `MovieTransferable`，两端复用同一套导入逻辑；安全作用域 URL 由各端的选片层处理。
- 视频物理文件不重命名用户可见标题，标题只是元数据，避免重名和特殊字符问题。
- 删除文件夹时有两种语义：视频一并删除，或视频回到「未分类」。
- App 启动 load 时会校验文件是否存在，清理失效记录。

### 2. 播放

```
iOS  VideoPlayerView → PlayerViewModel → AVPlayer + VideoLayerView(AVPlayerLayer)
macOS MacPlayerView  → 自绘控制条    → AVPlayer + MacPlayerSurface(AVPlayerLayer)
```

- 画面统一用 `AVPlayerLayer` 承载，控件由 SwiftUI 自己画。
- **macOS 不要用 AVKit 的 SwiftUI `VideoPlayer`**：在 macOS 14 + ad-hoc 签名应用上会在打开即崩（`_AVKit_SwiftUI` → `getSuperclassMetadata`）。`AVPlayerView`（NSViewRepresentable）同样不稳，已改为自绘 `AVPlayerLayer` + 纯 AVFoundation。iOS 侧仍可用 AVKit，不受影响。
- 30fps 周期观察者驱动进度；`AVPlayerItemDidPlayToEndTime` 处理播放结束与循环。
- 倍速通过 `AVPlayer.rate` 控制，暂停时不改 rate。

### 3. 剪辑 + 导出

```
iOS  VideoEditorView → EditorViewModel
macOS MacEditorView → MacEditorModel
   ├─ 预览播放（限制在裁剪区间内循环）
   ├─ TrimRangeSlider / MacTrimSlider（左右手柄 → trimStart / trimEnd）
   └─ export()
        → VideoExporter.export(...)        // AVMutableComposition + AVAssetExportSession
        → VideoExporter.saveToAlbum(...)   // PHPhotoLibrary addOnly
        → VideoExporter.moveExport(...)    // macOS 另有「导出并另存为…」走 NSSavePanel
        → 或 LibraryStore.importExport(...)
```

- 裁剪用「区间」而不是打点，`minTrimGap` 保证至少 0.1–0.2 秒。
- 静音通过不插入音频轨道实现，不依赖 `AVAudioMix`，导出结果更可预期。
- 导出有进度回调（200ms 轮询 `session.progress`），UI 显示百分比。
- 胶片条帧由 Core 的 `ThumbnailService.generateFrames` 出 `[CGImage]`，iOS 转 `UIImage`、macOS 转 `NSImage`，Core 不认识平台图像类型。

### 4. 账号

```
LoginView → AuthStore → AuthServicing
                         └─ LocalAuthService（actor）
                               ├─ accounts.json（加盐 SHA256）
                               └─ 返回 AuthSession
AuthStore → Keychain（保存 token + 用户信息）
```

- `AuthServicing` 是替换后端的唯一入口：

```swift
protocol AuthServicing {
    func register(nickname: String, email: String, password: String) async throws -> AuthSession
    func login(email: String, password: String) async throws -> AuthSession
    func logout(token: String) async
}
```

- 生产环境应删除 `LocalAuthService`，并让 `AuthStore` 持有带 401 刷新逻辑的客户端。

## 导航配置

iOS：`AppConfig.current.tabs` 决定 Tab 的顺序与数量。

```swift
var tabs: [Tab] = [.cut, .list, .mine]
```

`RootTabView` 用 `ForEach(config.tabs)` 渲染，新增 Tab 只需在 `AppConfig.Tab` 加 case 并在 `tabContent` 里给出页面。Deep link（`leogotoplay://<tab>`）同样基于这份配置做校验。

macOS：`MacSection`（`cut / library / mine`）驱动 `NavigationSplitView` 侧栏，新增页面加 case + `destination` 即可；两者是各自平台的导航习惯，不强行共用一套。

## LeoMemo 的数据和依赖

- `MemoRepository` 将资料库原子写入应用沙盒内的 `Application Support/LeoMemo/library.json`。首次启动生成示例，解码失败时停止写入，保护原文件。素材源通过只读书签关联，仅在选择文件后读取正文。
- 标准方案按首次学习后的第 1、2、4、7、15、30 天安排。到期和新学分别计数。学习时先呈现到期条目，再补当日剩余新条目。毕业后保留原素材本 ID，以便切换归档或重新学习。
- `MemoCoach` 通过 `TextAgent` 请求记忆提示，仅传当前卡片原文的前 4,000 个字符。连接测试发送固定的短请求。Keychain 按服务保存密钥和模型配置，编辑 Base URL 时不会沿用其他地址的密钥。
- 语言选择器仅提供有完整翻译的简体中文、英语、德语、法语、西班牙语和跟随系统。学习素材保留原始内容。
- 发布前核对 Bundle ID `com.leogotomemo.app`、五个消耗型商品 `com.leogotomemo.tip.1` 至 `com.leogotomemo.tip.5`、联系邮箱和法务文案。开发版无可用商品时禁用购买。

## 产品工作区与工程生成

LeoMemo 独立工作区为 `apps/LeoMemo/LeoMemo.xcworkspace`，只包含 macOS 工程。运行 `python3 scripts/generate_xcodeproj.py --memo-only` 更新此工程及工作区引用。


日常开发打开 `apps/LeoCool/LeoCool.xcworkspace` 或 `apps/LeoDrop/LeoDrop.xcworkspace`，各自包含该产品的 iOS 和 macOS 工程。跨产品联调时打开 `apps/LeogotoPlay.xcworkspace`。各工作区共用本地 Swift Package。修改 `LeoCommon` 中的模块后，需要验证依赖该模块的产品。

- 只更新工作区时运行 `python3 scripts/generate_xcodeproj.py --workspaces-only`。新增产品时在脚本的 `PRODUCT_PROJECTS` 中登记相对于产品目录的工程路径。
- LeoCool 的 App 源码文件增删或改名后，运行 `python3 scripts/generate_xcodeproj.py` 重新生成 LeoCool 和 LeoMemo 工程、共享 Scheme 和所有工作区。
- LeoDrop 的两个工程由 Xcode 手工维护。脚本只在工作区中引用它们。
- 本地包的引用有三个字段必须成组出现：`PBXProject.packageReferences` 里的 `XCLocalSwiftPackageReference`、target 的 `packageProductDependencies`、以及 `XCSwiftPackageProductDependency` 里的 `package = <本地包引用 id>`。少最后一个字段时命令行 `xcodebuild` 仍能构建，但 Xcode 会报 `Missing package product`。
- `.xcstrings` 的文件类型必须写成 `text.json.xcstrings`，否则 Xcode 只会把原始 JSON 拷进 App，不会编译成各语言的 `Localizable.strings`。
- 以后若要换成 XcodeGen / Tuist，把脚本里的 `project.yml` / `Project.swift` 描述迁移过去即可。

## 并发与线程

- 时长读取、缩略图生成、胶片帧生成都放到 `Task.detached(priority: .utility)`，避免阻塞主线程。
- `AVPlayer` 周期观察者回调统一转成 `Task { @MainActor ... }`，保证状态更新在主线程。
- 持久化写入有 120ms 防抖，避免连续操作（如批量移动）频繁写盘。

## 已知约束

- macOS 端当前是 ad-hoc 签名、无沙盒、无 entitlements，仅适合本机开发运行；分发需要 Developer ID + 公证，并补 `com.apple.security.files.user-selected.read-write` 等权限。
- macOS 不要在同一个数据目录下同时跑多个实例（`open -n`）：两端都写同一份 `library.json`，会出现素材重复与状态互相覆盖。调试完记得退出旧实例。
- macOS target 目前没有 asset catalog，AppIcon 走默认图标。

## 可预见的下一步

1. **剪辑能力**：滤镜（`CIFilter` + `AVVideoComposition`）、转场、文字/贴纸、多片段拼接入 `AVMutableComposition`。
2. **素材库**：批量选择、回收站（软删除）、iCloud 备份、导入进度任务队列。
3. **账号**：接真实后端、刷新 token、账号与素材库的云同步/多端合并策略。
4. **macOS 桌面化**：拖拽导入、菜单栏快捷操作、多窗口编辑、Quick Look 预览。
5. **性能**：缩略图列表骨架屏、预热下一页缩略图、长列表分页（大量视频时）。
6. **测试**：`LibraryStore` / `VideoExporter` 的单元测试，编辑流程的 UI 测试。
