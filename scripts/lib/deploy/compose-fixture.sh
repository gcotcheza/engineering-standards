#!/usr/bin/env bash
# The fixture compose-test.sh and compose-pull-test.sh share: a stub docker and git-as, crun and the checks.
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
WORK="$(mktemp -d "${TMPDIR:-/tmp}/compose-test.XXXXXXXX")" || { printf 'cannot make a work directory\n' >&2; exit 1; }
trap 'rm -rf "${WORK}"' EXIT
DEVNULL_BEFORE="$(stat -c '%a %u %g %F' /dev/null)"
C_UID=''
# Launcher words: empty, or the literal words timeout and a number, set at top level before a run.
C_TO=()
[ "$(id -u)" = 0 ] || C_UID="$(id -u)"

# A run directory shaped like fleet-deploy's export, a stub docker that records its argv and
# answers `config` with the case's JSON, and an app tree root never reads a compose file from.
COMPOSE_SHA=1111111111111111111111111111111111111111
# Fixed here, never inherited: each cfx rebuilds the one case directory, and a case that names its own
# run directory sets CRUN at top level before its cfx.
CF="${WORK}/case"
CRUN="${CF}/run" CROOT="${CF}/www/demo" CENV="${CF}/app-env/demo.env" CBINDS="${CF}/app-binds/demo"
cfx() { # <case>: the name is the caller's label; every case rebuilds CF
    rm -rf "${CF:?}"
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
    cat >"${CF}/bin/docker" <<'SH'
#!/bin/sh
d=$(dirname "$0")
printf '%s\n' "$*" >>"$d/argv"
env | grep '^COMPOSE_' >>"$d/env"
case " $* " in
    *' --no-interpolate '*) [ ! -e "$d/raw-fails" ] || exit 1; cat "$d/../raw.json" ;;
    *' config '*) [ ! -e "$d/config-empty" ] || exit 0; cat "$d/../config.json" ;;
    *' exec '*) [ ! -e "$d/exec-fails" ] || exit 3 ;;
esac
exit 0
SH
    chmod 0755 "${CF}/bin/docker"
    # A git-as whose status lists bin/tracked, ls-files bin/flags, rev-parse bin/top (default the root) then bin/head,
    # and which exits bin/git-rc (default 0); every call goes to bin/argv. Like git, it opens <root>/.git/HEAD first.
    printf '%s\n' "${COMPOSE_SHA}" >"${CF}/bin/head"
    cat >"${CF}/bin/git-as" <<'SH'
#!/bin/sh
d=$(dirname "$0")
printf 'git-as %s\n' "$*" >>"$d/argv"
: <"$3/.git/HEAD"
[ ! -e "$d/git-hangs" ] || exec sleep 600
case " $* " in
    *' ls-files '*) cat "$d/flags" 2>/dev/null; exit 0 ;;
    *' rev-parse '*) cat "$d/top" 2>/dev/null || printf '%s\n' "$3"; cat "$d/head"; exit "$(cat "$d/head-rc" 2>/dev/null || echo 0)" ;;
esac
cat "$d/tracked" 2>/dev/null
exit "$(cat "$d/git-rc" 2>/dev/null || echo 0)"
SH
    chmod 0755 "${CF}/bin/git-as"
    cat >"${CRUN}/scripts/deploy.sh" <<'SH'
#!/usr/bin/env bash
set -u
D="$(cd -- "$(dirname -- "$0")" && pwd)"
say() { printf '%s\n' "$*"; }
refuse() { say "REFUSED: $*"; exit 1; }
. "${D}/lib/deploy/compose.sh"
export DEPLOY_GIT_AS="$(dirname -- "$C_DOCKER")/git-as"
[ -z "${C_UID}" ] || export DEPLOY_ROOT_UID="${C_UID}"
ROOT=$C_ROOT DOCKER=$C_DOCKER DEPLOY_APP_ENV_DIR=$C_ENV_DIR
export DEPLOY_APP_BINDS_DIR=$C_BINDS_DIR
eval "$C_CALLS"
SH
}
cjson() { local t; t=$(jq --arg r "${CROOT}" "$1" "${CF}/config.json") && printf '%s\n' "$t" >"${CF}/config.json"; }
crun() {
    # shellcheck disable=SC2086
    OUT="$("${C_TO[@]}" env -i PATH=/usr/bin:/bin C_ROOT="${CROOT}" C_DOCKER="${CF}/bin/docker" C_ENV_DIR="${CF}/app-env" C_BINDS_DIR="${CF}/app-binds" C_UID="${C_UID}" \
        FLEET_DEPLOY_REPO=gcotcheza/demo ${C_EXTRA:-} C_CALLS="$1" bash -- "${CRUN}/scripts/deploy.sh" 2>&1)"
    RC=$?
    ARGV="$(cat "${CF}/bin/argv" 2>/dev/null)"
    C_EXTRA=''
    C_TO=()
}
INIT="deploy_compose_init ${COMPOSE_SHA}"
