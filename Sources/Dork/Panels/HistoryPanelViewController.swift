import AppKit

/// Full Claude conversations read from disk. The list shows sessions started in the active
/// workspace's folder, with the active tab's live session first. Opening one shows the whole
/// conversation, searchable, and can resume it in a new tab.
@MainActor
final class HistoryPanelViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, PanelFocusable {
    private struct Item {
        let summary: TranscriptStore.Summary
        let isCurrentTab: Bool
    }

    // List mode
    private let listContainer = NSView()
    private let listStatus = Theme.label("", size: 11, color: Theme.faint)
    private let listTable = NSTableView()
    private var items: [Item] = []
    private var listedFolder = ""

    // Conversation mode
    private let conversationContainer = NSView()
    private let titleLabel = Theme.label("", size: 12.5, weight: .semibold)
    private let searchField = PanelStyle.searchField(placeholder: "Search this conversation")
    private let messageStatus = Theme.label("", size: 11, color: Theme.faint)
    private let messageTable = NSTableView()
    private var allMessages: [TranscriptStore.Message] = []
    private var shownMessages: [TranscriptStore.Message] = []
    private var openItem: Item?
    private var loadID = 0

    override func loadView() {
        let root = NSView()
        buildList()
        buildConversation()
        for container in [listContainer, conversationContainer] {
            root.addSubview(container)
            container.pin(to: root)
        }
        conversationContainer.isHidden = true
        view = root
        NotificationCenter.default.addObserver(self, selector: #selector(workspaceChanged), name: WorkspaceStore.didChange, object: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reloadList()
    }

    func focusPrimaryControl() {}

    @objc private func workspaceChanged() {
        guard view.window != nil, conversationContainer.isHidden else { return }
        if listedFolder != WorkspaceStore.shared.activeWorkspace?.folder { reloadList() }
    }

    // MARK: List

    private func buildList() {
        PanelStyle.style(listTable)
        listTable.rowHeight = 46
        listTable.dataSource = self
        listTable.delegate = self
        listTable.target = self
        listTable.action = #selector(openSelected)
        let refresh = Theme.iconButton("arrow.clockwise", tooltip: "Refresh", action: #selector(reloadList), target: self)
        let clear = Theme.iconButton("trash", tooltip: "Clear History…", action: #selector(showClearMenu(_:)), target: self)
        let scroll = PanelStyle.scrollView(for: listTable)
        for view in [listStatus, clear, refresh, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            listContainer.addSubview(view)
        }
        NSLayoutConstraint.activate([
            listStatus.topAnchor.constraint(equalTo: listContainer.topAnchor, constant: 10),
            listStatus.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor, constant: 12),
            listStatus.trailingAnchor.constraint(lessThanOrEqualTo: clear.leadingAnchor, constant: -6),
            clear.centerYAnchor.constraint(equalTo: listStatus.centerYAnchor),
            clear.trailingAnchor.constraint(equalTo: refresh.leadingAnchor, constant: -4),
            refresh.centerYAnchor.constraint(equalTo: listStatus.centerYAnchor),
            refresh.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: listStatus.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: listContainer.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: listContainer.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: listContainer.bottomAnchor),
        ])
    }

    @objc private func reloadList() {
        let folder = WorkspaceStore.shared.activeWorkspace?.folder ?? NSHomeDirectory()
        listedFolder = folder
        let current = WorkspaceStore.shared.activeTab?.agentSession
        let currentURL = current?.transcriptURL
        listStatus.stringValue = "Loading conversations…"
        DispatchQueue.global(qos: .userInitiated).async {
            var summaries = TranscriptStore.sessions(in: folder)
            var currentItem: TranscriptStore.Summary?
            if let currentURL {
                summaries.removeAll { $0.url == currentURL }
                let values = try? currentURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                currentItem = TranscriptStore.Summary(url: currentURL, sessionID: currentURL.deletingPathExtension().lastPathComponent,
                                                      title: TranscriptStore.title(of: currentURL),
                                                      modified: values?.contentModificationDate ?? Date(), size: values?.fileSize ?? 0)
            }
            let result = (currentItem.map { [Item(summary: $0, isCurrentTab: true)] } ?? []) + summaries.map { Item(summary: $0, isCurrentTab: false) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.showList(result, folder: folder) }
            }
        }
    }

