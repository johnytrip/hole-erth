#!/bin/bash
# Builds HOLE ERTH.app next to this script.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP="HOLE ERTH.app"
rm -rf "$APP" ClipDisc.app     # the app’s old name
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/ClipDisc "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"
cp Support/AppIcon.icns "$APP/Contents/Resources/"     # the HOLE ERTH icon; MakeIcon.swift drew the old CD
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $(pwd)/$APP"
