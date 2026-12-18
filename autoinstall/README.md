# Autoinstall files

| File | For | Published |
| --- | --- | --- |
| `xubuntu-26.04.yaml` | a real laptop; asks for Wi-Fi, disk, encryption, user and hostname | yes, at `/ai` |
| `xubuntu-26.04-vm.yaml` | the test VM only; wipes the disk with no question | never |

## Install a laptop

1. Write the ISO to a stick with `flash_ubuntu_usb.sh` and boot it.
2. In the installer, choose **Automated with autoinstall file**.
3. Type `https://blooop.github.io/scripts/ai` and press **Import**. Type the
   `https://` too. The installer rejects a URL with no scheme as "Invalid URL".
4. The installer asks only for the network, the disk (with encryption) and the
   user and hostname. Language (`en_GB.UTF-8`), keyboard (`gb`), timezone
   (`Europe/London`), third-party drivers and codecs are fixed in the file.

Known 26.04 gaps: one partition confirmation still shows, and the first-boot
wizard can reset the hostname. `setup.sh` checks the hostname.

## The first-login hook

The file's `late-commands` write two files into the new system:

- `/usr/local/bin/setup-first-login`
- `/etc/xdg/autostart/setup.desktop`, which opens `xfce4-terminal` on that script at
  every login until the hook is removed.

The script waits up to 60 s for the network, then downloads
`https://blooop.github.io/scripts/setup` and runs it with `bash`. If the download
fails, it asks you to connect and press Enter. It downloads to a file first and does
not pipe into `bash`. With a pipe, a failed download gives `bash` empty input, `bash`
exits 0, and the hook would remove itself.

When setup exits 0, the hook removes itself in two steps:

1. It writes `~/.config/autostart/setup.desktop` with `Hidden=true`. That stops the
   hook for this user, and needs no root.
2. It runs `sudo -n rm -f /etc/xdg/autostart/setup.desktop`. `setup.sh` keeps the sudo
   password alive in this terminal until it ends, so this usually works with no
   prompt. If sudo wants the password again, the hook prints the command to run by
   hand. The system file then matters only for users made later.

When setup fails, the terminal stays open with the exit status, and the hook runs
again at the next login.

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

1. The installer window opens on the network page (wired in the VM).
2. The disk pages, where encryption is one of the choices.
3. The user and hostname page.
4. A summary page before the install, then the install progress.

No page shows for language, keyboard, timezone, or drivers and codecs.

A wrong result is any of these:

- The installer starts at the language or keyboard page. It ignored
  `interactive-sections` and runs a normal install.
- The install starts with no page at all. It ignored `interactive-sections` and
  takes the default disk layout with no question.
- An error page about the autoinstall file.

With `SETUP_VM_DISPLAY=none` the VM has no window. Save the screen from another
shell with `test/vm.sh screen FILE.png`.

This check does not cover the URL that you type on a real laptop. To check that
step, boot with `test/vm.sh gui --iso` and type the URL by hand.
