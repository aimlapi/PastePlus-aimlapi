# PastePlus for Windows

PastePlus 的 Windows 原生版本，使用 **C# 13 + .NET 10 + WinUI 3 Native AOT**（纯代码构建界面，无 XAML、无 Electron）。
设计方案与版本路线见 [`docs/superpowers/specs/2026-10-31-windows-csharp-architecture-design.md`](../docs/superpowers/specs/2026-10-31-windows-csharp-architecture-design.md)，界面设计规范见 [DESIGN.md](DESIGN.md)，AI/协作约定见 [AGENTS.md](AGENTS.md)，与 macOS 对齐情况见 [PARITY.md](PARITY.md)。

当前版本 **v0.23.0**（Windows 10 19041+ / Windows 11 x64）：支持简繁英三语（默认跟随系统，设置页可实时切换）、带 `Ctrl+F` 实时搜索与自动生效配额的焕新设置窗口、5 套主题形态 × 独立配色方案（含绯樱和纸/曜石流光/报刊白纸与跟随系统明暗）、全主题 50%–100% 系统毛玻璃不透明度与自定义面板背景图、标准卡片栏 / 透明晾衣架（5 套定制横杆挂件 + 软硬度悬链与横滚微摆）/ 跟随光标三种历史形态（隐藏自动回收内存、保留设计软件可编辑剪贴板格式、右键统一支持下载/另存为/钉图与资源管理器定位）、收藏夹与收集模式（支持一键导出 Markdown 文件夹）、可选操作音效（支持 `.wav` 自定义与录屏静音）、多屏跨边界截图与高速 HDR 色彩校正、穿透截取被遮挡窗口、直出预设与全局直接翻译/录屏入口、截图面板 6 项自定义快捷键（含 `Ctrl+T` 一步翻译）与右键取消选区、完整标注工具箱（含独立序号章/椭圆/荧光笔/橡皮擦、CPU 抗锯齿矢量渲染、秒退遮罩与并发预渲染保存）、滚动长截图、截图 AI 助手与可供外部 Agent 调用的命令行 / MCP（Beta）、原生 OCR（及可选按需下载离线 PP-OCRv6 模型）与 OpenAI 兼容翻译（独立设置页、测试连接与拉取模型）、MP4/GIF 区域录屏（含系统声音 + 麦克风混轨与自动运镜）、增强屏幕钉图（光标锚定缩放/触控板捏合、`Ctrl+Alt` 临时解锁穿透、矢量再编辑、托盘恢复关闭与重启恢复）、10 布局拼图本地待办 / 二维码工作台，以及与 Mac、Windows 电脑之间的跨设备同步和指定发送（Beta）。

---

## 1. 项目结构

```text
windows/
├── PastePlus.Windows.sln
├── src/
│   ├── PastePlus.Core/        纯逻辑：模型、SQLite 存储、设置、搜索、本地化、预算清理、应用服务（跨平台可测）
│   ├── PastePlus.Sync/        跨设备同步：配对、加密、连接与传输，与 macOS 版的 PastePlusSync 互通（跨平台可测）
│   ├── PastePlus.Updates/     自动更新：Velopack + Ed25519 更新索引签名校验（跨平台可测）
│   ├── PastePlus.Native/      Win32 封装：剪贴板、热键、模拟粘贴、托盘、单实例、录屏与截图采集
│   ├── PastePlus.App/         WinUI 3 界面：历史面板、设置窗口、截图/录屏/拼图/待办窗口
│   └── PastePlus.Installer/   自定义安装器外壳（支持选择程序目录与数据目录，内嵌 Velopack Setup.exe）
├── tests/PastePlus.Tests/     xUnit 单元测试（覆盖核心逻辑与中英双语）
├── tools/
│   ├── PastePlus.FeedSigner/  更新索引 Ed25519 密钥生成与签名工具
│   └── PastePlus.SyncPeer/    只有同步功能的命令行程序，测试时充当另一台电脑
└── scripts/                   build.ps1 / check-on-mac.sh / ci/
```

依赖方向：`App → Native / Updates → Core → Sync`。数据库结构与 macOS 版保持一致（7 张 SQLite 表，`user_version = 2`）。

