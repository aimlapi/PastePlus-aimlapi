#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -f "$ROOT_DIR/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  . "$ROOT_DIR/.env"
  set +a
fi
# 默认构建正式包；`--debug-tools` 构建自调试版 PastePlus Debug.app：独立 Bundle ID、
# 独立数据目录、不接自动更新，带本地控制通道和 pasteplus-cli。两者用不同的构建目录，互不污染。
# `--adhoc` 用于社区无证书本地自编：使用 ad-hoc 签名（`--sign -`）且不注入官方 Sparkle 更新源。
# `--self-signed <identity>` 用于开发者用钥匙串自建代码签名证书（或自定义本地证书）签名，
# 不要求 Apple 证书链、不走在线时间戳、不注入官方 Sparkle 更新源，重编后可保留系统权限授权。
DEBUG_TOOLS=0
ADHOC=0
SELF_SIGNED_IDENTITY=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug-tools)
            DEBUG_TOOLS=1
            shift
            ;;
        --adhoc)
            ADHOC=1
            shift
            ;;
        --self-signed)
            if [[ $# -lt 2 || -z "${2:-}" ]]; then
                echo "--self-signed requires a certificate identity name." >&2
                exit 1
            fi
            SELF_SIGNED_IDENTITY="$2"
            shift 2
            ;;
        --self-signed=*)
            SELF_SIGNED_IDENTITY="${1#--self-signed=}"
            if [[ -z "$SELF_SIGNED_IDENTITY" ]]; then
                echo "--self-signed requires a certificate identity name." >&2
                exit 1
            fi
            shift
            ;;
        -h|--help)
            echo "Usage: Scripts/build-app.sh [--debug-tools] [--adhoc | --self-signed <identity>]"
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [[ "$ADHOC" == 1 && -n "$SELF_SIGNED_IDENTITY" ]]; then
    echo "Cannot combine --adhoc and --self-signed." >&2
    exit 1
fi

PRODUCT_NAME="PastePlus"
# 体积优先的编译参数，只影响打包，不影响日常 `swift build`；主程序约小三成：
# - `-Osize`：少展开、多复用。实测会变慢的逐像素函数在源码里用 `@_optimize(speed)` 单独保持速度优先。
# - `-enable-single-module-llvm-emission`：整个模块合成一份机器码（默认每个源文件一份），
#   重复片段才能跨文件合并。
# - `-internalize-at-link`：PastePlusCore 的 public 符号只给本应用用，没用到的由链接器剔除。
SWIFT_SIZE_ARGS=(
    -Xswiftc -Osize
    -Xswiftc -Xfrontend -Xswiftc -enable-single-module-llvm-emission
    -Xswiftc -Xfrontend -Xswiftc -internalize-at-link
)
if [[ "$DEBUG_TOOLS" == 1 ]]; then
    APP_NAME="PastePlus Debug"
    BUNDLE_IDENTIFIER="local.pasteplus.debug"
    SCRATCH_DIR="$ROOT_DIR/.build/debug-tools"
    SWIFT_BUILD_ARGS=(-c release --scratch-path "$SCRATCH_DIR" "${SWIFT_SIZE_ARGS[@]}" -Xswiftc -DPASTEPLUS_DEBUG_TOOLS)
else
    APP_NAME="PastePlus"
    BUNDLE_IDENTIFIER="local.pasteplus"
    SCRATCH_DIR="$ROOT_DIR/.build"
    # 独立 App 无需向外导出 PastePlusCore 等静态库符号，收敛导出表（约省 252 KB 未压缩 / 116 KB 压缩）。
    SWIFT_BUILD_ARGS=(-c release "${SWIFT_SIZE_ARGS[@]}" -Xlinker -exported_symbol -Xlinker _main)
