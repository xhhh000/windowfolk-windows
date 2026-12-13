import Foundation
import WindowfolkCore
import WinSDK

/// Windowfolk for Windows 的入口。
///
/// `--probe`：只打印诊断（屏幕信息、窗口枚举、几步 `WorldEngine` 输出）后退出。
/// 不带参数：建 Overlay、跑主循环，按 `WorldView` 实时绘制。
@MainActor
func runApp() -> Int32 {
    _ = SetProcessDpiAwareness(PROCESS_PER_MONITOR_DPI_AWARE)
    guard Gp.start() else {
        FileHandle.standardError.write(Data("GDI+ 初始化失败\n".utf8))
        return 1
    }
    defer { Gp.stop() }

    let args = Set(CommandLine.arguments.dropFirst())
    guard let screen = Win32Screen.current() else {
        FileHandle.standardError.write(Data("没有可用显示器\n".utf8))
        return 1
    }

    if args.contains("--probe") {
        return runProbe(screen: screen)
    }
    if let index = CommandLine.arguments.firstIndex(of: "--dump-ui"),
       index + 1 < CommandLine.arguments.count {
        return runUiDump(screen: screen, directory: CommandLine.arguments[index + 1])
    }
    if let index = CommandLine.arguments.firstIndex(of: "--dump"),
       index + 1 < CommandLine.arguments.count {
        return runDump(screen: screen, path: CommandLine.arguments[index + 1])
    }

    let app = App(screen: screen)
    if let index = CommandLine.arguments.firstIndex(of: "--shot"),
       index + 1 < CommandLine.arguments.count {
        app.shotPath = CommandLine.arguments[index + 1]
    }
    if args.contains("--write-diary") {
        app.writeDiaryOnStart = true
    }
    if let index = CommandLine.arguments.firstIndex(of: "--shot-ui"),
       index + 1 < CommandLine.arguments.count {
        app.shotUIPath = CommandLine.arguments[index + 1]
    }
    guard app.prepare() else {
        FileHandle.standardError.write(Data("Overlay 创建失败\n".utf8))
        return 1
    }
    app.start()
    print("Windowfolk 已启动：屏幕 \(Int(screen.info.frame.width))×\(Int(screen.info.frame.height)) "
          + "缩放 \(screen.scale)。在托盘图标上右键退出。")

    // 消息循环。`WM_TIMER` 由 Overlay 的窗口过程转成主循环的一帧。
    // 每轮补一次 `RunLoop.main`：Win32 的 `GetMessage` 不知道 Foundation 的主队列，
    // 不跑一下它，Swift 并发的 `@MainActor` 续体（日记、小心思、设置保存）永远不会恢复。
    var message = MSG()
    while GetMessageW(&message, nil, 0, 0) {
        TranslateMessage(&message)
        DispatchMessageW(&message)
        RunLoop.main.run(until: Date())
    }
    app.finish()
    return 0
}

/// 阶段 2 的诊断输出：屏幕、真实窗口表，以及几步 `WorldEngine` 的结果。
@MainActor
private func runProbe(screen: Win32Screen) -> Int32 {
    let constants = Tunables()
    var source = Win32WindowSource(screen: screen, minSize: constants.minWindowSize)
    let poll = source.poll()

    print("屏幕: frame=\(screen.info.frame) visible=\(screen.info.visibleFrame) scale=\(screen.scale)")
    switch poll {
    case let .success(eligible, existingIDs):
        print("屏上合格窗口: \(eligible.count)，现存窗口 ID: \(existingIDs.count)")
        for w in eligible.prefix(15) {
            print(String(format: "  z=%2d id=%4u %-28@ %.0f,%.0f %.0fx%.0f",
                         w.zIndex, w.id, w.ownerName as NSString,
                         w.frame.minX, w.frame.minY, w.frame.width, w.frame.height))
        }
    case .failure:
        print("窗口列表读取失败")
    }

    let assets = Assets()
    print("素材目录: \(assets.directory ?? "<未找到，使用占位>")，已加载 \(assets.loadedCount) 项")

    let engine = WorldEngine(constants: constants, clockStart: Date(), screen: screen.info)
    var now = Date()
    for i in 0..<5 {
        let input = FrameInput(poll: source.poll(), screen: screen.info, now: now)
        let out = engine.step(input)
        print("step \(i): surfaces=\(out.view.surfaces.count) residents=\(out.view.residents.count) rate=\(out.nextRate)")
        for r in out.view.residents {
            print("   resident \(r.id) state=\(r.state) pos=\(String(describing: r.position))")
        }
        now = now.addingTimeInterval(1.0 / 30.0)
    }
    return 0
}

