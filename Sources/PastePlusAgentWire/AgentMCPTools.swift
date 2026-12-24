extension AgentMCPToolDescriptor {
    /// 对外提供的全部 MCP 工具。主程序直接返回这份清单；主程序没在运行时，命令行助手也用它应答。
    public static let globalTools: [AgentMCPToolDescriptor] = [
        AgentMCPToolDescriptor(
            name: "pasteplus_status",
            title: "PastePlus Status",
            description: "Check PastePlus daemon status, clipboard counts, and permission readiness.",
            inputSchema: .object(["type": .string("object"), "properties": .object([:])])
        ),
        AgentMCPToolDescriptor(
            name: "clipboard_search",
            title: "Search Clipboard",
            description: "Search clipboard text, URLs, files, and offline image OCR text.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object(["type": .string("string")]),
                    "kind": .object(["type": .string("string")]),
                    "favorites": .object(["type": .string("boolean")]),
                    "redact": .object(["type": .string("boolean")]),
                    "limit": .object(["type": .string("integer")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "clipboard_get",
            title: "Get Clipboard Record",
            description: "Fetch full metadata and text/OCR content for a clipboard record by UUID.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object(["id": .object(["type": .string("string")])]),
                "required": .array([.string("id")])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "clipboard_write",
            title: "Write Clipboard",
            description: "Write text or a local file path to the macOS pasteboard (optionally tagging a collection).",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "text": .object(["type": .string("string")]),
                    "file": .object(["type": .string("string")]),
                    "group": .object(["type": .string("string")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "groups_list",
            title: "List Favorite Groups",
            description: "List PastePlus favorite collections and item counts.",
            inputSchema: .object(["type": .string("object"), "properties": .object([:])])
        ),
        AgentMCPToolDescriptor(
            name: "windows_list",
            title: "List Windows",
            description: "List capturable desktop windows with window IDs, app owners, titles, and bounds.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "app": .object(["type": .string("string")]),
                    "all": .object(["type": .string("boolean")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "capture_window",
            title: "Capture Window",
            description: "Capture a specific window by windowID or app name, optionally capturing occluded windows cleanly.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "windowID": .object(["type": .string("integer")]),
                    "app": .object(["type": .string("string")]),
                    "title": .object(["type": .string("string")]),
                    "occluded": .object(["type": .string("boolean")]),
                    "styled": .object(["type": .string("boolean")]),
                    "outputPath": .object(["type": .string("string")])
                ])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "capture_region",
            title: "Capture Screen Region",
            description: "Capture a screen coordinate rectangle into a PNG file.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "rect": .object(["type": .string("object")]),
                    "styled": .object(["type": .string("boolean")]),
                    "outputPath": .object(["type": .string("string")])
                ]),
                "required": .array([.string("rect")])
            ])
        ),
        AgentMCPToolDescriptor(
            name: "image_annotate",
            title: "Annotate Image",
            description: "Add step badges, highlight boxes, privacy redactions, or arrows using OCR text anchors or pixel coordinates.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "inputPath": .object(["type": .string("string")]),
                    "annotations": .object(["type": .string("array")]),
                    "styled": .object(["type": .string("boolean")]),
                    "outputPath": .object(["type": .string("string")])
                ]),
                "required": .array([.string("inputPath"), .string("annotations")])
            ])
        )
    ]
}
