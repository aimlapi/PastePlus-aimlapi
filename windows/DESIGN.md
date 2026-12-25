# PastePlus for Windows 设计规范

Windows 版写界面时照这份文档做：间距、排版、字号、圆角、颜色、图标、动效、交互和文案。
数值都取自 mac 版 Swift 源码（`Sources/PastePlus/PanelDesign.swift`、`PanelComponents.swift`、`AppIcon.swift`、
`SettingsPanelView.swift`、`HistoryCardContent.swift`，以及 `Sources/PastePlusCore/DomainModels.swift` 里的布局常量）。
mac 源码改了而这里没跟上时，以 mac 源码为准，并顺手把本文改对。

---

## 0. 取舍原则

遇到冲突时按下面的顺序判断：

1. **视觉跟 mac**：颜色、字号、间距、圆角、阴影、组件外形、信息结构（卡片里放什么、设置怎么分组）都和 mac 一致。
   用户在两台电脑上看到的应该是同一个产品。
2. **手感跟 Windows**：快捷键、右键菜单、键盘焦点、托盘、通知、窗口激活、DPI 缩放、无障碍按 Windows 习惯做。
   不把 mac 的操作方式硬搬过来（例如不显示 ⌘ 符号，不要求用户在“菜单栏”里找图标）。
3. **看起来一样比数值一样重要**：Windows 渲染和 mac 有差别（中文字重、阴影、像素对齐）。
   数值照搬后在虚拟机截图里明显不像时，可以微调，但要在代码注释里写原因，并记到 `HANDOFF.md`“与 mac 的差异”。
4. **做不到就简化，不要将就模仿**：mac 的某个效果在 WinUI 上做不出来或代价太大时，换成更朴素、干净的做法，
   并在 `HANDOFF.md` 记录。不要拼一个“差不多但有瑕疵”的仿制品。
5. **不用 WinUI 默认外观**：面板和设置窗口里的按钮、输入框、分段选择都按本文自己画（`PanelControls`）。
   设置窗口里允许用系统 `ToggleSwitch`、`NumberBox`、`MenuFlyout`、`ContentDialog`，但颜色要改成我们的 token（参考 `SettingsWindow.Build()` 对 ToggleSwitch 的处理）。
   **不使用 Windows 系统强调色**，强调色永远是 `Palette.Accent`。
6. **mac 没有的新界面**：先用已有组件拼；需要新组件时用本文的 token 构造，放进 `PanelControls`，并在本文第 6 节补一条。

---

## 1. 单位与字体

- **mac 的 pt = WinUI 的有效像素（epx），数值 1:1 照搬**。现有界面就是这样对齐的，截图对比已确认大小一致。
- **字体不设置 `FontFamily`**，用系统默认（Segoe UI Variable，中文回退微软雅黑 UI）。mac 的 `.rounded` 字形在 Windows 上没有对应，不要找圆体替代。
- 等宽字体（颜色值、快捷键、技术信息）：`new FontFamily("Cascadia Mono, Consolas")`。
- 图标字体：`FontIcon`（Windows 11 是 Segoe Fluent Icons，Windows 10 自动回退 Segoe MDL2 Assets），不要写死字体名。

### 字号表

| 角色 | mac token | 字号 | 字重 | 用在 |
| :--- | :--- | ---: | :--- | :--- |
| 页面标题 | `pageTitleFont` | 22 | SemiBold | 设置页每个分区的大标题 |
| 品牌 / 小节标题 | `brandFont` / `sectionTitleFont` | 14 | SemiBold | 侧栏“PastePlus”、空状态标题、主题卡标题 |
| 正文 | `bodyFont` | 13 | Regular | 卡片预览文字、搜索框输入、设置侧栏项 |
| 设置行标题 | `bodyFont.medium` | 13 | Medium | `SettingsRow` 左侧标题 |
| 标签 | `labelFont` | 12 | SemiBold | 按钮文字、筛选胶囊、状态胶囊、提示条、设置分组标题、卡片类型名 |
| 说明 | `captionFont` | 11 | Medium | 设置行说明、脚注、页面副标题、分段选择（SemiBold） |
| 等宽工具 | `utilityFont` | 11 | Medium | 快捷键标签、版本号、路径 |
| 微型 | — | 10 | Medium / SemiBold | 卡片时间、卡片底部来源和长度、侧栏“联系作者”小标题 |

- **最小字号 10**。mac 有几处 9pt（文件卡片的大小和时间），Windows 上中文 9 像素发糊，统一用 10。
- **中文字重的坑**：微软雅黑只有 Light / Regular / Bold。`Medium` 显示成 Regular，`SemiBold` 显示成 Bold。
  所以中文的层级**主要靠颜色**（`TextPrimary` / `TextSecondary` / `TextMuted`）区分，不靠 Medium 和 Regular 的差别；
  SemiBold 只用在上表规定的位置，不要给正文、说明加粗。
- 单行文字一律 `TextTrimming = CharacterEllipsis`，胶囊、按钮、卡片头部不允许折行。
- 多行说明（设置行说明、脚注）设 `TextWrapping = Wrap`，行高约字号 × 1.45（11 号字 `LineHeight = 16`）。其他地方不手调行高。

---

## 2. 颜色

**唯一来源是 `src/PastePlus.App/Views/Palette.cs`**，与 mac `ThemeCatalog` 全部 6 套主题一一对应，并保留 `System`（跟随 Windows 应用深浅色模式映射到 `ink` / `paper`）：

