# LeogotoPlay

`LeogotoPlay` 是一个视频工具 App 的双端工程：**iOS 版 + macOS 版**，共用一层端无关的 `LeogotoPlayCore`（Swift Package）。

两边都是同一套产品能力：

1. **视频库管理**：根目录直接导入 / 展示视频（与文件夹同一套列表 cell，含缩略图、名称.mp4、大小、添加日期、时长）→ 文件夹收纳（V1.0.3 支持多级子文件夹，V1.0.4 固定列表视图）→ 搜索 / 排序 / 移动 / 重命名 / 删除
2. **播放器**：进度拖动、倍速、循环、画面填充
3. **基础剪辑**：相簿 / 视频库视频 → 裁剪（时间轴双手柄）、静音 → 存回相簿或存入视频库，也可导出到用户指定的位置
4. **账号体系**：登录 / 注册 / 登录态持久化（本地演示实现，接口已抽象，方便接后端）

iOS 首页是 `Cut / List / Mine` 三个 Tab，结构由 `AppConfig` 驱动，可增删改序；macOS 用侧栏对应同样三个入口。

### Mac-V1.0 · 整体页面结构

- 首页沿用 `NavigationSplitView` 侧栏 + 主区域，两侧分工不变，只把三个入口统一成 iOS 的命名：`Cut` / `List` / `Mine`，中文名（剪辑台 / 视频库 / 我的）降为副标题，默认仍落在 `List`。Debug 的 `-startSection cut|library|mine` 深链照旧可用。
- 侧栏底部原来显示当前账号（`AuthStore.displayName`），属于「登录状态」，本次整块去掉，只留一行视频库统计「N 个视频 · 占用空间」；`MacRootView` 不再需要 `AuthStore` 环境对象。
- `Mine` 页里的账号卡（登录 / 注册 / 退出登录）原样保留，账号能力没动，只是不把登录状态摊在首页。
- 顺手把 `MacEditorView` 里 `Button("重置区间", action: model.resetTrim)` 的告警（`@MainActor` 方法转 `() -> Void` 丢隔离）改成闭包调用，macOS 目标 clean build 0 warning。

### Mac-V2.0 · Cut 页

- 整体走深色：App 启动时把外观设成 `.darkAqua`，页面底色 `#0F0F11`、卡片 `#1A1B20`（`MacTheme.canvas / surface / inkGradient`），强调色沿用 #FF5C3D 的暖红，Cut 页顶部再加一层右上角发散的暖红辉光，和 App 主视觉一致。List / Mine 也跟着变深色，不再出现「侧栏浅、内容黑」的割裂。
- 首页三段式：① 热门工具（2×4 网格：一键提取人脸 / 一键人脸打码 / 一键视频增强 / 一键提取文字，入口先摆齐，点了提示「macOS 端开发中」，能力后续接）；② 「开始编辑」整条卡（左侧加号 + 「开始编辑 / 添加一个本地视频，进入剪辑台」，宽度与上方工具卡对齐，右侧单独一格「视频库」可直接挑已导入的视频），点开始编辑走 `NSOpenPanel` 选本地视频 → 导入视频库 → 直接弹剪辑窗口；③ 最近编辑（横向卡片，按 `modifiedAt` 取最近 8 个）。
- 新增 macOS 剪辑草稿（`MacEditorDraft` / `MacEditorDraftStore`，存 UserDefaults）：打开剪辑页离开时把裁剪区间和静音状态写进去，再次从「最近编辑」点同一个视频直接回到上次的起点 / 终点；卡片左上角打「草稿」角标，时长显示草稿的成片时长，副标题是「草稿 · 几小时前」；没有草稿的卡片标「未编辑 · 文件大小」。右键可继续编辑 / 删除，删除会连同视频库文件、缩略图和草稿一起清掉。
- 原「从相册选片」入口从 Cut 页移除（V2.0 只按本地视频 + 视频库两条主线走），相簿相关代码（`PhotosPicker` 绑定、`importPhoto`）一并删掉。
- 调试钩子：`-startSection cut` 直达 Cut，`-autoOpenFirstVideo YES` 延迟 1s 打开最近一个视频的剪辑窗口（用来验草稿还原）。

### Mac-V2.1 · 剪辑页改整页

- 剪辑从 sheet 改成整页：Cut 页用 `MacCutRoute`（home / editor）切换，剪辑页左上角「‹ 剪辑台」返回。点「开始编辑」进空剪辑页，点「最近编辑」卡片直接进剪辑页并载入该视频 + 还原草稿（裁剪区间、静音）。
- 剪辑页按剪映专业版的骨架分左右两栏：左栏宽 340，上半是视频列表（视频库全部视频，缩略图 + 标题 + 时长，当前载入的高亮），下半是编辑区 + 时间轴（胶片条双柄裁剪、播放头、播放键、静音开关、存入视频库 / 保存到照片）；右栏是播放器（黑底画布 + 底部时间码 / 播放键 / 回到开头）。
- 编辑器 `MacEditorModel` 的 `source` 改成可选，新增 `open(_:)` 支持页面内换素材；载入时按 `libraryVideoID` 找草稿还原现场，离开页面（返回或关窗）写回草稿。
- 顺手把 `MacLibraryView` 的 body 拆成 `decorated` + `content` 两个子视图：原来那一大坨修饰器把类型推断压超时，报 `unable to type-check this expression in reasonable time`，拆完编译恢复正常。

### Mac-V2.2 · 剪映式时间轴

- 「开始编辑」改成居中一条（加号 + 文字居中，宽度与热门工具卡对齐），点了进空剪辑页；Cut 页彻底去掉「视频库」入口、`MacSourcePickerSheet`、`startFromLocalFile`、`isImporting` 等从视频库挑片 / 选本地文件的旧逻辑，导入只剩剪辑页内的「添加视频」。
- 剪辑页按剪映专业版布局：左栏 = 视频列表（一行一个，末尾固定「＋ 添加视频」）+ 编辑区；右栏 = 播放器，导出按钮挪到播放器右上角。
- 载入改成拖放：列表行 `onDrag` 传 `UUID`，编辑区空态是虚线框，拖进来才 `open`，否则只提示「拖动即载入」。
- 编辑模型从「单区间 trimStart/trimEnd」升级为多片段：`MacClip` + `MacEditorDraft`（旧草稿的 `trimStart/trimEnd` 自动迁移成一个片段，编码只写新字段）。预览用 `AVMutableComposition` 逐片段拼视频/音频轨，播放头按「成片时间」映射回片段 + 源时间。
- 时间轴上方工具：撤销（栈深 20）、重置、分割、向左分割、向右分割、缩小、放大（`pixelsPerSecond` 24–320）。`MacTimelineView` 按每秒像素铺片段块、画白色播放头，点击或拖动即 seek。
- 导出走 core 的多片段接口（`VideoExporter.export(sourceURL:clips:quality:progressHandler:)`），清晰度可选最高质量 / 1080p / 720p，可勾静音、可存入视频库。

### Mac-V2.3 · 剪辑独立开窗

- 进剪辑一律新开一个独立窗口（`MacEditorWindowManager`）：从 Cut 首页「开始编辑」「最近编辑」卡片、以及视频库的行编辑进入，都在新窗口里剪，主窗口保持原样；同一条素材已经有窗口在剪时直接把那个窗口提前，草稿现场不丢。窗口标题是「剪辑 · 视频名」，关窗后通知 Cut 首页刷新草稿角标。
- 剪辑页左右比例改成 64 : 36（左侧素材墙 + 时间轴，右侧播放器），窗口最小 1040×660，与剪映专业版的骨架一致。
- 左侧素材区参考剪映的素材面板：顶部「导入」按钮 + 总数，下面「全部」标题与自适应卡片墙（缩略图铺满卡片、时长压在右上角、文件名在卡片下方），末尾固定一张虚线「添加视频」卡；拖动卡片到编辑区才载入。

### Mac-V2.4 · 时间轴胶片与选中框

- 工具栏「分割」右侧新增「删除」，删掉播放头所在的那一段（最后一段不给删，会提示至少要保留一个片段），可撤销。
- 时间轴每段铺满逐帧缩略图：`ThumbnailService.generateFramesStreaming` 按源视频每秒取一帧、边解边填（上限 900 帧），缩放时间轴时一起跟着拉伸/压缩，还没解出来的格子是灰色底。
- 加入 App 同款选中框：播放头落进的段落画白色粗框，左右各一个白色夹持把手（中间一根深色竖条），段落左上角胶囊显示「片段 N · 时长」，播放头移动时选中框跟着走。

### Mac-V2.5 · 工具栏图标化

- 时间轴上方的工具条按参考图改成纯图标（去掉文字标签）：撤销、重置、分割、删除、向左分割、向右分割依次排开，缩小 / 放大单独靠右；悬停有一层淡底，中文名挪到 tooltip 里。
- 按钮状态跟着功能走：撤销没历史时、删除没有选中段时、缩放到头时自动变灰。

### Mac-V2.5.1 · 删掉时间轴下方的旧入口

- 时间轴下面的整块入口都去掉了：播放键 / 时间码 / 片段数 / 静音开关那一行，以及清晰度分段（最高质量 / 1080p / 720p）和「存入视频库」按钮，播放与时间码统一走右侧播放器，导出只留播放器右上角的「导出」。

### Mac-V2.6 · 时间轴居中 + 横向滑杆

- 时间轴从紧贴工具条下方挪到操作区竖直方向的中间：工具条仍在上，时间轴上下各留弹性空白。
- 时间轴下面加了一条横向滑杆（灰色槽 + 可拖动滑块），拖动即可左右滚动时间轴；滑块长度按「可视宽度 / 总宽度」计算，缩放到头时滑块会缩到最短。
- 工具条顺序按参考图调整成：撤销、重置、分割、向左分割、向右分割、删除、缩小、放大；删除按钮在选中片段时高亮（淡底 + 描边），没有选中时变灰不可点。

### Mac-V2.7 · 时间轴加高 + 滑杆贴底

- 时间轴轨道高度从 58 提到 87（1.5 倍），胶片帧、选中框把手、播放头一起放大；整条时间轴仍在操作区竖直居中。
- 横向滑杆挪到编辑面板最底部，紧贴底边（只留 2pt 内边距），不再跟在时间轴后面。
- 顺手修了胶片取帧：改用容差 0.05 秒的 `AVAssetImageGenerator`（core 那张无限容差接口对长 GOP 视频会把整条胶片都取成同一帧），现在每秒一帧都是真画面。

### Mac-V2.7.1 · 分割类图标换成参考图

- 分割 / 向左分割 / 向右分割 不再用 SF Symbols 的剪刀和箭头，改成自绘图标（`Canvas` 画的「括号 + 虚线」）：分割是两个相对的括号，向左分割是实线括号 + 右侧虚线（右半被裁掉），向右分割是左侧虚线 + 实线括号，和参考图一致。
- 时间轴两端各留 100pt 空白滑动距离（合计 200pt）：默认片段起点贴着左边（空白留给用户自己拖），往回能再滑 100pt 看到空白，滑到尾部还能再滑 100pt；滑杆的可视比例按「含空白的总宽」算，所以滑块会比之前略短。

### Mac-V2.7.2 · 六个工具图标按参考图重绘

- 撤销、重置、分割、向左分割、向右分割、删除六个图标全部改成 `Canvas` 自绘（`MacEditorGlyph` + `MacGlyphButton`），不再混用 SF Symbols：统一 26pt 设计栅格、方头粗线。
- 撤销 / 重置是一对镜像的半圆回转箭头（底部横线 → 半圆 → 顶部横线），末端只有一根斜向小刺，不再是 SF 那种双撇箭头；半圆用折线拼出来，避开 `Path.addArc` 在不同坐标系下的方向歧义。
- 分割是两个短脚括号 `][`，向左分割是「括号 + 右侧方块虚线」，向右分割是「左侧方块虚线 + 括号」；虚线=被裁掉的那一侧。
- 删除是满宽桶盖 + 中央小提手 + 近满宽方形桶身，比之前的 SF 垃圾桶更接近参考图那种方正的剪映风格。

### Mac-V2.7.5 · 刻度尺贴顶 + 正方形缩略图

- 时间轴刻度尺固定在编辑面板顶部（紧贴上方工具条），轨道在剩余空间居中后再整体上移 50pt，横向滑杆留在最底部。
- 胶片缩略图从「间隔 × 每秒像素」的矩形改成固定 `trackHeight × trackHeight` 的正方形（87pt），圆角 6pt。

### Mac-V2.7.6 · 缩略图密度重定义 + 手势平移

- 缩放状态从「每秒多少像素」改成「一张缩略图覆盖几秒」：默认 `60/16 = 3.75s`（每分钟 16 张），放大一档分母 ×1.5（`60/24`、`60/36`、`60/54`…）直到 `1/30s`（每秒 30 帧）为极限；缩小一档 `×2`（`60/8`、`60/4`），`60/4` 已是最小宽度。每秒像素始终等于 `87 / 间隔`，所以一张正方形正好占一个间隔的宽度，胶片严丝合缝。
- 编辑区可以不用按钮也能平移时间轴：轨道上方的空白带和轨道下方到滑杆之间的空白都支持鼠标拖拽（抓手光标），滚动轮 / 触控板横向滑动在时间轴范围内也能平移（`ScrollWheelPanReader` 只吞掉落在时间轴内的横向滚动，Shift + 竖向滚轮等价于横向）。
- 修掉胶片后段空白：槽位 key 用的是素材时间（片段入点 `clip.start`），而渲染窗口用的是时间轴时间，两者相差一个入点偏移，导致只画到「入点 + 可视长度」就停。现在 `MacTimelineView` 先把可视窗口按「片段在时间轴上的累加起点」映射回素材时间再决定渲染区间，模型补帧窗口也做同样映射。

### Mac-V2.7.7 · 缩略图密度按整段时长折算

- 缩略图间隔不再是固定秒数，而是「整段时长 t / 16」：默认进入就是 16 张、从第一帧起算，每 t/16 秒一张。
- 缩小一档间隔 ×2（t/8 共 8 张），再缩一档 ×2（t/4 共 4 张），t/4 已是时间轴最窄的一档，缩小按钮到这一档变灰。
- 放大一档按「当前档位 × 1.5」继续缩：t/(16·1.5)、t/(16·1.5²)、t/(16·1.5³)…，分母每档 ×1.5，一直走到 1/30s（每秒 30 帧）封顶，放大按钮到顶变灰。
- 整段除不尽时，最后一格的取帧时间夹到视频末帧（`assetDuration - 0.04`），尾部不会再留空槽位。
- 缩放状态从「绝对间隔」改成「档位 `zoomLevel`」，间隔由档位和当前整段时长实时算出来：裁完片段后密度自动按新时长重算，不会留着旧时长的间隔；间隔一变胶片缓存整块作废重建。

### iOS V6.7.19 · 全 App 黑色系，对齐 Mac

- 新增与 Mac 同一套的黑色 token：`Theme.canvas #0F0F11`、`surface #1A1B20`、`surfaceElevated #212228`、`inkStroke = white 0.07`；品牌橙 `#FF5C3D` 不变。
- App 启动固定 `.preferredColorScheme(.dark)`，导航栏 / Form / List 的 UIKit 底色统一改成 canvas；Tab 栏由半透明 material 改成实心 canvas + 发丝分隔线。
- Library / Cut / Me / 全部视频 / 文件夹 / 文字提取 / 人脸打码 / 人脸提取 / 分屏等页面：`systemGroupedBackground → canvas`，卡片 `secondarySystemGroupedBackground → surface`，填充块 `tertiarySystemFill / secondarySystemFill → surfaceElevated`，卡片描边统一 `inkStroke`。
- 剪辑页去掉 V6.7.4 的蓝 / 绿 / 红调试三段色：上段 `surface`、中段 `canvas`、底栏 `surfaceElevated` + 顶部发丝线；时间轴刻度、胶片、选中框、播放头层级和尺寸不变。
- Me 页订阅卡、设置分组、搜索框、导入浮层全部落在黑色系内；弹窗 / 共享表单跟随系统深色。
- Debug 构建 0 error / 0 warning；Cut、Library、Me、剪辑页、文字提取页均实机截图核对无浅色残留。
- 分割距离保护提示由「播放头太靠近分段边缘，挪一下再分割」改为「时间段太短，无法再继续分割」。

### iOS V6.7.18 · 分割自动选右 / 最后一段保护 / 胶片缓存

- 分割后默认选中右边新段：不管切之前有没有选中，切完都能直接点删除；指针仍然原地不动，不跳、不重建 composition。该行为按本轮交互要求覆盖 V6.7.15 的「未选中则切完不选」。
- 时间轴最少保留一段：新增 `canDeleteClip`，只剩一段时底栏删除键置灰；`deleteSelectedClip` / `deleteClip` 双重兜底，最后一段不会被删空。
- 胶片帧缓存：
  - 以源素材时间量化到 1/30s 为键，内存保留最近 320 帧；分割、撤销、删除、变速后同一时间点直接复用旧图。
  - `refreshFilmstrip` 不再先把整条数组清成 nil；先同步预热缓存命中帧，未命中的槽位保留上一版画面，再异步补新图，所以不会出现灰格闪一下。
  - 每次请求带 generation，连续撤销 / 删除时旧回调不会覆盖新胶片。
  - 放大 / 缩小只改时间轴比例，不触发胶片重载，缩略图保持原图。
- 实测：单段时删除键置灰；4s 处无选中分割 → 自动选中右段且删除键可用；删右段后剩左段 4.0s、指针 00:04 / 00:04、删除键再次置灰；撤销后恢复 4.0s + 4.0s、指针 00:04、右段选中，胶片全程连续无空白。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.17 · 边缘删除 / 指针贴边 / 时间轴滑动

- 删除不再依赖 `selectedClipID`：有选中删选中段；没有选中就按播放头位置删，交界处归右段（Mac `clipAt` 语义）。指针压在分割线或成片最右边缘时，删除仍然有效。
- `seek` 不再固定回退：播放头可以真正落在片段 / 成片的右边缘；只有 AVPlayer 的 seek 目标压到 `outputDuration - 0.001`，保住最后一帧。删到末尾时指针也贴新成片的右边缘，不再留 0.02s。
- 恢复时间轴横滑：
  - 空白带：轻点用高优先级 `SpatialTapGesture` 定位且不选中；横拖由 `simultaneousGesture` 平移，不会被根视图「点空白清选中」吃掉。
  - 轨道：轻点定位 / 选中；从指针帽 18pt 内起拖才是擦洗指针，其他位置横拖是平移时间轴。
  - 刻度尺：保留原来的轻点定位 / 拖动平移。
- 实测：4s 分割线处无选中点删除，删掉右侧、剩下左段 4.0s，指针 00:04 / 00:04 贴右边缘；点轨道最右端，指针 00:08 / 00:08 贴右边缘并选中整段；3 倍缩放下拖轨道，刻度从 0.0–2.0 平移到 1.5–3.5，随后轻点轨道仍能定位并选中。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.16 · 分割的 Mac 对齐收尾

对照 Mac `MacEditorModel` 的分割链路，取了三处能提升手感、但不会引入 iOS 额外重建的点：

- 切点边界归属改成 Mac `clipAt` 的规则：正好压在片段交界时归右段。连点两次分割，第二次落在右段起点，安静返回，不弹「太靠近边缘」。
- 端点 / 交界处不再走错误提示，和 Mac 一样直接 return；只有真正切在片段内部但离端点太近时，才给提示。
- 分割时如果正在播放，先 `pause()`，再用零容差 `seek(sourceTime: cut)` 把 AVPlayer 钉在界面显示的切点，并走已有的 `suppressTimeUpdates` / `seekGeneration`；避免暂停时观察器落后一帧、恢复播放时指针再窜一下。校验失败不会误停播放。
- 有意不照搬 Mac 的 `rebuildComposition`：iOS 分割只是把同一条源素材分成两段，不换 composition 才没有黑帧 / 重载；Mac 的重建是因为它要维护多素材映射和播放器 item。
- 沿用 Mac 的「尺度锚定」思路：`baseSpan` 只在首次载入时记一次，分割不重算每秒像素；`scrollOffset` 只在 `maxOffset` 变小时夹回，不主动重排。

实测：4s 处连点两次分割，仍为 4.0s + 4.0s，指针 00:04、无选中、无提示；播放到 6s 左右点分割，变为 6.3s + 1.7s，指针停在切点、自动暂停、无选中。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.15 · 分割时指针真正不动

- 根因一：底部「分割」按钮原先无论有没有选中，都会先调 `ensureSelectedClip()` 补一段选中；于是「没选中」被悄悄变成「有选中」，切完又按有选中逻辑选了右段。
- 根因二：`split()` 先写 `clips[index] = head`，再 `insert(tail)`，两次 `@Published` 会先发出「总时长只剩左半段」的中间态；时间轴的 `maxOffset` 被这次中间态夹小，缩放 / 平移过的偏移就永久跳一段。
- 根因三：播放中点分割时没有停播，时间观察器继续把指针往右带。
- 修法：分割按钮直接走 `split()`，不再补选中；`split()` 先 `pause()` 再取切点；新片段表在局部拼好后一次性赋值；指针不 seek、不重建 composition、不重刷胶片。
- 行为：没选中 → 一分为二、指针原地、无选中；原本有选中 → 指针原地、只把白框挪到右段。
- 实测：默认 1 倍 4s+4s，指针 00:04 无白框；原选中 6s 附近分割，指针 00:06、只选右段。3 倍并平移到 2.5–5s 后分割，前后刻度标签位置逐像素一致、指针仍在 4s。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.14 · 只有点中片段才选中

- 轨道外（刻度尺、轨道上方空白、轨道下方空白）点按只做 `seekTapMoveOnly`：指针按 x 走，随后 `onSelect(nil)`，原有白框也会收起。
- 轨道内点按仍会 seek，但选中改为按「点中的 x 是否落在某段胶片的 `drawX..drawX+drawWidth`」判断；段间 2pt 缝隙、末尾空白都返回 nil，不选任何片段。
- 判定和外层时间换算共用同一份 `layout(pps:)`，缩放 / 平移后坐标一致。
- 实测：轨道上方空白点 2s → 00:02、无白框；再点轨道 2s → 00:02、左段白框；轨道下方空白点 6s → 00:06、无白框；再点轨道 6s → 00:06、右段白框。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.13 · 删除后指针归左边缘且不再自动选中

- `deleteSelectedClip()` 的落点从「删除前的播放头时间」改成「被删段自己的成片起点」：前面几段时长相加，就是删完后左边视频的边缘。
- 落点仍夹到 `newTotal - 0.02`，删最后一段时不会越过新总长；删光所有段仍走原来的空轨道分支。
- 删除后 `selectedClipID = nil`，不再用 `clipID(atOutput:)` 自动选下一段；白框消失，等用户重新点时间轴再选。
- 实测 8s→4s+4s：删右段 → `playheadOut=3.98 / output=4.00`，指针贴右边、无白框；删左段 → `playheadOut=0.00 / output=4.00`，指针回到最左、无白框。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.12 · 中间区域任意位置点按都定位指针

- 轨道以外的绿色空白（刻度尺下方、轨道上方、轨道下方）原来只做「取消选中」；现在改成按点击 x 换算成片时间，seek 过去并选中该位置片段。
- 刻度尺也支持轻点定位：`DragGesture(minimumDistance: 0)` 里位移小于 3pt 视为点按，换算 x 定位指针；超过 3pt 才走原来的平移。
- 轨道仍按 V6.7.10 的 `location.x` 跟手定位；三处共用同一个 `seekToTap(x:total:pps:offset:)`，行为一致。
- 点中间区域以外（预览、黑边、上下蓝红区空白）仍然取消选中，这条没动。
- 实测：轨道上方空白点 2s → 00:02、左段白框；轨道下方空白点 6s → 00:06、右段白框；刻度尺 4s → 00:04、左段白框。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.11 · 分割时指针不动、选中态按原状态延续

- `split()` 不再把播放头往右段内部塞（去掉 V6.7.9 的 +0.1s seek），切完 `currentTime` 仍是切点，指针原地不动。
- 切之前记一个 `hadSelection`：原来有选中 → 切完只把选中框落到右段；原来没选中 → 切完两段都不选，时间轴保持无选中态。
- 仍不重建 composition、不重刷胶片：两段拼接结果和原片完全一致，省掉换 item 和缩略图重画，时间轴不跳。
- 实测（8s、4s+4s）：有选中时 `current=4.00 / playheadOut=4.00`，指针钉在切点、右段白框；无选中时同样 4.00，两段都没有白框。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.10 · 点时间轴按点击 x 定位播放头

- 根因：轨道上同时挂了 `DragGesture(minimumDistance: 0)` 和 `SpatialTapGesture`，轻点会被零距离拖拽抢走；而拖拽又是按「起始播放头 + 位移」算，位移为 0 时指针原地不动，所以点了没反应。
- 改法：去掉 `SpatialTapGesture`，统一由 `DragGesture(minimumDistance: 0)` 按 `value.location.x` 直接换算成成片时间；轻点立刻 seek 到点击处，拖动则指针跟手走；松手时用同一 x 选中该位置的片段。
- 实测（8s 素材、4s+4s 分割态）：点 `00:02` 刻度下方 → 时间码 00:02、指针落在左段、左段白框；点 `00:06` 刻度下方 → 时间码 00:06、指针落在右段、右段白框。时间轴横坐标没有位移。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.9 · 分割后指针归右段、时间轴不再跳

