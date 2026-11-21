import AppKit

/// Colors shared with mockups/index.html.
@MainActor
enum Theme {
    static let background = NSColor(srgbRed: 0x15 / 255, green: 0x16 / 255, blue: 0x1c / 255, alpha: 1)
    static let panel = NSColor(srgbRed: 0x1a / 255, green: 0x1b / 255, blue: 0x22 / 255, alpha: 1)
    static let border = NSColor(srgbRed: 0x2a / 255, green: 0x2c / 255, blue: 0x37 / 255, alpha: 1)
    static let text = NSColor(srgbRed: 0xd8 / 255, green: 0xda / 255, blue: 0xe3 / 255, alpha: 1)
    static let muted = NSColor(srgbRed: 0x86 / 255, green: 0x8b / 255, blue: 0xa0 / 255, alpha: 1)
    static let faint = NSColor(srgbRed: 0x5b / 255, green: 0x60 / 255, blue: 0x74 / 255, alpha: 1)
    static let accent = NSColor(srgbRed: 0x8e / 255, green: 0xa4 / 255, blue: 0xff / 255, alpha: 1)

    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = Theme.text, mono: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = mono ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        return field
    }
}
