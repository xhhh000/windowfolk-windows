#!/usr/bin/env bash
# 逐个套件跑测试。
#
# 用途：`swift test` 全量跑时如果某个套件让测试进程直接退出（没有汇总行），
# 一次全是黑屏、看不出是谁。这个脚本一个一个套件跑，把 exit code 和用例数
# 记到表里，跑完只打印异常的那些。
#
# 用法：
#     bash scripts/run-suites.sh              # 跑 windowfolk-upstream（含 Win32 外壳）
#     bash scripts/run-suites.sh core         # 跑 windowfolk-core（只含核心，需先 make-core-copy.sh）
#
# 注意 `-j 1` 不是串行开关，必须同时给 `--no-parallel`。
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${1:-upstream}"

case "$TARGET" in
    upstream) PKG="$ROOT/windowfolk-upstream" ;;
    core)     PKG="$ROOT/windowfolk-core" ;;
    *) echo "用法：$0 [upstream|core]" >&2; exit 2 ;;
esac

if [ ! -d "$PKG/Tests" ]; then
    echo "[错误] 找不到 $PKG/Tests" >&2
    [ "$TARGET" = core ] && echo "       先跑：bash scripts/make-core-copy.sh" >&2
    exit 1
fi

# shellcheck source=/dev/null
source "$ROOT/swift-env.sh"

OUT="$ROOT/suite-results-$TARGET.txt"
SUITES="$(mktemp)"
trap 'rm -f "$SUITES"' EXIT

# 套件是测试文件里的顶层 struct / final class
grep -rhoE "^(struct|final class) [A-Za-z0-9_]+" "$PKG"/Tests/*/*.swift \
    | awk '{print $NF}' | sort -u > "$SUITES"

echo "套件数: $(wc -l < "$SUITES")，目标: $TARGET"
: > "$OUT"

cd "$PKG" || exit 1
while read -r suite; do
    [ -z "$suite" ] && continue
    out=$("$SWIFT" test --no-parallel -j 1 --filter "$suite" 2>&1)
    code=$?
    line=$(printf '%s\n' "$out" | grep -a "Test run with" | tail -1)
    fails=$(printf '%s\n' "$out" | grep -a -c "recorded an issue")
    printf '%-45s exit=%-3s issues=%-3s %s\n' \
        "$suite" "$code" "$fails" "${line:-<no summary>}" >> "$OUT"
done < "$SUITES"

echo "结果: $OUT"
if grep -qv "exit=0 " "$OUT"; then
    echo "== 有异常的套件："
    grep -v "exit=0 " "$OUT"
else
    echo "== 全部套件 exit=0"
fi
