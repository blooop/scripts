#!/usr/bin/env bash
# Command-line arguments that vm.sh refuses before it touches QEMU.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

expect_exit 2 bash "$VM_SH"
expect_exit 2 bash "$VM_SH" bogus
expect_exit 1 bash "$VM_SH" run --bogus
expect_fail bash "$VM_SH" run --script
expect_exit 1 bash "$VM_SH" run --script /nonexistent
expect_out 'no such script' bash "$VM_SH" run --script /nonexistent
expect_exit 1 bash "$VM_SH" gui --bad

finish
