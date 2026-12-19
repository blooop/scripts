# Autoinstall files

| File | For | Published |
| --- | --- | --- |
| `xubuntu-26.04.yaml` | a real laptop; asks for Wi-Fi, disk, encryption, user and hostname | yes, at `/ai` |
| `xubuntu-26.04-vm.yaml` | the test VM only; wipes the disk with no question | never |

## Install a laptop

This is what the VM test showed with the 26.04.1 ISO.

1. Write the ISO to a stick with `flash_ubuntu_usb.sh` and boot it. The boot menu
   starts **Try or Install Xubuntu** by itself.
2. The live desktop opens. No installer window opens by itself. Double-click
   **Install Xubuntu 26.04.1 LTS** on the desktop.
3. Click **Next** on the first pages until the installer asks "How would you like
   to install Xubuntu?". On the network page, connect to the Wi-Fi: the next step
   downloads the file. The language and keyboard choices do not matter, because the
   file sets them.
4. Choose **Automated with autoinstall file** and click **Next**.
5. Type `https://blooop.github.io/scripts/ai` and click **Import**. Type the
   `https://` too. The installer rejects a URL with no scheme as "Invalid URL".
   No "continue with autoinstall?" question follows. The installer goes to the
   next page at once, and **Back** is disabled from here on.
6. The installer then shows only these pages:
   1. Internet connection. Choose the Wi-Fi here.
   2. Disk setup: erase the disk, or manual installation.
   3. Encryption and file system: none, a passphrase, or advanced options.
   4. Create your account: your name, the computer name, the user name and the
      password.
   5. Ready to install. This page is the last confirmation before the installer
      erases the disk. It says "Proprietary software: None". That is wrong. The
      installer still installs the drivers and codecs (`ubuntu-restricted-addons`).
7. Click **Install**. When the install ends, restart and remove the stick.
8. The first boot goes to the login screen. No first-boot wizard shows, and the
   computer name is the one you typed. Cloud-init sets the language
   (`en_GB.UTF-8`) and timezone (`Europe/London`) during this boot. At the end of
   the install they are still `C.UTF-8` and UTC, and that is normal.
9. Log in. A terminal named `setup` opens and runs the one-liner. See the next
   section.

The keyboard (`gb`), third-party drivers and codecs are fixed in the file too. No
page asks for the language, keyboard, timezone, apps, or drivers and codecs.

## The first-login hook

The file's `late-commands` write two files into the new system:

- `/usr/local/bin/setup-first-login`
- `/etc/xdg/autostart/setup.desktop`, which opens `xfce4-terminal` on that script at
  every login until the hook is removed.

The script waits up to 60 s for the network, then downloads
`https://blooop.github.io/scripts/setup` and runs it with `bash`. If the download
fails, it says why and asks you to press Enter to try again. It downloads to a file first and does
not pipe into `bash`. With a pipe, a failed download gives `bash` empty input, `bash`
exits 0, and the hook would remove itself.

When setup exits 0, the hook removes itself in two steps:

1. It writes `~/.config/autostart/setup.desktop` with `Hidden=true`. That stops the
   hook for this user, and needs no root.
2. It runs `sudo -n rm -f /etc/xdg/autostart/setup.desktop`. `setup.sh` keeps the sudo
   password alive in this terminal until it ends, so this usually works with no
   prompt. If sudo wants the password again, the hook prints the command to run by
   hand. The system file then matters only for users made later.

`setup.sh` does the same two steps itself at the end of a full run that exits 0
(`setup.sh` with no mode). So a run that you start by hand also turns the hook off,
and the hook does not run setup again at the next login. `setup.sh apps` leaves the
hook as it is.

When setup fails, the terminal stays open with the exit status, and the hook runs
again at the next login.

`xfce4-terminal --hold` keeps the window open after the hook ends, so you can read
the summary. The hook's last line always says: "Close this window (×) when you have
read the summary."

When the download fails, the terminal shows the `wget` exit status. With no network
(exit 4) it shows:

```
Could not download https://blooop.github.io/scripts/setup (wget exit 4).
No network. Connect to the network (Wi-Fi), then press Enter to try again.
Ctrl+C stops. Setup then runs again at the next login.
```

The middle line changes with the exit status:

- 8 (the site gave an error answer, for example 404), or 0 with an empty page:
  `The network works, but the site gave an error. The site can be down for a`
  `short time: press Enter to try again, or try again later.`
- 5 (TLS): `The secure connection failed. Check the date and time, then press Enter to try again.`
- any other status: `Check the network, then press Enter to try again.`

After Ctrl+C the hook files stay, and the hook runs again at the next login.

## Test the interactive file in the VM

Run this with no other VM from `test/vm.sh` running:

```sh
test/vm.sh gui --autoinstall autoinstall/xubuntu-26.04.yaml
```

It boots the ISO's kernel with the file as a NoCloud seed, the same way `install`
does with the VM file, so no typing is needed to start. It installs to a new
`interactive.qcow2` in the state directory and leaves the `install` snapshot as it
is. The VM stops when the installer reboots.

What you should see, in this order:

1. The live desktop, with no installer window. Double-click **Install Xubuntu
   26.04.1 LTS** on the desktop. The installer service already has the file.
2. The installer opens on the Internet connection page. The VM has a wired network.
3. Disk setup, then Encryption and file system.
4. Create your account, with the computer name.
5. Ready to install, then the install progress.

No page shows for language, keyboard, timezone, or drivers and codecs.

A wrong result is any of these:

- The installer starts at the language or keyboard page. It ignored
  `interactive-sections` and runs a normal install.
- The install starts with no page at all. It ignored `interactive-sections` and
  takes the default disk layout with no question.
- An error page about the autoinstall file.

With `SETUP_VM_DISPLAY=none` the VM has no window. Save the screen from another
shell with `test/vm.sh screen FILE.png`.

To boot the installed system, run `test/vm.sh gui --installed`. It boots
`interactive.qcow2` with no ISO. Log in, and the `setup` terminal opens.

To test the URL that you type on a real laptop, run:

```sh
test/vm.sh gui --iso autoinstall/xubuntu-26.04.yaml
```

It boots the plain ISO and serves the file. It prints the URL to type, for example
`http://10.0.2.2:34711/user-data`. Follow "Install a laptop" from step 2, with that
URL. The same pages show as with `--autoinstall`.
