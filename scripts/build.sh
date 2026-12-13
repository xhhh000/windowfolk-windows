#!/usr/bin/env bash
# 一条命令完成编译：设环境 → swift build → 复制运行时 DLL。
#
# 用法：bash scripts/build.sh            # 编译
#       bash scripts/build.sh --tests    # 连测试目标一起编译
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$ROOT/swift-env.sh"

cd "$ROOT/windowfolk-upstream"

if [ "${1:-}" = "--tests" ]; then
    "$SWIFT" build --build-tests
else
    "$SWIFT" build
fi

bash "$ROOT/scripts/copy-runtime-dlls.sh"
echo "完成：windowfolk-upstream/.build/out/Products/Debug-windows-x86_64/WindowfolkWin.exe"