- `split()` 切完不再重建 composition、也不再整条重刷胶片：一分为二的两段首尾拼起来和原片完全一致，重建只会让播放器换 item、缩略图清空重画，看起来就是时间轴整条跳一下。
- 播放头从切点改为落到右段内部 0.1s（不超过右段一半），选中 ID 同步指向右段；原来 `seek` 会把切点夹到左段末尾（-0.02s），所以指针看着像跳回左边。
- 实测 8s 素材：`current=4.10 / output=8.00 / playheadOut=4.10`，clip0 0–4、clip1 4–8；分割瞬间与 1 秒后时间轴横坐标一致，不再位移。
- 连带回归：分割后删右剩 0–4s、指针 3.98；删左剩右段 0–4s、指针 3.98，与 V6.7.2 行为一致。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.8 · 点空白取消选中、上段按钮间距 +5

- 时间轴视图最底层加了一层透明点击层：点绿区里没压到轨道 / 刻度尺的位置，直接 `onSelect(nil)` 取消选中；点轨道仍然选中并定位，两套手势不打架。
- 剪辑页根视图原有的「点时间轴以外取消选中」保留：预览、空白黑边、上段蓝底空白处点一下都会收起选中框。
- 上段四个圆形按钮间距 4 → 9（+5pt）；缩小按钮前面原来额外留的 6pt 也同步加到 11pt，所以「撤销 ↔ 重做 ↔ 缩小 ↔ 放大」每一档都拉开 5pt，整行仍靠右排。
- 实测（iPhone 15 Pro Max / iOS 17.2 模拟器）：分割后右侧段保持白色选中框；点绿区空白 / 预览区后选中框消失；四个按钮间距目视均匀，时间码与按钮不重叠。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.7 · 轨道改为「减去刻度尺高度后」再居中

- 上一版的 `trackY = (绿区高 - 轨道高) / 2` 是把刻度尺也算进居中范围，视觉上轨道会偏下。
- 改成 `trackY = 刻度尺高 + (绿区高 - 刻度尺高 - 轨道高) / 2`：先把 22pt 刻度尺从绿区里扣掉，再在剩下的 186pt 里居中，刻度尺下方与轨道下方的留白相等。
- 208pt 绿区实测：轨道顶 80.5pt、轨道底 149.5pt，刻度尺下方留白 58.5pt、轨道下方留白 58.5pt，完全对称。
- 播放头长度同步用 `trackY + trackHeight`，仍然从刻度顶贯穿到轨道底。
- 实测（iPhone 15 Pro Max / iOS 17.2 模拟器，4s/4s 分割态 + 默认单段）：轨道垂直中心落在「刻度尺以下区域」的中心。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.6 · 刻度尺钉顶、轨道在绿区上下居中

- `EditTimelineView` 不再用固定 97pt 高度：改成填满绿区，内部按 `geo.size.height` 算布局。
- 刻度尺始终画在 y=0，贴住绿区最上沿；轨道不再紧跟刻度尺，改为 `trackY = (绿区高 - 69) / 2`，轨道在绿区里上下居中（绿区 208pt 时轨道上下各留 69.5pt）。
- 播放头长度从「刻度顶」一直算到「轨道底」：`trackY + trackHeight`，中间那段绿色空档也由竖线贯穿，小帽仍搭在刻度上。
- 拖动刻度尺仍只负责平移时间轴；点 / 拖轨道仍然是定位播放头，两者因为分开位置，不会互相误触。
- 实测（iPhone 15 Pro Max / iOS 17.2 模拟器，4s/4s 分割态 + 默认单段）：刻度尺贴绿区顶，轨道垂直中心与绿区中心重合，指针从刻度顶贯穿到轨道底。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.5 · 上段再加高 5pt、下段上移 10pt、刻度尺贴绿区顶

- 上段蓝区高度 47 → 52（再 +5pt），时间码、撤销 / 重做 / 缩放整行继续在蓝底里上下居中；预览区再让出 5pt，所以绿区顶边位置不动。
- 下段红区高度 38 → 48（+10pt），红区顶边从 860pt 上移到 850pt，四个按键仍贴红区最上沿；中间绿区高度相应从 218pt 减到 208pt（正好 -10pt）。
- 刻度尺不再在绿区垂直居中，改成 `ZStack` 顶部对齐：刻度尺贴绿区最上沿，播放头「小帽 + 通长指针」从刻度顶一直贯穿到轨道底，指针能直接搭在刻度上。
- 刻度数字原来画在 y=1，贴顶后视觉上像被裁；下移到 y=8，仍全部在 22pt 刻度尺内，不影响刻度线位置。
- 实测（iPhone 15 Pro Max / iOS 17.2 模拟器，4s/4s 分割态）：蓝 52pt、绿 208pt、红 82pt（含 34pt 安全区），红顶 850pt；刻度尺顶与绿区顶像素对齐，播放头小帽落在刻度尺顶部。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.4 · 三段区域上蓝 / 中绿 / 下红，上段加高、下段下移 60

- 三个区域直接铺色区分：上段蓝 `#1A61DB`、中段绿 `#1A9957`、下段红 `#DB2929`，白字 / 白图标在三块底色上都保持对比。
- 上段高度 42 → 47（+5pt），时间码、撤销 / 重做 / 缩小 / 放大整行在蓝底里上下居中；预览区同步让出 5pt。
- 下段高度 98 → 38（红区可见高度 72pt，含 34pt 安全区），红色区域顶边整体下移 60pt，中间绿区因此正好加高 60pt；四个按键改成贴红区最上沿排列，跟着下移 60pt，标签仍完整可见。
- 中段用 `ZStack` 承载时间轴并撑满绿区，刻度尺 + 轨道 + 指针在绿色区域内上下居中。
- 实测（iPhone 15 Pro Max / iOS 17.2 模拟器，默认单段 + 4s/4s 分割态）：蓝 47pt、绿 218pt、红顶从 798pt 下移到 860pt，三段边界像素扫描一致；时间轴在绿区上下留白相等。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.3 · 剪辑页底部拆三段、时间轴缩高居中、工具条改红

- 底部操作区明确分成三段：上段是时间码 + 撤销 / 重做 / 缩小 / 放大；中段是刻度尺 + 时间轴 + 播放头；下段是 Split / Delete / Speed / Volume 工具条。
- 中段不再用固定的上边距和 30pt 间隔，改成在「上段」和工具条之间用两个等分 Spacer 撑开，时间轴上下居中；工具条用 ZStack 底部对齐钉在屏幕最下方，红色背景一直铺到 Home 指示条。
- 时间轴轨道高度 74 → 69（缩 5pt），缩略图边长直接取 `trackHeight`，所以正方形也同步变成 69×69；刻度尺、播放头、选中框、把手都跟着新轨道高度走。
- 工具条整块背景换成品牌红 `Theme.accent`（#FF5C3D），白图标 / 白文字在红底上保持对比；工具条高度、按钮排布不变。
- 实测（iPhone 15 Pro Max / iOS 17.2 模拟器）：默认 8s 单段和「4s + 4s」分割态都仍是三段结构，时间轴在中间区域上下留白一致；红色操作区从底部 798pt 一直铺到屏幕底（含 34pt 安全区），没有被裁切。
- Debug 构建 0 error / 0 warning。

### iOS V6.7.2 · 分割 / 删除片段时时间轴不再跳

- 根因一（闪一下）：`rebuildComposition` 里 `player.replaceCurrentItem(with:)` 会把播放器时间归 0，周期时间回调先把 `currentTime` 刷成段首、随后才 seek 回来。新增 `suppressTimeUpdates`：组装合成与程序化 seek 期间屏蔽 `handleTick`；再用 `seekGeneration` 只认最后一次 seek 的完成回调，连续点击不会互相抢播放头。
- 根因二（删完乱跳）：`deleteSelectedClip()` 原来按「源素材时间」推播放头（删左就落到源 4s → 成片 0，删右就落到源末尾 → 成片末尾）。改成 Mac 的 `preserveTime` 语义：删除前记下成片时间 `oldOutput`，删除后目标 = `min(oldOutput, 新总时长 - 0.02)`，再换算回源时间；选中段也改成按成片时间找，不再按「下一段段首」硬指。
- 分割不再自己挪刀：原来播放头贴边时会先 seek 到段中点再切，这一下就是肉眼可见的跳。改成只在播放头所在段内切，贴边直接提示「播放头太靠近分段边缘，挪一下再分割」，不动时间轴。
- 时间轴尺度仍按 V6.6.6 的锚定式（首次一屏时长），所以删除前后面片宽度不重排：8s 样本在 4s 处分割后删右 / 删左，播放头都停在 x≈4s 刻度处，不再左右闪。
- 实测（iPhone 15 Pro Max / iOS 17.2 模拟器，Debug 钩子 `-editTest split|splitdeleteRight|splitdeleteLeft` 各跑两轮，结果一致）：分割 → 两段 4.0s、指针 4.00；删右 → 剩 0–4s、成片指针 3.98、时间码 00:04 / 00:04；删左 → 右段顶到 0–4s、成片指针 3.98（旧逻辑此处会跳回 00:00）。
- Debug 构建 0 error / 0 warning；新增 `-editTest splitdeleteRight|splitdeleteLeft` 与报告字段 `playheadOut=`，便于以后回归。

### Mac V6.7.1 · 核心功能回归 + 多语言适配

- 静态审计：脚本抽出 `apps/macos/Sources` 里 424 个 `T()` / `L()` 字面 key，与 EN / DE / FR / ES 四张表逐条比对，DE / FR / ES 都没有实质漏翻（各只差一个空白 key）。
- 修：导出配置面板标签列原固定 72pt，德语 `Export nach` 被截成 `Export na…`、法语更挤 —— 列宽改 92pt + 单行，面板 620 → 660；四个参数菜单 200 → 230，西语 `Recomendado (0.83 Mbps)` 不再折成两行。
- 修：导出完成面板 440 → 520，法语 `Téléchargements` 与整条路径不再被中段截断。
- 修：德语耗时提示重复成 `Dauer ca.` + `ca. 8 s`，改成 `Dauer: {1}`。
- 修：视频库统计在德 / 法 / 西用了单数（`13 Video`），改为 `Videos` / `Vidéos` / `Vídeos`。
- 实测：德语 Cut / 视频库 / Me、德语与法语导出配置面板和完成面板、德语人脸打码（无脸提示已翻译）、德语文字提取（时长文案）、德法分割工具（3 段结果正确）。
- 核心回归（新增 Debug 钩子，报告写 `/tmp`）：分割 → 两段、总时长不变、可撤销；删除 → 剩一段 4.17s；撤销 → 回到分割前；播放 1.5s 正常推进；导出 720p / 30fps / MP4 落盘 974 KB、时长 8.33s，AVFoundation 复核通过。
- 新增调试参数：`-openTool faceMask|faceExtract|split|textExtract`、`-openExportSheet YES`、`-autoExport YES`、`-editorTest split|delete|undo|reset|play`，全部收在 `#if DEBUG`。
- 保留：侧栏与顶栏的 `Library / Cut / Me` 按 V3.0 的约定仍是英文分区名（与 iOS 三个入口一致），不算漏翻。

### Mac V6.7 · 修掉「导入视频后选择框又自己弹一次」

- 现象：首次启动 App，在剪辑窗口点「添加视频」选完文件，选择框关掉后会立刻再弹一个同样空的选择框。
- 原因：首启动时剪辑窗口还没拿到 key，`NSOpenPanel` 用 `runModal` 关框的那一下，同一次点击会穿透到下面的「添加视频」按钮上，于是又把框开了一遍；窗口已经是 key 之后不再复现，所以是「偶现 / 第一次启动」。
- 修法（`MacAlerts.chooseVideoFile`，全 App 所有本地视频入口共用）：开框前先 `NSApp.activate` + 把 key window 提到前面；同时加两道锁 —— 框正开着时再调直接返回 nil（防重入），框关掉后 1.2 秒内的再次调用也忽略（吃穿透点击），并在控制台打印被拦下的调用。
- 影响面：剪辑页「添加视频」、视频库「导入视频 / 从本地导入」、面部打码、人脸提取、视频分割、文字提取的选文件入口都走这一个函数，一并受保护。
- 验收：Debug 构建 0 error / 0 warning；App 正常启动，已有窗口与项目不受影响。

### iOS + Mac V6.6.6 · 时间轴加刻度尺、长播放指针，修掉编辑时的时间轴跳动

- 时间轴整体下移 15pt（顶部内边距 10 → 25），给刻度尺腾位置。
- 仿 Mac 补三条：上方新增时间刻度尺（主刻度按「标签之间至少 58pt」自动挑 0.1s~5min 一档，秒级再画 5 等分次刻度，标签 mm:ss / 带一位小数的 mm:ss.ff）；播放头从原来一根 80pt 的短竖条，换成「顶部小帽 + 通长指针」，上端贴住刻度尺顶、下端贯穿到轨道底。
- 跳动根因：旧时间轴是「播放头钉在正中、胶片按播放头反向平移」，再加上每秒点数 = 宽度 / 当前总时长，所以选中片段（会 seek）、分割、删除（总时长变）都会让胶片整体滑动或重新铺满。改成 Mac 的锚定式：胶片左端钉死在时间轴起点，播放头按时间画在对应 x；尺度只认「首次加载时的一屏时长」，之后切割 / 删除都不重排；播放头只在滑出可视区（留 1/7 屏缓冲）时把时间轴跟过去。
- 交互：拖轨道 = 拖播放头；拖刻度尺 = 平移（1 倍以上缩放才需要）；轻点轨道 = 定位并选中该段。
- 回归（8s 样本，播放头 4s）：分割后两段各 4.00s、00:00 刻度与胶片起点纹丝不动；分割再删掉一段后剩 4.00s，时间轴仍从 00:00 起排，没有横向/纵向跳动；3 倍缩放时刻度切到 0.5s 一档、标签不重叠；双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.6.5 · 去掉左右裁剪，操作台再加高 20pt

- 撤回 V6.6.4 的两个裁剪入口：工具条恢复成「分割 / 删除 / 变速 / 音量」四个，`Tool` 枚举、`EditorViewModel` 的 `trimLeft()` / `trimRight()` 与四条语言表里的裁剪文案一并删掉，不留死代码。
- 操作台（工具条）再 +20pt（78 → 98），预览区高度同步再减 20pt；工具图标 22 → 24、标题 11 → 12、图标与标题间距 7 → 9，加出来的高度落在按钮本身，不是空白。
- 时间轴轨道、缩放按钮保持 V6.6.4 的方案不变（轨道 74、缩略图正方形、1–8 倍缩放）。
- 验收：预览画面实测高度 1450 → 1390 物理像素（正好 20pt），工具条四个键居中、无截断；双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.6.4 · 操作台加高 20pt，时间轴可缩放、新增左右裁剪

- 布局：剪辑页操作台整体加高 20pt（工具条 58 → 78），预览区相应少 20pt；时间轴轨道 84 → 74，缩略图仍是正方形、边长跟轨道高度一起缩短。
- 工具条：原来一排 9 个入口只留「分割 / 删除 / 变速 / 音量」，并在「分割」后面插「向左裁剪 / 向右裁剪」两个新键（图标实心的一半表示保留下来的那半画面）；六个键改成等分宽度，一屏排开、不再横向滚动。
- 裁剪落地：`EditorViewModel` 新增 `trimLeft()` / `trimRight()` 与 `canTrimLeft` / `canTrimRight`，语义对齐 Mac 的 `trimBeforePlayhead` / `trimAfterPlayhead` —— 左裁把当前段 `start` 推到播放头、播放头落到新段首；右裁把 `end` 收到播放头、播放头停在新段末；两者都先入撤销栈，再重建合成、刷新缩略图，播放头没有余量时弹 toast 不动作。
- 时间轴缩放：`EditTimelineView` 引入 `zoom`（1 = 一屏放整条片子），几何从「按总时长铺满宽度」换成「每秒固定点数 pps = width / total × zoom」，胶片改成按 pps 拉长、用边长等于轨道高度的正方形格子铺满；拖动和点选都按 pps 换算时间。
- 缩放按钮：撤销 / 重置右侧加「时间轴缩小」「时间轴放大」，每档 ×1.5，下限 1 倍、上限 8 倍，到边自动置灰。
- 语言表：EN / DE / FR / ES 各补「向左裁剪」「向右裁剪」与两条裁剪提示。
- 验收：8s 横屏样本上分别跑 `-trimTest left` / `right`，左裁后片段变为 4.00–8.00s、总时长 4.00s、播放头停在 4.00；右裁后 0.00–4.00s、总时长 4.00s、播放头 3.98，导出时长随之变短；双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.6.3 · 「保存位置」回到面板，做成下拉

- 名称下面重新加回一行「保存位置」（`Save to`），控件不是分段开关而是下拉菜单：默认「相册」，点开可切到「视频库」；List 页被关掉时菜单里只有「相册」。
- 落点既然在面板里选定了，V6.6.2 那个「点导出后再问一次去哪里」的确认框就去掉了：面板里点「导出」直接按面板里的落点开编，少一次点击。
- 顺带把参数控件的宽度钉成 230pt（`fieldWidth`）：`Menu` 只按文字理想宽度排版，不钉死会出现「保存位置」比下面四行短一截；长标签（德语的 `Speichern in`）在 78pt 标签列里自动缩字，保持单行。
- 验收：中文 / 德文面板里「保存位置」与下面四行左右边缘对齐、下拉箭头一致；竖屏 1080×1920 样本回归导出 8.00s / 1080x1920 正常；双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.6.2 · 四个参数都带帮助；保存位置挪到导出时再选

- 分辨率、帧率、码率、格式四行后面现在都有「?」：帧率一张讲「档位只降不升，低于源片会抽帧，高于源片不提供（不插帧只是把数字标高）」，码率一张讲「1080p 一般 4–8 Mbps、720p 2–4 Mbps，推荐档按源码率与目标像素折算且永不超过源码率，更低 ×0.6 / 更高 ×1.6 / 自定义」。四张帮助卡都是标题 + 关闭 + 正文的 340pt 卡片。
- 面板里的「保存位置」整行去掉：方向变成「先调参数，再选去处」。点面板底部「导出」后先收起面板，紧接着弹一次系统确认框「导出到哪里？」——相册 / 视频库 / 取消；选完才真正开始编码，选取消则什么都不做。List 页被关掉（没有视频库页）时不弹这个框，直接存相册。
- `IOSExportConfigSheet` 不再需要 `allowsLibrary` 参数，落点由 `VideoEditorView` 的 `submitExport` / `runPendingExport` 决定；`IOSExportOptions.destination` 保留但只作为运行时字段，面板里不再暴露。
- 文案补三条 key（帧率说明、码率说明、「导出到哪里？」），EN / DE / FR / ES 四表都加，均无重复 key。
- 调试钩子新增 `-showExportDialog YES`（直接弹落点确认框，截图用）。
- 验收：中文面板四行「?」对齐、帧率帮助卡渲染正常、「导出到哪里？」确认框三个按钮正确；竖屏 1080×1920 样本照常导出 8.00s / 1080x1920；双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.6.1 · iOS 导出前先弹参数面板（重命名 / 当前配置 / 分辨率 / 帧率 / 码率 / 格式）

- 点右上角「导出」不再直接问「保存到相册还是视频库」，而是照 Mac 端弹一张参数面板（底部大卡 `IOSExportConfigSheet`）：顶部「导出设置」+ 关闭，下面依次是「名称」输入框（重命名）、「保存位置」（相册 / 视频库，List 关掉时只给相册）、「当前视频配置」一行、分隔线、分辨率 / 帧率 / 码率 / 格式四行、分隔线、「时长 / 大小（估计）」、取消 + 导出。
- 「当前视频配置」按源片如实显示，格式固定写成「分辨率 · 帧率 · 码率 · 容器（编码）」，例如 `1920×1080 · 30 fps · 4.20 Mbps · MP4（H.264）`。尺寸按 `preferredTransform` 转正后的显示尺寸算，竖屏片子不会把 1920×1080 的横向像素尺寸当成「1080p 横向」。
- 帮助按钮按需求只挂在两处：分辨率后面的「?」和格式后面的「?」，点开是一张 340pt 高的说明卡（标题 + 关闭 + 正文），内容讲清「只能缩小不能放大」「1080p 是 2.25 倍 720p 的像素量」「两种格式都是 H.264，只有封装不同」。
- 四项默认值全部跟源片：分辨率 = 短边 1080±60 → `1080p`、720±60 → `720p`、其余（竖屏 / 方形 / 竖 4K）→ `原始（宽×高）`；帧率 = `跟随源（30）`；码率 = `推荐（x.xx Mbps）`；格式跟源容器（`.mov` 才 MOV，其余 MP4）。
- 选「原始」档时走直通思路：帧率 / 码率两个菜单置灰并提示「不重编码，直接沿用源片」，避免面板给出不生效的选项；选 1080p / 720p 则按「源码率 × (目标像素/源像素)^0.9」重算码率，且永不超过源码率（源码率低于 700kbps 的小片也不会被强行抬高）。码率还给「更低（×0.6）/ 更高（×1.6）/ 自定义（Mbps 输入框）」三档。
- 导出实现从「`AVAssetExportSession` 预设」换成 composition + plan：`原始` 且所有分段没变速没调音量时先试 `exportPassthrough`（不成再退回重编码），其余一律 `exportWithPlan` 按面板参数编码。Core 侧 `exportWithPlan` 新增 `audioMix`（有分段音量时改用 `AVAssetReaderAudioMixOutput`，否则音量会被整段丢掉）与 `useTrackTransform`（按 `preferredTransform` + 平移归一 + 等比缩放到 plan 尺寸写 layerInstruction，竖屏片子不会导出成「躺倒」）。
- 输出统一 H.264（模拟器 / 老设备不保证有 HEVC 编码器），但「当前视频配置」里源片是 HEVC 就照实写 HEVC；成片落点按「保存位置」走相册或视频库，文件名用面板里的名称（`/`、`:` 换 `-`，空了回「未命名项目」）。
- 文案五语言齐：新增 key 走 `L()`，EN 补 7 条、DE / FR / ES 各补 15 条，四个表均无重复 key（EN 681 / DE·FR·ES 各 381）。长标签（德语的 `Speichern in`）在 78pt 标签列里自动缩字，不会挤到右边的控件。
- 调试钩子：`-openEditorTest YES`（`Documents/export-test.mp4` 直接进剪辑页）、`-openExportSheet YES`（自动弹面板）、`-exportHelpTopic resolution|format`（直接弹帮助卡）、`-autoExport YES`（用面板默认参数导一次，结果写 `Documents/export-report.txt`）。
- 验收：iPhone 15 Pro Max 模拟器跑两条样本 —— 横屏 1920×1080 / 30fps 导出 `duration=8.00 size=1920x1080 transform=identity`；竖屏 1080×1920 导出 `size=1080x1920 transform=identity`（转正生效，没有躺倒）。中 / 英 / 德三种语言的表头、标签、分段控件、按钮都对齐。双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.5.4 · 启动图去掉图标底板，整屏纯黑

- 启动图不再用「图标方块」：把 `AppIcon.png` 里的橙色播放标记抠出来（按亮度做 alpha 边缘、并把原深色底反混合掉），导出为透明底，只留标记本身；1x / 2x / 3x 仍是 120pt 三档。
- `LaunchBackground` 由「浅色 #F2F2F7 + 深色 #000000」两套改为单一纯黑 #000000，浅色 / 深色模式启动首帧完全一致，不再有底板方块，也不再有灰底。
- macOS 资源目录里的 `LaunchImage` 同步换成抠好的标记（512px 透明底），仍不接入启动流程（Mac 没有系统启动页，接了就是闪屏）。
- 验收：iPhone 15 Pro Max 模拟器浅色、深色各启动一次，首帧都是纯黑 + 居中橙色标记；随后正常进入视频库。双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.5.3 · 启动图：纯图标、静态、不闪

- iOS 走系统的 `UILaunchScreen`（Info.plist），不是自绘 splash：`UIImageName = LaunchImage` 居中显示图标，`UIColorName = LaunchBackground` 铺底色；系统在进程启动期间静态呈现，不放动画、不做淡入淡出。
- 启动图由现有 `AppIcon.png`（1024）按 iOS 桌面圆角（22.37%）重新裁一遍生成，120pt，提供 1x / 2x / 3x 三档（120 / 240 / 360 px），不改动 AppIcon 本身。
- 底色跟首屏一致，避免「白屏闪一下再进 App」：`LaunchBackground` 是 colorset，浅色 #F2F2F7（对齐 `systemGroupedBackground`），深色 #000000；实测切到 Dark Mode 后启动页自动转黑。
- macOS 没有系统启动页机制（窗口出现即内容），硬加一个图标页就是用户不想要的闪屏，因此只把同一张启动图（`LaunchImage`，512px，透明底圆角图标）放进 Mac 的资源目录备用（App Store 宣传图 / 后续 About 页），不接入启动流程。
- 验收：iOS 15 Pro Max 模拟器浅色 / 深色各启动一次，抓到的第一帧都是「底色 + 居中图标」，随后直接进视频库；双端 Debug 构建 0 error / 0 warning。

### iOS + Mac V6.5.2 · 联系邮箱统一为 leogotocool@qq.com

