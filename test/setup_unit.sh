#!/usr/bin/env bash
# Unit checks for setup.sh: header parser, menu defaults, saved choices,
# apps mode, ZeroTier note parser, the logins that the Bitwarden vault feeds
# and the summary. No root, no network.
#   bash test/setup_unit.sh

# Stubs are called by setup.sh, and globals are read by it.
# shellcheck disable=SC2034,SC2329,SC2030,SC2031
# shellcheck source-path=SCRIPTDIR
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
PASS=0 FAIL=0

check() { # check <name> <expected> <actual>
    if [[ $2 == "$3" ]]; then
        PASS=$((PASS + 1))
    else
        FAIL=$((FAIL + 1))
        printf 'FAIL %s\n  want: %q\n  got:  %q\n' "$1" "$2" "$3"
    fi
}

# Fixture scripts with headers.
mkdir -p "$T/repo"
printf '#!/bin/bash\n# setup: App A\n# setup-default: on\n' >"$T/repo/a.sh"
printf '#!/bin/bash\n# setup: App B  \r\n' >"$T/repo/b.sh"
printf '#!/bin/bash\n# setup: Log in to a thing\n# setup-stage: login\n' >"$T/repo/login_x.sh"
printf '#!/bin/bash\n# no header\n' >"$T/repo/plain.sh"
{ printf '#!/bin/bash\n'; for _ in $(seq 10); do echo '#'; done; echo '# setup: too late'; } >"$T/repo/late.sh"
printf '#!/bin/bash\n# setup: Chrome\n' >"$T/repo/install_chrome.sh"
printf '#!/bin/bash\n# setup: ZeroTier\n# setup-stage: login\n' >"$T/repo/install_zerotier.sh"
printf '#!/bin/bash\n# setup: not me\n' >"$T/repo/setup.sh"

export SETUP_DIR=$T/repo CHOICES_FILE=$T/choices SETUP_TTY=/dev/null SETUP_UNATTENDED=1
# No check may touch a real first-login hook.
export SETUP_AUTOSTART_FILE=$T/no-hook/setup.desktop
# shellcheck source=../setup.sh
source "$HERE/../setup.sh"

# Stubs. whiptail prints $WT_OUT on stderr, the way the real one returns answers.
WT_CALLS=0
whiptail() { WT_CALLS=$((WT_CALLS + 1)); printf '%s' "${WT_OUT:-}" >&2; }
# bw prints $BW_JSON for `bw list items`; BW_NOTE builds a one-note vault.
# BW_FAIL makes `bw list` fail, as with a locked vault or no network.
bw() {
    [[ $1 == list ]] || return 1
    if [[ -n ${BW_FAIL:-} ]]; then echo "Vault is locked." >&2; return 1; fi
    if [[ -n ${BW_JSON:-} ]]; then printf '%s' "$BW_JSON"; return; fi
    NOTE=${BW_NOTE:-} python3 -c 'import json, os
n = os.environ["NOTE"]
print(json.dumps([{"name": "zerotier networks", "type": 2, "notes": n}] if n else []))'
}
# notify-send logs its title, so no real desktop notification goes out.
notify-send() { printf '%s\n' "$1" >>"$T/notify"; }

# --- header parser
parse_headers
check "items" "a.sh b.sh install_zerotier.sh login_x.sh gdrive" "${ITEMS[*]}"
check "desc trimmed, CR dropped" "App B" "${DESC[b.sh]}"
check "default on" "on off" "${DEF[a.sh]} ${DEF[b.sh]}"
check "login stage" "login|login|" "${STAGE[login_x.sh]}|${STAGE[gdrive]}|${STAGE[a.sh]}"
check "known header values: no warning" "" "$(parse_headers 2>&1 >/dev/null)"
mkdir -p "$T/odd"
printf '#!/bin/bash\n# setup: Odd\n# setup-stage: Login\n# setup-default: On\n' >"$T/odd/odd.sh"
check "unknown header values warn" \
    "WARNING: odd.sh: unknown setup-stage 'Login', using the app stage|WARNING: odd.sh: unknown setup-default 'On', using off|off|" \
    "$(
        SETUP_DIR=$T/odd
        parse_headers 2>"$T/odd.err"
        echo "$(paste -sd'|' "$T/odd.err")|${DEF[odd.sh]}|${STAGE[odd.sh]}"
    )"

# --- unattended menu: header defaults, no whiptail
load_choices
choose_items
check "unattended ticks defaults" "a.sh" "${!TICK[*]}"
check "no whiptail when unattended" 0 "$WT_CALLS"
check "on/off lists" "a.sh|b.sh install_zerotier.sh login_x.sh gdrive" "${CH[on]}|${CH[off]}"

# --- saved choices win; a new item takes its header default
CH[profile]=shared
save_choices
printf '#!/bin/bash\n# setup: New C\n# setup-default: on\n' >"$T/repo/c.sh"
printf 'on=b.sh gdrive\noff=a.sh\nprofile=shared\nzerotier=home lab\nbad line\n' >"$CHOICES_FILE"
load_choices
parse_headers
check "profile loaded" shared "${CH[profile]}"
check "zerotier labels loaded" "home lab" "${CH[zerotier]}"
check "saved on" on "$(item_default b.sh)"
check "saved off beats header on" off "$(item_default a.sh)"
check "new item takes header default" on "$(item_default c.sh)"
check "unsaved off item" off "$(item_default login_x.sh)"

# --- save and load again keeps every key
save_choices
load_choices
check "round trip" "b.sh gdrive|a.sh|shared|home lab" "${CH[on]}|${CH[off]}|${CH[profile]}|${CH[zerotier]}"

# --- a run with saved choices says so, and names the way to change them
check "saved choices: one line names the file and 'setup.sh apps'" \
    "Saved choices: $CHOICES_FILE. To change the items, run: setup.sh apps" \
    "$(UNATTENDED=1 MODE=full; choose_items | grep 'Saved choices')"
check "saved choices, apps mode: names the file, not the command that runs" \
    "Saved choices: $CHOICES_FILE." \
    "$(UNATTENDED=1 MODE=apps; choose_items | grep 'Saved choices')"
check "no saved choices: no line" 0 "$(UNATTENDED=1; CH=(); choose_items | grep -c 'Saved choices')"

# --- attended menu reads the whiptail answer; apps mode keeps only new ticks
SETUP_UNATTENDED=0 UNATTENDED=0
before=${CH[on]}
WT_OUT=$'b.sh\nc.sh\nlogin_x.sh\n'
choose_items
check "attended ticks" "b.sh c.sh login_x.sh" "$(printf '%s\n' "${!TICK[@]}" | sort | xargs)"
plan_items apps "$before"
check "apps: only new" "c.sh login_x.sh" "${RUN_ITEMS[*]}"
plan_items full "$before"
check "full: all ticked" "b.sh c.sh login_x.sh" "${RUN_ITEMS[*]}"
check "planned" "yes no" "$(planned c.sh && echo yes) $(planned gdrive || echo no)"
whiptail() { return 1; }
choose_items
check "cancel fails the menu" 1 "$?"

# --- attended menu: a confirm screen lists the ticks; Back shows the same ticks again
# The stub logs each call; --yesno answers come from $T/confirm-rcs, one per call.
whiptail() {
    if [[ " $* " == *" --yesno "* ]]; then
        printf '%s\n' "${*//$'\n'/ }" >>"$T/wt-confirm"
        local rc
        rc=$(head -n1 "$T/confirm-rcs") && sed -i 1d "$T/confirm-rcs"
        return "${rc:-0}"
    fi
    printf '%s\n' "$*" >>"$T/wt-list"
    printf '%s' "${WT_OUT:-}" >&2
}
rm -f "$T/wt-confirm" "$T/wt-list"
printf '1\n0\n' >"$T/confirm-rcs"
WT_OUT=$'b.sh\nc.sh\n'
choose_items
check "confirm: Back, then Yes: the menu twice, the confirm twice" "0|2|2" \
    "$?|$(wc -l <"$T/wt-list")|$(wc -l <"$T/wt-confirm")"
check "confirm: the checklist says how to tick and confirm" 2 "$(grep -c 'Space ticks, Enter confirms' "$T/wt-list")"
check "confirm: asks 'Start with these?' with Yes and Back" 2 \
    "$(grep -c -- '--yes-button Yes --no-button Back .*Start with these?' "$T/wt-confirm")"
check "confirm: lists the ticked items only" "1 1 0" \
    "$(head -n1 "$T/wt-confirm" | grep -c 'b.sh') $(head -n1 "$T/wt-confirm" | grep -c 'New C') $(head -n1 "$T/wt-confirm" | grep -c 'a.sh')"
check "confirm: Back keeps the ticks" "b.sh App B on|c.sh New C on|login_x.sh Log in to a thing off" \
    "$(sed -n 2p "$T/wt-list" | grep -oE '(b.sh App B|c.sh New C|login_x.sh Log in to a thing) o[nf]+' | paste -sd'|')"
check "confirm: the ticks after Yes" "b.sh c.sh" "$(printf '%s\n' "${!TICK[@]}" | sort | xargs)"

# --- apps mode retries what did not install ok: done= holds only the ok items
(
    TICK=([b.sh]=1 [c.sh]=1 [login_x.sh]=1 [gdrive]=1) CH[done]="a.sh b.sh" CHOSEN=1 GDRIVE_PICK=(home)
    STEPS=("ok optional c.sh" "fail optional login_x.sh" "ok optional gdrive-drives" "ok optional gdrive-login-home" "fail optional gdrive-mount-home")
    trap finish EXIT
) >/dev/null 2>&1
load_choices
check "done: ok items only, unticked dropped" "b.sh c.sh" "${CH[done]:-}"
TICK=([b.sh]=1 [c.sh]=1 [login_x.sh]=1 [gdrive]=1)
plan_items apps "${CH[done]:-}"
check "apps: failed items run again" "login_x.sh gdrive" "${RUN_ITEMS[*]}"
(
    STEPS=("ok optional login_x.sh" "ok optional gdrive-drives" "ok optional gdrive-mount-home") CHOSEN=1 GDRIVE_PICK=(home)
    trap finish EXIT
) >/dev/null 2>&1
load_choices
check "done: login item and gdrive mount" "b.sh c.sh login_x.sh gdrive" "${CH[done]:-}"
(
    TICK=() STEPS=("fail core sudo")
    trap finish EXIT
) >/dev/null 2>&1
load_choices
check "done: kept when the run stops before the menu" "b.sh c.sh login_x.sh gdrive" "${CH[done]:-}"
(
    TICK=([b.sh]=1 [c.sh]=1 [login_x.sh]=1 [gdrive]=1) CHOSEN=1
    STEPS=("fail optional b.sh" "ok optional c.sh" "ok optional gdrive-drives" "fail optional gdrive-login-home" "skip optional gdrive-mount-home (no Drive login)")
    GDRIVE_PICK=(home)
    trap finish EXIT
) >/dev/null 2>&1
load_choices
check "done: a full run drops an item that failed again" "c.sh login_x.sh" "${CH[done]:-}"
gdok() { # gdok <picked labels> <steps...>: print yes when item_ok counts gdrive as ok
    local -a GDRIVE_PICK=() STEPS=("${@:2}")
    read -ra GDRIVE_PICK <<<"$1"
    item_ok gdrive && echo yes || echo no
}
check "gdrive ok: the choice and every ticked drive mounted" "yes" \
    "$(gdok "a b" "ok optional gdrive-drives" "ok optional gdrive-mount-a" "ok optional gdrive-mount-b")"
