#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=build/MagicSwitch.app
mkdir -p "$app/Contents/MacOS"
cp Resources/Info.plist "$app/Contents/"
for arch in arm64 x86_64; do
    swiftc -O -target "${arch}-apple-macos13.0" -module-cache-path build/module-cache Sources/main.swift -o "build/MagicSwitch-$arch"
done
lipo -create build/MagicSwitch-arm64 build/MagicSwitch-x86_64 -output "$app/Contents/MacOS/MagicSwitch"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
