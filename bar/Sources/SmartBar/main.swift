import Cocoa
import CoreImage

// Smart Bar · 可拖动、可贴边的悬浮 dock · v11 默认经典主题
let DIR = BarConfig.shared.supportDir
var AGENTS: [String] { BarConfig.shared.barIds }
func displayName(_ a: String) -> String { BarConfig.shared.displayName(a) }
func agentColor(_ a: String) -> NSColor { BarConfig.shared.color(a) }
func agentGlyph(_ a: String) -> String { BarConfig.shared.glyph(a) }
func busyStyle(_ a: String) -> String { BarConfig.shared.busyStyle(a) }

func readFile(_ p: String) -> String { readTrimmed(p) ?? "" }

struct Agent: Equatable { var busy = false; var avatar = false; var avatarV = 0; var online = false; var unread = 0; var queued = 0; var sent = 0; var recv = 0; var wakes: Int? = nil; var cap: Int? = nil; var lastMsg = ""; var lastSeen = "" }
struct Msg { var id: Int; var from: String; var to: String; var read: Bool }

// ---------- geometry and snapping ----------
let WIN_SIZE: CGFloat = 760
let EDGE_GAP: CGFloat = 8
let SNAP_DISTANCE: CGFloat = 60

enum DockEdge: String { case left, right, top, bottom, floating
    var horizontal: Bool { self == .top || self == .bottom }
    // direction toward the interior of the screen
    var interior: CGVector {
        switch self {
        case .left: return CGVector(dx: 1, dy: 0)
        case .top: return CGVector(dx: 0, dy: -1)
        case .bottom: return CGVector(dx: 0, dy: 1)
        case .right, .floating: return CGVector(dx: -1, dy: 0)
        }
    }
}

// ---------- Smart Bar 外观设置（右键菜单切换，存 UserDefaults） ----------
enum DockTheme: String, CaseIterable {
    case classic, obsidian, liquid, island, raycast, linear, nothing
    var title: String {
        switch self {
        case .classic: return L("theme.classic")
        case .obsidian: return L("theme.obsidian")
        case .liquid: return L("theme.liquid")
        case .island: return L("theme.island")
        case .raycast: return L("theme.raycast")
        case .linear: return L("theme.linear")
        case .nothing: return L("theme.nothing")
        }
    }
    // 浅色材质上用深色握把
    var lightText: Bool { !(self == .liquid) }
    func corner(_ r: NSRect) -> CGFloat {
        let full = min(r.width, r.height) / 2
        switch self {
        case .linear: return min(6, full)      // Linear：更方的小圆角
        case .nothing: return min(12, full)    // Nothing：中等圆角矩形
        case .raycast: return min(14, full)    // Raycast：窗口式圆角矩形
        default: return full                   // 曜石黑 / Liquid Glass / Dynamic Island：胶囊
        }
    }
    var squareAvatars: Bool { self == .nothing || self == .raycast }
    var usesBlur: Bool { self == .liquid }
}

func rounded(_ size: CGFloat, _ w: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: w)
    if let d = base.fontDescriptor.withDesign(.rounded) { return NSFont(descriptor: d, size: size) ?? base }
    return base
}

func labelFont(_ size: CGFloat) -> NSFont {
    switch dockTheme {
    case .nothing: return NSFont.monospacedSystemFont(ofSize: size - 1, weight: .medium)
    case .island: return NSFont.systemFont(ofSize: size - 0.5, weight: .semibold)
    case .liquid: return rounded(size, .medium)
    case .linear: return NSFont.systemFont(ofSize: size - 0.5, weight: .medium)
    default: return NSFont.systemFont(ofSize: size, weight: .medium)
    }
}

func labelText(_ a: String) -> String {
    let t = displayName(a)
    return dockTheme == .nothing ? t.uppercased() : t
}

func labelColor() -> NSColor {
    switch dockTheme {
    case .liquid: return NSColor(calibratedWhite: 0.12, alpha: 0.92)
    case .island: return NSColor(calibratedWhite: 1, alpha: 0.92)
    case .raycast: return NSColor(calibratedRed: 0.949, green: 0.949, blue: 0.949, alpha: 0.72)
    case .linear: return NSColor(calibratedRed: 0.541, green: 0.561, blue: 0.596, alpha: 1)   // #8a8f98
    case .nothing: return NSColor(calibratedWhite: 0.92, alpha: 1)
    default: return NSColor(calibratedWhite: 0.88, alpha: 1)
    }
}
enum DockSize: String, CaseIterable {
    case small, medium, large
    var title: String { switch self { case .small: return L("size.small"); case .medium: return L("size.medium"); case .large: return L("size.large") } }
    // 相对当前尺寸：小 0.85 / 中 1.0 / 大 1.2
    var factor: CGFloat { switch self { case .small: return 0.85; case .medium: return 1.0; case .large: return 1.2 } }
}
var dockTheme: DockTheme = .classic
var dockSize: DockSize = .medium
var showNames = true
var DOCK_SCALE: CGFloat { 0.7 * dockSize.factor }

let SLOT_PITCH_V: CGFloat = 76
let SLOT_PITCH_H: CGFloat = 72
func slotPitch(_ edge: DockEdge) -> CGFloat {
    var p: CGFloat = showNames ? (edge.horizontal ? SLOT_PITCH_H : SLOT_PITCH_V) : 52   // 隐藏名字时更紧凑
    switch dockTheme {
    case .island: p -= showNames ? 10 : 6      // Dynamic Island：紧凑
    case .linear: p += 4                       // Linear：宽松留白
    case .nothing: p += 2
    default: break
    }
    return p
}
func endPad() -> CGFloat {
    var p: CGFloat = showNames ? 22 : 16
    if dockTheme == .island { p -= 6 }
    if dockTheme == .linear { p += 4 }
    return p
}
func baseCapsuleSize(_ edge: DockEdge) -> NSSize {
    var h: CGFloat = showNames ? 88 : 70
    var w: CGFloat = 82
    switch dockTheme {
    case .island: h -= showNames ? 12 : 8; w -= 8
    case .linear: h += 4; w += 4
    case .liquid: h += 4; w += 4
    default: break
    }
    if edge.horizontal { return NSSize(width: 2 * endPad() + CGFloat(AGENTS.count) * slotPitch(edge), height: h) }
    return NSSize(width: w, height: 2 * endPad() + CGFloat(AGENTS.count) * slotPitch(edge))
}
func capsuleSize(_ edge: DockEdge) -> NSSize {
    let s = baseCapsuleSize(edge)
    return NSSize(width: s.width * DOCK_SCALE, height: s.height * DOCK_SCALE)
}

struct ScreenArea {
    var id: String
    var name: String
    var frame: NSRect
    var visible: NSRect
}

struct DockPlacement: Equatable {
    var edge: DockEdge
    var center: NSPoint
    var screenID: String
}

func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo > hi ? (lo + hi) / 2 : min(max(v, lo), hi) }

func containsPoint(_ r: NSRect, _ p: NSPoint) -> Bool {
    p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY
}

func screenForDrop(mouse: NSPoint, capsule: NSRect, screens: [ScreenArea]) -> Int {
    if let i = screens.firstIndex(where: { containsPoint($0.frame, mouse) }) { return i }
    var best = 0; var bestArea: CGFloat = -1
    for (i, s) in screens.enumerated() {
        let x = s.frame.intersection(capsule)
        let area = x.isNull ? 0 : x.width * x.height
        if area > bestArea { bestArea = area; best = i }
    }
    return best
}

func placeDock(center: NSPoint, edge: DockEdge, screen: ScreenArea) -> DockPlacement {
    let size = capsuleSize(edge)
    let v = screen.visible
    let loX = v.minX + EDGE_GAP + size.width / 2, hiX = v.maxX - EDGE_GAP - size.width / 2
    let loY = v.minY + EDGE_GAP + size.height / 2, hiY = v.maxY - EDGE_GAP - size.height / 2
    var c = NSPoint(x: clamp(center.x, loX, hiX), y: clamp(center.y, loY, hiY))
    switch edge {
    case .left: c.x = loX
    case .right: c.x = hiX
    case .top: c.y = hiY
    case .bottom: c.y = loY
    case .floating: break
    }
    return DockPlacement(edge: edge, center: c, screenID: screen.id)
}

func snapDock(capsule: NSRect, mouse: NSPoint, screens: [ScreenArea]) -> DockPlacement {
    let s = screens[screenForDrop(mouse: mouse, capsule: capsule, screens: screens)]
    let v = s.visible
    let distances: [(DockEdge, CGFloat)] = [
        (.left, capsule.minX - v.minX),
        (.right, v.maxX - capsule.maxX),
        (.top, v.maxY - capsule.maxY),
        (.bottom, capsule.minY - v.minY),
    ]
    var edge = DockEdge.floating
    var best = CGFloat.greatestFiniteMagnitude
    for (e, d) in distances where d <= SNAP_DISTANCE && d < best {
        best = d; edge = e
    }
    // dropping with the cursor right at a screen edge also snaps, even for a long capsule
    if edge == .floating {
        let cursor: [(DockEdge, CGFloat)] = [
            (.left, mouse.x - v.minX), (.right, v.maxX - mouse.x),
            (.top, v.maxY - mouse.y), (.bottom, mouse.y - v.minY),
        ]
        for (e, d) in cursor where d <= 12 && d < best { best = d; edge = e }
    }
    return placeDock(center: NSPoint(x: capsule.midX, y: capsule.midY), edge: edge, screen: s)
}

func savePlacement(_ p: DockPlacement, screens: [ScreenArea], defaults: UserDefaults) {
    guard let s = screens.first(where: { $0.id == p.screenID }) ?? screens.first else { return }
    let v = s.visible
    defaults.set([
        "edge": p.edge.rawValue,
        "fx": Double((p.center.x - v.minX) / max(v.width, 1)),
        "fy": Double((p.center.y - v.minY) / max(v.height, 1)),
        "screen": s.id,
        "screenName": s.name,
    ] as [String: Any], forKey: "dock.placement")
}

func loadPlacement(screens: [ScreenArea], defaults: UserDefaults) -> DockPlacement {
    let first = screens[0]
    guard let d = defaults.dictionary(forKey: "dock.placement"),
          let raw = d["edge"] as? String, let edge = DockEdge(rawValue: raw),
          let fx = d["fx"] as? Double, let fy = d["fy"] as? Double else {
        return placeDock(center: NSPoint(x: first.visible.maxX, y: first.visible.midY), edge: .right, screen: first)
    }
    let id = d["screen"] as? String ?? ""
    let name = d["screenName"] as? String ?? ""
    let s = screens.first(where: { $0.id == id }) ?? screens.first(where: { $0.name == name }) ?? first
    let v = s.visible
    return placeDock(center: NSPoint(x: v.minX + CGFloat(fx) * v.width, y: v.minY + CGFloat(fy) * v.height), edge: edge, screen: s)
}

func currentScreens() -> [ScreenArea] {
    NSScreen.screens.map { s in
        let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        return ScreenArea(id: n?.stringValue ?? s.localizedName, name: s.localizedName, frame: s.frame, visible: s.visibleFrame)
    }
}

func windowLayout(_ e: DockEdge) -> (size: NSSize, center: NSPoint) {
    let c = capsuleSize(e)
    let room: CGFloat = 230, pad: CGFloat = 40, outer: CGFloat = 4
    switch e {
    case .right, .floating:
        let z = NSSize(width: room + c.width + outer, height: c.height + 2 * pad)
        return (z, NSPoint(x: room + c.width / 2, y: z.height / 2))
    case .left:
        let z = NSSize(width: room + c.width + outer, height: c.height + 2 * pad)
        return (z, NSPoint(x: outer + c.width / 2, y: z.height / 2))
    case .top:
        let z = NSSize(width: c.width + 2 * pad, height: room + c.height + outer)
        return (z, NSPoint(x: z.width / 2, y: room + c.height / 2))
    case .bottom:
        let z = NSSize(width: c.width + 2 * pad, height: room + c.height + outer)
        return (z, NSPoint(x: z.width / 2, y: outer + c.height / 2))
    }
}