/// 把设置窗口与日记窗口（有日记 / 空状态）各导出一张 BMP（`--dump-ui <dir>`）：
/// 窗口不必可见，用 `WM_PRINT` 画进内存位图，便于逐项核对界面。
@MainActor
private func runUiDump(screen: Win32Screen, directory: String) -> Int32 {
    func trace(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
    let target = URL(fileURLWithPath: directory, isDirectory: true)
    try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    let dataDirectory = FileEventSink.defaultDirectory() ?? target
    trace("dump-ui: 设置来自 \(dataDirectory.path)")

    let model = LLMSettingsModel(store: FileLLMSettingsStore(directory: dataDirectory),
                                 secrets: CredentialSecretStore())
    trace("dump-ui: 设置 endpoint=\(model.settings.endpoint.isEmpty ? "<空>" : model.settings.endpoint) "
          + "model=\(model.settings.model.isEmpty ? "<空>" : model.settings.model) "
          + "hasKey=\(model.apiKey.isEmpty ? "否" : "是") issues=\(model.issues.count)")

    let settingsWindow = SettingsWindow(model: model)
    let settingsPath = target.appendingPathComponent("settings.bmp").path
    trace(settingsWindow.snapshot(to: settingsPath) ? "dump-ui: 已导出 \(settingsPath)"
                                                     : "dump-ui: 设置窗口导出失败")

    let diaryWindow = DiaryWindow()
    let sample = App.sampleDiary()
    diaryWindow.update(sample, loaded: true)
    let diaryPath = target.appendingPathComponent("diary.bmp").path
    trace(diaryWindow.snapshot(to: diaryPath)
          ? "dump-ui: 已导出 \(diaryPath)（\(sample.count) 篇）" : "dump-ui: 日记窗口导出失败")

    // 长列表：验证滚动条与超出视口时的排版。
    let longWindow = DiaryWindow()
    let longEntries = (0..<24).map { index -> DiaryEntry in
        let day = LocalDate.of(Date().addingTimeInterval(-Double(index / 4) * 86_400), timeZone: .current)
        let resident: ResidentID = index % 2 == 0 ? .a : .b
        return DiaryEntry(date: day, resident: resident,
                          text: "第 \(index + 1) 篇：今天从窗口走到另一边，路上跨了三块木板，"
                              + "回来的时候天已经暗下来了，桌面上只剩下屏幕的光。",
                          method: .template)
    }
    longWindow.update(longEntries, loaded: true)
    let longPath = target.appendingPathComponent("diary-long.bmp").path
    trace(longWindow.snapshot(to: longPath) ? "dump-ui: 已导出 \(longPath)（\(longEntries.count) 篇）"
                                            : "dump-ui: 长列表导出失败")

    let emptyWindow = DiaryWindow()
    emptyWindow.update([], loaded: true)
    let emptyPath = target.appendingPathComponent("diary-empty.bmp").path
    trace(emptyWindow.snapshot(to: emptyPath) ? "dump-ui: 已导出 \(emptyPath)（空状态）"
                                              : "dump-ui: 空状态导出失败")
    trace("dump-ui: 屏幕 \(Int(screen.info.frame.width))×\(Int(screen.info.frame.height))")
    return 0
}

/// 离屏渲染一帧并存成 BMP（`--dump <path>`）：不开窗口也能检查绘制结果。
@MainActor
private func runDump(screen: Win32Screen, path: String) -> Int32 {
    func trace(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
    let constants = Tunables()
    var source = Win32WindowSource(screen: screen, minSize: constants.minWindowSize)
    let assets = Assets()
    trace("dump: 素材 \(assets.loadedCount) 项 @ \(assets.directory ?? "-")")
    let painter = ScenePainter(assets: assets, constants: constants, scale: screen.scale)
    let engine = WorldEngine(constants: constants, clockStart: Date(), screen: screen.info)

    // 画布直接用自己分配的 DIB 内存：既能交给 UpdateLayeredWindow，也能直接导出。
    let frame = screen.pixelFrame
    let width = Int(frame.width)
    let height = Int(frame.height)
    let stride = width * 4
    let bits = UnsafeMutableRawPointer.allocate(byteCount: stride * height, alignment: 64)
    defer { bits.deallocate() }
    memset(bits, 0, stride * height)
    guard let canvas = GpCanvas(bits: bits, width: width, height: height) else {
        trace("dump: 离屏画布创建失败")
        return 1
    }
    canvas.setSmooth(true)

    var output: StepOutput?
    var now = Date()
    // 先跑 30 帧让居民从出生位置走到稳定状态。
    for _ in 0..<30 {
        output = engine.step(FrameInput(poll: source.poll(), screen: screen.info, now: now))
        now = now.addingTimeInterval(1.0 / 30.0)
    }
    guard var view = output?.view else { return 1 }
    view.showSurfaces = true   // 同时导出路面调试线，便于核对 Ground 与窗沿
    trace("dump: 开始绘制")
    canvas.clear()
    painter.paint(view, into: canvas, time: 1.0)
    trace("dump: 绘制完成，导出 \(width)×\(height)")
    let ok = ImageDump.writeBMP(bits: bits, width: width, height: height, to: path)
    trace("dump: 路面 \(view.surfaces.count) 条，居民 \(view.residents.count) 位，"
          + "木板 \(view.planks.count)，梯子 \(view.ladders.count)，物件 \(view.items.count)，Decor \(view.decors.count)")
    trace(ok ? "dump: 已导出 \(path)" : "dump: 导出失败")
    return ok ? 0 : 1
}

exit(runApp())
