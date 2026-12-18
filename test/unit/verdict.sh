#!/usr/bin/env bash
# verdict <exit status> <summary file>: the pass/fail rule of `vm.sh run`.
# shellcheck source=test/vm.sh
source "$VM_SH"
set +e
# shellcheck source=test/unit/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

d=$(mktemp -d "$UNIT_TMP/verdict.XXXX")
printf 'ok core a\n' > "$d/ok"
printf 'ok core a\nfail core b\n' > "$d/failcore"
: > "$d/empty"

expect_exit 0 verdict 0 "$d/ok"
expect_out '^vm.sh: PASS$' verdict 0 "$d/ok"
expect_exit 1 verdict 0 "$d/failcore"
expect_exit 1 verdict 1 "$d/ok"
expect_exit 1 verdict 0 "$d/missing"
expect_exit 1 verdict 0 "$d/empty"
expect_exit 1 verdict "" "$d/ok"

finish