// 渐变描边：沿圆角矩形描边路径裁剪后画线性渐变（colors 从上到下）
func gradientStroke(_ ctx: CGContext, rect: NSRect, radius: CGFloat, width: CGFloat, colors: [NSColor], vertical: Bool) {
    ctx.saveGState()
    let p = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(p)
    ctx.setLineWidth(width)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let cs = CGColorSpaceCreateDeviceRGB()
    if let g = CGGradient(colorsSpace: cs, colors: colors.map { $0.cgColor } as CFArray, locations: nil) {
        if vertical {
            ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        } else {
            ctx.drawLinearGradient(g, start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }
    ctx.restoreGState()
}

// Nothing 点阵字体：Fusion Pixel 12px（OFL 许可），按文件注册，失败则退回等宽字体
var pixelFontCache: [CGFloat: NSFont] = [:]
var pixelFontRegistered = false
func pixelFont(_ size: CGFloat) -> NSFont {
    if let f = pixelFontCache[size] { return f }
    if !pixelFontRegistered {
        pixelFontRegistered = true
        let url = URL(fileURLWithPath: DIR + "/fusion-pixel-12px-zh_hans.ttf")
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
    let f = NSFont(name: "Fusion Pixel 12px Prop zh-Hans", size: size)
        ?? NSFont(name: "Fusion-Pixel-12px-Prop-zh-Hans-Regular", size: size)
        ?? NSFont.monospacedSystemFont(ofSize: size - 3, weight: .medium)
    pixelFontCache[size] = f
    return f
}

final class DockView: NSView {
    var onInvalidate: (() -> Void)?
    override var needsDisplay: Bool {
        get { super.needsDisplay }
        set {
            super.needsDisplay = newValue
            if newValue { onInvalidate?() }
        }
    }
    var agents: [String: Agent] = [:]
    var edge: DockEdge = .right
    var reachable = true
    var animating = false
    var animStart = Date()
    var animFrom = "", animTo = ""
    var animRead = false
    let animDur: TimeInterval = 0.9
    var onClick: ((String) -> Void)?
    var onDragStart: (() -> Void)?
    var onDrag: ((CGVector) -> Void)?
    var onDragEnd: ((NSPoint) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var downAgent: String? = nil
    var downScreen: NSPoint? = nil
    var dragging = false
    var avatars: [String: NSImage] = [:]
    var avatarLayers: [String: CALayer] = [:]
    var glyphLayers: [String: CATextLayer] = [:]
    var fxLayers: [String: CALayer] = [:]
    var layerState: [String: String] = [:]

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var dockRect: NSRect {
        let s = capsuleSize(edge)
        let c = windowLayout(edge).center
        return NSRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
    }
    var baseRendering = false
    var layoutScale: CGFloat { baseRendering ? 1 : DOCK_SCALE }
    var layoutRect: NSRect {
        let r = dockRect
        if !baseRendering { return r }
        let b = baseCapsuleSize(edge)
        return NSRect(x: r.midX - b.width / 2, y: r.midY - b.height / 2, width: b.width, height: b.height)
    }
    func slotCenter(_ i: Int) -> NSPoint {
        let r = layoutRect, k = layoutScale
        if edge.horizontal {
            return NSPoint(x: r.minX + k * (endPad() + slotPitch(edge) * (CGFloat(i) + 0.5)), y: r.midY)
        }
        return NSPoint(x: r.midX, y: r.maxY - k * (endPad() + slotPitch(edge) * (CGFloat(i) + 0.5)))
    }
    func iconCenter(_ agent: String) -> NSPoint {
        guard let i = AGENTS.firstIndex(of: agent) else {
            let r = dockRect, d = edge.interior
            return NSPoint(x: r.midX + d.dx * (r.width / 2 + 20), y: r.midY + d.dy * (r.height / 2 + 20))
        }
        let s = slotCenter(i)
        return NSPoint(x: s.x, y: s.y + (showNames ? 8 : 0) * layoutScale)
    }
    func agent(at p: NSPoint) -> String? {
        let k = layoutScale
        for (i, a) in AGENTS.enumerated() {
            let c = iconCenter(a)
            if hypot(c.x - p.x, c.y - p.y) <= 23 * k { return a }
            let s = slotCenter(i)
            if NSRect(x: s.x - 27 * k, y: s.y - 33 * k, width: 54 * k, height: 17 * k).contains(p) { return a }
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return dockRect.contains(p) ? self : nil
    }

    func screenPoint(_ e: NSEvent) -> NSPoint {
        guard let w = window else { return NSEvent.mouseLocation }
        return w.convertPoint(toScreen: e.locationInWindow)
    }

    override func rightMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard dockRect.contains(p) else { return }
        downScreen = nil; dragging = false
        onRightClick?(e)
    }
    override func rightMouseDragged(with e: NSEvent) {}
    override func rightMouseUp(with e: NSEvent) {}

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard dockRect.contains(p) else { downScreen = nil; return }
        downAgent = agent(at: p)
        downScreen = screenPoint(e)
        dragMouseStart = NSEvent.mouseLocation
        dragging = false
    }
    override func mouseDragged(with e: NSEvent) {
        guard let start = downScreen else { return }
        let now = NSEvent.mouseLocation
        if !dragging {
            let local = screenPoint(e)
            if hypot(local.x - start.x, local.y - start.y) < 4 { return }
            dragging = true
            onDragStart?()
        }
        onDrag?(CGVector(dx: now.x - dragMouseStart.x, dy: now.y - dragMouseStart.y))
    }

    var dragMouseStart = NSPoint.zero

    override func mouseUp(with e: NSEvent) {
        defer { downScreen = nil; downAgent = nil; dragging = false }
        guard downScreen != nil else { return }
        if dragging {
            onDragEnd?(NSEvent.mouseLocation)
            return
        }
        let p = convert(e.locationInWindow, from: nil)
        if let a = downAgent, agent(at: p) == a { onClick?(a) }
    }

    func withCapsuleScale(_ ctx: CGContext, _ action: () -> Void) {
        let r = dockRect
        NSGraphicsContext.saveGraphicsState()
        ctx.saveGState()
        ctx.translateBy(x: r.midX, y: r.midY)
        ctx.scaleBy(x: DOCK_SCALE, y: DOCK_SCALE)
        ctx.translateBy(x: -r.midX, y: -r.midY)
        baseRendering = true
        action()
        baseRendering = false
        ctx.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        withCapsuleScale(ctx) {
        let r = layoutRect
        let radius = dockTheme.corner(r)
        let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
        switch dockTheme {
        case .obsidian:
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowBlurRadius = 16; sh.shadowOffset = NSSize(width: 0, height: -4)
            sh.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.35); sh.set()
            NSColor(calibratedWhite: 0.02, alpha: 0.96).setFill(); path.fill()
            NSGraphicsContext.restoreGraphicsState()
        case .island:
            // Dynamic Island：纯黑胶囊，无描边，几乎无阴影
            NSColor.black.setFill(); path.fill()
        case .liquid:
            // Liquid Glass：柔和投影 + 模糊底 + 乳白玻璃罩 + 顶部镜面反光
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowBlurRadius = 26; sh.shadowOffset = NSSize(width: 0, height: -8)
            sh.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.30); sh.set()
            NSColor(calibratedWhite: 1, alpha: 0.30).setFill(); path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState(); path.addClip()
            let g = NSGradient(colors: [NSColor(calibratedWhite: 1, alpha: 0.46), NSColor(calibratedWhite: 1, alpha: 0.16), NSColor(calibratedWhite: 1, alpha: 0.30)])!
            g.draw(in: r, angle: edge.horizontal ? 90 : 0)
            // 顶部一条柔和的镜面高光带
            let sheen = NSGradient(colors: [NSColor(calibratedWhite: 1, alpha: 0.0), NSColor(calibratedWhite: 1, alpha: 0.38)])!
            let topBand = edge.horizontal ? NSRect(x: r.minX, y: r.midY + r.height * 0.12, width: r.width, height: r.height * 0.38)
                                          : NSRect(x: r.minX, y: r.midY + r.height * 0.3, width: r.width, height: r.height * 0.2)
            sheen.draw(in: topBand, angle: 90)
            NSGraphicsContext.restoreGraphicsState()
        case .raycast:
            // Raycast：深色窗口，顶部透出红色光晕
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowBlurRadius = 18; sh.shadowOffset = NSSize(width: 0, height: -4)
            sh.shadowColor = NSColor(calibratedRed: 0.85, green: 0.12, blue: 0.16, alpha: 0.55); sh.set()
            NSColor(calibratedRed: 0.07, green: 0.045, blue: 0.05, alpha: 1).setFill(); path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.saveGraphicsState(); path.addClip()
            let g = NSGradient(colors: [NSColor(calibratedRed: 0.55, green: 0.05, blue: 0.08, alpha: 0.0), NSColor(calibratedRed: 0.85, green: 0.12, blue: 0.16, alpha: 0.55)])!
            let band = NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)
            g.draw(in: band, angle: 90)
            NSGraphicsContext.restoreGraphicsState()
        case .linear:
            // Linear：#0f1011 平面实底，无阴影
            NSColor(calibratedRed: 0.059, green: 0.063, blue: 0.067, alpha: 1).setFill(); path.fill()
        case .nothing:
            // Nothing：纯黑
            NSColor.black.setFill(); path.fill()
            case .classic: break
        }
        if !reachable {
            NSColor(calibratedRed: 0.9, green: 0.3, blue: 0.3, alpha: 0.8).setStroke()
            path.lineWidth = 1
            path.stroke()
        } else {
            switch dockTheme {
            case .obsidian:
                NSColor(calibratedWhite: 1, alpha: 0.12).setStroke(); path.lineWidth = 1; path.stroke()
            case .island:
                break
            case .liquid:
                // 玻璃边缘：外侧 0.5pt 暗线 + 1.2pt 镜面高光描边（上亮下暗的渐变）
                NSColor(calibratedWhite: 0, alpha: 0.12).setStroke(); path.lineWidth = 0.6; path.stroke()
                gradientStroke(ctx, rect: r.insetBy(dx: 1.2, dy: 1.2), radius: max(radius - 1.2, 1), width: 1.4,
                               colors: [NSColor(calibratedWhite: 1, alpha: 0.95), NSColor(calibratedWhite: 1, alpha: 0.25), NSColor(calibratedWhite: 1, alpha: 0.70)], vertical: edge.horizontal)
                // 内侧第二道细高光，做出厚玻璃的折射边
                let inner = NSBezierPath(roundedRect: r.insetBy(dx: 3.2, dy: 3.2), xRadius: max(radius - 3.2, 1), yRadius: max(radius - 3.2, 1))
                NSColor(calibratedWhite: 1, alpha: 0.22).setStroke(); inner.lineWidth = 0.8; inner.stroke()
            case .raycast:
                // 渐变描边光：顶部亮白 → 底部淡红，外加一圈很淡的红色外发光
                NSGraphicsContext.saveGraphicsState()
                let glow = NSShadow(); glow.shadowBlurRadius = 10; glow.shadowOffset = .zero
                glow.shadowColor = NSColor(calibratedRed: 1.0, green: 0.30, blue: 0.32, alpha: 0.45); glow.set()
                NSColor(calibratedWhite: 1, alpha: 0.10).setStroke(); path.lineWidth = 1; path.stroke()
                NSGraphicsContext.restoreGraphicsState()
                gradientStroke(ctx, rect: r.insetBy(dx: 0.8, dy: 0.8), radius: radius - 0.8, width: 1.6,
                               colors: [NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.40, alpha: 0.95), NSColor(calibratedRed: 1.0, green: 0.30, blue: 0.32, alpha: 0.35), NSColor(calibratedRed: 0.7, green: 0.12, blue: 0.16, alpha: 0.45)], vertical: true)
            case .linear:
                NSColor(calibratedWhite: 1, alpha: 0.09).setStroke(); path.lineWidth = 1; path.stroke()
                // 顶部 1px 内高光
                let inner = NSBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), xRadius: max(radius - 1.5, 1), yRadius: max(radius - 1.5, 1))
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: NSRect(x: r.minX, y: r.maxY - 3, width: r.width, height: 3)).addClip()
                NSColor(calibratedWhite: 1, alpha: 0.10).setStroke(); inner.lineWidth = 1; inner.stroke()
                NSGraphicsContext.restoreGraphicsState()
            case .nothing:
                NSColor(calibratedWhite: 1, alpha: 0.28).setStroke(); path.lineWidth = 1; path.stroke()
                case .classic: break
            }
        }

        if dockTheme == .linear, edge.horizontal, AGENTS.count > 1 {
            NSColor(calibratedWhite: 1, alpha: 0.10).setStroke()
            for i in 0..<(AGENTS.count - 1) {
                let x = (slotCenter(i).x + slotCenter(i + 1).x) / 2
                let line = NSBezierPath()
                line.move(to: NSPoint(x: x, y: r.minY + 10))
                line.line(to: NSPoint(x: x, y: r.maxY - 10))
                line.lineWidth = 1
                line.stroke()
            }
        }

        // small grip marks at both ends indicate the capsule can be dragged
        if dockTheme == .obsidian {
        (dockTheme.lightText ? NSColor(calibratedWhite: 1, alpha: 0.28) : NSColor(calibratedWhite: 0, alpha: 0.22)).setStroke()
        for end in 0..<2 {
            let g = NSBezierPath()
            if edge.horizontal {
                let x = end == 0 ? r.minX + 12 : r.maxX - 12
                g.move(to: NSPoint(x: x, y: r.midY - 9)); g.line(to: NSPoint(x: x, y: r.midY + 9))
            } else {
                let y = end == 0 ? r.minY + 12 : r.maxY - 12
                g.move(to: NSPoint(x: r.midX - 9, y: y)); g.line(to: NSPoint(x: r.midX + 9, y: y))
            }
            g.lineWidth = 2; g.lineCapStyle = .round; g.stroke()
        }
        }

        }
        if animating { drawArrow(ctx) }
        withCapsuleScale(ctx) {
            let r = layoutRect
            let radius = dockTheme.corner(r)
            let clip = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            for a in AGENTS { drawAgent(a) }
            NSGraphicsContext.restoreGraphicsState()
        }
        syncAvatarLayers()
        syncThemeLayers()
        syncThemeAnimation()
    }

    // ---------- 每个主题自己的动画（Core Animation，交给系统渲染，CPU 很低） ----------
    var fxBox: CALayer?
    var fxKey = ""
    var hoverPoint: NSPoint? = nil
    var trackingAreaRef: NSTrackingArea?
    var pastelBounceAt = Date.distantPast

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingAreaRef { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingAreaRef = t
    }
    // Dynamic Island：悬停时整条用弹簧动画放大，离开时弹回
    var islandExpanded = false
    func setIslandExpanded(_ on: Bool) {
        let want = on && dockTheme == .island
        guard want != islandExpanded, let l = layer else { islandExpanded = want; return }
        islandExpanded = want
        let target: CGFloat = want ? 1.10 : 1.0
        let fromScale: CGFloat = want ? 1.0 : 1.10
        func centered(_ sc: CGFloat, _ c: NSPoint) -> CATransform3D {
            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, c.x, c.y, 0)
            t = CATransform3DScale(t, sc, sc, 1)
            t = CATransform3DTranslate(t, -c.x, -c.y, 0)
            return t
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        l.transform = CATransform3DIdentity
        var toT = CATransform3DIdentity
        var fromT = CATransform3DIdentity
        if let sv = superview {
            sv.wantsLayer = true
            let c = windowLayout(edge).center
            toT = centered(target, c)
            fromT = centered(fromScale, c)
            sv.layer?.sublayerTransform = toT
        }
        CATransaction.commit()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        let sp = CASpringAnimation(keyPath: "sublayerTransform")
        sp.fromValue = NSValue(caTransform3D: fromT)
        sp.toValue = NSValue(caTransform3D: toT)
        sp.mass = 1; sp.stiffness = 260; sp.damping = 18
        sp.duration = sp.settlingDuration
        superview?.layer?.add(sp, forKey: "islandExpand")
    }

    func updateIslandHoverFromMouse() {
        if dockTheme != .island && !islandExpanded { return }
        guard let w = window else { return }
        let p = convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        setIslandExpanded(dockRect.insetBy(dx: -6, dy: -6).contains(p))
    }

    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let inside = dockRect.insetBy(dx: -6, dy: -6).contains(p)
        setIslandExpanded(inside)
        if false {
            let was = hoverPoint != nil
            hoverPoint = inside ? p : nil
            if inside && !was { pastelBounce() }
        }
    }
    override func mouseExited(with e: NSEvent) { hoverPoint = nil; setIslandExpanded(false) }

    func pastelBounce() {
        guard false, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        if Date().timeIntervalSince(pastelBounceAt) < 0.6 { return }
        pastelBounceAt = Date()
        for a in AGENTS {
            guard let h = avatarLayers[a] else { continue }
            let b = CAKeyframeAnimation(keyPath: "transform.scale")
            b.values = [1.0, 1.12, 0.95, 1.04, 1.0]
            b.keyTimes = [0, 0.3, 0.55, 0.8, 1]
            b.duration = 0.55
            h.add(b, forKey: "bounce")
        }
    }

    func sweepLayer(in box: CALayer, color: NSColor, width: CGFloat, angle: CGFloat, duration: CFTimeInterval, opacity: Float) -> CAGradientLayer {
        let g = CAGradientLayer()
        let side = max(box.bounds.width, box.bounds.height)
        g.bounds = CGRect(x: 0, y: 0, width: width, height: side * 1.6)
        g.position = CGPoint(x: -width, y: box.bounds.midY)
        g.colors = [color.withAlphaComponent(0).cgColor, color.cgColor, color.withAlphaComponent(0).cgColor]
        g.locations = [0, 0.5, 1]
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 0.5)
        g.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        g.opacity = opacity
        box.addSublayer(g)
        let mv = CABasicAnimation(keyPath: "position.x")
        mv.fromValue = -width
        mv.toValue = box.bounds.width + width
        mv.duration = duration
        mv.repeatCount = .infinity
        mv.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        g.add(mv, forKey: "sweep")
        return g
    }

    func syncThemeAnimation() {
        wantsLayer = true
        guard let root = layer else { return }
        let r = dockRect
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let key = "\(dockTheme.rawValue)-\(Int(r.width))-\(Int(r.height))-\(edge.rawValue)-\(reduce)-\(Int(r.minX))-\(Int(r.minY))"
        let box: CALayer
        if let b = fxBox { box = b } else {
            box = CALayer()
            box.masksToBounds = true
            box.zPosition = 0.8
            root.insertSublayer(box, at: 0)
            fxBox = box
        }
        box.frame = r
        box.cornerRadius = dockTheme.corner(r)
        if key == fxKey { return }
        fxKey = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        box.sublayers = nil
        box.shadowOpacity = 0
        CATransaction.commit()
        if reduce { return }
        let W = box.bounds.width, H = box.bounds.height
        let vertical = !edge.horizontal

        switch dockTheme {
        case .obsidian:
            // 极慢、极淡的一道微光
            _ = sweepLayer(in: box, color: NSColor(calibratedWhite: 1, alpha: 0.06), width: max(W, 40) * 0.9, angle: .pi / 9, duration: 12, opacity: 1)
        case .liquid:
            // 镜面高光沿玻璃缓慢移动
            _ = sweepLayer(in: box, color: NSColor(calibratedWhite: 1, alpha: 0.30), width: max(W, 40) * 0.45, angle: .pi / 7, duration: 9, opacity: 1)
        case .island:
            // 灵动岛式：一颗很小的活动点在末端缓慢呼吸（弹簧感的缓入缓出）
            let d: CGFloat = 4
            let dot = CALayer()
            dot.frame = vertical ? CGRect(x: (W - d) / 2, y: 6, width: d, height: d) : CGRect(x: W - 6 - d, y: (H - d) / 2, width: d, height: d)
            dot.cornerRadius = d / 2
            dot.backgroundColor = NSColor(calibratedWhite: 1, alpha: 0.55).cgColor
            box.addSublayer(dot)
            let br = CABasicAnimation(keyPath: "transform.scale")
            br.fromValue = 0.7; br.toValue = 1.15
            br.duration = 1.8; br.autoreverses = true; br.repeatCount = .infinity
            br.timingFunction = CAMediaTimingFunction(controlPoints: 0.34, 1.3, 0.64, 1)
            dot.add(br, forKey: "island")
            let op = CABasicAnimation(keyPath: "opacity")
            op.fromValue = 0.35; op.toValue = 0.9
            op.duration = 1.8; op.autoreverses = true; op.repeatCount = .infinity
            dot.add(op, forKey: "islandOp")
        case .raycast:
            // Raycast 红色进度线：底部一条细红线缓慢来回
            let lw: CGFloat = vertical ? W * 0.5 : 46
            let line = CALayer()
            line.bounds = CGRect(x: 0, y: 0, width: lw, height: 1.5)
            line.position = CGPoint(x: vertical ? W / 2 : 20, y: vertical ? 5 : H / 2)
            line.cornerRadius = 0.75
            line.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.388, blue: 0.388, alpha: 0.85).cgColor
            if !vertical { line.transform = CATransform3DMakeRotation(.pi / 2, 0, 0, 1) }
            box.addSublayer(line)
            let mv = CABasicAnimation(keyPath: vertical ? "position.x" : "position.y")
            if vertical { mv.fromValue = lw / 2 + 8; mv.toValue = W - lw / 2 - 8 }
            else { mv.fromValue = lw / 2 + 8; mv.toValue = H - lw / 2 - 8 }
            mv.duration = 4.5; mv.autoreverses = true; mv.repeatCount = .infinity
            mv.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            line.add(mv, forKey: "loader")
        case .linear:
            // Linear：边缘一道很淡的紫色光缓慢掠过
            _ = sweepLayer(in: box, color: NSColor(calibratedRed: 0.369, green: 0.416, blue: 0.824, alpha: 0.16), width: max(W, 40) * 0.8, angle: .pi / 10, duration: 11, opacity: 1)
        case .nothing:
            // Nothing：末端三个点依次亮起（点阵节奏）
            for i in 0..<3 {
                let d: CGFloat = 2.6
                let dot = CALayer()
                let off = CGFloat(i) * 5
                dot.frame = vertical ? CGRect(x: (W - d) / 2, y: 6 + off, width: d, height: d) : CGRect(x: W - 9 - off - d, y: (H - d) / 2, width: d, height: d)
                dot.cornerRadius = d / 2
                dot.backgroundColor = NSColor.white.cgColor
                dot.opacity = 0.2
                box.addSublayer(dot)
                let k = CAKeyframeAnimation(keyPath: "opacity")
                k.values = [0.2, 0.95, 0.2, 0.2]
                k.keyTimes = [0, 0.15, 0.35, 1]
                k.duration = 2.4
                k.beginTime = CACurrentMediaTime() + Double(i) * 0.3
                k.repeatCount = .infinity
                dot.add(k, forKey: "dot")
            }
            case .classic: break
        }

    }

    // ---------- 主题图层：毛玻璃底板、极光渐变边框 ----------
    var frostView: NSVisualEffectView?
    var auroraLayer: CAGradientLayer?
    var auroraMask: CAShapeLayer?
    func syncThemeLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        let r = dockRect
        let radius = dockTheme.corner(r)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if dockTheme.usesBlur {
            let fv: NSVisualEffectView
            if let f = frostView { fv = f } else {
                fv = NSVisualEffectView()
                fv.material = .hudWindow
            fv.material = dockTheme == .liquid ? .popover : .hudWindow
                fv.blendingMode = .behindWindow
                fv.state = .active
                fv.wantsLayer = true
                fv.layer?.masksToBounds = true
                // 放在窗口内容视图（DockView）下面，否则会盖住画出来的名字、状态点和圆环
                if let container = superview {
                    fv.autoresizingMask = []
                    container.addSubview(fv, positioned: .below, relativeTo: self)
                } else {
                    addSubview(fv, positioned: .below, relativeTo: nil)
                }
                frostView = fv
            }
            fv.frame = r
            fv.layer?.cornerRadius = radius
            fv.isHidden = false
        } else {
            frostView?.isHidden = true
        }
        if false {
            let g: CAGradientLayer
            if let a = auroraLayer { g = a } else {
                g = CAGradientLayer()
                g.type = .conic
                g.startPoint = CGPoint(x: 0.5, y: 0.5)
                g.endPoint = CGPoint(x: 0.5, y: 0)
                let teal = NSColor(calibratedRed: 0.20, green: 0.90, blue: 0.80, alpha: 0.85)
                let violet = NSColor(calibratedRed: 0.58, green: 0.40, blue: 1.0, alpha: 0.85)
                let pink = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.75, alpha: 0.85)
                g.colors = [teal, violet, pink, teal, violet, pink, teal].map { $0.cgColor }
                let m = CAShapeLayer()
                m.fillColor = nil
                m.strokeColor = NSColor.white.cgColor
                g.mask = m
                auroraMask = m
                root.insertSublayer(g, at: 0)
                auroraLayer = g
                let rot = CABasicAnimation(keyPath: "transform.rotation.z")
                rot.fromValue = 0
                rot.toValue = -Double.pi * 2
                rot.duration = 14
                rot.repeatCount = .infinity
                g.add(rot, forKey: "drift")
            }
            let side = max(r.width, r.height) * 1.05
            g.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            g.position = CGPoint(x: r.midX, y: r.midY)
            g.zPosition = 0.5
            let m = auroraMask!
            m.frame = g.bounds
            let cap = CGRect(x: (side - r.width) / 2, y: (side - r.height) / 2, width: r.width, height: r.height).insetBy(dx: 0.6, dy: 0.6)
            m.path = CGPath(roundedRect: cap, cornerWidth: radius - 0.6, cornerHeight: radius - 0.6, transform: nil)
            m.lineWidth = 1.3
            let sc = window?.backingScaleFactor ?? 2
            g.contentsScale = sc; m.contentsScale = sc
            g.isHidden = false
        } else {
            auroraLayer?.isHidden = true
        }
        CATransaction.commit()
    }

    var grayCache: [String: NSImage] = [:]
    var graySource: [String: ObjectIdentifier] = [:]
    func grayscale(_ img: NSImage, key: String) -> NSImage {
        if let c = grayCache[key], graySource[key] == ObjectIdentifier(img) { return c }
        guard let cg = cgImage(of: img),
              let f = CIFilter(name: "CIPhotoEffectMono") else { return img }
        let ci = CIImage(cgImage: cg)
        f.setValue(ci, forKey: kCIInputImageKey)
        guard let out = f.outputImage else { return img }
        let rep = NSCIImageRep(ciImage: out)
        let res = NSImage(size: img.size)
        res.addRepresentation(rep)
        grayCache[key] = res
        graySource[key] = ObjectIdentifier(img)
        return res
    }

    func cgImage(of img: NSImage) -> CGImage? {
        var rect = NSRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    func syncAvatarLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        let k = DOCK_SCALE
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, a) in AGENTS.enumerated() {
            let g = agents[a] ?? Agent()
            let c = iconCenter(a)
            let rad = 16 * k
            let img = avatars[a]
            let state = "\(img != nil)-\(g.busy)-\(g.online)-\(Int(c.x * 10))-\(Int(c.y * 10))-\(edge.rawValue)-\(Int(k * 1000))-\(dockTheme.rawValue)"
            let host: CALayer
            if let h = avatarLayers[a] { host = h } else {
                host = CALayer()
                host.masksToBounds = true
                root.addSublayer(host)
                avatarLayers[a] = host
            }
            host.frame = NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)
            host.cornerRadius = dockTheme.squareAvatars ? (dockTheme == .nothing ? 3 : 7) * k / 0.7 * 0.7 : rad
            host.masksToBounds = true
            host.contentsScale = scale
            host.backgroundColor = (dockTheme == .liquid ? NSColor(calibratedWhite: 1, alpha: 0.25) : NSColor(calibratedWhite: 0.13, alpha: 1)).cgColor
            host.zPosition = 2
            if let img = img, let cg = cgImage(of: dockTheme == .nothing ? grayscale(img, key: a) : img) {
                host.contents = cg
                host.contentsGravity = .resizeAspectFill
                host.opacity = g.online ? 1 : 0.72
                glyphLayers[a]?.isHidden = true
            } else {
                host.contents = nil
                host.opacity = 1
                let tl: CATextLayer
                if let t = glyphLayers[a] { tl = t } else {
                    tl = CATextLayer()
                    tl.alignmentMode = .center
                    tl.contentsScale = scale
                    root.addSublayer(tl)
                    glyphLayers[a] = tl
                }
                let glyph = agentGlyph(a)
                tl.string = glyph
                tl.font = NSFont.systemFont(ofSize: 16 * k, weight: .bold)
                tl.fontSize = 16 * k
                tl.foregroundColor = (agentColor(a)).cgColor
                tl.frame = NSRect(x: c.x - rad, y: c.y - rad + 1 * k, width: rad * 2, height: rad * 2)
                tl.zPosition = 3
                tl.isHidden = false
            }

            let fx: CALayer
            if let f = fxLayers[a] { fx = f } else {
                fx = CALayer()
                root.addSublayer(fx)
                fxLayers[a] = fx
            }
            let fr = rad + 3.2 * k
            fx.frame = NSRect(x: c.x - fr, y: c.y - fr, width: fr * 2, height: fr * 2)
            fx.zPosition = 1
            fx.contentsScale = scale

            if layerState[a] != state {
                layerState[a] = state
                host.removeAllAnimations()
                fx.removeAllAnimations()
                fx.sublayers = nil
                let breath = CABasicAnimation(keyPath: "transform.scale")
                breath.fromValue = 1.0
                breath.autoreverses = true
                breath.repeatCount = .infinity
                breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                breath.timeOffset = Double(i) * 0.35
                if g.busy {
                    breath.toValue = 1.045
                    breath.duration = 0.65
                } else {
                    breath.toValue = 1.022
                    breath.duration = 2.3
                }
                host.add(breath, forKey: "breath")
                glyphLayers[a]?.removeAllAnimations()
                if img == nil { glyphLayers[a]?.add(breath, forKey: "breath") }

                if g.busy && busyStyle(a) == "ring" && img != nil {
                    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                    spin.fromValue = 0
                    spin.toValue = -Double.pi * 2
                    spin.duration = 6.5
                    spin.repeatCount = .infinity
                    host.add(spin, forKey: "spin")
                }
                if g.busy {
                    let tint = busyStyle(a) == "ring" ? NSColor(calibratedRed: 0.62, green: 0.80, blue: 1.0, alpha: 1) : (agentColor(a))
                    let spin = CALayer()
                    spin.frame = fx.bounds
                    spin.contentsScale = scale
                    let inset = 1.2 * k
                    let oval = CGPath(ellipseIn: fx.bounds.insetBy(dx: inset, dy: inset), transform: nil)
                    let segs = busyStyle(a) == "ring" ? 28 : 16
                    let span: CGFloat = busyStyle(a) == "ring" ? 1.0 : 0.34
                    for j in 0..<segs {
                        let f = CGFloat(j) / CGFloat(segs)
                        let seg = CAShapeLayer()
                        seg.frame = fx.bounds
                        seg.path = oval
                        seg.fillColor = nil
                        let alpha: CGFloat = busyStyle(a) == "ring" ? (0.06 + 0.8 * pow(f, 2.2)) : (0.95 * (1 - f) + 0.05)
                        seg.strokeColor = tint.withAlphaComponent(alpha).cgColor
                        seg.lineWidth = 2.4 * k
                        seg.lineCap = .round
                        seg.strokeStart = f * span
                        seg.strokeEnd = min(1, (f + 1.15 / CGFloat(segs)) * span + 0.01)
                        seg.contentsScale = scale
                        spin.addSublayer(seg)
                    }
                    fx.addSublayer(spin)
                    let rot = CABasicAnimation(keyPath: "transform.rotation.z")
                    rot.fromValue = 0
                    rot.toValue = -Double.pi * 2
                    rot.duration = busyStyle(a) == "ring" ? 1.8 : 0.9
                    rot.repeatCount = .infinity
                    spin.add(rot, forKey: "rot")
                    fx.isHidden = false
                } else {
                    fx.isHidden = true
                }
            }
        }
        CATransaction.commit()
    }

    func drawCentered(_ text: String, at c: NSPoint, font: NSFont, color: NSColor) {
        let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let sz = s.size()
        s.draw(at: NSPoint(x: c.x - sz.width / 2, y: c.y - sz.height / 2))
    }

    func drawAgent(_ a: String) {
        let g = agents[a] ?? Agent()
        let c = iconCenter(a)
        let rad: CGFloat = 16
        (dockTheme == .liquid ? NSColor(calibratedWhite: 1, alpha: 0.22) : NSColor(calibratedWhite: 0.13, alpha: 1)).setFill()
        if dockTheme.squareAvatars {
            NSBezierPath(roundedRect: NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2), xRadius: 4, yRadius: 4).fill()
        } else {
            NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)).fill()
        }
        let tint = agentColor(a)
        let nothingRed = NSColor(calibratedRed: 0.843, green: 0.0, blue: 0.0, alpha: 1)   // Nothing 红 #D71921

        // 头像外框：每个主题不同
        switch dockTheme {
        case .liquid:
            // 玻璃圆环：白色高光圈
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - rad - 2, y: c.y - rad - 2, width: (rad + 2) * 2, height: (rad + 2) * 2))
            NSColor(calibratedWhite: 1, alpha: 0.9).setStroke()
            ring.lineWidth = 1.6; ring.stroke()
        case .island:
            break   // Dynamic Island：头像直接放在纯黑上，无外框
        case .raycast:
            let rr = NSBezierPath(roundedRect: NSRect(x: c.x - rad - 2, y: c.y - rad - 2, width: (rad + 2) * 2, height: (rad + 2) * 2), xRadius: 8, yRadius: 8)
            NSColor(calibratedWhite: 1, alpha: 0.14).setStroke(); rr.lineWidth = 1; rr.stroke()
        case .linear:
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - rad - 2.5, y: c.y - rad - 2.5, width: (rad + 2.5) * 2, height: (rad + 2.5) * 2))
            NSColor(calibratedWhite: 1, alpha: 0.10).setStroke(); ring.lineWidth = 1; ring.stroke()
        case .nothing:
            // 点阵圆环：一圈小方点，在线白点、离线暗点
            let n = 20
            let rr = rad + 3.5
            (g.online ? NSColor(calibratedWhite: 1, alpha: 0.85) : NSColor(calibratedWhite: 1, alpha: 0.28)).setFill()
            for j in 0..<n {
                let ang = CGFloat(j) / CGFloat(n) * 2 * .pi
                let px = c.x + cos(ang) * rr, py = c.y + sin(ang) * rr
                NSBezierPath(rect: NSRect(x: px - 0.8, y: py - 0.8, width: 1.6, height: 1.6)).fill()
            }
        case .obsidian:
            let ring = NSBezierPath(ovalIn: NSRect(x: c.x - rad - 1.5, y: c.y - rad - 1.5, width: (rad + 1.5) * 2, height: (rad + 1.5) * 2))
            tint.withAlphaComponent(g.online ? 0.45 : 0.18).setStroke()
            ring.lineWidth = 1; ring.stroke()
            case .classic: break
        }
        // 在线状态：绿=在线，红=离线；样式随主题
        let red = NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.30, alpha: 1)
        let green = NSColor(calibratedRed: 0.20, green: 0.90, blue: 0.45, alpha: 1)
        let dc = NSPoint(x: c.x + rad * 0.72, y: c.y - rad * 0.72)
        switch dockTheme {
        case .island:
            // 灵动岛式小圆点，无描边光
            let dr: CGFloat = 3.2
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr - 1.5, y: dc.y - dr - 1.5, width: (dr + 1.5) * 2, height: (dr + 1.5) * 2)).fill()
            (g.online ? green : red).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr, y: dc.y - dr, width: dr * 2, height: dr * 2)).fill()
        case .linear:
            // Linear：细小、低饱和的状态点，外圈与底色同色
            let dr: CGFloat = 3.0
            NSColor(calibratedRed: 0.059, green: 0.063, blue: 0.067, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr - 1.8, y: dc.y - dr - 1.8, width: (dr + 1.8) * 2, height: (dr + 1.8) * 2)).fill()
            (g.online ? NSColor(calibratedRed: 0.30, green: 0.72, blue: 0.48, alpha: 1) : NSColor(calibratedRed: 0.80, green: 0.36, blue: 0.38, alpha: 1)).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr, y: dc.y - dr, width: dr * 2, height: dr * 2)).fill()
        case .nothing:
            // Nothing：方形像素点，在线白、离线红
            let dr: CGFloat = 3.4
            NSColor.black.setFill()
            NSBezierPath(rect: NSRect(x: dc.x - dr - 1.6, y: dc.y - dr - 1.6, width: (dr + 1.6) * 2, height: (dr + 1.6) * 2)).fill()
            (g.online ? NSColor.white : nothingRed).setFill()
            NSBezierPath(rect: NSRect(x: dc.x - dr, y: dc.y - dr, width: dr * 2, height: dr * 2)).fill()
        case .liquid:
            // 玻璃上的状态点：白色描边
            let dr: CGFloat = 4.0
            NSColor(calibratedWhite: 1, alpha: 0.95).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr - 1.6, y: dc.y - dr - 1.6, width: (dr + 1.6) * 2, height: (dr + 1.6) * 2)).fill()
            (g.online ? green : red).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr, y: dc.y - dr, width: dr * 2, height: dr * 2)).fill()
        case .raycast, .obsidian:
            let dr: CGFloat = 4.2
            NSColor(calibratedWhite: 0.04, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr - 2, y: dc.y - dr - 2, width: (dr + 2) * 2, height: (dr + 2) * 2)).fill()
            NSGraphicsContext.saveGraphicsState()
            let sh = NSShadow(); sh.shadowBlurRadius = g.online ? 5 : 2; sh.shadowOffset = .zero
            sh.shadowColor = (g.online ? green : red).withAlphaComponent(g.online ? 0.9 : 0.5)
            sh.set()
            (g.online ? green : red).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr, y: dc.y - dr, width: dr * 2, height: dr * 2)).fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor(calibratedWhite: 1, alpha: 0.35).setFill()
            NSBezierPath(ovalIn: NSRect(x: dc.x - dr * 0.45, y: dc.y + dr * 0.05, width: dr * 0.7, height: dr * 0.55)).fill()
            case .classic: break
        }
        // Unread is shown on the menu-bar icon and in the chat panel, not as a dot on the avatar.
        if showNames, let i = AGENTS.firstIndex(of: a) {
            let s = slotCenter(i)
            let at = NSPoint(x: s.x, y: s.y - (dockTheme == .island ? 22 : 24))
            if dockTheme == .nothing {
                drawCentered(labelText(a), at: at, font: pixelFont(12), color: labelColor())
            } else {
                drawCentered(labelText(a), at: at, font: labelFont(10.5), color: labelColor())
            }
        }
    }

    // Nothing 点阵字：把文字栅格化后按网格采样成小圆点（结果缓存，重绘不耗 CPU）
    var dotPointCache: [String: ([NSPoint], NSSize)] = [:]
    func drawDotLabel(_ text: String, at c: NSPoint, color: NSColor) {
        let dots: [NSPoint]
        let size: NSSize
        if let cached = dotPointCache[text] { dots = cached.0; size = cached.1 } else {
            let font = NSFont.systemFont(ofSize: 44, weight: .bold)
            let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
            let sz = attr.size()
            let w = max(1, Int(ceil(sz.width))) + 4, h = max(1, Int(ceil(sz.height))) + 2
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            attr.draw(at: NSPoint(x: 2, y: 1))
            NSGraphicsContext.restoreGraphicsState()
            func ink(_ x: Int, _ y: Int) -> CGFloat {
                if x < 0 || y < 0 || x >= w || y >= h { return 0 }
                guard let col = rep.colorAt(x: x, y: y) else { return 0 }
                return col.alphaComponent
            }
            let step = 6
            let scaleOut: CGFloat = 17.0 / 44.0
            var pts: [NSPoint] = []
            var y = step / 2
            while y < h {
                var x = step / 2
                while x < w {
                    var sum: CGFloat = 0; var n: CGFloat = 0
                    for dy in -2...2 { for dx in -2...2 { sum += ink(x + dx, y + dy); n += 1 } }
                    if sum / n > 0.30 {
                        pts.append(NSPoint(x: CGFloat(x) * scaleOut, y: CGFloat(h - y) * scaleOut))
                    }
                    x += step
                }
                y += step
            }
            dots = pts
            size = NSSize(width: CGFloat(w) * scaleOut, height: CGFloat(h) * scaleOut)
            dotPointCache[text] = (pts, size)
        }
        let d: CGFloat = 1.55
        color.setFill()
        for p in dots {
            let x = c.x - size.width / 2 + p.x
            let y = c.y - size.height / 2 + p.y
            NSBezierPath(ovalIn: NSRect(x: x - d / 2, y: y - d / 2, width: d, height: d)).fill()
        }
    }

    // Coordinator busy: soft rotating shimmer ring
    func drawShimmer(_ c: NSPoint, rad: CGFloat, t: TimeInterval, color: NSColor) {
        let n = 40
        let head = (t * 0.55).truncatingRemainder(dividingBy: 1) * 2 * .pi
        for i in 0..<n {
            let f = CGFloat(i) / CGFloat(n)
            let a0 = CGFloat(head) + f * 2 * .pi
            let glow = pow(f, 3)
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: rad, startAngle: a0 * 180 / .pi, endAngle: (a0 + 2 * .pi / CGFloat(n) + 0.02) * 180 / .pi)
            color.withAlphaComponent(0.08 + 0.75 * glow).setStroke()
            p.lineWidth = 1.4
            p.stroke()
        }
    }
    // Agent busy: rotating gradient arc
    func drawBusyArc(_ c: NSPoint, rad: CGFloat, t: TimeInterval, color: NSColor, phase: Double) {
        let n = 22
        let span = 1.9  // radians
        let head = -((t * 1.15 + phase * 0.3).truncatingRemainder(dividingBy: 1)) * 2 * .pi
        for i in 0..<n {
            let f = CGFloat(i) / CGFloat(n - 1)
            let a0 = CGFloat(head) - f * CGFloat(span)
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: rad, startAngle: a0 * 180 / .pi, endAngle: (a0 - CGFloat(span) / CGFloat(n) - 0.01) * 180 / .pi, clockwise: true)
            color.withAlphaComponent(0.95 * (1 - f) + 0.02).setStroke()
            p.lineWidth = 1.7
            p.lineCapStyle = .round
            p.stroke()
        }
    }

    func bez(_ p0: NSPoint, _ p1: NSPoint, _ p2: NSPoint, _ p3: NSPoint, _ t: CGFloat) -> NSPoint {
        let u = 1 - t
        let x = u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x
        let y = u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y
        return NSPoint(x: x, y: y)
    }
    func tangent(_ p0: NSPoint, _ p1: NSPoint, _ p2: NSPoint, _ p3: NSPoint, _ t: CGFloat) -> CGFloat {
        let u = 1 - t
        let dx = 3*u*u*(p1.x-p0.x) + 6*u*t*(p2.x-p1.x) + 3*t*t*(p3.x-p2.x)
        let dy = 3*u*u*(p1.y-p0.y) + 6*u*t*(p2.y-p1.y) + 3*t*t*(p3.y-p2.y)
        return atan2(dy, dx)
    }

    func arrowStart(_ a: String) -> NSPoint {
        let c = iconCenter(a)
        if !AGENTS.contains(a) { return c }
        let r = dockRect
        switch edge {
        case .left: return NSPoint(x: r.maxX + 4, y: c.y)
        case .right, .floating: return NSPoint(x: r.minX - 4, y: c.y)
        case .top: return NSPoint(x: c.x, y: r.minY - 4)
        case .bottom: return NSPoint(x: c.x, y: r.maxY + 4)
        }
    }

    func arrowCurve() -> (NSPoint, NSPoint, NSPoint, NSPoint) {
        let p0 = arrowStart(animFrom), p3 = arrowStart(animTo)
        let d = edge.interior
        let bulge = max(28, min(65, hypot(p0.x - p3.x, p0.y - p3.y) * 0.35 + 18))
        let p1 = NSPoint(x: p0.x + d.dx * bulge, y: p0.y + d.dy * bulge)
        let p2 = NSPoint(x: p3.x + d.dx * bulge, y: p3.y + d.dy * bulge)
        return (p0, p1, p2, p3)
    }

    func drawArrow(_ ctx: CGContext) {
        let el = Date().timeIntervalSince(animStart)
        let travel = min(1.0, el / (animDur * 0.7))
        let fade = el > animDur * 0.8 ? max(0, 1 - (el - animDur * 0.8) / (animDur * 0.2)) : 1
        if fade <= 0 { return }
        let (p0, p1, p2, p3) = arrowCurve()
        let head = CGFloat(travel)
        let d = edge.interior

        ctx.saveGState()
        // faint dotted exhaust trail, fading toward the tail
        let dots = 12
        for i in 0..<dots {
            let back = CGFloat(i + 1) / CGFloat(dots)
            let t = head - 0.04 - back * 0.55
            if t < 0 { continue }
            let pt = bez(p0, p1, p2, p3, t)
            let strength = (1 - back) * CGFloat(fade)
            let r = 1.0 + 1.6 * (1 - back)
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.96 - 0.12 * back, blue: 0.88 - 0.1 * back, alpha: 0.55 * strength).cgColor)
            ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
        }

        if travel < 1 {
            let hp = bez(p0, p1, p2, p3, head)
            let ang = tangent(p0, p1, p2, p3, head)
            // keep the rocket clear of the capsule while leaving and arriving
            let startLift = max(0, 1 - head / 0.18)
            let endLift = max(0, 1 - (1 - head) / 0.18)
            let lift = 12 * max(startLift, endLift)
            let pos = NSPoint(x: hp.x + d.dx * lift, y: hp.y + d.dy * lift)
            drawRocket(ctx, at: pos, angle: ang, time: el)
        } else {
            let progress = CGFloat(min(1, max(0, (el - animDur * 0.7) / (animDur * 0.3))))
            let center = NSPoint(x: p3.x + d.dx * 12, y: p3.y + d.dy * 12)
            drawArrival(ctx, at: center, progress: progress)
        }
        ctx.restoreGState()
    }

    // Cartoon Starship; local +x points toward the nose.
    func drawRocket(_ ctx: CGContext, at pos: NSPoint, angle: CGFloat, time: TimeInterval) {
        ctx.saveGState()
        ctx.translateBy(x: pos.x, y: pos.y)
        ctx.rotate(by: angle)
        let outline = NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.21, alpha: 1).cgColor
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        func poly(_ pts: [(CGFloat, CGFloat)]) -> CGPath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
            p.closeSubpath()
            return p
        }

        // flickering engine flame
        let flick = CGFloat(sin(time * 95) * 0.5 + sin(time * 143 + 1.3) * 0.5)
        let length: CGFloat = 10 + 2.4 * flick
        let sway: CGFloat = 0.8 * CGFloat(sin(time * 117))
        let outer = CGMutablePath()
        outer.move(to: CGPoint(x: -11, y: 3.6))
        outer.addQuadCurve(to: CGPoint(x: -11 - length, y: sway), control: CGPoint(x: -15 - length * 0.35, y: 4.6))
        outer.addQuadCurve(to: CGPoint(x: -11, y: -3.6), control: CGPoint(x: -15 - length * 0.35, y: -4.6))
        outer.closeSubpath()
        ctx.setFillColor(NSColor(calibratedRed: 1, green: 0.52, blue: 0.12, alpha: 1).cgColor)
        ctx.addPath(outer); ctx.fillPath()

        let inner = CGMutablePath()
        inner.move(to: CGPoint(x: -11, y: 2.1))
        inner.addQuadCurve(to: CGPoint(x: -11 - length * 0.55, y: sway * 0.5), control: CGPoint(x: -13 - length * 0.2, y: 2.2))
        inner.addQuadCurve(to: CGPoint(x: -11, y: -2.1), control: CGPoint(x: -13 - length * 0.2, y: -2.2))
        inner.closeSubpath()
        ctx.setFillColor(NSColor(calibratedRed: 0.35, green: 0.72, blue: 1, alpha: 1).cgColor)
        ctx.addPath(inner); ctx.fillPath()

        // forward and aft flaps, behind the body
        ctx.setStrokeColor(outline)
        ctx.setLineWidth(0.9)
        for side: CGFloat in [-1, 1] {
            let forward = poly([(8, side * 3.5), (4.5, side * 8), (1, side * 8.2), (2.5, side * 4)])
            let aft = poly([(-3.5, side * 4), (-8, side * 9.5), (-12, side * 9.5), (-10.5, side * 4)])
            for flap in [forward, aft] {
                ctx.setFillColor(NSColor(calibratedRed: 0.30, green: 0.32, blue: 0.36, alpha: 1).cgColor)
                ctx.addPath(flap); ctx.drawPath(using: .fillStroke)
            }
        }

        // nozzle
        ctx.setFillColor(NSColor(calibratedWhite: 0.25, alpha: 1).cgColor)
        ctx.fill(CGRect(x: -12, y: -3.8, width: 2.5, height: 7.6))

        // stainless-steel body with rounded nose
        let body = CGMutablePath()
        body.move(to: CGPoint(x: -10.5, y: -4.8))
        body.addLine(to: CGPoint(x: 4.5, y: -4.8))
        body.addCurve(to: CGPoint(x: 15, y: 0), control1: CGPoint(x: 10, y: -4.8), control2: CGPoint(x: 13.5, y: -2.6))
        body.addCurve(to: CGPoint(x: 4.5, y: 4.8), control1: CGPoint(x: 13.5, y: 2.6), control2: CGPoint(x: 10, y: 4.8))
        body.addLine(to: CGPoint(x: -10.5, y: 4.8))
        body.closeSubpath()

        ctx.saveGState()
        ctx.addPath(body); ctx.clip()
        let colors = [
            NSColor(calibratedRed: 0.48, green: 0.51, blue: 0.56, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.91, green: 0.93, blue: 0.95, alpha: 1).cgColor,
            NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.68, green: 0.71, blue: 0.75, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.25, green: 0.27, blue: 0.30, alpha: 1).cgColor,
        ] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.28, 0.42, 0.72, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 4.8), end: CGPoint(x: 0, y: -4.8), options: [])
        }
        // subtle steel seams
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.25, alpha: 0.35).cgColor)
        ctx.setLineWidth(0.5)
        for x: CGFloat in [-6.5, -2.5, 1.5, 5.5] {
            ctx.move(to: CGPoint(x: x, y: -4.8)); ctx.addLine(to: CGPoint(x: x, y: 4.8))
        }
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setStrokeColor(outline)
        ctx.setLineWidth(1)
        ctx.addPath(body); ctx.strokePath()

        // small window
        ctx.setFillColor(NSColor(calibratedRed: 0.20, green: 0.30, blue: 0.42, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: 6.2, y: -0.2, width: 3, height: 2.3))
        ctx.restoreGState()
    }

    func drawArrival(_ ctx: CGContext, at c: NSPoint, progress: CGFloat) {
        let a = 1 - progress
        ctx.saveGState()
        // soft puff
        for i in 0..<5 {
            let ang = CGFloat(i) * 2 * .pi / 5 + 0.3
            let dist = 2 + 6 * progress
            let r = 2.6 + 2.2 * progress
            let x = c.x + cos(ang) * dist, y = c.y + sin(ang) * dist
            ctx.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 0.65 * a).cgColor)
            ctx.setStrokeColor(NSColor(calibratedWhite: 0.2, alpha: 0.25 * a).cgColor)
            ctx.setLineWidth(0.6)
            ctx.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            ctx.drawPath(using: .fillStroke)
        }
        // sparks
        ctx.setLineCap(.round)
        ctx.setLineWidth(1.2)
        ctx.setStrokeColor(NSColor(calibratedRed: 1, green: 0.62, blue: 0.15, alpha: a).cgColor)
        for i in 0..<6 {
            let ang = CGFloat(i) * 2 * .pi / 6
            let r0 = 5 + 8 * progress, r1 = r0 + 3 * a
            ctx.move(to: CGPoint(x: c.x + cos(ang) * r0, y: c.y + sin(ang) * r0))
            ctx.addLine(to: CGPoint(x: c.x + cos(ang) * r1, y: c.y + sin(ang) * r1))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }
}