    private func showList(_ result: [Item], folder: String) {
        guard folder == listedFolder else { return }
        items = result
        listTable.reloadData()
        listStatus.stringValue = items.isEmpty ? "No Claude conversations in \(Format.path(folder))" : "Conversations in \(Format.path(folder))"
    }

    @objc private func openSelected() {
        let row = listTable.clickedRow >= 0 ? listTable.clickedRow : listTable.selectedRow
        guard items.indices.contains(row) else { return }
        open(items[row])
    }

    // MARK: Clearing

    /// Time ranges in the Clear menu, like a browser's "Clear history".
    private enum ClearRange: Int, CaseIterable {
        case hour, day, week, month, all
        var title: String { ["Last Hour", "Last 24 Hours", "Last 7 Days", "Last 30 Days", "All Time"][rawValue] }
        /// For "Clear N conversations from …".
        var phrase: String { ["the last hour", "the last 24 hours", "the last 7 days", "the last 30 days", "all time"][rawValue] }
        var dates: ClosedRange<Date> {
            let seconds: [Double] = [3600, 86_400, 7 * 86_400, 30 * 86_400]
            return rawValue < seconds.count ? Date().addingTimeInterval(-seconds[rawValue])...Date.distantFuture : Date.distantPast...Date.distantFuture
        }
    }

    @objc private func showClearMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.addItem(NSMenuItem.sectionHeader(title: "Clear Conversations From"))
        for range in ClearRange.allCases {
            let item = NSMenuItem(title: range.title, action: #selector(clearRangeChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = range.rawValue
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let custom = NSMenuItem(title: "Custom Range…", action: #selector(chooseCustomRange), keyEquivalent: "")
        custom.target = self
        menu.addItem(custom)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func clearRangeChosen(_ sender: NSMenuItem) {
        guard let range = ClearRange(rawValue: sender.tag) else { return }
        confirmClear(range.dates, phrase: range.phrase)
    }

    /// Asks for a From and To date, then continues to the confirmation.
    @objc private func chooseCustomRange() {
        guard let window = view.window else { return }
        let calendar = Calendar.current
        func picker(_ date: Date) -> NSDatePicker {
            let picker = NSDatePicker()
            picker.datePickerStyle = .textFieldAndStepper
            picker.datePickerElements = .yearMonthDay
            picker.dateValue = date
            picker.maxDate = Date()
            return picker
        }
        let from = picker(calendar.date(byAdding: .day, value: -7, to: Date()) ?? Date())
        let to = picker(Date())
        let grid = NSGridView(views: [[NSTextField(labelWithString: "From:"), from], [NSTextField(labelWithString: "To:"), to]])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.frame = NSRect(x: 0, y: 0, width: 240, height: 56)

        let alert = NSAlert()
        alert.messageText = "Clear conversations from a custom range"
        alert.informativeText = "Conversations last active between these days, both included."
        alert.accessoryView = grid
        alert.addButton(withTitle: "Continue")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let start = calendar.startOfDay(for: min(from.dateValue, to.dateValue))
            let endDay = calendar.startOfDay(for: max(from.dateValue, to.dateValue))
            let end = calendar.date(byAdding: .day, value: 1, to: endDay)?.addingTimeInterval(-1) ?? endDay
            let format = DateFormatter()
            format.dateStyle = .medium
            let phrase = start == endDay ? format.string(from: start) : "\(format.string(from: start)) to \(format.string(from: endDay))"
            // Let the first sheet close before the next one opens.
            DispatchQueue.main.async { self.confirmClear(start...end, phrase: phrase) }
        }
    }

    /// Counts what would be cleared, then asks. The active workspace's folder by default,
    /// with a checkbox to include every other folder.
    private func confirmClear(_ dates: ClosedRange<Date>, phrase: String) {
        let folder = listedFolder.isEmpty ? NSHomeDirectory() : listedFolder
        let running = HistoryCleaner.runningSessionIDs()
        DispatchQueue.global(qos: .userInitiated).async {
            let all = HistoryCleaner.allConversations()
            let everywhere = HistoryCleaner.matching(all, in: dates, directory: nil, running: running)
            let here = HistoryCleaner.matching(all, in: dates, directory: folder, running: running)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.askToClear(here: here, everywhere: everywhere, folder: folder, phrase: phrase) }
            }
        }
    }

