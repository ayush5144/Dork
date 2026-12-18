import AppKit
import GhosttyKit

/// One terminal: an NSView that libghostty draws into with Metal and that forwards
/// keyboard, mouse and focus events to it.
@MainActor
final class TerminalSurfaceView: NSView, @preconcurrency NSTextInputClient {
    /// The libghostty surface. Read from libghostty's callback threads, so not actor-isolated.
    nonisolated(unsafe) private(set) var surface: ghostty_surface_t?
    /// Passed to libghostty as userdata and resolved through SurfaceRegistry. Never reused.
    nonisolated(unsafe) private(set) var token = 0

    var onTitleChange: ((String) -> Void)?
    var onPwdChange: ((String) -> Void)?
    var onNotification: ((String, String) -> Void)?
    var onBell: (() -> Void)?
    var onUserInput: (() -> Void)?
    var onFocus: (() -> Void)?
    var onProcessExit: (() -> Void)?
    /// Find in terminal: started (with the text, possibly empty), ended, total matches, selected match (0-based, -1 none).
    var onSearchStart: ((String) -> Void)?
    var onSearchEnd: (() -> Void)?
    var onSearchTotal: ((Int) -> Void)?
    var onSearchSelected: ((Int) -> Void)?

    private var markedText = NSMutableAttributedString()
    private var mouseCursor: NSCursor = .iBeam
    /// The shell's folder, as last reported; relative paths ⌘-clicked in the output start here.
    private(set) var currentDirectory: String?
    /// Non-nil only while handling keyDown; collects text the input method commits.
    private var keyTextAccumulator: [String]?
    private var trackingArea: NSTrackingArea?
    /// False while the tab is not on screen. Hidden terminals keep running but stop drawing.
    private var isShown = true

    /// - Parameters:
    ///   - tabID: exported to the shell as `DORK_TAB_ID`, so Dork can tell which tab a process belongs to.
    ///   - paneID: exported as `DORK_PANE_ID`: which pane of the tab (to restore Claude in the right pane).
    ///   - initialInput: typed into the shell once it starts (for example `claude --resume <id>`).
    init(workingDirectory: String, tabID: UUID, paneID: UUID? = nil, initialInput: String? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        token = SurfaceRegistry.shared.register(self)
        // Files dropped on the terminal (from Finder or Dork's Files panel) are typed as quoted paths.
        registerForDraggedTypes([.fileURL, .string, .png, .tiff])
        createSurface(workingDirectory: workingDirectory, tabID: tabID, paneID: paneID, initialInput: initialInput)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        SurfaceRegistry.shared.remove(token)
        if let surface { ghostty_surface_free(surface) }
    }

    private func createSurface(workingDirectory: String, tabID: UUID, paneID: UUID?, initialInput: String?) {
        guard let app = GhosttyRuntime.shared.app else { return }
        var config = ghostty_surface_config_new()
        config.platform_tag = GHOSTTY_PLATFORM_MACOS
        config.platform = ghostty_platform_u(macos: ghostty_platform_macos_s(nsview: Unmanaged.passUnretained(self).toOpaque()))
        config.userdata = UnsafeMutableRawPointer(bitPattern: token)
        config.scale_factor = Double(NSScreen.main?.backingScaleFactor ?? 2)
        config.context = GHOSTTY_SURFACE_CONTEXT_TAB

        // C strings that must stay alive until ghostty_surface_new returns.
        let cwd = strdup(workingDirectory)
        let input = initialInput.map { strdup($0) }
        // DORK_TAB_ID tells Dork which tab a process belongs to; the rest load Dork's zsh setup (ClaudeHooks).
        let variables = [("DORK_TAB_ID", tabID.uuidString)] + (paneID.map { [("DORK_PANE_ID", $0.uuidString)] } ?? [])
            + ClaudeHooks.shellEnvironment
        let cStrings = variables.map { (strdup($0.0), strdup($0.1)) }
        defer {
            free(cwd)
            if let input { free(input) }
            for (key, value) in cStrings { free(key); free(value) }
        }

        var env = cStrings.map { ghostty_env_var_s(key: $0.0, value: $0.1) }
        config.working_directory = UnsafePointer(cwd)
        if let input { config.initial_input = UnsafePointer(input) }
        surface = env.withUnsafeMutableBufferPointer { buffer in
            config.env_vars = buffer.baseAddress
            config.env_var_count = buffer.count
            return ghostty_surface_new(app, &config)
        }
        if let surface { SurfaceRegistry.shared.setSurface(surface, for: token) }
    }

