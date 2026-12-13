import Foundation
import WindowfolkCore

// 阶段 2 草案：Swift 工具链就绪后需编译验证并修正 API 细节。
// 特别是 WindowID 位转换、@convention(c) 闭包捕获全局变量等方式。

#if os(Windows)

// Win32 类型
private typealias HWND = UnsafeMutableRawPointer
private typealias DWORD = UInt32
private typealias BOOL = Int32
private typealias LPARAM = Int

private struct RECT {
    var left: Int32 = 0
    var top: Int32 = 0
    var right: Int32 = 0
    var bottom: Int32 = 0
}

private let user32 = LoadLibraryW("user32.dll")
private let kernel32 = LoadLibraryW("kernel32.dll")
private let dwmapi = LoadLibraryW("dwmapi.dll")

private func symbol<T>(_ lib: UnsafeMutableRawPointer?, _ name: String) -> T? {
    guard let lib else { return nil }
    guard let p = GetProcAddress(lib, name) else { return nil }
    return unsafeBitCast(p, to: T.self)
}

/// 用 Win32 EnumWindows + DWM 实现的窗口源，对齐 macOS 版 `CGWindowSource` 的语义。
/// 只读取窗口 ID、所属进程名与 pid、边界、可见性；不读取窗口标题或画面。
struct Win32WindowSource: WindowSource {
    var screen: ScreenInfo
    var minSize: Double = 80
    var ownPID: DWORD
    var ownHWND: HWND?

    private var cachedExistingIDs: Set<WindowID> = []
    private var lastEligibleIDs: Set<WindowID> = []
    private var lastOnScreen: [RawWindowInfo] = []
    private var lastFullQuery: Date?
    private static let fullRefreshInterval: TimeInterval = 1.0

    mutating func poll() -> WindowPollResult {
        let onScreen = Self.listWindows(option: .onScreen, ownPID: ownPID, ownHWND: ownHWND)
        lastOnScreen = onScreen
        guard case let .success(eligible, _) = WindowFilter.makeResult(
            onScreen: onScreen, all: [], ownPID: Int32(bitPattern: ownPID),
            screen: screen, minSize: minSize
        ) else { return .failure }

        let eligibleIDs = Set(eligible.map(\.id))
        let now = Date()
        let lost = !lastEligibleIDs.isSubset(of: eligibleIDs)
        let stale = lastFullQuery.map { now.timeIntervalSince($0) >= Self.fullRefreshInterval } ?? true
        var existing = cachedExistingIDs
        if lost || stale {
            let all = Self.listWindows(option: .all, ownPID: ownPID, ownHWND: ownHWND)
            existing = Set(all.map(\.id))
            cachedExistingIDs = existing
            lastFullQuery = now
        }
        for info in onScreen { existing.insert(info.id) }
        lastEligibleIDs = eligibleIDs
        return .success(eligible: eligible, existingIDs: existing)
    }

    private enum ListOption { case onScreen, all }

    private static func listWindows(option: ListOption, ownPID: DWORD, ownHWND: HWND?) -> [RawWindowInfo] {
        var result: [RawWindowInfo] = []
        let callback: @convention(c) (HWND?, LPARAM) -> BOOL = { hwndOpt, _ in
            guard let hwnd = hwndOpt else { return 1 }
            let ctx = currentContext
            guard let ctx else { return 1 }
            if let own = ctx.ownHWND, hwnd == own { return 1 }
            if ctx.option == .onScreen {
                if !ctx.isWindowVisible(hwnd) || ctx.isIconic(hwnd) { return 1 }
                if ctx.isCloaked(hwnd) { return 1 }
                let cls = ctx.className(hwnd).lowercased()
                if excludedClasses.contains(cls) { return 1 }
            }
            var r = RECT()
            if !ctx.bounds(hwnd, &r) { return 1 }
            var pid: DWORD = 0
            _ = ctx.getWindowThreadProcessId(hwnd, &pid)
            if pid == ctx.ownPID { return 1 }
            let name = ctx.ownerName(pid)
            let bounds = Rect(
                minX: Double(r.left), minY: Double(r.top),
                width: Double(r.right - r.left), height: Double(r.bottom - r.top)
            )
            let info = RawWindowInfo(
                id: WindowID(bitPattern: Int64(Int(bitPattern: hwnd)) & 0xFFFFFFFF),
                ownerName: name,
                ownerPID: Int32(bitPattern: pid),
                bounds: bounds,
                layer: 0,
                alpha: 1,
                isOnScreen: true
            )
            ctx.windows.append(info)
            return 1
        }
        currentContext = Context(
            option: option, ownPID: ownPID, ownHWND: ownHWND, windows: &result,
            isWindowVisible: symbol(user32, "IsWindowVisible")!,
            isIconic: symbol(user32, "IsIconic")!,
            getWindowThreadProcessId: symbol(user32, "GetWindowThreadProcessId")!,
            getClassNameW: symbol(user32, "GetClassNameW")!,
            getWindowRect: symbol(user32, "GetWindowRect")!,
            queryImageName: symbol(kernel32, "QueryFullProcessImageNameW")!,
            openProcess: symbol(kernel32, "OpenProcess")!,
            closeHandle: symbol(kernel32, "CloseHandle")!,
            dwmAttribute: symbol(dwmapi, "DwmGetWindowAttribute")!
        )
        let enumWindows: (@convention(c) (@convention(c) (HWND?, LPARAM) -> BOOL, LPARAM) -> BOOL)? =
            symbol(user32, "EnumWindows")
        _ = enumWindows?(callback, 0)
        currentContext = nil
        return result
    }

