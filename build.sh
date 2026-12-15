#!/bin/bash
# Builds ClipDisc.app next to this script.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=ClipDisc.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/ClipDisc "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"
ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"
swift Support/MakeIcon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $(pwd)/$APP"
