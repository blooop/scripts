#!/bin/bash
# Checks the setup-menu contract and the scripts that take arguments.
# It installs nothing: the ZeroTier and gcloud checks run against stubs.
#
# Usage: test/headers.sh   (exits 0 when every check passes)
#
# Contract that setup.sh reads, in the first 10 lines of a script:
#   # setup: <description>   makes the script a menu item
#   # setup-default: on      pre-ticks it
#   # setup-stage: login     runs it in the attended login phase

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root" || exit 1

failures=0
pass() { echo "ok   $*"; }
fail() { echo "FAIL $*"; failures=$((failures + 1)); }

# --- Menu headers -----------------------------------------------------------
expected_menu=(
    install_antigravity.sh install_apt.sh install_bitwarden_extension.sh install_claude_desktop.sh install_cursor.sh
    install_discord.sh install_docker.sh install_dropbox.sh install_filemanagers.sh
    install_gemini.sh install_protonvpn.sh install_scrcpy.sh install_signal.sh
    install_slack.sh install_spotify.sh install_steam.sh install_termius.sh
    install_vscode.sh install_zed.sh install_zerotier.sh login_gcloud.sh
)
for f in "${expected_menu[@]}"; do
    grep -qE '^# setup: ' "$f" 2>/dev/null || fail "$f: expected in the menu, but has no '# setup: ' line"
done
for f in *.sh; do
    grep -qE '^# setup:' "$f" || continue
    [[ " ${expected_menu[*]} " == *" $f "* ]] || fail "$f: has a '# setup:' line but is not in the expected menu list"
done

expected_default_on=(install_apt.sh install_bitwarden_extension.sh install_docker.sh install_vscode.sh login_gcloud.sh)
expected_stage_login=(install_zerotier.sh login_gcloud.sh)
for f in *.sh; do
    for pair in "setup-default: on:${expected_default_on[*]}" "setup-stage: login:${expected_stage_login[*]}"; do
        header=${pair%:*}
        if [[ " ${pair##*:} " == *" $f "* ]]; then
            grep -qxF "# $header" "$f" || fail "$f: expected '# $header'"
        elif grep -qE "^# ${header%%:*}:" "$f"; then
            fail "$f: has a '# ${header%%:*}:' line but should not"
        fi
    done
done
pass "checked setup-default and setup-stage values"

for f in *.sh; do
    if bad=$(head -n 10 "$f" | grep -inE '^#[[:space:]]*setup([[:space:]]*-[[:space:]]*(default|stage))?[[:space:]]*(:|$|[[:space:]])' |
        grep -vE '^[0-9]+:# setup(-default|-stage)?: '); then
        fail "$f: malformed '# setup' header: $bad"
    fi
    for key in setup setup-default setup-stage; do
        n=$(grep -cE "^# $key:" "$f")
        [ "$n" -le 1 ] || fail "$f: $n '# $key:' lines"
    done
done

menu=0
for f in *.sh; do
    grep -qE '^# setup(-[a-z]+)?:' "$f" || continue
    if ! head -n 10 "$f" | grep -qE '^# setup: [^[:space:]]'; then
        fail "$f: '# setup' lines but no '# setup: <description>' in the first 10 lines"
        continue
    fi
    menu=$((menu + 1))
    if bad=$(grep -nE '^# setup(-[a-z]+)?:' "$f" | grep -vE '^([1-9]|10):'); then
        fail "$f: a '# setup' line after line 10: $bad"
    fi
    if bad=$(grep -E '^# setup(-[a-z]+)?:' "$f" | grep -vE '^# setup: .|^# setup-default: on$|^# setup-stage: login$'); then
        fail "$f: unknown header: $bad"
    fi
    [ -x "$f" ] || fail "$f: not executable"
    bash -n "$f" || fail "$f: bash -n"
done
if [ "$menu" -gt 0 ]; then pass "$menu menu scripts have valid headers"; else fail "no menu scripts found"; fi