check "gdrive not ok: one ticked drive did not mount" "no" \
    "$(gdok "a b" "ok optional gdrive-drives" "ok optional gdrive-mount-a" "skip optional gdrive-mount-b (no Drive login)")"
check "gdrive ok: no drive ticked" "yes" "$(gdok "" "ok optional gdrive-drives")"
check "gdrive not ok: no choice made" "no" "$(gdok "" "skip optional gdrive-mount (no Drive login)")"

# --- unattended login phase: each login item is skipped once, ZeroTier included
RUN_ITEMS=(login_x.sh install_zerotier.sh gdrive b.sh) STEPS=()
SETUP_UNATTENDED=1 UNATTENDED=1
login_phase >/dev/null
check "unattended login skips" "skip optional chrome-signin (unattended)|skip core github-login (unattended)|skip optional gdrive-login (unattended)|skip optional install_zerotier.sh (unattended: no network ID)|skip optional login_x.sh (unattended)" "$(IFS='|'; echo "${STEPS[*]}")"
SETUP_UNATTENDED=0 UNATTENDED=0

# --- ZeroTier note parser
note=$'home 0123456789ABCDEF\nlab 1111111111111111\n\nbad\nx 123\ntwo words 2222222222222222\nlab2 333333333333333g\n'
check "note parser" $'home 0123456789abcdef\nlab 1111111111111111' "$(zt_parse_note <<<"$note")"

# --- ZeroTier checklist: saved labels are the defaults, ticks are saved
whiptail() { echo "$*" >"$T/wt_args"; printf '%s' "${WT_OUT:-}" >&2; }
export BW_SESSION=stub BW_NOTE=$note
CH[zerotier]="lab"
WT_OUT=$'home\n'
zt_choose
check "zt ids" "0123456789abcdef" "${ZT_IDS[*]}"
check "zt checklist: says how to tick and confirm" 1 "$(grep -c 'Networks to join (Space ticks, Enter confirms):' "$T/wt_args")"
check "zt saved" "home" "${CH[zerotier]}"
check "zt defaults from saved" "home  off lab  on" "$(sed 's/.*8 //' "$T/wt_args")"
CH[zerotier]=""
zt_choose
check "zt first run ticks all" "home  on lab  on" "$(sed 's/.*8 //' "$T/wt_args")"
WT_OUT=""
zt_choose
check "zt none ticked: a valid answer with no IDs" "0|" "$?|${ZT_IDS[*]}"
check "zt none ticked: stored apart from 'not asked'" "(none)" "${CH[zerotier]}"
check "zt none ticked: step ok, nothing installed" "ok optional install_zerotier.sh|" "$(
    : >"$T/calls"
    STEPS=()
    run_script() { echo "run_script $*" >>"$T/calls"; }
    run_step optional install_zerotier.sh zt_join >/dev/null 2>&1
    echo "${STEPS[*]}|$(cat "$T/calls")"
)"
check "zt checklist cancel fails" "fail optional install_zerotier.sh" "$(
    STEPS=()
    whiptail() { return 1; }
    run_step optional install_zerotier.sh zt_join >/dev/null 2>&1
    echo "${STEPS[*]}"
)"
save_choices
load_choices
check "zt none ticked: survives save and load" "(none)" "${CH[zerotier]:-}"
WT_OUT=$'home\n'
zt_choose
check "zt none ticked: next run ticks none" "home  off lab  off" "$(sed 's/.*8 //' "$T/wt_args")"
printf 'zerotier=\n' >"$CHOICES_FILE"
load_choices
zt_choose
check "zt old file with an empty answer: loads as 'not asked'" "home  on lab  on|home" \
    "$(sed 's/.*8 //' "$T/wt_args")|${CH[zerotier]}"
BW_NOTE="" WT_OUT=abcdefabcdefabcd
zt_choose
check "zt no note: asks for one id" "abcdefabcdefabcd" "${ZT_IDS[*]}"
check "zt no note: the prompt names the note and its line format" 1 \
    "$(grep -c "No Bitwarden note 'zerotier networks'.*'<label> <16-hex-id>'" "$T/wt_args")"
BW_NOTE=$'home 123\nlab' WT_OUT=abcdefabcdefabcd
zt_choose
check "zt note with no valid line: says so, not 'no note'" "1|0|abcdefabcdefabcd" \
    "$(grep -c "Bitwarden note 'zerotier networks' has no valid line.*'<label> <16-hex-id>', for example 'home 0123456789abcdef'" "$T/wt_args")|$(grep -c 'No Bitwarden note' "$T/wt_args")|${ZT_IDS[*]}"
BW_FAIL=1 WT_OUT=abcdefabcdefabcd
zt_choose 2>/dev/null
check "zt failed bw list: says the vault could not be read, not 'no note'" "1|0|abcdefabcdefabcd" \
    "$(grep -c "Could not read the Bitwarden vault (locked, or a network error).*'<label> <16-hex-id>'" "$T/wt_args")|$(grep -c 'No Bitwarden note' "$T/wt_args")|${ZT_IDS[*]}"
unset BW_FAIL
BW_JSON='[{"name": "zerotier networks", "type": 2, "notes": "home 0123456789abcdef"}, {"name": "zerotier networks", "type": 2, "notes": "lab 1111111111111111"}]'
zt_choose 2>/dev/null
check "zt two notes: says there is more than one, not 'no note'" "1|0|abcdefabcdefabcd" \
    "$(grep -c "2 Bitwarden notes named 'zerotier networks'; keep one.*'<label> <16-hex-id>'" "$T/wt_args")|$(grep -c 'No Bitwarden note' "$T/wt_args")|${ZT_IDS[*]}"
unset BW_JSON
BW_NOTE=""
WT_OUT=nothex
zt_choose 2>/dev/null
check "zt bad id fails" 1 "$?"

# --- Bitwarden lookup: exact name and type only
login() { printf '{"name":"%s","type":%s,"notes":"%s","login":{"username":"%s","password":"%s"}}' "$@"; }
D="rclone gdrive oauth"
BW_JSON="[]"
check "bw: zero matches" "|1" "$(bw_field "$D" 1 username 2>/dev/null; echo "|$?")"
out=$(bw_field "$D" 1 username 2>&1); check "bw: zero matches says so" "Bitwarden: no item named 'rclone gdrive oauth' of type 1; setup.sh goes on without it." "$out"
BW_JSON="[$(login "$D" 1 "" id1 sec1)]"
check "bw: one exact, username" "id1" "$(bw_field "$D" 1 username)"
check "bw: one exact, password" "sec1" "$(bw_field "$D" 1 password)"
BW_JSON="[$(login "old $D" 1 "" x x), $(login other 2 "see $D" x x), $(login "$D" 1 "" id2 sec2)]"
check "bw: exact among loose matches" "id2" "$(bw_field "$D" 1 username)"
BW_JSON="[$(login "$D" 1 "" a a), $(login "$D" 1 "" b b)]"
out=$(bw_field "$D" 1 username 2>&1); check "bw: two exact fail" "2 Bitwarden: 2 items named 'rclone gdrive oauth' of type 1; setup.sh goes on without them." "$? $out"
out=$(BW_FAIL=1 bw_field "$D" 1 username 2>&1); check "bw: a failed bw list is not 'no item'" \
    "3 Bitwarden: could not list the items (vault locked, or a network error); setup.sh goes on without 'rclone gdrive oauth'." "$? $out"
BW_JSON="You are not logged in."
check "bw: output that is not JSON is a failed list" "|3" "$(bw_field "$D" 1 username 2>/dev/null; echo "|$?")"
BW_JSON='{}'
check "bw: JSON that is not a list is a failed list" "|3" "$(bw_field "$D" 1 username 2>/dev/null; echo "|$?")"
check "bw: a failed list keeps the callers' fallback" "0|G=|1" "$(
    BW_FAIL=1 BW_SESSION=stub
    GOOGLE_ACCOUNTS=(stale@example.com)
    load_accounts 2>/dev/null; echo -n "$?|G=${GOOGLE_ACCOUNTS[*]}|"
    github_token_login >/dev/null 2>&1; echo "$?"
)"
BW_JSON="[$(login "$D" 2 "" id3 sec3)]"
bw_field "$D" 1 username >/dev/null 2>&1
check "bw: right name, wrong type" 1 "$?"
BW_JSON="[$(login "zerotier networks" 1 "home 0123456789abcdef" x x)]"
bw_field "zerotier networks" 2 notes >/dev/null 2>&1
check "bw: zerotier note must be a secure note" 1 "$?"
unset BW_JSON

# --- profile: SETUP_PROFILE beats the saved choice; a bad one fails the step
check "profile: env beats saved" "shared|shared" \
    "$(UNATTENDED=1 CH[profile]=personal SETUP_PROFILE=shared; choose_profile >/dev/null; echo "$PROFILE|${CH[profile]}")"
check "profile: saved when env unset" personal \
    "$(UNATTENDED=1 CH[profile]=personal; unset SETUP_PROFILE; choose_profile >/dev/null; echo "$PROFILE")"
check "profile: default personal" personal \
    "$(UNATTENDED=1; unset 'CH[profile]' SETUP_PROFILE; choose_profile >/dev/null; echo "$PROFILE")"
check "profile: bad value fails, not saved" "1|personal" \
    "$(UNATTENDED=1 CH[profile]=personal SETUP_PROFILE="personal shared"; choose_profile >/dev/null 2>&1; echo "$?|${CH[profile]}")"
check "profile: attended, bad env still fails before the menu" "1|0" \
    "$(UNATTENDED=0 WT_CALLS=0 SETUP_PROFILE=gone; whiptail() { WT_CALLS=$((WT_CALLS + 1)); }; choose_profile >/dev/null 2>&1; echo "$?|$WT_CALLS")"
