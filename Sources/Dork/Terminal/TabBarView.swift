import AppKit

/// The row of tabs above the terminal.
///
/// Tabs are as wide as the workspace sidebar (a little less) and shrink to a minimum when
/// space runs out. Past that they keep their width and the row scrolls sideways (trackpad,
/// or the mouse wheel), and the active tab is always scrolled into view.
@MainActor
final class TabBarView: NSView {
    var onSelect: ((Tab) -> Void)?
    var onClose: ((Tab) -> Void)?
    var onNewTab: (() -> Void)?
    var onRename: ((Tab) -> Void)?
    var onCloseOthers: ((Tab) -> Void)?
    var onMove: ((Tab, Int) -> Void)?
    /// A tab dropped outside the bar: (tab, window point). The terminal area moves it to the workspace
    /// card under the pointer, if any.
    var onDropOutside: (([Tab], NSPoint) -> Void)?
    /// Right-click → Move to New Workspace / Move to Workspace ▸ (the selected tabs, or the clicked one).
    var onMoveToNewWorkspace: (([Tab]) -> Void)?
    var onMoveToWorkspace: (([Tab], Workspace) -> Void)?
    /// Tabs picked with ⌘-click / ⇧-click, besides the active one. Dragging one of them drags them all.
    private var selectedIDs: Set<UUID> = []
    /// While dragging outside the bar: the window point (nil when the drag ends), to highlight a target.
    var onDragHover: ((NSPoint?) -> Void)?

    var preferredTabWidth: CGFloat = 200 {
        didSet { if oldValue != preferredTabWidth { needsLayout = true } }
    }

    private static let minWidth: CGFloat = 150
    private static let buttonWidth: CGFloat = 36

