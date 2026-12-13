import Foundation
import WindowfolkCore

/// 按 `WorldView` 把一帧画到 GDI+ 画布上（对应 macOS 的 `SceneRenderer`）。
///
/// 与 SpriteKit 版最大的差别：这里是立即模式，每帧从头重画，不需要复用节点。
/// 绘制层级照抄 `SceneRenderer` 的 zPosition：
/// Toolbox(10) → 木板/梯子(20) → Decor/Visit_Flag(25) → 物件(30) → 居民(50)
/// → 手持物件(55) → 拖动预览(60) → 拖动中的物件与 Decor(65) → 气泡与小心思(70) → 路面调试线(100)。
@MainActor
final class ScenePainter {
    private let assets: Assets
    private let constants: Tunables
    /// 主显示器的 DPI 缩放；Core 坐标乘它得到像素。
    private(set) var scale: Double

    /// 循环动画的播放速度（帧/秒）；`GameLoop` 切换轮询档位时设置（任务 17.2）。
    var loopAnimationFPS: Double = ScenePainter.residentAnimationFPS
    static let residentAnimationFPS: Double = 8
    static let idleAnimationFPS: Double = 2

    /// 每位居民进入当前状态的时刻，用于 `celebrating` 只播放一遍。
    private var stateEntered: [ResidentID: (state: ResidentState, time: Double)] = [:]

    init(assets: Assets, constants: Tunables, scale: Double) {
        self.assets = assets
        self.constants = constants
        self.scale = scale
    }

    func setScale(_ newValue: Double) {
        scale = newValue
        stateEntered.removeAll()
    }

    // MARK: - 颜色（与 macOS 版一致）

    private enum Palette {
        static let ledge: UInt32 = 0xFF007AFF      // systemBlue
        static let ground: UInt32 = 0xFF996633     // brown(0.6, 0.4, 0.2)
        static let plank: UInt32 = 0xFFFF9500      // systemOrange
        static let validPreview: UInt32 = 0xFF28C840
        static let invalidPreview: UInt32 = 0xFFFF3B30
        static let slotFill: UInt32 = 0xFFA8703D   // 0.66, 0.44, 0.24
        static let slotStroke: UInt32 = 0xFF66401F // 0.40, 0.25, 0.12
        static let slotGrain: UInt32 = 0xFF85542B  // 0.52, 0.33, 0.17
        static let bubbleFill: UInt32 = 0xF5FFFFFF // 白 0.96
        static let bubbleStroke: UInt32 = 0xFF8C8C94 // 0.55, 0.55, 0.58
        static let thoughtText: UInt32 = 0xFF292424 // 0.16, 0.14, 0.14
    }

    /// 路面色（`SurfaceID` 三类各一色）。用 `if case` 让未知类型落到橙色。
    static func color(for id: SurfaceID) -> UInt32 {
        if case .ground = id { return Palette.ground }
        if case .ledge = id { return Palette.ledge }
        return Palette.plank
    }

    // MARK: - 入口

    /// 画一整帧。`time` 为单调时钟秒数（动画用）。
    func paint(_ view: WorldView, into canvas: GpCanvas, time: Double) {
        drawToolbox(view, canvas)
        for plank in view.planks { drawPlank(plank.shape, canvas, tint: nil) }
        for ladder in view.ladders { drawLadder(ladder.shape, canvas, tint: nil) }
        for decor in view.decors where !decor.isDragged {
            drawDecor(decor, isNight: view.isNight, canvas)
        }
        for flag in view.visitFlags { drawVisitFlag(flag, canvas) }
        for item in view.items where !item.isDragged && item.holder == nil { drawItem(item, canvas) }
        for resident in view.residents { drawResident(resident, story: view.story, canvas, time: time) }
        for item in view.items where !item.isDragged && item.holder != nil { drawItem(item, canvas) }
        drawPreview(view, canvas)
        for item in view.items where item.isDragged { drawItem(item, canvas) }
        for decor in view.decors where decor.isDragged {
            drawDecor(decor, isNight: view.isNight, canvas)
        }
        for resident in view.residents { drawBubblesAndThought(resident, canvas) }
        if view.showSurfaces { drawSurfaceLines(view.surfaces, canvas) }
    }

    // MARK: - 坐标

    /// Core 坐标 → 画布像素。Overlay 窗口原点就是主显示器左上角，因此只需乘缩放。
    private func px(_ p: Point) -> (x: Double, y: Double) { (p.x * scale, p.y * scale) }

