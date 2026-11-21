import AppKit
import CoreServices

/// Folder browser for the active workspace, live through FSEvents, with a name search on top.
///
/// The panel is always "in" one folder, like stepping into a worktree, and follows the terminal:
/// `cd` in the active tab, or switching tab or workspace, moves it to that tab's folder.
/// Double-click a folder (or ⌘↓ / Return) to go into it; the path bar (`~ › dev › dork`) and ‹ go back up (or ⌘↑).
/// The search always covers the folder you are in: only its own contents, or with Deep on,
/// every subfolder too. The disclosure arrow still expands a folder in place without moving.
@MainActor
final class FilesPanelViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate, NSSearchFieldDelegate, PanelFocusable {
    final class Node {
        let url: URL
        let isDirectory: Bool
        var children: [Node]?
        init(url: URL, isDirectory: Bool) {
            self.url = url
            self.isDirectory = isDirectory
        }
    }

    /// A small heading row in deep search results.
    final class SectionHeader {
        let title: String
        init(_ title: String) { self.title = title }
    }

    private static let hidden: Set<String> = [".git", ".DS_Store", ".build", "node_modules", ".swiftpm", "DerivedData"]

    private let searchField = PanelStyle.searchField(placeholder: "Search")
    private let deepToggle = NSButton(title: "Deep", target: nil, action: nil)
    private let pathBar = PathBar()
    private let statusLabel = Theme.label("", size: 11, color: Theme.faint, mono: true)
    private let outline = FilesOutlineView()
    private var statusHeight: NSLayoutConstraint?
    private var watcher: FolderWatcher?
    /// Workspace, tab and directory the panel last followed. When any of them changes, it follows again.
    private var followedKey: String?
    /// A `cd` that happened while searching; applied when the search is cleared.
    private var deferredFollow: URL?
    /// Top of the path bar, and how far up manual browsing can go: the workspace folder, or home or `/`
    /// when the terminal is outside it.
    private var base: URL?

    /// The folder the panel is in.
    private var root: Node?
    private var query = ""
    /// Matches, and in deep search the section headings between them.
    private var results: [AnyObject] = []
    private var searchStatus = ""
    private var isSearching: Bool { !query.isEmpty }
    private var search: FileNameSearch?
    private var pendingSearch: DispatchWorkItem?