// ---------- Classic: v8 status bar look, default theme ----------
func stopBarAnimations(_ layer: CALayer?) {
    guard let layer = layer else { return }
    layer.removeAllAnimations()
    for child in layer.sublayers ?? [] { stopBarAnimations(child) }
}

final class ClassicDockView: NSView {
    var agents: [String: Agent] = [:]
    var edge: DockEdge = .right
    var reachable = true
    var animating = false
    var animStart = Date()
    var animFrom = "", animTo = ""
    var animRead = false
    let animDur: TimeInterval = 0.9
    var onClick: ((String) -> Void)?
    var onDragStart: (() -> Void)?
    var onDrag: ((CGVector) -> Void)?
    var onDragEnd: ((NSPoint) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var downAgent: String? = nil
    var downScreen: NSPoint? = nil
    var dragging = false
    var avatars: [String: NSImage] = [:]
    var avatarLayers: [String: CALayer] = [:]
    var glyphLayers: [String: CATextLayer] = [:]
    var fxLayers: [String: CALayer] = [:]
    var layerState: [String: String] = [:]

    override var isFlipped: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var dockRect: NSRect {
        let s = capsuleSize(edge)
        let c = windowLayout(edge).center
        return NSRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)
    }
    var baseRendering = false
    var layoutScale: CGFloat { baseRendering ? 1 : DOCK_SCALE }
    var layoutRect: NSRect {
        let r = dockRect
        if !baseRendering { return r }
        let b = baseCapsuleSize(edge)
        return NSRect(x: r.midX - b.width / 2, y: r.midY - b.height / 2, width: b.width, height: b.height)
    }
    func slotCenter(_ i: Int) -> NSPoint {
        let r = layoutRect, k = layoutScale
        if !showNames {
            if edge.horizontal { return NSPoint(x: r.minX + k * (endPad() + slotPitch(edge) * (CGFloat(i) + 0.5)), y: r.midY) }
            return NSPoint(x: r.midX, y: r.maxY - k * (endPad() + slotPitch(edge) * (CGFloat(i) + 0.5)))
        }
        if edge.horizontal {
            return NSPoint(x: r.minX + k * (22 + 72 * (CGFloat(i) + 0.5)), y: r.midY)
        }
        return NSPoint(x: r.midX, y: r.maxY - k * (22 + 76 * (CGFloat(i) + 0.5)))
    }
    func iconCenter(_ agent: String) -> NSPoint {
        guard let i = AGENTS.firstIndex(of: agent) else {
            let r = dockRect, d = edge.interior
            return NSPoint(x: r.midX + d.dx * (r.width / 2 + 20), y: r.midY + d.dy * (r.height / 2 + 20))
        }
        let s = slotCenter(i)
        return NSPoint(x: s.x, y: s.y + (showNames ? 8 : 0) * layoutScale)
    }
    func agent(at p: NSPoint) -> String? {
        let k = layoutScale
        for (i, a) in AGENTS.enumerated() {
            let c = iconCenter(a)
            if hypot(c.x - p.x, c.y - p.y) <= 23 * k { return a }
            let s = slotCenter(i)
            if NSRect(x: s.x - 27 * k, y: s.y - 33 * k, width: 54 * k, height: 17 * k).contains(p) { return a }
        }
        return nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return dockRect.contains(p) ? self : nil
    }

