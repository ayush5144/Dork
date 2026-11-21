import AppKit

/// Right panel: Files / Find / Agents / History. Placeholders until milestones 3 and 4.
@MainActor
final class RightPanelViewController: NSViewController {
    private enum Section: Int, CaseIterable {
        case files, find, agents, history
        var title: String { ["Files", "Find", "Agents", "History"][rawValue] }
        var placeholder: String {
            switch self {
            case .files: "Folder tree, live via FSEvents (milestone 3)"
            case .find: "ripgrep search in this workspace (milestone 3)"
            case .agents: "Claude sessions: memory, age, state, close stale (milestone 4)"
            case .history: "Full Claude conversation from disk (milestone 4)"
            }
        }
    }

    private let segments = NSSegmentedControl(labels: Section.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
    private let content = Theme.label("", size: 12, color: Theme.muted)

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.panel.cgColor
        segments.target = self
        segments.action = #selector(sectionChanged)
        segments.selectedSegment = 0
        segments.segmentStyle = .automatic
        content.lineBreakMode = .byWordWrapping
        content.maximumNumberOfLines = 0

        for v in [segments, content] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            segments.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: 8),
            segments.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            segments.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -10),
            content.topAnchor.constraint(equalTo: segments.bottomAnchor, constant: 16),
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
        ])
        view = root
        sectionChanged()
    }

    @objc private func sectionChanged() {
        content.stringValue = Section(rawValue: segments.selectedSegment)?.placeholder ?? ""
    }
}