# --- No reference to a deleted script ---------------------------------------
deleted=(
    install.sh chezmoi.sh setup_git_ssh.sh set_default_terminal.sh
    install_google_drive.sh install_gnome_online_accounts.sh
    install_devtools.sh install_neovim.sh install_rust.sh install_lazydocker.sh
    install_devpod.sh install_pixi.sh install_gcloud.sh install_uv.sh
)
for name in "${deleted[@]}"; do
    [ -e "$name" ] && fail "$name still exists"
    # A bare or ./ reference; a URL such as https://example.com/install.sh is fine.
    re="(^|[^[:alnum:]_./-]|(^|[^[:alnum:]_.-])\./)${name//./\\.}([^[:alnum:]_.-]|$)"
    if hits=$(find . -name .git -prune -o -type f ! -path ./test/headers.sh -print0 |
        xargs -0 grep -nE "$re" 2>/dev/null); then
        fail "reference to deleted $name: $hits"
    fi
done
pass "checked references to ${#deleted[@]} deleted scripts"

# --- Stubs ------------------------------------------------------------------
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
stubs="$tmp/bin"
mkdir -p "$stubs"
log="$tmp/calls.log"
# stub CMD [RC]: CMD logs its arguments and exits RC (default 0).
stub() {
    printf '#!/bin/bash\necho "%s $*" >> "%s"\nexit %s\n' "$1" "$log" "${2:-0}" > "$stubs/$1"
    chmod +x "$stubs/$1"
}
# Every command that would change the machine is a stub.
for cmd in zerotier-cli systemctl dpkg apt-get; do
    stub "$cmd"
done
cp "$stubs/zerotier-cli" "$tmp/zerotier-cli"
# dpkg_state STATE [RC]: dpkg-query prints STATE as the package state and exits RC.
dpkg_state() {
    printf '#!/bin/bash\necho "dpkg-query $*" >> "%s"\nprintf %%s "%s"\nexit %s\n' \
        "$log" "$1" "${2:-0}" > "$stubs/dpkg-query"
    chmod +x "$stubs/dpkg-query"
}
dpkg_state installed
# fetch_stub CMD: CMD logs its arguments. For the ZeroTier installer URL it
# prints a script that puts the zerotier-cli stub on PATH.
fetch_stub() {
    printf '#!/bin/bash\necho "%s $*" >> "%s"\n' "$1" "$log" > "$stubs/$1"
    # shellcheck disable=SC2016  # ${!#} expands in the stub, not here.
    printf '[ "${!#}" = https://install.zerotier.com ] && echo "cp %s %s"\nexit 0\n' \
        "$tmp/zerotier-cli" "$stubs/zerotier-cli" >> "$stubs/$1"
    chmod +x "$stubs/$1"
}
fetch_stub curl
fetch_stub wget
# The only real commands on PATH, so that a removed stub is absent.
sys="$tmp/sys"
mkdir -p "$sys"
for cmd in bash basename chmod cp mktemp rm; do
    ln -s "$(command -v "$cmd")" "$sys/$cmd"
