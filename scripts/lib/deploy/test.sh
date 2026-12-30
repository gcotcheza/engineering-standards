#!/usr/bin/env bash
# Guards scripts/lib/deploy/: every function, every sentence and every header hash,
# against fakes in a temp directory. DEPLOY_LIB_DIR=<copy> reads that copy's text; what runs is always beside test.sh.
#
#   scripts/lib/deploy/test.sh
#   <copy of scripts/lib/deploy with one line changed>/test.sh   the red proofs
#   DEPLOY_LIB_TEST_TMP=/srv/worker-scratch/<lane> scripts/lib/deploy/test.sh   absolute work dir parent
#
# It reads no checkout, runs no docker, no gh and no heavy-work. Fixture commits run the
# real fleet hook (S1); the hook canary reads its log, so the suite runs as root.
# FAKE_CALLS strings stay single-quoted on purpose: the driver eval's them. WORK defaults to
# /srv/worker-scratch (root 755, exec), never TMPDIR: summary.sh refuses /tmp and /run is noexec.
# It carries a kind=lane .fleet-scratch label, so the scratch lint knows whose it is (card 537).
# shellcheck disable=SC2016
set -uo pipefail

[ "$(id -u)" = 0 ] || { printf 'lib test.sh commits through the fleet hook: run it as root (advisor ruling 2026-10-03)\n' >&2; exit 1; }
[ -z "${LIB_TEST_ROOT_PROBE:-}" ] || { printf 'PAST THE ROOT CHECK\n'; exit 3; }

# The driver is test-bin/lib/driver, run only from root-owned copies beside the libs it sources; every fake
# is a committed file under test-bin/<case>/ run by its literal path (decision: deploy-lib-driver-runs-from-a-fixed-root-copy).
# shellcheck source-path=SCRIPTDIR source=driver-copy.sh
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/driver-copy.sh"
under_driver_lock "${BASH_SOURCE[0]}" "$@"
PR_NUMBER=73
MISSING_SHA=0000000000000000000000000000000000000001

fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }

contains() {
    case "$2" in
        *"$3"*) pass "$1" ;;
        *) fail "$1 — no [$3] in:"$'\n'"$2" ;;
    esac
}

absent() {
    case "$2" in
        *"$3"*) fail "$1 — [$3] is there and must not be:"$'\n'"$2" ;;
        *) pass "$1" ;;
    esac
}

equals() {
    if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi
}

matches() {
    if grep -qE "$3" <<<"$2"; then pass "$1"; else fail "$1 — [$2] does not match /$3/"; fi
}