    func screenPoint(_ e: NSEvent) -> NSPoint {
        guard let w = window else { return NSEvent.mouseLocation }
        return w.convertPoint(toScreen: e.locationInWindow)
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard dockRect.contains(p) else { downScreen = nil; return }
        downAgent = agent(at: p)
        downScreen = screenPoint(e)
        dragMouseStart = NSEvent.mouseLocation
        dragging = false
    }
    override func mouseDragged(with e: NSEvent) {
        guard let start = downScreen else { return }
        let now = NSEvent.mouseLocation
        if !dragging {
            let local = screenPoint(e)
            if hypot(local.x - start.x, local.y - start.y) < 4 { return }
            dragging = true
            onDragStart?()
        }
        onDrag?(CGVector(dx: now.x - dragMouseStart.x, dy: now.y - dragMouseStart.y))
    }

    var dragMouseStart = NSPoint.zero

    override func mouseUp(with e: NSEvent) {
        defer { downScreen = nil; downAgent = nil; dragging = false }
        guard downScreen != nil else { return }
        if dragging {
            onDragEnd?(NSEvent.mouseLocation)
            return
        }
        let p = convert(e.locationInWindow, from: nil)
        if let a = downAgent, agent(at: p) == a { onClick?(a) }
    }

    func withCapsuleScale(_ ctx: CGContext, _ action: () -> Void) {
        let r = dockRect
        NSGraphicsContext.saveGraphicsState()
        ctx.saveGState()
        ctx.translateBy(x: r.midX, y: r.midY)
        ctx.scaleBy(x: DOCK_SCALE, y: DOCK_SCALE)
        ctx.translateBy(x: -r.midX, y: -r.midY)
        baseRendering = true
        action()
        baseRendering = false
        ctx.restoreGState()
        NSGraphicsContext.restoreGraphicsState()
    }

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        withCapsuleScale(ctx) {
        let r = layoutRect
        let radius = min(r.width, r.height) / 2
        let path = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
        NSColor(calibratedWhite: 0.02, alpha: 0.96).setFill()
        path.fill()
        if !reachable {
            NSColor(calibratedRed: 0.9, green: 0.3, blue: 0.3, alpha: 0.8).setStroke()
        } else {
            NSColor(calibratedWhite: 1, alpha: 0.12).setStroke()
        }
        path.lineWidth = 1
        path.stroke()

        // small grip marks at both ends indicate the capsule can be dragged
        NSColor(calibratedWhite: 1, alpha: 0.28).setStroke()
        for end in 0..<2 {
            let g = NSBezierPath()
            if edge.horizontal {
                let x = end == 0 ? r.minX + 12 : r.maxX - 12
                g.move(to: NSPoint(x: x, y: r.midY - 9)); g.line(to: NSPoint(x: x, y: r.midY + 9))
            } else {
                let y = end == 0 ? r.minY + 12 : r.maxY - 12
                g.move(to: NSPoint(x: r.midX - 9, y: y)); g.line(to: NSPoint(x: r.midX + 9, y: y))
            }
            g.lineWidth = 2; g.lineCapStyle = .round; g.stroke()
        }

        }
        if animating { drawArrow(ctx) }
        withCapsuleScale(ctx) {
            let r = layoutRect
            let radius = min(r.width, r.height) / 2
            let clip = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
            NSGraphicsContext.saveGraphicsState()
            clip.addClip()
            for a in AGENTS { drawAgent(a) }
            NSGraphicsContext.restoreGraphicsState()
        }
        syncAvatarLayers()
    }

    func cgImage(of img: NSImage) -> CGImage? {
        var rect = NSRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    func syncAvatarLayers() {
        wantsLayer = true
        guard let root = layer else { return }
        let k = DOCK_SCALE
        let scale = window?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, a) in AGENTS.enumerated() {
            let g = agents[a] ?? Agent()
            let c = iconCenter(a)
            let rad = 16 * k
            let img = avatars[a]
            let state = "\(img != nil)-\(g.busy)-\(g.online)-\(Int(c.x * 10))-\(Int(c.y * 10))-\(edge.rawValue)"
            let host: CALayer
            if let h = avatarLayers[a] { host = h } else {
                host = CALayer()
                host.masksToBounds = true
                root.addSublayer(host)
                avatarLayers[a] = host
            }
            host.frame = NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)
            host.cornerRadius = rad
            host.contentsScale = scale
            host.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 1).cgColor
            host.zPosition = 2
            if let img = img, let cg = cgImage(of: img) {
                host.contents = cg
                host.contentsGravity = .resizeAspectFill
                host.opacity = g.online ? 1 : 0.72
                glyphLayers[a]?.isHidden = true
            } else {
                host.contents = nil
                host.opacity = 1
                let tl: CATextLayer
                if let t = glyphLayers[a] { tl = t } else {
                    tl = CATextLayer()
                    tl.alignmentMode = .center
                    tl.contentsScale = scale
                    root.addSublayer(tl)
                    glyphLayers[a] = tl
                }
                let glyph = agentGlyph(a)
                tl.string = glyph
                tl.font = NSFont.systemFont(ofSize: 16 * k, weight: .bold)
                tl.fontSize = 16 * k
                tl.foregroundColor = (agentColor(a)).cgColor
                tl.frame = NSRect(x: c.x - rad, y: c.y - rad + 1 * k, width: rad * 2, height: rad * 2)
                tl.zPosition = 3
                tl.isHidden = false
            }

            let fx: CALayer
            if let f = fxLayers[a] { fx = f } else {
                fx = CALayer()
                root.addSublayer(fx)
                fxLayers[a] = fx
            }
            let fr = rad + 3.2 * k
            fx.frame = NSRect(x: c.x - fr, y: c.y - fr, width: fr * 2, height: fr * 2)
            fx.zPosition = 1
            fx.contentsScale = scale

            if layerState[a] != state {
                layerState[a] = state
                host.removeAllAnimations()
                fx.removeAllAnimations()
                fx.sublayers = nil
                let breath = CABasicAnimation(keyPath: "transform.scale")
                breath.fromValue = 1.0
                breath.autoreverses = true
                breath.repeatCount = .infinity
                breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                breath.timeOffset = Double(i) * 0.35
                if g.busy {
                    breath.toValue = 1.045
                    breath.duration = 0.65
                } else {
                    breath.toValue = 1.022
                    breath.duration = 2.3
                }
                host.add(breath, forKey: "breath")
                glyphLayers[a]?.removeAllAnimations()
                if img == nil { glyphLayers[a]?.add(breath, forKey: "breath") }

                if g.busy && busyStyle(a) == "ring" && img != nil {
                    let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                    spin.fromValue = 0
                    spin.toValue = -Double.pi * 2
                    spin.duration = 6.5
                    spin.repeatCount = .infinity
                    host.add(spin, forKey: "spin")
                }
                if g.busy {
                    let tint = busyStyle(a) == "ring" ? NSColor(calibratedRed: 0.62, green: 0.80, blue: 1.0, alpha: 1) : (agentColor(a))
                    let spin = CALayer()
                    spin.frame = fx.bounds
                    spin.contentsScale = scale
                    let inset = 1.2 * k
                    let oval = CGPath(ellipseIn: fx.bounds.insetBy(dx: inset, dy: inset), transform: nil)
                    let segs = busyStyle(a) == "ring" ? 28 : 16
                    let span: CGFloat = busyStyle(a) == "ring" ? 1.0 : 0.34
                    for j in 0..<segs {
                        let f = CGFloat(j) / CGFloat(segs)
                        let seg = CAShapeLayer()
                        seg.frame = fx.bounds
                        seg.path = oval
                        seg.fillColor = nil
                        let alpha: CGFloat = busyStyle(a) == "ring" ? (0.06 + 0.8 * pow(f, 2.2)) : (0.95 * (1 - f) + 0.05)
                        seg.strokeColor = tint.withAlphaComponent(alpha).cgColor
                        seg.lineWidth = 2.4 * k
                        seg.lineCap = .round
                        seg.strokeStart = f * span
                        seg.strokeEnd = min(1, (f + 1.15 / CGFloat(segs)) * span + 0.01)
                        seg.contentsScale = scale
                        spin.addSublayer(seg)
                    }
                    fx.addSublayer(spin)
                    let rot = CABasicAnimation(keyPath: "transform.rotation.z")
                    rot.fromValue = 0
                    rot.toValue = -Double.pi * 2
                    rot.duration = busyStyle(a) == "ring" ? 1.8 : 0.9
                    rot.repeatCount = .infinity
                    spin.add(rot, forKey: "rot")
                    fx.isHidden = false
                } else {
                    fx.isHidden = true
                }
            }
        }
        CATransaction.commit()
    }

    func drawCentered(_ text: String, at c: NSPoint, font: NSFont, color: NSColor) {
        let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let sz = s.size()
        s.draw(at: NSPoint(x: c.x - sz.width / 2, y: c.y - sz.height / 2))
    }

    func drawAgent(_ a: String) {
        let g = agents[a] ?? Agent()
        let c = iconCenter(a)
        let rad: CGFloat = 16
        NSColor(calibratedWhite: 0.13, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2)).fill()
        let tint = agentColor(a)

        // 细环：头像本色，低调
        let ring = NSBezierPath(ovalIn: NSRect(x: c.x - rad - 1.5, y: c.y - rad - 1.5, width: (rad + 1.5) * 2, height: (rad + 1.5) * 2))
        tint.withAlphaComponent(g.online ? 0.45 : 0.18).setStroke()
        ring.lineWidth = 1; ring.stroke()
        // 在线状态点：右下角，绿=在线（带柔光），红=离线
        let red = NSColor(calibratedRed: 1.0, green: 0.27, blue: 0.30, alpha: 1)
        let green = NSColor(calibratedRed: 0.20, green: 0.90, blue: 0.45, alpha: 1)
        let dc = NSPoint(x: c.x + rad * 0.72, y: c.y - rad * 0.72)
        let dr: CGFloat = 4.2
        NSColor(calibratedWhite: 0.04, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: dc.x - dr - 2, y: dc.y - dr - 2, width: (dr + 2) * 2, height: (dr + 2) * 2)).fill()
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowBlurRadius = g.online ? 5 : 2; sh.shadowOffset = .zero
        sh.shadowColor = (g.online ? green : red).withAlphaComponent(g.online ? 0.9 : 0.5); sh.set()
        (g.online ? green : red).setFill()
        NSBezierPath(ovalIn: NSRect(x: dc.x - dr, y: dc.y - dr, width: dr * 2, height: dr * 2)).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(calibratedWhite: 1, alpha: 0.35).setFill()
        NSBezierPath(ovalIn: NSRect(x: dc.x - dr * 0.45, y: dc.y + dr * 0.05, width: dr * 0.7, height: dr * 0.55)).fill()
        if let i = AGENTS.firstIndex(of: a) {
            let s = slotCenter(i)
            if showNames {
            drawCentered(displayName(a), at: NSPoint(x: s.x, y: s.y - 24), font: NSFont.systemFont(ofSize: 10.5, weight: .medium), color: NSColor(calibratedWhite: 0.88, alpha: 1))
            }
        }
    }

    // Coordinator busy: soft rotating shimmer ring
    func drawShimmer(_ c: NSPoint, rad: CGFloat, t: TimeInterval, color: NSColor) {
        let n = 40
        let head = (t * 0.55).truncatingRemainder(dividingBy: 1) * 2 * .pi
        for i in 0..<n {
            let f = CGFloat(i) / CGFloat(n)
            let a0 = CGFloat(head) + f * 2 * .pi
            let glow = pow(f, 3)
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: rad, startAngle: a0 * 180 / .pi, endAngle: (a0 + 2 * .pi / CGFloat(n) + 0.02) * 180 / .pi)
            color.withAlphaComponent(0.08 + 0.75 * glow).setStroke()
            p.lineWidth = 1.4
            p.stroke()
        }
    }
    // Agent busy: rotating gradient arc
    func drawBusyArc(_ c: NSPoint, rad: CGFloat, t: TimeInterval, color: NSColor, phase: Double) {
        let n = 22
        let span = 1.9  // radians
        let head = -((t * 1.15 + phase * 0.3).truncatingRemainder(dividingBy: 1)) * 2 * .pi
        for i in 0..<n {
            let f = CGFloat(i) / CGFloat(n - 1)
            let a0 = CGFloat(head) - f * CGFloat(span)
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: rad, startAngle: a0 * 180 / .pi, endAngle: (a0 - CGFloat(span) / CGFloat(n) - 0.01) * 180 / .pi, clockwise: true)
            color.withAlphaComponent(0.95 * (1 - f) + 0.02).setStroke()
            p.lineWidth = 1.7
            p.lineCapStyle = .round
            p.stroke()
        }
    }

    func bez(_ p0: NSPoint, _ p1: NSPoint, _ p2: NSPoint, _ p3: NSPoint, _ t: CGFloat) -> NSPoint {
        let u = 1 - t
        let x = u*u*u*p0.x + 3*u*u*t*p1.x + 3*u*t*t*p2.x + t*t*t*p3.x
        let y = u*u*u*p0.y + 3*u*u*t*p1.y + 3*u*t*t*p2.y + t*t*t*p3.y
        return NSPoint(x: x, y: y)
    }
    func tangent(_ p0: NSPoint, _ p1: NSPoint, _ p2: NSPoint, _ p3: NSPoint, _ t: CGFloat) -> CGFloat {
        let u = 1 - t
        let dx = 3*u*u*(p1.x-p0.x) + 6*u*t*(p2.x-p1.x) + 3*t*t*(p3.x-p2.x)
        let dy = 3*u*u*(p1.y-p0.y) + 6*u*t*(p2.y-p1.y) + 3*t*t*(p3.y-p2.y)
        return atan2(dy, dx)
    }

    func arrowStart(_ a: String) -> NSPoint {
        let c = iconCenter(a)
        if !AGENTS.contains(a) { return c }
        let r = dockRect
        switch edge {
        case .left: return NSPoint(x: r.maxX + 4, y: c.y)
        case .right, .floating: return NSPoint(x: r.minX - 4, y: c.y)
        case .top: return NSPoint(x: c.x, y: r.minY - 4)
        case .bottom: return NSPoint(x: c.x, y: r.maxY + 4)
        }
    }

    func arrowCurve() -> (NSPoint, NSPoint, NSPoint, NSPoint) {
        let p0 = arrowStart(animFrom), p3 = arrowStart(animTo)
        let d = edge.interior
        let bulge = max(28, min(65, hypot(p0.x - p3.x, p0.y - p3.y) * 0.35 + 18))
        let p1 = NSPoint(x: p0.x + d.dx * bulge, y: p0.y + d.dy * bulge)
        let p2 = NSPoint(x: p3.x + d.dx * bulge, y: p3.y + d.dy * bulge)
        return (p0, p1, p2, p3)
    }

    func drawArrow(_ ctx: CGContext) {
        let el = Date().timeIntervalSince(animStart)
        let travel = min(1.0, el / (animDur * 0.7))
        let fade = el > animDur * 0.8 ? max(0, 1 - (el - animDur * 0.8) / (animDur * 0.2)) : 1
        if fade <= 0 { return }
        let (p0, p1, p2, p3) = arrowCurve()
        let head = CGFloat(travel)
        let d = edge.interior

        ctx.saveGState()
        // faint dotted exhaust trail, fading toward the tail
        let dots = 12
        for i in 0..<dots {
            let back = CGFloat(i + 1) / CGFloat(dots)
            let t = head - 0.04 - back * 0.55
            if t < 0 { continue }
            let pt = bez(p0, p1, p2, p3, t)
            let strength = (1 - back) * CGFloat(fade)
            let r = 1.0 + 1.6 * (1 - back)
            ctx.setFillColor(NSColor(calibratedRed: 1.0, green: 0.96 - 0.12 * back, blue: 0.88 - 0.1 * back, alpha: 0.55 * strength).cgColor)
            ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
        }

        if travel < 1 {
            let hp = bez(p0, p1, p2, p3, head)
            let ang = tangent(p0, p1, p2, p3, head)
            // keep the rocket clear of the capsule while leaving and arriving
            let startLift = max(0, 1 - head / 0.18)
            let endLift = max(0, 1 - (1 - head) / 0.18)
            let lift = 12 * max(startLift, endLift)
            let pos = NSPoint(x: hp.x + d.dx * lift, y: hp.y + d.dy * lift)
            drawRocket(ctx, at: pos, angle: ang, time: el)
        } else {
            let progress = CGFloat(min(1, max(0, (el - animDur * 0.7) / (animDur * 0.3))))
            let center = NSPoint(x: p3.x + d.dx * 12, y: p3.y + d.dy * 12)
            drawArrival(ctx, at: center, progress: progress)
        }
        ctx.restoreGState()
    }

    // Cartoon Starship; local +x points toward the nose.
    func drawRocket(_ ctx: CGContext, at pos: NSPoint, angle: CGFloat, time: TimeInterval) {
        ctx.saveGState()
        ctx.translateBy(x: pos.x, y: pos.y)
        ctx.rotate(by: angle)
        let outline = NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.21, alpha: 1).cgColor
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        func poly(_ pts: [(CGFloat, CGFloat)]) -> CGPath {
            let p = CGMutablePath()
            p.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
            for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0, y: q.1)) }
            p.closeSubpath()
            return p
        }

        // flickering engine flame
        let flick = CGFloat(sin(time * 95) * 0.5 + sin(time * 143 + 1.3) * 0.5)
        let length: CGFloat = 10 + 2.4 * flick
        let sway: CGFloat = 0.8 * CGFloat(sin(time * 117))
        let outer = CGMutablePath()
        outer.move(to: CGPoint(x: -11, y: 3.6))
        outer.addQuadCurve(to: CGPoint(x: -11 - length, y: sway), control: CGPoint(x: -15 - length * 0.35, y: 4.6))
        outer.addQuadCurve(to: CGPoint(x: -11, y: -3.6), control: CGPoint(x: -15 - length * 0.35, y: -4.6))
        outer.closeSubpath()
        ctx.setFillColor(NSColor(calibratedRed: 1, green: 0.52, blue: 0.12, alpha: 1).cgColor)
        ctx.addPath(outer); ctx.fillPath()

        let inner = CGMutablePath()
        inner.move(to: CGPoint(x: -11, y: 2.1))
        inner.addQuadCurve(to: CGPoint(x: -11 - length * 0.55, y: sway * 0.5), control: CGPoint(x: -13 - length * 0.2, y: 2.2))
        inner.addQuadCurve(to: CGPoint(x: -11, y: -2.1), control: CGPoint(x: -13 - length * 0.2, y: -2.2))
        inner.closeSubpath()
        ctx.setFillColor(NSColor(calibratedRed: 0.35, green: 0.72, blue: 1, alpha: 1).cgColor)
        ctx.addPath(inner); ctx.fillPath()

        // forward and aft flaps, behind the body
        ctx.setStrokeColor(outline)
        ctx.setLineWidth(0.9)
        for side: CGFloat in [-1, 1] {
            let forward = poly([(8, side * 3.5), (4.5, side * 8), (1, side * 8.2), (2.5, side * 4)])
            let aft = poly([(-3.5, side * 4), (-8, side * 9.5), (-12, side * 9.5), (-10.5, side * 4)])
            for flap in [forward, aft] {
                ctx.setFillColor(NSColor(calibratedRed: 0.30, green: 0.32, blue: 0.36, alpha: 1).cgColor)
                ctx.addPath(flap); ctx.drawPath(using: .fillStroke)
            }
        }

        // nozzle
        ctx.setFillColor(NSColor(calibratedWhite: 0.25, alpha: 1).cgColor)
        ctx.fill(CGRect(x: -12, y: -3.8, width: 2.5, height: 7.6))

        // stainless-steel body with rounded nose
        let body = CGMutablePath()
        body.move(to: CGPoint(x: -10.5, y: -4.8))
        body.addLine(to: CGPoint(x: 4.5, y: -4.8))
        body.addCurve(to: CGPoint(x: 15, y: 0), control1: CGPoint(x: 10, y: -4.8), control2: CGPoint(x: 13.5, y: -2.6))
        body.addCurve(to: CGPoint(x: 4.5, y: 4.8), control1: CGPoint(x: 13.5, y: 2.6), control2: CGPoint(x: 10, y: 4.8))
        body.addLine(to: CGPoint(x: -10.5, y: 4.8))
        body.closeSubpath()

        ctx.saveGState()
        ctx.addPath(body); ctx.clip()
        let colors = [
            NSColor(calibratedRed: 0.48, green: 0.51, blue: 0.56, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.91, green: 0.93, blue: 0.95, alpha: 1).cgColor,
            NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.68, green: 0.71, blue: 0.75, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.25, green: 0.27, blue: 0.30, alpha: 1).cgColor,
        ] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.28, 0.42, 0.72, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 4.8), end: CGPoint(x: 0, y: -4.8), options: [])
        }
        // subtle steel seams
        ctx.setStrokeColor(NSColor(calibratedWhite: 0.25, alpha: 0.35).cgColor)
        ctx.setLineWidth(0.5)
        for x: CGFloat in [-6.5, -2.5, 1.5, 5.5] {
            ctx.move(to: CGPoint(x: x, y: -4.8)); ctx.addLine(to: CGPoint(x: x, y: 4.8))
        }
        ctx.strokePath()
        ctx.restoreGState()

        ctx.setStrokeColor(outline)
        ctx.setLineWidth(1)
        ctx.addPath(body); ctx.strokePath()

        // small window
        ctx.setFillColor(NSColor(calibratedRed: 0.20, green: 0.30, blue: 0.42, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: 6.2, y: -0.2, width: 3, height: 2.3))
        ctx.restoreGState()
    }

    func drawArrival(_ ctx: CGContext, at c: NSPoint, progress: CGFloat) {
        let a = 1 - progress
        ctx.saveGState()
        // soft puff
        for i in 0..<5 {
            let ang = CGFloat(i) * 2 * .pi / 5 + 0.3
            let dist = 2 + 6 * progress
            let r = 2.6 + 2.2 * progress
            let x = c.x + cos(ang) * dist, y = c.y + sin(ang) * dist
            ctx.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 0.65 * a).cgColor)
            ctx.setStrokeColor(NSColor(calibratedWhite: 0.2, alpha: 0.25 * a).cgColor)
            ctx.setLineWidth(0.6)
            ctx.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            ctx.drawPath(using: .fillStroke)
        }
        // sparks
        ctx.setLineCap(.round)
        ctx.setLineWidth(1.2)
        ctx.setStrokeColor(NSColor(calibratedRed: 1, green: 0.62, blue: 0.15, alpha: a).cgColor)
        for i in 0..<6 {
            let ang = CGFloat(i) * 2 * .pi / 6
            let r0 = 5 + 8 * progress, r1 = r0 + 3 * a
            ctx.move(to: CGPoint(x: c.x + cos(ang) * r0, y: c.y + sin(ang) * r0))
            ctx.addLine(to: CGPoint(x: c.x + cos(ang) * r1, y: c.y + sin(ang) * r1))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }
    override func rightMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard dockRect.contains(p) else { return }
        downScreen = nil; dragging = false
        onRightClick?(e)
    }
    override func rightMouseDragged(with e: NSEvent) {}
    override func rightMouseUp(with e: NSEvent) {}
}

