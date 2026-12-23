# Docs change log

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

## 2026-11-21 — Project created: docs, app shell skeleton, Ghostty v1.4.0 vendored

- Created docs/architecture.md, performance.md, security.md, setup.md, roadmap.md, plus README.md, CLAUDE.md, LICENSE (MIT) and docu.config.json
- Recorded decisions: three layers, Ghostty as pinned submodule, performance rules and budget, scrollback cap setting (default 20 MB) plus History view, session memory tracking, security rules
- Corrected scrollback facts from the pinned source: Ghostty 1.4 default is 50 MB per tab, setting renamed `scrollback-limit-bytes`, changes apply to new tabs only
- Added Swift app shell (Sources/Dork) and noted it in roadmap.md status
- Added libghostty build command to setup.md

## 2026-11-21 — Vendor docs excluded

- CLAUDE.md: `vendor/` holds third-party agent files (AGENTS.md) that must be ignored; Dork uses libghostty only through ghostty.h

## 2026-11-21 — Milestone 0 terminal running on libghostty

- Added Sources/Dork/Terminal/GhosttyRuntime.swift, TerminalSurfaceView.swift, TerminalConfigFile.swift; Package.swift links GhosttyKit
- roadmap.md: status updated (tools installed, framework built, terminal working, sign-off pending)
- setup.md: framework must exist before `swift build` and be rebuilt after Ghostty updates
- performance.md: added idle baseline (0.0–0.1% CPU, 26–30 MB)
- architecture.md: Settings reach the terminal through ~/.dork/terminal.conf
- security.md: paste and clipboard confirmation rules
- CLAUDE.md and README.md: libghostty build command; CLAUDE.md: callback threading rule

## 2026-11-21 — Full app: tabs, workspaces, panels, agent layer, Dork.app

- New: Model/ (workspaces, tabs, notifications), Agents/ (process scanner, monitor, transcripts), Files/Find/Agents/History panels, tab bar, command palette, full menu, LaunchEnvironment, scripts/build-app.sh
- architecture.md: Layout and shortcuts rewritten; agent data sources, session states and memory tracking now describe the hook-free design; History and clean environment added
- security.md: hook socket rule replaced by private ~/.dork files and read-only process inspection; clean environment and ad-hoc signing added
- performance.md: release baseline and agent scan cost; rule 5 updated
- roadmap.md: status for milestones 1–4 and what is left
- setup.md, README.md, CLAUDE.md: app build, --run, structure and UI conventions

## 2026-11-21 — Scrolling tabs, workspace title, instant new workspace

- TabBarView scrolls sideways past a 150 pt minimum; workspace name and folder shown above the tabs
- ⌘N / + make a home-folder workspace named "Dork", "Dork 2", …; ⌘O opens a folder as a workspace; workspaces may share a folder
- ⌃1–⌃9 hint hidden with a single workspace; saved "Home" workspaces are renamed "Dork"
- architecture.md: Layout (sidebar, center) and shortcuts table updated

## 2026-11-21 — Panel toggles in the title bar

- MainWindowController: sidebar toggle (leading) and right-panel toggle (trailing) as title-bar accessories
- RightPanelViewController: × closes the right panel
- architecture.md: Layout lists the title-bar toggles and the × button

## 2026-11-21 — Files name search, frosted meter, fades, launch focus

- FilesPanelViewController: name search above the path, folder scope via magnifying glass, ⌘P; FileNameSearch uses ripgrep
- Sidebar: list scrolls under a frosted memory meter with a fade; tab bar: edge fades
- Terminal gets keyboard focus at launch (was the Files search box)
- architecture.md: Layout (sidebar, center, Files) and shortcuts updated

## 2026-11-21 — Deep search toggle, workspace ×, top tab line, no sideways scroll

- Files search: one level by default, Deep toggle for subfolders with "In this folder" / "In subfolders" groups
- Workspace cards: × on the open workspace and on hover; tab accent line moved to the top; meter divider removed
- All panel lists locked against horizontal scrolling
- architecture.md: Layout (sidebar, center, Files) updated

## 2026-11-21 — Files panel navigates like a worktree

- FilesPanelViewController: double-click / Return / ⌘↓ goes into a folder, path bar and ⌘↑ go back; search follows the current folder; magnifying-glass scope removed
- Switching workspaces resets the panel to that workspace's folder (by workspace, not folder)
- architecture.md: Files section rewritten

## 2026-11-21 — Files panel follows the terminal

- FilesPanelViewController: follows the active tab's directory on cd, tab switch and workspace switch; manual browsing sticks; cd during a search is deferred; folders outside the workspace are allowed when following
- FolderWatcher now watches the folder the panel is in
- architecture.md: Files section updated

## 2026-11-21 — Bigger default window, wider sidebar

