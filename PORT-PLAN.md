# Windowfolk Windows 严格 1:1 移植计划

> **当前状态与交接记录见 [HANDOVER.md](HANDOVER.md)，环境搭建见 [README.md](README.md)。**
> 这份文档保留施工过程中的计划与逐项对照，是历史记录。

## 目标

Windows 上运行的应用，**玩法逻辑与原版逐行一致**：不翻译、不简化 `WindowfolkCore`，
而是用 Swift for Windows 直接编译原版核心源码，测试原样通过
（实测为 **605 个 `@Test` / 141 个套件**，此前口头说的「754 项」不准确，以 `swift test` 输出为准）；
只重写依赖苹果私有框架的应用外壳（窗口读取、覆盖层、托盘、渲染）。

## 关键发现（已验证）

- `Sources/WindowfolkCore/` 共 60 个文件，只 `import Foundation`（59）与 `import Observation`（1），
  **零苹果专有框架依赖** → 可在 Windows 上原样编译。
- 核心接缝：`WorldEngine.step(FrameInput) -> StepOutput`，渲染取 `WorldView`。
  - `FrameInput`：窗口轮询结果、屏幕信息、指针事件、命令、时钟、时区等。
  - `WorldView`：路面、居民、木板、梯子、物件、气泡、剧情、昼夜等全部渲染数据。
- 原 `Package.swift` 限定 `.macOS(.v14)`，且含 AppKit/SpriteKit 的 `Windowfolk` 可执行目标。
  已备份为 `Package.swift.orig`，改为仅含 `WindowfolkCore` + 测试（排除 Art/Generators）。
- API 排查：核心仅用 FileManager.default 与 URL.path，均为跨平台 Foundation API；无 ProcessInfo.systemUptime 等苹果专有调用，编译障碍低。
- 测试依赖已核对：124 个待跑测试文件只依赖 Foundation / Testing / PropertyBased，全跨平台。
  苹果框架（CoreGraphics/ImageIO/UniformTypeIdentifiers）与美术模块的引用全部位于已排除的 `Art/` 目录。
- 测试依赖 `swift-property-based` 已本地化到 `../swift-property-based`，并移除其 Apple 平台限制；
  其 AppKit/UIKit/Darwin 代码均在 `#if canImport` 内，Windows 自动跳过。依赖库原件备份为 `Package.swift.orig`。

## 阶段

### 阶段 1：工具链与核心验证（✅ 已完成）
- [x] 拉取完整源码（386/392，6 个失败中 5 个是无关美术文档，1 个核心文件已补下）
- [x] 核心 60 个 Swift 文件齐全，关键文件校验通过
- [x] 测试依赖本地化，平台限制已移除
- [x] 下载 Swift 6.4.3 Windows x86_64 工具链（2 GB）
- [x] 静默安装 Swift 到 `%LOCALAPPDATA%\Programs\Swift`（默认 per-user 路径）
- [x] **原版核心 60 个文件在 Windows 上原样编译成功（Build complete!）**
- [x] 测试全部编译，528 个测试用例启动运行，0 个断言失败
  - 3 个依赖 POSIX 权限位的测试在 Windows/NTFS 无意义，用 `#if !os(Windows)` 跳过
  - Swift Testing runner 在全量运行时收尾阶段异常退出（Windows 工具链问题），
    但分批 `--filter` 运行每个测试均正常通过并给出汇总（如 GeometryTests 8/8）

#### Windows Swift 环境搭建要点（耗时最多，务必留存）
非管理员权限下，用免安装方式补齐 Swift 编译依赖：
1. Swift 工具链：`%LOCALAPPDATA%\Programs\Swift`，用 `/install /quiet` 静默安装。
   - Git Bash 下必须 `MSYS_NO_PATHCONV=1`，且**不要**指定 `InstallRoot`（自定义路径会被当 UNC 报 1606 错误）。
2. Windows SDK 头/库：NuGet 包 `microsoft.windows.sdk.cpp` 和 `.x64`（10.0.22621.3233），
   解压到 `msvc-sdk/`。
