# Dork

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

A fast, native macOS workspace for AI coding agents, built on [libghostty](https://github.com/ghostty-org/ghostty).

Workspaces on the left, tabs in the center, Files / Find / Agents / History on the right, a command palette on ⇧⌘P. Dork knows which tabs are Claude Code sessions, what state they're in, how much memory they use, and closes stale ones without losing the conversation.

Status: early. See [docs/roadmap.md](docs/roadmap.md).

## Build

Requirements are in [docs/setup.md](docs/setup.md).

```sh
git submodule update --init
(cd vendor/ghostty && zig build -Demit-xcframework=true -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast)
swift run Dork                       # development
scripts/build-app.sh --install       # Dork.app in /Applications
```

## Docs

- [Architecture](docs/architecture.md)
- [Performance](docs/performance.md)
- [Security](docs/security.md)
- [Setup](docs/setup.md)
- [Roadmap](docs/roadmap.md)

## License

MIT
