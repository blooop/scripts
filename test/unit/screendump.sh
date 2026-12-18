#!/usr/bin/env bash
# screendump <png>: a failed screenshot warns; it does not stop `vm.sh run`.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

d=$(mktemp -d "$UNIT_TMP/screendump.XXXX")
printf 'ok core dotfiles\n' > "$d/summary"

# screendump_then_verdict: what `run` does after setup finished, under set -e.
# A new bash, because set -e has no effect in a function that runs under ||.
screendump_then_verdict() {
    bash -c 'set -euo pipefail; source "$1"; MON=$2/absent.sock
             screendump "$2/screen.png"; verdict 0 "$2/summary"' _ "$VM_SH" "$d"
}
expect_exit 0 screendump_then_verdict
expect_out '^vm.sh: PASS$' screendump_then_verdict
expect_out 'WARNING' screendump_then_verdict

# hmp_of <png>: the HMP command that screendump sends for <png>.
hmp_of() {
    monitor() { printf '%s\n' "$1"; }
    screendump "$1" 2>/dev/null | grep -m1 '^screendump'
}
mkdir -p "$d/a b"
expect_out "^screendump \"$d/a b/x.ppm\"\$" hmp_of "$d/a b/x.png"

finish
