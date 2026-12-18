#!/usr/bin/env bash
# The SETUP_VM_*_TIMEOUT settings: vm.sh refuses a value that is not whole seconds.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

for var in SETUP_VM_INSTALL_TIMEOUT SETUP_VM_BOOT_TIMEOUT SETUP_VM_RUN_TIMEOUT SETUP_VM_HOOK_START_TIMEOUT; do
    for bad in 90m abc 0 -5 08; do
        expect_exit 1 env "$var=$bad" bash "$VM_SH" stop
    done
    expect_out "$var" env "$var=90m" bash "$VM_SH" stop
    expect_exit 0 env "$var=90" bash "$VM_SH" stop
done

finish
