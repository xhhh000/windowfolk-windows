import Foundation
import WinSDK

/// 设置窗口与日记窗口共用的 Win32 小工具（创建控件、字体、文本、勾选状态）。
enum Ui {
    /// 用 UTF-16 类名或标题调用一个接受 `LPCWSTR` 的 API。
    static func withWide<T>(_ s: String, _ body: (LPCWSTR?) -> T) -> T {
        var buffer = Win32.wide(s)
        return buffer.withUnsafeBufferPointer { body($0.baseAddress) }
    }

    static func dpi(_ hwnd: HWND?) -> UINT {
        guard let hwnd else { return 96 }
        let value = GetDpiForWindow(hwnd)
        return value == 0 ? 96 : value
    }

    /// 按 96 DPI 的设计坐标换算到当前 DPI。
    static func scaled(_ value: Int32, dpi: UINT) -> Int32 {
        Int32((Double(value) * Double(dpi) / 96.0).rounded())
    }

    /// 创建字体；`points` 为磅值（界面按 9/10/11 磅设计）。
    static func makeFont(points: Int32, dpi: UINT, bold: Bool = false) -> HFONT? {
        let height = -Int32((Double(points) * Double(dpi) / 72.0).rounded())
        let weight = bold ? FW_SEMIBOLD : FW_NORMAL
        return withWide("Microsoft YaHei UI") { face in
            CreateFontW(height, 0, 0, 0, weight, 0, 0, 0, DWORD(DEFAULT_CHARSET),
                        DWORD(OUT_DEFAULT_PRECIS), DWORD(CLIP_DEFAULT_PRECIS),
                        DWORD(CLEARTYPE_QUALITY), DWORD(DEFAULT_PITCH), face)
        }
    }

    /// `RGB` 宏在 Swift 里不可用，这里手算。
    static func rgb(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> COLORREF {
        COLORREF(r) | (COLORREF(g) << 8) | (COLORREF(b) << 16)
    }

    static func setFont(_ font: HFONT?, of hwnd: HWND?) {
        guard let font else { return }
        _ = SendMessageW(hwnd, UINT(WM_SETFONT), WPARAM(UInt(bitPattern: font)), 1)
    }

    /// 创建一个子控件，`id` 为命令消息里回传的控件 ID。
    static func control(
        _ className: String, style: Int32, parent: HWND?, id: Int,
        x: Int32, y: Int32, width: Int32, height: Int32
    ) -> HWND? {
        withWide(className) { name in
            CreateWindowExW(0, name, nil, DWORD(style), x, y, width, height, parent,
                            HMENU(bitPattern: id), GetModuleHandleW(nil), nil)
        }
    }

    static func text(of hwnd: HWND?) -> String {
        guard let hwnd else { return "" }
        let length = GetWindowTextLengthW(hwnd)
        guard length > 0 else { return "" }
        var buffer = [WCHAR](repeating: 0, count: Int(length) + 1)
        _ = buffer.withUnsafeMutableBufferPointer { pointer in
            GetWindowTextW(hwnd, pointer.baseAddress, Int32(pointer.count))
        }
        return Win32.string(buffer)
    }

    static func setText(_ s: String, of hwnd: HWND?) {
        guard let hwnd else { return }
        withWide(s) { pointer in
            _ = SetWindowTextW(hwnd, pointer)
        }
    }

    static func isChecked(_ hwnd: HWND?) -> Bool {
        SendMessageW(hwnd, UINT(BM_GETCHECK), 0, 0) == LRESULT(BST_CHECKED)
    }

    static func setChecked(_ on: Bool, of hwnd: HWND?) {
        let state = on ? BST_CHECKED : BST_UNCHECKED
        _ = SendMessageW(hwnd, UINT(BM_SETCHECK), WPARAM(UInt32(bitPattern: state)), 0)
    }

    /// 用 `DrawTextW` 量出一段文字在给定宽度下的高度。
    static func measure(_ text: String, width: Int32, font: HFONT?, flags: UINT) -> Int32 {
        guard width > 0, !text.isEmpty else { return 0 }
        var measured = RECT(left: 0, top: 0, right: width, bottom: 0)
        guard let dc = CreateCompatibleDC(nil) else { return 0 }
        defer { DeleteDC(dc) }
        let previous = SelectObject(dc, font)
        defer { if let previous { _ = SelectObject(dc, previous) } }
        var buffer = Array(text.utf16) + [0]
        _ = buffer.withUnsafeMutableBufferPointer { pointer in
            DrawTextW(dc, pointer.baseAddress, -1, &measured, flags | UINT(DT_CALCRECT))
        }
        return measured.bottom - measured.top
    }

    /// 把窗口（含子控件）画进内存位图并存成 BMP；窗口可以不可见（自检用）。
    static func snapshot(
        of hwnd: HWND?, width: Int, height: Int, to path: String,
        flags: UINT = UINT(PRF_CLIENT | PRF_ERASEBKGND | PRF_CHILDREN)
    ) -> Bool {
        guard let hwnd, width > 0, height > 0, let dc = CreateCompatibleDC(nil) else { return false }
        defer { DeleteDC(dc) }
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = LONG(width)
        info.bmiHeader.biHeight = -LONG(height)   // 负高度：自上而下
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        var pointer: UnsafeMutableRawPointer?
        let bitmap = withUnsafePointer(to: &info) { infoPointer in
            infoPointer.withMemoryRebound(to: BITMAPINFO.self, capacity: 1) { rebound in
                CreateDIBSection(dc, rebound, UINT(DIB_RGB_COLORS), &pointer, nil, 0)
            }
        }
        guard let bitmap, let pointer else { return false }
        let previous = SelectObject(dc, bitmap)
        _ = SendMessageW(hwnd, UINT(WM_PRINT), WPARAM(UInt(bitPattern: dc)), LPARAM(flags))
        if let previous { _ = SelectObject(dc, previous) }
        let ok = ImageDump.writeBMP(bits: pointer, width: width, height: height, to: path,
                                    premultiplied: false)
        DeleteObject(bitmap)
        return ok
    }

    /// 在 `dc` 上画一段文字（`DT_WORDBREAK` 或单行）。
    static func draw(
        _ text: String, in dc: HDC?, rect: inout RECT, font: HFONT?, flags: UINT, color: COLORREF
    ) {
        guard let dc, !text.isEmpty else { return }
        let previousFont = SelectObject(dc, font)
        let previousColor = SetTextColor(dc, color)
        let previousMode = SetBkMode(dc, TRANSPARENT)
        var buffer = Array(text.utf16) + [0]
        _ = buffer.withUnsafeMutableBufferPointer { pointer in
            DrawTextW(dc, pointer.baseAddress, -1, &rect, flags)
        }
        _ = SetBkMode(dc, previousMode)
        _ = SetTextColor(dc, previousColor)
        if let previousFont { _ = SelectObject(dc, previousFont) }
    }
}