    private func image(_ key: String) -> GpImage? { assets.image(key) }

    /// 以底边中点绘制一张 sprite（尺寸为 pt，按 `scale` 换算成像素）。
    ///
    /// 朝左时不用 GDI+ 的镜像绘制（在预乘位图上不出图），改用预先翻转过的 sheet：
    /// 整张 sheet 翻转会同时反转帧顺序，因此帧号取 `frames - 1 - frame`。
    private func drawSprite(_ key: String, bottomCenter: Point, size: AssetSize, frame: Int = 0,
                            frames: Int = 1, lift: Double = 0, canvas: GpCanvas, mirror: Bool = false) {
        guard var sheet = image(key) else { return }
        var frameIndex = min(max(frame, 0), max(frames - 1, 0))
        if mirror {
            guard let flipped = sheet.mirrored else { return }
            sheet = flipped
            frameIndex = max(frames, 1) - 1 - frameIndex
        }
        canvas.drawFrame(sheet, frame: frameIndex, frames: max(frames, 1), bottomCenter: bottomCenter,
                         size: size, scale: scale, lift: lift)
    }

    // MARK: - Toolbox

    private func drawToolbox(_ view: WorldView, _ canvas: GpCanvas) {
        let frame = view.toolbox
        // 外框左侧 72pt 是 v1 的 `toolbox` 图（Plank、Ladder 两区）。
        let base = Rect(minX: frame.minX, minY: frame.minY,
                        width: min(frame.width, ToolboxLayout.zoneWidth * 2), height: frame.height)
        if let sheet = image(AssetCatalog.toolboxKey) {
            let o = px(Point(x: base.minX, y: base.minY))
            canvas.drawImagePixels(sheet, srcX: 0, srcY: 0, srcW: sheet.width, srcH: sheet.height,
                                   dstX: o.x, dstY: o.y,
                                   dstW: base.width * scale, dstH: base.height * scale)
        }
        for type in DecorType.allCases where view.unlockedDecor.contains(type) {
            guard let zone = ToolboxLayout.zoneFrame(.decor(type), screen: view.screen,
                                                     unlocked: view.unlockedDecor) else { continue }
            drawDecorSlot(type, in: zone, unlocked: view.unlockedDecor, view: view, canvas)
        }
    }

    /// 一个 Decor_Slot：同色木箱底 + 该 Decor 的缩小图标，晃动只改内容的水平偏移。
    private func drawDecorSlot(_ type: DecorType, in zone: Rect, unlocked: Set<DecorType>,
                               view: WorldView, _ canvas: GpCanvas) {
        let shake = Self.shakeOffset(view.toolboxShake, zone: .decor(type),
                                      duration: constants.toolboxShakeDuration)
        let rect = Rect(minX: zone.minX + shake, minY: zone.minY, width: zone.width, height: zone.height)
        // 与 `toolbox` 占位图的箱身相同：底部留 1pt，顶部留 7pt 给露出箱口的物件。
        let box = Rect(minX: rect.minX + 1, minY: rect.minY + 1,
                       width: max(rect.width - 2, 1), height: max(rect.height - 8, 1))
        canvas.fillRoundRect(box, radius: 3, argb: Palette.slotFill, scale: scale)
        canvas.strokeRoundRect(box, radius: 3, argb: Palette.slotStroke, width: 1.5, scale: scale)
        canvas.line(Point(x: rect.minX + 4, y: box.midY - 4),
                    Point(x: rect.maxX - 4, y: box.midY - 4),
                    argb: Palette.slotGrain, width: 0.8, scale: scale)

        // 工具箱里始终显示 Lamp 的不发光外观。
        let size = SpriteMetrics.decorSize(type)
        let shrink = min(0.85, 28 / max(size.width, 1), 26 / max(size.height, 1))
        let iconSize = AssetSize(width: size.width * shrink, height: size.height * shrink)
        drawSprite(AssetCatalog.decorKey(type, isNight: false),
                   bottomCenter: Point(x: rect.midX, y: box.minY + 5),
                   size: iconSize, canvas: canvas)
    }

    /// 晃动偏移：在晃动时长内走一个完整正弦周期（先右后左再回中），结束或不是该取物区时为 0。
    static func shakeOffset(_ shake: ToolboxShake?, zone: ToolboxZone, duration: Double) -> Double {
        guard let shake, shake.zone == zone, duration > 0 else { return 0 }
        let progress = min(1, max(0, 1 - shake.remaining / duration))
        return 3 * sin(2 * Double.pi * progress)
    }

    // MARK: - 木板与梯子

