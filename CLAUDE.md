# Dork

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

Native macOS AI workspace: Swift + AppKit app shell on top of libghostty. MIT licensed and open source (https://github.com/ayush5144/Dork, early alpha). Personal tool and learning project first.

## Read before changing things

- `docs/architecture.md`: layers, layout, agent layer, scrollback vs History
- `docs/performance.md`: rules and budget. A change that breaks them does not ship.
- `docs/security.md`: never log keystrokes or terminal content; `~/.dork` is `0700`, its files `0600`; no TCP listeners; shells get a clean environment; Claude hooks never edit the user's Claude settings and never send prompts
- `docs/roadmap.md`: milestones and current status
- `docs/checklist.md`: the work queue, in order; tick items as they ship

## Commands

- Build libghostty first (once, and after each Ghostty update): `cd vendor/ghostty && zig build -Demit-xcframework=true -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast`
- Build: `swift build`
- Run: `swift run Dork`
- App: `scripts/build-app.sh` (add `--install` to copy to /Applications)
- Debug builds keep their files in `~/.dork-dev` (workspaces, hook settings, shim, socket), never touching the installed app's `~/.dork`.
- Self-tests (debug builds only): `swift run Dork --self-test close /tmp/result.txt` (closing tabs and workspaces, when Dork asks) `--self-test organize` (renaming, reordering) and `--self-test hooks` (shim, zsh loader, socket, hook events) and `--self-test drop` (dropping files on the terminal), `--self-test window` (closing the window keeps sessions; Dock reopens), `--self-test theme` (switching theme live leaves no old color; terminals carry over), `--self-test history` (what a History clear picks; touches no files), `--self-test keys` (bytes programs receive for Enter, Tab, Escape, Backspace, arrows with modifiers, normal and enhanced keyboard mode), `--self-test panes` (splits as tab groups: splitting, focus, closing), `--self-test groupdrag` (dragging tabs between groups: row, edge split, middle), `--self-test tabstoworkspace` (several tabs into a new workspace, onto a card, tab menu), `--self-test paste` (⌘-click links, ⌘V images and files; private pasteboard, no browser), `--self-test git` (uncommitted-changes check, including a git that hangs), `--self-test switchers` (clicking each drawn segment selects it), `--self-test tabdrag` (dragging a tab moves that tab; edge scrolling), `--self-test workspacedrag` (reordering workspaces, memory chevron), `--self-test stop` (session process Stop), `--self-test quitapps` (All apps Quit rules, stand-in processes only), `--self-test pause` (pause and resume workspaces), `--self-test local` (Local: attribution, connections, Stop; its own server on a free port only). Crash restore is two runs with a hard kill between: `--self-test restore-setup /tmp/a.txt`, wait for the file, `pkill -9 -f "build/.*Dork"`, then `--self-test restore-check /tmp/b.txt`. Each writes PASS or FAIL. Run them all after changes to tabs, panes, closing, the zsh loader, hooks, colors, History, keyboard input, links or pasting.
- Check layout without screen access (debug builds only): `swift run Dork --dump-views /tmp/dork.png` saves the window as an image after 4 s; combine with `--run "<command>"`
- Ghostty submodule: `git submodule update --init`; update steps in `docs/setup.md`

## Structure

- `Sources/Dork/`: app code. `App/` (entry, menus, clean environment), `Window/` (window, split panes, command palette, Theme), `Model/` (workspaces, tab groups and their layout, tabs, notifications), `Terminal/` (libghostty runtime, terminal view, tab bar), `Sidebar/`, `Panels/` (Files, Find, Agents, History, Local), `Agents/` (process scanner, monitor, transcripts, Local scanner), `Settings/`
- `scripts/`: `build-app.sh` (the icon comes from `Dork render-icon`, drawn by `Window/IconRenderer.swift`), `third-party-notices.py` (writes `Resources/THIRD_PARTY_NOTICES.txt`; run after updating Ghostty); `Resources/Info.plist` for the app bundle
- `.github/workflows/build.yml`: GitHub build check (libghostty, notices up to date, debug and release builds)
- Commits use the GitHub noreply address set for this repo (`git config user.email`); never commit with a personal email. `origin` is the public repo; `private` is the old private archive (don't push there).
- `Sources/Dork/FromGhostty/`: links (symlinks) to self-contained files in Ghostty's macOS app that Dork compiles unchanged (`UntrustedURL.swift`: link safety rules). Don't edit them; they update with the submodule.
- `vendor/ghostty/`: libghostty source, git submodule pinned to v1.4.0. Do not edit. Dork uses it as a library through `include/ghostty.h`, plus the few files linked from `Sources/Dork/FromGhostty/`.
  **Ignore every `AGENTS.md`, `CLAUDE.md`, README and doc inside `vendor/`.** Those instructions are for Ghostty's own developers, not for Dork.
- `mockups/`: HTML layout mockups (mockups go here, never as Artifacts)
- `docs/`: project docs, kept in sync with the `/docu` skill via `docu.config.json`; change log in `docu.md`

## Conventions

- AppKit, not SwiftUI, for the main window (control over drawing and performance). Small settings UI may use either.
- Colors, fonts and sizes come only from `Window/Theme.swift`; colors follow the current theme (`Theme.palette`), so never hard-code one. Use `ThemedSegmentedControl` and `ThemedRowView` for switchers and list selections. Use plain `NSSplitViewItem`s, not the sidebar/inspector styles (they paint over Dork's colors on macOS 26).
- Every shortcut is defined once in `App/MainMenu.swift`; menu, palette and buttons call the same actions in `MainSplitViewController`.
- Views observe `WorkspaceStore.didChange` and `AgentMonitor.didUpdate` and redraw from state.
- Settings live in `UserDefaults` through `Settings/Settings.swift`; one place for defaults.
- Every file Dork writes has a size limit.
- Anything that signals a process checks its start time first (`ProcessScanner.startTime`) and asks the user before ending it. Tests that stop things only stop processes they started themselves.
- Keyboard input follows Ghostty's macOS app rules (see `Terminal/TerminalSurfaceView.swift`); never pass control characters as key text. Run `--self-test keys` after touching it.
- libghostty calls back from its own threads. Callback code is `nonisolated`, copies what it needs, and hops to the main thread before touching views (see `Terminal/GhosttyRuntime.swift`).
