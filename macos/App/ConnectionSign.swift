// The Connection Symbol choice: the pair of icons that show Connected and Off. One pair uses macOS's own symbols, and
// the others are drawn here, because macOS has no pair that shows a connection joined and apart.
import AppKit

/// How Connected and Off are drawn, in the menu bar, beside the status headline and on the Dock badge. Stored in the
/// display preferences by its raw value, which never changes with the title.
enum ConnectionSign: String, CaseIterable, Identifiable {
    case chainAndPower = "chain-power"
    case chain
    case points
    case pointsInCircle = "points-circle"
    case plug
    case plugInCircle = "plug-circle"

    var id: Self { self }

    var title: String {
        switch self {
        case .chainAndPower: return "Chain and Power"
        case .chain: return "Chain"
        case .points: return "Two Points"
        case .pointsInCircle: return "Two Points in Circle"
        case .plug: return "Plug"
        case .plugInCircle: return "Plug in Circle"
        }
    }

    /// The system symbol of the pair, or nil for a pair drawn by `draw`.
    func symbol(connected: Bool) -> String? {
        guard self == .chainAndPower else { return nil }
        return connected ? "link.circle.fill" : "power.circle.fill"
    }

    /// Draws the sign in the square `box`. `body` colors the circle, or the whole sign without one, and `inner` the
    /// sign inside the circle. With a nil `inner` that sign is cut out of the circle, as a template image needs, of
    /// which only the opacity counts.
    func draw(connected: Bool, in box: NSRect, body: NSColor, inner: NSColor?) {
        let pen = SignPen(box: box, body: body, inner: inner)
        switch self {
        case .chainAndPower: break
        case .chain:
            pen.circle()
            pen.chain(joined: connected, scale: 0.72)
        case .points: pen.points(joined: connected, scale: 1.12, inside: false)
        case .pointsInCircle:
            pen.circle()
            pen.points(joined: connected, scale: 0.76, inside: true)
        case .plug: pen.plug(joined: connected, scale: 1.2, inside: false)
        case .plugInCircle:
            pen.circle()
            pen.plug(joined: connected, scale: 0.84, inside: true)
        }
    }
}

/// Draws the shapes of the signs. Every length below is a fraction of the box's width, and `scale` sizes a shape about
/// the box's center.
private struct SignPen {
    let box: NSRect
    let body: NSColor
    let inner: NSColor?

    func circle() { paint(inside: false) { NSBezierPath(ovalIn: box).fill() } }

    /// Two points, joined by a bar or apart. The bar is thicker inside the circle, where the whole sign is smaller, so
    /// that joined and apart differ at the menu bar's size.
    func points(joined: Bool, scale: CGFloat, inside: Bool) {
        let radius: CGFloat = 0.18
        paint(inside: inside) {
            for x in [-0.5 + radius, 0.5 - radius] {
                let center = point(x, 0, scale)
                let size = radius * scale * box.width
                NSBezierPath(ovalIn: NSRect(x: center.x - size, y: center.y - size, width: 2 * size, height: 2 * size)).fill()
            }
            if joined { line((-0.5 + radius, 0), (0.5 - radius, 0), width: inside ? 0.2 : 0.13, scale) }
        }
    }

    /// A plug on the left and its socket on the right, together, or apart with the plug's two pins showing.
    func plug(joined: Bool, scale: CGFloat, inside: Bool) {
        let gap: CGFloat = joined ? 0.045 : 0.17
        let depth: CGFloat = 0.24
        let height: CGFloat = 0.25
        paint(inside: inside) {
            for side in [-1.0, 1.0] as [CGFloat] {
                let flat = gap / 2
                let back = flat + depth
                let half = NSBezierPath()
                half.move(to: point(side * flat, height, scale))
                half.curve(to: point(side * back, 0, scale), controlPoint1: point(side * (back - 0.02), height, scale),
                           controlPoint2: point(side * back, height * 0.7, scale))
                half.curve(to: point(side * flat, -height, scale), controlPoint1: point(side * back, -height * 0.7, scale),
                           controlPoint2: point(side * (back - 0.02), -height, scale))
                half.close()
                half.fill()
                line((side * back, 0), (side * 0.47, 0), width: 0.1, scale)
            }
            if !joined {
                for y in [-0.12, 0.12] as [CGFloat] { line((-gap / 2, y), (-0.01, y), width: 0.07, scale) }
            }
        }
    }

    /// Two chain links on the rising diagonal, passing through each other or apart. Where one link passes over the
    /// other, a wider stroke in the circle's color parts them.
    func chain(joined: Bool, scale: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let transform = NSAffineTransform()
        transform.translateX(by: box.midX, yBy: box.midY)
        transform.rotate(byDegrees: 45)
        transform.scale(by: box.width * scale)
        transform.concat()
        let offset: CGFloat = joined ? 0.17 : 0.31
        link(at: -offset, joined: joined)
        guard joined else { link(at: offset, joined: false); return }
        clipped(to: NSRect(x: -1, y: -1, width: 2, height: 1)) { link(at: offset, joined: true, parting: true) }
        link(at: offset, joined: true)
        clipped(to: NSRect(x: 0.02, y: 0, width: 0.3, height: 1)) {
            link(at: -offset, joined: true, parting: true)
            link(at: -offset, joined: true)
        }
    }

    private func link(at x: CGFloat, joined: Bool, parting: Bool = false) {
        let width: CGFloat = joined ? 0.52 : 0.46
        let height: CGFloat = 0.32
        let path = NSBezierPath(roundedRect: NSRect(x: x - width / 2, y: -height / 2, width: width, height: height),
                                xRadius: height / 2, yRadius: height / 2)
        path.lineWidth = parting ? 0.24 : 0.115
        paint(inside: !parting) { path.stroke() }
    }

    private func clipped(to area: NSRect, _ drawing: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: area).addClip()
        drawing()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func line(_ start: (CGFloat, CGFloat), _ end: (CGFloat, CGFloat), width: CGFloat, _ scale: CGFloat) {
        let path = NSBezierPath()
        path.move(to: point(start.0, start.1, scale))
        path.line(to: point(end.0, end.1, scale))
        path.lineWidth = width * scale * box.width
        path.lineCapStyle = .round
        path.stroke()
    }

    /// The point `x` right of and `y` above the box's center.
    private func point(_ x: CGFloat, _ y: CGFloat, _ scale: CGFloat) -> NSPoint {
        NSPoint(x: box.midX + x * scale * box.width, y: box.midY + y * scale * box.width)
    }

    /// Runs `drawing` in the body's color, or inside the circle in the inner color, or cutting the circle out.
    private func paint(inside: Bool, _ drawing: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if inside, inner == nil { NSGraphicsContext.current?.compositingOperation = .clear }
        (inside ? inner ?? body : body).set()
        drawing()
    }
}