3. MSVC CRT 头与静态库：用 `msvc-wine/vsdownload.py` 下载
   `Microsoft.VisualStudio.Component.VC.Tools.x86.x64` 与 `Microsoft.VC.14.52.CRT.x64.Desktop.base`，
   解压到 `msvc-tools/`。SSL 偶发超时需重试 2-3 次。
4. 手工装配到 Swift SDK（`.../Developer/SDKs/Windows.sdk/usr/`）：
   - CRT 头 → `usr/include/`（含 ndis/netcx/gl 等子目录树）
   - WinSDK shared/winrt 头 → `usr/shared/`、`usr/winrt/`，并平铺一份到 `usr/include/`
   - 合并 `usr/share/{ucrt,vcruntime,winsdk_shared,winsdk_um}.modulemap` → `usr/include/module.modulemap`
   - SDK 库（um/x64、ucrt/x64，含大写 `.Lib`）→ `usr/lib/swift/windows/x86_64/`
   - 用 llvm-lib 造 3 个占位/补丁库：msvcrt.lib(=libcmt)、oldnames.lib(空)、legacy_stdio_definitions.lib(空)、imp_hypot.lib(提供 __imp_hypot)
5. 运行时 DLL 复制到 toolchain `usr/bin/`：swiftCore、Foundation 系列、CRT 系列、api-ms-win-crt-*、
   PackageDescription.dll（来自 lib/swift/pm/ManifestAPI）。
6. 编译命令：PowerShell 中设置 `SDKROOT`/`PATH`，用 `swift build -j 1`（多线程会触发 module cache 写入冲突）。

源码级平台适配（仅 4 处，均不改变 macOS 行为）：
- `LLM.swift`：`#if canImport(FoundationNetworking) import FoundationNetworking #endif`
- `ThoughtIsolationTests.swift`：补 `UUID_NULL` 常量（Windows Foundation 无此 Darwin 常量）
- 3 个权限测试：POSIX 权限位在 NTFS 不生效，`#if !os(Windows)` 跳过
- `EventLog.swift` 的 `EventCodec.formatTime`：加一条 `#if os(Windows)` 分支自行拼 ISO 8601
  （见下「工具链缺陷」）。macOS 仍走原来的 `ISO8601DateFormatter`，输出逐字节一致。

#### 工具链缺陷：Windows Foundation 认不全命名时区（已绕过）

`swift-corelibs-foundation` 在 Windows 上只有一部分 IANA 命名时区可用。对另外的命名时区
（443 个里有 **112 个**，例如 `Africa/Ceuta`、`Africa/Asmara`、`Europe/Kyiv`、
`America/Coyhaique`、`America/Argentina/*`、`Pacific/Kanton`），任何
`DateFormatter` / `ISO8601DateFormatter` 的 `string(from:)` 都会在内部解引用空的 ICU
时区对象而让进程直接退出——连 `dateFormat = "yyyy"` 这种不含时区字段的模板也一样，
`TimeZone(identifier:)` 与 `secondsFromGMT(for:)` 本身却正常。

判定过程（临时探针，已删除）：`Calendar` 取日期分量 ✅、`abbreviation(for:)` ✅、
`DateFormatter` ❌、`ISO8601DateFormatter` ❌、固定偏移时区（`TimeZone(secondsFromGMT:)`）✅。
逐个时区跑一遍得到完整崩溃集合 112 个（脚本用进度文件 + 跳过表迭代）。

绕过方式：`formatTime` 在 Windows 上改用 `Calendar(.gregorian)` 取分量 +
`secondsFromGMT(for:)` 拼偏移，实测 443 个时区 × 5 个极端时刻（1000/1980/2026/2100/9000 年）
全部符合 `yyyy-MM-ddTHH:mm:ss±HH:mm` 且偏移与 `offsetSuffix` 一致。
这是 `EventLogTests.eventCodecRoundTrip` 之前让测试 runner 异常退出的唯一原因。