    // MARK: - Events from libghostty (main thread)

    func titleDidChange(_ title: String) { onTitleChange?(title) }
    func pwdDidChange(_ pwd: String) {
        currentDirectory = pwd
        onPwdChange?(pwd)
    }
    func didReceiveNotification(title: String, body: String) { onNotification?(title, body) }
    func bellDidRing() { onBell?() }
    func processDidExit() { onProcessExit?() }
    func searchDidStart(_ needle: String) { onSearchStart?(needle) }
    func searchDidEnd() { onSearchEnd?() }
    func searchTotalDidChange(_ total: Int) { onSearchTotal?(total) }
    func searchSelectionDidChange(_ index: Int) { onSearchSelected?(index) }

    /// The pointer libghostty asks for: a hand over a link while ⌘ is held, an I-beam over text…
    func setMouseShape(_ shape: ghostty_action_mouse_shape_e) {
        let cursor: NSCursor = switch shape {
        case GHOSTTY_MOUSE_SHAPE_POINTER: .pointingHand
        case GHOSTTY_MOUSE_SHAPE_TEXT: .iBeam
        case GHOSTTY_MOUSE_SHAPE_VERTICAL_TEXT: .iBeamCursorForVerticalLayout
        case GHOSTTY_MOUSE_SHAPE_CROSSHAIR, GHOSTTY_MOUSE_SHAPE_CELL: .crosshair
        case GHOSTTY_MOUSE_SHAPE_CONTEXT_MENU: .contextualMenu
        case GHOSTTY_MOUSE_SHAPE_NOT_ALLOWED, GHOSTTY_MOUSE_SHAPE_NO_DROP: .operationNotAllowed
        case GHOSTTY_MOUSE_SHAPE_GRAB: .openHand
        case GHOSTTY_MOUSE_SHAPE_GRABBING: .closedHand
        case GHOSTTY_MOUSE_SHAPE_COPY: .dragCopy
        case GHOSTTY_MOUSE_SHAPE_ALIAS: .dragLink
        case GHOSTTY_MOUSE_SHAPE_COL_RESIZE, GHOSTTY_MOUSE_SHAPE_EW_RESIZE,
             GHOSTTY_MOUSE_SHAPE_E_RESIZE, GHOSTTY_MOUSE_SHAPE_W_RESIZE: .resizeLeftRight
        case GHOSTTY_MOUSE_SHAPE_ROW_RESIZE, GHOSTTY_MOUSE_SHAPE_NS_RESIZE,
             GHOSTTY_MOUSE_SHAPE_N_RESIZE, GHOSTTY_MOUSE_SHAPE_S_RESIZE: .resizeUpDown
        default: .arrow
        }
        mouseCursor = cursor
        window?.invalidateCursorRects(for: self)
        if let window, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { cursor.set() }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: mouseCursor)
    }

    /// Opens a link or path ⌘-clicked in this terminal: web and mail links in their app; files
    /// (images, videos, audio, documents…) in their default app; folders in Finder.
    ///
    /// Untrusted links (a program's OSC 8 hyperlinks, whose target can differ from the text shown) go
    /// through Ghostty's own rules (`FromGhostty/UntrustedURL.swift`, compiled from vendor/ghostty):
    /// web and mail links open, local files only if they can't run code, other schemes after asking.
    enum LinkSource {
        /// Found by the engine in the visible text (reported as kind "unknown").
        case shown
        /// An OSC 8 hyperlink a program wrote; its target can differ from the text shown.
        case program
        /// Text the engine itself asks to open (not from terminal output).
        case trusted
    }

    /// Like Ghostty's app: links with a scheme, and program links, are checked as written; a path
    /// shown in the text becomes a `file://` URL first (relative to the shell's folder, `:line`
    /// dropped). Both then go through Ghostty's rules, so images, videos, documents and folders
    /// open while apps and scripts are blocked.
    func open(link text: String, source: LinkSource) {
        switch source {
        case .trusted:
            if let url = Self.url(forLink: text, relativeTo: currentDirectory) { Self.launch(url) }
        case .program:
            openUntrusted(text)
        case .shown:
            openUntrusted(Self.untrustedTarget(forShown: text, relativeTo: currentDirectory))
        }
    }

    /// What a link shown in the text is checked as: itself if it has a scheme (or suspicious
    /// characters, so the check rejects it), else the file URL of the path.
    nonisolated static func untrustedTarget(forShown text: String, relativeTo directory: String?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if UntrustedURL.containsUnsafeCharacters(trimmed) { return trimmed }
        var path = (trimmed as NSString).expandingTildeInPath
        if !path.hasPrefix("/"), let directory { path = (directory as NSString).appendingPathComponent(path) }
        let file = URL(fileURLWithPath: stripLineNumber(path)).standardizedFileURL
        // An existing file wins over a "scheme": `notes.md:12` is a file and line, not a `notes.md:` link.
        if FileManager.default.fileExists(atPath: file.path) { return file.absoluteString }
        if URL(string: trimmed)?.scheme != nil { return trimmed }
        return file.absoluteString
    }

    private static func launch(_ url: URL) {
        #if DEBUG
        if let opener = linkOpener { opener(url); return }
        #endif
        NSWorkspace.shared.open(url)
    }

    private func openUntrusted(_ text: String) {
        let target = UntrustedURL(text)
        switch target.decision {
        case .allow(let url):
            Self.launch(url)
        case .confirm(let url):
            let handler = NSWorkspace.shared.urlForApplication(toOpen: url).map { "“\($0.deletingPathExtension().lastPathComponent)”" }
                ?? "its app"
            showLinkAlert(title: "Open link from terminal output?",
                          text: "\(target.displayString)\n\nIt opens in \(handler). Only continue if you trust where it goes.",
                          button: "Open Link") { Self.launch(url) }
        case .deny(let reason):
            showLinkAlert(title: "Dork blocked this link", text: "\(reason.message)\n\n\(target.displayString)", button: nil, then: nil)
        }
    }

    private func showLinkAlert(title: String, text: String, button: String?, then: (() -> Void)?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = text
        if let button { alert.addButton(withTitle: "Cancel"); alert.addButton(withTitle: button) } else { alert.addButton(withTitle: "OK") }
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            if button != nil, response == .alertSecondButtonReturn { then?() }
        }
    }

    #if DEBUG
    /// For self-tests: what an untrusted link would do, without opening anything.
    static func untrustedDecision(_ text: String) -> String {
        decision(UntrustedURL(text))
    }

    /// What ⌘-clicking this text, shown in a terminal in `directory`, would do.
    static func shownDecision(_ text: String, in directory: String?) -> String {
        decision(UntrustedURL(untrustedTarget(forShown: text, relativeTo: directory)))
    }

    private static func decision(_ target: UntrustedURL) -> String {
        switch target.decision {
        case .allow: "open"
        case .confirm: "ask"
        case .deny: "block"
        }
    }
    #endif

    /// - `/abs/path`, `~/path` → that file or folder.
    /// - `https://…`, `mailto:…`, `file:…` → as is.
    /// - `src/app.swift`, `./demo.mp4`, `notes.md:12` → relative to the shell's folder, if it exists there
    ///   (a trailing `:line` or `:line:col` from compiler output is dropped).
    /// - `example.com/page` → a website.
    nonisolated static func url(forLink text: String, relativeTo directory: String?) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            return URL(fileURLWithPath: stripLineNumber((trimmed as NSString).expandingTildeInPath))
        }
        // The schemes the terminal recognizes as links.
        let schemes = ["http", "https", "mailto", "ftp", "file", "ssh", "git", "tel", "magnet", "ipfs", "ipns", "gemini", "gopher", "news"]
        if let parsed = URL(string: trimmed), let scheme = parsed.scheme?.lowercased(), schemes.contains(scheme) { return parsed }
        if let directory {
            let path = stripLineNumber((directory as NSString).appendingPathComponent(trimmed))
            if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path).standardizedFileURL }
        }
        if trimmed.hasPrefix("./") || trimmed.hasPrefix("../") { return nil }
        return URL(string: "https://" + trimmed)
    }

    /// `file.swift:12:5` → `file.swift`, unless the name itself exists with the colon.
    nonisolated private static func stripLineNumber(_ path: String) -> String {
        guard !FileManager.default.fileExists(atPath: path),
              let range = path.range(of: #"(:\d+){1,2}$"#, options: .regularExpression) else { return path }
        return String(path[..<range.lowerBound])
    }

    #if DEBUG
    /// Self-tests catch opened links here instead of opening a browser.
    static var linkOpener: ((URL) -> Void)?
    var currentCursor: NSCursor { mouseCursor }
    #endif

    /// True if closing this terminal would kill something other than an idle shell.
    var needsConfirmBeforeClosing: Bool {
        guard let surface else { return false }
        return ghostty_surface_needs_confirm_quit(surface)
    }

    func performBinding(_ name: String) {
        guard let surface else { return }
        _ = ghostty_surface_binding_action(surface, name, UInt(name.utf8.count))
    }

    /// Types text into the terminal as if pasted, without a trailing newline.
    func insertPlainText(_ text: String) {
        guard let surface else { return }
        text.withCString { ghostty_surface_text(surface, $0, UInt(text.utf8.count)) }
    }

    // MARK: - Drag and drop

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        Self.dropText(from: sender.draggingPasteboard) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        acceptDrop(from: sender.draggingPasteboard)
    }

    /// Types the dropped files' paths (shell-quoted, space-separated) or dropped text at the cursor.
    @discardableResult
    func acceptDrop(from pasteboard: NSPasteboard) -> Bool {
        guard let text = Self.dropText(from: pasteboard) else { return false }
        insertPlainText(text)
        window?.makeFirstResponder(self)
        return true
    }

    /// `'/path/one' '/path/two' ` for files; plain text as is.
    static func dropText(from pasteboard: NSPasteboard) -> String? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls.map { AgentMonitor.shellQuote($0.path) }.joined(separator: " ") + " "
        }
        // An image dragged from an app (not a file): saved like a pasted image.
        if PastedImages.hasOnlyImage(pasteboard), let url = PastedImages.save(from: pasteboard) {
            return AgentMonitor.shellQuote(url.path) + " "
        }
        if let string = pasteboard.string(forType: .string), !string.isEmpty { return string }
        return nil
    }

    // MARK: - Size, scale, screen, visibility

    override var acceptsFirstResponder: Bool { true }

    func setShown(_ shown: Bool) {
        isShown = shown
        isHidden = !shown
        updateOcclusion()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateSurfaceSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let window {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contentsScale = window.backingScaleFactor
            CATransaction.commit()
        }
        updateContentScale()
        updateSurfaceSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        guard let window else { return }
        center.addObserver(self, selector: #selector(windowOcclusionChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        center.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenNotification, object: window)
        screenChanged()
        updateOcclusion()
    }

    @objc private func screenChanged() {
        guard let surface, let screen = window?.screen,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        else { return }
        ghostty_surface_set_display_id(surface, id.uint32Value)
        updateContentScale()
        updateSurfaceSize()
    }

    @objc private func windowOcclusionChanged() { updateOcclusion() }

    private func updateOcclusion() {
        guard let surface else { return }
        let windowVisible = window?.occlusionState.contains(.visible) ?? false
        ghostty_surface_set_occlusion(surface, isShown && windowVisible)
    }

    private func updateContentScale() {
        guard let surface, frame.width > 0, frame.height > 0 else { return }
        let backing = convertToBacking(frame)
        ghostty_surface_set_content_scale(surface, backing.width / frame.width, backing.height / frame.height)
    }

    private func updateSurfaceSize() {
        guard let surface else { return }
        let size = convertToBacking(bounds.size)
        guard size.width > 0, size.height > 0 else { return }
        ghostty_surface_set_size(surface, UInt32(size.width), UInt32(size.height))
    }

    // MARK: - Focus

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, let surface {
            ghostty_surface_set_focus(surface, true)
            onFocus?()
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted, let surface { ghostty_surface_set_focus(surface, false) }
        return accepted
    }

    // MARK: - Keyboard

    // Keyboard input follows the rules of Ghostty's own macOS app (the reference for how libghostty
    // expects keys: vendor/ghostty/macos/Sources/Ghostty/Surface View/SurfaceView_AppKit.swift):
    // - A key's text is only sent when it is real text. Enter, Tab, Escape, Backspace and other control
    //   characters are sent as keys with no text, so libghostty encodes them with their modifiers
    //   (Shift+Enter, Shift+Tab, Option+Backspace… in the keyboard mode Claude Code turns on).
    // - The modifiers that produced the text come from libghostty (`key_translation_mods`), so settings
    //   like Option-as-Alt are respected.
    // - While an input method is composing (Japanese, Korean…), stray control characters belong to it.
    // `--self-test keys` checks what programs receive for these keys.

    override func keyDown(with event: NSEvent) {
        onUserInput?()
        guard let surface else { interpretKeyEvents([event]); return }
        let translation = Self.translationEvent(for: event, surface: surface)
        let action = event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS
        let hadMarkedText = markedText.length > 0

        keyTextAccumulator = []
        defer { keyTextAccumulator = nil }
        interpretKeyEvents([translation])
        syncPreedit()

        let composing = markedText.length > 0 || hadMarkedText
        let texts = keyTextAccumulator ?? []

        // The input method committed its text with this key: send that text, and the key itself only
        // when it should still act in the terminal (arrows).
        if hadMarkedText, !texts.isEmpty {
            for text in texts where !Self.isComposingControl(text, composing: composing) { sendCommittedText(text) }
            if Self.actsAfterCommit(event) { sendKey(action, event: event, translation: translation, text: nil) }
            return
        }
        if !texts.isEmpty {
            for text in texts where !Self.isComposingControl(text, composing: composing) {
                sendKey(action, event: event, translation: translation, text: text)
            }
        } else {
            if Self.isComposingControl(event.characters, composing: composing) { return }
            sendKey(action, event: event, translation: translation, text: Self.terminalText(for: translation), composing: composing)
        }
    }

    override func keyUp(with event: NSEvent) {
        sendKey(GHOSTTY_ACTION_RELEASE, event: event, translation: nil, text: nil)
    }

    /// Keys AppKit would otherwise take for itself before they reach keyDown.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, surface != nil, window?.firstResponder === self else { return false }
        let flags = event.modifierFlags.intersection([.shift, .control, .option, .command])
        switch event.charactersIgnoringModifiers {
        case "\r" where flags.contains(.control):
            // Ctrl+Enter goes to the terminal, not to a context-menu shortcut.
            keyDown(with: event)
            return true
        case "/" where flags == .control:
            // Ctrl+/ is Ctrl+_ in terminals; AppKit would only beep.
            if let underscore = NSEvent.keyEvent(with: .keyDown, location: event.locationInWindow, modifierFlags: event.modifierFlags,
                                                 timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                                 characters: "_", charactersIgnoringModifiers: "_", isARepeat: event.isARepeat,
                                                 keyCode: event.keyCode) {
                keyDown(with: underscore)
                return true
            }
            return false
        default:
            return false
        }
    }

    override func flagsChanged(with event: NSEvent) {
        let flag: NSEvent.ModifierFlags? = switch event.keyCode {
        case 0x38, 0x3C: .shift
        case 0x3B, 0x3E: .control
        case 0x3A, 0x3D: .option
        case 0x37, 0x36: .command
        case 0x39: .capsLock
        default: nil
        }
        guard let flag, markedText.length == 0 else { return }
        // A press only if this key's own side is down; otherwise it's this side's release while
        // the other side is still held.
        var pressed = event.modifierFlags.contains(flag)
        if pressed {
            let raw = event.modifierFlags.rawValue
            switch event.keyCode {
            case 0x3C: pressed = raw & UInt(NX_DEVICERSHIFTKEYMASK) != 0
            case 0x3E: pressed = raw & UInt(NX_DEVICERCTLKEYMASK) != 0
            case 0x3D: pressed = raw & UInt(NX_DEVICERALTKEYMASK) != 0
            case 0x36: pressed = raw & UInt(NX_DEVICERCMDKEYMASK) != 0
            default: break
            }
        }
        sendKey(pressed ? GHOSTTY_ACTION_PRESS : GHOSTTY_ACTION_RELEASE, event: event, translation: nil, text: nil)
    }

    /// The event as libghostty wants it translated to text: with Option dropped when Option acts as Alt.
    /// Reuses the original event when nothing changes (input methods rely on that).
    private static func translationEvent(for event: NSEvent, surface: ghostty_surface_t) -> NSEvent {
        let translated = flags(from: ghostty_surface_key_translation_mods(surface, mods(event.modifierFlags)))
        var modifiers = event.modifierFlags
        for flag in [NSEvent.ModifierFlags.shift, .control, .option, .command] {
            if translated.contains(flag) { modifiers.insert(flag) } else { modifiers.remove(flag) }
        }
        guard modifiers != event.modifierFlags else { return event }
        return NSEvent.keyEvent(with: event.type, location: event.locationInWindow, modifierFlags: modifiers,
                                timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                characters: event.characters(byApplyingModifiers: modifiers) ?? "",
                                charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
                                isARepeat: event.isARepeat, keyCode: event.keyCode) ?? event
    }

    private func sendKey(_ action: ghostty_input_action_e, event: NSEvent, translation: NSEvent?, text: String?, composing: Bool = false) {
        guard let surface else { return }
        var key = ghostty_input_key_s()
        key.action = action
        key.keycode = UInt32(event.keyCode)
        key.mods = Self.mods(event.modifierFlags)
        // Control and command never produce text on macOS; assume the rest did.
        key.consumed_mods = Self.mods((translation ?? event).modifierFlags.subtracting([.control, .command]))
        key.composing = composing
        key.unshifted_codepoint = 0
        if event.type == .keyDown || event.type == .keyUp,
           let scalar = event.characters(byApplyingModifiers: [])?.unicodeScalars.first {
            key.unshifted_codepoint = scalar.value
        }
        if let text = Self.keyText(text) {
            text.withCString { pointer in
                key.text = pointer
                _ = ghostty_surface_key(surface, key)
            }
        } else {
            key.text = nil
            _ = ghostty_surface_key(surface, key)
        }
    }

    /// Text committed outside a key press (dictation, some input methods).
    private func sendCommittedText(_ text: String) {
        guard let surface, !text.isEmpty else { return }
        var key = ghostty_input_key_s()
        key.action = GHOSTTY_ACTION_PRESS
        key.mods = GHOSTTY_MODS_NONE
        key.consumed_mods = GHOSTTY_MODS_NONE
        text.withCString { pointer in
            key.text = pointer
            _ = ghostty_surface_key(surface, key)
        }
    }

    /// The key's text for libghostty, or nil for none: empty text and control characters (Enter, Tab,
    /// Escape, Backspace…) are left to libghostty to encode from the key and its modifiers.
    private static func keyText(_ text: String?) -> String? {
        guard let text, let first = text.unicodeScalars.first else { return nil }
        return first.value < 0x20 || first.value == 0x7F ? nil : text
    }

    /// A lone control character while an input method is composing belongs to the input method.
    private static func isComposingControl(_ text: String?, composing: Bool) -> Bool {
        guard composing, let text, text.unicodeScalars.count == 1, let scalar = text.unicodeScalars.first else { return false }
        return scalar.value < 0x20
    }

    /// After an input method commits, arrow keys still move the cursor (plain Left excepted:
    /// input methods already leave the caret in place).
    private static func actsAfterCommit(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 125, 124, 126: true // down, right, up
        case 123: !event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command])
        default: false
        }
    }

    private static func terminalText(for event: NSEvent) -> String? {
        guard let characters = event.characters else { return nil }
        if characters.unicodeScalars.count == 1, let scalar = characters.unicodeScalars.first {
            if scalar.value < 0x20 { return event.characters(byApplyingModifiers: event.modifierFlags.subtracting(.control)) }
            if (0xF700...0xF8FF).contains(scalar.value) { return nil }
        }
        return characters
    }

    private static func flags(from mods: ghostty_input_mods_e) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if mods.rawValue & GHOSTTY_MODS_SHIFT.rawValue != 0 { flags.insert(.shift) }
        if mods.rawValue & GHOSTTY_MODS_CTRL.rawValue != 0 { flags.insert(.control) }
        if mods.rawValue & GHOSTTY_MODS_ALT.rawValue != 0 { flags.insert(.option) }
        if mods.rawValue & GHOSTTY_MODS_SUPER.rawValue != 0 { flags.insert(.command) }
        return flags
    }

    private static func mods(_ flags: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        var mods = GHOSTTY_MODS_NONE.rawValue
        if flags.contains(.shift) { mods |= GHOSTTY_MODS_SHIFT.rawValue }
        if flags.contains(.control) { mods |= GHOSTTY_MODS_CTRL.rawValue }
        if flags.contains(.option) { mods |= GHOSTTY_MODS_ALT.rawValue }
        if flags.contains(.command) { mods |= GHOSTTY_MODS_SUPER.rawValue }
        if flags.contains(.capsLock) { mods |= GHOSTTY_MODS_CAPS.rawValue }
        return ghostty_input_mods_e(mods)
    }

    // MARK: - Edit menu

    @objc func copy(_ sender: Any?) { performBinding("copy_to_clipboard") }
    /// ⌘V. Text pastes as usual. Copied files paste as their paths; a copied image (a screenshot)
    /// is saved and pastes as its path, which Claude Code attaches as an image.
    @objc func paste(_ sender: Any?) { paste(from: NSPasteboard.general) }

    func paste(from pasteboard: NSPasteboard) {
        let types = pasteboard.types ?? []
        if !types.contains(.string) || types.contains(.fileURL) {
            if types.contains(.fileURL), let paths = Self.dropText(from: pasteboard) {
                insertPlainText(paths)
                return
            }
            if PastedImages.hasOnlyImage(pasteboard), let url = PastedImages.save(from: pasteboard) {
                insertPlainText(AgentMonitor.shellQuote(url.path) + " ")
                return
            }
        }
        performBinding("paste_from_clipboard")
    }
    @objc override func selectAll(_ sender: Any?) { performBinding("select_all") }

    // MARK: - Mouse

    override func updateTrackingAreas() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: self)
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        mouseButton(GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, event)
    }
    override func mouseUp(with event: NSEvent) { mouseButton(GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, event) }
    override func rightMouseDown(with event: NSEvent) { mouseButton(GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT, event) }
    override func rightMouseUp(with event: NSEvent) { mouseButton(GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT, event) }
    override func otherMouseDown(with event: NSEvent) { mouseButton(GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_MIDDLE, event) }
    override func otherMouseUp(with event: NSEvent) { mouseButton(GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_MIDDLE, event) }

    override func mouseMoved(with event: NSEvent) { mousePosition(event) }
    override func mouseDragged(with event: NSEvent) { mousePosition(event) }
    override func rightMouseDragged(with event: NSEvent) { mousePosition(event) }
    override func otherMouseDragged(with event: NSEvent) { mousePosition(event) }

    override func mouseExited(with event: NSEvent) {
        guard let surface else { return }
        ghostty_surface_mouse_pos(surface, -1, -1, Self.mods(event.modifierFlags))
    }

    private func mouseButton(_ state: ghostty_input_mouse_state_e, _ button: ghostty_input_mouse_button_e, _ event: NSEvent) {
        guard let surface else { return }
        mousePosition(event)
        _ = ghostty_surface_mouse_button(surface, state, button, Self.mods(event.modifierFlags))
    }

    private func mousePosition(_ event: NSEvent) {
        guard let surface else { return }
        let point = convert(event.locationInWindow, from: nil)
        ghostty_surface_mouse_pos(surface, point.x, bounds.height - point.y, Self.mods(event.modifierFlags))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let surface else { return }
        var x = event.scrollingDeltaX
        var y = event.scrollingDeltaY
        let precise = event.hasPreciseScrollingDeltas
        if precise { x *= 2; y *= 2 }

        let momentum: Int32 = switch event.momentumPhase {
        case .began: 1
        case .stationary: 2
        case .changed: 3
        case .ended: 4
        case .cancelled: 5
        case .mayBegin: 6
        default: 0
        }
        let mods: ghostty_input_scroll_mods_t = (precise ? 1 : 0) | (momentum << 1)
        ghostty_surface_mouse_scroll(surface, x, y, mods)
    }

    // MARK: - NSTextInputClient (input methods, dictation, emoji picker)

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text: String = switch string {
        case let value as NSAttributedString: value.string
        case let value as String: value
        default: ""
        }
        unmarkText()
        if keyTextAccumulator != nil {
            keyTextAccumulator?.append(text)
        } else {
            sendCommittedText(text)
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        switch string {
        case let value as NSAttributedString: markedText = NSMutableAttributedString(attributedString: value)
        case let value as String: markedText = NSMutableAttributedString(string: value)
        default: return
        }
        if keyTextAccumulator == nil { syncPreedit() }
    }

    func unmarkText() {
        guard markedText.length > 0 else { return }
        markedText.mutableString.setString("")
        if keyTextAccumulator == nil { syncPreedit() }
    }

    private func syncPreedit() {
        guard let surface else { return }
        if markedText.length > 0 {
            let text = markedText.string
            text.withCString { ghostty_surface_preedit(surface, $0, UInt(text.utf8.count)) }
        } else {
            ghostty_surface_preedit(surface, nil, 0)
        }
    }

    func hasMarkedText() -> Bool { markedText.length > 0 }

    func markedRange() -> NSRange {
        markedText.length > 0 ? NSRange(location: 0, length: markedText.length) : NSRange(location: NSNotFound, length: 0)
    }

    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }

    func characterIndex(for point: NSPoint) -> Int { 0 }

    /// Where the input method should show its candidate window: at the terminal cursor.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let surface, let window else { return .zero }
        var x = 0.0, y = 0.0, width = 0.0, height = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        let local = NSRect(x: x, y: bounds.height - y, width: width, height: height)
        return window.convertToScreen(convert(local, to: nil))
    }

    /// Swallow AppKit editing commands (they would beep); the key itself is sent in keyDown.
    override func doCommand(by selector: Selector) {}
}