### 数据存放位置

| 路径 | 内容 |
| :--- | :--- |
| 程序目录（安装时可选，默认首个非系统盘 `X:\PastePlus\` 或 `%LOCALAPPDATA%\PastePlus\`） | 程序本体（升级时替换，卸载时删除） |
| 数据目录（安装时可选，默认 `X:\PastePlusData\` 或 `%LOCALAPPDATA%\PastePlusData\`） | `database.sqlite3`、`Images\`、`Logs\`，开启同步后还有 `Sync\`（卸载时保留） |

数据位置记录在 `HKCU\Software\PastePlus` 的 `DataDirectory`，可在「设置 › 历史与存储 › 数据位置」中安全迁移。命令行静默安装支持：
`PastePlus-Setup.exe --silent --installto <程序位置> --datadir <数据位置>`。

---

## 2. 环境安装（Windows 10 19041+ / Windows 11）

1. **[.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0)**：安装后 `dotnet --list-sdks` 应显示 `10.0.x`。
2. **Visual Studio 2022 17.14+**（或 Visual Studio Build Tools），安装时勾选：
   - `.NET 桌面开发`（含 Windows 应用 SDK C# 模板）
   - `使用 C++ 的桌面开发`（仅 Native AOT 发布需要 MSVC 链接器；日常 Debug 调试可不装）
3. **Git**：`git clone https://github.com/k7airos/PastePlus.git`
4. （可选，仅打包安装器需要）**vpk** 工具（版本与 `Directory.Packages.props` 中 `Velopack` 对齐）：
   ```powershell
   dotnet tool install -g vpk --version 1.2.161
   ```

---

## 3. 编译、运行与测试

```powershell
cd PastePlus\windows
dotnet test tests\PastePlus.Tests          # 运行全部单元测试
dotnet run --project src\PastePlus.App     # 编译并启动（Debug，x64）
dotnet run --project src\PastePlus.App -p:Platform=ARM64   # ARM64 设备
```

### 在 macOS / Linux 上验证

```bash
bash windows/scripts/check-on-mac.sh
```

该脚本会在 macOS 上运行全部 xUnit 单元测试，并对整个 `PastePlus.Windows.sln` 与 `PastePlus.MediaChecks` 做 C# 编译检查（实际界面运行与 Native AOT 打包仍需在 Windows 上执行）。

---

## 4. 本地测试自动更新（无需连接远程服务器）

如需在本地验证 Velopack 更新与 Ed25519 签名校验：

1. 生成临时测试密钥对：
   ```powershell
   dotnet run --project tools\PastePlus.FeedSigner -- keygen test-feed.key
   ```
2. 使用本地静态 HTTP 服务托管 `releases.win.json`、`.sig` 与 `.nupkg`。
3. 通过环境变量指向本地更新源并启动应用：
   ```powershell
   [Environment]::SetEnvironmentVariable('PASTEPLUS_UPDATE_URL', 'http://localhost:8000/', 'User')
   ```
4. 验证篡改 `releases.win.json` 任意字符后，客户端会拒绝更新并提示签名校验失败。测试结束后清除环境变量即可。

> **注意**：官方发布包的更新源与签名公钥归原作者保留；如需二次分发衍生版本，请遵循 [`TRADEMARK.md`](../TRADEMARK.md) 替换产品名称、图标与更新源配置。

---

## 5. 代码阅读顺序

建议按数据流顺序阅读源码：

1. `Core/Models/ClipboardRecord.cs` — 数据模型与不可变 `record`
2. `Core/Records/ClipboardRecordFactory.cs` — 载荷解析与去重哈希
3. `Core/Settings/SettingsCodec.cs` — 与 macOS 对齐的 JSON 设置编解码
4. `Core/Storage/HistoryStore.cs` — SQLite 事务与预算清理
5. `Core/Services/HistoryService.cs` — 异步队列与核心服务编排
6. `tests/PastePlus.Tests/*` — xUnit 单元测试与双语测试隔离
7. `Native/Clipboard/WindowsClipboard.cs` — CsWin32 原生剪贴板交互
8. `App/App.cs` → `App/Views/HistoryWindow.cs` — 纯代码 WinUI 3 界面组装
