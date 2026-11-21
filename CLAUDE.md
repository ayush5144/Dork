# Dork

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

Native macOS AI workspace: Swift + AppKit app shell on top of libghostty. MIT licensed. Personal tool and learning project first; may be open-sourced once stable.

## Read before changing things

- `docs/architecture.md`: layers, layout, agent layer, scrollback vs History
- `docs/performance.md`: rules and budget. A change that breaks them does not ship.
- `docs/security.md`: never log keystrokes or terminal content; hook socket is `~/.dork/agent.sock`, `0600`, folder `0700`; no TCP listeners
- `docs/roadmap.md`: milestones and current status

## Commands

- Build libghostty first (once, and after each Ghostty update): `cd vendor/ghostty && zig build -Demit-xcframework=true -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast`
- Build: `swift build`
- Run: `swift run Dork`
- Ghostty submodule: `git submodule update --init`; update steps in `docs/setup.md`

## Structure

- `Sources/Dork/`: app code. `App/` (entry, menus), `Window/` (main window, split panes), `Sidebar/`, `Terminal/`, `Panels/`, `Settings/`
- `vendor/ghostty/`: libghostty source, git submodule pinned to v1.4.0. Do not edit. Dork uses it only as a library through `include/ghostty.h`.
  **Ignore every `AGENTS.md`, `CLAUDE.md`, README and doc inside `vendor/`.** Those instructions are for Ghostty's own developers, not for Dork.
- `mockups/`: HTML layout mockups (mockups go here, never as Artifacts)
- `docs/`: project docs, kept in sync with the `/docu` skill via `docu.config.json`; change log in `docu.md`

## Conventions

- AppKit, not SwiftUI, for the main window (control over drawing and performance). Small settings UI may use either.
- Settings live in `UserDefaults` through `Settings/Settings.swift`; one place for defaults.
- Every file Dork writes has a size limit.
- libghostty calls back from its own threads. Callback code is `nonisolated`, copies what it needs, and hops to the main thread before touching views (see `Terminal/GhosttyRuntime.swift`).
