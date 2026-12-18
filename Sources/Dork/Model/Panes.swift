import AppKit

/// One terminal inside a tab. A tab starts with one pane; ⌘D and ⇧⌘D split it.
///
/// Every pane's shell gets the tab's `DORK_TAB_ID`, so ports and Claude sessions in any pane count
/// for the tab.
@MainActor
final class Pane {
    let id: UUID
    let surface: TerminalSurfaceView
    /// The title and folder the shell in this pane last reported. The tab shows the focused pane's.
    var title: String
    var cwd: String
    /// Set when the shell first reports in (at its first prompt).
    var hasShownPrompt = false
    let createdAt = Date()

    /// Text to type once the shell shows its first prompt (for example `claude --resume <id>`).
    /// Typed then, not at launch, so it appears once at the prompt instead of echoed before the shell starts.
    var pendingInput: String?
    /// The Claude session running in this pane, as its hooks reported it (session ID, transcript path).
    /// Saved so a restart or crash can resume it even before the process scan has found it.
    var hookSession: (id: String, transcript: String?)?
    /// A Claude session this pane was restored with and offers to resume (sessionID, account, folder).
    /// Kept in saves until Claude runs here, so quitting again before pressing Return doesn't lose it.
    var resumable: (id: String?, configDirectory: String?, directory: String)?

    init(cwd: String, tabID: UUID, input: String? = nil) {
        let id = UUID()
        self.id = id
        self.cwd = cwd
        title = (cwd as NSString).lastPathComponent
        pendingInput = input
        surface = TerminalSurfaceView(workingDirectory: cwd, tabID: tabID, paneID: id)
    }

    /// A shell that hasn't shown its first prompt yet is still starting up: it closes without asking.
    /// (After 10 seconds without a prompt, for example without shell integration, the normal check applies.)
    var needsConfirmBeforeClosing: Bool {
        if !hasShownPrompt, Date().timeIntervalSince(createdAt) < 10 { return false }
        return surface.needsConfirmBeforeClosing
    }
}

/// How a tab's panes are laid out: a pane, or two parts side by side (`sideBySide`) or stacked.
@MainActor
indirect enum PaneTree {
    case pane(Pane)
    case split(id: UUID, sideBySide: Bool, ratio: CGFloat, first: PaneTree, second: PaneTree)

    /// Panes in reading order (left to right, top to bottom).
    var panes: [Pane] {
        switch self {
        case .pane(let pane): [pane]
        case .split(_, _, _, let first, let second): first.panes + second.panes
        }
    }

    /// Replaces `target` with a split of it and `new` (new on the right or below).
    func splitting(_ target: Pane, with new: Pane, sideBySide: Bool) -> PaneTree {
        switch self {
        case .pane(let pane):
            guard pane === target else { return self }
            return .split(id: UUID(), sideBySide: sideBySide, ratio: 0.5, first: .pane(pane), second: .pane(new))
        case .split(let id, let side, let ratio, let first, let second):
            return .split(id: id, sideBySide: side, ratio: ratio,
                          first: first.splitting(target, with: new, sideBySide: sideBySide),
                          second: second.splitting(target, with: new, sideBySide: sideBySide))
        }
    }

    /// Removes `target`; its sibling takes the split's place. Nil if `target` was the only pane.
    func removing(_ target: Pane) -> PaneTree? {
        switch self {
        case .pane(let pane):
            return pane === target ? nil : self
        case .split(let id, let side, let ratio, let first, let second):
            let newFirst = first.removing(target), newSecond = second.removing(target)
            guard let newFirst else { return newSecond }
            guard let newSecond else { return newFirst }
            return .split(id: id, sideBySide: side, ratio: ratio, first: newFirst, second: newSecond)
        }
    }

    /// The same layout with one split's divider moved.
    func settingRatio(_ ratio: CGFloat, of splitID: UUID) -> PaneTree {
        switch self {
        case .pane:
            return self
        case .split(let id, let side, let old, let first, let second):
            return .split(id: id, sideBySide: side, ratio: id == splitID ? ratio : old,
                          first: first.settingRatio(ratio, of: splitID), second: second.settingRatio(ratio, of: splitID))
        }
    }
}

/// Shows a tab's panes: nested split views with a terminal in each pane. Panes that aren't focused
/// are slightly dimmed, so it's clear where typing goes. Dividers can be dragged; their positions are
/// kept in the tab's `PaneTree`.
@MainActor
final class PaneContainerView: NSView, NSSplitViewDelegate {
    /// Called when the user drags a divider: (split id, new ratio).
    var onRatioChange: ((UUID, CGFloat) -> Void)?
    private var splitIDs: [ObjectIdentifier: UUID] = [:]
    private var pendingRatios: [(NSSplitView, CGFloat)] = []
    private var applyingRatios = false
    private var dimViews: [UUID: NSView] = [:]

