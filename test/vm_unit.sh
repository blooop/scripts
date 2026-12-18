#!/usr/bin/env bash
# test/vm_unit.sh — unit checks for test/vm.sh. They need no VM and no QEMU.
#
# Each file test/unit/*.sh (except lib.sh) runs in its own shell, in a temp
# directory with stub qemu-system-x86_64 and qemu-img first on PATH.
# Exit 0 when every check passes.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Stubs: they record their arguments and do nothing, so no real VM can start.
mkdir -p "$TMP/bin"
for t in qemu-system-x86_64 qemu-img; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/stub.log"\n' "$t" "$TMP" > "$TMP/bin/$t"
    chmod +x "$TMP/bin/$t"
done
: > "$TMP/OVMF_CODE.fd"
: > "$TMP/OVMF_VARS.fd"

export PATH=$TMP/bin:$PATH
export SETUP_VM_DIR=$TMP/state
export XDG_CACHE_HOME=$TMP/cache
export OVMF_CODE=$TMP/OVMF_CODE.fd
export OVMF_VARS=$TMP/OVMF_VARS.fd
export VM_SH=$HERE/vm.sh
export UNIT_TMP=$TMP
unset SETUP_VM_SCRIPT

failed=0
for f in "$HERE"/unit/*.sh; do
    [[ $(basename "$f") == lib.sh ]] && continue
    echo "== $(basename "$f")"
    (cd "$TMP" && bash "$f") || failed=$((failed + 1))
done

if ((failed)); then
    echo "vm_unit.sh: $failed file(s) had a failed check"
    exit 1
fi
echo "vm_unit.sh: all checks passed"