    override func loadView() {
        let rootView = NSView()
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.sendsSearchStringImmediately = true

        deepToggle.setButtonType(.pushOnPushOff)
        deepToggle.isBordered = false
        deepToggle.wantsLayer = true
        deepToggle.layer?.cornerRadius = 5
        deepToggle.layer?.borderWidth = 1
        deepToggle.state = Settings.deepFileSearch ? .on : .off
        deepToggle.target = self
        deepToggle.action = #selector(deepToggled)
        deepToggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        styleDeepToggle()

        pathBar.onNavigate = { [weak self] url in self?.go(to: url, keepSearch: true, manual: true) }

        PanelStyle.style(outline)
        outline.outlineTableColumn = outline.tableColumns.first
        outline.rowHeight = 22
        outline.indentationPerLevel = 14
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(openClicked)
        outline.autosaveExpandedItems = false
        // Drag files out: into a terminal (types the path), Finder or other apps.
        outline.setDraggingSourceOperationMask(.copy, forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        outline.onEnter = { [weak self] in self?.enterSelected() }
        outline.onUp = { [weak self] in self?.goUp() }
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu

        let scroll = PanelStyle.scrollView(for: outline)
        for view in [searchField, deepToggle, pathBar, statusLabel, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            rootView.addSubview(view)
        }
        let statusHeight = statusLabel.heightAnchor.constraint(equalToConstant: 0)
        self.statusHeight = statusHeight
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 10),
            deepToggle.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            deepToggle.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -10),
            deepToggle.widthAnchor.constraint(equalToConstant: 46),
            deepToggle.heightAnchor.constraint(equalToConstant: 22),
            searchField.trailingAnchor.constraint(equalTo: deepToggle.leadingAnchor, constant: -6),
            pathBar.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            pathBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 6),
            pathBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -8),
            pathBar.heightAnchor.constraint(equalToConstant: 24),
            statusLabel.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: rootView.trailingAnchor, constant: -12),
            statusHeight,
            scroll.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])
        view = rootView
        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: WorkspaceStore.didChange, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        followedKey = nil
        storeChanged()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        // Not visible: stop watching the disk.
        watcher = nil
        followedKey = nil
    }

    func focusPrimaryControl() {}

    /// Shows the panel's search box ready for typing (⌘P).
    func focusSearch() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.view.window?.makeFirstResponder(self.searchField)
                self.searchField.currentEditor()?.selectAll(nil)
            }
        }
    }

    private var workspaceFolder: URL? {
        WorkspaceStore.shared.activeWorkspace.map { URL(fileURLWithPath: $0.folder).standardizedFileURL }
    }

    /// The panel follows the terminal in front of you (terminal → Files, never the other way):
    /// a `cd` in the active tab, switching tabs, or switching workspaces moves it to that tab's folder.
    /// Browsing in Files yourself sticks until the next one of those. A `cd` while searching waits
    /// until the search is cleared.
    @objc private func storeChanged() {
        guard view.window != nil, let workspace = WorkspaceStore.shared.activeWorkspace else { return }
        let tab = workspace.activeTab
        let folder = tab?.cwd ?? workspace.folder
        let key = "\(workspace.id)|\(tab?.id.uuidString ?? "-")|\(folder)"
        guard key != followedKey || root == nil else { return }
        let sameTab = followedKey.map { $0.hasPrefix("\(workspace.id)|\(tab?.id.uuidString ?? "-")|") } ?? false
        followedKey = key
        let target = URL(fileURLWithPath: folder)
        if isSearching, sameTab {
            deferredFollow = target
            return
        }
        go(to: target, keepSearch: false, manual: false)
    }

    // MARK: Navigation

    /// Moves the panel into `folder`. The search follows: it now covers this folder.
    /// - Parameter manual: browsing in Files. It stays within the current path bar; following the
    ///   terminal can go anywhere and resets the path bar's top.
    private func go(to folder: URL, keepSearch: Bool, manual: Bool) {
        guard let workspaceFolder else { return }
        var target = folder.standardizedFileURL
        if !FileManager.default.fileExists(atPath: target.path) { target = workspaceFolder }
        if manual, let base {
            if !Self.isInside(target, base) { target = base }
        } else {
            let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL
            base = Self.isInside(target, workspaceFolder) ? workspaceFolder : (Self.isInside(target, home) ? home : URL(fileURLWithPath: "/"))
        }
        root = Node(url: target, isDirectory: true)
        deferredFollow = nil
        if watcher?.path != target.path {
            watcher = FolderWatcher(path: target.path) { [weak self] paths in self?.filesChanged(paths) }
        }
        if !keepSearch, isSearching {
            searchField.stringValue = ""
            query = ""
        }
        pathBar.show(base: base ?? workspaceFolder, current: target)
        searchField.placeholderString = "Search in \(displayName(target))"
        if isSearching { runSearch() } else { results = []; searchStatus = ""; outline.reloadData(); updateStatus() }
        outline.scrollRowToVisible(0)
    }

    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        url.path == folder.path || url.path.hasPrefix(folder.path == "/" ? "/" : folder.path + "/")
    }

    private func goUp() {
        guard let current = root?.url, let base, current.path != base.path else { return }
        go(to: current.deletingLastPathComponent(), keepSearch: true, manual: true)
    }

    private func enterSelected() {
        guard let node = outline.item(atRow: outline.selectedRow) as? Node else { return }
        if node.isDirectory { go(to: node.url, keepSearch: false, manual: true) } else { NSWorkspace.shared.open(node.url) }
    }

    private func displayName(_ url: URL) -> String {
        url.path == NSHomeDirectory() ? "~" : url.lastPathComponent
    }

    // MARK: Search

    func controlTextDidChange(_ obj: Notification) { searchChanged() }

    /// Waits for a short pause in typing before searching, so each keystroke doesn't start a scan.
    @objc private func searchChanged() {
        let text = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        guard text != query else { return }
        query = text
        pendingSearch?.cancel()
        if text.isEmpty { runSearch(); return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.runSearch() } }
        pendingSearch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// On: accent-filled. Off: plain outline. So the current mode is obvious at a glance.
    private func styleDeepToggle() {
        let on = deepToggle.state == .on
        deepToggle.layer?.backgroundColor = (on ? Theme.accentFill : .clear).cgColor
        deepToggle.layer?.borderColor = (on ? Theme.accent : Theme.border).cgColor
        deepToggle.attributedTitle = NSAttributedString(string: "Deep", attributes: [
            .font: Theme.font(11, .semibold),
            .foregroundColor: on ? Theme.accent : Theme.muted,
        ])
        deepToggle.toolTip = on ? "Deep search is on: this folder and every subfolder" : "Deep search is off: only this folder"
    }

    @objc private func deepToggled() {
        styleDeepToggle()
        Settings.deepFileSearch = deepToggle.state == .on
        if isSearching { runSearch() }
    }

    private func runSearch() {
        search?.cancel()
        search = nil
        results = []
        // Search cleared after a `cd` happened during it: catch up with the terminal now.
        if !isSearching, let pending = deferredFollow {
            go(to: pending, keepSearch: false, manual: false)
            return
        }
        guard isSearching, let folder = root?.url else {
            searchStatus = ""
            outline.reloadData()
            updateStatus()
            return
        }
        if Settings.deepFileSearch {
            runDeepSearch(in: folder)
        } else {
            // One level: filter the folder's own contents. Instant.
            let needle = query.lowercased()
            let matches = children(of: Node(url: folder, isDirectory: true))
                .filter { $0.url.lastPathComponent.lowercased().contains(needle) }
            results = matches
            searchStatus = matches.isEmpty ? "No matches in this folder" : "\(matches.count) match\(matches.count == 1 ? "" : "es") in this folder"
            outline.reloadData()
            updateStatus()
        }
    }

    /// Searches the folder and everything inside it. Matches directly in the folder come first.
    private func runDeepSearch(in folder: URL) {
        searchStatus = "Searching…"
        // Show the (empty) results list right away so the list and the data never disagree.
        outline.reloadData()
        updateStatus()
        // Name search also skips macOS's own Library and Trash folders (millions of system files).
        let search = FileNameSearch(query: query, in: folder, skipping: Self.hidden.union(["Library", ".Trash"])) { [weak self] matches, truncated in
            guard let self, self.root?.url == folder else { return }
            // "In this folder" always comes from reading the folder itself: the deep scan stops after a
            // few thousand candidates and lists files in no fixed order, so it can miss top-level items.
            let needle = self.query.lowercased()
            let direct = self.children(of: Node(url: folder, isDirectory: true))
                .filter { $0.url.lastPathComponent.lowercased().contains(needle) }
            let deeper = matches
                .filter { $0.url.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL }
                .map { Node(url: $0.url, isDirectory: $0.isDirectory) }
            var items: [AnyObject] = []
            if !direct.isEmpty { items.append(SectionHeader("In this folder")); items += direct }
            if !deeper.isEmpty { items.append(SectionHeader("In subfolders")); items += deeper }
            self.results = items
            self.searchStatus = direct.isEmpty && deeper.isEmpty
                ? "No matches"
                : "\(direct.count) here · \(deeper.count)\(truncated ? "+" : "") in subfolders"
            self.outline.reloadData()
            self.updateStatus()
        }
        self.search = search
        search.start()
    }

    /// The status line only takes space while searching.
    private func updateStatus() {
        let show = isSearching && !searchStatus.isEmpty
        statusLabel.stringValue = show ? searchStatus : ""
        statusHeight?.constant = show ? 18 : 0
    }

    // MARK: Tree

    private func children(of node: Node) -> [Node] {
        if let children = node.children { return children }
        let items = (try? FileManager.default.contentsOfDirectory(at: node.url, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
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
        guard let root, !isSearching else { return }
        // The folder the panel is in was deleted: go back to the workspace folder.
        if !FileManager.default.fileExists(atPath: root.url.path), let workspaceFolder {
            go(to: workspaceFolder, keepSearch: false, manual: false)
            return
        }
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
        if let node = item as? Node { return children(of: node).count }
        if isSearching { return results.count }
        return root.map { children(of: $0).count } ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let node = item as? Node { return children(of: node)[index] }
        return isSearching ? results[index] : children(of: root!)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Node)?.isDirectory ?? false }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        (item as? Node)?.url as NSURL?
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { item is Node }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { ThemedRowView() }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        if let header = item as? SectionHeader {
            let label = Theme.label(header.title.uppercased(), size: 10.5, weight: .semibold, color: Theme.faint)
            let cell = NSTableCellView()
            cell.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -3),
            ])
            return cell
        }
        guard let node = item as? Node else { return nil }
        let id = NSUserInterfaceItemIdentifier("FileCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? FileCellView ?? FileCellView(identifier: id)
        // In search results, show where each match is, relative to the folder the panel is in.
        var location = ""
        if isSearching, outlineView.parent(forItem: node) == nil, let base = root?.url {
            let parent = node.url.deletingLastPathComponent().path
            location = parent == base.path ? "" : String(parent.dropFirst(base.path.count + 1))
        }
        cell.configure(node: node, location: location)
        return cell
    }

    // MARK: Actions

    private var targetNode: Node? {
        let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
        return outline.item(atRow: row) as? Node
    }

    /// Double-click: go into a folder, open a file.
    @objc private func openClicked() {
        guard let node = targetNode else { return }
        if node.isDirectory {
            go(to: node.url, keepSearch: false, manual: true)
        } else {
            NSWorkspace.shared.open(node.url)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let node = targetNode else { return }
        menu.addItem(withTitle: node.isDirectory ? "Go Into Folder" : "Open", action: #selector(openClicked), keyEquivalent: "").target = self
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

/// Return or ⌘↓ goes into the selected folder; ⌘↑ goes up. Same keys as Finder.
@MainActor
final class FilesOutlineView: NSOutlineView {
    var onEnter: (() -> Void)?
    var onUp: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 36, 76: onEnter?()                       // Return, Enter
        case 125 where command: onEnter?()            // ⌘↓
        case 126 where command: onUp?()               // ⌘↑
        default: super.keyDown(with: event)
        }
    }
}

/// "‹  ~ › dev › dork": back button and clickable path from the workspace folder to the current one.
/// When space is tight, the middle folders drop out first.
@MainActor
final class PathBar: NSView {
    var onNavigate: ((URL) -> Void)?

    private let back = Theme.iconButton("chevron.left", tooltip: "Up one folder (⌘↑)", action: #selector(backClicked), target: nil)
    private let stack = NSStackView()
    private var current: URL?
    private var base: URL?

    override init(frame: NSRect) {
        super.init(frame: frame)
        back.target = self
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.detachesHiddenViews = true
        for view in [back, stack] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: leadingAnchor),
            back.centerYAnchor.constraint(equalTo: centerYAnchor),
            back.widthAnchor.constraint(equalToConstant: 20),
            back.heightAnchor.constraint(equalToConstant: 20),
            stack.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 2),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(base: URL, current: URL) {
        self.base = base
        self.current = current
        back.isEnabled = current.path != base.path
        back.alphaValue = back.isEnabled ? 1 : 0.35
        for view in stack.arrangedSubviews { stack.removeView(view) }

        var folders = [base]
        let relative = current.path.dropFirst(base.path.count).split(separator: "/")
        var url = base
        for part in relative {
            url = url.appendingPathComponent(String(part))
            folders.append(url)
        }
        for (index, folder) in folders.enumerated() {
            if index > 0 {
                let separator = Theme.label("›", size: 12, color: Theme.faint)
                stack.addArrangedSubview(separator)
                stack.setVisibilityPriority(index == folders.count - 1 ? .mustHold : .init(rawValue: 100 + Float(index)), for: separator)
            }
            let isCurrent = index == folders.count - 1
            let name = folder.path == NSHomeDirectory() ? "~" : folder.lastPathComponent
            let button = ClosureButton(title: name) { [weak self] in self?.onNavigate?(folder) }
            button.isBordered = false
            button.attributedTitle = NSAttributedString(string: name, attributes: [
                .font: Theme.mono(11.5, isCurrent ? .semibold : .regular),
                .foregroundColor: isCurrent ? Theme.text : Theme.muted,
            ])
            button.toolTip = Format.path(folder.path)
            button.lineBreakMode = .byTruncatingMiddle
            button.setContentCompressionResistancePriority(isCurrent ? .defaultHigh : .defaultLow, for: .horizontal)
            stack.addArrangedSubview(button)
            // Keep the workspace folder and the current folder; drop the middle ones first.
            let priority: NSStackView.VisibilityPriority = index == 0 || isCurrent ? .mustHold : .init(rawValue: 100 + Float(index))
            stack.setVisibilityPriority(priority, for: button)
        }
    }

    @objc private func backClicked() {
        guard let current, let base, current.path != base.path else { return }
        onNavigate?(current.deletingLastPathComponent())
    }
}

/// One row: icon, name, and in search results where the match is.
@MainActor
final class FileCellView: NSTableCellView {
    private let icon = NSImageView()
    private let name = Theme.label("", size: 12.5)
    private let location = Theme.label("", size: 11, color: Theme.faint, mono: true)

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        icon.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        imageView = icon
        textField = name
        location.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        for view in [icon, name, location] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            location.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 6),
            location.centerYAnchor.constraint(equalTo: centerYAnchor),
            location.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(node: FilesPanelViewController.Node, location text: String) {
        let fileName = node.url.lastPathComponent
        name.stringValue = fileName
        name.textColor = fileName.hasPrefix(".") ? Theme.muted : Theme.text
        location.stringValue = text
        icon.image = NSImage(systemSymbolName: node.isDirectory ? "folder.fill" : "doc", accessibilityDescription: nil)
        icon.contentTintColor = node.isDirectory ? Theme.accent : Theme.muted
        toolTip = Format.path(node.url.path)
    }
}

