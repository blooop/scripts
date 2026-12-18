#!/usr/bin/env bash
# screendump <png>: a failed screenshot warns; it does not stop `vm.sh run`.
# ppm_to_png <ppm> <png>: pixel bytes that are whitespace stay pixel bytes.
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
expect_out "^screendump \"$d"'/a\\"b\\\\c/x\.ppm"$' hmp_of "$d/a\"b\\c/x.png"

# ppm_rows <ppm> <png>: convert, then print the PNG pixel rows as hex, one per line.
ppm_rows() {
    ppm_to_png "$1" "$2" || return 1
    python3 - "$2" <<'PY'
import struct, sys, zlib
data = open(sys.argv[1], "rb").read()
w, h = struct.unpack(">II", data[16:24])
i, idat = 8, b""
while i < len(data):
    n, = struct.unpack(">I", data[i:i + 4])
    if data[i + 4:i + 8] == b"IDAT":
        idat += data[i + 8:i + 8 + n]
    i += n + 12
raw = zlib.decompress(idat)
for y in range(h):
    print(raw[y * (w * 3 + 1) + 1:(y + 1) * (w * 3 + 1)].hex())
PY
}
# A 2x2 PPM whose first pixel bytes are whitespace: 0x0a 0x20 0x09.
printf 'P6\n2 2\n255\n\n \t\x01\x02\x03\x04\x05\x06\x07\x08\x09' > "$d/ws.ppm"
expect_out '^0a2009010203$' ppm_rows "$d/ws.ppm" "$d/ws.png"
expect_out '^040506070809$' ppm_rows "$d/ws.ppm" "$d/ws.png"

finish
