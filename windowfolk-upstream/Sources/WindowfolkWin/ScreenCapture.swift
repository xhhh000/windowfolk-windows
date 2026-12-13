import Foundation
import WinSDK

/// 截取桌面（含本进程的分层窗口）并存成 BMP，用于自检「窗口真的画到屏幕上了」。
///
/// 用 `BitBlt` 从屏幕 DC 复制到一块 32bpp DIB；DWM 合成后的内容会被一并复制，
/// 因此可以看到 Overlay 与底层窗口的叠加结果。
enum ScreenCapture {
    static func capture(to path: String) -> Bool {
        let screenDC = GetDC(nil)
        guard let screenDC else { return false }
        defer { ReleaseDC(nil, screenDC) }

        let width = Int(GetSystemMetrics(SM_CXSCREEN))
        let height = Int(GetSystemMetrics(SM_CYSCREEN))
        guard width > 0, height > 0 else { return false }

        guard let memoryDC = CreateCompatibleDC(screenDC) else { return false }
        defer { DeleteDC(memoryDC) }

        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = LONG(width)
        info.bmiHeader.biHeight = -LONG(height)   // 负高度：自上而下
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)

        var bits: UnsafeMutableRawPointer?
        guard let bitmap = withUnsafePointer(to: &info, { pointer in
            pointer.withMemoryRebound(to: BITMAPINFO.self, capacity: 1) { infoPointer in
                CreateDIBSection(memoryDC, infoPointer, UINT(DIB_RGB_COLORS), &bits, nil, 0)
            }
        }), let bits else { return false }
        defer { DeleteObject(bitmap) }

        let previous = SelectObject(memoryDC, bitmap)
        defer { if let previous { _ = SelectObject(memoryDC, previous) } }

        guard BitBlt(memoryDC, 0, 0, Int32(width), Int32(height), screenDC, 0, 0,
                     DWORD(SRCCOPY | CAPTUREBLT)) else { return false }
        // CAPTUREBLT 复制整幅含分层窗口的画面；位图里没有 alpha，写 BMP 时按不透明处理。
        return ImageDump.writeBMP(bits: bits, width: width, height: height, to: path,
                                  background: 0, premultiplied: false)
    }
}
