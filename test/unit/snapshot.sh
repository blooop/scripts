#!/usr/bin/env bash
# has_snapshot: true only for a snapshot whose tag is exactly $SNAP, with its
# OVMF vars copy $SNAP_VARS beside it.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

mkdir -p "$STATE" snapbin
: > "$DISK"
: > "$SNAP_VARS"

# A qemu-img stub that answers `info --output=json` and `snapshot -l` from the
# tags in $SNAP_TAGS, then exits $QEMU_IMG_FAIL (default 0). A long table
# (LONG=1) puts the tags first, so a reader that stops at the first match
# breaks the pipe while the stub still writes.
cat > snapbin/qemu-img <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
"info --output=json")
    printf '{"format": "qcow2", "snapshots": ['
    sep=""
    for t in $SNAP_TAGS; do printf '%s{"id": "1", "name": "%s"}' "$sep" "$t"; sep=", "; done
    printf ']}\n'
    ;;
"snapshot -l")
    echo "Snapshot list:"
    echo "ID        TAG               VM SIZE                DATE     VM CLOCK     ICOUNT"
    for t in $SNAP_TAGS; do echo "1         $t        0 B 2026-01-01 00:00:00 00:00:00.000          0"; done
    if [[ ${LONG:-0} == 1 ]]; then
        for i in $(seq 2 20000); do echo "$i         other-$i        0 B 2026-01-01 00:00:00 00:00:00.000          0"; done
    fi
    ;;
*) exit 2 ;;
esac
exit "${QEMU_IMG_FAIL:-0}"
EOF
chmod +x snapbin/qemu-img
PATH=$PWD/snapbin:$PATH

snap() { SNAP_TAGS=$1 LONG=${2:-0} has_snapshot; }

expect_exit 0 snap "$SNAP"
expect_exit 0 snap "older $SNAP"
expect_exit 1 snap "$SNAP-old"
expect_exit 1 snap "old-$SNAP"
expect_exit 1 snap ""
expect_exit 0 snap "$SNAP" 1
QEMU_IMG_FAIL=1 expect_exit 1 snap "$SNAP"
rm -f "$SNAP_VARS"
expect_exit 1 snap "$SNAP"
: > "$SNAP_VARS"
rm -f "$DISK"
expect_exit 1 snap "$SNAP"

finish
