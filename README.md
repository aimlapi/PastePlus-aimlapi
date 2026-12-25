<div align="center">
  <img src="Resources/AppIconSource.png" alt="PastePlus Icon" width="96" height="96" />
  <h1>PastePlus</h1>
  <p>
    <strong>Native clipboard history, screenshot &amp; scrolling capture, auto-zoom screen recording, pin-to-screen, collage, and local Todo/QR workbench.</strong><br />
    Built in native <strong>Swift 6</strong> (macOS) and native <strong>C# / WinUI 3 Native AOT</strong> (Windows). Zero Electron. Stored only on your own devices.
  </p>
  <p>
    <strong>English</strong> | <a href="README.zh-CN.md">简体中文</a>
  </p>
  <p>
    <a href="https://github.com/k7airos/PastePlus/releases"><img src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827?logo=apple&logoColor=white" alt="macOS 14+ Apple Silicon" /></a>
    <a href="https://github.com/k7airos/PastePlus/releases"><img src="https://img.shields.io/badge/Windows-10%2F11%20x64-0078D4?logo=windows&logoColor=white" alt="Windows 10/11 x64" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3%20%2B%20Commercial-blue" alt="GPLv3 + Commercial License" /></a>
    <a href="https://pasteplus.akang.store/en"><img src="https://img.shields.io/badge/Live%20Demo-pasteplus.akang.store-750EE4" alt="Interactive Website" /></a>
  </p>
</div>

---

<p align="center">
  <img src="docs/assets/preview-clothesline-hero.png" alt="PastePlus Liquid Glass Clothesline with Custom Panel Backdrop" width="100%" /><br />
  <sub><strong>Liquid Glass + Clothesline Mode</strong> · Transparent drag-and-drop cards with custom panel backdrop slices</sub>
</p>