- 两端唯一的联系邮箱常量 `IOSLegal.contactEmail` / `MacLegal.contactEmail` 从 `634376133@qq.com` 改为 `leogotocool@qq.com`。
- 受影响的入口：iOS「Me → 隐私政策 / 用户协议」正文里的联系方式、macOS「联系作者」的 mailto 收件人（主题仍带版本号），以及两端法律正文末尾的「七、联系方式」。
- 代码里再无其它邮箱字面量（全仓扫描 `634376133` 命中 0 处）；地址依然只存在于常量与法律正文，不在界面上单独展示。
- 双端 Debug 构建 0 error / 0 warning；macOS 以 `-mineShowPolicy` 打开隐私政策页确认正文邮箱已更新。

### iOS + Mac V6.5.1 · 全量回归验证 + 工程结构拆分

- 回归矩阵：双端 Debug 构建 0 error / 0 warning；iOS 以 en / zh / de / fr / es 五语言 × Library / Cut / Me 三页逐屏检查（共 15 张），另测德语「一键分割」确认弹窗与订阅两态（`-subMockActive` / `-subMockNone`）；macOS 同样五语言 × 三个分区逐屏检查，并用 `-mineShowLanguage` 调起语言页核对语言名与说明文案；语言缺词静态扫描：iOS 在用 345 个 key、macOS 418 个，三语表 100% 覆盖，无回落中文。
- 文案文件按语言拆开：`IOSStrings.swift`（2035 行）→ `IOSLanguage.swift` + `IOSStringsEN/DE/FR/ES.swift` + `IOSLegal.swift`；`MacStrings.swift`（2380 行）→ `MacLanguage.swift` + `MacStringsEN/DE/FR/ES.swift`。取词改用命名空间 `IOSStrings.en/.de/.fr/.es`、`MacStrings.en/.de/.fr/.es`，查某个语言的译文不用再在大文件里翻。
- `MacEditorView.swift`（2972 行）拆成 7 个文件：`MacEditorModel`（模型 / 时间轴 / 帧缓存）、`MacEditorView`（视图）、`MacExportOptions`、`MacExportConfigSheet`、`MacExportHelp`、`MacExportSheet`、`MacEditorGlyphs`、`MacEditorKeyMonitors`；`MacMineView` 的隐私文本与语言页也各自独立成 `MacLegal` / `MacLanguageSheet`。最大的源文件从 2972 行降到 1229 行。
- 双端重复实现收敛到 `LeogotoPlayCore`：语言枚举统一成 `AppLanguage`（两端只留 `typealias` + 本地化名称），`{1}` 占位替换与英文单数化统一成 `TextTemplate`，`yyyy-MM-dd` 统一成 `DateText.ymd`。此前 iOS 与 macOS 各有一份逐字相同的 `fill` / `singularize`，改一处容易漏另一处。
- 性能：`Int64.fileSizeText` 原来每行新建一个 `ByteCountFormatter`（列表滚动时几十上百次），改为共用一份；列表日期格式化同样只保留一份缓存，不再逐行 `DateFormatter()`。文案字典键值未动（EN 674 / DE·FR·ES 各 366，macOS EN 453 / 三语各 592），行为不变。
- 语言适配修掉两处：德语 Cut 页工具名过长被截断（`Gesichter unkenntlich machen` → `Gesichter maskieren`，`Gesichter extrahieren` → `Gesicht extrahieren`）；macOS 语言页西语说明单行截断，改为最多两行并给弹窗留出高度。
- 交互回归：iOS 深链 `leogotoplay://cut` 正常唤起（系统确认弹窗属正常行为），分割确认弹窗、订阅激活/未激活两态、Me 红点随权益消失均符合预期。

### iOS + Mac V6.5.0 · 德语 / 法语 / 西语全量本地化 + 全量排查

- 语言枚举从 `en/zh` 扩到 `en/zh/de/fr/es`，列表顺序 English → Deutsch → Français → Español → 中文（英文最上、中文最下）。
- 语言名称本身也跟随界面语言：中文界面显示「英语 / 德语 / 法语 / 西班牙语 / 中文」，德语界面显示 „Englisch / Deutsch / Französisch / Spanisch / Chinesisch“。
- 两端界面文案全量补齐：iOS 350 条、macOS 424 条使用中的 key 全部有 de/fr/es 译文（iOS 表 366 条、macOS 表 592 条），Library / Cut / Me、编辑与打码、分割、文字提取、错误与权限提示、空状态、右键菜单都覆盖；只有法律正文（隐私政策 / 用户协议）仍以中英双语呈现。
- 中文仍是源语言（直接显示 key），英文表保持原样；de/fr/es 缺条目按「本语言 → 英文 → key」回退，不会再掉回中文。
- 修掉一个会直接崩的隐患：`条款` 在 DE/FR/ES 表里重复，Swift 字典字面量重复 key 会在启动即 `Fatal error: Dictionary literal contains duplicate keys`；已去重，并把「改字符串表先查重」写进流程。
- 排查结果：双端 Debug 构建 0 error / 0 warning；iOS 与 Mac 分别以 de/fr/es 启动，Library / Cut / Me 三页逐一看过，无截断、无回退成中文；中文与英文模式回归正常；启动后无新增 `.ips` 崩溃报告。
- 顺手清掉 `IOSLegal` 里过期的支持邮箱 TODO（邮箱早已统一为 634376133@qq.com）。

### iOS + Mac V6.4 · 订阅逻辑上架前复核

- `SubscriptionStore` 加固：权益只认 `Transaction.currentEntitlements`（跳过未验签交易）、购买结果区分验签失败、恢复购买捕获 `AppStore.sync` 错误并给出可读提示、启动与回到前台各刷新一次、`Transaction.updates` 常驻。
- 价格改为读 `product.displayPrice`（读不到才退回 $9.99），避免本地币种与文案不一致。
- 管理订阅：iOS 走系统 `AppStore.showManageSubscriptions(in:)`（取不到窗口场景才退回网页），Mac 打开 App Store 订阅管理页。
- 仍待外部条件：ASC 建商品、开通通用购买（双端同一订阅）、订阅需解锁实际功能、Mac 上架需 App Sandbox。

### iOS + Mac V6.3.10 · 口号行合并双端信息

- 去掉了单独的「一次订阅…」提示行，`Mac & iOS` 直接接在口号行末尾：「无广告 · 无追踪 · 无打扰 · 极简 · Mac & iOS」。

### iOS + Mac V6.3.9 · 双端解锁提示

- 订阅卡（未订阅与已订阅两种状态）都加一行提示：「一次订阅，Mac 与 iOS 双端同时解锁。」英文 `One subscription unlocks both Mac and iOS.`，前面配 laptop+phone 图标。

### Mac V6.3.8 · 隐藏侧栏统计

- Mac 侧栏左下角的「N 个视频 · X GB」统计整块隐藏，侧栏只留分区列表。

### iOS + Mac V6.3.7 · 订阅卡口号中英对应

- 风格行中文「无广告 · 无追踪 · 无打扰 · 极简」/ 英文 `No ads · No tracking · No interruptions · Minimal`，按界面语言切换。

### iOS + Mac V6.3.6 · Me 标签中英文统一

- 中文界面下第三个 Tab / 侧栏 / 标题栏也显示 `Me`，不再显示「我的」。

### iOS + Mac V6.3.5 · 中文文案微调

- 中文首行去掉「一人开发，」前缀，只留「你的订阅是它前行的动力。」

### iOS + Mac V6.3.4 · 订阅卡英文文案

- 首行英文改为 `Your subscription keeps it moving.`，中文对应改为「一人开发，你的订阅是它前行的动力。」

### iOS + Mac V6.3.3 · 订阅卡新文案 + 品牌改名 LeoCool

- 订阅卡首行：「一人开发，你的订阅是它的燃料。」/ `Your subscription keeps it alive.`；
  次行风格行：`No ads · No tracking · No interruptions · Minimal`；删掉原来的「追求极致简约」段落。
- 应用名称全面改为 **LeoCool**：iOS 桌面名、macOS 菜单栏名、侧栏品牌字、窗口副标题、关于弹窗、反馈邮件主题、隐私政策 / 用户协议标题与正文、导出目录 `Pictures/LeoCool`。
- 存储目录随改名迁到 `Documents|Application Support/LeoCool`，首次启动自动把老 `LeogotoPlay` 目录整包搬过来（新目录已存在则跳过）。
- 保持不变（避免破坏升级与已购）：Bundle ID `com.leogotoplay.*`、URL scheme `leogotoplay://`、工程 / target / 模块名。

### iOS + Mac V6.3.2 · 订阅卡文案

- 首行换成两句：「LeoCool 由一个人开发和维护。」「你的订阅让它保持无广告、无追踪，并持续活下去。」英文同义两行。

### iOS + Mac V6.3.1 · 订阅按钮文案

- 订阅按钮从「订阅 LeoCool Pro / Subscribe to LeoCool Pro」精简成「订阅 / Subscribe」，处理中仍是「正在处理…」。

### iOS + Mac V6.3 · Me 页 + LeoCool Pro 年订阅

- Tab / 分区从 Settings 改名 Me（中文「我的」），图标换成头像；iOS 标题栏同步。
- Me 页最上方改成订阅卡：介绍 + 订阅规则 + 「订阅 LeoCool Pro」按钮 + 恢复购买 / 条款 / 隐私政策。
- 订阅走 StoreKit 2（`SubscriptionStore`，商品 `com.leogotoplay.leocool.pro.yearly`，$9.99/年自动续期）：购买走苹果原生弹层，状态只认 `Transaction.currentEntitlements`，支持恢复购买、跨设备同步。
- 已订阅状态：✓ LeoCool 已激活 / 年订阅 · 下次续费 yyyy-MM-dd / 管理订阅 ›（跳 App Store 订阅管理页）/ 恢复购买。
- 未订阅时 Me 的 Tab（iOS）与侧栏行（Mac）常驻一个红点，订阅成功后自动消失。
- Debug 钩子：`-subMockNone` / `-subMockActive` 直接切到两种状态，便于截图验收。

### iOS + Mac V6.2.1 · 清理缓存按钮文案

- 设置里的「清理缓存 / Clear cache」统一改成「清理 / Clear」（iOS 此前已改过，这次补 Mac）。

### iOS + Mac V6.2 · 联系作者 / 关于 / 法务文案

- Mac 设置里「联系我们 · 邮件反馈」改成「联系作者 · 发邮件」，点击唤起用户自己的邮件客户端，收件人预填 `634376133@qq.com`，主题带版本号；该地址不在界面任何地方展示给用户。
- 用户协议、隐私政策里的联系方式统一改为 `634376133@qq.com`（iOS / Mac 共用常量 `contactEmail`）。
- 设置末行「关于 LeogotoPlay」改为「关于」，英文 `About`（iOS 端此前已是「关于」，这次统一英文键）。
- 法务文案对齐现版本：删掉 Mac 隐私政策里「账号信息 / 钥匙串」这类早已下线的内容，控制权一节改指向 Settings，更新日期统一到 2026 年 11 月 28 日。

### Mac-V6.1 · 语言改成独立列表页

- 设置页「界面语言」从分段选择器改成一行 `界面语言 + 当前值 + ›`，点开独立弹页（`MacLanguageSheet`）。
- 列表顺序固定 English 最上、中文最下（`MacLanguage.selectionOrder`），当前项右侧打勾，底部一行说明。
- 弹页 380×260，右上角「完成」走默认按钮，选中后即时切换。

### iOS-V6.0 · 语言改成独立列表页

- 设置里的语言从分段选择器改成一行「界面语言 + 当前值」，点进独立页面（`LanguageSettingsView`）。
- 列表顺序固定：English 最上、中文最下（`IOSLanguage.selectionOrder`，以后新增语言插在中间），当前项右侧打勾。
- 选完即时切换，页面随根视图重建自动回到设置首页，行内当前值同步更新（中英各验一次）。

### iOS-V5.1.3 · 分割结果页点击播放、进页不自动播

- 进入结果页只列片段，不自动打开播放器、也不自动开播；点任意一段才进播放器并立即播这一段。
- 播放队列在弹出播放器这一刻按段序现算（`queueItems()`），避免状态写入时序导致队列为空。
- 播放器 `VideoPlayerView(item:queue:mode:)` 支持指定初始循环模式；分割结果页默认单曲循环，用户在播放器里切「列表播放 / 文件夹循环」后即在该批片段间连续播放。
- 移除了 DEBUG 的“结果页自动打开第一段”钩子，避免看起来像自动播放。

### iOS-V5.1.2 · 分割结果页可列表播放

- 结果页点任意一段打开播放器时，把同一批片段按段序作为播放队列传进去（`VideoPlayerView(item:queue:)`）。
- 播放器新增「显式队列」开关：调用方带了队列就不再被「同目录视频」覆盖，避免播放时串到整个视频库。
- 队列长度 > 1 且来自调用方时，标题右侧显示 `1 / 3` 段落位置，列表播放 / 文件夹循环的上下文一眼可见（视频库常规播放不受影响）。

### iOS-V5.1.1 · 导出进度与设置精简

- Settings 支持分组去掉「联系我们」，`openMail` 一并删除（法务文本里的邮箱常量保留）。
- 分割结果页的「导出」改成两段式反馈：写入相册时弹进度框（`正在导出` + `3 / 11 段` + 进度条 + 提示，挡住误触），全部写完后弹「导出完成 · 已把 N 段视频写入相册」确认框。
- 导出改为逐段计数，中途失败会保留已写入段数并提示「其余失败：原因」，不再只会 toast 一句。

### iOS-V5.1.0 · 一键分割视频改版

- 首屏重做成「说明卡 + 段数滑杆 + 从相册选片」三段式，布局对齐「一键提取人脸」页。
- 段数改用滑杆，默认 2 段、最多 20 段，受「每段至少 1 秒」约束时自动收窄。
- 选完片弹预估耗时确认框（段数、每段时长、预计耗时），点「开始分割」才真正开跑。
- 处理中复用提取人脸的深色蒙层 + 光球 + 百分比进度，可返回中断（已切片段丢弃，原片不动）。
- 完成页改成列表：每段显示时间范围与体积，点任意一段用视频库播放器直接播放；右上角「导出」一次把全部片段写进相册。
- 追加 15 条中英文案（滑杆上下限、确认框、进度、导出提示等）。

### iOS-V5.0.1 · 设置文案精简

- 「清理缓存」按钮改成「清理」，英文 Clear。
- 「关于 LeogotoPlay」入口改成「关于」（About），弹窗标题同步；该分组的表头从「关于」改成「支持 / Support」，避免表头与行重名。
- 顺手修掉 V5.0.0 脚本改造时遗留在设置页的 `L(L("…"))` 双层包裹（32 处），语言切换行为不变。

### iOS-V5.0.0 · 设置页对齐 macOS、Tab 改名、一键分割替换视频增强

- Tab 改名：`List` → `Library`，`Mine` → `Settings`（图标换齿轮），底部栏与页面标题同步；内置的 `List` 类文案（「回到 List 页…」等）一并改成 Library。
- Settings 重写为与 macOS 相同的单页：语言（默认 English，可切中文，全 App 即时生效）、功能选择（Library / Cut 至少留一个）、本地缓存实时大小 + 清理、导出与播放（清晰度、循环）、隐私政策、用户协议、联系我们（mailto）、给 App 评分、版本 + 检查更新、关于。
- 删除：登录 / 注册整卡（`LoginView`）、账号状态卡、视频库统计卡、旧的设置 sheet、`TabLayoutView`；账号仍由本地 `AuthStore` 初始化，但设置页不再有任何入口。
- 一键视频增强下线，替换为 macOS 端的「一键分割视频」：2–20 段按时间均分、每段至少 1 秒、先透传后重编码、进度、结果列表（时长 / 体积）、单段分享或存相册、整批存入视频库，临时产物退出页面即删。
- 新增 iOS 本地化基础设施 `IOSStrings.swift`（`L()` + 615 条中文→英文对照 + 隐私政策 / 用户协议中英文本），全 App 中文文案自动包成 `L()`，共改造 468 处、20 个文件。

### Mac-V4.3.7 · 窗口标题跟随分区

- 原来窗口标题固定是 App 名 `LeogotoPlay`，切到 Library / Cut 也一成不变。
- 改为 `NavigationSplitView` 上挂 `.navigationTitle(selection.title)`：Library / Cut / Settings 各显示自己的名字，同时把 Mine 里硬编码的 `.navigationTitle("Settings")` 收掉，避免两处打架。

### Mac-V4.3.6 · 侧栏改自绘行，彻底告别橙红选中

- 上一版用 `.tint` 压 List 的选中色，实测只对「程序设置的选中」生效：**用户鼠标点击时系统仍用窗口 accent 画橙红高亮**，所以点 Cut 还是橙的。
- 现在侧栏不再用 `List(selection:)`，改为 ScrollView + 自绘行（每行是 plain Button）：选中 = `unemphasizedSelectedContentBackgroundColor` 中性灰圆角块，未选中 = 透明；图标与文字在选中时转主色，未选中用 accent。点击/切换/首次进入三种路径下颜色完全一致，与系统 accent 彻底脱钩。

### Mac-V4.3.5 · 侧栏选中态改回中性灰

- 原来 List 选中行直接用 App 的橙红 accent 整行填充，太亮、压过白字。改为 `.tint(.unemphasizedSelectedContentBackgroundColor)`，选中态回到系统标准的中性灰，深浅模式自动适配。
- 选中行里的图标也不再是橙红：图标跟文字同色（`Color.primary`），只有未选中的行才用 accent，选中态彻底没有橙红色块和橙色图标。

### Mac-V4.3.4 · Me 改 Settings

- 「登录 / 注册」整张卡片删除：账号表单、登录态展示、退出按钮、错误提示一并移除，设置页只剩纯本地偏好（没有任何账号入口）。
- 语言从设置卡片里单独拉出来，成为页面第一张卡「Language」，一项一行，切换依旧立即生效。
- 第三个 Tab 从 `Me` 改名 `Settings`，图标换成齿轮（`gearshape`），页面标题同步为 Settings。

### Mac-V4.3.3 · 侧栏 Tab 行加高、字号放大

- 三个入口文字从系统默认 13pt 提到 16pt medium，图标 15pt semibold，比正文更醒目。
- 每行加 7pt 上下内边距，行高约 34pt，点击命中区更大，三行不再挤成一坨。

### Mac-V4.3.2 · Tab 名固定英文

- 侧栏三个入口只留 `Library` / `Cut` / `Me` 单行英文，删掉原来的中文副标题（视频库 / 剪辑台 / 我的），切到中文也不再出现中文 Tab 名。
- 同步清理：`MacSection.subtitle` 整个属性删除（侧栏不再有两行 Label）；Mine 页标题固定 `Me`；「功能选择」卡里的两行也改成纯 `Library` / `Cut`。
- 页面正文、设置项、工具窗口照旧跟随语言切换，只是 Tab 名不再翻译。

### Mac-V4.3.1 · 修：进 Me 反复弹隐私政策

- 现象：每次点侧栏 `Me` 都会弹一次「隐私政策」。
- 原因：`MacMineView` 的调试钩子写在 `.task` 里，而 `.task` 随页面每次出现重新执行；判断又读 `UserDefaults` 的 `mineShowPolicy`（启动参数会落进参数域），于是每进一次 Me 都命中一次。
- 修法：钩子改成「一次启动只消费一次」——`static debugSheetHooksConsumed` 做闸门，判断改用 `ProcessInfo.processInfo.arguments` 显式包含 `-mineShowPolicy` / `-mineShowTerms`，不再经 UserDefaults；正常启动（不带参数）永不触发。
- 顺带：`#if DEBUG` 包裹，Release 构建里整段不存在。

### Mac-V4.3 · 中英双语（默认英文，一键切换）

- Mine「设置」卡最上面新增「语言 / Language」分段选择：`English` / `中文`，默认 **English**，存在 `UserDefaults`（`app.language`），下次启动沿用上次的选择。
- 全站文案改成 key 直译：新增 `DesignSystem/MacStrings.swift`（`MacLanguage` / `MacLang` / `MacLanguageStore` / `T(_:_:)` + 421 条中文 → 英文对照表）。所有中文字面量统一包一层 `T("中文模板")`，插值换成 `{1}`、`{2}` 占位，英文查表替换、中文原样回填，避免 `String(format:)` 的 `%@`/`%lld` 类型坑。
- 切换即时生效：`MacRootView` 监听 `MacLanguageStore`，侧栏随 body 重算；详情区 `.id(language.current)` 重建，所有页面（视频库 / 剪辑台 / 我的 / 各工具页）当场换语言，不用重启。当前分区存进 `tab.selected`，重建后仍停在原分区。
- 工具窗口（一键分割 / 提取人脸 / 人脸打码 / 提取文字）在打开时按当前语言取值，中英文窗口标题、按钮、说明、进度、toast 全量一致；`NSOpenPanel` 的标题也走同一个 `T()`。
- 隐私政策 / 用户协议升级为双语文案（`MacLegal` 里中英各一份常量，按当前语言取）；「关于」「联系我们」「评分」「版本号」等 V4.2 行同样跟着语言走。
- 英文细节：`1 videos` 这类直接按单复数改写（`macSingularize`），`1 folder` / `1 video` / `1 part` 不再别扭。
- 受影响面：`T()` 覆盖了 555 处调用点、15 个文件；`MacCutView` 的热门工具从「按中文标题 switch」改成按 `ToolKind` 枚举分发，文案改动不再影响点击逻辑。

### Mac-V4.2 · 设置页补齐合规与支持入口

- Mine「设置」卡新增五块，按上架审核的实际要求排列：隐私政策、用户协议、联系我们、给 App 评分、版本号 + 检查更新。
- 隐私政策 / 用户协议是 App 内置文本页（`MacLegal` + `MacLegalSheet`，620×560 深色可滚动、可选中复制），按当前真实行为起草：全部本地处理、不上传视频与识别文本、无第三方统计 SDK、缩略图/草稿位置、临时成片关窗即删、语音识别只在本机、文件访问仅限用户主动选择的路径。
    - 上架审核时审核员无需外网即可读到政策全文，规避「没链接被拒」。
- 联系我们：`mailto:` 拼装带版本号主题的反馈邮件，没有可用邮件客户端时给 toast 兜底并提示收信地址。
- 给 App 评分：`SKStoreReviewController.requestReview()`；开发版 / 非 App Store 分发不会弹框，会 toast 说明「上架后才出现」。
- 版本号：直接读 Info.plist 的 `CFBundleShortVersionString` / `CFBundleVersion`（当前 v0.1.0（1）），不再写死；右侧「检查更新」暂无服务端，比对本地版本后提示「当前已是最新版本」。
- 原来的「关于 LeogotoPlay」只留一句定位描述（本地视频管理与剪辑 · macOS），版本信息移到独立的「版本号」行。
- 调试钩子：`-mineShowPolicy YES` / `-mineShowTerms YES` 可直接弹出对应文档页，省去手点。

### Mac-V4.1.0（5）· Cut 产物关窗即删，本地不留临时文件

- 一键分割结果列表去掉每段右侧的「在 Finder 里定位」文件夹图标：临时分段只用于预览、存入视频库、导出，不再把临时路径暴露给用户。
- 分割页关窗清理改成 `onDisappear` 兜底：点「关闭」或直接按窗口红点关，都会把整段临时目录（`mac-split-<uuid>/`）删干净；「重新分割」也会先清上一轮。
- 一键人脸打码同样处理：关窗（含窗口红点）删除临时成片，「再打一次」先删上一轮再回选片页，连续打码不会在临时目录里堆文件。
- App 退出兜底：`willTerminate` 里扫一遍 `$TMPDIR`，把 `mac-split-*` / `mac-face-mask*` 的残留一并删掉（窗口没关就直接退出的情况）。
- 结论：只有用户主动「存入视频库」或「导出到文件夹」才会真正留下文件，其余处理产物一律随窗口/App 消失。

### Mac-V4.0.0（5）· Mine 精简 / 本地缓存 / 功能选择 / 应用图标 / 视频库文案

- Mine「设置」卡里删掉四项：「默认导出清晰度」「播放时循环」「iOS 端剪辑后自动存入相册」「本地文件位置」，只留缓存与关于。
- 「缩略图缓存」改名「本地缓存」，右侧实时显示缓存占用（缩略图目录磁盘大小，2 秒刷新一次），清理缓存后立刻归零。
- 新增「功能选择」卡（仿 iOS `TabLayoutView`）：Library / Cut 两个开关，存 `UserDefaults`（`tab.list.visible` / `tab.cut.visible`），侧栏按开关实时过滤；关掉当前所在分区会自动跳到还留着的那一个，两个都开不了最后一项——至少保留一个（关到只剩一个时另一个开关置灰）。
- macOS App 补上与 iOS 一致的应用图标：从 iOS `AppIcon.png`（1024）按 Big Sur 网格（824 圆角方、半径 185、四周 100 透明边）生成 16…512@2x 十档，放进 `apps/macos/Sources/Resources/Assets.xcassets/AppIcon.appiconset`，同时补了 `AccentColor`（避免 actool 警告），pbxproj 登记 asset catalog；`CFBundleIconFile = AppIcon`，Dock 与 Finder 里都能看到橙红播放三角。
- 全代码「素材库」统一改「视频库」：macOS / iOS / Core 的用户可见文案与注释、iOS `Info.plist` 相册权限说明、README 一并替换（含侧栏副标题 Library · 视频库）。
- 调试：`defaults write com.leogotoplay.mac tab.cut.visible -bool false` 可直接验证侧栏只剩 Library / Mine；重新设为 true 恢复。

