#!/usr/bin/env bash
# check_not_running: a pidfile blocks a new VM only when its pid is a VM of this script.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$STATE"

sleep 30 &
other=$!
coproc VMP { exec bash -c 'echo ready; read -r _' setup-vm; }
vm=$VMP_PID
read -r _ <&"${VMP[0]}"
trap 'kill "$other" "$vm" 2>/dev/null' EXIT

echo "$other" > "$PIDFILE"
expect_exit 0 check_not_running

echo "$vm" > "$PIDFILE"
expect_exit 1 check_not_running
expect_out 'already runs' check_not_running

rm -f "$PIDFILE"
expect_exit 0 check_not_running

finish
