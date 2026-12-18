#!/usr/bin/env bash
# SETUP_VM_MEM in the forms that QEMU -m takes, and the free-RAM check that uses it.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# shellcheck source=test/vm.sh
source "$VM_SH"

expect_mib() {
    local in=$1 want=$2 got rc=0
    got=$( (mem_mib "$in") 2>&1 ) || rc=$?
    if ((rc == 0)) && [[ $got == "$want" ]]; then pass "mem_mib $in -> $want"; else fail "mem_mib $in -> '$got' (exit $rc), want $want"; fi
}

expect_mib 4096 4096
expect_mib 4096M 4096
expect_mib 4096m 4096
expect_mib 8g 8192
expect_mib 8G 8192
expect_mib 08G 8192
expect_mib 010 10
expect_exit 1 mem_mib abc
expect_exit 1 mem_mib 1.5G
expect_exit 1 mem_mib ""
expect_out 'SETUP_VM_MEM' mem_mib abc

# start_vm with a host that has 64 GiB free: the VM gets the parsed size, in MiB.
printf 'MemTotal: 67108864 kB\nMemAvailable: 67108864 kB\n' > "$UNIT_TMP/meminfo"
mkdir -p "$SETUP_VM_DIR"
for pair in 4096:4096 8192M:8192 8g:8192; do
    mem=${pair%:*} want=${pair#*:}
    : > "$UNIT_TMP/stub.log"
    rc=0
    (
        MEMINFO=$UNIT_TMP/meminfo MEM=$mem ACCEL=()
        start_vm none >/dev/null 2>&1
        wait "$QEMU_PID"
        QEMU_PID=
    ) || rc=$?
    if ((rc == 0)) && grep -q -- "-m $want " "$UNIT_TMP/stub.log"; then
        pass "start_vm with SETUP_VM_MEM=$mem -> -m $want"
    else
        fail "start_vm with SETUP_VM_MEM=$mem -> exit $rc, qemu args: $(cat "$UNIT_TMP/stub.log")"
    fi
done

: > "$UNIT_TMP/stub.log"
printf 'MemAvailable: 4194304 kB\n' > "$UNIT_TMP/meminfo"
start_vm_8g() { MEMINFO=$UNIT_TMP/meminfo MEM=8G ACCEL=(); start_vm none; }
expect_out 'RAM free' start_vm_8g
if [[ -s $UNIT_TMP/stub.log ]]; then fail "start_vm with too little RAM still ran qemu"; else pass "start_vm with too little RAM runs no qemu"; fi

finish
