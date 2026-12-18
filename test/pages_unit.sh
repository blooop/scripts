#!/usr/bin/env bash
# test/pages_unit.sh — checks that pages/check.sh stops a site that holds the
# test-VM autoinstall file, an extra file, or an autoinstall file that asks no
# question. It needs pages/setup (from the setup.sh change) to build the site.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FAILS=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; FAILS=$((FAILS + 1)); }

# rejects <label> <site>: pages/check.sh exits non-zero on the site.
rejects() {
    if "$REPO/pages/check.sh" "$2" >/dev/null 2>&1; then fail "check passed $1"; else pass "check rejects $1"; fi
}

# rejects_with <label> <site> <regex>: pages/check.sh exits non-zero on the
# site, and its stderr matches the regex.
rejects_with() {
    local err
    if err=$("$REPO/pages/check.sh" "$2" 2>&1 >/dev/null); then
        fail "check passed $1"
    elif grep -qE "$3" <<<"$err"; then
        pass "check rejects $1"
    else
        fail "check rejected $1 without '$3': $err"
    fi
}

good=$TMP/good
if "$REPO/pages/build.sh" "$good" >/dev/null; then
    pass "build.sh builds a site that passes the check"
else
    fail "build.sh failed"
    exit 1
fi
if [[ $(cd "$good" && find . -mindepth 1 | sort | tr '\n' ' ') == "./ai ./setup " ]]; then
    pass "the site holds only ai and setup"
else
    fail "the site holds: $(cd "$good" && find . -mindepth 1)"
fi

# new_site <name>: a copy of the good site, at $TMP/<name>.
new_site() { cp -a "$good" "$TMP/$1"; echo "$TMP/$1"; }

if out=$("$REPO/pages/check.sh" "$good/" 2>&1); then
    pass "check accepts the good site given as SITEDIR/"
else
    fail "check rejected the good site given as SITEDIR/: $out"
fi

s=$(new_site vm-extra); cp "$REPO/autoinstall/xubuntu-26.04-vm.yaml" "$s/vm.yaml"
rejects "the VM file under another name" "$s"

s=$(new_site vm-as-ai); cp "$REPO/autoinstall/xubuntu-26.04-vm.yaml" "$s/ai"
rejects_with "the VM file served as ai" "$s" 'ai is the test-VM autoinstall file'

s=$(new_site vm-text); grep -v 'setup-vm\|TEST VM ONLY' "$REPO/autoinstall/xubuntu-26.04-vm.yaml" > "$s/ai"
rejects "an ai that holds VM text (NOPASSWD, SETUP_UNATTENDED)" "$s"

s=$(new_site nopasswd); echo '# NOPASSWD' >> "$s/ai"
rejects_with "a good ai plus a NOPASSWD line" "$s" 'ai holds test-VM text: NOPASSWD'

s=$(new_site unattended); echo '# SETUP_UNATTENDED=1' >> "$s/ai"
rejects_with "a good ai plus a SETUP_UNATTENDED line" "$s" 'ai holds test-VM text: SETUP_UNATTENDED'

s=$(new_site autologin); echo '# autologin-user: me' >> "$s/ai"
rejects_with "a good ai plus an autologin-user line" "$s" 'ai holds test-VM text: autologin-user'

s=$(new_site extra); echo hi > "$s/index.html"
rejects "a file not in the allow-list" "$s"

s=$(new_site space-name); echo hi > "$s/ai setup"
rejects "a file named 'ai setup'" "$s"

s=$(new_site fifo); mkfifo "$s/x"
rejects "a FIFO" "$s"

s=$(new_site subdir); mkdir -p "$s/autoinstall"; cp "$good/ai" "$s/autoinstall/x.yaml"
rejects "a sub-directory" "$s"

s=$(new_site no-setup); rm "$s/setup"
rejects "a site with no setup" "$s"

s=$(new_site no-storage); sed -i '/^    - storage$/d' "$s/ai"
rejects "an ai that does not ask about the disk" "$s"

s=$(new_site dup-sections); echo '  interactive-sections: []' >> "$s/ai"
rejects "an ai that sets interactive-sections a second time" "$s"

s=$(new_site dup-autoinstall); printf 'autoinstall:\n  version: 1\n' >> "$s/ai"
rejects "an ai with a second autoinstall block" "$s"

s=$(new_site flow-autoinstall); sed -i 's/^autoinstall:$/autoinstall: {version: 1}\nx:/' "$s/ai"
rejects_with "an ai whose autoinstall is a flow mapping" "$s" 'autoinstall: line holds inline content'

s=$(new_site moved-sections); sed -i 's/^autoinstall:$/autoinstall:\n  version: 1\nx:/' "$s/ai"
rejects_with "an ai whose interactive-sections sit under another top-level key" "$s" "does not keep 'storage' interactive"

s=$(new_site symlink); cp "$good/setup" "$TMP/outside"; ln -sf "$TMP/outside" "$s/setup"
rejects "a symlink out of the site" "$s"

mkdir -p "$TMP/notsite"; echo keep > "$TMP/notsite/keep"
if out=$("$REPO/pages/build.sh" "$TMP/notsite" 2>&1); then
    fail "build.sh built into a directory that holds other files"
