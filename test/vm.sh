#!/usr/bin/env bash
# test/vm.sh — install Xubuntu 26.04 in a QEMU VM with no input, then test setup.sh in it.
#
#   test/vm.sh install            empty disk -> autoinstall -> logged-in desktop -> snapshot
#   test/vm.sh run [--script F]   back to the snapshot, boot, run setup.sh (or F), report
#   test/vm.sh gui [--reset]      open the VM in a window
#   test/vm.sh gui --iso [F]      boot the installer ISO on a fresh disk of its own
#                                 (interactive.qcow2); serve F for its URL page
#   test/vm.sh gui --autoinstall F the same, with F as autoinstall on the kernel line
#   test/vm.sh gui --installed    boot the system that --iso or --autoinstall installed
#   test/vm.sh screen F.png       save the screen of the running VM
#   test/vm.sh stop               stop the VM that this script started
#
# The result contract with setup.sh is in test/README.md. State lives in
# $SETUP_VM_DIR (default ~/.cache/setup-vm), never in the repo.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FLAVOUR=xubuntu
VERSION=26.04.1
STATE=${SETUP_VM_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/setup-vm}
ISO=$STATE/$FLAVOUR-$VERSION-desktop-amd64.iso
DISK=$STATE/disk.qcow2
DISK_SIZE=${SETUP_VM_DISK_SIZE:-40G}
VARS=$STATE/OVMF_VARS.fd
SNAP=just-installed
SNAP_VARS=$STATE/OVMF_VARS.$SNAP.fd
SERIAL=$STATE/serial.log
PIDFILE=$STATE/qemu.pid
MON=$STATE/monitor.sock
RUN_DIR=$STATE/run
MEM=${SETUP_VM_MEM:-8G}
CPUS=${SETUP_VM_CPUS:-4}
INSTALL_TIMEOUT=${SETUP_VM_INSTALL_TIMEOUT:-5400}
BOOT_TIMEOUT=${SETUP_VM_BOOT_TIMEOUT:-600}
RUN_TIMEOUT=${SETUP_VM_RUN_TIMEOUT:-3600}
HOOK_START_TIMEOUT=${SETUP_VM_HOOK_START_TIMEOUT:-120}
WAIT_STEP=${WAIT_STEP:-5}

say() { echo "vm.sh: $*"; }
die() { echo "vm.sh: ERROR: $*" >&2; exit 1; }

for t in INSTALL BOOT RUN HOOK_START; do
    v=${t}_TIMEOUT
    [[ ${!v} =~ ^[1-9][0-9]*$ ]] \
        || die "SETUP_VM_${t}_TIMEOUT='${!v}' is not a time; use whole seconds (5400), with no unit"
done
unset t v

usage() {
    sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
    exit 2
}

# ─── Host checks ───────────────────────────────────────────────────────────────
find_ovmf() {
    local code vars
    for code in "${OVMF_CODE:-}" /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_CODE.fd \
                /usr/share/edk2/x64/OVMF_CODE.4m.fd /usr/share/edk2/ovmf/OVMF_CODE.fd; do
        [[ -n $code && -r $code ]] || continue
        vars=${OVMF_VARS:-${code/CODE/VARS}}
        if [[ -r $vars ]]; then
            OVMF_CODE=$code OVMF_VARS=$vars
            return 0
        fi
    done
    return 1
}

