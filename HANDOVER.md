# 交接说明

> 最后更新：2026-12-13 晚。换机器接手时先读这个，再读 `README.md`（怎么装环境）。

## 一句话现状

**能编译、能跑、605 个测试全过、桌面合成效果已验证。** 还差三件收尾的事：真实鼠标键盘的
交互验收、托盘图标的可发现性、打包成一个像样的分发物。见「未完成」。

仓库已推送：<https://github.com/xhhh000/windowfolk-windows>（`main`，6 个提交，551 个文件）。
换机接手、SSH 443 通道配置、作者信息怎么改，见 `PUSH.md`。

## 验收证据（可复现）

| 项目 | 结果 | 证据 |
|---|---|---|
| 全量测试 | **605 tests / 141 suites / 0 issues / exit 0**，117 秒 | `test-run-final.txt` |
| 逐套件扫描 | 每个套件单独跑都 `exit=0`、`issues=0` | `bash scripts/run-suites.sh` 可复现 |
| 编译 | `Build complete!` | `cd windowfolk-upstream && swift build` |
| Overlay 合成到桌面 | `WindowfolkOverlay` 可见、全屏 3440×1440、`exstyle=0x08080088`（LAYERED\|TOPMOST\|TOOLWINDOW\|NOACTIVATE） | 截屏可见工具箱 + 木板 + 居民 |
| 存档 | `%LOCALAPPDATA%\Windowfolk\world.json`，654 字节，字段与 macOS 版一致 | 关掉再开状态延续 |
| 日记批次 | `--write-diary` 走通：`events.jsonl` → `diary.jsonl` | 每行五键、ISO 8601 带偏移 |
| 界面 | 设置窗口、日记窗口（有内容/长列表/空状态）四张导出图 | `ui/*.png` |

> 注意：早期口头说的「754 项测试」与实际不符。仓库里有 **605 个 `@Test`**，`swift test`
> 报告的也是 605。以测试输出为准。

## 完成度

| 模块 | 状态 | 说明 |
|---|---|---|
| 核心玩法（`WindowfolkCore`） | ✅ 原样编译 | 60 个文件，仅 1 处 Windows 分支（见下） |
| 测试（`WindowfolkCoreTests`） | ✅ 605 全过 | 4 处平台条件编译，不削弱断言 |
| 窗口读取 | ✅ | `Win32WindowSource`：DWM 扩展边框 + 叠放顺序 + 归属进程名 |
| Overlay 渲染 | ✅ | GDI+ 立即模式重绘，层级与 macOS `SceneRenderer` 逐条对应 |
| 鼠标交互 | ⚠️ 接线完成、未点击验证 | 指针事件进 `FrameInput.pointer`，由 Core 处理拖拽/放置 |
| 托盘菜单 | ✅ | 与 `StatusMenu` 一致，含调试子菜单（心愿、昼夜） |
| 存档 / 自动保存 | ✅ | 每 30s + 退出同步 |
| 全屏检测 | ⚠️ 近似 | 见「已知差异」 |
| 设置窗口（LLM） | ✅ 界面 + 校验 | 密钥存 Windows 凭据管理器 |
| 日记窗口 | ✅ | 列表、空状态、写今天的日记、滚动 |
| 日记生成（模板法） | ✅ | 端到端跑通 |
| 日记/小心思（LLM 真调） | ⚠️ 未跑过真实服务 | 需要用户自己的 endpoint + key |
| 艺术生成工具链 | ❌ 未移植 | `WindowfolkArtKit` / `WindowfolkArtIO` / `windowfolk-art`，已移出 `Package.swift`，源码留着作参考 |

## 核心侧改动：只有 5 处，都不改逻辑