| 主题 ID | 中文名 | 英文名 | 特点 |
| :--- | :--- | :--- | :--- |
| `ink` | 暗夜墨色 | Midnight Ink | 深色默认，紫蓝强调 |
| `paper` | 晨雾微光 | Morning Paper | 浅色默认，靛蓝强调 |
| `blueprint` | 赛博朋克 | Cyberpunk | 深黑底 + 霓虹黄/青强调、等宽标签、紧凑小圆角 |
| `glass` | 流光玻璃 | Liquid Glass | 浅色半透明，支持 `ThemeSurfaceSolidity` 不透明度调节与 WinUI `DesktopAcrylicBackdrop`（不支持时自动回退不透明冰蓝磨砂渐变） |
| `pixel` | 像素背包 | Pixel Pack | 靛蓝像素风、0 圆角直角、`#596681` 单层描边、`#0B0D18` 硬偏移阴影 |
| `brutalism` | 粗野主义 | Brutalism | 纯黑高对比、霓虹黄强调、0 圆角直角、0 阴影、实色强调竖条 |

代码里不出现裸色值（例外见本节末尾）。需要新颜色时先去 mac 的 `ThemePalette` 找对应 token，找到就加进 Palette，找不到就用透明度从现有 token 派生。

### token 的用途

| token | 用途 |
| :--- | :--- |
| `BgBase` | 面板底色、设置窗口内容区底色（流光玻璃下由 `ApplyWindowBackdrop` + `GlassWindowBackdropBrush` 叠加原生亚克力或磨砂渐变） |
| `BgElevated` | 卡片、设置分组卡片、提示条、分段选择的选中块 |
| `BgHighlight` | 控件常态底色：图标按钮、搜索框、状态胶囊、输入框；筛选胶囊悬停 |
| `BgHover` | 图标按钮悬停；步进按钮底（@0.6） |
| `BgSidebar` | 设置窗口侧栏 |
| `TextPrimary` | 标题、正文、选中项文字 |
| `TextSecondary` | 设置分组标题、状态胶囊、图标按钮的图标 |
| `TextMuted` | 说明文字、未选中项、时间、占位符 |
| `TextDim` | 装饰性图标、禁用的步进按钮 |
| `Border` | 控件描边（mac 叫 hairline）、卡片常态描边、面板内分隔线（流光玻璃改用 `#C4D9F0 @0.90` 冰蓝描边保证控件边界清晰） |
| `BorderSubtle` | 设置分组卡片描边、设置行分隔线、分段选择外框（流光玻璃用 `#102033 @0.12` 保持各不透明度下的可读性） |
| `Accent` | 选中、键盘焦点、主按钮、开关打开、滑块填充、搜索框聚焦图标 |
| `AccentSecondary` | 链接卡片的域名、选中竖条渐变的尾色 |
| `AccentForeground` | 主按钮（Accent 底）上的文字、勾选框对勾、开关打开时的滑块圆点 |
| `Danger` / `Warning` / `Success` | 删除和错误 / 收藏星标和提醒 / 操作成功提示 |
| `KindText` / `KindLink` / `KindImage` | 卡片类型名、筛选胶囊的小圆点（`Palette.KindTint`） |
| `QrTint` | 二维码图标、筛选点与详情强调色 |
| `SelectedFill` / `PressedFill` | 选中填充（常规 `Accent @0.14`，硬阴影像素主题用实色 `BgHighlight`）；按下填充（常规 `Accent @0.20`，像素主题用实色 `BgHover`） |
| 几何与特征 token | `CardCorner` / `HangingCardCorner` / `ControlCorner` / `PillCorner` / `PanelCorner`、`SelectionBorderWidth`、`AccentBarWidth`、`ElevatedShadowOpacity`、`ShadowColor`、`SurfaceSolidity` 及 `SupportsTranslucency` / `UsesWindowAcrylic` / `UsesHardShadow` / `UsesMonospaceLabels` / `UsesFlatSelectionAccent` |

### 半透明表面不透明度（`ThemeSurfaceSolidity`）

- 仅对 `SupportsTranslucency == true` 的主题（当前为 `glass`）生效，按主题 ID 持久化在 `AppSettings.ThemeSurfaceSolidity`（取值 `0.0–1.0`，由 `ThemeSurfaceOpacity` 夹紧并把半透明表面色向实色线性推进）。
- 普通窗口通过 `PanelControls.ApplyWindowBackdrop` 统一启用 `DesktopAcrylicBackdrop`（受 `DesktopAcrylicController.IsSupported()` 保护，且绝不覆盖 `FloatingWindow` 的 `TransparentBackdrop`），并在系统不支持亚克力时自动回退为不透明对角磨砂渐变。

### 固定的透明度配方

同一种状态在所有组件里用同一个配方，不要每个控件各调一个值。

| 状态 | 配方 |
| :--- | :--- |
| 选中填充 | `Palette.SelectedFill`（常规 `Accent @0.14`，像素主题实色 `BgHighlight`） |
| 按下填充 | `Palette.PressedFill`（常规 `Accent @0.20`，像素主题实色 `BgHover`） |
| 图标按钮悬停描边 | `Accent @0.48` |
| 列表项悬停描边（侧栏、悬停面） | `Accent @0.28`，底色 `BgHighlight` |
| 选中筛选胶囊描边 | `Accent @0.54` |
| 侧栏选中项描边 | `Accent @0.40` |
| 分段选择选中块描边 | `Accent @0.38` |
| 搜索框聚焦描边 | `Accent @0.75` |
| 输入框聚焦描边 | `Accent @0.60`；校验失败 `Danger` |
| 主按钮描边 | `Accent @0.72` |
| 选中卡片描边 | `Accent` 实色，线宽 `SelectionBorderWidth`（常规 1.5，像素/粗野主义 2.0） |
| 需要注意的卡片 / 控件描边 | `Danger @0.75` / `@0.70`，线宽 1.5 |
| 未选中筛选圆点 / 未选中竖条 | 类型色 `@0.55` |
| 彩色徽章底 | 该色 `@0.14` |
| 禁用控件 | 整体 `Opacity = 0.42` |
| 禁用设置行 | 整行 `Opacity = 0.56` |