fi
# 透传额外的 SwiftPM 参数，用于构建 universal 包
# （`.github/workflows/macos-universal.yml` 传 `--arch arm64 --arch x86_64`）。
# 不设这个变量时，参数与原来完全一致，行为不变。
#
# 多架构构建时 SwiftPM 6.2 会把 `-Xlinker` 的值直接交给 clang，于是
# `-exported_symbol` / `_main` 变成非法参数，链接直接失败：
#   clang: error: unknown argument: '-exported_symbol'
#   clang: error: no such file or directory: '_main'
# 这一对只用于收敛导出表（约省 252 KB 未压缩 / 116 KB 压缩），所以多架构构建时丢掉。
if [[ -n "${PASTEPLUS_SWIFT_ARGS:-}" ]]; then
    read -r -a EXTRA_SWIFT_ARGS <<< "$PASTEPLUS_SWIFT_ARGS"
    ARCH_COUNT=0
    for ARG in "${EXTRA_SWIFT_ARGS[@]}"; do
        if [[ "$ARG" == "--arch" || "$ARG" == --arch=* ]]; then
            ARCH_COUNT=$((ARCH_COUNT + 1))
        fi
    done
    if [[ "$ARCH_COUNT" -ge 2 ]]; then
        FILTERED_SWIFT_ARGS=()
        IDX=0
        while [[ "$IDX" -lt "${#SWIFT_BUILD_ARGS[@]}" ]]; do
            if [[ "$((IDX + 3))" -lt "${#SWIFT_BUILD_ARGS[@]}" \
                && "${SWIFT_BUILD_ARGS[$IDX]}" == "-Xlinker" \
                && "${SWIFT_BUILD_ARGS[$((IDX + 1))]}" == "-exported_symbol" \
                && "${SWIFT_BUILD_ARGS[$((IDX + 2))]}" == "-Xlinker" \
                && "${SWIFT_BUILD_ARGS[$((IDX + 3))]}" == "_main" ]]; then
                IDX=$((IDX + 4))
                continue
            fi
            FILTERED_SWIFT_ARGS+=("${SWIFT_BUILD_ARGS[$IDX]}")
            IDX=$((IDX + 1))
        done
        SWIFT_BUILD_ARGS=("${FILTERED_SWIFT_ARGS[@]}" "${EXTRA_SWIFT_ARGS[@]}")
    else
        SWIFT_BUILD_ARGS+=("${EXTRA_SWIFT_ARGS[@]}")
    fi
fi
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
BUILD_NUMBER="$(tr -d '[:space:]' < "$ROOT_DIR/BUILD_NUMBER")"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
SOURCE_RESOURCES_DIR="$ROOT_DIR/Resources"
ENTITLEMENTS="$ROOT_DIR/Config/entitlements.plist"
UPDATE_FEED_URL="${PASTEPLUS_UPDATE_FEED_URL:-https://akang.store/pasteplus/updates/appcast.xml}"
UPDATE_PUBLIC_ED_KEY="${PASTEPLUS_UPDATE_PUBLIC_ED_KEY:-aRX+ER1/JJK7/fEFgRdQq1ON2u/pqa2LS/OJ7WXZNTE=}"

# 正式构建的发行证书由维护者在 .env 的 PASTEPLUS_SIGNING_IDENTITY 指定，
# 未配置或钥匙串里没有时在编译前退出，禁止隐式降级为其他身份；
# 仅显式传入 `--adhoc` 或 `--self-signed <identity>` 时允许社区本地签名。
SIGNING_IDENTITY="${PASTEPLUS_SIGNING_IDENTITY:-}"
if [[ "$ADHOC" == 1 ]]; then
    :
elif [[ -n "$SELF_SIGNED_IDENTITY" ]]; then
    if ! security find-identity -p codesigning | grep -F "\"$SELF_SIGNED_IDENTITY\"" >/dev/null; then
        echo "Missing local code-signing certificate in Keychain: $SELF_SIGNED_IDENTITY" >&2
        echo "Create a Code Signing certificate in Keychain Access (Certificate Assistant -> Create a Certificate), or pass --adhoc." >&2
        exit 1
    fi
    if ! security find-identity -v -p codesigning | grep -F "\"$SELF_SIGNED_IDENTITY\"" >/dev/null; then
        echo "Note: \"$SELF_SIGNED_IDENTITY\" is not marked trusted yet; set Trust -> Code Signing -> Always Trust in Keychain Access so macOS keeps Accessibility/Screen Recording permissions across rebuilds." >&2
    fi
else
    if [[ -z "$SIGNING_IDENTITY" ]]; then
        echo "PASTEPLUS_SIGNING_IDENTITY is not set (e.g. \"Developer ID Application: Your Name (TEAMID)\" in .env)." >&2
        echo "Hint: pass --adhoc or --self-signed \"<CertName>\" for a local build without official auto-updates." >&2
        exit 1
    fi
    if ! security find-identity -v -p codesigning | grep -F "\"$SIGNING_IDENTITY\"" >/dev/null; then
        echo "Missing required signing certificate: $SIGNING_IDENTITY" >&2
        echo "Hint: pass --adhoc or --self-signed \"<CertName>\" for a local build without official auto-updates." >&2
        exit 1
    fi
fi