done
# sudo logs its arguments, then runs its command, after it exports any
# leading VAR=value words.
printf '#!/bin/bash\necho "sudo $*" >> "%s"\n' "$log" > "$stubs/sudo"
cat >> "$stubs/sudo" <<'EOF_SUDO'
while [[ $# -gt 0 && $1 =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
    export "$1"
    shift
done
"$@"
EOF_SUDO
chmod +x "$stubs/sudo"

# run_zt ARGS...: run install_zerotier.sh against the stubs, with a new log.
run_zt() {
    : > "$log"
    PATH="$stubs:$sys" ./install_zerotier.sh "$@" > "$tmp/out" 2>&1
}

# --- install_zerotier.sh ----------------------------------------------------
good1=0123456789abcdef
good2=FEDCBA9876543210
if run_zt; then fail "zerotier: no argument exits 0"
elif ! grep -q Usage "$tmp/out"; then fail "zerotier: no argument prints no usage"
elif [ -s "$log" ]; then fail "zerotier: no argument still ran: $(cat "$log")"
else pass "zerotier: no argument fails with usage"; fi

for bad in 0123 0123456789abcde 0123456789abcdeg 0123456789abcdef0 "" "0123456789abcde f"; do
    run_zt "$good1" "$bad"
    rc=$?
    if [ "$rc" -ne 2 ]; then fail "zerotier: bad ID '$bad' exits $rc, not 2"
    elif ! grep -qxF "Not a ZeroTier network ID: '$bad'" "$tmp/out"; then
        fail "zerotier: bad ID '$bad' does not say why: $(cat "$tmp/out")"
    elif [ -s "$log" ]; then fail "zerotier: bad ID '$bad' still ran: $(cat "$log")"
    else pass "zerotier: rejects bad ID '$bad' before any change"; fi
done

if ! run_zt "$good1" "$good2"; then
    fail "zerotier: two good IDs exit non-zero: $(cat "$tmp/out")"
else
    want=(
        "zerotier-cli join $good1"
        "zerotier-cli set $good1 allowDNS=1"
        "zerotier-cli join ${good2,,}"
        "zerotier-cli set ${good2,,} allowDNS=1"
        "systemctl enable --now zerotier-systemd-manager.timer"
        "sudo zerotier-cli join $good1"
        "sudo zerotier-cli set $good1 allowDNS=1"
        "sudo zerotier-cli join ${good2,,}"
        "sudo zerotier-cli set ${good2,,} allowDNS=1"
        "sudo systemctl enable --now zerotier-systemd-manager.timer"
    )
    ok=1
    for w in "${want[@]}"; do
        grep -qxF "$w" "$log" || { fail "zerotier: missing call '$w'"; ok=0; }
    done
    [ "$ok" -eq 1 ] && pass "zerotier: joins each ID, sets allowDNS=1, enables the DNS bridge"
fi

# The manager package state decides the .deb install. 'dpkg -s' exits 0 for
# a removed package that left its config files, so dpkg-query gives the state.
manager_deb='apt-get install -y /.*/zerotier-systemd-manager_0\.4\.0_linux_amd64\.deb'
for state in absent config-files installed; do
    case $state in
        absent) stub dpkg 1; dpkg_state "" 1 ;;
        *) stub dpkg 0; dpkg_state "$state" 0 ;;
    esac
    if ! run_zt "$good1"; then
        fail "zerotier: manager $state: exits non-zero: $(cat "$tmp/out")"
    elif [ "$state" = installed ] && grep -qxE "$manager_deb" "$log"; then
        fail "zerotier: manager installed: still installs the .deb: $(cat "$log")"
    elif [ "$state" != installed ] && ! grep -qxE "$manager_deb" "$log"; then
        fail "zerotier: manager $state: no apt-get install of the .deb: $(cat "$log")"
    else
        pass "zerotier: manager $state: installs the .deb only when not installed"
    fi
done
stub dpkg
dpkg_state installed

# No zerotier-cli: the script runs the ZeroTier installer, with curl or wget.
for fetch in "curl -fsSL" "wget -qO-"; do
    fetcher=${fetch%% *}
    rm "$stubs/zerotier-cli"
    [ "$fetcher" = wget ] && rm "$stubs/curl"
    if ! run_zt "$good1"; then
        fail "zerotier: install with $fetcher exits non-zero: $(cat "$tmp/out")"
    elif ! grep -qxF "$fetch https://install.zerotier.com" "$log"; then
        fail "zerotier: no installer fetch with $fetcher: $(cat "$log")"
    elif ! grep -qxF "zerotier-cli join $good1" "$log"; then
        fail "zerotier: no join after the install: $(cat "$log")"
    else
        pass "zerotier: installs ZeroTier with $fetcher when zerotier-cli is absent"
    fi
    cp "$tmp/zerotier-cli" "$stubs/zerotier-cli"
    fetch_stub curl
done

# --- install_antigravity.sh -------------------------------------------------
for cmd in mkdir gpg tee apt; do
    stub "$cmd"
done
keyring=/etc/apt/keyrings/antigravity-repo-key.gpg
# run_ag: run install_antigravity.sh against the stubs, with a new log.
run_ag() {
    : > "$log"
    PATH="$stubs:$sys" ./install_antigravity.sh > "$tmp/out" 2>&1
}

stub curl 22
if run_ag; then fail "antigravity: a failed key fetch exits 0"
elif grep -q '^gpg ' "$log"; then fail "antigravity: a failed key fetch still runs gpg: $(cat "$log")"
elif grep -q '^apt ' "$log"; then fail "antigravity: a failed key fetch still runs apt: $(cat "$log")"
else pass "antigravity: a failed key fetch stops before gpg writes the keyring"; fi
fetch_stub curl