### 阴影

统一经由 `Palette.ApplyShadow` 应用到 `RoundedShadow`（Composition DropShadow）：

| 用途 | 深色主题（ink / blueprint） | 浅色主题（paper / glass） | 模糊半径 | 下移 |
| :--- | ---: | ---: | ---: | ---: |
| 面板（卡片栏整体） | 0.42 | 0.13 | 30 / 24 | 14 |
| 卡片常态 | 0.10 | 0.045 | 5 | 3 |
| 卡片选中 | 0.22 | 0.11 | 9 | 3 |
| 浮层（提示条、菜单） | 0.32–0.34 | 0.11–0.13 | 12 | 4 |
| 设置分组卡片 | 0.10 | 0.045 | 6 | 1 |

- **粗野主义（`Brutalism`）**：`ElevatedShadowOpacity = 0`，完全关闭阴影；`RoundedShadow.Update` 在 `opacity <= 0` 时清空底板画刷与阴影，不残留底板色块。
- **像素背包（`Pixel`）**：`UsesHardShadow = true`，使用 `#0B0D18` 硬偏移阴影（`radius: 0`，`offsetX: 3`，`offsetY: 3`）。
- **流光玻璃（`Glass`）**：`ApplyShadow` 先通过 `Palette.OpaqueComposite(fill, BgBase)` 合成不透明底板，避免半透明底板在 Composition Layer 上产生发灰伪影。
- 常规主题阴影颜色为黑色；WinUI 的阴影比 mac 看起来硬一些，宁可淡也不要重。

**例外**：设置侧栏各分区的图标底色沿用 mac 的分类色（`SettingsWindow.Sections` 里的 `Rgb(...)`）；颜色值卡片的色块用记录本身的颜色。

---

## 3. 间距

基础刻度：**4 / 8 / 12 / 16 / 24**（mac `spacingXS…XL`）。新组件只用刻度值。
下表是 mac 组件里的具体数值，做同一个组件时照抄，不要“取整”到刻度。

### 历史面板（卡片栏）

| 项 | 值 |
| :--- | :--- |
| 顶栏高度 | 44 |
| 顶栏与卡片区之间 | 1 像素 `Border` 分隔线 |
| 卡片尺寸 | 176 × 176（与晾衣架相同） |
| 卡片间距 | 12 |
| 卡片行左右内边距 / 上下内边距 | 20 / 12 |
| 面板总高 | 44 + 1 + 176 + 12 × 2 = 245 |
| 顶栏内元素间距 | 12（分组之间）、8（同组内） |
| 提示条 | 高 34，距面板底 12，水平居中 |

### 卡片内部（`HistoryCardContent`）

| 区域 | 内边距 | 内容 |
| :--- | :--- | :--- |
| 头部 | 左右 12，上 10，下 6 | 类型名（12 SemiBold，类型色）· 时间（10，`TextMuted`）· 右侧收藏星 / 类型小图标 |
| 预览 | 左右 12 | 文本 13 号最多 5 行；链接先一行域名（11 SemiBold，`AccentSecondary`）再最多 4 行；图片等比缩放，6 圆角，`BgHighlight` 垫底 |
| 底部 | 左右 12，上 8，下 10 | 左：来源应用；右：长度（都是 10 号，`TextMuted`） |

头部元素间距 8（文件卡片 5）。颜色值卡片整张填该颜色，文字按明暗自动用深色或浅色（`ColorValue`）。

### 晾衣架

全部在 `PastePlus.Core/Presentation/Clothesline.cs`（对应 mac `ClotheslineLayout`）：卡片 176、间距 14、两端留白 40、工具条预算 46、
横杆距顶 10、横杆粗 6、挂点间隙 4、夹子避让 16、阴影余量 28、最大倾角 1.6°。改动先改 mac，再同步这里。

### 设置窗口

| 项 | 值 |
| :--- | :--- |
| 窗口最小尺寸 | 620 × 420 |
| 侧栏宽 | 178，右侧 1 像素分隔线 |
| 侧栏品牌行 | 左右 14，上 18；图标 18 × 18，文字 14 SemiBold |
| 侧栏项 | 高 ≥ 32，左右 10，项间距 4，图标与文字间距 10 |
| 内容区 | 左右 28，上 24，下 26 |
| 页面标题与副标题 | 间距 4 |
| 分组之间 | 20 |
| 分组标题 → 卡片 → 脚注 | 间距 7；标题和脚注左右缩进 4 |
| 设置行 | 左右 14，上下 9，最小高 46，标题与说明间距 3，左右两侧间距 16 |
| 设置行分隔线 | 1 像素 `BorderSubtle`，左缩进 14，右侧顶格 |
| 主题卡网格 | 6 套主题响应式 2/3 列网格（最小宽 145，间距 12，卡片内边距 10，最小高 78）；半透明主题（`SupportsTranslucency`）下方附不透明度滑块（`SurfaceSolidity`，拖动期间仅原地更新不重建视觉树） |

