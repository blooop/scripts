#!/bin/bash
# setup: Visual Studio Code
# setup-default: on
#
# Installs the latest Visual Studio Code from Microsoft's .deb. The package
# adds Microsoft's apt source, so later updates come with 'apt upgrade'.

set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading the latest VS Code .deb package..."
wget -qO "$tmp/vscode.deb" "https://code.visualstudio.com/sha/download?build=stable&os=linux-deb-x64"
chmod 644 "$tmp/vscode.deb"

echo "Installing Visual Studio Code..."
# noninteractive: the package asks with debconf whether to add Microsoft's apt
# source. The default answer is yes.
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$tmp/vscode.deb"

echo "Visual Studio Code installation completed!"
