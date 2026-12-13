import Foundation
import WindowfolkCore
import WinSDK

/// `HWND_TOPMOST` 是 `((HWND)-1)` 宏，Swift 侧拿不到，这里自己造一个。
private var hwndTopMost: HWND? { HWND(bitPattern: -1) }

/// 全屏覆盖层：一个分层（layered）弹出窗口，覆盖主显示器，按像素 alpha 与桌面合成。
///
/// 对应 macOS 的 `OverlayPanel`：
/// - `WS_EX_LAYERED` + `UpdateLayeredWindow(ULW_ALPHA)`：每帧把整幅画面交给 DWM 合成；
/// - `WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW`：不进任务栏、不抢焦点；
/// - 鼠标穿透由 `WS_EX_TRANSPARENT` 动态开关（对应 `ignoresMouseEvents`）。
@MainActor
final class OverlayWindow {
    private(set) var hwnd: HWND?
    private var memDC: HDC?
    private var dib: HBITMAP?
    private var previousBitmap: HGDIOBJ?
    private var bits: UnsafeMutableRawPointer?
    private var canvas: GpCanvas?
    private(set) var screen: Win32Screen
    /// 显示变化（分辨率、DPI、工作区）时回调。
    var onDisplayChange: (@MainActor () -> Void)?
    /// 鼠标事件回调（Core 坐标）。
    var onPointer: (@MainActor (PointerEvent) -> Void)?
    /// 定时器回调（`WM_TIMER`），主循环的一帧；参数为定时器 ID。
    var onTimer: (@MainActor (UINT_PTR) -> Void)?
    /// 其他消息的挂接点（托盘图标用它收回调）；返回 nil 表示交回 `DefWindowProcW`。
    var onRawMessage: (@MainActor (UINT, WPARAM, LPARAM) -> LRESULT?)?

    private static let className = "WindowfolkOverlay"
    private static var classRegistered = false
    private static var instances: [UInt64: OverlayWindow] = [:]

    init(screen: Win32Screen) {
        self.screen = screen
    }

    // MARK: - 创建与销毁

    func create() -> Bool {
        Self.registerClassIfNeeded()
        let frame = screen.pixelFrame
        let style = DWORD(WS_POPUP)
        let exStyle = DWORD(WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)
        guard let handle = Self.className.withCString(encodedAs: UTF16.self, { name in
            CreateWindowExW(exStyle, name, nil, style, frame.x, frame.y, frame.width, frame.height,
                            nil, nil, GetModuleHandleW(nil), nil)
        }) else { return false }
        hwnd = handle
        Self.instances[Win32.handleKey(handle)] = self
        _ = SetWindowLongPtrW(handle, GWLP_USERDATA,
                              LONG_PTR(UInt64(UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque()))))