    /// 木板上表面的左右端点（Core 坐标）。已架设木板的上表面就是 Plank Surface。
    static func plankTopEdge(_ shape: PlankView.Shape) -> (Point, Point) {
        switch shape {
        case let .placed(left, right):
            return (left, right)
        case let .loose(c):
            let half = SpriteMetrics.loosePlankLength / 2
            let y = c.y - SpriteMetrics.plankThickness
            return (Point(x: c.x - half, y: y), Point(x: c.x + half, y: y))
        }
    }

    /// 梯子中轴线的两端（Core 坐标）：已架设从下端到上端；平放时中轴线在底边中点上方半个梯宽处。
    static func ladderAxis(_ shape: LadderView.Shape) -> (Point, Point) {
        switch shape {
        case let .placed(top, bottom):
            return (bottom, top)
        case let .loose(c):
            let half = SpriteMetrics.looseLadderLength / 2
            let y = c.y - SpriteMetrics.ladderWidth / 2
            return (Point(x: c.x - half, y: y), Point(x: c.x + half, y: y))
        }
    }

    private func drawPlank(_ shape: PlankView.Shape, _ canvas: GpCanvas, tint: UInt32?) {
        let (left, right) = Self.plankTopEdge(shape)
        drawPlankTiles(left: left, right: right, tint: tint, canvas)
    }

    /// 沿上表面从左端到右端平铺 `plank` 单元，厚度向下延伸，可倾斜。
    private func drawPlankTiles(left: Point, right: Point, tint: UInt32?, _ canvas: GpCanvas) {
        guard let sheet = image(AssetCatalog.plankKey) else { return }
        let l = px(left)
        let r = px(right)
        let dx = r.x - l.x
        let dy = r.y - l.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length >= 1 else { return }
        let tileWidth = AssetCatalog.plankTileSize.width * scale
        let tileHeight = AssetCatalog.plankTileSize.height * scale
        guard tileWidth >= 1 else { return }
        canvas.pushTransform(dx: l.x, dy: l.y, radians: atan2(dy, dx))
        var x = 0.0
        while x < length - 0.01 {
            let w = min(tileWidth, length - x)
            // 最后一块不足一个单元时裁掉纹理右侧，而不是拉伸。
            let sourceWidth = Int((Double(sheet.width) * (w / tileWidth)).rounded())
            canvas.drawImagePixels(sheet, srcX: 0, srcY: 0, srcW: max(sourceWidth, 1), srcH: sheet.height,
                                   dstX: x, dstY: 0, dstW: w, dstH: tileHeight)
            if let tint {
                canvas.fill(Rect(minX: x, minY: 0, width: w, height: tileHeight), argb: tint, scale: 1)
            }
            x += w
        }
        canvas.popTransform()
    }

    private func drawLadder(_ shape: LadderView.Shape, _ canvas: GpCanvas, tint: UInt32?) {
        let (foot, head) = Self.ladderAxis(shape)
        guard let sheet = image(AssetCatalog.ladderKey) else { return }
        let f = px(foot)
        let h = px(head)
        let dx = h.x - f.x
        let dy = h.y - f.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length >= 1 else { return }
        let tileWidth = AssetCatalog.ladderTileSize.width * scale
        let tileHeight = AssetCatalog.ladderTileSize.height * scale
        guard tileHeight >= 1 else { return }
        // 平铺沿节点本地 +y 方向；旋转让 +y 指向 head。
        canvas.pushTransform(dx: f.x, dy: f.y, radians: atan2(dy, dx) - .pi / 2)
        var y = 0.0
        while y < length - 0.01 {
            let height = min(tileHeight, length - y)
            // 最后一块不足一个单元时裁掉纹理上侧，而不是拉伸。
            let sourceHeight = Int((Double(sheet.height) * (height / tileHeight)).rounded())
            canvas.drawImagePixels(sheet, srcX: 0, srcY: 0, srcW: sheet.width, srcH: max(sourceHeight, 1),
                                   dstX: -tileWidth / 2, dstY: y, dstW: tileWidth, dstH: height)
            if let tint {
                canvas.fill(Rect(minX: -tileWidth / 2, minY: y, width: tileWidth, height: height),
                            argb: tint, scale: 1)
            }
            y += height
        }
        canvas.popTransform()
    }

    // MARK: - 物件、Decor、Visit_Flag

    private func drawItem(_ item: ItemView, _ canvas: GpCanvas) {
        drawSprite(item.assetKey, bottomCenter: item.position, size: SpriteMetrics.itemSize(item.kind),
                   lift: item.jumpLift, canvas: canvas)
    }

