#!/usr/bin/env bash
# The export's deploy.sh: sources C_RUN's compose.sh, then runs C_CALLS.
set -u
say() { printf '%s\n' "$*"; }
refuse() { say "REFUSED: $*"; exit 1; }
# shellcheck source-path=SCRIPTDIR source=../../compose.sh
. "${C_RUN}/scripts/lib/deploy/compose.sh"
export DEPLOY_GIT_AS="$C_GIT_AS"
[ -z "${C_UID}" ] || export DEPLOY_ROOT_UID="${C_UID}"
ROOT=$C_ROOT DOCKER=$C_DOCKER DEPLOY_APP_ENV_DIR=$C_ENV_DIR
export DEPLOY_APP_BINDS_DIR=$C_BINDS_DIR
eval "$C_CALLS"
