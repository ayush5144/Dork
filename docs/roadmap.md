# Roadmap

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

Each milestone ends with something usable.

| # | Milestone | Done when |
|---|---|---|
| 0 | One native window running zsh on libghostty, GPU-rendered, scrollback cap applied | Claude Code runs smoothly in it, and an Instruments baseline is recorded in [performance.md](performance.md) |
| 1 | Tabs and splits | Several tabs and splits, hidden ones not drawing |
| 2 | Left sidebar of workspaces | Workspaces (folder + tabs) persist across relaunch |
| 3 | Right panel: Files and Find | Live folder tree and ripgrep search |
| 4 | Agent layer v1 | Per-session state in sidebar and tabs, macOS notification on "needs you", Agents panel with memory tracking and stale closing, History view |
| 5 | Our own ideas | Whatever we miss after daily use |

## Status

- [x] Layout mockup ([mockups/index.html](../mockups/index.html))
- [x] Ghostty v1.4.0 vendored, libghostty built
- [x] Milestone 0: terminal on libghostty (keyboard, mouse, scroll, input methods, clipboard with paste confirmation, title, directory)
- [x] Milestone 1: tabs (new, close with confirmation, reorder, ⌘1–9, next/previous). Splits not yet.
- [x] Milestone 2: workspaces in the sidebar, saved across launches
- [x] Milestone 3: Files (live) and Find (ripgrep)
- [x] Milestone 4: agent layer without hooks: state per tab and workspace, Agents panel with memory, stale closing and resume, History, "needs you" notifications and Dock badge
- [x] Command palette, full menu bar and shortcuts, Dork.app in /Applications
- [x] Ports per workspace (links on workspace cards)
- [x] Claude Code hooks for exact "needs you" and activity (on by default, never edits the user's Claude settings)
- [x] Workspace cards like cmux, names following the active tab, find in terminal, session restore, memory guardrail, drag and drop, renaming and reordering
- [x] Splits (right and down, focus moving, dragging dividers; not yet saved between launches)
- [x] ⌘V images and files, ⌘-click links and paths, uncommitted-changes marker
- [ ] Instruments baseline on a long day of use

The detailed work queue is [checklist.md](checklist.md).


## Switching from cmux

Keep cmux installed. Use Dork for one tab at a time, and switch fully only after Dork has run **a full week** without failing.

## If Dork is not maintained

GPU rendering cannot harm the Mac; macOS controls the hardware. The realistic failures are all fixed by quitting Dork, and the work itself (files, Claude conversations on disk) is never inside Dork.

| Failure | Symptom | Prevention |
|---|---|---|
| Redrawing when nothing changes | Battery drain, warm laptop | Draw only on change, hidden tabs don't draw |
| Memory leak | Slows over days, "out of memory" pauses | Scrollback cap; Dork shows its own memory |
| Logs or cache growing | Disk fills | Size-limited, rotating files; no snapshots |
| macOS update breaks it | Won't open or looks wrong | Ghostty stays pinned; use cmux until fixed |

Worst case: Dork stops working one day and we go back to cmux. Nothing is lost.
