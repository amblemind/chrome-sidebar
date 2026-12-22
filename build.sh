#!/bin/bash
# Builds Chrome Sidebar, installs it in /Applications and restarts it.
set -euo pipefail
cd "$(dirname "$0")"
APP="/Applications/Chrome Sidebar.app"
KC="$HOME/Library/Keychains/chrome-sidebar-signing.keychain-db"
./setup-signing.sh
mkdir -p build
# Both Mac types, and macOS 14 or later, whatever this machine runs.
compile() { swiftc -O -swift-version 5 -target "$1-apple-macos14.0" Sources/main.swift -o "build/ChromeSidebar-$1"; }
compile arm64 & ARM=$!
compile x86_64
wait $ARM
lipo -create build/ChromeSidebar-arm64 build/ChromeSidebar-x86_64 -output build/ChromeSidebar
pkill -x ChromeSidebar 2>/dev/null || true
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp build/ChromeSidebar "$APP/Contents/MacOS/ChromeSidebar"
security unlock-keychain -p chrome-sidebar "$KC"
codesign --force --sign "Chrome Sidebar Local" --keychain "$KC" "$APP"
open "$APP" --args "$@"
echo "installed and started"
