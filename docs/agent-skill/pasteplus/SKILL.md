---
name: pasteplus
description: Query PastePlus clipboard history and offline OCR text, copy items, capture desktop windows (including occluded lower windows) or screen regions, and annotate screenshots via OCR text anchors using the pasteplus CLI or pasteplus mcp server.
---

# PastePlus Agent Skill

Use the `pasteplus` CLI (bundled at `PastePlus.app/Contents/Helpers/pasteplus`, or symlinked onto `$PATH`) or its stdio MCP server (`pasteplus mcp`) when you need desktop context from PastePlus on macOS:

- Finding recent snippets, links, images, files, or text inside copied screenshots via offline OCR.
- Putting generated text or local files onto the clipboard (optionally into a PastePlus group).
- Capturing a specific application window—even when covered by other windows (`--occluded`)—or a screen coordinate rectangle.
- Adding numbered callout steps, highlight boxes, privacy redactions, or arrows to a screenshot using OCR text anchors.

## Setup & Connection Modes

### 1. CLI Mode (`pasteplus ...`)
- Pass `--json` on any command for machine-readable output.
- If PastePlus is not running, the CLI automatically launches `PastePlus.app` in the background (`--launched-by-cli`) and waits up to 5 seconds (`--launch-timeout`). Pass `--no-launch` to fail fast instead.
- Check connectivity first when needed:
  ```bash
  pasteplus status --json
  ```

### 2. MCP Server Mode (`pasteplus mcp`)
Register `pasteplus mcp` as a stdio MCP server in your agent host (JSON-RPC 2.0 over newline-delimited stdio; supports MCP versions `2025-11-25`, `2025-06-18`, `2025-03-26`, `2024-11-05`):
```json
{
  "mcpServers": {
    "pasteplus": {
      "command": "pasteplus",
      "args": ["mcp"]
    }
  }
}
```
If launching an agent session with an ephemeral single-run token, pass `PASTEPLUS_AGENT_TOKEN` (or `--token <token>`). Custom socket paths can be set via `PASTEPLUS_AGENT_SOCKET` (or `--socket <path>`).

---

## Core Workflows

### Search Clipboard History & OCR Text
Search both plain text and background-indexed OCR text from copied images:
```bash
# Search recent records matching a query (includes image OCR matches)
pasteplus clipboard search "ECONNREFUSED" --limit 10 --json

# Filter by kind (all | text | link | image | file) or favorites, with secret redaction
pasteplus clipboard search --kind image --favorites --redact --json

# Fetch full text, OCR text, and image path for a specific record ID
pasteplus clipboard get <record-id> --json

# List favorite groups and push new text or a file to the clipboard
pasteplus groups list --json
pasteplus clipboard copy --text "https://example.com" --group "Links" --json
pasteplus clipboard copy --file ./build/report.png --json
```

### List & Capture Windows (Including Occluded Lower Windows)
Inspect available windows and capture one cleanly without bringing it to the front:
```bash
# List visible windows (add --all to include minimized/off-screen windows)
pasteplus windows list --app "Safari" --json

# Capture an occluded lower window by window ID or app + title substring
pasteplus capture window --app "Xcode" --title "Build" --occluded --styled -o /tmp/xcode.png --json
pasteplus capture window --id 12345 --occluded -o /tmp/win.png --json

# Capture a specific screen region (x,y,width,height)
pasteplus capture region --rect 100,120,800,600 --styled -o /tmp/region.png --json
```

### Annotate Screenshots via OCR Text Anchors
Target UI labels or text directly via local Vision OCR—no manual pixel guessing required for steps, boxes, or redactions:
```bash
pasteplus annotate /tmp/window.png \
  --step "1@Sign In" \
  --box "API Key" \
  --redact "sk-live-" \
  --arrow "120,240,360,240" \
  --styled \
  -o /tmp/annotated.png --json
```
- `--step "<N>@<Text>"` (repeatable): Places a numbered badge anchored to the OCR box matching `<Text>`.
- `--box "<Text>"` (repeatable): Draws a highlight rectangle around the OCR match for `<Text>`.
- `--redact "<Text>"` (repeatable): Blurs/redacts the OCR match for `<Text>`.
- `--arrow "x1,y1,x2,y2"` (repeatable): Draws an arrow in image pixel coordinates.
- `--styled`: Applies PastePlus screenshot framing/backdrop styling to the exported PNG.