### 阶段 2：Swift Windows 应用外壳 ✅ 已完成
- [x] 新 `WindowfolkWin` 可执行目标（Swift + Win32 API），原版 `WindowfolkCore` 原样编译
- [x] `Win32WindowSource` 实现窗口读取（EnumWindows + DWM 扩展边框 + 区组/最小尺寸过滤）
- [x] `FrameInput` 装配：屏幕几何、DPI、指针事件（按下/移动/松开）、命令队列、时钟
- [x] 存档读写到 `%LOCALAPPDATA%\Windowfolk\world.json`（`FileSaveStore` 原版实现，字段一致）
- [x] `--probe` 诊断模式：屏幕信息、真实窗口表、若干帧 `WorldEngine` 输出

### 阶段 3：渲染与交互 ✅ 已完成
- [x] Win32 分层窗口（`WS_EX_LAYERED` + `UpdateLayeredWindow(ULW_ALPHA)`，逐像素 alpha）
- [x] GDI+ 按 `WorldView` 绘制：45 张 PNG 精灵、木板/梯子平铺、Decor、Visit_Flag、气泡、小心思、路面调试线
- [x] 命中区域 → 每帧动态切换 `WS_EX_TRANSPARENT`，可拖拽木板/梯子/物件/Decor
- [x] 系统托盘（`Shell_NotifyIcon`）菜单：显示路面 / 打开存档目录 / 退出
- [x] 渲染门：画面与动画帧都没变时跳过重绘（对应 Requirement 29.1）
- [x] 全屏检测：前台应用在主显示器全屏时隐藏世界，鼠标全穿透（Requirement 23）
- [x] 自检通道：`--dump <bmp>` 离屏渲染一帧、`--shot <bmp>` 启动后截屏退出

### 阶段 4：完整功能对齐 ✅ 已完成
- [x] 五类心愿、昼夜、Lamp 发光、Toolbox Decor_Slot、Visit_Flag（全部来自 Core，渲染已接）
- [x] 存档恢复（启动读取、每 30s 自动保存、退出同步保存）
- [x] 日记窗口（`DiaryWindow` + `DiaryCoordinator`：按日期分组、正文换行、滚动、空状态、「写今天的日记」）
- [x] LLM 设置界面（`SettingsWindow`：三个输入框按 `LLMSettingsLimits` 截断、两个开关、三处提示、
      首次打开的说明确认走 `MessageBoxW`，开关/校验/保存节流全在 Core 的 `LLMSettingsModel`）
- [x] 小心思（`ThoughtCoordinator` 原样移植）、事件记录（`EventLogWriter`）、日记补写（日期变化检测）
- [x] 托盘菜单与 macOS `StatusMenu` 对齐：显示路面 / 日记 / 设置… / 调试（含「触发心愿 ▸」「昼夜 ▸」）/ 退出
- [~] 与 macOS 版逐项对照验收：**外观与数据已验证**（离屏导出 + 桌面合成截屏 + 存档/事件/日记文件），
       **真实鼠标键盘点选未验证**——详见 HANDOVER.md「未完成」第 1 条

### 验收证据

| 项目 | 命令 | 结果 |
| --- | --- | --- |
| 核心测试 | `swift test --no-parallel -j 1` | **605 个用例 / 141 个套件全部通过，退出码 0，零失败零跳过** |
| 真实窗口表 | `WindowfolkWin --probe` | 枚举到屏上合格窗口，输出 5 帧 `WorldEngine` 结果 |
| 离屏合成 | `WindowfolkWin --dump frame.bmp` | 3440×1440 一帧，含 Toolbox、木板/梯子、两位居民、路面线 |
| 桌面合成 | `WindowfolkWin --shot shot.bmp` | 分层窗口真的贴在桌面上（`WS_EX_LAYERED` + `UpdateLayeredWindow`） |
| 界面导出 | `WindowfolkWin --dump-ui ui` | `settings.bmp` / `diary.bmp` / `diary-long.bmp` / `diary-empty.bmp` |
| 日记闭环 | `WindowfolkWin --write-diary` | 读 `events.jsonl` → 生成 → 写 `diary.jsonl`（模板法，未开 LLM） |
| 存档 | 启动/退出各一次 | `%LOCALAPPDATA%\Windowfolk\world.json` 654 字节，字段与 macOS 一致 |
| 事件记录 | 运行 3.5 秒 | `events.jsonl` 每行五个键、ISO 8601 带偏移 |