| 文件 | 改动 | 原因 |
|---|---|---|
| `Sources/WindowfolkCore/LLM.swift` | `#if canImport(FoundationNetworking) import FoundationNetworking` | Windows 的 URLSession 在单独模块里 |
| `Sources/WindowfolkCore/EventLog.swift` | `formatTime` 加 `#if os(Windows)` 分支 | 见「坑 1」：Foundation 对部分命名时区直接崩进程 |
| `Tests/.../ThoughtIsolationTests.swift` | `#if !canImport(Darwin)` 补 `UUID_NULL` | Windows Foundation 没有这个 Darwin 常量 |
| `Tests/.../EventLogTests.swift` | `#if !os(Windows)` 跳过 1 个断言 | NTFS 没有 POSIX 只读目录语义 |
| `Tests/.../FileSaveStoreUnitTests.swift`、`PersistenceTests.swift` | 同上，各 1 处 | 同上 |

`EventLog.formatTime` 的 Windows 分支输出与 macOS 的 `ISO8601DateFormatter(.withInternetDateTime)`
**逐字节一致**，已用 443 个命名时区 × 5 个极端年份（1000/1980/2026/2100/9000）验证。

## 外壳映射（macOS → Windows）

| macOS（`Sources/Windowfolk/`） | Windows（`Sources/WindowfolkWin/`） | 备注 |
|---|---|---|
| `CGWindowSource` | `Win32WindowSource` | 枚举可见窗口、取 DWM 扩展边框、排除 cloaked |
| `ScreenGeometry` / `ScreenObserver` | `Win32Screen` + Overlay 的 `WM_DISPLAYCHANGE` | 主屏 + 工作区 |
| `OverlayPanel` | `OverlayWindow` | 分层窗口 + `UpdateLayeredWindow` |
| `SceneRenderer`（SpriteKit 节点复用） | `ScenePainter` + `Gdiplus` + `CWindowfolkWin` | 立即模式整幅重画 |
| `GameLoop` | `App` + `main.swift` | `SetTimer` 驱动，按 `nextRate` 换档 |
| `RenderGate` | `App.swift` 内联 | `WorldView` 相等 + 动画 tick 判断是否跳过重绘 |
| `HitTestTimer` / `PointerBridge` | `OverlayWindow.reportPointer` + 动态 `WS_EX_TRANSPARENT` | 见「已知差异」 |
| `StatusMenu` | `TrayIcon` | `Shell_NotifyIcon` + 右键菜单，命令走 `WM_COMMAND` |
| `SaveController` | `SaveController` + `SaveLocation` | 目录改为 `%LOCALAPPDATA%` |
| `KeychainSecretStore` | `CredentialSecretStore` | Windows 凭据管理器 + DPAPI |
| `URLSessionLLMClient` | `Win32LLMClient` | 同样用 URLSession，ephemeral，不跟随重定向 |
| `ThoughtCoordinator` | `ThoughtCoordinator` | 原样复制 |
| `EventLogWriter` | `EventLogWriter` | 原样复制，路径改 `%LOCALAPPDATA%` |
| `DiaryWindowController` + `DiaryView` | `DiaryWindow` | Win32 控件 + 自绘 |
| `SettingsWindowController` + `SettingsView` | `SettingsWindow` | 同上 |
| `FullscreenDetector`（在 Core 里） | 复用同一个 | 只有入参来源不同 |

## 未完成 / 已知问题

### 1. 交互没有真实点击验证（最需要补）

拖木板、拖梯子、放椅子、点「写今天的日记」、托盘菜单点选——这些**代码路径都在**
（指针事件 → `FrameInput.pointer` → Core 的 `handlePointer`），但没在这个环境里用鼠标真点过。
渲染和接线是用离屏导出 + 真实截屏确认的，不等于点得动。

建议接手第一件事：开两个窗口，从工具箱左半格拖一块木板到两个窗口之间，看能不能架起来。

### 2. 托盘图标默认在 `^` 折叠区里