WORK_PARENT="${DEPLOY_LIB_TEST_TMP:-/srv/worker-scratch}"
case "${WORK_PARENT}" in /*) ;; *) printf 'DEPLOY_LIB_TEST_TMP must be an absolute path: %s\n' "${WORK_PARENT}" >&2; exit 1 ;; esac
WORK="$(mktemp -d -p "${WORK_PARENT}" deploy-lib-test.XXXXXXXX)" || { printf 'cannot make a work directory under %s\n' "${WORK_PARENT}" >&2; exit 1; }
trap 'rm -rf "${WORK:?}"' EXIT
# as_nobody's 60 s bound runs beside the suite and is read at its end.
{ as_nobody /usr/bin/sleep 75; printf '%s\n' "$?" >"${WORK}/bound-rc"; } </dev/null >/dev/null 2>&1 &
BOUND_PID=$!
# The lane label the scratch lint accepts for a lane with no PR (card 537); FLEET_SCRATCH_OWNER is its seam.
SCRATCH_LABEL="$(printf 'kind=lane\ncard=537\nowner=%s' "${FLEET_SCRATCH_OWNER:-pv}")"
printf '%s\n' "${SCRATCH_LABEL}" >"${WORK}/.fleet-scratch" || { printf 'cannot label the work directory %s\n' "${WORK}" >&2; exit 1; }
GHE_WORKFLOW='name: ci'$'\n''on: [push, workflow_dispatch]'
GHE_WSUM="$(printf '%s\n' "${GHE_WORKFLOW}" | sha256sum | cut -d' ' -f1)"
DEVNULL_BEFORE="$(stat -c '%a %u %g %F' /dev/null)"

git_at() { git -C "$ROOT" -c user.name=t -c user.email=t@example.invalid "$@"; }
# The git-config cases copy a test-bin/bait/ program where the config names it; a run marks <its path>-ran.
ran_or_not() { [ -e "$1" ] && printf ran || printf 'never ran'; }

# S1: fixture commits go through the real fleet hook; bracketed letters keep these lines off their own list.
# What is covered, and the loud false positives (merge's no-stat flag, a dash-n in a message): docs/DECISIONS.md.
HOOK_BYPASS='--no[-]v(e(r(i(fy?)?)?)?)?([^A-Za-z-]|$)|HUSK[Y]=0|GIT_CONFI[G]_[A-Z0-9_]+|(^|[^A-Za-z0-9_])HOM[E]=|XDG_CONFIG_HOM[E]=|commit-tre[e]|fast-impor[t]|hash-objec[t][^;|&]*[[:space:]]-[A-Za-z]*w|(commi[t]|merg[e])[^;|&]*[[:space:]]-[A-Za-z]*n[A-Za-z]*([[:space:]]|$)'
HOOK_BYPASS_ANY_CASE='core[.]hooks[p]ath'
scan_bypasses() {
    local joined any_case
    joined="$(awk '{ if (buf == "") start = NR; if (sub(/\\$/, "")) { buf = buf $0 " "; next } print start ":" buf $0; buf = "" } END { if (buf != "") print start ":" buf }' "$1")" || return 2
    BYPASSES="$(printf '%s\n' "${joined}" | grep -E -- "$2")"
    case $? in 0|1) ;; *) return 2 ;; esac
    any_case="$(printf '%s\n' "${joined}" | grep -iE -- "$3")"
    case $? in 0|1) ;; *) return 2 ;; esac
    BYPASSES+=$'\n'"${any_case}"
}
scan_bypasses "${BASH_SOURCE[0]}" "${HOOK_BYPASS}" "${HOOK_BYPASS_ANY_CASE}" \
    || fail "the hook-bypass scan could not read ${BASH_SOURCE[0]} or run its grep"
absent 'no fixture skips the fleet hook (S1)' "${BYPASSES}" ':'
scan_bypasses "${BASH_SOURCE[0]}" '(' "${HOOK_BYPASS_ANY_CASE}" 2>/dev/null
equals 'a broken grep in the bypass scan fails it' "$?" 2
scan_bypasses "${BASH_SOURCE[0]}" "${HOOK_BYPASS}" '(' 2>/dev/null
equals 'a broken any-case grep in the bypass scan fails it' "$?" 2
scan_bypasses "${BASH_SOURCE[0]}.missing" "${HOOK_BYPASS}" "${HOOK_BYPASS_ANY_CASE}" 2>/dev/null
equals 'an unreadable file in the bypass scan fails it' "$?" 2
printf 'echo ok\n%s=/root git status \\\n' HOME >"${WORK}/scan-last-line"
scan_bypasses "${WORK}/scan-last-line" "${HOOK_BYPASS}" "${HOOK_BYPASS_ANY_CASE}"
matches 'a bypass on a backslash-ended last line is caught' "${BYPASSES}" '^2:HOM[E]=/root git status'
printf 'echo ok\ngit status \\\n' >"${WORK}/scan-last-line-clean"
scan_bypasses "${WORK}/scan-last-line-clean" "${HOOK_BYPASS}" "${HOOK_BYPASS_ANY_CASE}"
absent 'a clean backslash-ended last line passes the bypass scan' "${BYPASSES}" ':'
# Line 1 matches, then ~1.4 MB more: a piped grep -q would quit early and SIGPIPE the
# writer (card 745). The helper runs in a subshell; only its verdict word is counted.
BIG="needle$(printf '\nfiller%.0s' {1..200000})"
equals 'matches sees a match on line 1 of a big output' "$( (matches x "${BIG}" 'needle') 2>/dev/null | grep -c '^ok ')" 1

flock -n /srv/deploy-test/es-driver.lock true
equals 'another root run cannot take /srv/deploy-test/es-driver.lock while this one holds it' "$?" 1
equals 'the lock is a root file with mode 600' "$(stat -c '%u %a %F' -- /srv/deploy-test/es-driver.lock)" '0 600 regular empty file'
OUT="$(root_lock "${WORK}/lock-new" 2>&1)"
equals 'root_lock makes a lock that is not there' "$?:${OUT}:$(stat -c '%u %a %F' -- "${WORK}/lock-new")" '0::0 600 regular empty file'
: >"${WORK}/lock-mode" && chmod 644 -- "${WORK}/lock-mode" && ln -s -- "${WORK}/lock-new" "${WORK}/lock-link"
OUT="$(root_lock "${WORK}/lock-mode" 2>&1)"
equals 'root_lock refuses a file with another mode' "$?:${OUT}" "1:REFUSED: ${WORK}/lock-mode is not a regular file owned by root with mode 600"
OUT="$(root_lock "${WORK}/lock-link" 2>&1)"
equals 'root_lock refuses a link to a lock' "$?:${OUT}" "1:REFUSED: ${WORK}/lock-link is not a regular file owned by root with mode 600"

root_dir /srv/deploy-test 755 || exit 1
root_dir /srv/deploy-test/es-driver 700 || exit 1
rm -f -- /srv/deploy-test/es-driver/driver /srv/deploy-test/es-driver/summary.sh /srv/deploy-test/es-driver/resolve.sh \
    /srv/deploy-test/es-driver/ledger.sh /srv/deploy-test/es-driver/preflight.sh /srv/deploy-test/es-driver/cleanup.sh
copy_driver /srv/deploy-test/es-driver 700
# The stat check and the cmp are guards: each refuses here, then the copy is made afresh.
mkdir -m 755 -- "${WORK}/rd-mode" && ln -s -- "${WORK}/rd-mode" "${WORK}/rd-link"
OUT="$(root_dir "${WORK}/rd-mode" 700 2>&1)"
equals 'root_dir refuses a directory with another mode' "$?:${OUT}" "1:REFUSED: ${WORK}/rd-mode is not a real directory owned by root with mode 700"
OUT="$(root_dir "${WORK}/rd-link" 755 2>&1)"
equals 'root_dir refuses a link to a directory' "$?:${OUT}" "1:REFUSED: ${WORK}/rd-link is not a real directory owned by root with mode 755"
root_dir /srv/deploy-test/es-driver 700 || exit 1
printf '\n' >>/srv/deploy-test/es-driver/driver
OUT="$( (same_as_committed /srv/deploy-test/es-driver) 2>&1)"
equals 'a root copy of the driver that differs by one byte is refused' "$?:${OUT}" '1:REFUSED: /srv/deploy-test/es-driver/driver differs from test-bin/lib/driver'
copy_driver /srv/deploy-test/es-driver 700
root_dir /srv/deploy-test/es-driver 700 || exit 1
printf '\n' >>/srv/deploy-test/es-driver/ledger.sh
OUT="$( (same_as_committed /srv/deploy-test/es-driver) 2>&1)"
equals 'a root copy of a lib that differs by one byte is refused' "$?:${OUT}" "1:REFUSED: /srv/deploy-test/es-driver/ledger.sh differs from ${SCRIPT_DIR}/ledger.sh"
copy_driver /srv/deploy-test/es-driver 700
# Card 1663: LIB_DIR may be a copy a uid-65534 process edits; a one-byte edit there never reaches what root runs.
mkdir -m 700 -- "${WORK}/lib-edited" && cp -p -- "${SCRIPT_DIR}"/{summary,resolve,ledger,preflight,cleanup}.sh "${WORK}/lib-edited/" || exit 1
printf '\n' >>"${WORK}/lib-edited/ledger.sh"
OUT="$( (LIB_DIR="${WORK}/lib-edited" copy_driver /srv/deploy-test/es-driver 700; LIB_DIR="${WORK}/lib-edited" same_as_committed /srv/deploy-test/es-driver
    cmp -s -- "${SCRIPT_DIR}/ledger.sh" /srv/deploy-test/es-driver/ledger.sh && printf 'THE ROOT COPY IS THE TREE BESIDE test.sh') 2>&1)"
equals 'an edited lib under test (LIB_DIR) is neither copied to nor compared with the root copy' "$?:${OUT}" '0:THE ROOT COPY IS THE TREE BESIDE test.sh'
copy_driver /srv/deploy-test/es-driver 700

# A checkout on L, origin/main on the merge M of the pull request head H. Nothing
# here is a real checkout: every path is under mktemp -d.
# Each case copies a repository built once per kind, so a run commits through the fleet hook
# a handful of times, not once per case — see docs/DECISIONS.md.
fixture_template() {
    local ROOT="${WORK}/.template-$1"
    [ -d "${ROOT}" ] && return 0
    mkdir -p "${ROOT}/app"
    git init -q -b main "${ROOT}"
    printf 'base\n' >"${ROOT}/app/base.txt"
    mkdir -p "${ROOT}/.github/workflows"
    printf '%s\n' "${GHE_WORKFLOW}" >"${ROOT}/.github/workflows/ci.yml"
    git_at add app/base.txt .github/workflows/ci.yml
    git_at commit -q -m base

    git_at checkout -q -b pr
    printf 'feature\n' >"${ROOT}/app/feature.txt"
    git_at add app/feature.txt
    git_at commit -q -m feature

    git_at checkout -q main
    if [ "$1" = 'trees-differ' ]; then
        git_at merge -q --no-ff --no-commit pr >/dev/null 2>&1
        printf 'smuggled\n' >"${ROOT}/app/smuggled.txt"
        git_at add app/smuggled.txt
        git_at commit -q -m merge
    else
        git_at merge -q --no-ff -m merge pr
    fi

    git_at checkout -q -b side main^1
    printf 'side\n' >"${ROOT}/app/side.txt"
    git_at add app/side.txt
    git_at commit -q -m side
    git_at update-ref refs/fixture/side HEAD
    git_at checkout -q main
    git_at branch -q -D side
}

fixture() {
    CASE="${WORK}/$1"
    ROOT="${CASE}/root"
    LEDGER="${CASE}/ledger"
    LOGS="${CASE}/logs"
    mkdir -p "${LOGS}"
    : >"${LEDGER}"

    fixture_template "${2:-plain}"
    cp -a "${WORK}/.template-${2:-plain}" "${ROOT}"
    LIVE_SHA="$(git_at rev-parse main^1)"
    LIVE_SHORT="$(git_at rev-parse --short main^1)"
    HEAD_SHA="$(git_at rev-parse pr)"
    MERGE_SHA="$(git_at rev-parse main)"
    FIXTURE_SIDE_SHA="$(git_at rev-parse refs/fixture/side)"
    git_at update-ref -d refs/fixture/side

    git clone -q --bare "${ROOT}" "${CASE}/origin.git"
    git_at remote add origin "${CASE}/origin.git"
    git_at reset -q --hard "${LIVE_SHA}"
    git_at fetch -q origin

    printf '{"headRefOid":"%s","mergeCommit":{"oid":"%s"},"state":"MERGED"}\n' \
        "${HEAD_SHA}" "${MERGE_SHA}" >"${CASE}/gh.json"
    printf '%s ci 2026-09-18T20:00:00Z 0 -\n%s e2e 2026-09-18T20:30:00Z 0 -\n' \
        "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
}

# run_lib <calls>: the root copy of the driver evals <calls> with every seam on a committed fake.
run_lib() {
    lib_env "$1"
    same_as_committed /srv/deploy-test/es-driver
    OUT="$(env "${LIB_ENV[@]}" bash -- /srv/deploy-test/es-driver/driver 2>&1)"
    RC=$?
    lib_done
}
# run_lib_within <seconds> <calls>: run_lib, stopped by timeout after <seconds>.
run_lib_within() {
    lib_env "$2"
    same_as_committed /srv/deploy-test/es-driver
    OUT="$(timeout "$1" env "${LIB_ENV[@]}" bash -- /srv/deploy-test/es-driver/driver 2>&1)"
    RC=$?
    lib_done
}
# lib_env <calls>: LIB_ENV, the environment of one driver run. FAKE_CASE carries data, never a program.
lib_env() {
    ARGVFILE="${CASE}/gh-argv.log"
    REAPARGV="${CASE}/reap-argv.log"
    LIB_ENV=(
        FAKE_CASE="${CASE}"
        FAKE_GIT_HANG_ON="${GIT_HANG_ON-}"
        FAKE_GH_JSON="${CASE}/gh.json"
        FAKE_GH_FAIL="${GH_FAIL:-}"
        FAKE_GH_ARGV_LOG="${ARGVFILE}"
        FAKE_GHE_DIR="${CASE}/ghe-fake"
        FAKE_GHE_RC="${GHE_RC-0}"
        FAKE_GHE_RUNS_RC="${GHE_RUNS_RC-0}"
        DEPLOY_GITHUB_E2E_DIR="${CASE}/ghe"
        DEPLOY_GITHUB_E2E_TOKEN="${GHE_TOKEN_PATH:+${GHE_TOKEN_PATH}}"
        FAKE_HEAVY_STATUS="${HEAVY_STATUS:-free}"
        FAKE_PR="${PR_NUMBER}"
        FAKE_BY_HAND="${BY_HAND:-0}"
        FAKE_BEFORE="${LIVE_SHORT}"
        FAKE_CALLS="$1"
        EXTRA_DONE="${EXTRA:-}"
        DEPLOY_ROOT="${ROOT}"
        DEPLOY_RECORD_ROOT="${CASE}/records"
        DEPLOY_GIT="git -C ${ROOT}"
        DEPLOY_GIT_AS="${SCRIPT_DIR}/test-bin/lib/git-as"
        DEPLOY_APP_USER="${APP_USER_SEAM-root}"
        DEPLOY_GH="${SCRIPT_DIR}/test-bin/lib/gh"
        DEPLOY_HEAVY="${SCRIPT_DIR}/test-bin/lib/heavy-work"
        DEPLOY_LEDGER="${LEDGER}"
        DEPLOY_WT_GIT="${WT_GIT_SEAM-git}"
        DEPLOY_REAP="${REAP_SEAM-${SCRIPT_DIR}/test-bin/lib/reap}"
        DEPLOY_DOCKER="${DOCKER_SEAM-${SCRIPT_DIR}/test-bin/lib/docker}"
        DEPLOY_PROC_ROOT="${PROC_ROOT_SEAM-${CASE}/proc}"
        DEPLOY_ROOT_UID="${ROOT_UID_SEAM-61234}"
        FAKE_REAP_ARGV_LOG="${REAPARGV}"
        FAKE_REAP_DRY_OUT="${REAP_DRY_OUT-candidates: 0  set: ${EMPTY_SET}  kept: 0  errors: 0}"
        FAKE_REAP_DRY_RC="${REAP_DRY_RC-0}"
        FAKE_REAP_APPLY_OUT="${REAP_APPLY_OUT-reaped: 1  kept: 0}"
        FAKE_REAP_APPLY_RC="${REAP_APPLY_RC-0}"
        FAKE_DOCKER_IDS="${DOCKER_IDS-}"
        FAKE_DOCKER_MOUNTS="${DOCKER_MOUNTS-}"
        FAKE_DOCKER_RC="${DOCKER_RC-0}"
        FAKE_DOCKER_DIRTY="${DOCKER_DIRTY-}"
        FLEET_DEPLOY_REPO="${REPO_OVERRIDE-gcotcheza/fixture}"
        FLEET_DEPLOY_MERGE_SHA="${MERGE_SHA_ENV:+${MERGE_SHA_ENV}}"
        GATE_SUITE_PASSED="${SUITE_PASSED_ENV:+${SUITE_PASSED_ENV}}"
        GATE_ARMED="${ARMED_ENV:+1}"
        DEPLOY_SUCCEEDED="${SUCCEEDED_ENV:+1}"
        DEPLOY_LOG_DIR="${LOG_DIR_SEAM-${LOGS}}"
        DEPLOY_LOG_ROOT="${LOG_DIR_SEAM+${CASE}/logroot}"
    )
}
lib_done() {
    LOGFILE="$(find "${LOGS}" "${CASE}/logroot" -name '*.log' -printf '%T@ %p\n' 2>/dev/null \
        | sort -rn | head -1 | cut -d' ' -f2-)"
    BY_HAND=''
    GH_FAIL=''
    EXTRA=''
    HEAVY_STATUS=''
    # Unset, not emptied: a case that assigns an empty seam means "the deploy assigned
    # none", which is a different thing from a case that never mentioned it.
    unset WT_GIT_SEAM REAP_SEAM DOCKER_SEAM PROC_ROOT_SEAM ROOT_UID_SEAM APP_USER_SEAM
    unset REAP_DRY_OUT REAP_DRY_RC REAP_APPLY_OUT REAP_APPLY_RC
    unset DOCKER_IDS DOCKER_MOUNTS DOCKER_RC DOCKER_DIRTY
    unset GHE_RC GHE_RUNS_RC GIT_HANG_ON
}

# The one not-green refusal, written out once: it names the kind that is missing, what
# every row says, and the three routes — without claiming any project's flag exists.
ROUTES='a commit is gated before it is merged, and once it is in main only a route the gate documents for that (a base override, where it has one) can gate it — or deploy with --gated-by-hand, which records this as ungated.'
no_green() { printf 'REFUSED: the ledger holds no green %s for %s (%s): %s' "$1" "${2:0:7}" "$3" "${ROUTES}"; }

# The row count of a ledger a refusal may have left un-created.
rows() { if [ -s "$1" ]; then wc -l <"$1"; else printf '0'; fi; }

# Every writer case arms the way a gate does: the git seam first, then the sha.
armed() { printf "GATE_LEDGER_GIT='git -C %s'; gate_ledger_arm; %s" "${ROOT}" "$1"; }

BY_HAND=''
GH_FAIL=''
EXTRA=''
unset LOG_DIR_SEAM REPO_OVERRIDE GHE_TOKEN_PATH
MERGE_SHA_ENV=''
SUITE_PASSED_ENV=''
ARMED_ENV=''
SUCCEEDED_ENV=''
HEAVY_STATUS=''

# --- 0. fixture commits run the real fleet hook, and it is seen to run (backlog 264) ---
HOOK_LOG=/var/log/fleet-secrets-check.log
clean_lines() {
    if [ -r "${HOOK_LOG}" ]; then grep -c ' caller=root .*result=clean$' "${HOOK_LOG}" || true
    else printf 'unreadable'; fi
}
grew() {
    case "$2$3" in
        *[!0-9]*|'') fail "$1 — ${HOOK_LOG} could not be counted (before [$2], after [$3])" ;;
        *) if [ "$3" -gt "$2" ]; then pass "$1 ($2 -> $3)"; else fail "$1 — stayed at $2 -> $3"; fi ;;
    esac
}
SUITE_CLEAN_BEFORE="$(clean_lines)"

# App users are capped at 30 hook calls a minute and this suite makes about 250.
# A PATH with no id on it: the root check reads an empty uid, which is not 0.
OUT="$(PATH=/nonexistent LIB_TEST_ROOT_PROBE=1 /bin/bash -- "${SCRIPT_DIR}/test.sh" 2>&1)"
RC=$?
contains 'a run that is not root is refused, naming the ruling' "${OUT}" \
    'lib test.sh commits through the fleet hook: run it as root (advisor ruling 2026-10-03)'
equals 'and the refusal exits' "RC=${RC}" 'RC=1'
absent 'and nothing past the check runs' "${OUT}" 'PAST THE ROOT CHECK'
OUT="$(LIB_TEST_ROOT_PROBE=1 bash -- "${SCRIPT_DIR}/test.sh" 2>&1)"
RC=$?
equals 'a leaked probe variable can never pass a gate' "RC=${RC}" 'RC=3'

# Card 1663: check.sh's root tree is archived from a root store and must name the sha it was asked for.
fixture root-tree
git_at tag -a -m 'root tree fixture' root-tree-tag HEAD || exit 1
TAG_SHA="$(git_at rev-parse root-tree-tag)"
OUT="$( (root_tree_at "${ROOT}" "${TAG_SHA}" "${WORK}/rt-tag") 2>&1)"
equals 'a sha whose archive names another commit (an annotated tag) is refused' "$?:${OUT}" \
    "1:REFUSED: the archive of ${TAG_SHA} does not name that commit, so no tree is made from it"
equals 'and no tree is made' "$(ls -A -- "${WORK}/rt-tag")" $'head.tar\nstore.git'
OUT="$( (root_tree_at "${ROOT}" "$(git_at rev-parse HEAD)" "${WORK}/rt-head") 2>&1)"
equals 'the head sha makes a tree' "$?:${OUT}" '0:'
equals 'and it holds exactly the commit'"'"'s files, each owned by root' \
    "$(find "${WORK}/rt-head/tree" -type f -printf '%P %u\n' | sort)" "$(git_at ls-tree -r --name-only HEAD | sed 's/$/ root/' | sort)"
equals 'and nothing in it is group- or other-writable' "$(find "${WORK}/rt-head/tree" -perm /022 | wc -l)" 0
RT_HEAD="$(git_at rev-parse HEAD)"
OUT="$( (root_tree_at "${ROOT}" "${RT_HEAD%?}g" "${WORK}/rt-nonhex") 2>&1)"
equals 'a 40-character sha with a non-hex character is refused' "$?:${OUT}" "1:REFUSED: ${RT_HEAD%?}g is not a full 40-hex sha"
equals 'and nothing is made for it' "$(ls -A -- "${WORK}/rt-nonhex" 2>/dev/null)" ''
OUT="$( (root_tree_at "${ROOT}" "${RT_HEAD%?}" "${WORK}/rt-short") 2>&1)"
equals 'a 39-hex sha is refused' "$?:${OUT}" "1:REFUSED: ${RT_HEAD%?} is not a full 40-hex sha"
equals 'and nothing is made for the short one' "$(ls -A -- "${WORK}/rt-short" 2>/dev/null)" ''
# check.sh's gate_root_tree, read out of check.sh beside this tree, refuses a HEAD that is not the armed commit.
sed -n '/^gate_root_tree() {$/,/^}$/p' "${SCRIPT_DIR}/../../check.sh" >"${WORK}/gate-root-tree.sh" || exit 1
OUT="$( (unset GATE_ROOT_TREE REPO_ROOT
    # shellcheck source=/dev/null  # the function text was cut from check.sh just above, so no file is there to follow
    . "${WORK}/gate-root-tree.sh" && GIT=git_at GATE_ARMED_SHA=0000000000000000000000000000000000000000 gate_root_tree; printf 'RC=%s TREE=%s\n' "$?" "${GATE_ROOT_TREE:-}") 2>&1)"
equals 'gate_root_tree refuses a HEAD that is not the armed commit, and makes no tree' "${OUT}" \
    "REFUSED: HEAD is ${RT_HEAD}, not the commit this gate armed on (0000000000000000000000000000000000000000)"$'\nRC=1 TREE='

fixture hook-canary
CANARY_BEFORE="$(clean_lines)"
printf 'canary\n' >"${ROOT}/app/canary.txt"
git_at add app/canary.txt
git_at commit -q -m canary
grew 'a clean fixture commit reaches the real checker as root' "${CANARY_BEFORE}" "$(clean_lines)"

PLANTED="ghp_$(tr -dc A-Za-z0-9 </dev/urandom | head -c36)"
printf 'token = "%s"\n' "${PLANTED}" >"${ROOT}/app/planted.txt"
git_at add app/planted.txt
CANARY_HEAD="$(git_at rev-parse HEAD)"
OUT="$(git_at commit -q -m planted 2>&1)"
RC=$?
contains 'a planted token is refused by the hook' "${OUT}" 'BLOCKED by secrets guard (gitleaks)'
absent 'and the refusal is a non-zero exit' "RC=${RC}" 'RC=0'
equals 'and no commit is made' "$(git_at rev-parse HEAD)" "${CANARY_HEAD}"
case "${OUT}" in
    *"${PLANTED}"*) fail 'the hook printed the token it caught (S2)' ;;
    *) pass 'and the hook never prints the token it caught' ;;
esac

# --- 0b. the work directory carries its lane label (card 537) -------------------
equals 'the work directory carries its lane label' "$(cat "${WORK}/.fleet-scratch" 2>&1)" \
    $'kind=lane\ncard=537\nowner='"${FLEET_SCRATCH_OWNER:-pv}"

# --- 1. the vendoring header on every lib file --------------------------------
VERSION_DECLARED="$(head -1 "${LIB_DIR}/VERSION")"
matches 'VERSION is a date, with an optional same-day serial' "${VERSION_DECLARED}" '^[0-9]{4}-[0-9]{2}-[0-9]{2}(\.[0-9]+)?$'
EMPTY_SET="$(printf '' | sha256sum | cut -d' ' -f1)"
for f in summary resolve ledger preflight cleanup compose literal ownership base config-cache judge; do
    line1="$(head -1 "${LIB_DIR}/${f}.sh")"
    body="$(tail -n +2 "${LIB_DIR}/${f}.sh" | sha256sum | cut -d' ' -f1)"
    equals "${f}.sh header" "${line1}" "# fleet-deploy-lib ${VERSION_DECLARED} sha256:${body}"
done

# --- 1b. -R: the fake rejects a missing repo; REPO comes from FLEET_DEPLOY_REPO alone, never
#            from origin; FLEET_DEPLOY_MERGE_SHA must be gh's merge commit (backlog 317) ---
fixture fake-gh-strict
run_lib 'out=$("$GH" pr view 73 --json state 2>&1); rc=$?; printf "RC=%s MSG=%s\n" "$rc" "$out" >&3'
contains 'the fake gh itself rejects a call with no -R' "${OUT}" \
    'RC=1 MSG=gh: no repository resolved (use -R owner/repo)'

fixture repo-from-env
run_lib 'resolve'
contains 'resolve passes FLEET_DEPLOY_REPO to gh as -R' "$(cat "${ARGVFILE}")" '-R gcotcheza/fixture'
contains 'and resolves' "${OUT}" \
    "RESOLVED #73 head ${HEAD_SHA:0:7} merge ${MERGE_SHA:0:7} is origin/main, trees identical"

fixture repo-unset
git_at config remote.origin.url 'git@github.com:gcotcheza/fixture.git'
REPO_OVERRIDE=''
run_lib 'resolve'
unset REPO_OVERRIDE
contains 'with FLEET_DEPLOY_REPO unset it refuses, though origin names a GitHub repository' "${OUT}" \
    "REFUSED: FLEET_DEPLOY_REPO is unset: root names the repository, never the checkout's origin. Deploy with: fleet-deploy <app> <PR#>"
absent 'and gh is never called' "$(cat "${ARGVFILE}" 2>/dev/null)" 'pr view'
absent 'resolve.sh never reads the origin URL' "$(cat "${LIB_DIR}/resolve.sh")" 'get-url'

fixture repo-malformed
REPO_OVERRIDE='gcotcheza/a/b'
run_lib 'resolve'
unset REPO_OVERRIDE
contains 'a FLEET_DEPLOY_REPO that is not owner/repo is refused' "${OUT}" \
    "REFUSED: FLEET_DEPLOY_REPO 'gcotcheza/a/b' is not owner/repo."
absent 'and gh is never called with it' "$(cat "${ARGVFILE}" 2>/dev/null)" 'pr view'

fixture merge-sha-matches
MERGE_SHA_ENV="${MERGE_SHA}"
run_lib 'resolve'
MERGE_SHA_ENV=''
contains 'FLEET_DEPLOY_MERGE_SHA equal to gh'"'"'s merge commit resolves' "${OUT}" \
    "RESOLVED #73 head ${HEAD_SHA:0:7} merge ${MERGE_SHA:0:7} is origin/main, trees identical"

fixture merge-sha-differs
MERGE_SHA_ENV="${HEAD_SHA}"
run_lib 'resolve'
MERGE_SHA_ENV=''
contains 'FLEET_DEPLOY_MERGE_SHA other than gh'"'"'s merge commit is refused' "${OUT}" \
    "REFUSED: gh names merge commit ${MERGE_SHA} for PR #73, not ${HEAD_SHA}, the one fleet-deploy exported scripts/ at."
absent 'and nothing resolves' "${OUT}" 'RESOLVED #73'

# --- 1c. the self-location guard: root runs no copy anyone else can write (backlog 317) ---
# The five refusals run as nobody in src-test.sh (scripts/check.sh step 11b); the three runs stay here.
SRC_TEST_CASES='src-app-owned src-lib-app-owned src-group-writable src-symlink src-old-command'
# shellcheck disable=SC2086
printf 'skip %s src-* cases dropped from this suite, run as nobody by src-test.sh: %s\n' "$(printf '%s\n' ${SRC_TEST_CASES} | grep -c .)" "${SRC_TEST_CASES}"

fixture src-root-700
src_case src-root-700
root_dir /srv/deploy-test/es-src-cases/src-root-700/r700 700 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-root-700/r700/lib 700 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-root-700/r700/lib 700
lib_env 'say "RAN FROM ROOT 700"'
same_as_committed /srv/deploy-test/es-src-cases/src-root-700/r700/lib
OUT="$(env "${LIB_ENV[@]}" bash -- /srv/deploy-test/es-src-cases/src-root-700/r700/lib/driver 2>&1)"
RC=$?
lib_done
contains 'a copy in a root 700 directory runs' "${OUT}" 'RAN FROM ROOT 700'

fixture src-inside-root
src_case src-inside-root
ROOT=/srv/deploy-test/es-src-cases/src-inside-root/root
root_dir /srv/deploy-test/es-src-cases/src-inside-root/root 755 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-inside-root/root/scripts 755 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-inside-root/root/scripts/lib 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-inside-root/root/scripts/lib 755
lib_env 'say "RAN INSIDE ROOT"'
same_as_committed /srv/deploy-test/es-src-cases/src-inside-root/root/scripts/lib
OUT="$(env "${LIB_ENV[@]}" bash -- /srv/deploy-test/es-src-cases/src-inside-root/root/scripts/lib/driver 2>&1)"
RC=$?
lib_done
contains 'a root-owned copy inside ROOT is refused when ROOT is known' "${OUT}" \
    "REFUSED: ${ROOT}/scripts/lib is at or inside ROOT ${ROOT}, so root does not run it. Deploy with: fleet-deploy <app> <PR#>"
absent 'and nothing after deploy_log_open runs' "${OUT}" 'RAN INSIDE ROOT'

# A driver run by a relative path finds its own directory, never a CDPATH decoy (card 532).
# The driver's later cd to ROOT makes deploy_log_open refuse that path anyway, so this asserts the first check.
fixture src-cdpath
src_case src-cdpath
root_dir /srv/deploy-test/es-src-cases/src-cdpath/r700 700 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-cdpath/r700/lib 700 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-cdpath/decoy 755 || exit 1
root_dir /srv/deploy-test/es-src-cases/src-cdpath/decoy/lib 755 || exit 1
copy_driver /srv/deploy-test/es-src-cases/src-cdpath/r700/lib 700
lib_env 'say "RAN UNDER CDPATH"'
same_as_committed /srv/deploy-test/es-src-cases/src-cdpath/r700/lib
cd -- /srv/deploy-test/es-src-cases/src-cdpath/r700 || exit 1
OUT="$(CDPATH=/srv/deploy-test/es-src-cases/src-cdpath/decoy env "${LIB_ENV[@]}" bash -- lib/driver 2>&1)"
RC=$?
cd -- "${WORK}" || exit 1
lib_done
contains 'a root copy run by a relative path under a CDPATH decoy passes the check at source time' "${OUT}" 'LIBS SOURCED'
absent 'and no check walks into the decoy' "${OUT}" /srv/deploy-test/es-src-cases/src-cdpath/decoy

# The libs a run uses are the root copy's, never the checkout's (decision: deploy-lib-driver-runs-from-a-fixed-root-copy).
fixture driver-sources-the-copy
run_lib 'shopt -s extdebug; for f in deploy_src_root_only resolve gated refuse_if_dirty deploy_cleanup; do declare -F "$f"; done >&3'
equals 'every lib the driver sources is read from /srv/deploy-test/es-driver' \
    "$(grep -c ' /srv/deploy-test/es-driver/[a-z]*\.sh$' <<<"${OUT}")" 5

# --- 2. resolve ----------------------------------------------------------------
fixture resolved
run_lib 'resolve'
contains 'a merged PR whose merge is the tip resolves' "${OUT}" \
    "RESOLVED #73 head ${HEAD_SHA:0:7} merge ${MERGE_SHA:0:7} is origin/main, trees identical"
contains 'the gh json goes to the log, not the summary' "$(cat "${LOGFILE}")" '"state":"MERGED"'
absent 'the gh json is not a summary line' "${OUT}" '"state":"MERGED"'

fixture not-merged
sed -i 's/"MERGED"/"OPEN"/' "${CASE}/gh.json"
run_lib 'resolve'
contains 'an unmerged PR is refused' "${OUT}" \
    "REFUSED: PR #73 is OPEN, not MERGED. Only a merged pull request deploys."

fixture gh-unreadable
GH_FAIL=1
run_lib 'resolve'
contains 'a gh that cannot read the PR is refused' "${OUT}" 'REFUSED: gh could not read PR #73.'

fixture no-shas
printf '{"headRefOid":"","mergeCommit":{"oid":""},"state":"MERGED"}\n' >"${CASE}/gh.json"
run_lib 'resolve'
contains 'a PR with no head and no merge commit is refused' "${OUT}" \
    'REFUSED: PR #73 names no head commit and no merge commit.'

# 2026-09-27: an unreadable commit makes `git diff` exit 128, and the else branch read
# that as "the trees differ" — gating a merge commit git cannot read.
fixture head-unreadable
printf '{"headRefOid":"%s","mergeCommit":{"oid":"%s"},"state":"MERGED"}\n' \
    "${MISSING_SHA}" "${MERGE_SHA}" >"${CASE}/gh.json"
run_lib 'resolve'
contains 'a head commit git cannot read is refused' "${OUT}" \
    "REFUSED: git cannot read PR #73's head commit ${MISSING_SHA}: run 'git fetch origin refs/pull/73/head', then deploy."
absent 'and is never read as a tree of its own' "${OUT}" \
    'so the merge commit itself is what must be gated'

fixture merge-unreadable
printf '{"headRefOid":"%s","mergeCommit":{"oid":"%s"},"state":"MERGED"}\n' \
    "${HEAD_SHA}" "${MISSING_SHA}" >"${CASE}/gh.json"
run_lib 'resolve'
contains 'a merge commit git cannot read is refused' "${OUT}" \
    "REFUSED: git cannot read PR #73's merge commit ${MISSING_SHA}: run 'git fetch origin ${MISSING_SHA}', then deploy."
absent 'and nothing resolves on the strength of it' "${OUT}" 'RESOLVED #73'

# Both commits readable and the tree they share is not: `git diff` exits 128 there too, and
# 128 is an answer to neither question the two branches below it ask.
fixture tree-unreadable
TREE="$(git_at rev-parse "${HEAD_SHA}^{tree}")"
rm -f "${ROOT}/.git/objects/${TREE:0:2}/${TREE:2}"
run_lib 'resolve'
contains 'a diff that exits neither 0 nor 1 is refused, never read as a difference' "${OUT}" \
    "REFUSED: the tree comparison of head ${HEAD_SHA} and merge ${MERGE_SHA} exited 128, which says neither same tree nor different: a deploy does not guess which commit it gates."
absent 'and no commit is gated on the strength of it' "${OUT}" 'RESOLVED #73'

fixture main-moved
git_at checkout -q -b later "${MERGE_SHA}"
git_at commit -q --allow-empty -m later
git_at push -q origin later:main
git_at checkout -q main
run_lib 'resolve'
contains 'a merge behind the tip is refused' "${OUT}" 'REFUSED: main moved since the merge: re-gate.'

# git reads the short name origin/main as this tag before the remote branch (card 1995).
fixture main-moved-tag-planted
git_at checkout -q -b later "${MERGE_SHA}"
git_at commit -q --allow-empty -m later
git_at push -q origin later:main
git_at checkout -q main
git_at tag origin/main "${MERGE_SHA}"
run_lib 'resolve'
contains 'a tag named origin/main on the merge is not taken for main' "${OUT}" 'REFUSED: main moved since the merge: re-gate.'

fixture trees-differ trees-differ
run_lib 'resolve'
contains 'a merge tree that is not the head tree names the merge as the commit to gate' "${OUT}" \
    "RESOLVED #73 merge ${MERGE_SHA:0:7} is origin/main and its tree is not head ${HEAD_SHA:0:7}'s, so the merge commit itself is what must be gated"
absent 'and it is no longer refused for having a tree of its own' "${OUT}" \
    'merge tree differs from the gated head'

# --- 3. gated -------------------------------------------------------------------
fixture gated-ledger
run_lib 'resolve; gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'a head green twice in the ledger is gated' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci and e2e both green in ${LEDGER}"
contains 'and it says so in GATED' "${OUT}" "GATED_IS ledger head ${HEAD_SHA:0:7}"

# An ordinary merge commit has a tree of its own, and that tree is what deploys, so it is
# the commit the ledger must hold; the branch head's greens say nothing about it.
fixture trees-differ-ungated trees-differ
run_lib 'resolve; gated'
contains 'a green head does not gate a merge the ledger never saw' "${OUT}" \
    "$(no_green ci "${MERGE_SHA}" 'ci absent, e2e absent, e2e github: off (no config)')"

fixture trees-differ-gated trees-differ
printf '%s ci 2026-09-19T07:00:00Z 0 -\n%s e2e 2026-09-19T07:30:00Z 0 -\n' \
    "${MERGE_SHA}" "${MERGE_SHA}" >"${LEDGER}"
run_lib 'resolve; gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'a merge commit green twice in the ledger is gated on the merge' "${OUT}" \
    "GATED ${MERGE_SHA:0:7} ci and e2e both green in ${LEDGER}"
contains 'and DONE says the merge was the commit that was gated' "${OUT}" \
    "GATED_IS ledger merge ${MERGE_SHA:0:7}"

# A caller that vendors this ledger.sh without the matching resolve.sh, or one that never
# reaches resolve, leaves GATE_SHA unset: under set -u that degrades to the head, never dies.
fixture gate-sha-unset
run_lib "HEAD_SHA=${HEAD_SHA}; "'gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'a caller that never sets GATE_SHA falls back to the head instead of dying' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci and e2e both green in ${LEDGER}"
contains 'and the fallback records itself as the head' "${OUT}" \
    "GATED_IS ledger head ${HEAD_SHA:0:7}"

# Set but empty is not the same as unset: a caller that initialises GATE_SHA='' for set -u
# and then skips or abandons resolve must be refused, never gated on the branch head.
fixture gate-sha-empty
run_lib "HEAD_SHA=${HEAD_SHA}; "'GATE_SHA=""; gated'
contains 'a set-but-empty GATE_SHA is refused, not quietly gated as the head' "${OUT}" \
    'REFUSED: GATE_SHA is set but empty: resolve did not finish, and gated cannot guess what deploys.'
absent 'and nothing is gated on the strength of it' "${OUT}" 'GATED'

fixture no-ledger
rm -f "${LEDGER}"
run_lib 'resolve; gated'
contains 'a missing ledger is refused' "${OUT}" \
    "REFUSED: no gate ledger at ${LEDGER}, so no head was ever gated on this box."

fixture head-absent
: >"${LEDGER}"
run_lib 'resolve; gated'
contains 'a head absent from the ledger is refused' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci absent, e2e absent, e2e github: off (no config)')"

fixture ledger-red
printf '%s ci 2026-09-18T20:00:00Z 1 -\n%s e2e 2026-09-18T20:30:00Z 0 -\n' \
    "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
run_lib 'resolve; gated'
contains 'a ci that exited non-zero is not a gate' "${OUT}" 'the ledger holds no green ci for'

fixture ci-only
printf '%s ci 2026-09-18T20:00:00Z 0 -\n' "${HEAD_SHA}" >"${LEDGER}"
run_lib 'resolve; gated'
contains 'ci without e2e is refused' "${OUT}" \
    "$(no_green e2e "${HEAD_SHA}" 'ci green, e2e absent, e2e github: off (no config)')"

fixture dirty-sha
printf '%s-dirty ci 2026-09-18T20:00:00Z 0 -\n%s-dirty e2e 2026-09-18T20:30:00Z 0 -\n' \
    "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
run_lib 'resolve; gated'
contains 'a -dirty sha never matches a deploy' "${OUT}" 'the ledger holds no green ci for'

fixture by-hand
rm -f "${LEDGER}"
BY_HAND=1
run_lib 'set -e; resolve; gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains '--gated-by-hand says so out loud' "${OUT}" \
    "GATED BY HAND: #73 deploys on a human's word over the verdict above — transition and rescue only."
contains 'and by hand names the verdict it overrode, not an unread ledger' "${OUT}" \
    "GATE NOT GREEN head ${HEAD_SHA:0:7}: no gate ledger at ${LEDGER}"
contains 'and that verdict is what DONE will record' "${OUT}" \
    "GATED_IS by hand over [NOT GREEN head ${HEAD_SHA:0:7}: no gate ledger at ${LEDGER}]"
absent 'and a ledger that is not there is still not a refusal by hand' "${OUT}" 'REFUSED'

# By hand is the rescue path, so it never refuses — but it reads the rows first and
# prints the verdict it is overriding, per kind, so DONE records what was overridden.
fixture by-hand-over-red
printf '%s ci 2026-09-30T20:00:00Z 1 -\n%s e2e 2026-09-30T20:30:00Z 0 -\n' \
    "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
BY_HAND=1
run_lib 'set -e; resolve; gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'by hand over a red ci row prints the row it overrides' "${OUT}" \
    "GATE NOT GREEN head ${HEAD_SHA:0:7}: ci red, e2e green"
contains 'and DONE carries the verdict by hand overrode' "${OUT}" \
    "GATED_IS by hand over [NOT GREEN head ${HEAD_SHA:0:7}: ci red, e2e green]"
absent 'and a red row is not a refusal by hand either' "${OUT}" 'REFUSED'

fixture by-hand-over-absent
: >"${LEDGER}"
BY_HAND=1
run_lib 'set -e; resolve; gated'
contains 'by hand over a head no gate ever judged says absent, per kind' "${OUT}" \
    "GATE NOT GREEN head ${HEAD_SHA:0:7}: ci absent, e2e absent"

fixture by-hand-over-merge trees-differ
BY_HAND=1
run_lib 'set -e; resolve; gated'
contains 'by hand over an ungated merge names the merge, not the head' "${OUT}" \
    "GATE NOT GREEN merge ${MERGE_SHA:0:7}: ci absent, e2e absent"

fixture by-hand-over-green
BY_HAND=1
run_lib 'set -e; resolve; gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'by hand over a green ledger records the green verdict it did not override' "${OUT}" \
    "GATED_IS by hand over [GREEN head ${HEAD_SHA:0:7}: ci green, e2e green]"
contains 'and the flag is told it was not needed' "${OUT}" \
    'GATE BY HAND: --gated-by-hand was passed and the verdict above is green anyway.'

# The one lookup on a path that never used to read the ledger: a reader that cannot read a
# row says so, and under the set -e every caller runs it does not take the deploy with it.
fixture by-hand-unreadable-row
BY_HAND=1
run_lib 'set -e; resolve; awk() { return 2; }; gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'a row the reader cannot read is unreadable, never green' "${OUT}" \
    "GATE NOT GREEN head ${HEAD_SHA:0:7}: ci unreadable, e2e unreadable"
contains 'and the line after gated still runs' "${OUT}" \
    "GATED_IS by hand over [NOT GREEN head ${HEAD_SHA:0:7}: ci unreadable, e2e unreadable, e2e github: off (no config)]"

# The refusal has to be followable by every caller: a commit already in main cannot be
# gated where it stands by a gate that scans origin/main..HEAD.
fixture refusal-names-the-routes
: >"${LEDGER}"
run_lib 'resolve; gated'
contains 'the refusal names the kind that is missing and what both rows say' "${OUT}" \
    "REFUSED: the ledger holds no green ci for ${HEAD_SHA:0:7} (ci absent, e2e absent, e2e github: off (no config)):"
contains 'and gating the commit before the merge' "${OUT}" 'a commit is gated before it is merged'
contains 'and the gate-documented route for a commit already in main' "${OUT}" \
    'once it is in main only a route the gate documents for that (a base override, where it has one) can gate it'
contains 'and --gated-by-hand as the stated-ungated route' "${OUT}" \
    '--gated-by-hand, which records this as ungated.'
absent 'and never asks for a head already in main to be gated where it stands' "${OUT}" \
    'then deploy.'

fixture ledger-green-then-red
printf '%s ci 2026-09-18T20:00:00Z 0 -\n%s ci 2026-09-18T22:00:00Z 1 -\n%s e2e 2026-09-18T20:30:00Z 0 -\n' \
    "${HEAD_SHA}" "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
run_lib 'resolve; gated'
contains 'a later red overrides an earlier green' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci red, e2e green')"

fixture ledger-red-then-green
printf '%s ci 2026-09-18T20:00:00Z 1 -\n%s ci 2026-09-18T22:00:00Z 0 -\n%s e2e 2026-09-18T20:30:00Z 0 -\n' \
    "${HEAD_SHA}" "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
run_lib 'resolve; gated'
contains 'a later green overrides an earlier red, which is a genuine re-run' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci and e2e both green in ${LEDGER}"

# "Newest wins" is append order, not the timestamp column: the second line here
# carries the EARLIER clock time but is appended after the first, and it alone decides.
fixture ledger-append-order-not-timestamp
printf '%s ci 2026-09-19T22:00:00Z 0 -\n%s ci 2026-09-18T20:00:00Z 1 -\n%s e2e 2026-09-18T20:30:00Z 0 -\n' \
    "${HEAD_SHA}" "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
run_lib 'resolve; gated'
contains 'the later-appended line decides even though its own timestamp is earlier' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci red, e2e green')"

# 2026-09-19: a killed e2e recorded rc 0 over a head that was already green, and the
# reader took any green. Both halves of that are proved here, together.
fixture killed-run-regression
printf '%s ci 2026-09-19T05:00:00Z 0 -\n%s e2e 2026-09-19T05:30:00Z 0 -\n' \
    "${LIVE_SHA}" "${LIVE_SHA}" >"${LEDGER}"
run_lib "$(armed "GATE_LEDGER=${LEDGER} gate_ledger_record e2e 0 - >&3 2>&3; HEAD_SHA=${LIVE_SHA}; gated")"
contains 'the killed run is recorded as a failure' "${OUT}" \
    'gate-ledger: rc 0 without GATE_SUITE_PASSED — the run did not finish; recorded as a failure'
contains 'and the head it was green on before is no longer gated' "${OUT}" \
    "$(no_green e2e "${LIVE_SHA}" 'ci green, e2e red, e2e github: off (no config)')"

# --- 3-tree. card 329: a row on another commit counts when its recorded tree is the gated commit's ---
# In the plain fixture the merge has the head's tree, so a row filed under the merge is a row on
# identical code; ONE and TWO are shas no checkout holds, read only through their rows.
tree_rows() { : >"${LEDGER}"; while [ "$#" -gt 0 ]; do printf '%s %s 2026-10-05T10:00:00Z %s - %s\n' "$1" "$2" "$3" "$4" >>"${LEDGER}"; shift 4; done; }
TREE_ONE=1111111111111111111111111111111111111111
TREE_TWO=2222222222222222222222222222222222222222
tree_fixture() { fixture "$1"; HEAD_TREE="$(git_at rev-parse "${HEAD_SHA}^{tree}")"; }
tree_gated() { run_lib 'resolve; gated; printf "GATED_IS %s\n" "$GATED" >&3'; }

tree_fixture tree-match
tree_rows "${MERGE_SHA}" ci 0 "${HEAD_TREE}" "${MERGE_SHA}" e2e 0 "${HEAD_TREE}"
tree_gated
contains 'ci and e2e green on another commit of an identical tree gate the head' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci and e2e both green in ${LEDGER}"
contains 'and the acceptance line names the tree and the commit the run was on' "${OUT}" \
    "ci accepted by identical tree ${HEAD_TREE:0:12} from ${MERGE_SHA:0:7}"
contains 'and one line per kind' "${OUT}" "e2e accepted by identical tree ${HEAD_TREE:0:12} from ${MERGE_SHA:0:7}"
contains 'and DONE records which kinds came by tree, and from where' "${OUT}" \
    "GATED_IS ledger head ${HEAD_SHA:0:7}, by identical tree: ci ${MERGE_SHA:0:7}, e2e ${MERGE_SHA:0:7}"

tree_fixture tree-differs
LIVE_TREE="$(git_at rev-parse "${LIVE_SHA}^{tree}")"
tree_rows "${MERGE_SHA}" ci 0 "${LIVE_TREE}" "${MERGE_SHA}" e2e 0 "${LIVE_TREE}"
tree_gated
contains 'green rows on a different tree are refused' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci absent, e2e absent, e2e github: off (no config)')"
absent 'and nothing is accepted by tree' "${OUT}" 'accepted by identical tree'

tree_fixture tree-dash
tree_rows "${MERGE_SHA}" ci 0 - "${MERGE_SHA}" e2e 0 -
tree_gated
contains 'a row whose tree is - never matches' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci absent, e2e absent, e2e github: off (no config)')"

tree_fixture tree-legacy
printf '%s ci 2026-09-18T20:00:00Z 0 -\n%s e2e 2026-09-18T20:30:00Z 0 -\n' "${MERGE_SHA}" "${MERGE_SHA}" >"${LEDGER}"
tree_gated
contains 'a legacy 5-field row on another commit of the same tree does not match' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci absent, e2e absent, e2e github: off (no config)')"
tree_fixture tree-legacy-exact
printf '%s ci 2026-09-18T20:00:00Z 0 -\n%s e2e 2026-09-18T20:30:00Z 0 -\n' "${HEAD_SHA}" "${HEAD_SHA}" >"${LEDGER}"
tree_gated
contains 'and a legacy 5-field row on the gated sha still matches exactly' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci and e2e both green in ${LEDGER}"
absent 'and is not called a tree match' "${OUT}" 'accepted by identical tree'

tree_fixture tree-seven-fields
printf '%s ci 2026-10-05T10:00:00Z 0 a %s -\n%s e2e 2026-10-05T10:00:00Z 0 a %s -\n' \
    "${MERGE_SHA}" "${HEAD_TREE}" "${MERGE_SHA}" "${HEAD_TREE}" >"${LEDGER}"
tree_gated
contains 'a row of other than 6 fields is never read for a tree, whatever its sixth field says' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci absent, e2e absent, e2e github: off (no config)')"

tree_fixture tree-ci-sha-e2e-tree
tree_rows "${HEAD_SHA}" ci 0 - "${MERGE_SHA}" e2e 0 "${HEAD_TREE}"
tree_gated
contains 'ci by the exact sha and e2e by identical tree gate the head together' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci and e2e both green in ${LEDGER}"
absent 'and ci is not called a tree match' "${OUT}" 'ci accepted by identical tree'
contains 'and DONE names e2e alone as by tree' "${OUT}" \
    "GATED_IS ledger head ${HEAD_SHA:0:7}, by identical tree: e2e ${MERGE_SHA:0:7}"

tree_fixture tree-e2e-only
tree_rows "${MERGE_SHA}" e2e 0 "${HEAD_TREE}"
tree_gated
contains 'an e2e row by tree is never a ci row, so ci is still owed' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" "ci absent, e2e green by identical tree from ${MERGE_SHA:0:7}")"

tree_fixture tree-red
tree_rows "${MERGE_SHA}" ci 1 "${HEAD_TREE}" "${MERGE_SHA}" e2e 0 "${HEAD_TREE}"
tree_gated
contains 'a red row on an identical tree is refused, and named' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" "ci red by identical tree from ${MERGE_SHA:0:7}, e2e green by identical tree from ${MERGE_SHA:0:7}")"
absent 'and ci is not accepted' "${OUT}" 'ci accepted by identical tree'

tree_fixture tree-newest-wins
tree_rows "${TREE_ONE}" ci 0 "${HEAD_TREE}" "${TREE_TWO}" ci 1 "${HEAD_TREE}" \
    "${HEAD_SHA}" e2e 0 -
tree_gated
contains 'the newest row of an identical tree decides, as for an exact sha' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" "ci red by identical tree from ${TREE_TWO:0:7}, e2e green")"

tree_fixture tree-exact-first
tree_rows "${HEAD_SHA}" ci 1 - "${MERGE_SHA}" ci 0 "${HEAD_TREE}" "${HEAD_SHA}" e2e 0 -
tree_gated
contains 'a red row on the exact sha is not overruled by a newer green on an identical tree' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci red, e2e green')"

# A tree the deploy cannot read is -, and - never matches, even rows written as -; set -e survives it.
tree_fixture tree-unreadable
tree_rows "${MERGE_SHA}" ci 0 - "${MERGE_SHA}" e2e 0 -
BY_HAND=1
run_lib "set -e; GIT='${SCRIPT_DIR}/test-bin/tree-treefail/git -C ${ROOT}'; GATE_SHA=${HEAD_SHA}; GATE_WHAT=head; "'gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'a deploy tree git cannot read accepts nothing by tree, and a set -e caller carries on' "${OUT}" \
    "GATED_IS by hand over [NOT GREEN head ${HEAD_SHA:0:7}: ci absent, e2e absent, e2e github: off (no config)]"

tree_fixture tree-by-hand
tree_rows "${MERGE_SHA}" ci 0 "${HEAD_TREE}"
BY_HAND=1
tree_gated
contains '--gated-by-hand is unchanged and its verdict names the tree match it saw' "${OUT}" \
    "GATED_IS by hand over [NOT GREEN head ${HEAD_SHA:0:7}: ci green by identical tree from ${MERGE_SHA:0:7}, e2e absent, e2e github: off (no config)]"

# --- 3a. GitHub e2e: root's config and token, and a fake gh serving saved check-run and run JSON ---
# The shapes are ghie-writes run 37240193529's (read-only gh api, 2026-10-05), trimmed to what is read.
GHE_REPO=gcotcheza/fixture
ghe_check() { # id suite sha app-id status conclusion|null completed_at|null name
    local concl=null at=null
    [ "$6" = null ] || concl="\"$6\""
    [ "$7" = null ] || at="\"$7\""
    printf '{"id":%s,"name":"%s","head_sha":"%s","status":"%s","conclusion":%s,"started_at":"2026-10-04T22:29:18Z","completed_at":%s,"html_url":"https://github.com/%s/actions/runs/1/job/%s","app":{"id":%s,"slug":"github-actions","name":"GitHub Actions"},"check_suite":{"id":%s}}' \
        "$1" "$8" "$3" "$5" "${concl}" "${at}" "${GHE_REPO}" "$1" "$4" "$2"
}
ghe_checks() { # check run objects; GHE_TOTAL overrides the count, GHE_CHECKS_SHA serves them for one sha
    local IFS=,
    printf '{"total_count":%s,"check_runs":[%s]}\n' "${GHE_TOTAL:-$#}" "$*" \
        >"${CASE}/ghe-fake/checks${GHE_CHECKS_SHA:+-${GHE_CHECKS_SHA}}.json"
    GHE_TOTAL='' GHE_CHECKS_SHA=''
}
ghe_run_json() { # run event path repo head-repo suite
    printf '{"id":%s,"name":"ci","event":"%s","status":"completed","conclusion":"success","head_sha":"%s","path":"%s","check_suite_id":%s,"html_url":"https://github.com/%s/actions/runs/%s","repository":{"full_name":"%s"},"head_repository":{"full_name":"%s"}}' \
        "$1" "$2" "${HEAD_SHA}" "$3" "$6" "$4" "$1" "$4" "$5"
}
ghe_run() { # suite run event path repo head-repo [check_suite_id in the body]
    printf '{"total_count":1,"workflow_runs":[%s]}\n' "$(ghe_run_json "$2" "$3" "$4" "$5" "$6" "${7:-$1}")" >"${CASE}/ghe-fake/runs-$1.json"
}
# Root's config and token for the fixture's app (ROOT's basename, "root"), owned by the seam's root
# uid, the ledger's ci green on $1 and e2e absent, and one green push run of the pinned workflow.
ghe_fixture() {
    mkdir -p "${CASE}/ghe" "${CASE}/ghe-fake"
    printf '%s ci 2026-10-04T20:00:00Z 0 -\n' "$1" >"${LEDGER}"
    GHE_TOKEN="ghp_$(tr -dc A-Za-z0-9 </dev/urandom | head -c36)"
    printf '%s\n' "${GHE_TOKEN}" >"${CASE}/ghe/token"
    printf '%s\n' "${GHE_TOKEN}" >"${CASE}/ghe-fake/token.expected"
    printf 'R=%s\nN=e2e\nW=.github/workflows/ci.yml\nW_SHA256=%s\n' "${GHE_REPO}" "${GHE_WSUM}" >"${CASE}/ghe/root"
    chown 61234 "${CASE}/ghe" "${CASE}/ghe/root" "${CASE}/ghe/token"
    chmod 0755 "${CASE}/ghe"
    chmod 0644 "${CASE}/ghe/root"
    chmod 0600 "${CASE}/ghe/token"
    ghe_checks "$(ghe_check 900 700 "$1" 15368 completed success 2026-10-04T22:33:11Z e2e)"
    ghe_run 700 800 push .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}"
}
ghe_gated() { run_lib 'resolve; gated; printf "GATED_IS %s\n" "$GATED" >&3'; }
ghe_refused() { # test name, the e2e github item gated must print
    contains "$1" "${OUT}" "$(no_green e2e "${HEAD_SHA}" "ci green, e2e absent, $2")"
    absent 'and nothing is gated on GitHub' "${OUT}" 'GATED_IS ledger ci + github'
}
ghe_none() { ghe_refused "$1" "e2e github: none for ${HEAD_SHA:0:7}"; }
ghe_api_calls() { grep -c '^api ' "${ARGVFILE}" 2>/dev/null; }

fixture ghe-green
ghe_fixture "${HEAD_SHA}"
ghe_gated
contains 'a green push run of the pinned workflow on the gated sha turns e2e green' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci green in ${LEDGER}, e2e github:green run 800 on head ${HEAD_SHA:0:7}: https://github.com/${GHE_REPO}/actions/runs/800 completed 2026-10-04T22:33:11Z"
contains 'and GATED names the source, the run, the workflow, the check and the sha' "${OUT}" \
    "GATED_IS ledger ci + github e2e ${GHE_REPO} run 800 (.github/workflows/ci.yml, e2e) on head ${HEAD_SHA:0:7}"
absent 'and nothing is refused' "${OUT}" 'REFUSED'
contains 'the check runs are asked for by sha and check name, every page entry' "$(cat "${ARGVFILE}")" \
    "api -X GET repos/${GHE_REPO}/commits/${HEAD_SHA}/check-runs -f check_name=e2e -f filter=all -f per_page=100"
contains 'and the workflow run by its check suite' "$(cat "${ARGVFILE}")" \
    "api -X GET repos/${GHE_REPO}/actions/runs -f check_suite_id=700"
equals 'gh got root'"'"'s token through GH_TOKEN on both calls' "$(grep -c token-matches "${CASE}/ghe-fake/token.seen" 2>/dev/null)" 3
absent 'and the token is in no output (S2)' "${OUT}" "${GHE_TOKEN}"
absent 'nor in the deploy log' "$(cat "${LOGFILE}")" "${GHE_TOKEN}"
absent 'nor on any gh argv' "$(cat "${ARGVFILE}")" "${GHE_TOKEN}"
equals 'and the route never writes the box ledger' "$(rows "${LEDGER}")" 1

tree_fixture ghe-ci-by-tree
ghe_fixture "${HEAD_SHA}"
printf '%s ci 2026-10-04T20:00:00Z 0 - %s\n' "${MERGE_SHA}" "${HEAD_TREE}" >"${LEDGER}"
ghe_gated
contains 'ci by identical tree and e2e from GitHub gate together, and DONE says both' "${OUT}" \
    "GATED_IS ledger ci + github e2e ${GHE_REPO} run 800 (.github/workflows/ci.yml, e2e) on head ${HEAD_SHA:0:7}, by identical tree: ci ${MERGE_SHA:0:7}"

fixture ghe-ledger-red
ghe_fixture "${HEAD_SHA}"
printf '%s e2e 2026-10-04T21:00:00Z 1 -\n' "${HEAD_SHA}" >>"${LEDGER}"
ghe_gated
contains 'a red e2e row is also answered by a green run on GitHub' "${OUT}" \
    "GATED_IS ledger ci + github e2e ${GHE_REPO} run 800 (.github/workflows/ci.yml, e2e) on head ${HEAD_SHA:0:7}"

fixture ghe-ledger-green
ghe_fixture "${HEAD_SHA}"
printf '%s e2e 2026-10-04T21:00:00Z 0 -\n' "${HEAD_SHA}" >>"${LEDGER}"
ghe_gated
contains 'a green e2e row never asks GitHub' "${OUT}" "GATED_IS ledger head ${HEAD_SHA:0:7}"
equals 'and gh api is not called' "$(ghe_api_calls)" 0

fixture ghe-ci-never
ghe_fixture "${HEAD_SHA}"
printf '%s e2e 2026-10-04T21:00:00Z 0 -\n' "${HEAD_SHA}" >"${LEDGER}"
ghe_gated
contains 'ci never comes from GitHub, even with a green run there' "${OUT}" \
    "$(no_green ci "${HEAD_SHA}" 'ci absent, e2e green')"
equals 'and gh api is not called for it' "$(ghe_api_calls)" 0

fixture ghe-merge trees-differ
ghe_fixture "${MERGE_SHA}"
ghe_gated
contains 'when the trees differ the merge is asked for, the sha gated reads' "$(cat "${ARGVFILE}")" \
    "repos/${GHE_REPO}/commits/${MERGE_SHA}/check-runs"
contains 'and GATED names the merge' "${OUT}" \
    "GATED_IS ledger ci + github e2e ${GHE_REPO} run 800 (.github/workflows/ci.yml, e2e) on merge ${MERGE_SHA:0:7}"
equals 'and only the merge is asked for, once' "$(ghe_api_calls)" 2

fixture ghe-merge-only
ghe_fixture "${HEAD_SHA}"
GHE_CHECKS_SHA="${HEAD_SHA}" ghe_checks
GHE_CHECKS_SHA="${MERGE_SHA}" ghe_checks "$(ghe_check 900 700 "${MERGE_SHA}" 15368 completed success 2026-10-04T22:33:11Z e2e)"
ghe_gated
contains 'trees identical: a push run on the merge alone turns the head'"'"'s e2e green' "${OUT}" \
    "GATED ${HEAD_SHA:0:7} ci green in ${LEDGER}, e2e github:green run 800 on merge ${MERGE_SHA:0:7}: https://github.com/${GHE_REPO}/actions/runs/800"
contains 'and GATED says the run was on the merge' "${OUT}" \
    "GATED_IS ledger ci + github e2e ${GHE_REPO} run 800 (.github/workflows/ci.yml, e2e) on merge ${MERGE_SHA:0:7}"

fixture ghe-merge-tree-differs trees-differ
ghe_fixture "${HEAD_SHA}"
GHE_CHECKS_SHA="${HEAD_SHA}" ghe_checks
GHE_CHECKS_SHA="${MERGE_SHA}" ghe_checks "$(ghe_check 900 700 "${MERGE_SHA}" 15368 completed success 2026-10-04T22:33:11Z e2e)"
run_lib 'resolve; GATE_SHA=$HEAD_SHA; GATE_WHAT=head; gated; printf "GATED_IS %s\n" "$GATED" >&3'
ghe_none 'a head whose tree is not the merge'"'"'s never borrows the merge'"'"'s run'
absent 'and the merge is not asked for' "$(cat "${ARGVFILE}")" "commits/${MERGE_SHA}/check-runs"

fixture ghe-newest-across-shas
ghe_fixture "${HEAD_SHA}"
GHE_CHECKS_SHA="${MERGE_SHA}" ghe_checks "$(ghe_check 901 701 "${MERGE_SHA}" 15368 completed failure 2026-10-04T23:10:00Z e2e)"
ghe_run 701 801 push .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}"
ghe_gated
ghe_none 'a newer failure on the merge beats an older success on the head'
contains 'and says which' "${OUT}" "GITHUB E2E the newest e2e run, 801 on merge ${MERGE_SHA:0:7}, is completed failure"

fixture ghe-by-hand
ghe_fixture "${HEAD_SHA}"
BY_HAND=1
ghe_gated
contains '--gated-by-hand over a GitHub green still records by hand' "${OUT}" \
    "GATED_IS by hand over [GREEN head ${HEAD_SHA:0:7}: ci green, e2e absent, e2e github:green run 800 on head ${HEAD_SHA:0:7}]"

fixture ghe-token-path
ghe_fixture "${HEAD_SHA}"
mkdir -p "${CASE}/elsewhere"
mv "${CASE}/ghe/token" "${CASE}/elsewhere/token"
GHE_TOKEN_PATH="${CASE}/elsewhere/token"
ghe_gated
unset GHE_TOKEN_PATH
contains 'DEPLOY_GITHUB_E2E_TOKEN moves the token file' "${OUT}" 'GATED_IS ledger ci + github e2e'

fixture ghe-no-config
ghe_fixture "${HEAD_SHA}"
rm -f "${CASE}/ghe/root"
ghe_gated
ghe_refused 'no config for the app is the route off' 'e2e github: off (no config)'
absent 'and says nothing more' "${OUT}" 'GITHUB E2E'
equals 'and gh api is not called' "$(ghe_api_calls)" 0

fixture ghe-no-token
ghe_fixture "${HEAD_SHA}"
rm -f "${CASE}/ghe/token"
ghe_gated
ghe_refused 'no token is the route off: ledger only, never green' 'e2e github: off (no token)'
absent 'and says nothing more' "${OUT}" 'GITHUB E2E'
equals 'and gh api is not called' "$(ghe_api_calls)" 0

fixture ghe-token-mode
ghe_fixture "${HEAD_SHA}"
chmod 0644 "${CASE}/ghe/token"
ghe_gated
ghe_refused 'a token others can read is the route off' 'e2e github: off (no token)'
contains 'and says why' "${OUT}" "GITHUB E2E ${CASE}/ghe/token is not a non-empty root 600 file"

fixture ghe-config-owner
ghe_fixture "${HEAD_SHA}"
chown 0 "${CASE}/ghe/root"
ghe_gated
ghe_refused 'a config root does not own is the route off' 'e2e github: off (no config)'
contains 'and says why' "${OUT}" "GITHUB E2E ${CASE}/ghe/root is not a root-owned file in a directory only root can write"

fixture ghe-config-dir
ghe_fixture "${HEAD_SHA}"
chmod 0777 "${CASE}/ghe"
ghe_gated
ghe_refused 'a config in a directory others can write is the route off' 'e2e github: off (no config)'

fixture ghe-config-line
ghe_fixture "${HEAD_SHA}"
printf 'X=1\n' >>"${CASE}/ghe/root"
ghe_gated
ghe_refused 'a config line that is not R, N, W or W_SHA256 is the route off' 'e2e github: off (no config)'
contains 'and says why' "${OUT}" "GITHUB E2E ${CASE}/ghe/root has a line that is not R=, N=, W= or W_SHA256="

fixture ghe-config-value
ghe_fixture "${HEAD_SHA}"
sed -i 's/^W_SHA256=.*/W_SHA256=abc/' "${CASE}/ghe/root"
ghe_gated
ghe_refused 'a W_SHA256 that is not 64 hex is the route off' 'e2e github: off (no config)'
contains 'and says why' "${OUT}" "GITHUB E2E ${CASE}/ghe/root does not name R=<owner/repo>"