check_host() {
    local missing=() t
    for t in qemu-system-x86_64 qemu-img python3; do
        command -v "$t" >/dev/null || missing+=("$t")
    done
    if [[ ${1:-} == install ]]; then
        for t in curl gpg sha256sum; do command -v "$t" >/dev/null || missing+=("$t"); done
        command -v xorriso >/dev/null || command -v 7z >/dev/null || missing+=("xorriso (or 7z)")
    fi
    find_ovmf || missing+=("OVMF firmware (set OVMF_CODE and OVMF_VARS)")
    if ((${#missing[@]})); then
        die "missing on the host: ${missing[*]}
  On Ubuntu: sudo apt install qemu-system-x86 qemu-utils ovmf xorriso python3 curl gpg"
    fi
    local kvm=${KVM_DEV:-/dev/kvm}
    if [[ -r $kvm && -w $kvm ]]; then
        ACCEL=(-accel kvm -cpu host)
    else
        say "WARNING: $kvm is not usable, falling back to TCG. Expect an install of hours.
  Raise SETUP_VM_INSTALL_TIMEOUT (now ${INSTALL_TIMEOUT}s) and SETUP_VM_RUN_TIMEOUT (now ${RUN_TIMEOUT}s) to match."
        ACCEL=(-accel tcg -cpu max)
    fi
}

# vm_running <pid>: the pid is alive and is a VM of this script, not a reused pid.
# Only that QEMU has $PIDFILE as a whole argv element (from `-pidfile $PIDFILE`);
# a match on "setup-vm" would also take `tail -f ~/.cache/setup-vm/serial.log`.
vm_running() {
    local arg
    kill -0 "$1" 2>/dev/null || return 1
    while IFS= read -r -d '' arg; do
        [[ $arg == "$PIDFILE" ]] && return 0
    done 2>/dev/null <"/proc/$1/cmdline"
    return 1
}

check_not_running() {
    if [[ -f $PIDFILE ]] && vm_running "$(cat "$PIDFILE")"; then
        die "a VM from this script already runs (pid $(cat "$PIDFILE")). Stop it: test/vm.sh stop"
    fi
}

# ─── QEMU ──────────────────────────────────────────────────────────────────────
QEMU_PID=
HTTP_PID=
BOOT_ARGS=()
SEED_URL=

cleanup() {
    [[ -n $HTTP_PID ]] && kill "$HTTP_PID" 2>/dev/null || true
    if [[ -n $QEMU_PID ]] && kill -0 "$QEMU_PID" 2>/dev/null; then
        say "stopping the VM (pid $QEMU_PID)"
        kill "$QEMU_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# mem_mib <size>: print a QEMU -m size (plain number = MiB, or an M or G suffix) in MiB.
mem_mib() {
    local size=$1
    [[ $size =~ ^([0-9]+)([MmGg]?)$ ]] \
        || die "SETUP_VM_MEM='$size' is not a size; use MiB (4096) or a whole number with M or G (4096M, 8G)"
    case ${BASH_REMATCH[2]} in
        [Gg]) echo $((10#${BASH_REMATCH[1]} * 1024)) ;;
        *) echo $((10#${BASH_REMATCH[1]})) ;;
    esac
}

# start_vm <display> [extra qemu args...]: start QEMU in the background, record its pid.
start_vm() {
    local display=$1; shift
    local mib avail
    mib=$(mem_mib "$MEM") || exit 1
    avail=$(awk '/MemAvailable/ {print int($2/1024)}' "${MEMINFO:-/proc/meminfo}")
    ((avail > mib + 2048)) || die "only ${avail} MiB of RAM free; the VM needs ${mib} MiB plus 2048 for the host. Set SETUP_VM_MEM lower."
    rm -f "$MON"
    : > "$SERIAL"
    qemu-system-x86_64 \
        -name setup-vm -machine q35 "${ACCEL[@]}" -smp "$CPUS" -m "$mib" \
        -drive if=pflash,format=raw,unit=0,readonly=on,file="$OVMF_CODE" \
        -drive if=pflash,format=raw,unit=1,file="$VARS" \
        -drive file="$DISK",if=virtio,format=qcow2,cache=unsafe,discard=unmap \
        -nic user,model=virtio-net-pci \
        -device virtio-vga -display "$display" \
        -device qemu-xhci -device usb-tablet \
        -serial file:"$SERIAL" \
        -monitor unix:"$MON",server=on,wait=off \
        -pidfile "$PIDFILE" \
        "$@" &
    QEMU_PID=$!
    say "VM started (pid $QEMU_PID). Serial log: $SERIAL"
}

# monitor <command>: send one HMP command to the QEMU monitor.
monitor() {
    python3 - "$MON" "$1" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.settimeout(5)
time.sleep(0.2)
try:
    s.recv(65536)  # banner
except socket.timeout:
    pass
s.sendall((sys.argv[2] + "\n").encode())
time.sleep(1)
s.close()
PY
}

# wait_for <timeout s> <what> <command...>: wait until the command passes or the VM ends.
# Returns 0 when it passes, 3 when the VM ended first, 124 on timeout.
wait_for() {
    local timeout=$1 what=$2; shift 2
    local start=$SECONDS
    say "waiting for: $what (up to ${timeout}s)"
    while ((SECONDS - start < timeout)); do
        if "$@"; then say "reached: $what after $((SECONDS - start))s"; return 0; fi
        kill -0 "$QEMU_PID" 2>/dev/null || return 3
        sleep 5
    done
    return 124
}

vm_gone() { ! kill -0 "$QEMU_PID" 2>/dev/null; }
serial_has() { grep -qa -- "$1" "$SERIAL"; }

# wait_run <timeout s>: wait for the hook to write $RUN_DIR/exit-status. Stop early
# when the hook cannot write it: it reached the desktop and started no run in
# HOOK_START_TIMEOUT s (for example the run dir was not mounted), or it wrote its
# exit marker to the console and no status file.
# Returns 0 when done, 3 when the VM ended, 4 when no run started, 5 when the
# exit marker came without a status, 124 on timeout.
wait_run() {
    local timeout=$1 start=$SECONDS desktop=
    say "waiting for: setup run finished (up to ${timeout}s)"
    while ((SECONDS - start < timeout)); do
        if [[ -s $RUN_DIR/exit-status ]]; then
            say "reached: setup run finished after $((SECONDS - start))s"
            return 0
        fi
        kill -0 "$QEMU_PID" 2>/dev/null || return 3
        if [[ -z $desktop ]] && serial_has "SETUP-VM: desktop reached"; then desktop=$SECONDS; fi
        if [[ -n $desktop ]] && ! serial_has "SETUP-VM: setup start" &&
            ((SECONDS - desktop >= HOOK_START_TIMEOUT)); then
            say "the hook reached the desktop but started no run in ${HOOK_START_TIMEOUT}s"
            return 4
        fi
        if serial_has "SETUP-VM: setup exit="; then
            # The hook writes the status file before the marker; allow one step for 9p.
            sleep "$WAIT_STEP"
            [[ -s $RUN_DIR/exit-status ]] && continue
            say "the hook reported its exit but wrote no exit-status"
            return 5
        fi
        sleep "$WAIT_STEP"
    done
    return 124
}

# ppm_to_png <ppm> <png>: convert a P6 PPM to PNG with the stdlib.
ppm_to_png() {
    python3 - "$1" "$2" <<'PY'
import re, struct, sys, zlib
data = open(sys.argv[1], "rb").read()
m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+(\d+)\s", data)
assert m, "not a P6 PPM"
w, h, maxval, pix = int(m[1]), int(m[2]), int(m[3]), data[m.end():]
assert maxval == 255, f"PPM maxval {maxval}, want 255"
assert len(pix) >= w * h * 3, "PPM pixel data is short"
raw = b"".join(b"\0" + pix[y * w * 3:(y + 1) * w * 3] for y in range(h))
def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b"")
open(sys.argv[2], "wb").write(png)
PY
}

# screendump <png>: save the VM screen as PNG (QEMU writes PPM). A failure only warns.
screendump() {
    local png=$1 ppm=${1%.png}.ppm q
    q=${ppm//\\/\\\\}
    q=${q//\"/\\\"}
    rm -f "$png"
    if monitor "screendump \"$q\"" && sleep 1 && ppm_to_png "$ppm" "$png"; then
        say "screen saved: $png"
    else
        say "WARNING: no screenshot saved to $png"
    fi
    rm -f "$ppm"
}

# shutdown_vm: ACPI power-off, then a hard stop if the guest ignores it.
shutdown_vm() {
    vm_gone && return 0
    say "powering the VM off"
    monitor system_powerdown || true
    if ! wait_for 180 "VM power-off" vm_gone; then
        say "WARNING: the guest did not power off; stopping QEMU"
        monitor quit || kill "$QEMU_PID" 2>/dev/null || true
        sleep 2
    fi
    wait "$QEMU_PID" 2>/dev/null || true
    QEMU_PID=
}

# has_snapshot: the disk has a snapshot whose tag is exactly $SNAP, and its OVMF
# vars copy $SNAP_VARS exists; a revert needs both. The JSON
# from `qemu-img info` names each tag; a word match on the table would also
# take "just-installed-old". No pipe into a reader that can stop early: under
# pipefail that fails the writer with SIGPIPE (shellcheck SC2337).
has_snapshot() {
    local info
    [[ -f $DISK && -f $SNAP_VARS ]] || return 1
    info=$(qemu-img info --output=json "$DISK" 2>/dev/null) || return 1
    python3 -c '
import json, sys
snaps = json.loads(sys.argv[2]).get("snapshots") or []
sys.exit(0 if any(s.get("name") == sys.argv[1] for s in snaps) else 1)
' "$SNAP" "$info" 2>/dev/null
}

# extract_boot: copy the kernel and initrd out of the ISO into $STATE/boot, once.
extract_boot() {
    local boot=$STATE/boot
    mkdir -p "$boot"
    if [[ ! -s $boot/vmlinuz || $boot/vmlinuz -ot $ISO ]]; then
        if command -v xorriso >/dev/null; then
            xorriso -osirrox on -indev "$ISO" -extract /casper/vmlinuz "$boot/vmlinuz" \
                -extract /casper/initrd "$boot/initrd" 2>/dev/null
        else
            7z e -y -o"$boot" "$ISO" casper/vmlinuz casper/initrd >/dev/null
        fi
        chmod u+w "$boot"/*
        touch "$boot/vmlinuz"
    fi
}

# serve_seed <autoinstall file>: serve the file as a NoCloud seed on a local port, and
# set BOOT_ARGS to boot the ISO's kernel with it. `autoinstall` on the kernel command
# line skips the "continue?" question. The guest reaches the host's 127.0.0.1 as
# 10.0.2.2 (user-mode network).
serve_seed() {
    local seed=$STATE/seed port
    rm -rf "$seed" && mkdir -p "$seed"
    cp "$1" "$seed/user-data"
    : > "$seed/meta-data"
    : > "$seed/vendor-data"
    port=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
    python3 -m http.server --bind 127.0.0.1 --directory "$seed" "$port" >"$STATE/seed-http.log" 2>&1 &
    HTTP_PID=$!
    SEED_URL=http://10.0.2.2:$port/user-data
    local cmdline="autoinstall ds=nocloud-net;s=http://10.0.2.2:$port/ console=tty0 console=ttyS0,115200 ---"
    BOOT_ARGS=(-kernel "$STATE/boot/vmlinuz" -initrd "$STATE/boot/initrd" -append "$cmdline")
}

# ─── install ───────────────────────────────────────────────────────────────────
cmd_install() {
    check_host install
    check_not_running
    mkdir -p "$STATE"

    say "step 1/4: get and verify the ISO"
    "$REPO/flash_ubuntu_usb.sh" "$FLAVOUR" "$VERSION" /dev/null --dry-run --dir "$STATE"

    say "step 2/4: extract the kernel and initrd"
    extract_boot

    say "step 3/4: serve the autoinstall seed"
    serve_seed "$REPO/autoinstall/xubuntu-26.04-vm.yaml"

    rm -f "$DISK"
    qemu-img create -q -f qcow2 "$DISK" "$DISK_SIZE"
    cp "$OVMF_VARS" "$VARS"
    chmod u+w "$VARS"

    say "step 4/4: install (a full install takes 10-30 minutes with KVM)"
    start_vm none -no-reboot -cdrom "$ISO" "${BOOT_ARGS[@]}"
    local rc=0
    wait_for "$INSTALL_TIMEOUT" "install finished" vm_gone || rc=$?
    ((rc == 0)) || die "install did not finish in ${INSTALL_TIMEOUT}s (see $SERIAL)"
    QEMU_PID=
    kill "$HTTP_PID" 2>/dev/null || true
    HTTP_PID=
    serial_has "SETUP-VM: install finished" \
        || die "the installer stopped before its late-commands ran (see $SERIAL)"
    cp "$SERIAL" "$STATE/serial-install.log"

    say "first boot of the installed system"
    start_vm none
    rc=0
    wait_for "$BOOT_TIMEOUT" "desktop reached" serial_has "SETUP-VM: desktop reached" || rc=$?
    ((rc == 0)) || die "no desktop after ${BOOT_TIMEOUT}s (wait result $rc; see $SERIAL)"
    sleep 20  # let the panel and the terminal paint
    screendump "$STATE/desktop.png"
    shutdown_vm
    cp "$SERIAL" "$STATE/serial-firstboot.log"

    qemu-img snapshot -c "$SNAP" "$DISK"
    cp "$VARS" "$SNAP_VARS"
    say "install: done. Snapshot '$SNAP' taken in $DISK"
}

# ─── run ───────────────────────────────────────────────────────────────────────
cmd_run() {
    local script=
    while (($#)); do
        case $1 in
            --script) script=${2:?--script needs a file}; shift 2 ;;
            *) die "unknown option for run: $1" ;;
        esac
    done
    if [[ -z $script ]]; then
        script=${SETUP_VM_SCRIPT:-}
    fi
    if [[ -n $script ]]; then
        [[ -f $script ]] || die "no such script: $script"
    else
        [[ -f $REPO/setup.sh ]] || die "no setup.sh in $REPO (use --script FILE to run another script)"
    fi
    check_host
    check_not_running
    has_snapshot || die "no '$SNAP' snapshot; run: test/vm.sh install"

    say "back to snapshot '$SNAP'"
    qemu-img snapshot -a "$SNAP" "$DISK"
    cp "$SNAP_VARS" "$VARS"

    rm -rf "$RUN_DIR" && mkdir -p "$RUN_DIR"
    chmod 0777 "$RUN_DIR"
    [[ -n $script ]] && cp "$script" "$RUN_DIR/entry.sh"
    date -Is > "$RUN_DIR/request"

    start_vm none \
        -virtfs local,path="$REPO",mount_tag=scripts,security_model=none,readonly=on \
        -virtfs local,path="$RUN_DIR",mount_tag=setup_run,security_model=none
    local rc=0
    wait_run "$RUN_TIMEOUT" || rc=$?
    # The screen helps on a stall too, so save it whenever the VM still runs.
    if ! vm_gone; then
        sleep 3
        screendump "$RUN_DIR/screen.png"
    fi
    shutdown_vm
    cp "$SERIAL" "$RUN_DIR/serial.log"
    ((rc == 0)) || die "the setup run did not finish (wait result $rc; see $RUN_DIR/serial.log)"

    local status
    status=$(tr -d '[:space:]' < "$RUN_DIR/exit-status")
    say "setup exit status: $status"
    if [[ -s $RUN_DIR/summary ]]; then
        say "summary:"
        sed 's/^/  /' "$RUN_DIR/summary"
    fi
    say "results: $RUN_DIR"
    verdict "$status" "$RUN_DIR/summary"
}

# verdict <exit status> <summary file>: pass only on exit 0, a summary of valid
# step lines (blank lines aside) with at least one step, and no failed core step.
verdict() {
    local status=$1 summary=$2 line n=0 steps=0 core_failed=0
    local valid='^(ok|fail|skip)[[:space:]]+(core|optional)[[:space:]]+[^[:space:]]'
    [[ $status == 0 ]] || { say "FAIL: setup exited $status"; return 1; }
    [[ -s $summary ]] || { say "FAIL: setup wrote no summary"; return 1; }
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        [[ $line =~ ^[[:space:]]*$ ]] && continue
        [[ $line =~ $valid ]] || { say "FAIL: summary line $n: $line"; return 1; }
        steps=$((steps + 1))
        [[ $line =~ ^fail[[:space:]]+core[[:space:]] ]] && core_failed=1
    done <"$summary"
    ((steps > 0)) || { say "FAIL: summary has no step line"; return 1; }
    ((core_failed == 0)) || { say "FAIL: a core step failed"; return 1; }
    say "PASS"
}

# ─── gui ───────────────────────────────────────────────────────────────────────
cmd_gui() {
    local mode=disk file=
    case ${1:-} in
        --reset) mode=reset; shift ;;
        --iso)
            mode=iso
            shift
            if [[ -n ${1:-} && $1 != -* ]]; then
                file=$1
                [[ -f $file ]] || die "no such file: $file"
                shift
            fi
            ;;
        --autoinstall)
            mode=autoinstall
            file=${2:-}
            [[ -n $file ]] || die "--autoinstall needs a file"
            [[ -f $file ]] || die "no such file: $file"
            shift 2
            ;;
        --installed) mode=installed; shift ;;
        "") ;;
        *) die "unknown option for gui: $1" ;;
    esac
    (($# == 0)) || die "unexpected argument: $1"
    check_host
    check_not_running
    local extra=() display=${SETUP_VM_DISPLAY:-gtk}
    case $mode in
        iso | autoinstall)
            # Install to a fresh disk of its own, so the snapshot disk of `install` stays.
            [[ -f $ISO ]] || die "no ISO; run test/vm.sh install first (it downloads the ISO)"
            DISK=$STATE/interactive.qcow2
            VARS=$STATE/OVMF_VARS.interactive.fd
            rm -f "$DISK"
            qemu-img create -q -f qcow2 "$DISK" "$DISK_SIZE"
            cp "$OVMF_VARS" "$VARS"
            chmod u+w "$VARS"
            extra=(-cdrom "$ISO")
            if [[ $mode == autoinstall ]]; then
                # The kernel-argument route: the installer gets the file at boot.
                extract_boot
                serve_seed "$file"
                extra+=("${BOOT_ARGS[@]}")
                say "installer with $file on $DISK"
            elif [[ -n $file ]]; then
                # The URL route: type the URL in the installer's "automated" page.
                serve_seed "$file"
                say "installer on $DISK; in its autoinstall page, type: $SEED_URL"
            fi
            say "the VM stops when the installer reboots"
            start_vm "$display" -no-reboot "${extra[@]}"
            wait "$QEMU_PID" || true
            QEMU_PID=
            return 0
            ;;
        installed)
            # The first boot of an interactive install: its disk, its firmware
            # variables, no ISO. No shared directories: the interactive file has no
            # VM hook to read them.
            DISK=$STATE/interactive.qcow2
            VARS=$STATE/OVMF_VARS.interactive.fd
            [[ -f $DISK && -f $VARS ]] \
                || die "no interactive.qcow2 to boot; install one with: test/vm.sh gui --autoinstall F"
            start_vm "$display"
            wait "$QEMU_PID" || true
            QEMU_PID=
            return 0
            ;;
        reset)
            has_snapshot || die "no '$SNAP' snapshot; run: test/vm.sh install"
            qemu-img snapshot -a "$SNAP" "$DISK"
            cp "$SNAP_VARS" "$VARS"
            ;;
        disk)
            [[ -f $DISK ]] || die "no disk; run: test/vm.sh install"
            ;;
    esac
    mkdir -p "$RUN_DIR"
    rm -f "$RUN_DIR/request" "$RUN_DIR/entry.sh"
    start_vm "$display" "${extra[@]}" \
        -virtfs local,path="$REPO",mount_tag=scripts,security_model=none,readonly=on \
        -virtfs local,path="$RUN_DIR",mount_tag=setup_run,security_model=none
    wait "$QEMU_PID" || true
    QEMU_PID=
}

# screen <png>: save the screen of the VM that runs now.
cmd_screen() {
    local png=${1:-}
    [[ -n $png ]] || die "usage: test/vm.sh screen FILE.png"
    if ! [[ -f $PIDFILE ]] || ! vm_running "$(cat "$PIDFILE")"; then
        die "no VM from this script runs"
    fi
    png=$(realpath -m "$png")
    screendump "$png"
    [[ -s $png ]]
}

cmd_stop() {
    [[ -f $PIDFILE ]] || { say "no VM pidfile"; return 0; }
    local pid
    pid=$(cat "$PIDFILE")
    if vm_running "$pid"; then
        kill "$pid"
        say "stopped pid $pid"
    else
        say "no VM runs"
    fi
    rm -f "$PIDFILE"
}

# Stop here when a test sources this file to call its functions.
[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0

case ${1:-} in
    install) shift; cmd_install "$@" ;;
    run) shift; cmd_run "$@" ;;
    gui) shift; cmd_gui "$@" ;;
    stop) cmd_stop ;;
    screen) shift; cmd_screen "$@" ;;
    *) usage ;;
esac
