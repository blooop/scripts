#!/usr/bin/env bash
# The TCG fallback warning names the timeouts to raise.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=test/vm.sh
source "$VM_SH"

no_kvm() { KVM_DEV=$UNIT_TMP/no-kvm; check_host; echo "accel ${ACCEL[*]}"; }
expect_out 'accel -accel tcg' no_kvm
expect_out 'SETUP_VM_INSTALL_TIMEOUT' no_kvm
expect_out 'SETUP_VM_RUN_TIMEOUT' no_kvm

finish