fixture ghe-no-workflow
ghe_fixture "${HEAD_SHA}"
sed -i 's|^W=.*|W=.github/workflows/missing.yml|' "${CASE}/ghe/root"
ghe_gated
ghe_none 'a workflow the gated sha does not carry is not green'
contains 'and says why' "${OUT}" "GITHUB E2E ${HEAD_SHA:0:7} has no .github/workflows/missing.yml"

fixture ghe-workflow-edited
ghe_fixture "${HEAD_SHA}"
sed -i "s/^W_SHA256=.*/W_SHA256=$(printf 'edited\n' | sha256sum | cut -d' ' -f1)/" "${CASE}/ghe/root"
ghe_gated
ghe_none 'a workflow whose content at the sha is not the pinned one is not green'
contains 'and says why' "${OUT}" "is not the workflow root pinned in W_SHA256"
equals 'and gh api is not called' "$(ghe_api_calls)" 0

fixture ghe-other-sha
ghe_fixture "${HEAD_SHA}"
ghe_checks "$(ghe_check 900 700 "${LIVE_SHA}" 15368 completed success 2026-10-04T22:33:11Z e2e)"
ghe_gated
ghe_none 'a green check run on another sha is not green'

fixture ghe-other-app
ghe_fixture "${HEAD_SHA}"
ghe_checks "$(ghe_check 900 700 "${HEAD_SHA}" 99999 completed success 2026-10-04T22:33:11Z e2e)"
ghe_gated
ghe_none 'a check run of the same name from another app is not green'

fixture ghe-other-name
ghe_fixture "${HEAD_SHA}"
ghe_checks "$(ghe_check 900 700 "${HEAD_SHA}" 15368 completed success 2026-10-04T22:33:11Z lint)"
ghe_gated
ghe_none 'a check run of another name is not green'

fixture ghe-other-workflow
ghe_fixture "${HEAD_SHA}"
ghe_run 700 800 push .github/workflows/other.yml "${GHE_REPO}" "${GHE_REPO}"
ghe_gated
ghe_none 'a run of the same check name from another workflow is not green'

fixture ghe-fork
ghe_fixture "${HEAD_SHA}"
ghe_run 700 800 push .github/workflows/ci.yml "${GHE_REPO}" someone/fixture
ghe_gated
ghe_none 'a run whose head repository is a fork is not green'

fixture ghe-other-repo
ghe_fixture "${HEAD_SHA}"
ghe_run 700 800 push .github/workflows/ci.yml someone/fixture "${GHE_REPO}"
ghe_gated
ghe_none 'a run of another repository is not green'

fixture ghe-pull-request
ghe_fixture "${HEAD_SHA}"
ghe_run 700 800 pull_request .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}"
ghe_gated
ghe_none 'a green pull_request run is not green: it tested the merge ref, not the sha'

fixture ghe-dispatch
ghe_fixture "${HEAD_SHA}"
ghe_run 700 800 workflow_dispatch .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}"
ghe_gated
contains 'a green workflow_dispatch run on the sha is green' "${OUT}" 'GATED_IS ledger ci + github e2e'

fixture ghe-suite-mismatch
ghe_fixture "${HEAD_SHA}"
ghe_run 700 800 push .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}" 999
ghe_gated
ghe_none 'a workflow run of another check suite is not green'

for ghe_c in neutral skipped; do
    fixture "ghe-${ghe_c}"
    ghe_fixture "${HEAD_SHA}"
    ghe_checks "$(ghe_check 900 700 "${HEAD_SHA}" 15368 completed "${ghe_c}" 2026-10-04T22:33:11Z e2e)"
    ghe_gated
    ghe_none "a ${ghe_c} run is not green"
    contains 'and says why' "${OUT}" "GITHUB E2E the newest e2e run, 800 on head ${HEAD_SHA:0:7}, is completed ${ghe_c}"
done

fixture ghe-in-progress
ghe_fixture "${HEAD_SHA}"
ghe_checks "$(ghe_check 901 701 "${HEAD_SHA}" 15368 in_progress null null e2e)" \
    "$(ghe_check 900 700 "${HEAD_SHA}" 15368 completed success 2026-10-04T22:33:11Z e2e)"
ghe_run 701 801 push .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}"
ghe_gated
ghe_none 'a run still in progress is newer than any finished one, and not green'

fixture ghe-newest-wins
ghe_fixture "${HEAD_SHA}"
ghe_checks "$(ghe_check 901 701 "${HEAD_SHA}" 15368 completed failure 2026-10-04T23:10:00Z e2e)" \
    "$(ghe_check 900 700 "${HEAD_SHA}" 15368 completed success 2026-10-04T22:33:11Z e2e)"
ghe_run 701 801 push .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}"
ghe_gated
ghe_none 'an older success under a newer failure is not green'
contains 'and says why' "${OUT}" "GITHUB E2E the newest e2e run, 801 on head ${HEAD_SHA:0:7}, is completed failure"

fixture ghe-newer-pull-request
ghe_fixture "${HEAD_SHA}"
ghe_checks "$(ghe_check 901 701 "${HEAD_SHA}" 15368 completed failure 2026-10-04T23:10:00Z e2e)" \
    "$(ghe_check 900 700 "${HEAD_SHA}" 15368 completed success 2026-10-04T22:33:11Z e2e)"
ghe_run 701 801 pull_request .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}"
ghe_gated
contains 'a newer pull_request run is not the sha'"'"'s run, so the push run decides' "${OUT}" \
    "GATED_IS ledger ci + github e2e ${GHE_REPO} run 800"

fixture ghe-none
ghe_fixture "${HEAD_SHA}"
ghe_checks
ghe_gated
ghe_none 'no check run at all is not green'
absent 'and says nothing more' "${OUT}" 'GITHUB E2E'

fixture ghe-blank-token
ghe_fixture "${HEAD_SHA}"
printf '\n' >"${CASE}/ghe/token"
ghe_gated
ghe_refused 'a token file holding only a newline never reaches gh, which would fall back to its own login' 'e2e github: unreadable'
equals 'and gh api is not called' "$(ghe_api_calls)" 0

fixture ghe-gh-fails
ghe_fixture "${HEAD_SHA}"
GHE_RC=1
ghe_gated
ghe_refused 'gh exiting 1 is unreadable even when it printed a green page' 'e2e github: unreadable'
contains 'and says why' "${OUT}" "GITHUB E2E gh or jq failed on the check runs of ${HEAD_SHA:0:7}, so it counts as not green"

fixture ghe-run-gh-fails
ghe_fixture "${HEAD_SHA}"
GHE_RUNS_RC=1
ghe_gated
ghe_refused 'gh exiting 1 on the workflow run is unreadable' 'e2e github: unreadable'
contains 'and says why' "${OUT}" 'GITHUB E2E gh or jq failed on the workflow run of check run 900'

fixture ghe-bad-json
ghe_fixture "${HEAD_SHA}"
printf 'rate limited\n' >"${CASE}/ghe-fake/checks.json"
ghe_gated
ghe_refused 'a page that is not JSON is unreadable' 'e2e github: unreadable'

fixture ghe-empty-body
ghe_fixture "${HEAD_SHA}"
: >"${CASE}/ghe-fake/checks.json"
ghe_gated
ghe_refused 'an empty answer is unreadable, not none' 'e2e github: unreadable'

fixture ghe-run-bad-json
ghe_fixture "${HEAD_SHA}"
printf '{"workflow_runs":' >"${CASE}/ghe-fake/runs-700.json"
ghe_gated
ghe_refused 'a workflow run that is not JSON is unreadable' 'e2e github: unreadable'

fixture ghe-partial-page
ghe_fixture "${HEAD_SHA}"
GHE_TOTAL=2
ghe_checks "$(ghe_check 900 700 "${HEAD_SHA}" 15368 completed success 2026-10-04T22:33:11Z e2e)"
ghe_gated
ghe_refused 'a page that holds fewer check runs than it counts is unreadable' 'e2e github: unreadable'

fixture ghe-two-runs
ghe_fixture "${HEAD_SHA}"
printf '{"total_count":2,"workflow_runs":[%s,%s]}\n' \
    "$(ghe_run_json 800 push .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}" 700)" \
    "$(ghe_run_json 802 push .github/workflows/ci.yml "${GHE_REPO}" "${GHE_REPO}" 702)" \
    >"${CASE}/ghe-fake/runs-700.json"
ghe_gated
ghe_refused 'a check suite answered by two workflow runs is unreadable' 'e2e github: unreadable'

# --- 3b. test scope: docs-only owes no row, non-UI owes ci, anything else ci and e2e ------
# One template: bare (no declaration), live (declaration), and one branch per class off it.
NL=$'\n'
scope_template() {
    local ROOT="${WORK}/.template-scope"
    [ -d "${ROOT}" ] && return 0
    mkdir -p "${ROOT}/app"
    git init -q -b main "${ROOT}"
    scope_commit() {
        local name=$1 from=$2 f
        shift 2
        [ -z "${from}" ] || git_at checkout -q --detach "${from}"
        for f in "$@"; do
            mkdir -p "${ROOT}/$(dirname "${f%%=*}")"
            printf '%s\n' "${f#*=}" >"${ROOT}/${f%%=*}"
            git_at add "${f%%=*}"
        done
        git_at commit -q -m "${name}"
        git_at update-ref "refs/scope/${name}" HEAD
    }
    scope_commit bare '' 'app/base.txt=base'
    scope_commit live refs/scope/bare \
        ".fleet/test-scope=# fixture${NL}docs docs/${NL}docs *.md${NL}non-ui scripts/${NL}non-ui tests/  # gate-only"
    scope_commit docs refs/scope/live 'docs/guide.md=g' 'README.md=r'
    scope_commit nonui refs/scope/live 'scripts/deploy.sh=d' 'tests/x.sh=t'
    scope_commit lib refs/scope/live 'scripts/lib/deploy/ledger.sh=l'
    scope_commit ui refs/scope/live 'resources/css/x.css=c'
    scope_commit mixed refs/scope/live 'scripts/a.sh=a' 'app/x.php=x'
    scope_commit newdir refs/scope/live 'newdir/x.txt=n'
    scope_commit e2epath refs/scope/live 'e2e/specs/a.spec.js=e'
    scope_commit deepmd refs/scope/live 'resources/views/mail.md=m'
    scope_commit decl refs/scope/live ".fleet/test-scope=non-ui scripts/${NL}non-ui app/"
    scope_commit nodecl refs/scope/bare 'scripts/deploy.sh=d'
    scope_commit e2elive refs/scope/bare ".fleet/test-scope=non-ui scripts/${NL}non-ui e2e/"
    scope_commit e2edecl refs/scope/e2elive 'scripts/x.sh=x'
    git_at checkout -q --detach refs/scope/live
    mkdir -p "${ROOT}/docs"
    ln -s ../resources/x.css "${ROOT}/docs/x.css"
    git_at add docs/x.css
    git_at commit -q -m symlink
    git_at update-ref refs/scope/symlink HEAD
    # Over 64 KB of --raw output with the symlink line first: a reader that exits early
    # SIGPIPEs its writer, and under pipefail that once read as "no symlink".
    git_at checkout -q --detach refs/scope/live
    mkdir -p "${ROOT}/docs/bulk"
    ln -s ../../resources/x.css "${ROOT}/docs/bulk/0-link.css"
    for i in $(seq -w 1 900); do printf '%s\n' "${i}" >"${ROOT}/docs/bulk/zz-a-long-enough-name-to-fill-the-pipe-${i}.md"; done
    git_at add docs/bulk
    git_at commit -q -m bigsymlink
    git_at update-ref refs/scope/bigsymlink HEAD
    git_at checkout -q main
}

