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
    /// Non-nil only while handling keyDown; collects text the input method commits.
    private var keyTextAccumulator: [String]?
    private var trackingArea: NSTrackingArea?
    /// False while the tab is not on screen. Hidden terminals keep running but stop drawing.
    private var isShown = true

    /// - Parameters:
    ///   - tabID: exported to the shell as `DORK_TAB_ID`, so Dork can tell which tab a process belongs to.
    ///   - initialInput: typed into the shell once it starts (for example `claude --resume <id>`).
    init(workingDirectory: String, tabID: UUID, initialInput: String? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        token = SurfaceRegistry.shared.register(self)
        // Files dropped on the terminal (from Finder or Dork's Files panel) are typed as quoted paths.
        registerForDraggedTypes([.fileURL, .string])
        createSurface(workingDirectory: workingDirectory, tabID: tabID, initialInput: initialInput)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        SurfaceRegistry.shared.remove(token)
        if let surface { ghostty_surface_free(surface) }
    }

    private func createSurface(workingDirectory: String, tabID: UUID, initialInput: String?) {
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
        let variables = [("DORK_TAB_ID", tabID.uuidString)] + ClaudeHooks.shellEnvironment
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
    func pwdDidChange(_ pwd: String) { onPwdChange?(pwd) }
    func didReceiveNotification(title: String, body: String) { onNotification?(title, body) }
    func bellDidRing() { onBell?() }
    func processDidExit() { onProcessExit?() }
    func searchDidStart(_ needle: String) { onSearchStart?(needle) }
    func searchDidEnd() { onSearchEnd?() }
    func searchTotalDidChange(_ total: Int) { onSearchTotal?(total) }
    func searchSelectionDidChange(_ index: Int) { onSearchSelected?(index) }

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

    override func keyDown(with event: NSEvent) {
        onUserInput?()
        guard surface != nil else { interpretKeyEvents([event]); return }
        let action = event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS
        let hadMarkedText = markedText.length > 0

        keyTextAccumulator = []
        defer { keyTextAccumulator = nil }
        interpretKeyEvents([event])
        syncPreedit()

        let composing = markedText.length > 0 || hadMarkedText
        if let texts = keyTextAccumulator, !texts.isEmpty {
            for text in texts { sendKey(action, event: event, text: text) }
        } else {
            sendKey(action, event: event, text: Self.terminalText(for: event), composing: composing)
        }
    }

    override func keyUp(with event: NSEvent) {
        sendKey(GHOSTTY_ACTION_RELEASE, event: event, text: nil)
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
        sendKey(event.modifierFlags.contains(flag) ? GHOSTTY_ACTION_PRESS : GHOSTTY_ACTION_RELEASE, event: event, text: nil)
    }

    private func sendKey(_ action: ghostty_input_action_e, event: NSEvent, text: String?, composing: Bool = false) {
        guard let surface else { return }
        var key = ghostty_input_key_s()
        key.action = action
        key.keycode = UInt32(event.keyCode)
        key.mods = Self.mods(event.modifierFlags)
        // Control and command never produce text on macOS; assume the rest did.
        key.consumed_mods = Self.mods(event.modifierFlags.subtracting([.control, .command]))
        key.composing = composing
        key.unshifted_codepoint = 0
        if event.type == .keyDown || event.type == .keyUp,
           let scalar = event.characters(byApplyingModifiers: [])?.unicodeScalars.first {
            key.unshifted_codepoint = scalar.value
        }
        if let text, !text.isEmpty {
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

    /// The text to attach to a key event. Control characters are left for libghostty to encode,
    /// and function keys (Unicode private-use range) carry no text.
    private static func terminalText(for event: NSEvent) -> String? {
        guard let characters = event.characters else { return nil }
        if characters.unicodeScalars.count == 1, let scalar = characters.unicodeScalars.first {
            if scalar.value < 0x20 { return event.characters(byApplyingModifiers: event.modifierFlags.subtracting(.control)) }
            if (0xF700...0xF8FF).contains(scalar.value) { return nil }
        }
        return characters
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
    @objc func paste(_ sender: Any?) { performBinding("paste_from_clipboard") }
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
