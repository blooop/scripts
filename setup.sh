#!/usr/bin/env bash
# setup.sh: take a fresh Xubuntu 26.04 install to a working machine.
#
#   setup.sh        full run: questions first, then logins, dotfiles and apps
#   setup.sh apps   show the menu only, and run the ticked items that have not
#                   yet installed ok
#
# All questions come in the first minutes. After the logins the run needs no input.
#
# Menu items: every script in this directory with `# setup: <description>` in its
# first 10 lines. `# setup-default: on` ticks it by default. `# setup-stage: login`
# marks a script that needs the user and a browser; it runs in the login phase.
# The menu also has one built-in item, "gdrive": Google Drive mounts with rclone,
# one per Google account, at ~/gdrive-<label>. The login stage asks which ones.
#
# Environment:
#   SETUP_UNATTENDED=1    take the saved or default answers, ask nothing, and skip
#                         the Chrome sign-in, Bitwarden and every login
#   SETUP_SUMMARY_FILE    also write one line per step here: <ok|fail|skip> <core|optional> <name>
#   SETUP_PROFILE         chezmoi profile; beats the saved choice, and is the default
#                         answer when asked (default: the saved choice, else personal)
#   SETUP_DOTFILES_REPO   dotfiles repo to clone (default: https://github.com/blooop/dotfiles)
#   SETUP_DOTFILES_REF    dotfiles branch to use (default: the repo's default branch)
#                         An existing clone of another repo moves aside to
#                         <dir>.replaced-<time>; a clone with local work stays, with a warning.
#   GDRIVE_CLIENT_ID / GDRIVE_CLIENT_SECRET   Google OAuth client for the Drive login
#   SETUP_SIGNIN_AGAIN=1  sign in to every Google account again, also the ones
#                         in ~/.local/state/setup/google-signed-in
#
# Bitwarden: the login phase unlocks the Bitwarden CLI first, so that the vault
# can feed the other logins. Every item is optional; with no item, setup.sh asks
# or uses the browser as before. README.md gives the item names and formats.
#
# Files: answers and the items that installed ok in ~/.config/setup/choices, log in ~/.local/state/setup/<date>.log.
#
# First-login hook (autoinstall/README.md): a full run that exits 0 turns it off,
# as the hook itself does, so a run started by hand stops it too.

# $TTY is a terminal, so reading and writing it in one command is fine.
# shellcheck disable=SC2094

SETUP_DIR=${SETUP_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
CHOICES_FILE=${CHOICES_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/setup/choices}
STATE_DIR=${STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/setup}
TTY=${SETUP_TTY:-/dev/tty}
UNATTENDED=${SETUP_UNATTENDED:-0}
DOTFILES_URL=${SETUP_DOTFILES_REPO:-https://github.com/blooop/dotfiles}
DOTFILES_REF=${SETUP_DOTFILES_REF:-}
DOTFILES_SSH_URL=git@github.com:blooop/dotfiles.git
CHEZMOI_SRC=$HOME/.local/share/chezmoi
BW_DRIVE_ITEM="rclone gdrive oauth"
BW_ZT_ITEM="zerotier networks"
BW_ACCOUNTS_ITEM="setup accounts"
BW_GH_ITEM="github token"
# This menu item runs before the login phase, so that Chrome has the extension
# when the Google sign-in opens it.
BW_EXT_ITEM=install_bitwarden_extension.sh
PROFILES=(personal shared)
export PATH="$HOME/.pixi/bin:$PATH"

declare -a ITEMS=() STEPS=() RUN_ITEMS=() ZT_IDS=() ZT_LABELS=() GOOGLE_ACCOUNTS=() GCLOUD_ACCOUNTS=() DOCKER_REGISTRIES=()
# GDRIVES: the "<label> <email>" drives in the accounts note. GDRIVE_PICK: the
# labels to log in to and mount in this run.
declare -a GDRIVES=() GDRIVE_PICK=()
declare -A DESC=() DEF=() STAGE=() TICK=() CH=()
PROFILE="" SUDO_PID="" GITHUB_OK=0 CHOSEN=0 DOTFILES_KEPT=0

# Tools that the dotfiles pixi manifest provides. Before the dotfiles exist,
# `pixi exec` runs them from a cache, so nothing installs them a second way.
gh() { pixi exec gh "$@"; }
rclone() { pixi exec rclone "$@"; }
bw() { pixi exec --spec bitwarden-cli bw "$@"; }

say() { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
ontty() { "$@" <"$TTY" >"$TTY" 2>&1; }
attended() { [[ $UNATTENDED != 1 ]]; }

# --- steps and summary --------------------------------------------------------

# step <ok|fail|skip> <core|optional> <name...>
step() {
    STEPS+=("$1 $2 ${*:3}")
    printf '[%s] %s %s\n' "$1" "$2" "${*:3}"
}

# The step that runs now, as "<kind> <name>", for on_interrupt.
CUR_STEP=""

# Ctrl+C stops the whole run: it marks the step that runs as interrupted, and
# the EXIT trap prints the summary. Without this, bash goes on with the next step.
on_interrupt() {
    trap - INT
    [[ -n $CUR_STEP ]] && step fail "${CUR_STEP%% *}" "${CUR_STEP#* } (interrupted)"
    CUR_STEP=""
    warn "Ctrl+C: the run stops here."
    exit 130
}

trap_interrupt() { trap on_interrupt INT; }

# run_step <core|optional> <name> <command...>: run it, record ok or fail.
# A core step that fails ends the run. A step that exits 130 (Ctrl+C in a
# child that catches it) ends the run too.
run_step() {
    local kind=$1 name=$2 rc=0
    shift 2
    say "$name"
    CUR_STEP="$kind $name"
    "$@" || rc=$?
    CUR_STEP=""
    if ((rc == 130)); then
        step fail "$kind" "$name (interrupted)"
        warn "Ctrl+C: the run stops here."
        exit 130
    fi
    if ((rc == 0)); then
        step ok "$kind" "$name"
    else
        step fail "$kind" "$name"
        if [[ $kind == core ]]; then
            warn "core step '$name' failed; the run stops here. Log: $LOG"
            exit 1
        fi
        return 1
    fi
}

# The first-login hook that autoinstall/ writes. SETUP_AUTOSTART_FILE is for tests.
AUTOSTART_FILE=${SETUP_AUTOSTART_FILE:-/etc/xdg/autostart/setup.desktop}

# hook_off: turn the first-login hook off, in the same two steps as the hook:
# hide it for this user, then remove the system file if sudo needs no password.
# A machine with no hook gets nothing.
hook_off() {
    local user=${XDG_CONFIG_HOME:-$HOME/.config}/autostart/setup.desktop
    [[ -f $AUTOSTART_FILE ]] || return 0
    mkdir -p "${user%/*}" && printf '[Desktop Entry]\nHidden=true\n' >"$user"
    if sudo -n rm -f "$AUTOSTART_FILE" 2>/dev/null; then
        echo "The first-login setup window does not open again."
    else
        echo "The first-login setup window does not open again for $USER."
        echo "To remove it for new users too: sudo rm $AUTOSTART_FILE"
    fi
}

finish() {
    local rc=$? line status mark text="" failed=0 int_trap
    # A Ctrl+C would cut the summary short: ignore it until the summary is out.
    int_trap=$(trap -p INT)
    trap '' INT
    ((CHOSEN)) && record_done
    for line in "${STEPS[@]}"; do
        [[ $line == "fail core "* ]] && failed=1
    done
    ((failed && rc == 0)) && rc=1
    # A full run that exits 0 turns the hook off, so it does not run setup
    # again at the next login. This is the hook's own rule, for a run started by hand.
    [[ ${MODE:-} == full ]] && ((rc == 0 && CHOSEN)) && hook_off
    [[ -n $SUDO_PID ]] && kill "$SUDO_PID" 2>/dev/null
    if [[ -n ${SETUP_SUMMARY_FILE:-} ]]; then
        printf '%s\n' "${STEPS[@]}" >"$SETUP_SUMMARY_FILE"
    fi
    printf '\nSummary (log: %s)\n' "${LOG:-none}"
    for line in "${STEPS[@]}"; do
        status=${line%% *}
        case $status in ok) mark="✅" ;; skip) mark="⬜ skipped:" ;; *) mark="⬜ FAILED:" ;; esac
        printf '  %s %s\n' "$mark" "${line#* * }"
        [[ $status == fail ]] && text+="failed: ${line#* * }"$'\n'
    done
    # The docker group counts only from the next login. `id -nG` with no user
    # gives the groups of this process, not the ones in /etc/group.
    if has_step "ok optional install_docker.sh" && ! in_list docker "$(id -nG 2>/dev/null)"; then
        printf '\nLog out and in again to use docker without sudo.\n'
    fi
    eval "${int_trap:-trap - INT}"
    if command -v notify-send >/dev/null 2>&1; then
        notify-send "Setup finished (exit $rc)" "${text:-All steps ok or skipped.}" 2>/dev/null || true
    fi
    exit "$rc"
}

