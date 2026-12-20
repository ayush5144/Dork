# Security

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

A terminal sees everything typed into it, including passwords and API keys. Dork treats that as its most serious responsibility.

## Rules

1. **Never log keystrokes or terminal content.** Logs contain events and errors only.
2. **Dork's files are private.** `~/.dork` is `0700`; `terminal.conf` and `workspaces.json` inside it are `0600`. `workspaces.json` holds workspace names, folders and tab directories only, never terminal content. Claude hooks talk to Dork over `~/.dork/agent.sock`, a Unix domain socket (`0600`, not reachable over the network).
3. **No network listeners.** Dork opens no TCP ports.
4. **Process inspection stays local and read-only.** Dork reads processes' arguments and environment only to find `DORK_TAB_ID`, `DORK_PANE_ID`, `CLAUDE_CONFIG_DIR` and `CLAUDE_CODE_SESSION_ID`, and to show what a server is (its command line, folder, sockets, log file path). Nothing is stored or sent anywhere.
5. **The History view reads transcripts in place.** It does not copy them anywhere or send them anywhere. The only change Dork makes to them is clearing, which you ask for (History's trash button, or the automatic clear you turn on in Settings): cleared conversations move to the Trash, never deleted outright, and running sessions are kept.
6. **Pastes that could run commands ask first.** If pasted text contains line breaks or control characters, Dork shows a confirmation. Programs asking to read the clipboard are also asked about, and programs asking to *write* the clipboard with confirmation are refused for now.
7. **Opening links stays safe.** Every ⌘-clicked link or path follows Ghostty's rules: web and mail open, files and folders open unless they could run code (apps, scripts, programs are blocked), other schemes ask first. This covers links a program writes itself (OSC 8, where the target can differ from what's shown).
8. **Pasted images stay private.** Images pasted or dropped on a terminal are saved in `~/.dork/pasted-images` (`0700`, files `0600`) and deleted after 7 days or beyond the newest 100.
9. **Ending a process asks first.** Close, Close stale, Stop (session processes, Local), bulk stops, Force Quit and Pause always confirm before ending anything. Before signalling a pid, Dork checks its start time still matches, so a reused pid is never hit. Local's bulk stop never includes system services or apps; All apps offers no actions on macOS parts, Dork or loose programs. Local runs only `docker` CLI commands you choose (and `docker ps`, `docker logs` to read), never other tools.

10. **Clean shell environment.** Shells never inherit variables (tokens, sockets, session IDs) from the program that launched Dork.
11. **Ad-hoc signing.** `scripts/build-app.sh` signs Dork.app without a keychain certificate, so building never asks for the keychain.

10. **Claude hooks never change the user's Claude settings.** Dork's `claude` shim (`~/.dork/bin/claude`) adds `--settings ~/.dork/claude-hooks.json` only for Claude started inside a Dork tab. Each hook message carries the event name, tab ID, session ID and a short activity: a file name ("Reading Workspace.swift"), a tool's own description, or the first 48 characters of a shell command Claude runs. Prompts, tool output and Claude's replies are never sent. Activities are kept in memory only, never written to disk or logged. The Settings switch "Show exactly what Claude is doing" removes the hook settings file; the shim then runs `claude` unchanged.
11. **Dork's zsh loader** (`~/.dork/zsh/.zshenv`) only restores `ZDOTDIR`, sources the user's own `.zshenv`, and keeps `~/.dork/bin` first on PATH at each prompt.

## Telemetry

None.
