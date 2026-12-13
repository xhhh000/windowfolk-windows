#!/usr/bin/env bash
# 从 windowfolk-upstream 复制出一份只含核心的包（windowfolk-core）。
#
# 为什么要这份副本：Win32 外壳在开发中编译失败时，`swift test` 会连测试都跑不起来。
# windowfolk-core 只有 WindowfolkCore + 测试，不碰外壳，所以适合「只想确认核心逻辑
# 有没有坏」的场合，跑得也更快。
#
# 内容是 upstream 的严格子集（Sources / Tests / Assets / docs 四项），改动仍然只应在
# windowfolk-upstream 里做，改完用这个脚本重新同步，否则两份会不一致。
set -eu

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/windowfolk-upstream"
DST="$ROOT/windowfolk-core"

if [ ! -d "$SRC" ]; then
    echo "[错误] 找不到 $SRC" >&2
    exit 1
fi

mkdir -p "$DST"
for item in Sources Tests Assets docs; do
    [ -d "$SRC/$item" ] || continue
    rm -rf "${DST:?}/$item"
    cp -a "$SRC/$item" "$DST/$item"
done

cat > "$DST/Package.swift" <<'MANIFEST'
// swift-tools-version: 6.0
import PackageDescription

// 仅用于跑 WindowfolkCore 的测试：不含 Win32 外壳，
// 这样外壳在开发中编译失败也不会打断测试扫描。
// 本文件由 scripts/make-core-copy.sh 生成，不要直接改这里。
let package = Package(
    name: "Windowfolk",
    dependencies: [
        .package(path: "../swift-property-based"),
    ],
    targets: [
        .target(name: "WindowfolkCore"),
        .testTarget(
            name: "WindowfolkCoreTests",
            dependencies: [
                "WindowfolkCore",
                .product(name: "PropertyBased", package: "swift-property-based"),
            ],
            exclude: ["Art"],
            linkerSettings: [
                .linkedLibrary("imp_hypot")
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
MANIFEST

echo "完成：$DST（重新生成，与 upstream 的 Sources/Tests 一致）"
