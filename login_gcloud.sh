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
#
# With DOCKER_REGISTRIES set (comma-separated hosts), it also makes Docker get
# its credentials for those registries from gcloud:
#   DOCKER_REGISTRIES=europe-docker.pkg.dev login_gcloud.sh you@example.com

set -euo pipefail

PATH="$HOME/.pixi/bin:$PATH"

if command -v gcloud > /dev/null; then
    gcloud() { command gcloud "$@"; }
elif command -v pixi > /dev/null; then
    gcloud() { pixi exec --spec google-cloud-sdk gcloud "$@"; }
else
    echo "gcloud not found, and no pixi to run it. Install pixi or apply the dotfiles first." >&2
    exit 1
fi

gcloud auth login --update-adc "$@"

# DOCKER_REGISTRIES: comma-separated registry hosts (for example
# europe-docker.pkg.dev). Docker then gets its credentials for them from
# gcloud. A gcloud login alone does not let docker pull from them.
if [[ -n ${DOCKER_REGISTRIES:-} ]]; then
    echo "Docker gets its credentials from gcloud for: $DOCKER_REGISTRIES"
    gcloud auth configure-docker "$DOCKER_REGISTRIES" --quiet
    command -v docker-credential-gcloud > /dev/null ||
        echo "WARNING: docker-credential-gcloud is not on PATH. Apply the dotfiles (pixi global) so that docker can use it." >&2
fi