# scope_fixture <case> <checkout-at> <gated-commit>: GATE_SHA is the gated commit, the checkout is live.
scope_fixture() {
    CASE="${WORK}/$1"
    ROOT="${CASE}/root"
    LEDGER="${CASE}/ledger"
    LOGS="${CASE}/logs"
    mkdir -p "${LOGS}"
    : >"${LEDGER}"
    scope_template
    cp -a "${WORK}/.template-scope" "${ROOT}"
    git_at checkout -q --detach "refs/scope/$2"
    LIVE_SHORT="$(git_at rev-parse --short HEAD)"
    SCOPE_SHA="$(git_at rev-parse "refs/scope/$3")"
}
scope_rows() { : >"${LEDGER}"; for k in "$@"; do printf '%s %s 2026-10-04T10:00:00Z 0 -\n' "${SCOPE_SHA}" "${k}" >>"${LEDGER}"; done; }
scope_gated() { run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; "'gated; printf "GATED_IS %s\n" "$GATED" >&3'; }
RULE='per test-scope 2026-10-04'

scope_fixture scope-docs live docs
rm -f "${LEDGER}"
scope_gated
contains 'a docs-only diff is gated with no ledger at all' "${OUT}" \
    "GATED ${SCOPE_SHA:0:7} no gate row owed: docs-only diff (*.md, docs/) ${RULE}"
contains 'and DONE records that no row was owed' "${OUT}" "GATED_IS no row owed head ${SCOPE_SHA:0:7} (docs-only)"

scope_fixture scope-nonui live nonui
scope_rows ci
scope_gated
contains 'a non-UI diff with one green ci row is gated, naming the rule' "${OUT}" \
    "GATED ${SCOPE_SHA:0:7} ci green in ${LEDGER}; e2e not required: non-UI diff (scripts/, tests/) ${RULE}"
contains 'and the scope line says why' "${OUT}" "SCOPE non-ui: non-UI diff (scripts/, tests/) ${RULE}"
contains 'and DONE records ci alone' "${OUT}" "GATED_IS ledger head ${SCOPE_SHA:0:7} ci (non-UI)"

scope_fixture scope-nonui-tree live nonui
printf '%s ci 2026-10-05T10:00:00Z 0 - %s\n' "${TREE_ONE}" "$(git_at rev-parse "${SCOPE_SHA}^{tree}")" >"${LEDGER}"
scope_gated
contains 'a non-UI diff takes its ci by identical tree, and DONE says so' "${OUT}" \
    "GATED_IS ledger head ${SCOPE_SHA:0:7} ci (non-UI), by identical tree: ci ${TREE_ONE:0:7}"

scope_fixture scope-nonui-no-ci live nonui
scope_rows e2e
scope_gated
contains 'a non-UI diff with no ci row is refused, whatever e2e says' "${OUT}" \
    "$(no_green ci "${SCOPE_SHA}" 'ci absent')"
absent 'and is not gated' "${OUT}" "GATED ${SCOPE_SHA:0:7}"

scope_fixture scope-lib live lib
scope_rows ci
scope_gated
contains 'a vendored lib under a declared scripts/ is non-UI' "${OUT}" "e2e not required: non-UI diff (scripts/)"

scope_fixture scope-ui-ci-only live ui
scope_rows ci
scope_gated
contains 'a UI diff without e2e is refused' "${OUT}" "$(no_green e2e "${SCOPE_SHA}" 'ci green, e2e absent, e2e github: off (no config)')"
contains 'and the scope line names the UI path' "${OUT}" "SCOPE ui: UI path: resources/css/x.css ${RULE}"

scope_fixture scope-ui-both live ui
scope_rows ci e2e
scope_gated
contains 'a UI diff with ci and e2e green is gated' "${OUT}" "GATED ${SCOPE_SHA:0:7} ci and e2e both green in ${LEDGER}"
contains 'and DONE records the ledger as before' "${OUT}" "GATED_IS ledger head ${SCOPE_SHA:0:7}"

# GATE_BASE, GATE_CI_BY and GATE_ROUTE: a caller judging from a mirror, not the checkout (card 684).
scope_fixture scope-base-unset bare docs
rm -f "${LEDGER}"
scope_gated
contains 'without GATE_BASE the scope is read against the checkout HEAD' "${OUT}" "SCOPE ui: UI path: .fleet/test-scope ${RULE}"

scope_fixture scope-base bare docs
rm -f "${LEDGER}"
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_BASE=$(git_at rev-parse refs/scope/live); "'gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'GATE_BASE names the live commit the scope is read against' "${OUT}" "GATED_IS no row owed head ${SCOPE_SHA:0:7} (docs-only)"

scope_fixture scope-ci-by live ui
scope_rows e2e
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_CI_BY='github ci head ${SCOPE_SHA:0:7}'; "'gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'GATE_CI_BY fills an absent ci row of a UI diff' "${OUT}" \
    "GATED ${SCOPE_SHA:0:7} ci green by github ci head ${SCOPE_SHA:0:7}, e2e green in ${LEDGER}"
contains 'and DONE names both sources' "${OUT}" "GATED_IS github ci head ${SCOPE_SHA:0:7} + e2e ledger head ${SCOPE_SHA:0:7}"

scope_fixture scope-ci-by-red live ui
printf '%s ci 2026-10-04T10:00:00Z 1 -\n%s e2e 2026-10-04T10:00:00Z 0 -\n' "${SCOPE_SHA}" "${SCOPE_SHA}" >"${LEDGER}"
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_CI_BY='github ci head ${SCOPE_SHA:0:7}'; gated"
contains 'GATE_CI_BY never fills a red ci row' "${OUT}" "$(no_green ci "${SCOPE_SHA}" 'ci red, e2e green')"
absent 'and the red head is not gated' "${OUT}" "GATED ${SCOPE_SHA:0:7}"

scope_fixture scope-ci-by-no-e2e live ui
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_CI_BY='github ci head ${SCOPE_SHA:0:7}'; GATE_ROUTE='Deploy by the runbook.'; gated"
contains 'GATE_CI_BY does not stand in for e2e, and GATE_ROUTE ends the refusal' "${OUT}" \
    "REFUSED: the ledger holds no green e2e for ${SCOPE_SHA:0:7} (ci absent, github ci head ${SCOPE_SHA:0:7}, e2e absent, e2e github: off (no config)): Deploy by the runbook."

scope_fixture scope-ci-by-nonui live nonui
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_CI_BY='github ci head ${SCOPE_SHA:0:7}'; "'gated; printf "GATED_IS %s\n" "$GATED" >&3'
contains 'a non-UI diff takes GATE_CI_BY as its ci, and DONE names it' "${OUT}" "GATED_IS github ci head ${SCOPE_SHA:0:7} (non-UI)"

scope_fixture scope-ci-by-inherited live ui
scope_rows e2e
GATE_CI_BY='inherited' scope_gated
contains 'a GATE_CI_BY inherited from the environment is discarded on sourcing' "${OUT}" "$(no_green ci "${SCOPE_SHA}" 'ci absent, e2e green')"

scope_fixture scope-base-inherited bare docs
rm -f "${LEDGER}"
GATE_BASE="$(git_at rev-parse refs/scope/live)" scope_gated
contains 'a GATE_BASE inherited from the environment is discarded on sourcing' "${OUT}" "SCOPE ui: UI path: .fleet/test-scope ${RULE}"

scope_fixture scope-route-inherited live ui
scope_rows ci
GATE_ROUTE='inherited route.' scope_gated
contains 'a GATE_ROUTE inherited from the environment is discarded on sourcing' "${OUT}" \
    "$(no_green e2e "${SCOPE_SHA}" 'ci green, e2e absent, e2e github: off (no config)')"

# test_scope_of trusts GATE_BASE only as a full sha, an ancestor of the commit, and not the commit itself.
scope_fixture scope-base-empty live docs
rm -f "${LEDGER}"
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_BASE=; gated"
contains 'a set but empty GATE_BASE is refused, not read against the checkout' "${OUT}" \
    "SCOPE ui: GATE_BASE is not a full 40-hex sha, so every path is UI ${RULE}"

scope_fixture scope-base-short bare docs
rm -f "${LEDGER}"
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_BASE=$(git_at rev-parse --short refs/scope/live); gated"
contains 'a short GATE_BASE is refused, and every path is UI' "${OUT}" \
    "SCOPE ui: GATE_BASE is not a full 40-hex sha, so every path is UI ${RULE}"

scope_fixture scope-base-ahead bare live
rm -f "${LEDGER}"
AHEAD_SHA="$(git_at rev-parse refs/scope/docs)"
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_BASE=${AHEAD_SHA}; gated"
contains 'a GATE_BASE that is not an ancestor is refused, and every path is UI' "${OUT}" \
    "SCOPE ui: GATE_BASE ${AHEAD_SHA:0:7} is not an ancestor of ${SCOPE_SHA:0:7}, so every path is UI ${RULE}"

scope_fixture scope-base-self bare docs
rm -f "${LEDGER}"
run_lib "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GATE_BASE=${SCOPE_SHA}; gated"
contains 'a GATE_BASE equal to the commit is refused, and every path is UI' "${OUT}" \
    "SCOPE ui: GATE_BASE is ${SCOPE_SHA:0:7} itself, so nothing shows what deploys and every path is UI ${RULE}"

scope_fixture scope-no-declaration bare nodecl
scope_rows ci
scope_gated
contains 'with no declaration a scripts-only diff owes e2e' "${OUT}" "$(no_green e2e "${SCOPE_SHA}" 'ci green, e2e absent, e2e github: off (no config)')"
contains 'and the scope line says there was no declaration' "${OUT}" \
    "SCOPE ui: ${SCOPE_SHA:0:7} declares no .fleet/test-scope, so every path is UI ${RULE}"

scope_fixture scope-new-dir live newdir
scope_rows ci
scope_gated
contains 'an undeclared new top-level path is UI' "${OUT}" "SCOPE ui: UI path: newdir/x.txt ${RULE}"
contains 'and owes e2e' "${OUT}" 'the ledger holds no green e2e for'

scope_fixture scope-mixed live mixed
scope_rows ci
scope_gated
contains 'a mixed diff is UI, naming the UI path' "${OUT}" "SCOPE ui: UI path: app/x.php ${RULE}"
contains 'and owes e2e' "${OUT}" 'the ledger holds no green e2e for'

scope_fixture scope-e2e-path live e2epath
scope_rows ci
scope_gated
contains 'an e2e/ path is UI' "${OUT}" "SCOPE ui: UI path: e2e/specs/a.spec.js ${RULE}"

scope_fixture scope-e2e-declared e2elive e2edecl
scope_rows ci
scope_gated
contains 'a declaration that lists e2e/ is refused, so a scripts-only diff is UI' "${OUT}" \
    "SCOPE ui: .fleet/test-scope line 2 declares e2e/, and e2e/ is always UI, so the declaration is refused and every path is UI ${RULE}"
contains 'and owes e2e' "${OUT}" 'the ledger holds no green e2e for'

scope_fixture scope-deep-md live deepmd
scope_rows ci
scope_gated
contains 'a root-level *.md entry does not reach a nested .md' "${OUT}" "SCOPE ui: UI path: resources/views/mail.md ${RULE}"

scope_fixture scope-declaration-change live decl
scope_rows ci
scope_gated
contains 'a change to the declaration is UI, even one that declares app/ non-UI' "${OUT}" \
    "SCOPE ui: UI path: .fleet/test-scope ${RULE}"

scope_fixture scope-symlink live symlink
scope_rows ci
scope_gated
contains 'a symlink in a declared docs directory makes the diff UI' "${OUT}" \
    "SCOPE ui: symlink or submodule: docs/x.css, so every path is UI ${RULE}"

scope_fixture scope-big-symlink live bigsymlink
scope_rows ci
RAW_BYTES="$(git_at diff --raw --no-abbrev --no-renames HEAD "${SCOPE_SHA}" | wc -c)"
if [ "${RAW_BYTES}" -gt 65536 ]; then pass "the raw diff is over a pipe buffer (${RAW_BYTES} bytes)"
else fail "the raw diff is only ${RAW_BYTES} bytes, so this case proves nothing about SIGPIPE"; fi
equals 'and its first line is the symlink' "$(git_at diff --raw --no-abbrev --no-renames HEAD "${SCOPE_SHA}" | awk 'NR == 1 { print $2 }')" '120000'
run_lib "set -o pipefail; GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; "'gated'
contains 'under pipefail, a symlink first in a 64 KB+ diff still makes it UI' "${OUT}" \
    "SCOPE ui: symlink or submodule: docs/bulk/0-link.css, so every path is UI ${RULE}"

scope_fixture scope-diff-fails live docs
rm -f "${LEDGER}"
run_lib "GATE_SHA=${MISSING_SHA}; GATE_WHAT=head; gated"
contains 'a diff git cannot produce is UI' "${OUT}" \
    "SCOPE ui: git could not list what ${MISSING_SHA:0:7} changes on "
contains 'and is refused, not gated' "${OUT}" "REFUSED: no gate ledger at ${LEDGER}"

scope_fixture scope-by-hand live nonui
BY_HAND=1
scope_gated
contains 'by hand over a non-UI diff names only the ci row it owed' "${OUT}" \
    "GATE NOT GREEN head ${SCOPE_SHA:0:7}: ci absent"
absent 'and refuses nothing' "${OUT}" 'REFUSED'

# The classifier on its own: declarations the fixtures do not carry.
scope_fixture scope-pure live docs
scope_classify() { run_lib "$(printf 'test_scope_classify %q <<<%q; printf "SCOPE=%%s WHY=%%s\\n" "$SCOPE" "$SCOPE_WHY" >&3' "$1" "$2")"; }
scope_classify 'non-ui .fleet/' '.fleet/test-scope'
contains 'the declaration file is UI even where its directory is declared' "${OUT}" 'SCOPE=ui WHY=UI path: .fleet/test-scope'
scope_classify 'docs e2e' 'scripts/a.sh'
contains 'an exact e2e entry refuses the declaration too' "${OUT}" 'line 1 declares e2e, and e2e/ is always UI'
for bad in 'non-ui /' 'non-ui ../x/' 'non-ui *' 'non-ui scripts/*' 'ui scripts/' 'non-ui scripts/ tests/' 'non-ui'; do
    scope_classify "${bad}" 'scripts/a.sh'
    contains "a malformed entry [${bad}] refuses the declaration" "${OUT}" \
        "SCOPE=ui WHY=.fleet/test-scope line 1 is not '<docs|non-ui> <dir/ | *.ext | path>'"
done
scope_classify 'non-ui scripts/' ''
contains 'an empty diff is UI' "${OUT}" 'SCOPE=ui WHY=the diff names no path'
scope_classify '' 'scripts/a.sh'
contains 'an empty declaration declares nothing non-UI' "${OUT}" 'SCOPE=ui WHY=UI path: scripts/a.sh'
scope_classify $'non-ui scripts/\ndocs scripts/README.md' $'scripts/README.md'
contains 'an exact docs entry beats the directory it sits in' "${OUT}" 'SCOPE=docs WHY=docs-only diff (scripts/README.md)'
scope_classify $'docs docs/\nnon-ui docs/tools/' $'docs/tools/x.sh'
contains 'the longer directory wins: a script under a docs tree is non-UI' "${OUT}" 'SCOPE=non-ui WHY=non-UI diff (docs/tools/)'
scope_classify $'non-ui docs/tools/\ndocs docs/' $'docs/tools/x.sh'
contains 'and the order of the lines does not change it' "${OUT}" 'SCOPE=non-ui WHY=non-UI diff (docs/tools/)'
scope_classify $'docs scripts/\nnon-ui scripts/' $'scripts/a.sh'
contains 'a tie goes to non-UI, the stricter' "${OUT}" 'SCOPE=non-ui WHY=non-UI diff (scripts/)'
scope_classify $'non-ui *.json\nnon-ui *.lock' $'composer.json'
contains 'a root glob does not reach composer.json' "${OUT}" 'SCOPE=ui WHY=UI path: composer.json'
scope_classify $'non-ui scripts/' $'scripts/package-lock.json'
contains 'a directory does not reach a lockfile under it' "${OUT}" 'SCOPE=ui WHY=UI path: scripts/package-lock.json'
scope_classify $'non-ui composer.lock' $'composer.lock'
contains 'an exact entry does reach a lockfile' "${OUT}" 'SCOPE=non-ui WHY=non-UI diff (composer.lock)'
for m in npm-shrinkwrap.json bun.lock bun.lockb Gemfile.lock; do
    scope_classify $'non-ui scripts/\nnon-ui *.json\nnon-ui *.lock\nnon-ui *.lockb' "${m}"$'\n'"scripts/${m}"
    contains "a glob or a directory does not reach ${m}" "${OUT}" "SCOPE=ui WHY=UI path: ${m} and 1 more"
    scope_classify "non-ui ${m}" "${m}"
    contains "an exact entry does reach ${m}" "${OUT}" "SCOPE=non-ui WHY=non-UI diff (${m})"
done
scope_classify $'non-ui scripts/\r' $'scripts/a.sh'
contains 'a CRLF declaration is refused' "${OUT}" "SCOPE=ui WHY=.fleet/test-scope line 1 is not"
scope_classify 'non-ui scripts/' $'scripts/a.sh\nscriptsx/b.sh\nc.sh\nd.sh'
contains 'a directory entry matches only under it, and the count of the rest is named' "${OUT}" \
    'SCOPE=ui WHY=UI path: scriptsx/b.sh and 2 more'

# --- 4. the ledger writer --------------------------------------------------------
fixture ledger-writer
WRITTEN="${CASE}/written"
run_lib "$(armed "GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 /tmp/ci.log >&3")"
contains 'the writer says where it wrote' "${OUT}" "gate-ledger: ${LIVE_SHA:0:7} ci rc=0 -> ${WRITTEN}"
matches 'the ledger line is <sha> <kind> <utc> <rc> <log> <tree>' "$(tail -1 "${WRITTEN}")" \
    "^${LIVE_SHA} ci [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z 0 /tmp/ci\.log $(git_at rev-parse "${LIVE_SHA}^{tree}")$"

# Card 329: a tree is written only after a status that ran and found the tree clean.
fixture ledger-tree-dirty
printf 'uncommitted\n' >>"${ROOT}/app/base.txt"
run_lib "GATE_LEDGER_GIT='git -C ${ROOT}'; printf 'TREE=%s\\n' \"\$(gate_ledger_tree ${LIVE_SHA})\" >&3"
contains 'a dirty worktree names no tree, only -' "${OUT}" 'TREE=-'
fixture ledger-tree-clean
run_lib "GATE_LEDGER_GIT='git -C ${ROOT}'; printf 'TREE=%s\\n' \"\$(gate_ledger_tree ${LIVE_SHA})\" >&3"
contains 'and a clean one names its commit'"'"'s tree' "${OUT}" "TREE=$(git_at rev-parse "${LIVE_SHA}^{tree}")"

# Card 714: the gate's tree is the developer's, so its config can name core.fsmonitor; both statuses force it off.
fixture ledger-fsmonitor
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/fsmonitor" "${CASE}/fsmonitor"
git_at config core.fsmonitor "${CASE}/fsmonitor"
run_lib "GATE_LEDGER_GIT='git -C ${ROOT}'; printf 'SHA=%s\\n' \"\$(gate_ledger_sha)\" >&3"
contains 'a gate tree whose config sets core.fsmonitor still names its commit' "${OUT}" "SHA=$(git_at rev-parse HEAD)"
equals 'and gate_ledger_sha did not run the fsmonitor program' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'never ran'
run_lib "GATE_LEDGER_GIT='git -C ${ROOT}'; printf 'TREE=%s\\n' \"\$(gate_ledger_tree ${LIVE_SHA})\" >&3"
contains 'and still names its tree' "${OUT}" "TREE=$(git_at rev-parse "${LIVE_SHA}^{tree}")"
equals 'and gate_ledger_tree did not run it either' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'never ran'
git -C "${ROOT}" --no-optional-locks status --porcelain --untracked-files=no >/dev/null 2>&1
equals 'and a plain tracked-only status in the gate tree does run it, so the fixture is live' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'ran'

fixture ledger-writer-late-dirty
WRITTEN="${CASE}/written"
run_lib "GATE_LEDGER_GIT='${SCRIPT_DIR}/test-bin/tree-late/git -C ${ROOT}'; gate_ledger_arm; GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 - >&3 2>&3"
matches 'a tree dirty by the time its tree is read is written as -' "$(tail -1 "${WRITTEN}")" \
    "^${LIVE_SHA} ci [0-9-]+T[0-9:]+Z 0 - -$"
equals 'and both status reads ran' "$(cat "${CASE}/status-calls")" 2

fixture ledger-writer-status-fails
WRITTEN="${CASE}/written"
run_lib "GATE_LEDGER_GIT='${SCRIPT_DIR}/test-bin/tree-fail/git -C ${ROOT}'; gate_ledger_arm; GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 - >&3 2>&3"
matches 'a status that could not run writes -, never a tree' "$(tail -1 "${WRITTEN}")" \
    "^${LIVE_SHA} ci [0-9-]+T[0-9:]+Z 0 - -$"

# Backlog 268: a red run on an uncommitted tree used to land as <sha>-dirty.
fixture ledger-writer-dirty
WRITTEN="${CASE}/written"
printf 'uncommitted\n' >>"${ROOT}/app/base.txt"
run_lib "$(armed "set -e; GATE_LEDGER=${WRITTEN} gate_ledger_record e2e 1 /tmp/e2e.log >&3 2>&3; printf 'TEARDOWN RAN\n' >&3")"
contains 'a dirty tree is refused in the words of the rule' "${OUT}" \
    'gate-ledger: dirty tree: no ledger row — commit, then gate the tip'
contains 'and a set -e caller still reaches its teardown' "${OUT}" 'TEARDOWN RAN'
equals 'and no row is written, dirty-stamped or not' "$(rows "${WRITTEN}")" '0'

fixture ledger-unwritable
run_lib "$(armed "GATE_LEDGER=/proc/nope/ledger gate_ledger_record ci 0 - >&3 2>&3; printf 'STILL HERE\n' >&3")"
contains 'a ledger it cannot write is said out loud' "${OUT}" 'is NOT recorded'
contains 'and the gate carries on regardless' "${OUT}" 'STILL HERE'

fixture ledger-writer-flag
WRITTEN="${CASE}/written"
run_lib "$(armed "GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 /tmp/ci.log >&3 2>&3")"
contains 'rc 0 with GATE_SUITE_PASSED is recorded green' "${OUT}" \
    "gate-ledger: ${LIVE_SHA:0:7} ci rc=0 -> ${WRITTEN}"
matches 'and the line it writes says rc 0' "$(tail -1 "${WRITTEN}")" \
    "^${LIVE_SHA} ci [0-9-]+T[0-9:]+Z 0 /tmp/ci\.log [0-9a-f]{40}$"

fixture ledger-writer-no-flag
WRITTEN="${CASE}/written"
run_lib "$(armed "GATE_LEDGER=${WRITTEN} gate_ledger_record e2e 0 - >&3 2>&3")"
contains 'rc 0 without the flag says the run did not finish' "${OUT}" \
    'gate-ledger: rc 0 without GATE_SUITE_PASSED — the run did not finish; recorded as a failure'
matches 'and a failure is what it writes' "$(tail -1 "${WRITTEN}")" \
    "^${LIVE_SHA} e2e [0-9-]+T[0-9:]+Z 1 - [0-9a-f]{40}$"

fixture ledger-writer-nonzero
WRITTEN="${CASE}/written"
run_lib "$(armed "GATE_LEDGER=${WRITTEN} gate_ledger_record ci 7 - >&3 2>&3")"
matches 'a non-zero rc is written unchanged' "$(tail -1 "${WRITTEN}")" \
    "^${LIVE_SHA} ci [0-9-]+T[0-9:]+Z 7 - [0-9a-f]{40}$"
absent 'and the flag is never mentioned for it' "${OUT}" 'GATE_SUITE_PASSED'

fixture ledger-env-exported-before-source
WRITTEN="${CASE}/written"
SUITE_PASSED_ENV=1
run_lib "$(armed "GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 /tmp/ci.log >&3 2>&3")"
SUITE_PASSED_ENV=''
contains 'an operator export inherited before sourcing is discarded, not honoured' "${OUT}" \
    'gate-ledger: rc 0 without GATE_SUITE_PASSED — the run did not finish; recorded as a failure'
matches 'and it is written as a failure' "$(tail -1 "${WRITTEN}")" \
    "^${LIVE_SHA} ci [0-9-]+T[0-9:]+Z 1 /tmp/ci\.log [0-9a-f]{40}$"

fixture ledger-writer-tree-unreadable
WRITTEN="${CASE}/written"
run_lib "set -e; GATE_LEDGER_GIT='${SCRIPT_DIR}/test-bin/tree-treefail/git -C ${ROOT}'; gate_ledger_arm; GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 - >&3 2>&3; printf 'TEARDOWN RAN\n' >&3"
matches 'a tree git cannot read is written as -' "$(tail -1 "${WRITTEN}" 2>/dev/null)" \
    "^${LIVE_SHA} ci [0-9-]+T[0-9:]+Z 0 - -$"
contains 'and a set -e caller still reaches its teardown' "${OUT}" 'TEARDOWN RAN'

# --- 4b. the armed sha: a row names the commit the run began on, or there is no row ---
# A commit landing between gate_ledger_arm and the EXIT trap. The row would otherwise
# clear a tree no step ever read.
fixture ledger-head-moved
WRITTEN="${CASE}/written"
FIXGIT="git -C ${ROOT} -c user.name=t -c user.email=t@example.invalid"
run_lib "$(armed "printf 'late\n' >${ROOT}/app/late.txt; ${FIXGIT} add app/late.txt; ${FIXGIT} commit -q -m late; GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 /tmp/ci.log >&3 2>&3")"
LATE_SHA="$(git_at rev-parse HEAD)"
contains 'a commit landing mid-run is refused, naming both commits' "${OUT}" \
    "gate-ledger: HEAD is ${LATE_SHA} but the run began at ${LIVE_SHA}, so the ci run (rc=0) is NOT recorded"
equals 'and the ledger stays empty' "$(rows "${WRITTEN}")" '0'
absent 'no green row for the commit the gate never read' "$(cat "${WRITTEN}" 2>/dev/null)" "${LATE_SHA}"
absent 'and none for the commit it was armed on either' "$(cat "${WRITTEN}" 2>/dev/null)" "${LIVE_SHA}"

fixture ledger-never-armed
WRITTEN="${CASE}/written"
run_lib "GATE_LEDGER_GIT='git -C ${ROOT}'; GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 - >&3 2>&3; printf 'STILL HERE\n' >&3"
contains 'a gate that never armed gets no row' "${OUT}" \
    'gate-ledger: gate_ledger_arm was never called, so the ci run (rc=0) is NOT recorded'
equals 'and nothing is written' "$(rows "${WRITTEN}")" '0'
contains 'and the gate carries on regardless' "${OUT}" 'STILL HERE'

fixture ledger-armed-env-before-source
WRITTEN="${CASE}/written"
ARMED_ENV=1
run_lib "GATE_LEDGER_GIT='git -C ${ROOT}'; GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 - >&3 2>&3"
ARMED_ENV=''
contains 'an inherited GATE_ARMED is discarded on sourcing, not honoured' "${OUT}" \
    'gate-ledger: gate_ledger_arm was never called, so the ci run (rc=0) is NOT recorded'
equals 'and it buys no row' "$(rows "${WRITTEN}")" '0'

fixture ledger-arm-unreadable
WRITTEN="${CASE}/written"
run_lib "GATE_LEDGER_GIT='git -C ${CASE}/nope'; gate_ledger_arm 2>&3; GATE_LEDGER_GIT='git -C ${ROOT}'; GATE_SUITE_PASSED=1 GATE_LEDGER=${WRITTEN} gate_ledger_record ci 0 - >&3 2>&3"
contains 'arming that cannot name HEAD says so at once' "${OUT}" \
    'gate-ledger: arming could not name HEAD, so this run will record nothing'
contains 'and the row is refused rather than guessed' "${OUT}" \
    "gate-ledger: HEAD is ${LIVE_SHA} but the run began at an unreadable HEAD, so the ci run (rc=0) is NOT recorded"
equals 'and nothing is written' "$(rows "${WRITTEN}")" '0'

# --- 4c. heavy-work gave up: a run that never started is not a verdict ---------------
# 2026-10-02: a suite that waited out its hour for a slot reached the ledger as rc 1, so
# the ledger called that commit red and a green re-run was needed to undo a run that
# never happened.
fixture ledger-heavy-work-giveup
WRITTEN="${CASE}/written"
run_lib "$(armed "GATE_LEDGER=${WRITTEN} gate_ledger_record ci 75 /tmp/ci.log >&3 2>&3; printf 'STILL HERE\n' >&3")"
contains 'a give-up by the serializer is refused as a run that never ran' "${OUT}" \
    'gate-ledger: heavy-work gave up (rc=75), so the ci run is NOT recorded — it never ran'
equals 'and nothing is written' "$(rows "${WRITTEN}")" '0'
absent 'and no row calls the commit anything' "$(cat "${WRITTEN}" 2>/dev/null)" "${LIVE_SHA}"
contains 'and the gate carries on regardless' "${OUT}" 'STILL HERE'

# The row the give-up did not write is read as absent — the tip is still ungated and
# still needs a run, which is not the same claim as a red row it never earned.
fixture ledger-giveup-row-absent
printf '%s e2e 2026-10-02T05:30:00Z 0 -\n' "${LIVE_SHA}" >"${LEDGER}"
run_lib "$(armed "GATE_LEDGER=${LEDGER} gate_ledger_record ci 75 - >&3 2>&3; HEAD_SHA=${LIVE_SHA}; gated")"
contains 'the ci a give-up never ran reads absent, never red' "${OUT}" \
    "$(no_green ci "${LIVE_SHA}" 'ci absent, e2e green')"

# --- 5. pre-flight ----------------------------------------------------------------
fixture preflight-clean
# A busy slot, because the line quotes whatever the serializer answers — pinning the
# word 'free' here would tie the test to the stub's mood rather than to pre-flight.
HEAVY_STATUS='busy pid=4242 label=another-gate'
run_lib 'preflight; refuse_if_dirty; printf "PAST THE DIRTY CHECK\n" >&3'
matches 'pre-flight prints load, memory and whatever the serializer answers' "${OUT}" \
    'PRE-FLIGHT load [0-9.]+ [0-9.]+ [0-9.]+ available [0-9]+MB heavy-work busy pid=4242 label=another-gate'
absent 'and its first line only' "${OUT}" 'last: label=noise'
contains 'a clean checkout passes' "${OUT}" 'PAST THE DIRTY CHECK'

fixture preflight-dirty
printf 'uncommitted\n' >>"${ROOT}/app/base.txt"
run_lib 'refuse_if_dirty; printf "PAST THE DIRTY CHECK\n" >&3'
contains 'a dirty checkout is refused' "${OUT}" \
    'REFUSED: the checkout is dirty; a deploy never fast-forwards over uncommitted work.'
absent 'and nothing after it runs' "${OUT}" 'PAST THE DIRTY CHECK'

fixture preflight-git-fails
run_lib 'GIT=false; refuse_if_dirty; printf "PAST THE DIRTY CHECK\n" >&3'
contains 'a git status that fails is refused, never read as a clean checkout' "${OUT}" \
    "REFUSED: git status exited 1 in ${ROOT}, so the checkout is not known to be clean; a deploy never fast-forwards over it."
absent 'and nothing after it runs (git failed)' "${OUT}" 'PAST THE DIRTY CHECK'

# Card 714: ROOT is the app's checkout, so its config can name core.fsmonitor; both status checks force it off.
fixture preflight-fsmonitor
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/fsmonitor" "${CASE}/fsmonitor"
git_at config core.fsmonitor "${CASE}/fsmonitor"
run_lib 'refuse_if_dirty; printf "PAST THE DIRTY CHECK\n" >&3'
contains 'a checkout whose config sets core.fsmonitor passes the dirty check' "${OUT}" 'PAST THE DIRTY CHECK'
equals 'and refuse_if_dirty did not run the fsmonitor program' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'never ran'
run_lib 'deploy_refuse_if_tracked_dirty; printf "PAST THE TRACKED CHECK\n" >&3'
contains 'and passes the tracked-files check' "${OUT}" 'PAST THE TRACKED CHECK'
equals 'and deploy_refuse_if_tracked_dirty did not run it either' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'never ran'
git -C "${ROOT}" --no-optional-locks status --porcelain --untracked-files=no >/dev/null 2>&1
equals 'and a plain tracked-only status does run it, so the fixture is live' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'ran'

# Card 753: an edit under skip-worktree (S) or assume-unchanged (h) is one git status never shows.
for flag in skip-worktree:S assume-unchanged:h; do
    tag=${flag#*:} flag=${flag%%:*}
    fixture "preflight-${flag}"
    printf 'HIDDEN-EDIT-753\n' >>"${ROOT}/app/base.txt"
    git_at update-index "--${flag}" app/base.txt
    equals "the ${flag} fixture sets the flag" "$(git_at ls-files -v app/base.txt)" "${tag} app/base.txt"
    equals "and git status shows nothing (${flag})" "$(git_at status --porcelain)" ''
    for fn in refuse_if_dirty deploy_refuse_if_tracked_dirty; do
        run_lib "${fn}; printf 'PAST THE CHECK\n' >&3"
        contains "${fn} refuses a file flagged ${flag}, naming it" "${OUT}" \
            "REFUSED: ${ROOT} marks app/base.txt ${flag}, so git status never read it and a deploy never runs over it."
        absent "and never prints its edit (${fn}, ${flag})" "${OUT}" 'HIDDEN-EDIT-753'
        absent "and nothing after it runs (${fn}, ${flag})" "${OUT}" 'PAST THE CHECK'
    done
done

fixture preflight-ls-files-fails
for fn in refuse_if_dirty deploy_refuse_if_tracked_dirty; do
    run_lib "GIT='${SCRIPT_DIR}/test-bin/ls-files-exit3/git -C ${ROOT}'; ${fn}; printf 'PAST THE CHECK\n' >&3"
    contains "${fn} refuses a git ls-files that fails, never reading it as no flag set" "${OUT}" \
        "REFUSED: git ls-files exited 3 in ${ROOT}, so no tracked file is known to be read by git status; a deploy never runs over it."
    absent "and nothing after it runs (${fn}, ls-files failed)" "${OUT}" 'PAST THE CHECK'
    run_lib "${fn}; printf 'PAST THE CHECK\n' >&3"
    contains "and with the real git the same clean checkout passes ${fn}" "${OUT}" 'PAST THE CHECK'
done

# --- 6. the summary ----------------------------------------------------------------
fixture summary
run_lib 'say "A SUMMARY LINE"; detail "a detail line"; printf "LOG %s\n" "$LOG" >&3'
contains 'say reaches stdout' "${OUT}" 'A SUMMARY LINE'
contains 'say reaches the log too' "$(cat "${LOGFILE}")" 'A SUMMARY LINE'
absent 'detail never reaches stdout' "${OUT}" 'a detail line'
contains 'detail reaches the log' "$(cat "${LOGFILE}")" 'a detail line'
matches 'the log is named <utc>-pr<N>.log' "${LOGFILE}" \
    "^${LOGS}/[0-9]{8}T[0-9]{6}Z-pr73\.log$"

fixture log-dir-default
LOG_DIR_SEAM=''
run_lib 'say "A SUMMARY LINE"'
unset LOG_DIR_SEAM
matches 'with no DEPLOY_LOG_DIR the log lands in a per-project subdirectory' "${LOGFILE}" \
    "^${CASE}/logroot/root/[0-9]{8}T[0-9]{6}Z-pr73\.log$"

fixture fail-tail
run_lib 'detail "step 3 composer"; detail "compose: composer failed"; fail_tail "STEPS 2-8" 1'
contains 'a failed phase says which rc' "${OUT}" 'STEPS 2-8 FAILED rc=1 — the last 20 lines of '
contains 'and prints the tail of its log' "${OUT}" 'compose: composer failed'

# A deploy's fast-forward, as the deploy's own uid would make it; finish then reads it back as files.
LAND='MERGE_SHA=$($GIT rev-parse origin/main); $GIT reset -q --hard "$MERGE_SHA"; '
RECORD_ROWS='$1 == "DONE" || $1 == "ROLLBACK" || $1 == "SEED" { r = $0 } END { printf "%s", r }'
RECORD_VERDICT='{ v = $2 ~ /^[0-9a-f]{40}$/ && $2 == sha ? 0 : 4; for (i = 3; i <= NF; i++) if (v == 0 && $i == "RED") v = 5 } END { print v + 0 }'
tripwire_verdict() { awk "${RECORD_ROWS}" "$1" | awk -v sha="$2" "${RECORD_VERDICT}"; }

fixture finish
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"; printf "NOT REACHED\n" >&3'
contains 'DONE names what is live, what was, and how it was gated' "${OUT}" \
    "DONE #73 live ${MERGE_SHA} was ${LIVE_SHORT} gated ledger log "
contains 'and the paperwork line follows it' "${OUT}" \
    "PAPERWORK PR #73 deployed "
contains 'the paperwork line ends with where it goes' "${OUT}" '— backlog and handoff'
absent 'finish ends the deploy' "${OUT}" 'NOT REACHED'

fixture finish-extra
EXTRA='root-owned 0 drift none'
run_lib "${LAND}"'GATED="by hand"; finish "$MERGE_SHA"'
contains 'a project adds its own facts to DONE' "${OUT}" \
    "DONE #73 live ${MERGE_SHA} was ${LIVE_SHORT} gated by hand root-owned 0 drift none log "

# --- 6a. deploy_refuse_if_tracked_dirty (card 363): tracked files only, and a failing git refuses ---
fixture tracked-clean
printf 'the app'\''s own\n' >"${ROOT}/untracked.txt"
run_lib "${LAND}"'deploy_refuse_if_tracked_dirty; printf "PAST THE TRACKED CHECK\n" >&3'
contains 'tracked: a landed tree with only an untracked file passes' "${OUT}" $'TREE tracked files clean\nPAST THE TRACKED CHECK'

fixture tracked-edited
run_lib "${LAND}"'printf "edited after the merge\n" >>"$ROOT/app/feature.txt"; deploy_refuse_if_tracked_dirty; printf "PAST THE TRACKED CHECK\n" >&3'
contains 'tracked: a tracked file edited between the merge and the build is refused' "${OUT}" \
    "REFUSED: tracked files in ${ROOT} are modified, so the tree is not the merged commit and neither a fast-forward nor a build runs over it."
absent 'tracked: and nothing after it runs' "${OUT}" 'PAST THE TRACKED CHECK'
contains 'tracked: the log names the file' "$(cat "${LOGFILE}")" ' M app/feature.txt'

fixture tracked-git-fails
run_lib 'GIT=false; deploy_refuse_if_tracked_dirty; printf "PAST THE TRACKED CHECK\n" >&3'
contains 'tracked: a git status that fails is refused, never read as clean' "${OUT}" \
    "REFUSED: git status exited 1 in ${ROOT}, so the tracked files are not known to be the merge and nothing runs over them."
absent 'tracked: and nothing after it runs (git failed)' "${OUT}" 'PAST THE TRACKED CHECK'

# --- 6b. root's record ------------------------------------------------------------
# Each case's record is ${CASE}/records/root.record; the live tripwire's own awk reads it.
RECORD_UTC='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
unrecorded() {
    equals "$1: the exit" "RC=${RC}" 'RC=1'
    absent "$1: and no DONE line" "${OUT}" 'DONE #73'
    equals "$1: and no record row" "$(rows "${CASE}/records/root.record")" '0'
}

fixture record-done
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
equals 'finish appends one row to root'\''s record' "$(rows "${CASE}/records/root.record")" '1'
matches 'the row is DONE, the full merge sha, the time and the log' "$(cat "${CASE}/records/root.record")" \
    "^DONE ${MERGE_SHA} ${RECORD_UTC} ${LOGFILE}\$"
equals 'the live tripwire'\''s awk reads that sha as deployed' "$(tripwire_verdict "${CASE}/records/root.record" "${MERGE_SHA}")" '0'
equals 'a new record is a 600 file in a 700 directory' \
    "$(stat -c %u:%a "${CASE}/records/root.record" "${CASE}/records" | tr '\n' ' ')" "$(id -u):600 $(id -u):700 "

fixture record-forged
run_lib 'runuser -u nobody -- sh -c "echo DONE \#1 live '"${FIXTURE_SIDE_SHA}"'"; '"${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
contains 'an app-uid step can print a DONE row into the log' "$(cat "${LOGFILE}")" "DONE #1 live ${FIXTURE_SIDE_SHA}"
equals 'and root'\''s record still names the merge commit alone' \
    "$(awk '{ print $1, $2 }' "${CASE}/records/root.record")" "DONE ${MERGE_SHA}"

fixture record-red
EXTRA='root-owned 0 RED fpm-not-reloaded'
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
matches 'a RED on DONE reaches the record row' "$(cat "${CASE}/records/root.record")" \
    "^DONE ${MERGE_SHA} ${RECORD_UTC} ${LOGFILE} RED fpm-not-reloaded\$"
equals 'and the live tripwire'\''s awk reads it as DONE carrying RED' "$(tripwire_verdict "${CASE}/records/root.record" "${MERGE_SHA}")" '5'

fixture record-not-landed
run_lib 'MERGE_SHA=$($GIT rev-parse origin/main); GATED=ledger; finish "$MERGE_SHA"'
contains 'a HEAD that is not the merge commit is refused' "${OUT}" \
    "REFUSED: ${ROOT}/.git/HEAD reads ${LIVE_SHA}, not ${MERGE_SHA}: root's record ${CASE}/records/root.record is not written."
unrecorded 'not landed'

fixture record-not-merge
run_lib "${LAND}"'X=$($GIT rev-parse HEAD^1); $GIT reset -q --hard "$X"; GATED=ledger; finish "$X"'
contains 'a landed sha that is not the merge commit is refused' "${OUT}" \
    "REFUSED: finish was handed ${LIVE_SHA}, not the merge commit resolve read from GitHub (${MERGE_SHA})"
unrecorded 'not the merge commit'

fixture record-short
run_lib "${LAND}"'GATED=ledger; finish "${MERGE_SHA:0:7}"'
contains 'a short sha is refused, naming the re-vendor' "${OUT}" \
    "REFUSED: finish takes the full 40-hex MERGE_SHA since deploy-lib 2026-10-03, and was handed '${MERGE_SHA:0:7}': re-vendoring changes the caller too."
unrecorded 'short sha'
run_lib "${LAND}"'GATED=ledger; finish "${MERGE_SHA:0:39}g"'
contains 'a non-hex sha is refused' "${OUT}" \
    "REFUSED: finish takes the full 40-hex MERGE_SHA since deploy-lib 2026-10-03, and was handed '${MERGE_SHA:0:39}g'"
unrecorded 'non-hex sha'

fixture record-no-root
run_lib "${LAND}"'GATED=ledger; ROOT=""; finish "$MERGE_SHA"'
contains 'with no ROOT nothing names the record' "${OUT}" 'REFUSED: ROOT is unset, so no record names this project.'
equals 'no ROOT: the exit' "RC=${RC}" 'RC=1'
equals 'no ROOT: and nothing is created' "$(find "${CASE}/records" 2>/dev/null | wc -l)" '0'

unsafe() { printf "REFUSED: root's record %s/records/root.record is not a 600 file in a 700 directory" "${CASE}"; }
fixture record-dir-755
mkdir -m 755 "${CASE}/records"
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
contains 'a 755 record directory is refused' "${OUT}" "$(unsafe)"
unrecorded 'dir 755'

fixture record-file-644
mkdir -m 700 "${CASE}/records"
: >"${CASE}/records/root.record"
chmod 644 "${CASE}/records/root.record"
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
contains 'a 644 record file is refused' "${OUT}" "$(unsafe)"
unrecorded 'file 644'

fixture record-symlink
mkdir -m 700 "${CASE}/records"
( umask 077; : >"${CASE}/elsewhere" )
ln -s "${CASE}/elsewhere" "${CASE}/records/root.record"
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
contains 'a record that is a symlink is refused' "${OUT}" "$(unsafe)"
unrecorded 'symlink'
equals 'symlink: and its target takes no row' "$(rows "${CASE}/elsewhere")" '0'

fixture record-detached
run_lib "${LAND}"'$GIT checkout -q --detach; GATED=ledger; finish "$MERGE_SHA"'
contains 'a detached HEAD is refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"
unrecorded 'detached HEAD'

fixture record-other-branch
run_lib "${LAND}"'$GIT checkout -q -b other; GATED=ledger; finish "$MERGE_SHA"'
contains 'a HEAD on another branch is refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"
unrecorded 'another branch'

fixture record-head-hangs
run_lib_within 60 "${LAND}DEPLOY_GIT_AS='${SCRIPT_DIR}/test-bin/record-head-hangs/git-as'; DEPLOY_GIT_TIMEOUT=2; GATED=ledger; finish \"\$MERGE_SHA\""
contains 'a HEAD read that never answers is refused as a timeout, not as no main sha' "${OUT}" \
    "REFUSED: git did not answer in 2s reading ${ROOT}/.git/HEAD: root's record ${CASE}/records/root.record is not written."
unrecorded 'HEAD read timed out'

# Landed on the test's side, so the case can rearrange .git before the deploy reads it.
landed_at() { git_at reset -q --hard "${MERGE_SHA}"; }

fixture record-packed
landed_at
git_at pack-refs --all
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
equals 'a main that lives only in packed-refs is read' "$(awk '{ print $1, $2 }' "${CASE}/records/root.record")" "DONE ${MERGE_SHA}"

fixture record-packed-wrong
landed_at
git_at pack-refs --all
sed -i "s#^[0-9a-f]* refs/heads/main\$#${LIVE_SHA} refs/heads/main#" "${ROOT}/.git/packed-refs"
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
contains 'a packed main naming another commit is refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads ${LIVE_SHA}, not ${MERGE_SHA}"
unrecorded 'packed main elsewhere'

# The tree handed to the app user, as on the box: git-as reads it as nobody, and root opens nothing in it.
app_owned() { chmod 711 "${WORK}" "${CASE}"; chown -hR nobody:nogroup "${ROOT}"; APP_USER_SEAM=nobody; }
root_only_file() { mv "$1" "$2"; chown root:root "$2"; chmod 600 "$2"; }

fixture record-app-user
landed_at
app_owned
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
equals 'a tree the app user owns is read through git-as' "$(awk '{ print $1, $2 }' "${CASE}/records/root.record")" "DONE ${MERGE_SHA}"

fixture record-ref-symlink
landed_at
root_only_file "${ROOT}/.git/refs/heads/main" "${CASE}/main-ref"
ln -s "${CASE}/main-ref" "${ROOT}/.git/refs/heads/main"
app_owned
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
contains 'a refs/heads/main linked to a file only root can read is refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"
unrecorded 'main ref symlink'

fixture record-head-symlink
landed_at
root_only_file "${ROOT}/.git/HEAD" "${CASE}/HEAD-file"
ln -s "${CASE}/HEAD-file" "${ROOT}/.git/HEAD"
app_owned
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
contains 'a HEAD linked to a file only root can read is refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"
unrecorded 'HEAD symlink'

fixture record-gitdir-link
landed_at
mv "${ROOT}/.git" "${CASE}/hidden.git"
chmod 700 "${CASE}/hidden.git"
ln -s "${CASE}/hidden.git" "${ROOT}/.git"
app_owned
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
contains 'a .git linked to a repository only root can read is refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"
unrecorded '.git symlink'

# --- 6c. a planted .git (deploy-lib 2026-10-11.1): a FIFO blocks git forever, so it is refused unread ---
plain_refusal() { printf '%s/.git is not a plain git directory (a link, a FIFO or a non-file where git reads), so git is not run in it' "${ROOT}"; }
fifo_at() { rm -rf "${ROOT}/.git/$1"; mkdir -p "$(dirname "${ROOT}/.git/$1")"; mkfifo "${ROOT}/.git/$1"; }

fixture record-head-fifo
landed_at
fifo_at HEAD
run_lib_within 30 "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
equals 'a FIFO at .git/HEAD is refused, not waited on' "RC=${RC}" 'RC=1'
contains 'and as no main sha' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"

fixture record-head-link-readable
landed_at
mv "${ROOT}/.git/HEAD" "${CASE}/HEAD-file"
ln -s "${CASE}/HEAD-file" "${ROOT}/.git/HEAD"
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
contains 'a HEAD linked to a readable file naming main is still refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"
unrecorded 'readable HEAD link'

fixture record-gitdir-link-readable
landed_at
mv "${ROOT}/.git" "${CASE}/moved.git"
ln -s "${CASE}/moved.git" "${ROOT}/.git"
run_lib "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
contains 'a .git linked to a readable repository is still refused' "${OUT}" "REFUSED: ${ROOT}/.git/HEAD reads no main sha, not ${MERGE_SHA}"
unrecorded 'readable .git link'

fixture record-config-fifo
landed_at
fifo_at config
run_lib_within 30 "MERGE_SHA=${MERGE_SHA}; GATED=ledger; finish \"\$MERGE_SHA\""
equals 'a FIFO at .git/config is refused, not waited on' "RC=${RC}" 'RC=1'
unrecorded 'config FIFO'

fixture dirty-head-fifo
fifo_at HEAD
run_lib_within 30 'refuse_if_dirty; printf "PAST THE DIRTY CHECK\n" >&3'
equals 'refuse_if_dirty: a FIFO at .git/HEAD is refused, not waited on' "RC=${RC}" 'RC=1'
contains 'refuse_if_dirty: and says why' "${OUT}" "REFUSED: $(plain_refusal)."

fixture tracked-head-fifo
fifo_at HEAD
run_lib_within 30 'deploy_refuse_if_tracked_dirty; printf "PAST THE TRACKED CHECK\n" >&3'
equals 'tracked: a FIFO at .git/HEAD is refused, not waited on' "RC=${RC}" 'RC=1'
contains 'tracked: and says why' "${OUT}" "REFUSED: $(plain_refusal)."

fixture resolve-head-fifo
fifo_at HEAD
run_lib_within 30 'resolve'
equals 'resolve: a FIFO at .git/HEAD is refused before the fetch, not waited on' "RC=${RC}" 'RC=1'
contains 'resolve: and says why' "${OUT}" "REFUSED: $(plain_refusal)."

equals 'compose.sh carries summary.sh'\''s deploy_git_plain unchanged (it cannot source it)' \
    "$(sed -n '/^deploy_compose_git_plain() {$/,/^}$/p' "${LIB_DIR}/compose.sh" | tail -n +2)" \
    "$(sed -n '/^deploy_git_plain() {$/,/^}$/p' "${LIB_DIR}/summary.sh" | tail -n +2)"
contains 'and that copy is the real function, not two empty reads' "$(sed -n '/^deploy_compose_git_plain() {$/,/^}$/p' "${LIB_DIR}/compose.sh")" 'worktrees/*/{HEAD,'
compose_plain_sentence=$(sed -n 's/^.*deploy_compose_git_plain "\$1\/\.git" || { DEPLOY_COMPOSE_ERR="\$1\(\/\.git is not [^"]*\)".*$/\1/p' "${LIB_DIR}/compose.sh")
summary_plain_sentence=$(sed -n "s/^deploy_git_plain_refusal() { printf '%s\(\/\.git is not [^']*\)'.*\$/\1/p" "${LIB_DIR}/summary.sh")
equals 'compose.sh refuses a planted .git in summary.sh'\''s sentence, word for word' "${compose_plain_sentence}" "${summary_plain_sentence}"
contains 'and that sentence was read, not two empty reads' "${compose_plain_sentence}" '/.git is not a plain git directory'

# --- card 441: every git call the lib makes at deploy time runs under a timeout, its output through a file ---
equals 'compose.sh carries summary.sh'\''s deploy_git_bounded unchanged (it cannot source it)' \
    "$(sed -n '/^deploy_compose_git_bounded() {$/,/^}$/p' "${LIB_DIR}/compose.sh" | tail -n +2)" \
    "$(sed -n '/^deploy_git_bounded() {$/,/^}$/p' "${LIB_DIR}/summary.sh" | tail -n +2)"
contains 'and that copy is the real function, not two empty reads' "$(sed -n '/^deploy_compose_git_bounded() {$/,/^}$/p' "${LIB_DIR}/compose.sh")" '/usr/bin/timeout -k 5'

# --- card 1641: every git on the live checkout goes through deploy_live_git, which reads no replace ref ---
SEAM_WORDS='--no-optional-locks -c core.fsmonitor=false -c core.useReplaceRefs=false'
equals 'compose.sh carries summary.sh'\''s live git seam unchanged (it cannot source it)' \
    "$(sed -n 's/^DEPLOY_COMPOSE_LIVE_GIT_SEAM=//p' "${LIB_DIR}/compose.sh")" \
    "$(sed -n 's/^DEPLOY_LIVE_GIT_SEAM=//p' "${LIB_DIR}/summary.sh")"
equals 'and summary.sh'\''s seam is the three settings, not two empty reads' \
    "$(sed -n 's/^DEPLOY_LIVE_GIT_SEAM=//p' "${LIB_DIR}/summary.sh")" "(${SEAM_WORDS})"

# live_git_unsealed <file>…: each line outside the seam that runs git on the live checkout or a worktree of it.
live_git_unsealed() {
    awk '
        /^deploy_live_git(_config)?\(\) \{$/ { seam = 1 }
        seam { if ($0 ~ /^\}$/) seam = 0; next }
        /^[[:space:]]*#/ { next }
        {
            line = $0
            gsub(/deploy_live_git(_config)? [a-z_0-9]+ "(\$GIT|\$\{GIT-\}|\$\{WT_GIT-\})?"( -C "\$(ROOT|wt|real)")?/, "", line)
            sub(/^deploy_git_as_app\(\) \{ deploy_git_bounded "\$\{DEPLOY_GIT_AS:-git-as\}" "\$\(deploy_app_user\)" "\$@"; \}$/, "", line)
            sub(/git=\("\$\{DEPLOY_GIT_AS:-git-as\}" "\$\(deploy_compose_user "\$1"\)" -C "\$1" "\$\{DEPLOY_COMPOSE_LIVE_GIT_SEAM\[@\]\}"\)/, "", line)
            if (line ~ /\$GIT([^_A-Za-z0-9]|$)|\$\{GIT[-:}]|\$WT_GIT([^_A-Za-z0-9]|$)|\$\{WT_GIT[-:}]|DEPLOY_GIT_AS|git-as|deploy_git_as_app|-C "?\$\{?ROOT/)
                printf "%s:%d: %s\n", FILENAME, FNR, $0
        }' "$@"
}
equals 'every git on the live checkout in the lib goes through deploy_live_git' \
    "$(live_git_unsealed "${LIB_DIR}"/{summary,resolve,ledger,preflight,cleanup,compose,literal,ownership,base,config-cache,judge}.sh 2>&1)" ''
printf '%s\n' 'probe() {' '    deploy_git_or_refuse $GIT rev-parse HEAD' '    deploy_git_bounded ${WT_GIT-} -C "$wt" status' \
    '    "${DEPLOY_GIT_AS:-git-as}" "$u" -C "$ROOT" log' '    deploy_git_as_app -C "$wt" status' \
    '    deploy_live_git deploy_git_or_refuse "$GIT" fetch origin' '    deploy_live_git deploy_git_as_app "" -C "$ROOT" log' '}' >"${WORK}/live-git-probe.sh"
equals 'and the pin names each bare live git in a planted file, and not the seam call beside them' \
    "$(live_git_unsealed "${WORK}/live-git-probe.sh" 2>&1 | cut -d: -f2 | tr '\n' ' ')" '2 3 4 5 '

# A replace ref in the live checkout swaps the content a plain git reads; the seam reads the real commit.
fixture live-git-no-replace
git_at checkout -q -b decoy "${LIVE_SHA}"
printf 'decoy\n' >"${ROOT}/app/decoy.txt"
git_at add app/decoy.txt
git_at commit -q -m decoy
DECOY_SHA="$(git_at rev-parse HEAD)"
git_at checkout -q main
git_at replace "${LIVE_SHA}" "${DECOY_SHA}"
git_at branch -q -D decoy
REAL_TREE="$(git -C "${ROOT}" --no-replace-objects rev-parse "${LIVE_SHA}^{tree}")"
DECOY_TREE="$(git -C "${ROOT}" --no-replace-objects rev-parse "${DECOY_SHA}^{tree}")"
equals 'replace: a plain git reads the decoy tree for the live commit, so the fixture is live' \
    "$(git_at rev-parse "${LIVE_SHA}^{tree}")" "${DECOY_TREE}"
run_lib "deploy_live_git deploy_git_or_refuse \"\$GIT\" rev-parse '${LIVE_SHA}^{tree}' && printf '%s\n' \"\$DEPLOY_GIT_OUT\" >'${CASE}/seam-tree'; deploy_live_git deploy_git_or_refuse \"\$GIT\" cat-file -p '${LIVE_SHA}' && printf '%s\n' \"\$DEPLOY_GIT_OUT\" >'${CASE}/seam-commit'"
equals 'replace: the seam reads the real tree of the live commit' "$(cat "${CASE}/seam-tree" 2>&1)" "${REAL_TREE}"
contains 'replace: and cat-file through the seam prints the real commit' "$(cat "${CASE}/seam-commit" 2>&1)" "tree ${REAL_TREE}"
absent 'replace: and never the decoy' "$(cat "${CASE}/seam-commit" 2>&1)" "tree ${DECOY_TREE}"

# --- card 1642: before resolve, no program in the live config or in .git/hooks (RF #122's cases, ported) ---
# config_shim <n:answer>…: git with each argv logged, except the nth key or hooks read: unset, fail or a value.
config_shim() {
    mkdir -p "${CASE}/shim"
    printf '%s\n' "$@" >"${CASE}/shim/config-at"
}
config_fixture() { # <case>: a live tree whose .git/hooks holds one sample, as git init leaves it
    fixture "$1"
    rm -rf "${ROOT}/.git/hooks"
    mkdir -p "${ROOT}/.git/hooks"
    printf '#!/bin/sh\n' >"${ROOT}/.git/hooks/pre-commit.sample"
}
config_run() { run_lib "GIT='${SCRIPT_DIR}/test-bin/config/git -C ${ROOT}'; DEPLOY_FLEET_HOOKS='${CASE}/fleet-hooks'; deploy_refuse_live_git_config; printf 'PAST THE CONFIG CHECK\n' >&3"; }
config_refused() { # name, expected line
    equals "$1: exits 1" "RC=${RC}" 'RC=1'
    contains "$1 is refused" "${OUT}" "$2"
    absent "$1: and nothing past the check runs" "${OUT}" 'PAST THE CONFIG CHECK'
    absent "$1: and no fetch ran" "$(cat "${CASE}/shim/argv" 2>/dev/null)" ' fetch '
}

config_fixture live-config-clean
config_shim '1:unset' "2:${CASE}/fleet-hooks"
config_run
contains 'config: no filter, no fsmonitor, the fleet hooks and only a sample in .git/hooks pass' "${OUT}" 'PAST THE CONFIG CHECK'
contains 'config: and its reads went through the logged shim' "$(cat "${CASE}/shim/argv" 2>/dev/null)" ' config --show-origin --get '
absent 'config: and they were bare, never the seam'"'"'s -c words' "$(cat "${CASE}/shim/argv" 2>/dev/null)" 'core.useReplaceRefs'

config_fixture live-config-filter
git_at config filter.fixture.required false
config_shim "2:${CASE}/fleet-hooks"
config_run
config_refused 'config: a filter key in the config' \
    "filter.fixture.required, a program the status or the fast-forward would run; nothing moved."

config_fixture live-config-fsmonitor
git_at config core.fsmonitor false
config_shim "2:${CASE}/fleet-hooks"
config_run
config_refused 'config: an fsmonitor key in the config' \
    "core.fsmonitor, a program the status or the fast-forward would run; nothing moved."

config_fixture live-config-read-fails
config_shim '1:fail'
config_run
config_refused 'config: a filter and fsmonitor read that fails' \
    "REFUSED: the filter and fsmonitor keys in the effective config of ${ROOT} could not be read (rc=128)"

config_fixture live-config-hooks-unset
config_shim '1:unset' '2:unset'
config_run
config_refused 'config: an unset hooks directory' \
    "REFUSED: the effective hooks directory of ${ROOT} is unset or not the fleet hooks directory ${CASE}/fleet-hooks"

config_fixture live-config-hooks-elsewhere
config_shim '1:unset' "2:${CASE}/elsewhere-hooks"
config_run
config_refused 'config: a hooks directory that is not the fleet one' \
    "REFUSED: the effective hooks directory of ${ROOT} is unset or not the fleet hooks directory ${CASE}/fleet-hooks"
absent 'config: and the hooks directory it read is never printed' "${OUT}" "${CASE}/elsewhere-hooks"

config_fixture live-config-hooks-read-fails
config_shim '1:unset' '2:fail'
config_run
config_refused 'config: a hooks read that fails' \
    "REFUSED: the effective hooks directory of ${ROOT} could not be read (rc=128)"

# A hook in .git/hooks is refused whatever the hooks setting names: git falls back to it once the setting goes.
for planted in 'file post-merge' 'link pre-push.sample' 'dir hooks.sample' 'file .hidden'; do
    config_fixture "live-hooks-${planted%% *}-${#planted}"
    case "${planted%% *}" in
        file) printf '#!/bin/sh\n' >"${ROOT}/.git/hooks/${planted#* }" ;;
        link) ln -s pre-commit.sample "${ROOT}/.git/hooks/${planted#* }" ;;
        dir) mkdir "${ROOT}/.git/hooks/${planted#* }" ;;
    esac
    config_shim '1:unset' "2:${CASE}/fleet-hooks"
    config_run
    config_refused "hooks: a ${planted%% *} named ${planted#* } in .git/hooks, with the fleet hooks set," \
        "REFUSED: ${ROOT}/.git/hooks holds ${planted#* }, which git runs as hooks the moment the hooks setting is not the fleet's"
