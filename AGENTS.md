# Repository Guidelines

## Project Structure & Module Organization

This is a dual-platform native desktop repository for **PastePlus**:

- **macOS (Swift 6, macOS 14+):**
  - `Sources/PastePlus/` — AppKit/SwiftUI menu bar app: panels, hotkeys, clipboard monitoring, paste, screenshots, collage, pin-to-screen, recording, login items.
  - `Sources/PastePlusCore/` — Domain models, persistence, search, presentation policies (no app UI).
  - `Sources/PastePlusSync/` — Cross-device sync engine: pairing, encryption, connections, transfers, loop prevention (no app UI).
  - `Sources/PastePlusCoreBehaviorTests/main.swift` — Behavior checks for core logic.
  - `Sources/PastePlusCLI/` — Debug-only local control-plane CLI (`#if PASTEPLUS_DEBUG_TOOLS`).
  - `Resources/` — App icon and menu bar icon sources bundled by the app builder.
  - `Scripts/` — Local app construction (`build-app.sh`), DMG/ZIP packaging, and self-debug verification helpers.
  - `docs/` — User guide (`docs/user-guide/`), release notes (`docs/release-notes/`), and architecture specs (`docs/superpowers/specs/`).
- **Windows (C# / .NET 10 / WinUI 3 Native AOT, code-only UI, no XAML):**
  - `windows/src/PastePlus.Core/` — Portable logic + SQLite (identical 7-table schema as macOS).
  - `windows/src/PastePlus.Sync/` — Cross-device sync engine, wire-compatible with `PastePlusSync`.
  - `windows/src/PastePlus.Updates/` — Velopack + Ed25519 feed signature verification.
  - `windows/src/PastePlus.Native/` — Win32 interop via CsWin32.
  - `windows/src/PastePlus.App/` — WinUI 3 interface.
  - `windows/tests/PastePlus.Tests/` — xUnit test suite.
  - Windows-specific agent rules live in `windows/AGENTS.md`, UI design spec in `windows/DESIGN.md`, and build instructions in `windows/README.md`.
- Treat `.build/`, `dist/`, `windows/**/bin/`, and `windows/**/obj/` as generated output (gitignored).

**Naming:** Package / targets / on-disk executable are `PastePlus` / `PastePlusCore`. Official macOS Bundle ID is `local.pasteplus` (forks must change this per `TRADEMARK.md`). User data lives in `~/Library/Application Support/PastePlus/` on macOS and `%LOCALAPPDATA%\PastePlusData\` (or user-selected path) on Windows.

## Build, Test, and Development Commands

### macOS

- `swift run PastePlusCoreBehaviorTests`: build and run the core behavior test suite.
- `swift build --product PastePlus`: compile a debug build of the app executable.
- `Scripts/build-app.sh --adhoc`: build an unsigned/ad-hoc `dist/PastePlus.app` for community development (disables official update feeds).
- `Scripts/build-app.sh --self-signed <identity>`: sign `dist/PastePlus.app` with a local Keychain self-signed Code Signing certificate (preserves macOS TCC permissions across rebuilds; disables official update feeds).
- `Scripts/build-app.sh --debug-tools`: build `dist/PastePlus Debug.app` (`local.pasteplus.debug`, isolated data dir, no Sparkle feed) plus `dist/pasteplus-cli` (can be combined with `--adhoc` or `--self-signed <identity>`).

### Windows

- `dotnet test windows/tests/PastePlus.Tests`: run Windows Core & Updates unit tests (works on Windows, Linux, and macOS).
- `dotnet run --project windows/src/PastePlus.App`: run the WinUI 3 app on Windows.
- `bash windows/scripts/check-on-mac.sh`: run Windows unit tests and compile-check the entire Windows solution on macOS (runtime verification still requires Windows).

### Cross-device sync

- `Scripts/test-sync-interop.sh`: build both sync engines and connect them to each other on this Mac (needs the .NET SDK). Run it after changing the protocol on either side; both sides must change together.
- Design, rules, and wire format: `docs/superpowers/specs/2026-12-23-cross-device-sync-design.md`.

### Self-debug tools (debug builds only)

The local control plane (`--control-plane`), demo data (`--demo-seed`), self-capture (`capture.self`), and `pasteplus-cli` are compiled only when `PASTEPLUS_DEBUG_TOOLS` is defined. Release builds never define it, and `Scripts/build-app.sh` refuses to package a release binary that contains debug markers.

## Coding Style & Naming Conventions

- **Swift:** 4-space indentation, `UpperCamelCase` types, `lowerCamelCase` methods/properties, `View` suffix for SwiftUI screens, `Manager`/`Controller` for system integrations, `@MainActor` for UI mutations, reusable logic in `PastePlusCore`.
- **C#:** 4-space indentation, code-only WinUI 3 (no XAML), 100% Native AOT friendly (no reflection).
- **Bilingual UI:** All user-facing strings must be localized in both Simplified Chinese (`zh-Hans`) and English (`en`) via `L(zh, en)`.

### Keeping the macOS bundle small

`Scripts/build-app.sh` compiles bundles for size; plain `swift build` keeps the default flags. Four habits keep the size down without changing behavior:

- **Large view sections:** write `private dynamic var header: ViewPart<some View> { ViewPart { … } }` (see `Sources/PastePlus/ViewPart.swift`). Never write `dynamic … -> some View`: the compiler silently wraps the result in `AnyView`. Small sections stay plain `some View`.
- **Closure-taking helpers with dozens of call sites** (such as `AppState.updateSettings`): mark them `dynamic`, otherwise the compiler clones the whole function per call site.
- **Sorting with a closure:** use `stableSorted(by:)`, which shares one copy of the algorithm. Keep the standard `sorted(by:)` in per-frame, per-pixel, and pointer-tracking code.
- **Hot loops:** if a per-pixel or per-frame function gets measurably slower, mark that one function `@_optimize(speed)` instead of changing the global flags.

## Testing & Commit Guidelines

- Use a new branch and dedicated `git worktree` by default for new tasks and bug fixes (do not develop directly on `main`).
- **Require confirmation before merging into `main`**: unless a release plan that explicitly authorizes merging has already been confirmed in advance, keep completed features and fixes on their development branch and dedicated `git worktree` awaiting user review — never merge back into `main` without confirmation.
- Add focused regression tests for changed core behavior.
- Use Conventional Commit subjects (`feat:`, `fix:`, `test:`, `docs:`, `chore:`).
- Keep generated bundles, local databases, `.env`, and diagnostic logs out of commits.
- Clean up merged branches immediately: once an approved branch is merged into `main`, remove its linked `git worktree` (after confirming clean status) and delete the merged local branch (`git branch -d <branch>`, and the remote branch if pushed). **Exception for Cindy-managed worktrees** (`.cindy-worktrees/*` / `.xdt-worktrees/*` on `cindy/*` / `xdt/*` branches): do **not** run `git worktree remove` or delete the local `cindy/*` branch from inside the active session (doing so breaks follow-up messages with `WORKDIR_MISSING`); let Cindy clean up the worktree directory on archive/delete or hibernate it, and only delete the remote branch if one was pushed.
- External contributions are subject to the CLA in `CONTRIBUTING.md`.
