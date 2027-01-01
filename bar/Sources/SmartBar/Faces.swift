import Cocoa

private var glyphCache: [String: NSImage] = [:]

/// A letter or symbol, centered by its ink, so that every font and script sits exactly in the middle.
func glyphImage(_ text: String, color: NSColor, side: CGFloat) -> NSImage {
    let key = "\(text)|\(color.description)|\(side)"
    if let known = glyphCache[key] { return known }
    func line(_ size: CGFloat) -> CTLine {
        let font = NSFont.systemFont(ofSize: size, weight: .bold)
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
    }
    // Letters keep their natural proportions. Symbols come from many fonts, so they are all brought to one size.
    let isLetter = text.unicodeScalars.allSatisfy { $0.properties.isAlphabetic || $0.properties.numericType != nil }
    let plain = CTLineGetBoundsWithOptions(line(side * 0.5), .useGlyphPathBounds)
    let fit = isLetter ? min(1, side * 0.62 / max(plain.width, 1)) : side * 0.5 / max(plain.width, plain.height, 1)
    let line = line(side * 0.5 * fit)
    let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        ctx.textPosition = CGPoint(x: side / 2 - ink.midX, y: side / 2 - ink.midY)
        CTLineDraw(line, ctx)
        return true
    }
    glyphCache[key] = image
    return image
}

/// The face of a bot as one picture: its own image, or its letter on the same dark disc as on the bar.
func faceImage(_ id: String, side: CGFloat = 72) -> NSImage {
    if let own = AvatarStore.shared.image(id) { return own }
    let glyph = glyphImage(agentGlyph(id), color: agentColor(id), side: side)
    return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
        NSColor(calibratedWhite: 0.13, alpha: 1).setFill()
        rect.fill()
        glyph.draw(in: rect)
        return true
    }
}

/// Draws above the faces. They are layers, and would cover anything that the bar draws itself.
final class OverlayView: NSView {
    var paint: ((CGContext) -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        if let ctx = NSGraphicsContext.current?.cgContext { paint?(ctx) }
    }
    static func make(over view: NSView, paint: @escaping (CGContext) -> Void) -> OverlayView {
        let o = OverlayView(frame: view.bounds)
        o.autoresizingMask = [.width, .height]
        o.paint = paint
        o.wantsLayer = true
        view.addSubview(o)
        o.layer?.zPosition = 10
        return o
    }
}

/// The plus on an empty bar.
func drawPlus(at c: NSPoint, label: NSPoint?) {
    let ring = NSBezierPath(ovalIn: NSRect(x: c.x - 16, y: c.y - 16, width: 32, height: 32))
    ring.lineWidth = 1.2
    ring.setLineDash([3.4, 3], count: 2, phase: 0)
    labelColor().withAlphaComponent(0.55).setStroke()
    ring.stroke()
    let plus = NSBezierPath()
    plus.move(to: NSPoint(x: c.x - 5.5, y: c.y)); plus.line(to: NSPoint(x: c.x + 5.5, y: c.y))
    plus.move(to: NSPoint(x: c.x, y: c.y - 5.5)); plus.line(to: NSPoint(x: c.x, y: c.y + 5.5))
    plus.lineWidth = 2; plus.lineCapStyle = .round
    labelColor().setStroke()
    plus.stroke()
    guard let at = label else { return }
    let text = NSAttributedString(string: L("bots.add"), attributes: [.font: labelFont(10), .foregroundColor: labelColor()])
    let size = text.size()
    text.draw(at: NSPoint(x: at.x - size.width / 2, y: at.y - size.height / 2))
}

func botToolTip(for id: String, _ g: Agent, reachable: Bool) -> String {
    let state = !reachable ? L("hub.off") : !g.online ? L("offline") : g.busy ? L("busy") + (g.detail.isEmpty ? "" : " · " + g.detail) : L("online")
    return displayName(id) + "\n" + state
}

/// Scales a new face up with a little spring, so that a bot is seen to arrive.
func popIn(_ layer: CALayer) {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
    let pop = CASpringAnimation(keyPath: "transform.scale")
    pop.fromValue = 0.01; pop.toValue = 1
    pop.mass = 1; pop.stiffness = 210; pop.damping = 14
    pop.duration = pop.settlingDuration
    layer.add(pop, forKey: "pop")
}