done

config_fixture live-hooks-dir-link
rm -rf "${ROOT}/.git/hooks"
mkdir -p "${CASE}/elsewhere"
ln -s "${CASE}/elsewhere" "${ROOT}/.git/hooks"
config_shim '1:unset' "2:${CASE}/fleet-hooks"
config_run
config_refused 'hooks: a .git/hooks that is a symlink' "REFUSED: ${ROOT}/.git/hooks is a symlink"

fixture git-bounded-hang
started=${SECONDS}
run_lib_within 60 "GIT='${SCRIPT_DIR}/test-bin/hang/git -C ${ROOT}'; DEPLOY_GIT_TIMEOUT=2; refuse_if_dirty; printf 'PAST THE DIRTY CHECK\n' >&3"
took=$((SECONDS - started))
equals 'bounded: a git that never answers is refused' "RC=${RC}" 'RC=1'
contains 'bounded: and the refusal says git did not answer' "${OUT}" \
    "REFUSED: git did not answer in 2s: ${SCRIPT_DIR}/test-bin/hang/git -C ${ROOT} ${SEAM_WORDS} status --porcelain"
absent 'bounded: and nothing after it runs' "${OUT}" 'PAST THE DIRTY CHECK'
if [ "${took}" -lt 15 ]; then pass "bounded: and it took ${took}s, not the git's setsid grandchild's 20"; else fail "bounded: a hanging git held the deploy ${took}s"; fi

