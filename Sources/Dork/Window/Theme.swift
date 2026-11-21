import AppKit

/// A color theme. Dork is dark-only; every theme sets the surfaces, text and accent, while the
/// status colors (working, needs you, …) stay the same so they always mean the same thing.
struct ThemePalette: Equatable, Sendable {
    let id: String
    let name: String
    let background: Int
    let raised: Int
    let border: Int
    let text: Int
    let muted: Int
    let faint: Int
    let accent: Int

    static let dork = ThemePalette(id: "dork", name: "Dork", background: 0x15161c, raised: 0x22232d, border: 0x2a2c37,
                                   text: 0xd8dae3, muted: 0x868ba0, faint: 0x5b6074, accent: 0x8ea4ff)
    static let all: [ThemePalette] = [
        .dork,
        ThemePalette(id: "forest", name: "Forest", background: 0x121815, raised: 0x1d2621, border: 0x26342c,
                     text: 0xd6e2da, muted: 0x82988a, faint: 0x56695c, accent: 0x6fd39a),
        ThemePalette(id: "ember", name: "Ember", background: 0x1a1412, raised: 0x281f1b, border: 0x362923,
                     text: 0xe8dcd4, muted: 0xa08c80, faint: 0x6e5d54, accent: 0xf0905a),
        ThemePalette(id: "rose", name: "Rose", background: 0x1a1318, raised: 0x281d25, border: 0x362731,
                     text: 0xe8d8e2, muted: 0xa08494, faint: 0x6d5765, accent: 0xf08cb8),
        ThemePalette(id: "ocean", name: "Ocean", background: 0x0f161c, raised: 0x19232c, border: 0x23313b,
                     text: 0xd3e1ea, muted: 0x7f98a8, faint: 0x546a78, accent: 0x5ec8e6),
        ThemePalette(id: "graphite", name: "Graphite", background: 0x161616, raised: 0x232323, border: 0x2f2f2f,
                     text: 0xdedede, muted: 0x8d8d8d, faint: 0x5f5f5f, accent: 0xcfcfcf),
    ]

    static func named(_ id: String) -> ThemePalette { all.first { $0.id == id } ?? .dork }
}

/// Dork's design rules in one place. Every view takes colors, fonts and sizes from here.
/// Colors come from the current theme (`Theme.palette`, set by `Appearance`).
@MainActor
enum Theme {
    static var palette: ThemePalette = .dork

    // MARK: Colors
    /// One background for the whole window (sidebar, tab bar, terminal, right panel), like cmux.
    /// Areas are separated by thin `border` lines, not by different shades.
    static var background: NSColor { rgb(palette.background) }
    static var panel: NSColor { background }
    /// The only lighter shade: hover, selection and the active tab.
    static var panelRaised: NSColor { rgb(palette.raised) }
    static var border: NSColor { rgb(palette.border) }
    static var text: NSColor { rgb(palette.text) }
    static var muted: NSColor { rgb(palette.muted) }
    static var faint: NSColor { rgb(palette.faint) }
    static var accent: NSColor { rgb(palette.accent) }
    static var accentFill: NSColor { accent.withAlphaComponent(0.14) }
    /// Selected rows in lists and the selected section in switchers.
    static var selection: NSColor { accent.withAlphaComponent(0.22) }
    /// The empty part of a bar (memory meters).
    static var track: NSColor { rgb(TerminalConfigFile.mix(palette.text, palette.background, 0.08)) }
    /// Secondary body text (Claude's replies in History).
    static var textSecondary: NSColor { rgb(TerminalConfigFile.mix(palette.text, palette.background, 0.86)) }

    // Status colors are the same in every theme.
    static let working = rgb(0xf2b84b)
    static let needsYou = rgb(0xff7a6b)
    static let idle = rgb(0x6f7489)
    static let ok = rgb(0x6fcf97)
    static let claude = rgb(0xe08a5f)

    // MARK: Sizes
    static let tabBarHeight: CGFloat = 36
    static let panelHeaderHeight: CGFloat = 36
    static let sidebarRowHeight: CGFloat = 62
    static let cornerRadius: CGFloat = 7
    static let padding: CGFloat = 12

    // MARK: Fonts
    static func font(_ size: CGFloat = 13, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight) }
    static func mono(_ size: CGFloat = 12, _ weight: NSFont.Weight = .regular) -> NSFont { .monospacedSystemFont(ofSize: size, weight: weight) }

    static func label(_ text: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular, color: NSColor = Theme.text, mono: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = mono ? Theme.mono(size, weight) : Theme.font(size, weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        // Labels never push panels wider; they truncate instead.
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    /// A borderless text button in the panel style.
    static func button(_ title: String, symbol: String? = nil, action: Selector?, target: AnyObject?) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.font = Theme.font(12)
        button.contentTintColor = Theme.muted
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) {
            button.image = image
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            button.imageScaling = .scaleProportionallyDown
        }
        button.toolTip = title.isEmpty ? nil : title
        return button
    }

    static func iconButton(_ symbol: String, tooltip: String, action: Selector?, target: AnyObject?) -> NSButton {
        let button = Theme.button("", symbol: symbol, action: action, target: target)
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        return button
    }

    static func color(for state: AgentState) -> NSColor {
        switch state {
        case .working: working
        case .needsYou: needsYou
        case .idle: idle
        case .stale: working
        case .shell: faint
        }
    }

    nonisolated static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

/// What a tab or workspace is doing, for dots and labels.
enum AgentState {
    case working, needsYou, idle, stale, shell

