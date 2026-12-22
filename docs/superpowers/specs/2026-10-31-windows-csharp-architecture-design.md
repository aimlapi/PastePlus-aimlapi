# PastePlus Windows 原生技术方案与版本路线（C# / .NET 10）

**Date:** 2026-10-31（2026-11-02 修订：按版本拆分、调整更新框架、数据层与 mac 对齐；0.1.0 代码已完成，待 Windows 实机验证）  
**Status:** Draft，待评审  
**Target OS:** Windows 10 (19041+) / Windows 11 (21H2+)  
**Architecture:** 0.1.0 只发 x64；ARM64 在后续版本作为独立更新通道加入  
**Tech Stack:** C# 13 + .NET 10（LTS）+ WinUI 3（Windows App SDK 2.x，unpackaged、self-contained）+ CsWin32（Win32 P/Invoke）+ WinRT  
**开发与调试：** [`windows/README.md`](../../../windows/README.md)  
**Auto Updater:** Velopack（按用户安装、增量更新）+ 自签 Ed25519 Feed 校验  

---

## 1. 目标与约束

PastePlus mac 版（Swift 6 + AppKit/SwiftUI，当前 0.18.x）已经有成熟的数据存储和功能设计。Windows 版不追求一次做完全部功能，按以下约束推进：

1. **分版本上线**：第一版 **0.1.0** 只打通基础剪贴板历史和自动更新，之后每个版本带一组功能，做完一组发一组。
2. **后续版本全部走自动更新**：0.1.0 装上之后，用户不需要再手动下载安装包。因此 0.1.0 的更新器是整个路线里最不能出错的部分。
3. **数据层一次到位**：0.1.0 就按 mac 版的完整数据结构建库（包括暂时用不到的待办、二维码表）。后续版本只往设置 JSON 里加字段、往已有表里写数据，不做数据迁移。
4. **Windows 原生体验优先**：不考虑跨端同步，不复用 Swift 代码；mac 版 `PastePlusCore` 里的纯逻辑按 C# 逐个移植，用 Swift 原实现算出的期望值做单元测试，保证结果一致。

---

## 2. 选型结论（调研后相对初稿的调整）

| 项目 | 初稿 | 修订后 | 原因 |
| :--- | :--- | :--- | :--- |
| 运行时 | .NET 9 | **.NET 10** | .NET 10 是长期支持版本；.NET 9 是短期支持版本，即将停止维护 |
| UI 框架 | WinUI 3 | **WinUI 3，保留；界面全部用 C# 代码构建，不写 XAML** | Windows App SDK 1.6 起官方支持 Native AOT；Mica/Acrylic、系统主题和无障碍都是现成的。不写 XAML 是为了在 macOS 上也能编译检查，并避开反射式数据绑定（AOT 不友好） |
| 编译方式 | Native AOT 必选 | **Native AOT 为目标，0.1.0 做 PoC；不过关就退回 self-contained + ReadyToRun** | Win2D、ZXing.Net、Velopack 等依赖在 AOT 下没有官方保证，需要实测；AOT 不能影响上线节奏 |
| 自动更新 | NetSparkle | **Velopack** | 见 §4.7。NetSparkle 每次更新都是下载安装程序再运行，没有增量包，也没有 WinUI 界面；Velopack 按用户安装、不弹 UAC、自带增量包，更适合高频小版本 |
| 更新包防篡改 | Sparkle Ed25519 | **Velopack 自带 SHA256 + 自加 Ed25519 Feed 签名** | Velopack 只用 Feed 里的哈希校验包体，服务器被篡改时无法防护；在自定义更新源里先验 Feed 签名，就能接上包体哈希 |
| 代码签名 | 未提及 | **Authenticode OV 证书（如 Certum），0.1.0 内测可不签** | Azure Artifact Signing（原 Trusted Signing）的个人开发者目前只开放美国、加拿大；任何证书都不会立刻消除 SmartScreen 提示，信誉需要随下载量积累 |
| 版本说明 | 复用 `docs/release-notes/<version>.html` | **`docs/release-notes/windows/<version>.html`** | Windows 版本号从 0.1.0 独立起步，会和 mac 的历史版本号撞名 |
| 性能指标 | 冷启动 < 30ms、常驻 25–35MB、单文件 exe | **改为 0.1.0 实测基线后再定**，先定可验收的体验指标（§4.9） | WinUI 3 自包含发布是一个目录而不是单个 exe；目前查不到 WinUI 3 + AOT 的公开内存数据，同类 XAML 应用总工作集约 60MB |
| 历史面板焦点 | `WS_EX_NOACTIVATE` | **正常激活面板，粘贴前切回原窗口** | 不激活的窗口收不到键盘输入，搜索框没法打字；Windows 没有 mac nonactivating `NSPanel` 那种“不激活但能接收键盘”的窗口 |
| 快速操作默认键 | `Alt+Win+1~5` | **`Ctrl+Alt+1~5`，默认可关闭** | `Win+Alt+数字` 是系统打开任务栏 Jump List 的组合键 |
| 录屏库 | Media Foundation（未定库） | **自建 WGC + Media Foundation 管线** | ScreenRecorderLib 的核心是 C++ 实现，对 AOT 和裁剪不友好；直接用 CsWin32/COM 调用更可控 |

---

## 3. 版本路线图

2026-11-14 实施状态：Windows `codex/windows-tray-capture` 已以 0.9.0 (6) 开发验收版交付 0.5–0.9 和后置待办 / 二维码，并完成对齐自检与补充。按本人新约定以 x64 包成功生成验收，不依赖虚拟机；为避免堆依赖，实际采用系统 GDI / WinRT 编解码和一个 ZXing.Net 依赖。本文后续技术选型保留为最初方案，当前实现、验收证据、平台跳过项与剩余差异以 [`windows/PARITY.md`](../../../windows/PARITY.md) 和 [`windows/HANDOFF.md`](../../../windows/HANDOFF.md) 为准；未宣布 1.0 稳定版或正式上线。

