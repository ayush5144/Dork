// Renders Dork's app icon (1024×1024 PNG): a happy nerd.
// Big round specs with > < squinting eyes inside, an underscore smile, and a strip of tape
// holding the glasses together, because of course.
// Usage: swift scripts/make-icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let context = NSGraphicsContext.current!.cgContext

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

let accent = color(0x8ea4ff)
let ink = color(0xeef0f8)
let orange = color(0xe08a5f)

// Squircle background with a soft top light.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let squircle = NSBezierPath(roundedRect: tile, xRadius: 190, yRadius: 190)
NSGradient(starting: color(0x2a2c3a), ending: color(0x12131a))!.draw(in: squircle, angle: -90)
NSGraphicsContext.saveGraphicsState()
squircle.addClip()
NSGradient(colors: [color(0x8ea4ff, 0.20), color(0x8ea4ff, 0)])!.draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
NSGraphicsContext.restoreGraphicsState()
color(0x8ea4ff, 0.28).setStroke()
squircle.lineWidth = 5
squircle.stroke()

// The specs: two big rounded lenses, a bridge, little temple stubs.
let lensY: CGFloat = 470, lensW: CGFloat = 250, lensH: CGFloat = 215
let leftLens = NSRect(x: 512 - 34 - lensW, y: lensY, width: lensW, height: lensH)
let rightLens = NSRect(x: 512 + 34, y: lensY, width: lensW, height: lensH)
for lens in [leftLens, rightLens] {
    let path = NSBezierPath(roundedRect: lens, xRadius: 92, yRadius: 92)
    color(0x8ea4ff, 0.10).setFill()       // a hint of glass
    path.fill()
    accent.setStroke()
    path.lineWidth = 34
    path.stroke()
    // Glint on each lens.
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

// The surprise: nerd tape wrapped around the bridge.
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

// > < eyes, squinting with joy, inside the lenses.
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

// The underscore smile, like a waiting cursor.
let mouth = NSBezierPath(roundedRect: NSRect(x: 512 - 70, y: 330, width: 140, height: 30), xRadius: 15, yRadius: 15)
orange.setFill()
mouth.fill()

// Rosy cheeks.
for x in [leftLens.midX - 10, rightLens.midX + 10] {
    color(0xff8fa3, 0.38).setFill()
    NSBezierPath(ovalIn: NSRect(x: x - 48, y: 372, width: 96, height: 44)).fill()
}

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
