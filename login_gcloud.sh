#!/bin/bash
# setup: Sign in to Google Cloud (gcloud and application default credentials)
# setup-stage: login
#
# Signs in to gcloud and writes the application default credentials in one
# browser login. The dotfiles pixi manifest installs gcloud into ~/.pixi/bin.
# Extra arguments go to `gcloud auth login`.

set -euo pipefail

PATH="$HOME/.pixi/bin:$PATH"

if ! command -v gcloud > /dev/null; then
    echo "gcloud not found. Apply the dotfiles first: their pixi manifest installs it into ~/.pixi/bin." >&2
    exit 1
fi

exec gcloud auth login --update-adc "$@"