cd "$ROOT_DIR"
swift "$ROOT_DIR/Scripts/pack-lucide-icons.swift" >/dev/null
swift build "${SWIFT_BUILD_ARGS[@]}" --product "$PRODUCT_NAME"
BIN_PATH="$(swift build "${SWIFT_BUILD_ARGS[@]}" --show-bin-path)"
swift "$ROOT_DIR/Scripts/generate-app-icon.swift"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$FRAMEWORKS_DIR" "$HELPERS_DIR"
cp "$BIN_PATH/$PRODUCT_NAME" "$MACOS_DIR/$PRODUCT_NAME"
# 自调试代码（控制通道、演示数据、自截图）只能出现在调试版：正式包里查到就中止，调试版里查不到也中止。
DEBUG_TOOLS_MARKERS='LocalControlServer|ControlPlaneRouter|SelfCaptureEngine|DemoSeedBuilder|PASTEPLUS_CONTROL_PLANE'
# grep -c 读完全部输入，避免 grep -q 提前退出让 strings 收到 SIGPIPE、在 pipefail 下误判。
DEBUG_TOOLS_HITS="$(strings -a "$MACOS_DIR/$PRODUCT_NAME" | grep -Ec "$DEBUG_TOOLS_MARKERS" || true)"
if [[ "$DEBUG_TOOLS_HITS" -gt 0 ]]; then
    if [[ "$DEBUG_TOOLS" != 1 ]]; then
        echo "Release binary unexpectedly contains self-debug tools; refusing to package." >&2
        exit 1
    fi
elif [[ "$DEBUG_TOOLS" == 1 ]]; then
    echo "Debug-tools binary is missing the self-debug tools; check the PASTEPLUS_DEBUG_TOOLS build flag." >&2
    exit 1
fi
# 签名前移除 SwiftPM 注入的工具链搜索路径，避免发行包依赖构建机的 Xcode。
while IFS= read -r toolchain_rpath; do
    xcrun install_name_tool -delete_rpath "$toolchain_rpath" "$MACOS_DIR/$PRODUCT_NAME"
done < <(
    otool -l "$MACOS_DIR/$PRODUCT_NAME" | awk '
        $1 == "cmd" && $2 == "LC_RPATH" {
            getline; getline
            sub(/^[ \t]*path /, "")
            sub(/ \(offset [0-9]+\)$/, "")
            if ($0 ~ /\.xctoolchain\//) print
        }
    ' | sort -u
)
# 正式包先归档独立 .dSYM 以便崩溃符号化，再剥离 N_STAB 调试映射（含本机路径）与非动态符号。
# 必须在 DEBUG_TOOLS_MARKERS 检查之后执行，且调试版保留符号方便本地排障。
if [[ "$DEBUG_TOOLS" != 1 ]]; then
    DSYM_OUT="$DIST_DIR/$APP_NAME.dSYM"
    rm -rf "$DSYM_OUT"
    if [[ -d "$BIN_PATH/$PRODUCT_NAME.dSYM" ]]; then
        ditto "$BIN_PATH/$PRODUCT_NAME.dSYM" "$DSYM_OUT"
    else
        xcrun dsymutil "$MACOS_DIR/$PRODUCT_NAME" -o "$DSYM_OUT"
    fi
    xcrun strip "$MACOS_DIR/$PRODUCT_NAME"
fi
cp "$SOURCE_RESOURCES_DIR/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
SPARKLE_FRAMEWORK="$(find "$SCRATCH_DIR/artifacts/sparkle/Sparkle/Sparkle.xcframework" -type d -name Sparkle.framework -print -quit)"
if [[ -z "$SPARKLE_FRAMEWORK" || ! -d "$SPARKLE_FRAMEWORK" ]]; then
    echo "Missing Sparkle.framework; run swift package resolve first." >&2
    exit 1
fi
SPARKLE_DEST="$FRAMEWORKS_DIR/Sparkle.framework"
ditto "$SPARKLE_FRAMEWORK" "$SPARKLE_DEST"
# 按主程序架构瘦身 Sparkle（如 arm64-only 发行时去掉 x86_64 切片），避免社区在 Intel/Universal 环境下误裁。
APP_ARCHS="$(lipo -archs "$MACOS_DIR/$PRODUCT_NAME")"
if [[ "$APP_ARCHS" != *" "* ]]; then
    for sparkle_bin in \
        "$SPARKLE_DEST/Versions/B/Sparkle" \
        "$SPARKLE_DEST/Versions/B/Autoupdate" \
        "$SPARKLE_DEST/Versions/B/Updater.app/Contents/MacOS/Updater"; do
        if [[ -f "$sparkle_bin" ]] && lipo -archs "$sparkle_bin" | grep -Fw "$APP_ARCHS" >/dev/null; then
            if [[ "$(lipo -archs "$sparkle_bin")" == *" "* ]]; then
                lipo -thin "$APP_ARCHS" "$sparkle_bin" -output "${sparkle_bin}.thin"
                mv "${sparkle_bin}.thin" "$sparkle_bin"
            fi
        fi
    done
fi
# 移除运行期不需要的编译期头文件/模块定义，以及非沙盒应用未启用的 Sparkle XPCServices（并清理顶层符号链接）。
rm -rf \
    "$SPARKLE_DEST/Headers" "$SPARKLE_DEST/Versions/B/Headers" \
    "$SPARKLE_DEST/PrivateHeaders" "$SPARKLE_DEST/Versions/B/PrivateHeaders" \
    "$SPARKLE_DEST/Modules" "$SPARKLE_DEST/Versions/B/Modules" \
    "$SPARKLE_DEST/XPCServices" "$SPARKLE_DEST/Versions/B/XPCServices"
# 仅保留应用声明支持的语言资源（Base / en / zh_CN / zh-Hans / zh_TW / zh_HK / zh-Hant），并移除 macOS < 11 的旧版 Sparkle nib（App 最低要求 macOS 14）。
while IFS= read -r lproj_dir; do
    case "$(basename "$lproj_dir")" in
        Base.lproj|en.lproj|zh_CN.lproj|zh-Hans.lproj|zh_TW.lproj|zh_HK.lproj|zh-Hant.lproj) ;;
        *) rm -rf "$lproj_dir" ;;
    esac
