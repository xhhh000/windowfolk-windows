import Foundation
import WindowfolkCore
import WinSDK

/// 真实的 Window_Source（Windows）：用 `EnumWindows` + DWM 读取系统顶层窗口，
/// 对应 macOS 的 `CGWindowSource`。
///
/// - 只读取窗口句柄（映射成稳定的 `WindowID`）、所属进程名与 pid、边界、层级、alpha、是否在屏上。
///   不读取窗口标题，因此不需要任何额外权限。
/// - 边界用 `DWMWA_EXTENDED_FRAME_BOUNDS`（不含窗口投影），失败时退回 `GetWindowRect`。
///   两者都是物理像素，经 `Win32Screen` 换算为 Core 坐标。
/// - 层级 `layer`：普通应用窗口为 0；工具窗口、无标题的弹出窗口等记为 1，
///   交给 `WindowFilter` 统一排除（与 macOS 的非 0 层窗口一致）。
/// - `existingIDs` 用来区分关闭与隐藏：最小化、其他虚拟桌面、不可见的窗口仍算现存。
struct Win32WindowSource: WindowSource {
    /// 当前主显示器信息与坐标换算。
    var screen: Win32Screen
    /// Min_Window_Size（pt）。
    var minSize: Double
    /// 本进程 pid，排除 Overlay 与自身窗口。
    let ownPID: Int32

    /// 没有合格窗口消失时，重新读取全部窗口列表的最长间隔（秒）。
    static let fullRefreshInterval: TimeInterval = 1.0

    private let registry = WindowIDRegistry()
    private var cachedExistingIDs: Set<WindowID> = []
    private var lastFullQuery: TimeInterval?
    private var lastEligibleIDs: Set<WindowID> = []
    /// 最近一次成功读取的屏上窗口列表（未过滤），供全屏检测复用。
    private(set) var lastOnScreen: [RawWindowInfo] = []
    /// pid → 进程名缓存，避免每帧 OpenProcess。
    private var processNames: [Int32: String] = [:]

    init(screen: Win32Screen, minSize: Double,
         ownPID: Int32 = Int32(ProcessInfo.processInfo.processIdentifier)) {
        self.screen = screen
        self.minSize = minSize
        self.ownPID = ownPID
    }

    mutating func poll() -> WindowPollResult {
        let ctx = EnumContext(screen: screen, ownPID: ownPID, registry: registry,
                              processNames: processNames)
        ctx.run()
        processNames = ctx.processNames
        lastOnScreen = ctx.onScreen

        guard case let .success(eligible, _) = WindowFilter.makeResult(
            onScreen: ctx.onScreen, all: [], ownPID: ownPID, screen: screen.info, minSize: minSize)
        else { return .failure }
        let eligibleIDs = Set(eligible.map(\.id))

        let now = MonotonicClock.now()
        let lostEligible = !lastEligibleIDs.isSubset(of: eligibleIDs)
        let stale = lastFullQuery.map { now - $0 >= Self.fullRefreshInterval } ?? true

        var existing: Set<WindowID>
        if lostEligible || stale {
            existing = ctx.allIDs
            cachedExistingIDs = existing
            lastFullQuery = now
        } else {
            existing = cachedExistingIDs
        }
        for info in ctx.onScreen { existing.insert(info.id) }

        lastEligibleIDs = eligibleIDs
        return .success(eligible: eligible, existingIDs: existing)
    }
}

/// `EnumWindows` 回调上下文：C 函数指针不能捕获状态，全部可变状态放在这里，
/// 通过 `LPARAM` 传入。
private final class EnumContext {
    let screen: Win32Screen
    let ownPID: Int32
    let registry: WindowIDRegistry
    var processNames: [Int32: String]
    var onScreen: [RawWindowInfo] = []
    var allIDs: Set<WindowID> = []

    init(screen: Win32Screen, ownPID: Int32, registry: WindowIDRegistry,
         processNames: [Int32: String]) {
        self.screen = screen
        self.ownPID = ownPID
        self.registry = registry
        self.processNames = processNames
    }

