<div align="center">
  <img src="Resources/AppIconSource.png" alt="PastePlus 图标" width="96" height="96" />
  <h1>PastePlus</h1>
  <p>
    <strong>双端原生剪贴板历史、像素级截图标注与长截图、自动运镜区域录屏、屏幕钉图、拼图与本地待办 / 二维码工作台。</strong><br />
    macOS 原生 <strong>Swift 6</strong> + Windows 原生 <strong>C# / WinUI 3 Native AOT</strong>。零 Electron，数据只存在你自己的设备上。
  </p>
  <p>
    <a href="README.md">English</a> | <strong>简体中文</strong>
  </p>
  <p>
    <a href="https://github.com/k7airos/PastePlus/releases"><img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?logo=apple&logoColor=white" alt="macOS 14+ Apple Silicon" /></a>
    <a href="https://github.com/k7airos/PastePlus/releases"><img src="https://img.shields.io/badge/Windows-10%2F11%20x64-0078D4?logo=windows&logoColor=white" alt="Windows 10/11 x64" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3%20%2B%20Commercial-blue" alt="GPLv3 + 商业双授权" /></a>
    <a href="https://pasteplus.akang.store"><img src="https://img.shields.io/badge/%E4%BA%A4%E4%BA%92%E5%AE%98%E7%BD%91-pasteplus.akang.store-750EE4" alt="交互官网" /></a>
  </p>
</div>

---

<p align="center">
  <img src="docs/assets/preview-clothesline-hero.png" alt="PastePlus 流光玻璃主题晾衣架模式与自定义面板背景图" width="100%" /><br />
  <sub><strong>流光玻璃 + 晾衣架模式</strong> · 透明底可拖拽卡片，自定义面板背景图仅透出在卡片内</sub>
</p>

