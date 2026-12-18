#!/usr/bin/env bash
# screen <png>: exit 0 only when this call saved the screen to <png>.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$STATE"
coproc VMP { exec bash -c 'echo ready; read -r _' qemu -name setup-vm -pidfile "$PIDFILE"; }
vm=$VMP_PID
read -r _ <&"${VMP[0]}"
trap 'kill "$vm" 2>/dev/null' EXIT
echo "$vm" > "$PIDFILE"

expect_exit 1 bash "$VM_SH" screen
expect_out 'usage: test/vm.sh screen' bash "$VM_SH" screen

# A PNG from an earlier call, and a monitor socket that is gone.
d=$(mktemp -d "$UNIT_TMP/screen.XXXX")
echo old-screen > "$d/out.png"
rm -f "$MON"
expect_fail bash "$VM_SH" screen "$d/out.png"

# screen_with_monitor <png>: screen, with a monitor that writes a 1x1 PPM.
screen_with_monitor() {
    # shellcheck disable=SC2329  # vm.sh's screendump calls it
    monitor() {
        local ppm=${1#screendump \"}
        printf 'P6\n1 1\n255\n\x01\x02\x03' > "${ppm%\"}"
    }
    cmd_screen "$1"
}
expect_exit 0 screen_with_monitor "$d/new.png"
if [[ $(head -c 8 "$d/new.png" | od -An -tx1 | tr -d ' \n') == 89504e470d0a1a0a ]]; then
    pass "screen wrote a PNG"
else
    fail "screen wrote no PNG to $d/new.png"
fi

finish
