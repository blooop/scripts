# test/unit/lib.sh — helpers for the files in test/unit/. Source it; do not run it.
# shellcheck shell=bash

FAILS=0

pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

# label <cmd...>: the command as one short line, with the long paths cut down.
label() {
    local s="$*"
    s=${s//"$VM_SH"/vm.sh}
    echo "${s//"$UNIT_TMP"/\$TMP}"
}

# expect_exit <code> <cmd...>: the command exits with <code>.
expect_exit() {
    local want=$1 rc=0; shift
    ( "$@" ) >/dev/null 2>&1 || rc=$?
    if [[ $rc == "$want" ]]; then pass "$(label "$@") -> exit $want"; else fail "$(label "$@") -> exit $rc, want $want"; fi
}

# expect_fail <cmd...>: the command exits non-zero.
expect_fail() {
    local rc=0
    ( "$@" ) >/dev/null 2>&1 || rc=$?
    if ((rc != 0)); then pass "$(label "$@") -> exit $rc (non-zero)"; else fail "$(label "$@") -> exit 0, want non-zero"; fi
}

# expect_out <ERE> <cmd...>: stdout or stderr of the command matches <ERE>.
expect_out() {
    local pattern=$1 out; shift
    out=$( ( "$@" ) 2>&1 ) || true
    if grep -qE -- "$pattern" <<<"$out"; then pass "$(label "$@") -> /$pattern/"; else fail "$(label "$@") -> no /$pattern/ in: $out"; fi
}

# finish: end the test file; exit 1 when a check failed.
finish() { ((FAILS == 0)); }
