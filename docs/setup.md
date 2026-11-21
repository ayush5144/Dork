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

## Ghostty submodule

Ghostty lives in `vendor/ghostty` as a git submodule **pinned to one commit**. Ghostty changes only reach Dork when we choose to update.

- Pinned to: **v1.4.0** (`83fb956`, 2026-10-27)
- After cloning Dork: `git submodule update --init`

### Updating Ghostty

Roughly monthly, or when Ghostty releases:

1. `cd vendor/ghostty && git fetch --tags && git checkout <new tag>`
2. Check `build.zig.zon` for a new `minimum_zig_version`.
3. Rebuild Dork and use it for a day.
4. If it works: commit the new pointer and update the version above. If not: `git checkout <old tag>` and wait.

libghostty's embedding API is not stable yet, so expect small breaking changes on updates.
