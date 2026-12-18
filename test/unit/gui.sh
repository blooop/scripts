#!/usr/bin/env bash
# gui after a run shares no run request, so the first-login hook does not run setup.
set -uo pipefail
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export SETUP_VM_MEM=1G MEMINFO=$UNIT_TMP/meminfo.gui
printf 'MemTotal: 67108864 kB\nMemAvailable: 67108864 kB\n' > "$MEMINFO"
unset SETUP_VM_DISPLAY
mkdir -p "$SETUP_VM_DIR/run"
: > "$SETUP_VM_DIR/disk.qcow2"
date -Is > "$SETUP_VM_DIR/run/request"
echo 'exit 0' > "$SETUP_VM_DIR/run/entry.sh"
echo 1 > "$SETUP_VM_DIR/run/exit-status"
: > "$UNIT_TMP/stub.log"

expect_exit 0 bash "$VM_SH" gui

if grep -q -- '-display gtk ' "$UNIT_TMP/stub.log"; then pass "gui opens a gtk window by default"; else fail "gui has no -display gtk: $(cat "$UNIT_TMP/stub.log")"; fi

shared=$(grep -oE 'path=[^,]*,mount_tag=setup_run' "$UNIT_TMP/stub.log" | sed 's/^path=//; s/,mount_tag=setup_run$//')
if [[ -z $shared ]]; then
    fail "gui shares no setup_run dir: $(cat "$UNIT_TMP/stub.log")"
else
    for f in request entry.sh; do
        if [[ -e $shared/$f ]]; then fail "gui shares $f from a past run"; else pass "gui shares no $f"; fi
    done
fi
if [[ -s $SETUP_VM_DIR/run/exit-status ]]; then pass "gui keeps the last run's exit-status"; else fail "gui removed the last run's exit-status"; fi

finish