每个版本都通过自动更新推送。版本号只在 Windows 端内部递增，与 mac 版号无关。

| 版本 | 主题 | 用户能用到的功能 | 数据层影响 |
| :--- | :--- | :--- | :--- |
| **0.1.0** | 地基 | 托盘常驻、剪贴板历史（文本/链接/图片）、搜索、点选粘贴、复制/删除、暂停监听、历史预算清理、开机自启、明暗主题、自动更新 | 建立完整库结构（全部表 + 设置 JSON） |
| **0.2.0** | 历史增强 | 收藏、快速操作（数字键直贴/下载）、面板形态与贴靠位置、拖拽条目到其他应用；详细信息面板按本人要求移除 | 写 `favorited_at`；设置新增 `quickActions` 等字段 |
| **0.3.0** | 托盘多标签与 x64 | 收藏 / 文本 / 图片的紧凑托盘入口，补齐 x64 包与独立更新通道 | 不启用待办和二维码表 |
| **0.4.0** | 截图与标注 | 冻结帧区域截图、窗口吸附、线/矩形/箭头/文字标注、撤销重做、复制/保存、钉图（含历史条目钉图） | 设置新增截图相关字段；启用 `ScreenshotSnapshots\` |
| **0.5.0** | 截图进阶 | 输出样式（圆角/边距/阴影）、取色器、OCR、翻译、最近选区记忆、控件级吸附 | 设置新增字段 |
| **0.6.0** | 长截图 | 手动滚动 + 自动拼接 | 无 |
| **0.7.0** | 拼图 | 模板、样式、多倍率导出 | 设置新增 `collage*` 字段 |
| **0.8.0** | 区域录屏 | MP4/GIF、光标、点击效果、按键 HUD、倒计时 | 设置新增 `screenRecordSettings` |
| **0.9.0** | 自动运镜 | 录屏后自动推拉跟随点击区域 | `screenRecordSettings` 内新增字段 |
| **后置阶段** | 待办与二维码 | 完成截图、长截图、拼图和录屏主线后，再开发待办、二维码并补入托盘标签 | 启用 `todos` / `qr_codes` 表与 `QRCodes\` 目录 |
| **1.0.0** | 稳定版 | 功能对齐 mac、双架构更新与性能达标；Windows 包按当前决定不签名 | 无 |

本人调整后的顺序（2026-11-10）：历史与设置 → x64 和托盘多标签 → 截图及后续主线 → 最后补待办和二维码。截图按冻结帧选区、复制保存，再到标注和钉图分阶段完成。版本之间可以插入 `x.y.1` 修复版，节奏不固定。

---

## 4. 0.1.0 详细设计

### 4.1 范围

**包含：**
- 托盘图标（左键打开历史面板，右键菜单：打开历史、暂停监听、设置、检查更新、退出）
- 单实例运行；重复启动时唤起已有实例的历史面板
- 剪贴板监听：文本、链接、图片；敏感内容过滤；按内容哈希去重；记录来源应用
- 历史面板：列表展示、模糊搜索、按类型筛选（全部/文本/图片）、回车或双击粘贴到原窗口、复制、删除
- 历史预算：保留天数、条数、单条和总量上限，规则与 mac 版一致
- 设置窗口：通用（暂停监听、开机自启、点外部自动隐藏）、主题（明/暗/跟随系统）、历史与存储、快捷键（历史面板）、关于（版本号 `vX.Y.Z (build)`、检查更新、数据目录）
- 自动更新：启动后和每 24 小时后台检查，静默下载，提示“重启以更新”
- 诊断日志（滚动文件，设置里可打开目录）

**不包含：** 收藏、快速操作、待办、二维码、截图及之后的全部功能。对应的表和设置字段已经建好，只是还没有界面。

### 4.2 工程结构

放在本仓库 `windows/` 目录下，和 mac 版共用 `docs/`（设计文档、版本说明）。Windows 构建只能在 Windows 上完成（Native AOT 不支持交叉编译），发布流程参照 mac 版的本地发布。

```
windows/
├── PastePlus.Windows.sln
├── src/
│   ├── PastePlus.Core/          # 纯逻辑，不依赖 UI 和 Win32；可在 macOS 上编译和测试
│   │   ├── Models/              # ClipboardRecord、HistoryQuery
│   │   ├── Settings/            # AppSettings、ClipboardHistoryLimits、HotKey、设置 JSON 编解码
│   │   ├── Records/             # 记录工厂、URL 识别、内容哈希、PNG/DIB 工具
│   │   ├── Search/              # 搜索文本归一化与模糊匹配
│   │   ├── Storage/             # SQLite 存储、预算清理、图片文件、备份恢复
│   │   ├── Platform/            # IClipboard、IPasteTarget、IForegroundApp 接口
│   │   ├── Services/            # HistoryService（入库、查询、粘贴编排）、SettingsService
│   │   ├── Presentation/        # 相对时间等界面文案
│   │   └── Diagnostics/         # 诊断日志
│   ├── PastePlus.Updates/       # Velopack 自定义更新源 + Ed25519 索引签名 + UpdateService；可在 macOS 上测试
│   ├── PastePlus.Native/        # Win32/WinRT 封装（CsWin32 生成签名），实现 Core 的平台接口
│   │   ├── Clipboard/           # 监听、读写、敏感格式过滤、DIB/PNG 转换
│   │   ├── Input/               # RegisterHotKey、SendInput 模拟粘贴
│   │   ├── Processes/           # 前台进程信息、提权检测
│   │   ├── Shell/               # 托盘图标与菜单
│   │   ├── Lifecycle/           # 单实例、开机自启
│   │   └── Windowing/           # 隐藏消息窗口、DPI、圆角、错误对话框
│   └── PastePlus.App/           # WinUI 3 界面与生命周期
│       ├── Program.cs           # 自定义 Main：先跑 Velopack 钩子和单实例检查，再启动 WinUI
│       ├── App.cs               # 组装根：创建并连接所有服务
│       ├── Views/               # 历史面板、设置窗口、快捷键录制框
│       └── app.manifest         # Per-Monitor V2 DPI
├── tests/PastePlus.Tests/       # xUnit；含 mac 对齐测试、存储、服务、更新签名测试
├── tools/PastePlus.FeedSigner/  # 生成 Ed25519 密钥、给更新索引签名
└── scripts/
    ├── build.ps1                # 测试 + dotnet publish
    ├── release.ps1              # vpk pack + 索引签名 + 上传
    └── check-on-mac.sh          # macOS 上的测试与编译检查