---

## 4. 圆角

圆角由 `Palette` 主题 token 驱动（下表为 `ink` / `paper` 默认值）：

| 角色 | token | ink / paper | blueprint | glass | pixel / brutalism |
| :--- | :--- | ---: | ---: | ---: | ---: |
| 面板（卡片栏外框） | `PanelCorner` | 18 | 14 | 20 | 0 |
| 卡片、设置分组卡片、提示条、空状态卡片 | `CardCorner` | 12 | 8 | 16 | 0 |
| 晾衣架挂卡 | `HangingCardCorner` | 10 | 6 | 14 | 0 |
| 控件（图标按钮、操作按钮、输入框、分段选择外框） | `ControlCorner` | 9 | 6 | 12 | 0 |
| 胶囊（筛选、状态、搜索框） | `PillCorner` | 14（或高度一半） | 6 | 14 | 0 |
| 侧栏项、提醒条 | — | 8 | 6 | 8 | 0 |
| 分段选择的选中块 | — | `max(0, ControlCorner − 2)` | 4 | 10 | 0 |
| 步进按钮组、卡片内图片、快捷键标签 | — | 6 | 6 | 6 | 0 |
| 颜色小色块 | — | 3 | 3 | 3 | 0 |
| 图标容器 xs / sm / md / lg / xl | — | 4 / 5 / 6 / 8 / 12 | 同左 | 同左 | 0 |

- **嵌套时内圆角 = 外圆角 − 两者之间的内边距**（不小于 0），不要内外用同一个半径。
- `pixel` 与 `brutalism` 使用 0px 锐利直角，并在卡片栏、托盘与收藏夹网格等无边框窗口通过 `WindowHelper.SetRoundedCorners(hwnd, false)` 关闭 Windows 11 系统窗口圆角；`blueprint` 采用 6–8px 利落小圆角（不模拟斜角裁切）。
- 设置窗口是系统窗口，窗口自身圆角交给 Windows 11，不要自己画。

---

## 5. 图标

- 线性图标，`FontIcon` 字形放在 `PanelControls.Icons`，注释写清对应 mac 的哪个图标。新图标加在这里，不在业务代码里写字形码。
- 不用 emoji，不用彩色位图图标（应用自身图标和来源应用图标除外）。
- 尺寸（字形 / 容器 / 容器圆角），对应 mac `AppIconSize`：

| 尺寸 | 字形 | 容器 | 用在 |
| :--- | ---: | ---: | :--- |
| xs | 10 | 16 | 行内、状态胶囊、卡片小图标、清空搜索 |
| sm | 12 | 20 | 提示条徽章、菜单项、紧凑按钮 |
| md | 13 | 24 | 设置侧栏、标准列表 |
| lg | 15 | 30 | 工具栏主要操作 |
| xl | 22 | 44 | 空状态徽章 |

- 工具栏图标按钮固定 30 × 30，字形 13～14。
- 图标颜色：常态 `TextMuted` 或 `TextSecondary`，装饰 `TextDim`，选中 / 聚焦 `Accent`，危险操作 `Danger`。
- Segoe Fluent 的字形视觉上比 Lucide 略大，同尺寸看起来偏重时可以小 1 号。

---

## 6. 组件

都在 `src/PastePlus.App/Views/PanelControls.cs`（设置窗口专用的在 `SettingsWindow.cs` 末尾）。业务视图里不散写样式，需要的样式先加成组件。

托盘紧凑窗口宽 360、高 440（也是「跟随光标」形态的面板）：顶行紧凑筛选胶囊（无圆点、左右 8）+ 删除 / 完整历史 / 设置三个图标按钮，下一行 32 高搜索胶囊，再下面是记录列表；图片两列、每格 164；比 mac 的 320×440 略宽，为 Windows 字体和三个工具按钮留位。键盘选中项用 `Accent` 1.5 描边。正从其他设备接收的内容也列在里面，不能选中，键盘移动时跳过。

截图工具条沿用主题浮层，内边距 8、圆角 12、按钮 30×30，使用支持键盘焦点的 `PanelControls.ToolButton`；选区外的工具条贴边后可横向滚动。标注用 mac 的固定八色（定义在 `Palette.AnnotationColors`），第一阶段使用细 / 中 / 粗三档；与 mac 的连续调节不同，后续再补连续调节。文字 14 / 18 / 26 epx，线宽 2 / 3 / 5 epx。历史文本钉图卡片内容宽 340、内边距 18×14、字号 14，最长显示高度 2000；图片与截图钉图按 100% 原始像素显示，截图钉图仅保留圆角、不保留外边距与截图阴影，改用纯 Core 8 切片预乘 BGRA8 主题色高斯阴影（`ShadowPad = 12` epx，常态 `radius 5 / opacity 0.40 / offsetY 1`，悬停/拖动抬升 `radius 7 / opacity 0.55 / offsetY 1.5`，内部像素严格 `A = 0`），悬停显示 2px `Accent` 描边与右上角 20×20 圆形关闭按钮（拖动时隐藏）。

