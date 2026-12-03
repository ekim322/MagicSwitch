#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=build/MagicSwitch.app
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/"
swiftc -module-cache-path build/module-cache Sources/main.swift -o "$app/Contents/MacOS/MagicSwitch"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
