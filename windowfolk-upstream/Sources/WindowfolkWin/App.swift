import Foundation
import WindowfolkCore
import WinSDK

/// `HWND_TOPMOST` 是 `((HWND)-1)` 宏，Swift 侧拿不到，这里自己造一个。
private var hwndTopMost: HWND? { HWND(bitPattern: -1) }

/// 主循环（对应 macOS 的 `GameLoop` + `AppDelegate`）：轮询窗口 → `WorldEngine.step` → 绘制 → 提交。
///
/// 定时器用 Win32 `SetTimer`，按 `StepOutput.nextRate` 切换间隔；
/// 鼠标穿透用 `WS_EX_TRANSPARENT` 动态开关（对应 macOS 的 `ignoresMouseEvents`）。
@MainActor
final class App {
    private let constants = Tunables()
    private(set) var screen: Win32Screen
    private var source: Win32WindowSource
    private let overlay: OverlayWindow
    private let painter: ScenePainter
    private let engine: WorldEngine
    /// 存档（启动读、每满 Autosave_Interval 写、退出同步写）。
    private let save: SaveController
    /// 事件记录（每帧把 `StepOutput.events` 交给它在后台追加）。
    private let eventLog: EventLogWriter?
    private var tray: TrayIcon?

    /// v2 LLM 设置（`settings.json` 与凭据管理器中的 API Key）。
    private var settingsModel: LLMSettingsModel?
    private var settingsWindow: SettingsWindow?
    /// 日记批次调度（Requirement 13）。强引用：主循环和日记窗口都不持有它的所有权。
    private var diaryCoordinator: DiaryCoordinator?
    /// 小心思请求的调度（Requirement 12.5、14.10）。
    private var thoughtCoordinator: ThoughtCoordinator?
    /// 上一帧的本地日期；第一帧之前为 nil。
    private var lastLocalDate: LocalDate?

    /// 每帧交给 `step` 的鼠标事件与命令。
    private var pendingPointer: [PointerEvent] = []
    private var pendingCommands: [Command] = []
    /// 当前轮询档位与定时器句柄。
    private var currentRate: PollRate = .active
    private var timerID: UINT_PTR = 0
    /// 最近一帧的世界快照，用于命中检测（鼠标穿透）。
    private var view: WorldView?
    /// 渲染门：画面与动画帧都没变时跳过重绘（Requirement 29.1）。
    private var lastView: WorldView?
    private var lastAnimationTick = -1
    private var needsRender = true
    /// 世界是否因前台应用全屏而隐藏（Requirement 23.1、23.2）。
    private var isWorldHidden = false

    private static let timerIDBase: UINT_PTR = 1
    /// 自检结束后请求退出用的自定义消息（发给 Overlay，保证落在消息循环所在线程）。
    private static let quitMessage: UINT = UINT(WM_APP) + 2

    /// 请求退出：先同步存档再结束消息循环。
    private func requestQuit() {
        FileHandle.standardError.write(Data("quit: 请求退出（线程 \(Thread.isMainThread ? "主" : "非主")）\n".utf8))
        guard let hwnd = overlay.hwnd else {
            PostQuitMessage(0)
            return
        }
        _ = PostMessageW(hwnd, Self.quitMessage, 0, 0)
    }

    init(screen: Win32Screen) {
        self.screen = screen
        let assets = Assets()
        print("素材目录: \(assets.directory ?? "<未找到，使用占位>")，已加载 \(assets.loadedCount) 项")
        painter = ScenePainter(assets: assets, constants: constants, scale: screen.scale)
        source = Win32WindowSource(screen: screen, minSize: constants.minWindowSize)
        overlay = OverlayWindow(screen: screen)

        let controller = SaveController.makeDefault(interval: constants.autosaveInterval)
        save = controller
        let restored = controller.loadAtLaunch()
        print("存档: \(SaveLocation.directory) — \(restored == nil ? "首次开局" : "已恢复")")
        engine = WorldEngine(constants: constants, clockStart: Date(), screen: screen.info,
                             restored: restored)

        let eventLog = EventLogWriter.makeDefault()
        self.eventLog = eventLog
        print("事件记录: \(eventLog == nil ? "<无数据目录，跳过>" : "已启用")")
        makeLLMComponents(eventLog: eventLog)
    }