final class DockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}


// 菜单栏图标：单色模板图（自动适应浅色/深色/着色菜单栏），18×18pt，线条约 1.5pt
var menuIconCache: [Bool: NSImage] = [:]
func smartBarMenuIcon(badge: Bool) -> NSImage {
    if let c = menuIconCache[badge] { return c }
    let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        let pill = NSBezierPath(roundedRect: NSRect(x: 5.25, y: 1.75, width: 7.5, height: 14.5), xRadius: 3.75, yRadius: 3.75)
        pill.lineWidth = 1.5
        NSColor.black.setStroke()
        pill.stroke()
        NSColor.black.setFill()
        for y in [5.6, 9.0, 12.4] {
            NSBezierPath(ovalIn: NSRect(x: 9 - 1.15, y: y - 1.15, width: 2.3, height: 2.3)).fill()
        }
        if badge {
            // 有未读时右上角一个小点（先挖空一圈，保持清晰）
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSBezierPath(ovalIn: NSRect(x: 12.2, y: 12.2, width: 5.6, height: 5.6)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 13.1, y: 13.1, width: 3.8, height: 3.8)).fill()
        }
        return true
    }
    img.isTemplate = true
    menuIconCache[badge] = img
    return img
}


// ---------- Smart Bar 原生聊天面板（只读，仿微信） ----------
struct ChatMsg { var id: Int; var ts: String; var from: String; var to: String; var thread: String; var text: String }

