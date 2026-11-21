import AppKit

/// Searches file contents in the active workspace with ripgrep (grep if ripgrep is missing).
@MainActor
final class FindPanelViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate, PanelFocusable {
    final class FileResult {
        let path: String
        var lines: [LineResult] = []
        init(path: String) { self.path = path }
    }

    final class LineResult {
        let path: String
        let line: Int
        let text: String
        init(path: String, line: Int, text: String) {
            self.path = path
            self.line = line
            self.text = text
        }
    }

    nonisolated private static let maxResults = 2000

    private let field = PanelStyle.searchField(placeholder: "Find in workspace")
    private let status = Theme.label("", size: 11, color: Theme.faint)
    private let outline = NSOutlineView()
    private var results: [FileResult] = []
    private var query = ""
    private var process: Process?
    private var searchID = 0

    override func loadView() {
        let root = NSView()
        field.delegate = self
        field.target = self
        field.action = #selector(searchChanged)
        field.sendsSearchStringImmediately = true

        PanelStyle.style(outline)
        outline.outlineTableColumn = outline.tableColumns.first
        outline.rowHeight = 20
        outline.indentationPerLevel = 10
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(openResult)
        outline.setDraggingSourceOperationMask(.copy, forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(openResult), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Copy “path:line”", action: #selector(copyLocation), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Insert Path in Terminal", action: #selector(insertPath), keyEquivalent: "").target = self
        outline.menu = menu

        let scroll = PanelStyle.scrollView(for: outline)
        for view in [field, status, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            status.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 6),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
        NotificationCenter.default.addObserver(self, selector: #selector(workspaceChanged), name: WorkspaceStore.didChange, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        updateStatus()
    }

    func focusPrimaryControl() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.view.window?.makeFirstResponder(self.field)
            }
        }
    }

    private var folder: String { WorkspaceStore.shared.activeWorkspace?.folder ?? NSHomeDirectory() }
    private var searchedFolder = ""

    @objc private func workspaceChanged() {
        if !query.isEmpty, searchedFolder != folder { search() } else { updateStatus() }
    }

    func controlTextDidChange(_ obj: Notification) { searchChanged() }

    @objc private func searchChanged() {
        let text = field.stringValue
        guard text != query else { return }
        query = text
        search()
    }

    private func search() {
        process?.terminate()
        process = nil
        searchID += 1
        results = []
        outline.reloadData()
        searchedFolder = folder
        guard query.count >= 2 else { updateStatus(); return }

        let id = searchID
        let task = Process()
        let rg = Tools.ripgrep
        if let rg {
            task.executableURL = URL(fileURLWithPath: rg)
            task.arguments = ["--line-number", "--no-heading", "--color", "never", "--smart-case", "--fixed-strings",
                              "--max-columns", "300", "--max-count", "50", "--", query, "."]
        } else {
            task.executableURL = URL(fileURLWithPath: "/usr/bin/grep")
            task.arguments = ["-rnIF", "--exclude-dir=.git", "--exclude-dir=node_modules", "--", query, "."]
        }
        task.currentDirectoryURL = URL(fileURLWithPath: searchedFolder)
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        status.stringValue = "Searching…"

        let root = searchedFolder
        pipe.fileHandleForReading.readabilityHandler = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var parsed: [(String, Int, String)] = []
            var buffer = Data()
            let handle = pipe.fileHandleForReading
            while parsed.count < Self.maxResults {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 10), parsed.count < Self.maxResults {
                    let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                    buffer = Data(buffer[buffer.index(after: newline)...])
                    let parts = line.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
                    guard parts.count == 3, let number = Int(parts[1]) else { continue }
                    var path = String(parts[0])
                    if path.hasPrefix("./") { path.removeFirst(2) }
                    parsed.append((root + "/" + path, number, parts[2].trimmingCharacters(in: .whitespaces)))
                }
            }
            let truncated = parsed.count >= Self.maxResults
            if truncated { task.terminate() }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.show(parsed, truncated: truncated, id: id) }
            }
        }
        do { try task.run(); process = task } catch { status.stringValue = "Search failed to start" }
    }

    private func show(_ parsed: [(String, Int, String)], truncated: Bool, id: Int) {
        guard id == searchID else { return }
        var byFile: [String: FileResult] = [:]
        var order: [FileResult] = []
        for (path, line, text) in parsed {
            let file = byFile[path] ?? { let f = FileResult(path: path); byFile[path] = f; order.append(f); return f }()
            file.lines.append(LineResult(path: path, line: line, text: text))
        }
        results = order
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        let count = parsed.count
        status.stringValue = count == 0
            ? "No matches in \(Format.path(searchedFolder))"
            : "\(count)\(truncated ? "+" : "") result\(count == 1 ? "" : "s") in \(order.count) file\(order.count == 1 ? "" : "s")"
        process = nil
    }

    private func updateStatus() {
        status.stringValue = query.count < 2 ? "Search file contents in \(Format.path(folder)) · smart case" : status.stringValue
    }

    // MARK: Outline

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let file = item as? FileResult { return file.lines.count }
        return item == nil ? results.count : 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let file = item as? FileResult { return file.lines[index] }
        return results[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { item is FileResult }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { ThemedRowView() }

    /// Drag a result into a terminal (types the path), Finder or other apps.
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        let path = (item as? FileResult)?.path ?? (item as? LineResult)?.path
        return path.map { URL(fileURLWithPath: $0) as NSURL }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("FindCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = Theme.label("", size: 12)
            cell.textField = text
            cell.addSubview(text)
            text.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }()
        if let file = item as? FileResult {
            let relative = file.path.hasPrefix(searchedFolder + "/") ? String(file.path.dropFirst(searchedFolder.count + 1)) : file.path
            cell.textField?.attributedStringValue = NSAttributedString(string: relative, attributes: [.font: Theme.font(12, .semibold), .foregroundColor: Theme.text])
            cell.toolTip = file.path
        } else if let line = item as? LineResult {
            cell.textField?.attributedStringValue = highlighted(line)
            cell.toolTip = "\(Format.path(line.path)):\(line.line)"
        }
        return cell
    }

    private func highlighted(_ line: LineResult) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "\(line.line)  ", attributes: [.font: Theme.mono(11), .foregroundColor: Theme.faint])
        let body = NSMutableAttributedString(string: line.text, attributes: [.font: Theme.mono(11.5), .foregroundColor: Theme.muted])
        let caseSensitive = query != query.lowercased()
        var range = line.text.startIndex..<line.text.endIndex
        while let match = line.text.range(of: query, options: caseSensitive ? [] : .caseInsensitive, range: range) {
            body.addAttributes([.foregroundColor: Theme.working, .backgroundColor: Theme.working.withAlphaComponent(0.18)], range: NSRange(match, in: line.text))
            range = match.upperBound..<line.text.endIndex
        }
        result.append(body)
        return result
    }

    // MARK: Actions

    private var target: Any? {
        let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
        return outline.item(atRow: row)
    }

    private var targetPath: String? { (target as? LineResult)?.path ?? (target as? FileResult)?.path }

    @objc private func openResult() {
        if let file = target as? FileResult, outline.clickedRow >= 0, NSApp.currentEvent?.clickCount ?? 0 >= 2 {
            outline.isItemExpanded(file) ? outline.collapseItem(file) : outline.expandItem(file)
            return
        }
        guard let path = targetPath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    @objc private func copyLocation() {
        guard let path = targetPath else { return }
        let location = (target as? LineResult).map { "\(path):\($0.line)" } ?? path
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(location, forType: .string)
    }

    @objc private func insertPath() {
        guard let path = targetPath, let tab = WorkspaceStore.shared.activeTab else { return }
        tab.surface.insertPlainText(AgentMonitor.shellQuote(path) + " ")
        view.window?.makeFirstResponder(tab.surface)
    }
}
