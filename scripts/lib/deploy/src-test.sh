#!/usr/bin/env bash
# The five refusals of the self-location guard (backlog 317), each run as nobody from a tree root stages
# under /srv/deploy-test/es-src-cases (decision: deploy-lib-driver-runs-from-a-fixed-root-copy).
set -uo pipefail

[ "$(id -u)" = 0 ] || { printf 'src-test.sh stages root-owned trees: run it as root\n' >&2; exit 1; }

# shellcheck source-path=SCRIPTDIR source=driver-copy.sh
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/driver-copy.sh"
under_driver_lock "${BASH_SOURCE[0]}" "$@"

fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 — no [$3] in:"$'\n'"$2" ;; esac; }
absent() { case "$2" in *"$3"*) fail "$1 — [$3] is there and must not be:"$'\n'"$2" ;; *) pass "$1" ;; esac; }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }

# give_nobody <path>…: one chown -h per path, deepest first, each inside es-src-cases with no .. part and every
# directory above it root's and no link (decision: root-writes-before-the-hand-over).
give_nobody() {
    local p a rest
    for p; do
        case "${p}" in /srv/deploy-test/es-src-cases/*) ;; *) printf 'REFUSED: %s is outside es-src-cases\n' "${p}" >&2; exit 1 ;; esac
        case "${p}/" in */../*) printf 'REFUSED: %s has a .. part\n' "${p}" >&2; exit 1 ;; esac
        a=/srv/deploy-test/es-src-cases rest=${p#/srv/deploy-test/es-src-cases/}
        while :; do
            if [ -L "${a}" ] || [ "$(stat -c %u -- "${a}" 2>/dev/null)" != 0 ]; then printf 'REFUSED: %s is in a directory root does not own\n' "${p}" >&2; exit 1; fi
            case "${rest}" in */*) a="${a}/${rest%%/*}" rest=${rest#*/} ;; *) break ;; esac
        done
        chown -h nobody: -- "${p}" || exit 1
    done
}
REFUSAL='so root does not run it. Deploy with: fleet-deploy <app> <PR#>'

flock -n /srv/deploy-test/es-driver.lock true
equals 'another root run cannot take /srv/deploy-test/es-driver.lock while src-test.sh holds it' "$?" 1

src_case src-app-owned
root_dir /srv/deploy-test/es-src-cases/src-app-owned/app 755 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-app-owned/app/keep 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-app-owned/app/lib 755
same_as_committed /srv/deploy-test/es-src-cases/src-app-owned/app/lib
OUT="$( (give_nobody /srv/deploy-test/es-src-cases-elsewhere) 2>&1)"
equals 'give_nobody refuses a path outside es-src-cases' "$?:${OUT}" '1:REFUSED: /srv/deploy-test/es-src-cases-elsewhere is outside es-src-cases'
OUT="$( (give_nobody /srv/deploy-test/es-src-cases/src-app-owned/app/lib/../missing) 2>&1)"
equals 'give_nobody refuses a path with a .. part inside it' "$?:${OUT}" \
    '1:REFUSED: /srv/deploy-test/es-src-cases/src-app-owned/app/lib/../missing has a .. part'
OUT="$( (give_nobody /srv/deploy-test/es-src-cases/src-app-owned/app/missing/..) 2>&1)"
equals 'give_nobody refuses a path that ends in ..' "$?:${OUT}" \
    '1:REFUSED: /srv/deploy-test/es-src-cases/src-app-owned/app/missing/.. has a .. part'
ln -s -- /srv/deploy-test/es-src-cases/src-app-owned/app/keep /srv/deploy-test/es-src-cases/src-app-owned/app/via || exit 1
OUT="$( (give_nobody /srv/deploy-test/es-src-cases/src-app-owned/app/via/missing) 2>&1)"
equals 'give_nobody refuses a path under a link root owns' "$?:${OUT}" \
    '1:REFUSED: /srv/deploy-test/es-src-cases/src-app-owned/app/via/missing is in a directory root does not own'
rm -- /srv/deploy-test/es-src-cases/src-app-owned/app/via || exit 1
give_nobody /srv/deploy-test/es-src-cases/src-app-owned/app/lib/driver /srv/deploy-test/es-src-cases/src-app-owned/app/lib/*.sh \
    /srv/deploy-test/es-src-cases/src-app-owned/app/lib /srv/deploy-test/es-src-cases/src-app-owned/app
OUT="$( (give_nobody /srv/deploy-test/es-src-cases/src-app-owned/app/lib/driver) 2>&1)"
equals 'give_nobody refuses a path in a directory nobody already owns' "$?:${OUT}" \
    '1:REFUSED: /srv/deploy-test/es-src-cases/src-app-owned/app/lib/driver is in a directory root does not own'
OUT="$( (give_nobody /srv/deploy-test/es-src-cases/src-app-owned/app/keep/missing) 2>&1)"
equals 'give_nobody refuses a path whose parent is root'"'"'s but whose grandparent nobody owns' "$?:${OUT}" \
    '1:REFUSED: /srv/deploy-test/es-src-cases/src-app-owned/app/keep/missing is in a directory root does not own'
OUT="$(as_nobody bash -- /srv/deploy-test/es-src-cases/src-app-owned/app/lib/driver 2>&1)"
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
OUT="$(as_nobody bash -- /srv/deploy-test/es-src-cases/src-old-command/root/scripts/lib/driver 2>&1)"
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
OUT="$(as_nobody bash -- /srv/deploy-test/es-src-cases/src-lib-app-owned/mixed/lib/driver 2>&1)"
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
OUT="$(as_nobody bash -- /srv/deploy-test/es-src-cases/src-group-writable/gw/lib/driver 2>&1)"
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
OUT="$(as_nobody bash -- /srv/deploy-test/es-src-cases/src-symlink/sl/lib/driver 2>&1)"
RC=$?
contains 'a driver that is a symlink is refused, even to a root file' "${OUT}" \
    "REFUSED: /srv/deploy-test/es-src-cases/src-symlink/sl/lib/driver is a symlink, ${REFUSAL}"
absent 'before anything past the libs runs (symlink)' "${OUT}" 'LIBS SOURCED'
equals 'and exits 1 (symlink)' "${RC}" '1'

if [ "${fails}" -ne 0 ]; then printf 'src-test.sh: %s FAILED\n' "${fails}" >&2; exit 1; fi
printf 'src-test.sh: all passed\n'