    /// 组装 v2 的 LLM 设置、设置窗口、日记与小心思（Requirement 11.2、13.12）。
    /// 数据目录为 `%LOCALAPPDATA%\Windowfolk\`（`settings.json`、`diary.jsonl`、`events.jsonl` 都在这里）；
    /// 无法确定目录时不提供设置和日记，世界照常运行。
    private func makeLLMComponents(eventLog: EventLogWriter?) {
        guard let directory = FileEventSink.defaultDirectory() else { return }
        let settingsStore = FileLLMSettingsStore(directory: directory)
        let secrets = CredentialSecretStore()
        let model = LLMSettingsModel(store: settingsStore, secrets: secrets)
        let client = Win32LLMClient()
        settingsModel = model
        settingsWindow = SettingsWindow(model: model)

        if let diary = DiaryCoordinator.makeDefault(eventLog: eventLog, settings: settingsStore,
                                                    secrets: secrets, client: client) {
            diaryCoordinator = diary
            // 启动补写早于今天、缺日记的日期（Requirement 13.3）。不阻塞启动。
            Task { await diary.startup() }
        }
        thoughtCoordinator = ThoughtCoordinator(client: client, settings: model)
    }

    /// 自检用：启动后延时截屏并退出（`--shot <path>`）。
    var shotPath: String?
    /// 自检用：打开两个窗口后截屏（`--shot-ui <path>`）。
    var shotUIPath: String?
    /// 自检用：启动后补写并写一篇今天的日记，然后退出（`--write-diary`）。
    var writeDiaryOnStart = false
    private static let shotTimerID: UINT_PTR = 2
    private static let shotUIDelay: UINT = 2500
    private static let shotDelay: UINT = 3500

    /// 建窗口并挂上回调；失败时返回 false。
    func prepare() -> Bool {
        overlay.onPointer = { [weak self] event in
            // 低频档位下收到按下事件立即走一帧，`step` 看到指针后会给出 `.active`。
            guard let self else { return }
            self.pendingPointer.append(event)
            if case .down = event, self.currentRate == .idle { self.tick() }
        }
        overlay.onDisplayChange = { [weak self] in self?.displayDidChange() }
        overlay.onTimer = { [weak self] identifier in
            guard let self else { return }
            if identifier == Self.shotTimerID {
                self.takeShot()
            } else {
                self.tick()
            }
        }
        guard overlay.create() else { return false }

        if let hwnd = overlay.hwnd {
            let tray = TrayIcon(hwnd: hwnd)
            tray.onToggleSurfaces = { [weak self] in
                guard let self else { return }
                // 与 macOS 一致：交给 Core 的 `toggleSurfaces` 命令，勾选状态取自 `WorldView`。
                self.pendingCommands.append(.toggleSurfaces)
                self.tick()
            }
            tray.onShowDiary = { [weak self] in self?.showDiary() }
            tray.onShowSettings = { [weak self] in self?.showSettings() }
            tray.nextFlowerGiver = { [weak self] in
                guard let self else { return .a }
                return WishDirector.nextFlowerGiver(self.engine.state.wishes)
            }
            tray.onCommand = { [weak self] command in
                guard let self, let core = Self.coreCommand(command) else { return }
                self.pendingCommands.append(core)
                self.tick()
            }
            tray.onQuit = { [weak self] in
                self?.quit()
            }
            tray.install()
            self.tray = tray
            overlay.onRawMessage = { [weak tray, weak self] message, wparam, lparam in
                if message == Self.quitMessage {
                    FileHandle.standardError.write(Data("quit: 收到退出消息\n".utf8))
                    self?.quit()
                    return 0
                }
                return tray?.handle(message, wparam, lparam)
            }
        }
        return true
    }

    /// 托盘菜单命令 → Core 命令（心愿命令带上对应的 Wisher，送花由 Core 取下一位 Giver）。
    private static func coreCommand(_ command: TrayIcon.Command) -> Command? {
        switch command {
        case .debugSeek: return .debugSeek
        case .debugGiveFlower: return .debugGiveFlower
        case .fastForward: return .fastForward
        case .resetWorld: return .resetWorld
        case .unlockAllDecor: return .unlockAllDecor
        case .dayNightAuto: return .setDayNight(.auto)
        case .dayNightDay: return .setDayNight(.day)
        case .dayNightNight: return .setDayNight(.night)
        case .wishFlower: return .triggerWish(.flower, nil)
        case .wishChairA: return .triggerWish(.chair, .a)
        case .wishChairB: return .triggerWish(.chair, .b)
        case .wishLampA: return .triggerWish(.lamp, .a)
        case .wishLampB: return .triggerWish(.lamp, .b)
        case .wishVisitA: return .triggerWish(.visit, .a)
        case .wishVisitB: return .triggerWish(.visit, .b)
        case .wishChaseA: return .triggerWish(.chase, .a)
        case .wishChaseB: return .triggerWish(.chase, .b)
        default: return nil
        }
    }