fixture git-bounded-alternates-fifo
fifo_at objects/info/alternates
run_lib_within 60 'DEPLOY_GIT_TIMEOUT=2; resolve'
equals 'bounded: a FIFO at objects/info/alternates, past the fast path, is refused' "RC=${RC}" 'RC=1'
contains 'bounded: and real git is named as the one that did not answer' "${OUT}" \
    "REFUSED: git did not answer in 2s: git -C ${ROOT} ${SEAM_WORDS} fetch origin"

fixture git-bounded-zero
run_lib_within 60 'DEPLOY_GIT_TIMEOUT=0; refuse_if_dirty; printf "PAST THE DIRTY CHECK\n" >&3'
contains 'bounded: a timeout of 0, which timeout reads as none, is refused' "${OUT}" \
    "REFUSED: DEPLOY_GIT_TIMEOUT '0' is not a whole number of seconds from 1 to 99999"
absent 'bounded: and nothing after it runs (timeout 0)' "${OUT}" 'PAST THE DIRTY CHECK'

# A git that ignores TERM outlives timeout's TERM; the KILL five seconds later exits 137, not 124.
fixture git-bounded-kill
started=${SECONDS}
run_lib_within 60 "GIT='${SCRIPT_DIR}/test-bin/ignore-term/git -C ${ROOT}'; DEPLOY_GIT_TIMEOUT=1; refuse_if_dirty; printf 'PAST THE DIRTY CHECK\n' >&3"
took=$((SECONDS - started))
contains 'bounded: a git that ignores TERM is killed and refused as not answering' "${OUT}" \
    "REFUSED: git did not answer in 1s: ${SCRIPT_DIR}/test-bin/ignore-term/git -C ${ROOT} ${SEAM_WORDS} status --porcelain"
absent 'bounded: and nothing after it runs (KILL)' "${OUT}" 'PAST THE DIRTY CHECK'
if [ "${took}" -ge 5 ] && [ "${took}" -lt 20 ]; then pass "bounded: and it took ${took}s, so the KILL ended it"; else fail "bounded: the TERM-ignoring git took ${took}s, not the 1s timeout plus the 5s KILL"; fi

# A read-back that fails is refused, never read as empty output (a dirty tree read as clean).
# Root reads a mode-000 file, so the case drops root's DAC override for its one shell.
fixture git-bounded-readback
same_as_committed /srv/deploy-test/es-driver
for which in out err; do
    case "${which}" in
        out) OUT=$(ROOT="${ROOT}" GIT="${SCRIPT_DIR}/test-bin/readback/git-out" setpriv --bounding-set=-dac_override,-dac_read_search -- \
            bash -c '. /srv/deploy-test/es-driver/summary.sh; . /srv/deploy-test/es-driver/preflight.sh; exec 3>&1; refuse_if_dirty; echo "PAST THE DIRTY CHECK"' 2>&1) ;;
        err) OUT=$(ROOT="${ROOT}" GIT="${SCRIPT_DIR}/test-bin/readback/git-err" setpriv --bounding-set=-dac_override,-dac_read_search -- \
            bash -c '. /srv/deploy-test/es-driver/summary.sh; . /srv/deploy-test/es-driver/preflight.sh; exec 3>&1; refuse_if_dirty; echo "PAST THE DIRTY CHECK"' 2>&1) ;;
    esac
    contains "bounded: a std${which} that cannot be read back is refused" "${OUT}" \
        "REFUSED: git output could not be read back: ${SCRIPT_DIR}/test-bin/readback/git-${which} ${SEAM_WORDS} status --porcelain"
    absent "bounded: and the tree is not read as clean (std${which})" "${OUT}" 'PAST THE DIRTY CHECK'
done

# Every deploy-time read in ledger.sh: a git that hangs on that one read stops the deploy.
hang_shim() { # the argv piece test-bin/hang-on/git hangs on; every other call is real git
    mkdir -p "${CASE}/shim"
    GIT_HANG_ON=$1
}
ledger_refused() { # label, the argv piece git hung on
    local refusal
    refusal=$(grep -m1 'REFUSED: git did not answer in 2s: ' <<<"${OUT}")
    equals "bounded ledger ($1): a git hanging on [$2] stops the deploy" "RC=${RC}" 'RC=1'
    contains "bounded ledger ($1): and the refusal names that read" "${refusal}" "$2"
    absent "bounded ledger ($1): and nothing after it runs" "${OUT}" 'PAST THE LEDGER READ'
}
for read in 'test_scope_of:rev-parse HEAD' 'test_scope_of:diff --no-ext-diff' 'test_scope_of:cat-file -e' 'test_scope_of:show ' 'gated:^{tree}'; do
    scope_fixture "git-bounded-ledger-${read%%:*}-${#read}" live ui
    scope_rows ci e2e
    hang_shim "${read#*:}"
    run_lib_within 30 "GATE_SHA=${SCOPE_SHA}; GATE_WHAT=head; GIT='${SCRIPT_DIR}/test-bin/hang-on/git -C ${ROOT}'; DEPLOY_GIT_TIMEOUT=2; gated; printf 'PAST THE LEDGER READ\n' >&3"
    ledger_refused "${read%%:*}" "${read#*:}"
done
for read in ':.github/workflows/ci.yml' 'cat-file blob'; do
    fixture "git-bounded-ledger-github-e2e-${#read}"
    ghe_fixture "${HEAD_SHA}"
    hang_shim "${read}"
    run_lib_within 30 "resolve; GIT='${SCRIPT_DIR}/test-bin/hang-on/git -C ${ROOT}'; DEPLOY_GIT_TIMEOUT=2; gated; printf 'PAST THE LEDGER READ\n' >&3"
    ledger_refused github_e2e "${read}"
done
fixture git-bounded-ledger-same-tree
hang_shim '^{tree}'
run_lib_within 30 "GIT='${SCRIPT_DIR}/test-bin/hang-on/git -C ${ROOT}'; DEPLOY_GIT_TIMEOUT=2; github_e2e_same_tree ${HEAD_SHA} ${MERGE_SHA}; printf 'PAST THE LEDGER READ\n' >&3"
ledger_refused github_e2e_same_tree '^{tree}'

# A TERM while git hangs leaves neither named temp file, with and without the caller's own TERM trap.
fixture git-bounded-term
same_as_committed /srv/deploy-test/es-driver
for caller in default own; do
    names="${CASE}/names-${caller}" marker="${CASE}/marker-${caller}"
    if [ "${caller}" = own ]; then term_trap="trap 'echo CALLER_TERM >>${marker}; exit 7' TERM"; else term_trap=:; fi
    bash -c '. /srv/deploy-test/es-driver/summary.sh; trap "echo CALLER_EXIT >>$1" EXIT; '"${term_trap}"'; DEPLOY_GIT_TIMEOUT=3; deploy_git_bounded '"${SCRIPT_DIR}"'/test-bin/bounded-term/names-git "$2"' \
        _ "${marker}" "${names}" 2>/dev/null &
    pid=$!
    for _ in $(seq 50); do [ -s "${names}" ] && break; sleep 0.2; done
    kill -TERM "${pid}"
    wait "${pid}"
    rc=$?
    equals "bounded TERM (${caller} TERM trap): git wrote to two named temp files" "$(grep -c '^/tmp/deploy-git\.' "${names}")" 2
    equals "bounded TERM (${caller} TERM trap): and neither is left" "$(while read -r f; do f=${f% (deleted)}; [ ! -e "${f}" ] || printf '%s ' "${f}"; done <"${names}")" ''
    if [ "${caller}" = own ]; then
        equals 'bounded TERM: the caller'\''s TERM trap ran, then its EXIT trap' "rc=${rc} $(tr '\n' ' ' <"${marker}")" 'rc=7 CALLER_TERM CALLER_EXIT '
    else
        equals 'bounded TERM: with no TERM trap the deploy dies of TERM' "rc=${rc}" 'rc=143'
    fi
done
equals 'bounded: the caller'\''s traps come back after the call, an ignored one still ignored' \
    "$(bash -c '. /srv/deploy-test/es-driver/summary.sh; trap "echo CALLER_EXIT" EXIT; trap "" TERM; deploy_git_bounded true; trap -p EXIT INT TERM')" \
    "trap -- 'echo CALLER_EXIT' EXIT"$'\n'"trap -- '' SIGTERM"$'\n'"CALLER_EXIT"

fixture record-other-owner
mkdir -m 700 "${CASE}/records"
( umask 077; : >"${CASE}/records/root.record" )
chown nobody "${CASE}/records/root.record"
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
contains 'a 600 record owned by another uid is refused' "${OUT}" "$(unsafe)"
unrecorded 'another owner'

fixture record-live-default
run_lib 'MERGE_SHA=$($GIT rev-parse origin/main); unset DEPLOY_RECORD_ROOT; GATED=ledger; finish "$MERGE_SHA"'
contains 'a ROOT outside /var/www/ never defaults to the live record' "${OUT}" \
    "REFUSED: ROOT ${ROOT} is not under /var/www/ and DEPLOY_RECORD_ROOT is unset: only a live tree writes the live record."
equals 'live default: the exit' "RC=${RC}" 'RC=1'

fixture record-bad-name
run_lib "${LAND}"'ROOT="$ROOT/."; GATED=ledger; finish "$MERGE_SHA"'
contains 'a ROOT whose last part is not a record name is refused' "${OUT}" \
    "REFUSED: ROOT ${ROOT}/. ends in '.', which is not a record name the live tripwire reads."
equals 'bad name: the exit' "RC=${RC}" 'RC=1'
equals 'bad name: and nothing is created' "$(find "${CASE}/records" 2>/dev/null | wc -l)" '0'

fixture record-torn
mkdir -m 700 "${CASE}/records"
( umask 077; printf 'DONE %s 2026-10-03T00:00:00Z /torn' "${LIVE_SHA}" >"${CASE}/records/root.record" )
run_lib "${LAND}"'GATED=ledger; finish "$MERGE_SHA"'
equals 'a row after a torn last line starts on its own line' "$(tripwire_verdict "${CASE}/records/root.record" "${MERGE_SHA}")" '0'

fixture record-rollback
run_lib "${LAND}"'( deploy_record_rollback "$MERGE_SHA" runbook-rollback ) >&3 2>&3'
contains 'a rollback says what it recorded' "${OUT}" "ROLLBACK ${MERGE_SHA} recorded"
matches 'the ROLLBACK row is the full sha, the time and its source' "$(cat "${CASE}/records/root.record")" \
    "^ROLLBACK ${MERGE_SHA} ${RECORD_UTC} runbook-rollback\$"
equals 'and the live tripwire'\''s awk reads that sha as live' "$(tripwire_verdict "${CASE}/records/root.record" "${MERGE_SHA}")" '0'

fixture record-rollback-refused
run_lib "${LAND}"'( deploy_record_rollback "${MERGE_SHA:0:7}" runbook ) >&3 2>&3; echo "rc=$?" >&3; ( deploy_record_rollback "$MERGE_SHA" "two words" ) >&3 2>&3; echo "rc=$?" >&3; ( deploy_record_rollback "$MERGE_SHA" RED ) >&3 2>&3; echo "rc=$?" >&3'
contains 'a rollback with a short sha is refused' "${OUT}" \
    "REFUSED: '${MERGE_SHA:0:7}' is not a full 40-hex sha, and root's record ${CASE}/records/root.record takes nothing less."
contains 'a rollback whose source is not one word is refused' "${OUT}" 'REFUSED: a ROLLBACK row names its source in one word.'
contains 'a rollback whose source is RED is refused' "${OUT}" 'REFUSED: RED is not a source: the live tripwire reads it as a RED verdict.'
equals 'and each refusal returns 1' "$(printf '%s\n' "${OUT}" | grep -c '^rc=1$')" '3'
equals 'refused rollbacks: no record row' "$(rows "${CASE}/records/root.record")" '0'

# --- 6c. the build hash: read as the app user, and never through a link (card 363) -----
fixture build-hash
BUILD="${CASE}/build" BUILD_ROOT_FILE="${CASE}/build-root-file" BUILD_PRIVATE="${CASE}/build-private"
for b in "${BUILD}" "${BUILD_ROOT_FILE}" "${BUILD_PRIVATE}"; do
    mkdir -p "${b}/assets" && printf '{}\n' >"${b}/manifest.json" && printf 'app\n' >"${b}/assets/app.js" || exit 1
done
printf 'root only\n' >"${CASE}/root-only"
chmod 600 "${CASE}/root-only"
cp "${CASE}/root-only" "${BUILD_ROOT_FILE}/assets/root.js"
mkdir -m 700 "${BUILD_PRIVATE}/private"
printf 'x\n' >"${BUILD_PRIVATE}/private/x.js"
chmod 711 "${WORK}" "${CASE}"
canary_dir "${WORK}/canary-build" app.js; CANARY_BEFORE="$(canary "${WORK}/canary-build")"
chown -R nobody:nogroup "${BUILD}"
# Deepest first, so no chown goes through a directory nobody owns; root.js and private/ stay root's.
for b in "${BUILD_ROOT_FILE}" "${BUILD_PRIVATE}"; do chown -h nobody:nogroup "${b}/assets/app.js" "${b}/manifest.json" "${b}/assets" "${b}"; done
swap_in "${BUILD}/assets" "${WORK}/canary-build" || fail 'build hash: the swap happened'
# After the hand-over every write into the build runs as nobody; the swap window (driver-copy.sh) shows a root write
# as a change to root's canary (decision: root-writes-before-the-hand-over).
build_plant() { as_nobody ln -s -- "${CASE}/root-only" "${BUILD}/assets/planted.js"; }
build_append() { as_nobody sh -c 'printf "changed\n" >>"$1"' _ "${BUILD}/assets/app.js"; }
build_plant 2>/dev/null
build_append 2>/dev/null
swap_out "${BUILD}/assets"
equals 'build hash: nothing root writes after the hand-over goes through the build' "$(canary "${WORK}/canary-build")" "${CANARY_BEFORE}"
build_hash() { APP_USER_SEAM=nobody; run_lib 'h=$(deploy_build_hash "'"${1:-${BUILD}}"'"); printf "RC=%s HASH=%s\n" "$?" "$h" >&3'; }
build_hash
HASH_BEFORE="${OUT}"
matches 'build hash: a build the app user can read hashes to one sha256' "${OUT}" '^RC=0 HASH=[0-9a-f]{64}$'
build_hash
equals 'build hash: the same build hashes the same' "${OUT}" "${HASH_BEFORE}"
build_plant || fail 'build hash: nobody could not plant its link'
build_hash
equals 'build hash: a link to a root-only file is neither followed nor hashed' "${OUT}" "${HASH_BEFORE}"
as_nobody rm -f -- "${BUILD}/assets/planted.js"
build_append || fail 'build hash: nobody could not change its own file'
build_hash
matches 'build hash: a changed file changes the hash' "${OUT}" '^RC=0 HASH=[0-9a-f]{64}$'
absent 'build hash: and it is not the old one' "${OUT}" "${HASH_BEFORE#RC=0 HASH=}"
build_hash "${BUILD_ROOT_FILE}"
matches 'build hash: a file the app user cannot read refuses' "${OUT}" '^RC=1 HASH=$'
contains 'build hash: and says so' "$(cat "${LOGFILE}")" "REFUSED: ${BUILD_ROOT_FILE} could not be hashed as nobody, so no build is named"
build_hash "${BUILD_PRIVATE}"
matches 'build hash: a directory the app user cannot list refuses' "${OUT}" '^RC=1 HASH=$'
build_hash
matches 'build hash: back to readable, it hashes again' "${OUT}" '^RC=0 HASH=[0-9a-f]{64}$'
APP_USER_SEAM=nobody
run_lib 'h=$(deploy_build_hash "'"${CASE}/no-build"'"); printf "RC=%s HASH=%s\n" "$?" "$h" >&3'
matches 'build hash: no build directory refuses' "${OUT}" '^RC=1 HASH=$'
APP_USER_SEAM=nobody
run_lib 'h=$(deploy_build_hash ""); printf "RC=%s HASH=%s\n" "$?" "$h" >&3'
matches 'build hash: an empty directory refuses, never hashing the working directory' "${OUT}" '^RC=1 HASH=$'
contains 'build hash: and names it' "$(cat "${LOGFILE}")" "REFUSED: deploy_build_hash: '' is not an absolute directory"

# --- 7. the after-deploy cleanup ----------------------------------------------------
on_disk() { if [ -d "$1" ]; then printf 'there'; else printf 'gone'; fi; }

# base, headRef, and optionally the merge commit gh reports and the state.
gh_json() {
    printf '{"headRefOid":"%s","mergeCommit":{"oid":"%s"},"state":"%s","baseRefName":"%s","headRefName":"%s"}\n' \
        "${HEAD_SHA}" "${3:-${MERGE_SHA}}" "${4:-MERGED}" "$1" "$2" >"${CASE}/gh.json"
}

# The fixture plus a linked worktree on the pull request's branch, a `side` branch whose
# commit is on neither main nor a remote, and a process list holding one unrelated pid.
cleanup_fixture() {
    fixture "$1"
    WT="${CASE}/wt-pr"
    git_at worktree add -q "${WT}" pr
    git_at branch -q side "${FIXTURE_SIDE_SHA}"
    SIDE_SHA="${FIXTURE_SIDE_SHA}"
    mkdir -p "${CASE}/proc/1"
    ln -s "${CASE}" "${CASE}/proc/1/cwd"
    gh_json main pr
}

# Every cleanup case runs the wiring the projects will use — armed as an EXIT trap under
# the options their deploy scripts set — so each one also proves the deploy still ends 0.
CLEAN_CALL="${LAND}"'REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; finish "$MERGE_SHA"'
FAKE_SET="$(printf 'a-lane\n' | sha256sum | cut -d' ' -f1)"

cleanup_fixture cleanup-clean
DOCKER_IDS='c1'
DOCKER_MOUNTS="${CASE}/somewhere-else"
run_lib "${CLEAN_CALL}"
contains 'a merged, clean, unused worktree is removed' "${OUT}" \
    "CLEANUP #73 worktrees removed 1 kept 0 (none) scratch reaped 0 kept 0 (no lane is labelled gcotcheza/fixture #73)"
equals 'and it is gone from disk' "$(on_disk "${WT}")" 'gone'
equals 'the cleanup prints one summary line' "$(printf '%s\n' "${OUT}" | grep -c '^CLEANUP #')" '1'
equals 'and the deploy it hangs off still exits 0' "${RC}" '0'

cleanup_fixture cleanup-dirty
printf 'uncommitted\n' >>"${WT}/app/feature.txt"
run_lib "${CLEAN_CALL}"
contains 'a dirty worktree is kept and the reason names the check' "${OUT}" \
    'worktrees removed 0 kept 1 (dirty)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

# A worker lane is CASE itself here: its .fleet-scratch label sits one level above the worktree.
cleanup_fixture cleanup-lane-held
printf 'repo=gcotcheza/fixture\npr=73\nkeep=outlives the deploy\n' >"${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'a clean worktree inside a lane labelled keep= is kept' "${OUT}" \
    'worktrees removed 0 kept 1 (laneKeep)'
contains 'and the deploy log names the label' "$(cat "${LOGFILE}")" \
    "CLEANUP keep laneKeep ${WT} (its lane label ${CASE}/.fleet-scratch carries keep=)"
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'
equals 'and the deploy still exits 0' "${RC}" '0'

