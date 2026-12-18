#!/usr/bin/env bash
# install serves autoinstall/xubuntu-26.04-vm.yaml as the seed user-data.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

# A copy of the repo, so that install runs a stub flash_ubuntu_usb.sh.
src=$(cd "$(dirname "$VM_SH")/.." && pwd)
repo=$UNIT_TMP/install-repo
mkdir -p "$repo/test" "$UNIT_TMP/install-bin"
cp "$VM_SH" "$repo/test/vm.sh"
cp -r "$src/autoinstall" "$repo/"
printf '#!/bin/sh\necho "flash $*" >> "%s/stub.log"\n' "$UNIT_TMP" > "$repo/flash_ubuntu_usb.sh"
for t in curl gpg sha256sum xorriso; do
    printf '#!/bin/sh\nexit 0\n' > "$UNIT_TMP/install-bin/$t"
    chmod +x "$UNIT_TMP/install-bin/$t"
done
chmod +x "$repo/flash_ubuntu_usb.sh"
export PATH=$UNIT_TMP/install-bin:$PATH SETUP_VM_MEM=1G

mkdir -p "$SETUP_VM_DIR/boot"
: > "$SETUP_VM_DIR/xubuntu-26.04.1-desktop-amd64.iso"
# A kernel newer than the ISO, so vm.sh does not extract one.
echo kernel > "$SETUP_VM_DIR/boot/vmlinuz"
echo initrd > "$SETUP_VM_DIR/boot/initrd"
touch -d '+1 min' "$SETUP_VM_DIR/boot/vmlinuz"
: > "$UNIT_TMP/stub.log"

# The stub QEMU writes no serial log, so install stops after the installer.
expect_out 'stopped before its late-commands' bash "$repo/test/vm.sh" install
log=$(cat "$UNIT_TMP/stub.log")

if cmp -s "$src/autoinstall/xubuntu-26.04-vm.yaml" "$SETUP_VM_DIR/seed/user-data"; then
    pass "install seeds xubuntu-26.04-vm.yaml"
else
    fail "the seed user-data is not autoinstall/xubuntu-26.04-vm.yaml"
fi
if grep -qE -- '-append autoinstall ds=nocloud-net;s=http://10\.0\.2\.2:[0-9]+/ ' <<<"$log"; then
    pass "the kernel line names the seed"
else
    fail "the kernel line names no seed: $log"
fi

finish
