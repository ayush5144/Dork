import AppKit

/// One split of a workspace: its own row of tabs and the active tab's terminal, like cmux.
/// ⌘D / ⇧⌘D split the focused group; tabs can be dragged between groups (onto a group's tab row, or
/// onto the edge of its terminal to split it).
@MainActor
final class TabGroup {
    let id = UUID()
    var tabs: [Tab] = []
    var activeTabID: UUID?
    weak var workspace: Workspace?
    /// Its tab bar and terminal; the workspace layout puts it on screen.
    private(set) var view = TabGroupView()

    var activeTab: Tab? { tabs.first { $0.id == activeTabID } ?? tabs.first }

    init() { view.group = self }

    /// A new view in the current theme's colors (after a theme change); terminals move over untouched.
    func rebuildView() {
        for tab in tabs { tab.paneContainer.removeFromSuperview() }
        view.removeFromSuperview()
        view = TabGroupView()
        view.group = self
        workspace?.layoutView.invalidate()
    }
}

/// How a workspace's groups are laid out: a group, or two parts side by side (`sideBySide`) or stacked.
@MainActor
indirect enum GroupTree {
    case group(TabGroup)
    case split(id: UUID, sideBySide: Bool, ratio: CGFloat, first: GroupTree, second: GroupTree)

    /// Groups in reading order (left to right, top to bottom).
    var groups: [TabGroup] {
        switch self {
        case .group(let group): [group]
        case .split(_, _, _, let first, let second): first.groups + second.groups
        }
    }

    /// Replaces `target` with a split of it and `new`; `newFirst` puts `new` on the left / top.
    func splitting(_ target: TabGroup, with new: TabGroup, sideBySide: Bool, newFirst: Bool = false) -> GroupTree {
        switch self {
        case .group(let group):
            guard group === target else { return self }
            return newFirst
                ? .split(id: UUID(), sideBySide: sideBySide, ratio: 0.5, first: .group(new), second: .group(group))
                : .split(id: UUID(), sideBySide: sideBySide, ratio: 0.5, first: .group(group), second: .group(new))
        case .split(let id, let side, let ratio, let first, let second):
            return .split(id: id, sideBySide: side, ratio: ratio,
                          first: first.splitting(target, with: new, sideBySide: sideBySide, newFirst: newFirst),
                          second: second.splitting(target, with: new, sideBySide: sideBySide, newFirst: newFirst))
        }
    }

    /// Removes `target`; its sibling takes the split's place. Nil if it was the only group.
    func removing(_ target: TabGroup) -> GroupTree? {
        switch self {
        case .group(let group):
            return group === target ? nil : self
        case .split(let id, let side, let ratio, let first, let second):
            let newFirst = first.removing(target), newSecond = second.removing(target)
            guard let newFirst else { return newSecond }
            guard let newSecond else { return newFirst }
            return .split(id: id, sideBySide: side, ratio: ratio, first: newFirst, second: newSecond)
        }
    }

    func settingRatio(_ ratio: CGFloat, of splitID: UUID) -> GroupTree {
        switch self {
        case .group:
            return self
        case .split(let id, let side, let old, let first, let second):
            return .split(id: id, sideBySide: side, ratio: id == splitID ? ratio : old,
                          first: first.settingRatio(ratio, of: splitID), second: second.settingRatio(ratio, of: splitID))
        }
    }

    /// Identifies the structure (which groups, how split), to know when the views must be rebuilt.
    var shape: String {
        switch self {
        case .group(let group): group.id.uuidString
        case .split(let id, let side, _, let first, let second): "(\(id.uuidString)\(side ? "|" : "-")\(first.shape),\(second.shape))"
        }
    }
}

/// Where a dragged tab would land on a group.
enum TabDropZone: Equatable {
    /// Into its tab row, at this slot.
    case row(Int)
    /// A new split beside it: on this side.
    case edge(NSRectEdge)
    /// Into the group, after its tabs.
    case center
}

/// What group views need from the terminal area (closing asks, renaming shows a sheet…).
@MainActor
protocol TabGroupHost: AnyObject {
    func groupView(_ view: TabGroupView, close tab: Tab)
    func groupView(_ view: TabGroupView, rename tab: Tab)
    func groupView(_ view: TabGroupView, closeOthersThan tab: Tab)
    func groupView(_ view: TabGroupView, dropped tabs: [Tab], at windowPoint: NSPoint)
    func groupView(_ view: TabGroupView, draggingTabs tabs: [Tab], at windowPoint: NSPoint?)
}