> **Interactive Preview:** Try the UI directly in your browser at **[pasteplus.akang.store/en](https://pasteplus.akang.store/en)**.

<p align="center">
  <img src="docs/assets/preview-sync.png" alt="Sending a file from a Mac to a Windows PC" width="100%" /><br />
  <sub><strong>Sync Across Devices (Beta)</strong> · Copy here, paste there, or drag a card onto a device</sub>
</p>

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/preview-history.png" alt="Cards Bar &amp; Pin-to-Screen" width="100%" /><br />
      <sub><strong>Cards Bar &amp; Pin-to-Screen</strong> · Bottom/top history bar, file paths, color swatches &amp; floating pins</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/preview-capture.png" alt="Screenshot Annotations &amp; Shared Numbering" width="100%" /><br />
      <sub><strong>Screenshot &amp; Annotate</strong> · Curved arrows, shared numbering, scrolling capture</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/assets/preview-recording.png" alt="Auto-Zoom Region Screen Recorder" width="100%" /><br />
      <sub><strong>Auto-Zoom Region Recorder</strong> · MP4/GIF, system audio + mic mix, click &amp; key HUD</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/assets/preview-themes.png" alt="Two-Layer Themes, Universal Frosted Opacity &amp; Custom Panel Backdrop" width="100%" /><br />
      <sub><strong>Two-Layer Themes &amp; Custom Backdrop</strong> · 5 theme styles × palettes, universal frosted opacity &amp; custom clothesline rails</sub>
    </td>
  </tr>
</table>

## Download & Install

| Platform | Latest | Direct Download | Package Manager |
| --- | --- | --- | --- |
| **macOS** (14+ Apple Silicon) | `v0.28.0` | [GitHub Releases (.dmg / .tar.xz)](https://github.com/k7airos/PastePlus/releases/latest) · [Website](https://pasteplus.akang.store/en) | `brew tap k7airos/tap && brew trust k7airos/tap && brew install --cask pasteplus` |
| **Windows** (10/11 x64) | `v0.23.0` | [GitHub Releases (Setup.exe / Portable.zip)](https://github.com/k7airos/PastePlus/releases) · [Website](https://pasteplus.akang.store/en) | `winget install k7airos.PastePlus` *(PR [#498429](https://github.com/microsoft/winget-pkgs/pull/498429) awaiting review)* |

- **macOS:** Signed with Developer ID and notarized by Apple. On first launch, grant **Accessibility** (direct paste & key overlay) and **Screen Recording** (screenshot, scrolling capture & recording).
- **Windows:** Self-contained WinUI 3 Native AOT build (no .NET runtime or Electron required). Supports custom program/data directories and portable mode.

## Why PastePlus?

Most desktop workflows piece together 3–4 separate paid apps—a clipboard manager (**Paste** / **Maccy**), a screenshot & pin utility (**CleanShot X** / **Shottr** / **Snipaste**), and an auto-zoom recorder (**Screen Studio**)—or ship heavy Electron wrappers. PastePlus unifies them into one lightweight, offline-first native app on both macOS and Windows ([compare alternatives](https://pasteplus.akang.store/en/alternatives/cleanshot-x)):

| Capability | PastePlus | Typical Paid / Electron Suites |
| --- | --- | --- |
| **Runtime** | Pure Swift 6 (macOS) + C# / WinUI 3 Native AOT (Windows) | Electron / WebView or single-platform only |
| **Privacy & Storage** | Local SQLite, zero account, password managers excluded; optional sync (Beta) goes directly between your own computers, end-to-end encrypted | Cloud accounts or subscription telemetry |
| **All-in-One Workflow** | Clipboard + Screenshot + Long Stitch + Auto-Zoom Recorder + Pin + Collage + Todo/QR | 3–4 separate subscriptions |
| **Cross-Platform Parity** | Identical 7-table SQLite schema & keyboard workflow on macOS & Windows | Usually macOS-only or Windows-only |
| **License & Price** | Free & Open Source (**GPLv3**) + Commercial Dual License | \$15–\$99+/yr per tool |

## Features

| Area | Highlights | macOS (`v0.28.0`) | Windows (`v0.23.0`) |
| --- | --- | :---: | :---: |
| **Clipboard History** | Text, links, colors, images, files (path-only, never loads files into RAM), fuzzy content & source-app search, offline search inside images, paste as plain text | ✅ | ✅ |
| **3 Panel Modes** | Transparent **Clothesline** (drag-and-drop), bottom/top **Cards**, and **Follow Cursor** (multi-tab quick switcher) | ✅ | ✅ |
| **Favorite Folders** | Color-coded folders, **Collecting Mode** (auto-file new copies), multi-select batch actions | ✅ | ✅ |
| **Screenshot & Annotate** | Multi-monitor cross-screen snap, **occluded lower-window snap with live x-ray preview**, HDR tone mapping, direct post-selection presets, step stamps, ellipse, highlighter, eraser, curved arrows, mosaic, corner/padding/shadow, **Long Scrolling Capture** | ✅ | ✅ |
| **OCR & Translation** | Native on-device OCR (plus optional offline PP-OCRv6 on Windows x64) + system/OpenAI-compatible HTTPS translation (dedicated toolbar button `T` / `Ctrl+T`) | ✅ | ✅ |
| **Sync Across Devices (Beta)** | Copy on one computer, paste on another, or **drag any card from history onto a device** to send it there. Text, rich text, images, files & folders go directly between your Macs and Windows PCs over the local network or Tailscale, end-to-end encrypted, no PastePlus server or account | ✅ Beta | ✅ Beta |
| **Region Recording** | MP4 & GIF, system audio + microphone mixed track, cursor/click/key overlays, **Auto-Zoom** with adjustable zoom & trigger sensitivity | ✅ | ✅ |
| **Pin-to-Screen & Collage** | Float pins with scroll-zoom, opacity, click-through (`⇧⌥⌘P` / `Ctrl+Alt+Shift+P`), editable annotations & launch restore; 10-layout collage builder (1x–3x export) with **smart long-image paging** | ✅ | ✅ |
| **Local Todo & QR** | Local task categories, priorities, due dates, QR generator & decoder | ✅ | ✅ |
| **AI Assistant & Agents (Beta)** | `⌘K` AI assistant on screenshots (explain, redact, annotate, translate) powered by your local Claude Code / Codex / Antigravity or Ollama / LM Studio / custom models; **Send to AI** and CLI path references from history and pins; `pasteplus` CLI & MCP server | ✅ Beta | ✅ Beta (`Ctrl+K`) |
| **Quick Actions** | Fully customizable `Action (Paste / Pin / Save) × Source × Slot 1–5 × Global Shortcut` workflows from any category | ✅ | ✅ |
| **Themes & Appearance** | Trilingual UI (Follow System / 简体中文 / 繁體中文 / English), multi-theme styles, palettes & surface opacity | 5 styles × palettes (Follow System), **native macOS 26+ Liquid Glass** (`0%–100%` clear-to-solid opacity) + universal 50%–100% frosted opacity, 5 clothesline rails/hangers + softness & Custom Panel Backdrop | 5 styles × palettes (Follow System), universal 50%–100% acrylic opacity, 5 clothesline rails/hangers + softness & Custom Panel Backdrop |

### Default Shortcuts

| Scope | Action | macOS | Windows |
| --- | --- | --- | --- |
| Global | History Panel | `⌥⌘V` | `Ctrl+Alt+V` *(opt-in `Win+V` in Settings)* |
| Global | Region Screenshot | `⌥⌘S` | `Ctrl+Alt+S` *(can be set to `Print Screen`)* |
| Global | Direct OCR (select region → OCR) | `⌥⌘O` | `Ctrl+Alt+O` |
| Global | Direct Translate (select region → OCR & translate) | Customizable in Settings *(unset by default)* | Customizable in Settings *(unset by default)* |
| Global | Direct Screen Recording (select region → recorder) | Customizable in Settings *(unset by default)* | Customizable in Settings *(unset by default)* |
| Global | Todo & QR | `⌥⌘T` | `Ctrl+Alt+T` |
| Global | Collage | `⌥⌘P` | `Ctrl+Alt+P` |
| Global | Toggle Pin Click-Through | `⇧⌥⌘P` | `Ctrl+Alt+Shift+P` |
| In-Panel | Paste as Plain Text | `⇧↩` | `Shift+Enter` |
| In-Panel | Pin / Favorite | `⌘P` / `⌘D` | `Ctrl+P` / `Ctrl+D` |
| Screenshot Panel | Direct Translate Selection | `T` | `Ctrl+T` |
| Screenshot Panel | Cancel & Exit | `Esc` / Right-click\* | `Esc` / Right-click\* |

<sub>* Right-click cancel works during region selection, color picking, and on an empty annotation canvas without drawn annotations so existing edits are never discarded accidentally. All global, in-panel, and screenshot panel shortcuts are customizable in Settings.</sub>

## Standout & Hidden Capabilities

- **Penetrating Lower-Window Snap & Live X-Ray Preview**: Enable **Capture Occluded Windows** in *Settings → Screenshot → Advanced Settings*. When auto-snapping to a lower window or UI element, PastePlus previews and captures that window's unoccluded content without changing system window order (manual marquee drags still capture the visual screen composite).
- **Three Direct-Capture & Workflow Engines**:
  - **Customizable Quick Actions**: Combine `Action (Paste / Pin / Save) × Source (All / Text & Links / Images / Starred) × Slot 1–5 × Global Shortcut` to paste snippets, pin cards, or save copied images without even opening the panel.
  - **Quick Capture Presets**: Bind global shortcuts to skip the annotation bar and directly Copy, Pin, Save (to a chosen folder), or run OCR right after selection (hold `⌥` on macOS / `Alt` on Windows before releasing to drop into annotation instead).
  - **Global Direct Capture Modes**: Direct OCR (`⌥⌘O` / `Ctrl+Alt+O`), Direct Translate, and Direct Screen Recording (customizable in Settings) open the selection box and auto-launch the target tool as soon as you finish selecting.
- **Power-User Craft & Productivity Details**:
  - **Raw Clipboard Preservation for Design Apps**: Preserves multi-format native pasteboard payloads for apps like Figma, Sketch, Adobe Illustrator (AICB / PDF), Affinity, and Office instead of flattening them to plain bitmaps.
  - **Region Memory & Safe Right-Click Cancel**: Press `,` / `.` while selecting to cycle through the last 5 capture regions (plus cached annotations when *Remember Recent Captures* is on); right-click cancels selection, color picking, or an empty annotation canvas without risking drawn annotations.
  - **Pin Click-Through & Launch Restore**: Press `⇧⌥⌘P` (`Ctrl+Alt+Shift+P` on Windows) to toggle click-through across all floating pins, and automatically restore unclosed pins when PastePlus restarts.
  - **One-Click Collection Markdown Export**: Export any favorite collection folder into a clean Markdown document paired with a local image assets folder.
  - **Two-Layer Themes, Frosted Glass & Custom Backdrop**: Mix 5 theme styles × palettes (with Follow System light/dark), universal `50%–100%` frosted glass / acrylic surface opacity, adjustable clothesline rail softness, and custom panel backdrop images (sliced cleanly inside cards and toolbar in Clothesline mode).

## FAQ & Troubleshooting

**1. Why does the auto-snap box jump around frequently inside browsers, Electron apps, or WebView2?**
**Element Snap Delay** defaults to **`0 ms`** (instant snapping), so moving across dense Accessibility / UI Automation trees inside browsers and Electron/WebView2 apps snaps immediately to inner DOM/UI elements. You can control it in three ways:
- Go to **Settings → Screenshot → Advanced Settings → Element Snap Delay** and raise it (range `0–1000 ms`, e.g. `160–300 ms`). Window/sub-window switches remain instant, while finer inner elements wait until your cursor pauses.
- **Scroll the mouse wheel** while hovering to step up/down and lock the snap hierarchy level (inner element → sub-window → full window → full screen).
- **Press and drag** directly anywhere to draw a custom marquee selection instead of clicking a snapped element.

**2. Why does macOS ask for Accessibility or Screen Recording permissions again after updates or source rebuilds?**
macOS TCC ties permissions to the binary's code signature:
- Official Developer ID notarized builds normally preserve grants across updates. If macOS System Settings still shows PastePlus checked while the app reports Not Granted after an overwrite update, open **System Settings → Privacy & Security** (Accessibility / Screen Recording), select **PastePlus**, click **`-`** to remove the stale entry, and re-add it (you can inspect live status in **Settings → Permissions**).
- When building from source, `--adhoc` creates a new signature on every rebuild. Sign with a local Keychain certificate (`Scripts/build-app.sh --self-signed "Your Local Cert"`) to preserve permissions across rebuilds.

**3. What are the privacy boundaries for OCR and Translation?**
- **OCR is 100% offline**: macOS uses Apple's on-device **VisionKit** (Live Text). Windows uses built-in **Windows OCR** by default, or optional offline **PP-OCRv6** models (`Tiny` / `Small` / `Medium`, SHA-256 verified on download for Windows x64) — zero cloud OCR calls.
- **Translation is strictly opt-in on explicit action**: macOS uses Apple's **System Translation** framework (macOS 15+). Windows supports user-configured **OpenAI-compatible HTTPS** endpoints (base URLs auto-complete `/chat/completions`, API keys stored in Windows Credential Manager) and explicitly permits local loopback HTTP (`http://localhost` / `127.0.0.1`) for **Ollama / LM Studio**. Text is **only sent when you explicitly click Translate** or trigger Direct Translate — never in the background.

**4. Where is my local data stored, and how do I back up or migrate it?**
- **macOS**: `~/Library/Application Support/PastePlus/` (automatically migrates data from legacy `~/Library/Application Support/ClipboardTodoMac/`).
- **Windows**: `%LOCALAPPDATA%\PastePlusData\` by default, or the custom path selected in the installer or **Settings → History & Storage**.
- **Backup & Migration**: Quit PastePlus and copy the entire data directory (SQLite database, images, QR codes, and capture snapshots; both platforms share the same 7-table SQLite schema).

**5. How does cross-device sync (Beta) work, and does anything go through a server?**
- **Still in testing**: both computers need a version with sync (macOS `0.28.0` or Windows `0.23.0` and later). Phones, iCloud and server relays are not supported yet.
- **Off by default, no PastePlus server**: nothing is sent until you add a device in **Settings → Sync**. After that, new copies go directly between your computers over the local network, or over Tailscale and similar tools when they are in different places (those may relay the traffic through their own servers, which see only ciphertext). Existing history isn't transferred. Everything is end-to-end encrypted, and no account is needed.
- **Sending older items**: lift a card in the history panel and your devices appear above it; drop the card on one to send it. You can also right-click and choose **Send to Device**, or bind a shortcut.
- **What is never sent automatically**: content marked confidential (such as from password managers) and anything copied while clipboard monitoring is paused. You can turn off sending and receiving separately.
- **Can't connect?** Allow **Local Network** access on macOS and the **firewall** prompt on Windows. Guest and office Wi-Fi often block devices from reaching each other; use Tailscale there.

## Build from Source

### macOS (macOS 14+, Xcode 16+ / Swift 6)

```bash
# Run core behavior tests
swift run PastePlusCoreBehaviorTests

# Build debug executable
swift build --product PastePlus

# Build an ad-hoc signed local .app bundle (no Developer ID required, official auto-updates disabled)
Scripts/build-app.sh --adhoc

# Or sign with your own Keychain self-signed Code Signing certificate (keeps macOS Accessibility & Screen Recording grants across rebuilds; official auto-updates disabled)
Scripts/build-app.sh --self-signed "Your Local Cert"

open dist/PastePlus.app
```

### Windows (Windows 10 19041+ / Windows 11, .NET 10 SDK)

```powershell
cd windows
dotnet test tests\PastePlus.Tests
dotnet run --project src\PastePlus.App
```

On macOS, you can run all Windows unit tests and compile-check the Windows solution:

```bash
bash windows/scripts/check-on-mac.sh
```

See [windows/README.md](windows/README.md) for Windows AOT publishing and architecture details.

## Support, Community & Commercial Licensing

PastePlus is developed and maintained independently by **Kairos**. Source code and official GitHub Releases are free under GPLv3 — if it helps your workflow, consider leaving a star, joining the discussion, or buying me a coffee.

- **Community & Feedback**: Join [GitHub Discussions](https://github.com/k7airos/PastePlus/discussions) for ideas, workflows, and Q&A, or open an issue on [GitHub Issues](https://github.com/k7airos/PastePlus/issues) *(for the Chinese WeChat user group, see [简体中文 README](README.zh-CN.md))*.
- **Support Development**: <a href="https://ko-fi.com/k0airos"><img src="https://img.shields.io/badge/Ko--fi-Support%20PastePlus-FF5E5B?logo=ko-fi&logoColor=white" alt="Support PastePlus on Ko-fi" /></a> <a href="https://ifdian.net/a/k7airos"><img src="https://img.shields.io/badge/Afdian-PayPal%20%2F%20Alipay%20%2F%20WeChat-946CE6" alt="Sponsor on Afdian (PayPal / Alipay / WeChat)" /></a>

> **Commercial Dual Licensing & Custom Native Development:** Need a **commercial license** (to embed or redistribute PastePlus in a closed-source product without GPLv3 obligations) or looking for **custom native macOS (Swift) / Windows (C# WinUI 3)** desktop engineering? Email **`ancient1@agent.qq.com`**.

<p align="center">
  <a href="https://pasteplus.akang.store/en"><img src="https://img.shields.io/badge/Website-pasteplus.akang.store-750EE4" alt="PastePlus Website" /></a>
  <a href="https://akang.store"><img src="https://img.shields.io/badge/More%20Projects-akang.store-111827" alt="akang.store" /></a>
  <a href="mailto:ancient1@agent.qq.com"><img src="https://img.shields.io/badge/Business-ancient1%40agent.qq.com-0078D4" alt="Business Email" /></a>
</p>

---

## License & Trademarks

- Licensed under the **GNU General Public License v3.0** with the **Microsoft Windows App SDK & WebView2 Section 7 Exception** — see [`LICENSE`](LICENSE) and [`LICENSE-EXCEPTION.md`](LICENSE-EXCEPTION.md).
- The **PastePlus** name, official icons, Bundle ID (`local.pasteplus`), and official update feeds are reserved under GPLv3 §7(e) — see [`TRADEMARK.md`](TRADEMARK.md).
- Third-party open-source notices are listed in [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).
- External contributions require agreeing to our CLA — see [`CONTRIBUTING.md`](CONTRIBUTING.md).
