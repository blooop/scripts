#!/bin/bash
# setup: Sign in to Google Cloud (gcloud and application default credentials)
# setup-default: on
# setup-stage: login
#
# Signs in to gcloud and writes the application default credentials in one
# browser login. The dotfiles pixi manifest installs gcloud into ~/.pixi/bin;
# before the dotfiles exist, `pixi exec` runs gcloud from conda-forge.
#
#   login_gcloud.sh [ACCOUNT] [FLAGS...]
#
# ACCOUNT (an email) and any other arguments go to `gcloud auth login`, so
# the browser login is for that account. setup.sh passes the gcloud accounts
# from its Bitwarden note here, one run per account; the last run sets the
# active account and the application default credentials.

set -euo pipefail

PATH="$HOME/.pixi/bin:$PATH"

if command -v gcloud > /dev/null; then
    exec gcloud auth login --update-adc "$@"
fi

if command -v pixi > /dev/null; then
    exec pixi exec --spec google-cloud-sdk gcloud auth login --update-adc "$@"
fi

echo "gcloud not found, and no pixi to run it. Install pixi or apply the dotfiles first." >&2
exit 1