check "profile: attended, stale saved asks with the default ticked" "0|shared|personal  on shared  off" \
    "$(UNATTENDED=0 CH[profile]=gone WT_OUT=shared; unset SETUP_PROFILE; choose_profile >/dev/null 2>&1; echo "$?|${CH[profile]}|$(sed 's/.*4 //' "$T/wt_args")")"
check "profile: unattended, stale saved fails" "1|gone" \
    "$(UNATTENDED=1 CH[profile]=gone; unset SETUP_PROFILE; choose_profile >/dev/null 2>&1; echo "$?|${CH[profile]}")"

# --- summary file and exit status
(
    STEPS=() SETUP_SUMMARY_FILE=$T/summary
    trap finish EXIT
    step ok core sudo >/dev/null
    step skip core "github-login (unattended)" >/dev/null
    step fail optional b.sh >/dev/null
) >/dev/null 2>&1
check "summary ok exit" 0 "$?"
check "summary lines" $'ok core sudo\nskip core github-login (unattended)\nfail optional b.sh' "$(cat "$T/summary")"
(
    STEPS=() SETUP_SUMMARY_FILE=$T/summary LOG=/dev/null
    trap finish EXIT
    run_step optional fine true
    run_step core broken false
    run_step optional never true
) >/dev/null 2>&1
check "core fail exits 1" 1 "$?"
check "core fail stops the run" $'ok optional fine\nfail core broken' "$(cat "$T/summary")"
check "finish notifies with the exit status" "Setup finished (exit 1)" "$(tail -n1 "$T/notify")"
check "lines match the contract" "" "$(grep -vE '^(ok|fail|skip) (core|optional) .+' "$T/summary")"

# --- docker without sudo needs a new login for the docker group, unless this
# session has the group already. id prints $ID_GROUPS for `id -nG`.
id() { [[ $* == -nG ]] && echo "${ID_GROUPS:-}"; }
ID_GROUPS="user adm sudo"
check "summary: a docker install ends with the log-out line" "Log out and in again to use docker without sudo." "$(
    (STEPS=("ok optional install_docker.sh") LOG=/dev/null SETUP_SUMMARY_FILE=; trap finish EXIT) 2>/dev/null | tail -n1
)"
check "summary: no docker install, no log-out line" 0 "$(
    (STEPS=("ok optional b.sh") LOG=/dev/null SETUP_SUMMARY_FILE=; trap finish EXIT) 2>/dev/null | grep -c 'Log out'
)"
check "summary: the session has the docker group, no log-out line" 0 "$(
    (ID_GROUPS="user adm docker sudo" STEPS=("ok optional install_docker.sh") LOG=/dev/null SETUP_SUMMARY_FILE=; trap finish EXIT) 2>/dev/null | grep -c 'Log out'
)"
check "summary: a group that only contains 'docker' does not count" 1 "$(
    (ID_GROUPS="user dockerusers" STEPS=("ok optional install_docker.sh") LOG=/dev/null SETUP_SUMMARY_FILE=; trap finish EXIT) 2>/dev/null | grep -c 'Log out'
)"
# A Ctrl+C while the summary prints does not cut it short. The id stub sends it
# after the step lines, before the docker line. The INT handler comes back after
# the summary: notify-send logs it.
check "summary: Ctrl+C while it prints is ignored, the handler comes back after it" \
    "0|Log out and in again to use docker without sudo.|trap -- 'on_interrupt' SIGINT" "$(
    (
        P=$BASHPID STEPS=("ok optional install_docker.sh") LOG=/dev/null SETUP_SUMMARY_FILE=
        id() { kill -INT "$P"; echo user; }
        notify-send() { trap -p INT >"$T/int-trap"; }
        trap finish EXIT
        trap_interrupt
    ) >"$T/sum-out" 2>&1
    echo "$?|$(tail -n1 "$T/sum-out")|$(cat "$T/int-trap")"
)"
# The same from on_interrupt: it resets INT to the default before exit, so a
# second Ctrl+C would kill the summary without the ignore in finish.
check "summary: a second Ctrl+C after on_interrupt does not cut it short" \
    "130|1|Log out and in again to use docker without sudo." "$(
    (
        P=$BASHPID STEPS=("ok optional install_docker.sh") LOG=/dev/null SETUP_SUMMARY_FILE=
        id() { kill -INT "$P"; echo user; }
        trap finish EXIT
        trap_interrupt
        CUR_STEP="optional slow"
        kill -INT "$P"
        sleep 1
    ) >"$T/sum-out" 2>&1
    echo "$?|$(grep -c 'FAILED: slow (interrupted)' "$T/sum-out")|$(tail -n1 "$T/sum-out")"
)"
unset -f id
unset ID_GROUPS

# --- Ctrl+C stops the whole run, not only the step that runs
(
    STEPS=() SETUP_SUMMARY_FILE=$T/summary LOG=/dev/null
    trap finish EXIT
    trap_interrupt
    run_step optional fine true
    # shellcheck disable=SC2016 # eval expands it in the subshell
    run_step optional slow eval 'kill -INT $BASHPID; sleep 0.2'
    run_step optional never true
) >"$T/int-out" 2>&1
check "Ctrl+C: the run exits 130" 130 "$?"
check "Ctrl+C: no step after it runs; it is marked" $'ok optional fine\nfail optional slow (interrupted)' "$(cat "$T/summary")"
check "Ctrl+C: the summary marks the step" 1 "$(grep -c 'FAILED: slow (interrupted)' "$T/int-out")"
(
    STEPS=() SETUP_SUMMARY_FILE=$T/summary LOG=/dev/null
    trap finish EXIT
    run_step optional child bash -c 'exit 130'
    run_step optional never true
) >/dev/null 2>&1
check "a step that exits 130 (Ctrl+C in the child) stops the run" $'130|fail optional child (interrupted)' "$?|$(cat "$T/summary")"

# --- switch_remotes: an HTTPS GitHub origin keeps its owner and repo over SSH
export GIT_CONFIG_GLOBAL=$T/gitconfig GIT_CONFIG_NOSYSTEM=1
mkrepo() { git init -q "$1" && git -C "$1" remote add origin "$2"; }
origin() { git -C "$1" remote get-url origin; }
mkrepo "$T/fork-scripts" https://github.com/someone/scripts
mkrepo "$T/fork-dots" https://github.com/someone/dotfiles.git
mkrepo "$T/def-scripts" https://github.com/blooop/scripts.git
mkrepo "$T/def-dots" https://github.com/blooop/dotfiles
mkrepo "$T/other-scripts" https://gitlab.com/blooop/scripts.git
mkrepo "$T/other-dots" https://gitlab.com/blooop/dotfiles
(
    GITHUB_OK=1 STEPS=()
    SETUP_DIR=$T/fork-scripts CHEZMOI_SRC=$T/fork-dots switch_remotes
    SETUP_DIR=$T/def-scripts CHEZMOI_SRC=$T/def-dots switch_remotes
    SETUP_DIR=$T/other-scripts CHEZMOI_SRC=$T/other-dots switch_remotes
) >/dev/null 2>&1
check "fork origins keep their owner" "git@github.com:someone/scripts.git git@github.com:someone/dotfiles.git" "$(origin "$T/fork-scripts") $(origin "$T/fork-dots")"
check "default origins go to SSH" "git@github.com:blooop/scripts.git git@github.com:blooop/dotfiles.git" "$(origin "$T/def-scripts") $(origin "$T/def-dots")"
check "other hosts stay as they are" "https://gitlab.com/blooop/scripts.git https://gitlab.com/blooop/dotfiles" "$(origin "$T/other-scripts") $(origin "$T/other-dots")"
check "no GitHub login skips" "skip optional remote-ssh (no GitHub login)" "$(
    GITHUB_OK=0 STEPS=()
    switch_remotes >/dev/null
    echo "${STEPS[*]}"
)"

# --- attended login phase, app phase and dotfiles clone URL (stubs log argv)
calls() { # calls <function...>: run it in a subshell, print the logged calls
    : >"$T/calls"
    (
        github_ssh_ok() { return 1; }
        bw_unlock() { echo "bw_unlock $*" >>"$T/calls"; }
        zt_join() { echo "zt_join $*" >>"$T/calls"; }
        gdrive_login() { echo "gdrive_login $*" >>"$T/calls"; }
        run_script() { echo "run_script $*" >>"$T/calls"; }
        git() { echo "git $*" >>"$T/calls"; return 1; }
        "$@"
    ) >/dev/null 2>&1
    cat "$T/calls"
}
UNATTENDED=0 MODE=apps RUN_ITEMS=(install_zerotier.sh login_x.sh)
check "attended login: zerotier once, via zt_join" $'bw_unlock \nzt_join \nrun_script login_x.sh' "$(calls login_phase)"
fullogin() { # fullogin <chrome 0|1>: attended full-mode login_phase, GitHub login fails; print rc|calls|summary
    local bin=$T/fullogin-bin
    rm -rf "$bin" && mkdir -p "$bin"
    (($1)) && printf '#!/bin/sh\n' >"$bin/google-chrome" && chmod +x "$bin/google-chrome"
    : >"$T/calls"
    (
        UNATTENDED=0 MODE=full RUN_ITEMS=() STEPS=() LOG=/dev/null SETUP_SUMMARY_FILE=$T/summary CHOSEN=0 PATH=$bin
        bw_unlock() { echo bw_unlock >>"$T/calls"; }
        load_accounts() { :; }
        chrome_signin() { echo chrome_signin >>"$T/calls"; }
        github_login() { echo github_login >>"$T/calls"; return 1; }
        notify-send() { :; }
        trap finish EXIT
        login_phase
    ) >/dev/null 2>&1
    echo "rc=$?|$(paste -sd, "$T/calls")|$(paste -sd, "$T/summary")"
}
check "attended full login: a failed GitHub login stops the run" \
    "rc=1|bw_unlock,chrome_signin,github_login|ok optional bitwarden,ok optional chrome-signin,fail core github-login" "$(fullogin 1)"
check "attended full login: no Chrome, no sign-in" \
    "rc=1|bw_unlock,github_login|ok optional bitwarden,fail core github-login" "$(fullogin 0)"
runmain() { # runmain <args...>: run main with every phase stubbed, gdrive ticked; print rc|summary
    rm -f "$T/summary"
    (
        UNATTENDED=0 STEPS=() TICK=() CH=() STATE_DIR=$T/state CHOICES_FILE=$T/main-choices SETUP_SUMMARY_FILE=$T/summary
        sudo_keepalive() { :; }
        choose_profile() { :; }
        check_hostname() { :; }
        choose_items() { TICK=([gdrive]=1); }
        install_prereqs() { :; }
        install_pixi() { :; }
        install_chrome() { :; }
        login_phase() { :; }
        dotfiles() { :; }
        gdrive_mount() { :; }
        app_phase() { :; }
        switch_remotes() { :; }
        notify-send() { :; }
        main "$@"
    ) >/dev/null 2>&1
    echo "rc=$?|$(paste -sd, "$T/summary" 2>/dev/null)"
}
check "main apps: no Drive login, no Drive mount" \
    "rc=0|ok core sudo,ok core menu,skip optional gdrive-mount (no Drive login)" "$(runmain apps)"