截图选区与吸附：悬停时窗口 / 子窗口切换和会话元素缓存命中都在指针移动当帧同步出框；缓存没覆盖的位置按 `elementSnapDelayMilliseconds`（默认 0 ms 即时，移动中每 20 ms 合并派发一次；范围 0–1000 ms，步进 20 ms，大于 0 时为停留后识别，设置 › 截图「选区与吸附」可调）在后台用 UI Automation（兜底 MSAA）识别界面元素，按元素 → 子窗口 → 窗口 → 全屏回落（跳过桌面壁纸宿主 `Progman` / `WorkerW`、点击穿透 / 全透明覆盖层、`Intermediate D3D Window` 等渲染宿主子窗口和分组框）；选区切换使用临界阻尼弹簧平滑形变（`Response = 0.11s`、最长 0.22s，与 mac 一致，遵循 `UISettings.AnimationsEnabled`）；悬停态滚动鼠标滚轮可沿吸附层级栈逐级放大/缩小范围（每 120 刻度切 1 级，单次最多 2 级，尺寸标签临时附加 `· 类型 序号/总数` 1.5s，滚轮锁定期间采用 10 DIP 防手抖阈值）；未锁定时按 `Enter` 直接锁定当前悬停/全屏选区进入标注。

0.4.1 对齐 macOS 0.18.9：矩形圆角 0–40 epx，实际值不超过图形短边一半；文字、矩形、直线、箭头共用序号，文字以 ①–⑳ / (21)… 前缀显示，其他工具在起点上方绘制同色圆徽标，靠顶部时改放下方。文字布局统一使用 `CaptureTextLayout`，横向留边 8、纵向 5，编辑时至少预留 160 宽（小选区按可用宽度缩小），内容高于选区时保留草稿并提示。单击已有标注仅自身透明度 1→0.7→1，240 ms 一次，不显示额外选框；系统关闭动画时跳过，新建和文字提交不触发。选择状态不写入导出。

