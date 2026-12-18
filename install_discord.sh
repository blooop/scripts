#!/bin/bash
# setup: Discord
#
# Downloads and installs the latest Discord from its .deb.

set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading the latest Discord .deb package..."
wget -qO "$tmp/discord.deb" "https://discord.com/api/download?platform=linux&format=deb"
chmod 644 "$tmp/discord.deb"

echo "Installing Discord..."
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$tmp/discord.deb"

echo "Discord installation completed!"