check "main: an unknown mode exits 2" "rc=2|" "$(runmain bogus)"
# A full run that exits 0 turns the first-login hook off, the way the hook does.
hookcase() { # hookcase <mode or ""> <dotfiles rc> [no-hook|sudo-password]: run main with stubs; print rc|user file|system file; output in $T/hook-out
    local H=$T/hook rc
    rm -rf "$H" && mkdir -p "$H/sys" "$H/home"
    [[ ${3:-} == no-hook ]] || : >"$H/sys/setup.desktop"
    (
        HOME=$H/home AUTOSTART_FILE=$H/sys/setup.desktop DRC=$2
        UNATTENDED=0 STEPS=() TICK=() CH=() STATE_DIR=$T/state CHOICES_FILE=$T/hook-choices SETUP_SUMMARY_FILE=
        unset XDG_CONFIG_HOME
        sudo() { [[ $1 == -n ]] && shift; "$@"; }
        [[ ${3:-} == sudo-password ]] && sudo() { return 1; }
        sudo_keepalive() { :; }
        choose_profile() { :; }
        check_hostname() { :; }
        choose_items() { :; }
        install_prereqs() { :; }
        install_pixi() { :; }
        install_chrome() { :; }
        login_phase() { :; }
        dotfiles() { return "$DRC"; }
        app_phase() { :; }
        switch_remotes() { :; }
        notify-send() { :; }
        main ${1:+"$1"}
    ) 2>&1 | cat >"$T/hook-out" # cat waits for main's tee too
    rc=${PIPESTATUS[0]}
    echo "rc=$rc|$(paste -sd, "$H/home/.config/autostart/setup.desktop" 2>/dev/null)|$([[ -e $H/sys/setup.desktop ]] && echo there || echo gone)"
}
check "hook: a full run that exits 0 hides it for the user and removes the system file" \
    "rc=0|[Desktop Entry],Hidden=true|gone" "$(hookcase "" 0)"
check "hook: a failed full run leaves it on" "rc=1||there" "$(hookcase "" 1)"
check "hook: an apps run leaves it on" "rc=0||there" "$(hookcase apps 0)"
check "hook: no hook on this machine, nothing written" "rc=0||gone" "$(hookcase "" 0 no-hook)"
check "hook: sudo needs a password: hidden for the user, the system file stays" \
    "rc=0|[Desktop Entry],Hidden=true|there" "$(hookcase "" 0 sudo-password)"
check "hook: sudo needs a password: names the command that removes it for new users" 1 \
    "$(grep -cxF "To remove it for new users too: sudo rm $T/hook/sys/setup.desktop" "$T/hook-out")"
# Ctrl+C in a login step stops main too: the app phase does not run.
rm -f "$T/summary" "$T/apps-ran"
(
    UNATTENDED=0 STEPS=() TICK=() CH=() STATE_DIR=$T/state CHOICES_FILE=$T/int-choices SETUP_SUMMARY_FILE=$T/summary
    sudo_keepalive() { :; }
    choose_items() { :; }
    # shellcheck disable=SC2016 # eval expands it in the step
    login_phase() { run_step optional chrome-signin eval 'kill -INT $BASHPID; sleep 0.2'; }
    app_phase() { : >"$T/apps-ran"; }
    notify-send() { :; }
    main apps
) >/dev/null 2>&1
check "main: Ctrl+C in a login step exits 130, marks the step, runs no app" \
    "rc=130|ok core sudo,ok core menu,fail optional chrome-signin (interrupted)|no apps" \
    "rc=$?|$(paste -sd, "$T/summary" 2>/dev/null)|$([[ -e $T/apps-ran ]] && echo apps ran || echo no apps)"
RUN_ITEMS=(b.sh login_x.sh install_zerotier.sh gdrive install_bitwarden_extension.sh)
check "app phase skips login items, zerotier and the Bitwarden extension" "run_script b.sh" "$(calls app_phase)"
# The Bitwarden extension item runs after the Chrome step and before the logins,
# once; an unticked item does not run at all.
printf '#!/bin/bash\n# setup: ext\n# setup-default: on\n' >"$T/repo/install_bitwarden_extension.sh"
extorder() { # extorder <ticked items...>: run main (full) with stubs; print the order of the calls
    : >"$T/order"
    (
        UNATTENDED=0 STEPS=() TICK=() CH=() STATE_DIR=$T/state CHOICES_FILE=$T/ext-choices SETUP_SUMMARY_FILE=
        TICKED=("$@")
        sudo_keepalive() { :; }
        choose_profile() { :; }
        check_hostname() { :; }
        choose_items() { local i; for i in "${TICKED[@]}"; do TICK[$i]=1; done; }
        install_prereqs() { :; }
        install_pixi() { :; }
        install_chrome() { echo chrome >>"$T/order"; }
        login_phase() { echo login >>"$T/order"; }
        run_script() { echo "$1" >>"$T/order"; }
        dotfiles() { :; }
        switch_remotes() { :; }
        notify-send() { :; }
        main
    ) >/dev/null 2>&1
    paste -sd, "$T/order"
}
check "main: the Bitwarden extension runs after Chrome, before the logins, once" \
    "chrome,install_bitwarden_extension.sh,login,a.sh" "$(extorder install_bitwarden_extension.sh a.sh)"
check "main: an unticked Bitwarden extension item does not run" "chrome,login,a.sh" "$(extorder a.sh)"
rm -f "$T/repo/install_bitwarden_extension.sh"
CHEZMOI_SRC=$T/chezmoi GITHUB_OK=1
check "dotfiles: SSH after a GitHub login" "git clone $DOTFILES_SSH_URL $CHEZMOI_SRC" "$(calls dotfiles)"
check "dotfiles: a chosen ref clones HTTPS" "git clone --branch x $DOTFILES_URL $CHEZMOI_SRC" "$(DOTFILES_REF=x calls dotfiles)"
check "dotfiles: a chosen repo is used as given" "git clone https://example.com/d $CHEZMOI_SRC" \
    "$(SETUP_DOTFILES_REPO=https://example.com/d DOTFILES_URL=https://example.com/d calls dotfiles)"

# --- dotfiles: a changed SETUP_DOTFILES_REPO with a clone already there
check "repo_key: GitHub HTTPS and SSH are one repo" "yes yes no" "$(
    same_repo https://github.com/Blooop/dotfiles git@github.com:blooop/dotfiles.git && printf yes
    printf ' '
    same_repo https://github.com/blooop/dotfiles.git/ ssh://git@github.com/blooop/dotfiles && printf yes
    printf ' '
    same_repo https://github.com/blooop/dotfiles https://github.com/someone/dotfiles || printf no
)"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
mksrc() { # mksrc <dir> <label>: a repo whose dotfiles installer records <label>; on branch "alt" it records ALT
    git init -q -b main "$1"
    # shellcheck disable=SC2016 # $HOME expands when the dotfiles installer runs
    printf 'echo %s >"$HOME/ran"\n' "$2" >"$1/install.sh"
    git -C "$1" add -A && git -C "$1" commit -qm "$2"
    git -C "$1" checkout -qb alt
    # shellcheck disable=SC2016
    printf 'echo ALT >"$HOME/ran"\n' >"$1/install.sh"
    git -C "$1" commit -qam ALT
    git -C "$1" checkout -q main
}
mksrc "$T/srcA" A
mksrc "$T/srcB" B
dots() { # dots <case dir> [VAR=value...]: clone srcA into <case>/chezmoi, then run dotfiles with srcB requested
    local d=$1
    shift
    mkdir -p "$d/home"
    git clone -q "$T/srcA" "$d/chezmoi"
    [[ -n ${PREP:-} ]] && (cd "$d/chezmoi" && eval "$PREP")
    (
        HOME=$d/home CHEZMOI_SRC=$d/chezmoi DOTFILES_URL=$T/srcB SETUP_DOTFILES_REPO=$T/srcB GITHUB_OK=0
        for kv in "$@"; do eval "$kv"; done
        dotfiles >"$d/out" 2>&1
        echo "rc=$?"
    )
}
D1=$T/dots-clean
check "dotfiles: other repo, clean clone: rc" "rc=0" "$(dots "$D1")"
check "dotfiles: other repo, clean clone: new clone used" "$T/srcB B" \
    "$(git -C "$D1/chezmoi" config --get remote.origin.url) $(cat "$D1/home/ran")"
check "dotfiles: other repo, clean clone: old clone kept aside" "$T/srcA" \
    "$(git -C "$D1"/chezmoi.replaced-* config --get remote.origin.url)"
check "dotfiles: other repo, clean clone: warns" 1 "$(grep -c "moves the old clone to $D1/chezmoi.replaced-" "$D1/out")"
D2=$T/dots-dirty
check "dotfiles: other repo, local change: rc" "rc=0" "$(PREP='echo mine >local.txt' dots "$D2" DOTFILES_REF=alt)"
check "dotfiles: other repo, local change: kept and used on its branch" "$T/srcA main A mine" \
    "$(git -C "$D2/chezmoi" config --get remote.origin.url) $(git -C "$D2/chezmoi" branch --show-current) $(cat "$D2/home/ran") $(cat "$D2/chezmoi/local.txt")"
check "dotfiles: other repo, local change: warns, nothing moved" "1 0" \
    "$(grep -c 'keeps it and uses it as it is' "$D2/out") $(find "$T/dots-dirty" -maxdepth 1 -name 'chezmoi.replaced-*' | wc -l)"
D3=$T/dots-commit
check "dotfiles: other repo, unpushed commit: kept" "rc=0 $T/srcA" \
    "$(PREP='git commit -q --allow-empty -m local' dots "$D3") $(git -C "$D3/chezmoi" config --get remote.origin.url)"
D4=$T/dots-same
check "dotfiles: same repo with a ref: checks out the ref, no move" "rc=0 alt 0" \
    "$(dots "$D4" DOTFILES_URL="$T/srcA" SETUP_DOTFILES_REPO="$T/srcA" DOTFILES_REF=alt) $(git -C "$D4/chezmoi" branch --show-current) $(grep -c WARNING "$D4/out")"