# --- choices file: key=value lines -------------------------------------------

load_choices() {
    local key val
    CH=()
    [[ -f $CHOICES_FILE ]] || return 0
    while IFS='=' read -r key val; do
        [[ $key =~ ^[a-z_]+$ ]] && CH[$key]=$val
    done <"$CHOICES_FILE"
}

save_choices() {
    local key
    mkdir -p "$(dirname "$CHOICES_FILE")"
    for key in $(printf '%s\n' "${!CH[@]}" | sort); do
        printf '%s=%s\n' "$key" "${CH[$key]}"
    done >"$CHOICES_FILE"
}

# An item's last step: every other item ends with its own name. gdrive is ok
# when the drive choice is ok and each drive in it mounted; no drive is ok too.
# finish runs it in the EXIT trap, where a bare `return` gives the status from
# before the trap, so each return here names its status.
item_ok() {
    local label
    if [[ $1 != gdrive ]]; then
        has_step "ok optional $1" && return 0
        return 1
    fi
    has_step "ok optional gdrive-drives" || return 1
    for label in "${GDRIVE_PICK[@]}"; do
        has_step "ok optional gdrive-mount-$label" || return 1
    done
    return 0
}

item_failed() {
    local s
    for s in "${STEPS[@]}"; do
        [[ $s == "fail optional $1" || $s == "fail optional $1 "* ]] && return 0
        [[ $1 == gdrive && $s == "fail optional gdrive-"* ]] && return 0
    done
    return 1
}

