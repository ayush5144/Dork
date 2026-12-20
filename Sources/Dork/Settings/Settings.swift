import Foundation

/// The one place for Dork's settings and their defaults. Stored in UserDefaults.
enum Settings {
    /// Per-tab scrollback cap. Maps to Ghostty's `scrollback-limit-bytes`.
    /// Ghostty's own default is 50 MB; Dork defaults lower because full history lives in the History view.
    /// A change applies to new tabs only.
    enum ScrollbackLimit: Int, CaseIterable {
        case mb10 = 10, mb20 = 20, mb50 = 50, mb100 = 100, mb250 = 250
        case unlimited = -1

        static let `default`: ScrollbackLimit = .mb20

        var title: String { self == .unlimited ? "Unlimited (not recommended)" : "\(rawValue) MB" }
        /// Value for libghostty's config: bytes, or nil for unlimited.
        var bytes: Int? { self == .unlimited ? nil : rawValue * 1_000_000 }
    }

    /// Hours of inactivity after which a Claude session counts as stale.
    static let staleChoicesHours = [12, 24, 48, 72]
    static let defaultStaleHours = 24

    /// What to do with tabs that were running Claude when Dork last quit.
    enum RestoreSessions: String, CaseIterable {
        case off, ready, automatic
        static let `default`: RestoreSessions = .ready
        var title: String {
            switch self {
            case .off: "Don't reopen"
            case .ready: "Ready to resume (you press Return)"
            case .automatic: "Resume automatically"
            }
        }
    }

    /// Memory limit for all Claude sessions together before Dork warns, in GB.
    static let memoryLimitChoicesGB = [2, 4, 6, 8, 10, 12, 16]
    static let defaultMemoryLimitGB = 6

    private enum Key {
        static let scrollback = "scrollbackLimitMB"
        static let staleHours = "staleAfterHours"
        static let deepFileSearch = "deepFileSearch"
        static let restoreSessions = "restoreClaudeSessions"
        static let memoryGuardrail = "memoryGuardrailEnabled"
        static let memoryLimitGB = "memoryLimitGB"
        static let claudeHooks = "claudeHooksEnabled"
        static let historyAutoClear = "historyAutoClearDays"
        static let theme = "theme"
        static let fontFamily = "terminalFontFamily"
        static let fontSize = "terminalFontSize"
    }

    // MARK: History

    /// Clear conversations from History automatically once they are this many days old. 0 = never.
    static let historyAutoClearChoices = [0, 7, 30, 90, 365]
    static var historyAutoClearDays: Int {
        get {
            let value = UserDefaults.standard.integer(forKey: Key.historyAutoClear)
            return historyAutoClearChoices.contains(value) ? value : 0
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.historyAutoClear) }
    }

    // MARK: Appearance

    static var themeID: String {
        get { UserDefaults.standard.string(forKey: Key.theme) ?? ThemePalette.dork.id }
        set { UserDefaults.standard.set(newValue, forKey: Key.theme) }
    }

    /// Terminal font family; nil means libghostty's built-in JetBrains Mono.
    static var terminalFontFamily: String? {
        get { UserDefaults.standard.string(forKey: Key.fontFamily) }
        set { UserDefaults.standard.set(newValue, forKey: Key.fontFamily) }
    }

    static let fontSizeChoices = Array(10...24)
    static let defaultFontSize = 13
    static var terminalFontSize: Int {
        get {
            let value = UserDefaults.standard.integer(forKey: Key.fontSize)
            return fontSizeChoices.contains(value) ? value : defaultFontSize
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.fontSize) }
    }

    /// Exact Claude state through hooks (see ClaudeHooks). On by default.
    static var claudeHooksEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Key.claudeHooks) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Key.claudeHooks) }
    }

    static var restoreSessions: RestoreSessions {
        get { UserDefaults.standard.string(forKey: Key.restoreSessions).flatMap(RestoreSessions.init(rawValue:)) ?? .default }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Key.restoreSessions) }
    }

    static var memoryGuardrailEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Key.memoryGuardrail) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Key.memoryGuardrail) }
    }

    static var memoryLimitGB: Int {
        get {
            let value = UserDefaults.standard.integer(forKey: Key.memoryLimitGB)
            return memoryLimitChoicesGB.contains(value) ? value : defaultMemoryLimitGB
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.memoryLimitGB) }
    }

    /// Files search: off = only the folder itself, on = every folder inside it too.
    /// The sidebar's Mac memory and Claude sessions bars are folded away (open by default).
    static var memoryBarsCollapsed: Bool {
        get { UserDefaults.standard.bool(forKey: "memoryBarsCollapsed") }
        set { UserDefaults.standard.set(newValue, forKey: "memoryBarsCollapsed") }
    }

    static var deepFileSearch: Bool {
        get { UserDefaults.standard.bool(forKey: Key.deepFileSearch) }
        set { UserDefaults.standard.set(newValue, forKey: Key.deepFileSearch) }
    }

    static var scrollbackLimit: ScrollbackLimit {
        get { ScrollbackLimit(rawValue: UserDefaults.standard.integer(forKey: Key.scrollback)) ?? .default }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Key.scrollback) }
    }

    static var staleAfterHours: Int {
        get {
            let value = UserDefaults.standard.integer(forKey: Key.staleHours)
            return staleChoicesHours.contains(value) ? value : defaultStaleHours
        }
        set { UserDefaults.standard.set(newValue, forKey: Key.staleHours) }
    }
}
