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
printf 'ok core a\nfail optional b\n' > "$d/failoptional"
: > "$d/empty"
printf '\n' > "$d/blank"
printf 'garbage\n' > "$d/garbage"
printf '  fail core a\n' > "$d/indented"
printf 'ok core a\ngarbage\n' > "$d/okgarbage"
printf 'ok core\n' > "$d/noname"
printf 'ok core a\r\nok optional b  \n' > "$d/crlf"
printf 'ok core a\n\nskip optional b' > "$d/blankmid"

expect_exit 0 verdict 0 "$d/ok"
expect_out '^vm.sh: PASS$' verdict 0 "$d/ok"
expect_exit 1 verdict 0 "$d/failcore"
expect_exit 0 verdict 0 "$d/failoptional"
expect_exit 1 verdict 1 "$d/ok"
expect_exit 1 verdict 0 "$d/missing"
expect_exit 1 verdict 0 "$d/empty"
expect_exit 1 verdict "" "$d/ok"
expect_exit 1 verdict 0 "$d/blank"
expect_exit 1 verdict 0 "$d/garbage"
expect_exit 1 verdict 0 "$d/indented"
expect_exit 1 verdict 0 "$d/okgarbage"
expect_out 'line 2: garbage' verdict 0 "$d/okgarbage"
expect_exit 1 verdict 0 "$d/noname"
expect_exit 0 verdict 0 "$d/crlf"
expect_exit 0 verdict 0 "$d/blankmid"

finish
