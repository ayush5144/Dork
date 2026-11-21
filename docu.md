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