    override var isFlipped: Bool { true }

    /// Rebuilds the views for `tree`. Terminals move into the new layout; nothing restarts.
    func show(_ tree: PaneTree, focused: UUID?) {
        for subview in subviews { subview.removeFromSuperview() }
        splitIDs = [:]
        pendingRatios = []
        dimViews = [:]
        let root = view(for: tree)
        addSubview(root)
        root.pin(to: self)
        setFocused(focused, panes: tree.panes)
        needsLayout = true
    }

    /// Dims every pane except the focused one (only when there is more than one).
    func setFocused(_ focused: UUID?, panes: [Pane]) {
        let dim = panes.count > 1
        for pane in panes { dimViews[pane.id]?.isHidden = !dim || pane.id == focused }
    }

    /// Whether a pane is shown dimmed (not focused, in a split tab).
    func isDimmed(_ pane: Pane) -> Bool { dimViews[pane.id]?.isHidden == false }

    private func view(for tree: PaneTree) -> NSView {
        switch tree {
        case .pane(let pane):
            let holder = NSView()
            pane.surface.removeFromSuperview()
            holder.addSubview(pane.surface)
            pane.surface.pin(to: holder)
            let dim = PassThroughView(Theme.background.withAlphaComponent(0.35))
            dim.isHidden = true
            holder.addSubview(dim)
            dim.pin(to: holder)
            dimViews[pane.id] = dim
            return holder
        case .split(let id, let sideBySide, let ratio, let first, let second):
            let split = PaneSplitView()
            split.isVertical = sideBySide
            split.dividerStyle = .thin
            split.delegate = self
            split.addArrangedSubview(view(for: first))
            split.addArrangedSubview(view(for: second))
            splitIDs[ObjectIdentifier(split)] = id
            pendingRatios.append((split, ratio))
            return split
        }
    }

    override func layout() {
        super.layout()
        // Divider positions can only be set once the split views have a size.
        guard !pendingRatios.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        layoutSubtreeIfNeeded()
        applyingRatios = true
        for (split, ratio) in pendingRatios {
            let length = split.isVertical ? split.bounds.width : split.bounds.height
            guard length > 0 else { continue }
            split.setPosition((length - split.dividerThickness) * ratio, ofDividerAt: 0)
        }
        applyingRatios = false
        pendingRatios = []
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !applyingRatios, pendingRatios.isEmpty, let split = notification.object as? NSSplitView,
              let id = splitIDs[ObjectIdentifier(split)], split.arrangedSubviews.count == 2,
              NSEvent.pressedMouseButtons != 0 else { return }
        let first = split.arrangedSubviews[0].frame
        let length = split.isVertical ? split.bounds.width : split.bounds.height
        guard length > split.dividerThickness else { return }
        let ratio = (split.isVertical ? first.width : first.height) / (length - split.dividerThickness)
        onRatioChange?(id, min(max(ratio, 0.1), 0.9))
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        proposed + 120
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        proposed - 120
    }

    /// The pane next to `pane` in a direction, by where the panes are on screen.
    func neighbor(of pane: Pane, in direction: NSRectEdge, among panes: [Pane]) -> Pane? {
        func frame(_ pane: Pane) -> NSRect { pane.surface.convert(pane.surface.bounds, to: self) }
        let current = frame(pane)
        var best: (pane: Pane, distance: CGFloat)?
        for other in panes where other !== pane {
            let rect = frame(other)
            let distance: CGFloat
            let overlaps: Bool
            switch direction {
            case .maxX:
                distance = rect.minX - current.maxX
                overlaps = rect.maxY > current.minY && rect.minY < current.maxY
            case .minX:
                distance = current.minX - rect.maxX
                overlaps = rect.maxY > current.minY && rect.minY < current.maxY
            case .maxY: // below (flipped)
                distance = rect.minY - current.maxY
                overlaps = rect.maxX > current.minX && rect.minX < current.maxX
            default: // above
                distance = current.minY - rect.maxY
                overlaps = rect.maxX > current.minX && rect.minX < current.maxX
            }
            guard overlaps, distance >= -2 else { continue }
            if best == nil || distance < best!.distance { best = (other, distance) }
        }
        return best?.pane
    }
}

/// Split view whose divider uses the theme's border color.
final class PaneSplitView: NSSplitView {
    override var dividerColor: NSColor { Theme.border }
}

/// A colored overlay that lets clicks through to the terminal below it.
final class PassThroughView: NSView {
    init(_ color: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
