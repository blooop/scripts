#!/usr/bin/env bash
# gui --autoinstall boots the ISO's kernel with the given file as the NoCloud seed,
# on a disk of its own, so the snapshot disk of `install` stays as it is.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export SETUP_VM_MEM=1G SETUP_VM_DISPLAY=none
iso=$SETUP_VM_DIR/xubuntu-26.04.1-desktop-amd64.iso
mkdir -p "$SETUP_VM_DIR/boot"
: > "$iso"
# A kernel newer than the ISO, so vm.sh does not extract one.
echo kernel > "$SETUP_VM_DIR/boot/vmlinuz"
echo initrd > "$SETUP_VM_DIR/boot/initrd"
touch -d '+1 min' "$SETUP_VM_DIR/boot/vmlinuz"
echo snapshot-disk > "$SETUP_VM_DIR/disk.qcow2"
printf '#cloud-config\nautoinstall:\n  version: 1\n' > "$UNIT_TMP/ai.yaml"

mv "$iso" "$iso.away"
: > "$UNIT_TMP/stub.log"
expect_exit 1 bash "$VM_SH" gui --autoinstall "$UNIT_TMP/ai.yaml"
expect_out 'no ISO' bash "$VM_SH" gui --autoinstall "$UNIT_TMP/ai.yaml"
if [[ -s $UNIT_TMP/stub.log ]]; then fail "no ISO, but it ran: $(cat "$UNIT_TMP/stub.log")"; else pass "no ISO: it runs no qemu"; fi
mv "$iso.away" "$iso"

expect_exit 1 bash "$VM_SH" gui --autoinstall
expect_out 'no such file' bash "$VM_SH" gui --autoinstall /nonexistent

: > "$UNIT_TMP/stub.log"
expect_exit 0 bash "$VM_SH" gui --autoinstall "$UNIT_TMP/ai.yaml"
log=$(cat "$UNIT_TMP/stub.log")

check() { if grep -qE -- "$1" <<<"$log"; then pass "$2"; else fail "$2: $log"; fi; }
check "-kernel $SETUP_VM_DIR/boot/vmlinuz -initrd $SETUP_VM_DIR/boot/initrd" "boots the ISO's kernel"
check '-append autoinstall ds=nocloud-net;s=http://10\.0\.2\.2:[0-9]+/ ' "the kernel line names the seed"
check "file=$SETUP_VM_DIR/interactive.qcow2,if=virtio" "installs to interactive.qcow2"
check "qemu-img create -q -f qcow2 $SETUP_VM_DIR/interactive.qcow2" "makes a fresh interactive.qcow2"
check '-no-reboot' "stops at the installer's reboot"
check "file=$SETUP_VM_DIR/OVMF_VARS.interactive.fd" "uses firmware variables of its own"
check '-display none' "takes SETUP_VM_DISPLAY"
if grep -q "file=$SETUP_VM_DIR/disk.qcow2" <<<"$log"; then fail "it used the snapshot disk"; else pass "it does not use the snapshot disk"; fi
if [[ $(cat "$SETUP_VM_DIR/disk.qcow2") == snapshot-disk ]]; then pass "the snapshot disk is unchanged"; else fail "the snapshot disk changed"; fi
if cmp -s "$UNIT_TMP/ai.yaml" "$SETUP_VM_DIR/seed/user-data"; then pass "the seed user-data is the file"; else fail "the seed user-data is not the file"; fi

expect_out 'no VM from this script runs' bash "$VM_SH" screen "$UNIT_TMP/x.png"

finish
