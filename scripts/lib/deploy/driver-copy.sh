#!/usr/bin/env bash
# The root copies test.sh and src-test.sh run the driver from, and the lock their root runs take turns on
# (decision: deploy-lib-driver-runs-from-a-fixed-root-copy).
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${DEPLOY_LIB_DIR:-${SCRIPT_DIR}}"
DRIVER_LIBS='summary.sh resolve.sh ledger.sh preflight.sh cleanup.sh'
DRIVER_LOCK=/srv/deploy-test/es-driver.lock

# root_dir <path> <mode>: made if absent; refused unless a real directory, owned by root, with that mode.
root_dir() {
    [ -e "$1" ] || [ -L "$1" ] || mkdir -m "$2" -- "$1" || return 1
    if [ -L "$1" ] || [ ! -d "$1" ] || [ "$(stat -c '%u %a' -- "$1")" != "0 $2" ]; then
        printf 'REFUSED: %s is not a real directory owned by root with mode %s\n' "$1" "$2" >&2
        return 1
    fi
}
# root_lock <path>: made empty with mode 600 if absent; refused unless a regular file, owned by root, with mode 600.
root_lock() {
    [ -e "$1" ] || [ -L "$1" ] || (umask 077 && set -C && : >"$1") || return 1
    if [ -L "$1" ] || [ ! -f "$1" ] || [ "$(stat -c '%u %a' -- "$1")" != '0 600' ]; then
        printf 'REFUSED: %s is not a regular file owned by root with mode 600\n' "$1" >&2
        return 1
    fi
}
# under_driver_lock <script> <arg>…: unless its parent is the flock holding DRIVER_LOCK, reruns <script> under one;
# -o leaves the lock with flock alone, so no child the run leaves behind holds it.
under_driver_lock() {
    local holder
    root_dir /srv/deploy-test 755 || exit 1
    root_lock "${DRIVER_LOCK}" || exit 1
    holder="$(tr '\0' '\n' <"/proc/${PPID}/cmdline" 2>/dev/null)"
    [ "$(readlink -- "/proc/${PPID}/exe")" = /usr/bin/flock ] && grep -qxF -- "${DRIVER_LOCK}" <<<"${holder}" && return 0
    printf 'waiting up to an hour for %s: one root run of the deploy-lib tests at a time\n' "${DRIVER_LOCK}" >&2
    exec flock -o -w 3600 "${DRIVER_LOCK}" bash -- "$@"
}
# copy_driver <dir> <mode>: the committed driver and the libs under test, each write after a root_dir check.
copy_driver() {
    local f
    root_dir "$1" "$2" || exit 1
    install -m 0644 -- "${SCRIPT_DIR}/test-bin/lib/driver" "$1/driver" || exit 1
    for f in ${DRIVER_LIBS}; do
        root_dir "$1" "$2" || exit 1
        install -m 0644 -- "${LIB_DIR}/${f}" "$1/${f}" || exit 1
    done
}
# same_as_committed <dir>: run just before a launch; any byte that differs stops the suite.
same_as_committed() {
    local f
    cmp -s -- "${SCRIPT_DIR}/test-bin/lib/driver" "$1/driver" || { printf 'REFUSED: %s/driver differs from test-bin/lib/driver\n' "$1" >&2; exit 1; }
    for f in ${DRIVER_LIBS}; do
        cmp -s -- "${LIB_DIR}/${f}" "$1/${f}" || { printf 'REFUSED: %s/%s differs from %s/%s\n' "$1" "${f}" "${LIB_DIR}" "${f}" >&2; exit 1; }
    done
}
# src_case <case>: a fresh /srv/deploy-test/es-src-cases/<case>, wiped only after root_dir has checked it.
src_case() {
    root_dir /srv/deploy-test 755 || exit 1
    root_dir /srv/deploy-test/es-src-cases 755 || exit 1
    root_dir "/srv/deploy-test/es-src-cases/$1" 755 || exit 1
    rm -rf -- "/srv/deploy-test/es-src-cases/$1" || exit 1
    root_dir "/srv/deploy-test/es-src-cases/$1" 755 || exit 1
}