elif [[ -f $TMP/notsite/keep ]] && grep -q 'not a previous build' <<<"$out"; then
    pass "build.sh refuses a directory that holds other files, and keeps them"
else
    fail "build.sh: keep=$([[ -f $TMP/notsite/keep ]] && echo yes || echo no): $out"
fi
if out=$("$REPO/pages/build.sh" "$good" 2>&1); then
    pass "build.sh builds again over a previous build"
else
    fail "build.sh refused a previous build: $out"
fi

# build.sh fails clearly when pages/setup is missing.
fake=$TMP/repo
mkdir -p "$fake/pages" "$fake/autoinstall"
cp "$REPO/pages/build.sh" "$REPO/pages/check.sh" "$fake/pages/"
cp "$REPO/autoinstall/xubuntu-26.04.yaml" "$fake/autoinstall/"
if out=$("$fake/pages/build.sh" "$TMP/fake-site" 2>&1); then
    fail "build.sh passed with no pages/setup"
elif grep -q 'missing: pages/setup' <<<"$out"; then
    pass "build.sh names pages/setup when it is missing"
else
    fail "build.sh failed with no clear message: $out"
fi

# The first-login hook in the interactive file tells "no network" from "the
# site gave an error". The hook text is cut from the YAML and run with stub
# wget and nm-online; stdin is empty, so the retry prompt ends the hook.
hook=$TMP/hook
awk '/cat > \$T\/usr\/local\/bin\/setup-first-login <</ {on = 1; next}
     on && /^      EOF$/ {exit}
     on {sub(/^      /, ""); print}' "$REPO/autoinstall/xubuntu-26.04.yaml" > "$hook"
mkdir -p "$TMP/hookbin" "$TMP/hookhome"
printf '#!/bin/sh\nexit 0\n' > "$TMP/hookbin/nm-online"
printf '#!/bin/sh\nexit 1\n' > "$TMP/hookbin/sudo"
cat > "$TMP/hookbin/wget" <<'EOF'
#!/bin/sh
# wget -qO <file> <url>: write $WGET_BODY to <file>, exit $WGET_RC.
printf '%s' "${WGET_BODY:-}" > "$2"
exit "${WGET_RC:-0}"
EOF
chmod +x "$TMP/hookbin/"*
# hook_case <label> <wget rc> <body> <regex>: the hook's output matches.
hook_case() {
    local out rc=0
    out=$(HOME=$TMP/hookhome PATH=$TMP/hookbin:$PATH WGET_RC=$2 WGET_BODY=$3 bash "$hook" </dev/null 2>&1) || rc=$?
    if grep -qE "$4" <<<"$out"; then pass "hook: $1"; else fail "hook: $1: no /$4/ in: $out"; fi
    if [[ $2 != 0 || -z $3 ]]; then
        if ((rc == 1)) && grep -q 'runs again at the next login' <<<"$out"; then
            pass "hook: $1: stops and keeps the retry at the next login"
        else
            fail "hook: $1: rc=$rc, want 1 with the next-login note: $out"
        fi
    fi
}
if [[ -s $hook ]]; then
    hook_case "no network" 4 "" '^No network\. Connect to the network'
    hook_case "site error" 8 "" 'network works, but the site gave an error'
    hook_case "empty page" 0 "" 'network works, but the site gave an error'
    hook_case "TLS failure" 5 "" 'secure connection failed'
    hook_case "other wget failure" 1 "" '^Check the network, then press Enter'
    out=$(HOME=$TMP/hookhome PATH=$TMP/hookbin:$PATH WGET_RC=8 bash "$hook" </dev/null 2>&1) || true
    if grep -q '^No network\|Connect to the network' <<<"$out"; then
        fail "hook: a site error says to connect to the network"
    else
        pass "hook: a site error does not say to connect to the network"
    fi
    hook_case "a download runs the setup" 0 'echo setup-ran; exit 3' '^setup-ran$'
    hook_case "a failed setup runs again at the next login" 0 'exit 3' 'Setup exited 3\. It runs again at the next login\.'
    mkdir -p "$TMP/okhome"
    out=$(HOME=$TMP/okhome USER=me PATH=$TMP/hookbin:$PATH WGET_RC=0 WGET_BODY='exit 0' bash "$hook" </dev/null 2>&1) || true
    if grep -qx 'Hidden=true' "$TMP/okhome/.config/autostart/setup.desktop" 2>/dev/null; then
        pass "hook: a setup that exits 0 hides the hook for this user"
    else
        fail "hook: a setup that exits 0 left no Hidden=true in ~/.config/autostart/setup.desktop: $out"
    fi
    if grep -q 'does not open again for me' <<<"$out"; then
        pass "hook: with no cached sudo, it says the window does not open again for this user"
    else
        fail "hook: with no cached sudo, no 'does not open again for me' in: $out"
    fi
else
    fail "hook: could not cut the first-login hook out of the YAML"
fi

((FAILS == 0)) || { echo "pages_unit.sh: $FAILS check(s) failed"; exit 1; }
echo "pages_unit.sh: all checks passed"