`Shell_NotifyIconW` 返回 ok（`tray: ... -> ok`），但 Win 11 把新图标收进折叠区，看不见 →
"这程序怎么退出"就卡住了。要么在首次运行时弹一次气泡提示，要么做一次「把图标钉出来」的引导。

### 3. 全屏检测是近似实现

macOS 用窗口列表 + 全屏标记判断；Windows 侧用前台进程 PID + 该进程窗口是否覆盖整屏。
单显示器上够用，**多显示器 / 独占全屏游戏没验证过**。

### 4. 其它

- **DPI 缩放**：只在 100% 缩放下看过。程序里做了「减主屏原点 + 除 DPI 缩放」，但 150%/200%
  没实测。
- **v1 → v2 存档迁移**：Core 有这段逻辑和测试，但 Windows 侧没手工验过真实旧存档。
- **LLM 真调用**：没有 API key，只验证了请求构造、凭据存取、超时与错误分支。真发 HTTPS 请求
  可能撞上 corelibs-foundation 的 TLS 问题。
- **日记/设置窗口的细节**：滚动条位置、Tab 顺序、焦点框只在 1x 下目测过。
- **打包**：还没做 `.exe` + `Assets` 的分发包装（现在必须靠 `run-app-hidden.cmd` 设环境变量）。

## 踩过的坑（按症状查，能省一天）

**1. 测试 runner 直接退出，没有任何汇总行**
→ Windows 版 Foundation 对 443 个命名时区里有 **112 个**不认（`Europe/Kyiv`、`Africa/Ceuta`、
`America/Coyhaique`、`Pacific/Kanton`…）。对这些时区，任何 `DateFormatter` /
`ISO8601DateFormatter` 的 `string(from:)` 都会解引用空的 ICU 时区对象，进程当场退出——
连 `dateFormat = "yyyy"` 这种不含时区字段的模板也一样。`Calendar`、`secondsFromGMT`、
`abbreviation(for:)` 都正常。
→ 解法：`EventCodec.formatTime` 的 Windows 分支用 `Calendar(.gregorian)` 取分量 +
`secondsFromGMT(for:)` 拼偏移。

**2. 画完屏幕全空**
→ GDI+ 结果还在内部缓冲区。`present()` 前必须 `GdipFlush(..., FlushIntentionSync)`。

**3. 朝左的精灵完全不画**
→ `GdipScaleWorldTransform(-1,1)` 和三点镜像 `GdipDrawImagePointsRect` 在预乘 alpha 的
目标上都不出图。改成 `wf_image_mirrored` 逐行翻转整张 sheet，并把
`frameIndex = frames-1-frameIndex`（整张翻转会反转帧顺序）。

**4. 日记 / 小心思 / 设置保存永远不完成**
→ 主循环用 `GetMessageW` 时不推 Foundation 主队列，`@MainActor` 续体永远不恢复。
→ 解法：每轮 `DispatchMessageW` 后补一次 `RunLoop.main.run(until: Date())`。
**这条最容易埋雷：程序看起来在跑，功能全是空转。**

**5. `undefined symbol: __imp_hypot`**
→ 工具链用 `-MD` 编译，代码通过 IAT 引用 `hypot`，静态 CRT 里没有导入符号。
→ `setup/install-imp-hypot.sh` 生成 846 字节的 `imp_hypot.lib` 塞进 SDK 库目录。
**换机器/重装工具链都要重跑。**

**6. 美术全是占位方块**
→ PNG 在 `windowfolk-upstream/Assets/`，不在 `.build` 里。要设 `WINDOWFOLK_ASSETS`，
或让 cwd 下有 `Assets/`。不设不报错，静默降级成占位图。

**7. 自检模式截完图不退出**
→ `PostQuitMessage` 只对调用线程的消息队列生效。改成向 Overlay 窗口 `PostMessageW` 自定义消息。

**8. 双击启动后程序"消失"**
→ exe 是控制台子系统，`run-app.cmd` 会留一个黑窗口，**关掉它程序就退**。
→ `run-app-hidden.cmd` 用 `Start-Process -WindowStyle Hidden` 启动。