| 组件 | 规格 | mac 对应 |
| :--- | :--- | :--- |
| 图标按钮 `IconButton` | 30 × 30，圆角 9，1 像素描边；常态 `BgHighlight` + `Border`，悬停 `BgHover` + `Accent@0.48`，按下 `Accent@0.20` 并缩到 0.92；必须有提示文字 | `IconOnlyButtonStyle` |
| 操作按钮 `ActionButton` | 高 ≥ 32，左右 12，圆角 9，12 SemiBold；普通：`BgHighlight` 底 + `Border` 描边；主按钮：`Accent` 底、`AccentForeground` 字、`Accent@0.72` 描边；按下缩到 0.975、不透明度 0.82 | `CapsuleActionButtonStyle` |
| 筛选胶囊 `FilterPill` | 高 28，左右 10，7 × 7 类型色圆点 + 12 SemiBold；选中 `SelectedFill` + `Accent@0.54` 描边、文字 `TextPrimary`；未选中透明、文字 `TextMuted`，悬停 `BgHighlight` | `PanelFilterButton` |
| 状态胶囊 `StatusChip` | 高 28，左右 10，`BgHighlight` + `Border`，12 SemiBold `TextSecondary` | `PanelStatusChip` |
| 搜索框 | 高 32，宽 280，左右 12，胶囊形；放大镜聚焦时变 `Accent`；有内容时右侧出清空按钮；聚焦描边 `Accent@0.75` | `PanelSearchField` |
| 紧凑历史搜索 | 卡片栏宽 220、晾衣架宽 180，为收藏筛选留位，避免 1024 宽窗口溢出 | Windows 紧凑工具条 |
| 提示条 | 高 34，左右 12，圆角 12，`BgElevated` + `Border`，浮层阴影；左 20 × 20 彩色徽章，中间 12 SemiBold 一行，可带一个文字链接操作，右侧关闭按钮 | `PanelFeedbackBanner` |
| 空状态 | 卡片表面，内边距 14，纵向间距 10：xl 徽章 → 14 SemiBold 标题 → 11 号说明（居中，可换行） | `PanelEmptyState` |
| 卡片表面 | 圆角 12；常态 `BgElevated` + `Border` 1 像素；选中 `SelectedFill` 叠在底色上 + `Accent` 1.5 像素；阴影见第 2 节；选中变化 180 ms | `PasteCardSurface` |
| 选中竖条 | 宽 `AccentBarWidth`（常规 3、像素 4、粗野主义 6），上下各缩 10；未选中类型色 `@0.55` 且纵向缩到 0.78；选中走按主题区分的 `AccentGradient`（粗野主义实色 `Accent`，赛博朋克/像素双段撞色，其余 `Accent → AccentSecondary` 竖向渐变） | `PanelAccentRail` |
| 设置分组 | 标题（12 SemiBold `TextSecondary`）→ 卡片（`BgElevated`，圆角 `CardCorner`，`BorderSubtle` 描边，分组阴影）→ 脚注（11 `TextMuted`） | `SettingsGroup` |
| 设置行 | 左：标题 13 Medium + 可选说明 11；右：控件，垂直居中 | `SettingsRow` |
| 分段选择 | 外框 `BgHighlight` + `BorderSubtle`，内边距 2，圆角 `ControlCorner`；每项高 24、最小宽 56、左右 11、11 SemiBold；选中块 `BgElevated` + `Accent@0.38` 描边；用于 2～4 个互斥选项，更多选项改用下拉菜单 | `SettingsSegmentedPicker` |
| 数字输入 | 高 30，圆角 `ControlCorner`，`BgHighlight` 底；右侧 −/+ 步进按钮各 24 × 24，中间 1 × 14 分隔线，单位文字 11 `TextMuted` | `SettingsNumericControl` |
| 开关 | 系统 `ToggleSwitch`，打开时填充和描边改成 `Accent`，滑块圆点用 `AccentForeground`（保证黄色强调主题下高对比） | `SettingsToggle` |
| 滑块 | 系统 `Slider`，经 `ApplySystemControlTheme` 统一配色：滑块与已填充轨道用 `Accent`，未填充轨道用 `Border` | `Slider` |
| 快捷键标签 | 等宽 11，左右 8、上下 3，圆角 6，`BgHighlight` 底 | 设置 → 快捷键 |
| 删除确认框 `DeleteConfirmationView` | 宽 292，圆角 `CardCorner`，`BgElevated` + `Border`，浮层阴影；左侧 30 圆形 `Danger@0.14` 徽章，文字列：13 SemiBold 标题、11 号 `TextSecondary` 条数、12 号勾选项；分隔线下左侧 10 号 `TextDim` 键盘提示，右侧取消 / 删除各 64×30、圆角 `ControlCorner`；卡片栏、托盘、设置里加半透明遮罩 | `HistoryDeleteConfirmationDialog` |
| 收藏夹网格窗 `FolderGridWindow` | 独立无边框置顶复用窗口，内边距 12、圆角 `CardCorner`、`BgElevated` + `Border`；顶部 10×10 颜色点 + 13 SemiBold 名称 + 11 号条数 + 收集 / 编辑 / 关闭按钮；3–5 列、最多 3 行滚动，格子 108×112（预览 80 + 底部 32） | `FolderGridPopover` |
| 收藏夹浮层 `GroupEditorView` | 宽 312–380，圆角 `CardCorner`，`BgElevated` + `Border`；顶部文件夹图标 + 标题 + 主操作按钮 + 关闭；名称输入框、8 色 18×18 圆形色板、收集开关；卡片栏 / 托盘带遮罩，晾衣架悬浮顶部 | `GroupEditorPanel` / `GroupEditorForm` |
| 收藏夹卡片 `GroupCard` | 176×176（与记录卡片同尺寸）；头部 9×9 颜色点 + 12 SemiBold 名称 + 文件夹图标；中间 2×2 最多 4 个成员缩略拼贴；底部条数 + 更新时间 + 「点击查看 / 已打开」；晾衣架背面错开两张无阴影纸片 | `GroupCardContent` |
| 收集提示胶囊 `GroupCollectingChip` | 高 26，圆角 13，色点 8×8 + 11 SemiBold 「正在收集：名称」+ 停止按钮；底色为分组色 `@0.16`，描边 `@0.45` | `GroupCollectingChip` |
| 没传完的卡片 `IncomingCard` | 176×176，底色和描边同未选中的记录卡片；头部 12 SemiBold `TextMuted`「正在接收 / 等待继续」+ 时间 + 10 号锁；中间 40 圆环，下面 11 号名称、10 号已传的量和剩余时间；底部电脑图标 + 来源；左侧竖条 `TextDim`。不能选中、粘贴、拖走，点一下出提示条，右键只有「取消接收」 | `IncomingCardContent` |
| 没传完的托盘条目 `IncomingTrayItem` | 列表里一行：类型图标、13 号名称 + 10 号来源（都用 `TextMuted`）、右侧 10 号「正在接收 42%」+ 锁，底边 2 像素进度；图片分类里一格：中间 44 圆环，右上角锁。完整信息在提示文字里 | `IncomingHistoryRow` / `IncomingHistoryTile` |
| 进度圆环 `TransferRing` | 线粗 3，底圈 `TextMuted@0.2`，已传部分 `Accent`、圆头，等待对方上线时降到 0.4 不透明度；中间是百分比，字号为边长的 0.26 | `IncomingProgressRing` |
| 设备栏 `DeviceBarWindow` | 拎起卡片时盖住工具栏的透明小窗，四周留 14 给放大和发光。宽面板一行，每台宽 112–216、间距 8，图标在左；托盘面板平分宽度，三台以上图标在上、文字在下。名称 12 SemiBold（三台以上 11），说明 10 号；停在上面时描边 1.5、底色和文字换成设备颜色并放大；不能发送的用 `BgHover@0.6` 底、`TextMuted` 字。依次出现，每台晚 0.05 秒 | `DeviceBarView` |
| 发送进度 `OutgoingBadge` | 高 22 的胶囊，圆环 11 + 「正在发送 42%」；送到换成 ✓，没送到换成 ⚠。卡片上压在右下角，托盘的行里只写百分比。没有阴影 | `OutgoingBadge` |
| 角落卡片 `SyncHudWindow` | 宽 348，屏幕右上角，不抢焦点；进度卡片的标题是「正在接收 · 设备名」，对方不在线时换成谁不在线，右侧「取消」按钮 + 收起 ×，底部 4 高进度条；最多同时三张，再多写成一行「另外还有 N 份在接收」 | `SyncHUDController` |
| 系统控件配色 `ApplySystemControlTheme` | 每个窗口根元素调用一次：勾选框、开关（ON 滑块用 `AccentForeground`）、滑块（`SliderThumbBackground` / `SliderTrackValueFill` 用 `Accent`，`SliderTrackFill` 用 `Border`）、切换按钮、强调按钮用 `Accent`，普通按钮同图标按钮配方，输入框聚焦描边 `Accent@0.60` | — |

---

## 7. 动效

| 名称 | 时长与曲线 | 用在 |
| :--- | :--- | :--- |
| 按下 | 100 ms，ease-out | 按钮缩放、按下底色 |
| 快速 | 120 ms，ease-out | 悬停底色和描边、搜索框聚焦 |
| 选中 | 180 ms，带极轻回弹的弹簧（mac `.snappy(0.18, extraBounce: 0.04)`） | 卡片选中、筛选切换、分段选择、侧栏切换 |
| 面板 | 240 ms，平滑 ease-in-out | 面板出现和收起、工具条展开 |
| 主题切换 | 220 ms，ease-in-out | 换配色 |

