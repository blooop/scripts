#!/usr/bin/env bash
# wait_run: done on exit-status, and an early stop when the hook cannot write it.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$STATE"
WAIT_STEP=0.1
HOOK_START_TIMEOUT=1
sleep 60 &
QEMU_PID=$!
trap 'kill "$QEMU_PID" 2>/dev/null' EXIT

# reset <serial lines...>: a fresh run dir and a console log with these lines.
reset() {
    rm -rf "$RUN_DIR" && mkdir -p "$RUN_DIR"
    printf '%s\n' "$@" > "$SERIAL"
}

reset "SETUP-VM: desktop reached user=tester" "SETUP-VM: setup start entry=x"
echo 0 > "$RUN_DIR/exit-status"
expect_exit 0 wait_run 5

reset "SETUP-VM: desktop reached user=tester"
expect_exit 4 wait_run 30
expect_out 'started no run' wait_run 30

reset "SETUP-VM: desktop reached user=tester" "SETUP-VM: setup start entry=x" "SETUP-VM: setup exit=0"
expect_exit 5 wait_run 30
expect_out 'wrote no exit-status' wait_run 30

# The exit marker can come before 9p shows the status file: one grace step.
status_in_grace() {
    sleep() { echo 0 > "$RUN_DIR/exit-status"; }
    wait_run 30
}
reset "SETUP-VM: desktop reached user=tester" "SETUP-VM: setup start entry=x" "SETUP-VM: setup exit=0"
expect_exit 0 status_in_grace

# A run that started and has not ended yet only stops on the timeout.
reset "SETUP-VM: desktop reached user=tester" "SETUP-VM: setup start entry=x"
expect_exit 124 wait_run 2

# Before the desktop, the hook-start clock does not run.
reset "booting"
expect_exit 124 wait_run 2

kill "$QEMU_PID" 2>/dev/null
wait "$QEMU_PID" 2>/dev/null
reset "SETUP-VM: desktop reached user=tester"
expect_exit 3 wait_run 30

finish
