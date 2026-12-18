#!/bin/bash
# Installs Google Chrome from Google's .deb. The package adds Google's apt
# source, so later updates come with 'apt upgrade'. setup.sh runs this as its
# own step, before the menu items and the browser logins, so it has no menu
# header.

set -euo pipefail

if command -v google-chrome-stable > /dev/null; then
    echo "Google Chrome is already installed, skipping..."
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading Google Chrome..."
wget -qO "$tmp/chrome.deb" https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
chmod 644 "$tmp/chrome.deb"
echo "Installing..."
# apt-get, not dpkg -i, so that missing dependencies come in too.
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$tmp/chrome.deb"

echo "Google Chrome installed."