- 动画只用来表达状态变化。悬停只变颜色，不移动位置；只有晾衣架卡片悬停允许摆正放大（照 mac）。
- 不做循环动画，加载中除外。不做页面之间的花哨转场；设置换分区最多是 ≤ 180 ms 的淡入 + 8 像素上移。
- 面板出入现在是滑入 160 ms、滑出 125 ms（`HistoryWindow`），收起比展开快，保持这个关系。
- **系统关闭了“动画效果”时**（`UISettings.AnimationsEnabled == false`）所有动画直接跳到终点。新加动画必须遵守。
- 弹簧、透明度等用 Composition 动画实现，不在 UI 线程上逐帧改属性。

---

## 8. 交互

### 键盘

- 符号对应：⌘ → Ctrl，⌥ → Alt，⇧ → Shift，⌫ → Backspace / Delete。界面上**只写 Windows 键名**。
- 组合键显示为 `Ctrl+Shift+V`：加号前后不留空格，顺序 Ctrl、Alt、Shift、Win、主键（`HotKey.ToString()` 已经这样做）。
- 面板内的固定按键（与 mac 对齐，已实现的保持不变）：

| 操作 | 按键 |
| :--- | :--- |
| 粘贴选中记录 | Enter / 双击 |
| 移动选择 | ← → / ↑ ↓ |
| 搜索 | Ctrl+F |
| 切换筛选 | Tab / Ctrl+1～5（第五项为收藏） |
| 复制选中记录 | Ctrl+C |
| 删除选中记录 | Shift+Delete / Ctrl+Backspace（单独的 Delete 留给搜索框编辑） |
| 收藏（0.2.0） | Ctrl+D |
| 新建收藏夹 | Ctrl+G |
| Esc | 分层退出：有搜索词先清空，再按关闭面板 |

- 面板呼出后键盘立即可用（搜索框或卡片拿到焦点），不需要先点一下。
- **设置窗口里 Tab 能到的控件必须有看得见的焦点框**。不要关掉焦点框；颜色用 `Accent`（设 `FocusVisualPrimaryBrush`）。
  历史面板的卡片用选中态代替焦点框（卡片区 `UseSystemFocusVisuals = false` 是有意的）。

### 鼠标

- 可点的东西都要有悬停态和按下态；只有图标的按钮必须有提示文字（`ToolTipService`）。
- 点击区域至少 24 × 24，工具栏按钮 30 × 30。
- 卡片右键菜单（Windows 用户默认会右键）。顺序：常用操作在上，删除放最后、用分隔线隔开、用 `Danger` 色：
  粘贴 / 复制 / 收藏 / 钉到屏幕 / ─── / 删除。菜单项文字与快捷键标注一致。
- 历史面板的卡片区，滚轮纵向滚动转成横向滚动。

### 窗口与系统

- 面板跟随鼠标所在的显示器；设置窗口出现在当前显示器中央。
- 关闭设置窗口只是隐藏，程序继续在托盘运行。
- 系统提示：面板开着时用面板里的提示条；只有没有窗口可见时（启动时快捷键冲突、后台更新完成）才用 App Notification。
- 检查 100 % 和 150 % 缩放：1 像素描边不要落在半像素坐标上；图片按实际像素解码，不要在高 DPI 下发糊。

### 删除与确认

- 删除单条记录：不弹确认，直接删，提示条告知结果，能撤销就给“撤销”。
- 清空、批量删除等无法恢复的操作：面板和设置里统一用 `DeleteConfirmationView`（与 mac 0.18.12 的面板内确认一致），
  标题说清范围，说明里写条数；默认焦点在“取消”，←/→/Tab 切换、Enter 执行、Esc 取消；确认按钮用 `Danger` 色。
  其他工作区窗口里的单条确认仍可用 `ContentDialog`，确认按钮写具体动作，不写“确定”。

---

## 9. 文案

### 通用

- 简体中文。中文和英文、数字之间加一个空格：“登录 Windows 后”“共 12 条”“v0.1.0 (1)”。快捷键内部不加空格。
- 中文标点用全角；省略号用单个“…”；引用界面上的名称用「」（与 mac 一致，现有的 “” 改到时顺手换掉）。
- 说结果，不说实现。用户看不懂的词不出现：SQLite、HRESULT、DWM、句柄、异常类型名都只进日志。
- 平台用词：托盘（不说菜单栏）、文件资源管理器（不说访达）、Windows 设置（不说系统偏好设置）。
- 不用感叹号、emoji、“成功！”；不自称“我们”。需要称呼用户时用“你”。
- 同一个东西全程同一个叫法：历史面板、卡片栏、晾衣架、记录、收藏、提示条。新增叫法前先看 mac 怎么叫。

### 各位置的写法

