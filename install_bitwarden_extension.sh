#!/bin/bash
# setup: Bitwarden extension in Chrome (managed policy)
# setup-default: on

# Writes a managed Chrome policy that installs the Bitwarden extension from the
# Chrome Web Store at the next Chrome start. setup.sh runs this item after the
# Chrome step and before the login phase opens Chrome. Untick it on a machine
# that does not use the extension.
#
# "normal_installed" lets the user turn the extension off in chrome://extensions,
# but Chrome does not remove it while the policy file is there. ("force_installed"
# would lock it on.) The policy applies to every Chrome profile. Unticking this
# item later does not delete the file. To remove the extension, delete the file:
#   sudo rm /etc/opt/chrome/policies/managed/bitwarden.json
#
# CHROME_POLICY_DIR overrides the policy folder (for tests). Safe to re-run.

set -euo pipefail

dir=${CHROME_POLICY_DIR:-/etc/opt/chrome/policies/managed}
file=$dir/bitwarden.json
# The Bitwarden extension in the Chrome Web Store.
id=nngceckbapebfimnlniiiahkandclblb
json=$(printf '{\n  "ExtensionSettings": {\n    "%s": {\n      "installation_mode": "normal_installed",\n      "update_url": "https://clients2.google.com/service/update2/crx"\n    }\n  }\n}' "$id")

if [[ -f $file && $(cat "$file") == "$json" ]]; then
    echo "$file is already there, skipping..."
    exit 0
fi
echo "Writing $file: Chrome installs the Bitwarden extension at its next start."
sudo mkdir -p "$dir"
printf '%s\n' "$json" | sudo tee "$file" >/dev/null
sudo chmod 644 "$file"