cleanup_fixture cleanup-lane-held-deeper
mkdir -p "${CASE}/lane"
git_at worktree move "${WT}" "${CASE}/lane/wt-pr"
WT="${CASE}/lane/wt-pr"
printf 'keep=the reason is all it says\n' >"${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'a keep= label two levels above the worktree still holds it' "${OUT}" \
    'worktrees removed 0 kept 1 (laneKeep)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-lane-unheld
printf 'repo=gcotcheza/fixture\npr=73\n' >"${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'a clean worktree inside a lane labelled without keep= is removed' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'
equals 'and it is gone from disk' "$(on_disk "${WT}")" 'gone'

cleanup_fixture cleanup-lane-keep-blank
printf 'repo=gcotcheza/fixture\npr=73\nkeep=  \n' >"${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'a keep= line with a blank reason still holds the worktree' "${OUT}" \
    'worktrees removed 0 kept 1 (laneKeep)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-lane-keep-not-indented
printf 'repo=gcotcheza/fixture\npr=73\n keep=indented\n' >"${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'keep= counts only at the start of a line, as the reapers read it' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'

cleanup_fixture cleanup-lane-label-fifo
mkfifo "${CASE}/.fleet-scratch"
run_lib_within 30 "${CLEAN_CALL}"
equals 'a FIFO in place of the lane label is not waited on' "RC=${RC}" 'RC=0'
contains 'and the worktree is kept, saying the label could not be read' "$(cat "${LOGFILE}")" \
    "CLEANUP keep laneKeep ${WT} (${CASE}/.fleet-scratch is not a plain file, so a keep= could not be ruled out)"
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-lane-label-dir
mkdir "${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'a directory in place of the lane label keeps the worktree' "${OUT}" \
    'worktrees removed 0 kept 1 (laneKeep)'

# The link's target is a plain label without keep=: following it would remove the worktree.
cleanup_fixture cleanup-lane-label-symlink
printf 'repo=gcotcheza/fixture\npr=73\n' >"${CASE}/target-label"
ln -s "${CASE}/target-label" "${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'a symbolic link to a plain file in place of the lane label keeps the worktree' "$(cat "${LOGFILE}")" \
    "CLEANUP keep laneKeep ${WT} (${CASE}/.fleet-scratch is a symbolic link, so a keep= could not be ruled out)"
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-lane-label-dangling
ln -s "${CASE}/no-such-label" "${CASE}/.fleet-scratch"
run_lib "${CLEAN_CALL}"
contains 'a dangling symbolic link in place of the lane label keeps the worktree' "$(cat "${LOGFILE}")" \
    "CLEANUP keep laneKeep ${WT} (${CASE}/.fleet-scratch is a symbolic link, so a keep= could not be ruled out)"
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

# The stub stands for a read that ran out its time, as one on a blocking file would.
cleanup_fixture cleanup-lane-label-timeout
printf 'repo=gcotcheza/fixture\npr=73\n' >"${CASE}/.fleet-scratch"
run_lib "CLEANUP_TIMEOUT=${SCRIPT_DIR}/test-bin/timed-out/timeout; ${CLEAN_CALL}"
contains 'a lane label whose read timed out keeps the worktree' "$(cat "${LOGFILE}")" \
    "CLEANUP keep laneKeep ${WT} (${CASE}/.fleet-scratch could not be read (exit 124), so a keep= could not be ruled out)"
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'
equals 'and the deploy still exits 0' "${RC}" '0'

# CASE stands for /var/www/<app>-worktrees here: outside the scratch root, its label is never read.
cleanup_fixture cleanup-lane-outside-scratch
printf 'keep=not a lane\n' >"${CASE}/.fleet-scratch"
run_lib "CLEANUP_SCRATCH_ROOT=${WORK}/scratch-root; ${CLEAN_CALL}"
contains 'a keep= label above a worktree outside the scratch root is not read' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'
equals 'and it is gone from disk' "$(on_disk "${WT}")" 'gone'

# CASE is the scratch root itself: the walk stops below it, so a label on the root is no lane's.
cleanup_fixture cleanup-lane-label-on-scratch-root
printf 'keep=not a lane\n' >"${CASE}/.fleet-scratch"
run_lib "CLEANUP_SCRATCH_ROOT=${CASE}; ${CLEAN_CALL}"
contains 'a keep= label on the scratch root itself is not read' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'
equals 'and the worktree under it is gone from disk' "$(on_disk "${WT}")" 'gone'

cleanup_fixture cleanup-rootfiles
ROOT_UID_SEAM="$(stat -c %u "${WT}/app/base.txt")"
run_lib "${CLEAN_CALL}"
contains 'a worktree carrying a file owned by the privileged uid is kept' "${OUT}" \
    'worktrees removed 0 kept 1 (rootfiles)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

# The worktree moved and linked back: git lists the link path, and the link itself is not the uid's.
cleanup_fixture cleanup-rootfiles-linked
ROOT_UID_SEAM="$(stat -c %u "${WT}/app/base.txt")"
mv "${WT}" "${WT}-moved"
ln -s "${WT}-moved" "${WT}"
chown -h 65534:65534 "${WT}"
run_lib "${CLEAN_CALL}"
contains 'a worktree listed by a link path, carrying a privileged-uid file, is kept' "${OUT}" \
    'worktrees removed 0 kept 1 (rootfiles)'
absent 'and no by-hand removal line is printed for it' "${OUT}" 'linked worktree, not removed'
equals 'and the directory behind the link is still on disk' "$(on_disk "${WT}-moved")" 'there'
contains 'and git still lists it, so no half-removal deleted its record' "$(git_at worktree list --porcelain)" \
    "worktree ${WT}"$'\n'

# CLEANUP_FIND and CLEANUP_REALPATH are the pins: no find or realpath earlier on PATH decides a cleanup.
# No fake is put on PATH (decision: deploy-lib-driver-runs-from-a-fixed-root-copy), so the pin is read.
equals 'cleanup.sh runs find and realpath only through its fixed absolute seams' \
    "$(grep -cxE 'CLEANUP_FIND=/usr/bin/find|CLEANUP_REALPATH=/usr/bin/realpath' "${LIB_DIR}/cleanup.sh"):$(grep -cE '(^|[;&|]|\$\()[[:space:]]*(find|realpath)[[:space:]]' "${LIB_DIR}/cleanup.sh")" '2:0'
cleanup_fixture cleanup-find-pinned
ROOT_UID_SEAM="$(stat -c %u "${WT}/app/base.txt")"
run_lib "${CLEAN_CALL}"
contains 'the pinned find keeps a worktree that holds a root-owned file' "${OUT}" \
    'worktrees removed 0 kept 1 (rootfiles)'
equals 'and the pin left that worktree on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-head-nowhere
git_at worktree add -q "${CASE}/wt-side" side
gh_json main side
run_lib "${CLEAN_CALL}"
contains 'a head on neither main nor a remote branch is kept' "${OUT}" \
    'worktrees removed 0 kept 1 (headOnRemote)'
equals 'and it is still on disk' "$(on_disk "${CASE}/wt-side")" 'there'

# The tag is on side, not on the merge, so either merge-base read of the short name changes the summary (card 1995).
cleanup_fixture cleanup-main-tag-planted
git_at worktree add -q "${CASE}/wt-side" side
gh_json main side
git_at tag origin/main "${SIDE_SHA}"
run_lib 'REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; exit 0'
contains 'a tag named origin/main on an unmerged head is not taken for main' "${OUT}" \
    'worktrees removed 0 kept 1 (headOnRemote)'
equals 'and it is still on disk' "$(on_disk "${CASE}/wt-side")" 'there'

cleanup_fixture cleanup-head-on-remote
git_at push -q origin side:refs/heads/side
git_at fetch -q origin
git_at worktree add -q "${CASE}/wt-side" side
gh_json main side
run_lib "${CLEAN_CALL}"
contains 'a head a remote branch still contains is removed' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'
equals 'and it is gone from disk' "$(on_disk "${CASE}/wt-side")" 'gone'

cleanup_fixture cleanup-merge-not-in-main
gh_json main pr "${SIDE_SHA}"
run_lib "${CLEAN_CALL}"
contains 'a merge commit that is not an ancestor of origin/main examines nothing' "${OUT}" \
    "CLEANUP #73 worktrees not examined (mergeInMain: merge ${SIDE_SHA} is not an ancestor of origin/main) scratch not reaped (mergeInMain)"
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-base-not-main
gh_json release-2026 pr
run_lib "${CLEAN_CALL}"
contains 'a pull request merged into another base examines nothing' "${OUT}" \
    'CLEANUP #73 worktrees not examined (base: merged into release-2026, not main) scratch not reaped (base)'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-not-merged
gh_json main pr "${MERGE_SHA}" OPEN
run_lib "${CLEAN_CALL}"
contains 'an unmerged pull request examines nothing' "${OUT}" \
    'CLEANUP #73 worktrees not examined (notMerged: state OPEN) scratch not reaped (notMerged)'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-procs-inside
mkdir -p "${CASE}/proc/4242"
ln -s "${WT}/app" "${CASE}/proc/4242/cwd"
run_lib "${CLEAN_CALL}"
contains 'a worktree a running process sits in is kept' "${OUT}" \
    'worktrees removed 0 kept 1 (procs)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-procs-unreadable
PROC_ROOT_SEAM="${CASE}/no-such-proc"
run_lib "${CLEAN_CALL}"
contains 'an unreadable process list keeps the worktree rather than reading as none' "${OUT}" \
    'worktrees removed 0 kept 1 (procs)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-mounts
DOCKER_IDS='c1'
DOCKER_MOUNTS="${CASE}/wt-pr/storage"
run_lib "${CLEAN_CALL}"
contains 'a worktree a running container mounts is kept' "${OUT}" \
    'worktrees removed 0 kept 1 (mounts)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-mounts-unreadable
DOCKER_RC=1
run_lib "${CLEAN_CALL}"
contains 'a docker that cannot be asked keeps the worktree' "${OUT}" \
    'worktrees removed 0 kept 1 (mounts)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

# git's record names the worktree through a linked parent, ${CASE}/via -> ${CASE} (card 677).
via_parent() {
    ln -s "${CASE}" "${CASE}/via"
    printf '%s/via/wt-pr/.git\n' "${CASE}" >"${ROOT}/.git/worktrees/wt-pr/gitdir"
}
# Every name, type and file content under a folder, as one hash: any change to it changes the hash.
tree_print() { (cd -- "$1" && find . -printf '%y %p\n' | LC_ALL=C sort && find . -type f -exec sha256sum {} + | LC_ALL=C sort) 2>&1 | sha256sum; }

# The worktree itself moved and linked back, unused: worktree remove would empty the target, then fail.
cleanup_fixture cleanup-linked-unused
mv "${WT}" "${WT}-moved"
ln -s "${WT}-moved" "${WT}"
BEFORE_PRINT="$(tree_print "${WT}-moved")"
BEFORE_FILES="$(find "${WT}-moved" -type f | wc -l)"
run_lib "${CLEAN_CALL}"
contains 'an unused worktree listed by its own link is kept' "${OUT}" 'worktrees removed 0 kept 1 (link)'
equals 'and the summary says so in one line, with the safe by-hand sequence' "$(grep -F 'linked worktree, not removed' <<<"${OUT}")" \
    "CLEANUP #73 kept ${WT} -> ${WT}-moved: linked worktree, not removed; remove by hand with: git -C ${ROOT} worktree repair ${WT}-moved && { [ ! -L ${WT} ] || unlink -- ${WT}; } && git -C ${ROOT} worktree remove ${WT}-moved"
