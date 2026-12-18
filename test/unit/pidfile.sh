#!/usr/bin/env bash
# check_not_running, vm_running, stop: a pidfile counts only when its pid is the
# QEMU that this script started, which holds `-pidfile $PIDFILE` in its argv.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$STATE"

sleep 30 &
other=$!
coproc VMP { exec bash -c 'echo ready; read -r _' qemu -name setup-vm -pidfile "$PIDFILE"; }
vm=$VMP_PID
read -r _ <&"${VMP[0]}"
# A reused pid: its argv names the default state dir, as `tail -f` on the log would.
mkfifo decoy.ready decoy.hold
bash -c 'echo ready > "$1"; read -r -t 300 _ <> "$2"' tail decoy.ready decoy.hold -f "$HOME/.cache/setup-vm/serial.log" &
decoy=$!
read -r _ < decoy.ready
trap 'kill "$other" "$vm" "$decoy" 2>/dev/null' EXIT

echo "$other" > "$PIDFILE"
expect_exit 0 check_not_running

echo "$vm" > "$PIDFILE"
expect_exit 1 check_not_running
expect_out 'already runs' check_not_running
expect_exit 0 vm_running "$vm"

echo "$decoy" > "$PIDFILE"
expect_exit 1 vm_running "$decoy"
expect_exit 0 check_not_running
SETUP_VM_DIR=$STATE bash "$VM_SH" stop >/dev/null 2>&1
expect_exit 0 kill -0 "$decoy"

rm -f "$PIDFILE"
expect_exit 0 check_not_running

finish