func chatName(_ a: String) -> String { displayName(a) }

func parseISO(_ s: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

// 微信式时间：今天 HH:mm，昨天 昨天 HH:mm，一周内 星期X HH:mm，更早 yyyy年M月d日 HH:mm
func wechatTime(_ iso: String) -> String {
    guard let d = parseISO(iso) else { return String(iso.dropFirst(11).prefix(5)) }
    let cal = Calendar.current
    let hm = DateFormatter(); hm.dateFormat = "HH:mm"
    if cal.isDateInToday(d) { return hm.string(from: d) }
    if cal.isDateInYesterday(d) { return L("yesterday") + " " + hm.string(from: d) }
    if let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day, days < 7 {
        let w = DateFormatter(); w.locale = Locale(identifier: resolvedLang() == "zh" ? "zh_CN" : (resolvedLang() == "fr" ? "fr_FR" : "en_US")); w.dateFormat = "EEEE"
        return w.string(from: d) + " " + hm.string(from: d)
    }
    let f = DateFormatter(); f.locale = Locale(identifier: resolvedLang() == "zh" ? "zh_CN" : (resolvedLang() == "fr" ? "fr_FR" : "en_US")); f.dateFormat = resolvedLang() == "zh" ? "yyyy年M月d日 HH:mm" : "yyyy-MM-dd HH:mm"
    return f.string(from: d)
}

struct ChatPalette {
    var bg: NSColor; var header: NSColor; var line: NSColor; var text: NSColor; var sub: NSColor
    var inBubble: NSColor; var inText: NSColor; var outBubble: NSColor; var outText: NSColor
    var chip: NSColor; var chipOn: NSColor; var chipOnText: NSColor; var radius: CGFloat; var material: NSVisualEffectView.Material?
    var timeText: NSColor; var timeBg: NSColor; var bubbleLine: NSColor?
    static func current() -> ChatPalette {
        // 微信浅色：底 #EDEDED，收到白泡，发出 #95EC69
        let wxBg = NSColor(calibratedRed: 0.929, green: 0.929, blue: 0.929, alpha: 1)
        let wxGreen = NSColor(calibratedRed: 0.584, green: 0.925, blue: 0.412, alpha: 1)
        let wxTime = NSColor(calibratedWhite: 1, alpha: 1)
        let wxTimeText = NSColor(calibratedWhite: 0.62, alpha: 1)
        let dark = NSColor(calibratedWhite: 0.10, alpha: 1)
        switch dockTheme {
        case .liquid:
            return ChatPalette(bg: wxBg, header: NSColor(calibratedRed: 0.965, green: 0.965, blue: 0.965, alpha: 0.92), line: NSColor(calibratedWhite: 0, alpha: 0.08),
                               text: dark, sub: NSColor(calibratedWhite: 0.45, alpha: 1),
                               inBubble: .white, inText: dark, outBubble: wxGreen, outText: dark,
                               chip: NSColor(calibratedWhite: 1, alpha: 0.9), chipOn: NSColor(calibratedWhite: 0.15, alpha: 1), chipOnText: .white,
                               radius: 22, material: .popover,
                               timeText: wxTimeText, timeBg: NSColor(calibratedWhite: 0.855, alpha: 1), bubbleLine: nil)
        case .island:
            // 灵动岛：纯黑底，收到深灰泡、发出微信绿（深色版）
            return ChatPalette(bg: .black, header: .black, line: NSColor(calibratedWhite: 1, alpha: 0.08),
                               text: .white, sub: NSColor(calibratedWhite: 1, alpha: 0.5),
                               inBubble: NSColor(calibratedWhite: 0.17, alpha: 1), inText: .white,
                               outBubble: NSColor(calibratedRed: 0.24, green: 0.70, blue: 0.33, alpha: 1), outText: .white,
                               chip: NSColor(calibratedWhite: 1, alpha: 0.10), chipOn: .white, chipOnText: .black, radius: 28, material: nil,
                               timeText: NSColor(calibratedWhite: 1, alpha: 0.45), timeBg: NSColor(calibratedWhite: 1, alpha: 0.0), bubbleLine: nil)
        case .raycast:
            return ChatPalette(bg: NSColor(calibratedRed: 0.96, green: 0.96, blue: 0.96, alpha: 1), header: NSColor(calibratedRed: 0.985, green: 0.985, blue: 0.985, alpha: 1), line: NSColor(calibratedWhite: 0, alpha: 0.08),
                               text: dark, sub: NSColor(calibratedWhite: 0.45, alpha: 1),
                               inBubble: .white, inText: dark, outBubble: wxGreen, outText: dark,
                               chip: .white, chipOn: NSColor(calibratedRed: 1.0, green: 0.388, blue: 0.388, alpha: 1), chipOnText: .white, radius: 14, material: nil,
                               timeText: wxTimeText, timeBg: NSColor(calibratedWhite: 0.89, alpha: 1), bubbleLine: NSColor(calibratedWhite: 0, alpha: 0.06))
        case .linear:
            return ChatPalette(bg: NSColor(calibratedRed: 0.965, green: 0.966, blue: 0.970, alpha: 1), header: .white, line: NSColor(calibratedWhite: 0, alpha: 0.08),
                               text: NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.13, alpha: 1), sub: NSColor(calibratedRed: 0.45, green: 0.47, blue: 0.52, alpha: 1),
                               inBubble: .white, inText: dark, outBubble: NSColor(calibratedRed: 0.369, green: 0.416, blue: 0.824, alpha: 1), outText: .white,
                               chip: .white, chipOn: NSColor(calibratedRed: 0.369, green: 0.416, blue: 0.824, alpha: 1), chipOnText: .white, radius: 10, material: nil,
                               timeText: NSColor(calibratedRed: 0.55, green: 0.57, blue: 0.61, alpha: 1), timeBg: NSColor(calibratedWhite: 0, alpha: 0.04), bubbleLine: NSColor(calibratedWhite: 0, alpha: 0.08))
        case .nothing:
            return ChatPalette(bg: wxBg, header: NSColor(calibratedWhite: 0.97, alpha: 1), line: NSColor(calibratedWhite: 0, alpha: 0.10),
                               text: .black, sub: NSColor(calibratedWhite: 0.4, alpha: 1),
                               inBubble: .white, inText: .black, outBubble: .black, outText: .white,
                               chip: .white, chipOn: .black, chipOnText: .white, radius: 12, material: nil,
                               timeText: wxTimeText, timeBg: NSColor(calibratedWhite: 0.86, alpha: 1), bubbleLine: nil)
        default:
            // 曜石黑：微信浅色样式
            _ = wxTime
            return ChatPalette(bg: wxBg, header: NSColor(calibratedRed: 0.969, green: 0.969, blue: 0.969, alpha: 1), line: NSColor(calibratedWhite: 0, alpha: 0.08),
                               text: dark, sub: NSColor(calibratedWhite: 0.5, alpha: 1),
                               inBubble: .white, inText: dark, outBubble: wxGreen, outText: dark,
                               chip: .white, chipOn: NSColor(calibratedRed: 0.10, green: 0.68, blue: 0.36, alpha: 1), chipOnText: .white, radius: 12, material: nil,
                               timeText: wxTimeText, timeBg: NSColor(calibratedWhite: 0.855, alpha: 1), bubbleLine: nil)
        }
    }
}

final class ChatPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    var onEsc: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onEsc?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onEsc?(); return }
        super.keyDown(with: event)
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class ChipButton: NSButton {
    var key = ""
}

final class ChatPanelController: NSObject {
    let agent: String
    var win: ChatPanelWindow!
    var root: NSView!
    var effect: NSVisualEffectView?
    var headerAvatar = NSImageView()
    var titleLabel = NSTextField(labelWithString: "")
    var statusLabel = NSTextField(labelWithString: "")
    var busyDot = NSView()
    var chipBar = FlippedView()
    var chipScroll = NSScrollView()
    var scroll = NSScrollView()
    var doc = FlippedView()
    var emptyLabel = NSTextField(labelWithString: L("emptyChat"))
    var loadingLabel = NSTextField(labelWithString: "")
    var messages: [ChatMsg] = []      // ascending by id
    var filter: String? = nil
    var hasMore = true
    var loadingOlder = false
    var timer: Timer?
    var avatars: [String: NSImage] = [:]
    var palette = ChatPalette.current()
    let base: String
    let token: String
    var statusProvider: (() -> Agent)?
    var onClose: (() -> Void)?
    let W: CGFloat = 420, H: CGFloat = 600
    let headerH: CGFloat = 64, chipH: CGFloat = 36
    var lastSignature = ""

    init(agent: String, base: String, token: String) {
        self.agent = agent; self.base = base; self.token = token
        super.init()
    }

    func build(at origin: NSPoint) {
        palette = ChatPalette.current()
        win = ChatPanelWindow(contentRect: NSRect(origin: origin, size: NSSize(width: W, height: H)), styleMask: [.borderless], backing: .buffered, defer: false)
        win.onEsc = { [weak self] in self?.close() }
        win.isOpaque = false; win.backgroundColor = .clear; win.hasShadow = true
        win.level = .statusBar
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.isReleasedWhenClosed = false
        win.hidesOnDeactivate = false

        root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        root.wantsLayer = true
        root.layer?.cornerRadius = palette.radius
        root.layer?.masksToBounds = true
        root.layer?.backgroundColor = palette.bg.cgColor
        root.layer?.borderWidth = 0.5
        root.layer?.borderColor = palette.line.cgColor
        if let m = palette.material {
            let e = NSVisualEffectView(frame: root.bounds)
            e.material = m; e.blendingMode = .behindWindow; e.state = .active
            root.addSubview(e)
            effect = e
            // 在毛玻璃上叠一层底色，保证文字对比度（否则壁纸透过来发灰）
            let tint = NSView(frame: root.bounds)
            tint.wantsLayer = true
            tint.layer?.backgroundColor = palette.bg.withAlphaComponent(0.86).cgColor
            root.addSubview(tint)
        }
        win.contentView = root

        // header
        let header = NSView(frame: NSRect(x: 0, y: H - headerH, width: W, height: headerH))
        header.wantsLayer = true
        header.layer?.backgroundColor = palette.header.cgColor
        root.addSubview(header)
        headerAvatar.frame = NSRect(x: 16, y: 14, width: 36, height: 36)
        headerAvatar.wantsLayer = true
        headerAvatar.layer?.cornerRadius = 6
        headerAvatar.layer?.masksToBounds = true
        headerAvatar.imageScaling = .scaleAxesIndependently
        headerAvatar.image = avatarImage(agent)
        header.addSubview(headerAvatar)
        titleLabel.frame = NSRect(x: 62, y: 33, width: W - 110, height: 20)
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        titleLabel.textColor = palette.text
        titleLabel.stringValue = chatName(agent)
        header.addSubview(titleLabel)
        busyDot.frame = NSRect(x: 62, y: 17, width: 7, height: 7)
        busyDot.wantsLayer = true
        busyDot.layer?.cornerRadius = 3.5
        busyDot.layer?.backgroundColor = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.2, alpha: 1).cgColor
        busyDot.isHidden = true
        header.addSubview(busyDot)
        statusLabel.frame = NSRect(x: 62, y: 12, width: W - 80, height: 16)
        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = palette.sub
        header.addSubview(statusLabel)
        let close = NSButton(title: "", target: self, action: #selector(closeAction))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("close"))
        close.contentTintColor = palette.sub
        close.frame = NSRect(x: W - 38, y: headerH - 38, width: 24, height: 24)
        header.addSubview(close)
        let hline = NSView(frame: NSRect(x: 0, y: 0, width: W, height: 0.5))
        hline.wantsLayer = true; hline.layer?.backgroundColor = palette.line.cgColor
        header.addSubview(hline)

        // chips
        chipScroll.frame = NSRect(x: 0, y: H - headerH - chipH, width: W, height: chipH)
        chipScroll.hasHorizontalScroller = false
        chipScroll.hasVerticalScroller = false
        chipScroll.drawsBackground = false
        chipScroll.borderType = .noBorder
        chipScroll.horizontalScrollElasticity = .allowed
        chipScroll.documentView = chipBar
        chipBar.frame = NSRect(x: 0, y: 0, width: W, height: chipH)
        root.addSubview(chipScroll)

        // body
        let bodyH = H - headerH - chipH
        scroll.frame = NSRect(x: 0, y: 0, width: W, height: bodyH)
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        doc.frame = NSRect(x: 0, y: 0, width: W, height: bodyH)
        scroll.documentView = doc
        root.addSubview(scroll)
        emptyLabel.frame = NSRect(x: 0, y: bodyH / 2 - 10, width: W, height: 20)
        emptyLabel.alignment = .center
        emptyLabel.textColor = palette.sub
        emptyLabel.font = NSFont.systemFont(ofSize: 12)
        emptyLabel.isHidden = true
        root.addSubview(emptyLabel)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        updateStatus()
        rebuildChips()
    }