### Mac-V4.0.0 · Cut 一键提取人脸

- 参考 iOS 端 `FaceExtractService` / `FaceExtractView` 落地 macOS 版：`Cut` 页「一键提取人脸」不再提示「macOS 端开发中」，改成打开独立的提取窗口（`MacFaceExtractWindowManager`，1060×808，深色、可缩放、关窗即释放）。
- 提取算法与 iOS 同源：`AVAssetReader` 按取帧间隔跳帧 → `Vision` 检测人脸（`VNDetectFaceCaptureQualityRequest` GPU → CPU → `VNDetectFaceRectanglesRequest` GPU → CPU → Core Image 逐级降级）→ 同一张脸用「时间窗 + IoU / 中心距离」归并、只留质量最高一帧 → 按 3:4 竖图裁切（高取 `max(脸高 × 2, 120)`，中心上偏 0.15 脸高）→ 最多 80 张，按时间排序。
- 取帧间隔沿用 iOS 的 1…10 秒滑杆，值存 `UserDefaults`（key `face.extract.interval`）；确认框先跑一次中间帧实测本机单帧耗时，再给出「视频 00:20 · 每 1 秒 1 帧 · 20 帧」与「按本机速度预计需要 约 N 秒」。
- 处理中是全屏进度蒙版（百分比 + 进度条 + 停止提取 → 二次确认），取消走 `Task.cancel`，`AVAssetReader` 立刻停下，原视频不动。
- 结果页：`共 N 张 / 时长 / 3:4 裁切` 三颗信息胶囊 + 5 列 3:4 网格（左下角角标是该帧时间码），点开全屏预览，右上角可「再提一次」。
- macOS 没有相册，保存改成「导出到文件夹…」：`NSOpenPanel` 选目录 → 自动建 `人脸提取-yyyyMMdd-HHmmss` 子文件夹 → 写 JPG（≥ 0.92 质量），完成后弹提示并直接在 Finder 里定位。
- `MacFaceExtractor` 与 iOS 版唯一的结构差异：`UIImage` 换 `NSImage`、相册写入换文件写入；其余常量（`maxFaces 80`、`minFacePixels 48`、估时 clamp 2…900 秒）保持一致。
- 调试钩子：`-faceExtractTestURL /path/x.mp4`（开窗直接载入该视频，省掉驱动 `NSOpenPanel`）、`-faceExtractSkipConfirm YES`（跳过确认框直接跑）、`-faceExtractExportDir /tmp/face_out`（跑完自动导出到该目录）。

### Mac-V4.0.0（4）· Cut 一键分割视频

- 热门工具第四格「一键视频增强」改成「一键分割视频」（图标 `scissors`），点开独立窗口（`MacVideoSplitWindowManager`，1000×828，深色、可缩放）。
- 交互：选片 → 「分成几份」（2/3/4/5/6 五颗胶囊快捷选择 + 手动加减号，范围 2–20，选中值记在 `UserDefaults` key `split.parts`）→ 分段预览列表（每段「序号 · 起止时间码 · 时长」）→ 确认框给「时长 · 每段约 X 秒 · 预计用时」→ 进度蒙版可停 → 结果页。
- **太短的拦截**：任意一份分不到 1 秒时（`时长 / 份数 < 1.0`），分段预览里直接出红字「视频长度太短：00:01.2 分成 2 份，每段不到 1 秒。建议去剪辑页面手动编辑」，底部「开始分割」置灰不可点。
- 切割方式：`AVAssetExportSession` 走 `AVAssetExportPresetPassthrough` 纯转封装（不重编码，实测 22 分半 333MB 的片子切 4 份不到 12 秒，每份时长精确到 337.48 秒、首尾总和与原片一致），透传失败才退回 `HighestQuality` 重编码兜底。
- 结果页：每段「序号 / 第 N 段 / 起止时间码 + 时长 + 体积」一行，行内可「预览」（内嵌 `MacPlayerSurface` 浮层）和「在 Finder 里定位」；顶栏两个出口——**存入视频库**（逐段 `library.importExport`，标题「原片名 N」）和**导出到文件夹…**（`NSOpenPanel` 选目录，按「原片名-N.mp4」拷出去）。
- 临时分段落在 `FileManager.temporaryDirectory/mac-split-<uuid>/`，关窗时（含点「关闭」）一并清掉，不会留垃圾。
- 时间码用带一位小数的 `splitStamp`（`00:03.3`），整秒会让「每段 3.3 秒」看起来对不上。
- 调试钩子：`-videoSplitTestURL /path/x.mp4`、`-videoSplitSkipConfirm YES`、`-videoSplitParts 3`（注意走的是启动参数，会覆盖界面上的份数）。

### Mac-V4.0.0（3）· Cut 一键提取文字

- 参考 iOS 端 `TextExtractor` / `TextExtractView` 落地 macOS 版：Cut 页第三颗「一键提取文字」开独立窗口（`MacTextExtractWindowManager`，1000×808，深色、可缩放），结构照搬「选片 → 两项开关 → 确认 → 进度 → 结果」。
- 两条链路：**画面文字**用 `AVAssetReader` 每 0.5 秒抽一帧走 Vision OCR（accurate、zh-Hans + en-US、开语言纠错），连续相同字幕按归一化 + 编辑距离合并；**声音转文字**先 `AVAssetPresetAppleM4A` 导出音轨，按 30 秒切片灌进 `SFSpeechAudioBufferRecognitionRequest`，片段按 0.7 秒停顿并句后还原成时间码。
- macOS 特有的坑：语音识别要在 `Info.plist` 里带 `NSSpeechRecognitionUsageDescription`（已加，含 zh-Hans 本地化文案）。**未签名的裸二进制启动会被 TCC 直接 SIGABRT**，必须用 `open -n <app>`（或 Xcode 运行）才会正常弹权限框；用户拒绝授权时结果页只提示「语音识别不可用」，不崩。
- 语言自动判定：先拿前 10 秒分别喂 zh-CN 和 en-US 两个识别器，谁认出来的字数多用谁（实测英语片子用中文模型只会出「放屁」这种两字乱码，切到 en-US 后整段准确率就正常了）；在线识别优先（准确度高），没网再退回端上识别。
- 合并优化（比 iOS 多一步）：字幕逐字浮现时，短句整段落在长句里也判为同一句（归一化后 `contains`），避免同一句反复出一串递增的条目。
- 结果页：`共 N 条 / 画面 N / 语音 N` 三颗胶囊、每行时间码 + 来源徽标（画面文字 / 语音转写）+ 单条复制、全选复制、导出 txt。
- 调试钩子：`-textExtractTestURL /path/x.mp4`、`-textExtractSkipConfirm YES`、`-textExtractScreenOnly YES`（只跑画面，注意会写死 `text.extract.speech=false` 到 UserDefaults，需 `defaults delete com.leogotoplay.mac text.extract.speech` 恢复）、`-textExtractLocale en-US`（跳过语言探测强行指定）。

### Mac-V4.0.0（2）· Cut 一键人脸打码

- 参考 iOS 端 `FaceMaskService` / `FaceMaskView` 落地 macOS 版：Cut 页第二颗「一键人脸打码」开独立窗口（`MacFaceMaskWindowManager`，1060×828，深色、可缩放、关窗即释放），结构照搬「选片 → 方式 → 确认 → 进度 → 结果预览」。
- 处理链与 iOS 同源：`AVAssetReader` 逐帧解 BGRA → 每 2 帧一次 Vision 人脸检测（720 长边缩放，失败退 Core Image）→ `MaskFaceTracker` 按 uuid + 中心距离串轨迹、框按 0.28 外扩、同帧重叠 > 0.6 的只留一条 → 四种遮挡（马赛克块 = 脸宽/12、高斯半径 = 脸宽 0.09、纯色 `#0D0D0F`、模糊 + 35% 噪点）→ `AVAssetWriter` H.264 重编码（码率 = 像素×帧率×0.10，下限 2 Mbps）。
- 音频单独走一遍 `AVMutableComposition` + `AVAssetExportPresetPassthrough` 封装，因为 `AVAssetWriter` 的音频透传输入在 mp4 上 `canAdd` 会返回 false（iOS 端踩过的坑，macOS 一样）。
- 打码方式四选一（马赛克 / 高斯模糊 / 纯色黑块 / 模糊+轻噪点），选中即写 `UserDefaults`（key `face.mask.style`），下次进来还是上次那个；确认框给「时长 · 方式」和本机估时（macOS 按 1.0 + 时长×0.30 秒估，实测 20 秒片子约 5–8 秒跑完，比 iOS 估时公式快约 3 倍）。
- 结果页：`检测到 N 个人 / 时长 / 方式` 三颗胶囊 + 内嵌播放器（`MacPlayerSurface` + 播放键 + 可拖动进度条，一拖就暂停，方便停下来检查某一帧有没有漏打）。
- 保存两条路：**存入视频库**走 `library.importExport(fileURL:title:)`（跟编辑器导出同一条链路，落进 `Media/`、自动生成封面）；**另存为…** 走 `NSSavePanel`（默认文件名「原片名-打码.mp4」），导出后直接在 Finder 定位。
- 调试钩子：`-faceMaskTestURL /path/x.mp4`（开窗直接载入）、`-faceMaskSkipConfirm YES`（跳过确认框）、`-faceMaskStyle pixelate|blur|solid|blurNoise`（指定打码方式）。

### Mac-V3.1.25 · 视频卡片 / 列表行末尾加播放图标

- 宫格卡片：在「体积 · 时长」这行尾部加 `play.circle`（11pt，白 35% 透明度），与左侧信息行同一基线。
- 列表行：行尾（`Spacer` 之后）加同款 `play.circle`（16pt，白 35%），和搜索页结果行的样式一致，一眼能看出「点一下就能播」。

### Mac-V3.1.24 · 顶栏按钮组左移，右边与内容区对齐

- 顶栏四颗（搜索 / 从相册导入 / 导入视频 / 新建文件夹）收进一个 `HStack`，尾侧加 10pt 内边距，整组往左挪，右边缘落在内容区的 pagePadding 线上，与下面的卡片、「新建」链接对齐。
- 加 `fixedSize(horizontal: true)` 防止顶栏宽度紧张时把「从相册导入」压成「从相册…」；胶囊左右内边距同时从 9pt 收到 7pt，腾出空间又不截字。
- 代价说明：macOS 顶栏 item 自带约 13pt 右内边距，且 padding 超过 6pt 左右会被顶栏裁掉，所以对齐精度只能做到像素级近似（实测按钮右缘与卡片右缘差 1–2pt）。

### Mac-V3.1.23 · 搜索改成独立页面

- 顶栏加一颗放大镜按钮（`搜索`），点了不再就地过滤列表，而是整块切到搜索页：左「‹ 返回视频库」、中间搜索框（进页自动聚焦，带清空 ×）、右侧结果计数、下方结果列表；Esc 也能退出。
- 搜索范围是全库：根目录 + 所有文件夹，按标题不区分大小写匹配，结果行显示「文件夹名 · 体积 · 时长」，单击直接进播放器。
- 三态：没输入 → 「搜索视频库里的视频」提示；有输入但无匹配 → 「没有找到匹配的视频」，并把关键词回显在副文案里；有匹配 → 列表。
- 同时去掉原来的 `.searchable` 就地搜索，`displayedVideos` 不再按搜索词过滤，视频库页恢复「本文件夹全部视频」。
- 验证：点放大镜 → 搜索页出现且输入框有光标；粘贴 `S01E08` → 「1 个结果」+ 单行；粘贴 `zzzz` → 「没有找到匹配的视频」；‹ 返回回到 Library 首屏。

### Mac-V3.1.22 · 导入成功提示不消失（bugfix）

- 病因：`importTemp` 里是 `toast = "已导入「X」"`，直接赋值、只设文案不启动计时器——其它提示都走 `showToast`（1.6s 后自动清空），唯独导入成功这条漏了，于是文案一直挂在窗口底部。
- 改法：导入成功改调 `showToast("已导入「X」")`，与其它提示同一条通道。
- 顺带加固 `showToast`：原来用「当前文案是否还等于自己」判断，连续两次弹同一句（比如同标题导入两次）时，先到的计时器会把新提示提前抹掉；改成自增 `toastToken`，只有最新一次弹的计时器能清空。

### Mac-V3.1.21 · 删除文件夹二选一 + 子文件夹空页不再占位 + 工具栏主题高亮

- 删除文件夹改成一个自绘弹框（`MacFolderDeleteSheet`），把原来「删了才知道视频去哪」的选择提前摆出来：①「删除文件夹和里面的视频」（红色，注明视频会从磁盘删掉、不可恢复）②「只删文件夹，视频移到根目录」（主题色，注明视频保留在未分类里）。文件夹里没有视频时只留一个「删除文件夹」+ 取消。长按面板的「删除」和两个右键菜单原来的两条删除项都收敛到这一个入口。
- 进入子文件夹后如果没有子文件夹，整块「文件夹 / N 个文件夹 / 空态提示 / 新建入口」全部不渲染，页面直接是视频区；建子文件夹仍走顶栏「新建文件夹」（创建时已带当前文件夹作父级）。
- 顶栏三个按钮（从相册导入 / 导入视频 / 新建文件夹）换成主题色胶囊样式 `MacAccentToolbarButtonStyle`：白色文字 + 图标、淡白 12% 胶囊底、无描边，按下加深到 20%；`.labelStyle(.titleAndIcon)` 保证图标和文字都在，不退回纯图标。
- 验证：顶栏三颗胶囊显示「从相册导入 / 导入视频 / 新建文件夹」；进入 0 子文件夹的空文件夹，页面只剩「视频」区；长按 4444 → 删除 → 弹框同时给出「删除文件夹和里面的视频」与「只删文件夹，视频移到根目录」，取消后 `library.json` 无变化。

### Mac-V3.1.20 · 长按文件夹：重命名 / 移动 / 删除 + 首页只列根文件夹

- 长按（或右键）文件夹弹三项面板：重命名 / 移动 / 删除，面板头部显示文件夹名，样式与视频那套长按面板一致。沿用 `MacPressHoldOverlay`（自绘 0.55s 计时 + hover 高亮 + 右键走同一入口），`MacFolderRow` 新增 `onLongPress` 参数。
- 删除走二次确认，文案说明「里面的 N 个视频会保留在「未分类」里；文件夹本身不可恢复」，确认后 `deleteFolder(id, deleteVideos: false)` 并 toast。
- 移动复用 `MacMoveSheet`，新增 `title` / `rootTitle` 两个默认参数（视频那条调用行为不变），文件夹版标题「移动文件夹」、根项文案「根目录」，列表里排除自己；`LibraryStore.moveFolder(_:to:)` 改 `parentID` + 双向 `touchFolder` + 持久化，并带上溯 128 层的环路保护，防止把文件夹移进自己的子孙里。
- 顺带修掉一个连带问题：首页「文件夹」区原来遍历 `library.folders`（全量），导致子文件夹同时出现在首页和父文件夹里；改为 `subfolders(in: nil)`，计数文字同步，首页只列根层文件夹。
- 验证：长按 111 → 面板出现（重命名 / 移动 / 删除）→ 移动 → 选 001 → `library.json` 里 111 的 `parentID` 写入 001 的 id、001 的「4 个文件夹」变「5 个文件夹」；首页清单不再重复列出子文件夹（12 个里只显示 7 个根文件夹）；验证后已还原 `library.json`。

### Mac-V3.1.19 · 子文件夹里新建文件夹没反应（bugfix）

- 病因：`新建文件夹` 一直以 `parentID = nil` 建在根目录，而进入文件夹后页面只渲染「文件夹内视频」，不看根目录列表——文件夹其实建出来了，但当前页面一个像素都不变，看起来就是「点了没反应」。
- 改法一：创建时传当前 `openFolderID` 作父级，子文件夹里新建就落在当前文件夹下；首页新建仍落根目录。
- 改法二：文件夹视图补上「文件夹」区（列出 `subfolders(in: openFolderID)`），空时给一条「在当前文件夹下新建一个子文件夹」入口，新建成功后该行立刻出现在当前页。
- 改法三：创建成功弹一条「已创建文件夹「X」」toast，不靠肉眼猜。
- 验证：进入 001 → 新建 → 填名 → 创建，`library.json` 里 folders 由 7 涨到 8、带 `parentID` 的由 0 变 1，页面顶部出现「文件夹 1 个文件夹」和新建的那一行；验证后已把 `library.json` 还原成 7 个文件夹的原状。

### Mac-V3.1.17 · 文件位置前加「文件位置：」

- Library 首页那行小字改为「文件位置：<视频库 Media 绝对路径>」，复制按钮位置不变。

### Mac-V3.1.16 · Library 卡片缩小一半 + 顶部显示存储路径

- 视频宫格单元格尺寸减半：`LazyVGrid` 自适应列宽由 190–300pt 收到 130–168pt，卡片内边距 8→6、标题 13→11.5pt、meta 10→9.5pt；meta 只留「体积 · 时长」，宽度不够时不再挤三段。列表行同步收窄：缩略图 56→44、竖向内边距 10→8。
- Library 首页标题下的小字由「N 个视频 · N 个文件夹 · 体积」换成「文件位置：」+ 视频库视频目录绝对路径（`/Users/<user>/Library/Application Support/LeogotoPlay/Media`，中间省略、可选中），右侧一个复制按钮：点一下写入 `NSPasteboard`，底部弹出「路径已复制」并 1.6 秒自动消失；进入子文件夹后这行不再出现，改显示该文件夹的「N 个视频 · 体积」。
- 验证：截图确认路径与图标显示、卡片宽度约为原来一半；点复制后 `pbpaste` 输出即视频库 `Media` 绝对路径。

### Mac-V3.1.15 · Library 视频区：宫格/列表切换 + 去箭头 + 长按四项操作

- 视频区标题右侧加分段切换（`@AppStorage("libraryVideoLayout")`，`grid` / `list` 持久化）：宫格用 `LazyVGrid` 自适应 190–300pt 列宽，列表用整行 `MacVideoRow`，切换即生效。
- 宫格卡片缩略图改用 `Color.clear.aspectRatio(16/10)` + `GeometryReader` 钉死比例：竖屏素材不再把卡片撑高、图片也不再盖住上下文字。
- 列表行去掉右侧 `chevron.right`；文件夹行保留箭头（那里确实是导航）。
- 长按视频（卡片和行都支持）弹出操作面板：播放 / 重命名 / 移动到文件夹 / 删除，点空白处收起；右键弹同一套面板。
- 踩坑一：SwiftUI 的 `onLongPressGesture` 和 `simultaneousGesture(LongPressGesture)` 在这些行上收不到长按（单击正常），`contextMenu` 也不稳定。改成自建 `MacPressHoldOverlay`：一个 `NSView` 用 `DispatchWorkItem` 自己计时 0.55s，抬起取消、拖动超 8pt 取消，同时接管 hover 高亮。`NSViewRepresentable` 必须实现 `sizeThatFits` 返回父级提议尺寸，否则这个 overlay 宽高都是 0，鼠标事件一个都进不来。
- 踩坑二：操作面板没用 `confirmationDialog`——macOS 上它按系统 alert 排版，四个动作 + 取消被挤成三键样式，「移动到文件夹」直接被吃掉。改成自绘浮层：半透明遮罩 + 268pt 卡片 + 四行按钮（删除红色、hover 高亮）。
- 验证：宫格 / 列表两种渲染分别截图确认、列表行无箭头；对 `AXRadioGroup` 的第二个按钮做 `AXPress` 后 `libraryVideoLayout` 由 `grid` 变 `list` 且视图立即切成整行；长按卡片、长按行都弹出四项面板，面板「播放」能打开播放窗口、「移动到文件夹」能拉起选文件夹的 sheet。

### Mac-V3.1.14 · 界面语种改为简体中文

- Info.plist 里 `CFBundleDevelopmentRegion` 改成 `zh-Hans`，并声明 `CFBundleLocalizations = [zh-Hans, en]`，工程 `developmentRegion` / `knownRegions` 同步更新。
- 新增 `Sources/Resources/zh-Hans.lproj/InfoPlist.strings`（并登记进 Resources 构建阶段）：只有声明还不够，AppKit 需要真实存在的本地化目录，否则仍然按英文去取系统文案。
- 结果：系统级文案（绿点缩放的「缩放 / 将窗口移到屏幕左侧 / 将窗口移到屏幕右侧」、菜单栏「文件 / 编辑 / 显示 / 窗口 / 帮助」、关于/服务/隐藏等）都变中文，实测 `Bundle.main.preferredLocalizations = zh-Hans`。

### Mac-V3.1.13 · 关窗即停播

- 点左上角红叉关掉播放窗口后，原来 `AVPlayer` 还活着（窗口只是 `orderOut`，`isReleasedWhenClosed = false`），音频会继续在后台响。
- 现在 `MacPlayerWindowManager.windowWillClose` 发一条 `MacPlayerWindowWillClose` 通知（携带窗口），播放页比对是自己的窗口就 `pause()`，实测关窗瞬间 `rate 1.0 → 0.0`、`isPlaying` 同步为 false。

### Mac-V3.1.11 · 空闲 3 秒自动隐藏（不再区分全屏）

- 无论全屏还是窗口模式，鼠标 / 点击静置满 3 秒，「操作面板 + 钉子」一起收起；鼠标一动或单击立刻回来。
- 窗口模式和全屏模式一样，3 秒空闲后鼠标指针也一起隐藏（用系统的 `NSCursor.hide` 计数实现，不是每帧换透明光标——后者会被窗口的 cursor rect 抢回去，指针就会闪、抖）。
- 窗口模式下标题保留（窗口需要能认出来是哪条片子）；全屏模式连标题一起收，只留画面；鼠标指针只在全屏时藏。
- 收起期间控制条不拦截点击，画面任意位置单击照样播放/暂停。

### Mac-V3.1.9 · 全屏空闲自动隐藏

- 全屏播放时，鼠标 / 点击静置满 3 秒，「操作面板 + 钉子 + 标题 + 鼠标指针」一起消失，只剩画面；鼠标一动或单击立刻回来。
- 指针用全透明光标实现（隐藏期间每 60ms 重设一次，避免被窗口光标重设顶回去），不使用 NSCursor.hide，不会漏到系统。
- 非全屏不受影响（仍按「鼠标在窗口内就显示」）。
- 隐藏期间控制条不拦截点击，画面任意位置单击照样播放/暂停。

### Mac-V3.1.8 · 视频铺满窗口 / 钉子与上边右边等距

- 画面不再让出 28pt 的标题栏安全区：播放区铺到窗口四条边，视频按「覆盖窗口」等比放大并从中心裁切，上下左右都不再出现黑边，标题文字直接压在画面上（深色渐变托底保证可读）。
- 钉子微调到与窗口上边、右边留白一致（实测两边都是 15.5pt）。

### Mac-V3.1.7 · 面板随整个播放区显隐 / 钉子居顶

- 显隐规则统一成一条：鼠标只要在播放器窗口内，操作面板和钉子就一起出现；鼠标移出窗口，两者一起淡出。不再要求先把鼠标移到控制条上。
- 钉子从标题文字那一行挪到窗口顶部 28pt 的标题条里垂直居中，上下留白一致，和红黄绿三个按钮同一行。

### Mac-V3.1.6 · 钉子与操作面板同进同退

- 「在最前」钉子不再常显：它现在跟操作面板共用同一套显隐条件。未置顶时，鼠标停到面板上，面板和钉子一起出现；「在最前」时，鼠标进入播放器任意位置两者一起出现；鼠标离开，两者一起淡出。

### Mac-V3.1.5 · 钉子朝向 / 面板顺滑拖动 / 悬停判定修正

- 钉子朝向重做：未置顶时钉子横倒、针尖朝左；点击「在最前」后钉子竖起来、针尖朝下钉住。
- 修好悬停判定的坐标换算：SwiftUI 宿主视图本身是 flipped 的，之前又反了一次 y，导致鼠标真正停在面板上时判定成「不在面板上」——面板唤不出来，自然也就拖不动。现在按 `contentView.isFlipped` 判断，面板区域完全对齐。
- 拖动顺滑：拖拽改用播放区固定的命名坐标空间，位移取「当前鼠标位置 − 按下位置」，不再受面板自身位移干扰；拖动期间冻结 hover 轮询，避免每 60ms 的状态写入打断手势。
- 拖动范围放开到整个播放区，四周留 12pt，上下左右都能停靠。

### Mac-V3.1.4 · 单击播放暂停 / 面板真的能拖 / 最前时面板与钉子一起显隐

- 单击画面播/暂停（延迟 0.25 秒执行，双击随即取消单击），双击进入或退出全屏。
- 修好面板拖动：之前拖动层被面板底色挡住，改成把拖动手势挂在面板圆角底色上；按钮、滑杆照常点击，空白处按住可拖，范围限制在窗口内。
- 鼠标显隐改用 60ms 轮询 `NSEvent.mouseLocation`：以前依赖 SwiftUI 的 `onHover`/`onContinuousHover`，独立窗口里收不到事件，面板一直不响应。
- 「在最前」状态下：鼠标进入播放器区域→面板和钉子一起出现；移出窗口→两者一起淡出。未置顶时钉子常显、面板仍只在鼠标停在面板上时出现。
- 钉子悬停文案也改由指针位置驱动，去掉系统 tooltip 避免和自绘气泡打架。

