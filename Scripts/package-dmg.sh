#!/usr/bin/env bash
# Build a drag-to-Applications DMG from dist/PastePlus.app.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="PastePlus"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME.app"

if [[ -f "$ROOT_DIR/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  . "$ROOT_DIR/.env"
  set +a
fi

if [[ ! -d "$APP_DIR" ]]; then
  echo "Missing $APP_DIR — run Scripts/build-app.sh first." >&2
  exit 1
fi

# 使用 .env 指定的发行证书，并拒绝打包使用其他身份签名的 App。
SIGNING_IDENTITY="${PASTEPLUS_SIGNING_IDENTITY:-}"
if [[ -z "$SIGNING_IDENTITY" ]]; then
  echo "PASTEPLUS_SIGNING_IDENTITY is not set; add your Developer ID Application identity to .env." >&2
  exit 1
fi
if ! security find-identity -v -p codesigning | grep -F "\"$SIGNING_IDENTITY\"" >/dev/null; then
  echo "Missing required signing certificate: $SIGNING_IDENTITY" >&2
  exit 1
fi
codesign --verify --deep --strict \
  --test-requirement="=anchor apple generic and certificate leaf[subject.CN] = \"$SIGNING_IDENTITY\"" \
  "$APP_DIR"

VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
BUILD_NUMBER="$(tr -d '[:space:]' < "$ROOT_DIR/BUILD_NUMBER")"
if [[ -f "$APP_DIR/Contents/Info.plist" ]] && command -v plutil >/dev/null 2>&1; then
  VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP_DIR/Contents/Info.plist" 2>/dev/null || echo "$VERSION")"
  BUILD_NUMBER="$(plutil -extract CFBundleVersion raw "$APP_DIR/Contents/Info.plist" 2>/dev/null || echo "$BUILD_NUMBER")"
fi

DMG_BASENAME="${APP_NAME}-${VERSION}-${BUILD_NUMBER}"
DMG_PATH="$DIST_DIR/${DMG_BASENAME}.dmg"
UPDATE_ARCHIVE_PATH="$DIST_DIR/${DMG_BASENAME}.tar.xz"
SKIP_NOTARIZE="${PASTEPLUS_SKIP_NOTARIZE:-0}"
NOTARIZE_ENABLED=0
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pasteplus-dmg.XXXXXX")"
STAGE="$WORK_DIR/stage"
APP_ARCHIVE="$WORK_DIR/${APP_NAME}-app.zip"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# 提交公证并自行轮询结果。notarytool 自带的 --wait 偶发 HTTPClientError.deadlineExceeded，
# 而提交本身已被 Apple 受理；拿到提交 ID 后改用 info 轮询，避免整次发布中断。
notarize() {
  local file="$1"
  local output submission_id status attempt
  output="$(xcrun notarytool submit "$file" \
    --apple-id "$APPLE_ID" \
    --password "$APPLE_APP_SPECIFIC_PASSWORD" \
    --team-id "$APPLE_TEAM_ID" 2>&1)" || true
  echo "$output"
  submission_id="$(printf '%s\n' "$output" | sed -nE 's/^[[:space:]]*id: ([0-9a-fA-F-]{36}).*/\1/p' | head -n 1)"
  if [[ -z "$submission_id" ]]; then
    echo "Notarization submit failed: no submission ID" >&2
    return 1
  fi
  for attempt in $(seq 1 180); do
    status="$(xcrun notarytool info "$submission_id" \
      --apple-id "$APPLE_ID" \
      --password "$APPLE_APP_SPECIFIC_PASSWORD" \
      --team-id "$APPLE_TEAM_ID" 2>/dev/null | sed -nE 's/^[[:space:]]*status: (.*)$/\1/p' | head -n 1)" || true
    case "$status" in
      Accepted)
        echo "Notarization accepted: $submission_id"
        return 0
        ;;
      Invalid|Rejected)
        echo "Notarization $status: $submission_id" >&2
        xcrun notarytool log "$submission_id" \
          --apple-id "$APPLE_ID" \
          --password "$APPLE_APP_SPECIFIC_PASSWORD" \
          --team-id "$APPLE_TEAM_ID" >&2 || true
        return 1
        ;;
    esac
    echo "Waiting for notarization ($submission_id): ${status:-unknown}"
    sleep 20
  done
  echo "Notarization timed out after 60 minutes: $submission_id" >&2
  return 1
}

