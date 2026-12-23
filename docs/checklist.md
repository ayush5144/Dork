# Checklist

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

Work in this order. Each item ships on its own (build, docs, commit, push, install).

## Next

- [x] **Settings window with sections** (General, Terminal, Agents) to hold the settings below.
- [x] **Bring Claude sessions back after a restart** (setting).
  - Off / Ready to resume (default) / Resume automatically.
  - "Ready to resume" types `claude --resume <id>` into the restored tab; you press Return. Restarting every session at launch would load them all into memory at once, which the memory guardrail exists to prevent.
  - Uses the session's own account (`CLAUDE_CONFIG_DIR`) and folder.
- [x] **Memory guardrail** (setting: on/off and a limit, default 6 GB).
  - When all Claude sessions together pass the limit: one macOS notification and a banner in Agents with Close stale. Once per crossing, not repeatedly.
- [x] **Find in terminal** (⌘F): search bar over the terminal, match count, ⌘G / ⇧⌘G next/previous, Esc to close. Uses libghostty's built-in search.
- [x] **Rename tabs and workspaces** (double-click), and **drag to reorder** tabs and workspaces.
- [x] **Split panes**: right (⌘D) and down (⇧⌘D), close pane (⌘W closes the pane first), move focus between panes (⌘] ⌘[ ⌥⌘← ⌥⌘→), drag the divider.
  - [x] Save splits between launches, with Claude restored in its own pane.
  - [ ] Per-pane Claude status on cards when two Claude sessions share a tab.
- [x] **Crash-safe restore**: saved within a second of any change, including Claude starting; tab drag keeps the right tab and scrolls at the edges.
- [x] **⌘V images and files**: a copied image is saved and pasted as a path (Claude attaches it); copied files paste as paths.
- [x] **⌘-click links and paths**: web links, files and folders (relative to the pane's folder) open in their app; program-made links follow Ghostty's safety rules.
- [x] **Workspace cards like cmux**: status sentence, branch and folder of the active tab, tab count / memory / stale, port links. Names follow the active tab's title like cmux until renamed. Closing the last tab closes the workspace.
- [x] **Mac memory stat bar and memory by app**: system memory bar (pressure, swap) above the Claude sessions bar; Agents → All apps lists every app by memory.
- [x] **One background color** across sidebar, tab bar, terminal and right panel.
- [x] **Font and theme settings** (Settings → Appearance): six themes (Dork, Forest, Ember, Rose, Ocean, Graphite), terminal font and size. One theme drives the whole window and the terminal colors (`Theme.swift` + `terminal.conf`), applied live.
  - The Dock icon follows the theme while Dork runs (`NSApp.applicationIconImage`, the nerd's glasses in the theme's accent). Finder and Launchpad keep the bundled icon: changing it would modify the signed app bundle.
- [x] **Keys with modifiers in Claude Code**: Shift+Enter, Option+Enter, Shift+Tab, Option+Backspace reach programs that turn on the enhanced keyboard mode (`--self-test keys`).
- [x] **Clear History**: by range (last hour … all time, custom) from History, and automatically after an age (Settings → Claude). Moves to the Trash; running sessions kept.
- [x] **Port links on workspace cards**: ports that processes in the workspace's tabs are listening on, e.g. `:3000`; click opens `http://localhost:3000`.
- [x] **Reliable "needs you"** (setting, on by default) the way cmux does it, written our own way:
  - A `claude` shim in `~/.dork/bin`, first on `PATH` in Dork shells, starts the real Claude with an extra `--settings` file holding Dork's hooks. The user's own Claude settings are never edited.
  - Hooks (Notification, PermissionRequest, Stop, UserPromptSubmit, SessionStart) send one JSON line to Dork over `~/.dork/agent.sock` (`0600`).
  - Works with the user's `claude` shell function because it ends in `command claude`. zsh puts `~/.local/bin` first after `.zshrc`, so Dork re-adds its shim first at the first prompt (zsh only).

- [x] **Uncommitted-changes marker** on workspace cards (`main*`): `git status` off the scan, one at a time, 3 s limit, proven by `--self-test git` (a git that hangs is cut off; the scan never waits).

- [x] **Agents: session processes** (tree, ports, Stop) and **All apps: Quit / Force Quit**.
- [x] **Workspace cards drag only up and down.**
- [x] **Pause / resume workspaces**, and **Pause All and Quit** (⌥⌘Q).
- [x] **Tabs to workspaces**: drag tabs into empty sidebar space for a new workspace, onto a card to move them; ⌘/⇧-click several tabs and drag them together; tab menu Move to (New) Workspace.
- [x] **Splits as tab groups (like cmux)**: each split has its own tab row; drag tabs between groups (row, edge = new split, middle), saved and restored.
- [x] **Local** (Dev Local in Dork): servers, databases, Docker; whose they are; stop safely.
- [ ] **Later:** notification history; using the Ghostty config (themes, fonts); custom keyboard shortcuts; a command-line tool to control Dork.
- [x] **App icon**: a happy nerd, `>` `<` eyes in taped-up specs, underscore smile (`Window/IconRenderer.swift`, also used for the themed Dock icon).

## Later

- [x] GitHub build check (`.github/workflows/build.yml`).
- [x] Open source: public repo, README for visitors, third-party notices in the app (Help → Third-Party Notices).
- [ ] Automated tests in CI (search, transcripts, saved workspaces); the self-tests need a logged-in Mac.
- [ ] Instruments baseline over a day of use.

## Done

See [roadmap.md](roadmap.md) for milestones 0–4 and the UI work since.
