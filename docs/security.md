# Security

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

A terminal sees everything typed into it, including passwords and API keys. Dork treats that as its most serious responsibility.

## Rules

1. **Never log keystrokes or terminal content.** Logs contain events and errors only.
2. **The hook socket is local and private.** It is a Unix domain socket (cannot be reached over the network) at `~/.dork/agent.sock`. The `~/.dork` folder is `0700` and the socket is `0600`, so only the user's own account can connect.
3. **No network listeners.** Dork opens no TCP ports.
4. **Hook events carry state, not content.** The hook command sends session ID, event name, working folder and process ID. It does not forward prompts or tool output.
5. **The History view reads transcripts in place.** It does not copy them anywhere or send them anywhere.
6. **Pastes that could run commands ask first.** If pasted text contains line breaks or control characters, Dork shows a confirmation. Programs asking to read the clipboard are also asked about, and programs asking to *write* the clipboard with confirmation are refused for now.
7. **Closing a process asks first.** Close and Close stale always confirm inline before ending anything.

## Telemetry

None.