### Mac-V3.1.3 · 面板随鼠标显隐 / 双击全屏 / 面板可拖动 / 钉子朝向

- 底部控制面板随鼠标进出淡入淡出：鼠标进入面板范围整块按钮一起出现，离开后 0.35 秒整体淡出，画面恢复干净。
- 双击画面进入全屏，全屏下再双击退出（`toggleFullScreen`）。
- 面板可在播放区内自由拖动，位置限制在窗口内、拖到哪就在哪停。
- 置顶钉子朝向修正：未置顶时钉子侧向内侧，置顶（在最前）后转正竖直。

### Mac-V3.1.2 · 播放列表侧边栏 / 去画中画 / 钉子转 90°

- 播放列表改为右侧侧边栏：从窗口右缘滑出、占满高度、半透明深底，标题带数量、右上角关闭按钮，当前播放那条高亮；点空白处也能收起。
- 设置面板删掉「画中画」整行及其图标，只保留「重置」。
- 置顶钉子：悬停变色并在图标左侧浮出文字气泡「在最前 / 取消最前」，点击后钉子转 90°（原来 45°），窗口层级在 `.floating` 与 `.normal` 间切换。

### Mac-V3.1.1 · 播放列表顺序播放 / 设置面板 / 置顶钉子

- 播放列表取「当前视频所在文件夹」的全部视频，按创建时间倒序；一条播完自动接文件夹里的下一条（最后一条播完才停），循环播放开关优先。
- 设置按钮改为自绘深色面板（点面板外即可收起）：速度滑杆 + 0.5x/1.0x/1.5x/2.0x 快速档、循环播放开关、旋转（左转/右转/水平翻转/垂直翻转）、画中画、重置。
- 旋转/翻转按素材原始尺寸重算画幅：转 90°/270° 时按旋转后的宽高重新 fit，不会把画面裁掉。
- 右上角新增「在最前」钉子：悬停变主题色，点击后钉子转 45° 且窗口升到 .floating，再点取消；提示文字随状态在「在最前 / 取消最前」间切换。

### Mac-V3.1.0 · Library 播放器改独立窗口 + 悬浮控制面板

- 点 Library 里的视频行（Cut 页同样）不再弹 sheet，改为独立播放窗口：黑底、标题居中在顶部、窗口标题栏透明。
- 画面用 `AVPlayerLayer` 的 `resizeAspect`，任意尺寸的视频都按原始比例缩放居中，左右/上下自动留黑边；窗口拉伸时实时跟着变。
- 底部悬浮控制面板（对齐参考稿）：静音/音量滑杆、上一个、播放/暂停、下一个、截取当前帧、播放设置（0.5×–2× + 循环播放）、播放列表；下方细进度条，左右是 `00:00:02` 这种时:分:秒时间。
- 空格键播放/暂停；截帧存到「图片/LeogotoPlay/截图-时间.png」；右上角画中画按钮（系统支持时可用）。

### Mac-V3.0.4 · 最近编辑格子强制正方形

- 卡片自身写死 `.frame(width: 128, height: 128)` + `clipShape`，不再依赖外层 proposal 或 `aspectRatio`，内容（缩略图比例、长标题、角标）再怎么撑也不会变长方形。
- 边长收成常量 `MacRecentProjectCard.side`，宫格列宽也读这个常量，两处永远一致，改一个数就能整体缩放。

### Mac-V3.0.3 · 最近编辑格子缩小一倍（固定 128pt）

- 格子边长钉死 128pt（原来 256pt），尺寸不随窗口变化，只有列数随宽度增减。
- 内部排版跟着收：标题 11pt、时间 9pt、段数角标 9pt、时长角标 9pt、「…」15×13，`minimumScaleFactor(0.7)` 保证「11-27 (01)」这种名字不截断。
- 圆角 14→12，图标 22→16；列间距 12→10。

### Mac-V3.0.2 · 最近编辑改真正方形宫格

- 原来用 `LazyVGrid` + `.aspectRatio(1, .fit)`：列宽一拉，行高却按缩略图内容比例算，实际渲染出来是宽高比 1.14 的长方形（实测 256×224pt）。
- 换成自定义 `Layout`（`MacSquareGrid`）：按可用宽度算列数，每格边长直接等于列宽，交给格子的 proposal 就是正方形，内容怎么变都不会走形。
- 列数随窗口宽度自适应（边长 208–320pt 之间，超上限就多排一列），纵向可滚动。

### Mac-V3.0.1 · Library 页对齐 iOS 列表版

- 文件夹从卡片宫格改成一行一条：橙色文件夹图标 + 名字 + 「N 个视频 · M 个文件夹」+ 右侧箭头，点行进入；右键仍是打开/重命名/删除两档。
- 视频从 16:10 卡片宫格改成一行一条：56pt 缩略图 + 名字（收藏带心标）+ 「体积 · 日期 · 时长」+ 右侧箭头，点行弹播放器；右键菜单（收藏/重命名/移动/在 Finder 显示/删除）原样保留。
- 两个区块的小标题带上 iOS 那套计数：文件夹显示「N 个文件夹」，视频显示「N 个 · 总体积」。
- 搜索（工具栏 searchable）、导入视频/从相册导入、新建文件夹、播放器保持不变。

### Mac-V3.0.0 · List→Library + 最近编辑正方形格子

- 全端把 List 改名 Library：macOS 侧栏条目变成「Library / 视频库」，Library 页标题、iOS 的 Tab 名 / 导航标题 / Mine 里的开关文案一起改（内部标识沿用 `case library`，iOS 的 AppStorage key 不动，老用户的开关设置不会丢）。
- 「最近编辑」每个格子固定正方形（`aspectRatio(1, .fit)`）：缩略图铺满，标题和时间压在底部渐变上，段数角标左上、时长角标右上、「…」右下，格子大小只随窗口列数变。
- Library 页顶部补一条统计卡（视频数 / 占用空间 / 总时长），对齐 iOS 布局；搜索、导入视频、新建文件夹、播放器沿用原有实现。
- 项目名显示位统一：窗口标题栏显示项目名，编辑页左上角那处去掉（避免同一个名字出现两次）。

### Mac-V2.9.6 · 标题栏去标题

- 剪辑窗口的标题栏不再显示项目名（`window.title = ""` + `titleVisibility = .hidden`），项目名只在编辑页左上角显示一处，不再重复。
- 顺带去掉为同步窗口标题加的 `macProjectRenamed` 观察者；编辑页顶部标题仍随首页改名实时更新。

### Mac-V2.9.5 · 最近编辑宫格 + 项目管理

- 「最近编辑」从横排卡片改成 `LazyVGrid` 自适应宫格（每格 208–320pt）：窗口拖宽自动多排一列，拖窄自动回收，纵向随页面滚动，一屏能看完整个列表。
- 每格右下角加「…」：点击弹小菜单，含「重命名」「删除（红字）」；删除仍走原来的二次确认。
- 新建项目默认标题 `11-27 (01)`：`月-日` + 当天第几个项目（两位起）。编号取「当天已用最大号」和「当天新建数」的较大者 +1，改过名的项目也占号，不会撞号。
- 项目名就是剪辑窗口标题（原来是「新建剪辑」/「剪辑 · 名字」），编辑页顶部继续显示同一个名字；首页改名后已打开的窗口和编辑页标题实时跟着改（`macProjectRenamed` 通知 + `MacProjectStore.rename`）。

### Mac-V2.9.4 · 导出面板文案收敛

- 摘要行改成 `导入视频参数：分辨率：1920×1080，帧率：60fps，码率：1.26 Mbps`，与其它行标题左对齐（字号 11.5、单行，按容器宽度自动缩一点）。
- 这一行改为描述源片本身（新增 `sourcePixelSize` / `sourceBitrateMbps`），不随下面四项变化；去掉格式项。
- 行标题「视频码率」→「码率」、「视频格式」→「格式」；说明卡标题仍是「视频码率」「视频格式」，不受影响。

### Mac-V2.9.3 · 导出面板四项配问号 + 「当前视频配置」行 + 默认取源片参数

- 「分辨率」「视频格式」也加上「?」，与帧率、码率一起，四项都可以点开看说明；说明卡统一说明「它是什么 / 对体积和清晰度的影响 / 怎么选」。
- 新增一行（在「导出至」下方、「分辨率」上方）：`当前参数： 分辨率：1920×1080｜帧率：60 fps｜码率：1.26 Mbps｜格式：MP4（H.264）`，随下面四项实时变——换分辨率/帧率/码率档、填自定义码率、切格式都会立刻刷新。
- 打开导出面板时，四项默认就是源片参数：
  - 分辨率：源短边 ≈1080 → 1080p、≈720 → 720p、其它（竖屏、方形、非标）→ 原始（直接沿用源尺寸，标题里带实际像素）；
  - 帧率：跟随源；
  - 码率：推荐（按源码率 × 面积比折算，约等于源码率）；
  - 视频格式：源片是 `.mov` 默认 MOV，其余默认 MP4。
- 修掉一个 popover 问题：四个问号原来共用一个 `helpTopic` 状态，SwiftUI 会**同时**弹出四个 popover，三个错位的小窗叠在卡片上；改成每个按钮自己持有 `isPresented`，点谁只弹谁。

### Mac-V2.9.2 · 导出面板加「帧率 / 视频码率」+ 参数说明问号

- 导出配置新增两行：
  - **帧率**：跟随源（显示源帧率）/ 24 / 25 / 30 / 50 / 60，只列**不高于源帧率**的档位（不插帧）；超出的档位不会出现在菜单里。
  - **视频码率**：推荐（按源码率折算）/ 更低（0.6×）/ 更高（1.6×）/ 自定义（填 Mbps，选「自定义」时多出现一行输入框，默认填推荐值）。
- 每行末尾一个「?」按钮，点开是一张说明卡（popover）：这个参数是什么、对体积和清晰度各有什么影响、怎么选；鼠标悬停也有一句一句话提示。
- 帧率真正落地：`AVAssetReaderVideoCompositionOutput` + `AVMutableVideoComposition.frameDuration = 1/目标帧率` 输出，低于源帧率时由 AVFoundation 自己丢帧、时码精确（先写过一版按时间间隔丢帧，30→24 会掉成 15/25 fps 这种歪结果，已废弃）。
- 码率落地：`AVVideoAverageBitRateKey` + `AVVideoExpectedSourceFrameRateKey`（后者让容器的 nominal 帧率跟目标一致）。推荐档仍是「源码率 × (目标像素/源像素)^0.9、且不超过源码率」；更低 0.6×、更高 1.6×、自定义按用户输入，H.264 夹 20 / 40 Mbps、HEVC 夹 30 / 60 Mbps。
- 「原始（最高质量）」走 passthrough 不重编码，所以帧率、码率两行自动置灰，并提示「沿用源片、两项不生效」。
- 「大小（估计）」用同一套 plan 算：切更低/更高/自定义立刻跟着变；只改帧率不变（固定码率下体积由码率决定，帧率只影响每帧精度）。
- 验证：320×320@30 源选 24fps → 出 24fps；真实 1080p60 源 20 s 片段、720p / 30fps / 推荐 → `1280×720 @30`、6.1 MB、2440 kbps。

### Mac-V2.9.1 · 导出不再「越导越大」：码率跟源码率走

- 现象：源片 1920×1080 @60fps、H.264、361.5 MB / 609 s（约 4.7 Mbps），选 720p 导出却得到 1280×720 @60fps、**851 MB**（约 11.2 Mbps）——分辨率降了一半，体积翻了一倍多。
- 原因：`AVAssetExportPreset1280x720` 是苹果的**固定码率档**，它不看你的源码率和编码，一律按 720p 的高码率重灌一遍；你这条源片本身压得很省（1080p60 只用了 4.7 Mbps），于是重编码反而比原片更费。
- 现在分两条路：
  - 「原始」：`AVAssetExportPresetPassthrough` 不重编码，只换封装，体积≈源、速度最快（同一素材 20 s 片段导出 11.7 MB / 4671 kbps，1920×1080）。
  - 1080p / 720p：改用 `AVAssetWriter` 显式码率 `AVVideoAverageBitRateKey`。目标码率 = 源码率 × (目标像素 / 源像素)^0.9，并强制不超过源码率，H.264 再夹 12 Mbps 上限；分辨率按短边缩放（16:9、竖屏都只缩不放），帧率跟源一致（≤60），编码沿用源（H.264/HEVC），音频 AAC 128 kbps。
  - 结果：同一条源片 20 s 片段，720p 导出 6.0 MB / 2418 kbps / 1280×720 @60，比源小一半；配置面板预估也直接用它算，显示「6 MB」与实际一致。
- 混编码（时间轴上 H.264 与 HEVC 混着用）时「原始」会自动退回重编码，避免 passthrough 失败。
- `exportPlan(for:)` 按第一个片段的源参数算目标画面/码率；`MaterialTracks` 新增 `frameRate` / `codec` / `bitrateKbps`（由文件大小除以时长推出）。

### Mac-V2.9.0 · 导出配置面板 + 修掉无声时间轴导不出（-11838）

- 点「导出」不再直接开跑：先弹配置面板，自上而下 `标题 / 导出至 / 分辨率 / 视频格式 / 时长｜大小（估计）`，底部 `取消`、`导出`。确认后才进原来的进度弹框。
- 标题默认取项目名，可改，直接作文件名（`/ :` 换成 `-`）；重名自动加 `-2`、`-3`，不再覆盖旧文件（老的「标题-时间戳.mp4」命名去掉）。
- 导出至：`NSOpenPanel` 选目录，路径 `truncationMode(.middle)` 显示，选过的目录记在 `UserDefaults` 里，下次打开还停在那儿。
- 分辨率：原始（最高质量）/ 1080p / 720p；视频格式：MP4（H.264）/ MOV（H.264），落到 `AVAssetExportSession.outputFileType`，不支持的组合会直接报错而不是静默失败。
- 大小预估：有效高度取 `min(源高度, 目标高度)`，按 45/24/12/5/2 Mbps 阶梯挑视频码率，再加 128kbps 音轨，乘时长；只是数量级参考，标注「（估计）」。
- **修 Bug**：`makeComposition` 以前不管有没有音频都先建一条音轨，没有音频段时留下一条空音轨，`AVAssetExportSession` 直接 `AVFoundationErrorDomain -11838 Operation Stopped` —— 也就是说纯无声视频的时间轴根本导不出来。改成「第一次真要插音频段时才建音轨」。
- 验证：2 秒 + 3 秒无声测试片，720p MP4 导出 5.00s 成功；MOV 导出 5.00s、类型 `com.apple.quicktime-movie`；同标题再导一次自动落到 `导出测试-2.mp4`。

### Mac-V2.8.17 · 时间轴缩略图缓存（跨缩放复用、最近邻占位、LRU 上限）

- 旧逻辑：缩放档位一变就 `filmstrip = [:]` 整块作废并掐掉在飞的取帧，新档位所有槽位一起空白，靠异步解码一格格补回来——缩小时槽位变少但整屏同时闪，所以最刺眼。
- 新增「素材帧缓存」`sourceFrames`：键是 `(素材 id, 量化到 1/60s 的素材时间)`，与缩放档位无关。缓存放的是解码后的 200×200 `CGImage`，LRU 上限 500 张（约 80MB），超额一次清 100 张。
- 换档不再清空：先用 `warmFilmstrip` 把新档位的槽位全部从缓存里填满（同帧直接命中；差半格以内就用最近邻帧顶上去，并记进 `provisionalSlots`），做到「先有图、再换图」。被顶上的槽位仍会进解码队列，真实帧到了原地替换，不会一直留着错帧。
- 同档位滚动、回放同一区域：命中缓存直接上屏，不再走 `AVAssetImageGenerator`；缺的槽位继续按可视窗口 ± 一屏补，发布仍按 40ms 批量合并，避免一帧一次重绘。
- 换档后旧档位的键已经没人渲染，`pruneFilmstrip` 在超过 400 条时整批丢掉，只留当前档位，防止来回缩放把内存顶满。
- 可选下一步（未做）：同样的键再落一层磁盘缓存（`~/Library/Caches/LeogotoPlay/Filmstrip/<素材 id>/<tick>.jpg`），重开项目时可以直接出图，不必重新解码。

### Mac-V2.8.16 · 点时间轴空白处取消所有片段选中

- 时间轴的回调拆成两个：`onSeek`（刻度尺、轨道空白、上下空白带 → 清空片段选中态再定位播放头）与 `onSelectClip`（点片段本身 → 选中该段并定位）；
- 之前两者共用一个 `onSeek`，而编辑器里那个回调会把 `isClipSelected` 重新置为 `true`，所以点空白处取消选中根本不生效；
- 状态上渲染为：选中是 3pt 白框、未选中是 1pt 细边，工具栏的裁剪/分割按钮同步变灰；
- 顺带清掉素材区的选中态（`onSeek` 回调里本来就 `selectedMaterialIDs.removeAll()`）。

### Mac-V2.8.15 · 时间刻度按标签实际宽度动态换比例尺

- 旧逻辑 `target = 80 / max(pps, 1)` 把每秒像素下限夹到 1，缩到很小时永远挑 90s 一档，长视频的标签就挤成一片（16:00、18:00… 相互重叠）。
- 现在按 9pt 等宽数字字体的实际文字宽度算：`need = 最长标签宽度 + 18`，从 0.1s…1min…30min…1h…1 天 的档位里挑第一个满足 `间隔 × pps ≥ need` 的，还不够就把档位 ×2 继续放——比例尺随缩放动态变化，标签永不重叠。
- 标签格式按量级切换：<1s 补一位小数（`00:03.4`）；<1h 用 `mm:ss`（`10:00`）；≥1h 用 `h:mm:ss`（`01:00:00`）。
- 次刻度：分钟以上 4 等分（15 分钟一格），秒级 5 等分；间距小于 9pt 就不画，避免糊成灰带。

### Mac-V2.8.14 · 缩略图间隔以「第一次拖进时间轴的那条视频」为基准

- 空时间轴拖入第一条视频（时长 t1）时记下基准 `filmAnchor = t1`，缩略图间隔 = t1/8、该段出 8 张；
- 之后拖进来的段共用同一个间隔：时长 t2 的段出 t2/(t1/8) 张（3s 的视频在 2s 基准下就是 12 张），不再按整条时间轴摊 8 张；
- 刻度尺 / 每秒像素同步用这个间隔，所以每张缩略图仍严格等于一个间隔的宽度，胶片严丝合缝；
- 缩放手势打开后仍在这个基准上乘倍数（放大按 1.5 递进，缩小 ×2 / ×4…），只是张数跟着缩放走；
- 基准写进项目存档（`MacProjectRecord.filmAnchor`），重新打开项目不会变；旧存档没有这个字段，退回用首段时长；时间轴清空后基准清掉，下次拖入重新定。

### Mac-V2.8.13 · 一次只导入/只选中一个视频 + 每段各自 8 张缩略图

- 素材导入改回单选：`添加视频` 走 `MacAlerts.chooseVideoFile()`（`allowsMultipleSelection = false`），一次只进来一个；导入完成即自动选中它，提示「已添加 1 个视频，拖到时间轴即可」。多选的 `chooseVideoFiles()` 已删除。
- 素材区一次只能选中一个：点 cell 只选中这一个（去掉 ⌘ 多选），点 cell 以外任何区域清空选中；拖拽载荷也随之只带这一个素材 id，一次只能往时间轴拖一个。
- 缩略图改成「按段算张数」：每一段固定 8 张，间隔 = 本段时长 / 8，从本段第一帧起算；缩小一档 4 张、两档 2 张（最小），放大仍按 1.5 倍加。因此 2s 的段是 8 张、3s 的段也是 8 张，单张宽度 = 本段在时间轴上的宽度 ÷ 8。
- `MacFilmKey` 增加 `step`（间隔毫秒）字段：裁剪后间隔变化不会复用旧帧。

### Mac-V2.8.12 · 首页分区顺序 + 时间轴缩略图密度

- 首页分区顺序改为 **List（视频库）→ Cut（剪辑台）→ Mine**，默认仍落在 List；`MacSection` 的 `CaseIterable` 顺序即侧栏顺序，改枚举顺序即可。
- 时间轴缩略图默认档从「整段 16 张」降到「整段 8 张」：t 秒的片段进来就是 8 张，从第一帧起，每 t/8 秒一张；缩小一档 → 每 t/4 秒一张（4 张），再缩一档 → 每 t/2 秒一张（2 张，最小密度）；放大方向逻辑不变，仍按分母 ×1.5 递进到 1/30s。
- 由于「每秒像素 = 一张边长 87 / 间隔」，密度减半会让同样时长在时间轴上占用双倍宽度、单张缩略图保持 87pt 不变。

### Mac-V2.8.11 · 修「两个视频一起拖进时间轴就崩」

- 崩溃点：`MacTimelineView.filmstrip` 里 `ForEach(renderFirst..<renderLast)` 的区间倒置（`_assertionFailure` / `Range requires lowerBound <= upperBound`）。
- 成因：可视窗口下界没夹回片段自己的 `[clip.start, clip.end]`，一旦滚动位置比该片段末尾更靠右，`renderFirst` 就被推到 `lastSlot` 之后，而 `renderLast` 又被 `min(lastSlot, …)` 压回来，区间变成「17..<2」直接 trap。多条片段一起入轨时滚动位置与片段区间最容易出现这种错位。
- 修法：可视窗口先夹到片段区间，再对 `renderFirst` / `renderLast` 各夹一次，保证 `renderFirst ≤ lastSlot - 1` 且 `renderLast ≥ renderFirst + 1`；同时 `visibleStart/visibleEnd` 也夹一次并用 `max(ppsD, 0.0001)` 兜住除零，避免 `Int(floor(∞))` 这类转换 trap。

### Mac-V2.8.10 · 导入不上轨 + 拖放不再在回调里改状态

- 撤回上一版「多选导入直接排到时间轴」：一次选多个只把素材放进左侧列表并全部选中（提示「已添加 N 个视频，拖到时间轴即可」），要上轨一律靠手动拖；时间轴内容只由拖放改变。
- 裁剪 / 分割重建片段时把 `groupID` 一起带上，切一刀不会把一组素材打散成「非组」。
- 拖放路径加固：`onDrop` 回调里不再直接改 `clips` / 换 `AVPlayerItem`，改成先算好落点（插入下标 / 素材 id 组），再用 `Task { @MainActor }`（空轨道用 `DispatchQueue.main.async`）到下一个 runloop 执行 —— 多片段时在 SwiftUI 更新视图过程中改 `@Published` 状态并重建 composition，是最容易重入崩溃的一条路径。

### Mac-V2.8.9 · 多选素材当「一个视频、多个视频段」

- `MacClip` 增加 `groupID`（可选，旧存档缺这个键也能正常解码）：同一次拖入 / 同一次多选导入的一组素材共享一个 group id。
- 时间轴组内不再留 3pt 缝：第 i 段的缝改成按相邻两段是否同组算（同组 0，跨组仍是 `clipGap`），所以一组素材在时间轴上连成一条连续的「一个视频」，总时长就是各段时长累加；组内仍是独立片段，可以单段裁剪 / 分割 / 拖动换序。
- 片段角标跟着变：组内显示「段 k/n · 时长」，独立片段仍是「片段 i · 时长」。
- 一次多选导入（`添加视频` 选多个）现在导入完直接按顺序整组排到时间轴末尾，并清掉素材选中态，浮一句「已添加 N 个视频，已按顺序排到时间轴上」；单选一个仍然是只进素材列表，靠拖上轨。
- 多选后拖拽一次也是一整组进时间轴（落点仍按拖放位置算），行为与导入那条一致。

### Mac-V2.8.8 · 点空白处取消选中

- 素材区的选中态原来是「只有点素材区空白才清」，点别的地方（顶栏、播放器、时间轴）不会清。新增统一的 `clearSelections()`：清素材选中态，同时把时间轴片段选中态一起清掉。
- 接管点：顶栏、素材区背景、编辑区背景（工具条 / 刻度尺 / 片段以外的空白）、播放器黑底和「还没有载入视频」空态；时间轴刻度尺或片段上的点击（定位播放头）也会顺手清素材选中态。
- 素材 cell 自己的点击不受影响：点素材仍然是「选中并载入」，⌘ 点加选，不会因为这条全局清理被误清。

### Mac-V2.8.7 · 「添加视频」可以一次选多个

- 编辑页的 `添加视频`（空态、素材墙末尾那一格都走它）换成 `MacAlerts.chooseVideoFiles()`：`NSOpenPanel` 打开 `allowsMultipleSelection`，标题「选择要导入的视频（可多选）」，⌘ / Shift 多选，一次可以选多条。
- 选中后按顺序逐条导入：每条都拷进项目目录、进左侧素材列表、取首帧、写回项目存档；导入完一次性把新加的全部选中（顶部出现「删除 N」），接着就能一次拖到时间轴上依次排开。
- 导入期间素材区显示加载态，完成后浮一句「已添加 N 个视频」；个别文件导入失败时提示「M 个视频导入失败」，成功的照样进列表，不会整批回滚。