D7=$T/dots-detached
check "dotfiles: other repo, commit on a detached HEAD: kept, nothing moved" "rc=0 $T/srcA 0" \
    "$(PREP='git checkout -q --detach && git commit -q --allow-empty -m local' dots "$D7") $(git -C "$D7/chezmoi" config --get remote.origin.url) $(find "$D7" -maxdepth 1 -name 'chezmoi.replaced-*' | wc -l)"
D8=$T/dots-conflict
# shellcheck disable=SC2016 # $HOME expands when the dotfiles installer runs
check "dotfiles: same repo, ref blocked by a local edit: warns, stays on main" "rc=0 main EDIT 1" \
    "$(PREP='echo "echo EDIT >\"\$HOME/ran\"" >"$PWD/install.sh"' dots "$D8" DOTFILES_URL="$T/srcA" SETUP_DOTFILES_REPO="$T/srcA" DOTFILES_REF=alt) $(git -C "$D8/chezmoi" branch --show-current) $(cat "$D8/home/ran") $(grep -c 'could not check out' "$D8/out")"
D9=$T/dots-noorigin
check "dotfiles: clean clone with no origin: warns, moved aside, new clone" "rc=0 1 1 $T/srcB B" \
    "$(PREP='git remote rename origin up' dots "$D9") $(grep -c "from 'no origin'" "$D9/out") $(find "$D9" -maxdepth 1 -name 'chezmoi.replaced-*' | wc -l) $(git -C "$D9/chezmoi" config --get remote.origin.url) $(cat "$D9/home/ran")"
D10=$T/dots-nogit
check "dotfiles: folder with no .git: moved aside, new clone" "rc=0 mine $T/srcB B" \
    "$(PREP='rm -rf .git && echo mine >local.txt' dots "$D10") $(cat "$D10"/chezmoi.replaced-*/local.txt) $(git -C "$D10/chezmoi" config --get remote.origin.url) $(cat "$D10/home/ran")"
D6=$T/dots-badurl
check "dotfiles: other repo, clone fails: old clone back in place" "rc=1 $T/srcA 0 1" \
    "$(dots "$D6" DOTFILES_URL="$T/nosuch" SETUP_DOTFILES_REPO="$T/nosuch") $(git -C "$D6/chezmoi" config --get remote.origin.url) $(find "$D6" -maxdepth 1 -name 'chezmoi.replaced-*' | wc -l) $(grep -c 'moves the old clone back' "$D6/out")"
D5=$T/dots-norepo
check "dotfiles: other repo, no repo chosen: clone kept and used, nothing moved" "rc=0 $T/srcA A 0 0" \
    "$(dots "$D5" 'unset SETUP_DOTFILES_REPO') $(git -C "$D5/chezmoi" config --get remote.origin.url) $(cat "$D5/home/ran") $(find "$D5" -maxdepth 1 -name 'chezmoi.replaced-*' | wc -l) $(grep -c WARNING "$D5/out")"

# --- sudo: `sudo -v` asks for a password unless every sudoers rule for the user
# is NOPASSWD (verifypw=all), so a NOPASSWD rule plus group sudo still prompts.
# The stub acts like that: `-n true` passes only with NOPW=1, a bare `-v` prompts.
keepalive() { # keepalive <unattended 0|1> <nopw 0|1>: print rc and the asking calls
    (
        UNATTENDED=$1 NOPW=$2
        : >"$T/sudo"
        sudo() {
            echo "sudo $*" >>"$T/sudo"
            case "$*" in
                "-n true") ((NOPW)) ;;
                "-n -v") return 1 ;;
                "-v") return 0 ;; # a prompt the user answers
            esac
        }
        rc=0
        sudo_keepalive || rc=$?
        [[ -n $SUDO_PID ]] && kill "$SUDO_PID" 2>/dev/null
        echo "rc=$rc prompts=$(grep -cx 'sudo -v' "$T/sudo")"
    ) 2>/dev/null
}
check "sudo: unattended with NOPASSWD asks nothing" "rc=0 prompts=0" "$(keepalive 1 1)"
check "sudo: unattended with no NOPASSWD fails, asks nothing" "rc=1 prompts=0" "$(keepalive 1 0)"
check "sudo: attended with no cached login asks once" "rc=0 prompts=1" "$(keepalive 0 0)"
check "sudo: attended with NOPASSWD asks nothing" "rc=0 prompts=0" "$(keepalive 0 1)"

# --- hostname: the 127.0.1.1 line in the hosts file follows the new name.
# Stubs: sudo runs the command as this user; hostnamectl and hostname on PATH.
HN=$T/hostname
mkdir -p "$HN/bin"
cat >"$HN/bin/hostnamectl" <<EOF
#!/bin/sh
[ -e "$HN/hostnamectl-fails" ] && exit 1
[ "\$1" = set-hostname ] && echo "\$2" >"$HN/name"
EOF
printf '#!/bin/sh\ncat "%s/name"\n' "$HN" >"$HN/bin/hostname"
chmod +x "$HN/bin/"*
hostcase() { # hostcase <hosts content> <whiptail answer>: run check_hostname, print rc|name|hosts|mode
    echo old >"$HN/name"
    printf '%s' "$1" >"$HN/hosts"
    chmod 640 "$HN/hosts"
    (
        PATH=$HN/bin:$PATH HOSTS_FILE=$HN/hosts UNATTENDED=0 WT_OUT=$2
        sudo() { "$@"; }
        whiptail() { printf '%s' "$WT_OUT" >&2; }
        check_hostname >/dev/null 2>&1
        echo "rc=$?|$(cat "$HN/name")|$(paste -sd, "$HN/hosts")|$(stat -c %a "$HN/hosts")"
    )
}
check "hostname: 127.0.1.1 line follows, other lines stay" \
    "rc=0|newbox|127.0.0.1 localhost,127.0.1.1	newbox,::1 ip6-localhost|640" \
    "$(hostcase $'127.0.0.1 localhost\n127.0.1.1 old.lan old\n::1 ip6-localhost\n127.0.1.1 old\n' newbox)"
check "hostname: a missing 127.0.1.1 line is added" \
    "rc=0|newbox|127.0.0.1 localhost,127.0.1.1	newbox|640" "$(hostcase $'127.0.0.1 localhost\n' newbox)"
check "hostname: same name changes nothing" \
    "rc=0|old|127.0.1.1 old|640" "$(hostcase $'127.0.1.1 old\n' old)"
check "hostname: a bad name fails, changes nothing" \
    "rc=1|old|127.0.1.1 old|640" "$(hostcase $'127.0.1.1 old\n' 'bad_name')"
touch "$HN/hostnamectl-fails"
check "hostname: a failed hostnamectl fails, leaves the hosts file" \
    "rc=1|old|127.0.1.1 old|640" "$(hostcase $'127.0.1.1 old\n' newbox)"
rm "$HN/hostnamectl-fails"

# --- the one-liner (pages/setup) with and without a terminal. Stubs: git on
# PATH, and an existing clone whose setup.sh only reports how it was started.
OL=$T/oneliner
mkdir -p "$OL/bin" "$OL/home/projects/scripts/.git"
printf '#!/bin/sh\necho "git $*" >>"%s/git.log"\n' "$OL" >"$OL/bin/git"
chmod +x "$OL/bin/git"
cat >"$OL/home/projects/scripts/setup.sh" <<'EOF'
if [ -t 0 ]; then in=tty; else in=$(readlink /proc/self/fd/0); fi
echo "setup.sh ran: args=$* unattended=${SETUP_UNATTENDED:-} stdin=$in"
EOF
oneliner() { # oneliner <tty|pipe|notty> [VAR=value...]: run pages/setup, print rc, output and the git calls; pipe sends its first $PIPE_LINES lines (default all)
    local mode=$1
    shift
    : >"$OL/git.log"
    local cmd=(env -u SETUP_UNATTENDED "HOME=$OL/home" "PATH=$OL/bin:$PATH" "$@")
    if [[ $mode == pipe ]]; then
        # shellcheck disable=SC2016 # $1 expands in the child bash
        cmd+=(bash -c 'head -n "$2" "$1" | bash -s apps' _ "$HERE/../pages/setup" "${PIPE_LINES:-1000}")
    else
        cmd+=(bash "$HERE/../pages/setup" apps)
    fi
    if [[ $mode == tty || $mode == pipe ]]; then
        # script gives the command a new terminal; its output has CR LF.
        script -qec "$(printf '%q ' "${cmd[@]}")" /dev/null </dev/null 2>&1 | tr -d '\r'
    else
        setsid -w "${cmd[@]}" </dev/null 2>&1
    fi
    echo "rc=${PIPESTATUS[0]} git=$(wc -l <"$OL/git.log")"
}
out=$(oneliner notty)
check "one-liner, no tty: fails at once, before git" "rc=1 git=0" "$(tail -1 <<<"$out")"
check "one-liner, no tty: says what to do" "1 1" \
    "$(grep -c '^Open a terminal window and run the one-liner there' <<<"$out") $(grep -c '^For a run with no questions, clone' <<<"$out")"
check "one-liner, no tty: no unattended run, even when asked" "rc=1 git=0" \
    "$(oneliner notty SETUP_UNATTENDED=1 | tail -1)"
# The markers pages/check.sh rejects: its own list when it is in the tree.
vm_markers='TEST VM ONLY|setup-vm|NOPASSWD|SETUP_UNATTENDED|autologin-user'
if [[ -f $HERE/../pages/check.sh ]]; then
    vm_markers=$(sed -n "s/^VM_MARKERS='\(.*\)'\$/\1/p" "$HERE/../pages/check.sh")
fi
check "pages/check.sh VM_MARKERS is readable" 1 "$([[ -n $vm_markers ]] && echo 1)"
check "one-liner names no test-VM setting (pages/check.sh rejects it)" 0 \
    "$(grep -caE "${vm_markers:-.}" "$HERE/../pages/setup")"
if command -v script >/dev/null; then
    check "one-liner, tty: setup.sh reads the terminal" \
        "setup.sh ran: args=apps unattended= stdin=tty" "$(oneliner tty | grep 'setup.sh ran')"
    check "one-liner, tty, script on a pipe: setup.sh reads the terminal" \
        "setup.sh ran: args=apps unattended= stdin=tty" "$(oneliner pipe | grep 'setup.sh ran')"
    # shellcheck disable=SC2016 # a literal $dir in pages/setup
    cut=$(($(grep -nF 'cd "$dir"' "$HERE/../pages/setup" | cut -d: -f1) - 1))
    out=$(PIPE_LINES=$cut oneliner pipe)
    check "one-liner, script cut off before its end: runs nothing" "0 git=0" \
        "$(grep -c 'setup.sh ran' <<<"$out") $(tail -1 <<<"$out" | sed 's/.* //')"
    FC=$T/fresh
    mkdir -p "$FC/bin" "$FC/home"
    cat >"$FC/bin/git" <<EOF