```

后续版本按需新增 `Capture/`、`Ocr/`、`Video/`、`Overlay/`、`PinBoard/` 等目录，0.1.0 不提前建空壳。

### 4.3 数据层（一次定型）

**原则：** 表结构、字段含义、时间格式和哈希算法都与 mac 版 `SQLiteDatabaseStore`（`schemaVersion = 2`）保持一致。mac 版已经验证过的预算清理、去重、备份规则直接移植，不重新设计。

#### 4.3.1 目录

| 路径 | 内容 |
| :--- | :--- |
| `%LOCALAPPDATA%\PastePlus\` | 程序安装目录（Velopack 管理，升级时替换，卸载时删除） |
| `%LOCALAPPDATA%\PastePlusData\` | 用户数据根目录，卸载时保留，备份时复制整个目录 |
| `…\PastePlusData\database.sqlite3`（含 `-wal`、`-shm`、`.bak`） | 数据库与备份 |
| `…\PastePlusData\Images\` | 剪贴板图片，文件名为内容哈希（如 `<sha256>.png`） |
| `…\PastePlusData\QRCodes\` | 二维码图片（0.3.0 起写入） |
| `…\PastePlusData\ScreenshotSnapshots\` | 截图快照（0.4.0 起写入） |
| `…\PastePlusData\Logs\` | 诊断日志 |

数据放在 Local 而不是 Roaming：图片预算默认可达 1GB，不适合跟随漫游配置文件同步。数据目录名一旦发布就不再改，0.1.0 PoC 需要确认 Velopack 卸载不会碰到 `PastePlusData`。

#### 4.3.2 表结构

0.1.0 建库时执行与 mac 版相同的 DDL，`PRAGMA user_version = 2`：

```sql
CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS settings (id INTEGER PRIMARY KEY CHECK(id = 1), payload BLOB NOT NULL, updated_at REAL NOT NULL);
CREATE TABLE IF NOT EXISTS clipboard_records (
    id TEXT PRIMARY KEY, kind TEXT NOT NULL, preview TEXT NOT NULL, text TEXT, url_string TEXT,
    image_path TEXT, source_name TEXT, source_bundle TEXT, content_hash TEXT NOT NULL,
    created_at REAL NOT NULL, last_used_at REAL, text_bytes INTEGER NOT NULL DEFAULT 0,
    image_bytes INTEGER NOT NULL DEFAULT 0, search_text TEXT NOT NULL DEFAULT '', favorited_at REAL);