### Mac-V2.8.6 · 项目化编辑（最近编辑保留现场 + 素材拖入时间轴 + 换序 + 统一导出）

- 编辑页从「一条素材 + 若干片段」升级成「一个项目 + 多条素材」：新增项目存档层 `MacProjectStore`，落盘在 `~/Library/Application Support/LeogotoPlay/` —— `projects.json` 存项目索引（标题 / 素材表 / 片段表 / 静音 / 播放头 / 缩放档，按更新时间倒序），`Projects/<项目 id>/` 存拷进来的素材文件，`ProjectThumbs/<素材 id>.jpg` 存首帧封面。`MacClip` 多一个 `sourceID` 指回所属素材。
- 「最近编辑」改成项目卡片 `MacRecentProjectCard`：封面取第一条素材的首帧，左上角角标「N 段」，右下角总时长，底部标题 + 「现场 · X 前」，右键「继续编辑 / 删除」，区块右上角计数「N 个项目」。点卡片按项目 id 打开（同一项目只开一个窗口），编辑页把素材表和片段表整份还原：素材墙、时间轴顺序、总时长、播放头全在。
- 素材不再「导入就上轨」：`添加视频` / 拖本地文件只把文件进左侧素材列表（同时拷进项目目录，不再用临时目录，重启不丢），时间轴保持原样并提示「把左侧素材拖到这条时间轴上…」。
- 拖拽上轨：素材 cell 改成手势 + `.onDrag`（以前是 Button，按下就吃掉拖拽起不来），载荷 `mat:<id>|<id>...`，⌘ 多选后一次把整组按列表顺序拖进去；时间轴接 `MacTimelineDropDelegate` 读落点 x 换算插入下标，空时间轴也能直接接住。拖多条就依次排开，总时长累加。
- 换序：时间轴上的片段块自己也能拖（载荷 `clip:<id>`），松手按落点算插入下标走 `moveClip(id:toInsertionIndex:)`，片段块保持点击功能不动（`SpatialTapGesture` 管定位，拖动手势管换序）。
- 导出按时间轴统一导出：`makeComposition(includeAudio:)` 依片段顺序跨素材拼一条 composition，播放和导出共用同一条；静音导出干脆不挂音轨（`VideoExporter` 补一个不带 audioMix 的 `export(composition:quality:progressHandler:)` 重载）。实测两条素材（158.333s + 1s）导出成片 159.333s。
- 空时间轴不再被放大到极限：`appendMaterials` 记 `wasEmpty`，空轨用默认档，非空才 `keepScale`。

### Mac-V2.8.5 · 编辑页素材列表（正方形 cell + 首帧缩略图 + 添加 / 删除）

- 编辑页素材区回到卡片墙的样式：每个素材是 128pt 正方形 cell（整格是按钮），右上角记时长，下面一行标题，末尾跟一个虚线「添加视频」格。
- 缩略图不再用视频库封面，改成 `AVAssetImageGenerator` 现取 0 秒那帧（首帧），异步生成后进缓存，取不到才显示 film 占位图标。
- 列表数据是「项目素材」`MacProjectMaterial`，只属于当前窗口：新项目从零开始，`添加视频` 选本地文件后拷成临时文件加进列表并载进时间轴；从「最近编辑」带素材进窗口时那条素材也会进列表。
- 选中与删除：点一下选中并载入该素材，⌘ 点击多选；素材区顶部出现红色「删除 N」，也可以按 Delete 键删。删除只从项目里移除（不动磁盘文件），删掉正在编辑的那条会把时间轴和播放器清空回空白项目。
- 素材区仍然不连视频库：编辑页里没有素材墙、没有「从视频库选择」，素材从首页「最近编辑」或视频库页进剪辑时带进来，其余靠「添加视频」。

### Mac-V2.8.4 · 编辑页去掉视频库导入

- 编辑页不再有任何「从视频库导入」入口：素材墙（整库卡片列表）、卡片拖拽载入、多选删除、视频库弹框全部删除，连带去掉 `isDropTarget` 拖放高亮、`handleDrop` 和「从视频库选择」sheet。
- 左栏素材区只留当前项目的素材：一条视频时显示它的缩略图 / 标题 / 时长 + 「更换素材」按钮；还没素材时是虚线空态「这个项目还没有素材」+「添加视频」。
- 「添加视频 / 更换素材」走 `MacAlerts.chooseVideoFile()` 选本地文件，`VideoImporter.prepare` 拷进临时文件后直接 `model.open` 载进时间轴，不再写视频库（`libraryVideoID: nil`，因此也不读写草稿）。
- Delete 键只剩一个作用：删时间轴上选中的片段；空时间轴提示改成「点左侧「添加视频」载入素材，开始你的大作吧～」。
- 素材从哪来：首页「最近编辑」卡片、视频库页进剪辑时带着素材开窗，编辑页只负责剪和导出。

### Mac-V2.8.3 · 新项目素材区也是空的

- 上一版只保证「时间轴 / 播放器空」，素材区仍铺着整个 App 视频库，一进新项目还是看到上次那条视频的卡片 —— 这轮把素材区也清空。
- 新项目（首页「开始编辑」进来、`model.source == nil`）的素材区显示空态：虚线大卡「新项目还没有素材」+ 两个入口「添加视频」（选本地文件）和「从视频库选择（N）」。
- 「从视频库选择」是一个 620×460 的弹框，按卡片列出视频库视频（缩略图 / 时长 / 标题），点一条直接载进时间轴并关掉弹框；视频库空时按钮禁用并写「视频库是空的」。
- 一旦载入素材，素材区就换回原来的素材墙（换素材、拖第二条用），时间轴和播放器同时有内容。

### Mac-V2.8.2 · 新建项目彻底干净（不还原任何草稿）

- 真因：点「开始编辑」进去确实是空窗口，但只要往时间轴拖素材，`MacEditorModel.open(_:)` 就会按 videoID 把这条素材上次的草稿整段还原（当前播放头 02:18、缩放档 -1、裁剪点、静音），看起来就像「新项目把上次项目的视频加载回来了」。
- 修法：`MacEditorModel` 增加 `restoresDraft`，创建时 `source == nil` 记为 false，之后 `open(_:)` 一次都不读草稿：从第一帧起、播放头 00:00、默认缩放档、不静音。带 source 打开的窗口（「最近编辑」、视频库进剪辑）照旧还原草稿。
- 顶栏加「空白项目」胶囊，一眼区分新建项目和素材窗口；新建窗口右上角仍是 `剪辑 · <标题>`，空窗口是 `新建剪辑`。
- `MacEditorWindow` 设 `window.isRestorable = false`，剪辑窗口不再参与系统「重新打开窗口」恢复，下次启动不会被系统还原出上次的项目窗口。

### Mac-V2.8.1 · 首页「开始编辑」按钮（加高 20pt / 更淡 / 新建即空白）

- 按钮竖直内边距 `17 → 27`，整块卡片高 20pt（图标 40pt、字号和圆角都不动）。
- 背景橙调收敛：渐变 `0.20 / 0.05 → 0.13 / 0.03`，描边 `0.30 → 0.22`，底色仍是 `MacTheme.surface`，看起来更淡。
- 「开始编辑」进来自 `MacEditorWindowManager.open(source: nil)`，窗口标题「新建剪辑」；`MacEditorModel.load()` 没有 source 就直接返回，不读草稿、不载任何视频。实测进去是：时间轴虚线空态「素材拖拽到这里，开始你的大作吧~」、播放器「还没有载入视频」、素材墙上三条素材只是待选列表（拖进去才载入）。「最近编辑」那条入口仍按 videoID 读草稿还原现场。

### Mac-V2.8.0 · 导出进度弹框 + 默认落「下载」

- 点导出不再先弹系统「存储为」面板：`startExport()` 先把进度弹框顶上来，再在后台跑 `VideoExporter.export`，`exportProgress` 实时刷新到弹框里的进度条与百分比，标题「正在导出 · 正在渲染时间轴…」。
- 弹框里常驻一行提示「默认导出到「下载」文件夹：/Users/<你>/Downloads」（路径取自 `FileManager .downloadsDirectory`，可选中复制）。
- 渲染完成后自动把成品移到「下载」目录，文件名 `原视频标题-时间戳.mp4`（标题里的 `/` 换成 `-`）；弹框转成「导出完成」，显示文件名 + 完整路径，并给「在访达中显示」「完成」两个按钮。
- 失败时弹框转成「导出失败」并在框内显示原因（同时清掉全局 alert 文案，避免两层弹窗叠一起）。
- 实测：371.1s 三段时间轴导出，弹框 25% → 53% → 完成，`~/Downloads/13429520838275395-1795695358.mp4`（346MB）落盘。调试钩子已删除，重编译 0 error / 0 warning。

### Mac-V2.8.0 · 播放器交互（居中大播放键 / 空格切换 / 品牌色导出）

- 播放条改成 `ZStack`：播放 / 暂停不再挤在时间码右边，而是 52pt 圆形按钮居中（`MacTheme.accentGradient` 橙色渐变 + 白色 21pt 图标），时间码「当前 / 总时长」靠左、回到开头靠右，整条高度 68pt。
- 空格切换播放：新增 `SpaceKeyMonitor`（和 Delete 键监听同款局部 `NSEvent` 监听），只在标题含「剪辑」的窗口、无 ⌘/⌥/⌃ 修饰键、焦点不在文字输入框时生效，其余情况原样放行（⌘Space 呼 Spotlight 不受影响）。实测一次空格开始播（图标变暂停、时间往前走），再一次空格暂停（时间冻住、图标变回播放）。
- 导出按钮换成 App 色系：`MacTheme.accentGradient` 胶囊 + 白色 15pt 文字与图标，内边距 20/10（比原来的 `borderedProminent` 小号大一圈），位置由四边 16pt 内缩改成「贴播放器顶部 8pt、右侧 12pt」，向上顶到播放器顶边；导出中 / 无素材时整颗按钮 45% 透明度。
- 重编译 0 error / 0 warning；截图三态：暂停→空格→播放→空格→暂停。

### Mac-V2.7.20 · 片段缝放宽到 3pt（对应 V2.7.19 批次）

- 分割后两段之间的缝由 2pt 改 3pt（`clipGap = 3`），缝宽照旧从每段自己的宽度里扣，第 i 段左边缘仍等于「前面所有时长 × pps」，播放指针、刻度尺不随段数漂移。
- 实测三段 `0-100 | 100-250 | 250-371`，在 @2x 截图里逐列扫背景色：两处接缝都是 6 个设备像素 = 3pt，且都在 100s / 250s 对应的 x 上。调试钩子已删除，重编译 0 error / 0 warning。

### Mac-V2.7.19 · 编辑区任意位置点击定位（对应 V2.7.18 批次）

- 原来只有刻度尺和轨道那一行能点（`seekGesture`，`DragGesture(minimumDistance: 0)`），轨道上方、下方的大片空白只能拖拽平移、点一下只取消选中。现在这两块空白带也接了 `SpatialTapGesture`：单击就按「x + 偏移 − 左余量」换算成时间，播放指针直接跳过去。
- 点击同时保留旧的取消选中行为（空白处点一下 = 定位 + 取消片段选中），拖拽仍然是平移（平移手势是 `minimumDistance: 1`，静止单击不会被它吃掉）。
- 超出内容右侧的点击按 `seek()` 里的夹取落在片段末尾，不会跳到负时间。
- 这台机器的合成鼠标点击（CGEvent / AX `click at`）到不了 App，没法自动点一次截图，本批按代码路径核对 + 重编译 0 error / 0 warning；实际手感需要手动点一下确认。

### Mac-V2.7.18 · 时间轴左贴边（左端不留白）

- 时间轴内容左端余量由 100pt 改为 0（`leadingInset = 0`）：不管每秒像素多大、滑杆拖到最左还是内容本来就不满一屏，片段起点和 00:00 刻度都贴在面板最左边，不再先空出 100pt 再开始。
- 右端保留 100pt（`trailingInset`），滚到最右时末帧后面还有一点空间，播放指针停在结尾不会被裁掉。
- 初始偏移也改成夹到 0（原来会主动滚到 100 躲开左侧余量），打开剪辑页就是最左；`MacEditorView` 里两处 `timelineInset` 跟着切到 `leadingInset`，缩略图取帧窗口与轨道坐标仍用同一套落点规则。
- 实测：371.1s 素材默认档打开，滑杆滑块贴在最左，片段左框线与 00:00 刻度同一条竖线（截图对照）；重编译 0 error / 0 warning。

### Mac-V2.7.17 · 片段间 2pt 缝隙 + 裁剪只切当前片段

- 分割后的两段之间留 2pt 缝隙（`clipGap = 2`）。缝宽从每段自己的宽度里扣（`width = max(dur·pps − 2, 6)`，外层 `HStack(spacing: 2)`），所以第 i 段的左边缘仍等于「前面所有时长 × pps」，播放指针和刻度尺不会随段数累积往后漂。
- 向左裁剪 / 向右裁剪改成只切**当前片段自己**：`trimBeforePlayhead()` 把 `clips[anchor.index]` 的起点推到播放头，前面所有片段原样保留；`trimAfterPlayhead()` 把该段终点收到播放头，后面片段原地不动、不跟着消失。剩下的时间轴在框内自然靠左，每秒像素不变、整体不被拉伸。
- 两个按钮的可用条件改为「播放头落在这一段里面、且这一侧还有 > 0.05s 余量」，单段里指针停在中间时两键都能点。
- 实测（371.1s 素材，三段 0-100 | 100-250 | 250-371）：播放头 150 点向右裁剪 → 0-100 | 100-150 | 250-371；同位置点向左裁剪 → 0-100 | 150-250 | 250-371，两种情况前后段都未动，总时长 271.07s / 321.07s。调试钩子已删除，重编译 0 error / 0 warning。

### Mac-V2.7.16 · 裁剪按钮按播放头 + 封面取首帧

- 两个裁剪按钮都从**播放指针**那里切：左边那个按钮删掉播放头左侧的全部时间轴（当前片段左半 + 前面所有片段一起没），剩下的顶到 00:00，播放指针回到开头；右边那个按钮删掉播放头右侧的全部时间轴（当前片段右半 + 后面所有片段一起没），剩下的原点不动，播放指针停在原处。单段里指针在中间时两个按钮都能用，只有「左边什么都没有」「右边什么都没有」才置灰。
- 按钮位置和动作对齐：左边=向左裁剪（虚线在左，表示左边要被删），右边=向右裁剪（虚线在右，表示右边要被删）。删除后沿用旧档位的「每秒像素」，剩余时间轴不被重新拉伸。
- 素材墙 / 导入列表的封面改成视频**第一帧**：抽帧时间由「1s ± 0.5s 容差」（系统会挑最近关键帧）改为「0s 零容差」，解不出来才退到 0.1s 容差。老封面做一次性迁移，重抽首帧并清掉旧文件。

### Mac-V2.7.16 · 胶片无缝切割（切片而非重画）

- 胶片不再按「每段各画一条」来排，而是全部落在同一条素材时间尺上：槽位 k 的 x = (k·interval − clip.start)·pps，槽宽 = interval·pps，容器 topLeading 对齐。一个片段只是这条尺上的一个裁剪窗口，所以切割点两侧共用同一张缩略图，左段露它的左半、右段露它的右半，边界像素严丝合缝（实测切割前后逐像素 diff = 0）。
- 修掉之前「切完边界重复一帧 / 胶片整体挪位」的根因：`.frame(width:)` 默认居中对齐，在只渲染了部分槽位时会把整条胶片往右推；槽宽也不该用固定正方形边长，改为 interval·pps 精确占满一个间隔。
- 可视窗口裁剪只在两端各多留一格，避免「只露半张」的槽位被丢。

### Mac-V2.7.15 · 工具条按钮互换 + 间距 1.5 倍

- 向左分割 / 向右分割两个按键互换位置（图标连同行为一起搬），现在的顺序是：撤销 · 重置 · 分割 · 向右分割 · 向左分割 · 删除。
- 工具条按钮间距由 10pt 放宽到 15pt（原来的 1.5 倍），图标尺寸不变，右侧缩放按钮跟着一起变宽。

### Mac-V2.7.14 · 去掉顶栏按钮 + Delete 删片段 + 两侧分割按剪映重做

- 顶栏去掉「关闭」按钮、素材面板去掉「导入」按钮：关窗走系统红点 / ⌘W，导入走素材墙里的「+ 添加视频」卡片和拖拽。
- Delete 键也能删时间轴片段：素材列表有选中时优先删素材（照旧带确认框），素材没选中且片段处于选中态时，直接删掉播放头所在的那段（可撤销）。实测删空后回到「素材拖拽到这里」的空态，撤销能回来。
- 向左分割 / 向右分割按剪映专业版重做：向左分割删掉播放头左侧的一切（当前片段左半 + 前面所有片段），剩下的时间轴从 00:00 顶头靠左、播放指针回到最左；向右分割删掉播放头右侧的一切（当前片段右半 + 后面所有片段），播放指针原地不动。旧实现只裁当前片段，而且两个按钮的语义还和名字反着。
- 剪辑后不再形变：切割 / 删除 / 撤销前后保持「每秒像素」不变（把缩放档位换算到新的整段时长上），剩下的时间轴只变短，不被重新拉伸；向左分割后时间轴自动滚回最左。
- 实测：482.3s 素材分别在 100s 处向左 / 向右分割，前后 `itv=30.144 pps=2.89` 完全一致；先切一刀再在 100s 二次分割，1 段 / 2 段两种结果都对。调试钩子已删除，重编译 0 error / 0 warning。

### Mac-V2.7.13 · 时间轴全项自测 + 偏移/坐标/滑杆修复

- 修「时长一变时间轴就顶到最左边」：`onChange(of: outputDuration)` 原来无条件把偏移重置回 100，切割、删除、撤销、重置任何一个动作都会把正在看的位置拽回 00:00。现在只把偏移夹进新范围；另外补了 `onChange(of: maxOffset)`，档位 / 时长 / 窗口宽度任一变化都夹一次，状态里不留超界偏移。
- 修「段一多就越对不齐」：播放指针按「时间 × 每秒像素」绝对定位，片段行却每段都多推 2pt 缝隙，3 段就能和指针差 6pt。缝隙改为 0，切点与指针像素级对齐。
- 修轨道点选错位：`seekGesture` 原来挂在已经 `offset` 平移过的片段行上，`value.location.x` 的坐标空间跟着滚动漂移，滚过之后「点哪跳哪」就不准。改成在没有位移的透明层上接手势，坐标恒为 0…视图宽度。
- 修底部滑杆拖不动：滑块手势原来挂在厚度只有滑块宽的胶囊上，拿到的 location 是滑块内部坐标（0…44），一按就弹最左、几乎拖不动。改为整条滑杆的透明层接手势。
- 修捏合缩放的夹取顺序：原来先算新间隔、再用「还没生效的新 pps」夹偏移，模型把档位夹到顶时两套范围对不上；现在统一由 `onChange(of: pixelsPerSecond)` 夹。
- 切割 / 向左分割 / 向右分割保留原片段 id，切刀只重画受影响的一段，不再整条闪一下。
- 高倍档（主刻度 < 1s）刻度标签补一位小数，不再出现一串 00:00。
- 自测：内置 24 项断言跑完整个链路（选中 / 非选中切割、端点重复切割、向左 / 向右分割、删除 + 撤销、缩放上下限、删到空、重置），24/24 PASS；再逐项截图核对——未选中切割后两段都无选中框、选中切割后右侧粗框且与播放头对齐、放大 + 滚动到 1500pt 再切割偏移保持 1500 不动。调试钩子已整段删除，重编译 0 error / 0 warning。

### Mac-V2.7.12 · 删空片段 + 切割不再跳变 + 现场复原

- 时间轴上的片段可以删到一条不剩：删完回到「素材拖拽到这里」的空状态，工具栏仍然可用（还能撤销），草稿里非空片段也一并清掉，下次进这条视频是干净的。
- 修「切割后时间轴跳变」：`outputDuration` 原来取自 `CMTime`（600 刻度）取整后的结果，切一刀就有几微秒误差，`thumbnailInterval` 被判成「换档」，整块胶片作废重取，视觉上就是时间轴闪一下。现在改成按片段时长求和，切割前后总长严格相等，实测 `dur / pps / itv / offset` 四项前后一模一样。
- 播放头压在片段端点时再点分割不再弹「分割不出有意义的片段」，静默忽略。
- 草稿补上播放头位置和缩放档位：从「最近编辑」进来会还原上次的片段表、播放头位置、缩放档位，并把时间轴滚到播放头附近；每次切割/删除/撤销都会即时落盘，窗口被强杀也不丢现场。「开始编辑」进来的空编辑窗口仍然什么都没有。

### Mac-V2.7.11 · 切割不跳帧 + 素材多选删除

- 修「切割后进度针跳回第一帧」：`rebuildComposition` 换 `AVPlayerItem` 时，播放器的周期时间回调会先报 0，把 `currentTime` 打回开头（选中态也跟着跑回左段）。现在重建期间用 `isRebuildingPlayer` 屏蔽回调，seek 用零容差并在完成回调里复位时间，切割后播放头稳稳停在原位（实测 200s 处切割，日志 `t=200.000` 前后一致）。
- 素材列表支持删除：单击卡片选中（白色 2.5pt 描边 + 淡底），⌘ 点击多选/取消，点面板空白清空选择；选中后表头出现红色「删除 N」，也支持右键卡片「删除」和键盘 Delete / 前向 Delete（只在剪辑窗口内生效，输入框聚焦时放行）。删除前弹确认，连同视频库文件、缩略图、草稿一起删。

### Mac-V2.7.10 · 取消选中 + 去把手 + 切割选中规则

- 编辑区里除了刻度尺和片段之外的空白（轨道上方、轨道下方、面板左右留白）现在都能点一下取消选中：轨道上下那两条「拖动平移」空白带补了点击识别，平移仍走拖拽，点一下不动就取消选中。
- 选中框两端那两块白色把手（`handle`）整个删掉，片段只剩一圈白框：选中 3pt、未选中 1pt；相邻两段交界处不再叠出一条白柱，只留 2pt 缝隙。
- 切割选中规则按播放头所压的位置统一：`clipAt` 在片段交界处归右侧那段（容差 1e-6），所以——
  - 未选中时点「分割」：照常切，切完两段都保持非选中；
  - 选中时点「分割」：切完默认选中右侧那段，左侧自动变非选中。
  顺带删片段同理：播放头压在交界时删的是右侧那段。

### Mac-V2.7.9 · 滚动流畅度 + 两处空态

- 时间轴滚动时的胶片加载不再「一动就重来」：换档位（缩放、整段时长变化）才作废缓存并掐掉在飞的取帧；普通滚动只做 120ms 防抖补帧，同一槽位若已经有一批帧在生成（`pendingSlots`）就跳过，来回滚也不会把同一批帧反复请求、反复取消。
- 到货的帧先进缓冲（`frameBuffer`），每 40ms 合并成一次 `filmstrip` 赋值再发布，一次滚动只重绘几次，不再一帧一次触发整窗重绘；一批取完再补一次 flush，保证尾帧不滞留。
- 素材列表为空时（附图一）：一条大圆角灰底空态卡，居中「+ 导入」+ 一行副标题，整块可点，点了就开系统选片；有视频时仍是原来的正方形卡片墙 + 虚线「添加视频」格。
- 时间轴没有拖入视频时（附图二）：顶部工具栏保留但整体置灰禁用（缩放按钮一并置灰），下面一条静态刻度尺（00:00 / 00:01 / 00:02，1 秒 = 260pt，含 0.2s 次刻度与 0:00 播放头竖线），再下面一个虚线圆角拖入区「素材拖拽到这里，开始你的大作吧～」，拖文件进来时底色和描边会亮一点。
- 空态副标题写的是「视频，支持拖入或点击导入」：macOS 端目前只吃视频，参考图里的「音频、图片、扫码导入」在 Mac 上没有对应能力，就不写进去。

### Mac-V2.7.8 · 素材卡片正方形 + 取消选中 + 把手外挂 + 缩放锚定 00:00

- 编辑页上方「导入视频」列表的 cell 全部改成正方形（边长 132pt，5 列自适应），首帧缩略图按 `scaledToFill` 自适应铺满单元格，超出部分裁掉，不再固定 105pt 高的横幅。
- 编辑区加了显式选中状态：点时间轴以外的空白处取消选中（白框、两侧把手、删除按钮一起变灰）；点时间轴刻度/轨道或按分割类按钮会重新选中。
- 选中框两端的白色把手挂到片段外侧，内侧边缘正好压在片段的边界上——第一段就是时间刻度 0.00 和指针所在的位置，不再盖住第一帧；中间相邻的片段仍收在片段内，避免两段把手叠成一块白。
- 放大/缩小以时间轴 00:00 为锚：按钮和捏合都只把滚动偏移夹回新范围，左侧和 0.00 的位置始终不动；内容能整段放下时也不再居中，一律贴着左侧 100pt 余量。
- 裁剪/分割后，片段边界的胶片按槽位自然截断：切点两侧都是「半张」缩略图（同一张图被边界劈开），不会留空色块。

### V1.0.4 · List 页收敛