if [[ "$SKIP_NOTARIZE" != "1" && -n "${APPLE_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" && -n "${APPLE_TEAM_ID:-}" ]]; then
  NOTARIZE_ENABLED=1
  echo "==> Submitting App to Apple Notary Service..."
  ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$APP_ARCHIVE"
  notarize "$APP_ARCHIVE"
  echo "==> Stapling ticket to App bundle before creating the DMG..."
  xcrun stapler staple "$APP_DIR"
  xcrun stapler validate "$APP_DIR"
else
  echo "==> Skipping notarization (credentials not set or PASTEPLUS_SKIP_NOTARIZE=1)"
fi

mkdir -p "$STAGE"
ditto "$APP_DIR" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
xattr -cr "$STAGE/$APP_NAME.app" 2>/dev/null || true
if [[ "$NOTARIZE_ENABLED" -eq 1 ]]; then
  # DMG 内的 App 必须保留自己的公证票据。
  xcrun stapler validate "$STAGE/$APP_NAME.app"
  # 完整分发检查会拒绝错误的动态库路径，不能只依赖公证或 spctl。
  syspolicy_check distribution "$STAGE/$APP_NAME.app"
fi

rm -f "$DMG_PATH" "$DIST_DIR/$APP_NAME.dmg"
for attempt in 1 2 3; do
  # 最低系统要求为 macOS 14.0，使用 ULMO (LZMA) + HFS+（免去 APFS 容器元数据开销）显著缩小 DMG 体积。
  if hdiutil create \
    -volname "$APP_NAME $VERSION" \
    -srcfolder "$STAGE" \
    -fs HFS+ \
    -ov \
    -format ULMO \
    "$DMG_PATH" >/dev/null; then
    break
  fi
  if [[ "$attempt" -eq 3 ]]; then
    echo "Failed to create DMG after $attempt attempts." >&2
    exit 1
  fi
  rm -f "$DMG_PATH"
  sleep 2
done

ln -sfn "$(basename "$DMG_PATH")" "$DIST_DIR/$APP_NAME.dmg"

# DMG 使用与 App 相同的发行证书。
echo "==> Signing DMG with: $SIGNING_IDENTITY"
codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$DMG_PATH"
codesign --verify --strict \
  --test-requirement="=anchor apple generic and certificate leaf[subject.CN] = \"$SIGNING_IDENTITY\"" \
  "$DMG_PATH"

# 本地凭据齐全且未显式跳过时，提交公证并装订票据。
if [[ "$NOTARIZE_ENABLED" -eq 1 ]]; then
  echo "==> Submitting DMG to Apple Notary Service..."
  notarize "$DMG_PATH"

  echo "==> Stapling ticket to DMG..."
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  echo "✅ Notarization and stapling complete."
fi

# Sparkle 2（含全部历史已装版本）原生支持 .tar.xz（SUPipedUnarchiver -> /usr/bin/tar -zxC）；
# 从已清理扩展属性且保留公证票据（Contents/CodeResources）的 $STAGE 打包，并禁用 AppleDouble 侧车文件。
# 不启用 xz --arm64/--x86 BCJ 过滤器，避免最低支持的 macOS 14.0 自带 liblzma 版本过低导致老用户解压失败。
# lc=2,lp=2 按 4 字节指令对齐建模，arm64 主程序再小约 2%；属于 LZMA2 基本参数，任何版本都能解压。
rm -f "$UPDATE_ARCHIVE_PATH" "$DIST_DIR/$APP_NAME.tar.xz"
if command -v xz >/dev/null 2>&1; then
  COPYFILE_DISABLE=1 /usr/bin/tar -cf - -C "$STAGE" "$APP_NAME.app" \
    | xz -T0 --lzma2=preset=9e,lc=2,lp=2 -c > "$UPDATE_ARCHIVE_PATH"
else
  COPYFILE_DISABLE=1 /usr/bin/tar \
    -cJf "$UPDATE_ARCHIVE_PATH" \
    --options xz:compression-level=9 \
    -C "$STAGE" \
    "$APP_NAME.app"
fi
ln -sfn "$(basename "$UPDATE_ARCHIVE_PATH")" "$DIST_DIR/$APP_NAME.tar.xz"

echo "$DMG_PATH"
echo "$UPDATE_ARCHIVE_PATH"