    var label: String {
        switch self {
        case .working: "Working"
        case .needsYou: "Needs you"
        case .idle: "Idle"
        case .stale: "Stale"
        case .shell: "Shell"
        }
    }

    /// Lower sorts first.
    var priority: Int {
        switch self {
        case .needsYou: 0
        case .working: 1
        case .idle: 2
        case .stale: 3
        case .shell: 4
        }
    }
}

@MainActor
enum Format {
    static func memory(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<60: "now"
        case ..<3600: "\(Int(seconds / 60))m"
        case ..<(48 * 3600): "\(Int(seconds / 3600))h"
        default: "\(Int(seconds / 86400))d"
        }
    }

    static func path(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    static func date(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

/// A small filled circle used for state everywhere.
final class StatusDot: NSView {
    var color: NSColor = Theme.idle { didSet { needsDisplay = true } }
    var hollow = false { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: 8, height: 8) }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(ovalIn: rect)
        if hollow {
            Theme.faint.setStroke()
            path.lineWidth = 1
            path.stroke()
        } else {
            color.setFill()
            path.fill()
        }
    }
}

/// A table/outline row whose selection uses the theme (not the system blue).
final class ThemedRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        Theme.selection.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    /// Keeps text colors as set (no white-on-blue inversion).
    override var isEmphasized: Bool {
        get { false }
        set {}
    }
}

/// A segmented control drawn in the theme's colors. The system one paints its selected segment
/// grey or in the system accent, depending on whether the window is active, whatever color it is given.
/// Clicks are handled here too, against the same segment frames it draws (the system's own hit
/// areas don't match Dork's drawing, so a click on a label could land on another segment).
final class ThemedSegmentedControl: NSSegmentedControl {
    private var labelFont: NSFont { Theme.font(controlSize == .small ? 11.5 : 13, .medium) }
    private var track: NSRect { bounds.insetBy(dx: 0.5, dy: 1.5) }

    /// A click works even when Dork's window isn't the active one (the system control would
    /// swallow that first click just to activate the window).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let point = convert(event.locationInWindow, from: nil)
        let frames = segmentFrames(in: track, font: labelFont)
        // Anywhere in the control counts: the segment under the click, else the nearest one.
        guard let index = frames.firstIndex(where: { $0.minX <= point.x && point.x < $0.maxX })
                ?? (point.x < (frames.first?.minX ?? 0) ? 0 : frames.indices.last),
              isEnabled(forSegment: index) else { return }
        selectedSegment = index
        needsDisplay = true
        if let action { NSApp.sendAction(action, to: target, from: self) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let track = self.track
        let trackPath = NSBezierPath(roundedRect: track, xRadius: 6, yRadius: 6)
        Theme.panelRaised.setFill()
        trackPath.fill()
        Theme.border.setStroke()
        trackPath.lineWidth = 1
        trackPath.stroke()

        let font = labelFont
        let frames = segmentFrames(in: track, font: font)
        for (index, frame) in frames.enumerated() {
            let selected = isSelected(forSegment: index)
            if selected {
                Theme.selection.setFill()
                NSBezierPath(roundedRect: frame.insetBy(dx: 2, dy: 2), xRadius: 4.5, yRadius: 4.5).fill()
            }
            let label = (self.label(forSegment: index) ?? "") as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: selected ? Theme.text : (isEnabled(forSegment: index) ? Theme.muted : Theme.faint),
            ]
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2), withAttributes: attributes)
        }
    }

    #if DEBUG
    /// Where each segment is drawn (for self-tests).
    var drawnSegmentFrames: [NSRect] { segmentFrames(in: track, font: labelFont) }
    #endif

    /// Equal widths when distributed equally; otherwise proportional to each label.
    private func segmentFrames(in track: NSRect, font: NSFont) -> [NSRect] {
        guard segmentCount > 0 else { return [] }
        let natural: [CGFloat] = (0..<segmentCount).map { index in
            if segmentDistribution == .fillEqually { return 1 }
            let label = (self.label(forSegment: index) ?? "") as NSString
            return label.size(withAttributes: [.font: font]).width + 16
        }
        let total = natural.reduce(0, +)
        var x = track.minX
        return natural.map { width in
            let w = track.width * width / total
            defer { x += w }
            return NSRect(x: x, y: track.minY, width: w, height: track.height)
        }
    }
}

/// A plain view with a solid background color.
final class FilledView: NSView {
    var fillColor: NSColor { didSet { layer?.backgroundColor = fillColor.cgColor } }

    init(_ color: NSColor) {
        fillColor = color
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = fillColor.cgColor }
}

/// A vertical or horizontal fade from transparent to a color. Used to hint that a list scrolls on.
final class FadeView: NSView {
    enum Direction { case up, left, right }

    private let gradient = CAGradientLayer()

    init(color: NSColor, direction: Direction) {
        super.init(frame: .zero)
        wantsLayer = true
        layer = gradient
        let solid = color.cgColor
        let clear = color.withAlphaComponent(0).cgColor
        gradient.colors = [clear, solid]
        switch direction {
        case .up: // transparent at the top, solid at the bottom
            gradient.startPoint = CGPoint(x: 0.5, y: 1)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
        case .left: // solid at the left edge
            gradient.startPoint = CGPoint(x: 1, y: 0.5)
            gradient.endPoint = CGPoint(x: 0, y: 0.5)
        case .right: // solid at the right edge
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Lets clicks pass through to the list underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

extension NSView {
    /// Pins this view to all edges of `container`.
    func pin(to container: NSView, insets: NSEdgeInsets = NSEdgeInsets()) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
    }
}
