import Foundation
import WindowfolkCore
import WinSDK

/// Win32 侧的屏幕信息与坐标换算（对应 macOS 的 `ScreenGeometry`）。
///
/// Core 坐标：原点在主显示器左上角，y 向下，单位 pt。
/// Win32 坐标：原点在虚拟屏幕左上角（可能为负），y 向下，单位物理像素。
/// 因此换算只需要「减去主显示器原点」再「除以 DPI 缩放」；y 方向无需翻转（两者都向下）。
struct Win32Screen: Sendable, Equatable {
    /// 主显示器左上角在虚拟屏幕坐标系中的物理像素位置。
    var originX: Double
    var originY: Double
    /// 主显示器的 DPI 缩放（96 DPI = 1.0）。
    var scale: Double
    /// 交给 Core 的屏幕信息。
    var info: ScreenInfo

    /// 主显示器的物理像素矩形（Overlay 的窗口矩形）。
    var pixelFrame: (x: Int32, y: Int32, width: Int32, height: Int32) {
        (x: Int32(originX.rounded()),
         y: Int32(originY.rounded()),
         width: Int32((info.frame.width * scale).rounded()),
         height: Int32((info.frame.height * scale).rounded()))
    }

    func coreRect(pixelX: Double, pixelY: Double, width: Double, height: Double) -> Rect {
        Rect(minX: (pixelX - originX) / scale, minY: (pixelY - originY) / scale,
             width: width / scale, height: height / scale)
    }

    func pixelPoint(fromCore p: Point) -> (x: Double, y: Double) {
        (x: p.x * scale + originX, y: p.y * scale + originY)
    }

    /// 以当前主显示器构造（`MONITOR_DEFAULTTOPRIMARY`）；没有显示器时返回 nil。
    static func current() -> Win32Screen? {
        let monitor = MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY))
        guard monitor != nil else { return nil }
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        guard GetMonitorInfoW(monitor, &info) else { return nil }

        var dpiX: UINT = 96
        var dpiY: UINT = 96
        if GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpiX, &dpiY) != S_OK {
            dpiX = 96
        }
        let scale = max(Double(dpiX) / 96.0, 0.5)

        let m = info.rcMonitor
        let w = info.rcWork
        let frame = Rect(minX: 0, minY: 0,
                         width: Double(m.right - m.left) / scale,
                         height: Double(m.bottom - m.top) / scale)
        let visible = Rect(minX: Double(w.left - m.left) / scale,
                           minY: Double(w.top - m.top) / scale,
                           width: Double(w.right - w.left) / scale,
                           height: Double(w.bottom - w.top) / scale)
        return Win32Screen(originX: Double(m.left), originY: Double(m.top), scale: scale,
                           info: ScreenInfo(frame: frame, visibleFrame: visible))
    }
}

/// UTF-16 ↔ Swift String，以及窗口句柄的稳定 ID 映射。
enum Win32 {
    static func string(_ buffer: [WCHAR]) -> String {
        var chars = buffer
        if let zero = chars.firstIndex(of: 0) { chars.removeSubrange(zero...) }
        return String(decoding: chars, as: UTF16.self)
    }

    static func wide(_ s: String) -> [WCHAR] {
        Array(s.utf16) + [0]
    }

    static func handleKey(_ hwnd: HWND?) -> UInt64 {
        guard let hwnd else { return 0 }
        return UInt64(UInt(bitPattern: UnsafeRawPointer(hwnd)))
    }
}

/// HWND 在 64 位下是指针，Core 的 `WindowID` 是 `UInt32`；这里做一次稳定映射：
/// 同一个 HWND 在整个进程生命周期内始终得到同一个 ID，新句柄依次分配新 ID。
final class WindowIDRegistry {
    private var map: [UInt64: WindowID] = [:]
    private var next: WindowID = 1

    func id(for hwnd: HWND?) -> WindowID {
        let key = Win32.handleKey(hwnd)
        if let existing = map[key] { return existing }
        let id = next
        next = next &+ 1
        map[key] = id
        return id
    }
}
