# Architecture

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

Dork is a native macOS workspace for running AI coding agents (mainly Claude Code) in terminals. It is built from three layers.

| Layer | Job | Built by |
|---|---|---|
| **Terminal engine** | Parse terminal output, keep terminal state, draw with Metal on the GPU, handle keyboard input, Unicode and scrollback | libghostty (vendored Ghostty, see [setup.md](setup.md)) |
| **App shell** | Window, left workspace sidebar, center tab bar and terminals, right panel (Files / Find / Agents / History), settings | Dork, in Swift + AppKit |
| **Agent layer** | Knows what runs inside each tab: which tabs are Claude sessions, their state, memory, age and history | Dork |

No Electron, and no web views in the main window.

## Layout

- **Left sidebar:** list of workspaces. A workspace is a folder plus its tabs and is restored on relaunch. Each row shows state (working / needs you / idle), tab count, memory, stale count and open ports. A memory meter at the bottom shows the total memory of all Claude sessions, with stale sessions in a separate color.
- **Center:** tab bar across the top, terminal below. Claude tabs show their state in the tab.
- **Right panel:** Files (folder tree, live via FSEvents), Find (ripgrep over the workspace folder), Agents (session memory tracker), History (full Claude conversation from disk).
- **Command palette:** ⌘K. ⌘B toggles the sidebar, ⌘\ toggles the right panel.

The interactive layout mockup is [mockups/index.html](../mockups/index.html).

## Agent layer

### Where its data comes from

1. **Claude Code hooks** (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Notification`, `Stop`, `SessionEnd`). A small hook command sends one JSON line per event to Dork's local socket (see [security.md](security.md)). This gives session state with no polling.
2. **Claude Code's status line JSON:** model, context use, cost.
3. **Transcripts** in `~/.claude/projects/` (or the active `CLAUDE_CONFIG_DIR`): the full conversation, read for the History view.
4. **The process table:** each Claude tab's PID, its memory (physical footprint) and how long it has been alive.

### Session states

| State | Meaning | Set by |
|---|---|---|
| Working | Claude is running a turn | `UserPromptSubmit`, `PreToolUse` |
| Needs you | Waiting on a permission prompt or your input | `Notification` |
| Idle | Turn finished | `Stop` |
| Closed · saved | Process ended; conversation still on disk, can be resumed | process exit / `SessionEnd` |

### Session memory tracking

- Dork reads each Claude process's memory about every 5 seconds. That is a cheap kernel call, not a scan.
- A session is **stale** when it has been idle for more than 24 hours (configurable).
- The Agents panel lists every session with memory, age and state, sortable by memory, age or state.
- **Close** ends the process after an inline confirmation. The conversation stays saved, and **Resume** starts `claude --resume` for it in a fresh, smaller process.
- **Close N stale** closes all stale sessions at once and shows how much memory it frees.

A process and a session are different things. A process is the running `claude` program, which holds memory until it exits. A session is the conversation, which is saved on disk and outlives the process.

## Scrollback and History

Every Claude conversation exists in two places, and Dork uses both.

| | Terminal scrollback | Claude transcript |
|---|---|---|
| Where | RAM, per tab | Disk, `~/.claude/projects/` |
| Holds | What the terminal drew | The full conversation |
| Limit | Capped (setting) | None |
| Survives closing the tab | No | Yes |

- **How Settings reach the terminal:** libghostty only reads config from files, so Dork writes `~/.dork/terminal.conf` from its Settings (scrollback cap, colors, padding) and loads only that file. It does not read Ghostty's own config. When Settings change, the file is rewritten and libghostty reloads it.
- **Scrollback cap** is a setting (Settings → Terminal). Dork default: **20 MB per tab**. Ghostty's own default is 50 MB. Ghostty compresses idle old scrollback, and a changed cap only applies to **new** tabs. Ghostty 1.4 names: `scrollback-limit-bytes`, plus an optional `scrollback-limit-lines`.
- **History view** reads the transcript from disk and shows the whole conversation from the first message, searchable, loading only what is on screen. Use it for reading old chats; use scrollback for "scroll up a bit".
