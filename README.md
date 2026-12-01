# Dork

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

**A fast, native macOS terminal workspace for working with AI coding agents like Claude Code.**
Built with Swift and AppKit on top of [libghostty](https://github.com/ghostty-org/ghostty), Ghostty's GPU-accelerated terminal engine.

> **Early alpha.** Dork is a personal tool that is used every day, but it has only been tested on a few Macs. Expect rough edges, and please [open an issue](https://github.com/ayush5144/Dork/issues) when something breaks.

![Dork: workspaces on the left, a terminal in the middle, Files on the right](docs/images/dork.png)

## What it does

- **Workspaces, tabs and split panes.** Workspaces on the left, tabs in the middle, splits right (⌘D) and down (⇧⌘D). Each workspace card shows its status, git branch (`main*` when there are uncommitted changes), folder and the ports its programs listen on.
- **Knows what Claude Code is doing.** Which tabs run Claude, whether it's working or needs you (through Claude Code hooks, without editing your Claude settings), a notification when it needs you, and how much memory each session uses. Stale sessions can be closed without losing the conversation.
- **Files, Find, Agents and History** on the right. Files follows the terminal's `cd`; Find searches the workspace; Agents lists Claude sessions and memory by app; History reads and searches past Claude conversations and resumes them.
- **A real terminal.** Ghostty's engine with Metal rendering, correct modifier keys for Claude Code (Shift+Enter, Shift+Tab, Option+Backspace), ⌘V for screenshots (Claude attaches them), ⌘-click to open links, files and folders, drag and drop paths, find in terminal.
- **Light on memory.** A Mac memory bar and a Claude sessions bar, with an optional warning when Claude uses too much.
- **Themes.** Six built-in color themes that change the whole window, the terminal and the Dock icon, plus terminal font settings.
- **Sessions survive.** Closing the window keeps every shell and Claude session running; on relaunch, Claude tabs come back ready to resume.

Shortcuts are listed in the command palette (⇧⌘P) and in [docs/architecture.md](docs/architecture.md#keyboard-shortcuts).

## Requirements

- macOS 14 or later on Apple silicon
- To build: full Xcode 26 or later with the Metal toolchain, Zig 0.17, Swift 6 (details in [docs/setup.md](docs/setup.md))

There are no prebuilt downloads yet; Dork is built from source.

## Build

```sh
git clone --recurse-submodules https://github.com/ayush5144/Dork.git
cd Dork

# 1. Build libghostty (once, ~4 minutes; again after each Ghostty update)
(cd vendor/ghostty && zig build -Demit-xcframework=true -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast)

# 2a. Run for development
swift run Dork

# 2b. Or build Dork.app and copy it to /Applications
scripts/build-app.sh --install
```

The app is signed ad hoc (no Apple Developer account needed), so it runs on the Mac that built it.

## Docs

- [Architecture](docs/architecture.md): layout, shortcuts, the agent layer, how the terminal is wired
- [Performance](docs/performance.md): rules and memory budget
- [Security](docs/security.md): what Dork reads, stores and never does
- [Setup](docs/setup.md): requirements and building
- [Roadmap](docs/roadmap.md) and [checklist](docs/checklist.md): what's done and what's next

## Contributing

Issues and pull requests are welcome. Before a pull request, build with `swift build` and run the self-tests that cover what you changed (debug builds only, listed in [CLAUDE.md](CLAUDE.md#commands)).

## License

MIT. Dork.app also contains Ghostty and the libraries and fonts it uses, under their own licenses: see [Resources/THIRD_PARTY_NOTICES.txt](Resources/THIRD_PARTY_NOTICES.txt) (also in the app under Help → Third-Party Notices).