        guard createSurface(width: Int(frame.width), height: Int(frame.height)) else { return false }
        _ = ShowWindow(handle, SW_SHOWNOACTIVATE)
        return true
    }

    private static func registerClassIfNeeded() {
        guard !classRegistered else { return }
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.style = UINT(CS_HREDRAW | CS_VREDRAW)
        wc.lpfnWndProc = { hwnd, message, wparam, lparam in
            guard let hwnd else { return DefWindowProcW(hwnd, message, wparam, lparam) }
            let key = Win32.handleKey(hwnd)
            guard let window = OverlayWindow.instances[key] else {
                return DefWindowProcW(hwnd, message, wparam, lparam)
            }
            return MainActor.assumeIsolated {
                window.handle(message: message, wparam: wparam, lparam: lparam)
            }
        }
        wc.hInstance = GetModuleHandleW(nil)
        className.withCString(encodedAs: UTF16.self) { name in
            wc.lpszClassName = name
            classRegistered = RegisterClassExW(&wc) != 0
        }
    }

    private func handle(message: UINT, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
        switch message {
        case UINT(WM_DISPLAYCHANGE), UINT(WM_DPICHANGED), UINT(WM_SETTINGCHANGE):
            if let callback = onDisplayChange {
                // 让窗口过程先返回，再在下一轮消息里重建（避免在绘制中改变尺寸）。
                DispatchQueue.main.async { MainActor.assumeIsolated { callback() } }
            }
            return 0
        case UINT(WM_MOUSEMOVE):
            reportPointer(.moved, lparam)
            return 0
        case UINT(WM_LBUTTONDOWN):
            isPressed = true
            reportPointer(.down, lparam)
            return 0
        case UINT(WM_LBUTTONUP):
            isPressed = false
            reportPointer(.up, lparam)
            return 0
        case UINT(WM_TIMER):
            onTimer?(UINT_PTR(wparam))
            return 0
        default:
            if let handled = onRawMessage?(message, wparam, lparam) { return handled }
            return DefWindowProcW(hwnd, message, wparam, lparam)
        }
    }

    /// 鼠标键是否按下（按下到松开期间保持接收事件，Requirement 7.11、24.6）。
    private(set) var isPressed = false

    /// 客户区像素 → Core 坐标。Overlay 覆盖主显示器，因此只需除以 DPI 缩放。
    private func reportPointer(_ kind: PointerEventKind, _ lparam: LPARAM) {
        let x = Int16(truncatingIfNeeded: lparam & 0xFFFF)
        let y = Int16(truncatingIfNeeded: (lparam >> 16) & 0xFFFF)
        let point = Point(x: Double(x) / screen.scale, y: Double(y) / screen.scale)
        switch kind {
        case .down: onPointer?(.down(point))
        case .moved: onPointer?(.moved(point))
        case .up: onPointer?(.up(point))
        }
    }

    private enum PointerEventKind { case down, moved, up }

    func destroy() {
        canvas = nil
        if let memDC {
            if let previousBitmap { _ = SelectObject(memDC, previousBitmap) }
            DeleteDC(memDC)
            self.memDC = nil
        }
        if let dib {
            DeleteObject(dib)
            self.dib = nil
        }
        bits = nil
        if let hwnd {
            Self.instances[Win32.handleKey(hwnd)] = nil
            DestroyWindow(hwnd)
            self.hwnd = nil
        }
    }

    // MARK: - 绘图表面

    private func createSurface(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, let hwnd else { return false }
        let dc = CreateCompatibleDC(nil)
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = LONG(width)
        info.bmiHeader.biHeight = -LONG(height)      // 负高度：自上而下，与 Core 坐标一致
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        var pointer: UnsafeMutableRawPointer?
        guard let bitmap = withUnsafePointer(to: &info, { ptr in
            ptr.withMemoryRebound(to: BITMAPINFO.self, capacity: 1) { infoPtr in
                CreateDIBSection(dc, infoPtr, UINT(DIB_RGB_COLORS), &pointer, nil, 0)
            }
        }), let pointer else {
            DeleteDC(dc)
            return false
        }
        previousBitmap = SelectObject(dc, bitmap)
        memDC = dc
        dib = bitmap
        bits = pointer
        canvas = GpCanvas(bits: pointer, width: width, height: height)
        canvas?.setSmooth(true)
        _ = hwnd
        return canvas != nil
    }

    /// 主显示器尺寸变化时重建位图（对应 `OverlayPanel.resize`）。
    func move(to newScreen: Win32Screen) {
        let old = screen.pixelFrame
        screen = newScreen
        let frame = newScreen.pixelFrame
        guard let hwnd else { return }
        if old.width != frame.width || old.height != frame.height {
            canvas = nil
            if let memDC {
                if let previousBitmap { _ = SelectObject(memDC, previousBitmap) }
                DeleteDC(memDC)
                self.memDC = nil
                previousBitmap = nil
            }
            if let dib {
                DeleteObject(dib)
                self.dib = nil
            }
            bits = nil
            _ = createSurface(width: Int(frame.width), height: Int(frame.height))
        }
        SetWindowPos(hwnd, hwndTopMost, frame.x, frame.y, frame.width, frame.height,
                     UINT(SWP_NOACTIVATE))
        bringToFront()
    }

    /// 重新置顶（唤醒或显示变化后可能被系统挤到后面）。
    func bringToFront() {
        guard let hwnd else { return }
        SetWindowPos(hwnd, hwndTopMost, 0, 0, 0, 0,
                     UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW))
    }

    /// 鼠标穿透：`true` 时不接收任何鼠标事件（对应 `ignoresMouseEvents = true`）。
    func setClickThrough(_ through: Bool) {
        guard let hwnd else { return }
        var ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE)
        if through {
            ex |= LONG_PTR(WS_EX_TRANSPARENT)
        } else {
            ex &= ~LONG_PTR(WS_EX_TRANSPARENT)
        }
        _ = SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex)
    }

    var isClickThrough: Bool {
        guard let hwnd else { return true }
        return (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & LONG_PTR(WS_EX_TRANSPARENT)) != 0
    }

    /// 把画布内容交给 DWM 合成。
    func present() {
        guard let hwnd, let memDC else { return }
        let frame = screen.pixelFrame
        var dst = POINT(x: frame.x, y: frame.y)
        var size = SIZE(cx: frame.width, cy: frame.height)
        var src = POINT(x: 0, y: 0)
        var blend = BLENDFUNCTION()
        blend.BlendOp = UCHAR(AC_SRC_OVER)
        blend.BlendFlags = 0
        blend.SourceConstantAlpha = 255
        blend.AlphaFormat = UCHAR(AC_SRC_ALPHA)
        _ = UpdateLayeredWindow(hwnd, nil, &dst, &size, memDC, &src, 0, &blend, UINT(ULW_ALPHA))
    }

    // MARK: - 绘制入口

    /// 供绘制器直接使用的画布（与 `UpdateLayeredWindow` 共用同一块 DIB 内存）。
    var drawingCanvas: GpCanvas? { canvas }

    /// 清空并绘制一帧；`draw` 结束时自动提交到窗口。
    func render(_ draw: (GpCanvas) -> Void) {
        guard let canvas else { return }
        canvas.clear()
        draw(canvas)
        canvas.flush()
        present()
    }
}