- MainWindowController: default frame from the screen size; tiny saved frames ignored; new autosave name
- MainSplitViewController: default sidebar 260 pt, right panel 300 pt (sidebar 220–420)
- architecture.md: window size and default pane widths

## 2026-11-21 — Settings sections, session restore, memory guardrail

- SettingsWindowController: General / Terminal / Agents sections; Settings.swift: restore mode, guardrail on/off and limit
- WorkspaceStore saves each tab's Claude session and restores it per the setting; typed input waits for the shell's first prompt
- AgentMonitor: memory guardrail with one notification per crossing; meter and Agents turn red when over
- ViewDump kept as a debug-only developer tool
- architecture.md: new Settings section; checklist.md: first three items done; CLAUDE.md: --dump-views

## 2026-11-21 — Find in terminal

- TerminalSearchBar and search events from libghostty (start, end, total, selected); ⌘F / ⌘G / ⇧⌘G in the Edit menu and palette
- architecture.md: shortcuts and a Find in terminal note; checklist.md: item done

## 2026-11-21 — Settings: crash fix and clearer wording

- SettingsWindowController: fixed a crash when opening Settings (grid column configured before rows existed); rebuilt as headed groups with plain-sentence labels; sections General / Terminal / Claude; window fits each section
- architecture.md: Settings table updated

## 2026-11-21 — Workspace cards, one background color, last tab closes workspace

- WorkspaceRowView: live status, branch · folder, tabs/memory/stale, port links; GitInfo (branch from HEAD); ProcessScanner.listeningPorts; AgentMonitor collects ports per tab (by DORK_TAB_ID on terminal processes) and branch per active folder
- Theme: panel = background, one lighter shade for hover/selection/active tab
- WorkspaceStore: closing the last tab closes the workspace, or opens a fresh terminal if it is the only one
- build-app.sh: quits a running Dork itself and registers the app with Launch Services and Spotlight
- ViewDump: --dump-delay
- architecture.md: sidebar and color rules; checklist.md: done items and the pending dirty marker

## 2026-11-21 — Close behavior fixed and tested; header moved to the title bar

- Closing the only tab of the only workspace leaves it empty with New Tab (no silent replacement)
- Tab.needsConfirmBeforeClosing: a shell still starting closes without the false "process running" question
- Sidebar header removed; + (New Workspace) is a title-bar button
- SelfTest (debug): `--self-test close` covers four close scenarios
- architecture.md, CLAUDE.md updated

## 2026-11-21 — App icon, renaming tabs, reordering tabs and workspaces

- make-icon.swift: nerdy face with > < eyes in taped specs and an underscore smile
- Tabs: double-click / right-click Rename, Close Other Tabs, drag to reorder; names saved (tabNames)
- Workspaces: drag cards to reorder
- SelfTest: `organize` suite
- architecture.md (Center, sidebar), checklist.md, CLAUDE.md updated

## 2026-11-21 — Exact Claude state through hooks

- ClaudeHooks: shim (~/.dork/bin/claude), zsh loader (~/.dork/zsh/.zshenv), hook settings (~/.dork/claude-hooks.json), `Dork hook` client, socket server (~/.dork/agent.sock)
- Tabs carry the hook state; cards show the activity ("Claude · Reading Workspace.swift"); permission requests and "waiting for input" set needs you with a notification
- Settings → Claude → Status switch; SelfTest `hooks`; debug-only `--hook-log`
- security.md rules 10–11, architecture.md data sources, states and settings, checklist.md, CLAUDE.md

## 2026-11-21 — Drag and drop paths; debug isolation; shell integration restored

