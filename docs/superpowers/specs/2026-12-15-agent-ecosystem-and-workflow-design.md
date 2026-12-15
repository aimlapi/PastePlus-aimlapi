# PastePlus Extensible AI Agent Ecosystem & Workflow Suite Design

**Date:** 2026-12-15  
**Scope:** Cross-Platform Core (`PastePlusCore` / `PastePlus.Core`) + Native macOS (`PastePlus`) + Native Windows (`PastePlus.App`)  
**License:** GPLv3 + Commercial Dual License (100% original PastePlus engineering)

---

## 1. Design Goals & Product Positioning

PastePlus keeps its core identity as a lightweight, offline-first, dual-platform native clipboard & screenshot workspace (Clothesline / Cards / Cursor panels, favorite collections, occluded lower-window capture, raw design-app pasteboard preservation, and unified 7-table SQLite schema).

To evolve PastePlus for AI-assisted desktop workflows without bloating the app or breaking cross-platform parity, this architecture introduces:

1. **Zero-Friction Clipboard Intelligence (Wave 1)**
   - Offline background image OCR indexing stored in `clipboard_records` (`schemaVersion = 3`), searchable through existing `FuzzySearch` / `SearchText` without altering `ClipboardHistoryBudget` text accounting.
   - Deterministic developer text cleaners (tracking URL parameter stripping, secret redaction, Unix/ISO timestamp conversion, JSON pretty/minify, OCR soft-line-wrap joining).
   - Sequential Paste Queue (`FIFO` / `LIFO`) operating over multi-selected records or favorite collections.

2. **Extensible 3-Layer AI Agent Architecture (Wave 2)**
   - **Layer 1 — Declarative Registry (`AgentRegistry`)**: Data-driven `AgentDescriptor` definitions (desktop apps, CLI agents, custom user entries) with `AgentCapabilities` option sets and `AgentPathReferenceStyle` formatting. Adding new agents requires configuration data only.
   - **Layer 2 — Multi-Transport Connectors (`AgentTransport`)**:
     - *Outbound Workspace Delivery*: Downscales images to a configurable max pixel edge (`1600px` default), writes to pasteboard with history-ignore policy, activates the target AI app, and triggers event-driven paste; or copies formatted `@path` CLI references. Also exposed as a `QuickAction` slot.
     - *Inbound Production CLI & MCP Server (`pasteplus` / `pasteplus mcp`)*: Pure-Foundation wire library (`PastePlusAgentWire`) + lightweight helper executable (`Contents/Helpers/pasteplus`) communicating over a mode-`0600` Unix Domain Socket (`getpeereid` UID check + caller approval dialog or ephemeral 256-bit single-run token). Physically isolated from `PASTEPLUS_DEBUG_TOOLS` self-test markers.
     - *Pluggable Model & Headless CLI Runners (`AgentPromptRunner`)*: Unified execution abstraction supporting OpenAI/Anthropic-compatible HTTPS endpoints (plus local loopback `127.0.0.1` / `localhost` auto-discovery for Ollama / LM Studio) with automatic function-calling-to-JSON-plan fallback, alongside modular `AgentCLILaunchAdapter` runners that invoke user-installed CLI agents with an ephemeral `pasteplus mcp` server.
   - **Layer 3 — Pluggable Action Surfaces (`AgentActionSurface`)**: Any PastePlus UI surface (starting with the screenshot annotation canvas `⌘K` assistant) exposes typed JSON-schema tools, resolves `targetText` anchors against local Vision OCR boxes, and wraps each prompt turn into a single atomic `undoStack` transaction.

3. **Focused Capture Framing, Local Privacy & Smart OCR (Wave 3)**
   - Opt-in screenshot framing presets (`ScreenshotBackdropPreset` including perimeter-sampled `.autoDominant`, and `ScreenshotWindowChrome`) plus one-click offline chat privacy redaction (face/avatar band + adjacent nickname heuristics, excluding timestamps and message bodies).
   - Coordinate-based structured OCR reconstruction (`StructuredOCRFormatter`) for TSV/Markdown/CSV tables and line-number-stripped code blocks.
   - Unified macOS custom translation endpoints and in-place translated image overlay rendering.

4. **Collage Smart Long-Image Pager & Dual-Platform Parity (Wave 4)**
   - Horizontal row-luminance-energy valley detector (`LongImagePagePlanner`) embedded in the Collage workspace for zero-line-break paging of long captures.
   - Synchronized Windows `PastePlus.Core` models/tests and `PastePlus.App` WinUI 3 Native AOT parity integrations.

---

## 2. Cross-Platform Invariants

- **7-Table SQLite Schema (`schemaVersion = 3`)**: Preserves the exact 7 tables (`clipboard_records`, `clipboard_groups`, `clipboard_group_members`, `todos`, `qr_codes`, `settings`, `metadata`) across macOS and Windows by adding `ocr_text TEXT` and `ocr_indexed_at REAL` columns to `clipboard_records`.
- **Settings JSON Backward Compatibility (`schemaVersion = 1`)**: All new fields decode via `decodeIfPresent` / null-safe fallbacks so older builds and cross-platform backups never fail.
- **Native AOT & Release Purity**: All Windows Core code remains 100% reflection-free; all macOS Release binaries remain 100% free of `PASTEPLUS_DEBUG_TOOLS` test harnesses.
