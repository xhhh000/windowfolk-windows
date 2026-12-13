import CWindowfolkWin
import Foundation
import WindowfolkCore

/// GDI+ 的 Swift 侧封装：进程级初始化、PNG 图片缓存、绘图目标。
///
/// 绘制结果直接写进 Overlay 的 DIB 内存（32bpp 预乘 alpha），
/// `UpdateLayeredWindow` 直接使用同一块内存，不需要额外拷贝或颜色键。
enum Gp {
    // GDI+ 初始化是进程级一次性动作，只在主线程调用。
    nonisolated(unsafe) private static var started = false

    @discardableResult
    static func start() -> Bool {
        guard !started else { return true }
        started = wf_gdiplus_start() == 0
        return started
    }

    static func stop() {
        guard started else { return }
        wf_gdiplus_stop()
        started = false
    }
}

/// 一张已加载的图片（sprite sheet）。用 class 而非 struct，靠 deinit 释放原生句柄。
final class GpImage {
    let handle: WFGpImage
    let width: Int
    let height: Int
    /// 句柄是否由本对象负责释放（镜像副本是，借用他人的不是）。
    private let ownsHandle: Bool
    private var mirroredStored: GpImage?

    init?(path: String) {
        guard let handle = Win32.wide(path).withUnsafeBufferPointer({ buffer -> WFGpImage? in
            wf_image_load(buffer.baseAddress)
        }) else { return nil }
        var w: Int32 = 0
        var h: Int32 = 0
        wf_image_size(handle, &w, &h)
        guard w > 0, h > 0 else {
            wf_image_free(handle)
            return nil
        }
        self.handle = handle
        self.width = Int(w)
        self.height = Int(h)
        self.ownsHandle = true
    }

    private init(handle: WFGpImage, width: Int, height: Int, ownsHandle: Bool) {
        self.handle = handle
        self.width = width
        self.height = height
        self.ownsHandle = ownsHandle
    }

    deinit {
        if ownsHandle { wf_image_free(handle) }
    }

    /// 整张 sheet 逐行翻转的镜像副本（懒创建）。
    ///
    /// 不用 GDI+ 的镜像绘制：它在预乘 alpha 的目标位图上不出图。
    /// 翻转整张 sheet 会同时反转帧顺序，调用方要按 `frames - 1 - frame` 取帧。
    var mirrored: GpImage? {
        if let mirroredStored { return mirroredStored }
        guard let copy = wf_image_mirrored(handle) else { return nil }
        let image = GpImage(handle: copy, width: width, height: height, ownsHandle: true)
        mirroredStored = image
        return image
    }
}

/// 绘图目标：一块由 Overlay 持有的 32bpp 位图内存。
final class GpCanvas {
    private var canvas = WFCanvas()
    let width: Int
    let height: Int

    init?(bits: UnsafeMutableRawPointer, width: Int, height: Int) {
        self.width = width
        self.height = height
        guard wf_canvas_create(bits, Int32(width), Int32(height), Int32(width * 4), &canvas) == 0 else {
            return nil
        }
    }

    /// 离屏画布（内存由 GDI+ 自己分配），用于导出图片自检。
    init?(offscreenWidth width: Int, offscreenHeight height: Int) {
        self.width = width
        self.height = height
        guard wf_canvas_create_own(Int32(width), Int32(height), &canvas) == 0 else { return nil }
    }

    deinit {
        wf_canvas_destroy(&canvas)
    }

    func setSmooth(_ smooth: Bool) {
        wf_canvas_set_smooth(&canvas, smooth ? 1 : 0)
    }

    func clear() {
        wf_canvas_clear(&canvas)
    }

    /// 把绘制结果立刻写回位图内存（`UpdateLayeredWindow` 之前调用）。
    func flush() {
        wf_canvas_flush(&canvas)
    }

    /// 按底边中点绘制一帧。`size` 为 Core 单位，`scale` 为 DPI 缩放。
    func drawFrame(_ image: GpImage, frame: Int, frames: Int, bottomCenter: Point, size: AssetSize,
                   scale: Double, mirror: Bool = false, lift: Double = 0) {
        let w = Int((size.width * scale).rounded())
        let h = Int((size.height * scale).rounded())
        guard w > 0, h > 0 else { return }
        let frameWidth = image.width / max(frames, 1)
        let sx = frameWidth * min(max(frame, 0), max(frames - 1, 0))
        let dx = Int((bottomCenter.x * scale).rounded()) - w / 2
        let dy = Int(((bottomCenter.y - lift) * scale).rounded()) - h
        wf_canvas_draw_image(&canvas, image.handle, Int32(sx), 0, Int32(frameWidth), Int32(image.height),
                             Int32(dx), Int32(dy), Int32(w), Int32(h), mirror ? 1 : 0)
    }

    /// 像素空间的贴图：源矩形与目标矩形都用像素，受当前变换影响。
    /// 木板的平铺单元、气泡底框的九宫格拉伸都用它（不再折算 Core 坐标）。
    func drawImagePixels(_ image: GpImage, srcX: Int, srcY: Int, srcW: Int, srcH: Int,
                         dstX: Double, dstY: Double, dstW: Double, dstH: Double,
                         mirror: Bool = false) {
        guard srcW > 0, srcH > 0, dstW >= 0.5, dstH >= 0.5 else { return }
        wf_canvas_draw_image(&canvas, image.handle, Int32(srcX), Int32(srcY), Int32(srcW), Int32(srcH),
                             Int32(dstX.rounded()), Int32(dstY.rounded()),
                             Int32(max(dstW.rounded(), 1)), Int32(max(dstH.rounded(), 1)),
                             mirror ? 1 : 0)
    }

