import AppKit

/// Right panel: Files / Find / Agents / History.
///
/// Every section fills the same container and scrolls inside it, so switching sections
/// never changes the panel's width. Only the user's drag on the divider does.
@MainActor
final class RightPanelViewController: NSViewController {
    enum Section: Int, CaseIterable {
        case files, find, agents, history
        var title: String { ["Files", "Find", "Agents", "History"][rawValue] }
    }

    private let segments = NSSegmentedControl()
    private let content = NSView()
    private lazy var sections: [Section: NSViewController] = [
        .files: FilesPanelViewController(),
        .find: FindPanelViewController(),
        .agents: AgentsPanelViewController(),
        .history: HistoryPanelViewController(),
    ]
    private(set) var current: Section = .files

    override func loadView() {
        let root = FilledView(Theme.panel)
        segments.segmentCount = Section.allCases.count
        for section in Section.allCases {
            segments.setLabel(section.title, forSegment: section.rawValue)
            segments.setWidth(0, forSegment: section.rawValue)
        }
        segments.segmentDistribution = .fillEqually
        segments.trackingMode = .selectOne
        segments.controlSize = .small
        segments.target = self
        segments.action = #selector(segmentChanged)
        segments.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        segments.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let close = Theme.iconButton("xmark", tooltip: "Close Right Panel (⌘\\)", action: #selector(MainSplitViewController.toggleRightPanel(_:)), target: nil)
        let divider = FilledView(Theme.border)
        for view in [segments, close, divider, content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            segments.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 7),
            segments.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            close.centerYAnchor.constraint(equalTo: segments.centerYAnchor),
            close.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -8),
            close.widthAnchor.constraint(equalToConstant: 22),
            close.heightAnchor.constraint(equalToConstant: 22),
            segments.trailingAnchor.constraint(equalTo: close.leadingAnchor, constant: -6),
            divider.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: Theme.panelHeaderHeight - 1),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            content.topAnchor.constraint(equalTo: divider.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        show(.files)
    }

    var filesPanel: FilesPanelViewController? { sections[.files] as? FilesPanelViewController }
    var agentsPanel: AgentsPanelViewController? { sections[.agents] as? AgentsPanelViewController }

    @objc private func segmentChanged() {
        if let section = Section(rawValue: segments.selectedSegment) { show(section) }
    }

    func show(_ section: Section) {
        current = section
        segments.selectedSegment = section.rawValue
        for child in children { child.view.removeFromSuperview(); child.removeFromParent() }
        guard let controller = sections[section] else { return }
        addChild(controller)
        content.addSubview(controller.view)
        controller.view.pin(to: content)
        (controller as? PanelFocusable)?.focusPrimaryControl()
    }
}

/// Panels that have a main input (a search field) focus it when shown from a shortcut.
@MainActor
protocol PanelFocusable { func focusPrimaryControl() }

/// Shared table styling for every panel so they look and scroll the same.
@MainActor
enum PanelStyle {
    static func scrollView(for documentView: NSView) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.documentView = documentView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        // Lists never scroll sideways: rows are exactly as wide as the panel and long names truncate.
        scroll.horizontalScrollElasticity = .none
        return scroll
    }

    static func style(_ table: NSTableView) {
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.intercellSpacing = NSSize(width: 0, height: 2)
        if let outline = table as? NSOutlineView {
            // Otherwise expanding deep folders widens the column past the panel.
            outline.autoresizesOutlineColumn = false
        }
        if table.tableColumns.isEmpty {
            let column = NSTableColumn(identifier: .init("main"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
        }
    }

    static func searchField(placeholder: String) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.controlSize = .regular
        field.font = Theme.font(12.5)
        field.sendsSearchStringImmediately = false
        field.sendsWholeSearchString = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    static func emptyLabel(_ text: String) -> NSTextField {
        let label = Theme.label(text, size: 12, color: Theme.faint)
        label.alignment = .center
        label.maximumNumberOfLines = 3
        label.lineBreakMode = .byWordWrapping
        return label
    }
}
