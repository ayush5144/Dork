# Architecture

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

Dork is a native macOS workspace for running AI coding agents (mainly Claude Code) in terminals. It is built from three layers.

| Layer | Job | Built by |
|---|---|---|
| **Terminal engine** | Parse terminal output, keep terminal state, draw with Metal on the GPU, handle keyboard input, Unicode and scrollback | libghostty (vendored Ghostty, see [setup.md](setup.md)) |
| **App shell** | Window, left workspace sidebar, center tab bar and terminals, right panel (Files / Find / Agents / History), settings | Dork, in Swift + AppKit |
| **Agent layer** | Knows what runs inside each tab: which tabs are Claude sessions, their state, memory, age and history | Dork |

Shells start with a clean environment, as if Dork were opened from Finder (`App/LaunchEnvironment.swift`). Variables from whatever launched Dork (another terminal, Claude Code) are dropped, so Claude inside Dork never thinks it is nested.

No Electron, and no web views in the main window.

## Layout

**Window size:** by default about 86% × 88% of the screen, centered (about 1265 × 813 on a 14" MacBook, close to cmux), capped at 1680 × 1080. The last size is restored unless it is smaller than 1000 × 640. Default pane widths: sidebar 260 pt, right panel 300 pt; dragged widths are remembered.

All three panes are plain split-view panes on **one background color** (the terminal's), separated only by thin lines; the single lighter shade marks hover, selection and the active tab. The system sidebar and inspector pane styles are not used: on macOS 26 they add materials and title-bar behavior that painted over Dork's colors and hid controls.

- **Title bar:** sidebar toggle and + (New Workspace) after the traffic lights; right-panel toggle at the far right. A "WORKSPACES" header sits above the cards.
- **Left sidebar:** workspaces. A workspace is a set of live terminals, not a fixed folder: its card describes what is happening in them and follows them wherever they `cd`. Each card shows:
  - the workspace's name: like cmux, the active tab's title (`~` for a shell at home, Claude's task title while Claude works), until you rename it; an empty rename goes back to following. "Dork", "Dork 2"… only appear when there is no tab; the ⌃1–⌃9 shortcut when there is more than one workspace, and × on the open workspace and on hover;
  - one status sentence: "Claude is waiting for your input", "Claude is working", "Claude is idle", "Running <command>", or "Ready";
  - the git branch and folder of the active tab (`main · ~/dev/dork`, `main*` with uncommitted changes to tracked files); the branch is read from the repository's HEAD file. The `*` comes from `GitChanges` (`Agents/GitInfo.swift`): `git status` runs on its own queue, one at a time, at most every 15 s per folder, stopped after 3 s and killed a second later, so the scan never waits on git; a folder that times out shows no `*` for 5 minutes. It uses Homebrew's or the Command Line Tools' git, not the `/usr/bin/git` stub. `--self-test git` checks a clean repo, a changed one and a git that hangs;
  - tab count, Claude memory and stale count;
  - links for ports that programs in its tabs listen on (`:3000`), opening `http://localhost:<port>`.
  New workspaces open in the home folder right away; Open Folder as Workspace picks a folder. Closing a workspace's last tab closes the workspace; the only workspace stays, empty, with a New Tab prompt. Closing a workspace always asks first, like cmux ("Its 2 tabs will close", noting any that are running something). Closing the last workspace leaves none: the window shows "No workspaces" with New Workspace, and ⌘T or ⌘N starts a new one. Click to switch, drag to reorder (a gap shows where it will land), double-click to rename; right-click for New Tab Here, Rename, Reveal in Finder, Pause / Resume, Close. The pause-circle button in the sidebar's bottom-left corner (or right-click on empty space) has New Workspace, Open Folder, Pause All Workspaces… (asks, shows what it frees), Resume All Workspaces and Pause All and Quit. A chevron at the bottom right folds the Mac memory and Claude sessions bars away and back (open by default, remembered).
  **Pausing** a workspace (card menu, File menu, palette; asks first) saves its tabs (names, splits, folders, each pane's Claude session) and closes them, so it uses no memory; the card stays, dimmed, "Paused … · freed X", and its screen offers Resume, which reopens everything with Claude ready to continue. Running programs (dev servers) stop and scrollback isn't kept. Paused workspaces stay paused across launches; closing one asks first. **Pause All Workspaces and Quit** (⌥⌘Q) pauses every workspace, saves and quits without the running-process question, so the next launch starts with everything paused.
  **Local** sits above the memory bars: "Local · 2 servers · 1 db · 3 docker" (amber when something looks forgotten); clicking it opens the Local section. Two stat bars sit at the bottom: **Mac memory** (used of total, like Activity Monitor's Memory Used, colored by macOS memory pressure, with swap) and **Claude sessions** (stale memory in amber, red when over the guardrail limit). Clicking Mac memory opens Agents → All apps; clicking Claude sessions opens Agents → Claude sessions. The list scrolls underneath the meter, which is frosted glass, so a half-visible workspace and a soft fade show there is more below.
- **Center:** the active workspace's name and folder in the title-bar strip, then the tab bar, then the active tab's terminal. Tabs are as wide as the sidebar minus a little and shrink to 150 pt; past that they keep their width and the row scrolls sideways (trackpad or mouse wheel), keeping the active tab in view, with + pinned at the right; edges fade where tabs are scrolled out of view. The active tab is a lighter shape with slightly rounded top corners and an accent line along its top. Split Right and Split Down buttons sit at the bar's right end (⌘D, ⇧⌘D). Claude tabs show ✻ and a state dot. Double-click a tab (or right-click → Rename Tab…) to name it; an empty name goes back to the shell's title. Names are saved. Drag a tab to reorder, like a browser: a floating copy follows the pointer (a small click-through window, so it can leave the bar), the tab stays put, dimmed, and an accent line shows where it will land; nothing moves until the drop. Held near either edge, the row scrolls. Dropped on another workspace's card (highlighted while hovered), the tab moves to that workspace with its terminals running; a workspace left without tabs closes. Dropped anywhere else, nothing happens; right-click also has Close Tab and Close Other Tabs; files dropped on the terminal (from Finder, Files or Find) are typed as shell-quoted paths; middle-click or × closes. A workspace with no tabs shows an empty state with New Tab.
- **Splits are tab groups, like cmux** (`Model/TabGroups.swift`): a workspace is a layout of groups (`GroupTree`, split side by side or stacked, sizes kept), and each group has its own tab row (with + and the Split Right / Split Down buttons) and shows its active tab's terminal. Each tab is one terminal. ⌘D / ⇧⌘D (or a group's split buttons) put a new group beside it with a new tab in the same folder. Click a group, or use ⌘] / ⌘[ and ⌥⌘← / ⌥⌘→, to move between groups; unfocused groups are dimmed. ⌘1–9 and ⇧⌘] / ⇧⌘[ work within the focused group. Closing a group's last tab removes the group; a shell that exits closes only its tab. **Dragging tabs between groups:** onto another group's tab row (insertion line shown there), onto the outer quarter of another group's terminal to split it with the tab as the new half (the half is previewed), into its middle to join it (at the end), or onto a workspace card (it moves there, at the end), or onto empty space in the sidebar (a dashed "New workspace" box shows; dropping makes a new workspace with the tabs, in the first tab's folder, right after the current one). ⌘-click / ⇧-click pick several tabs in a row (highlighted); dragging one of them drags them all (the floating copy shows "3 tabs"). Right-click a tab for Move to New Workspace and Move to Workspace ▸ (the picked tabs, or that one). A workspace left without tabs closes. A group left empty disappears; dropping a tab where it already is does nothing. `--self-test panes` and `--self-test groupdrag` cover this.
- **Links and paths:** ⌘-click a web link or a file or folder path in the terminal's output to open it: links in the browser, files (images, videos, audio, documents) in their default app, folders in Finder. The pointer turns into a hand over links while ⌘ is held. Which text counts as a link is the terminal engine's (Ghostty's) matching. Relative paths (`src/app.swift`, `./demo.mp4`, `file.swift:12:5` from compiler output) open from the pane's current folder. Like Ghostty's app, every ⌘-click goes through Ghostty's own safety rules, compiled unchanged from `vendor/ghostty` (`FromGhostty/UntrustedURL.swift` is a link to Ghostty's file). The engine reports links found in the text as kind "unknown": a path becomes a `file://` URL first (an existing file wins over text that looks like `name:`), then web and mail links open, local files only if they can't run code (apps and programs are blocked), other schemes ask first. Links a program writes itself (OSC 8, whose target can differ from the text) are checked as written.
- **Pasting images and files:** ⌘V with copied text pastes it as usual. With copied files (Finder) it types their quoted paths; with a copied image (a screenshot) it saves a PNG in `~/.dork/pasted-images` and types its path, which Claude Code attaches as an image. Images dragged in from apps work the same way. Saved images are deleted after 7 days or beyond the newest 100. `--self-test paste` covers links and pasting.
- **Right panel:** Files, Find, Agents, History, Local, and × to close the panel. No divider under the switcher; each section starts right below it.
- **Files** works like stepping into a worktree. The panel is always *in* one folder, and it **follows the terminal** (terminal → Files only):
  - A `cd` in the active tab, switching tabs, or switching workspaces moves the panel to that tab's folder (new tabs start in the workspace folder). The shell reports its directory after every `cd` through shell integration.
  - Browsing in Files yourself sticks until the next `cd` or tab/workspace switch. A `cd` during a search waits until the search is cleared.
  - Following a `cd` outside the workspace folder goes there too; the path bar then starts at `~` or `/`.
  - Double-click a folder (or Return / ⌘↓) to go into it; the path bar `‹ ~ › dev › dork` shows where you are. Click any part of the path, ‹, or ⌘↑ to go back up, no higher than the start of the path bar (the workspace folder, or `~` / `/` after following the terminal outside it).
  - The disclosure arrow still expands a folder in place without moving.
  - The search box (⌘P) always searches the folder you are in. **Deep off (default):** only its own contents, instantly. **Deep on** (toggle next to the box, remembered): also every subfolder, grouped "In this folder" (read directly) and "In subfolders" (best first, up to 300, listed with ripgrep, skipping .git, node_modules, build folders, Library and Trash; FileManager is the fallback). Matches replace the list while searching; double-clicking a matching folder goes into it and clears the search.
  - Moving around in Files never changes the terminal's directory; "Open New Tab Here" does that on purpose.
- **Lists never scroll sideways.** Rows are as wide as their panel and long names truncate. Every section fills the same container and scrolls inside it, so switching sections never changes the panel width.
- **Command palette (⇧⌘P):** every command, workspace and tab, filtered as you type.
- **Workspaces persist** in `~/.dork/workspaces.json` (names, folders, each tab's directory). On launch each tab reopens with a fresh shell in its directory.

### Keyboard shortcuts

Defined once, in `App/MainMenu.swift`.

| Action | Shortcut |
|---|---|
| New tab / New Claude tab | ⌘T / ⌥⌘T |
| Close (pane first when split, then tab) / Close workspace | ⌘W / ⇧⌘W |
| Split right / split down | ⌘D / ⇧⌘D |
| Next / previous pane; pane on the left / right | ⌘] / ⌘[; ⌥⌘← / ⌥⌘→ |
| New workspace (home folder) | ⌘N |
| Open folder as workspace | ⌘O |
| Next / previous tab | ⇧⌘] / ⇧⌘[ |
| Move tab right / left | ⌥⇧⌘] / ⌥⇧⌘[ |
| Tab 1–8, last tab | ⌘1–⌘8, ⌘9 |
| Workspace 1–9 | ⌃1–⌃9 |
| Next / previous workspace | ⌥⌘↓ / ⌥⌘↑ |
| Files / Find / Agents / History / Local | ⇧⌘E / ⇧⌘F / ⇧⌘A / ⇧⌘H / ⇧⌘L |
| Pause all workspaces and quit | ⌥⌘Q |
| Search file names | ⌘P |
| Hide sidebar / right panel | ⌘B / ⌘\ |
| Command palette | ⇧⌘P |
| Clear screen | ⌘K |
| Find in terminal / next / previous | ⌘F / ⌘G / ⇧⌘G (Return / ⇧Return in the bar, Esc closes) |
| Font bigger / smaller / reset | ⌘+ / ⌘- / ⌘0 |
| Settings | ⌘, |

**Find in terminal** (⌘F) opens a bar at the top right of the terminal. It uses libghostty's own search: matches are highlighted in the scrollback, the bar shows "3 of 12", and switching tabs ends the search.

**Closing the window is not quitting.** The red button (or ⌥⌘W) hides the window; Dork stays in the Dock and every shell and Claude session keeps running (hidden terminals don't draw; notifications still arrive). Clicking the Dock icon brings it back as it was. Only ⌘Q quits.

Closing a tab, workspace or the app asks first when something other than an idle shell is running. A shell that hasn't shown its first prompt yet (still starting) closes without asking; after 10 seconds without a prompt the normal check applies.

The interactive layout mockup is [mockups/index.html](../mockups/index.html).


## Settings

Settings (⌘,) has four sections, all stored through `Settings/Settings.swift`. Each section is headed groups of settings written as plain sentences, with a short explanation under each; the window fits each section and its title names it.

| Section · group | Setting | Default |
|---|---|---|
| General · When Dork opens | Reopen Claude sessions: Don't reopen / Ready to resume / Resume automatically | Ready to resume |
| Appearance · Theme | Color theme: Dork, Forest, Ember, Rose, Ocean, Graphite | Dork |
| Appearance · Terminal font | Font (installed fixed-width families); Size | JetBrains Mono (built in), 13 pt |
| Terminal · Scrollback | History kept per tab | 20 MB |
| Claude · Status | Show exactly what Claude is doing and when it needs you (hooks) | On |
| Claude · Idle sessions | Mark a session stale after | 24 hours idle |
| Claude · Memory | Warn me when Claude sessions use too much memory; Warn above | On, 6 GB |
| Claude · History | Clear conversations: Never / After 7, 30, 90 days / After 1 year | Never |

- **Themes:** a theme (`ThemePalette` in `Window/Theme.swift`) sets the surfaces, text and accent; status colors (working, needs you, …) are the same in every theme. Every view takes its colors from `Theme`, which reads the current palette; no color is defined anywhere else (the icon drawing aside). Switching (`Window/Appearance.swift`) rewrites the terminal config and applies it to open terminals, rebuilds the window's views from the new palette (terminals move over untouched, still running), recolors the title-bar buttons, and redraws the Dock icon with the theme's accent. Finder and Launchpad keep the bundled Dork icon. Switchers (`ThemedSegmentedControl`) and list selections (`ThemedRowView`) are drawn by Dork, because the system ones paint grey or the system accent. The switchers also handle clicks themselves, against the same segment frames they draw (the system's hit areas didn't match, so clicking Agents selected History), and take the first click in an inactive window. `--self-test switchers` clicks every drawn label. `--self-test theme` checks that no view keeps an old color.
- **App icon:** drawn in code by `Window/IconRenderer.swift`; `Dork render-icon <out.png> [theme]` writes it, and `scripts/build-app.sh` turns that into `Dork.icns`.
- **Restoring sessions:** `workspaces.json` holds every workspace, its group layout (splits, sizes, focused group), each group's tabs (name, order, active tab, folder) and the Claude session running in each tab (the `groups` field; the flat `tabDirectories`/`tabLayouts` fields are still written for older Dork versions, and files from before groups load into one group, a tab that had panes split inside it becoming one tab per pane) (session ID, account `CLAUDE_CONFIG_DIR`, folder). On launch such a pane opens in that folder with `claude --resume <id>` typed at the prompt ("Ready to resume", press Return) or run ("Resume automatically").
- **Crashes:** the file is saved within a second of any change (atomically, so a crash never leaves it half-written), not only on quit. A Claude session starting or ending counts as a change, from its hooks (immediately) or the process scan, and so does a folder change in any pane. A pane still offering a restored resume keeps it in saves until Claude runs there, so quitting again before pressing Return loses nothing. Files from older versions (one pane per tab) still load. `--self-test restore-setup` / `restore-check` cover this with a hard kill in between.
- **Typed input waits for the prompt:** text Dork types into a new tab (resume commands, New Claude Tab, `--run`) is sent shortly after the shell's first prompt, so it appears once instead of echoed before the shell starts.
- **Memory guardrail:** when all Claude sessions together pass the limit, Dork sends one notification (clicking it opens Agents) and turns the memory meter and Agents summary red. It notifies again only after usage drops below 90% of the limit and rises past it again.

## Agent layer

### Where its data comes from

**Exact state from Claude's hooks** (on by default, Settings → Claude → Status), the way cmux does it, without editing the user's Claude settings (`Agents/ClaudeHooks.swift`):

- Dork tabs' zsh loads `~/.dork/zsh/.zshenv` first (via `ZDOTDIR`), which hands over to the user's own zsh files, loads libghostty's zsh integration (Dork's `ZDOTDIR` replaces the one libghostty sets, so the loader must do it: current folder, titles, prompt tracking), and keeps `~/.dork/bin` first on PATH at every prompt. This works with a `claude` shell function as long as it ends in `command claude`.
- `~/.dork/bin/claude` starts the real Claude with `--settings ~/.dork/claude-hooks.json` inside Dork tabs (subcommands like `claude mcp` pass straight through).
- The hooks (SessionStart, UserPromptSubmit, PreToolUse, PermissionRequest, Notification, Stop, SessionEnd) run `Dork hook`, which sends one line to `~/.dork/agent.sock` and exits. Dork maps them to working (with an activity such as "Reading Workspace.swift"), needs you (permission requests and "waiting for input", with a notification) and idle.
- Sessions started before hooks were on, or in other apps, fall back to the estimates below.

**Estimates from the process table**, for every Claude session on the Mac. Every 5 seconds, on a background queue, Dork reads (`Agents/AgentMonitor.swift`, `Agents/ProcessScanner.swift`, ~2 ms):

1. **The process table:** every Claude process attached to a terminal, in any app, with its memory (the Claude process plus its helpers, such as MCP servers) and start time.
2. **`DORK_TAB_ID`:** each Dork tab's shell gets this variable, and Claude inherits it, so Dork knows which tab a session runs in.
3. **Session ID and account:** Claude exports `CLAUDE_CODE_SESSION_ID` to the helpers it starts; `CLAUDE_CONFIG_DIR` comes from Claude's own environment. Together they locate the transcript.
4. **Terminal activity:** the last input and output times of the session's terminal device, the same signal `w` uses for idle time.
5. **Notifications from the terminal:** a desktop notification or bell from a tab that is not in front marks it "needs you", shows a macOS notification (Dork.app only) and adds to the Dock badge.


### Session states

| State | Meaning | Detected by |
|---|---|---|
| Working | Claude is working | Hooks: UserPromptSubmit / PreToolUse. Estimate: terminal output in the last 4 seconds |
| Needs you | Claude is waiting for you | Hooks: PermissionRequest / Notification. Estimate: desktop notification or bell while the tab was not in front. Cleared when you type in the tab or Claude continues |
| Idle | Nothing happening | Neither of the above |
| Stale | Idle longer than the setting (default 24 h) | Last terminal input/output |
| Closed · saved | Dork ended the process; the conversation is on disk | Agents panel |


### Session memory tracking

- **Local** (`Agents/LocalScanner.swift`, `LocalMonitor.swift`, `Panels/LocalPanelViewController.swift`; ⇧⌘L or the sidebar entry): Dork's take on the `devlocal` tool. Every process of the user listening on a port, with the command as typed (the package manager's `npm run dev` rather than the `node` it started), project, branch and folder, who started it (walking up its parents: a Dork tab via `DORK_TAB_ID`, a Claude session, an app such as VS Code or cmux, or the background), up time, open connections to its ports, memory and log file (when its output goes to a file). Open, Go to Tab, Logs, Stop (asks; offers Force Stop if it's still up after 2 s), Show in Finder, Copy Command. Docker (when its CLI is installed and the daemon answers): Compose projects with their folders (`com.docker.compose.project.working_dir`) and containers, Stop, Restart, Logs, Kill, Down. A bulk Stop menu follows Dev Local's rules: only recognised dev servers and databases (by name, or a dev port from a non-system, non-app location) and Docker; system services and apps are folded away and never included. Up over a day with nothing connected = flagged as forgotten. Scans every 3 s with Docker while the section is shown, every 12 s without Docker otherwise (about 3 ms per scan).
- **Session processes:** each Claude session row in Agents has a toggle ("4 processes · :3000") listing what it started, as a tree, with memory and ports; ports open in the browser and Stop ends a process and everything under it (SIGTERM, SIGKILL after 3 s).
- **All apps** (Agents → All apps, or the Mac memory bar): every app and program of the current user by memory, helpers grouped under their app (the outermost `.app` in the executable path), with icon and process count (`Agents/SystemMemory.swift`). Regular apps have a ⋯ menu (and right-click): Quit (like ⌘Q), Force Quit… (asks), Show in Finder. macOS parts, Dork itself and loose programs (node, python, claude: they include Claude's own helpers) get no actions. Figures include compressed and swapped memory, so they can add up to more than RAM; other users' and system processes can't be read individually and aren't listed. The per-app scan (~8 ms) only runs while this list is open; the Mac memory bar uses one cheap kernel call per scan.
- The Agents panel lists every Claude session on the Mac (Dork's and other apps'), sortable by memory, age or state, with Go to Tab and Close.
- **Close** confirms in a sheet, then sends the process SIGTERM. The session moves to "Closed · conversations saved" with **Resume**, which opens a tab running `claude --resume <id>` in its folder (with its account's `CLAUDE_CONFIG_DIR` when that is not the default).
- **Close N stale** closes every stale session after one confirmation and shows how much memory it frees.

A process and a session are different things. A process is the running `claude` program, which holds memory until it exits. A session is the conversation, which is saved on disk and outlives the process.


## Scrollback and History

Every Claude conversation exists in two places, and Dork uses both.

| | Terminal scrollback | Claude transcript |
|---|---|---|
| Where | RAM, per tab | Disk, `~/.claude/projects/` |
| Holds | What the terminal drew | The full conversation |
| Limit | Capped (setting) | None |
| Survives closing the tab | No | Yes |

- **Keyboard:** `TerminalSurfaceView` hands keys to libghostty following the rules of Ghostty's own macOS app (`vendor/ghostty/macos/Sources/Ghostty/Surface View/SurfaceView_AppKit.swift` is the reference). A key's text is sent only when it is real text: Enter, Tab, Escape and Backspace go as keys with no text, so libghostty encodes them with their modifiers. That is what makes Shift+Enter (new line), Option+Enter, Shift+Tab (Claude's mode switch) and Option+Backspace work once Claude Code turns on the enhanced keyboard mode (kitty protocol). Modifiers used for text come from libghostty (`key_translation_mods`); input-method control characters stay with the input method; Ctrl+Enter and Ctrl+/ are kept from AppKit. `--self-test keys` checks the bytes 17 key combinations produce in normal and enhanced mode.
- **How Settings reach the terminal:** libghostty only reads config from files, so Dork writes `~/.dork/terminal.conf` from its Settings and theme (scrollback cap, colors, font, padding) and loads only that file. It does not read Ghostty's own config. When Settings change, the file is rewritten and libghostty reloads it.
- **Scrollback cap** is a setting (Settings → Terminal). Dork default: **20 MB per tab**. Ghostty's own default is 50 MB. Ghostty compresses idle old scrollback, and a changed cap only applies to **new** tabs. Ghostty 1.4 names: `scrollback-limit-bytes`, plus an optional `scrollback-limit-lines`.
- **History view** lists conversations started in the workspace's folder across all Claude accounts (`~/.claude` and `~/.claude-accounts/*`), with the active tab's live session first. Opening one reads the transcript on a background queue and shows your messages, Claude's replies and one line per tool, searchable, with Resume in New Tab. Use it for reading old chats; use scrollback for "scroll up a bit".
- **Clearing History** (trash button next to refresh): Last Hour, Last 24 Hours, Last 7 Days, Last 30 Days, All Time, or Custom Range… (From/To days). Dork counts the conversations last active in that range and asks; it clears the workspace's folder, with a checkbox to include other folders. Settings → Claude → History can clear conversations automatically once they reach an age (checked a minute after launch, then every 6 hours, all folders). Either way conversations **move to the Trash** with their subagent folder, never deleted outright, and sessions running right now are kept (`Agents/HistoryCleaner.swift`).
