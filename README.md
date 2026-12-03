# MagicSwitch

One Magic Keyboard, two Macs. Want to type on your work Mac? Use its trackpad to click **Keyboard → Use keyboard on this Mac** in the menu bar. To switch back, do the same on your personal Mac.

MagicSwitch asks the other Mac to release the keyboard, then connects it to the Mac you’re using. Both Macs need to be awake, on the same local network, and already paired with the keyboard. Keep a mouse or trackpad available on each Mac so you can click the menu.

**Current status:** This is a prototype you build on each Mac using Terminal. The build has been verified. Switching a physical keyboard back and forth still needs testing.

## 1. Install the app on both Macs

Do these steps on **each** Mac. Open **Terminal** with Spotlight (press **⌘ Space**, type **Terminal**, then press **Return**).

1. Run `xcode-select --install`. If an installer opens, let it finish. If Terminal says the tools are already installed, continue.
2. Run `brew --version`. If Terminal says “command not found,” follow the [Homebrew installation instructions](https://brew.sh/) and the installer’s **Next steps**, then reopen Terminal.
3. Paste this block into Terminal. It installs the Bluetooth helper, downloads MagicSwitch, builds it, and opens the app.

   ```sh
   brew install blueutil &&
   mkdir -p ~/Applications &&
   cd ~ &&
   git clone https://github.com/ekim322/MagicSwitch.git &&
   cd MagicSwitch &&
   ./build.sh &&
   cp -R build/MagicSwitch.app ~/Applications/ &&
   open ~/Applications/MagicSwitch.app
   ```

Look for **Keyboard** at the top of your screen. That menu is the app. If you already cloned the project, open Terminal in that folder and start at `./build.sh`.

## 2. Find the keyboard and each Mac’s login name

On **each Mac**, run these two commands:

```sh
blueutil --paired
printf '%s@%s.local\n' "$(whoami)" "$(scutil --get LocalHostName)"
```

The first lists paired Bluetooth devices. Find your Magic Keyboard and copy its address (for example, `AA-BB-CC-DD-EE-FF`). If it’s missing on either Mac, pair it in **System Settings → Bluetooth**, then check both lists again. Continue once the keyboard appears on both. Allow Bluetooth access if prompted.

The second command prints this Mac’s network login, such as `alex@Work-Mac.local`. Save both Macs’ logins and label which is which.

## 3. Let the Macs talk to each other

MagicSwitch uses **Remote Login (SSH)** to ask the other Mac to release the keyboard. If your work Mac blocks Remote Login, this version requires your administrator’s help.

1. On **both Macs**, go to **System Settings → General → Sharing → Remote Login**. Turn it on and allow access for your user account.
2. On your **personal Mac**, run the following, replacing the example login with your **work Mac’s** login from step 2:

   ```sh
   other_mac='alex@Work-Mac.local'
   test -f ~/.ssh/id_ed25519 || ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519
   ssh-add --apple-use-keychain ~/.ssh/id_ed25519
   ssh-copy-id -i ~/.ssh/id_ed25519.pub "$other_mac"
   ssh -o BatchMode=yes "$other_mac" 'echo Ready'
   ```

   If asked to create a key, choose a passphrase. On the first connection, confirm the other Mac’s identity, then enter **that Mac’s account password** when prompted. The last command should print **Ready** without asking for a password. That’s the check that MagicSwitch can contact it from the menu bar.

3. Repeat the same block on your **work Mac**, this time setting `other_mac` to your **personal Mac’s** login. Check for **Ready** again.

## 4. Tell MagicSwitch which keyboard to use

On each Mac, click **Keyboard → Configure…**. Enter exactly two lines, then click **Save**:

```text
alex@Work-Mac.local
AA-BB-CC-DD-EE-FF
```

Replace the first line with the **other Mac’s** login. Replace the second with **your keyboard’s** address. The login changes sides when you configure the second Mac.

## Use it

On the Mac you want to type on, click **Keyboard → Use keyboard on this Mac**. Wait for **Switching…** to change back to **Keyboard**, click a text field, and type. To switch back, use the other Mac’s menu. If you closed the app, reopen **MagicSwitch** from your home folder’s **Applications** folder.

If switching fails, check that both Macs are awake and repeat the **Ready** check from the Mac you’re trying to use. If that succeeds, check `blueutil --paired` on both Macs. You can reconnect manually from **System Settings → Bluetooth** using your trackpad.

[MIT license](LICENSE)
