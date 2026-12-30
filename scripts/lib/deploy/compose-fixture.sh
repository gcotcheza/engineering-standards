#!/usr/bin/env bash
# The fixture compose-test.sh and compose-pull-test.sh share: test-bin's docker and git-as, crun and the checks.
# shellcheck disable=SC2016,SC2034 # SC2034: the suites that source this read its variables
set -uo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${DEPLOY_LIB_DIR:-${SCRIPT_DIR}}"
fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 — no [$3] in:"$'\n'"$2" ;; esac; }
absent() { case "$2" in *"$3"*) fail "$1 — [$3] is there and must not be:"$'\n'"$2" ;; *) pass "$1" ;; esac; }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }
root_only_case() { [ "$(id -u)" = 0 ] || { printf 'skip %s (root only)\n' "$1"; return 1; }; }
TEST_BIN="${SCRIPT_DIR}/test-bin"
for stand_in in compose/docker compose/git-as compose/deploy.sh real-git/git-as sudo-as-caller/sudo sudo-fails/sudo; do
    [ -x "${TEST_BIN}/${stand_in}" ] || { printf 'STOP: %s is not executable, so a case would reach the real command\n' "${TEST_BIN}/${stand_in}" >&2; exit 1; }
done
WORK="$(mktemp -d "${TMPDIR:-/tmp}/compose-test.XXXXXXXX")" || { printf 'cannot make a work directory\n' >&2; exit 1; }
trap 'rm -rf "${WORK}"' EXIT
DEVNULL_BEFORE="$(stat -c '%a %u %g %F' /dev/null)"
C_UID='' C_TIMEOUT=''
[ "$(id -u)" = 0 ] || C_UID="$(id -u)"

# A run directory shaped like fleet-deploy's export, test-bin/compose/'s docker and git-as keeping their
# state in CF/bin (FAKE_CASE is CF), and an app tree root never reads a compose file from.
COMPOSE_SHA=1111111111111111111111111111111111111111
CDOCKER="${TEST_BIN}/compose/docker"
cfx() {
    CF="${WORK}/compose-$1"
    CRUN="${CF}/${C_RUNDIR:-run}" CROOT="${CF}/www/demo" CENV="${CF}/app-env/demo.env" CBINDS="${CF}/app-binds/demo"
    mkdir -p "${CRUN}/scripts/lib/deploy" "${CRUN}/compose" "${CRUN}/buildcheck/docker/app" "${CROOT}/docker/app" "${CF}/app-env" "${CF}/app-binds" "${CF}/bin"
    chmod 755 "${CF}/app-binds"
    cp "${LIB_DIR}/compose.sh" "${LIB_DIR}/config-cache.sh" "${LIB_DIR}/ownership.sh" "${CRUN}/scripts/lib/deploy/"
    printf 'services: {}\n' >"${CRUN}/compose/docker-compose.yml"
    printf 'FROM scratch\n' >"${CRUN}/buildcheck/docker/app/Dockerfile"
    cp "${CRUN}/buildcheck/docker/app/Dockerfile" "${CROOT}/docker/app/Dockerfile"
    printf 'services:\n  app:\n    volumes: ["/:/host"]\n' >"${CROOT}/docker-compose.yml"
    printf 'COMPOSE_FILE=docker-compose.yml\n' >"${CROOT}/.env"
    mkdir -p "${CROOT}/.git"; printf 'ref: refs/heads/main\n' >"${CROOT}/.git/HEAD"
    printf '%s\n' "${COMPOSE_SHA}" >"${CRUN}/export-sha"
    chmod 700 "${CF}/app-env"
    printf 'DB_PASSWORD=stub\n' >"${CENV}"
    chmod 600 "${CENV}"
    jq -n --arg r "${CROOT}" '{name: "demo", services: {app: {image: "x", build: {context: "\($r)/docker/app", dockerfile: "Dockerfile"},
        volumes: [{type: "bind", source: "\($r)/storage", target: "/s"}, {type: "volume", source: "data", target: "/d"}]}},
        volumes: {data: {}}}' >"${CF}/config.json"
    cp "${CF}/config.json" "${CF}/raw.json"
    printf '%s\n' "${COMPOSE_SHA}" >"${CF}/bin/head"
    CGITAS="${TEST_BIN}/compose/git-as"
}
cjson() { local t; t=$(jq --arg r "${CROOT}" "$1" "${CF}/config.json") && printf '%s\n' "$t" >"${CF}/config.json"; }
crun() {
    # shellcheck disable=SC2086
    OUT="$(${C_TIMEOUT:+timeout "${C_TIMEOUT}"} env -i PATH=/usr/bin:/bin FAKE_CASE="${CF}" C_RUN="${CRUN}" C_GIT_AS="${CGITAS}" C_ROOT="${CROOT}" C_DOCKER="${CDOCKER}" C_ENV_DIR="${CF}/app-env" C_BINDS_DIR="${CF}/app-binds" C_UID="${C_UID}" \
        FLEET_DEPLOY_REPO=gcotcheza/demo ${C_EXTRA:-} C_CALLS="$1" bash -- "${TEST_BIN}/compose/deploy.sh" 2>&1)"
    RC=$?
    ARGV="$(cat "${CF}/bin/argv" 2>/dev/null)"
    C_EXTRA='' C_TIMEOUT=''
}
INIT="deploy_compose_init ${COMPOSE_SHA}"
