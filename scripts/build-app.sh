#!/bin/zsh
# Builds Dork.app (release) into build/ and, with --install, copies it to /Applications.
set -euo pipefail
cd "${0:A:h}/.."

GHOSTTY=vendor/ghostty
APP=build/Dork.app

if [[ ! -d $GHOSTTY/macos/GhosttyKit.xcframework ]]; then
  echo "Building libghostty…"
  (cd $GHOSTTY && zig build -Demit-xcframework=true -Demit-macos-app=false -Dxcframework-target=native -Doptimize=ReleaseFast)
fi

echo "Building Dork (release)…"
swift build -c release

echo "Assembling $APP…"
rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources/ghostty
cp .build/release/Dork $APP/Contents/MacOS/Dork
cp Resources/Info.plist $APP/Contents/Info.plist
# Licenses of the software and fonts built in (Help → Third-Party Notices).
cp Resources/THIRD_PARTY_NOTICES.txt $APP/Contents/Resources/THIRD_PARTY_NOTICES.txt
# libghostty's shell integration and terminfo (found next to the app's Resources/ghostty).
cp -R $GHOSTTY/zig-out/share/ghostty/shell-integration $APP/Contents/Resources/ghostty/
cp -R $GHOSTTY/zig-out/share/terminfo $APP/Contents/Resources/terminfo

# The icon is drawn by Dork itself (IconRenderer), the same drawing as the themed Dock icon.
ICONSET=build/Dork.iconset
rm -rf $ICONSET && mkdir -p $ICONSET
.build/release/Dork render-icon build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out $ICONSET/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon-1024.png --out $ICONSET/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $ICONSET -o build/Dork.icns
rm -rf $ICONSET build/icon-1024.png
cp build/Dork.icns $APP/Contents/Resources/Dork.icns

# Ad-hoc signature: runs on this Mac without using a keychain certificate (no password prompts).
codesign --force --deep --sign - $APP

echo "Built $APP ($(du -sh $APP | cut -f1))"

# Whether the installed Dork is running. (pgrep -f can't see it on some Macs; ps can.)
# (Not grep -q: it stops reading early, ps then fails with "broken pipe", and pipefail turned that into "not running".)
dork_running() { ps -axo comm= | grep -x "/Applications/Dork.app/Contents/MacOS/Dork" >/dev/null; }

if [[ ${1:-} == --install ]]; then
  # Ask a running Dork to quit (it asks you first if something is running) and wait for it.
  if dork_running; then
    osascript -e 'tell application id "dev.dork.Dork" to quit' >/dev/null 2>&1 || true
    # Up to 2 minutes: Dork may be asking whether to quit (things are running).
    for _ in {1..480}; do dork_running || break; sleep 0.25; done
  fi
  if dork_running; then echo "Dork is still open (a quit confirmation may be waiting). Quit it, then run again."; exit 1; fi
  rm -rf /Applications/Dork.app
  cp -R $APP /Applications/Dork.app
  # Make the new copy findable in Spotlight and Launchpad / Apps right away.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Dork.app || true
  mdimport /Applications/Dork.app >/dev/null 2>&1 || true
  echo "Installed /Applications/Dork.app"
fi
