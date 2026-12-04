#!/usr/bin/env bash
# The five refusals of the self-location guard (backlog 317), each run as nobody from a tree root stages
# under /srv/deploy-test/es-src-cases (decision: deploy-lib-driver-runs-from-a-fixed-root-copy).
set -uo pipefail

[ "$(id -u)" = 0 ] || { printf 'src-test.sh stages root-owned trees: run it as root\n' >&2; exit 1; }

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${DEPLOY_LIB_DIR:-${SCRIPT_DIR}}"

fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 — no [$3] in:"$'\n'"$2" ;; esac; }
absent() { case "$2" in *"$3"*) fail "$1 — [$3] is there and must not be:"$'\n'"$2" ;; *) pass "$1" ;; esac; }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }

# root_dir <path> <mode>: made if absent; refused unless a real directory, owned by root, with that mode.
root_dir() {
    [ -e "$1" ] || [ -L "$1" ] || mkdir -m "$2" -- "$1" || return 1
    if [ -L "$1" ] || [ ! -d "$1" ] || [ "$(stat -c '%u %a' -- "$1")" != "0 $2" ]; then
        printf 'REFUSED: %s is not a real directory owned by root with mode %s\n' "$1" "$2" >&2
        return 1
    fi
}
DRIVER_LIBS='summary.sh resolve.sh ledger.sh preflight.sh cleanup.sh'
copy_driver() { # <dir> <mode>
    local f
    root_dir "$1" "$2" || exit 1
    install -m 0644 -- "${SCRIPT_DIR}/test-bin/lib/driver" "$1/driver" || exit 1
    for f in ${DRIVER_LIBS}; do
        root_dir "$1" "$2" || exit 1
        install -m 0644 -- "${LIB_DIR}/${f}" "$1/${f}" || exit 1
    done
}
same_as_committed() { # <dir>
    local f
    cmp -s -- "${SCRIPT_DIR}/test-bin/lib/driver" "$1/driver" || { printf 'REFUSED: %s/driver differs from test-bin/lib/driver\n' "$1" >&2; exit 1; }
    for f in ${DRIVER_LIBS}; do
        cmp -s -- "${LIB_DIR}/${f}" "$1/${f}" || { printf 'REFUSED: %s/%s differs from %s/%s\n' "$1" "${f}" "${LIB_DIR}" "${f}" >&2; exit 1; }
    done
}
src_case() { # <case>: a fresh /srv/deploy-test/es-src-cases/<case>, wiped only after root_dir has checked it
    root_dir /srv/deploy-test 755 || exit 1
    root_dir /srv/deploy-test/es-src-cases 755 || exit 1
    root_dir "/srv/deploy-test/es-src-cases/$1" 755 || exit 1
    rm -rf -- "/srv/deploy-test/es-src-cases/$1" || exit 1
    root_dir "/srv/deploy-test/es-src-cases/$1" 755 || exit 1
}
# give_nobody <path>…: one chown per path, never through a link, only inside es-src-cases; deepest first, so no
# path is reached through a directory nobody already owns.
give_nobody() {
    local p
    for p; do
        case "${p}" in /srv/deploy-test/es-src-cases/*) ;; *) printf 'REFUSED: %s is outside es-src-cases\n' "${p}" >&2; exit 1 ;; esac
        chown -h nobody: -- "${p}" || exit 1
    done
}
REFUSAL='so root does not run it. Deploy with: fleet-deploy <app> <PR#>'

src_case src-app-owned
root_dir /srv/deploy-test/es-src-cases/src-app-owned/app 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-app-owned/app/lib 755
same_as_committed /srv/deploy-test/es-src-cases/src-app-owned/app/lib
give_nobody /srv/deploy-test/es-src-cases/src-app-owned/app/lib/driver /srv/deploy-test/es-src-cases/src-app-owned/app/lib/*.sh \
    /srv/deploy-test/es-src-cases/src-app-owned/app/lib /srv/deploy-test/es-src-cases/src-app-owned/app
same_as_committed /srv/deploy-test/es-src-cases/src-app-owned/app/lib
OUT="$(setpriv --reuid=65534 --regid=65534 --clear-groups env -i PATH=/usr/bin:/bin bash -- /srv/deploy-test/es-src-cases/src-app-owned/app/lib/driver 2>&1)"
RC=$?
contains 'a copy the app user owns is refused' "${OUT}" \
    "REFUSED: /srv/deploy-test/es-src-cases/src-app-owned/app/lib/driver is not owned by root, ${REFUSAL}"
absent 'before anything past the libs runs' "${OUT}" 'LIBS SOURCED'
equals 'and exits 1' "${RC}" '1'

src_case src-old-command
root_dir /srv/deploy-test/es-src-cases/src-old-command/root 755 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-old-command/root/scripts 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib 755
same_as_committed /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib
give_nobody /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib/driver /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib/*.sh \
    /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib /srv/deploy-test/es-src-cases/src-old-command/root/scripts \
    /srv/deploy-test/es-src-cases/src-old-command/root
same_as_committed /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib
OUT="$(setpriv --reuid=65534 --regid=65534 --clear-groups env -i PATH=/usr/bin:/bin bash -- /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib/driver 2>&1)"
RC=$?
contains 'the old command, the tree'"'"'s own deploy.sh, is refused' "${OUT}" \
    "REFUSED: /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib/driver is not owned by root, ${REFUSAL}"
absent 'and nothing of it runs' "${OUT}" 'LIBS SOURCED'
equals 'and exits 1 (old command)' "${RC}" '1'

src_case src-lib-app-owned
root_dir /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed/lib 755
same_as_committed /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed/lib
give_nobody /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed/lib/summary.sh
same_as_committed /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed/lib
OUT="$(setpriv --reuid=65534 --regid=65534 --clear-groups env -i PATH=/usr/bin:/bin bash -- /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed/lib/driver 2>&1)"
RC=$?
contains 'a root driver beside a summary.sh the app user owns is refused' "${OUT}" \
    "REFUSED: /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed/lib/summary.sh is not owned by root"
absent 'and nothing past the libs runs' "${OUT}" 'LIBS SOURCED'
equals 'and exits 1 (app-owned lib)' "${RC}" '1'

src_case src-group-writable
root_dir /srv/deploy-test/es-src-cases/src-group-writable/gw 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-group-writable/gw/lib 755
same_as_committed /srv/deploy-test/es-src-cases/src-group-writable/gw/lib
root_dir /srv/deploy-test/es-src-cases/src-group-writable/gw 755 || exit 1
chmod 775 -- /srv/deploy-test/es-src-cases/src-group-writable/gw || exit 1
same_as_committed /srv/deploy-test/es-src-cases/src-group-writable/gw/lib
OUT="$(setpriv --reuid=65534 --regid=65534 --clear-groups env -i PATH=/usr/bin:/bin bash -- /srv/deploy-test/es-src-cases/src-group-writable/gw/lib/driver 2>&1)"
RC=$?
contains 'a copy under a group-writable directory is refused' "${OUT}" \
    "REFUSED: /srv/deploy-test/es-src-cases/src-group-writable/gw is writable by group or others, ${REFUSAL}"
absent 'before anything past the libs runs' "${OUT}" 'LIBS SOURCED'
equals 'and exits 1 (group-writable)' "${RC}" '1'

src_case src-symlink
root_dir /srv/deploy-test/es-src-cases/src-symlink/sl 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-symlink/sl/lib 755
same_as_committed /srv/deploy-test/es-src-cases/src-symlink/sl/lib
root_dir /srv/deploy-test/es-src-cases/src-symlink/sl 755 || exit 1
install -m 0644 -- "${SCRIPT_DIR}/test-bin/lib/driver" /srv/deploy-test/es-src-cases/src-symlink/sl/real-driver || exit 1
rm -f -- /srv/deploy-test/es-src-cases/src-symlink/sl/lib/driver || exit 1
ln -s -- ../real-driver /srv/deploy-test/es-src-cases/src-symlink/sl/lib/driver || exit 1
same_as_committed /srv/deploy-test/es-src-cases/src-symlink/sl/lib
OUT="$(setpriv --reuid=65534 --regid=65534 --clear-groups env -i PATH=/usr/bin:/bin bash -- /srv/deploy-test/es-src-cases/src-symlink/sl/lib/driver 2>&1)"
RC=$?
contains 'a driver that is a symlink is refused, even to a root file' "${OUT}" \
    "REFUSED: /srv/deploy-test/es-src-cases/src-symlink/sl/lib/driver is a symlink, ${REFUSAL}"
absent 'before anything past the libs runs (symlink)' "${OUT}" 'LIBS SOURCED'

if [ "${fails}" -ne 0 ]; then printf 'src-test.sh: %s FAILED\n' "${fails}" >&2; exit 1; fi
printf 'src-test.sh: all passed\n'