    /// 把整幅图片画进一个矩形（左上角定位）。
    func drawRect(_ image: GpImage, x: Double, y: Double, w: Double, h: Double, scale: Double) {
        wf_canvas_draw_image(&canvas, image.handle, 0, 0, Int32(image.width), Int32(image.height),
                             Int32((x * scale).rounded()), Int32((y * scale).rounded()),
                             Int32((w * scale).rounded()), Int32((h * scale).rounded()), 0)
    }

    func fill(_ rect: Rect, argb: UInt32, scale: Double) {
        wf_canvas_fill_rect(&canvas, Int32((rect.minX * scale).rounded()), Int32((rect.minY * scale).rounded()),
                            Int32((rect.width * scale).rounded()), Int32((rect.height * scale).rounded()), argb)
    }

    func line(_ a: Point, _ b: Point, argb: UInt32, width: Double, scale: Double) {
        wf_canvas_draw_line(&canvas, Int32((a.x * scale).rounded()), Int32((a.y * scale).rounded()),
                            Int32((b.x * scale).rounded()), Int32((b.y * scale).rounded()),
                            argb, Int32(max((width * scale).rounded(), 1)))
    }

    /// 在像素空间画一条线（不经 Core 坐标缩放，供倾斜的木板/梯子用）。
    func pixelLine(x1: Double, y1: Double, x2: Double, y2: Double, argb: UInt32, width: Double) {
        wf_canvas_draw_line(&canvas, Int32(x1.rounded()), Int32(y1.rounded()),
                            Int32(x2.rounded()), Int32(y2.rounded()),
                            argb, Int32(max(width.rounded(), 1)))
    }

    func text(_ string: String, in rect: Rect, argb: UInt32, size: Double, scale: Double) {
        Win32.wide(string).withUnsafeBufferPointer { buffer in
            wf_canvas_draw_text(&canvas, buffer.baseAddress,
                                Int32((rect.minX * scale).rounded()), Int32((rect.minY * scale).rounded()),
                                Int32((rect.width * scale).rounded()), Int32((rect.height * scale).rounded()),
                                argb, Int32((size * scale).rounded()))
        }
    }

    /// 单行文字在给定字号下的像素宽度。
    static func textWidth(_ string: String, pixelSize: Double) -> Double {
        Win32.wide(string).withUnsafeBufferPointer { buffer in
            Double(wf_text_width(buffer.baseAddress, Int32(max(pixelSize.rounded(), 1))))
        }
    }

    // MARK: - 变换

    /// 把绘制坐标系平移到 `(dx, dy)` 像素处并按 `radians` 旋转；必须与 `popTransform` 成对调用。
    func pushTransform(dx: Double, dy: Double, radians: Double) {
        wf_canvas_push_transform(&canvas, Float(dx), Float(dy), Float(radians))
    }

    func popTransform() {
        wf_canvas_pop_transform(&canvas)
    }

    // MARK: - 形状

    func fillRoundRect(_ rect: Rect, radius: Double, argb: UInt32, scale: Double) {
        wf_canvas_fill_round_rect(&canvas, Float(rect.minX * scale), Float(rect.minY * scale),
                                  Float(rect.width * scale), Float(rect.height * scale),
                                  Float(radius * scale), argb)
    }

    func strokeRoundRect(_ rect: Rect, radius: Double, argb: UInt32, width: Double, scale: Double) {
        wf_canvas_stroke_round_rect(&canvas, Float(rect.minX * scale), Float(rect.minY * scale),
                                    Float(rect.width * scale), Float(rect.height * scale),
                                    Float(radius * scale), argb, Float(width * scale))
    }

    func fillEllipse(_ rect: Rect, argb: UInt32, scale: Double) {
        wf_canvas_fill_ellipse(&canvas, Float(rect.minX * scale), Float(rect.minY * scale),
                               Float(rect.width * scale), Float(rect.height * scale), argb)
    }

    func strokeEllipse(_ rect: Rect, argb: UInt32, width: Double, scale: Double) {
        wf_canvas_stroke_ellipse(&canvas, Float(rect.minX * scale), Float(rect.minY * scale),
                                 Float(rect.width * scale), Float(rect.height * scale),
                                 argb, Float(width * scale))
    }
}

/// 素材目录扫描与缓存（对应 macOS 的 `AssetProvider`）。
///
/// 目录按 `AssetCatalog.directoryCandidates` 的顺序查找；缺失或不合格的素材回退为纯色占位块，
/// 与 macOS 版「缺图不影响运行」的约定一致。
final class Assets {
    private var images: [String: GpImage] = [:]
    private(set) var directory: String?

    init() {
        let env = ProcessInfo.processInfo.environment
        let cwd = FileManager.default.currentDirectoryPath
        let candidates = AssetCatalog.directoryCandidates(environment: env, bundleResourcePath: nil,
                                                          currentDirectory: cwd)
        directory = AssetCatalog.selectDirectory(candidates) { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        }
        guard let directory else { return }
        for spec in AssetCatalog.all {
            let path = (directory as NSString).appendingPathComponent(spec.fileName)
            guard FileManager.default.fileExists(atPath: path), let image = GpImage(path: path) else { continue }
            // 校验像素尺寸：不合格的素材按缺失处理，不替换占位图形。
            guard image.height == spec.expectedPixelHeight,
                  image.width % max(spec.frames, 1) == 0,
                  image.width / max(spec.frames, 1) == Int((spec.size.width * AssetCatalog.pixelScale).rounded())
            else { continue }
            images[spec.key] = image
        }
    }

    func image(_ key: String) -> GpImage? { images[key] }

    var loadedCount: Int { images.count }
}
