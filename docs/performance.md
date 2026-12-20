# Performance

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

Dork exists to stay fast and light. These rules come first; a feature that breaks them does not ship.

## Rules

1. **Native only.** Swift + AppKit + libghostty (Metal). No Electron, no web view in the main window.
2. **Draw only when something changes.** Nothing redraws while the screen is still.
3. **Hidden tabs don't draw.** Their processes keep running, but rendering stops until they are visible.
4. **Cap scrollback per tab** (default 20 MB, see [architecture.md](architecture.md#scrollback-and-history)). Read long history from the transcript on disk, not from RAM.
5. **Agent tracking is cheap.** One process-table read every 5 seconds on a background queue (~2 ms); process arguments are read once per new process and cached. The per-app memory breakdown (~8 ms) only runs while Agents → All apps is open. Local's scan (every process's sockets, ~3 ms for ~500 processes) runs every 12 s in the background for the sidebar summary and every 3 s while Local is shown; Docker is asked (CLI, 4 s timeout) only while it's shown, at most every 8 s. `git status` for the `main*` marker runs off the scan, one at a time.
6. **No snapshots.** Diffs come from `git diff` when asked for, never stored copies per turn.
7. **Small, rotating logs.** Every file Dork writes has a size limit.

## Budget

Measured with Instruments (Allocations, Time Profiler) from milestone 0 on.

| Measure | Target |
|---|---|
| Dork app memory, idle, 1 window | under ~150 MB (excluding the shells and agents it runs) |
| CPU when idle | ~0% |
| Typing | no visible delay |
| Disk written by Dork | small, bounded, rotated |

## Baseline

2026-11-21, debug build, one window, one idle zsh tab:

| Measure | Result |
|---|---|
| CPU idle | 0.0–0.1% |
| Memory (`top`) | 26–30 MB |

Release Dork.app, one tab running Claude: 52 MB, 0.7% CPU (the blinking cursor).
Agent scan of ~430 processes: about 2 ms every 5 seconds, on a background queue.

An Instruments run over a day of real use is still to do.

### Compared with cmux (2026-11-21, footprint as Activity Monitor shows it)

| | cmux | Dork |
|---|---|---|
| Main app memory | 506 MB (up 23 days, many sessions) | 126 MB (just launched) |
| Helper processes | 6, 83 MB | none |
| App size on disk | 233 MB | 16 MB |

Not a like-for-like run (different uptime and tab count). Dork is lighter by design: no web views, no helper processes, hidden tabs don't draw. A fair comparison runs both with the same tabs for a day.

## Known memory pressure on this Mac

16 GB RAM. On 2026-11-21 there were 7 Claude Code sessions using ~2.9 GB together, one alive for 23 days and one for 5 days. Old sessions that are never closed are a main cause of macOS's "out of application memory" pauses, which a terminal alone cannot fix. That is why the Agents panel flags and closes stale sessions.