    func avatarImage(_ a: String) -> NSImage? {
        if let i = avatars[a] { return i }
        let p = DIR + "/avatars/" + a + ".png"
        if let img = NSImage(contentsOfFile: p) { avatars[a] = img; return img }
        // 没有头像：用名字首字生成圆形占位
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 144, pixelsHigh: 144, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 72, height: 72)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let r = NSRect(x: 0, y: 0, width: 72, height: 72)
        (agentColor(a)).setFill()
        NSBezierPath(ovalIn: r).fill()
        let t = String(chatName(a).prefix(1))
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 32, weight: .semibold), .foregroundColor: NSColor.white]
        let str = NSAttributedString(string: t, attributes: attrs)
        let sz = str.size()
        str.draw(at: NSPoint(x: (r.width - sz.width) / 2, y: (r.height - sz.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: NSSize(width: 72, height: 72))
        img.addRepresentation(rep)
        avatars[a] = img
        return img
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
        loadLatest(initial: true)
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.loadLatest(initial: false)
            self?.updateStatus()
        }
    }

    @objc func closeAction() { close() }
    func close() {
        timer?.invalidate(); timer = nil
        win?.orderOut(nil)
        onClose?()
    }

    func updateStatus() {
        let g = statusProvider?() ?? Agent()
        var parts: [String] = []
        parts.append(g.online ? L("online") : L("offline"))
        if !g.lastSeen.isEmpty { parts.append(L("lastActive") + " " + String(g.lastSeen.dropFirst(11).prefix(5))) }
        if g.busy { parts.append(L("busy")) }
        if g.unread > 0 { parts.append(L("unread") + " \(g.unread)") }
        statusLabel.stringValue = parts.joined(separator: " · ")
        busyDot.isHidden = !g.busy
        statusLabel.frame.origin.x = g.busy ? 74 : 62
        if g.busy && busyDot.layer?.animation(forKey: "pulse") == nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.25; a.duration = 0.9; a.autoreverses = true; a.repeatCount = .infinity
            busyDot.layer?.add(a, forKey: "pulse")
        }
        if !g.busy { busyDot.layer?.removeAnimation(forKey: "pulse") }
        headerAvatar.image = avatarImage(agent)
    }

    // ---------- data ----------
    func fetch(limit: Int, before: Int?, done: @escaping ([ChatMsg]?) -> Void) {
        var url = base + "/api/feed?a=" + agent + "&limit=\(limit)"
        if let b = filter { url += "&b=" + b }
        if let bf = before { url += "&before=\(bf)" }
        guard let u = URL(string: url) else { done(nil); return }
        var req = URLRequest(url: u); req.timeoutInterval = 6
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            guard let data = data, let r = resp as? HTTPURLResponse, r.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let feed = obj["feed"] as? [[String: Any]] else { DispatchQueue.main.async { done(nil) }; return }
            var out: [ChatMsg] = []
            for m in feed {
                guard let id = m["id"] as? Int else { continue }
                out.append(ChatMsg(id: id, ts: m["ts"] as? String ?? "", from: m["from"] as? String ?? "", to: m["to"] as? String ?? "",
                                   thread: m["thread"] as? String ?? "", text: m["text"] as? String ?? ""))
            }
            out.sort { $0.id < $1.id }
            DispatchQueue.main.async { done(out) }
        }.resume()
    }

    func loadLatest(initial: Bool) {
        fetch(limit: 50, before: nil) { [weak self] got in
            guard let self = self, let got = got else { return }
            if initial {
                self.messages = got
                self.hasMore = got.count >= 50
                self.rebuildChips()
                self.render(scrollToBottom: true, keepTop: false)
                return
            }
            let known = Set(self.messages.map { $0.id })
            let fresh = got.filter { !known.contains($0.id) }
            if fresh.isEmpty { return }
            let nearBottom = self.isNearBottom()
            self.messages.append(contentsOf: fresh)
            self.messages.sort { $0.id < $1.id }
            self.rebuildChips()
            self.render(scrollToBottom: nearBottom, keepTop: false)
        }
    }

    @objc func scrolled() {
        if scroll.contentView.bounds.origin.y < 40 && hasMore && !loadingOlder && !messages.isEmpty {
            loadOlder()
        }
    }

    func loadOlder() {
        guard let first = messages.first else { return }
        loadingOlder = true
        fetch(limit: 50, before: first.id) { [weak self] got in
            guard let self = self else { return }
            self.loadingOlder = false
            guard let got = got else { return }
            if got.count < 50 { self.hasMore = false }
            let known = Set(self.messages.map { $0.id })
            let older = got.filter { !known.contains($0.id) }
            if older.isEmpty { self.hasMore = false; return }
            let oldHeight = self.doc.frame.height
            let oldY = self.scroll.contentView.bounds.origin.y
            self.messages.insert(contentsOf: older, at: 0)
            self.messages.sort { $0.id < $1.id }
            self.render(scrollToBottom: false, keepTop: false)
            let delta = self.doc.frame.height - oldHeight
            self.scroll.contentView.scroll(to: NSPoint(x: 0, y: oldY + delta))
            self.scroll.reflectScrolledClipView(self.scroll.contentView)
        }
    }

    func isNearBottom() -> Bool {
        let visible = scroll.contentView.bounds
        return doc.frame.height - visible.maxY < 60
    }

    // ---------- chips ----------
    func counterparts() -> [String] {
        var set: [String] = []
        for m in messages {
            let other = m.from == agent ? m.to : m.from
            if other != agent && !set.contains(other) { set.append(other) }
        }
        return set
    }
    func rebuildChips() {
        chipBar.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 12
        var rowY: CGFloat = 7
        let items: [(String, String?)] = [(L("all"), nil)] + counterparts().map { (chatName($0), $0) }
        for (title, key) in items {
            let b = ChipButton(title: title, target: self, action: #selector(chipTapped(_:)))
            b.key = key ?? ""
            b.isBordered = false
            b.wantsLayer = true
            let on = (key == filter)
            b.font = NSFont.systemFont(ofSize: 11, weight: on ? .semibold : .regular)
            let w = CGFloat(title.count) * 12 + 20
            if x + w > W - 12 { x = 12; rowY += 26 }
            b.frame = NSRect(x: x, y: rowY, width: w, height: 22)
            b.layer?.cornerRadius = 11
            b.layer?.backgroundColor = (on ? palette.chipOn : palette.chip).cgColor
            b.contentTintColor = on ? palette.chipOnText : palette.text
            b.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: on ? palette.chipOnText : palette.text, .font: b.font!])
            chipBar.addSubview(b)
            x += w + 6
        }
        let area = rowY + 22 + 7
        chipBar.frame = NSRect(x: 0, y: 0, width: W, height: area)
        chipScroll.frame = NSRect(x: 0, y: H - headerH - area, width: W, height: area)
        scroll.frame = NSRect(x: 0, y: 0, width: W, height: H - headerH - area)
    }
    @objc func chipTapped(_ sender: ChipButton) {
        filter = sender.key.isEmpty ? nil : sender.key
        messages = []
        hasMore = true
        rebuildChips()
        loadLatest(initial: true)
    }

    // ---------- render ----------
    func render(scrollToBottom: Bool, keepTop: Bool) {
        doc.subviews.forEach { $0.removeFromSuperview() }
        let list = messages
        emptyLabel.isHidden = !list.isEmpty
        let pad: CGFloat = 14
        let avatarS: CGFloat = 36
        let gap: CGFloat = 8
        let tail: CGFloat = 6
        let insetX: CGFloat = 12, insetY: CGFloat = 9
        let maxBubble = floor(W * 0.70)
        let maxText = maxBubble - insetX * 2 - tail
        var y: CGFloat = 14
        var lastDate: Date? = nil
        let font = NSFont.systemFont(ofSize: 14)
        for m in list {
            let d = parseISO(m.ts)
            if lastDate == nil || (d != nil && d!.timeIntervalSince(lastDate!) > 300) {
                // 居中的灰色时间分隔
                let str = wechatTime(m.ts)
                let t = NSTextField(labelWithString: str)
                t.font = NSFont.systemFont(ofSize: 11)
                t.textColor = palette.timeText
                t.alignment = .center
                let tw = ceil((str as NSString).size(withAttributes: [.font: t.font!]).width) + 14
                let pill = NSView(frame: NSRect(x: (W - tw) / 2, y: y, width: tw, height: 18))
                pill.wantsLayer = true
                pill.layer?.cornerRadius = 4
                pill.layer?.backgroundColor = palette.timeBg.cgColor
                t.frame = NSRect(x: 0, y: 1.5, width: tw, height: 15)
                pill.addSubview(t)
                doc.addSubview(pill)
                y += 30
            }
            if let d = d { lastDate = d }
            let outgoing = m.from == agent
            var nameH: CGFloat = 0
            if !outgoing {
                let n = NSTextField(labelWithString: chatName(m.from) + (m.to != agent ? " → " + chatName(m.to) : ""))
                n.font = NSFont.systemFont(ofSize: 11)
                n.textColor = palette.sub
                n.frame = NSRect(x: pad + avatarS + gap + tail + 2, y: y, width: 260, height: 14)
                doc.addSubview(n)
                nameH = 17
            } else if m.to != agent {
                let n = NSTextField(labelWithString: L("sentTo") + " " + chatName(m.to))
                n.font = NSFont.systemFont(ofSize: 11)
                n.textColor = palette.sub
                n.alignment = .right
                n.frame = NSRect(x: W - pad - avatarS - gap - tail - 262, y: y, width: 260, height: 14)
                doc.addSubview(n)
                nameH = 17
            }
            y += nameH

            let para = NSMutableParagraphStyle()
            para.lineSpacing = 4
            para.paragraphSpacing = 6
            para.lineBreakMode = .byWordWrapping
            let text = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let attr = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: outgoing ? palette.outText : palette.inText, .paragraphStyle: para])
            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: maxText, height: 20))
            tv.isEditable = false
            tv.isSelectable = true
            tv.drawsBackground = false
            tv.textContainerInset = .zero
            tv.textContainer?.lineFragmentPadding = 0
            tv.textContainer?.containerSize = NSSize(width: maxText, height: .greatestFiniteMagnitude)
            tv.textContainer?.widthTracksTextView = false
            tv.textStorage?.setAttributedString(attr)
            tv.layoutManager?.ensureLayout(for: tv.textContainer!)
            let used = tv.layoutManager?.usedRect(for: tv.textContainer!) ?? .zero
            // 单行时按实际文字宽度收缩；多行时用排版宽度
            let bounds = attr.boundingRect(with: NSSize(width: maxText, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading])
            let tw = min(maxText, ceil(max(used.width, min(bounds.width, maxText))) + 2)
            let th = ceil(max(used.height, bounds.height)) + 1
            let bw = tw + insetX * 2 + tail
            let bh = max(th + insetY * 2, avatarS)
            let bx = outgoing ? W - pad - avatarS - gap - bw : pad + avatarS + gap
            let bubble = BubbleView(frame: NSRect(x: bx, y: y, width: bw, height: bh))
            bubble.fill = outgoing ? palette.outBubble : palette.inBubble
            bubble.outgoing = outgoing
            bubble.radius = dockTheme == .nothing ? 3 : 6
            bubble.tail = tail
            bubble.stroke = outgoing ? nil : palette.bubbleLine
            let textY = (bh - th) / 2
            tv.frame = NSRect(x: outgoing ? insetX : insetX + tail, y: textY, width: tw, height: th)
            bubble.addSubview(tv)
            doc.addSubview(bubble)

            let av = AvatarTile(frame: NSRect(x: outgoing ? W - pad - avatarS : pad, y: y, width: avatarS, height: avatarS))
            av.image = avatarImage(m.from)
            doc.addSubview(av)

            y += bh + 3
            if !m.thread.isEmpty {
                let tag = NSTextField(labelWithString: "#" + m.thread)
                tag.font = NSFont.systemFont(ofSize: 10)
                tag.textColor = palette.sub.withAlphaComponent(0.85)
                tag.alignment = outgoing ? .right : .left
                tag.lineBreakMode = .byTruncatingMiddle
                let tx = outgoing ? bx - 80 : bx + tail + 4
                tag.frame = NSRect(x: tx, y: y, width: bw + 76, height: 13)
                doc.addSubview(tag)
                y += 15
            }
            y += 12
        }
        let bodyH = scroll.frame.height
        doc.frame = NSRect(x: 0, y: 0, width: W, height: max(y, bodyH))
        if scrollToBottom {
            doc.scroll(NSPoint(x: 0, y: doc.frame.height))
        }
    }
}