    private func drawDecor(_ decor: DecorView, isNight: Bool, _ canvas: GpCanvas) {
        drawSprite(AssetCatalog.decorKey(decor.type, isNight: isNight), bottomCenter: decor.position,
                   size: SpriteMetrics.decorSize(decor.type), canvas: canvas)
    }

    private func drawVisitFlag(_ point: Point, _ canvas: GpCanvas) {
        drawSprite(AssetCatalog.visitFlagKey, bottomCenter: point, size: SpriteMetrics.visitFlag, canvas: canvas)
    }

    // MARK: - 居民

    /// 选出居民当前应显示的动画帧：`planting` 按进度、`celebrating` 播一遍、其余按 fps 循环。
    static func animationFrame(state: ResidentState, frames: Int, time: Double,
                               enteredAt: Double, plantingProgress: Double?,
                               plantDuration: Double, fps: Double = residentAnimationFPS) -> Int {
        let count = max(1, frames)
        switch state {
        case .planting:
            let progress = plantingProgress ?? (time - enteredAt) / max(0.01, plantDuration)
            return min(count - 1, max(0, Int(progress * Double(count))))
        case .celebrating:
            let elapsed = max(0, time - enteredAt)
            let progress = elapsed / max(0.01, StoryDirector.celebrateDuration)
            return min(count - 1, Int(progress * Double(count)))
        default:
            return Int(time * fps) % count
        }
    }

    private func drawResident(_ resident: ResidentView, story: StoryView?, _ canvas: GpCanvas, time: Double) {
        // 隐藏窗口上的居民不绘制（Requirement 5.2）。
        guard !resident.isHidden, let position = resident.position else { return }
        if stateEntered[resident.id]?.state != resident.state {
            stateEntered[resident.id] = (resident.state, time)
        }
        let spec = AssetCatalog.residentSpec(resident.id, resident.state)
        let frame = Self.animationFrame(
            state: resident.state, frames: spec.frames, time: time,
            enteredAt: stateEntered[resident.id]?.time ?? time,
            plantingProgress: story?.stage == .planting ? story?.plantingProgress : nil,
            plantDuration: constants.plantAnimationDuration, fps: loopAnimationFPS)
        drawSprite(AssetCatalog.residentKey(resident.id, resident.state), bottomCenter: position,
                   size: AssetCatalog.residentSize, frame: frame, frames: spec.frames,
                   lift: resident.jumpLift + resident.seatLift, canvas: canvas,
                   mirror: resident.facing == .left)
    }

    // MARK: - 气泡与小心思

    /// 每位居民头顶的两个气泡槽：剧情气泡贴着头顶，戳居民的「?」在它上方。
    /// 返回本帧显示的图标气泡个数，Thought 气泡画在它们上方。
    private func drawBubblesAndThought(_ resident: ResidentView, _ canvas: GpCanvas) {
        guard !resident.isHidden, let position = resident.position else { return }
        var y = ThoughtLayout.headTop(of: resident)?.y ?? position.y
        var count = 0

        let poking = (resident.poke?.bubbleRemaining ?? 0) > 0
        let storyBubble = Self.storyBubble(resident.bubble, poking: poking)
        if let icon = storyBubble.map(BubbleIcon.init) {
            drawBubbleIcon(icon, receiver: Self.wishReceiver(storyBubble),
                           mirrored: Self.isMirrored(storyBubble),
                           bottomCenter: Point(x: position.x, y: y - Self.bubbleGap), canvas)
            y -= SpriteMetrics.bubble.height + Self.bubbleGap
            count += 1
        }
        if poking {
            drawBubbleIcon(.question, receiver: nil, mirrored: false,
                           bottomCenter: Point(x: position.x, y: y - Self.bubbleGap), canvas)
            count += 1
        }
        drawThought(resident, iconBubblesBelow: count, canvas)
    }

    static let bubbleGap: Double = 2

    /// 剧情槽本帧显示的气泡：「?」显示期间 Wish_Bubble 让位，其余气泡照常。
    static func storyBubble(_ bubble: Bubble?, poking: Bool) -> Bubble? {
        guard poking else { return bubble }
        switch bubble {
        case .wishIcon, .wish: return nil
        default: return bubble
        }
    }

    /// 「小旗」气泡的箭头朝左时整个气泡水平镜像。
    static func isMirrored(_ bubble: Bubble?) -> Bool {
        if case .wishIcon(.flag(arrow: .left)) = bubble { return true }
        return false
    }

