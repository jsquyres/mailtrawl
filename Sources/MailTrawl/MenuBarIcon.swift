import AppKit

/// The menu bar icon: the MailTrawl trawler in silhouette — hull and
/// wheelhouse with a flag, a boom, and an envelope caught in its net. A
/// template image, so macOS tints it for light and dark menu bars like any
/// other menu bar icon. Drawn as vectors, so it is sharp at any scale.
enum MenuBarIcon {
    static let size = NSSize(width: 23, height: 18)

    static let image: NSImage = {
        let img = NSImage(size: size, flipped: false) { _ in
            draw()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "MailTrawl"
        return img
    }()

    /// Draws in a 23 × 18 point box, origin bottom left.
    static func draw() {
        NSColor.black.setFill()
        NSColor.black.setStroke()

        // Hull: a raised bow on the left, stern on the right.
        let hull = NSBezierPath()
        hull.move(to: NSPoint(x: 0.5, y: 8.6))
        hull.line(to: NSPoint(x: 14.5, y: 7.4))
        hull.line(to: NSPoint(x: 12.6, y: 3.2))
        hull.curve(to: NSPoint(x: 3.0, y: 3.2),
                   controlPoint1: NSPoint(x: 9.5, y: 2.6), controlPoint2: NSPoint(x: 6.0, y: 2.6))
        hull.close()
        hull.fill()

        // Wheelhouse, with a window cut out.
        let house = NSBezierPath(roundedRect: NSRect(x: 3.6, y: 7.6, width: 5.6, height: 4.6), xRadius: 0.8, yRadius: 0.8)
        house.append(NSBezierPath(rect: NSRect(x: 4.8, y: 9.6, width: 3.2, height: 1.5)))
        house.windingRule = .evenOdd
        house.fill()

        // Mast and flag.
        let mast = NSBezierPath()
        mast.move(to: NSPoint(x: 5.0, y: 12.0))
        mast.line(to: NSPoint(x: 5.0, y: 16.8))
        mast.lineWidth = 1.1
        mast.stroke()
        let flag = NSBezierPath()
        flag.move(to: NSPoint(x: 5.4, y: 17.2))
        flag.line(to: NSPoint(x: 9.0, y: 16.0))
        flag.line(to: NSPoint(x: 5.4, y: 14.6))
        flag.close()
        flag.fill()

        // Boom from the deck up to the stern, and the line down to the net.
        let boom = NSBezierPath()
        boom.move(to: NSPoint(x: 10.2, y: 7.8))
        boom.line(to: NSPoint(x: 17.6, y: 15.6))
        boom.line(to: NSPoint(x: 18.2, y: 12.0))
        boom.lineWidth = 1.2
        boom.lineCapStyle = .round
        boom.lineJoinStyle = .round
        boom.stroke()

        // The catch: an envelope, its flap cut out.
        let env = NSRect(x: 13.9, y: 5.4, width: 8.8, height: 6.6)
        let envelope = NSBezierPath(roundedRect: env, xRadius: 1.0, yRadius: 1.0)
        let flap = NSBezierPath()
        flap.move(to: NSPoint(x: env.minX + 1.0, y: env.maxY - 1.1))
        flap.line(to: NSPoint(x: env.midX, y: env.midY - 0.2))
        flap.line(to: NSPoint(x: env.maxX - 1.0, y: env.maxY - 1.1))
        flap.line(to: NSPoint(x: env.maxX - 1.0, y: env.maxY - 2.3))
        flap.line(to: NSPoint(x: env.midX, y: env.midY - 1.5))
        flap.line(to: NSPoint(x: env.minX + 1.0, y: env.maxY - 2.3))
        flap.close()
        envelope.append(flap)
        envelope.windingRule = .evenOdd
        envelope.fill()

        // Water.
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: 0.5, y: 1.2))
        for i in 0..<4 {
            let x = 0.5 + Double(i) * 3.4
            wave.curve(to: NSPoint(x: x + 3.4, y: 1.2),
                       controlPoint1: NSPoint(x: x + 1.1, y: 2.4), controlPoint2: NSPoint(x: x + 2.3, y: 0.0))
        }
        wave.lineWidth = 1.0
        wave.lineCapStyle = .round
        wave.stroke()
    }
}
