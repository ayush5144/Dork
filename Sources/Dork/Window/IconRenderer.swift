import AppKit

/// Draws Dork's icon, a happy nerd: big round specs with > < squinting eyes inside, an underscore
/// smile, pink cheeks, and tape holding the glasses together. The glasses, glow and edge take the
/// theme's accent and the tile its background, so the Dock icon follows the theme.
///
/// The app's .icns comes from the same drawing: `Dork render-icon <out.png>` (see scripts/build-app.sh).
enum IconRenderer {
    static func image(for theme: ThemePalette, size: CGFloat = 1024) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        if let context = NSGraphicsContext.current?.cgContext {
            context.scaleBy(x: size / 1024, y: size / 1024)
            draw(theme: theme, context: context)
        }
        image.unlockFocus()
        return image
    }

    /// For `Dork render-icon <path> [theme]`: writes a 1024×1024 PNG and exits.
    static func renderToFile(arguments: [String]) -> Never {
        guard let path = arguments.first else { exit(2) }
        let theme = arguments.dropFirst().first.map(ThemePalette.named) ?? .dork
        let image = image(for: theme)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: path))) != nil else { exit(1) }
        exit(0)
    }

    private static func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        Theme.rgb(hex).withAlphaComponent(alpha)
    }

    /// Lighter version of the theme background for the tile's top.
    private static func lifted(_ hex: Int) -> Int { TerminalConfigFile.mix(0xffffff, hex, 0.10) }

    private static func draw(theme: ThemePalette, context: CGContext) {
        let accent = color(theme.accent)
        let ink = color(0xeef0f8)
        let orange = color(0xe08a5f)

        // Squircle tile with a soft top light in the accent.
        let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
        let squircle = NSBezierPath(roundedRect: tile, xRadius: 190, yRadius: 190)
        NSGradient(starting: color(lifted(theme.background)), ending: color(TerminalConfigFile.mix(0x000000, theme.background, 0.25)))!.draw(in: squircle, angle: -90)
        NSGraphicsContext.saveGraphicsState()
        squircle.addClip()
        NSGradient(colors: [color(theme.accent, 0.20), color(theme.accent, 0)])!.draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        color(theme.accent, 0.28).setStroke()
        squircle.lineWidth = 5
        squircle.stroke()

        // The specs: two rounded lenses, a bridge, temple stubs.
        let lensY: CGFloat = 470, lensW: CGFloat = 250, lensH: CGFloat = 215
        let leftLens = NSRect(x: 512 - 34 - lensW, y: lensY, width: lensW, height: lensH)
        let rightLens = NSRect(x: 512 + 34, y: lensY, width: lensW, height: lensH)
        for lens in [leftLens, rightLens] {
            let path = NSBezierPath(roundedRect: lens, xRadius: 92, yRadius: 92)
            color(theme.accent, 0.10).setFill()
            path.fill()
            accent.setStroke()
            path.lineWidth = 34
            path.stroke()
            let glint = NSBezierPath()
            glint.move(to: NSPoint(x: lens.minX + 52, y: lens.maxY - 58))
            glint.line(to: NSPoint(x: lens.minX + 92, y: lens.maxY - 38))
            glint.lineWidth = 14
            glint.lineCapStyle = .round
            color(0xffffff, 0.45).setStroke()
            glint.stroke()
        }
        let bridge = NSBezierPath()
        bridge.move(to: NSPoint(x: leftLens.maxX, y: lensY + lensH * 0.62))
        bridge.curve(to: NSPoint(x: rightLens.minX, y: lensY + lensH * 0.62),
                     controlPoint1: NSPoint(x: 490, y: lensY + lensH * 0.80),
                     controlPoint2: NSPoint(x: 534, y: lensY + lensH * 0.80))
        bridge.lineWidth = 30
        bridge.lineCapStyle = .round
        accent.setStroke()
        bridge.stroke()
        for (x, direction) in [(leftLens.minX, -1.0), (rightLens.maxX, 1.0)] {
            let arm = NSBezierPath()
            arm.move(to: NSPoint(x: x, y: lensY + lensH * 0.70))
            arm.line(to: NSPoint(x: x + CGFloat(direction) * 70, y: lensY + lensH * 0.78))
            arm.lineWidth = 26
            arm.lineCapStyle = .round
            accent.setStroke()
            arm.stroke()
        }

        // Nerd tape around the bridge.
        context.saveGState()
        context.translateBy(x: 512, y: lensY + lensH * 0.70)
        context.rotate(by: -0.12)
        let tape = NSBezierPath(roundedRect: NSRect(x: -40, y: -34, width: 80, height: 68), xRadius: 10, yRadius: 10)
        color(0xf4efe2).setFill()
        tape.fill()
        color(0xc9c1ad).setStroke()
        for offset in stride(from: -22.0, through: 22.0, by: 22.0) {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: offset, y: -30))
            line.line(to: NSPoint(x: offset, y: 30))
            line.lineWidth = 5
            line.stroke()
        }
        context.restoreGState()

        // > < eyes.
        func chevron(center: NSPoint, pointsRight: Bool) {
            let w: CGFloat = 60, h: CGFloat = 70
            let path = NSBezierPath()
            let tipX = pointsRight ? center.x + w / 2 : center.x - w / 2
            let backX = pointsRight ? center.x - w / 2 : center.x + w / 2
            path.move(to: NSPoint(x: backX, y: center.y + h / 2))
            path.line(to: NSPoint(x: tipX, y: center.y))
            path.line(to: NSPoint(x: backX, y: center.y - h / 2))
            path.lineWidth = 30
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            ink.setStroke()
            path.stroke()
        }
        chevron(center: NSPoint(x: leftLens.midX, y: leftLens.midY - 4), pointsRight: true)
        chevron(center: NSPoint(x: rightLens.midX, y: rightLens.midY - 4), pointsRight: false)

        // Underscore smile.
        orange.setFill()
        NSBezierPath(roundedRect: NSRect(x: 512 - 70, y: 330, width: 140, height: 30), xRadius: 15, yRadius: 15).fill()

        // Cheeks.
        for x in [leftLens.midX - 10, rightLens.midX + 10] {
            color(0xff8fa3, 0.38).setFill()
            NSBezierPath(ovalIn: NSRect(x: x - 48, y: 372, width: 96, height: 44)).fill()
        }
    }
}
