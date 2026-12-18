#!/usr/bin/env bash
# find_ovmf: with OVMF_VARS unset, the VARS file is the one paired with the CODE file.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

d=$(mktemp -d "$UNIT_TMP/ovmf.XXXX")
: > "$d/OVMF_CODE_4M.fd"
: > "$d/OVMF_VARS_4M.fd"

vars_for_code() {
    unset OVMF_VARS
    OVMF_CODE=$1
    find_ovmf && echo "vars=$OVMF_VARS"
}
expect_out "^vars=$d/OVMF_VARS_4M\.fd\$" vars_for_code "$d/OVMF_CODE_4M.fd"

finish
