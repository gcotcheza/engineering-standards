#!/usr/bin/env bash
# Guards config-cache.sh on throwaway app trees. test.sh runs it as root; it runs as nobody too, where the
# root-only cases skip: DEPLOY_LIB_DIR=<copy> TMPDIR=<dir> config-cache-test.sh
# shellcheck disable=SC2016
set -uo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${DEPLOY_LIB_DIR:-${SCRIPT_DIR}}"
fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 — no [$3] in:"$'\n'"$2" ;; esac; }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }
root_only_case() { [ "$(id -u)" = 0 ] || { printf 'skip %s (root only)\n' "$1"; return 1; }; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/config-cache-test.XXXXXXXX")" || { printf 'cannot make a work directory\n' >&2; exit 1; }
trap 'rm -rf "${WORK}"' EXIT
WORK="$(cd -P -- "${WORK}" && pwd)" && chmod 755 "${WORK}" || exit 1
# shellcheck source-path=SCRIPTDIR source=driver-copy.sh
. "${SCRIPT_DIR}/driver-copy.sh"
nstub=0

# make_app NAME MODE: a tree whose cached config has MODE ("" for no cache), all root's until hand_over.
make_app() {
    APP="${WORK}/$1"
    mkdir -p "${APP}/bootstrap/cache"
    [ -z "$2" ] || { printf '<?php return [];\n' >"${APP}/bootstrap/cache/config.php"; chmod "$2" "${APP}/bootstrap/cache/config.php"; }
}
# hand_over [OWNER [CACHE_OWNER]]: as root, one chown -h per path, deepest first, APP to OWNER (nobody:nogroup) and
# its cached config to CACHE_OWNER (OWNER); root writes nothing in APP afterwards (decision: root-writes-before-the-hand-over).
hand_over() {
    [ "$(id -u)" = 0 ] || return 0
    if [ ! -L "${APP}/bootstrap/cache" ] && { [ -L "${APP}/bootstrap/cache/config.php" ] || [ -e "${APP}/bootstrap/cache/config.php" ]; }; then
        chown -h "${2:-${1:-nobody:nogroup}}" -- "${APP}/bootstrap/cache/config.php" || exit 1
    fi
    chown -h "${1:-nobody:nogroup}" -- "${APP}/bootstrap/cache" "${APP}/bootstrap" "${APP}" || exit 1
}
app() { make_app "$1" "$2"; hand_over "${@:3}"; }
# mode PATH: read as nobody when root, so root resolves nothing through a handed-over tree.
mode() { if [ "$(id -u)" = 0 ]; then as_nobody /usr/bin/stat -c %a -- "$1"; else stat -c %a -- "$1"; fi; }
run() {  # run FUNCTION ARGS…: OUT holds its output and RC= line
    OUT="$(env -i PATH=/usr/bin:/bin DEPLOY_EXEC_PATH="${EXEC_PATH:-}" \
        bash -c '. "$1"; shift; "$@"; printf "RC=%s\n" "$?"' _ "${LIB_DIR}/config-cache.sh" "$@" 2>&1)"
    EXEC_PATH=''
}
stub() {  # stub COMMAND BODY: a COMMAND that runs BODY, in a root directory of its own under WORK, never in an app tree
    STUB_DIR="${WORK}/stubs/$((nstub += 1))"
    mkdir -p -- "${STUB_DIR}" && /bin/chmod 755 -- "${STUB_DIR}" || exit 1
    printf '#!/bin/bash\n%s\n' "$2" >"${STUB_DIR}/$1"
    /bin/chmod 0755 "${STUB_DIR}/$1"
    EXEC_PATH="${STUB_DIR}:/usr/bin:/bin"
}

# --- the VERIFY -----------------------------------------------------------------
app none ''
run config_cache_check "${APP}"
contains 'check: no cached config passes, said so' "${OUT}" "no cached config under ${APP}"$'\nRC=0'
for m in 600 400; do
    app "ok$m" "$m"
    run config_cache_check "${APP}"
    contains "check: a $m cache passes" "${OUT}" "cached config ${APP}/bootstrap/cache/config.php is $m, owner-only"$'\nRC=0'
done
for m in 644 640 604 755 620 602; do
    app "bad$m" "$m"
    run config_cache_check "${APP}/"
    contains "check: a $m cache is refused, its mode named" "${OUT}" "REFUSED: config_cache_check: ${APP}/bootstrap/cache/config.php is $m: group or others"
    contains "check: a $m cache exits 1" "${OUT}" 'RC=1'
done
app linktarget 644 nobody:nogroup 54322:54322
make_app linkfile ''
ln -s "${WORK}/linktarget/bootstrap/cache/config.php" "${APP}/bootstrap/cache/config.php"
hand_over
run config_cache_check "${WORK}/linkfile"
contains 'check: a cache that is a link is refused' "${OUT}" "REFUSED: config_cache_check: ${WORK}/linkfile/bootstrap/cache/config.php is not a plain file"
contains 'check: a cache that is a link exits 1' "${OUT}" 'RC=1'
make_app linkdir ''
rm -r "${APP}/bootstrap/cache"
ln -s "${WORK}/linktarget/bootstrap/cache" "${APP}/bootstrap/cache"
hand_over
[ "$(id -u)" != 0 ] || equals 'hand_over chowns nothing through a linked cache directory' \
    "$(as_nobody /usr/bin/stat -c %u:%g -- "${WORK}/linktarget/bootstrap/cache/config.php")" 54322:54322
run config_cache_check "${WORK}/linkdir"
contains 'check: a cache reached through a linked directory is refused' "${OUT}" "REFUSED: config_cache_check: ${WORK}/linkdir/bootstrap/cache/config.php is not a plain file"
make_app dirnamed ''
mkdir "${APP}/bootstrap/cache/config.php"
hand_over
run config_cache_check "${APP}"
contains 'check: a directory named config.php is refused' "${OUT}" "REFUSED: config_cache_check: ${APP}/bootstrap/cache/config.php is not a plain file"
ln -s "${WORK}/ok600" "${WORK}/treelink"
run config_cache_check "${WORK}/treelink"
contains 'check: an app tree given through a link is refused' "${OUT}" 'REFUSED: config_cache_check:'
contains 'check: an app tree given through a link exits 1' "${OUT}" 'RC=1'
run config_cache_check ''
contains 'check: no app tree is refused' "${OUT}" 'RC=1'
OUT="$(bash -- "${LIB_DIR}/config-cache.sh" "${WORK}/bad644" 2>&1; printf 'RC=%s\n' "$?")"
contains 'check: run as a script, it refuses a 644 cache' "${OUT}" 'is 644: group or others'
contains 'check: run as a script, it exits 1' "${OUT}" 'RC=1'

# --- the repair -----------------------------------------------------------------
app fix 644
run config_cache_private "${APP}"
contains 'private: a 644 cache is made owner-only' "${OUT}" 'RC=0'
equals 'private: the cache mode afterwards' "$(mode "${APP}/bootstrap/cache/config.php")" 600
app fixtrail 664
run config_cache_private "${APP}///"
equals 'private: a trailing slash still repairs the cache' "$(mode "${APP}/bootstrap/cache/config.php")" 600
app missing ''
run config_cache_private "${APP}"
contains 'private: no cache is refused, naming config:cache' "${OUT}" "REFUSED: config_cache_private: no ${APP}/bootstrap/cache/config.php: run it after config:cache"
contains 'private: no cache exits 1' "${OUT}" 'RC=1'
run config_cache_private "${WORK}/linkfile"
contains 'private: a cache that is a link is refused' "${OUT}" 'is not a plain file'
equals 'private: the link target keeps its mode' "$(mode "${WORK}/linktarget/bootstrap/cache/config.php")" 644
app noop 644
stub chmod 'exit 0'
run config_cache_private "${APP}"
contains 'private: a chmod that changed nothing is caught by the check' "${OUT}" 'is 644: group or others'
contains 'private: a chmod that changed nothing exits 1' "${OUT}" 'RC=1'
app chmodfails 644
stub chmod 'exit 1'
run config_cache_private "${APP}"
contains 'private: a failing chmod is refused' "${OUT}" "REFUSED: config_cache_private: chmod 600 failed on ${APP}/bootstrap/cache/config.php"
contains 'private: a failing chmod exits 1' "${OUT}" 'RC=1'
if root_only_case 'private: chmod runs as the owner, never root'; then
    app asowner 644
    stub chmod 'printf "CHMOD-AS=%s\n" "$(id -u)" >&2; exec /bin/chmod "$@"'
    run config_cache_private "${APP}"
    contains 'private: the uid chmod ran as is the owner' "${OUT}" "CHMOD-AS=$(id -u nobody)"$'\n'
    equals 'private: as root, the cache mode afterwards' "$(mode "${APP}/bootstrap/cache/config.php")" 600
fi
if root_only_case 'private: a program planted where the stubs once lived never runs as root'; then
    app planted 644
    canary_dir "${WORK}/canary-stub" chmod; CANARY_BEFORE="$(canary "${WORK}/canary-stub")"
    # Root's 0700 gate tree is out of nobody's reach, so the fake goes through a root 0755 copy under WORK.
    install -D -m 755 -- "${SCRIPT_DIR}/test-bin/planted/stat" "${WORK}/planted-src/stat" || exit 1
    { as_nobody mkdir -- "${APP}/bin" && as_nobody install -m 755 -- "${WORK}/planted-src/stat" "${APP}/bin/stat" \
        && as_nobody ln -s -- "${WORK}/canary-stub/chmod" "${APP}/bin/chmod"; } || fail 'planted: nobody planted its stat and its link'
    stub chmod 'exec /bin/chmod "$@"'
    run config_cache_private "${APP}"
    contains 'planted: the cache is still made owner-only' "${OUT}" 'RC=0'
    equals 'planted: no stub is written through a link nobody planted in the app tree' "$(canary "${WORK}/canary-stub")" "${CANARY_BEFORE}"
    equals 'planted: and root never ran the stat nobody planted there' "$([ -e "${WORK}/planted-ran" ] && printf ran)" ''
fi
if root_only_case 'private: an owner uid with no host name'; then
    getent passwd 54321 >/dev/null && fail 'uid 54321 has a host name, so it cannot stand in for a container uid'
    app unnamed 644 54321:54321
    run config_cache_private "${APP}"
    contains 'private: an unnamed owner uid is handled' "${OUT}" 'RC=0'
    equals 'private: the unnamed owner cache mode afterwards' "$(mode "${APP}/bootstrap/cache/config.php")" 600
fi
app statfails 644
stub stat 'exit 1'
run config_cache_private "${APP}"
contains 'private: an owner that cannot be read is refused' "${OUT}" "REFUSED: config_cache_private: could not read who owns ${APP} and its cached config"
contains 'private: an owner that cannot be read exits 1' "${OUT}" 'RC=1'
if root_only_case 'private: a cache another uid owns is refused'; then
    getent passwd 54321 >/dev/null && fail 'uid 54321 has a host name, so it cannot stand in for another uid'
    app otheruid 644 nobody:nogroup 54321:54321
    run config_cache_private "${APP}"
    contains 'private: a cache another uid owns is refused, both uids named' "${OUT}" "REFUSED: config_cache_private: uid 54321 owns ${APP}/bootstrap/cache/config.php, not uid $(id -u nobody), who owns the app tree"
    equals 'private: the other uid cache keeps its mode' "$(mode "${APP}/bootstrap/cache/config.php")" 644
fi
if root_only_case 'private: a cache swapped for a link after the check never reaches its target'; then
    app victim 644 54322:54322
    app swapped 644
    # The swap is the attacker's move, so it runs as nobody; the mark that it ran once is root's, under WORK.
    stub stat "[ -e \"${WORK}/swapped-mark\" ] || { : >\"${WORK}/swapped-mark\"; /usr/bin/timeout 60 /usr/bin/setpriv --reuid=65534 --regid=65534 --clear-groups /bin/sh -c 'mv -- \"\$1/cache\" \"\$1/cache.real\" && ln -s -- \"\$2\" \"\$1/cache\"' _ \"${APP}/bootstrap\" \"${WORK}/victim/bootstrap/cache\"; }; exec /usr/bin/stat \"\$@\""
    run config_cache_private "${APP}"
    contains 'private: a swapped-in link is refused' "${OUT}" 'RC=1'
    contains 'private: and is refused for its owner' "${OUT}" 'REFUSED: config_cache_private: uid 54322 owns'
    equals "private: the swapped-in link's target keeps its mode" "$(mode "${WORK}/victim/bootstrap/cache/config.php")" 644
fi
if root_only_case 'private: a root-owned app tree is refused'; then
    app roottree 644 root:root nobody:nogroup
    run config_cache_private "${APP}"
    contains 'private: a root-owned app tree is refused, both uids named' "${OUT}" "not uid 0, who owns the app tree"
    equals 'private: the root-owned tree cache keeps its mode' "$(mode "${APP}/bootstrap/cache/config.php")" 644
fi
if root_only_case 'private: a root-owned cache is refused'; then
    app rootowned 644 nobody:nogroup root:root
    run config_cache_private "${APP}"
    contains 'private: a root-owned cache is refused, naming the writer' "${OUT}" 'root owns'
    equals 'private: the root-owned cache keeps its mode' "$(mode "${APP}/bootstrap/cache/config.php")" 644
fi

[ "${fails}" = 0 ] || { printf 'config-cache-test: %s check(s) failed\n' "${fails}" >&2; exit 1; }
printf 'config-cache-test: all checks passed\n'