equals 'and it never removes by the link path, which empties the target' "$(grep -cE "worktree remove ${WT//./\\.}( |;|\$)" <<<"${OUT}")" 0
equals 'and the tracked file behind the link is still there' "$(cat "${WT}-moved/app/base.txt" 2>/dev/null)" 'base'
equals 'and the real folder holds as many files' "$(find "${WT}-moved" -type f | wc -l)" "${BEFORE_FILES}"
equals 'and its names and contents are unchanged' "$(tree_print "${WT}-moved")" "${BEFORE_PRINT}"
absent 'and no removal was tried' "${OUT}" '(remove)'
contains 'and the read-only preview says it carries no ignored path' "${OUT}" "CLEANUP #73 preview of ${WT}-moved: 0 ignored paths"

# A linked worktree with an ignored build/out.log and no .env: the preview counts and names it (S7), then the line.
cleanup_fixture cleanup-linked-ignored-build
mv "${WT}" "${WT}-moved"
ln -s "${WT}-moved" "${WT}"
mkdir -p "${ROOT}/.git/info" "${WT}-moved/build"
printf 'build/\n' >>"${ROOT}/.git/info/exclude"
printf 'log\n' >"${WT}-moved/build/out.log"
run_lib "${CLEAN_CALL}"
contains 'a linked worktree with only an ignored build/ is kept as a link' "${OUT}" 'worktrees removed 0 kept 1 (link)'
contains 'and the read-only preview counts and names the ignored path' "${OUT}" \
    "CLEANUP #73 preview of ${WT}-moved: 1 ignored path(s), which worktree remove deletes: build/"$'\n'
equals 'and the by-hand line comes right after it' "$(grep -F -A1 'preview of' <<<"${OUT}" | tail -n 1 | grep -cF 'linked worktree, not removed')" 1
equals 'and the ignored file is still there' "$(cat "${WT}-moved/build/out.log" 2>/dev/null)" 'log'

# Paths with a space and shell metacharacters: the printed line is %q-quoted, and run as printed it ends clean.
cleanup_fixture cleanup-linked-quoted
mkdir -p "${CASE}/real dir"
mv "${WT}" "${CASE}/real dir/wt \$(touch pwned)"
LNK="${CASE}/link 'a';b"
ln -s "${CASE}/real dir/wt \$(touch pwned)" "${LNK}"
printf '%s/.git\n' "${LNK}" >"${ROOT}/.git/worktrees/wt-pr/gitdir"
run_lib "${CLEAN_CALL}"
contains 'a linked worktree with metacharacters in its paths is kept' "${OUT}" 'worktrees removed 0 kept 1 (link)'
BYHAND="$(grep -F 'linked worktree, not removed' <<<"${OUT}")"
BYHAND="${BYHAND#*remove by hand with: }"
(cd -- "${CASE}" && bash -c "${BYHAND}") >"${CASE}/byhand.out" 2>&1
equals 'and the printed sequence, run as printed, exits 0' "$?" 0
equals 'and leaves no link' "$([ -L "${LNK}" ] && echo there || echo gone)" 'gone'
equals 'and no real folder' "$(on_disk "${CASE}/real dir/wt \$(touch pwned)")" 'gone'
absent 'and no worktree record' "$(git_at worktree list --porcelain)" 'wt-pr'
equals 'and ran nothing from the path' "$([ -e "${CASE}/pwned" ] && echo ran || echo quoted)" 'quoted'

# Listed through a linked parent, unused: kept as a link, and the line names both paths.
cleanup_fixture cleanup-parent-linked-unused
via_parent
BEFORE_PRINT="$(tree_print "${WT}")"
run_lib "${CLEAN_CALL}"
contains 'a worktree listed through a linked parent is kept' "${OUT}" 'worktrees removed 0 kept 1 (link)'
contains 'and the summary names the listed and the real path' "${OUT}" "CLEANUP #73 kept ${CASE}/via/wt-pr -> ${WT}: linked worktree, not removed"
equals 'and its real folder is unchanged' "$(tree_print "${WT}")" "${BEFORE_PRINT}"

# Listed through a linked parent, with a process inside: a cwd reads as the real path, never the listed one.
cleanup_fixture cleanup-parent-linked-proc-inside
via_parent
mkdir -p "${CASE}/proc/4242"
ln -s "${WT}/app" "${CASE}/proc/4242/cwd"
run_lib "${CLEAN_CALL}"
contains 'a linked worktree with a process in its real folder is kept for the process' "${OUT}" 'worktrees removed 0 kept 1 (procs)'
absent 'and no by-hand removal line is printed for it' "${OUT}" 'linked worktree, not removed'

# A linked worktree with an ignored .env: worktree remove without --force deletes ignored files, so no line.
cleanup_fixture cleanup-linked-ignored-env
mv "${WT}" "${WT}-moved"
ln -s "${WT}-moved" "${WT}"
mkdir -p "${ROOT}/.git/info"
printf '.env\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}-moved/.env"
run_lib "${CLEAN_CALL}"
contains 'a linked worktree carrying an ignored .env is kept for the .env' "${OUT}" 'worktrees removed 0 kept 1 (envfiles)'
absent 'and no by-hand removal line is printed for it' "${OUT}" 'linked worktree, not removed'
equals 'and the .env is still there' "$(cat "${WT}-moved/.env" 2>/dev/null)" 'fixture'

# A bind source written through a link of its own still names the worktree.
cleanup_fixture cleanup-mounts-source-link
ln -s "${CASE}" "${CASE}/via"
DOCKER_IDS='c1'
DOCKER_MOUNTS="${CASE}/via/wt-pr/storage"
run_lib "${CLEAN_CALL}"
contains 'a container whose bind source reaches the worktree through a link keeps it' "${OUT}" \
    'worktrees removed 0 kept 1 (mounts)'
equals 'and its tracked file is still there' "$(cat "${WT}/app/base.txt" 2>/dev/null)" 'base'

cleanup_fixture cleanup-realpath-pinned
run_lib "${CLEAN_CALL}"
contains 'through the pinned realpath a plain unused worktree is removed' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'

# The worktree vanishes after the status check: no real path, so nothing is ruled out.
cleanup_fixture cleanup-realpath-unreadable
WT_GIT_SEAM="${SCRIPT_DIR}/test-bin/vanish/git"
run_lib "${CLEAN_CALL}"
contains 'a worktree whose real path cannot be read is kept, and the reason says so' "${OUT}" \
    'worktrees removed 0 kept 1 (realpath)'
equals 'and it is still on disk' "$(on_disk "${WT}.gone")" 'there'

# The dirty check passes, then the mounts step dirties the tree: the only shape in which
# `worktree remove` itself refuses, and so the only shape a --force would rescue.
cleanup_fixture cleanup-never-forced
DOCKER_IDS='c1'
DOCKER_MOUNTS="${CASE}/somewhere-else"
DOCKER_DIRTY="${WT}/app/feature.txt"
run_lib "${CLEAN_CALL}"
contains 'a tree that went dirty after the dirty check is kept, never forced' "${OUT}" \
    'worktrees removed 0 kept 1 (remove)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

# Two guards keep the deployed checkout out of the candidates, and in a real repository
# each one covers for the other; ROOT is moved here so one case can fail one of them.
cleanup_fixture cleanup-first-block-excluded
gh_json main main
mkdir -p "${CASE}/not-the-checkout/.git"; printf 'ref: refs/heads/main\n' >"${CASE}/not-the-checkout/.git/HEAD"
run_lib "REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; ROOT=${CASE}/not-the-checkout; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; exit 0"
contains 'the first worktree git lists is never a candidate' "${OUT}" \
    'CLEANUP #73 worktrees removed 0 kept 0 (none)'
equals 'and the checkout is still on disk' "$(on_disk "${ROOT}")" 'there'

cleanup_fixture cleanup-worktree-fifo
fifo_at worktrees/wt-pr/HEAD
run_lib_within 30 "REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; exit 0"
equals 'cleanup: a FIFO in a worktree'\''s admin directory is not waited on' "RC=${RC}" 'RC=0'
contains 'cleanup: and it does not run, saying why' "${OUT}" "CLEANUP #73 did not run: $(plain_refusal)."
equals 'cleanup: and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-root-path-excluded
# A ROOT whose .git is a gitfile is refused before git runs, so the moved ROOT gets a plain .git of its own.
mv "${WT}/.git" "${CASE}/wt-gitfile"; mkdir "${WT}/.git"; printf 'ref: refs/heads/main\n' >"${WT}/.git/HEAD"
run_lib "REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; ROOT=${WT}; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; exit 0"
contains 'the worktree at the deployed path is never a candidate' "${OUT}" \
    'CLEANUP #73 worktrees removed 0 kept 0 (none)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-worktree-list-unreadable
run_lib "REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; GIT=\"${SCRIPT_DIR}/test-bin/worktree-exit3/git -C ${ROOT}\"; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; ${LAND}finish \"\$MERGE_SHA\""
contains 'a worktree list that fails says so rather than reading as no worktrees' "${OUT}" \
    'CLEANUP #73 worktrees not listed (worktree list exited 3)'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

# A worktree git lists without a HEAD line: the head is unknown, and an unknown head is
# kept on doubt rather than put through the two ancestry questions with an empty sha.
cleanup_fixture cleanup-head-unlisted
run_lib "REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; GIT=\"${SCRIPT_DIR}/test-bin/worktree-no-head/git -C ${ROOT}\"; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; ${LAND}finish \"\$MERGE_SHA\""
contains 'a worktree listed with no HEAD line is kept on doubt, not judged' "${OUT}" \
    'CLEANUP #73 worktrees removed 0 kept 1 (headInMain)'
equals 'and that worktree is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-status-hangs
WT_GIT_SEAM="${SCRIPT_DIR}/test-bin/status-hangs/git"
started=${SECONDS}
run_lib_within 60 "REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; DEPLOY_GIT_TIMEOUT=2; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; ${LAND}finish \"\$MERGE_SHA\""
took=$((SECONDS - started))
contains 'cleanup: a worktree whose git status never answers is kept, not waited on' "${OUT}" \
    'CLEANUP #73 worktrees removed 0 kept 1 (status)'
contains 'cleanup: and the deploy still reports DONE' "${OUT}" "DONE #73 live ${MERGE_SHA}"
equals 'cleanup: and that worktree is still on disk' "$(on_disk "${WT}")" 'there'
if [ "${took}" -lt 15 ]; then pass "cleanup: and it took ${took}s, not the git's setsid grandchild's 20"; else fail "cleanup: a hanging git status held the clean-up ${took}s"; fi

# A timeout in the clean-up says so, and the clean-up makes no further git call on that question.
cleanup_hang_run() { # the argv piece root's git hangs on; every call is logged to shim/argv
    hang_shim "$1"
    run_lib_within 60 "REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; DEPLOY_GIT_TIMEOUT=2; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; ${LAND}GIT='${SCRIPT_DIR}/test-bin/hang-on/git -C ${ROOT}'; finish \"\$MERGE_SHA\""
}
cleanup_fixture cleanup-merge-base-hangs
cleanup_hang_run ' merge-base '
contains 'cleanup: a merge-base that never answers is named as a timeout, not as a merge outside main' "${OUT}" \
    'CLEANUP #73 worktrees not examined (mergeInMain: merge-base: git did not answer in 2s) scratch not reaped (mergeInMain)'
equals 'cleanup: and no second git call is made on it' "$(grep -c '' "${CASE}/shim/argv")" 1
contains 'cleanup: and the deploy still reports DONE (merge-base)' "${OUT}" "DONE #73 live ${MERGE_SHA}"
equals 'cleanup: and the worktree is still on disk (merge-base)' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-head-merge-base-hangs
git_at worktree add -q "${CASE}/wt-side" side
gh_json main side
cleanup_hang_run " merge-base --is-ancestor ${SIDE_SHA} "
contains 'cleanup: a worktree whose merge-base never answers is kept' "${OUT}" 'worktrees removed 0 kept 1 (headInMain)'
contains 'cleanup: and the deploy log names the timeout' "$(cat "${LOGFILE}")" \
    "CLEANUP keep headInMain ${CASE}/wt-side (merge-base: git did not answer in 2s, so head ${SIDE_SHA:0:7} is not known to be in origin/main)"
absent 'cleanup: and branch -r is not asked after it' "$(cat "${CASE}/shim/argv")" 'branch -r'
equals 'cleanup: and that worktree is still on disk (head merge-base)' "$(on_disk "${CASE}/wt-side")" 'there'

cleanup_fixture cleanup-branch-r-hangs
git_at worktree add -q "${CASE}/wt-side" side
gh_json main side
cleanup_hang_run ' branch -r '
contains 'cleanup: a worktree whose branch -r never answers is kept' "${OUT}" 'worktrees removed 0 kept 1 (headOnRemote)'
contains 'cleanup: and the deploy log names the timeout (branch -r)' "$(cat "${LOGFILE}")" \
    "CLEANUP keep headOnRemote ${CASE}/wt-side (branch -r: git did not answer in 2s, so no remote branch is known to contain head ${SIDE_SHA:0:7})"
equals 'cleanup: and that worktree is still on disk (branch -r)' "$(on_disk "${CASE}/wt-side")" 'there'

cleanup_fixture cleanup-reaper-error
REAP_DRY_RC=2
REAP_DRY_OUT='error:     /srv/worker-scratch/a-lane (label unreadable)'
run_lib "${CLEAN_CALL}"
contains 'a reaper that errors is loud' "${OUT}" \
    'CLEANUP #73 scratch: reap exited 2 on its read-only run; no lane was reaped and the deploy is unchanged.'
contains 'and the summary says no lane was reaped' "${OUT}" 'scratch not reaped (dry run exited 2)'
contains 'and the deploy still reports DONE' "${OUT}" "DONE #73 live ${MERGE_SHA}"
equals 'and the deploy exit code is unchanged' "${RC}" '0'

cleanup_fixture cleanup-apply-expect
REAP_DRY_OUT="candidate: /srv/worker-scratch/a-lane
candidates: 1  set: ${FAKE_SET}  kept: 0  errors: 0
dry run: nothing deleted. Re-run with --expect ${FAKE_SET} --apply to delete."
REAP_APPLY_OUT='reaped:    /srv/worker-scratch/a-lane
reaped: 1  kept: 0'
run_lib "${CLEAN_CALL}"
contains 'the summary carries the reaper own counts' "${OUT}" 'scratch reaped 1 kept 0'
contains 'and --apply ran with the hash the read-only run printed' "$(cat "${REAPARGV}")" \
    "gcotcheza/fixture 73 --expect ${FAKE_SET} --apply"

cleanup_fixture cleanup-no-head-branch
gh_json main ''
run_lib "${CLEAN_CALL}"
contains 'a pull request with no head branch examines nothing' "${OUT}" \
    'CLEANUP #73 worktrees not examined (headRef: gh named no head branch) scratch not reaped (headRef)'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-dry-run-unreadable
REAP_DRY_OUT='fleet-scratch-reap: something else entirely'
run_lib "${CLEAN_CALL}"
contains 'a read-only run that printed no candidate set applies nothing' "${OUT}" \
    'printed no candidate set, so nothing was applied'
contains 'and the summary says so' "${OUT}" 'scratch not reaped (unreadable read-only run)'
equals 'and --apply was never called' "$(grep -c -- '--apply' "${REAPARGV}")" '0'

# No candidate is two different zeros: no lane carries the label at all, or every lane
# that does was kept on purpose. The second one is not "nothing is labelled".
cleanup_fixture cleanup-scratch-all-kept
REAP_DRY_OUT="candidates: 0  set: ${EMPTY_SET}  kept: 3  errors: 0"
run_lib "${CLEAN_CALL}"
contains 'no candidates but lanes kept says the lanes were kept, not that none is labelled' "${OUT}" \
    'scratch reaped 0 kept 3 (every labelled lane was kept (3))'
equals 'and --apply was never called for a kept lane' "$(grep -c -- '--apply' "${REAPARGV}")" '0'

cleanup_fixture cleanup-apply-kept
REAP_DRY_OUT="candidates: 1  set: ${FAKE_SET}  kept: 2  errors: 0"
REAP_APPLY_OUT='reaped: 1  kept: 2'
REAP_APPLY_RC=3
run_lib "${CLEAN_CALL}"
contains 'lanes kept on purpose are not an error' "${OUT}" 'scratch reaped 1 kept 2'

cleanup_fixture cleanup-apply-partway
REAP_DRY_OUT="candidates: 2  set: ${FAKE_SET}  kept: 0  errors: 0"
REAP_APPLY_OUT='reaped: 1  not removed: 1  kept: 0'
REAP_APPLY_RC=4
run_lib "${CLEAN_CALL}"
contains 'a reaper that stopped part-way is loud' "${OUT}" \
    'CLEANUP #73 scratch: reap stopped part-way (rc=4)'
contains 'and the summary says so' "${OUT}" 'scratch partly reaped (apply exited 4)'

cleanup_fixture cleanup-apply-error
REAP_DRY_OUT="candidates: 1  set: ${FAKE_SET}  kept: 0  errors: 0"
REAP_APPLY_RC=2
run_lib "${CLEAN_CALL}"
contains 'a reaper that refuses the apply is loud' "${OUT}" \
    'CLEANUP #73 scratch: reap exited 2 with --apply'
contains 'and the summary says so' "${OUT}" 'scratch not reaped (apply exited 2)'

cleanup_fixture cleanup-apply-counts-unreadable
REAP_DRY_OUT="candidates: 1  set: ${FAKE_SET}  kept: 0  errors: 0"
REAP_APPLY_OUT='reaped:    /srv/worker-scratch/a-lane'
run_lib "${CLEAN_CALL}"
contains 'an apply whose counts cannot be read says so rather than printing zeros' "${OUT}" \
    'scratch applied, counts unreadable'

cleanup_fixture cleanup-seam-unassigned
REAP_SEAM=''
run_lib "${CLEAN_CALL}"
contains 'a deploy that assigned no reaper is told, and removes nothing' "${OUT}" \
    'CLEANUP #73 did not run: the deploy assigned no REAP.'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

# An ignored .env* is config and secrets, not reclaimable disk, so it keeps the tree even
# though the dirty check reads clean and every other check cleared it.
cleanup_fixture cleanup-envfiles
mkdir -p "${ROOT}/.git/info"
printf '.env\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/.env"
run_lib "${CLEAN_CALL}"
contains 'an ignored .env file in a merged clean tree keeps it, and the reason names it' "${OUT}" \
    'worktrees removed 0 kept 1 (envfiles)'
contains 'and the deploy log names the file that kept it' "$(cat "${LOGFILE}")" \
    'CLEANUP keep envfiles'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

# The probe reaches any depth: reflection keeps its env file at api/.env.
cleanup_fixture cleanup-envfiles-nested
mkdir -p "${ROOT}/.git/info" "${WT}/api"
printf '.env*\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/api/.env"
run_lib "${CLEAN_CALL}"
contains 'an ignored api/.env in a merged clean tree keeps it' "${OUT}" \
    'worktrees removed 0 kept 1 (envfiles)'
contains 'and the deploy log names the nested file' "$(cat "${LOGFILE}")" \
    'CLEANUP keep envfiles '"${WT}"' (it carries an ignored api/.env)'
equals 'and the nested-.env tree is still on disk' "$(on_disk "${WT}")" 'there'

# A top-level .env* directory: the plain term and the .env*/** term each reach inside it.
cleanup_fixture cleanup-envfiles-dir
mkdir -p "${ROOT}/.git/info" "${WT}/.env.d"
printf '.env*\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/.env.d/prod"
run_lib "${CLEAN_CALL}"
contains 'an ignored .env.d/prod at the top of a merged clean tree keeps it' "${OUT}" \
    'worktrees removed 0 kept 1 (envfiles)'
equals 'and the .env.d tree is still on disk' "$(on_disk "${WT}")" 'there'

# A .env* directory below the top (api/.env.d/prod) is reached by neither term above it.
cleanup_fixture cleanup-envfiles-nested-dir
mkdir -p "${ROOT}/.git/info" "${WT}/api/.env.d"
printf '.env*\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/api/.env.d/prod"
run_lib "${CLEAN_CALL}"
contains 'an ignored api/.env.d/prod in a merged clean tree keeps it' "${OUT}" \
    'worktrees removed 0 kept 1 (envfiles)'
contains 'and the deploy log names the file inside the nested directory' "$(cat "${LOGFILE}")" \
    'CLEANUP keep envfiles '"${WT}"' (it carries an ignored api/.env.d/prod)'
equals 'and the nested .env.d tree is still on disk' "$(on_disk "${WT}")" 'there'

# A vendored package's own .env* is not the app's config: kept on it, every tree would stay.
cleanup_fixture cleanup-envfiles-vendor
mkdir -p "${ROOT}/.git/info" "${WT}/vendor/x" "${WT}/api/vendor/y"
printf '.env*\nvendor/\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/vendor/x/.env"
printf 'fixture\n' >"${WT}/api/vendor/y/.envrc"
run_lib "${CLEAN_CALL}"
contains 'an ignored .env* only under vendor/ does not keep the tree' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'
equals 'and the vendor-only tree is gone from disk' "$(on_disk "${WT}")" 'gone'

cleanup_fixture cleanup-envfiles-node-modules
mkdir -p "${ROOT}/.git/info" "${WT}/node_modules/y" "${WT}/api/node_modules/dotenv"
printf '.env*\nnode_modules/\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/node_modules/y/.env"
printf 'fixture\n' >"${WT}/api/node_modules/dotenv/.env.example"
run_lib "${CLEAN_CALL}"
contains 'an ignored .env* only under node_modules/ does not keep the tree' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'
equals 'and the node_modules-only tree is gone from disk' "$(on_disk "${WT}")" 'gone'

cleanup_fixture cleanup-envfiles-none
mkdir -p "${ROOT}/.git/info" "${WT}/storage"
printf '.env*\nstorage/\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/storage/app.log"
run_lib "${CLEAN_CALL}"
contains 'a tree whose only ignored files are not .env* is removed' "${OUT}" \
    'worktrees removed 1 kept 0 (none)'
equals 'and the tree with no .env is gone from disk' "$(on_disk "${WT}")" 'gone'

# The owner's worktree config names a program as core.fsmonitor; status and the .env probe force it off.
cleanup_fixture cleanup-fsmonitor-forced-off
mkdir -p "${ROOT}/.git/info"
printf '.env*\n' >>"${ROOT}/.git/info/exclude"
printf 'fixture\n' >"${WT}/.env"
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/fsmonitor" "${CASE}/fsmonitor"
git_at config extensions.worktreeConfig true
git -C "${WT}" config --worktree core.fsmonitor "${CASE}/fsmonitor"
run_lib "${CLEAN_CALL}"
contains 'a worktree whose config sets core.fsmonitor reaches the .env probe and is kept there' "${OUT}" \
    'worktrees removed 0 kept 1 (envfiles)'
equals 'and neither of its git calls ran the fsmonitor program' "$([ -e "${CASE}/fsmonitor-ran" ] && printf ran || printf 'never ran')" 'never ran'
git -C "${WT}" --no-optional-locks status --porcelain >/dev/null 2>&1
equals 'and a plain status in that tree does run it, so the fixture is live' "$([ -e "${CASE}/fsmonitor-ran" ] && printf ran || printf 'never ran')" 'ran'

# Card 714: worktree remove runs a status of its own in the tree, so it forces fsmonitor off too.
cleanup_fixture cleanup-fsmonitor-remove
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/fsmonitor" "${CASE}/fsmonitor"
git_at config extensions.worktreeConfig true
git -C "${WT}" config --worktree core.fsmonitor "${CASE}/fsmonitor"
git -C "${WT}" --no-optional-locks status --porcelain >/dev/null 2>&1
equals 'a plain status in that worktree runs it before the cleanup, so the fixture is live' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'ran'
rm -f -- "${CASE}/fsmonitor-ran"
run_lib "${CLEAN_CALL}"
contains 'a clean worktree whose config sets core.fsmonitor is removed' "${OUT}" 'worktrees removed 1 kept 0 (none)'
equals 'and worktree remove did not run the fsmonitor program' "$(ran_or_not "${CASE}/fsmonitor-ran")" 'never ran'

# Card 714: a clean filter is a program status runs even with fsmonitor off, so its tree is kept unread.
cleanup_fixture cleanup-filter-kept
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/filter" "${CASE}/filter"
git_at config extensions.worktreeConfig true
git -C "${WT}" config --worktree filter.x.clean "${CASE}/filter"
mkdir -p "${ROOT}/.git/info"
printf '* filter=x\n' >>"${ROOT}/.git/info/attributes"
touch -d '2001-01-01' "${WT}/app/base.txt"
run_lib "${CLEAN_CALL}"
contains 'a worktree whose config names a clean filter is kept before status' "${OUT}" 'worktrees removed 0 kept 1 (filter)'
equals 'and the filter program never ran' "$(ran_or_not "${CASE}/filter-ran")" 'never ran'
git -C "${WT}" --no-optional-locks -c core.fsmonitor=false status --porcelain >/dev/null 2>&1
equals 'and a status with fsmonitor off does run it, so the fixture is live' "$(ran_or_not "${CASE}/filter-ran")" 'ran'

# The find seam names the filter after status has run, so only the read just before remove sees it.
cleanup_fixture cleanup-filter-late
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/filter" "${CASE}/filter"
git_at config extensions.worktreeConfig true
mkdir -p "${ROOT}/.git/info"
printf '* filter=x\n' >>"${ROOT}/.git/info/attributes"
touch -d '2001-01-01' "${WT}/app/base.txt"
run_lib "CLEANUP_FIND=${SCRIPT_DIR}/test-bin/find-late/find; ${CLEAN_CALL}"
contains 'a filter named after status but before remove still keeps the tree' "${OUT}" 'worktrees removed 0 kept 1 (filter)'
equals 'and worktree remove never ran it' "$(ran_or_not "${CASE}/filter-ran")" 'never ran'

# A filter may have an empty name, which `* filter=` selects: the read matches it too (ES #70 review).
cleanup_fixture cleanup-filter-empty-name
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/filter" "${CASE}/filter"
git_at config extensions.worktreeConfig true
git -C "${WT}" config --worktree 'filter..clean' "${CASE}/filter"
mkdir -p "${ROOT}/.git/info"
printf '* filter=\n' >>"${ROOT}/.git/info/attributes"
touch -d '2001-01-01' "${WT}/app/base.txt"
run_lib "${CLEAN_CALL}"
contains 'a worktree whose config names an empty-named clean filter is kept' "${OUT}" 'worktrees removed 0 kept 1 (filter)'
equals 'and the empty-named filter never ran' "$(ran_or_not "${CASE}/filter-ran")" 'never ran'
git -C "${WT}" --no-optional-locks -c core.fsmonitor=false status --porcelain >/dev/null 2>&1
equals 'and a status does run it, so the empty-name fixture is live' "$(ran_or_not "${CASE}/filter-ran")" 'ran'

# worktree remove's own status would write the index and fire post-index-change as root: it takes no locks.
# The tree's config.worktree names the hook folder by file, as a local one outranks the fleet's global.
cleanup_fixture cleanup-remove-no-index-hook
mkdir -p "${CASE}/hooks"
install -m 0755 -- "${SCRIPT_DIR}/test-bin/bait/post-index-change" "${CASE}/hooks/post-index-change"
git_at config extensions.worktreeConfig true
printf '[core]\n\thooksPath = %s\n' "${CASE}/hooks" >>"$(git -C "${WT}" rev-parse --path-format=absolute --git-path config.worktree)"
touch -d '2001-01-01' "${WT}/app/base.txt"
git -C "${WT}" status --porcelain >/dev/null 2>&1
equals 'a status that takes locks in that tree fires the hook, so the fixture is live' "$(ran_or_not "${CASE}/hooks/post-index-change-ran")" 'ran'
rm -f -- "${CASE}/hooks/post-index-change-ran"
touch -d '2002-01-01' "${WT}/app/base.txt"
run_lib "${CLEAN_CALL}"
contains 'a clean worktree whose hooks name post-index-change is removed' "${OUT}" 'worktrees removed 1 kept 0 (none)'
equals 'and worktree remove never fired the hook' "$(ran_or_not "${CASE}/hooks/post-index-change-ran")" 'never ran'

# A filter in the system config only root could have written is root's own and keeps nothing.
cleanup_fixture cleanup-filter-system
WT_GIT_SEAM="${SCRIPT_DIR}/test-bin/filter-system/git"
run_lib "${CLEAN_CALL}"
contains 'a filter named only in the system config does not keep the tree' "${OUT}" 'worktrees removed 1 kept 0 (none)'
equals 'and the filter read went through the filter-system git, so the fixture is live' "$(ran_or_not "${CASE}/filter-system-answered")" 'ran'

# The shims exit 3 and print nothing: an error on stdout would be read as a found file,
# which is the wrong reason reached by luck rather than the could-not-tell branch.
cleanup_fixture cleanup-envfiles-unreadable
WT_GIT_SEAM="${SCRIPT_DIR}/test-bin/ls-files-exit3/git"
run_lib "${CLEAN_CALL}"
contains 'a tree whose ignored .env files cannot be listed is kept on doubt' "${OUT}" \
    'worktrees removed 0 kept 1 (envfiles)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-status-unreadable
WT_GIT_SEAM="${SCRIPT_DIR}/test-bin/status-exit3/git"
run_lib "${CLEAN_CALL}"
contains 'a status that could not be read is its own reason, not dirty' "${OUT}" \
    'worktrees removed 0 kept 1 (status)'
equals 'and it is still on disk' "$(on_disk "${WT}")" 'there'

# The two projects whose success-path handler calls deploy_cleanup unconditionally reach it
# on a refusal too; the marker is what makes that call safe.
cleanup_fixture cleanup-marker-unset
run_lib 'REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; trap deploy_cleanup EXIT; refuse "the gate is red"'
contains 'a handler that fires without the success marker removes nothing' "${OUT}" \
    'CLEANUP #73 did not run: the deploy did not reach finish.'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'
equals 'and the refusal exit code is unchanged' "${RC}" '1'

cleanup_fixture cleanup-marker-from-environment
SUCCEEDED_ENV=1
run_lib 'REPO=gcotcheza/fixture; set -eo pipefail; GATED=ledger; trap deploy_cleanup EXIT; refuse "the gate is red"'
SUCCEEDED_ENV=''
contains 'an inherited DEPLOY_SUCCEEDED is discarded on sourcing, not honoured' "${OUT}" \
    'CLEANUP #73 did not run: the deploy did not reach finish.'
equals 'and an environment-set marker leaves the worktree on disk' "$(on_disk "${WT}")" 'there'
equals 'and it does not change the refusal exit code either' "${RC}" '1'

# PR is caller-set like every seam, and the handler reads it as ${PR-}: unset, it says
# which name is missing and keeps everything, rather than dying under its callers' set -u.
cleanup_fixture cleanup-pr-unassigned
run_lib 'REPO=gcotcheza/fixture; set -eo pipefail; DEPLOY_SUCCEEDED=1; trap deploy_cleanup EXIT; unset PR; exit 0'
contains 'a deploy that assigned no PR is told, and removes nothing' "${OUT}" \
    'CLEANUP # did not run: the deploy assigned no PR.'
equals 'an unset PR leaves the worktree on disk' "$(on_disk "${WT}")" 'there'
equals 'and an unset PR under set -u still ends the deploy 0' "${RC}" '0'

cleanup_fixture cleanup-no-repo
run_lib "${LAND}"'set -eo pipefail; GATED=ledger; trap deploy_cleanup EXIT; DEPLOY_SUCCEEDED=1; finish "$MERGE_SHA"'
contains 'with no repository nothing is read and nothing is removed' "${OUT}" \
    'CLEANUP #73 did not run: REPO names no repository, so no pull request could be read.'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

cleanup_fixture cleanup-gh-unreadable
GH_FAIL=1
run_lib "${CLEAN_CALL}"
contains 'an unreadable pull request removes nothing' "${OUT}" \
    'CLEANUP #73 did not run: gh could not read the pull request (rc=1); nothing is removed.'
equals 'and the worktree is still on disk' "$(on_disk "${WT}")" 'there'

# --- 8. root's compose (backlog 320): its own suite, which the red proofs also run as nobody ---
OUT="$(DEPLOY_LIB_DIR="${SCRIPT_DIR}" bash -- "${SCRIPT_DIR}/compose-test.sh" 2>&1)"
RC=$?
contains 'compose-test.sh passes as root' "${OUT}" 'compose-test: all checks passed'
equals 'compose-test.sh exits' "${RC}" 0
OUT="$(DEPLOY_LIB_DIR="${SCRIPT_DIR}" bash -- "${SCRIPT_DIR}/compose-pull-test.sh" 2>&1)"
RC=$?
contains 'compose-pull-test.sh passes as root' "${OUT}" 'compose-pull-test: all checks passed'
equals 'compose-pull-test.sh exits' "${RC}" 0

# --- 8b. root's ownership repair (card 363): its own suite, which the red proofs also run as nobody ---
OUT="$(DEPLOY_LIB_DIR="${SCRIPT_DIR}" TMPDIR="${WORK}" bash -- "${SCRIPT_DIR}/ownership-test.sh" 2>&1)"
RC=$?
contains 'ownership-test.sh passes as root' "${OUT}" 'ownership-test: all checks passed'
equals 'ownership-test.sh exits' "${RC}" 0

# --- 8b2. the cached Laravel config made owner-only (card 1031): its own suite ---
OUT="$(DEPLOY_LIB_DIR="${SCRIPT_DIR}" TMPDIR="${WORK}" bash -- "${SCRIPT_DIR}/config-cache-test.sh" 2>&1)"
RC=$?
contains 'config-cache-test.sh passes as root' "${OUT}" 'config-cache-test: all checks passed'
equals 'config-cache-test.sh exits' "${RC}" 0

# --- 8c. a gate's --base vetting (card 863): its own suite, over fixture repos in WORK ---
OUT="$(DEPLOY_LIB_DIR="${SCRIPT_DIR}" TMPDIR="${WORK}" bash -- "${SCRIPT_DIR}/base-test.sh" 2>&1)"
RC=$?
contains 'base-test.sh passes' "${OUT}" 'base-test: all checks passed'
equals 'base-test.sh exits' "${RC}" 0

# --- 8d. deploy-on-merge's judge and its rows (card 1492): its own suite, over fixture repos in WORK ---
OUT="$(DEPLOY_LIB_DIR="${SCRIPT_DIR}" TMPDIR="${WORK}" bash -- "${SCRIPT_DIR}/judge-test.sh" 2>&1)"
RC=$?
contains 'judge-test.sh passes' "${OUT}" 'judge-test: all checks passed'
equals 'judge-test.sh exits' "${RC}" 0
# An app vendors the lib into a tree it owns; judge-test sources root-owned copies of it. Root's 0700 directory
# keeps every uid-65534 process away from this copy, so what judge-test copies is what root put there.
mkdir -m 700 -- "${WORK}/judge-app-owned" && cp -r -- "${SCRIPT_DIR}" "${WORK}/judge-app-owned/deploy" && chown -R nobody:nogroup -- "${WORK}/judge-app-owned/deploy"
equals 'the app-owned lib copy is owned by' "$(stat -c %U "${WORK}/judge-app-owned/deploy/summary.sh")" nobody
OUT="$(DEPLOY_LIB_DIR="${WORK}/judge-app-owned/deploy" TMPDIR="${WORK}" bash -- "${SCRIPT_DIR}/judge-test.sh" 2>&1)"
RC=$?
contains 'judge-test.sh passes on an app-owned lib copy' "${OUT}" 'judge-test: all checks passed'
equals 'judge-test.sh on an app-owned lib copy exits' "${RC}" 0

# --- 9. a gate's literal: written once at column 0, read only as ${NAME} after (card 318) ----
LIT_VALUE=/srv/engineering-standards/scripts/lib/deploy/test.sh
LIT_READ='out="$(bash "${GATE_LIB_SUITE}" 2>&1)"'
literal_check() {
    printf '%s\n' "$@" >"${WORK}/literal-gate.sh"
    OUT="$(bash -c '. "$1"; gate_literal_once "$2" GATE_LIB_SUITE "$3"' _ "${SCRIPT_DIR}/literal.sh" "${WORK}/literal-gate.sh" "${LIT_VALUE}" 2>&1)"
    RC=$?
}
for own in "GATE_LIB_SUITE=${LIT_VALUE}" "GATE_LIB_SUITE='${LIT_VALUE}'" "GATE_LIB_SUITE=\"${LIT_VALUE}\""; do
    literal_check '#!/usr/bin/env bash' '# the suite root runs' "${own}" 'run() {' "    ${LIT_READ}" '}'
    equals "the literal written as [${own}] and read as \${GATE_LIB_SUITE} passes" "${RC}:${OUT}" '0:'
done
while IFS= read -r form; do
    literal_check "GATE_LIB_SUITE=${LIT_VALUE}" "${form//<NL>/$'\n'}" "${LIT_READ}"
    equals "a second write [${form}] fails the guard" "${RC}" 1
    contains "and the refusal names it" "${OUT}" 'LITERAL GATE_LIB_SUITE refused: '"${WORK}"'/literal-gate.sh names it other than as ${GATE_LIB_SUITE} after its one write: '
done <<'FORMS'
GATE_LIB_SUITE=/srv/worker-scratch/branch/test.sh
    GATE_LIB_SUITE=/srv/worker-scratch/branch/test.sh
	[ -z "${GATE_LIB_SUITE_OVERRIDE:-}" ] || GATE_LIB_SUITE="${GATE_LIB_SUITE_OVERRIDE}"
: "${GATE_LIB_SUITE:=/srv/worker-scratch/branch/test.sh}"
export GATE_LIB_SUITE=/srv/worker-scratch/branch/test.sh
export "GATE_LIB_SUITE=/srv/worker-scratch/branch/test.sh"
"GATE_LIB_SUITE"=/srv/worker-scratch/branch/test.sh
'GATE_LIB_SUITE'=/srv/worker-scratch/branch/test.sh
declare GATE_"LIB_SUITE"=/srv/worker-scratch/branch/test.sh
GATE_LIB_\<NL>SUITE=/srv/worker-scratch/branch/test.sh
bash "$GATE_LIB_SUITE"
# a comment does not continue \<NL>GATE_LIB_SUITE=/srv/worker-scratch/branch/test.sh
: "<NL>#"; GATE_LIB_SUITE=/srv/worker-scratch/branch/test.sh
# GATE_LIB_SUITE named in a comment
FORMS
literal_check "    GATE_LIB_SUITE=${LIT_VALUE}" "${LIT_READ}"
equals 'an indented literal alone fails the guard' "${RC}" 1
contains 'and the refusal says the literal is owed at column 0' "${OUT}" "never writes GATE_LIB_SUITE=${LIT_VALUE} on a line of its own at column 0"
literal_check "${LIT_READ}" "GATE_LIB_SUITE=${LIT_VALUE}"
contains 'a read before the write is refused: it runs what the environment preset' "${OUT}" "after its one write: ${LIT_READ}"
literal_check 'GATE_LIB_SUITE=/srv/worker-scratch/branch/test.sh'
equals 'a gate that writes another value fails the guard' "${RC}" 1
contains 'and the refusal names the value it owes' "${OUT}" "never writes GATE_LIB_SUITE=${LIT_VALUE} on a line of its own at column 0"
literal_check
equals 'an empty gate fails the guard' "${RC}" 1
contains 'and the refusal names the value it owes' "${OUT}" "never writes GATE_LIB_SUITE=${LIT_VALUE}"
OUT="$(bash -c '. "$1"; gate_literal_once "$2" GATE_LIB_SUITE "$3"' _ "${SCRIPT_DIR}/literal.sh" "${WORK}/no-such-gate.sh" "${LIT_VALUE}" 2>&1)"
equals 'a missing gate fails the guard' "$?" 1
contains 'and says it could not be scanned' "${OUT}" "LITERAL GATE_LIB_SUITE refused: ${WORK}/no-such-gate.sh could not be scanned"
OUT="$(bash -c '. "$1"; gate_literal_once "$2" GATE_LIB_SUITE "$3"' _ "${SCRIPT_DIR}/literal.sh" "${WORK}" "${LIT_VALUE}" 2>&1)"
contains 'a directory in place of the gate is refused' "${OUT}" "${WORK} could not be scanned"
printf 'GATE.LIB=x\n' >"${WORK}/literal-gate.sh"
OUT="$(bash -c '. "$1"; gate_literal_once "$2" GATE.LIB x' _ "${SCRIPT_DIR}/literal.sh" "${WORK}/literal-gate.sh" 2>&1)"
equals 'a name that is not a variable name fails the guard' "$?:${OUT}" '1:LITERAL refused: [GATE.LIB] is not a variable name'

# --- 10. the job preamble every app's deploy job opens with (card 1924; its cases moved from GW's card 1132) ---
TOO_LATE="TOO LATE: the slot came after main's freshness window closed, and nothing moved"
same_as_committed /srv/deploy-test/es-driver
JOB="$(env -u DEPLOY_GIT_TIMEOUT bash -c '. "$1"; deploy_job_preamble /r "date +%s" 1790001800' _ /srv/deploy-test/es-driver/summary.sh 2>&1)"
equals 'the preamble opens with set -e, pipefail and cd' "$(sed -n 1,3p <<<"${JOB}")" $'set -e\nset -o pipefail\ncd "/r"'
equals 'the job checks the clock against the deadline after cd' "$(sed -n 4p <<<"${JOB}")" \
    '[ "$(date +%s)" -le 1790001800 ] || { echo "'"${TOO_LATE}"'"; exit 1; }'
contains 'the job carries the bounded git verbatim' "${JOB}" "$(bash -c '. "$1"; declare -f deploy_git_bounded' _ /srv/deploy-test/es-driver/summary.sh)"
equals 'and ends on the git timeout' "$(tail -1 <<<"${JOB}")" 'DEPLOY_GIT_TIMEOUT=300'
equals 'a set timeout is carried quoted' \
    "$(env DEPLOY_GIT_TIMEOUT='5 x' bash -c '. "$1"; deploy_job_preamble /r "date +%s" ""' _ /srv/deploy-test/es-driver/summary.sh | tail -1)" \
    'DEPLOY_GIT_TIMEOUT=5\ x'
equals 'an empty timeout falls back to 300' \
    "$(env DEPLOY_GIT_TIMEOUT= bash -c '. "$1"; deploy_job_preamble /r "date +%s" ""' _ /srv/deploy-test/es-driver/summary.sh | tail -1)" \
    'DEPLOY_GIT_TIMEOUT=300'
equals 'a clock with spaces and % is written as given, not read as a format' \
    "$(bash -c '. "$1"; deploy_job_preamble /r "printf %d%%s 5" 42' _ /srv/deploy-test/es-driver/summary.sh | sed -n 4p)" \
    '[ "$(printf %d%%s 5)" -le 42 ] || { echo "'"${TOO_LATE}"'"; exit 1; }'
absent 'no deadline, no freshness line' "$(bash -c '. "$1"; deploy_job_preamble /r "date +%s" ""' _ /srv/deploy-test/es-driver/summary.sh)" 'TOO LATE'

grew 'the fixture commits added caller=root result=clean lines' \
    "${SUITE_CLEAN_BEFORE}" "$(clean_lines)"

equals '/dev/null keeps its mode and owner across the suite (rule 26)' "$(stat -c '%a %u %g %F' /dev/null)" "${DEVNULL_BEFORE}"
wait "${BOUND_PID}"
equals 'as_nobody ends a command that outlives its bound, as a timeout' "$(cat -- "${WORK}/bound-rc")" 124

if [ "${fails}" -eq 0 ]; then
    printf '\ndeploy-lib-test: all checks passed\n'
    exit 0
fi
printf '\ndeploy-lib-test: %s check(s) failed\n' "${fails}" >&2
exit 1
