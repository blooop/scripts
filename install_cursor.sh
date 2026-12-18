#!/bin/bash
# setup: Cursor editor
#
# Downloads and installs Cursor from its .deb.

set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading the Cursor .deb package..."
wget -qO "$tmp/cursor.deb" "https://api2.cursor.sh/updates/download/golden/linux-x64-deb/cursor/latest"
chmod 644 "$tmp/cursor.deb"

echo "Installing Cursor..."
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$tmp/cursor.deb"

echo "Cursor installation completed!"