    private var items: [TabItemView] = []
    private var tabWidth: CGFloat = 0
    private var activeID: UUID?
    private let scroll = HorizontalScrollView()
    private let strip = FlippedView()
    private let newTabButton = Theme.iconButton("plus", tooltip: "New Tab (⌘T)", action: #selector(newTabClicked), target: nil)
    private let divider = FilledView(Theme.border)
    /// Split Right / Split Down at the bar's right end (the same as ⌘D / ⇧⌘D).
    private lazy var splitRightButton = Theme.iconButton("rectangle.split.2x1", tooltip: "Split Right (⌘D)",
                                                         action: #selector(splitRightClicked), target: self)
    private lazy var splitDownButton = Theme.iconButton("rectangle.split.1x2", tooltip: "Split Down (⇧⌘D)",
                                                        action: #selector(splitDownClicked), target: self)
    /// The split buttons: (side by side?). The group splits itself.
    var onSplit: ((Bool) -> Void)?
    private static let splitButtonsWidth: CGFloat = 2 * 28 + 10
    /// Edge fades that appear when tabs are scrolled out of view on that side.
    private let leftFade = FadeView(color: Theme.panel, direction: .left)
    private let rightFade = FadeView(color: Theme.panel, direction: .right)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.panel.cgColor
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updateFades), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        scroll.documentView = strip
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.horizontalScrollElasticity = .allowed
        scroll.verticalScrollElasticity = .none
        newTabButton.target = self
        addSubview(scroll)
        addSubview(leftFade)
        addSubview(rightFade)
        addSubview(splitRightButton)
        addSubview(splitDownButton)
        addSubview(newTabButton)
        addSubview(divider)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(tabs: [Tab], activeID: UUID?) {
        let activeChanged = self.activeID != activeID || items.count != tabs.count
        self.activeID = activeID
        // Reuse item views so hover state and layout don't flicker.
        while items.count > tabs.count { items.removeLast().removeFromSuperview() }
        while items.count < tabs.count {
            let item = TabItemView()
            item.onClick = { [weak self, weak item] modifiers in if let tab = item?.tab { self?.click(tab, modifiers: modifiers) } }
            item.onMenu = { [weak self, weak item] in item?.tab.flatMap { self?.menu(for: $0) } }
            item.onClose = { [weak self, weak item] in if let tab = item?.tab { self?.onClose?(tab) } }
            item.onRename = { [weak self, weak item] in if let tab = item?.tab { self?.onRename?(tab) } }
            item.onCloseOthers = { [weak self, weak item] in if let tab = item?.tab { self?.onCloseOthers?(tab) } }
            item.onDrag = { [weak self] tab, windowPoint in self?.drag(tab, to: windowPoint) }
            item.onDragEnd = { [weak self] point in self?.endDrag(at: point) }
            strip.addSubview(item)
            items.append(item)
        }
        selectedIDs = selectedIDs.intersection(tabs.map(\.id))
        if selectedIDs.count < 2 { selectedIDs = [] }
        for (item, tab) in zip(items, tabs) {
            item.configure(tab: tab, active: tab.id == activeID)
            item.isMultiSelected = selectedIDs.contains(tab.id)
        }
        needsLayout = true
        if activeChanged {
            layoutSubtreeIfNeeded()
            scrollActiveIntoView()
        }
    }

    override func layout() {
        super.layout()
        let height = bounds.height - 1
        let room = max(0, bounds.width - Self.buttonWidth - Self.splitButtonsWidth)
        let count = CGFloat(max(items.count, 1))
        let width = min(preferredTabWidth, max(Self.minWidth, floor(room / count)))
        tabWidth = width
        for (index, item) in items.enumerated() {
            item.frame = NSRect(x: CGFloat(index) * width, y: 0, width: width, height: height)
        }
        let stripWidth = width * CGFloat(items.count)
        strip.frame = NSRect(x: 0, y: 0, width: max(stripWidth, 1), height: height)
        // The + sits right after the last tab, or pinned at the right edge once the row scrolls.
        let visible = min(stripWidth, room)
        scroll.frame = NSRect(x: 0, y: 1, width: visible, height: height)
        newTabButton.frame = NSRect(x: visible, y: 1, width: Self.buttonWidth, height: height)
        divider.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        splitDownButton.frame = NSRect(x: bounds.width - 8 - 28, y: 1, width: 28, height: height)
        splitRightButton.frame = NSRect(x: splitDownButton.frame.minX - 28, y: 1, width: 28, height: height)
        leftFade.frame = NSRect(x: 0, y: 1, width: 36, height: height)
        rightFade.frame = NSRect(x: visible - 36, y: 1, width: 36, height: height)
        updateFades()
    }

    @objc private func updateFades() {
        let offset = scroll.contentView.bounds.minX
        let overflow = strip.frame.width - scroll.frame.width
        leftFade.isHidden = !(overflow > 1 && offset > 1)
        rightFade.isHidden = !(overflow > 1 && offset < overflow - 1)
    }

    private func scrollActiveIntoView() {
        guard let item = items.first(where: { $0.tab?.id == activeID }) else { return }
        strip.scrollToVisible(item.frame.insetBy(dx: -8, dy: 0))
    }

    // MARK: Selecting several tabs

    /// Plain click: that tab (and nothing else selected). ⌘-click adds or removes a tab; ⇧-click selects
    /// the range from the active tab. Dragging a selected tab drags the whole selection.
    private func click(_ tab: Tab, modifiers: NSEvent.ModifierFlags) {
        let order = items.compactMap(\.tab)
        if modifiers.contains(.command) {
            if selectedIDs.isEmpty, let active = activeID { selectedIDs = [active] }
            if selectedIDs.contains(tab.id) { selectedIDs.remove(tab.id) } else { selectedIDs.insert(tab.id) }
            if selectedIDs.count < 2 { selectedIDs = [] }
            refreshSelection()
            return
        }
        if modifiers.contains(.shift), let active = activeID, let from = order.firstIndex(where: { $0.id == active }),
           let to = order.firstIndex(where: { $0 === tab }) {
            selectedIDs = Set(order[min(from, to)...max(from, to)].map(\.id))
            if selectedIDs.count < 2 { selectedIDs = [] }
            refreshSelection()
            return
        }
        selectedIDs = []
        refreshSelection()
        onSelect?(tab)
    }

    private func refreshSelection() {
        for item in items { item.isMultiSelected = item.tab.map { selectedIDs.contains($0.id) } ?? false }
    }

    /// What a drag of `tab` carries: the selection (in order) when the tab is part of it, else the tab.
    private func tabsToMove(with tab: Tab) -> [Tab] {
        guard selectedIDs.contains(tab.id), selectedIDs.count > 1 else { return [tab] }
        return items.compactMap(\.tab).filter { selectedIDs.contains($0.id) }
    }

    private func menu(for tab: Tab) -> NSMenu {
        let tabs = tabsToMove(with: tab)
        let many = tabs.count > 1
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Rename Tab…") { [weak self] in self?.onRename?(tab) })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(many ? "Move \(tabs.count) Tabs to New Workspace" : "Move to New Workspace") { [weak self] in
            self?.onMoveToNewWorkspace?(tabs)
        })
        let others = WorkspaceStore.shared.workspaces.filter { $0 !== tab.workspace }
        if !others.isEmpty {
            let submenu = NSMenu()
            for workspace in others {
                submenu.addItem(ClosureMenuItem(workspace.displayName) { [weak self] in self?.onMoveToWorkspace?(tabs, workspace) })
            }
            let item = NSMenuItem(title: many ? "Move \(tabs.count) Tabs to Workspace" : "Move to Workspace", action: nil, keyEquivalent: "")
            item.submenu = submenu
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Close Tab") { [weak self] in self?.onClose?(tab) })
        menu.addItem(ClosureMenuItem("Close Other Tabs") { [weak self] in self?.onCloseOthers?(tab) })
        return menu
    }

    @objc private func newTabClicked() { onNewTab?() }
    @objc private func splitRightClicked() { onSplit?(true) }
    @objc private func splitDownClicked() { onSplit?(false) }

    // MARK: Dragging tabs
    //
    // Like browsers and Ghostty: a floating copy of the tab follows the pointer (in its own small
    // window, so it can leave the bar), the tab itself stays put, dimmed, and an accent line shows
    // where it will land. Nothing moves until the drop. Held near an edge, the row scrolls. Dropped on
    // a workspace card, the tab moves to that workspace; dropped anywhere else, nothing happens.

    private var dragged: Tab?
    /// Every tab the drag carries (the selection, or just the dragged tab).
    private var draggedTabs: [Tab] = []
    /// The tab being dragged out of this bar, if any.
    var draggedTab: Tab? { dragged }
    var draggedTabsForDrop: [Tab] { draggedTabs }
    private var dragPoint: NSPoint = .zero
    private var grabOffset: NSPoint = .zero
    private var ghost: NSWindow?
    private let insertionLine = FilledView(Theme.accent)
    private var edgeTimer: Timer?
    /// Within this distance of a visible edge (or past it), the row scrolls while you drag.
    private static let edgeZone: CGFloat = 40

    private func drag(_ tab: Tab, to windowPoint: NSPoint) {
        if dragged !== tab {
            dragged = tab
            draggedTabs = tabsToMove(with: tab)
            beginDrag(tab, at: windowPoint)
        }
        dragPoint = windowPoint
        moveGhost()
        let inside = isOverBar(windowPoint)
        insertionLine.isHidden = !inside
        onDragHover?(inside ? nil : windowPoint)
        if inside { placeInsertionLine() }
        let x = scroll.convert(windowPoint, from: nil).x
        let nearEdge = inside && (x < Self.edgeZone || x > scroll.bounds.width - Self.edgeZone)
        if nearEdge, edgeTimer == nil {
            // Common modes: keeps firing while AppKit tracks the mouse or animates.
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
                MainActor.assumeIsolated { self.scrollWhileDragging() }
            }
            RunLoop.main.add(timer, forMode: .common)
            edgeTimer = timer
        } else if !nearEdge {
            stopEdgeScroll()
        }
    }

