import AppKit
import GhosttyKit

/// Owns Dork's single libghostty app instance and answers its callbacks.
///
/// libghostty may call back from its own threads. Callbacks copy what they need
/// and hop to the main thread before touching any view.
@MainActor
final class GhosttyRuntime {
    static let shared = GhosttyRuntime()

    private(set) var app: ghostty_app_t?
    private var config: ghostty_config_t?

    private init() {}

    /// Starts libghostty. Call once at launch, before creating any terminal.
    func start() -> Bool {
        if app != nil { return true }
        guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == GHOSTTY_SUCCESS else { return false }
        guard let config = Self.loadConfig() else { return false }
        self.config = config

        var runtime = Self.makeRuntimeConfig()
        guard let app = ghostty_app_new(&runtime, config) else { return false }
        self.app = app
        ghostty_app_set_focus(app, NSApp.isActive)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appFocusChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appFocusChanged), name: NSApplication.didResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(settingsChanged), name: UserDefaults.didChangeNotification, object: nil)
        return true
    }

    /// Built outside the main actor so the callbacks are not treated as main-thread code:
    /// libghostty calls them from its own threads.
    nonisolated private static func makeRuntimeConfig() -> ghostty_runtime_config_s {
        ghostty_runtime_config_s(
            userdata: nil,
            supports_selection_clipboard: false,
            wakeup_cb: { _ in GhosttyRuntime.wakeup() },
            action_cb: { _, target, action in GhosttyRuntime.handleAction(target: target, action: action) },
            read_clipboard_cb: { userdata, location, state, mimes, count, list in
                GhosttyRuntime.readClipboard(userdata, location, state, mimes, count, list)
            },
            confirm_read_clipboard_cb: { userdata, confirm, state, request in
                GhosttyRuntime.confirmReadClipboard(userdata, confirm, state, request)
            },
            write_clipboard_cb: { userdata, location, content, count, confirm in
                GhosttyRuntime.writeClipboard(userdata, location, content, count, confirm)
            },
            close_surface_cb: { userdata, _ in GhosttyRuntime.closeSurface(userdata) }
        )
    }

    func tick() {
        guard let app else { return }
        ghostty_app_tick(app)
    }

    @objc private func appFocusChanged() {
        guard let app else { return }
        ghostty_app_set_focus(app, NSApp.isActive)
    }

    /// Rebuilds the config from Settings. New terminals pick it up; existing ones keep their scrollback cap.
    /// Scrollback and other Settings: rewrite the config for new tabs.
    @objc private func settingsChanged() { reloadConfig(updateSurfaces: false) }

    /// Rewrites the config and applies it. With `updateSurfaces`, open terminals pick it up too
    /// (theme colors, font), without restarting what runs in them.
    func reloadConfig(updateSurfaces: Bool) {
        guard let app, let newConfig = Self.loadConfig() else { return }
        ghostty_app_update_config(app, newConfig)
        if updateSurfaces {
            for pane in WorkspaceStore.shared.allTabs.flatMap(\.panes) {
                if let surface = pane.surface.surface { ghostty_surface_update_config(surface, newConfig) }
            }
        }
        if let old = config { ghostty_config_free(old) }
        config = newConfig
    }

    private static func loadConfig() -> ghostty_config_t? {
        do { try TerminalConfigFile.write() } catch { NSLog("Dork: could not write terminal config: \(error)") }
        guard let config = ghostty_config_new() else { return nil }
        TerminalConfigFile.url.path.withCString { ghostty_config_load_file(config, $0) }
        ghostty_config_finalize(config)
        return config
    }

    // MARK: - Callbacks (any thread)

    nonisolated private static func wakeup() {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { GhosttyRuntime.shared.tick() }
        }
    }

    nonisolated private static func handleAction(target: ghostty_target_s, action: ghostty_action_s) -> Bool {
        guard target.tag == GHOSTTY_TARGET_SURFACE, let surface = target.target.surface else { return false }
        let token = SurfaceRegistry.token(fromUserdata: ghostty_surface_userdata(surface))

        switch action.tag {
        case GHOSTTY_ACTION_SET_TITLE:
            guard let raw = action.action.set_title.title else { return false }
            let title = String(cString: raw)
            onMain(token) { $0.titleDidChange(title) }
            return true
        case GHOSTTY_ACTION_PWD:
            guard let raw = action.action.pwd.pwd else { return false }
            let pwd = String(cString: raw)
            onMain(token) { $0.pwdDidChange(pwd) }
            return true
        case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
            let note = action.action.desktop_notification
            let title = note.title.map { String(cString: $0) } ?? ""
            let body = note.body.map { String(cString: $0) } ?? ""
            onMain(token) { $0.didReceiveNotification(title: title, body: body) }
            return true
        case GHOSTTY_ACTION_START_SEARCH:
            let needle = action.action.start_search.needle.map { String(cString: $0) } ?? ""
            onMain(token) { $0.searchDidStart(needle) }
            return true
        case GHOSTTY_ACTION_END_SEARCH:
            onMain(token) { $0.searchDidEnd() }
            return true
        case GHOSTTY_ACTION_SEARCH_TOTAL:
            let total = Int(action.action.search_total.total)
            onMain(token) { $0.searchTotalDidChange(total) }
            return true
        case GHOSTTY_ACTION_SEARCH_SELECTED:
            let selected = Int(action.action.search_selected.selected)
            onMain(token) { $0.searchSelectionDidChange(selected) }
            return true
        case GHOSTTY_ACTION_RING_BELL:
            onMain(token) { $0.bellDidRing() }
            return true
        case GHOSTTY_ACTION_OPEN_URL:
            // ⌘-click on a link in the terminal.
            let link = action.action.open_url
            guard let raw = link.url else { return false }
            let text = String(decoding: UnsafeRawBufferPointer(start: raw, count: Int(link.len)), as: UTF8.self)
            // The engine reports links it found in the visible text as "unknown" (paths already
            // resolved against the shell's folder), and links a program wrote as OSC 8.
            let source: TerminalSurfaceView.LinkSource = switch link.kind {
            case GHOSTTY_ACTION_OPEN_URL_KIND_OSC8: .program
            case GHOSTTY_ACTION_OPEN_URL_KIND_TEXT, GHOSTTY_ACTION_OPEN_URL_KIND_HTML: .trusted
            default: .shown
            }
            onMain(token) { $0.open(link: text, source: source) }
            return true
        case GHOSTTY_ACTION_MOUSE_SHAPE:
            let shape = action.action.mouse_shape
            onMain(token) { $0.setMouseShape(shape) }
            return true
        default:
            return false
        }
    }

    nonisolated private static func closeSurface(_ userdata: UnsafeMutableRawPointer?) {
        let token = SurfaceRegistry.token(fromUserdata: userdata)
        onMain(token) { $0.processDidExit() }
    }

    /// Runs `body` on the main thread with the terminal for `token`, if it still exists.
    nonisolated private static func onMain(_ token: Int, _ body: @escaping @MainActor (TerminalSurfaceView) -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let view = SurfaceRegistry.shared.view(for: token) { body(view) }
            }
        }
    }

    // MARK: Clipboard

    nonisolated private static let textMime = "text/plain"

    nonisolated private static func readClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ location: ghostty_clipboard_e,
        _ state: UnsafeMutableRawPointer?,
        _ mimes: UnsafePointer<UnsafePointer<CChar>?>?,
        _ count: Int,
        _ list: Bool
    ) -> ghostty_clipboard_read_result_e {
        guard location == GHOSTTY_CLIPBOARD_STANDARD,
              let surface = SurfaceRegistry.shared.surface(for: SurfaceRegistry.token(fromUserdata: userdata))
        else { return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED }

        let text = NSPasteboard.general.string(forType: .string)
        var wantsText = false
        for i in 0..<count {
            if let mime = mimes?[i], String(cString: mime).hasPrefix(textMime) { wantsText = true }
        }
        let contents = (wantsText ? text : nil).map { [$0] } ?? []
        let available = (list && text != nil) ? [textMime] : []
        if contents.isEmpty && !list { return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE }

        complete(surface, texts: contents, available: available, state: state, confirmed: false)
        return GHOSTTY_CLIPBOARD_READ_STARTED
    }

    /// Asked when a paste looks unsafe (for example it contains a newline that would run a command),
    /// or when a program wants to read the clipboard.
    nonisolated private static func confirmReadClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ confirm: UnsafePointer<ghostty_clipboard_confirm_s>?,
        _ state: UnsafeMutableRawPointer?,
        _ request: ghostty_clipboard_request_e
    ) {
        let token = SurfaceRegistry.token(fromUserdata: userdata)
        guard let surface = SurfaceRegistry.shared.surface(for: token) else { return }
        guard let confirm else { ghostty_surface_deny_clipboard_request(surface, state); return }

        // Copy everything out now; the pointers are only valid during this call.
        var texts: [String] = []
        if let contents = confirm.pointee.contents {
            for i in 0..<confirm.pointee.contents_len {
                let item = contents[i]
                guard let mime = item.mime, String(cString: mime).hasPrefix(textMime), let data = item.data else { continue }
                let bytes = Data(bytes: data, count: item.len)
                texts.append(String(decoding: bytes, as: UTF8.self))
            }
        }
        let stateAddress = Int(bitPattern: state)
        let isPaste = request == GHOSTTY_CLIPBOARD_REQUEST_PASTE

        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // The tab may have closed while waiting; then there is nothing to answer.
                guard let surface = SurfaceRegistry.shared.surface(for: token) else { return }
                let state = UnsafeMutableRawPointer(bitPattern: stateAddress)
                let alert = NSAlert()
                alert.messageText = isPaste ? "Paste text that may run commands?" : "Allow a program to read your clipboard?"
                let preview = texts.first.map { String($0.prefix(400)) } ?? ""
                alert.informativeText = isPaste
                    ? "The text contains line breaks or control characters, so pasting it can run commands right away.\n\n\(preview)"
                    : "A program in this terminal asked to read your clipboard."
                alert.addButton(withTitle: isPaste ? "Paste" : "Allow")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn {
                    complete(surface, texts: texts, available: [], state: state, confirmed: true)
                } else {
                    ghostty_surface_deny_clipboard_request(surface, state)
                }
            }
        }
    }

    nonisolated private static func writeClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        _ location: ghostty_clipboard_e,
        _ content: UnsafePointer<ghostty_clipboard_content_s>?,
        _ count: Int,
        _ confirm: Bool
    ) {
        // Writes that need confirmation (programs setting the clipboard) are refused for now.
        guard location == GHOSTTY_CLIPBOARD_STANDARD, !confirm, let content else { return }
        for i in 0..<count {
            let item = content[i]
            guard let mime = item.mime, String(cString: mime).hasPrefix(textMime), let data = item.data else { continue }
            let text = String(decoding: Data(bytes: data, count: item.len), as: UTF8.self)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            return
        }
    }

    nonisolated private static func complete(
        _ surface: ghostty_surface_t,
        texts: [String],
        available: [String],
        state: UnsafeMutableRawPointer?,
        confirmed: Bool
    ) {
        // C copies that live until libghostty has taken the data.
        let mimeC = strdup(textMime)
        let dataC = texts.map { strdup($0) }
        let availableC = available.map { UnsafePointer(strdup($0)) }
        defer {
            free(mimeC)
            dataC.forEach { free($0) }
            availableC.forEach { free(UnsafeMutablePointer(mutating: $0)) }
        }

        var contents = dataC.map { data in
            ghostty_clipboard_content_s(mime: mimeC, data: data, len: data.map { strlen($0) } ?? 0)
        }
        var availableList: [UnsafePointer<CChar>?] = availableC
        contents.withUnsafeMutableBufferPointer { contentsBuffer in
            availableList.withUnsafeMutableBufferPointer { availableBuffer in
                var payload = ghostty_clipboard_complete_s(
                    contents: contentsBuffer.baseAddress,
                    contents_len: contentsBuffer.count,
                    available: availableBuffer.baseAddress.map { UnsafePointer($0) },
                    available_len: availableBuffer.count,
                    confirmed: confirmed,
                    remember: false
                )
                ghostty_surface_complete_clipboard_request(surface, &payload, state)
            }
        }
    }
}