if ! run_ag; then fail "antigravity: exits non-zero: $(cat "$tmp/out")"
elif ! grep -qxE "gpg --dearmor --yes -o $keyring /.+" "$log"; then
    fail "antigravity: no gpg --dearmor of the fetched key: $(cat "$log")"
elif ! grep -qxF "apt install -y antigravity" "$log"; then
    fail "antigravity: no apt install: $(cat "$log")"
else pass "antigravity: dearmors the fetched key and installs"; fi

# --- login_gcloud.sh --------------------------------------------------------
home="$tmp/home"
mkdir -p "$home"
# login_gcloud.sh uses only bash builtins, so its PATH is an empty dir: no
# gcloud or pixi that the machine has installed can be reached.
nobin="$tmp/nobin"
mkdir -p "$nobin"
if HOME="$home" PATH="$nobin" ./login_gcloud.sh > "$tmp/out" 2>&1; then
    fail "gcloud: exits 0 with no gcloud"
elif ! grep -q 'gcloud not found' "$tmp/out"; then
    fail "gcloud: unclear failure: $(cat "$tmp/out")"
else
    pass "gcloud: fails clearly with no gcloud"
fi

# Before the dotfiles exist there is no gcloud, but pixi can run it.
pixi_stub='#!/bin/bash
echo "pixi $*"'
want_pixi="pixi exec --spec google-cloud-sdk gcloud auth login --update-adc"
pixibin="$tmp/pixibin"
mkdir -p "$pixibin"
printf '%s\n' "$pixi_stub" > "$pixibin/pixi"
chmod +x "$pixibin/pixi"
if out=$(HOME="$home" PATH="$pixibin" ./login_gcloud.sh 2>&1) && [ "$out" = "$want_pixi" ]; then
    pass "gcloud: no gcloud, pixi on PATH: runs gcloud with pixi exec"
else
    fail "gcloud: no gcloud, pixi on PATH: got '$out'"
fi

pixihome="$tmp/pixihome"
mkdir -p "$pixihome/.pixi/bin"
printf '%s\n' "$pixi_stub" > "$pixihome/.pixi/bin/pixi"
chmod +x "$pixihome/.pixi/bin/pixi"
if out=$(HOME="$pixihome" PATH="$nobin" ./login_gcloud.sh 2>&1) && [ "$out" = "$want_pixi" ]; then
    pass "gcloud: no gcloud, ~/.pixi/bin/pixi: runs gcloud with pixi exec"
else
    fail "gcloud: no gcloud, ~/.pixi/bin/pixi: got '$out'"
fi

mkdir -p "$home/.pixi/bin"
printf '#!/bin/bash\necho "gcloud $*"\n' > "$home/.pixi/bin/gcloud"
chmod +x "$home/.pixi/bin/gcloud"
if out=$(HOME="$home" PATH="$nobin" ./login_gcloud.sh 2>&1) &&
    [ "$out" = "gcloud auth login --update-adc" ]; then
    pass "gcloud: finds ~/.pixi/bin/gcloud and runs auth login --update-adc"
else
    fail "gcloud: got '$out'"
fi

if out=$(HOME="$home" PATH="$nobin" ./login_gcloud.sh --no-launch-browser 2>&1) &&
    [ "$out" = "gcloud auth login --update-adc --no-launch-browser" ]; then
    pass "gcloud: passes extra arguments to auth login"
else
    fail "gcloud: extra arguments: got '$out'"
fi

if out=$(HOME="$home" PATH="$nobin" ./login_gcloud.sh you@example.com 2>&1) &&
    [ "$out" = "gcloud auth login --update-adc you@example.com" ]; then
    pass "gcloud: an account argument goes to auth login"
else
    fail "gcloud: account argument: got '$out'"
fi

want_docker="gcloud auth login --update-adc you@example.com
Docker gets its credentials from gcloud for: a.example.dev,b.example.dev
gcloud auth configure-docker a.example.dev,b.example.dev --quiet"
if out=$(HOME="$home" PATH="$nobin" DOCKER_REGISTRIES=a.example.dev,b.example.dev ./login_gcloud.sh you@example.com 2>/dev/null) &&
    [ "$out" = "$want_docker" ]; then
    pass "gcloud: DOCKER_REGISTRIES makes docker use gcloud for those hosts"
else
    fail "gcloud: DOCKER_REGISTRIES: got '$out'"
fi

echo
if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "all checks passed"