- 去掉文件夹区域的布局切换按钮（列表 / 卡片），固定列表展示；卡片视图代码一并移除。
- 去掉文件夹标题右侧的 `All` 入口。
- 统计卡从「视频 / 文件夹 / 占用」改为「视频 / 占用空间 / 总时长」，整块可点，点进去就是全部视频列表（原来 All 的去处）；卡片上不显示右指向箭头，点击提示只靠卡片本身。
- 文件夹内页不再显示统计卡，进目录直接看子文件夹与视频。
- 搜索时（关键词非空）首页也不显示统计卡，页面直接呈现「搜索结果」，避免搜索时还占着顶部统计的空间。

### V3.4 · 真机调试反馈

- Cut 页「最近编辑」为空时，空态里不再给「从文件导入」按钮（导入入口只保留上面那块「从相册选片」）。顺手把 Cut 页整条没再造按钮引用的文件导入代码删干净（`showFileImporter` / `FileImportPurpose` / `handleFileImport`），不再留死代码。
- 设置项跟着「功能选择」联动：Cut 关了（`tab.cut.visible = false`）就没有导出这回事，整组「导出 · 导出清晰度」隐掉；List 关了则整组「播放 · 默认循环播放」隐掉。存储、关于两组不受影响。
- 设置里删掉「存储 · 素材占用」这一行，存储组只剩「清理缩略图缓存」（占用空间在 List / Mine 的统计卡上看就够了）。
- List 页根目录一个文件夹都没有时，文件夹区给一张引导卡：`folder.badge.plus` 图标 + 「还没有文件夹」+「点击右上角，新建文件夹就会出现在这里。」，和下面「根目录还没有视频」的空态排在一起。

### V3.5 · 一键提取文本

- Cut 页热门工具里「一键成片」换成「一键提取文字」，点击进独立页面，不再走「开发中」提示。页面自带导航栈、左上「关闭」，内容依次是能力介绍（画面文字 + 声音，可只取一种也可两种都要）、中央虚线大按钮「从相册中选片」、两个开关、「说明」卡（软字幕轨道读不到、音乐/多人/方言会降准确度）。
- 两个开关「画面字幕文字」「声音转文字」默认都开，至少留一项（关到只剩一项时那一项禁掉），值存本地 `UserDefaults`（`text.extract.frames` / `text.extract.speech`），下次进来还是上次的选择。
- 选中相册视频后先算估时（`1.5 + 0.06×时长` 的画面 + `1.2×时长` 的声音，约 24s 素材报「约 32 秒」），弹「开始提取？」确认框，写明处理期间屏幕常亮、不要锁屏或切 App；确认后才开始跑。
- 处理中整屏刷黑（`#0D0D0F`，连 sheet 底色一起换，避免顶部漏出浅色圆角），正中一颗会呼吸的白色光球，内部是主题暖色流光（`Theme.accent` #FF5C3D → `accentSecondary` #FF9A6B → 浅橙，11s 转一圈，顶部叠一层柔光做玻璃球质感），球下方「文字提取中 17%」+ 一行灰字「正在识别画面文字，请不要锁屏或切换程序」；顶部只留一个返回箭头，左上角点它弹「停止提取？」确认后中止（已识别的文字一并丢弃，视频不受影响）。期间 `isIdleTimerDisabled = true` 保持不息屏，导航栏隐藏，`interactiveDismissDisabled` 防止下拉关页，结束/失败/取消都会复位。
- 流程：画面这条路按 0.5s 抽帧（`AVAssetReader`，BGRA），用 Vision `VNRecognizeTextRequest`（`.accurate`、中英双语、语言纠正）逐帧识别，按 boundingBox 从上到下拼行，相邻帧文本相同就合并延长结束时间，带 `preferredTransform` 处理竖拍旋转；声音这条路先把音轨导成 m4a，再按 30s 切片喂 `SFSpeechAudioBufferRecognitionRequest`，「词级片段按 0.7s 停顿合并成句」（中文不留空格、英文补空格），时间码按切片偏移还原成全片时间；语音失败不中止画面结果，只往 warnings 里记一条。
- 语音识别优先挑支持端上识别的语种（zh-CN → zh-Hans-CN → en-US → en-GB，离线、不上传）；设备没有端上模型时退回在线识别，并新增 `NSSpeechRecognitionUsageDescription`（「把视频里的说话内容转成文字，识别在本机完成，不上传。」）。模拟器上实测：端上模型不可用 → 走在线识别，38 条语音行正常出字。
- 结果用 sheet 展示：warnings 置顶，每条「起止时间码 + 来源胶囊（画面橙色 / 语音蓝色）+ 文本」，底部「复制全部文字」（进剪贴板 + toast「已复制 N 条文字」）和「共 N 条 · 画面 x / 语音 y」统计，左上「取消」直接关。
- 提取页用 `fullScreenCover` 呈现（原来是 sheet，处理时父页面会在顶部露出一条浅色边），页内仍是 `NavigationStack`，日常态有导航栏、处理态隐藏。
- 调试钩子：`-openTextExtract YES`（带视频库首个视频进页面）、`-textExtractPageOnly YES`（只开空页面）、`-textExtractSkipConfirm YES`（跳过估时确认直接开跑）。sheet 用 `sheet(item:)` 承载（`TextExtractRequest`），否则内容闭包会拿到未落库的 `nil` URL。

### V3.6 · 一键人脸打码

- Cut 页热门工具里「智能字幕」换成「一键人脸打码」（`face.dashed` 图标），点进去是独立页面：能力介绍卡、中央虚线大按钮「从相册中选片」、四种打码方式（马赛克 / 高斯模糊 / 纯色黑块 / 模糊 + 轻噪点）各带一句人话说明和示意图标，末尾一张「说明」卡（重编码会有轻微画质损失、侧脸/被挡住的脸/画面里很小的脸可能漏检）。四条规则细节见每条说明：马赛克块大小 = 脸宽/12，模糊半径跟着脸宽走，黑块最保险但不好看，模糊 + 轻噪点抗「人脸还原」工具的效果稍好。
- 选中的方式存本地 `UserDefaults`（`face.mask.style`，见 `FaceMaskPrefs.styleKey`），下次进来还是上次那条。
- 选中相册视频后先算估时（`1.5 + 0.9×时长`，模糊 + 轻噪点再 +0.1×时长），弹「开始打码？」确认框写明「预计需要约 N 秒，处理期间请不要锁屏或切换 App」；确认后才开跑。
- 处理中整屏黑场（`#0D0D0F`）+ 正中一颗主色系光球（`Theme.accent` #FF5C3D → `accentSecondary` #FF9A6B → 浅橙 #FFD4BC 的 11s 流光 + 2.2s 呼吸，外层白泛光），球下「人脸打码中 17%」+ 灰字「正在定位并遮挡人脸，请不要锁屏或切换程序」；顶部返回箭头弹「停止打码？」。期间 `isIdleTimerDisabled = true`，结束/失败/取消都复位。
- 完成后进结果页：`AVPlayer` 预览 + 可拖动进度条（一碰进度条就暂停播放、松手也不自动续播，拖到哪停哪，方便停住看清某一帧有没有漏打；页面里不再放「拖动进度条…」那句说明文案），标签行是「检测到 N 个人 / 时长 / 所用方式」（挪到标题下方），视频播放区不再限 9:16 / 430pt，而是一路向下填满到屏幕底部安全区，播放键和时间条压在视频卡片底部；底部动作条和「存入视频库」「再打一条」全部去掉，只有右上角一个「保存」，点了直接存相册并 toast「已保存到相册」。
- 检测链路：`AVAssetReader` 逐帧 BGRA → 按 `preferredTransform` 摆正（`orientation` 已是 `.up`，不能再把 transform 传给 Vision，否则会转两遍、竖拍视频一张脸都检不出）→ 缩到 720 长边 → Vision `VNDetectFaceRectanglesRequest` revision 3 → 按位置串轨迹（`FaceTracker`，Vision 跳帧时 uuid 不稳，所以按中心距离匹配，同一张脸不会重复计数）→ `CIPixellate` / `CIGaussianBlur` / 纯色 / 模糊+噪点 合成 → `AVAssetWriter`（h264，码率 ≈ w·h·fps·0.10）+ 原音轨透传。
- 检测节奏按实测耗时自适应：每帧算一次检测耗时做 EMA，>120ms 就放稀（最多每 8 帧检一次），<40ms 就加密（最快每 2 帧），慢机器自动变快、快机器少漏检。
- **踩到的坑（就是「检测不到人脸」的原因）**：这台 Intel Mac 上的模拟器建不了 Vision 的 GPU/Metal 推理上下文，`VNImageRequestHandler` 一跑就抛 `Could not create inference context`，退回的 `CIDetector` 在模拟器里也全返回 0（拿视频库里九条视频、每秒抽帧扫一遍都是 0，而同一帧在 macOS 原生 Vision 上是能检出 1 张脸的）。解法是给 `VNDetectFaceRectanglesRequest` 开 `usesCPUOnly`（iOS 16 起标记废弃，但仍是唯一公开入口）——CPU 推理下同一帧稳定返回 1 张脸；代码里 `#if targetEnvironment(simulator)` 直接走 CPU 推理，真机上仍然 GPU 优先、失败才降 CPU，再不行才退 `CIDetector`。
- 调试钩子：`-openFaceMask YES`（视频库首个视频进打码页）、`-openFaceMaskTest YES`（用 `Documents/face-test.mp4`）、`-faceMaskPageOnly YES`（只开空页面）、`-faceMaskSkipConfirm YES`（跳过估时确认直接开跑）、`-faceMaskMock YES`（用固定框验证渲染链路，绕过检测）。
- 模拟器实测（8s / 1080×1920 竖拍口播片段，人物正脸）：检测 240 帧里每帧 1 张脸、人脸计数 1，四种方式写出正常 mp4；耗时 70s，其中检测 3.6s、掩码合成 0.1s、渲染 65s（软件渲染慢，真机走 Metal 会快得多）。
- 已知未做：侧脸 / 遮挡 / 画面里很小的脸仍可能漏；不支持手动补框；macOS 端未同步。

### V3.7 · 一键视频增强

- Cut 页热门工具里「AI 画质增强」换成「一键视频增强」（`sparkles` 图标），点进去是独立页面，结构和 V3.6 打码页同构：能力介绍卡、中央大按钮「从相册中选片」、「增强方式」两张开关卡、「说明」卡。
- 两类增强可任意勾选（默认两个都勾，选择存 `UserDefaults`：`enhance.audio` / `enhance.video`）：`音质优化`（降噪 / 去混响：高通 90Hz 去低频轰鸣 + 有界噪声底的自适应下行扩展（安静处约 −8 dB，有效信号 0 dB）+ 门控后按原始峰值归一化 + 软限幅 0.92）、`画面优化`（每帧 CIExposureAdjust +0.12EV、对比度 1.12、饱和 1.08、亮度 +0.015、CISharpenLuminance 0.35）。都不勾时开关卡下方提示「至少要勾一个」。只勾音质优化时视频轨走 passthrough 直接透传，不再逐帧重编码。
- 选片后按勾选项估时（`1.2 + 0.85×时长（画面）+ 0.3×时长（音质）`）弹「开始增强？」确认框，写明「预计需要约 N 秒，处理期间请不要锁屏或切换 App」。
- 处理中整屏黑场 + 主色光球（复用 `ProcessingOrb`），球下「视频增强中 55%」+「正在处理画面 / 正在处理声音，请不要锁屏或切换程序」；顶部返回箭头弹「停止增强？」，期间 `isIdleTimerDisabled = true`。
- 完成后进结果页：顶部「关闭 / 增强完成 / 保存（右上角橙色）」，标签行「时长 / 音质优化 / 画面优化」，视频预览 + 播放键 + 可拖动进度条（碰进度条即暂停、松手不续播），视频区一路铺到屏幕底部安全区。
- **踩到的坑（管线设计）**：
  - 一开始把「处理后的 PCM 音轨」和「h264 视频轨」挂在同一个 `AVAssetWriter` 上、先写完视频再补音频，结果写了 40 多帧后 `videoInput.isReadyForMoreMediaData` 永远为 false（writer 停在 `.writing` 也不报错）——AVAssetWriter 要按时间戳交错落两轨，音频一路没数据时视频写不动。改成三步走：先把声音单独处理成一个 m4a（独立 writer，音轨独占），再逐帧写一个无声的 h264 mp4，最后 `AVMutableComposition` + `AVAssetExportPresetPassthrough` 把两轨封到一起（只重封装，不二次编码）。
  - 处理后的 PCM 重新打包成 `CMSampleBuffer` 时，`CMBlockBufferCreateWithMemoryBlock` 传 `memoryBlock: nil` 建出来的空 block 取不到数据指针（`CMBlockBufferGetDataPointer` 失败），得自己 `malloc` 一块内存、用 `kCFAllocatorMalloc` 交给 block 托管再填数据。
  - 归一化不敢「边读边算峰值」，否则前半段不知道后面多大声；改成两遍：第一遍只跑高通、不经过门控量**原始**峰值（不落盘），第二遍用同一套确定性处理再算一遍并按 `gain = min(0.9/peak, 20)` 输出（V3.7.1 起上限从 8 倍放宽到 20 倍，并与门控解耦）。
- 调试钩子：`-openEnhanceTest YES`（优先用 `Documents/enhance-test.mp4`，没有就退回 `face-test.mp4`）、`-enhancePageOnly YES`（只开空页面）、`-enhanceSkipConfirm YES`（跳过估时确认直接开跑）。
- 模拟器实测（0.6s / 1080×1920 竖拍片段，1080×1920 输出）：输出 mp4 含 h264 视频轨 + AAC 44.1k 立体声音轨（80kbps），视频码率约 12Mbps；音频 RMS 0.169（源 0.197，高通 + 门限后略降），峰值 0.91 说明归一化生效。这台 Intel Mac 模拟器上渲染仍是瓶颈（0.6s / 18 帧约 1 分钟），真机走 Metal 会快得多。
- 已知未做：去混响只是「压混响尾巴」的轻量版，不是真正的频谱去混响；降噪对持续底噪有效、对人声回叠无能为力；估时常数还是经验值，未按真机校准；保存只进相册，不自动进视频库；macOS 端未同步。

#### V3.7.1 · 一键视频增强：音质优化实际没生效的修复

- 现象：真机对比听下来「音质优化」几乎没有变化，只有一点点变亮 / 变干净。
- 根因：噪声底估计 `noiseFloor = min(max(framePeak, nf*1.0008), nf*1.05+0.0004)` 的下界和上界都是**乘法增长**，安静时也至少每帧 +0.08%，44000 帧/秒下 1 秒就能从 0.02 涨到 1e14 量级；`threshold = 2.2 × nf` 随即变成天文数字，`gate` 被 `max(0.15, …)` 永远钳在 0.15。整条音轨实际等于「固定 −16.5 dB + 补增益被封在 8 倍（+1.6 dB）」，软压缩因为信号已低于 0.6 从不触发，归一化只在峰值 ≥0.75 FS 时生效。
- 修复：
  - 噪声底改成有界、快降慢升：安静时按 30 ms 时间常数跟到当前包络，变吵时最多 0.5 dB/s 爬升，且永远不超过当前包络；门增益按 `env / nf` 连续映射到 0.35…1（安静处约 −8 dB，有效信号进来即 0 dB），再加 8 ms 平滑避免“抽气”声。
  - 所有时间常数改为按秒定义、按真实采样率换算（原来是按“每缓冲”写的，逐采样跑时 15 ms 被压成 0.7 ms）。实测 0.3 幅度 997 Hz 突信号 → 间隙 0.02 底噪：有声段 gate 1.000，空隙段 0.406（−7.8 dB），不再全轨恒定 −16.5 dB。
  - 峰值测量与门控解耦：第一遍只走高通量原始峰值，增益上限放到 20 倍（+26 dB），归一化对所有素材都成立。
  - 增益施加在门控之后，末尾加 0.92 的软限幅兜尖峰。
  - 只勾音质优化时视频轨 passthrough，不再重编码（省掉 0.85×时长和一次代际损失）。
  - `floats()` 改用 `CMBlockBufferCopyDataBytes`（分块缓冲不再越界读），采样率 / 声道数从音轨 ASBD 读取，单声道素材不再被当成双声道错位处理；进度按 PTS 算，不再用 `index/(index+6)` 这种永远到不了 1 的公式。
- 仍待做：真正的频谱降噪（vDSP STFT 谱减 + 最小统计噪声估计）和去混响，门控做不到「降噪」，只做 −3 dB 的轻度抑制。

### V3.8 · 一键提取人脸

- Cut 页热门工具四宫格（2×2）顺序：一键提取人脸（`person.crop.rectangle`）→ 一键人脸打码 → 一键视频增强 → 一键提取文字；原来占位的「一键去水印」入口已删除（功能仍未做）。
- 点进去是独立页面（`Features/FaceExtract/`，结构沿用打码 / 增强页）：能力介绍卡（三条 bullet）、「取帧间隔」卡（滑杆）、中央 54×54 圆角「+」大按钮「从相册中选片」、底部「说明」卡（侧脸 / 遮挡 / 小脸可能抓不到、最多 80 张、同一张脸只留质量最好的一帧、原视频不动）。
- 「取帧间隔」是滑杆，范围 1…10 秒取 1 帧，1 秒/帧是最细的一档（也是默认），10 秒/帧最省时间；松手写回 `UserDefaults`（`face.extract.interval`，见 `FaceExtractPrefs`），下次进来还是上次那个间隔。卡片右下角实时显示「每 N 秒 1 帧」。抽帧条件就是这个间隔（`FaceExtractor.run(url:frameInterval:)` 里 `pts - lastSample >= interval`），弹框里的「抽检 N 帧」= 时长 ÷ 该间隔。
- 选片后不直接开跑，先在视频中间取 3 帧实测 `Vision` 检测耗时（第一帧含模型初始化直接丢掉，剩下两帧取平均），再按 `1.0 + 抽检帧数（时长 ÷ 所选取帧间隔）× 每帧耗时 × 1.25` 折算整段耗时。所以估时是个体化的：这台 Intel Mac 模拟器上 8 秒片、1 秒/帧时实测约 2～3 秒（真机会更快），拿不到实测值时才退回每帧 60ms 的兜底。
- 估完弹一张自绘确认卡（系统 `alert` 不支持字重/字号变化，加粗会失效）：标题「开始提取人脸？」、一行元信息「视频 00:08 · 每 1 秒 1 帧 · 8 帧」，中间一行小字「按本机速度预计需要」+ 22pt 半粗主色「约 5～6 秒」（不上底色，只靠字号和颜色跳出来），下面是「取消 / 开始提取」两个按钮；「处理期间请不要锁屏或切换 App」那句提醒已删掉（处理蒙版上本来就有）。点「开始提取」才开跑，点取消则清掉临时文件。
- 处理中整屏黑场 + 复用 `ProcessingOrb` 光球，球下「人脸提取中 37%」+ 灰字「正在逐帧扫描人脸，请不要锁屏或切换程序」；顶部返回箭头弹「停止提取？」（已扫过的丢弃、原视频不受影响）。期间 `isIdleTimerDisabled = true`，完成 / 失败 / 取消都复位。
- 完成后进结果页：顶部「关闭 / 提取完成 / 保存」，标签行「共 N 张 / 时长 / 3:4 裁切」，下面三列网格铺满所有脸，每张左下角压一个入镜时间码角标，点任意一张全屏看大图。右上「保存」一次性把所有图片写进系统相册（`PHPhotoLibrary.performChanges` 里逐条 `PHAssetCreationRequest.addResource`，`.addOnly` 授权），成功后 toast「已保存 N 张到相册」。
- 检测链路：`AVAssetReader` 逐帧 BGRA → 按 `preferredTransform` 摆正（同打码页的坑：摆正后不要再把 transform 传给 Vision）→ 缩到 720 长边 → Vision `VNDetectFaceCaptureQualityRequest`（顺带拿 `faceCaptureQuality` 作为择优依据）→ 失败退 `VNDetectFaceRectanglesRequest` rev3 → 再退 `CIDetector`。每张脸的框按「脸高 ×2、3:4 竖版、中心上移 0.15 倍脸高」裁切并夹进画面边缘，最短边小于 48px 的小脸直接丢。
- Vision 后端按「GPU → CPU（`usesCPUOnly`）→ CoreImage → 放弃」一次性降级，同打码页：这台 Intel Mac 的模拟器建不了 GPU 推理上下文，靠 CPU 那级才出结果；降级只试一次，不会每帧白跑一遍失败请求。
- 去重：同一秒内和已有轨迹 IoU > 0.35 且时间跨度 < 1.6s 视为同一张脸；新帧质量分比已存的 > 0.06 才替换，所以吐出来的是「每个出现过的人一张最清楚的图」。超过 80 张时按质量分取前 80 张，再按时间排序输出。
- 调试钩子：`-openFaceExtractTest YES`（用 `Documents/face-test.mp4`）、`-faceExtractPageOnly YES`（只开空页面）、`-faceExtractSkipConfirm YES`（跳过估时确认直接开跑）、`-faceExtractAutoSave YES`（出结果后自动存相册，验证批量保存）；取帧间隔可以通过启动参数直接指定，例如 `-face.extract.interval 5`。
- 模拟器实测（8s / 1080×1920 单人出镜片段）：1 秒/帧（8 帧）扫完约 3 秒，同一张脸去重后 1 张，裁出 276×367 的 3:4 竖图（源画面里脸本身只有约 183px 高，裁切不放大，保持原始像素）；5 秒/帧时弹框报「每 5 秒 1 帧 · 2 帧 · 约 2 秒」；三列网格 + 时间码角标正常，`faceExtractAutoSave` 批量写入相册 1 张成功（`DCIM` 里多出一张 276×367 的 JPG）。
- 已知未做：侧脸 / 遮挡 / 小脸仍可能漏；只出图不自动进视频库；macOS 端未同步。

#### V3.8.2 · 全工程 review：告警清零 + 修掉三类隐患

- 编译告警从 64 条清到 0 条：`AVAsset.tracks(withMediaType:)` / `preferredTransform` / `naturalSize` / `nominalFrameRate` / `timeRange` / `formatDescriptions` 这批 iOS 16 起弃用的同步 API，全部换成 `loadTracks` / `track.load(...)` 的异步写法（`FaceMaskService`、`VideoEnhanceService`、`TextExtractor`、`FaceExtractService` 同步改；`writeVideo`、`screenLines` 顺势从同步 `throws` 改成 `async throws`，调用点补 `await`）。顺带清掉 `MPVolumeView.showsRouteButton`（iOS 13 弃用）与 `NavigationLink(isActive:)`（iOS 16 弃用，改成 `navigationDestination(isPresented:)`）。
- 新功能两个真 bug：① 去重时间窗原来写死 1.6s，取帧间隔拉到 2 秒以上时每帧都会开新轨迹，同一张脸被重复出图——改成 `trackWindow = max(1.6, 间隔 × 1.5)`；② 「提取失败」的 `alert` 挂在选片页的子树里，进了结果页后这棵子树已经不在图层树里，保存失败之类的错误根本弹不出来——把 `alert` 抬到根 `ZStack`。
- 健壮性：`AVAssetReader` 读失败不再当成「扫完了」静默返回，补 `reader.status == .failed` 抛错；`taskBox` 从 `private let` 改 `@State`（人脸提取 / 打码 / 增强三页同改），SwiftUI 重绘不会再把运行中的 `Task` 丢掉，取消按钮才真的能取消；保存后置 `hasSaved`，防止重复点「保存」把同一批图写两遍相册。
- 顺手修掉一个既有功能 bug（打码 / 增强共用）：`一键视频增强` 对 22.05kHz 这类低采样率素材重编码音轨时会直接「Cannot Encode Media」失败——原因是对 22.05k 单声道也给了 96kbps/声道的码率，超出 AAC 编码器允许范围。改成按采样率折算 `min(96k, 采样率 × 2.5)` 并保底 24kbps，`enhance-test.mp4`（22.05k 单声道）现在能正常出片。
- 回归结果（iPhone 15 Pro Max / iOS 17.2 模拟器，clean build 0 warning）：打码 `-openFaceMaskTest` 检出 1 人、00:08 出片且人脸被遮；增强 `-openEnhanceTest` 音质 + 画面都完成、00:01 出片；文字提取 `-openTextExtract` 出 19 条（画面 14 / 语音 5）；List 落库的 `-openFirstFolder YES` 深链正常。人脸提取本次未再跑，逻辑改动只涉及元信息读取与去重时间窗。

#### V3.8.3 · Bugfix：相册重选、成片音轨、导出回导

