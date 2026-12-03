#!/bin/sh
set -eu
release=https://github.com/ekim322/MagicSwitch/releases/download/v0.3.0
checksum=94f63e785aedf232cb61643d9cdc72d251b1226439ed9bf9a48fd49cc56f699b
if [ "$(uname -s)" != Darwin ]; then echo "MagicSwitch requires a Mac."; exit 1; fi
if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 13 ]; then echo "MagicSwitch requires macOS 13 or later."; exit 1; fi
if pgrep -x MagicSwitch >/dev/null; then echo "Quit MagicSwitch from its keyboard menu bar icon, then run this installer again."; exit 1; fi
mkdir -p "$HOME/Applications"
stage=$(mktemp -d "$HOME/Applications/.magicswitch.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cd "$stage"
curl -fsSL "$release/MagicSwitch.zip" -o MagicSwitch.zip
echo "$checksum  MagicSwitch.zip" | shasum -a 256 -c -
ditto -x -k MagicSwitch.zip .
codesign --verify --strict MagicSwitch.app
target="$HOME/Applications/MagicSwitch.app"
if [ -e "$target" ]; then mv "$target" previous.app; fi
if ! mv MagicSwitch.app "$target"; then
    if [ -e previous.app ]; then mv previous.app "$target"; fi
    exit 1
fi
open "$target"
