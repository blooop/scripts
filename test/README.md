# VM test for setup.sh

`test/vm.sh` installs Xubuntu 26.04 in a QEMU VM with no input. Then it runs
`setup.sh` from this working tree inside the VM and reports the result.

## Commands

```sh
test/vm.sh install           # empty disk -> autoinstall -> logged-in desktop -> snapshot
test/vm.sh run               # back to the snapshot, boot, run setup.sh, report
test/vm.sh run --script F    # the same, but run the file F instead of setup.sh
test/vm.sh gui               # open the VM in a window (--reset: from the snapshot first)
test/vm.sh gui --iso [F]     # boot the plain installer ISO on a disk of its own, and
                             #   serve F at the URL that it prints
test/vm.sh gui --autoinstall F   # boot the installer with the autoinstall file F, on a
                             #   disk of its own; see autoinstall/README.md
test/vm.sh gui --installed   # boot the system that --iso or --autoinstall installed
test/vm.sh screen F.png      # save the screen of the running VM
test/vm.sh stop              # stop a VM that this script started
```

`gui` boots the disk as the last `run` left it: setup has already run there, so
you see a login screen and a set-up desktop, not a first start. `gui --reset`
first restores the clean `just-installed` snapshot. For a first start that you
drive yourself, from the installer on, use `gui --iso` or `gui --autoinstall F`.

`SETUP_VM_DISK_SIZE` sets the size of a new disk (default `40G`). A full
devcontainer build with large images needs more: `120G` or so. The file on the
host grows only as the VM uses space.

`SETUP_VM_DISPLAY` sets the QEMU display of `gui` (default `gtk`; `none` for no
window).

`install` downloads the ISO once and checks its signed checksum with
`flash_ubuntu_usb.sh --dry-run`. Then it installs with
`autoinstall/xubuntu-26.04-vm.yaml`. It boots the new system once and waits for the
desktop. It saves a screenshot, powers off and takes the qcow2 snapshot
`just-installed`. With KVM the whole command takes about 20 minutes.

`bash test/vm_unit.sh` runs the unit checks for `vm.sh` in `test/unit/`. They need no VM.

`run` exits 0 only when the setup script exits 0 and its summary has only valid step
lines, at least one, and no failed core step.

The ISO, `disk.qcow2`, the firmware variables, `serial.log`, `desktop.png` and the
`run/` results all go in `~/.cache/setup-vm/`. Set `SETUP_VM_DIR` to move them.
Nothing goes in the repo.

| Variable | Default |
| --- | --- |
| `SETUP_VM_DIR` | `~/.cache/setup-vm` |
| `SETUP_VM_DISK_SIZE` | `40G` |
| `SETUP_VM_MEM` | `8G`; MiB (`4096`) or a whole number with `M` or `G` |
| `SETUP_VM_CPUS` | `4` |
| `SETUP_VM_INSTALL_TIMEOUT` | `5400` s |
| `SETUP_VM_BOOT_TIMEOUT` | `600` s |
| `SETUP_VM_RUN_TIMEOUT` | `3600` s |
| `SETUP_VM_HOOK_START_TIMEOUT` | `120` s from the desktop to the start of the run |
| `SETUP_VM_SCRIPT` | none, same as `--script` |
| `SETUP_VM_DISPLAY` | `gtk`, the display of `gui` |

## Host packages

```sh
sudo apt install qemu-system-x86 qemu-utils ovmf xorriso python3 curl gpg
```

You need no root to run the VM. `vm.sh` uses KVM when your user can write
`/dev/kvm`. Without it, `vm.sh` warns and falls back to TCG, and an install takes
hours. `vm.sh` names any package that is missing.

## How it works

- The installer gets the autoinstall file from a local `python3 -m http.server`.
  `vm.sh` boots the kernel and initrd from the ISO directly, with
  `autoinstall ds=nocloud-net;s=http://10.0.2.2:<port>/` on the kernel command line.
  So there is no boot menu to edit and no "continue with autoinstall?" question. The
  install runs in the live session's installer service; no installer window opens.
- The VM user is `tester`, password `tester`, with automatic login and sudo with no
  password. The power button shuts the VM down with no dialog, so `vm.sh` can stop
  it cleanly.
- The guest writes markers that start with `SETUP-VM:` to its serial console.
  `vm.sh` records the console in `~/.cache/setup-vm/serial.log` and waits on
  these markers.
- `run` shares two host directories into the VM with virtio-9p:
  - The working tree, read-only, mounted at `/mnt/scripts`.
  - `~/.cache/setup-vm/run/`, writable, mounted at `/mnt/setup-run`.

## Result contract for setup.sh

On the first login, `/etc/xdg/autostart/setup.desktop` opens `xfce4-terminal`, which
runs `/usr/local/bin/setup-vm-hook`. The hook does these steps:

1. It copies the working tree, without `.git`, to `~/projects/scripts`. That copy is
   not a git checkout, so `setup.sh` must skip "switch the remote to SSH" when
   `.git` is missing.
2. It runs `bash ~/projects/scripts/setup.sh` with the current directory set to
   `~/projects/scripts`. With `--script F`, it runs a copy of `F` at
   `/mnt/setup-run/entry.sh` instead. It sets these variables:
   - `SETUP_UNATTENDED=1`: take the menu defaults, ask no question, skip the logins.
   - `SETUP_SUMMARY_FILE=/mnt/setup-run/summary`: where the summary goes.
3. `setup.sh` writes one line per step to `$SETUP_SUMMARY_FILE` before it exits,
   in this form:

   ```
   <status> <kind> <name>
   ```

   `<status>` is `ok`, `fail` or `skip`. `<kind>` is `core` or `optional`.
   `<name>` is the rest of the line. For example: `ok core dotfiles` or
   `fail optional install_zerotier.sh`. A core step that fails also makes
   `setup.sh` exit non-zero.
4. The hook saves the output in `/mnt/setup-run/output.log` and copies
   `~/.local/state/setup/` to `/mnt/setup-run/state/`. It writes the exit status to
   `/mnt/setup-run/exit-status`, and the marker `SETUP-VM: setup exit=<n>` to the
   serial console.
5. When the exit status is 0, the hook removes itself. `setup.sh` (a full run that
   exits 0) removes the hook first, in the same two steps, so a run started by hand
   also turns it off. The hook's own steps then change nothing. Only `vm.sh run` writes
   `/mnt/setup-run/request`; `vm.sh gui` removes it, so a login in the window
   runs no setup, even after `--reset` or a failed run.

`vm.sh run` passes when all of these are true:

- `exit-status` is `0`.
- Each line in `summary` is a step line in the form above, or is blank.
- `summary` has at least one step line.
- No step line starts with `fail core`.

`run` stops before `SETUP_VM_RUN_TIMEOUT` when the hook cannot finish: when the
hook reached the desktop and started no run in `SETUP_VM_HOOK_START_TIMEOUT`, or
when it wrote `setup exit=` to the console and no `exit-status`. `run` saves
`screen.png` in these cases too.

On the host, the results are in `~/.cache/setup-vm/run/`: `exit-status`, `summary`,
`output.log`, `state/`, `serial.log` and `screen.png`.
