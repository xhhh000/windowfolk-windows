import Foundation

/// 把 32 位 PARGB 像素写成 32 位 BMP（自检用）。
///
/// 不走 GDI+ 的编码器：导出只是开发期检查，BMP 无需外部依赖，
/// 并且能看清合成后的像素（预乘 alpha 会先叠到浅灰底上，避免看起来发黑）。
enum ImageDump {
    /// - Parameter premultiplied: 像素是否为预乘 alpha（GDI+ 画的画布是；`BitBlt` 截屏不是）。
    static func writeBMP(bits: UnsafeRawPointer, width: Int, height: Int, to path: String,
                          background: UInt32 = 0xFFEDEDED,
                          premultiplied: Bool = true) -> Bool {
        guard width > 0, height > 0 else { return false }
        let stride = width * 4
        let pixelBytes = stride * height
        var data = Data(capacity: 54 + pixelBytes)

        func append(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }

        data.append(contentsOf: [0x42, 0x4D])          // "BM"
        append(UInt32(54 + pixelBytes))                // 文件大小
        append(0)                                      // 保留
        append(54)                                     // 像素起始偏移
        append(40)                                     // BITMAPINFOHEADER 大小
        append(UInt32(width))
        append(UInt32(bitPattern: Int32(-height)))     // 负高度：自上而下
        append16(1)                                    // 平面数
        append16(32)                                   // 每像素位数
        append(0)                                      // BI_RGB
        append(UInt32(pixelBytes))
        append(2835); append(2835)                     // 72 DPI
        append(0); append(0)                           // 调色板

        let bgR = (background >> 16) & 0xFF
        let bgG = (background >> 8) & 0xFF
        let bgB = background & 0xFF
        var row = [UInt8](repeating: 0, count: stride)
        for y in 0..<height {
            let source = bits.advanced(by: y * stride).assumingMemoryBound(to: UInt8.self)
            for x in 0..<width {
                let i = x * 4
                let b = UInt32(source[i])
                let g = UInt32(source[i + 1])
                let r = UInt32(source[i + 2])
                let a = UInt32(source[i + 3])
                if premultiplied {
                    // 预乘 alpha 还原到不透明背景上。
                    let inverse = 255 - a
                    row[i] = UInt8(min(255, b + bgB * inverse / 255))
                    row[i + 1] = UInt8(min(255, g + bgG * inverse / 255))
                    row[i + 2] = UInt8(min(255, r + bgR * inverse / 255))
                } else {
                    row[i] = UInt8(truncatingIfNeeded: b)
                    row[i + 1] = UInt8(truncatingIfNeeded: g)
                    row[i + 2] = UInt8(truncatingIfNeeded: r)
                }
                row[i + 3] = 255
            }
            data.append(contentsOf: row)
        }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}