- Terminal accepts dropped files (shell-quoted paths) and text; Files and Find rows can be dragged out
- Debug builds use ~/.dork-dev; shim paths come from the folder
- Dork's zsh loader now loads libghostty's zsh integration (it was silently replaced by Dork's ZDOTDIR, breaking cwd reporting and busy detection); caught by the close self-test
- SelfTest `drop`; architecture.md, CLAUDE.md updated

## 2026-11-21 — Closing the window no longer quits

- MainWindowController: red button hides the window; AppDelegate: Dock click reopens, last window closed does not quit; Window → Close Window (⌥⌘W)
- SelfTest `window`; architecture.md, CLAUDE.md updated

## 2026-11-21 — Workspace names follow the active tab, like cmux

- Workspace.customName / displayName: unrenamed workspaces show the active tab's title; renamed ones keep the user's name; empty rename follows again; saved with isCustomName (older default-looking names follow)
- SelfTest organize: naming checks
- architecture.md, checklist.md updated

## 2026-11-21 — Docs sync: roadmap, performance, setup, README

- roadmap.md Status: ports, hooks and the cmux-style work marked done; link to checklist.md
- performance.md: cmux vs Dork memory and size comparison, with its caveats
- setup.md Building Dork.app: install quits Dork, Spotlight registration, ~/.dork-dev for debug builds
- README.md: feature summary brought up to date

## 2026-11-21 — Mac memory bar and memory by app

- SystemMemory.swift: Mac memory snapshot (used, swap, pressure) and per-app breakdown; AgentMonitor publishes both (breakdown only while viewed)
- Sidebar: two stat bars (Mac memory, Claude sessions); Agents panel: Claude sessions / All apps switch; Agents menu and palette: Memory by App
- ViewDump: --show <section>
- architecture.md (sidebar, memory tracking), performance.md rule 5, checklist.md updated

## 2026-11-21 — Rounded memory bar fills

- MemoryMeterView: fills are pills, both ends round (Claude bar clipped as one shape across active and stale)

## 2026-11-21 — Closing workspaces asks first; last workspace really closes; header back

- MainSplitViewController.requestClose: always confirms, with tab and busy counts
- WorkspaceStore: closing the last workspace no longer recreates one; addTab with no workspace creates one
- TerminalArea: "No workspaces" empty state; sidebar: WORKSPACES header restored
- SelfTest close: scenarios 5 (two-tab workspace) and 6 (only workspace, then ⌘T)
- architecture.md (title bar, sidebar) updated

## 2026-11-21 — Memory bar spacing; theme plan recorded

- MemoryMeterView: more space between each bar and its caption; rows 60 pt
- checklist.md: font and theme item now covers Settings → Appearance and a theme-colored Dock icon

## 2026-11-21 — Themes and Appearance settings; Clear History; no divider in the right panel

- Theme.swift: ThemePalette (six themes), every color read from the current palette; ThemedSegmentedControl, ThemedRowView; stray colors moved in
- Appearance.swift (live apply, window rebuild, Dock icon); IconRenderer.swift replaces scripts/make-icon.swift (`Dork render-icon`)
- TerminalConfigFile/GhosttyRuntime: theme colors and font in terminal.conf, applied to open terminals
- Settings: Appearance pane (theme, font, size); Claude → History auto-clear
- HistoryCleaner.swift + History trash menu (ranges, custom, other folders), moves to the Trash, keeps running sessions
- RightPanel: divider under the switcher removed, content closer
- SelfTest: theme and history suites
- Docs: architecture (right panel, Settings table, themes, icon, clearing History), security #5, checklist, setup, CLAUDE.md

## 2026-11-21 — Shift+Enter and other modified keys fixed in Claude Code

- TerminalSurfaceView: key handling follows Ghostty's macOS app rules (no control-character key text, translation mods, IME control suppression, Ctrl+Enter / Ctrl+/ key equivalents, left/right modifier sides)
- SelfTest: keys suite (17 combinations, normal and enhanced keyboard mode)
- architecture.md (Keyboard), CLAUDE.md (self-tests, convention), checklist.md updated

## 2026-11-21 — Split panes, ⌘V images, ⌘-click links and paths, uncommitted-changes marker

- Model/Panes.swift (Pane, PaneTree, PaneContainerView); Tab holds panes, follows the focused one; WorkspaceStore split/close/focus panes
- MainMenu/MainSplitViewController: ⌘D, ⇧⌘D, ⌘] ⌘[, ⌥⌘← ⌥⌘→; ⌘W closes the pane first
- TerminalSurfaceView: open links/paths (relative to the shell's folder), pointer shape, ⌘V images/files; PastedImages.swift
- FromGhostty/UntrustedURL.swift: Ghostty's link safety rules compiled from the submodule (symlink)
- GitInfo.swift: GitChanges runs git status off the scan with hard limits
- SelfTest: panes, paste, git suites
- Docs: architecture (shortcuts, splits, links, pasting, git marker), checklist, roadmap, security (#7, #8), CLAUDE.md

## 2026-11-21 — ⌘-click on file paths fixed

- GhosttyRuntime/TerminalSurfaceView: the engine reports text links as kind "unknown"; paths now become file URLs before Ghostty's check (images, videos, folders open; apps blocked), like Ghostty's app
- SelfTest paste: ⌘-click a real image path; shown-path cases
- architecture.md (Links and paths), security.md #7

## 2026-11-22 — Right panel switcher clicks landed on the wrong section

- Theme.swift ThemedSegmentedControl: handles clicks against its drawn segments; accepts the first click in an inactive window
- SelfTest: switchers suite (old code: Agents→History, Find→Agents; now every label selects itself)
- architecture.md (Themes), CLAUDE.md (self-tests)

## 2026-12-01 — Open source: README, third-party notices, GitHub build check

- scripts/third-party-notices.py → Resources/THIRD_PARTY_NOTICES.txt (22 components found in the release binary, incl. LGPL libintl); build-app.sh bundles it; Help → Third-Party Notices
- README.md rewritten for visitors (screenshot docs/images/dork.png, features, build, early alpha)
- .github/workflows/build.yml: libghostty (cached), notices check, debug and release builds on xcode-27
- setup.md (notices step, build check), checklist.md, CLAUDE.md (open source, scripts, CI, commit email, remotes)

## 2026-12-18 — Tab dragging fixed; splits and Claude sessions survive restarts and crashes

- TabBarView: dragged tab fixed at drag start (item views are reused, so a long drag moved the wrong tabs); edge auto-scroll while dragging
- Panes: own ID (DORK_PANE_ID in the shell, read by the scanner and hooks), pending input and hook session per pane
- WorkspaceStore: saves pane layouts (folders, splits, focus, Claude per pane); saves when a Claude session starts/ends or any pane changes folder; keeps a restored resume until Claude runs
- SelfTest: tabdrag, restore-setup/restore-check (hard kill)
- architecture.md (center, split panes, restoring, crashes), checklist.md, CLAUDE.md (self-tests)

## 2026-12-20 — Local (Dev Local in Dork), session processes, Quit apps, pausing, card dragging

- Agents: per-session process tree with ports and Stop (AgentMonitor, SessionProcessRowView); All apps Quit / Force Quit (SystemMemory)
- Sidebar: ReorderingTableView (vertical-only live reorder); Local entry above the memory bars
- Pause / resume workspaces, Pause All and Quit ⌥⌘Q (WorkspaceStore, PausedWorkspace, saved with pausedAt); memory per tab
- Local: LocalScanner, LocalMonitor, LocalPanelViewController, ProcessScanner socket/log helpers; right panel section ⇧⌘L
- SelfTest: workspacedrag, stop, quitapps, pause, local
- Docs: architecture (sidebar, right panel, Local, session processes, All apps, shortcuts), security (#4, #9), performance (#5), checklist, CLAUDE.md

## 2026-12-20 — ⋯ workspace menus, Pause All Workspaces

- Sidebar: ⋯ on each card (beside ×) and next to "WORKSPACES"; menus built once (workspaceMenuItems, sidebarMenuItems)
- MainSplitViewController.requestPauseAll; palette: Pause All / Resume All Workspaces
- SelfTest pause: menus and Pause All; architecture.md (sidebar)

## 2026-12-20 — Browser-style tab dragging, drop tabs on workspaces; sidebar footer; install and memory fixes

- TabBarView: floating copy, insertion line, drop at the line; drop on a card moves the tab (WorkspaceStore.moveTab(toWorkspace:), sidebar highlight)
- Sidebar: card ⋯ removed; options button bottom left; chevron folds the memory bars (Settings.memoryBarsCollapsed)
- build-app.sh checks with ps (pgrep missed Dork, so --install didn't quit it); SystemMemory asks host_statistics64 for only the fields it reads
- SelfTest: tabdrag rewritten (8 checks), workspacedrag (chevron); architecture.md, setup.md

## 2026-12-20 — Splits are tab groups (like cmux); drag tabs between them

- Model/TabGroups.swift: TabGroup, GroupTree, TabGroupView (own tab bar + terminal, drop zones and previews), WorkspaceLayoutView (outermost-first divider placement)
- Workspace: layout of groups; tabs computed; WorkspaceStore: groups-aware add/close/select/move, split(group:), focusGroup, moveTab(toGroup:/splitting:/toWorkspace:), pause/resume and save/restore as group trees, legacy files converted
- TerminalAreaViewController: hosts group layouts, routes drops; MainSplitViewController split/focus actions; Appearance rebuilds group views
- SelfTest: panes rewritten for groups, groupdrag (new), pause and crash restore updated
- Docs: architecture (splits, restoring), checklist, CLAUDE.md

## 2026-12-20 — Workspace cards use the system drag again; install waits for the quit question

- Sidebar: ReorderingTableView removed; NSTableView pasteboard drag with a gap (the up-and-down-only rule is gone)
- build-app.sh: waits up to 2 minutes for Dork to quit (the 10 s wait gave up while Dork was asking)
- SelfTest workspacedrag: reordering via moveWorkspace and the memory chevron; architecture.md, CLAUDE.md

## 2026-12-23 — Tabs into new or other workspaces; several tabs at once

- TabBarView: ⌘/⇧-click selection (highlighted), drags carry the selection ("3 tabs" badge), tab menu Move to New Workspace / Move to Workspace ▸
- WorkspaceStore: moveTabs(toGroup:/splitting:/toWorkspace:), moveTabsToNewWorkspace; tabs moved to another workspace go at the end
- Sidebar: drop on empty space = new workspace (dashed DropPlaceholderView); MainSplitViewController.dropTabs
- SelfTest: tabstoworkspace; architecture.md (splits paragraph), checklist, CLAUDE.md

