// Renders Dork's app icon (1024×1024 PNG). Usage: swift scripts/make-icon.swift <output.png>
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.14, blue: 0.19, alpha: 1),
           ending: NSColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 1))!.draw(in: shape, angle: -90)
NSColor(srgbRed: 0.56, green: 0.64, blue: 1, alpha: 0.35).setStroke()
shape.lineWidth = 6
shape.stroke()

// A prompt chevron and a cursor bar.
let accent = NSColor(srgbRed: 0.56, green: 0.64, blue: 1, alpha: 1)
let chevron = NSBezierPath()
chevron.move(to: NSPoint(x: 300, y: 650))
chevron.line(to: NSPoint(x: 470, y: 512))
chevron.line(to: NSPoint(x: 300, y: 374))
chevron.lineWidth = 64
chevron.lineCapStyle = .round
chevron.lineJoinStyle = .round
accent.setStroke()
chevron.stroke()
NSColor(srgbRed: 0.88, green: 0.54, blue: 0.37, alpha: 1).setFill()
NSBezierPath(roundedRect: NSRect(x: 540, y: 340, width: 190, height: 64), xRadius: 32, yRadius: 32).fill()
image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
