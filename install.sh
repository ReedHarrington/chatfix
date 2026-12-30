#!/bin/bash
# Builds ChatFix on this Mac, installs it and starts it at every login.
# Run it again after "git pull" to update. No administrator password is needed.
#   --no-start   build and copy the files only
set -euo pipefail
cd "$(dirname "$0")"
VERSION=10
stop() { echo "ChatFix was not installed: $1" >&2; exit 1; }

[ "$(uname -m)" = arm64 ] || stop "it needs a Mac with an Apple chip (M1 or later)."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || stop "it needs macOS 26 or later."
xcode-select -p >/dev/null 2>&1 || stop "Apple's command line tools are missing. Run: xcode-select --install"

data="$HOME/Library/Application Support/ChatFix"
agent="$HOME/Library/LaunchAgents/local.chatfix.plist"
apps="${CHATFIX_APPS:-/Applications}"
[ -w "$apps" ] || apps="$HOME/Applications"

echo "Building (about a minute)..."
rm -rf build; mkdir -p build/ChatFix.app/Contents/MacOS
swiftc -O -target arm64-apple-macos26.0 -o build/ChatFix.app/Contents/MacOS/ChatFix main.swift sentence.swift feedback.swift \
    || stop "the build failed. Updating Apple's command line tools in Software Update usually fixes this."
# macOS ties the keyboard permission to one exact build. An ID per build gives a changed
# build its own switch in System Settings, not an old one that looks on but does nothing.
build=$(shasum -a 256 build/ChatFix.app/Contents/MacOS/ChatFix | cut -c1-8)
cat > build/ChatFix.app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>ChatFix</string>
    <key>CFBundleIdentifier</key><string>com.local.chatfix.b$build</string>
    <key>CFBundleName</key><string>ChatFix</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - build/ChatFix.app

mkdir -p "$apps" "$data" "$(dirname "$agent")"
[ -e "$data/ignore.txt" ] || cp ignore.default.txt "$data/ignore.txt"      # keeps your own words on an update

start=yes; [ "${1:-}" = --no-start ] && start=no
[ $start = no ] || launchctl bootout "gui/$UID/local.chatfix" 2>/dev/null || true
rm -rf "$apps/ChatFix.app"
cp -R build/ChatFix.app "$apps/ChatFix.app"

rm -f "$agent"
plutil -create xml1 "$agent"
plutil -insert Label -string local.chatfix "$agent"
plutil -insert ProgramArguments -array "$agent"
plutil -insert ProgramArguments.0 -string "$apps/ChatFix.app/Contents/MacOS/ChatFix" "$agent"
plutil -insert RunAtLoad -bool true "$agent"
plutil -insert KeepAlive -dictionary "$agent"
plutil -insert KeepAlive.SuccessfulExit -bool false "$agent"
plutil -insert LimitLoadToSessionType -string Aqua "$agent"
plutil -insert StandardOutPath -string "$data/chatfix.log" "$agent"
plutil -insert StandardErrorPath -string "$data/chatfix.log" "$agent"

echo "Installed in $apps."
[ $start = yes ] || exit 0
for _ in 1 2 3 4 5; do launchctl bootstrap "gui/$UID" "$agent" 2>/dev/null && break; sleep 1; done
launchctl print "gui/$UID/local.chatfix" >/dev/null 2>&1 || stop "the files are in place, but it did not start. Log out and in again."
echo "ChatFix is running (Abc in the menu bar, unless you hid it)."
echo "Last step: System Settings > Privacy & Security > Accessibility"
echo "(called \"Device Control and Data Access\" on newer systems): turn on ChatFix."
echo "If ChatFix is listed more than once, the ones already on are old: turn on the one that is off."
