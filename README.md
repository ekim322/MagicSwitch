# MagicSwitch

Claim a paired Magic Keyboard from another Mac using a menu bar command. The receiving Mac asks its peer over SSH to release the keyboard and uses blueutil to connect locally.

## Prototype status

The app builds locally. Handoff with a physical keyboard across two Macs still needs verification. Both Macs must retain a usable pairing with the same keyboard. Keep a trackpad or another input device available to operate each Mac.

## Setup

1. On both Macs, install the Xcode command line tools and Homebrew, then run `brew install blueutil`. Run `blueutil --paired` on each Mac and check that the keyboard appears. Note its address.
2. On each Mac, enable Remote Login for your account in System Settings under General → Sharing. Configure SSH public-key authentication in both directions. Connect once interactively to verify each host key. Confirm that `ssh -o BatchMode=yes user@other-mac.local true` succeeds from each Mac using its peer's actual username and hostname. Follow your organization's Remote Login policy on managed Macs.
3. Run `./build.sh` on each Mac. Copy `build/MagicSwitch.app` into Applications and launch it. Grant Bluetooth access if prompted.
4. On each Mac, select **Keyboard → Configure…** and enter the other Mac's SSH destination and the keyboard address on separate lines.

## Switch and verify

Keep both Macs awake and reachable. Use the receiving Mac's trackpad to select **Keyboard → Use keyboard on this Mac**, click a text field, and type. Repeat in reverse. If the keyboard disconnects but fails to reconnect, use the built-in controls to reconnect it in Bluetooth settings.

## License

MIT. See [LICENSE](LICENSE).