done < <(find "$SPARKLE_DEST" -type d -name '*.lproj')
rm -f "$SPARKLE_DEST/Versions/B/Resources/SUUpdatePermissionPrompt.nib/keyedobjects-101300.nib"
# 打包并校验全部自托管 Lucide 图标至单一压缩资源 LucideIcons.dat，避免 78 个小文件在 APFS 上的簇浪费。
LUCIDE_PACK="$ROOT_DIR/Sources/PastePlus/Resources/LucideIcons.dat"
if [[ ! -f "$LUCIDE_PACK" ]]; then
    echo "Missing packed Lucide icons file: $LUCIDE_PACK" >&2
    exit 1
fi
install -m 644 "$LUCIDE_PACK" "$RESOURCES_DIR/LucideIcons.dat"
install -m 644 "$SOURCE_RESOURCES_DIR/Lucide-LICENSE" "$RESOURCES_DIR/Lucide-LICENSE"
if [[ -f "$SOURCE_RESOURCES_DIR/MenuBarIconTemplate.png" ]]; then
    cp "$SOURCE_RESOURCES_DIR/MenuBarIconTemplate.png" "$RESOURCES_DIR/MenuBarIconTemplate.png"
fi
for lproj in "$SOURCE_RESOURCES_DIR"/*.lproj; do
    if [[ -d "$lproj" ]]; then
        ditto "$lproj" "$RESOURCES_DIR/$(basename "$lproj")"
    fi
done

# 调试版、`--adhoc` 与 `--self-signed` 社区构建不写官方更新源：Sparkle 未配置就不会检查更新，避免把自己“更新”成官方正式版。
UPDATE_PLIST_KEYS=""
if [[ "$DEBUG_TOOLS" != 1 && "$ADHOC" != 1 && -z "$SELF_SIGNED_IDENTITY" ]]; then
    UPDATE_PLIST_KEYS="    <key>SUFeedURL</key>
    <string>$UPDATE_FEED_URL</string>
    <key>SUPublicEDKey</key>
    <string>$UPDATE_PUBLIC_ED_KEY</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
    <key>SUScheduledCheckInterval</key>
    <integer>3600</integer>"
fi

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>$PRODUCT_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_IDENTIFIER</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <!-- 声明简繁中文与英文支持，让系统弹窗、Sparkle 与标准面板随语言切换。 -->
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
        <string>zh-Hant</string>
    </array>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>PastePlus needs Screen Recording permission to capture your screen for screenshots, annotations, and screen recording.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>PastePlus needs Microphone permission to record your voice alongside screen recordings.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>PastePlus uses the local network to find your other devices and sync the clipboard directly with them.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_pasteplus-sync._tcp</string>
    </array>
$UPDATE_PLIST_KEYS
</dict>
</plist>
PLIST

swift build "${SWIFT_BUILD_ARGS[@]}" --product pasteplus
cp "$BIN_PATH/pasteplus" "$HELPERS_DIR/pasteplus"
AGENT_DEBUG_HITS="$(strings -a "$HELPERS_DIR/pasteplus" | grep -Ec "$DEBUG_TOOLS_MARKERS" || true)"
if [[ "$AGENT_DEBUG_HITS" -gt 0 && "$DEBUG_TOOLS" != 1 ]]; then
    echo "Release pasteplus helper unexpectedly contains self-debug tools; refusing to package." >&2
    exit 1
fi
while IFS= read -r toolchain_rpath; do
    xcrun install_name_tool -delete_rpath "$toolchain_rpath" "$HELPERS_DIR/pasteplus"
done < <(
    otool -l "$HELPERS_DIR/pasteplus" | awk '
        $1 == "cmd" && $2 == "LC_RPATH" {
            getline; getline
            sub(/^[ \t]*path /, "")
            sub(/ \(offset [0-9]+\)$/, "")
            if ($0 ~ /\.xctoolchain\//) print
        }
    ' | sort -u
)
if [[ "$DEBUG_TOOLS" != 1 ]]; then
    xcrun strip "$HELPERS_DIR/pasteplus"
fi

if [[ "$ADHOC" == 1 ]]; then
    echo "==> Code signing ad-hoc (community local build, official update feed disabled)"
    SIGN_ARGS=(--force --deep --sign -)
    if [[ -f "$ENTITLEMENTS" ]]; then
        SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
    fi
    FRAMEWORK_SIGN_ARGS=(--force --deep --sign -)
    codesign "${FRAMEWORK_SIGN_ARGS[@]}" "$FRAMEWORKS_DIR/Sparkle.framework"
    codesign --force --sign - "$HELPERS_DIR/pasteplus"
    codesign "${SIGN_ARGS[@]}" "$APP_DIR"
    codesign --verify --deep --strict "$APP_DIR"
elif [[ -n "$SELF_SIGNED_IDENTITY" ]]; then
    echo "==> Code signing with local/self-signed identity: $SELF_SIGNED_IDENTITY (official update feed disabled)"
    SIGN_ARGS=(--force --deep --sign "$SELF_SIGNED_IDENTITY" --timestamp=none)
    if [[ -f "$ENTITLEMENTS" ]]; then
        SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
    fi
    FRAMEWORK_SIGN_ARGS=(--force --deep --sign "$SELF_SIGNED_IDENTITY" --timestamp=none)
    codesign "${FRAMEWORK_SIGN_ARGS[@]}" "$FRAMEWORKS_DIR/Sparkle.framework"
    codesign --force --sign "$SELF_SIGNED_IDENTITY" --timestamp=none "$HELPERS_DIR/pasteplus"
    codesign "${SIGN_ARGS[@]}" "$APP_DIR"
    codesign --verify --deep --strict "$APP_DIR"
    if ! codesign -dvv "$APP_DIR" 2>&1 | grep -Fx "Authority=$SELF_SIGNED_IDENTITY" >/dev/null; then
        echo "Signed bundle authority did not match expected identity: $SELF_SIGNED_IDENTITY" >&2
        exit 1
    fi
else
    echo "==> Code signing with identity: $SIGNING_IDENTITY (Hardened Runtime + Timestamp)"
    SIGN_ARGS=(--force --deep --sign "$SIGNING_IDENTITY" --options runtime --timestamp)
    if [[ -f "$ENTITLEMENTS" ]]; then
        SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
    fi
    FRAMEWORK_SIGN_ARGS=(--force --deep --sign "$SIGNING_IDENTITY" --options runtime --timestamp)
    codesign "${FRAMEWORK_SIGN_ARGS[@]}" "$FRAMEWORKS_DIR/Sparkle.framework"
    codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp "$HELPERS_DIR/pasteplus"
    codesign "${SIGN_ARGS[@]}" "$APP_DIR"
    # 验证实际产物的 Apple 证书链及指定身份。
    codesign --verify --deep --strict \
        --test-requirement="=anchor apple generic and certificate leaf[subject.CN] = \"$SIGNING_IDENTITY\"" \
        "$APP_DIR"
fi

if [[ "$DEBUG_TOOLS" == 1 ]]; then
    swift build "${SWIFT_BUILD_ARGS[@]}" --product pasteplus-cli
    cp "$BIN_PATH/pasteplus-cli" "$DIST_DIR/pasteplus-cli"
    echo "$DIST_DIR/pasteplus-cli"
fi

echo "$APP_DIR"
