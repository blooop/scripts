#!/usr/bin/env bash
# pages/check.sh SITEDIR — fail when a built Pages site holds anything it must not.
#
# It passes only when all of these are true:
#   - SITEDIR holds exactly the files ai and setup, and nothing else.
#   - No entry is a symlink: the Pages upload follows links, so a link would
#     publish its target.
#   - No file is the test-VM autoinstall file, or holds text that marks it.
#   - ai keeps network, storage and identity interactive, so the installer still
#     asks before it writes the disk.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
VM_FILE=$REPO/autoinstall/xubuntu-26.04-vm.yaml
ALLOWED=(ai setup)
# Text that only the VM file holds: its header, hostname and hook, the
# password-less sudo and the unattended run.
VM_MARKERS='TEST VM ONLY|setup-vm|NOPASSWD|SETUP_UNATTENDED|autologin-user'

site=${1:?usage: pages/check.sh SITEDIR}
while [[ $site == */ && $site != / ]]; do site=${site%/}; done
[[ -d $site ]] || { echo "pages/check.sh: FAIL: no directory $site" >&2; exit 1; }
fails=0
bad() { echo "pages/check.sh: FAIL: $*" >&2; fails=$((fails + 1)); }
allowed() {
    local name
    for name in "${ALLOWED[@]}"; do [[ $1 == "$name" ]] && return 0; done
    return 1
}

while IFS= read -r -d '' f; do
    rel=${f#"$site"/}
    allowed "$rel" || bad "not in the allow-list: $rel"
    [[ -L $f ]] && { bad "$rel is a symlink"; continue; }
    [[ -f $f ]] || continue
    if [[ -f $VM_FILE ]] && cmp -s "$f" "$VM_FILE"; then
        bad "$rel is the test-VM autoinstall file"
    fi
    if grep -qaE "$VM_MARKERS" "$f"; then
        bad "$rel holds test-VM text: $(grep -aoE "$VM_MARKERS" "$f" | sort -u | tr '\n' ' ')"
    fi
done < <(find "$site" -mindepth 1 -print0)

for name in "${ALLOWED[@]}"; do
    [[ -f $site/$name ]] || bad "missing: $name"
done

if [[ -f $site/ai ]]; then
    # YAML keeps the last of two equal keys, and the awk below reads the first.
    n=$(grep -cE "^[\"']?autoinstall[\"']?[[:space:]]*:" "$site/ai" || true)
    ((n <= 1)) || bad "ai sets autoinstall $n times"
    n=$(grep -cE "^[[:space:]]*[\"']?interactive-sections[\"']?[[:space:]]*:" "$site/ai" || true)
    ((n <= 1)) || bad "ai sets interactive-sections $n times"
    grep -qE "^[\"']?autoinstall[\"']?[[:space:]]*:[[:space:]]*[^[:space:]#]" "$site/ai" &&
        bad "ai: the autoinstall: line holds inline content; autoinstall must be a block mapping"
    # The items of the interactive-sections list in the top-level autoinstall block.
    sections=$(awk '
        /^[^ \t#]/ { top = /^["\047]?autoinstall["\047]?[ \t]*:/; next }
        top && /^  interactive-sections:/ { on = 1; next }
        on && /^    - / { sub(/^    - */, ""); sub(/[ \t]+$/, ""); print; next }
        on { exit }' "$site/ai")
    for s in network storage identity; do
        grep -qx "$s" <<<"$sections" || bad "ai does not keep '$s' interactive"
    done
fi

if ((fails)); then
    echo "pages/check.sh: $fails problem(s) in $site" >&2
    exit 1
fi
echo "pages/check.sh: ok: $site holds only: ${ALLOWED[*]}"