> **在线交互预览**：无需安装，直接在浏览器体验界面与交互 **[pasteplus.akang.store](https://pasteplus.akang.store)**。中文使用文档见 [`docs/user-guide/`](docs/user-guide/)。

<p align="center">
  <img src="docs/assets/preview-sync-zh.png" alt="从 Mac 发送文件到 Windows 电脑" width="100%" /><br />
  <sub><strong>跨设备同步（Beta）</strong> · 这台复制，那台粘贴；也可以把卡片拖到设备上发过去</sub>
</p>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/preview-history.png" alt="标准卡片栏与屏幕钉图" width="100%" /><br />
      <sub><strong>标准卡片栏 &amp; 屏幕钉图</strong> · 底部/顶部历史卡片栏、文件/色卡预览与置顶钉图</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/preview-capture.png" alt="截图标注与共享序号" width="100%" /><br />
      <sub><strong>截图标注 &amp; 长截图</strong> · 弧形箭头、跨工具共享序号与滚动拼接</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/preview-recording.png" alt="自动运镜区域录屏" width="100%" /><br />
      <sub><strong>自动运镜区域录屏</strong> · MP4/GIF、系统声音 + 麦克风混轨、点击与按键显示</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/preview-themes.png" alt="两层主题形态配色、全主题毛玻璃透明度与自定义背景图" width="100%" /><br />
      <sub><strong>主题形态 × 配色方案 &amp; 自定义背景图</strong> · 全主题毛玻璃不透明度、专属晾衣杆软硬度与自定义背景切片</sub>
    </td>
  </tr>
</table>

## 下载与安装

| 平台 | 最新版本 | 直接下载 | 包管理器 |
| --- | --- | --- | --- |
| **macOS**（14+ Apple Silicon） | `v0.28.0` | [GitHub Releases（.dmg / .tar.xz）](https://github.com/k7airos/PastePlus/releases/latest) · [官网](https://pasteplus.akang.store) | `brew tap k7airos/tap && brew trust k7airos/tap && brew install --cask pasteplus` |
| **Windows**（10/11 x64） | `v0.23.0` | [GitHub Releases（Setup.exe / Portable.zip）](https://github.com/k7airos/PastePlus/releases) · [官网](https://pasteplus.akang.store) | `winget install k7airos.PastePlus` *（公开同步上线）* |

- **macOS**：官方包使用 Developer ID 签名并通过 Apple 公证。首次启动请按提示授予**辅助功能**（自动粘贴、按键显示）和**屏幕录制**（截图、长截图、录屏）权限。
- **Windows**：独立自包含 WinUI 3 Native AOT 构建，无需额外安装 .NET 运行库或 Electron，支持自定义程序/数据目录与便携包。

## 核心特性与双端对齐

| 模块 | 核心能力 | macOS（`v0.28.0`） | Windows（`v0.23.0`） |
| --- | --- | :---: | :---: |
| **剪贴板历史** | 文本、链接、颜色、图片、文件（仅存路径不读文件正文）、内容与来源应用模糊搜索、图片文字离线搜索、一键粘贴为纯文本 | ✅ | ✅ |
| **三种面板形态** | 透明底可拖拽**晾衣架**、**标准卡片栏**、指针旁**跟随光标**多标签快选 | ✅ | ✅ |
| **收藏夹与收集** | 8 色收藏夹、开启**收集模式**自动归档新复制记录、多选批量收藏/删除 | ✅ | ✅ |
| **截图与长截图** | 多屏跨边界框选与 HDR 色彩校正、**穿透截取被遮挡窗口**（悬停透视预览）、选区直出预设、独立序号章/椭圆/荧光笔/橡皮擦、弧形箭头、马赛克、圆角/阴影、**滚动长截图** | ✅ | ✅ |
| **OCR 与翻译** | 系统本地 OCR（Windows 可选离线 PP-OCRv6）+ 原生/自定义 OpenAI 兼容 HTTPS 翻译（工具栏独立翻译按钮 `T` / `Ctrl+T`） | ✅ | ✅ |
| **跨设备同步（Beta）** | 在一台电脑上复制，另一台马上能粘贴；也可以把历史里的卡片**拖到指定的设备上**发过去。文字、富文本、图片、文件和文件夹在 Mac 与 Windows 之间直接传送，走局域网或 Tailscale，端到端加密，不经过我们的服务器，无需账号 | ✅ Beta | ✅ Beta |
| **区域录屏** | MP4 / GIF、系统声音 + 麦克风混轨、光标/点击/按键显示、**自动运镜**（镜头幅度与灵敏度可调） | ✅ | ✅ |
| **钉图与拼图** | 置顶钉图支持缩放、不透明度、鼠标穿透（`⇧⌥⌘P` / `Ctrl+Alt+Shift+P`）、再编辑与重启恢复；10 种布局拼图（1x–3x 导出）与**长图智能分页** | ✅ | ✅ |
| **待办与二维码** | 本地待办分类/优先级/到期日、二维码生成与识别 | ✅ | ✅ |
| **AI 助手与 Agent（Beta）** | 截图 `⌘K` AI 助手（解释、打码、标注、翻译），复用本机 Claude Code / Codex / Antigravity 或连接 Ollama / LM Studio / 自定义模型；历史与贴图「发送到 AI」、复制 CLI 路径引用；`pasteplus` 命令行与 MCP | ✅ Beta | ✅ Beta（`Ctrl+K`） |
| **快速操作** | 完全自定义「动作（粘贴/钉图/下载）× 来源 × 第 1–5 项 × 全局快捷键」规则，不打开面板即可调用历史或收藏 | ✅ | ✅ |
| **多主题与三语** | 默认跟随系统（简体中文 / 繁體中文 / English 即时切换）、主题形态 × 配色方案与表面不透明度 | 5 套形态 × 独立配色（跟随系统）、**macOS 26+ 原生液态玻璃**（`0%–100%` 清透无级调节）与全主题 50%–100% 系统毛玻璃、5 套专属晾衣杆挂件/软硬度与自定义背景图 | 5 套形态 × 独立配色（跟随系统）、全主题 50%–100% 系统毛玻璃、5 套专属晾衣杆挂件/软硬度与自定义背景图 |

### 默认快捷键

| 作用域 | 功能 | macOS | Windows |
| --- | --- | --- | --- |
| 全局 | 历史面板 | `⌥⌘V` | `Ctrl+Alt+V`（可在设置中开启 `Win+V`） |
| 全局 | 区域截图 | `⌥⌘S` | `Ctrl+Alt+S`（可改为单按 `Print Screen`） |
| 全局 | 直接 OCR（框选后直接识别文字） | `⌥⌘O` | `Ctrl+Alt+O` |
| 全局 | 直接翻译（框选后直接识别并翻译） | 设置中自定义（默认未设） | 设置中自定义（默认未设） |
| 全局 | 直接录屏（框选后直接弹出录屏面板） | 设置中自定义（默认未设） | 设置中自定义（默认未设） |
| 全局 | 待办与二维码 | `⌥⌘T` | `Ctrl+Alt+T` |
| 全局 | 拼图窗口 | `⌥⌘P` | `Ctrl+Alt+P` |
| 全局 | 切换全部贴图鼠标穿透 | `⇧⌥⌘P` | `Ctrl+Alt+Shift+P` |
| 面板内 | 粘贴为纯文本 | `⇧↩` | `Shift+Enter` |
| 面板内 | 钉图 / 收藏 | `⌘P` / `⌘D` | `Ctrl+P` / `Ctrl+D` |
| 截图面板 | 直接翻译选区文字 | `T` | `Ctrl+T` |
| 截图面板 | 取消退出 | `Esc` / 鼠标右键\* | `Esc` / 鼠标右键\* |

<sub>* 右键取消在选区阶段、取色状态，以及尚未绘制任何标注的空画布上生效；若已绘制标注则保留画布，防止误触丢稿。所有全局、面板与截图面板快捷键均可在设置中自定义。</sub>

## 特色能力与隐藏技巧

- **穿透截取被遮挡窗口与实时透视预览**：在 **设置 → 截图 → 高级设置** 中开启「穿透截取被遮挡窗口」后，框选时悬停自动吸附到被其他窗口挡住的下层窗口或其内部元素，即可实时透视预览并截取该窗口的无遮挡实际画面，且不会打乱当前系统的窗口前后顺序（手动拖拽框选仍保留所见即所得的屏幕合成画面）。
- **三套直达效率流：快速操作 × 快速截图预设 × 全局直达模式**：
  - **自定义快速操作**：按 `动作（粘贴 / 钉图 / 下载）× 来源（全部 / 文本含链接 / 图片 / 收藏）× 第 1–5 项 × 全局快捷键` 自由组合，无需打开面板就能一键调用常用话术或保存刚复制的图片。
  - **快速截图预设**：为特定截图动作（直接复制 / 贴图 / 保存到指定目录 / OCR）绑定独立全局快捷键，框选松手即直出；松手前按住 `⌥`（Windows 为 `Alt`）可临时回退到标注界面。
  - **全局直接抓取模式**：直接 OCR（`⌥⌘O` / `Ctrl+Alt+O`）、直接翻译与直接录屏（设置中自定义）会在触发后先进入框选，松手选定区域即自动启动目标工具。
- **高频细节与高阶工作流**：
  - **设计软件原生剪贴板保真**：完整保留 Figma、Sketch、Adobe Illustrator（AICB / PDF）、Affinity、Office 等应用的多格式原生剪贴板数据，不降级成普通位图，再次粘贴仍可编辑图层/矢量。
  - **最近 5 次区域记忆与安全右键取消**：选区时按 `,` / `.` 在最近 5 次截图区域之间切换（开启「记住最近截图」时连同已提交标注一并记住）；选区、取色或空画布时按右键可秒退，已有标注时自动忽略右键避免误丢稿。
  - **贴图穿透与重启恢复**：按 `⇧⌥⌘P`（Windows 为 `Ctrl+Alt+Shift+P`）一键切换全部屏幕贴图的鼠标穿透，方便边看参考图边操作下层窗口；重启 PastePlus 后自动恢复未关闭的贴图。
  - **收藏夹一键导出 Markdown**：将任意收藏夹一键导出为独立的 Markdown 文档与本地图片资源目录，方便沉淀笔记或归档素材。
  - **双层主题 × 质感与物理**：5 套主题形态 × 独立配色方案（支持跟随系统明暗），全主题可调 `50%–100%` 系统毛玻璃不透明度、晾衣杆软硬度，以及仅在卡片/工具条内透出切片的自定义面板背景图。

## 常见问题（FAQ）

**1. 在浏览器、Electron 应用或 WebView2 界面里截图，自动吸附选框为什么会频繁跳动？**
PastePlus 的「元素吸附延迟」默认为 **`0 ms`**（即时响应），因此在浏览器的复杂多层级 DOM / 无障碍元素树上移动鼠标时，会实时吸附到鼠标指针下最细粒度的控件。你可以按以下任一方式控制：
- 打开 **设置 → 截图 → 高级设置 → 元素吸附延迟**，适当调高延迟（范围 `0–1000 ms`，例如 `160–300 ms`）。调高后窗口与子窗口边界切换依然即时，只有更细的内部元素会在光标短暂停留后才吸附。
- 悬停时**滚动鼠标滚轮**，可直接向上/向下切换并锁定吸附层级（如从细粒度元素切回整窗或整个标签页区域）。
- 直接**按住左键拖拽框选**自定义区域，无需依赖自动吸附框。

**2. macOS 更新或自行从源码重编译后，为什么辅助功能 / 屏幕录制权限仍提示未授权或反复弹窗？**
macOS 的 TCC 权限与应用的签名（Code Signature）绑定：
- 官方发布的 Developer ID 公证包正常更新可直接沿用权限；若覆盖升级后系统设置里明明已勾选但应用内仍提示未授权，可打开 **系统设置 → 隐私与安全性**（辅助功能 / 屏幕录制），选中 **PastePlus** 点 **`-`** 移除旧记录后再重新添加一次（也可在 **设置 → 权限** 查看当前授权状态）。
- 若自行从源码构建，使用 `--adhoc` 每次重编都会生成新的临时签名导致权限失效；建议改用钥匙串自建代码签名证书执行 `Scripts/build-app.sh --self-signed "你的本地证书名"`，重编后即可保留权限。

**3. OCR 文字识别与翻译的隐私边界是什么？数据会上传云端吗？**
- **OCR 100% 本地离线完成**：macOS 使用系统原生的 **VisionKit**（实况文本）；Windows 默认使用系统自带离线 **Windows OCR**，也支持在 Windows x64 上按需下载离线 **PP-OCRv6** 模型（轻量 / 标准 / 高精度，下载时校验 SHA-256），识别过程不联网。
- **翻译仅在主动触发时请求**：macOS 端使用苹果**系统翻译**框架（需 macOS 15 及以上）；Windows 端支持用户自行配置的 **OpenAI 兼容 HTTPS 接口**（支持填写 Base URL 自动补全 `/chat/completions`，API Key 仅保存在 Windows 凭据库），且明确允许本机回环地址 `http://localhost` / `127.0.0.1` 对接 **Ollama / LM Studio** 等本地模型。只有你主动点击「翻译」或触发直接翻译快捷键时才会发送当前识别文本，绝不在后台静默上传。

**4. 本地数据保存在哪里？如何备份或迁移到新电脑？**
- **macOS**：默认保存在 `~/Library/Application Support/PastePlus/`（若从旧版 `ClipboardTodoMac` 升级会自动迁移）。
- **Windows**：默认保存在 `%LOCALAPPDATA%\PastePlusData\`，或你在安装向导 / **设置 → 历史与存储** 中指定的自定义目录。
- **备份与迁移**：完全退出 PastePlus 后，直接复制整个数据目录即可完整备份（包含 SQLite 数据库、图片、二维码与截图快照；双端采用完全一致的 7 表 SQLite 结构）。

**5. 跨设备同步（Beta）怎么工作？内容会经过服务器吗？**
- **还在测试阶段**：两台电脑都要装有同步功能的版本（macOS `0.28.0`、Windows `0.23.0` 起）。暂不支持手机、iCloud 或服务器中转。
- **默认关闭，不经过我们的服务器**：在 **设置 → 同步** 里添加设备之前，不会发送任何内容。添加之后，新复制的内容在你的电脑之间直接传送（以前的历史不会传过去）：在一起时走局域网，不在一起时走 Tailscale 之类的组网工具（它们有时会用自己的服务器转发，但只看得到密文）。全程端到端加密，不需要账号。
- **以前复制的也能发**：在历史面板里拖起卡片，面板上方会出现你的设备，拖上去松手就发；也可以右键选「发送到设备」，或绑定快捷键。
- **不会自动发送的内容**：密码管理器等标记为机密的内容，以及暂停监听剪贴板期间的复制。发送和接收可以分别关闭。
- **连不上时**：macOS 上允许「本地网络」权限，Windows 上允许防火墙询问。访客 Wi-Fi 和公司网络常常不让设备互相访问，可以改用 Tailscale。详见 [跨设备同步](docs/user-guide/12-sync.md)。

## 从源码构建

### macOS（macOS 14+，Xcode 16+ / Swift 6）

```bash
# 运行核心行为测试
swift run PastePlusCoreBehaviorTests

# 编译调试版可执行文件
swift build --product PastePlus

# 构建无证书本地可运行的 .app（社区开发者模式，自动关闭官方更新源）
Scripts/build-app.sh --adhoc

# 或使用钥匙串自建代码签名证书（重编后可保留辅助功能与录屏权限，自动关闭官方更新源）
Scripts/build-app.sh --self-signed "你的本地证书名"

open dist/PastePlus.app
```

### Windows（Windows 10 19041+ / Windows 11，.NET 10 SDK）

```powershell
cd windows
dotnet test tests\PastePlus.Tests
dotnet run --project src\PastePlus.App
```

在 macOS 上也可以运行全部 Windows 单元测试并对整个 Windows 解决方案做编译检查：

```bash
bash windows/scripts/check-on-mac.sh
```

更多 Windows 架构与 Native AOT 构建细节见 [windows/README.md](windows/README.md)。

## 赞助支持、交流群与商业授权

PastePlus 由独立开发者 **Kairos** 长期维护，源码与 GitHub Releases 遵循 GPLv3 永久免费开源。如果它提升了你的日常效率，欢迎点个 Star、进群交流，或请作者喝杯咖啡。

<div align="center">
  <table>
    <thead>
      <tr>
        <th align="center" width="360">☕ 赞助支持</th>
        <th align="center" width="360">💬 微信交流群</th>
      </tr>
    </thead>
    <tbody>
      <tr>
        <td align="center" valign="top" width="360">
          <img src="docs/assets/wechat-sponsor-qr.jpg" alt="微信赞赏码：给阿康赞赏" height="260" /><br />
          <sub><strong>微信赞赏码</strong> · 扫码请阿康喝杯咖啡</sub><br /><br />
          <a href="https://ifdian.net/a/k7airos"><img src="https://img.shields.io/badge/%E7%88%B1%E5%8F%91%E7%94%B5-%E5%BE%AE%E4%BF%A1%20%2F%20%E6%94%AF%E4%BB%98%E5%AE%9D-946CE6" alt="爱发电赞助（微信 / 支付宝）" /></a> <a href="https://ko-fi.com/k0airos"><img src="https://img.shields.io/badge/Ko--fi-PayPal-FF5E5B?logo=ko-fi&logoColor=white" alt="Ko-fi 赞助（PayPal）" /></a>
        </td>
        <td align="center" valign="top" width="360">
          <img src="docs/assets/wechat-group-qr.png" alt="微信交流群二维码：PastePlus@早早集市" height="260" /><br />
          <sub><strong>PastePlus@早早集市</strong> · 反馈 · 交流 · 更新通知</sub><br /><br />
          <a href="https://github.com/k7airos/PastePlus/issues"><img src="https://img.shields.io/badge/%E4%BA%8C%E7%BB%B4%E7%A0%81%E8%BF%87%E6%9C%9F%3F-GitHub%20Issues-111827" alt="二维码过期？提交 Issue" /></a>
        </td>
      </tr>
    </tbody>
  </table>
</div>

> **商业双授权 & 原生桌面定制**：如果你的团队需要 **商业闭源授权**（绕开 GPLv3 开源传染要求用于商业产品/商店分发），或有 **macOS（Swift）/ Windows（C# WinUI 3）原生桌面应用定制开发**需求，欢迎发邮件联系 **`ancient1@agent.qq.com`**。

<p align="center">
  <a href="https://pasteplus.akang.store"><img src="https://img.shields.io/badge/%E4%BA%A4%E4%BA%92%E5%AE%98%E7%BD%91-pasteplus.akang.store-750EE4" alt="交互官网" /></a>
  <a href="https://akang.store"><img src="https://img.shields.io/badge/%E6%9B%B4%E5%A4%9A%E4%BD%9C%E5%93%81-akang.store-111827" alt="早早集市" /></a>
  <a href="mailto:ancient1@agent.qq.com"><img src="https://img.shields.io/badge/%E5%95%86%E5%8A%A1%E5%90%88%E4%BD%9C-ancient1%40agent.qq.com-0078D4" alt="商务合作邮箱" /></a>
</p>

---

## 开源协议与商标声明

- 代码采用 **GNU General Public License v3.0**，并附带 **Microsoft Windows App SDK & WebView2 §7 链接/打包例外条款**，详见 [`LICENSE`](LICENSE) 与 [`LICENSE-EXCEPTION.md`](LICENSE-EXCEPTION.md)。
- `PastePlus` 名称、官方图标、Bundle ID（`local.pasteplus`）及官方更新源受 GPLv3 §7(e) 商标条款保留，详见 [`TRADEMARK.md`](TRADEMARK.md)。
- 第三方依赖许可清单见 [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md)。
- 提交外部 PR 需同意贡献者许可协议（CLA），详见 [`CONTRIBUTING.md`](CONTRIBUTING.md)。
