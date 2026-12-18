#!/bin/bash
# setup: Antigravity editor

# Installs Antigravity from its apt repository.

set -euo pipefail

keyring=/etc/apt/keyrings/antigravity-repo-key.gpg
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

curl -fsSL https://us-central1-apt.pkg.dev/doc/repo-signing-key.gpg -o "$tmp/key.gpg"
sudo mkdir -p /etc/apt/keyrings
sudo gpg --dearmor --yes -o "$keyring" "$tmp/key.gpg"
echo "deb [signed-by=$keyring] https://us-central1-apt.pkg.dev/projects/antigravity-auto-updater-dev/ antigravity-debian main" | \
  sudo tee /etc/apt/sources.list.d/antigravity.list > /dev/null

sudo apt update
sudo apt install -y antigravity
