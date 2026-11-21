# Security

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

A terminal sees everything typed into it, including passwords and API keys. Dork treats that as its most serious responsibility.

## Rules

1. **Never log keystrokes or terminal content.** Logs contain events and errors only.
2. **Dork's files are private.** `~/.dork` is `0700`; `terminal.conf` and `workspaces.json` inside it are `0600`. `workspaces.json` holds workspace names, folders and tab directories only, never terminal content. Agent tracking reads the process table and needs no hooks; if hooks are added later, they will use a Unix domain socket in `~/.dork` with the same permissions.
3. **No network listeners.** Dork opens no TCP ports.
4. **Process inspection stays local and read-only.** Dork reads Claude processes' arguments and environment only to find `DORK_TAB_ID`, `CLAUDE_CONFIG_DIR` and `CLAUDE_CODE_SESSION_ID`. Nothing is stored or sent anywhere.
5. **The History view reads transcripts in place.** It does not copy them anywhere or send them anywhere.
6. **Pastes that could run commands ask first.** If pasted text contains line breaks or control characters, Dork shows a confirmation. Programs asking to read the clipboard are also asked about, and programs asking to *write* the clipboard with confirmation are refused for now.
7. **Closing a process asks first.** Close and Close stale always confirm inline before ending anything.

8. **Clean shell environment.** Shells never inherit variables (tokens, sockets, session IDs) from the program that launched Dork.
9. **Ad-hoc signing.** `scripts/build-app.sh` signs Dork.app without a keychain certificate, so building never asks for the keychain.

## Telemetry

None.
