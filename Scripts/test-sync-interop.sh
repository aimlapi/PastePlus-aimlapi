#!/bin/bash
# 让 macOS 版与 Windows 版的同步核心在这台 Mac 上真实对连：配对、互传、断线续传、同时拨号、换钥匙，最后量一次 300 MB 的速度和内存。
# 需要 .NET SDK。只走本机回环，不碰剪贴板、钥匙串和真实网卡。
# 用法：Scripts/test-sync-interop.sh [只跑哪几组…]，组名见 SyncInteropTests.swift。
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
dotnet build windows/tools/PastePlus.SyncPeer --nologo -v q
swift build --product PastePlusCoreBehaviorTests
"$(swift build --show-bin-path)/PastePlusCoreBehaviorTests" --sync-interop \
  "$PWD/windows/tools/PastePlus.SyncPeer/bin/Debug/net10.0/PastePlus.SyncPeer.dll" "$@"