- 相册「再选一次没反应」：`PhotosPicker` 的绑定 `photoItem` 选完不清空，再选同一段视频时值没变化，`onChange` 不触发，看起来就是点了没反应。四个工具页（打码 / 增强 / 文字提取 / 人脸提取）改成在 `onChange` 里先把 `photoItem = nil` 再起 `Task`；Cut 从相册选片、List / 文件夹导入原本就在 `defer` 里清空，逻辑不变。
- **打码成片一直是无声的（真 bug，不是新功能带来）**：原来想「音轨透传」，给 `AVAssetWriter` 加的是 `outputSettings: nil` 的音频输入，但这个输入在 mp4 上 `writer.canAdd()` 直接返回 false（模拟器实测打日志确认 `input=n`），音轨根本没进去。改成两段式：先写无声的 h264 mp4，再用 `AVMutableComposition` + `AVAssetExportPresetPassthrough` 把原音轨（按 `timeRange` 裁到视频长度）封回去。`face-test.mp4` 复测：输出 1 条视频轨 + 1 条 AAC 22050 单声道音轨，音频 RMS 0.137、峰值 1.02，确认有声。
- 剪辑导出加了两层保险：① `VideoExporter.export(videoURL:trimRange:)`（单段 / macOS 用）和 `buildComposition` 都按音轨真实 `timeRange` 裁起止再插入——以前 `try? insertTimeRange` 吞掉「音轨比视频短 20ms」的插入失败，会直接导出一条没有音轨的片子；② `EditorViewModel.export()` 出片后自检：没有视频轨、时长读不出来，或源片有声音而成片没音轨，直接报错「导出的视频没有声音轨道，请重试」，不再把无声片存进相册 / 视频库。
- 视频库入库校验：没有视频轨、时长 ≤ 0.01s、或连封面都抽不出来的文件，一律拒绝（`VideoImportError.unsupported`），避免坏文件变成一条点开黑屏的记录。
- 回导实测（iPhone 15 Pro Max / iOS 17.2 模拟器）：剪辑导出（单段 / 两段 / 变速 / 混速 / 调音量）都能读、`dur` 正确、音频 RMS 0.08～0.14；增强成片 0.6s、音视频轨齐全、RMS 0.172；打码新成片 8s、音轨齐全、可入库并生成封面；打码旧成片（修复前）确认 audio=0；人为截断的坏 mp4 入库被拒（提示「无法读取该视频，请换一个文件试试」）。

### V4.0 · App Icon

- 有了正式图标（此前 `AppIcon.appiconset` 是空的，装到手机上就是白灰方块）：炭黑底 `#15171B` + 右上暖橙光晕，主体是主题色 `Theme.accent`（`#FF5C3D` → `#FF9A6B`）渐变的播放三角，中间被一道斜切缝劈开——一眼是「播放」，第二眼是「剪辑」，对应 Cut / List 两条主线。
- 只有一张 1024×1024 的源图 `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png`，`Contents.json` 是 Xcode 15 的单尺寸（universal / ios / 1024x1024）写法，其余尺寸由 Xcode 自动出（构建产物里能看到 `AppIcon60x60@2x.png`）。
- 换图标只需替换这张 `AppIcon.png`（保持 1024×1024、不要预圆角、不要透明通道），改完重新 build 再 install，模拟器/真机桌面图标才会刷新。

### V4.0 · Cut 草稿

- 剪辑页离开（返回、切后台、关页）时把现场存成草稿：分段区间、每段倍速与音量、播放头位置，按视频 id 存在 `UserDefaults`（`leogotoplay.editor.drafts`，见 `EditorDraftStore`）。V3.6 起只要打开过一次就一定落一份草稿（不再判断「有没有真改过」，也不再因为退回原始整条而清掉旧草稿）。
- Cut 页「最近编辑」里，卡片一律当作草稿：右上角都带橙色「草稿 + 成片时长」角标（还没打开过的按原片时长显示）。点这张卡进剪辑页会直接还原上次现场（几段、从哪下刀、停在哪一帧），不是从头一条完整片段。
- 相册 / 文件临时导入的视频不留草稿（临时文件用完即删，没有稳定身份）。
- 「最近编辑」里长按卡片只有两项：「编辑」（进剪辑页，等同点卡片）和「删除」。删除会弹确认框「删除「标题」？」，确认后连视频库里的文件、缩略图、草稿一起删掉，相册里的原片不受影响，删完 toast「视频已删除」。

### V4.0 · Mine 功能完善

- Mine 页新增独立入口「功能选择」，排在「导出与播放设置」上面（不塞进设置页）：点进去只有一个分组、两个开关，显示英文名 `List` / `Cut`，可以二选一也可以都开。关掉的那个不再出现在底部 Tab 栏，Mine 恒定显示；两个至少保留一个（只剩一个时另一个开关置灰）。入口那一行的副标题实时反映当前选择（`List + Cut` / `List` / `Cut`）。开关值存 `UserDefaults`（`tab.list.visible` / `tab.cut.visible`，见 `TabPrefs`），冷启动仍然生效。
- 底部 Tab 栏由系统 `TabView` 改成自绘：iOS 17 的 `TabView` 在子页数量变化后会留下空白页，用 `.id` 强制重建又会把正在显示的设置弹窗一起关掉。新实现用 `VStack { 三个常驻页面 ZStack + 自绘 Tab 栏 }`，切 Tab 不丢各自的导航栈 / 滚动位置，拦腰关掉某个 Tab 时页面和弹窗都不受影响。
- 设置里关掉当前所在 Tab 时，自动落到第一个可见 Tab；深链（`leogotoplay://cut` 等）也会跳过已隐藏的 Tab。
- 「功能选择」页里 List / Cut 两行各加高 20pt（44pt → 64pt，实测行距 64.3pt），开关更好按。
- 关掉哪个 Tab，对应能力一起收口：List 关闭时，剪辑页导出的确认框里不再出现「存入视频库」，只剩「保存到相册」（视频库页都没了，没地方放）；Cut 关闭时，List 页（含文件夹页、全部视频页）长按视频的菜单里不再出现「剪辑」，播放页右上角「更多」里也不再出现「剪辑」（剪辑页入口已隐藏）。

### V3.2.1 · 播放页控制层

- 暂停态控制层常驻：`scheduleAutoHide` / `scheduleLockAutoHide` / `bumpActivity` 都先判断 `viewModel.isPlaying`，不播就不排 3 秒计时；新增 `.onChange(of: viewModel.isPlaying)`，暂停时取消计时并把控件（含锁模式按钮）重新显示出来，继续播放时才重新开始 3 秒倒计时。计时任务醒来后也会再查一次播放状态，避免暂停瞬间被旧计时误关。
- 从列表进入播放页默认直接播放：`PlayerViewModel.init` 里 `playImmediately(atRate: 1)` + `isPlaying = true`（以前是建好 `AVPlayer` 停在暂停态，等用户点播放），页面 `.task` 里再兜一次 `play()`。
- 两侧亮度 / 音量手势收紧：只在控制层可见时生效（`.allowsHitTesting(!isLocked && controlsVisible)`，`sideDrag` 里再 `guard controlsVisible`），并且必须先判定为竖直方向（`|Δy| > |Δx|` 且 > 4pt）才进入调整，横向划屏不再弹滑杆、不再误改亮度。
- 底部控制区整体上移 45pt：`bottomPanel` 的 `.padding(.bottom)` 20 → 50 → 65（两次分别上移 30pt、15pt）。

### V3.3 · 剪辑页交互打磨

- 时间轴改成「固定居中播放头 + 胶片可平移」：白色播放头固定在正中，胶片按 `stripX = width/2 - (成片时间/总时长)*width` 平移，两侧各留半个屏幕的滑动余量，滑空的区域铺淡色空轨道。拖动 = 平移 + 同步 scrub，松手保持位置不回弹（位移 < 6pt 的轻点才把被点时间送到播放头位置）。
- 整页比例按参考图重排：预览区按内容区高度取固定比例（`0.60 × 内容区高`，约 54% 屏高，原先是 58%），限宽 `0.68 × 屏宽`、水平居中，两侧留黑底；预览上方留 30pt 呼吸位（整体下移）；时间轴 `trackHeight` 64 → 84；时间轴与工具条之间固定 30pt（原先是弹性间隔约 80pt）；工具条高度 88 → 58（图标 24 → 22、文字 12 → 11、单元宽 68），整条靠底、距安全区约 30pt。
- 拖动 / 点按时间轴时自动暂停：`onScrub` 先调 `EditorViewModel.pauseForScrub()`（仅在 `isPlaying` 为真时 pause），避免边播边 seek 造成画面来回跳；停下的位置就是松手位置，再点预览即可从这里续播。

### V3.1 · 剪辑页重构（分段式编辑）

- 顶栏只留「关闭 / 导出」两项：去掉右上角的「剪辑」标题、视频名副标题、「重置」按钮，以及「导出」左边那个画面比例（填充↔适应）圆钮。
- 预览下方新增播放条：左边「当前时间 / 总时长」，中间「后退 1 秒 · 播放暂停 · 前进 1 秒」三个按钮。
- 页面纵向顺序按参考图定稿：预览 → 播放条（左侧成片时间 / 右侧撤销·重做）→ 时间轴 → 底部横向滚动工具条：分割 / 删除 / 变速 / 音量 已实现，动画 / 滤镜 / 字幕 / 贴纸 / 转场 点了只提示「xx · 开发中」，留给后续扩展。播放条去掉了倒退/前进两个步进键，也不再放播放按钮：点预览画面即播放/暂停（播放中画面中央不显示播放图标）。时间轴上方那行「成片 · 段数 · 当前段」也整行删除，时长改由播放条左侧和段内角标呈现。右侧是撤销（`arrow.uturn.backward`）和重做（`arrow.uturn.forward`）两个按钮，不可用时降到 25% 透明度并禁用；`EditorViewModel` 里维护 40 步快照历史，分割 / 删除 / 变速 / 音量都会入栈，新操作会清空重做栈。点时间轴选区以外的地方（预览画面、页面空白处）都会取消选中，白框和把手一起消失；整页加了 `contentShape` + 根级 tap，只是兜底，工具条按钮与时间轴手势优先级更高。变速改成滑杆（0.25x–5.0x、步长 0.05，实时显示倍速并附「恢复原速」），松手才重建 composition，拖动过程不卡。
- 时间轴改成「固定居中播放头 + 胶片条可平移」：播放头永远是屏幕正中那根白线，胶片按 `stripX = width/2 - (成片时间/总时长)*width` 绘制，所以时间轴两侧各留半个屏幕的滑动距离（总行程 = 一屏宽，起点（0s）左半屏是空轨道、往后拖胶片从中间往左滑），空出来的位置画成淡色空轨道，不会显得像被截断。拖动时间轴 = 平移胶片 + 同步 scrub（拖动时 `onChange(of: playhead)` 不抢状态），松手保持当时的位置（不会回弹：只有位移小于 6pt 的轻点才把被点的时间送到播放头位置），播放时胶片自动跟随播放头滑动。
- 时间轴从原来的「双柄裁剪滑块」换成 `EditTimelineView`：整段胶片 + 分段框 + 播放头；点或拖时间轴移动播放头、点在某一划段上就选中它；被删掉的空隙压暗。选中态按参考图做成白色 3.5pt 描边（框与胶片同高、同起点，像素级对齐），选中段左右各加一个白色夹持把手（白色圆角块 + 中间一根深色竖条，外侧圆角、内侧贴齐胶片），未选中的段只有淡淡的边；进页面默认不选中任何段，点时间轴或点功能键才出现选中态；每段左上角带时长角标（如 `12.0s`，变速后显示该段的成片时长），变速段再加一个橙色 `1.5x` 角标。裁剪手柄随之取消，裁剪靠「分割 + 删除」完成。
- 时间轴按「成片时间」铺：删掉的片段不再占位置，剩下的片段自动首尾相接（段间留 2pt 纯黑缝，与播放头同宽，3x 屏上量到 6px），所以时间轴宽度 = 成片总时长、播放头位置就是成片时间；胶片帧也按成片时间重新取图（Core 新增 `generateFramesStreaming(forVideoAt:times:)`），分割 / 删除 / 变速后自动重铺。播放条上的当前时间/总时长同样改成成片时间。
- 选中逻辑：点时间轴任意位置会同时移动播放头并选中该段；点下方任意功能键也会先把播放头所在（或最近）的段选中再执行；「分割」时若播放头没落在该段内，自动从该段中点下刀。
- 剪辑模型从单一裁剪区间升级为分段 `Clip(start, end, speed, volume)`：预览和导出共用同一条 `AVMutableComposition`——各段按顺序插入、倍速用 `scaleTimeRange`、分段音量用 `AVAudioMix`，时间轴上的成片时长按倍速换算。
- 时间轴缩略图加载改快：新增 `ThumbnailService.generateFramesStreaming`，走 `generateCGImagesAsynchronously` 批量并行、容差放到最大（直接取关键帧）、尺寸 160，出图即回调；时间轴先铺灰色占位，再逐格把真帧填进去，不用等整条胶片算完。
- 导出踩了一个 AVFoundation 的坑：同一条 composition 里「既有原速段又有变速段」时 `AVAssetExportSession` 必定失败（AVFoundationErrorDomain -11800、底层 -16364），而把整条 composition 统一缩放却是正常的。所以新增的 `VideoExporter.export(sourceURL:clips:quality:)` 在有变速时改走两遍：先按「相邻同倍速」分组逐组导出中间文件（组内整条缩放），最后用 `AVAssetExportPresetPassthrough` 无损拼接。实测 2 段（0–6s 原速 + 6–45.8s 2x）导出得到 25.88s、1080×1920、带音轨的 mp4。
- 导出失败时的报错信息补全为「AVFoundationErrorDomain -11800 · 描述」，方便定位。
- DEBUG 新增启动钩子 `-openEditorFirst YES`，视频库首页可直接进剪辑页方便验证。

### V3.0 · Cut 页入口调整

- 顶部深色卡片去掉「LEOGOTOPLAY CUT」标题和两段说明文案，改成「热门工具」四宫格：AI 画质增强 / 一键去水印 / 一键成片 / 智能字幕；四项都还没开发，点击只弹「xxx · 开发中」提示，留着后续接功能。
- 卡片里的两个胶囊按钮（从相册选片 / 从视频库选）随文案一起去掉，选片入口统一收敛到下面两块卡片。
- 原来的「导入到视频库」「素材管理」两块卡片去掉，只留一个「从相册选片」入口（图标 `photo.stack`，走系统相册）：卡片通栏、左右两边与上方「热门工具」卡对齐，高度收窄（上下内边距 11pt），卡片里只有图标 + 「从相册选片」一行字（去掉了原来的副标题「从系统相册挑视频」），两者都居中；图标是 30pt 圆角方块，底色为主色 32% 的橙（从 16% 加深到 32%，避免按钮感太弱）、加号本身用主色（表达“添加”语义，避免大块纯色色块显得突兀）；卡片底色是 `Theme.accentSoftGradient` 的淡橙渐变（左上浓、右下淡）加 1pt 淡橙描边，高度再 +5pt（上下内边距 16pt），选完直接进剪辑器。
- 页面底部的「剪辑流程」（1 选片 / 2 裁剪 / 3 导出·入库）整块卡片连同 `workflowCard`、`flowStep` 代码一并删除，Cut 页现在只有「热门工具」「从相册选片」「最近素材」三段。
- 「最近素材」这一段改名为「最近编辑」，下面那行说明「点一下就能继续剪」删掉，只留标题。
- 「导入到视频库」和「从 List 中选片」两条从 Cut 页移除后：文件 / 相册导入视频库仍走 List 页右上角入口，从 List 选片仍走播放器外的视频库列表，能力没有丢。

### V2.6 · 锁按钮左移与滑杆按需浮现

- 锁按钮从右侧音量滑杆下方挪到左侧、亮度滑杆下方。
- 亮度滑杆和音量滑杆默认完全不显示；只有手指在左 / 右两侧区域按下并滑动时才浮出来，松手 1 秒后自动消失。
- 两侧触控区大幅加宽（竖屏 96pt、横屏 132pt，竖直方向覆盖滑杆高度），不用瞄准那根 6pt 细条就能调；滑杆本身不可点击（`allowsHitTesting(false)`），只负责显示。
- 百分比数字常驻占位、只切透明度，浮现时滑杆长度不会跳。
- 顶栏整排（返回 / 标题 / 横屏 / 更多）整体下移到灵动岛下方：竖屏顶部留白 62pt、横屏 58pt（iPhone 15 Pro Max 安全区顶部 59pt、灵动岛占 11~48pt），标题和按钮不会再被灵动岛盖住。

### V2.5 · 锁定态控件的自动隐藏

- 锁按钮从 32pt 放大到 48pt，并整体下移一点，更好按。
- 进入锁定状态后不再一直亮着：3 秒没有任何操作，锁按钮一起淡出；此时点一下屏幕，锁按钮重新出现并重新计时。
- 锁定态下进度条仍然显示但不可拖动（滑杆手势禁用、运输控件整排隐藏），同样 3 秒后随着锁按钮一起淡出，点屏幕再次唤回。
- 解锁后恢复正常控制层并重新开始 3 秒计时。

### V2.4 · 播放器全屏按钮常驻与锁定

- 横屏（全屏）播放时不再自动收起顶栏：返回按钮和横屏按钮一直留着，点横屏按钮回到竖屏正常播放，点返回按钮直接退出视频；底栏进度与播放控制仍然 3 秒后自动隐藏。
- 横竖屏切换只切换布局分支：`onAppear` / `onDisappear` / `.task` 都挂在最外层，切换分支不会触发 `onDisappear` 把横屏状态清掉（修掉了「点一下横屏立刻弹回竖屏」）。
- 音量滑杆下方新增锁按钮（默认 `lock.fill`）：点一下变成开锁图标 `lock.open.fill` 并进入锁定状态——所有按钮、进度条、左右滑杆和画面点击手势全部失效，屏幕上只留这一个开锁按钮；再点它恢复成正常控制。
- 锁定时会飘一条「已锁定，点击锁图标解锁」提示，横屏下同样生效；V2.5 起锁定态的锁按钮与进度条也走 3 秒自动隐藏，详见下一节。

### V2.3 · 播放器画面与横屏 / 投屏

- 视频默认按原始宽高比完整显示（aspect fit，多出来的部分留黑边），不再默认裁切填满；需要填满时仍可从「⋯」里切到画面填充。
- 右上角「⋯」左边新增横屏按钮（`iphone.landscape` / `iphone` 图标切换），点一下把播放页转成横屏，再点回到竖屏；退出播放页时若仍是横屏会自动恢复竖屏。
- 「⋯」菜单新增「投屏」：弹出的面板里是系统 `AVRoutePickerView`（AirPlay 设备选择），选中后画面投到电视 / 音箱，手机上的进度条依旧可控。
- 横屏实现：播放页把整页旋转 90° 铺满横向画面（按 430×932 换算出 932×430 的横屏画布），不改设备方向，其它页面固定竖屏；左右滑杆在横屏下自动缩短，避免撑破横向布局。

### V2.2 · 播放器控制层

- 右上角收起为「⋯」更多：点开弹出底部操作面板，内含剪辑、画面填充/适应、投屏；实现上用 Button + `confirmationDialog` 而不是 `Menu`，因为 `Menu` 自带的图标内边距会让这个圆形按钮和左边的横屏按钮上下错位。
- 进播放页时控制层全部展示；3 秒无操作自动淡出（顶栏、底栏、左右滑杆一起隐藏）。点画面立刻隐藏，再点一次重新出现并重新计时；播放、拖动进度、切上下一个、改倍速/循环、拖亮度音量都会重置计时。
- 打开倍速面板期间不自动隐藏。

### V1.1.0 · 播放器

- 播放控制居中：上一个 / 倒退 10 秒 / 播放暂停 / 前进 10 秒 / 下一个，五个按钮同一排；「上一个 / 下一个」在同一个文件夹的视频队列里循环切换。
- 同排最左是循环模式菜单：单曲循环（默认）/ 文件夹循环 / 列表播放 / 单曲停止。
- 同排最右是倍速按钮，点开是 0.25x–5x 的滑块（步进 0.05），当前倍速在滑块标题和按钮上同步显示。
- 画面填充开关从底栏挪到顶栏（视频右上角圆形按钮），底栏位置让给三段式控制。
- 播放器左右两侧各有一条竖向滑杆：左侧亮度（`UIScreen.main.brightness`），右侧音量（`MPVolumeView` 写系统音量，取不到滑杆时退回 `AVPlayer.volume`）。在两侧区域上下拖动即调整，拖动时滑杆高亮并显示百分比，松手 1 秒后收起。

### V1.0.5 · 空态与标题

- 文件夹内页只有在「既没有视频、也没有子文件夹」时才显示 `这是个空文件夹`；已有子文件夹或视频就不再出现空态卡片。
- 首页「文件夹」分组副标题从说明文案改成数量，例如 `3 个文件夹`（按当前根目录下的文件夹数计）。
- 视频长按菜单里去掉了「收藏 / 取消收藏」两项，长按只剩 播放 / 剪辑 / 移动 / 重命名 / 删除。
- 文件夹内页去掉「子文件夹」小标题和 `N 个` 计数，子目录直接从顶部开始列。

早期版本截图（V1.0.3：`+` 建文件夹 / 相册导入，文件夹内 `+` 建子文件夹 / 添加视频）：`06-root-buttons.png`、`07-folder-add-video.png`；更早的 `04-list-plus.png`、`05-folder-subfolder.png` 里 `+` 与相册图标尚未交换、文件夹内还是操作菜单。

## 目录结构

一个仓库、两个 App 外壳、一个共享内核，用一个 workspace 把三者挂在一起：

```
Leogotocool/                       # 仓库根（本目录）
├── LeogotoPlay.xcworkspace        # 平时只需要打开这个
├── apps/
│   ├── ios/
│   │   ├── LeogotoPlay-iOS.xcodeproj
│   │   └── Sources/
│   │       ├── App/               # App 入口、RootTabView、AppConfig（Tab 配置）
│   │       ├── DesignSystem/      # Theme（颜色/字号）+ 通用组件
│   │       ├── Features/          # Cut / List / Mine / Player / Editor
│   │       └── Resources/         # Info.plist、Assets.xcassets
│   └── macos/
│       ├── LeogotoPlay-macOS.xcodeproj
│       └── Sources/
│           ├── App/               # @main、NavigationSplitView 宿主、菜单命令
│           ├── DesignSystem/      # MacTheme、MacComponents（卡片/空态/弹窗）
│           ├── Features/          # Root（侧栏）/ Cut / Library / Player / Editor / Mine
│           └── Resources/         # Info.plist
├── packages/
│   └── LeogotoPlayCore/           # 端无关逻辑，Swift Package
│       └── Sources/LeogotoPlayCore/
│           ├── Models/            # VideoItem、VideoFolder、UserAccount、AuthSession
│           ├── Store/             # LibraryStore、AuthStore（@MainActor，Combine）
│           └── Services/          # 文件存取、导入、导出、缩略图、Keychain、账号服务
├── docs/                          # ARCHITECTURE.md、截图
└── scripts/
    └── generate_xcodeproj.py      # 由文件列表生成两个 .xcodeproj + 一个 workspace
```

分层原则：**Core 只放端无关逻辑**（不 import UIKit / AppKit，不出现 `UIImage`/`NSImage`/`Color(uiColor:)`）；导航、播放画面、配色与系统集成留在各自 App 里。这样 iOS 和 macOS 只维护「壳」，业务逻辑改一次两端都生效。

## 运行

需要 Xcode 15.2+；部署目标 iOS 16.0 / macOS 13.0。

```bash
# 打开 workspace（推荐，一次加载两端 + 共享包）
open LeogotoPlay.xcworkspace
```

在 Xcode 里选择 scheme `LeogotoPlay-iOS` 或 `LeogotoPlay-macOS`，选好模拟器 / My Mac 后 `Cmd + R`。真机需要在 *Signing & Capabilities* 里指定自己的 Team（工程未写死 Team）。

命令行验证（本机已跑通）：

```bash
# iOS（模拟器）
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project apps/ios/LeogotoPlay-iOS.xcodeproj -scheme LeogotoPlay-iOS \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 15 Pro Max' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build

# macOS（本机 run，ad-hoc 签名）
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project apps/macos/LeogotoPlay-macOS.xcodeproj -scheme LeogotoPlay-macOS \
  -configuration Debug -destination 'generic/platform=macOS' \
  -derivedDataPath build build

# 只校验共享包
cd packages/LeogotoPlayCore && swift build
```

> 若 `xcode-select -p` 指向 CommandLineTools，`xcodebuild` / `xcrun` 会找不到 SDK，命令前加 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`。

**新增 / 删除源文件后必须重跑** `python3 scripts/generate_xcodeproj.py`，工程的编译清单是脚本按目录扫出来的，不重跑会报 “cannot find X in scope”。

## 调试入口

两端都留了只在 Debug 生效的直达钩子，方便截图和验证页面：

- iOS：启动参数 `-startTab cut|list|mine`，或深链 `leogotoplay://cut|list|mine`
- macOS：启动参数 `-startSection cut|library|mine`；`-autoOpenFirstVideo YES` 会自动打开最近视频的剪辑窗口

```bash
# macOS 直接打开剪辑窗口
open -a "$PWD/build/Build/Products/Debug/LeogotoPlay.app" \
  --args -startSection cut -autoOpenFirstVideo YES
```

## 数据与权限

- iOS 数据在 App 沙盒 `Documents/LeogotoPlay/`，macOS 在 `~/Library/Application Support/LeogotoPlay/`，都是 `Media/`（视频文件）+ `Thumbnails/`（封面）+ `library.json`（元数据）。
- 登录态存 Keychain，账号资料存本地 JSON；`AuthService` 是协议，换成真后端只改实现。
- 相簿读写需要 `NSPhotoLibraryUsageDescription` / `NSPhotoLibraryAddUsageDescription`（两端 Info.plist 已写）。

## Bundle 标识

| 端 | Bundle ID | 说明 |
| --- | --- | --- |
| iOS | `com.leogotoplay.app` | 深链 `leogotoplay://` |
| macOS | `com.leogotoplay.mac` | 本机 ad-hoc 签名，未沙盒 |
