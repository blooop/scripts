#!/usr/bin/env bash
# pages/build.sh OUTDIR — build the GitHub Pages site into OUTDIR, then check it.
#
# The site holds only the files in the allow-list below, at short paths:
#   /ai     autoinstall/xubuntu-26.04.yaml (interactive install for a laptop)
#   /setup  pages/setup (the one-liner: wget -qO- .../setup | bash)
#
# Never add autoinstall/xubuntu-26.04-vm.yaml. It wipes a disk with no question.
# pages/check.sh fails the build when the site holds it or any file not listed here.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# site path -> repo path
ALLOW=(
    "ai autoinstall/xubuntu-26.04.yaml"
    "setup pages/setup"
)

out=${1:?usage: pages/build.sh OUTDIR}
missing=()
for pair in "${ALLOW[@]}"; do
    src=${pair#* }
    [[ -f $REPO/$src ]] || missing+=("$src")
done
if ((${#missing[@]})); then
    echo "pages/build.sh: ERROR: missing: ${missing[*]}" >&2
    [[ " ${missing[*]} " == *" pages/setup "* ]] &&
        echo "pages/build.sh: pages/setup comes with the setup.sh change; merge that first." >&2
    exit 1
fi

if [[ -e $out || -L $out ]]; then
    [[ -d $out && ! -L $out ]] || { echo "pages/build.sh: ERROR: $out is not a directory" >&2; exit 1; }
    while IFS= read -r -d '' name; do
        [[ ($name == ai || $name == setup) && -f $out/$name && ! -L $out/$name ]] && continue
        echo "pages/build.sh: ERROR: $out is not a previous build (it holds $name); give a new OUTDIR" >&2
        exit 1
    done < <(find "$out" -mindepth 1 -printf '%P\0')
fi
rm -rf "$out"
mkdir -p "$out"
for pair in "${ALLOW[@]}"; do
    cp "$REPO/${pair#* }" "$out/${pair%% *}"
done
"$REPO/pages/check.sh" "$out"