#!/bin/sh
echo "git \$*" >>"$FC/git.log"
[ "\$1" = clone ] || exit 0
mkdir -p "\$3"
cp "$OL/home/projects/scripts/setup.sh" "\$3/"
EOF
    chmod +x "$FC/bin/git"
    check "one-liner, no clone yet: clones over HTTPS, then runs setup.sh" \
        "git clone https://github.com/blooop/scripts.git $FC/home/projects/scripts|setup.sh ran: args=apps unattended= stdin=tty" \
        "$(oneliner tty "HOME=$FC/home" "PATH=$FC/bin:$PATH" >"$FC/out"; cat "$FC/git.log")|$(grep 'setup.sh ran' "$FC/out")"
else
    echo "SKIP one-liner tty check: no script(1)"
fi

# --- logins fed by the Bitwarden vault. Every outside command is a stub in
# $SB. PATH is only $SB and a few plain tools in $TL, and HOME and the XDG
# dirs are in $T, so no check can reach a real bw, gh, gcloud, Chrome or sudo.
SB=$T/stubs TL=$T/tools VH=$T/vhome
mkdir -p "$SB" "$TL" "$VH"
for tool in bash python3 cat mkdir chmod rm mktemp hostname date sed grep tee head tail paste sort env touch dirname stat sleep; do
    ln -s "$(type -P "$tool")" "$TL/$tool"
done
mkstub() { # mkstub <name> [body]: a stub that logs "<name> <args>" to $T/vlog, then runs body
    printf '#!%s\necho "%s $*" >>"%s/vlog"\n%s\n' "$TL/bash" "$1" "$T" "${2:-}" >"$SB/$1"
    chmod +x "$SB/$1"
}
mkstub bw "case \"\$1 \$2\" in
    'unlock --check'|sync*) exit 0 ;;
    'list items') cat '$T/vault.json' ;;
    *) exit 1 ;;
esac"
mkstub gh "case \"\$1 \$2\" in
    'auth status') exit 1 ;;
    'auth login') case \" \$* \" in *' --with-token '*) cat >'$T/gh-stdin'; exit \${GH_LOGIN_RC:-0} ;; esac ;;
    'api meta') echo 'ssh-ed25519 AAAAstub' ;;
    'auth setup-git') exit \${GH_SETUPGIT_RC:-0} ;;
