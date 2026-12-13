#!/usr/bin/env bash
# 生成 imp_hypot.lib 并安装到 Swift SDK 的库目录。
#
# 为什么要这一步：Swift for Windows 的工具链用 -MD 编译，生成的代码要通过 IAT
# 引用 hypot，而链接用的静态 CRT 里没有 __imp_hypot 这个导入符号，所以每次
# `swift build` 都会报 `undefined symbol: __imp_hypot`。setup/imp_stub.c 提供了
# 一个指向 CRT `hypot` 本体的数据符号，打成一个库链上去即可。
#
# 只需要在**新机器上装完工具链后跑一次**。产物只有 846 字节，装进 SDK 目录，
# 不随仓库分发（那是工具链的地盘）。
#
# 用法：bash setup/install-imp-hypot.sh
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/swift-env.sh"

TOOLCHAIN_BIN="$(dirname "$SWIFT")"
DEST_DIR="$SDKROOT/usr/lib/swift/windows/x86_64"
WORK="$ROOT/.build-setup"

if [ ! -d "$DEST_DIR" ]; then
    echo "[错误] 找不到 SDK 库目录：$DEST_DIR" >&2
    echo "       先确认 swift-env.sh 能正确探测到工具链。" >&2
    exit 1
fi

mkdir -p "$WORK"
echo "== 编译 imp_stub.c"
"$TOOLCHAIN_BIN/clang.exe" -c "$ROOT/setup/imp_stub.c" -o "$WORK/imp_stub.obj"

echo "== 打包 imp_hypot.lib"
# llvm-lib 的参数用 Windows 风格，路径走 cygpath
"$TOOLCHAIN_BIN/llvm-lib.exe" "/out:$(cygpath -w "$WORK/imp_hypot.lib")" \
    "$(cygpath -w "$WORK/imp_stub.obj")"

if [ -f "$DEST_DIR/imp_hypot.lib" ] && cmp -s "$WORK/imp_hypot.lib" "$DEST_DIR/imp_hypot.lib"; then
    echo "== 已存在且内容相同，无需安装：$DEST_DIR/imp_hypot.lib"
    exit 0
fi

cp "$WORK/imp_hypot.lib" "$DEST_DIR/imp_hypot.lib"
echo "== 已安装：$DEST_DIR/imp_hypot.lib"
echo "   （这是对工具链的改动；重装 Swift 工具链后需要再跑一次这个脚本）"
