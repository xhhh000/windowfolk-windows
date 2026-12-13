#!/usr/bin/env bash
# Swift on Windows 编译环境（免管理员、全部本地依赖）。
#
# 用法：在仓库根目录执行
#     source ./swift-env.sh
#
# 路径全部由脚本自身位置和 %LOCALAPPDATA% 推导，换机器 / 换用户名都不用改。
# 前置条件见 README.md「在新机器上从零跑起来」。

_wf_root_unix="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cygpath -w "$_wf_root_unix")"
export WF_ROOT="$_wf_root_unix"

_local_app="$(cygpath -u "${LOCALAPPDATA:-$HOME/AppData/Local}")"

# 同名多版本时取版本号最大的那个
_wf_last() { sort -V | tail -1; }

# --- Swift 工具链 ---
SWIFT="${SWIFT:-}"
if [ -z "$SWIFT" ] || [ ! -x "$SWIFT" ]; then
    SWIFT="$(ls -d "$_local_app"/Programs/Swift/Toolchains/*/usr/bin/swift.exe 2>/dev/null | _wf_last)"
fi
if [ -z "$SWIFT" ]; then
    echo "[swift-env] 找不到 Swift 工具链（%LOCALAPPDATA%\\Programs\\Swift\\Toolchains\\*）。" >&2
    echo "            先按 README 安装 Swift for Windows，或用 SWIFT=/path/to/swift.exe 指定。" >&2
    return 1 2>/dev/null || exit 1
fi
export SWIFT

# --- Windows SDK（随工具链附带）---
SDKROOT="$(ls -d "$_local_app"/Programs/Swift/Platforms/*/Windows.platform/Developer/SDKs/Windows.sdk 2>/dev/null | _wf_last)"
if [ -n "$SDKROOT" ]; then
    SDKROOT="$(cygpath -w "$SDKROOT")"
    export SDKROOT
else
    echo "[swift-env] 警告：找不到 Windows.sdk，SDKROOT 未设置。" >&2
fi

# --- MSVC 头文件与库（仓库内的解包目录；也兼容机器上已装好的 VS）---
_msvc_root="$(ls -d "$_wf_root_unix"/msvc-tools/unpack/VC/Tools/MSVC/* 2>/dev/null | _wf_last)"
_sdk_inc="$(ls -d "$_wf_root_unix"/msvc-sdk/c/Include/* 2>/dev/null | _wf_last)"

if [ -n "$_msvc_root" ] && [ -n "$_sdk_inc" ] && [ -n "${SDKROOT:-}" ]; then
    export INCLUDE="$(cygpath -w "$_msvc_root/include");$(cygpath -w "$_sdk_inc/ucrt");$(cygpath -w "$_sdk_inc/um");$(cygpath -w "$_sdk_inc/shared");$(cygpath -w "$_sdk_inc/winrt");$(cygpath -w "$SDKROOT/usr/include")"
    export LIB="$(cygpath -w "$_wf_root_unix/msvc-sdk/c/um/x64");$(cygpath -w "$_wf_root_unix/msvc-sdk/c/ucrt/x64");$(cygpath -w "$_msvc_root/lib/x64")"
elif [ -n "${INCLUDE:-}" ] && [ -n "${LIB:-}" ]; then
    echo "[swift-env] 仓库里没有 MSVC 解包目录，沿用已设置的 INCLUDE/LIB。" >&2
else
    echo "[swift-env] 警告：没有 MSVC 头文件/库。" >&2
    echo "           要么按 README 解包到 msvc-tools/ 与 msvc-sdk/，" >&2
    echo "           要么在「x64 Native Tools 命令提示符」里启动再 source 本脚本。" >&2
fi

# 路径已经是 Windows 分隔形式，别让 MSYS 再改写
export MSYS_NO_PATHCONV=1

# --- PATH ---
# 工具链 bin 必须在 PATH 里：swiftpm 编译 Package.swift manifest 时要加载
# swiftCore.dll 等运行时。
_swift_bin="$(cygpath -u "$(dirname "$SWIFT")")"
case ":$PATH:" in
    *":$_swift_bin:"*) ;;
    *) export PATH="$_swift_bin:$PATH" ;;
esac

# 跑测试可执行文件时还需要 CRT / Swift 运行时的 DLL（早期手工目录，存在才加）
if [ -d "$_wf_root_unix/swift-test" ]; then
    case ":$PATH:" in
        *":$_wf_root_unix/swift-test:"*) ;;
        *) export PATH="$_wf_root_unix/swift-test:$PATH" ;;
    esac
fi

unset _wf_root_unix _local_app _msvc_root _sdk_inc _swift_bin

run_swift() { "$SWIFT" "$@"; }
