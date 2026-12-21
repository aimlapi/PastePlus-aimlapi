# Windows 版开发约定

本目录是 PastePlus 的 Windows 版（C# 13 / .NET 10 / WinUI 3，纯代码界面、无 XAML、Native AOT）。
仓库根目录的 `AGENTS.md` 里 mac 的构建、打包、发布命令不适用于这里；提交规范、版本说明写法仍然适用。

## 开工前先读

1. [`HANDOFF.md`](HANDOFF.md)：当前进度、踩过的坑、打包验收方式、后续计划。**每完成一个阶段都要更新它。**
2. [`DESIGN.md`](DESIGN.md)：**界面设计规范**。字号、间距、圆角、颜色、图标、动效、交互和文案都按它做；
   拿不准怎么取舍时看它的第 0 节。
3. [`README.md`](README.md)：环境、编译运行、发布、验证清单。
4. 版本路线：`../docs/superpowers/specs/2026-10-31-windows-csharp-architecture-design.md`。

## 做功能的方式

- 后续开发以 **x64（`win-x64`）** 为准；ARM64 保留已有支持，不作为当前开发和验收前置条件。
- **先看 mac 怎么做**。每个功能先读 mac 对应的 Swift 源码（`../Sources/PastePlus/`、`../Sources/PastePlusCore/`），
  行为、默认值、信息结构和文案对齐 mac；只在系统集成层面按 Windows 习惯改（见 `DESIGN.md` 第 0、8 节）。
- 业务逻辑放 `PastePlus.Core`（不依赖 Windows，可在 macOS 上测试），Win32 封装放 `PastePlus.Native`，界面放 `PastePlus.App`。
- 界面全部用 C# 代码构建。颜色只从 `Views/Palette.cs` 取，通用控件放 `Views/PanelControls.cs`，业务视图里不散写样式。
- AOT 友好：不用反射式数据绑定、不用运行时类型发现；原生对象转型用 `.As<T>()`（见 `HANDOFF.md` 踩坑表）。
- 界面修改都在 UI 线程上做；耗时操作（图片编码、读写库）放后台，UI 只接收结果。
- 部分 .cs 文件带 UTF-8 BOM，改文件时保持原样。
- 匹配周围代码的写法；不做与当前需求无关的重排和格式化。

## 验证

- 当前没有本机 Windows 虚拟机，不调用 `scripts/vm/`，不以恢复虚拟机或运行时验收阻塞开发。
- 当前阶段以**成功生成 x64 安装包或便携包**作为验收通过标准；可使用 Windows x64 构建环境或 GitHub Actions 的 Windows x64 runner，产物须可获取。仅在 macOS 编译通过不等于打包通过。
- 改了 Core 行为要补 xUnit 定向测试（`tests/PastePlus.Tests`），能与 mac 对齐的写成对齐测试；不额外重复全量检查。
- 改了界面：按 `DESIGN.md` 第 10 节检查实现；无运行环境时，截图与交互验收记为未验证，不作为当前交付前置条件。
- 交接记录写明打包命令或 Actions run、对应提交和产物位置；打包成功与运行时验证分别记录，正式上传与发布仍需用户授权。

## 交给 UI 审查和代码审查

功能做完后会再安排一轮 UI 打磨和代码审查。为了让审查快一点：

- 与 mac 不一致、或偏离 `DESIGN.md` 的地方，在代码里写一行注释说明原因，并记进 `HANDOFF.md`“与 mac 的差异”。
- 觉得还能更好但这次没做的界面细节，记进 `HANDOFF.md` 的“UI 待打磨”，写清是哪个界面、哪里不满意。
- 每个阶段在 `HANDOFF.md` 记下验证了什么、怎么验证的、哪些还没验证。

## 提交

- 开发新任务和修复 bug 默认新建分支并在独立 `git worktree` 中处理（不要直接在 `main` 上开发）。
- **合并回 `main` 前必须经过用户确认**：除非已经提前明确确认了发版计划，否则功能与修复完成后必须保留在开发分支和对应 `git worktree` 上等待审核确认，不得擅自合并回 `main`。
- 完成一个明确的需求并通过检查后就提交，只提交本次相关的改动。
- 提交信息用 Conventional Commit，范围写 `windows`：`feat(windows): …`、`fix(windows): …`、`docs(windows): …`。
- 不提交生成目录（`bin/`、`obj/`、`dist/`）、截图、本地数据库和日志。推送前先确认用户授权。
- 获准合并回 `main` 后**必须立即清理**：确认工作区干净后移除对应的 `git worktree`，并删除已合并的本地分支（`git branch -d <branch>`；若已推送远端分支也一并清理）。**Cindy 托管 worktree 例外**（`.cindy-worktrees/*` / `.xdt-worktrees/*` 及对应的 `cindy/*` / `xdt/*` 分支）：**不要**在当前会话内手动执行 `git worktree remove` 或删除本地 `cindy/*` 分支（否则后续追问会触发 `WORKDIR_MISSING`）；交由 Cindy 在归档/删除会话时自动清理目录（或通过休眠回收空间），仅在推送过远端分支时清理远端分支。