/// A group on screen: its tab bar on top, the active tab's terminal below. Dimmed while another group
/// has focus; shows where a dragged tab would land.
@MainActor
final class TabGroupView: NSView {
    weak var group: TabGroup?
    static weak var host: TabGroupHost?
    let tabBar = TabBarView()
    private let content = NSView()
    private let dim = PassThroughView(Theme.background.withAlphaComponent(0.35))
    private let dropPreview = PassThroughView(Theme.accent.withAlphaComponent(0.18))
    private weak var shownTab: Tab?

    override init(frame: NSRect) {
        super.init(frame: frame)
        for view in [tabBar, content, dim, dropPreview] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        dim.isHidden = true
        dropPreview.isHidden = true
        dropPreview.layer?.borderColor = Theme.accent.cgColor
        dropPreview.layer?.borderWidth = 2
        dropPreview.layer?.cornerRadius = 6
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: Theme.tabBarHeight),
            content.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            dim.topAnchor.constraint(equalTo: content.topAnchor),
            dim.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            dim.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            dim.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        tabBar.onSelect = { tab in WorkspaceStore.shared.select(tab) }
        tabBar.onNewTab = { [weak self] in
            guard let group = self?.group else { return }
            WorkspaceStore.shared.addTab(to: group)
        }
        tabBar.onMove = { tab, index in WorkspaceStore.shared.moveTab(tab, to: index) }
        tabBar.onSplit = { [weak self] sideBySide in
            guard let group = self?.group else { return }
            WorkspaceStore.shared.split(group: group, sideBySide: sideBySide)
        }
        tabBar.onClose = { [weak self] tab in if let self { Self.host?.groupView(self, close: tab) } }
        tabBar.onRename = { [weak self] tab in if let self { Self.host?.groupView(self, rename: tab) } }
        tabBar.onCloseOthers = { [weak self] tab in if let self { Self.host?.groupView(self, closeOthersThan: tab) } }
        tabBar.onDropOutside = { [weak self] tabs, point in if let self { Self.host?.groupView(self, dropped: tabs, at: point) } }
        tabBar.onMoveToNewWorkspace = { tabs in WorkspaceStore.shared.moveTabsToNewWorkspace(tabs) }
        tabBar.onMoveToWorkspace = { tabs, workspace in WorkspaceStore.shared.moveTabs(tabs, toWorkspace: workspace) }
        tabBar.onDragHover = { [weak self] point in
            guard let self, let tab = self.tabBar.draggedTab else { return }
            Self.host?.groupView(self, draggingTabs: self.tabBar.draggedTabsForDrop.isEmpty ? [tab] : self.tabBar.draggedTabsForDrop, at: point)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows the group's tabs and its active tab's terminal. `visible`: the workspace is on screen.
    func refresh(focused: Bool, dimmed: Bool, visible: Bool) {
        guard let group else { return }
        tabBar.update(tabs: group.tabs, activeID: group.activeTab?.id)
        dim.isHidden = !dimmed
        let active = group.activeTab
        if shownTab !== active || active?.paneContainer.superview !== content {
            shownTab?.paneContainer.removeFromSuperview()
            if let active {
                active.paneContainer.removeFromSuperview()
                content.addSubview(active.paneContainer, positioned: .below, relativeTo: nil)
                active.paneContainer.pin(to: content)
            }
            shownTab = active
        }
        for tab in group.tabs {
            let shown = visible && tab === active
            for pane in tab.panes { pane.surface.setShown(shown) }
        }
    }

    var isDimmed: Bool { !dim.isHidden }
    #if DEBUG
    var testPreviewVisible: Bool { !dropPreview.isHidden }
    var testContentFrame: NSRect { content.frame }
    #endif

    // MARK: Dropping a dragged tab

    /// Where a tab dragged over this window point would land on this group, if over it.
    func dropZone(atWindowPoint point: NSPoint) -> TabDropZone? {
        let local = convert(point, from: nil)
        guard bounds.contains(local) else { return nil }
        if tabBar.frame.insetBy(dx: 0, dy: -6).contains(local) {
            return .row(tabBar.slot(atWindowPoint: point))
        }
        let area = content.frame
        let x = (local.x - area.minX) / max(area.width, 1)
        let y = (local.y - area.minY) / max(area.height, 1)
        // The outer quarter of each side splits; the middle drops into the group.
        let edges: [(CGFloat, NSRectEdge)] = [(x, .minX), (1 - x, .maxX), (y, .minY), (1 - y, .maxY)]
        if let nearest = edges.min(by: { $0.0 < $1.0 }), nearest.0 < 0.25 { return .edge(nearest.1) }
        return .center
    }

    /// Previews a drop: the insertion line in the row, or the part of the terminal a split would take.
    func showDropPreview(_ zone: TabDropZone?) {
        tabBar.showInsertion(at: { if case .row(let slot) = zone { return slot } else { return nil } }())
        guard let zone else { dropPreview.isHidden = true; return }
        let area = content.frame
        var rect: NSRect?
        switch zone {
        case .edge(.minX): rect = NSRect(x: area.minX, y: area.minY, width: area.width / 2, height: area.height)
        case .edge(.maxX): rect = NSRect(x: area.midX, y: area.minY, width: area.width / 2, height: area.height)
        case .edge(.minY): rect = NSRect(x: area.minX, y: area.minY, width: area.width, height: area.height / 2)
        case .edge(.maxY): rect = NSRect(x: area.minX, y: area.midY, width: area.width, height: area.height / 2)
        case .center: rect = area
        default: rect = nil
        }
        dropPreview.isHidden = rect == nil
        if let rect { dropPreview.frame = rect.insetBy(dx: 4, dy: 4) }
    }

    func hideDropPreview() {
        dropPreview.isHidden = true
        tabBar.showInsertion(at: nil)
    }
}

/// A workspace's groups on screen: nested split views with a `TabGroupView` in each part.
/// Divider positions can be dragged; they're kept in the workspace's `GroupTree`.
@MainActor
final class WorkspaceLayoutView: NSView, NSSplitViewDelegate {
    var onRatioChange: ((UUID, CGFloat) -> Void)?
    private var splitIDs: [ObjectIdentifier: UUID] = [:]
    private var pendingRatios: [(NSSplitView, CGFloat)] = []
    private var applyingRatios = false
    private(set) var shape = ""

