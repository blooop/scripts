#!/usr/bin/env bash
# gui takes one mode; it refuses a second argument and starts no VM.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export SETUP_VM_MEM=1G SETUP_VM_DISPLAY=none
mkdir -p "$SETUP_VM_DIR"
: > "$SETUP_VM_DIR/disk.qcow2"
: > "$SETUP_VM_DIR/xubuntu-26.04.1-desktop-amd64.iso"
printf '#cloud-config\n' > "$UNIT_TMP/ai.yaml"

for args in "--reset --iso" "--iso --reset" "--autoinstall $UNIT_TMP/ai.yaml --reset"; do
    : > "$UNIT_TMP/stub.log"
    # shellcheck disable=SC2086
    expect_exit 1 bash "$VM_SH" gui $args
    # shellcheck disable=SC2086
    expect_out "unexpected argument: --(iso|reset)" bash "$VM_SH" gui $args
    if grep -q qemu-system "$UNIT_TMP/stub.log"; then fail "gui $args started qemu"; else pass "gui $args started no qemu"; fi
done

finish