esac
exit 0"
# Like the real ssh -T to GitHub: the greeting, then exit 1 (no shell access).
mkstub ssh "echo \"Hi! You've successfully authenticated, but GitHub does not provide shell access.\"; exit 1"
mkstub ssh-keygen "[ \"\$1\" = -F ] && exit 1
prev=; for a; do [ \"\$prev\" = -f ] && touch \"\$a\" \"\$a.pub\"; prev=\$a; done; exit 0"
mkstub sudo 'exec "$@"'
check "github_ssh_ok passes on the greeting under pipefail, though ssh exits 1" "rc=0" \
    "$(set -o pipefail; PATH=$SB:$TL; github_ssh_ok >/dev/null 2>&1; echo "rc=$?")"
for s in google-chrome xdg-settings gcloud pixi apt-get notify-send rclone; do mkstub "$s"; done
TOKEN=ghp_TESTONLY0000000000000000000000000000
vault() { # vault <accounts note> <github token>: write the stub vault; "" leaves an item out
    ACC=$1 TOK=$2 python3 -c 'import json, os
v = [{"name": "zerotier networks", "type": 2, "notes": "home 0123456789abcdef"},
     {"name": "old setup accounts", "type": 2, "notes": "google old@example.com"}]
if os.environ["ACC"]:
    v.append({"name": "setup accounts", "type": 2, "notes": os.environ["ACC"]})
if os.environ["TOK"]:
    v.append({"name": "github token", "type": 1, "login": {"username": "", "password": os.environ["TOK"]}})
print(json.dumps(v))' >"$T/vault.json"
}
vrun() { # vrun <command...>: run it with only the stubs; output in $T/vout, calls in $T/vlog
    : >"$T/vlog"
    rm -f "$T/gh-stdin"
    (
        export HOME=$VH XDG_CONFIG_HOME=$VH/.config XDG_STATE_HOME=$VH/.local/state
        export XDG_CACHE_HOME=$VH/.cache XDG_DATA_HOME=$VH/.local/share PATH=$SB:$TL BW_SESSION=sess
        unset -f bw gh rclone notify-send
        UNATTENDED=0 STEPS=() LOG=/dev/null GITHUB_OK=0 RUN_ITEMS=()
        STATE_DIR=$VH/.local/state/setup CHROME_POLICY_DIR=$T/vpolicy
        "$@"
    ) >"$T/vout" 2>&1
}
waitlog() { # waitlog <pattern> <count>: Chrome starts in the background; wait up to 3 s for its calls
    local _
    for _ in $(seq 30); do
        (($(grep -c "$1" "$T/vlog") >= $2)) && return 0
        sleep 0.1
    done
}
ACCOUNTS=$'# work and home\r\ngoogle a+b@example.com\r\n\r\ngcloud work@example.com\n  # indented comment\ngoogle two words@example.com\nyahoo x@example.com\ngoogle not-an-email\ngoogle c@example.com\ndocker-registry eu-docker.pkg.dev\ndocker-registry Not_A_Host'

check "accounts note: kinds, comments, CR, bad lines skipped, no final newline" \
    $'google a+b@example.com\ngcloud work@example.com\ngoogle c@example.com\ndocker-registry eu-docker.pkg.dev' \
    "$(accounts_parse_note <<<"$ACCOUNTS" 2>/dev/null)"
check "accounts note: a bad line warns with its number, not its text" \
    "WARNING: Bitwarden note 'setup accounts', line 6 is not '<google|gcloud> <email>', 'docker-registry <host>' or 'gdrive <new label> <email>'; skipped.|4|0" \
    "$(accounts_parse_note <<<"$ACCOUNTS" 2>&1 >/dev/null | head -1)|$(accounts_parse_note <<<"$ACCOUNTS" 2>&1 >/dev/null | wc -l)|$(accounts_parse_note <<<"$ACCOUNTS" 2>&1 >/dev/null | grep -c example.com)"

vault "$ACCOUNTS" ""
# shellcheck disable=SC2016 # eval expands it in vrun
vrun eval 'load_accounts; echo "G=${GOOGLE_ACCOUNTS[*]}|C=${GCLOUD_ACCOUNTS[*]}|D=${DOCKER_REGISTRIES[*]}"'
check "load_accounts: exact note only, split by kind" "G=a+b@example.com c@example.com|C=work@example.com|D=eu-docker.pkg.dev" "$(grep '^G=' "$T/vout")"
vault "" ""
# shellcheck disable=SC2016
vrun eval 'GOOGLE_ACCOUNTS=(stale@example.com); load_accounts; echo "G=${GOOGLE_ACCOUNTS[*]}|C=${GCLOUD_ACCOUNTS[*]}"'
check "load_accounts: no note, no accounts" "G=|C=" "$(grep '^G=' "$T/vout")"

# --- gdrive lines: "gdrive <label> <email>", one label once
DRIVES=$'gdrive home you@example.com
gdrive Work you@work.example.com
gdrive work you@work.example.com extra
gdrive work
google you@example.com home
gdrive work you@work.example.com
gdrive home other@example.com
gdrive -x you@example.com
gdrive a-very-long-label-of-32-chars-xy you@example.com'
check "accounts note: gdrive lines with a label and an email" \
    $'gdrive home you@example.com\ngdrive work you@work.example.com' \
    "$(accounts_parse_note <<<"$DRIVES" 2>/dev/null)"
check "accounts note: bad gdrive lines and a second label warn by line number only" "2 3 4 5 7 8 9|0" \
    "$(accounts_parse_note <<<"$DRIVES" 2>&1 >/dev/null | grep -oE 'line [0-9]+' | cut -d' ' -f2 | xargs)|$(accounts_parse_note <<<"$DRIVES" 2>&1 >/dev/null | grep -c example.com)"
vault "$DRIVES"$'\ngoogle you@example.com' ""
# shellcheck disable=SC2016
vrun eval 'load_accounts; printf "G=%s|D=%s\n" "${GOOGLE_ACCOUNTS[*]}" "$(IFS=,; echo "${GDRIVES[*]}")"'
check "load_accounts: gdrive lines go to GDRIVES as '<label> <email>'" \
    "G=you@example.com|D=home you@example.com,work you@work.example.com" "$(grep '^G=' "$T/vout")"

check "google_add_url: email filled in and encoded" \
    "https://accounts.google.com/AddSession?Email=a%2Bb@example.com&continue=https%3A%2F%2Fmyaccount.google.com%2F" \
    "$(google_add_url a+b@example.com)"

vrun eval 'GOOGLE_ACCOUNTS=(a+b@example.com c@example.com); chrome_signin'
waitlog '^google-chrome' 2
check "chrome sign-in: one window per account, in order" \
    "google-chrome --new-window $(google_add_url a+b@example.com)|google-chrome --new-window $(google_add_url c@example.com)" \
    "$(grep '^google-chrome' "$T/vlog" | paste -sd'|')"
check "chrome sign-in: names the account, the passkey or the password" 2 \
    "$(grep -c "^Sign in to .*@example.com (with the Bitwarden passkey if the extension is installed, otherwise with the password).$" "$T/vout")"
check "chrome sign-in: says that Google can ask once more for the first account" 1 \
    "$(grep -c "Google can ask once more to verify that it is you" "$T/vout")"
vrun eval 'GOOGLE_ACCOUNTS=(); chrome_signin'
waitlog '^google-chrome' 1
check "chrome sign-in: no accounts, one plain sign-in" "google-chrome --new-window https://accounts.google.com/" \
    "$(grep '^google-chrome' "$T/vlog")"

# The Bitwarden extension: log in to it before the first Google sign-in.
vrun eval 'RUN_ITEMS=(install_bitwarden_extension.sh) STEPS=("ok optional install_bitwarden_extension.sh") GOOGLE_ACCOUNTS=(a@example.com); chrome_signin'
waitlog '^google-chrome' 2
check "chrome sign-in, extension ticked: log in to it first" "Click the Bitwarden icon|Sign in to a@example.com" \
    "$(grep -oE '^ *[0-9.]* *(Click the Bitwarden icon|Sign in to a@example.com)' "$T/vout" | sed 's/^ *[0-9.]* *//' | paste -sd'|')"
check "chrome sign-in, extension ticked: names 'Log in with device' and the wait for the icon" "1|1" \
    "$(grep -c "Log in with device" "$T/vout")|$(grep -c 'can take a minute to appear' "$T/vout")"
vrun eval 'RUN_ITEMS=(install_bitwarden_extension.sh) STEPS=("ok optional install_bitwarden_extension.sh") GOOGLE_ACCOUNTS=(); chrome_signin'
waitlog '^google-chrome' 2
check "chrome sign-in, extension ticked, no accounts: log in to it first" "Click the Bitwarden icon|Sign in to Chrome in the window" \
    "$(grep -oE '^ *[0-9.]* *(Click the Bitwarden icon|Sign in to Chrome in the window)' "$T/vout" | sed 's/^ *[0-9.]* *//' | paste -sd'|')"
vrun eval 'RUN_ITEMS=(install_bitwarden_extension.sh) STEPS=("fail optional install_bitwarden_extension.sh") GOOGLE_ACCOUNTS=(a@example.com); chrome_signin'
check "chrome sign-in, extension ticked but its install failed: no extension prompt" 0 "$(grep -c 'Click the Bitwarden icon' "$T/vout")"
mkdir -p "$T/vpolicy" && : >"$T/vpolicy/bitwarden.json"
vrun eval 'GOOGLE_ACCOUNTS=(a@example.com); chrome_signin'
check "chrome sign-in, extension installed earlier: log in to it first" 1 "$(grep -c 'Click the Bitwarden icon' "$T/vout")"
rm -rf "$T/vpolicy"
vrun eval 'GOOGLE_ACCOUNTS=(a@example.com); chrome_signin'
check "chrome sign-in, no extension: no extension prompt" 0 "$(grep -c 'Bitwarden icon' "$T/vout")"

# Accounts that were signed in on an earlier run are skipped; SETUP_SIGNIN_AGAIN=1 forces them.
printf '\n\n\n\n\n\n' >"$T/enters"
SIGNED=$VH/.local/state/setup/google-signed-in
rm -f "$SIGNED"
vrun eval 'GOOGLE_ACCOUNTS=(a@example.com); chrome_signin'
check "chrome sign-in: no Enter (end of input) records nothing" "no file" "$([[ -e $SIGNED ]] && echo file || echo no file)"
# Each read opens $TTY again, so this file answers 's' to every account.
printf 's\n' >"$T/skip"
vrun eval "TTY='$T/skip' GOOGLE_ACCOUNTS=(a@example.com); chrome_signin"
check "chrome sign-in: 's' skips the account and records nothing" "no file|1" \
    "$([[ -e $SIGNED ]] && echo file || echo no file)|$(grep -c '^Skipped a@example.com; the next run asks again.$' "$T/vout")"
vrun eval "TTY='$T/enters' GOOGLE_ACCOUNTS=(a@example.com b@example.com); chrome_signin"
waitlog '^google-chrome' 2
check "chrome sign-in: the signed-in accounts are recorded, emails only" $'a@example.com\nb@example.com' "$(cat "$SIGNED")"
vrun eval "TTY='$T/enters' RUN_ITEMS=(install_bitwarden_extension.sh) STEPS=('ok optional install_bitwarden_extension.sh') GOOGLE_ACCOUNTS=(a@example.com b@example.com c@example.com); chrome_signin"
# The extension prompt opens about:blank first; wait for the AddSession window too.
waitlog '^google-chrome' 2
check "chrome sign-in, second run: only the new account opens" "google-chrome --new-window $(google_add_url c@example.com)" \
    "$(grep '^google-chrome.*AddSession' "$T/vlog")"
check "chrome sign-in, second run: one line names the skipped accounts and the override" 1 \
    "$(grep -c "^Already signed in: a@example.com b@example.com (SETUP_SIGNIN_AGAIN=1 signs in again)." "$T/vout")"
vrun eval "TTY='$T/enters' RUN_ITEMS=(install_bitwarden_extension.sh) STEPS=('ok optional install_bitwarden_extension.sh') GOOGLE_ACCOUNTS=(a@example.com c@example.com); chrome_signin"
sleep 0.2
check "chrome sign-in, all done: no window, no extension prompt" "0|0" \
    "$(grep -c '^google-chrome' "$T/vlog")|$(grep -c 'Bitwarden icon' "$T/vout")"
SETUP_SIGNIN_AGAIN=1 vrun eval "TTY='$T/enters' GOOGLE_ACCOUNTS=(a@example.com c@example.com); chrome_signin"
waitlog '^google-chrome' 2
check "chrome sign-in, SETUP_SIGNIN_AGAIN=1: every account again, no duplicate lines" "2|3" \
    "$(grep -c '^google-chrome' "$T/vlog")|$(wc -l <"$SIGNED")"
rm -f "$SIGNED"

vault "" "$TOKEN"
vrun github_login
check "gh: token from the vault, on stdin only" "$TOKEN|0|0" \
    "$(cat "$T/gh-stdin" 2>/dev/null | tr -d '\n')|$(grep -c "$TOKEN" "$T/vlog")|$(grep -c "$TOKEN" "$T/vout")"
check "gh: token login, then setup-git, no browser" \
    "gh auth login --hostname github.com --git-protocol ssh --with-token|gh auth setup-git --hostname github.com|0" \
    "$(grep -E '^gh auth (login|setup-git)' "$T/vlog" | paste -sd'|')|$(grep -c -- '--web' "$T/vlog")"
GH_LOGIN_RC=1 vrun github_login
check "gh: a refused token falls back to the browser" "1|1|gh auth login --hostname github.com --git-protocol ssh --web --skip-ssh-key --scopes admin:public_key" \
    "$(grep -c 'gh refused the token' "$T/vout")|$(grep -c -- '--with-token' "$T/vlog")|$(grep -- '--web' "$T/vlog")"
vault "" ""
vrun github_login
check "gh: no token item, browser login only" "0|gh auth login --hostname github.com --git-protocol ssh --web --skip-ssh-key --scopes admin:public_key" \
    "$(grep -c -- '--with-token' "$T/vlog")|$(grep '^gh auth login' "$T/vlog")"

check "gh: a key that already works gets no SSO prompt" 0 "$(grep -c 'Configure SSO' "$T/vout")"
vault "" "$TOKEN"
# shellcheck disable=SC2016 # expands inside vrun, on purpose
vrun eval 'n=0; github_ssh_ok() { n=$((n + 1)); ((n > 1)); }; github_login'
waitlog '^google-chrome' 1
check "gh: a new key opens the keys page and names Configure SSO" \
    "1|google-chrome --new-window https://github.com/settings/keys|1" \
    "$(grep -c '^gh ssh-key add' "$T/vlog")|$(grep '^google-chrome' "$T/vlog")|$(grep -c "click 'Configure SSO' next to the key" "$T/vout")"

vrun install_prereqs
check "prereqs: both apt-get calls wait for the apt lock" 2 "$(grep -c '^apt-get -o DPkg::Lock::Timeout=600 ' "$T/vlog")"

REPO=$(cd "$HERE/.." && pwd)
vrun eval "SETUP_DIR='$REPO' GCLOUD_ACCOUNTS=(work@example.com other@example.com); gcloud_login"
check "gcloud: one login per account from the note" \
    "gcloud auth login --update-adc work@example.com|gcloud auth login --update-adc other@example.com" \
    "$(grep '^gcloud' "$T/vlog" | paste -sd'|')"
vrun eval "SETUP_DIR='$REPO' GCLOUD_ACCOUNTS=(); gcloud_login"
check "gcloud: no account in the note, one plain login" "gcloud auth login --update-adc" "$(grep '^gcloud' "$T/vlog")"
vrun eval "SETUP_DIR='$REPO' GCLOUD_ACCOUNTS=(work@example.com) DOCKER_REGISTRIES=(a-docker.pkg.dev b-docker.pkg.dev); gcloud_login"
check "gcloud: the login, then one configure-docker for all the registries" \
    "gcloud auth login --update-adc work@example.com|gcloud auth configure-docker a-docker.pkg.dev,b-docker.pkg.dev --quiet" \
    "$(grep '^gcloud' "$T/vlog" | paste -sd'|')"

POL=$T/policy/managed
vrun eval "CHROME_POLICY_DIR='$POL' bash '$REPO/install_bitwarden_extension.sh'"
check "chrome policy: Bitwarden extension, normal_installed, Web Store update URL, mode 644" \
    "nngceckbapebfimnlniiiahkandclblb normal_installed https://clients2.google.com/service/update2/crx|644" \
    "$(python3 -c 'import json, sys
s = json.load(open(sys.argv[1]))["ExtensionSettings"]
for k, v in s.items(): print(k, v["installation_mode"], v["update_url"])' "$POL/bitwarden.json")|$(stat -c %a "$POL/bitwarden.json")"
vrun eval "CHROME_POLICY_DIR='$POL' bash '$REPO/install_bitwarden_extension.sh'; echo rc=\$?"
check "chrome policy: a second run writes nothing" "0|rc=0" "$(grep -c '^sudo' "$T/vlog")|$(grep '^rc=' "$T/vout")"

# The whole attended login phase: Bitwarden first, then Chrome, GitHub, gcloud.
vault "$ACCOUNTS" "$TOKEN"
vrun eval "SETUP_DIR='$REPO' MODE=full RUN_ITEMS=(login_gcloud.sh) STAGE=([login_gcloud.sh]=login); login_phase; echo \"steps=\${STEPS[*]}\""
waitlog '^google-chrome' 2
check "login phase: steps in order" \
    "steps=ok optional bitwarden ok optional chrome-signin ok core github-login ok optional login_gcloud.sh" \
    "$(grep '^steps=' "$T/vout")"
check "login phase: the vault is read before the first GitHub call" "bw" \
    "$(grep -E '^(bw|gh) ' "$T/vlog" | head -1 | cut -d' ' -f1)"
check "login phase: Chrome got the accounts, gcloud the work account" \
    "2|gcloud auth login --update-adc work@example.com|gcloud auth configure-docker eu-docker.pkg.dev --quiet" \
    "$(grep -c '^google-chrome --new-window https://accounts.google.com/AddSession' "$T/vlog")|$(grep '^gcloud' "$T/vlog" | paste -sd'|')"

# Unattended: the same vault, and no stub runs at all.
vrun eval "UNATTENDED=1 MODE=full RUN_ITEMS=(login_gcloud.sh gdrive) STAGE=([login_gcloud.sh]=login [gdrive]=login); login_phase"
check "unattended login phase: no bw, Chrome, gh or gcloud call" "" "$(cat "$T/vlog")"

# Apps mode with only gcloud ticked still unlocks Bitwarden for the gcloud account.
vault "$ACCOUNTS" ""
vrun eval "SETUP_DIR='$REPO' MODE=apps RUN_ITEMS=(login_gcloud.sh) STAGE=([login_gcloud.sh]=login); login_phase"
check "apps login phase, gcloud only: the note gives the account and the registry" \
    "gcloud auth login --update-adc work@example.com|gcloud auth configure-docker eu-docker.pkg.dev --quiet" \
    "$(grep '^gcloud' "$T/vlog" | paste -sd'|')"

# A token item with an empty password: a warning, then the browser login.
python3 -c 'import json; print(json.dumps([{"name": "github token", "type": 1, "login": {"username": "", "password": ""}}]))' >"$T/vault.json"
vrun github_login
check "gh: an empty token warns and uses the browser" "1|0|1" \
    "$(grep -c 'has no password; using the browser' "$T/vout")|$(grep -c -- '--with-token' "$T/vlog")|$(grep -c -- '--web' "$T/vlog")"

# The token login worked but setup-git failed: a warning, and no browser login.
vault "" "$TOKEN"
# shellcheck disable=SC2016 # eval expands it in vrun
GH_SETUPGIT_RC=1 vrun eval 'github_login; echo rc=$?'
check "gh: a failed setup-git after a token login starts no browser login" "rc=0|0|1" \
    "$(grep '^rc=' "$T/vout")|$(grep -c -- '--web' "$T/vlog")|$(grep -c 'setup-git failed' "$T/vout")"

# Bitwarden fails to unlock: the step fails, the other logins run as before.
vault "$ACCOUNTS" "$TOKEN"
vrun eval "BW_SESSION= MODE=full RUN_ITEMS=(); login_phase; echo \"steps=\${STEPS[*]}\""
waitlog '^google-chrome' 1
check "login phase, Bitwarden locked: plain Chrome sign-in and browser gh login" \
    "steps=fail optional bitwarden ok optional chrome-signin ok core github-login|google-chrome --new-window https://accounts.google.com/|1" \
    "$(grep '^steps=' "$T/vout")|$(grep '^google-chrome' "$T/vlog")|$(grep -c -- '--web' "$T/vlog")"

# gcloud_login: a failed first account still runs the second, and the step fails.
# shellcheck disable=SC2016 # the stub expands it
mkstub gcloud '[ "$4" = bad@example.com ] && exit 1; exit 0'
vrun eval "SETUP_DIR='$REPO' GCLOUD_ACCOUNTS=(bad@example.com work@example.com); gcloud_login; echo rc=\$?"
check "gcloud: a failed account does not stop the next, and the step fails" "2|rc=1" \
    "$(grep -c '^gcloud' "$T/vlog")|$(grep '^rc=' "$T/vout")"
mkstub gcloud

# The policy cannot be written: the item fails, and the Chrome step does not write it.
vrun eval "CHROME_POLICY_DIR=/proc/no-such-dir bash '$REPO/install_bitwarden_extension.sh'; echo rc=\$?"
check "chrome policy: a write failure fails the item" "rc=1" "$(grep '^rc=' "$T/vout")"
rm -rf "$T/policy"
vrun eval "CHROME_POLICY_DIR='$POL' install_chrome; echo rc=\$?"
check "chrome step: writes no policy" "rc=0|no" "$(grep '^rc=' "$T/vout")|$([[ -e $T/policy ]] && echo yes || echo no)"

# --- Google Drive: the checklist, one login and one mount per drive
gd() { # gd <command...>: run it with whiptail, fusermount3 and the steps stubbed; print rc|picked|saved
    (
        whiptail() { echo "$*" >"$T/wt_args"; printf '%s' "${WT_OUT:-}" >&2; return "${WT_RC:-0}"; }
        fusermount3() { :; }
        "$@" >"$T/gdout" 2>&1
        echo "$?|${GDRIVE_PICK[*]}|${CH[gdrive]:-}"
    )
}
GDRIVES=("home you@example.com" "work you@work.example.com")
check "gdrive checklist: not asked yet, every drive ticked" "0|work|work" \
    "$(CH=(); WT_OUT=$'work\n' gd gdrive_choose)"
check "gdrive checklist: label, email and tick per drive" "home you@example.com on work you@work.example.com on" \
    "$(sed 's/.*8 //' "$T/wt_args")"
check "gdrive checklist: the saved labels are the ticks" "home you@example.com off work you@work.example.com on" \
    "$(CH=([gdrive]=work); WT_OUT=work gd gdrive_choose >/dev/null; sed 's/.*8 //' "$T/wt_args")"
check "gdrive checklist: none ticked is ok and saved apart from 'not asked'" "0||(none)" \
    "$(CH=(); WT_OUT="" gd gdrive_choose)"
check "gdrive checklist: cancel fails" "1||" "$(CH=(); WT_RC=1 gd gdrive_choose)"
# shellcheck disable=SC2123 # an empty PATH hides fusermount3
check "gdrive: no fusermount3, no checklist" "1||" \
    "$(CH=(); PATH=$T/empty-path; gdrive_choose >/dev/null 2>&1; echo "$?|${GDRIVE_PICK[*]}|${CH[gdrive]:-}")"
GDRIVES=()
check "gdrive, no gdrive line: asks for one label, personal by default" "0|personal|personal|11" \
    "$(CH=(); WT_OUT=personal gd gdrive_choose)|$(grep -c -- "--inputbox No 'gdrive <label> <email>' line in Bitwarden note 'setup accounts'" "$T/wt_args")$(tail -n1 "$T/wt_args" | grep -c ' 70 personal$')"
check "gdrive, no gdrive line: the saved label is the default" "0|work|work|1" \
    "$(CH=([gdrive]=work); WT_OUT=work gd gdrive_choose)|$(grep -c ' 70 work$' "$T/wt_args")"
check "gdrive, no gdrive line: a bad label fails" "1||" "$(CH=(); WT_OUT="My Drive" gd gdrive_choose)"

# One drive that fails its login does not stop the next one; only the drives
# that logged in mount.
gdflow() { # gdflow: login_phase's Drive part and main's mount part, stubbed; print the steps and calls
    (
        STEPS=() LOG=/dev/null GDRIVES=("home you@example.com" "work you@work.example.com" "lab you@lab.example.com")
        gdrive_choose() { GDRIVE_PICK=(home work lab); }
        gdrive_login() { echo "login $*" >>"$T/gdcalls"; [[ $1 != work ]]; }
        gdrive_mount() { echo "mount $*" >>"$T/gdcalls"; }
        systemctl() { :; }
        : >"$T/gdcalls"
        gdrive_logins >/dev/null 2>&1
        gdrive_mounts >/dev/null 2>&1
        echo "$(IFS='|'; echo "${STEPS[*]}")"
        paste -sd'|' "$T/gdcalls"
    )
}
check "gdrive flow: one step per drive, a failed login skips only its mount" \
    "ok optional gdrive-drives|ok optional gdrive-login-home|fail optional gdrive-login-work|ok optional gdrive-login-lab|ok optional gdrive-mount-home|skip optional gdrive-mount-work (no Drive login)|ok optional gdrive-mount-lab
login home you@example.com|login work you@work.example.com|login lab you@lab.example.com|mount home|mount lab" \
    "$(gdflow)"
check "gdrive flow: a failed choice skips the mounts" "fail optional gdrive-drives|skip optional gdrive-mount (no Drive login)" \
    "$(STEPS=() LOG=/dev/null; gdrive_choose() { return 1; }; gdrive_logins >/dev/null 2>&1; gdrive_mounts >/dev/null 2>&1; IFS='|'; echo "${STEPS[*]}")"

# gdrive_login with the stub rclone: the section goes into rclone.conf (mode
# 600), the secret never on a command line, and the browser asks for the email.
mkstub rclone "case \"\$1 \$2\" in
    'lsd '*) exit \${RCLONE_LSD_RC:-1} ;;
    'config file') echo 'Configuration file is stored at:'; echo '$VH/.config/rclone/rclone.conf' ;;
    'config show') exit 1 ;;