# done= lists the ticked items that installed ok, in this run or an earlier one,
# and did not fail in this run. An item that is unticked or failed leaves the
# list, so the next run runs it again.
record_done() {
    local item done=""
    for item in "${ITEMS[@]}"; do
        [[ -n ${TICK[$item]:-} ]] || continue
        if item_ok "$item" || { in_list "$item" "${CH[done]:-}" && ! item_failed "$item"; }; then
            done+=" $item"
        fi
    done
    CH[done]=${done# }
    save_choices
}

has_step() {
    local s
    for s in "${STEPS[@]}"; do [[ $s == "$1" ]] && return 0; done
    return 1
}

# in_list <word> <space-separated list>
in_list() { [[ " $2 " == *" $1 "* ]]; }

# --- menu ---------------------------------------------------------------------

parse_headers() {
    local f name line desc def stage
    ITEMS=() DESC=() DEF=() STAGE=()
    for f in "$SETUP_DIR"/*.sh; do
        name=${f##*/}
        # setup.sh is this file; Chrome is its own step, not a menu item.
        [[ $name == setup.sh || $name == install_chrome.sh ]] && continue
        desc="" def=off stage=""
        while IFS= read -r line; do
            line=${line%$'\r'}
            if [[ $line =~ ^#\ setup:\ *(.*[^ ])\ *$ ]]; then
                desc=${BASH_REMATCH[1]}
            elif [[ $line =~ ^#\ setup-default:\ *(.*[^ ])\ *$ ]]; then
                case ${BASH_REMATCH[1]} in
                    on) def=on ;;
                    off) ;;
                    *) warn "$name: unknown setup-default '${BASH_REMATCH[1]}', using off" ;;
                esac
            elif [[ $line =~ ^#\ setup-stage:\ *(.*[^ ])\ *$ ]]; then
                case ${BASH_REMATCH[1]} in
                    login) stage=login ;;
                    *) warn "$name: unknown setup-stage '${BASH_REMATCH[1]}', using the app stage" ;;
                esac
            fi
        done < <(head -n 10 "$f")
        [[ -n $desc ]] || continue
        ITEMS+=("$name")
        DESC[$name]=$desc DEF[$name]=$def STAGE[$name]=$stage
    done
    ITEMS+=(gdrive)
    DESC[gdrive]="Google Drive mount (rclone)" DEF[gdrive]=off STAGE[gdrive]=login
}

# The saved answer wins; an item that is new since the last run takes its header default.
item_default() {
    if in_list "$1" "${CH[on]:-}"; then
        echo on
    elif in_list "$1" "${CH[off]:-}"; then
        echo off
    else
        echo "${DEF[$1]}"
    fi
}

# Fill TICK from the menu (or from the defaults when unattended) and save the answers.
# Attended: a confirm screen lists the ticked items, so an Enter pressed too
# soon does not start the run. Back shows the checklist again with the same ticks.
choose_items() {
    local item args picked list on="" off=""
    local -A cur=()
    TICK=()
    # A later run starts from the saved answers; say where they are.
    if [[ -n ${CH[on]+x}${CH[off]+x} ]]; then
        if [[ ${MODE:-full} == apps ]]; then
            echo "Saved choices: $CHOICES_FILE."
        else
            echo "Saved choices: $CHOICES_FILE. To change the items, run: setup.sh apps"
        fi
    fi
    if attended; then
        for item in "${ITEMS[@]}"; do cur[$item]=$(item_default "$item"); done
        while :; do
            args=()
            for item in "${ITEMS[@]}"; do args+=("$item" "${DESC[$item]}" "${cur[$item]}"); done
            picked=$(whiptail --title "Laptop setup" --separate-output --checklist \
                "Choose what to install (Space ticks, Enter confirms):" 24 78 15 \
                "${args[@]}" 2>&1 >"$TTY") || return 1
            list=""
            for item in "${ITEMS[@]}"; do
                if in_list "$item" "${picked//$'\n'/ }"; then
                    cur[$item]=on
                    list+="  $item: ${DESC[$item]}"$'\n'
                else
                    cur[$item]=off
                fi
            done
            ontty whiptail --title "Laptop setup" --yes-button Yes --no-button Back --scrolltext \
                --yesno "Start with these?"$'\n\n'"${list:-  (nothing ticked)}" 24 78 && break
        done
        for item in "${ITEMS[@]}"; do [[ ${cur[$item]} == on ]] && TICK[$item]=1; done
    else
        for item in "${ITEMS[@]}"; do
            [[ $(item_default "$item") == on ]] && TICK[$item]=1
        done
    fi
    for item in "${ITEMS[@]}"; do
        if [[ -n ${TICK[$item]:-} ]]; then on+=" $item"; else off+=" $item"; fi
    done
    CH[on]=${on# } CH[off]=${off# }
}

# plan_items <full|apps> <done list>: the items this run works on: all ticked
# ones, or (apps mode) the ticked ones that are not done.
plan_items() {
    local mode=$1 done=$2 item
    RUN_ITEMS=()
    for item in "${ITEMS[@]}"; do
        [[ -n ${TICK[$item]:-} ]] || continue
        [[ $mode == apps ]] && in_list "$item" "$done" && continue
        RUN_ITEMS+=("$item")
    done
}

planned() { in_list "$1" "${RUN_ITEMS[*]}"; }

choose_profile() {
    local def=${SETUP_PROFILE:-${CH[profile]:-personal}} args=() p ok=0
    for p in "${PROFILES[@]}"; do [[ $p == "$def" ]] && ok=1; done
    if ((!ok)) && [[ -z ${SETUP_PROFILE:-} ]] && attended; then
        def=personal
    elif ((!ok)); then
        echo "Unknown profile '$def'; choose one of: ${PROFILES[*]}" >&2
        return 1
    fi
    if attended; then
        for p in "${PROFILES[@]}"; do
            args+=("$p" "" "$([[ $p == "$def" ]] && echo on || echo off)")
        done
        PROFILE=$(whiptail --title "Dotfiles profile" --radiolist \
            "chezmoi profile for this machine:" 12 60 4 "${args[@]}" 2>&1 >"$TTY") || return 1
    else
        PROFILE=$def
    fi
    CH[profile]=$PROFILE
    echo "profile: $PROFILE"
}

HOSTS_FILE=${HOSTS_FILE:-/etc/hosts}

# The awk program for set_hostname: set the 127.0.1.1 line to `name`. The
# first such line is replaced, later ones are dropped, and a missing line is
# added. Every other line stays as it is.
# shellcheck disable=SC2016 # an awk program, not shell
HOSTS_AWK='
/^127\.0\.1\.1[ \t]/ { if (!done) print "127.0.1.1\t" name; done = 1; next }
{ print }
END { if (!done) print "127.0.1.1\t" name }'

# set_hostname <name>: hostnamectl does not touch /etc/hosts, and sudo warns
# "unable to resolve host" when the hostname has no line there. So one sudo
# call (it still resolves the old name) sets both. The file is rewritten in
# place, so its owner and mode stay.
set_hostname() {
    sudo bash -c '
        set -e
        hostnamectl set-hostname "$1"
        t=$(mktemp)
        trap "rm -f \"\$t\"" EXIT
        awk -v name="$1" "$3" "$2" >"$t"
        cat "$t" >"$2"
    ' set_hostname "$1" "$HOSTS_FILE" "$HOSTS_AWK"
}

check_hostname() {
    local cur new
    cur=$(hostname)
    if attended; then
        new=$(whiptail --title "Hostname" --inputbox \
            "The installer set this hostname. Change it or press Enter:" 10 60 "$cur" 2>&1 >"$TTY") || return 1
        if [[ -n $new && $new != "$cur" ]]; then
            [[ $new =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || { warn "bad hostname: $new"; return 1; }
            set_hostname "$new" || return 1
        fi
    fi
    echo "hostname: $(hostname)"
}

# --- core installs ------------------------------------------------------------

# `sudo -v` asks for a password unless EVERY sudoers rule for the user is
# NOPASSWD (sudo's verifypw=all). A NOPASSWD rule for a user who is also in
# group sudo still asks. So try a command with no password first, and never
# ask when unattended: a question there waits for ever.
sudo_keepalive() {
    if ! sudo -n true 2>/dev/null; then
        if ! attended; then
            warn "an unattended run needs sudo with no password"
            return 1
        fi
        sudo -v || return 1
    fi
    (while kill -0 "$$" 2>/dev/null; do
        sudo -n -v 2>/dev/null
        sleep 50
    done) >/dev/null 2>&1 &
    SUDO_PID=$!
}

install_prereqs() {
    # git and curl: the one-liner installs git, but not every route runs it, and
    # many install scripts use curl. python3: bw_field parses bw's JSON with it,
    # and a minimal Ubuntu image has none.
    # On a new machine, unattended-upgrades often holds the apt lock in the first
    # minutes after boot: wait for it, and say why the step is slow.
    echo "apt waits up to 10 minutes if background updates hold the lock."
    sudo apt-get -o DPkg::Lock::Timeout=600 update &&
        sudo apt-get -o DPkg::Lock::Timeout=600 install -y git curl python3
}

install_pixi() {
    [[ -x $HOME/.pixi/bin/pixi ]] && return 0
    wget -qO- https://pixi.sh/install.sh | bash
}

install_chrome() {
    if ! command -v google-chrome >/dev/null; then
        local tmp rc=0
        tmp=$(mktemp -d)
        (cd "$tmp" && bash "$SETUP_DIR/install_chrome.sh") || rc=$?
        rm -rf "$tmp"
        # An install_chrome.sh that uses `dpkg -i` leaves dependencies out; apt fixes that here.
        sudo apt-get -o DPkg::Lock::Timeout=600 install -f -y
        if ! command -v google-chrome >/dev/null; then
            ((rc)) && return "$rc"
            return 1
        fi
    fi
    return 0
}

# --- logins -------------------------------------------------------------------

chrome_open() {
    google-chrome --new-window "$1" >/dev/null 2>&1 &
    disown
}

# google_add_url <email>: the Google page that adds one more account to the
# browser, with the email filled in. With no Google session yet, Google sends
# it on to the normal sign-in page, and the email stays filled in.
google_add_url() {
    local e=$1
    e=${e//%/%25} e=${e//+/%2B} e=${e//&/%26} e=${e//#/%23}
    printf 'https://accounts.google.com/AddSession?Email=%s&continue=https%%3A%%2F%%2Fmyaccount.google.com%%2F\n' "$e"
}

# bw_extension_prompt: when the Bitwarden extension installed on this run or
# an earlier one, open Chrome and wait while the user logs in to it. A Google
# sign-in before that gets Chrome's own "No passkeys available" dialog, not the extension.
bw_extension_prompt() {
    has_step "ok optional $BW_EXT_ITEM" || [[ -f ${CHROME_POLICY_DIR:-/etc/opt/chrome/policies/managed}/bitwarden.json ]] ||
        return 0
    chrome_open about:blank
    echo "Log in to the Bitwarden extension before you sign in to Google:"
    echo "  1. Click the Bitwarden icon in the Chrome toolbar (or in the puzzle-piece menu)."
    echo "     The icon can take a minute to appear after the first Chrome start."
    echo "  2. Log in. 'Log in with device' saves typing the master password."
    read -rp "Press Enter when the extension is logged in. " _ <"$TTY"
    echo
}

# With google lines in the Bitwarden note, sign in to each account in turn, in
# one Chrome profile. With none, one sign-in as before. An account that the
# user confirmed with a plain Enter goes in $STATE_DIR/google-signed-in (the email only), and a
# later run skips it. SETUP_SIGNIN_AGAIN=1 signs in to every account again.
chrome_signin() {
    local email answer file=$STATE_DIR/google-signed-in todo=() skipped=()
    if ((${#GOOGLE_ACCOUNTS[@]})); then
        for email in "${GOOGLE_ACCOUNTS[@]}"; do
            if [[ ${SETUP_SIGNIN_AGAIN:-0} != 1 ]] && grep -qxF -- "$email" "$file" 2>/dev/null; then
                skipped+=("$email")
            else
                todo+=("$email")
            fi
        done
        ((${#skipped[@]})) && echo "Already signed in: ${skipped[*]} (SETUP_SIGNIN_AGAIN=1 signs in again)."
        ((${#todo[@]})) && bw_extension_prompt
        for email in "${todo[@]}"; do
            echo "Sign in to $email (with the Bitwarden passkey if the extension is installed, otherwise with the password)."
            chrome_open "$(google_add_url "$email")"
            answer=""
            read -rp "Press Enter when you are signed in to $email (or type s and Enter to skip it). " answer <"$TTY" ||
                continue
            if [[ -n $answer ]]; then
                echo "Skipped $email; the next run asks again."
            elif ! grep -qxF -- "$email" "$file" 2>/dev/null; then
                mkdir -p "$STATE_DIR" && printf '%s\n' "$email" >>"$file"
            fi
        done
        if ((${#todo[@]})); then
            echo "To turn on Chrome Sync, click the profile icon (top right) and choose an account."
            echo "For the first account, Google can ask once more to verify that it is you when"
            echo "Chrome turns on sync. That is expected."
        fi
    else
        bw_extension_prompt
        chrome_open https://accounts.google.com/
        echo "Sign in to Chrome in the window that opened (profile icon, top right)."
        read -rp "Press Enter when you are signed in. " _ <"$TTY"
    fi
    # The logins below open a browser: send them to the signed-in Chrome.
    xdg-settings set default-web-browser google-chrome.desktop 2>/dev/null || true
    export BROWSER=google-chrome
}

# Unlock Bitwarden once and export BW_SESSION. A new machine logs in first
# (email, master password, OTP). The session goes through env only.
bw_unlock() {
    if [[ -n ${BW_SESSION:-} ]] && bw unlock --check >/dev/null 2>&1; then
        return 0
    fi
    if bw status 2>/dev/null | grep -q '"status":"unauthenticated"'; then
        echo "Log in to Bitwarden:"
        BW_SESSION=$(bw login --raw <"$TTY" 2>"$TTY")
    else
        echo "Unlock Bitwarden:"
        BW_SESSION=$(bw unlock --raw <"$TTY" 2>"$TTY")
    fi
    [[ -n $BW_SESSION ]] || return 1
    export BW_SESSION
    bw sync >/dev/null
}

# bw_field <name> <type> <username|password|notes>: print one field of the one
# item whose name is exactly <name> and whose type is <type> (1 login, 2 secure
# note). `bw get item` also matches loose text in other items, so it is not used.
# The value goes to stdout only, never to a command line.
# Exit status: 1 no such item, 2 more than one, 3 `bw list` failed (vault locked,
# or a network error) or gave no JSON list.
bw_field() {
    local items
    if ! items=$(bw list items --search "$1" 2>/dev/null); then
        echo "Bitwarden: could not list the items (vault locked, or a network error); setup.sh goes on without '$1'." >&2
        return 3
    fi
    printf '%s' "$items" | BW_NAME=$1 BW_TYPE=$2 BW_FIELD=$3 python3 -c '
import json, os, sys
name, kind, field = os.environ["BW_NAME"], int(os.environ["BW_TYPE"]), os.environ["BW_FIELD"]
try:
    items = json.load(sys.stdin)
except ValueError:
    items = None
if not isinstance(items, list):
    print(f"Bitwarden: could not list the items (vault locked, or a network error); setup.sh goes on without {name!r}.", file=sys.stderr)
    sys.exit(3)
hits = [i for i in items if i.get("name") == name and i.get("type") == kind]
if not hits:
    print(f"Bitwarden: no item named {name!r} of type {kind}; setup.sh goes on without it.", file=sys.stderr)
    sys.exit(1)
if len(hits) > 1:
    print(f"Bitwarden: {len(hits)} items named {name!r} of type {kind}; setup.sh goes on without them.", file=sys.stderr)
    sys.exit(2)
item = hits[0]
value = item.get("notes") if field == "notes" else (item.get("login") or {}).get(field)
sys.stdout.write(value or "")
'
}

# setup accounts: one Bitwarden secure note, one "<kind> <email>" per line.
# kind google: a Google account to sign in to in Chrome. kind gcloud: an
# account for login_gcloud.sh. kind docker-registry: a registry host that
# Docker gets its credentials for from gcloud. kind gdrive takes two words,
# "gdrive <label> <email>": a Drive to mount at ~/gdrive-<label>. Blank lines
# and lines that start with # are skipped. A bad line, or a second gdrive line
# with the same label, gets a warning with its line number only.
EMAIL_RE='^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
GDRIVE_LABEL_RE='^[a-z0-9][a-z0-9-]{0,30}$'
accounts_parse_note() {
    local line kind a b rest n=0 labels=" "
    while IFS= read -r line || [[ -n $line ]]; do
        n=$((n + 1))
        line=${line%$'\r'}
        kind="" a="" b="" rest=""
        read -r kind a b rest <<<"$line"
        [[ -z $kind || $kind == \#* ]] && continue
        if [[ $kind =~ ^(google|gcloud)$ && $a =~ $EMAIL_RE && -z $b ]] ||
            [[ $kind == docker-registry && $a =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}$ && -z $b ]]; then
            printf '%s %s\n' "$kind" "$a"
        elif [[ $kind == gdrive && $a =~ $GDRIVE_LABEL_RE && $b =~ $EMAIL_RE && -z $rest ]] && ! in_list "$a" "$labels"; then
            labels+="$a "
            printf '%s %s %s\n' "$kind" "$a" "$b"
        else
            warn "Bitwarden note '$BW_ACCOUNTS_ITEM', line $n is not '<google|gcloud> <email>', 'docker-registry <host>' or 'gdrive <new label> <email>'; skipped."
        fi
    done
    return 0
}

# Fill GOOGLE_ACCOUNTS, GCLOUD_ACCOUNTS, DOCKER_REGISTRIES and GDRIVES from the
# note. No note: all stay empty.
load_accounts() {
    local note kind email
    GOOGLE_ACCOUNTS=() GCLOUD_ACCOUNTS=() DOCKER_REGISTRIES=() GDRIVES=()
    [[ -n ${BW_SESSION:-} ]] || return 0
    note=$(bw_field "$BW_ACCOUNTS_ITEM" 2 notes) || return 0
    while read -r kind email; do
        case $kind in
            google) GOOGLE_ACCOUNTS+=("$email") ;;
            gcloud) GCLOUD_ACCOUNTS+=("$email") ;;
            docker-registry) DOCKER_REGISTRIES+=("$email") ;;
            gdrive) GDRIVES+=("$email") ;; # "<label> <email>"
        esac
    done < <(accounts_parse_note <<<"$note")
}

# ssh -T git@github.com exits 1 even when the key works (GitHub gives no shell),
# so test its output, not its status: in a pipe under pipefail, the 1 would win.
github_ssh_ok() {
    local out
    out=$(ssh -o BatchMode=yes -T git@github.com 2>&1)
    [[ $out == *"successfully authenticated"* ]]
}

github_known_hosts() {
    ssh-keygen -F github.com >/dev/null 2>&1 && return 0
    mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
    # Host keys from the GitHub API over HTTPS, not from a first SSH connection.
    gh api meta --jq '.ssh_keys[]' | sed 's/^/github.com /' >>"$HOME/.ssh/known_hosts"
}

# github_token_login: log in to gh with the token in the Bitwarden login item
# "github token" (its password). The token goes to gh on stdin only. It fails
# when there is no item or gh refuses the token; github_login then uses the
# browser.
github_token_login() {
    local token
    [[ -n ${BW_SESSION:-} ]] || return 1
    token=$(bw_field "$BW_GH_ITEM" 1 password) || return 1
    [[ -n $token ]] || { warn "Bitwarden item '$BW_GH_ITEM' has no password; using the browser."; return 1; }
    echo "Logging in to GitHub with the token from Bitwarden item '$BW_GH_ITEM'."
    if ! printf '%s\n' "$token" | gh auth login --hostname github.com --git-protocol ssh --with-token; then
        warn "gh refused the token in '$BW_GH_ITEM'; using the browser."
        return 1
    fi
    # The login worked: a failed setup-git must not start a second, browser login.
    gh auth setup-git --hostname github.com || warn "gh auth setup-git failed; git over HTTPS will ask for a login."
    return 0
}

GH_KEYS_URL=https://github.com/settings/keys

# github_sso_prompt <title>: a new key reaches the repos of an organisation that
# enforces SAML SSO only after the user authorises it there. GitHub has no API
# for that step, so open the keys page and wait.
github_sso_prompt() {
    echo "New SSH key '$1' is on GitHub. If an organisation uses SAML SSO, authorise the key for it:"
    echo "  on $GH_KEYS_URL, click 'Configure SSO' next to the key, then 'Authorize' next to each organisation."
    attended || return 0
    command -v google-chrome >/dev/null && chrome_open "$GH_KEYS_URL"
    read -rp "Press Enter when that is done (or now, if no organisation uses SSO). " _ <"$TTY"
}

# gh logs in with the token from Bitwarden, or else in the browser. This script
# makes the key, so that its title is <hostname>-<date>, and uploads it.
github_login() {
    local key=$HOME/.ssh/id_ed25519 title
    title="$(hostname)-$(date +%F)"
    mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
    [[ -f $key ]] || ssh-keygen -q -t ed25519 -N "" -C "$title" -f "$key" || return 1
    if ! gh auth status --hostname github.com >/dev/null 2>&1 && ! github_token_login; then
        ontty gh auth login --hostname github.com --git-protocol ssh --web \
            --skip-ssh-key --scopes admin:public_key || return 1
    fi
    github_known_hosts || return 1
    if ! github_ssh_ok; then
        # A token without the admin:public_key scope cannot add the key; the
        # refresh then makes a browser login that has the scope.
        if gh ssh-key add "$key.pub" --title "$title" ||
            { ontty gh auth refresh --hostname github.com --scopes admin:public_key &&
                gh ssh-key add "$key.pub" --title "$title"; }; then
            github_sso_prompt "$title"
        fi
    fi
    github_ssh_ok && GITHUB_OK=1
}

# Google Drive: one rclone remote "gdrive-<label>" per Google account, all
# with the user's own OAuth client (rclone's shared client is rate-limited).
# The client comes from GDRIVE_CLIENT_ID and GDRIVE_CLIENT_SECRET, then
# Bitwarden, then a prompt, once per run. The secret never goes on a command line.
GD_ID="" GD_SECRET=""
gdrive_client() {
    [[ -n $GD_ID && -n $GD_SECRET ]] && return 0
    GD_ID=${GDRIVE_CLIENT_ID:-} GD_SECRET=${GDRIVE_CLIENT_SECRET:-}
    if [[ -z $GD_ID && -n ${BW_SESSION:-} ]] && GD_ID=$(bw_field "$BW_DRIVE_ITEM" 1 username); then
        echo "Reading the OAuth client from Bitwarden item '$BW_DRIVE_ITEM'."
        GD_SECRET=$(bw_field "$BW_DRIVE_ITEM" 1 password) || GD_SECRET=""
    fi
    [[ -n $GD_ID ]] || read -rp "Google OAuth client ID: " GD_ID <"$TTY"
    [[ -n $GD_SECRET ]] || { read -rsp "Google OAuth client secret (hidden): " GD_SECRET <"$TTY" && echo; }
    [[ -n $GD_ID && -n $GD_SECRET ]]
}

# gdrive_login <label> [email]: make the remote gdrive-<label> work. A remote
# that lists its root is left as it is. A remote with no client secret, or any
# remote when GDRIVE_CLIENT_ID is set, gets a new section first.
gdrive_login() {
    local label=$1 email=${2:-} remote=gdrive-$1 conf
    if rclone lsd "$remote:" --max-depth 1 >/dev/null 2>&1; then
        echo "rclone remote $remote: works. No sign-in needed."
        return 0
    fi
    if [[ -n ${GDRIVE_CLIENT_ID:-} ]] || ! rclone config show "$remote" 2>/dev/null | grep -q '^client_secret = .'; then
        gdrive_client || return 1
        rclone config delete "$remote" >/dev/null 2>&1
        conf=$(rclone config file | tail -n 1)
        mkdir -p "$(dirname "$conf")"
        printf '\n[%s]\ntype = drive\nscope = drive\nclient_id = %s\nclient_secret = %s\n' \
            "$remote" "$GD_ID" "$GD_SECRET" >>"$conf"
        chmod 600 "$conf"
    fi
    if [[ -n $email ]]; then
        echo "Sign in as $email in the browser, for the drive '$label'."
    else
        echo "Sign in in the browser with the Google account for the drive '$label'."
    fi
    echo "If Google says the app is not verified, click Advanced, then Go to the app."
    ontty rclone config reconnect "$remote:" --auto-confirm
}

# The saved Drive answer (choices key "gdrive"): the ticked labels. No key or
# an empty value means "not asked yet", so every drive is ticked. ZT_NONE means
# the user ticked none; it cannot be a label, as GDRIVE_LABEL_RE allows no parentheses.
#
# gdrive_choose: fill GDRIVE_PICK from the drives in the accounts note and a
# checklist. With no gdrive line in the note, ask for one label.
gdrive_choose() {
    local line label args=() picked saved=${CH[gdrive]:-} def=personal
    GDRIVE_PICK=()
    command -v fusermount3 >/dev/null ||
        { warn "fusermount3 is missing, so the mount cannot work: sudo apt install fuse3"; return 1; }
    if ((${#GDRIVES[@]})); then
        for line in "${GDRIVES[@]}"; do
            label=${line%% *}
            if [[ -z $saved ]] || in_list "$label" "$saved"; then
                args+=("$label" "${line#* }" on)
            else
                args+=("$label" "${line#* }" off)
            fi
        done
        picked=$(whiptail --title "Google Drive" --separate-output --checklist \
            "Drives to mount at ~/gdrive-<label> (Space ticks, Enter confirms):" 16 70 8 "${args[@]}" 2>&1 >"$TTY") || return 1
        for line in "${GDRIVES[@]}"; do
            label=${line%% *}
            in_list "$label" "${picked//$'\n'/ }" && GDRIVE_PICK+=("$label")
        done
        CH[gdrive]=${GDRIVE_PICK[*]:-$ZT_NONE}
    else
        [[ ${saved%% *} =~ $GDRIVE_LABEL_RE ]] && def=${saved%% *}
        label=$(whiptail --title "Google Drive" --inputbox \
            "No 'gdrive <label> <email>' line in Bitwarden note '$BW_ACCOUNTS_ITEM'."$'\n\n'"Label for the drive (mounts at ~/gdrive-<label>):" \
            12 70 "$def" 2>&1 >"$TTY") || return 1
        [[ $label =~ $GDRIVE_LABEL_RE ]] || { warn "not a drive label (a-z, 0-9 and -, up to 31)"; return 1; }
        GDRIVE_PICK=("$label")
        CH[gdrive]=$label
    fi
    ((${#GDRIVE_PICK[@]})) || echo "No Google Drive ticked; nothing to mount."
}

# gdrive_email <label>: the email of the drive in the note, or nothing.
gdrive_email() {
    local line
    for line in "${GDRIVES[@]}"; do
        [[ ${line%% *} == "$1" ]] && { printf '%s\n' "${line#* }"; return 0; }
    done
}

# One step to choose, then one login step per drive: a drive that fails (for
# example a Workspace admin blocks the app) does not stop the others.
gdrive_logins() {
    local label
    run_step optional gdrive-drives gdrive_choose || return 0
    for label in "${GDRIVE_PICK[@]}"; do
        run_step optional "gdrive-login-$label" gdrive_login "$label" "$(gdrive_email "$label")"
    done
    return 0
}

# gdrive_mounts: start the mount of each drive that logged in, at every login.
gdrive_mounts() {
    local label
    if ! has_step "ok optional gdrive-drives"; then
        step skip optional "gdrive-mount (no Drive login)"
        return 0
    fi
    systemctl --user daemon-reload || true
    for label in "${GDRIVE_PICK[@]}"; do
        if has_step "ok optional gdrive-login-$label"; then
            run_step optional "gdrive-mount-$label" gdrive_mount "$label"
        else
            step skip optional "gdrive-mount-$label (no Drive login)"
        fi
    done
    return 0
}

# ZeroTier networks: one Bitwarden secure note, one "<label> <16-hex-id>" per line.
zt_parse_note() {
    local label id rest
    while read -r label id rest; do
        [[ $label =~ ^[A-Za-z0-9._-]+$ && $id =~ ^[0-9a-fA-F]{16}$ && -z $rest ]] &&
            printf '%s %s\n' "$label" "${id,,}"
    done
    return 0
}

# The saved ZeroTier answer (choices key "zerotier"): no key or an empty value
# means "not asked yet", so every network is ticked. ZT_NONE means the user
# ticked none. It cannot be a label: zt_parse_note allows no parentheses.
ZT_NONE="(none)"

# Fill ZT_IDS (and ZT_LABELS) from the note and a checklist, or ask for one ID.
# Ticking no network is a valid answer: it returns 0 with ZT_IDS empty.
zt_choose() {
    local note="" nets=() line label id args=() picked saved=${CH[zerotier]:-} why rc=1
    local format="Each line is '<label> <16-hex-id>', for example 'home 0123456789abcdef'."
    ZT_IDS=() ZT_LABELS=()
    if [[ -n ${BW_SESSION:-} ]]; then
        note=$(bw_field "$BW_ZT_ITEM" 2 notes) && rc=0 || rc=$?
    fi
    case $rc in
    0) why="Bitwarden note '$BW_ZT_ITEM' has no valid line. $format" ;;
    2) why="2 Bitwarden notes named '$BW_ZT_ITEM'; keep one. $format" ;;
    3) why="Could not read the Bitwarden vault (locked, or a network error). Note '$BW_ZT_ITEM': $format" ;;
    *) why="No Bitwarden note '$BW_ZT_ITEM'. $format" ;;
    esac
    mapfile -t nets < <(zt_parse_note <<<"$note")
    if ((${#nets[@]})); then
        for line in "${nets[@]}"; do
            label=${line% *}
            # No saved answer yet: tick every network.
            if [[ -z $saved ]] || in_list "$label" "$saved"; then
                args+=("$label" "" on)
            else
                args+=("$label" "" off)
            fi
        done
        picked=$(whiptail --title ZeroTier --separate-output --checklist \
            "Networks to join (Space ticks, Enter confirms):" 16 60 8 "${args[@]}" 2>&1 >"$TTY") || return 1
        for line in "${nets[@]}"; do
            label=${line% *} id=${line#* }
            in_list "$label" "${picked//$'\n'/ }" && ZT_LABELS+=("$label") && ZT_IDS+=("$id")
        done
        CH[zerotier]=${ZT_LABELS[*]:-$ZT_NONE}
    else
        id=$(whiptail --title ZeroTier --inputbox \
            "$why"$'\n\n'"ZeroTier network ID (16 hex digits):" \
            12 70 2>&1 >"$TTY") || return 1
        [[ $id =~ ^[0-9a-fA-F]{16}$ ]] || { warn "not a network ID"; return 1; }
        ZT_IDS=("${id,,}")
    fi
}

zt_join() {
    zt_choose || return 1
    if ((!${#ZT_IDS[@]})); then
        echo "No ZeroTier network ticked; nothing to install."
        return 0
    fi
    run_script install_zerotier.sh "${ZT_IDS[@]}" || return 1
    echo "Approve this machine in ZeroTier Central: https://my.zerotier.com/"
    sudo zerotier-cli info 2>/dev/null || true
}

# A login-stage script that runs as it is. gdrive is built in, and
# install_zerotier.sh needs its network IDs (zt_join), so neither counts.
login_script() {
    [[ ${STAGE[$1]} == login && $1 != gdrive && $1 != install_zerotier.sh ]]
}

# gcloud_login: run login_gcloud.sh once for each gcloud account in the
# Bitwarden note, or once with no account when the note has none.
gcloud_login() {
    local email rc=0
    if ((!${#GCLOUD_ACCOUNTS[@]})); then
        run_script login_gcloud.sh || rc=1
    else
        for email in "${GCLOUD_ACCOUNTS[@]}"; do
            run_script login_gcloud.sh "$email" || rc=1
        done
    fi
    gcloud_docker || rc=1
    return "$rc"
}

# gcloud_docker: make Docker get its credentials for each docker-registry host
# in the note from gcloud (credHelpers in ~/.docker/config.json). A gcloud
# login alone does not let docker pull from those registries.
gcloud_docker() {
    local hosts
    ((${#DOCKER_REGISTRIES[@]})) || return 0
    hosts=$(IFS=,; echo "${DOCKER_REGISTRIES[*]}")
    echo "Docker gets its credentials from gcloud for: $hosts"
    PATH="$HOME/.pixi/bin:$PATH" gcloud auth configure-docker "$hosts" --quiet
}

login_phase() {
    local item
    if ! attended; then
        step skip optional "chrome-signin (unattended)"
        step skip core "github-login (unattended)"
        planned gdrive && step skip optional "gdrive-login (unattended)"
        planned install_zerotier.sh && step skip optional "install_zerotier.sh (unattended: no network ID)"
        for item in "${RUN_ITEMS[@]}"; do
            login_script "$item" && step skip optional "$item (unattended)"
        done
        return 0
    fi
    # Bitwarden first: the vault feeds the logins below.
    if [[ $MODE == full ]] || planned gdrive || planned install_zerotier.sh || planned login_gcloud.sh; then
        run_step optional bitwarden bw_unlock && load_accounts
    fi
    if [[ $MODE == full ]]; then
        command -v google-chrome >/dev/null && run_step optional chrome-signin chrome_signin
        run_step core github-login github_login
    else
        github_ssh_ok && GITHUB_OK=1
    fi
    planned gdrive && gdrive_logins
    planned install_zerotier.sh && run_step optional install_zerotier.sh zt_join
    for item in "${RUN_ITEMS[@]}"; do
        login_script "$item" || continue
        if [[ $item == login_gcloud.sh ]]; then
            run_step optional "$item" gcloud_login
        else
            run_step optional "$item" run_script "$item"
        fi
    done
    return 0
}

# --- dotfiles, apps, remote ---------------------------------------------------

# same_repo <url> <url>: true when both name one repo. A GitHub repo over
# HTTPS (with or without .git) and over SSH counts as one.
same_repo() {
    local a b
    a=$(repo_key "$1") b=$(repo_key "$2")
    [[ $a == "$b" ]]
}

repo_key() {
    local u=${1%/}
    if [[ $u =~ ^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+)/([^/]+)$ ]]; then
        u="github:${BASH_REMATCH[2]}/${BASH_REMATCH[3]%.git}"
        u=${u,,}
    fi
    printf '%s\n' "$u"
}

# clone_has_local_work <dir>: true when the clone has changes or commits that
# exist only in it: uncommitted or untracked files, stashes, or commits on no
# remote-tracking branch (a detached HEAD included).
clone_has_local_work() {
    [[ -n $(git -C "$1" status --porcelain 2>/dev/null) ]] && return 0
    [[ -n $(git -C "$1" stash list 2>/dev/null) ]] && return 0
    [[ -n $(git -C "$1" log --oneline HEAD --branches --not --remotes 2>/dev/null) ]] && return 0
    return 1
}

# dotfiles_source: make $CHEZMOI_SRC a clone of the requested repo, when that
# is safe. A clone of another repo moves aside to <dir>.replaced-<time> and
# a new clone takes its place, so nothing is deleted. A clone with local work
# stays where it is and is used as it is, with a warning.
dotfiles_source() {
    local url=$1 have aside
    have=$(git -C "$CHEZMOI_SRC" config --get remote.origin.url 2>/dev/null) || have=""
    same_repo "$have" "$url" && return 0
    if clone_has_local_work "$CHEZMOI_SRC"; then
        DOTFILES_KEPT=1
        warn "the dotfiles clone $CHEZMOI_SRC comes from '${have:-no origin}', not the requested '$url'."
        warn "It has local changes or commits that are not on its remote, so setup.sh keeps it and uses it as it is."
        warn "To use '$url': push or remove that work, then run setup.sh again."
        return 0
    fi
    warn "the dotfiles clone comes from '${have:-no origin}'; the requested source is '$url'."
    dotfiles_replace "$url" clone
}

# dotfiles_replace <url> <what>: move $CHEZMOI_SRC aside to
# <dir>.replaced-<time> and clone <url> in its place. When the clone fails,
# the old <what> moves back.
dotfiles_replace() {
    local url=$1 what=$2 aside
    aside=$CHEZMOI_SRC.replaced-$(date +%Y%m%d-%H%M%S)
    warn "setup.sh moves the old $what to $aside and clones '$url'."
    mv "$CHEZMOI_SRC" "$aside" || return 1
    GIT_TERMINAL_PROMPT=0 git clone ${DOTFILES_REF:+--branch "$DOTFILES_REF"} "$url" "$CHEZMOI_SRC" && return 0
    warn "could not clone '$url'; setup.sh moves the old $what back to $CHEZMOI_SRC."
    rm -rf "$CHEZMOI_SRC"
    mv "$aside" "$CHEZMOI_SRC"
    return 1
}

# Without a GitHub login, the dotfiles' SSH-only chezmoi externals cannot
# clone. The dotfiles must treat them as non-fatal; BatchMode makes an SSH
# host-key or password question fail at once, so it cannot hang the run.
dotfiles() {
    local url=$DOTFILES_URL
    # The dotfiles installer pulls and applies this clone, so it stays a real
    # git checkout. A chosen repo or branch is cloned over HTTPS, as given.
    # Only a chosen repo replaces an existing clone of another repo.
    if [[ -n ${SETUP_DOTFILES_REPO:-} && -d $CHEZMOI_SRC/.git ]]; then
        dotfiles_source "$url" || return 1
    fi
    if [[ ! -d $CHEZMOI_SRC/.git ]]; then
        ((GITHUB_OK)) && [[ -z ${SETUP_DOTFILES_REPO:-}$DOTFILES_REF ]] && url=$DOTFILES_SSH_URL
        if [[ -e $CHEZMOI_SRC || -L $CHEZMOI_SRC ]]; then
            warn "$CHEZMOI_SRC is there but is not a git clone."
            dotfiles_replace "$url" folder || return 1
        else
            GIT_TERMINAL_PROMPT=0 git clone ${DOTFILES_REF:+--branch "$DOTFILES_REF"} "$url" "$CHEZMOI_SRC" ||
                return 1
        fi
    elif [[ -n $DOTFILES_REF && $DOTFILES_KEPT == 0 ]]; then
        GIT_TERMINAL_PROMPT=0 git -C "$CHEZMOI_SRC" fetch origin "$DOTFILES_REF" || return 1
        # A checkout never drops work: git refuses when a local change is in the way.
        if ! git -C "$CHEZMOI_SRC" checkout "$DOTFILES_REF"; then
            warn "could not check out '$DOTFILES_REF' in $CHEZMOI_SRC (local changes in the way); setup.sh uses the branch that is checked out."
        fi
    fi
    (cd "$HOME" && GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes" \
        CHEZMOI_PROFILE="$PROFILE" bash "$CHEZMOI_SRC/install.sh")
}

# gdrive_mount <label>: the dotfiles ship the template unit rclone-gdrive@.service.
gdrive_mount() {
    systemctl --user enable --now "rclone-gdrive@$1.service"
}

# run_script <name> [args...]: run a menu script from a scratch directory.
run_script() {
    local name=$1 tmp rc=0
    shift
    tmp=$(mktemp -d)
    (cd "$tmp" && bash "$SETUP_DIR/$name" "$@") || rc=$?
    rm -rf "$tmp"
    return "$rc"
}

app_phase() {
    local item
    for item in "${RUN_ITEMS[@]}"; do
        [[ ${STAGE[$item]} == login || $item == install_zerotier.sh || $item == "$BW_EXT_ITEM" ]] && continue
        run_step optional "$item" run_script "$item"
    done
}

# github_ssh_url <dir>: print the SSH form of an https://github.com origin.
# It reads the stored URL, not `remote get-url`, which applies insteadOf.
github_ssh_url() {
    local url
    url=$(git -C "$1" config --get remote.origin.url) || return 1
    [[ $url =~ ^https://github\.com/([^/]+)/([^/]+)$ ]] || return 1
    printf 'git@github.com:%s/%s.git\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]%.git}"
}

switch_remotes() {
    local url
    if ((!GITHUB_OK)); then
        step skip optional "remote-ssh (no GitHub login)"
        return 0
    fi
    if [[ ! -d $SETUP_DIR/.git ]]; then
        step skip optional "remote-ssh (no .git in $SETUP_DIR)"
    elif url=$(github_ssh_url "$SETUP_DIR"); then
        run_step optional remote-ssh git -C "$SETUP_DIR" remote set-url origin "$url"
    fi
    if [[ -d $CHEZMOI_SRC/.git ]] && url=$(github_ssh_url "$CHEZMOI_SRC"); then
        run_step optional dotfiles-remote-ssh git -C "$CHEZMOI_SRC" remote set-url origin "$url"
    fi
}

# --- main ---------------------------------------------------------------------

main() {
    MODE=full
    case ${1:-} in
    "") ;;
    apps) MODE=apps ;;
    *)
        echo "usage: setup.sh [apps]" >&2
        exit 2
        ;;
    esac
    set -uo pipefail
    mkdir -p "$STATE_DIR"
    LOG=$STATE_DIR/$(date +%F).log
    # tee ignores Ctrl+C, so that it is still there to log the summary.
    exec > >(trap '' INT; exec tee -a "$LOG") 2>&1
    trap finish EXIT
    trap_interrupt
    echo "setup.sh $MODE started $(date -Is) (unattended=$UNATTENDED)"

    run_step core sudo sudo_keepalive
    load_choices
    if [[ $MODE == full ]]; then
        run_step core profile choose_profile
        run_step core hostname check_hostname
    fi
    parse_headers
    run_step core menu choose_items
    plan_items "$MODE" "${CH[done]:-}"
    CHOSEN=1
    save_choices

    if [[ $MODE == full ]]; then
        run_step core prerequisites install_prereqs
        run_step core pixi install_pixi
        run_step optional chrome install_chrome
    fi
    planned "$BW_EXT_ITEM" && run_step optional "$BW_EXT_ITEM" run_script "$BW_EXT_ITEM"
    login_phase
    save_choices # the ZeroTier and Drive answers

    if [[ $MODE == full ]]; then
        run_step core dotfiles dotfiles
        ((GITHUB_OK)) || step skip optional "dotfiles-externals (no GitHub login)"
    fi
    planned gdrive && gdrive_mounts
    app_phase
    [[ $MODE == full ]] && switch_remotes
    return 0
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