    private func beginDrag(_ tab: Tab, at windowPoint: NSPoint) {
        guard let item = items.first(where: { $0.tab === tab }), let window else { return }
        grabOffset = item.convert(windowPoint, from: nil)
        for other in items where other.tab.map({ t in draggedTabs.contains { $0 === t } }) == true { other.alphaValue = 0.35 }
        // The floating copy: a picture of the tab in a borderless, click-through window.
        let image = NSImage(size: item.bounds.size)
        if let rep = item.bitmapImageRepForCachingDisplay(in: item.bounds) {
            item.cacheDisplay(in: item.bounds, to: rep)
            image.addRepresentation(rep)
        }
        let panel = NSWindow(contentRect: NSRect(origin: .zero, size: item.bounds.size), styleMask: .borderless, backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .floating
        let view = NSImageView(frame: NSRect(origin: .zero, size: item.bounds.size))
        view.image = image
        view.wantsLayer = true
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        view.layer?.backgroundColor = Theme.panelRaised.cgColor
        view.alphaValue = 0.92
        if draggedTabs.count > 1 {
            // "3 tabs" on the floating copy.
            let badge = Theme.label("\(draggedTabs.count) tabs", size: 11, weight: .semibold, color: Theme.background)
            badge.wantsLayer = true
            badge.drawsBackground = true
            badge.backgroundColor = Theme.accent
            badge.layer?.cornerRadius = 7
            badge.layer?.masksToBounds = true
            badge.alignment = .center
            badge.sizeToFit()
            badge.frame = NSRect(x: item.bounds.width - badge.frame.width - 16, y: (item.bounds.height - 16) / 2, width: badge.frame.width + 10, height: 16)
            view.addSubview(badge)
        }
        panel.contentView = view
        window.addChildWindow(panel, ordered: .above)
        ghost = panel
        insertionLine.frame = NSRect(x: 0, y: 4, width: 2, height: max(0, strip.bounds.height - 8))
        strip.addSubview(insertionLine)
    }

    private func moveGhost() {
        guard let ghost, let window else { return }
        let screen = window.convertPoint(toScreen: dragPoint)
        ghost.setFrameOrigin(NSPoint(x: screen.x - grabOffset.x, y: screen.y - grabOffset.y))
    }

    /// Over the tab row (with some slack above and below, so a slightly wobbly drag still counts).
    private func isOverBar(_ windowPoint: NSPoint) -> Bool {
        let point = convert(windowPoint, from: nil)
        return bounds.insetBy(dx: 0, dy: -18).contains(point)
    }

    /// The slot boundary nearest the pointer: 0 (before the first tab) … count (after the last).
    private var insertionIndex: Int { slot(atWindowPoint: dragPoint) }

    /// The slot boundary nearest a window point (a tab dragged here from another group lands there).
    func slot(atWindowPoint point: NSPoint) -> Int {
        guard tabWidth > 0 else { return items.count }
        let x = strip.convert(point, from: nil).x
        return max(0, min(Int((x / tabWidth).rounded()), items.count))
    }

    /// The insertion line for a tab dragged in from another group (nil hides it).
    func showInsertion(at slot: Int?) {
        guard dragged == nil else { return }
        guard let slot else { insertionLine.removeFromSuperview(); return }
        if insertionLine.superview !== strip {
            insertionLine.frame = NSRect(x: 0, y: 4, width: 2, height: max(0, strip.bounds.height - 8))
            strip.addSubview(insertionLine)
        }
        let x = CGFloat(slot) * max(tabWidth, 1)
        insertionLine.isHidden = false
        insertionLine.frame.origin.x = min(max(x - 1, 0), max(0, strip.bounds.width - 2))
    }

    private func placeInsertionLine() {
        let x = CGFloat(insertionIndex) * tabWidth
        insertionLine.frame.origin.x = min(max(x - 1, 0), max(0, strip.bounds.width - 2))
    }

    /// One step of edge scrolling, faster the further past the edge the pointer is.
    private func scrollWhileDragging() {
        let x = scroll.convert(dragPoint, from: nil).x
        let width = scroll.bounds.width
        let overflow = max(0, strip.frame.width - width)
        let step: CGFloat
        if x < Self.edgeZone { step = -max(4, min(24, (Self.edgeZone - x) / 2)) }
        else if x > width - Self.edgeZone { step = max(4, min(24, (x - (width - Self.edgeZone)) / 2)) }
        else { stopEdgeScroll(); return }
        let origin = scroll.contentView.bounds.minX
        let target = min(max(origin + step, 0), overflow)
        guard target != origin else { return }
        scroll.contentView.scroll(to: NSPoint(x: target, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        placeInsertionLine()
    }

    private func stopEdgeScroll() {
        edgeTimer?.invalidate()
        edgeTimer = nil
    }

    /// The drop: into the row at the insertion line, onto a workspace card, or nowhere (cancel).
    private func endDrag(at windowPoint: NSPoint) {
        stopEdgeScroll()
        dragPoint = windowPoint
        if let ghost { ghost.parent?.removeChildWindow(ghost); ghost.orderOut(nil) }
        ghost = nil
        insertionLine.removeFromSuperview()
        onDragHover?(nil)
        let carried = draggedTabs
        defer {
            for item in items { item.alphaValue = 1 }
            dragged = nil
            draggedTabs = []
        }
        guard let tab = dragged else { return }
        if isOverBar(windowPoint) {
            // Within the row: the dragged tabs land together at the line, in their order.
            var slot = insertionIndex
            for moving in carried {
                guard let from = items.compactMap(\.tab).firstIndex(where: { $0 === moving }) else { continue }
                let to = slot > from ? slot - 1 : slot
                if to != from { onMove?(moving, to) }
                slot = (to >= from ? to : to) + 1
            }
            _ = tab
        } else {
            selectedIDs = []
            onDropOutside?(carried, windowPoint)
        }
    }

    #if DEBUG
    /// For self-tests: drag a tab with the pointer at `x` in the bar's own coordinates.
    func testDrag(_ tab: Tab, toBarX x: CGFloat) { drag(tab, to: convert(NSPoint(x: x, y: bounds.midY), to: nil)) }
    func testDrag(_ tab: Tab, toWindowPoint point: NSPoint) { drag(tab, to: point) }
    func testEndDrag() { endDrag(at: dragPoint) }
    func testEndDrag(atWindowPoint point: NSPoint) { endDrag(at: point) }
    var testGhostVisible: Bool { ghost?.isVisible == true }
    func testClick(_ tab: Tab, modifiers: NSEvent.ModifierFlags) { click(tab, modifiers: modifiers) }
    var testSelectedCount: Int { selectedIDs.count }
    var testHighlighted: Int { items.filter(\.isMultiSelected).count }
    func testMenuTitles(for tab: Tab) -> [String] { menu(for: tab).items.map(\.title).filter { !$0.isEmpty } }
    func testMenuAction(_ title: String, for tab: Tab) {
        (menu(for: tab).items.first { $0.title == title } as? ClosureMenuItem)?.testRun()
    }
    var testInsertionShown: Bool { insertionLine.superview != nil && !insertionLine.isHidden }
    var testOrder: [Tab] { items.compactMap(\.tab) }
    var testScrollOffset: CGFloat { scroll.contentView.bounds.minX }
    var testVisibleWidth: CGFloat { scroll.frame.width }
    var testTabWidth: CGFloat { tabWidth }
    #endif
}

/// Scrolls sideways only; turns a mouse wheel's vertical motion into horizontal scrolling.
final class HorizontalScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
              let converted = event.cgEvent?.copy() else {
            super.scrollWheel(with: event)
            return
        }
        converted.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: event.cgEvent?.getDoubleValueField(.scrollWheelEventPointDeltaAxis1) ?? 0)
        converted.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        converted.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: event.cgEvent?.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) ?? 0)
        converted.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        if let horizontal = NSEvent(cgEvent: converted) {
            super.scrollWheel(with: horizontal)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// A view with a top-left origin, so content lays out left to right from the top.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One tab: state icon, title, close button.
@MainActor
final class TabItemView: NSView {
    private(set) var tab: Tab?
    /// A click (with its modifier keys: ⌘ / ⇧ pick several tabs).
    var onClick: ((NSEvent.ModifierFlags) -> Void)?
    var onMenu: (() -> NSMenu?)?
    /// Picked with ⌘-click / ⇧-click: drawn highlighted; dragging it drags all picked tabs.
    var isMultiSelected = false { didSet { if isMultiSelected != oldValue { needsDisplay = true } } }
    var onClose: (() -> Void)?
    var onRename: (() -> Void)?
    var onCloseOthers: (() -> Void)?
    /// Called with the pointer's window location while the tab is dragged.
    /// Dragging: the tab picked up when the drag started (item views are reused, so after a
    /// reorder this view may show another tab) and the pointer in window coordinates.
    var onDrag: ((Tab, NSPoint) -> Void)?
    var onDragEnd: ((NSPoint) -> Void)?
    private var draggedTab: Tab?
    private var dragStart: NSPoint?
    private var isDragging = false

    private let icon = Theme.label("", size: 13, color: Theme.muted)
    private let title = Theme.label("", size: 12.5)
    private let dot = StatusDot()
    private let closeButton = Theme.iconButton("xmark", tooltip: "Close Tab (⌘W)", action: #selector(closeClicked), target: nil)
    private var isActive = false
    private var isHovered = false { didSet { updateAppearance() } }
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        closeButton.target = self
        (closeButton.cell as? NSButtonCell)?.imageScaling = .scaleProportionallyDown
        for view in [icon, title, dot, closeButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 14),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 6),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7),
            dot.heightAnchor.constraint(equalToConstant: 7),
            closeButton.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 4),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(tab: Tab, active: Bool) {
        self.tab = tab
        isActive = active
        let state = tab.agentState
        let isClaude = tab.agentSession != nil
        icon.stringValue = isClaude ? "✻" : "$"
        icon.textColor = isClaude ? Theme.claude : Theme.faint
        title.stringValue = tab.displayTitle
        dot.color = Theme.color(for: state)
        dot.isHidden = !(state == .working || state == .needsYou)
        toolTip = "\(tab.displayTitle)\n\(Format.path(tab.cwd))\nDouble-click to rename, drag to reorder"
        setAccessibilityLabel("Tab \(tab.displayTitle), \(state.label)")
        updateAppearance()
    }

    private func updateAppearance() {
        layer?.backgroundColor = Theme.panel.cgColor
        title.textColor = isActive || isHovered ? Theme.text : Theme.muted
        closeButton.alphaValue = isActive || isHovered ? 1 : 0
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // The active (or hovered) tab is a shape with slightly rounded top corners, the active one with
        // an accent line along its top; other tabs are separated by short lines.
        let shape = NSRect(x: 2, y: 0, width: bounds.width - 4, height: bounds.height - 3)
        let radius: CGFloat = 7
        let path = NSBezierPath()
        path.move(to: NSPoint(x: shape.minX, y: shape.minY))
        path.line(to: NSPoint(x: shape.minX, y: shape.maxY - radius))
        path.appendArc(withCenter: NSPoint(x: shape.minX + radius, y: shape.maxY - radius), radius: radius, startAngle: 180, endAngle: 90, clockwise: true)
        path.line(to: NSPoint(x: shape.maxX - radius, y: shape.maxY))
        path.appendArc(withCenter: NSPoint(x: shape.maxX - radius, y: shape.maxY - radius), radius: radius, startAngle: 90, endAngle: 0, clockwise: true)
        path.line(to: NSPoint(x: shape.maxX, y: shape.minY))
        path.close()
        if isMultiSelected {
            Theme.accentFill.setFill()
            path.fill()
            Theme.accent.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 1
            path.stroke()
        } else if isActive || isHovered {
            (isActive ? Theme.panelRaised : Theme.panelRaised.withAlphaComponent(0.5)).setFill()
            path.fill()
        }
        if isActive {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            Theme.accent.setFill()
            NSRect(x: shape.minX, y: shape.maxY - 2, width: shape.width, height: 2).fill()
            NSGraphicsContext.restoreGraphicsState()
        } else if !isHovered {
            Theme.border.setFill()
            NSRect(x: bounds.maxX - 1, y: 9, width: 1, height: max(0, bounds.height - 18)).fill()
        }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onRename?()
            return
        }
        onClick?(event.modifierFlags)
        dragStart = event.locationInWindow
        draggedTab = tab
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        // A few points of movement before it counts as a drag, so clicks stay clicks.
        if !isDragging, hypot(event.locationInWindow.x - dragStart.x, event.locationInWindow.y - dragStart.y) < 5 { return }
        isDragging = true
        if let draggedTab { onDrag?(draggedTab, event.locationInWindow) }
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging { onDragEnd?(event.locationInWindow) }
        dragStart = nil
        draggedTab = nil
        isDragging = false
    }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() ?? nil }

    @objc private func renameClicked() { onRename?() }
    @objc private func closeOthersClicked() { onCloseOthers?() }
    override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { onClose?() } }

    @objc private func closeClicked() { onClose?() }
}