| 位置 | 规则 | 例 |
| :--- | :--- | :--- |
| 设置行标题 | 名词短语或动宾短语，≤ 12 字，不加句号；单位放全角括号里 | 暂停监听剪贴板；历史记录上限（条） |
| 设置行说明 | 一句完整的话，句号结尾，说开启 / 修改后会怎样；只在标题说不清时才写 | 开启后，新复制的内容不会保存到历史。 |
| 分组标题 | 2～4 字 | 基本、面板布局、更新 |
| 页面副标题 | 一句话概括这一页管什么，句号结尾 | 控制历史记录的数量、容量与保留时间。 |
| 按钮 | 动词开头，2～5 字，不加句号；不用“确定 / OK” | 检查更新、恢复默认值、打开、应用预算 |
| 提示文字（tooltip） | 动作名，不加句号，可带快捷键 | 搜索（Ctrl+F） |
| 成功提示 | 已 + 动词 + 对象 | 已复制；已删除 3 条记录 |
| 进行中 | 正在 + 动作 + … | 正在检查…；正在下载 v0.2.0（42%） |
| 失败提示 | 无法 + 动作 + 原因或下一步 | 无法保存剪贴板内容，请检查磁盘空间和文件权限。 |
| 部分成功 | 先说做到了什么，再说没做到的 | 已复制，请手动粘贴 |
| 空状态 | 标题说缺什么，说明说怎么得到 | 没有匹配记录 / 清空搜索或切换内容类型再试。 |
| 输入框占位 | 说能做什么 | 搜索全部复制记录 |

mac 已有的文案（`Sources/PastePlus` 里的中文字符串）能复用就复用，两个平台说法一致。

---

## 10. 自检清单

0.9.1 长截图预览限制在 240×320 像素内，控制条与预览共用主题；长图标注复用截图工具条，固定在窗口顶部，图片可滚动查看，导出保留原像素。选区整体移动使用空格拖动，兼容现有图形选择与落笔，不增加另一组工具。

0.9 主线新增界面继续使用主题 token、系统窗口与代码控件；媒体窗口是工作区式布局，尚未在 Windows 截图验收。文件历史当前显示文件图标 / 名称与缺失状态，待办 / 二维码从紧凑托盘打开独立工作区；与 mac 的精细差异记录在 `PARITY.md`。截图样式 / 拼图背景允许使用内容颜色，不属于 UI 主题强调色。

做完一块界面，交给 UI 审查前自己过一遍：

- [ ] 有 Windows 运行环境时查看全部 6 套主题（`ink` / `paper` / `blueprint` / `glass` / `pixel` / `brutalism`）及半透明主题不透明度滑块；当前无虚拟机，截图与交互记为未验证，以 x64 打包成功作为当前阶段验收标准。
- [ ] 颜色全部来自 `Palette`，字号、圆角、间距能在本文找到出处；找不到的写了注释。
- [ ] 长文本、空内容、几百条记录、图片加载失败、文件不存在这几种情况都看过，没有溢出、折行错位或空白卡片。
- [ ] 只用键盘能完成主要流程；设置窗口 Tab 焦点可见。
- [ ] 系统“动画效果”关闭后没有残留动画，状态正确。
- [ ] 所有图标按钮有提示文字，可点元素有悬停和按下态。
- [ ] 文案按第 9 节过了一遍。
- [ ] 与 mac 不一致的地方记进 `HANDOFF.md`“与 mac 的差异”；还想打磨但没做的记进 `HANDOFF.md` 的“UI 待打磨”。

---

## 附：Swift ↔ C# 对照

| mac | Windows |
| :--- | :--- |
| `PanelDesign.swift`（token、表面、按钮样式） | `Views/Palette.cs`、`Views/PanelControls.cs`、`Views/RoundedShadow.cs` |
| `PanelComponents.swift`（筛选、胶囊、搜索、提示条、设置控件） | `Views/PanelControls.cs`、`Views/SettingsWindow.cs` |
| `AppIcon.swift` | `PanelControls.Icons` + `PanelControls.Glyph` |
| `HistoryPanelView.swift` | `Views/HistoryWindow.cs`、`Views/HistoryWindow.Groups.cs` |
| `HistoryCardContent.swift` / `HistoryItemCardContent.swift` | `Views/HistoryCard.cs`、`Views/GroupCard.cs` |
| `FolderGridPopover.swift` / `GroupEditorPanel.swift` | `Views/FolderGridWindow.cs`、`Views/GroupEditorView.cs` |
| `ClotheslineHistoryPanelView.swift` / `ClotheslineCardView.swift` | `Views/HistoryWindow.Clothesline.cs` / `Views/ClotheslineSlot.cs` |
| `IncomingHistoryCards.swift` | `Views/IncomingCard.cs` |
| `DeviceBar.swift` / `DeviceBarView.swift` | `Views/DeviceBar.cs`、`Views/DeviceBarWindow.cs`、`Views/DeviceChip.cs` |
| `RecordDrag.swift` / `RecordDragImage.swift` / `ClotheslineDragSourceView.swift` | `Views/RecordDrag.cs`、`Views/HistoryWindow.Drag.cs`、`Views/TrayWindow.Drag.cs`、`PastePlus.Core/Presentation/CardPicture.cs` |
| `DeviceMenu.swift` | `Views/DeviceMenu.cs` |
| `OutgoingDeliveries.swift` | `PastePlus.Core/Services/OutgoingDeliveries.cs`、`Views/OutgoingBadge.cs` |
| `SyncHUDController.swift` | `PastePlus.Core/Services/SyncHud.cs`（显示什么）、`Views/SyncHudWindow.cs`（样子） |
| `SettingsPanelView+Sync.swift` | `Views/SettingsWindow.Sync.cs` |
| `SettingsPanelView.swift` | `Views/SettingsWindow.cs` |
| `PastePlusCore/DomainModels.swift`（布局常量、默认值、`ThemeSurfaceOpacity` / `ThemeSurfaceSolidityMap`） | `PastePlus.Core/Presentation/*`、`PastePlus.Core/Settings/*`（含 `ThemeSurfaceOpacity.cs` 与 `AppSettings.ThemeSurfaceSolidity`） |
