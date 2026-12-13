# Windowfolk for Windows

把 macOS 桌面应用 **Windowfolk**（[原项目](https://github.com/HY-love-sleep/windowfolk)，MIT）移植到
Windows 的工程。

界面效果是：你的应用窗口上沿变成路面，窗口之间的空隙变成峡谷，两只小居民（银渐层小猫「都都」、
金丝熊「嘟嘟」）在上面走来走去；你从右下角工具箱拖木板架桥、拖梯子跨高度，它们才能互相串门、
送花、坐下、在夜里睡觉。

移植策略是**核心玩法一行不改**：原版 60 个文件在 Swift for Windows 上原样编译，只重写依赖
Apple 私有框架的外壳（窗口读取、Overlay 渲染、托盘、存档、钥匙串）。

> 当前状态、已完成/未完成清单、踩过的坑，都在 **[HANDOVER.md](HANDOVER.md)**。
> 阶段性施工计划在 **[PORT-PLAN.md](PORT-PLAN.md)**。

## 目录结构

```
windowfolk-upstream/     移植后的完整 SwiftPM 包（核心 + Win32 外壳 + 测试）
  Sources/WindowfolkCore/    原版核心，原样编译（仅 1 处 Windows 分支，见 HANDOVER）
  Sources/CWindowfolkWin/    GDI+ 的 C 封装（Swift 无法 import gdiplus.h）
  Sources/WindowfolkWin/     Win32 外壳：窗口/Overlay/托盘/设置/日记
  Sources/Windowfolk/        原版 macOS 外壳，仅作对照，不参与 Windows 编译
  Tests/                     原版测试，全部通过
  Assets/                    45 张 PNG 美术资源
windowfolk-core/         只含核心 + 测试的同源副本，由 scripts/make-core-copy.sh 生成（不入库）
swift-property-based/    测试用的属性测试库，本地依赖（vendored）
setup/                   imp_hypot.lib 的生成脚本（见下）
scripts/                 逐套件跑测试、重建核心副本
ui/                      截图证据（设置窗口、日记窗口、桌面上实际合成的工具箱）
test-run-final.txt       最后一次全量测试的完整输出
legacy/                  早期 PowerShell 原型，不是移植版，仅留档
```

## 在新机器上从零跑起来

前提：Windows 10/11 x64，Git Bash，Python 3（只有重新解包 MSVC 时才用到）。

### 1. 装 Swift for Windows（免管理员）

去 [swift.org/install/windows](https://www.swift.org/install/windows/) 下安装器，装成**当前用户**
（默认路径 `%LOCALAPPDATA%\Programs\Swift`）就不需要管理员权限。验证：

```bash
ls "$LOCALAPPDATA/Programs/Swift/Toolchains"/*/usr/bin/swift.exe
```

参考版本：工具链 6.4.3，`Windows.platform/6.4.3/Windows.platform`。

### 2. 准备 MSVC 头文件与 Windows SDK

Swift 自己的 SDK 里没有 C 标准库头文件，编译 C 目标（GDI+ 封装）和链接都要 MSVC 的
include/lib。三选一：

- **A. 从旧机器整个复制**（最省事）：把 `msvc-tools/` 和 `msvc-sdk/` 两个目录拷过来。
  约 1.2 GB，`swift-env.sh` 会自动按 `<仓库>/msvc-tools/unpack/VC/Tools/MSVC/*` 和
  `<仓库>/msvc-sdk/c/Include/*` 去探测，不用改任何配置。
- **B. 重新下载解包**：用仓库里的 `vsdownload.py`（Martin Storsjö 的脚本，已附带）
  把 MSVC 与 Windows SDK 下到这两个目录。具体开关以 `python vsdownload.py --help` 为准，
  目标是产出同样的目录布局。
- **C. 用已安装的 Visual Studio**：在「x64 Native Tools 命令提示符」里启动 Git Bash
  再 `source ./swift-env.sh`。脚本发现仓库里没有解包目录时，会沿用你已设好的 `INCLUDE`/`LIB`。

验证：

```bash
source ./swift-env.sh
echo "$SDKROOT"     # 应指向 .../Windows.sdk
echo "$INCLUDE"     # 应有 6 段
echo "$LIB"         # 应有 3 段
```

### 3. 补 `imp_hypot.lib`（一次性）

工具链用 `-MD` 编译，生成的代码要通过 IAT 引用 `hypot`，而链接用的静态 CRT 里没有
`__imp_hypot`，所以不做这一步每个 build 都会报 `undefined symbol: __imp_hypot`。

```bash
bash setup/install-imp-hypot.sh
```

脚本会编译 `setup/imp_stub.c`、打成 `imp_hypot.lib`（846 字节）放进 Swift SDK 的库目录。
**重装 Swift 工具链后需要再跑一次。**

### 4. 编译

```bash
bash scripts/build.sh
```

等价于 `cd windowfolk-upstream && swift build` 再复制运行时 DLL——**两步都要做**：
`swift build` 只产出 exe，Swift 运行时那 187 个 DLL 还在工具链里。不复制过去，直接双击
exe 会报 `error while loading shared libraries: BlocksRuntime.dll`；`swift run` 能跑是因为它
临时把工具链加进了 PATH。

产物：`.build/out/Products/Debug-windows-x86_64/WindowfolkWin.exe`。

### 5. 运行

双击仓库根目录的 **`run-app-hidden.cmd`**（不弹黑窗）。它会设好 `WINDOWFOLK_ASSETS` 再启动。

> 素材目录是必须的：PNG 在 `windowfolk-upstream/Assets/`，不在 `.build` 里。不设这个变量，
> 所有美术都会退化成占位方块，但程序照样跑——很容易误判成"没生效"。
>
> `run-app.cmd` 是同一个程序但保留控制台窗口，方便看日志；**关掉那个黑窗口程序就退出了**。

### 6. 测试

```bash
cd windowfolk-upstream
swift test --no-parallel -j 1
```

预期输出：`Test run with 605 tests in 141 suites passed`，约 2 分钟。
（`-j 1` 不是串行开关，必须同时给 `--no-parallel`，否则会并行跑。）

## 常用命令

| 命令 | 作用 |
|---|---|
| `source ./swift-env.sh` | 每个新终端都要先执行 |
| `bash scripts/build.sh` | 编译 + 复制运行时 DLL（推荐） |
| `bash scripts/build.sh --tests` | 同上，并编译测试目标 |
| `swift test --no-parallel -j 1` | 全量测试（在 `windowfolk-upstream/` 里） |
| `bash scripts/copy-runtime-dlls.sh` | 只补拷运行时 DLL |
| `bash scripts/run-suites.sh` | 逐套件跑，定位让 runner 崩掉的套件 |
| `bash scripts/run-suites.sh core` | 同上，但只跑核心（需先 `bash scripts/make-core-copy.sh`） |
| `bash scripts/make-core-copy.sh` | 从 upstream 重新生成 `windowfolk-core/` |

## 自检开关

不用盯着屏幕，用这些参数可以直接验证各层是否正常：

| 参数 | 作用 |
|---|---|
| `--probe` | 打印屏幕信息、窗口表、几帧 `WorldEngine` 状态后退出 |
| `--dump <bmp>` | 离屏渲染一帧导出 BMP，不开窗口 |
| `--shot <bmp>` | 3.5 秒后截整屏（含 Overlay 合成结果）再退出 |
| `--dump-ui <dir>` | 导出设置窗口、日记窗口（有内容/长列表/空状态）四张图 |
| `--shot-ui <bmp>` | 打开两个窗口并排后截整屏 |
| `--write-diary` | 走一遍真实日记批次（读 `events.jsonl` → 写 `diary.jsonl`）后退出 |

例：

```bash
./windowfolk-upstream/.build/out/Products/Debug-windows-x86_64/WindowfolkWin.exe --probe
```

## 运行期数据

存档、事件、日记、LLM 设置都在：

```
%LOCALAPPDATA%\Windowfolk\
  world.json      世界状态（关掉再开接着玩）
  events.jsonl    事件流（每行一个事件）
  diary.jsonl     生成的日记
  llm-settings.json  LLM 服务地址/模型/开关（不含密钥）
```

API Key 不落盘明文，存在 **Windows 凭据管理器**（`Credential Manager` → 普通凭据 →
`Windowfolk/llm-api-key`），对应 macOS 版的钥匙串。

## 许可

原项目 MIT，见 `windowfolk-upstream/LICENSE`。本移植沿用同一许可。
