import AppKit
import CoreServices

/// Folder tree of the active workspace. Updates live through FSEvents.
@MainActor
final class FilesPanelViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    final class Node {
        let url: URL
        let isDirectory: Bool
        var children: [Node]?
        init(url: URL, isDirectory: Bool) {
            self.url = url
            self.isDirectory = isDirectory
        }
    }

    private static let hidden: Set<String> = [".git", ".DS_Store", ".build", "node_modules", ".swiftpm", "DerivedData"]

    private let outline = NSOutlineView()
    private let pathLabel = Theme.label("", size: 11.5, color: Theme.muted, mono: true)
    private var root: Node?
    private var watcher: FolderWatcher?

    override func loadView() {
        let rootView = NSView()
        PanelStyle.style(outline)
        outline.outlineTableColumn = outline.tableColumns.first
        outline.rowHeight = 22
        outline.indentationPerLevel = 14
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(openClicked)
        outline.autosaveExpandedItems = false
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        let scroll = PanelStyle.scrollView(for: outline)
        for view in [pathLabel, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            rootView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            pathLabel.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 8),
            pathLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 12),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: rootView.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])
        view = rootView
        NotificationCenter.default.addObserver(self, selector: #selector(workspaceChanged), name: WorkspaceStore.didChange, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        workspaceChanged()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        // Not visible: stop watching the disk.
        watcher = nil
    }

    @objc private func workspaceChanged() {
        guard view.window != nil, let folder = WorkspaceStore.shared.activeWorkspace?.folder else { return }
        if root?.url.path == folder, watcher != nil { return }
        root = Node(url: URL(fileURLWithPath: folder), isDirectory: true)
        pathLabel.stringValue = Format.path(folder)
        outline.reloadData()
        watcher = FolderWatcher(path: folder) { [weak self] paths in self?.filesChanged(paths) }
    }

    private func children(of node: Node) -> [Node] {
        if let children = node.children { return children }
        let keys: [URLResourceKey] = [.isDirectoryKey]
        let items = (try? FileManager.default.contentsOfDirectory(at: node.url, includingPropertiesForKeys: keys)) ?? []
        let nodes = items
            .filter { !Self.hidden.contains($0.lastPathComponent) }
            .map { Node(url: $0, isDirectory: (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true) }
            .sorted { lhs, rhs in
                lhs.isDirectory != rhs.isDirectory ? lhs.isDirectory : lhs.url.lastPathComponent.localizedStandardCompare(rhs.url.lastPathComponent) == .orderedAscending
            }
        node.children = nodes
        return nodes
    }

    /// Reloads only the folders that changed and are already loaded.
    private func filesChanged(_ paths: [String]) {
        guard let root else { return }
        let changedFolders = Set(paths.map { ($0 as NSString).deletingLastPathComponent }).union(paths)
        var stack = [root]
        var toReload: [Node] = []
        while let node = stack.popLast() {
            guard let children = node.children else { continue }
            if changedFolders.contains(node.url.path) { toReload.append(node) }
            stack.append(contentsOf: children.filter(\.isDirectory))
        }
        for node in toReload {
            node.children = nil
            outline.reloadItem(node === root ? nil : node, reloadChildren: true)
        }
    }

    // MARK: Outline

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = (item as? Node) ?? root else { return 0 }
        return children(of: node).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: (item as? Node) ?? root!)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.isDirectory ?? false }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let id = NSUserInterfaceItemIdentifier("FileCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(id)
        cell.textField?.stringValue = node.url.lastPathComponent
        cell.textField?.textColor = node.url.lastPathComponent.hasPrefix(".") ? Theme.muted : Theme.text
        cell.imageView?.image = NSImage(systemSymbolName: node.isDirectory ? "folder.fill" : "doc", accessibilityDescription: nil)
        cell.imageView?.contentTintColor = node.isDirectory ? Theme.accent : Theme.muted
        cell.toolTip = Format.path(node.url.path)
        return cell
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = id
        let image = NSImageView()
        image.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        let text = Theme.label("", size: 12.5)
        cell.imageView = image
        cell.textField = text
        for view in [image, text] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5),
            text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: Actions

    private var targetNode: Node? {
        let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
        return outline.item(atRow: row) as? Node
    }

    @objc private func openClicked() {
        guard let node = targetNode else { return }
        if node.isDirectory {
            outline.isItemExpanded(node) ? outline.collapseItem(node) : outline.expandItem(node)
        } else {
            NSWorkspace.shared.open(node.url)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard targetNode != nil else { return }
        menu.addItem(withTitle: "Open", action: #selector(openClicked), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Insert Path in Terminal", action: #selector(insertPath), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open New Tab Here", action: #selector(newTabHere), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Copy Path", action: #selector(copyPath), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reveal in Finder", action: #selector(reveal), keyEquivalent: "").target = self
    }

    @objc private func insertPath() {
        guard let node = targetNode, let tab = WorkspaceStore.shared.activeTab else { return }
        tab.surface.insertPlainText(AgentMonitor.shellQuote(node.url.path) + " ")
        view.window?.makeFirstResponder(tab.surface)
    }

    @objc private func newTabHere() {
        guard let node = targetNode else { return }
        WorkspaceStore.shared.addTab(cwd: node.isDirectory ? node.url.path : node.url.deletingLastPathComponent().path)
    }

    @objc private func copyPath() {
        guard let node = targetNode else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.url.path, forType: .string)
    }

    @objc private func reveal() {
        guard let node = targetNode else { return }
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }
}

/// Watches a folder tree with FSEvents and reports changed paths on the main thread, batched.
@MainActor
final class FolderWatcher {
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void

    init(path: String, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.handler(Array(list.prefix(count))) }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