esac
exit 0"
SECRET=GOCSPX-TESTONLY0000
gdvault() {
    SEC=$SECRET python3 -c 'import json, os
print(json.dumps([{"name": "rclone gdrive oauth", "type": 1, "login": {"username": "id.apps.example.com", "password": os.environ["SEC"]}}]))' >"$T/vault.json"
}
gdvault
rm -rf "$VH/.config/rclone"
vrun eval 'gdrive_login home you@example.com; echo rc=$?; gdrive_login work you@work.example.com; echo rc=$?'
check "gdrive login: both drives ok" "rc=0|rc=0" "$(grep '^rc=' "$T/vout" | paste -sd'|')"
check "gdrive login: one section per drive, from one OAuth client" \
    "[gdrive-home]|type = drive|scope = drive|client_id = id.apps.example.com|client_secret = $SECRET|[gdrive-work]|type = drive|scope = drive|client_id = id.apps.example.com|client_secret = $SECRET" \
    "$(grep . "$VH/.config/rclone/rclone.conf" | paste -sd'|')"
check "gdrive login: rclone.conf is mode 600" 600 "$(stat -c %a "$VH/.config/rclone/rclone.conf")"
check "gdrive login: the secret is on no command line and in no output" 0 "$(cat "$T/vlog" "$T/vout" | grep -c "$SECRET")"
check "gdrive login: Bitwarden read for the first drive only (ID, then secret)" 2 "$(grep -c '^bw list' "$T/vlog")"
check "gdrive login: says which account to sign in as" "1|1" \
    "$(grep -c 'Sign in as you@example.com' "$T/vout")|$(grep -c 'Sign in as you@work.example.com' "$T/vout")"
check "gdrive login: reconnects each remote" "rclone config reconnect gdrive-home: --auto-confirm|rclone config reconnect gdrive-work: --auto-confirm" \
    "$(grep 'reconnect' "$T/vlog" | paste -sd'|')"
rm -rf "$VH/.config/rclone"
# shellcheck disable=SC2016
vrun eval 'export RCLONE_LSD_RC=0; gdrive_login home you@example.com; echo rc=$?'
check "gdrive login: a working remote needs no sign-in" "rc=0|0|no conf" \
    "$(grep '^rc=' "$T/vout")|$(grep -c reconnect "$T/vlog")|$([[ -e $VH/.config/rclone/rclone.conf ]] && echo conf || echo no conf)"

sleep 0.3 # the background Chrome stubs finish before the temp dir goes

# --- the first-login hooks: xfce4-terminal --hold keeps the window open, so
# the hook's last line says how to close it, on every exit.
for y in xubuntu-26.04.yaml xubuntu-26.04-vm.yaml; do
    check "autoinstall/$y: the hook says how to close its window, on exit" 1 \
        "$(grep -cE "^ +trap '.*echo \"Close this window \(×\) when you have read the summary.\"' EXIT$" "$HERE/../autoinstall/$y")"
done

echo "setup_unit: $PASS passed, $FAIL failed"
((FAIL == 0))
