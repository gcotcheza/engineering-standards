#!/usr/bin/env bash
# The root copies test.sh and src-test.sh run the driver from, the lock their root runs take turns on, and the
# root tree check.sh runs them from (decision: deploy-lib-driver-runs-from-a-fixed-root-copy).
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC2034  # test.sh, which sources this file, reads LIB_DIR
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
    exec /usr/bin/flock -o -w 3600 "${DRIVER_LOCK}" bash -- "$@"
}
# copy_driver <dir> <mode>: the committed driver and the libs beside this file, each write after a root_dir check.
# Never from LIB_DIR: it may be a copy a uid-65534 process can edit at any moment.
copy_driver() {
    local f
    root_dir "$1" "$2" || exit 1
    install -m 0644 -- "${SCRIPT_DIR}/test-bin/lib/driver" "$1/driver" || exit 1
    for f in ${DRIVER_LIBS}; do
        root_dir "$1" "$2" || exit 1
        install -m 0644 -- "${SCRIPT_DIR}/${f}" "$1/${f}" || exit 1
    done
}
# same_as_committed <dir>: run just before a launch; any byte that differs from the files beside this one stops the suite.
same_as_committed() {
    local f
    cmp -s -- "${SCRIPT_DIR}/test-bin/lib/driver" "$1/driver" || { printf 'REFUSED: %s/driver differs from test-bin/lib/driver\n' "$1" >&2; exit 1; }
    for f in ${DRIVER_LIBS}; do
        cmp -s -- "${SCRIPT_DIR}/${f}" "$1/${f}" || { printf 'REFUSED: %s/%s differs from %s/%s\n' "$1" "${f}" "${SCRIPT_DIR}" "${f}" >&2; exit 1; }
    done
}
# root_tree_at <repo> <sha> <dir>: <dir>/tree holds commit <sha>'s files, fetched from <repo> into <dir>/store.git and
# archived from that store, so no config, attribute, filter or replace ref of <repo> applies.
root_tree_at() {
    case "$2" in *[!0-9a-f]*) printf 'REFUSED: %s is not a full 40-hex sha\n' "$2" >&2; return 1 ;; esac
    [ "${#2}" = 40 ] || { printf 'REFUSED: %s is not a full 40-hex sha\n' "$2" >&2; return 1; }
    root_dir "$3" 700 || return 1
    git init -q --bare -b store "$3/store.git" || return 1
    git --no-replace-objects --git-dir="$3/store.git" fetch -q --no-tags --no-write-fetch-head -- "$1" "$2" || return 1
    git --no-replace-objects --git-dir="$3/store.git" archive --format=tar -o "$3/head.tar" "$2" || return 1
    if [ "$(git get-tar-commit-id <"$3/head.tar")" != "$2" ]; then
        printf 'REFUSED: the archive of %s does not name that commit, so no tree is made from it\n' "$2" >&2
        return 1
    fi
    mkdir -m 700 -- "$3/tree" || return 1
    (umask 022 && tar --no-same-owner --no-same-permissions -x -f "$3/head.tar" -C "$3/tree") || return 1
}
# src_case <case>: a fresh /srv/deploy-test/es-src-cases/<case>, wiped only after root_dir has checked it.
src_case() {
    root_dir /srv/deploy-test 755 || exit 1
    root_dir /srv/deploy-test/es-src-cases 755 || exit 1
    root_dir "/srv/deploy-test/es-src-cases/$1" 755 || exit 1
    rm -rf -- "/srv/deploy-test/es-src-cases/$1" || exit 1
    root_dir "/srv/deploy-test/es-src-cases/$1" 755 || exit 1
}
# as_nobody <command>…: run as uid 65534 with an empty environment, and ended after 60 s, so nothing a uid-65534
# process plants (a FIFO) holds root, or the driver lock, for longer.
as_nobody() { /usr/bin/timeout 60 /usr/bin/setpriv --reuid=65534 --regid=65534 --clear-groups /usr/bin/env -i PATH=/usr/bin:/bin "$@"; }
# swap_in <path> <dir>: as nobody, <path> becomes a link to root's canary <dir>, where a root write through <path>
# would land; swap_out <path> puts it back (decision: root-writes-before-the-hand-over).
swap_in() { as_nobody mv -- "$1" "$1.real" && as_nobody ln -s -- "$2" "$1"; }
swap_out() { as_nobody rm -- "$1" && as_nobody mv -- "$1.real" "$1"; }
canary_dir() { mkdir -p -- "$1/$(dirname -- "$2")" && chmod 755 -- "$1/$(dirname -- "$2")" && printf 'canary\n' >"$1/$2" && chown root:nogroup -- "$1/$2" && chmod 640 -- "$1/$2"; }
canary() { find "$1" -printf '%P %u:%g %m\n' | sort; find "$1" -type f -exec cat -- {} +; }