CREATE INDEX IF NOT EXISTS clipboard_favorite_idx ON clipboard_records(favorited_at DESC, id DESC) WHERE favorited_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS clipboard_created_idx ON clipboard_records(created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS clipboard_kind_created_idx ON clipboard_records(kind, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS clipboard_hash_idx ON clipboard_records(content_hash);
CREATE TABLE IF NOT EXISTS todos (
    id TEXT PRIMARY KEY, title TEXT NOT NULL, detail TEXT NOT NULL, is_completed INTEGER NOT NULL,
    category_path TEXT NOT NULL, external_link TEXT, priority TEXT NOT NULL, due_date REAL,
    source_record_id TEXT, created_at REAL NOT NULL);
CREATE INDEX IF NOT EXISTS todos_created_idx ON todos(created_at DESC, id DESC);
CREATE TABLE IF NOT EXISTS qr_codes (
    id TEXT PRIMARY KEY, content TEXT NOT NULL, image_path TEXT NOT NULL,
    source_record_id TEXT, created_at REAL NOT NULL);
CREATE INDEX IF NOT EXISTS qr_created_idx ON qr_codes(created_at DESC, id DESC);
```

连接参数同 mac：`busy_timeout = 5000`、`journal_mode = WAL`、`synchronous = FULL`、`secure_delete = FAST`、`foreign_keys = ON`。打开时如果 `user_version` 大于程序支持的版本，直接拒绝打开并提示，不尝试降级读取。

#### 4.3.3 字段约定

| 字段 | Windows 取值 | 与 mac 的关系 |
| :--- | :--- | :--- |
| `id` | `Guid` 大写带连字符字符串 | 与 Swift `uuidString` 相同 |
| `kind` | `text` / `link` / `image` | 相同 |
| `preview` | 去掉首尾空白后取前 240 个字符；图片为 `图片 1.2 MB` | 相同 |
| `url_string` | 文本里识别到的第一个 URL；识别不到则为空，`kind = text` | mac 用 `NSDataDetector`，Windows 用正则实现；用测试向量对齐常见情况 |
| `image_path` | 相对 `Images\` 的文件名 | mac 也存相对路径 |
| `source_name` | 来源进程的产品名（`FileDescription`，取不到用 exe 名） | 含义相同 |
| `source_bundle` | 来源进程的完整 exe 路径（打包应用用 AUMID） | mac 存 Bundle ID；同为“应用唯一标识”，后续的应用排除和图标显示都基于它，不另加列 |
| `content_hash` | `SHA256(kind 的 UTF-8 + 0x00 + 内容字节)` 小写十六进制；图片再拼扩展名 `.png` | 算法相同 |
| `created_at` 等时间 | Unix 秒（REAL） | 相同 |
| `search_text` | 大小写和变音符号折叠，去掉空格、换行、制表符、回车，再转小写 | 同 mac `normalizeSearch`；属于派生列，见 §4.3.5 |

图片入库统一存 PNG：剪贴板里有 `PNG` 注册格式就原样使用，否则把 `CF_DIBV5`/`CF_DIB` 编码成 PNG（编码参数固定，保证同一张图重复复制得到相同哈希）。

#### 4.3.4 设置 JSON

`settings.payload` 存 JSON，键名与 mac `PersistentSettings` 一致（`schemaVersion`、`historyLimits`、`isMonitoringPaused`、`autoHidePanels`、`historyHotKey`、`theme`……）。

- **读取**：每个字段缺失就用默认值，和 mac 的 `decodeIfPresent ?? 默认值` 相同。后续版本新增功能只加字段，旧数据自然读出默认值，不需要迁移。
- **写回**：把读到的 JSON 当作 `JsonObject` 保留，只覆盖本版本认识的键，**不认识的键原样写回**。这样用户回退到旧版本再升级回来，新版本的设置不会丢。
- **`HotKey`**：沿用 `{ "keyCode", "modifierFlags" }` 结构，但值采用 Win32 语义（`keyCode` 为虚拟键码 VK，`modifierFlags` 为 `MOD_ALT | MOD_CONTROL | MOD_SHIFT | MOD_WIN`）；未分配用 `keyCode = 4294967295`，与 mac 的 `.unset` 一致。两端数据库不互通，所以同名字段使用平台原生值没有问题。
- **`historyLimits`**：默认值和上下限照搬 `ClipboardHistoryLimits`（10,000 条、单条文本 1MB、文本总量 64MB、单图 10MB、单图 4000 万像素、图片总量 1GB、保留 30 天，`0` 表示永久保留），校验规则也一样。
- `schemaVersion` 保持 `1`。只有出现无法用“加字段 + 默认值”表达的改动时才升级，路线图里的版本都不需要。

#### 4.3.5 后续版本的数据规则

1. 新功能只允许：往设置 JSON 加字段；往已建好的表写数据；在数据目录下新增子目录或文件。
2. 如果确实需要新列或新表，只能用 `ADD COLUMN`（可空或带默认值）和 `CREATE … IF NOT EXISTS`，在同一事务里完成并递增 `user_version`，不搬数据。路线图内预计不会发生。
3. `search_text` 是派生列。如果搜索归一化规则以后变了，在 `metadata` 里记 `search_normalizer_version`，后台分批重算即可，不算数据迁移。
4. `metadata` 里额外记录 `platform = windows` 和 `created_by_version`，便于排查问题；`change_count` 的用法同 mac。
5. 备份沿用 mac 规则：累计 500 次改动或距上次备份满 24 小时，执行 `wal_checkpoint(TRUNCATE)` 后复制为 `database.sqlite3.bak`；启动时 `integrity_check` 失败就从备份恢复。

#### 4.3.6 预算清理

逐行移植 mac `cleanupPlan`：顺序为保留天数 → 条数 → 文本总量 → 图片磁盘总量；**收藏不占普通历史配额**；多条记录共用的图片文件，等到所有引用都删除后才删文件。入库写记录和清理放在同一个事务里提交。

#### 4.3.7 与 mac 版的一致性测试

在 macOS 上运行 Swift 原实现（CryptoKit、`String.folding`、`NSDataDetector`）算出期望值，写进 `tests/PastePlus.Tests/MacParityTests.cs`，覆盖：
- 内容哈希（文本、链接、图片字节）
- `search_text` 归一化（中文、全角、变音符号、`ß`、日文浊音、韩文、空白）
- URL 识别的常见样例；其中两例故意与 mac 不同（中文紧贴网址、未配对右括号），因为 `NSDataDetector` 在这两种情况下的结果是错的
- 预览按“用户看到的字符”截取 240 个

模糊匹配排序、预算清理、设置 JSON（缺字段、未知字段、越界值、更新版本）由各自的测试文件按 mac 规则覆盖。

### 4.4 剪贴板监听

- 用 `AddClipboardFormatListener` 注册隐藏消息窗口，收到 `WM_CLIPBOARDUPDATE` 后防抖约 50ms 再读，避免一些应用分多次写入时重复入库。
- `OpenClipboard` 可能被其他进程占用，失败时短间隔重试数次后放弃。
- **先查敏感标记，命中就跳过**：`ExcludeClipboardContentFromMonitorProcessing`、`CanIncludeInClipboardHistory = 0`、`Clipboard Viewer Ignore`（密码管理器常用），对应 mac 的 `TransientType` / `ConcealedType`。
- **格式优先级基本同 mac：图片优先于文本**。图片依次取 `PNG`、`CF_DIBV5`、`CF_DIB`；文本取 `CF_UNICODETEXT`。例外：同时带有 `Rich Text Format` 或 `Csv` 格式时按文本记录，因为 Office 复制单元格或段落时会附带一张渲染图。大小超过预算的直接丢弃，不截断。
- 来源应用用前台窗口所属进程（同 mac 的 `frontmostApplication`），不用 `GetClipboardOwner`，因为后者常常是隐藏窗口。
- PastePlus 自己写剪贴板时（粘贴、复制），先记下写入后的 `GetClipboardSequenceNumber`，监听到相同序号就不当作新记录。
- 暂停监听期间仍更新序号，恢复时不会把暂停期间最后一次复制补录进来（同 mac）。
- 入库在后台线程完成：图片编码、写文件、写库，UI 线程只接收结果。

### 4.5 历史面板与粘贴

**面板常驻：** 沿用 mac 版“历史面板重开速度优先于省内存”的原则，启动时就创建好面板窗口并隐藏，快捷键只切换显示，不为省内存销毁重建。

**焦点流程：**
1. 收到 `WM_HOTKEY` 时先记下 `GetForegroundWindow()` 作为目标窗口，再显示并激活面板。由热键触发时本进程拥有设置前台窗口的权限，搜索框可以直接打字。
2. 用户选中条目后，把内容写入剪贴板，隐藏面板，`SetForegroundWindow(目标窗口)`。
3. 轮询确认前台已经切回目标窗口（最多约 150ms），再用 `SendInput` 发送 `Ctrl+V`。
4. 如果切换失败，或目标进程权限更高（UIPI 会拦截 `SendInput`，常见于以管理员身份运行的程序），就不发按键，提示“已复制，请手动粘贴”。
5. 粘贴后更新该记录的 `last_used_at` 和 `created_at`（同 mac，使其回到列表顶部）。

**列表：** 0.1.0 每页 100 条、滚动到底部时加载下一页（offset 分页），行控件直接用代码创建，避免把 .NET 对象传给 WinRT 列表控件带来的 AOT 封送问题；搜索在后台线程分块扫描 `search_text`，新输入会取消上一次搜索。数据量大到需要虚拟化时，再换成 `ItemsRepeater` 和游标分页（同 mac `HistoryCursor`）。

**默认快捷键：** 历史面板 `Ctrl+Alt+V`，可在设置中修改。`Win+V` 已被系统剪贴板历史占用，`Ctrl+Shift+V` 在很多应用里是“粘贴为纯文本”，都不作为默认。`RegisterHotKey` 失败时在设置里提示冲突。

### 4.6 托盘、单实例、自启、DPI

- **托盘**：直接调用 `Shell_NotifyIconW`（不引入第三方封装，AOT 下更可控）。资源管理器重启后收到 `TaskbarCreated` 消息时重新注册图标。
- **单实例**：命名互斥体 `Local\PastePlus_SingleInstance`；第二个实例通过命名管道通知第一个实例打开面板，然后自己退出。
- **开机自启**：写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`，指向 Velopack 的稳定启动入口（不是带版本号的目录，否则升级后路径失效）。
- **DPI**：`app.manifest` 声明 `PerMonitorV2`，面板定位按光标所在显示器的工作区和缩放计算。

### 4.7 自动更新（0.1.0 的重点）

**为什么换成 Velopack：**

| | NetSparkle | Velopack |
| :--- | :--- | :--- |
| 更新方式 | 下载安装程序（exe/msi）并运行 | 下载 nupkg 包，替换应用目录后重启 |
| 安装位置与权限 | 取决于自建安装程序；装在 Program Files 时每次更新都会弹 UAC | 按用户装到 `%LOCALAPPDATA%`，不需要管理员权限 |
| 增量更新 | 无 | 默认生成（逐文件 Zstandard 二进制补丁），自动在增量包和全量包之间选择 |
| 安装程序 | 需要自己用 Inno Setup 等制作 | `vpk pack` 直接生成 `Setup.exe` 和便携包 |
| 内置 UI | WinForms / WPF / Avalonia，没有 WinUI | 无 UI，自己做（正好用 WinUI 实现） |
| 服务端 | Appcast XML | 静态目录下的 `releases.{channel}.json` 加包文件 |
| 包体防篡改 | Ed25519 | 只有 Feed 内的哈希，需自己补 Feed 签名 |

PastePlus 会频繁发小版本，静默下载加增量包对用户打扰最少。Ed25519 的缺口用下面的自定义更新源补上。

**客户端流程：**
1. `Program.Main` 第一行调用 `VelopackApp.Build().Run()`，处理安装、升级、卸载钩子；WinUI 需要关闭自动生成的 Main（`DISABLE_XAML_GENERATED_MAIN`）。
2. 启动 30 秒后检查一次，之后每 24 小时检查一次；设置里可以手动检查。
3. `UpdateManager` 使用自定义 `IUpdateSource`：先下载 `releases.win.json` 和 `releases.win.json.sig`，用内置的 Ed25519 公钥验签，通过后再把 Feed 交给 Velopack；包体由 Velopack 按 Feed 里的哈希校验，形成完整的信任链。
4. 后台静默下载完成后，托盘和设置页显示“新版本已就绪，重启更新”，并展示版本说明；用户点击后 `ApplyUpdatesAndRestart`。用户不点的话，下次退出程序时自动应用。
5. 更新失败（验签不通过、下载中断、磁盘不足）只记录日志并在设置页显示状态，不打断使用。

**服务端：** 复用 mac 版的 Caddy 静态目录，新增子目录：

```text
https://akang.store/pasteplus/updates/windows/releases.win.json
https://akang.store/pasteplus/updates/windows/releases.win.json.sig
https://akang.store/pasteplus/updates/windows/PastePlus-<version>-full.nupkg
https://akang.store/pasteplus/updates/windows/PastePlus-<version>-delta.nupkg
https://akang.store/pasteplus/updates/windows/PastePlus-win-Setup.exe
```

需要在静态服务器（例如 Caddy）给 `releases.win.json` 和 `.sig` 配置禁止缓存（mac 的 `appcast.xml` 已有同类规则），版本化的 nupkg 可以长期缓存。上传顺序同 mac：先传包体，再传 `.sig`，最后传 `releases.win.json`。

**通道：** x64 使用 Velopack 默认的 `win` 通道；以后 ARM64 用独立的 `win-arm64` 通道。通道名写进已安装的客户端，0.1.0 之后不能再改。

**密钥：** Windows 端单独生成一对 Ed25519 密钥，私钥只保存在 Windows 构建机（Windows 凭据管理器或 DPAPI 加密文件），公钥编译进程序。不复用 mac 钥匙串里的 Sparkle 私钥，避免跨机器搬运。

**版本说明：** 写在 `docs/release-notes/windows/<version>.html`，遵守 AGENTS.md 里的「新功能 / 修复 / 其他」规则；`release.ps1` 通过 `vpk pack --releaseNotes` 带入 Feed，应用内显示。Feed 中说明的格式（Markdown 还是 HTML）在 0.1.0 PoC 确认，必要时提供一份同内容的 Markdown。

**更新器的长期约束：**
- 后续每个版本发布前，都要在干净的虚拟机里验证“从 0.1.0 直接升级到新版本”和“从上一版升级”两条路径。
- 更新相关代码（`Program.Main` 钩子、自定义更新源、公钥）尽量不改；必须改时单独发一个只含该改动的版本。
- 公钥轮换方案：新版本同时内置新旧两把公钥，过渡期 Feed 用旧钥签名，等大部分用户升级后再切换到新钥。

### 4.8 构建与发布

```powershell
# windows/scripts/release.ps1（示意）
dotnet publish src/PastePlus.App -c Release -r win-x64 -o publish   # PublishAot 或 ReadyToRun，由 PoC 结果决定
vpk pack --packId PastePlus --packVersion $Version --packDir publish --mainExe PastePlus.exe `
         --releaseNotes notes.md --signParams "<signtool 参数>" --outputDir releases
# 用 Windows 端 Ed25519 私钥签名 releases\releases.win.json，生成 .sig
# 依次上传 nupkg/Setup.exe → .sig → releases.win.json
```

- 版本号放在 `windows/VERSION` 和 `windows/BUILD_NUMBER`，不和 mac 的 `VERSION` 共用。
- 设置页显示 `vX.Y.Z (build)`，与 mac 一致。
- 签名不是 Velopack 或自动更新的前提，`--signParams` 可以省略；更新包的完整性由 Feed 的 Ed25519 签名保证。
- 不签名的影响：
  - 浏览器下载的 `Setup.exe` 带 Mark-of-the-Web，首次运行会出现 SmartScreen 拦截，用户要点“更多信息 → 仍要运行”。
  - Velopack 自己下载的更新包不经过浏览器，预计不带该标记，后续更新不会再出现这个提示（PoC 时确认）。
  - 开启了 Smart App Control 的 Win11 会直接阻止未签名且没有信誉的程序，无法手动放行；每个新版本的 exe 都是新文件，更新后也可能被拦。
  - 杀毒软件更容易误报：剪贴板监听、`SendInput` 已有风险，0.8.0 的低级键盘钩子风险更高。
  - 自签名证书不在系统信任链里，对 SmartScreen 和 Smart App Control 都没有作用，不考虑。
- 当前决定（2026-11-10）：不做 Windows 代码签名，直接分发未签名 EXE / ZIP，不采用自签名证书。正式自动更新仍必须校验 Ed25519 索引签名；是否采购受信任证书后续再决定，不作为公开分发的前置条件。

### 4.9 PoC 与验收

**开工第一周先做 PoC（任何一项不过关都有退路，不影响 0.1.0 上线）：**

| PoC 项 | 通过标准 | 不通过时的退路 |
| :--- | :--- | :--- |
| WinUI 3 + Native AOT + Microsoft.Data.Sqlite + Velopack 一起发布 | 能启动、读写库、完成一次更新 | 改为 self-contained + ReadyToRun |
| Velopack 安装、更新、卸载 | 升级不丢数据；卸载不删 `PastePlusData`；自启路径升级后仍有效 | 调整数据目录或自启路径 |
| 焦点切回与 `SendInput` 粘贴 | 记事本、Chrome、VS Code、Office、终端（含管理员终端的降级提示）都能贴 | 调整等待策略 |
| 自定义 Ed25519 更新源 | 篡改 Feed 后拒绝更新 | 改用 Authenticode 校验包内主程序 |

**0.1.0 验收标准：**
- 复制文本、链接、图片后 1 秒内出现在历史里；重复复制不产生重复记录。
- 密码管理器复制的密码不入库。
- 快捷键呼出面板到可见：P95 < 100ms（面板常驻）；1 万条记录下搜索首屏 < 150ms。
- 在上面列出的应用里回车粘贴成功；目标是管理员进程时给出明确提示。
- 在 100% + 200% 混合缩放的双屏上，面板定位正确、文字清晰。
- 从 0.1.0 发一个 0.1.1 测试版，已安装客户端能自动收到、静默下载、重启后版本号正确，数据完整。
- 记录冷启动耗时、空闲私有内存和总工作集作为基线，写进发布核验记录，作为 1.0.0 性能指标的依据。

---

## 5. 后续版本方案

以下为调研后的大致方案，每个版本开工前再单独写详细设计。

### 5.1 0.2.0 历史增强

- **收藏**：写 `favorited_at`；面板增加“收藏”筛选；收藏不受预算清理影响（0.1.0 的清理逻辑已经支持）。
- **快速操作**：移植 `QuickActionBinding`（动作：粘贴 / 下载，来源：全部 / 文本 / 图片 / 收藏，位置 1–5）；默认 `Ctrl+Alt+1~5`，默认关闭，避免抢占浏览器等应用的 `Ctrl+数字`。“下载”动作保存到“下载”文件夹，重名时自动加序号。钉图动作等 0.4.0 有钉图窗口后再开放。
- **面板形态与位置**：卡片栏 / 晾衣架两种形态，贴靠上下左右边缘；移植 mac 的 `HistoryPanelStyle`、`HistoryPanelPlacement` 和卡片布局常量。
- **详细信息面板**：本人认为多余，移除界面、开关和快捷键；卡片原有的来源与字符数继续保留。
- **拖拽到其他应用**：WinUI 的 `DragStarting` 提供文本、`StorageFile`（图片）两种数据，覆盖“拖进聊天窗口发图”的场景。

### 5.2 0.3.0 托盘多标签

- **托盘多标签入口**：托盘左键弹出紧凑窗口，先提供收藏 / 文本 / 图片三个标签，文本包含链接；支持直接粘贴，完整历史仍由原快捷键打开。
- **x64**：提供独立的 x64 安装包、便携包和 `win` 更新通道，ARM64 继续使用 `win-arm64`。

### 后置阶段：待办与二维码

本人要求两项放到最后开发，当前只保留规划和已有表结构，不创建占位标签。

- **待办**：移植 `TodoItem`、`TodoFactory`；默认分类“最近待办”；字段、优先级、到期时间同 mac；独立面板贴靠屏幕右侧，全局快捷键 `Ctrl+Alt+T`。表在 0.1.0 已建好。
- **二维码**：ZXing.Net 生成和识别（AOT 兼容性在开工时验证，不行就换 QRCoder 负责生成）；图片写入 `QRCodes\`，记录写入 `qr_codes`。
- **托盘扩展**：待办与二维码就绪后，再加入对应标签。

### 5.3 0.4.0 截图与标注

- **冻结帧**：按下快捷键时，先对每块显示器各抓一帧，再显示遮罩，用户框选的是静止画面，所以弹出的菜单和悬停提示都能截到。第一阶段使用 GDI BitBlt 静态抓帧和系统 PNG 编码，不引入录屏采集依赖；后续持续采集再接 DXGI Desktop Duplication。HDR 色调映射与多屏混合缩放仍需专门验证。
- **遮罩**：每块显示器一个无边框置顶窗口，各自按本屏 DPI 渲染。不用一个跨所有屏幕的大窗口，否则混合缩放下会错位。
- **窗口吸附**：`EnumWindows` 按 Z 序遍历，用 `DWMWA_EXTENDED_FRAME_BOUNDS` 取去掉阴影后的真实边框；`DWMWA_CLOAKED` 过滤隐藏的 UWP 窗口和其他虚拟桌面上的窗口。
- **标注**：线、矩形、箭头、文字，撤销重做；图形数据模型移植 mac `ScreenshotModels`。渲染优先 Win2D，AOT 不兼容时改用 SkiaSharp；只有渲染层需要替换，模型不变。
- **完成动作**：复制、保存 PNG、钉图。文字标注支持粘贴（对齐 mac 0.18.2）。
- **钉图**：每张钉图是一个无边框置顶窗口，支持滚轮缩放、双击恢复 1:1、拖动、右键菜单。每个 WinUI 窗口开销较大，钉图窗口可以用轻量 Win32 + Direct2D 实现，开工时比较两种做法的内存。历史条目钉图（文本渲染成卡片图）同时上线。
- **快捷键**：截图 `Ctrl+Alt+S`；钉图、复制为上下文快捷键，只在截图标注界面和历史面板中生效，不注册为全局热键。

### 5.4 0.5.0 截图进阶

- **输出样式**：圆角、外边距、阴影、背景，移植 `ScreenshotStyle`，离屏渲染导出。
- **取色器**：直接从冻结帧采样，不需要实时读屏；放大镜网格和 HEX/RGB/HSL 格式移植 `PickedColorSampling`。
- **OCR**：`Windows.Media.Ocr`。识别中文需要系统装有中文 OCR 语言组件，`TryCreateFromUserProfileLanguages` 在没有匹配语言时返回 null，因此需要检测并引导用户在“设置 → 语言”里安装。Copilot+ PC 上可以优先用 Windows AI 的 `TextRecognizer`（NPU 加速，更准），普通机器回落到 OcrEngine。快捷键 `Ctrl+Alt+O`。
- **翻译**：Windows 没有可供第三方调用的系统离线翻译接口（初稿里的“Edge 翻译通道”没有公开 API）。做成可插拔的翻译服务接口，默认不开启，用户自己配置 API（如 DeepL、Azure Translator、OpenAI 兼容接口），密钥存到 Windows 凭据管理器。
- **最近选区记忆**：上一个 / 下一个选区快捷键，移植 `ScreenshotRegionMemory`。
- **控件级吸附**：用 UI Automation（对应 mac 的 AX）获取鼠标下的控件边界，Electron 和 Chromium 应用需要先唤醒无障碍树（对应 mac 的 `ScreenshotAXWakePolicy`）。效果不稳定时可以推迟到 1.0.0。

### 5.5 0.6.0 长截图

- 和 mac 一样由用户手动滚动：在选区上持续用 Desktop Duplication 取帧（只在有脏矩形时处理），逐帧计算垂直位移后拼接。
- 对齐算法移植 `ScrollingCaptureModels`（约 800 行纯逻辑），用 mac 导出的帧序列测试向量验证结果一致。
- 风险：固定表头、悬浮按钮、平滑滚动的惯性帧。mac 版已经处理过的情况，直接复用其规则。

### 5.6 0.7.0 拼图

- 模板目录、样式、导出倍率移植 `CollageModels`（约 770 行纯逻辑）；画布渲染与 0.4.0 共用同一套渲染层（Win2D 或 SkiaSharp）。
- 图片来源：历史图片、剪贴板、拖入文件；导出 1x/2x/3x PNG。快捷键 `Ctrl+Alt+P`。

### 5.7 0.8.0 区域录屏

- **采集**：`Windows.Graphics.Capture` 采集显示器或窗口，在 GPU 上裁剪出选区；用 `GraphicsCaptureSession.IsCursorCaptureEnabled` 控制是否录光标。Win11 可以通过 `GraphicsCaptureAccess.RequestAccessAsync(Borderless)` 申请去掉黄色边框；Win10 上边框会保留，这是系统设计的录制指示，不去绕过。
- **编码**：Media Foundation `IMFSinkWriter`，优先使用硬件 H.264 编码器输出 MP4；GIF 先录成 MP4，再抽帧、生成调色板导出，帧率和画质参数沿用 `ScreenRecordSettings`。
- **画面叠加**：点击效果用 `WH_MOUSE_LL` 记录点击位置和时间，按键 HUD 用 `WH_KEYBOARD_LL`（只记录修饰键和按键名，不记录文本内容）；叠加在录制结束后合成，录制过程不受影响。
- **设置字段**：时长、帧率、光标、点击效果、按键 HUD、格式、保存目录、倒计时、画质，全部对齐 mac `ScreenRecordSettings`，作为 `screenRecordSettings` 写入设置 JSON。
- **风险**：低级键盘钩子可能被杀毒软件标记，发布前确认已签名，并在说明里写清用途；钩子只在录制期间安装。

### 5.8 0.9.0 自动运镜

- 移植 `ScreenRecordAutoZoom`（约 780 行纯函数：点击聚类、视口计算、缓动插值），继续用测试向量对齐 mac 输出。
- 导出时用 D3D11 对每帧做裁剪和缩放，再交给同一条 Media Foundation 编码管线。
- 参数沿用 mac 的强度档位；mac 端仍在根据真实日志调参，Windows 移植以 mac 当时的最新参数为准。

### 5.9 1.0.0 稳定版

- 功能对齐 mac 当时的版本，补齐期间新增的功能。
- 增加 ARM64 构建和 `win-arm64` 更新通道；已有 x64 用户不受影响。
- 根据 0.1.0 以来的基线数据确定正式性能指标（冷启动、空闲内存、面板延迟、截图遮罩出现时间）。
- 证书和 SmartScreen 信誉稳定后，在 akang.store 上公开 Windows 下载页。

---

## 6. 待定决策

1. **代码签名证书**：内测阶段不签名（见 §4.8），对外公开前选定 OV 证书（Certum 等）。
2. **AOT 的取舍**：PoC 显示 AOT 收益不明显，或者依赖不兼容时，是否接受 ReadyToRun。
3. **默认快捷键**：`Ctrl+Alt+字母` 在部分欧洲键盘布局上等同于 AltGr，会和输入特殊字符冲突；面向中文用户问题不大，是否需要首次启动时让用户确认。
4. **接管 `Win+V`**：是否提供“替换系统剪贴板历史”选项（需要关闭系统剪贴板历史），可以放到 1.0.0 之后考虑。→ 已实现为默认关闭的开关，见 `windows/HANDOFF.md` 第 36 条，不需要关闭系统剪贴板历史。
5. **仓库位置**：本方案建议放在本仓库 `windows/` 目录；开工时需要同步更新 AGENTS.md 的项目结构和构建说明。

---

## 7. 调研来源

- Velopack 文档：[集成概览](https://docs.velopack.io/integrating/overview)、[增量包](https://docs.velopack.io/packaging/deltas)、[分发与 Feed](https://docs.velopack.io/distributing/overview)、[UpdateManager](https://docs.velopack.io/reference/cs/Velopack/UpdateManager)
- NetSparkle：[GitHub](https://github.com/Deadpikle/NetSparkle)
- Windows App SDK 1.6 与 Native AOT：[Windows Developer Blog](https://blogs.windows.com/windowsdeveloper/2024/09/04/whats-new-in-windows-app-sdk-1-6/)、[Microsoft UI Reactor 打包说明](https://microsoft.github.io/microsoft-ui-reactor/packaging/)、[WinUIIslands 内存数据（WinUI 2，仅供参考）](https://www.nuget.org/packages/WinUIIslands/)
- Win2D：[CHANGELOG](https://github.com/microsoft/Win2D/blob/winappsdk/main/CHANGELOG.md)
- 代码签名：[Microsoft 代码签名选项](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/code-signing-options)、[SmartScreen 与证书信誉](https://www.todesktop.com/blog/posts/windows-apps-psa-ev-certs-do-not-grant-immediate-reputation-anymore)
- 剪贴板格式：[Clipboard Formats](https://learn.microsoft.com/en-in/windows/win32/dataxchg/clipboard-formats)
- 前台窗口限制：[SetForegroundWindow 相关讨论](https://www.devx.com/tip-bank/42563/)
- 系统快捷键：[Windows logo keyboard shortcuts](https://www.techrepublic.com/article/the-complete-list-of-windows-logo-keyboard-shortcuts/)
- 屏幕采集：[WGC 黄色边框](https://learn.microsoft.com/en-us/answers/questions/108678/how-to-remove-yellow-boarder-capture-indicator-fro)、[WGC 与 DXGI Desktop Duplication 对比](https://obsproject.com/forum/threads/windows-graphics-capture-vs-dxgi-desktop-duplication.149320)
- OCR：[OcrEngine.TryCreateFromUserProfileLanguages](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr.ocrengine.trycreatefromuserprofilelanguages)、[Windows AI 文本识别](https://learn.microsoft.com/zh-cn/windows/ai/apis/text-recognition)
- 录屏库参考：[ScreenRecorderLib](https://www.nuget.org/packages/ScreenRecorderLib/3.0.0)