    private static func wishReceiver(_ bubble: Bubble?) -> ResidentID? {
        if case let .wish(receiver) = bubble { return receiver }
        return nil
    }

    /// 一个图标气泡：底边中点为锚点；许愿气泡在右侧叠加 Receiver 的小头像。
    private func drawBubbleIcon(_ icon: BubbleIcon, receiver: ResidentID?, mirrored: Bool,
                                bottomCenter: Point, _ canvas: GpCanvas) {
        drawSprite(AssetCatalog.bubbleKey(icon), bottomCenter: bottomCenter,
                   size: SpriteMetrics.bubble, canvas: canvas, mirror: mirrored)
        guard icon == .wish, let receiver else { return }
        // 头像中心相对气泡底边中点的位置（占位气泡圆形内的右半边），尺寸 10×10pt。
        let center = Point(x: bottomCenter.x + 4.5, y: bottomCenter.y - 13)
        drawSprite(AssetCatalog.residentKey(receiver, .idle),
                   bottomCenter: Point(x: center.x, y: center.y + 5),
                   size: AssetSize(width: 10, height: 10), canvas: canvas)
    }

    /// Thought 单行文字气泡：图标气泡的底框横向拉伸到 `ThoughtLayout` 给出的宽度，上面放一行文字。
    private func drawThought(_ resident: ResidentView, iconBubblesBelow: Int, _ canvas: GpCanvas) {
        guard let text = resident.thought, !text.isEmpty,
              var head = ThoughtLayout.headTop(of: resident) else { return }
        // `ThoughtLayout` 只考虑一个图标气泡；「?」与剧情气泡同时显示时，把头顶再上移一个气泡位。
        if iconBubblesBelow > 1 {
            head.y -= Double(iconBubblesBelow - 1) * (ThoughtLayout.iconBubble.height + ThoughtLayout.gap)
        }
        let fontSize = 11.0
        let textWidth = GpCanvas.textWidth(text, pixelSize: fontSize * scale) / scale
        let rect = ThoughtLayout.thoughtRect(textWidth: textWidth, headTop: head,
                                             hasWishBubble: iconBubblesBelow > 0)
        // 底框：与占位气泡同色的胶囊（横向拉伸的圆角矩形）+ 左下角的小尾巴。
        let radius = min(rect.height / 2, 12)
        canvas.fillRoundRect(rect, radius: radius, argb: Palette.bubbleFill, scale: scale)
        canvas.strokeRoundRect(rect, radius: radius, argb: Palette.bubbleStroke, width: 1, scale: scale)
        canvas.fillEllipse(Rect(minX: rect.minX + 3, minY: rect.maxY - 2, width: 3.5, height: 3.5),
                           argb: Palette.bubbleFill, scale: scale)
        // 文字单行、居中、不换行不省略（Requirement 15.9、v2 Requirement 14.6）。
        canvas.text(text, in: rect, argb: Palette.thoughtText, size: fontSize, scale: scale)
    }

    // MARK: - 拖动预览

    private func drawPreview(_ view: WorldView, _ canvas: GpCanvas) {
        guard let preview = view.preview else { return }
        // 预览整体半透明（alpha 0.85），再按有效性叠色。
        let base = preview.isValid ? Palette.validPreview : Palette.invalidPreview
        let tint = (base & 0x00FFFFFF) | (0x8D << 24)   // 0.55 alpha
        switch preview.geometry {
        case let .snappedPlank(a, b, _, _):
            let (left, right) = a.x <= b.x ? (a, b) : (b, a)
            drawPlankTiles(left: left, right: right, tint: tint, canvas)
        case let .loosePlank(c):
            drawPlank(.loose(bottomCenter: c), canvas, tint: tint)
        case let .snappedLadder(top, bottom, _):
            // 上端正下方没有 Surface 时（预览必为红色）按 Ladder_Length 画出竖直长度。
            let foot = bottom ?? Point(x: top.x, y: top.y + constants.ladderLength)
            drawLadder(.placed(top: top, bottom: foot), canvas, tint: tint)
        case let .looseLadder(c):
            drawLadder(.loose(bottomCenter: c), canvas, tint: tint)
        }
    }

    // MARK: - 路面调试线

    private func drawSurfaceLines(_ surfaces: [Surface], _ canvas: GpCanvas) {
        for surface in surfaces {
            canvas.line(surface.start, surface.end, argb: Self.color(for: surface.id), width: 2, scale: scale)
        }
    }
}
