# Setup

> The code is always the source of truth. This file is only a reference for developers; if it disagrees with the code, follow the code.

## Requirements

| Tool | Why | Check |
|---|---|---|
| **Full Xcode** (26+), not only Command Line Tools | `xcodebuild`, macOS SDK, Instruments | `xcodebuild -version` |
| **Metal toolchain** | Compiles libghostty's GPU shaders | `xcrun -sdk macosx metal --version` |
| **Zig 0.17.x** | Ghostty is written in Zig; v1.4.0 needs at least 0.17.0 | `zig version` |
| Swift 6 | Dork's app code | `swift --version` |

No paid Apple Developer account is needed for personal use.

### Installing Xcode

1. Install Xcode from the Mac App Store (~15–20 GB installed) and open it once.
2. `sudo xcode-select -s /Applications/Xcode.app`
3. `sudo xcodebuild -license accept`
4. If `metal` is missing: `xcodebuild -downloadComponent MetalToolchain`

### Installing Zig

`brew install zig`

## Building libghostty

From `vendor/ghostty`:

```sh
zig build -Demit-xcframework=true -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast
```

This produces `macos/GhosttyKit.xcframework` (~3.5 minutes the first time), which `Package.swift` links as a binary target. It must exist before `swift build`, and must be rebuilt after every Ghostty update. Its C API is `include/ghostty.h`.

## Building Dork.app

```sh
scripts/build-app.sh            # release build into build/Dork.app
scripts/build-app.sh --install  # also copies it to /Applications (quit Dork first)
```

`--install` asks a running Dork to quit (it asks you first if something is running; it checks with `ps`, since `pgrep -f` can't see Dork on some Macs), copies the app, and registers it with Launch Services and Spotlight so it shows up in Spotlight and Launchpad. If Spotlight's index is read-only (`mdutil -s /System/Volumes/Data`), run `sudo mdutil -i on /System/Volumes/Data`.

Debug builds (`swift run Dork`) keep their files in `~/.dork-dev`, never touching the installed app's `~/.dork`.

The app bundle holds libghostty's shell integration and terminfo in `Contents/Resources`, `THIRD_PARTY_NOTICES.txt` (the licenses of Ghostty and the libraries and fonts built in; Help → Third-Party Notices), and an icon drawn by Dork itself (`Dork render-icon`, see `Window/IconRenderer.swift`). For development, `swift run Dork` uses `vendor/ghostty/zig-out/share/ghostty` directly.

`Dork --run "<command>"` opens a new tab running that command (for example `open -a Dork --args --run "claude"`).

## Ghostty submodule

Ghostty lives in `vendor/ghostty` as a git submodule **pinned to one commit**. Ghostty changes only reach Dork when we choose to update.

- Pinned to: **v1.4.0** (`83fb956`, 2026-10-27)
- After cloning Dork: `git submodule update --init`

### Updating Ghostty

Roughly monthly, or when Ghostty releases:

1. `cd vendor/ghostty && git fetch --tags && git checkout <new tag>`
2. Check `build.zig.zon` for a new `minimum_zig_version`.
3. Rebuild Dork and use it for a day.
4. Regenerate the licenses of what's built in: `scripts/third-party-notices.py` (reads them from the exact sources Ghostty's build downloaded; the GitHub build check fails if this was skipped). If Ghostty adds a library or font, add it to the list in the script.
5. If it works: commit the new pointer and update the version above. If not: `git checkout <old tag>` and wait.

## Build check

`.github/workflows/build.yml` runs on every push and pull request on GitHub's `xcode-27` runner (Xcode 27.2, Zig 0.17.1): it builds libghostty (cached per Ghostty commit), checks the third-party notices, then builds Dork in debug and Dork.app in release. The self-tests are not run there: they open windows and need a logged-in Mac.

libghostty's embedding API is not stable yet, so expect small breaking changes on updates.