    private static let excludedClasses: Set<String> = [
        "progman", "workerw", "shell_traywnd", "shell_tabproxywndclass"
    ]

    private final class Context {
        let option: ListOption
        let ownPID: DWORD
        let ownHWND: HWND?
        var windows: [RawWindowInfo]
        let isWindowVisible: @convention(c) (HWND?) -> BOOL
        let isIconic: @convention(c) (HWND?) -> BOOL
        let getWindowThreadProcessId: @convention(c) (HWND?, UnsafeMutablePointer<DWORD>?) -> DWORD
        let getClassNameW: @convention(c) (HWND?, UnsafeMutablePointer<WCHAR>?, Int32) -> Int32
        let getWindowRect: @convention(c) (HWND?, UnsafeMutablePointer<RECT>?) -> BOOL
        let queryImageName: @convention(c) (UnsafeMutableRawPointer?, DWORD, UnsafeMutablePointer<WCHAR>?, UnsafeMutablePointer<DWORD>?) -> BOOL
        let openProcess: @convention(c) (DWORD, BOOL, DWORD) -> UnsafeMutableRawPointer?
        let closeHandle: @convention(c) (UnsafeMutableRawPointer?) -> BOOL
        let dwmAttribute: @convention(c) (HWND?, DWORD, UnsafeMutableRawPointer?, DWORD) -> Int32

        init(option: ListOption, ownPID: DWORD, ownHWND: HWND?, windows: [RawWindowInfo],
             isWindowVisible: @escaping @convention(c) (HWND?) -> BOOL,
             isIconic: @escaping @convention(c) (HWND?) -> BOOL,
             getWindowThreadProcessId: @escaping @convention(c) (HWND?, UnsafeMutablePointer<DWORD>?) -> DWORD,
             getClassNameW: @escaping @convention(c) (HWND?, UnsafeMutablePointer<WCHAR>?, Int32) -> Int32,
             getWindowRect: @escaping @convention(c) (HWND?, UnsafeMutablePointer<RECT>?) -> BOOL,
             queryImageName: @escaping @convention(c) (UnsafeMutableRawPointer?, DWORD, UnsafeMutablePointer<WCHAR>?, UnsafeMutablePointer<DWORD>?) -> BOOL,
             openProcess: @escaping @convention(c) (DWORD, BOOL, DWORD) -> UnsafeMutableRawPointer?,
             closeHandle: @escaping @convention(c) (UnsafeMutableRawPointer?) -> BOOL,
             dwmAttribute: @escaping @convention(c) (HWND?, DWORD, UnsafeMutableRawPointer?, DWORD) -> Int32) {
            self.option = option; self.ownPID = ownPID; self.ownHWND = ownHWND
            self.windows = windows; self.isWindowVisible = isWindowVisible; self.isIconic = isIconic
            self.getWindowThreadProcessId = getWindowThreadProcessId; self.getClassNameW = getClassNameW
            self.getWindowRect = getWindowRect; self.queryImageName = queryImageName
            self.openProcess = openProcess; self.closeHandle = closeHandle; self.dwmAttribute = dwmAttribute
        }

        func isCloaked(_ hwnd: HWND) -> Bool {
            var cloaked: Int32 = 0
            let hr = dwmAttribute(hwnd, 14, &cloaked, 4)
            return hr == 0 && cloaked != 0
        }

        func bounds(_ hwnd: HWND, _ r: inout RECT) -> Bool {
            let hr = dwmAttribute(hwnd, 9, &r, UInt32(MemoryLayout<RECT>.size))
            if hr == 0 && r.right > r.left && r.bottom > r.top { return true }
            return getWindowRect(hwnd, &r) != 0
        }

        func className(_ hwnd: HWND) -> String {
            var buf = [WCHAR](repeating: 0, count: 256)
            let n = getClassNameW(hwnd, &buf, 256)
            guard n > 0 else { return "" }
            return String(decodingCString: buf, as: UTF16.self)
        }

        func ownerName(_ pid: DWORD) -> String {
            let h = openProcess(0x1000, 0, pid)
            guard let h else { return "unknown" }
            defer { _ = closeHandle(h) }
            var buf = [WCHAR](repeating: 0, count: 512)
            var size: DWORD = 512
            guard queryImageName(h, 0, &buf, &size) else { return "unknown" }
            let path = String(decodingCString: buf, as: UTF16.self)
            return (path as NSString).lastPathComponent.lowercased()
        }
    }

    private static var currentContext: Context?
}

#endif