    /// 托盘「日记」：打开（或前置）Diary_Window 并读取最新列表。
    private func showDiary() {
        guard let diaryCoordinator else {
            FileHandle.standardError.write(Data("日记: 没有数据目录，无法读取 diary.jsonl\n".utf8))
            return
        }
        Task { await diaryCoordinator.showWindow() }
    }

    /// 托盘「设置…」。
    private func showSettings() {
        settingsWindow?.show()
    }

    /// 退出：同步存档、写入设置并移除托盘图标（Requirement 1.9、22.1）。
    /// 重复调用只保存一次。
    func finish() {
        guard !finished else { return }
        finished = true
        stop()
        thoughtCoordinator?.cancelAll()
        settingsModel?.flush()
        save.saveNow(engine.makeSave(now: Date()))
        tray?.remove()
    }

    private var finished = false

    /// 托盘菜单的「退出」。
    private func quit() {
        finish()
        PostQuitMessage(0)
    }

    func start() {
        schedule(rate: currentRate)
        tick()
        if writeDiaryOnStart {
            Task { @MainActor in await self.runDiaryCheck() }
        }
        if shotPath != nil {
            _ = SetTimer(overlay.hwnd, Self.shotTimerID, Self.shotDelay, nil)
        }
        if shotUIPath != nil {
            _ = SetTimer(overlay.hwnd, Self.shotTimerID, Self.shotUIDelay, nil)
        }
    }

    /// 自检：走一遍真实的日记批次（读 `events.jsonl` → 生成 → 写 `diary.jsonl`），然后退出。
    private func runDiaryCheck() async {
        func trace(_ text: String) {
            FileHandle.standardError.write(Data(("diary-check: " + text + "\n").utf8))
        }
        guard let diary = diaryCoordinator else {
            trace("没有日记协调器（数据目录不可用）")
            requestQuit()
            return
        }
        await diary.startup()
        trace("启动补写完成")
        await diary.writeToday()
        let list = await diary.entries()
        trace("写今天的日记完成，共 \(list.count) 篇；目录 \(SaveLocation.directory)")
        for entry in list.prefix(4) {
            trace("  \(entry.date) \(ResidentName(entry.resident).rawValue) (\(entry.method)) "
                  + "\(entry.text.prefix(24))…")
        }
        requestQuit()
    }