**9. `WM_PRINT` 截图里没有按钮**
→ 自己处理 `WM_PRINT` 会吃掉子控件绘制。只处理 `WM_PRINTCLIENT`，`WM_PRINT` 交回
`DefWindowProc`。

**10. Swift 6 并发检查的几个坑**
→ `HWND_TOPMOST` 是 `((HWND)-1)` 宏，Swift 拿不到，自己写 `var hwndTopMost: HWND? { HWND(bitPattern: -1) }`
（写成 `let` 会报 not concurrency-safe）。
→ `static var` 要 `nonisolated(unsafe)`。
→ `struct` 不能写 `deinit`，`GpImage` 得是 `class`。

**11. 批量脚本编码**
→ `.cmd` 里写中文会被按 GBK 解析，直接报"不是内部或外部命令"。Windows 批处理一律用 ASCII。

**12. 新克隆的仓库编译通过，但 exe 一跑就崩**
→ `error while loading shared libraries: BlocksRuntime.dll`。`swift build` 只产出 exe，
Swift 运行时那 187 个 DLL 留在工具链里；`swift run` 能跑是因为它临时改了 PATH。
→ `scripts/copy-runtime-dlls.sh` 把 `$TOOLCHAIN_BIN/*.dll` 复制到产物目录，
`scripts/build.sh` 已经把这步串进去了。**别只跑 `swift build`。**

**13. `git push` 报 `CONNECT tunnel failed, response 502`**
→ 代理拦了 `github.com:443`，但 `ssh.github.com:443` 直连是通的。
→ 在 `~/.ssh/config` 里把 `Host github.com` 的 `HostName` 指向 `ssh.github.com`、
`Port` 443，之后 `git clone git@github.com:...` 和 `push` 自动走这条通道。
→ 症状迷惑点：`git ls-remote` 会偶发成功（代理偶尔放行，8 次里中 2 次），
别拿一次成功当网络正常，要连试多次。

## 关键决策（以及为什么）

| 决策 | 理由 |
|---|---|
| 绘制用立即模式，不复刻 SpriteKit | 每帧整幅重画 ≈ SpriteKit 的节点树更新，代码少一半；3200 行里 412 行就是渲染器 |
| 分层窗口 + `UpdateLayeredWindow(ULW_ALPHA)` | 唯一能做到"全屏透明 + 真 alpha + 不进任务栏"的组合 |
| 鼠标穿透用**动态** `WS_EX_TRANSPARENT` | 常开就无法拖工具箱；按 Core 的 `interactive` 状态逐帧切换 |
| 坐标不翻转 | Core 与 Win32 都是 y 向下，只需"减主屏原点 + 除 DPI 缩放" |
| 凭据存 Windows 凭据管理器 | 对应 macOS 钥匙串；比自造加密文件更接近原版语义 |
| 存档目录用 `%LOCALAPPDATA%` | 对齐 macOS 的 `Application Support`（不是 Roaming） |
| `windowfolk-core/` 不入库 | 它是 upstream 的严格子集副本，靠 `scripts/make-core-copy.sh` 重建，避免两份漂移 |

## 明天从哪开始

```bash
git clone git@github.com:xhhh000/windowfolk-windows.git
cd windowfolk-windows
bash setup/install-imp-hypot.sh      # 一次性
source ./swift-env.sh
bash scripts/build.sh                # 编译 + 复制运行时 DLL
cd windowfolk-upstream && swift test --no-parallel -j 1
```

跑绿之后，按「未完成」的 1 → 2 → 3 顺序推进。第 1 条（真实点击）最值钱，其余都是打磨。

> 已用「克隆一份到干净目录 + 只跑仓库里的脚本」验证过这条链路：编译通过、
> 187 个运行时 DLL 拷齐、`--probe` 能读 45 张素材、窗口表正常。