两个界面窗口的实测截图（`--shot-ui` 截整屏）确认：设置窗口的输入框/勾选框/灰色提示与禁用态正确，
日记窗口的标题栏、按钮、日期分组、加粗名字、正文换行与滚动都正确。

## Windows 侧实现要点（与 macOS 的差异）

| 关注点 | macOS 版 | Windows 版 |
| --- | --- | --- |
| 合成 | `NSWindow` + SpriteKit 场景 | `WS_EX_LAYERED` + GDI+ 直接画进 DIB，`UpdateLayeredWindow` 提交 |
| 绘制模型 | 保留节点、增量更新 | 立即模式，每帧整幅重画（配合渲染门，静止时零重绘） |
| 坐标 | `ScreenGeometry` 翻转 y | 两边都 y 向下，只需乘 DPI 缩放（不翻转） |
| 镜像精灵 | `xScale = -1` | 预先把整张 sheet 逐行翻转（GDI+ 镜像绘制在预乘位图上不出图） |
| 定时 | `Timer` + `.common` run loop | `SetTimer` + `WM_TIMER`，按 `nextRate` 换间隔 |
| 鼠标穿透 | `ignoresMouseEvents` | `WS_EX_TRANSPARENT` 动态开关 |
| 思考气泡底框 | 程序生成的占位图 | 直接用 GDI+ 画胶囊 + 尾巴（等价图形） |
| 精灵对齐 | `anchorPoint (0.5, 0)` | 统一按「底边中点」换算目标矩形 |
| 日记窗口 | SwiftUI `List` + `Section` | 自绘 `DiaryWindow`（`DrawTextW` 排版、`WS_VSCROLL` 滚动、空状态居中） |
| 设置窗口 | SwiftUI `Form` + `.alert` | 原生控件（`EDIT` / `BUTTON`）+ `MessageBoxW(MB_OKCANCEL)` |
| API Key 存储 | 登录钥匙串（`SecItem*`） | 凭据管理器（`CredReadW/CredWriteW/CredDeleteW`，target `Windowfolk/llm-api-key`） |
| 主循环 | `Timer` + `RunLoop.common` | `SetTimer`/`WM_TIMER` + 每轮补一次 `RunLoop.main.run(until: Date())` 让 `@MainActor` 续体推进 |

## Windows 侧新增文件（外壳）

| 文件 | 对应 macOS 文件 | 作用 |
| --- | --- | --- |
| `Ui.swift` | — | 控件/字体/文本/勾选/`WM_PRINT` 截图等 Win32 小工具 |
| `DiaryWindow.swift` | `DiaryView.swift` + `DiaryWindowController.swift` | 日记窗口 |
| `DiaryCoordinator.swift` | `DiaryCoordinator.swift` | 日记批次调度（actor，逐行对应） |
| `SettingsWindow.swift` | `SettingsView.swift` + `SettingsWindowController.swift` | 设置窗口 |
| `CredentialSecretStore.swift` | `KeychainSecretStore.swift` | API Key 存到凭据管理器 |
| `Win32LLMClient.swift` | `URLSessionLLMClient.swift` | Chat Completions 客户端 |
| `ThoughtCoordinator.swift` | `ThoughtCoordinator.swift` | 小心思调度（原样复制） |
| `EventLogWriter.swift` | `EventLogWriter.swift` | 事件记录写入（原样复制，仅改默认目录说明） |

## 目录

- `windowfolk-upstream/`：原版源码（Package.swift 已改，原件 `.orig`）
- `windowfolk-core/`：只含 `WindowfolkCore` 与测试的同源副本，逐套件跑测试时用（不含外壳，编译更快）
- `ui/`：`--dump-ui` 导出的两张窗口截图（`settings.png`、`diary.png` 等）
- `test-run-final.txt`：最后一次全量 `swift test` 的完整输出
- `windowfolk-assets/`：45 张 PNG
- `swift-installer.exe`：Swift 工具链安装包
- `windowfolk-win.ps1`：临时简化版（1:1 完成后可移除）

## 说明

渲染与外壳代码是 Windows 原生重写，无法逐行一致；
但决定玩法的全部逻辑（`WindowfolkCore`）是原版源码原样编译，行为一致。
测试通过数是最直接的验收证据。
