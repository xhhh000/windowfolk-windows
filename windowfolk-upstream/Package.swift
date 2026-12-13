// swift-tools-version: 6.0
import Foundation
import PackageDescription

// Windows 移植版：仅保留平台无关的 WindowfolkCore 与其测试，外加 Win32 外壳。
// 原版 Package.swift 已备份为 Package.swift.orig。

/// C target 需要 MSVC 与 Windows SDK 的头文件搜索路径。
/// 工具链只给 Swift 模块提供了 SDK 的 modulemap，clang 编译 .c 时不会自动带上，
/// 因此从 `INCLUDE` 环境变量（由 swift-env.sh / swift-env.ps1 设置）转成 `-I`。
let cIncludeFlags: [String] = (ProcessInfo.processInfo.environment["INCLUDE"] ?? "")
    .split(separator: ";")
    .filter { !$0.isEmpty }
    .map { "-I\($0)" }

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
            // Windows：补 Swift -MD 编译所需的 __imp_hypot（静态 CRT 不含该导入符号）。
            linkerSettings: [
                .linkedLibrary("imp_hypot")
            ]
        ),
        // GDI+ 的 C 封装：Swift 无法 import 需要 C++ 的 gdiplus.h，
        // 这一层只暴露渲染用到的最小集合。
        .target(
            name: "CWindowfolkWin",
            path: "Sources/CWindowfolkWin",
            publicHeadersPath: "include",
            cSettings: [.unsafeFlags(cIncludeFlags)],
            linkerSettings: [
                .linkedLibrary("gdiplus"),
            ]
        ),
        // Win32 外壳：窗口读取、Overlay、托盘。渲染与窗口管理是 Windows 原生重写，
        // 玩法逻辑全部来自 WindowfolkCore（原版源码原样编译）。
        .executableTarget(
            name: "WindowfolkWin",
            dependencies: ["WindowfolkCore", "CWindowfolkWin"],
            linkerSettings: [
                .linkedLibrary("imp_hypot"),
                .linkedLibrary("User32"),
                .linkedLibrary("Gdi32"),
                .linkedLibrary("gdiplus"),
                .linkedLibrary("Shell32"),
                .linkedLibrary("dwmapi"),
                .linkedLibrary("shcore"),
                .linkedLibrary("Ole32"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
