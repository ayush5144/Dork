import AppKit
import CoreServices

/// Folder tree of the active workspace, live through FSEvents, with a name search on top.
///
/// The search covers the workspace folder, or one folder chosen with the magnifying glass
/// on the selected folder's row. While searching, the tree is replaced by the matches;
/// clearing the search brings the tree back.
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

    private let searchField = PanelStyle.searchField(placeholder: "Search files")
    private let scopeLabel = Theme.label("", size: 11.5, color: Theme.muted, mono: true)
    private let clearScopeButton = Theme.iconButton("xmark.circle.fill", tooltip: "Search the whole workspace", action: #selector(clearScope), target: nil)
    private let deepToggle = NSButton(title: "Deep", target: nil, action: nil)
    private let outline = NSOutlineView()
    private var root: Node?
    private var watcher: FolderWatcher?

    /// Folder the search covers; nil means the workspace folder.
    private var scope: URL?
    private var query = ""
    /// Matches, and in deep search the section headings between them.
    private var results: [AnyObject] = []
    private var searchStatus = ""
    private var isSearching: Bool { !query.isEmpty }
    private var search: FileNameSearch?

    override func loadView() {
        let rootView = NSView()
        searchField.delegate = self
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.sendsSearchStringImmediately = true
        clearScopeButton.target = self
        deepToggle.setButtonType(.pushOnPushOff)
        deepToggle.isBordered = false
        deepToggle.wantsLayer = true
        deepToggle.layer?.cornerRadius = 5
        deepToggle.layer?.borderWidth = 1
        deepToggle.font = Theme.font(11, .semibold)
        deepToggle.state = Settings.deepFileSearch ? .on : .off
        deepToggle.target = self
        deepToggle.action = #selector(deepToggled)
        deepToggle.toolTip = "Deep search: also look inside every subfolder"
        deepToggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        styleDeepToggle()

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
        for view in [searchField, deepToggle, scopeLabel, clearScopeButton, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            rootView.addSubview(view)
        }
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 10),
            deepToggle.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            deepToggle.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -10),
            deepToggle.widthAnchor.constraint(equalToConstant: 46),
            deepToggle.heightAnchor.constraint(equalToConstant: 22),
            searchField.trailingAnchor.constraint(equalTo: deepToggle.leadingAnchor, constant: -6),
            scopeLabel.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scopeLabel.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 12),
            clearScopeButton.centerYAnchor.constraint(equalTo: scopeLabel.centerYAnchor),
            clearScopeButton.leadingAnchor.constraint(equalTo: scopeLabel.trailingAnchor, constant: 4),
            clearScopeButton.trailingAnchor.constraint(lessThanOrEqualTo: rootView.trailingAnchor, constant: -10),
            clearScopeButton.widthAnchor.constraint(equalToConstant: 16),
            clearScopeButton.heightAnchor.constraint(equalToConstant: 16),
            scroll.topAnchor.constraint(equalTo: scopeLabel.bottomAnchor, constant: 6),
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
        WorkspaceStore.shared.activeWorkspace.map { URL(fileURLWithPath: $0.folder) }
    }

    @objc private func workspaceChanged() {
        guard view.window != nil, let folder = workspaceFolder else { return }
        if root?.url == folder, watcher != nil { return }
        root = Node(url: folder, isDirectory: true)
        scope = nil
        watcher = FolderWatcher(path: folder.path) { [weak self] paths in self?.filesChanged(paths) }
        if isSearching { runSearch() } else { outline.reloadData() }
        updateScope()
    }

    // MARK: Search

    func controlTextDidChange(_ obj: Notification) { searchChanged() }

    private var pendingSearch: DispatchWorkItem?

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
        deepToggle.toolTip = on ? "Deep search is on: searching every subfolder too" : "Deep search is off: searching only this folder"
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
        guard isSearching, let folder = scope ?? workspaceFolder else {
            searchStatus = ""
            outline.reloadData()
            updateScope()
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
            searchStatus = matches.isEmpty ? "No matches in this folder" : "\(matches.count) match\(matches.count == 1 ? "" : "es")"
            outline.reloadData()
            updateScope()
        }
    }

    /// Searches the folder and everything inside it. Matches directly in the folder come first.
    private func runDeepSearch(in folder: URL) {
        searchStatus = "Searching…"
        // Show the (empty) results list right away so the tree and the data never disagree.
        outline.reloadData()
        updateScope()
        // Name search also skips macOS's own Library and Trash folders (millions of system files).
        let search = FileNameSearch(query: query, in: folder, skipping: Self.hidden.union(["Library", ".Trash"])) { [weak self] matches, truncated in
            guard let self else { return }
            // "In this folder" always comes from reading the folder itself: the deep scan stops after a
            // few thousand candidates and lists files in no fixed order, so it can miss top-level items.
            let needle = self.query.lowercased()
            let direct = self.children(of: Node(url: folder, isDirectory: true))
                .filter { $0.url.lastPathComponent.lowercased().contains(needle) }
            let deeper = matches
                .filter { $0.url.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL }
                .map { Node(url: $0.url, isDirectory: $0.isDirectory) }
            let nodes = direct + deeper
            var items: [AnyObject] = []
            if !direct.isEmpty { items.append(SectionHeader("In this folder")); items += direct }
            if !deeper.isEmpty { items.append(SectionHeader("In subfolders")); items += deeper }
            self.results = items
            self.searchStatus = nodes.isEmpty
                ? "No matches"
                : "\(direct.count) here · \(deeper.count)\(truncated ? "+" : "") in subfolders"
            self.outline.reloadData()
            self.updateScope()
        }
        self.search = search
        search.start()
    }

    /// Search only inside this folder.
    private func setScope(_ folder: URL) {
        scope = folder
        updateScope()
        if isSearching { runSearch() }
        focusSearch()
    }

    @objc private func clearScope() {
        scope = nil
        updateScope()
        if isSearching { runSearch() }
    }

    private func updateScope() {
        let folder = scope ?? workspaceFolder
        let name = folder.map { $0.path == NSHomeDirectory() ? "~" : $0.lastPathComponent } ?? ""
        searchField.placeholderString = scope == nil ? "Search files in \(name)" : "Search in \(name)"
        var text = folder.map { Format.path($0.path) } ?? ""
        if isSearching, !searchStatus.isEmpty { text += " · \(searchStatus)" }
        scopeLabel.stringValue = text
        scopeLabel.textColor = scope == nil ? Theme.muted : Theme.accent
        clearScopeButton.isHidden = scope == nil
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

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { item is Node }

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
        // In search results, show where each match is (relative to the searched folder).
        var location = ""
        if isSearching, outlineView.parent(forItem: node) == nil, let base = scope ?? workspaceFolder {
            let parent = node.url.deletingLastPathComponent().path
            location = parent == base.path ? "" : String(parent.dropFirst(base.path.count + 1))
        }
        cell.configure(node: node, location: location)
        cell.onSearch = { [weak self, weak node] in if let node { self?.setScope(node.url) } }
        cell.showsSearch = node.isDirectory && outlineView.row(forItem: node) == outlineView.selectedRow && outlineView.selectedRow >= 0
        return cell
    }

    /// The magnifying glass appears on the selected folder only.
    func outlineViewSelectionDidChange(_ notification: Notification) {
        let selected = outline.selectedRow
        outline.enumerateAvailableRowViews { rowView, row in
            guard let cell = rowView.view(atColumn: 0) as? FileCellView,
                  let node = self.outline.item(atRow: row) as? Node else { return }
            cell.showsSearch = row == selected && node.isDirectory
        }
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
        guard let node = targetNode else { return }
        menu.addItem(withTitle: "Open", action: #selector(openClicked), keyEquivalent: "").target = self
        if node.isDirectory {
            menu.addItem(withTitle: "Search in This Folder", action: #selector(searchInFolder), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Insert Path in Terminal", action: #selector(insertPath), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open New Tab Here", action: #selector(newTabHere), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Copy Path", action: #selector(copyPath), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reveal in Finder", action: #selector(reveal), keyEquivalent: "").target = self
    }

    @objc private func searchInFolder() {
        guard let node = targetNode, node.isDirectory else { return }
        setScope(node.url)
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

/// One row: icon, name, where it is (in search results), and a search button on the selected folder.
@MainActor
final class FileCellView: NSTableCellView {
    var onSearch: (() -> Void)?
    var showsSearch = false { didSet { searchButton.isHidden = !showsSearch } }

    private let icon = NSImageView()
    private let name = Theme.label("", size: 12.5)
    private let location = Theme.label("", size: 11, color: Theme.faint, mono: true)
    private let searchButton = Theme.iconButton("magnifyingglass", tooltip: "Search in this folder", action: #selector(searchClicked), target: nil)

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        icon.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        imageView = icon
        textField = name
        searchButton.target = self
        searchButton.isHidden = true
        searchButton.contentTintColor = Theme.text
        location.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        for view in [icon, name, location, searchButton] as [NSView] {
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
            location.trailingAnchor.constraint(lessThanOrEqualTo: searchButton.leadingAnchor, constant: -4),
            searchButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            searchButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchButton.widthAnchor.constraint(equalToConstant: 20),
            searchButton.heightAnchor.constraint(equalToConstant: 20),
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

    @objc private func searchClicked() { onSearch?() }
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