    /// 截一张整屏图后退出，用来确认 Overlay 真的合成到了桌面上。
    private func takeShot() {
        if shotUIPath != nil {
            takeUIShot()
            return
        }
        guard let path = shotPath else { return }
        if let hwnd = overlay.hwnd {
            var rect = RECT()
            GetWindowRect(hwnd, &rect)
            let ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE)
            FileHandle.standardError.write(Data(("shot: 窗口可见=\(IsWindowVisible(hwnd)) "
                + "rect=\(rect.left),\(rect.top) \(rect.right - rect.left)×\(rect.bottom - rect.top) "
                + "layered=\((ex & LONG_PTR(WS_EX_LAYERED)) != 0) "
                + "alpha=\(overlay.isClickThrough ? "穿透" : "接收") "
                + "canvas=\(overlay.drawingCanvas != nil)\n").utf8))
        }
        if let view {
            let summary = view.residents.map { resident in
                "\(resident.id.rawValue):\(resident.state.rawValue)"
                    + "@\(resident.position.map { "\(Int($0.x)),\(Int($0.y))" } ?? "无")"
                    + "/\(resident.facing.rawValue)"
                    + (resident.isHidden ? "(隐藏)" : "")
            }
            FileHandle.standardError.write(Data(("shot: 居民 " + summary.joined(separator: " ")
                + "；路面 \(view.surfaces.count) 条；世界隐藏=\(isWorldHidden)\n").utf8))
        }
        let ok = ScreenCapture.capture(to: path)
        FileHandle.standardError.write(Data(("shot: " + (ok ? "已保存 \(path)" : "截屏失败") + "\n").utf8))
        requestQuit()
    }

    /// 打开设置与日记窗口，用示例日记填满列表，截屏后退出（`--shot-ui`）。
    /// 直接同步截屏：消息循环用 `GetMessageW`，`DispatchQueue.main.asyncAfter` 不会被执行。
    private func takeUIShot() {
        guard let path = shotUIPath else { return }
        func trace(_ text: String) {
            FileHandle.standardError.write(Data(("ui-shot: " + text + "\n").utf8))
        }
        settingsWindow?.show()
        if let window = diaryCoordinator?.window {
            let entries = Self.sampleDiary()
            window.update(entries, loaded: true)
            window.show()
            trace("日记窗口 \(window.hwnd == nil ? "创建失败" : "已显示")，示例日记 \(entries.count) 篇")
        } else {
            trace("没有日记协调器（数据目录不可用）")
        }
        // 两个窗口并排，方便在同一张截图里核对。
        let screenWidth = GetSystemMetrics(SM_CXSCREEN)
        let screenHeight = GetSystemMetrics(SM_CYSCREEN)
        // 放在桌面空白处（避开前台应用窗口，否则会被前台应用盖住）。
        if let handle = settingsWindow?.hwnd {
            _ = SetWindowPos(handle, hwndTopMost, 120, screenHeight - 460, 0, 0,
                             UINT(SWP_NOSIZE | SWP_SHOWWINDOW))
        }
        if let handle = diaryCoordinator?.window.hwnd {
            _ = SetWindowPos(handle, hwndTopMost, 640, screenHeight - 640, 0, 0,
                             UINT(SWP_NOSIZE | SWP_SHOWWINDOW))
        }
        _ = screenHeight
        let handles = [settingsWindow?.hwnd, diaryCoordinator?.window.hwnd].compactMap { $0 }
        for handle in handles {
            // 把窗口提到最前（其它应用可能在前台），再强制画一帧。
            _ = BringWindowToTop(handle)
            _ = ShowWindow(handle, SW_SHOW)
            _ = UpdateWindow(handle)
            var rect = RECT()
            _ = GetWindowRect(handle, &rect)
            trace("窗口 rect=\(rect.left),\(rect.top) "
                  + "\(rect.right - rect.left)×\(rect.bottom - rect.top) "
                  + "可见=\(IsWindowVisible(handle))")
        }
        trace("窗口 \(handles.count) 个，设置窗口可见=\(handles.first.map { IsWindowVisible($0) } ?? false)")
        // 给 DWM 一点时间把新窗口合成进桌面。
        Thread.sleep(forTimeInterval: 0.4)
        let ok = ScreenCapture.capture(to: path)
        trace(ok ? "已保存 \(path)" : "截屏失败")
        requestQuit()
    }

    /// 自检用的示例日记（两天、两位居民）。
    static func sampleDiary() -> [DiaryEntry] {
        let today = LocalDate.of(Date(), timeZone: .current)
        // 昨天的 12:00 减一天：用 Calendar 取前一天，避免 LocalDate 自身做日期运算。
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
        let previous = calendar.date(byAdding: .day, value: -1, to: noon) ?? noon
        let yesterday = LocalDate.of(previous, timeZone: .current)
        return [
            DiaryEntry(date: today, resident: .a,
                       text: "今天从窗口走到嘟嘟那边，路上跨了三块木板。回来的路上看见窗外的云在动，就坐着看了一会儿。",
                       method: .template),
            DiaryEntry(date: today, resident: .b,
                       text: "嘟嘟今天一直在等一朵花。花开了，粉粉的，闻起来像早上。", method: .template),
            DiaryEntry(date: yesterday, resident: .b,
                       text: "梯子有点晃，但爬上去以后能看到很远的地方。", method: .template),
        ]
    }

    func stop() {
        if timerID != 0 {
            _ = KillTimer(overlay.hwnd, timerID)
            timerID = 0
        }
    }

    /// 显示变化（分辨率、DPI、工作区）时重建位图并立即走一帧。
    private func displayDidChange() {
        guard let next = Win32Screen.current() else { return }
        screen = next
        source.screen = next
        overlay.move(to: next)
        painter.setScale(next.scale)
        needsRender = true
        tick()
    }

    private func schedule(rate: PollRate) {
        if timerID != 0 { _ = KillTimer(overlay.hwnd, timerID) }
        let interval = 1.0 / rate.hertz(constants)
        timerID = SetTimer(overlay.hwnd, Self.timerIDBase, UINT(max(interval * 1000, 1).rounded()), nil)
        currentRate = rate
        painter.loopAnimationFPS = rate == .idle
            ? ScenePainter.idleAnimationFPS
            : ScenePainter.residentAnimationFPS
    }

    /// 单调时钟秒数（动画用）。
    private static func uptime() -> Double { Double(GetTickCount64()) / 1000.0 }

    private func tick() {
        let poll = source.poll()
        applyFullscreenIfNeeded()
        let pointer = pendingPointer
        pendingPointer.removeAll()
        let commands = pendingCommands
        pendingCommands.removeAll()

        let time = Date()
        let timeZone = TimeZone.current
        // 「小心思」开关（已按 effective 处理）与上一帧以来回到主线程的结果。
        let thoughts = thoughtCoordinator?.takeFrameState()
        let output = engine.step(FrameInput(poll: poll, screen: screen.info, pointer: pointer,
                                            commands: commands, now: time,
                                            timeZone: timeZone,
                                            worldHidden: isWorldHidden,
                                            thoughtsEnabled: thoughts?.thoughtsEnabled ?? false,
                                            thoughtResults: thoughts?.thoughtResults ?? []))
        view = output.view
        // 请求在主循环之外异步执行，本帧不等待（Requirement 12.5）。
        thoughtCoordinator?.dispatch(output.thoughtRequests)
        checkLocalDate(now: time, timeZone: timeZone)
        eventLog?.write(output.events)
        save.autosaveIfDue(now: time) { engine.makeSave(now: time) }
        if let tray { tray.showsSurfaces = output.view.showSurfaces }

        let animationTime = Self.uptime()
        if shouldRender(output.view, animationTime) {
            if isWorldHidden {
                // 全屏应用在前台时不画任何东西（世界照常 step，状态不变）。
                overlay.render { _ in }
            } else {
                overlay.render { canvas in
                    self.painter.paint(output.view, into: canvas, time: animationTime)
                }
            }
        }
        updateClickThrough()
        if output.nextRate != currentRate { schedule(rate: output.nextRate) }
    }

    /// 本地日期与上一帧不同且更晚时，通知日记协调器为上一日期补写（Requirement 13.2）。
    /// 第一帧只记录日期：启动补写由 `startup()` 负责（13.3）。
    private func checkLocalDate(now: Date, timeZone: TimeZone) {
        let today = LocalDate.of(now, timeZone: timeZone)
        defer { lastLocalDate = today }
        guard let last = lastLocalDate, last < today, let diary = diaryCoordinator else { return }
        Task { await diary.dateChanged(from: last, to: today) }
    }

    /// 前台应用在主显示器上全屏时隐藏世界（Requirement 23.1 至 23.4）。
    private func applyFullscreenIfNeeded() {
        let hidden = FullscreenDetector.isFullscreen(frontPID: Self.foregroundPID(),
                                                     onScreen: source.lastOnScreen,
                                                     screen: screen.info,
                                                     ownPID: Self.ownPID)
        guard hidden != isWorldHidden else { return }
        isWorldHidden = hidden
        needsRender = true
        if hidden { overlay.setClickThrough(true) }
    }

    private static let ownPID = Int32(bitPattern: GetCurrentProcessId())

    /// 前台窗口所属进程；无法确定时为 nil。
    private static func foregroundPID() -> Int32? {
        guard let hwnd = GetForegroundWindow() else { return nil }
        var pid: DWORD = 0
        _ = GetWindowThreadProcessId(hwnd, &pid)
        return pid == 0 ? nil : Int32(bitPattern: pid)
    }

    /// 画面或动画帧变化时才重绘；都相同时跳过（Requirement 29.1）。
    private func shouldRender(_ view: WorldView, _ time: Double) -> Bool {
        let tick = Int(time * painter.loopAnimationFPS)
        if !needsRender, view == lastView, tick == lastAnimationTick { return false }
        needsRender = false
        lastView = view
        lastAnimationTick = tick
        return true
    }

    /// 指针在可交互对象上时接收鼠标事件，否则整个窗口穿透到下方应用（Requirement 7.2 至 7.4）。
    private func updateClickThrough() {
        if overlay.isPressed || view?.isInteracting == true {
            overlay.setClickThrough(false)
            return
        }
        guard let view else {
            overlay.setClickThrough(true)
            return
        }
        var point = POINT()
        guard GetCursorPos(&point) else {
            overlay.setClickThrough(true)
            return
        }
        let core = Point(x: (Double(point.x) - screen.originX) / screen.scale,
                         y: (Double(point.y) - screen.originY) / screen.scale)
        let hit = HitTesting.hitTest(core, regions: view.hitRegions) != nil
        if overlay.isClickThrough != !hit { overlay.setClickThrough(!hit) }
    }
}