/// Finds files and folders whose name contains the query, under one folder, in the background.
///
/// Lists files with ripgrep (fast, parallel, skips what .gitignore ignores) and falls back to
/// FileManager. Folders match too: any folder on a listed path whose name matches.
@MainActor
final class FileNameSearch {
    struct Match: Sendable {
        let url: URL
        let isDirectory: Bool
    }

    nonisolated static let maxResults = 300
    nonisolated private static let maxCandidates = 2000

    private let query: String
    private let folder: URL
    private let skipping: Set<String>
    private let completion: ([Match], Bool) -> Void
    private let state = SearchState()

    init(query: String, in folder: URL, skipping: Set<String>, completion: @escaping ([Match], Bool) -> Void) {
        self.query = query
        self.folder = folder
        self.skipping = skipping
        self.completion = completion
    }

    func cancel() { state.cancel() }

    func start() {
        let query = query, folder = folder, skipping = skipping, state = state
        DispatchQueue.global(qos: .userInitiated).async {
            let (matches, truncated) = Self.find(query: query, in: folder, skipping: skipping, state: state)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard !state.isCancelled else { return }
                    self.completion(matches, truncated)
                }
            }
        }
    }

    nonisolated private static func find(query: String, in folder: URL, skipping: Set<String>, state: SearchState) -> ([Match], Bool) {
        let needle = query.lowercased()
        var files: [String] = []
        var folders = Set<String>()
        var truncated = false
        let base = folder.path
        let baseLength = base.count + 1

        func consider(_ relative: String) {
            let parts = relative.split(separator: "/")
            guard let last = parts.last else { return }
            if last.lowercased().contains(needle) { files.append(relative) }
            // Folders along the path that match.
            var path = ""
            for part in parts.dropLast() {
                path = path.isEmpty ? String(part) : path + "/" + part
                if part.lowercased().contains(needle) { folders.insert(path) }
            }
        }

        if let rg = Tools.ripgrep {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: rg)
            process.arguments = ["--files", "--hidden"] + skipping.flatMap { ["--glob", "!\($0)"] } + ["."]
            process.currentDirectoryURL = folder
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            state.setProcess(process)
            guard (try? process.run()) != nil else { return ([], false) }
            var buffer = Data()
            let handle = pipe.fileHandleForReading
            outer: while !state.isCancelled {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                var start = buffer.startIndex
                while let newline = buffer[start...].firstIndex(of: 10) {
                    var line = String(decoding: buffer[start..<newline], as: UTF8.self)
                    start = buffer.index(after: newline)
                    if line.hasPrefix("./") { line.removeFirst(2) }
                    consider(line)
                    if files.count + folders.count >= maxCandidates { truncated = true; break outer }
                }
                buffer = Data(buffer[start...])
            }
            process.terminate()
        } else if let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator {
                if state.isCancelled { break }
                if skipping.contains(url.lastPathComponent) { enumerator.skipDescendants(); continue }
                let path = url.path
                guard path.count > baseLength else { continue }
                consider(String(path.dropFirst(baseLength)))
                if files.count + folders.count >= maxCandidates { truncated = true; break }
            }
        }

        // Best matches first: name starts with the query, then shallower paths, then folders.
        func rank(_ relative: String, _ isDirectory: Bool) -> (Int, Int, Int, String) {
            let name = (relative as NSString).lastPathComponent.lowercased()
            return (name.hasPrefix(needle) ? 0 : 1, relative.split(separator: "/").count, isDirectory ? 0 : 1, relative)
        }
        let all = folders.map { ($0, true) } + files.map { ($0, false) }
        let sorted = all.sorted { rank($0.0, $0.1) < rank($1.0, $1.1) }
        let top = sorted.prefix(maxResults).map { Match(url: folder.appendingPathComponent($0.0), isDirectory: $0.1) }
        return (Array(top), truncated || sorted.count > maxResults)
    }
}

/// Cancellation shared between the main thread and a background search.
final class SearchState: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func setProcess(_ process: Process) { lock.lock(); self.process = process; lock.unlock() }

    func cancel() {
        lock.lock()
        cancelled = true
        let running = process
        lock.unlock()
        if running?.isRunning == true { running?.terminate() }
    }
}

/// External tools Dork can use when they are installed.
enum Tools {
    nonisolated static let ripgrep: String? = ["/opt/homebrew/bin/rg", "/usr/local/bin/rg", "/usr/bin/rg"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
}

/// Watches a folder tree with FSEvents and reports changed paths on the main thread, batched.
@MainActor
final class FolderWatcher {
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void
    let path: String

    init(path: String, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        self.path = path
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
