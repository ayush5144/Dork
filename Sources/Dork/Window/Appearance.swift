import AppKit

/// Applies the theme and terminal font everywhere at once:
/// - `Theme.palette` (every view reads its colors from it),
/// - the terminal colors and font (libghostty config, applied to open terminals too),
/// - the Dock icon (the nerd's glasses in the theme's accent),
/// - the window's views, rebuilt so nothing keeps an old color. Terminals carry over untouched.
@MainActor
enum Appearance {
    static let didChange = Notification.Name("DorkAppearanceDidChange")

    /// At launch, before the terminal engine starts, so the first terminals already use the theme.
    static func load() {
        Theme.palette = ThemePalette.named(Settings.themeID)
        updateDockIcon()
    }

    /// After a change in Settings → Appearance.
    static func apply() {
        load()
        GhosttyRuntime.shared.reloadConfig(updateSurfaces: true)
        // Pane layouts are owned by their tabs, not the window: rebuild them in the new colors too.
        for tab in WorkspaceStore.shared.allTabs { tab.paneContainer.show(tab.tree, focused: tab.focusedPaneID) }
        for group in WorkspaceStore.shared.allGroups { group.rebuildView() }
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    private static func updateDockIcon() {
        // The default theme uses the app's own icon file; others draw it in their colors.
        NSApp.applicationIconImage = Theme.palette == .dork ? nil : IconRenderer.image(for: Theme.palette, size: 512)
    }
}