    func run() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        _ = EnumWindows({ hwnd, lparam in
            guard let hwnd, lparam != 0 else { return true }
            let ctx = Unmanaged<EnumContext>
                .fromOpaque(UnsafeRawPointer(bitPattern: UInt(lparam))!)
                .takeUnretainedValue()
            ctx.visit(hwnd)
            return true
        }, LPARAM(Int(bitPattern: context)))
    }

    /// 单个窗口：先登记 ID（现存集合），再看是否在屏上并采集细节。
    /// `EnumWindows` 按 Z 序从前到后枚举，因此 `onScreen` 天然是「从前到后」。
    private func visit(_ hwnd: HWND) {
        let id = registry.id(for: hwnd)
        allIDs.insert(id)

        guard IsWindowVisible(hwnd), !IsIconic(hwnd), !isCloaked(hwnd) else { return }

        var pid: DWORD = 0
        _ = GetWindowThreadProcessId(hwnd, &pid)
        let ownerPID = Int32(bitPattern: pid)

        let style = GetWindowLongPtrW(hwnd, GWL_STYLE)
        let exStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE)
        let hasCaption = (style & LONG_PTR(WS_CAPTION)) == LONG_PTR(WS_CAPTION)
        let isTool = (exStyle & LONG_PTR(WS_EX_TOOLWINDOW)) != 0
        let noActivate = (exStyle & LONG_PTR(WS_EX_NOACTIVATE)) != 0
        let layer = (hasCaption && !isTool && !noActivate) ? 0 : 1

        guard let pixel = frameInPixels(hwnd) else { return }
        let bounds = screen.coreRect(pixelX: Double(pixel.left), pixelY: Double(pixel.top),
                                     width: Double(pixel.right - pixel.left),
                                     height: Double(pixel.bottom - pixel.top))
        let alpha = layeredAlpha(hwnd, exStyle: exStyle)

        onScreen.append(RawWindowInfo(
            id: id, ownerName: processName(ownerPID), ownerPID: ownerPID,
            bounds: bounds, layer: layer, alpha: alpha, isOnScreen: true))
    }

    private func isCloaked(_ hwnd: HWND) -> Bool {
        var cloaked: DWORD = 0
        let hr = DwmGetWindowAttribute(hwnd, DWORD(DWMWA_CLOAKED.rawValue), &cloaked,
                                      DWORD(MemoryLayout<DWORD>.size))
        return hr == S_OK && cloaked != 0
    }

    /// 优先用 DWM 的扩展边框（与用户看到的窗口边缘一致），失败时退回窗口矩形。
    private func frameInPixels(_ hwnd: HWND) -> RECT? {
        var rect = RECT()
        let hr = DwmGetWindowAttribute(hwnd, DWORD(DWMWA_EXTENDED_FRAME_BOUNDS.rawValue), &rect,
                                       DWORD(MemoryLayout<RECT>.size))
        if hr == S_OK, rect.right > rect.left, rect.bottom > rect.top { return rect }
        guard GetWindowRect(hwnd, &rect) else { return nil }
        return rect
    }

    /// 分层窗口整体透明度；普通窗口为 1。颜色键（LWA_COLORKEY）不影响整体 alpha。
    private func layeredAlpha(_ hwnd: HWND, exStyle: LONG_PTR) -> Double {
        guard (exStyle & LONG_PTR(WS_EX_LAYERED)) != 0 else { return 1 }
        var key: COLORREF = 0
        var alpha: BYTE = 255
        var flags: DWORD = 0
        if GetLayeredWindowAttributes(hwnd, &key, &alpha, &flags), (flags & DWORD(LWA_ALPHA)) != 0 {
            return Double(alpha) / 255.0
        }
        return 1
    }

    private func processName(_ pid: Int32) -> String {
        if let cached = processNames[pid] { return cached }
        var name = ""
        if let handle = OpenProcess(DWORD(PROCESS_QUERY_LIMITED_INFORMATION), false, DWORD(bitPattern: pid)) {
            var buffer = [WCHAR](repeating: 0, count: 1024)
            var size = DWORD(buffer.count)
            if QueryFullProcessImageNameW(handle, 0, &buffer, &size) {
                let path = Win32.string(buffer)
                name = (path as NSString).lastPathComponent
                if name.lowercased().hasSuffix(".exe") { name = String(name.dropLast(4)) }
            }
            CloseHandle(handle)
        }
        processNames[pid] = name
        return name
    }
}

/// 单调时钟（秒），对应 macOS 的 `ProcessInfo.systemUptime`。
enum MonotonicClock {
    static func now() -> TimeInterval {
        var freq = LARGE_INTEGER()
        QueryPerformanceFrequency(&freq)
        var counter = LARGE_INTEGER()
        QueryPerformanceCounter(&counter)
        guard freq.QuadPart > 0 else { return 0 }
        return Double(counter.QuadPart) / Double(freq.QuadPart)
    }
}
