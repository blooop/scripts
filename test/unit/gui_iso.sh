#!/usr/bin/env bash
# gui --iso boots the plain ISO on a fresh interactive.qcow2, never on the snapshot
# disk, and with a file it serves that file for the installer's URL page.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export SETUP_VM_MEM=1G SETUP_VM_DISPLAY=none
mkdir -p "$SETUP_VM_DIR"
: > "$SETUP_VM_DIR/xubuntu-26.04.1-desktop-amd64.iso"
echo snapshot-disk > "$SETUP_VM_DIR/disk.qcow2"
printf '#cloud-config\nautoinstall:\n  version: 1\n' > "$UNIT_TMP/ai.yaml"

expect_out 'no such file' bash "$VM_SH" gui --iso /nonexistent

: > "$UNIT_TMP/stub.log"
expect_exit 0 bash "$VM_SH" gui --iso
log=$(cat "$UNIT_TMP/stub.log")
check() { if grep -qE -- "$1" <<<"$log"; then pass "$2"; else fail "$2: $log"; fi; }
check "file=$SETUP_VM_DIR/interactive.qcow2,if=virtio" "--iso installs to interactive.qcow2"
check '-no-reboot' "--iso stops at the installer's reboot"
check "file=$SETUP_VM_DIR/OVMF_VARS.interactive.fd" "--iso uses firmware variables of its own"
if grep -q -- '-kernel' <<<"$log"; then fail "--iso passed a kernel line"; else pass "--iso boots the ISO's own boot menu"; fi
if grep -q "file=$SETUP_VM_DIR/disk.qcow2" <<<"$log"; then fail "--iso used the snapshot disk"; else pass "--iso does not use the snapshot disk"; fi
if [[ $(cat "$SETUP_VM_DIR/disk.qcow2") == snapshot-disk ]]; then pass "the snapshot disk is unchanged"; else fail "the snapshot disk changed"; fi

expect_out 'type: http://10\.0\.2\.2:[0-9]+/user-data' bash "$VM_SH" gui --iso "$UNIT_TMP/ai.yaml"
if cmp -s "$UNIT_TMP/ai.yaml" "$SETUP_VM_DIR/seed/user-data"; then pass "--iso F serves F"; else fail "--iso F does not serve F"; fi

finish
