#!/bin/bash
# setup: ZeroTier: join networks (setup.sh passes the IDs)
# setup-stage: login
#
# Installs ZeroTier when it is absent, joins each network, accepts DNS from
# each network, and bridges ZeroTier DNS into systemd-resolved. Approve the
# new member in ZeroTier Central after the join.
#
# Usage: install_zerotier.sh <network-id> [<network-id> ...]
#   A network ID is 16 hex characters.

set -euo pipefail

SYSTEMD_MANAGER_VERSION=0.4.0

usage() {
    echo "Usage: $(basename "$0") <network-id> [<network-id> ...]" >&2
    echo "A ZeroTier network ID is 16 hex characters." >&2
}

if [ $# -eq 0 ]; then
    usage
    exit 2
fi

# Check every ID before any change to the machine.
ids=()
for id in "$@"; do
    if [[ ! $id =~ ^[0-9a-fA-F]{16}$ ]]; then
        echo "Not a ZeroTier network ID: '$id'" >&2
        usage
        exit 2
    fi
    ids+=("${id,,}")
done

# fetch URL: print the body to stdout with curl or, on a fresh install, wget.
fetch() {
    if command -v curl > /dev/null; then
        curl -fsSL "$1"
    else
        wget -qO- "$1"
    fi
}

if command -v zerotier-cli > /dev/null; then
    echo "ZeroTier is already installed, skipping the install..."
else
    echo "Installing ZeroTier..."
    fetch https://install.zerotier.com | sudo bash
fi

for id in "${ids[@]}"; do
    echo "Joining network $id..."
    sudo zerotier-cli join "$id"
    # Accept DNS from the network.
    sudo zerotier-cli set "$id" allowDNS=1
done

# Bridge between ZeroTier DNS and systemd-resolved.
if [[ "$(dpkg-query -W -f='${db:Status-Status}' zerotier-systemd-manager 2> /dev/null)" == installed ]]; then
    echo "zerotier-systemd-manager is already installed, skipping..."
else
    echo "Installing zerotier-systemd-manager ${SYSTEMD_MANAGER_VERSION}..."
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    deb="zerotier-systemd-manager_${SYSTEMD_MANAGER_VERSION}_linux_amd64.deb"
    fetch "https://github.com/zerotier/zerotier-systemd-manager/releases/download/v${SYSTEMD_MANAGER_VERSION}/${deb}" > "$tmp/$deb"
    chmod 644 "$tmp/$deb"
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$tmp/$deb"
fi
sudo systemctl daemon-reload
sudo systemctl enable --now zerotier-systemd-manager.timer

# systemd-networkd reads the DNS config that the manager writes.
sudo systemctl enable --now systemd-networkd
sudo systemctl disable systemd-networkd-wait-online.service

echo "ZeroTier joined ${ids[*]}. Approve this machine in ZeroTier Central."
