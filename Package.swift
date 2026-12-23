// swift-tools-version: 6.0

import PackageDescription

/// 自调试工具（本地控制通道、演示数据、自截图、pasteplus-cli）只编进调试构建：
/// `swift build` 默认的 debug 配置会带上，`Scripts/build-app.sh --debug-tools` 显式传入；
/// 正式发行用的 release 配置不定义它，相关代码不会进入正式包。
let debugToolsSettings: [SwiftSetting] = [
    .define("PASTEPLUS_DEBUG_TOOLS", .when(configuration: .debug))
]

let package = Package(
    name: "PastePlus",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        // Product name is the on-disk executable (CFBundleExecutable).
        .executable(name: "PastePlus", targets: ["PastePlus"]),
        .executable(name: "pasteplus", targets: ["PastePlusAgentHelper"]),
        .executable(name: "pasteplus-cli", targets: ["PastePlusCLI"]),
        .executable(name: "PastePlusCoreBehaviorTests", targets: ["PastePlusCoreBehaviorTests"]),
        .library(name: "PastePlusCore", targets: ["PastePlusCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.9.6")
    ],
    targets: [
        .target(
            name: "PastePlusAgentWire"
        ),
        .target(
            name: "PastePlusCore",
            dependencies: ["PastePlusAgentWire"],
            swiftSettings: debugToolsSettings
        ),
        .target(
            name: "PastePlusSync"
        ),
        .executableTarget(
            name: "PastePlus",
            dependencies: [
                "PastePlusCore",
                "PastePlusAgentWire",
                "PastePlusSync",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            exclude: [
                "Resources/LucideIcons"
            ],
            resources: [
                .copy("Resources/LucideIcons.dat")
            ],
            swiftSettings: debugToolsSettings,
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@loader_path/../Frameworks"
                ])
            ]
        ),
        .executableTarget(
            name: "PastePlusAgentHelper",
            dependencies: ["PastePlusAgentWire"]
        ),
        .executableTarget(
            name: "PastePlusCoreBehaviorTests",
            dependencies: ["PastePlusCore", "PastePlusAgentWire", "PastePlusSync"],
            resources: [
                .copy("Fixtures")
            ],
            swiftSettings: debugToolsSettings
        ),
        .executableTarget(
            name: "PastePlusCLI",
            dependencies: ["PastePlusCore"],
            swiftSettings: debugToolsSettings
        )
    ]
)
