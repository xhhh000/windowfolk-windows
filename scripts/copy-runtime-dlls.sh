#!/usr/bin/env bash
# 把 Swift 运行时 DLL 复制到产物目录。
#
# 为什么需要：Windows 上的 exe 是动态链接 Swift 运行时的，`swift build` 只产出 exe，
# 运行时 DLL（swiftCore.dll、Foundation.dll 等 187 个）留在工具链里。不复制过去的话
# 直接双击 exe 会报 "error while loading shared libraries: BlocksRuntime.dll"；
# `swift run` 能跑是因为它临时把工具链加进了 PATH。
#
# 跑一次即可，之后 exe 目录就是自包含的，拷来拷去也能跑。
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/swift-env.sh"

TOOLCHAIN_BIN="$(dirname "$SWIFT")"
PRODUCTS="$ROOT/windowfolk-upstream/.build/out/Products/Debug-windows-x86_64"

if [ ! -d "$PRODUCTS" ]; then
    echo "[错误] 还没有产物目录：$PRODUCTS" >&2
    echo "       先编译：cd windowfolk-upstream && swift build" >&2
    exit 1
fi

copied=0
skipped=0
for dll in "$TOOLCHAIN_BIN"/*.dll; do
    [ -e "$dll" ] || continue
    target="$PRODUCTS/$(basename "$dll")"
    if [ -f "$target" ] && cmp -s "$dll" "$target"; then
        skipped=$((skipped + 1))
        continue
    fi
    cp -f "$dll" "$target"
    copied=$((copied + 1))
done

echo "运行时 DLL：复制 $copied 个，已是最新 $skipped 个 → $PRODUCTS"
