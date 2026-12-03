# MagicSwitch

Use one Magic Keyboard with two Macs. On whichever Mac you want to type on, click **Keyboard → Use keyboard on this Mac**.

## Install

On **each Mac**, open Terminal (press **⌘ Space** and type **Terminal**), paste this one command, and press Return:

```sh
curl -fsSL https://raw.githubusercontent.com/ekim322/MagicSwitch/v0.2.0/install.sh | /bin/sh
```

The installer downloads the app, verifies it, and opens it. Look for **Keyboard** in the menu bar at the top of the screen. You can also [download the Mac app](https://github.com/ekim322/MagicSwitch/releases/download/v0.2.0/MagicSwitch.zip) and unzip it yourself. This preview is ad-hoc signed and has not been notarized by Apple.

## Set up

1. Keep both Macs awake on the same local network. Allow **Bluetooth** and **Local Network** access if macOS asks.
2. On **each Mac**, open the **Keyboard** menu and select your Magic Keyboard under **Choose your keyboard**. The list shows devices already paired in macOS. If yours is missing, pair it in **System Settings → Bluetooth** and check that it appears on both Macs.
3. On **one Mac**, open **Keyboard** and select the other Mac’s name. On the other Mac, click **Connect** to approve.

## Switch

On the Mac you want to use, click **Keyboard → Use keyboard on this Mac** with its trackpad or mouse, then click a text field and type. To switch back, use the same menu on the other Mac. If you quit the app or the Macs disconnect, select the other Mac’s name again.

Requires macOS 13 or later on Intel or Apple silicon. This preview still needs a physical two-Mac handoff test. If the keyboard disconnects and doesn’t reconnect, use your trackpad to reconnect it in Bluetooth settings.

[MIT license](LICENSE)
