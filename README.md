# MagicSwitch

Press **Control–Command–Return** on your Magic Keyboard to move it to your other Mac. Press the same shortcut to bring it back. A brief message tells you when the keyboard connects.

## Install on both Macs

[Download MagicSwitch for Mac](https://github.com/ekim322/MagicSwitch/releases/download/v0.3.0/MagicSwitch.zip), unzip it, move **MagicSwitch** into Applications, and open it. If an older copy is running, quit it from its menu bar icon first. Use this version on both Macs.

Or paste this one command into Terminal on each Mac:

```sh
curl -fsSL https://raw.githubusercontent.com/ekim322/MagicSwitch/v0.3.0/install.sh | /bin/sh
```

Requires macOS 13 or newer on Intel or Apple silicon. This preview is ad-hoc signed. Apple hasn’t notarized it, so macOS may prompt or block the downloaded app on first launch.

## First switch

1. Open MagicSwitch on both Macs, keep them awake on the same local network, and allow Bluetooth and Local Network access when asked.
2. Setup finds a paired keyboard. If there’s more than one, choose your Magic Keyboard. It must appear in Bluetooth settings on **both** Macs.
3. In setup on either Mac, choose the other Mac. Compare the six-digit code and click **Pair** on both. The apps remember each other across restarts.
4. With the keyboard connected to one Mac, press **Control–Command–Return**. Type a few words in the setup window on the receiving Mac, then press the shortcut to switch back.

## Everyday use

Leave MagicSwitch running on both Macs. When you want to change where you type, press the shortcut. If you’re at the destination Mac’s trackpad, click the **keyboard icon** in its menu bar and choose **Use keyboard here**. This also tries a direct Bluetooth connection when the other Mac is offline.

Want a different key combination? Open **Switch shortcut** in the keyboard menu on each Mac and choose the same shortcut. To have the app ready after login, turn on **Settings → Open at Login** in that menu.

**If switching fails**, check the message in the keyboard menu. If the other Mac is unavailable before a switch, the app leaves the keyboard connected. If the destination reports a failed connection after release, the source tries to reconnect. If pairing on one Mac removes the keyboard from the other Mac’s Bluetooth settings, this preview can’t complete the handoff with that setup.

**Preview status.** Simulated two-Mac tests cover round trips and recovery. A physical keyboard handoff and typing on two Macs still need confirmation.

[MIT license](LICENSE)