    private func askToClear(here: [HistoryCleaner.Conversation], everywhere: [HistoryCleaner.Conversation], folder: String, phrase: String) {
        guard let window = view.window else { return }
        let others = everywhere.count - here.count
        let alert = NSAlert()
        func plural(_ count: Int) -> String { count == 1 ? "1 conversation" : "\(count) conversations" }
        guard !everywhere.isEmpty else {
            alert.messageText = "Nothing to clear"
            alert.informativeText = "No conversations from \(phrase), in any folder."
            alert.beginSheetModal(for: window)
            return
        }
        alert.messageText = here.isEmpty ? "Clear conversations from \(phrase)?" : "Clear \(plural(here.count)) from \(phrase)?"
        alert.informativeText = (here.isEmpty ? "None in \(Format.path(folder)). " : "From \(Format.path(folder)). ")
            + "They move to the Trash, so you can put them back; Claude can't resume them from there. Conversations running right now are kept."
        var otherFolders: NSButton?
        if others > 0 {
            let box = NSButton(checkboxWithTitle: "Also clear other folders (\(plural(others)))", target: nil, action: nil)
            box.state = here.isEmpty ? .on : .off
            alert.accessoryView = box
            otherFolders = box
        }
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let chosen = otherFolders?.state == .on ? everywhere : here
            guard !chosen.isEmpty else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                HistoryCleaner.moveToTrash(chosen)
                DispatchQueue.main.async { MainActor.assumeIsolated { self.reloadList() } }
            }
        }
    }

    // MARK: Conversation

    private func buildConversation() {
        let back = Theme.iconButton("chevron.left", tooltip: "All conversations", action: #selector(backToList), target: self)
        let resume = NSButton(title: "Resume in New Tab", target: self, action: #selector(resumeOpen))
        resume.bezelStyle = .push
        resume.controlSize = .small
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(filterMessages)

        PanelStyle.style(messageTable)
        messageTable.usesAutomaticRowHeights = true
        messageTable.dataSource = self
        messageTable.delegate = self
        messageTable.selectionHighlightStyle = .none
        let scroll = PanelStyle.scrollView(for: messageTable)

        for view in [back, titleLabel, resume, searchField, messageStatus, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            conversationContainer.addSubview(view)
        }
        NSLayoutConstraint.activate([
            back.topAnchor.constraint(equalTo: conversationContainer.topAnchor, constant: 8),
            back.leadingAnchor.constraint(equalTo: conversationContainer.leadingAnchor, constant: 6),
            back.widthAnchor.constraint(equalToConstant: 22),
            titleLabel.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 4),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: conversationContainer.trailingAnchor, constant: -10),
            searchField.topAnchor.constraint(equalTo: back.bottomAnchor, constant: 8),
            searchField.leadingAnchor.constraint(equalTo: conversationContainer.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: conversationContainer.trailingAnchor, constant: -10),
            messageStatus.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            messageStatus.leadingAnchor.constraint(equalTo: conversationContainer.leadingAnchor, constant: 12),
            resume.centerYAnchor.constraint(equalTo: messageStatus.centerYAnchor),
            resume.trailingAnchor.constraint(equalTo: conversationContainer.trailingAnchor, constant: -10),
            messageStatus.trailingAnchor.constraint(lessThanOrEqualTo: resume.leadingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: resume.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: conversationContainer.leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: conversationContainer.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: conversationContainer.bottomAnchor),
        ])
    }

    private func open(_ item: Item) {
        openItem = item
        titleLabel.stringValue = item.summary.title
        titleLabel.toolTip = item.summary.title
        searchField.stringValue = ""
        allMessages = []
        shownMessages = []
        messageTable.reloadData()
        messageStatus.stringValue = "Loading…"
        listContainer.isHidden = true
        conversationContainer.isHidden = false
        loadID += 1
        let id = loadID
        let url = item.summary.url
        DispatchQueue.global(qos: .userInitiated).async {
            let messages = TranscriptStore.messages(in: url)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.showMessages(messages, id: id) }
            }
        }
    }

    private func showMessages(_ messages: [TranscriptStore.Message], id: Int) {
        guard id == loadID else { return }
        allMessages = messages
        filterMessages()
        if !shownMessages.isEmpty { messageTable.scrollRowToVisible(shownMessages.count - 1) }
    }

    @objc private func backToList() {
        conversationContainer.isHidden = true
        listContainer.isHidden = false
        openItem = nil
        allMessages = []
        shownMessages = []
        messageTable.reloadData()
        reloadList()
    }

    func controlTextDidChange(_ obj: Notification) { filterMessages() }

    @objc private func filterMessages() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        shownMessages = query.isEmpty ? allMessages : allMessages.filter { $0.text.localizedCaseInsensitiveContains(query) }
        messageTable.reloadData()
        let you = allMessages.filter { $0.role == .user }.count
        messageStatus.stringValue = query.isEmpty
            ? "\(you) prompt\(you == 1 ? "" : "s") · \(allMessages.count) entries"
            : "\(shownMessages.count) match\(shownMessages.count == 1 ? "" : "es")"
    }

    @objc private func resumeOpen() {
        guard let item = openItem else { return }
        // The config folder is two levels up from the transcript: <config>/projects/<folder>/<id>.jsonl
        let config = item.summary.url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        let defaultConfig = NSHomeDirectory() + "/.claude"
        let command = AgentMonitor.resumeCommand(sessionID: item.summary.sessionID, configDirectory: config == defaultConfig ? nil : config)
        WorkspaceStore.shared.addTab(cwd: listedFolder, initialInput: command)
    }

    // MARK: Tables

    func numberOfRows(in tableView: NSTableView) -> Int { tableView === listTable ? items.count : shownMessages.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ThemedRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        tableView === listTable ? listCell(items[row]) : messageCell(shownMessages[row])
    }

    private func listCell(_ item: Item) -> NSView {
        let cell = NSView()
        let title = Theme.label(item.summary.title, size: 12.5, weight: .medium)
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.summary.size), countStyle: .file)
        let meta = Theme.label((item.isCurrentTab ? "This tab · " : "") + "\(Format.date(item.summary.modified)) · \(size)", size: 11,
                               color: item.isCurrentTab ? Theme.accent : Theme.faint)
        for view in [title, meta] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: cell.topAnchor, constant: 6),
            title.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            title.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
            meta.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 2),
            meta.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            meta.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
        ])
        cell.toolTip = item.summary.title
        return cell
    }

    private func messageCell(_ message: TranscriptStore.Message) -> NSView {
        let cell = NSTableCellView()
        if message.role == .tool {
            let label = Theme.label("⏺ \(message.text)", size: 11, color: Theme.faint, mono: true)
            cell.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: cell.topAnchor, constant: 1),
                label.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -1),
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 22),
                label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -10),
            ])
            return cell
        }
        let isUser = message.role == .user
        let role = Theme.label(isUser ? "You" : "Claude", size: 11, weight: .semibold, color: isUser ? Theme.accent : Theme.claude)
        let text = NSTextField(wrappingLabelWithString: message.text)
        text.font = Theme.font(12.5)
        text.textColor = isUser ? Theme.text : Theme.textSecondary
        text.isSelectable = true
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [role, text] {
            view.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            role.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
            role.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            text.topAnchor.constraint(equalTo: role.bottomAnchor, constant: 2),
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            text.bottomAnchor.constraint(equalTo: cell.bottomAnchor, constant: -4),
        ])
        return cell
    }
}
