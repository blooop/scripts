#!/usr/bin/env bash
# gui --installed boots the system that gui --iso or --autoinstall installed on
# interactive.qcow2, with its own firmware variables. It keeps that disk, and never
# boots the snapshot disk or the ISO.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export SETUP_VM_MEM=1G SETUP_VM_DISPLAY=none
mkdir -p "$SETUP_VM_DIR"
: > "$SETUP_VM_DIR/xubuntu-26.04.1-desktop-amd64.iso"
echo snapshot-disk > "$SETUP_VM_DIR/disk.qcow2"

expect_out 'no interactive.qcow2' bash "$VM_SH" gui --installed
expect_out 'unexpected argument' bash "$VM_SH" gui --installed extra

echo installed-disk > "$SETUP_VM_DIR/interactive.qcow2"
echo installed-vars > "$SETUP_VM_DIR/OVMF_VARS.interactive.fd"
: > "$UNIT_TMP/stub.log"
expect_exit 0 bash "$VM_SH" gui --installed
log=$(cat "$UNIT_TMP/stub.log")
check() { if grep -qE -- "$1" <<<"$log"; then pass "$2"; else fail "$2: $log"; fi; }
nocheck() { if grep -qE -- "$1" <<<"$log"; then fail "$2: $log"; else pass "$2"; fi; }
check "file=$SETUP_VM_DIR/interactive.qcow2,if=virtio" "--installed boots interactive.qcow2"
check "file=$SETUP_VM_DIR/OVMF_VARS.interactive.fd" "--installed uses the install's firmware variables"
nocheck '-cdrom|-kernel' "--installed boots no ISO"
nocheck "file=$SETUP_VM_DIR/disk.qcow2" "--installed does not use the snapshot disk"
nocheck 'qemu-img create' "--installed does not make a new disk"
nocheck '-virtfs' "--installed shares no directories"
if [[ $(cat "$SETUP_VM_DIR/interactive.qcow2") == installed-disk ]]; then pass "the installed disk is kept"; else fail "the installed disk changed"; fi
if [[ $(cat "$SETUP_VM_DIR/OVMF_VARS.interactive.fd") == installed-vars ]]; then pass "the firmware variables are kept"; else fail "the firmware variables changed"; fi

finish