// 聊天气泡旁的头像：自己绘制圆角方图（NSImageView 在翻转视图里不显示）
final class AvatarTile: NSView {
    var image: NSImage?
    override func draw(_ dirty: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        if let img = image {
            img.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
        } else {
            NSColor(calibratedWhite: 0.8, alpha: 1).setFill()
            bounds.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// 微信式气泡：圆角矩形 + 靠头像一侧的小尾巴
final class BubbleView: NSView {
    var fill = NSColor.white
    var stroke: NSColor? = nil
    var outgoing = false
    var radius: CGFloat = 6
    var tail: CGFloat = 6
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        let body = outgoing ? NSRect(x: 0, y: 0, width: bounds.width - tail, height: bounds.height)
                            : NSRect(x: tail, y: 0, width: bounds.width - tail, height: bounds.height)
        let p = NSBezierPath(roundedRect: body.insetBy(dx: 0.25, dy: 0.25), xRadius: radius, yRadius: radius)
        let ty: CGFloat = min(18, bounds.height / 2)   // 尾巴对准头像中部
        let t = NSBezierPath()
        if outgoing {
            t.move(to: NSPoint(x: body.maxX - 1, y: ty - 6))
            t.line(to: NSPoint(x: bounds.maxX, y: ty))
            t.line(to: NSPoint(x: body.maxX - 1, y: ty + 6))
        } else {
            t.move(to: NSPoint(x: body.minX + 1, y: ty - 6))
            t.line(to: NSPoint(x: 0, y: ty))
            t.line(to: NSPoint(x: body.minX + 1, y: ty + 6))
        }
        t.close()
        fill.setFill()
        p.fill(); t.fill()
        if let st = stroke {
            st.setStroke(); p.lineWidth = 0.5; p.stroke()
        }
    }
}

final class App: NSObject, NSApplicationDelegate {

    var panel: DockPanel!
    var view: DockView!
    var classicView: ClassicDockView!
    var themeContainer: NSView!
    var shownClassic: Bool? = nil
    var info: NSPanel?
    var statusItem: NSStatusItem!
    var menuBadgeOn = false
    var pollTimer: Timer?
    var animTimer: Timer?
    var lifeTimer: Timer?
    var lifeInterval: TimeInterval = 0
    var lastSeenId = 0
    var queue: [Msg] = []
    var known: [Int: Msg] = [:]
    var token: String { BarConfig.shared.token }
    var goodBase: String? = nil
    var placement = DockPlacement(edge: .right, center: .zero, screenID: "")
    var dragStartCenter = NSPoint.zero
    var defaults: UserDefaults = .standard
    var bases: [String] { [BarConfig.shared.hubURL] }

    func applicationDidFinishLaunching(_ n: Notification) {
        setupPanel()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.title = ""
        statusItem.button?.image = smartBarMenuIcon(badge: false)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.toolTip = "Smart Bar"
        statusItem.menu = buildMenu(header: true)

        BarConfig.shared.reload()
        loadLangOverride(defaults: defaults)
        loadAppearance()
        reposition()
        poll()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in BarConfig.shared.reload(); self?.poll(); self?.reloadAppearanceIfChanged() }
        pollTimer?.tolerance = 0.5
        loadCachedAvatars()
        updateLifeTimer()
    }

    // ---------- avatars ----------
    let avatarDir = DIR + "/avatars"
    var avatarLoadedV: [String: Int] = [:]
    var avatarFetching: Set<String> = []
    func loadCachedAvatars() {
        try? FileManager.default.createDirectory(atPath: avatarDir, withIntermediateDirectories: true)
        for a in AGENTS {
            let p = avatarDir + "/" + a + ".png"
            if let img = NSImage(contentsOfFile: p) {
                view.avatars[a] = img
                let v = (try? FileManager.default.attributesOfItem(atPath: avatarDir + "/" + a + ".v")) != nil ? Int(readFile(avatarDir + "/" + a + ".v")) ?? -1 : -1
                avatarLoadedV[a] = v
            }
        }
    }
    func syncAvatars(_ agents: [String: [String: Any]], base: String) {
        for a in AGENTS {
            guard let v = agents[a] else { continue }
            let has = v["avatar"] as? Bool ?? false
            let ver = v["avatar_v"] as? Int ?? 0
            if !has {
                if view.avatars[a] != nil { view.avatars[a] = nil; view.needsDisplay = true }
                continue
            }
            if view.avatars[a] != nil && avatarLoadedV[a] == ver { continue }
            if avatarFetching.contains(a) { continue }
            avatarFetching.insert(a)
            guard let url = URL(string: base + "/avatar/" + a) else { avatarFetching.remove(a); continue }
            var req = URLRequest(url: url); req.timeoutInterval = 8
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            URLSession.shared.dataTask(with: req) { data, resp, err in
                DispatchQueue.main.async {
                    self.avatarFetching.remove(a)
                    guard let data = data, let r = resp as? HTTPURLResponse, r.statusCode == 200, let img = NSImage(data: data) else { return }
                    try? data.write(to: URL(fileURLWithPath: self.avatarDir + "/" + a + ".png"))
                    try? String(ver).write(toFile: self.avatarDir + "/" + a + ".v", atomically: true, encoding: .utf8)
                    self.avatarLoadedV[a] = ver
                    self.view.avatars[a] = img
                    self.view.needsDisplay = true
                }
            }.resume()
        }
    }
    // 动画节拍：有火箭动画时由 animTimer 以 60fps 重绘；否则忙碌 30fps，全空闲 12fps 呼吸
    func updateLifeTimer() {
        lifeTimer?.invalidate(); lifeTimer = nil
        syncClassicView(redraw: false)
        if dockTheme == .classic {
            classicView.syncAvatarLayers()
        } else {
            view.syncAvatarLayers()
        }
    }

    func syncClassicView(redraw: Bool = true) {
        guard view != nil, panel != nil, themeContainer != nil else { return }
        let isClassic = dockTheme == .classic
        let changed = shownClassic != isClassic
        if isClassic {
            if classicView == nil {
                classicView = ClassicDockView(frame: NSRect(origin: .zero, size: panel.frame.size))
                classicView.onClick = view.onClick
                classicView.onDragStart = view.onDragStart
                classicView.onDrag = view.onDrag
                classicView.onDragEnd = view.onDragEnd
                classicView.onRightClick = view.onRightClick
            }
            if changed {
                view.setIslandExpanded(false)
                panel.contentView = classicView
                if let l = view.layer { stopBarAnimations(l) }
                classicView.layerState.removeAll()
            }
            let c = classicView!
            let f = NSRect(origin: .zero, size: panel.frame.size)
            if c.frame != f { c.frame = f }
            c.agents = view.agents
            c.edge = view.edge
            c.reachable = view.reachable
            c.animating = view.animating
            c.animStart = view.animStart
            c.animFrom = view.animFrom
            c.animTo = view.animTo
            c.animRead = view.animRead
            c.avatars = view.avatars
            if redraw || changed { c.needsDisplay = true }
        } else if changed {
            if let c = classicView {
                c.layer?.removeAllAnimations()
                for l in Array(c.avatarLayers.values) { stopBarAnimations(l) }
                for l in Array(c.glyphLayers.values) { stopBarAnimations(l) }
                for l in Array(c.fxLayers.values) { stopBarAnimations(l) }
                c.layerState.removeAll()
            }
            if changed && shownClassic != nil {
                panel.contentView = themeContainer
                themeContainer.frame = NSRect(origin: .zero, size: panel.frame.size)
                view.frame = themeContainer.bounds
                view.removeFromSuperview()
                themeContainer.addSubview(view)
                view.layerState.removeAll()
                view.fxKey = ""
            }
        }
        if changed {
            shownClassic = isClassic
            if !isClassic { view.needsDisplay = true }
        }
    }

    func setupPanel() {
        panel = DockPanel(contentRect: NSRect(x: 0, y: 0, width: WIN_SIZE, height: WIN_SIZE), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        // Dynamic Island 悬停放大：全局鼠标移动也能收到（面板不激活时 tracking area 可能不回调）
        NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in self?.view.updateIslandHoverFromMouse() }
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] e in self?.view.updateIslandHoverFromMouse(); return e }
        view = DockView(frame: NSRect(x: 0, y: 0, width: WIN_SIZE, height: WIN_SIZE))
        view.onClick = { [weak self] a in self?.showInfo(a) }
        view.onDragStart = { [weak self] in
            guard let self = self else { return }
            self.closeInfo()
            self.dragStartCenter = self.placement.center
        }
        view.onDrag = { [weak self] d in
            guard let self = self else { return }
            self.moveCenter(NSPoint(x: self.dragStartCenter.x + d.dx, y: self.dragStartCenter.y + d.dy))
        }
        view.onDragEnd = { [weak self] mouse in self?.finishDrag(mouse: mouse) }
        view.onRightClick = { [weak self] e in self?.showContextMenu(e) }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: WIN_SIZE, height: WIN_SIZE))
        container.autoresizesSubviews = false
        container.addSubview(view)
        themeContainer = container
        panel.contentView = container
        loadAppearance()
        view.onInvalidate = { [weak self] in self?.syncClassicView(redraw: true) }
        reposition()
        syncClassicView()
        panel.orderFrontRegardless()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.reposition() }

    }

    func moveCenter(_ c: NSPoint) {
        placement.center = c
        let l = windowLayout(placement.edge)
        let f = NSRect(x: c.x - l.center.x, y: c.y - l.center.y, width: l.size.width, height: l.size.height)
        if panel.frame.size != f.size {
            panel.setFrame(f, display: false)
            view.frame = NSRect(origin: .zero, size: f.size)
            classicView?.frame = NSRect(origin: .zero, size: f.size)
            panel.contentView?.frame = NSRect(origin: .zero, size: f.size)
        } else {
            panel.setFrameOrigin(f.origin)
        }
    }

    var capsuleOnScreen: NSRect {
        let s = capsuleSize(placement.edge)
        return NSRect(x: placement.center.x - s.width / 2, y: placement.center.y - s.height / 2, width: s.width, height: s.height)
    }

    func applyPlacement(_ p: DockPlacement) {
        placement = p
        view.edge = p.edge
        moveCenter(p.center)
        view.needsDisplay = true
    }

    func finishDrag(mouse: NSPoint) {
        let screens = currentScreens()
        guard !screens.isEmpty else { return }
        let p = snapDock(capsule: capsuleOnScreen, mouse: mouse, screens: screens)
        applyPlacement(p)
        savePlacement(p, screens: screens, defaults: defaults)
    }

    func reposition() {
        let screens = currentScreens()
        guard !screens.isEmpty else { return }
        applyPlacement(loadPlacement(screens: screens, defaults: defaults))
    }

    // ---------- polling ----------
    func poll() {
        let list = goodBase != nil ? [goodBase!] + bases.filter { $0 != goodBase! } : bases
        tryBases(list, 0)
    }
    func tryBases(_ list: [String], _ i: Int) {
        if i >= list.count { DispatchQueue.main.async { if self.view.reachable { self.view.reachable = false; self.view.needsDisplay = true } }; return }
        guard let url = URL(string: list[i] + "/status") else { tryBases(list, i + 1); return }
        var req = URLRequest(url: url); req.timeoutInterval = 4
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: req) { data, resp, err in
            guard let data = data, let r = resp as? HTTPURLResponse, r.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { self.tryBases(list, i + 1); return }
            if let pu = obj["public_url"] as? String, !pu.isEmpty, pu != readFile(DIR + "/public_url") { try? pu.write(toFile: DIR + "/public_url", atomically: true, encoding: .utf8) }
            DispatchQueue.main.async { self.goodBase = list[i]; self.apply(obj) }
        }.resume()
    }
    func apply(_ obj: [String: Any]) {
        let before = view.agents
        let wasReachable = view.reachable
        view.reachable = true
        if let a = obj["agents"] as? [String: [String: Any]] {
            for (k, v) in a {
                var g = Agent()
                g.online = v["online"] as? Bool ?? false
                g.busy = v["busy"] as? Bool ?? false
                g.avatar = v["avatar"] as? Bool ?? false
                g.avatarV = v["avatar_v"] as? Int ?? 0
                g.unread = v["unread"] as? Int ?? 0
                g.queued = v["queued"] as? Int ?? 0
                g.sent = v["sent_today"] as? Int ?? 0
                g.recv = v["recv_today"] as? Int ?? 0
                g.wakes = v["wakes_today"] as? Int
                g.cap = v["wake_cap"] as? Int
                g.lastMsg = v["last_msg"] as? String ?? ""
                g.lastSeen = v["last_seen"] as? String ?? ""
                view.agents[k] = g
            }
        }
        if let recent = obj["recent"] as? [[String: Any]] {
            var msgs: [Msg] = []
            for r in recent {
                guard let id = r["id"] as? Int else { continue }
                let m = Msg(id: id, from: r["sender"] as? String ?? "", to: r["recipient"] as? String ?? "", read: (r["read"] as? Int ?? 0) == 1)
                msgs.append(m)
            }
            msgs.sort { $0.id < $1.id }
            if lastSeenId == 0 { lastSeenId = msgs.last?.id ?? 0 }
            for m in msgs {
                if m.id > lastSeenId { queue.append(m); lastSeenId = m.id }
                else if let old = known[m.id], !old.read && m.read, view.animating, view.animFrom == m.from { view.animRead = true }
                known[m.id] = m
            }
            // update read state of currently animating message
            if view.animating, let cur = animMsgId, let k = known[cur], k.read { view.animRead = true }
            startNextIfIdle()
        }
        if before != view.agents || !wasReachable { view.needsDisplay = true }
        let unreadAny = AGENTS.contains { (view.agents[$0]?.unread ?? 0) > 0 }
        if unreadAny != menuBadgeOn {
            menuBadgeOn = unreadAny
            statusItem.button?.image = smartBarMenuIcon(badge: unreadAny)
        }
        if let a = obj["agents"] as? [String: [String: Any]] { syncAvatars(a, base: goodBase ?? bases[0]) }
        updateLifeTimer()
        refreshInfo()
    }

    var animMsgId: Int? = nil
    func startNextIfIdle() {
        guard !view.animating, !queue.isEmpty else { return }
        let m = queue.removeFirst()
        animMsgId = m.id
        view.animFrom = m.from; view.animTo = m.to
        view.animRead = m.read
        view.animStart = Date(); view.animating = true
        if animTimer == nil {
            animTimer = Timer.scheduledTimer(withTimeInterval: 1.0/60, repeats: true) { [weak self] _ in self?.stepAnim() }
        }
    }
    func stepAnim() {
        if view.animating && Date().timeIntervalSince(view.animStart) >= view.animDur {
            view.animating = false
            animMsgId = nil
            startNextIfIdle()
        }
        if !view.animating && queue.isEmpty {
            animTimer?.invalidate(); animTimer = nil
        }
        view.needsDisplay = true
    }

    // ---------- click panel ----------
    var infoAgent: String? = nil
    var infoText: NSTextField?
    var chat: ChatPanelController?
    var chatMonitors: [Any] = []
    func showInfo(_ a: String) {
        showChat(a)
    }
    func showChat(_ a: String) {
        if chat?.agent == a { closeInfo(); return }
        closeInfo()
        infoAgent = a
        let c = ChatPanelController(agent: a, base: goodBase ?? bases[0], token: token)
        let w = c.W, h = c.H
        let r = panel.frame
        let capsule = capsuleOnScreen
        let ic = view.iconCenter(a)
        let icon = NSPoint(x: r.minX + ic.x, y: r.minY + ic.y)
        var o = NSPoint.zero
        switch placement.edge {
        case .left: o = NSPoint(x: capsule.maxX + 10, y: icon.y - h / 2)
        case .right, .floating: o = NSPoint(x: capsule.minX - w - 10, y: icon.y - h / 2)
        case .top: o = NSPoint(x: icon.x - w / 2, y: capsule.minY - h - 10)
        case .bottom: o = NSPoint(x: icon.x - w / 2, y: capsule.maxY + 10)
        }
        let screens = currentScreens()
        if let s = screens.first(where: { $0.id == placement.screenID }) ?? screens.first {
            let v = s.visible
            if placement.edge == .floating && o.x < v.minX { o.x = capsule.maxX + 10 }
            o.x = clamp(o.x, v.minX + 4, v.maxX - w - 4)
            o.y = clamp(o.y, v.minY + 4, v.maxY - h - 4)
        }
        c.statusProvider = { [weak self] in self?.view.agents[a] ?? Agent() }
        c.build(at: o)
        chat = c
        c.show()
        installChatMonitors()
    }
    func installChatMonitors() {
        removeChatMonitors()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.closeInfo() }) { chatMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            guard let self = self, let c = self.chat else { return e }
            if e.window === c.win || e.window === self.panel { return e }
            self.closeInfo()
            return e
        }) { chatMonitors.append(l) }
        if let k = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53, self?.chat != nil { self?.closeInfo(); return nil }
            return e
        }) { chatMonitors.append(k) }
        if let gk = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.keyCode == 53 { self?.closeInfo() }
        }) { chatMonitors.append(gk) }
    }
    func removeChatMonitors() {
        for m in chatMonitors { NSEvent.removeMonitor(m) }
        chatMonitors = []
    }
    func showInfoOld(_ a: String) {
        if infoAgent == a { closeInfo(); return }
        closeInfo()
        infoAgent = a
        let w: CGFloat = 250, h: CGFloat = 150
        let r = panel.frame
        let capsule = capsuleOnScreen
        let ic = view.iconCenter(a)
        let icon = NSPoint(x: r.minX + ic.x, y: r.minY + ic.y)
        var o = NSPoint.zero
        switch placement.edge {
        case .left: o = NSPoint(x: capsule.maxX + 10, y: icon.y - h / 2)
        case .right, .floating: o = NSPoint(x: capsule.minX - w - 10, y: icon.y - h / 2)
        case .top: o = NSPoint(x: icon.x - w / 2, y: capsule.minY - h - 10)
        case .bottom: o = NSPoint(x: icon.x - w / 2, y: capsule.maxY + 10)
        }
        let screens = currentScreens()
        if let s = screens.first(where: { $0.id == placement.screenID }) ?? screens.first {
            let v = s.visible
            if placement.edge == .floating && o.x < v.minX { o.x = capsule.maxX + 10 }
            o.x = clamp(o.x, v.minX + 4, v.maxX - w - 4)
            o.y = clamp(o.y, v.minY + 4, v.maxY - h - 4)
        }
        let ip = NSPanel(contentRect: NSRect(origin: o, size: NSSize(width: w, height: h)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ip.isOpaque = false; ip.backgroundColor = .clear; ip.hasShadow = true
        ip.level = .statusBar
        ip.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let bg = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(calibratedWhite: 0.05, alpha: 0.96).cgColor
        bg.layer?.cornerRadius = 14
        let tf = NSTextField(wrappingLabelWithString: "")
        tf.frame = NSRect(x: 14, y: 44, width: w - 28, height: h - 56)
        tf.textColor = .white
        tf.font = NSFont.systemFont(ofSize: 12)
        bg.addSubview(tf)
        infoText = tf
        let b1 = NSButton(title: L("dashboard"), target: self, action: #selector(openDash))
        b1.bezelStyle = .rounded; b1.frame = NSRect(x: 10, y: 8, width: 100, height: 28)
        let b2 = NSButton(title: L("close"), target: self, action: #selector(closeInfoAction))
        b2.bezelStyle = .rounded; b2.frame = NSRect(x: w - 90, y: 8, width: 76, height: 28)
        bg.addSubview(b1); bg.addSubview(b2)
        ip.contentView = bg
        ip.orderFrontRegardless()
        info = ip
        refreshInfo()
    }
    func refreshInfo() {
        chat?.updateStatus()
        guard let a = infoAgent, let tf = infoText else { return }
        let g = view.agents[a] ?? Agent()
        var s = "\(displayName(a))  \(g.online ? L("online") : L("offline"))"
        if !g.lastSeen.isEmpty { s += "\n" + L("lastActive") + " \(g.lastSeen.dropFirst(11).prefix(8))" }
        s += "\n" + L("unread") + " \(g.unread)"
        s += "\n\(g.sent) / \(g.recv)"
        s += "\n" + (g.lastMsg.isEmpty ? L("emptyChat") : String(g.lastMsg.prefix(60)))
        tf.stringValue = s
    }
    func closeInfo() {
        if let c = chat { chat = nil; c.close() }
        removeChatMonitors()
        info?.orderOut(nil); info = nil; infoAgent = nil; infoText = nil
    }
    @objc func closeInfoAction() { closeInfo() }


    // ---------- Smart Bar 外观：主题 / 尺寸 / 显示名字 ----------
    var appliedAppearance = ""
    func appearanceSignature() -> String { "\(dockTheme.rawValue)|\(dockSize.rawValue)|\(showNames)" }
    func loadAppearance() {
        defaults.synchronize()
        dockTheme = DockTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .classic
        dockSize = DockSize(rawValue: defaults.string(forKey: "size") ?? "") ?? .medium
        showNames = defaults.object(forKey: "showNames") == nil ? true : defaults.bool(forKey: "showNames")
        appliedAppearance = appearanceSignature()
    }
    func reloadAppearanceIfChanged() {
        let before = appliedAppearance
        let t = dockTheme, z = dockSize, n = showNames
        loadAppearance()
        if appliedAppearance != before {
            _ = (t, z, n)
            appearanceChanged()
        }
    }
    func appearanceChanged() {
        view.layerState.removeAll()
        view.fxKey = ""
        classicView?.layerState.removeAll()
        reposition()
        syncClassicView()
        view.needsDisplay = true
        panel.invalidateShadow()
        statusItem.menu = buildMenu(header: true)
    }
    func buildMenu(header: Bool) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if header {
            let h = NSMenuItem(title: "Smart Bar", action: nil, keyEquivalent: "")
            h.isEnabled = false
            menu.addItem(h)
            menu.addItem(.separator())
        }
        let themeItem = NSMenuItem(title: L("theme"), action: nil, keyEquivalent: "")
        let themeMenu = NSMenu()
        for t in DockTheme.allCases {
            let it = NSMenuItem(title: t.title, action: #selector(pickTheme(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = t.rawValue
            it.state = t == dockTheme ? .on : .off
            themeMenu.addItem(it)
        }
        themeItem.submenu = themeMenu
        menu.addItem(themeItem)

        let sizeItem = NSMenuItem(title: L("size"), action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for z in DockSize.allCases {
            let it = NSMenuItem(title: z.title, action: #selector(pickSize(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = z.rawValue
            it.state = z == dockSize ? .on : .off
            sizeMenu.addItem(it)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        let names = NSMenuItem(title: L("showNames"), action: #selector(toggleNames), keyEquivalent: "")
        names.target = self
        names.state = showNames ? .on : .off
        menu.addItem(names)
        menu.addItem(.separator())

        let langItem = NSMenuItem(title: L("language"), action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        for (raw, key) in [("system", "language.system"), ("en", "language.en"), ("zh", "language.zh"), ("fr", "language.fr")] {
            let it = NSMenuItem(title: L(key), action: #selector(pickLang(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = raw
            it.state = langOverride.rawValue == raw ? .on : .off
            langMenu.addItem(it)
        }
        langItem.submenu = langMenu
        menu.addItem(langItem)
        let dash = NSMenuItem(title: L("dashboard"), action: #selector(openDash), keyEquivalent: "")
        dash.target = self
        menu.addItem(dash)
        let about = NSMenuItem(title: L("about"), action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let q = NSMenuItem(title: L("quit"), action: #selector(quit), keyEquivalent: "")
        q.target = self
        menu.addItem(q)
        return menu
    }
    func showContextMenu(_ e: NSEvent) {
        closeInfo()
        let menu = buildMenu(header: true)
        let anchor: NSView = dockTheme == .classic ? classicView : view
        NSMenu.popUpContextMenu(menu, with: e, for: anchor)
    }
    @objc func pickTheme(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let t = DockTheme(rawValue: raw) else { return }
        defaults.set(t.rawValue, forKey: "theme")
        dockTheme = t
        appliedAppearance = appearanceSignature()
        appearanceChanged()
    }
    @objc func pickSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let z = DockSize(rawValue: raw) else { return }
        defaults.set(z.rawValue, forKey: "size")
        dockSize = z
        appliedAppearance = appearanceSignature()
        appearanceChanged()
    }
    @objc func toggleNames() {
        showNames.toggle()
        defaults.set(showNames, forKey: "showNames")
        appliedAppearance = appearanceSignature()
        appearanceChanged()
    }

    @objc func pickLang(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let lang = AppLang(rawValue: raw) else { return }
        defaults.set(lang.rawValue, forKey: "lang")
        langOverride = lang
        appearanceChanged()
        chat = nil
    }
    @objc func showAbout() {
        let a = NSAlert()
        a.messageText = "Smart Bar"
        a.informativeText = L("about.body")
        a.addButton(withTitle: L("ok"))
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    @objc func openDash() {
        let base = goodBase ?? bases[0]
        if let u = URL(string: base + "/?token=" + token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!) { NSWorkspace.shared.open(u) }
    }
    @objc func quit() {
        let p = Process(); p.launchPath = "/bin/launchctl"
        p.arguments = ["bootout", "gui/\(getuid())/com.smartbar.bar"]
        try? p.run(); p.waitUntilExit()
        NSApp.terminate(nil)
    }
}

#if !DOCK_TEST
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#endif