    override var isFlipped: Bool { true }

    /// Forces the next `show` to rebuild (the group views were replaced).
    func invalidate() { shape = "" }

    /// Rebuilds the split views when the structure changed. Group views (and their terminals) move
    /// into the new layout; nothing restarts.
    func show(_ tree: GroupTree?) {
        let newShape = tree?.shape ?? ""
        guard newShape != shape || subviews.isEmpty != (tree == nil) else { return }
        shape = newShape
        for subview in subviews { subview.removeFromSuperview() }
        splitIDs = [:]
        pendingRatios = []
        guard let tree else { return }
        let root = view(for: tree)
        addSubview(root)
        root.pin(to: self)
        needsLayout = true
    }

    private func view(for tree: GroupTree) -> NSView {
        switch tree {
        case .group(let group):
            group.view.removeFromSuperview()
            return group.view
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
        guard !pendingRatios.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        // Outermost splits first (they were recorded innermost first), laying out after each so an inner
        // split has its real size before its divider is placed. One without a size yet waits for the
        // next layout instead of being dropped (that collapsed a freshly split group to zero width).
        applyingRatios = true
        var waiting: [(NSSplitView, CGFloat)] = []
        for (split, ratio) in pendingRatios.reversed() {
            layoutSubtreeIfNeeded()
            let length = split.isVertical ? split.bounds.width : split.bounds.height
            guard length > split.dividerThickness else { waiting.append((split, ratio)); continue }
            split.setPosition((length - split.dividerThickness) * ratio, ofDividerAt: 0)
            split.layoutSubtreeIfNeeded()
        }
        applyingRatios = false
        pendingRatios = waiting.reversed()
        if !waiting.isEmpty { needsLayout = true }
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

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat { proposed + 160 }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat { proposed - 160 }

    /// The group next to `group` in a direction, by where they are on screen.
    func neighbor(of group: TabGroup, in direction: NSRectEdge, among groups: [TabGroup]) -> TabGroup? {
        func frame(_ group: TabGroup) -> NSRect { group.view.convert(group.view.bounds, to: self) }
        let current = frame(group)
        var best: (group: TabGroup, distance: CGFloat)?
        for other in groups where other !== group {
            let rect = frame(other)
            let distance: CGFloat
            let overlaps: Bool
            switch direction {
            case .maxX: distance = rect.minX - current.maxX; overlaps = rect.maxY > current.minY && rect.minY < current.maxY
            case .minX: distance = current.minX - rect.maxX; overlaps = rect.maxY > current.minY && rect.minY < current.maxY
            case .maxY: distance = rect.minY - current.maxY; overlaps = rect.maxX > current.minX && rect.minX < current.maxX
            default: distance = current.minY - rect.maxY; overlaps = rect.maxX > current.minX && rect.minX < current.maxX
            }
            guard overlaps, distance >= -2 else { continue }
            if best == nil || distance < best!.distance { best = (other, distance) }
        }
        return best?.group
    }
}
