#!/usr/bin/env bash
# The repo's own gate. Cheapest first (T3), in measured cost order — the measurement,
# the pairs that sit within noise of each other, and the step that outgrew its old slot
# are in docs/DECISIONS.md. Re-measure before reordering.
#   1) bash -n on every tracked .sh file, then fleet-lint-guard-diff over scripts/ and a
#      canary it must flag — a missing lint is a loud failure, never a skip (C9)
#   2) shellcheck, style severity, on scripts/lib/{deploy,gate}/*.sh from outside this root, as an app's
#      gate checks the vendored lib — every `source=` must resolve from the script itself
#   3) scripts/vendor-perms-check-test.sh and dockerfile-unzip-check-test.sh, under bash and busybox sh,
#      and scripts/gitleaks-fleet-config-test.sh, the fleet gitleaks config against its generator and fixtures
#   4) scripts/version-text-pair.sh and its own test — VERSION and
#      ENGINEERING-STANDARDS.md move together, or neither moves — then
#      scripts/deploy-lib-version.sh and its test (a lib change raises the lib's
#      VERSION), W7's decisions-check.sh on this tree, the W4 closing-line test,
#      scripts/bash-dashdash-scan.sh (bash names a script after --) on this tree and its test, and
#      S1's scripts/hook-bypass-scan.sh on this tree and its own test
#   5) scripts/guard-mutants-test.sh and mutant-sane-test.sh, the T5 mutant tools' own tests
#   6) scripts/fleet-versions-test.sh, the fleet check's own test
#   7) scripts/fleet-budget-test.sh, the budget gate's own test
#   8) scripts/queue-start-test.sh, the queue tick's and the owners lint's test
#   9) shellcheck, style severity, in the pinned image — a missing image is a
#      loud failure here, never a silent skip (C9)
#  10) scripts/gate-image-tags-test.sh, the T9 image-tag check's own test
#  11) the vendored deploy library's own test.sh, three times, always from a root 0700 tree archived from the armed
#      commit: alone, reading a copy owned by nobody (never running it), then again with this tree's lib hidden;
#      11b) its src-test.sh from that tree, the self-location refusals run as nobody (step 11 runs both)
#  12) scripts/decisions-check-test.sh and decisions-rollup-test.sh, W7's fixtures
#  13) scripts/gate-run-test.sh, gate-run.sh's planted attacks, against a throwaway repo and a fake docker
#
#   scripts/check.sh            all thirteen steps; records a FULL run to the fleet ledger
#   scripts/check.sh --only N   step N alone, for debugging — a partial run,
#                                so nothing is recorded (the ledger only hears
#                                about a full gate run)
#
# A row names the commit the run was armed on; if HEAD moved under the gate, or the
# gate never armed, nothing is recorded and the run says so.
# Prints === GATE OK === or === GATE FAILED (step N: name) ===, exit 0/1.
# CHECK_GIT and GATE_LEDGER are scripts/lib/deploy/ledger.sh's own seams.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
# Every step and the ledger stamp read the repo, never the caller's directory.
cd -- "${REPO_ROOT}" || exit 2
GIT=${CHECK_GIT:-git}
SHELLCHECK_IMAGE='koalaman/shellcheck:v0.10.0'
GUARD_DIFF_LINT='/usr/local/sbin/fleet-lint-guard-diff'

# scripts/lib/deploy/ is read read-only here (sourcing the ledger is fine; the
# gate never writes under it) — see docs/DECISIONS.md.
# shellcheck source=scripts/lib/deploy/ledger.sh
. "${SCRIPT_DIR}/lib/deploy/ledger.sh"
GATE_LEDGER_GIT="${GIT}"
# The commit this run judges, pinned before step 1 can move it.
gate_ledger_arm

step_name() {
    case "$1" in
        1) printf 'bash -n, guard-diff lint' ;;
        2) printf 'shellcheck lib from outside the root' ;;
        3) printf 'vendor perms and gitleaks config tests' ;;
        4) printf 'version-text-pair' ;;
        5) printf 'T5 mutant tool tests' ;;
        6) printf 'fleet-versions-test.sh' ;;
        7) printf 'fleet-budget-test.sh' ;;
        8) printf 'queue-start-test.sh' ;;
        9) printf 'shellcheck' ;;
        10) printf 'gate-image-tags-test.sh' ;;
        11) printf 'deploy-lib test.sh' ;;
        11b) printf 'deploy-lib src-test.sh' ;;
        12) printf 'decisions tests' ;;
        13) printf 'gate-run-test.sh' ;;
    esac
}

FULL_RUN=1
ONLY=0
case "${1:-}" in
    "") ;;
    --only)
        case "${2:-}" in 1|2|3|4|5|6|7|8|9|10|11|12|13) ONLY=$2; FULL_RUN=0 ;; *) echo "usage: check.sh [--only N]  (N is 1 to 13)" >&2; exit 2 ;; esac ;;
    *) echo "usage: check.sh [--only N]  (N is 1 to 13)" >&2; exit 2 ;;
esac

# Invoked by the EXIT trap only, which shellcheck cannot follow (SC2317).
# shellcheck disable=SC2317
cleanup() {
    local code=$?
    [ -z "${APP_OWNED_LIB:-}" ] || rm -rf -- "${APP_OWNED_LIB}"
    [ -z "${GATE_ROOT_RUN:-}" ] || rm -rf -- "${GATE_ROOT_RUN}"
    if [ "${FULL_RUN}" -eq 1 ]; then
        gate_ledger_record ci "${code}" -
    else
        printf 'gate-ledger: a partial run (--only) records nothing\n' >&2
    fi
    exit "${code}"
}
trap cleanup EXIT

fail_step() {
    printf '=== GATE FAILED (step %s: %s) ===\n' "$1" "$(step_name "$1")" >&2
    exit 1
}

run_step() {
    [ "${FULL_RUN}" -eq 1 ] || [ "${ONLY}" -eq "$1" ] || return 0
    printf -- '--- step %s: %s ---\n' "$1" "$(step_name "$1")"
    case "$1" in 1) step_1 ;; 2) step_2 ;; 3) step_3 ;; 4) step_4 ;; 5) step_5 ;; 6) step_6 ;; 7) step_7 ;; 8) step_8 ;; 9) step_9 ;; 10) step_10 ;; 11) step_11; step_11b ;; 12) step_12 ;; 13) step_13 ;; esac
}

step_1() {
    local f
    while IFS= read -r f; do
        bash -n -- "$f" || fail_step 1
    done < <("${GIT}" ls-files '*.sh')
    if [ ! -x "${GUARD_DIFF_LINT}" ]; then
        printf '%s is missing or not executable — refusing to treat a skipped lint as a pass (C9).\n' "${GUARD_DIFF_LINT}" >&2
        fail_step 1
    fi
    "${GUARD_DIFF_LINT}" scripts || fail_step 1
    local canary_file canary rc
    canary_file=$(mktemp --suffix=.sh) || fail_step 1
    printf 'git %s HEAD\n' diff >"${canary_file}"
    canary=$("${GUARD_DIFF_LINT}" "${canary_file}" 2>&1)
    rc=$?
    rm -f -- "${canary_file}"
    if [ "${rc}" -ne 1 ] || [[ ${canary} != *'--no-ext-diff'* ]]; then
        printf 'the guard-diff lint passed a bare diff call (exit %s), so its green on scripts/ says nothing.\n%s\n' "${rc}" "${canary}" >&2
        fail_step 1
    fi
}

require_shellcheck_image() {
    docker image inspect "${SHELLCHECK_IMAGE}" >/dev/null 2>&1 && return 0
    printf 'shellcheck image %s is not present on this box — refusing to treat a missing image as a pass (C9).\n' \
        "${SHELLCHECK_IMAGE}" >&2
    fail_step "$1"
}

step_2() {
    require_shellcheck_image 2
    local files
    files=$("${GIT}" ls-files 'scripts/lib/deploy/*.sh' 'scripts/lib/gate/*.sh')
    [ -n "${files}" ] || fail_step 2
    # Mounted away from any scripts/ dir and run from /, so a root-relative source= is not followed (SC1091).
    # shellcheck disable=SC2086
    docker run --rm --network none -v "${REPO_ROOT}/scripts/lib:/vendored/lib:ro" -w / \
        "${SHELLCHECK_IMAGE}" --severity=style ${files//scripts\/lib\//\/vendored\/lib\/} || fail_step 2
}

step_3() {
    bash -- "${REPO_ROOT}/scripts/vendor-perms-check-test.sh" || fail_step 3
    bash -- "${REPO_ROOT}/scripts/dockerfile-unzip-check-test.sh" || fail_step 3
    bash -- "${REPO_ROOT}/scripts/gitleaks-fleet-config-test.sh" || fail_step 3
}

step_4() {
    VERSION_PAIR_GIT="${GIT}" "${REPO_ROOT}/scripts/version-text-pair.sh" "${REPO_ROOT}" || fail_step 4
    "${REPO_ROOT}/scripts/version-text-pair-test.sh" || fail_step 4
    DEPLOY_LIB_VERSION_GIT="${GIT}" "${REPO_ROOT}/scripts/deploy-lib-version.sh" "${REPO_ROOT}" || fail_step 4
    "${REPO_ROOT}/scripts/deploy-lib-version-test.sh" || fail_step 4
    DECISIONS_GIT="${GIT}" bash -- "${REPO_ROOT}/scripts/decisions-check.sh" "${REPO_ROOT}" || fail_step 4
    bash -- "${REPO_ROOT}/scripts/w4-closing-line-test.sh" || fail_step 4
    bash -- "${REPO_ROOT}/scripts/bash-dashdash-scan.sh" "${REPO_ROOT}" || fail_step 4
    bash -- "${REPO_ROOT}/scripts/bash-dashdash-scan-test.sh" || fail_step 4
    # The prose names the routes; the mutant tables are test data; the lib tests' git-as shim (card 759, test-bin/lib) drops HOME and judge.sh's two
    # read-only mirror git lines restore root's HOME after env -i, each skipped by its sha256. decision: judge-mirror-git-lines-skipped
    HOOK_BYPASS_GIT="${GIT}" bash -- "${REPO_ROOT}/scripts/hook-bypass-scan.sh" "${REPO_ROOT}" CHANGELOG.md ENGINEERING-STANDARDS.md ROLLOUT.md \
        scripts/gate-run-mutants.txt scripts/gate-run-lib-run-mutants.txt scripts/hook-bypass-scan-mutants.txt \
        scripts/deploy-lib-judge-mutants.txt \
        scripts/lib/deploy/test-bin/lib/git-as:1b7e399fa4854b12935e4d8a134702d16122764eff22cb6f2de87a924e705a9b \
        scripts/lib/deploy/judge.sh:2a002615f07cd390c17bdbedea21ff739b99ec507d8e9fa0d37007c83039badc \
        scripts/lib/deploy/judge.sh:2944a85c81787a297081c09270b9d07b49a4a5c6ae57ef24260dc0360217f240 || fail_step 4
    bash -- "${REPO_ROOT}/scripts/hook-bypass-scan-test.sh" || fail_step 4
}

step_5() {
    bash -- "${REPO_ROOT}/scripts/guard-mutants-test.sh" || fail_step 5
    bash -- "${REPO_ROOT}/scripts/mutant-sane-test.sh" || fail_step 5
}

step_6() {
    "${REPO_ROOT}/scripts/fleet-versions-test.sh" || fail_step 6
}

step_7() {
    "${REPO_ROOT}/scripts/fleet-budget-test.sh" || fail_step 7
}

step_8() {
    "${REPO_ROOT}/scripts/queue-start-test.sh" || fail_step 8
}

step_9() {
    require_shellcheck_image 9
    local files
    files=$("${GIT}" ls-files '*.sh')
    [ -n "${files}" ] || return 0
    # shellcheck disable=SC2086
    docker run --rm --network none -v "${REPO_ROOT}:/mnt:ro" -w /mnt \
        "${SHELLCHECK_IMAGE}" --severity=style ${files} || fail_step 9
}

step_10() {
    "${REPO_ROOT}/scripts/gate-image-tags-test.sh" || fail_step 10
}

# gate_root_tree: the armed commit's files in a root 0700 tree under /srv/deploy-test/es-gate, made once;
# steps 11 and 11b run nothing else (decision: deploy-lib-driver-runs-from-a-fixed-root-copy).
gate_root_tree() {
    [ -z "${GATE_ROOT_TREE:-}" ] || return 0
    local sha
    sha=$("${GIT}" rev-parse --verify 'HEAD^{commit}') || return 1
    if [ -z "${GATE_ARMED_SHA:-}" ] || [ "${sha}" != "${GATE_ARMED_SHA}" ]; then
        printf 'REFUSED: HEAD is %s, not the commit this gate armed on (%s)\n' "${sha}" "${GATE_ARMED_SHA:-none}" >&2
        return 1
    fi
    (. "${REPO_ROOT}/scripts/lib/deploy/driver-copy.sh" && root_dir /srv/deploy-test 755 && root_dir /srv/deploy-test/es-gate 700) || return 1
    GATE_ROOT_RUN=$(mktemp -d -p /srv/deploy-test/es-gate run.XXXXXXXX) || return 1
    (. "${REPO_ROOT}/scripts/lib/deploy/driver-copy.sh" && root_tree_at "${REPO_ROOT}" "${sha}" "${GATE_ROOT_RUN}") || return 1
    GATE_ROOT_TREE="${GATE_ROOT_RUN}/tree"
}

step_11() {
    gate_root_tree || fail_step 11
    local lib="${GATE_ROOT_TREE}/scripts/lib/deploy"
    env -u DEPLOY_LIB_DIR bash -- "${lib}/test.sh" || fail_step 11
    # An app vendors the lib into a tree it owns. That copy stays under root's 0700 directory, out of every
    # uid-65534 process's reach, and root only reads it, as the lib under test.
    APP_OWNED_LIB=$(mktemp -d -p /srv/worker-scratch deploy-lib-app-owned.XXXXXXXX) || fail_step 11
    # A lane with no PR carries the label form the scratch lint accepts (card 537).
    printf 'kind=lane\ncard=537\nowner=%s\n' "${FLEET_SCRATCH_OWNER:-pv}" >"${APP_OWNED_LIB}/.fleet-scratch" || fail_step 11
    if [ "$(cat -- "${APP_OWNED_LIB}/.fleet-scratch" 2>&1)" != $'kind=lane\ncard=537\nowner='"${FLEET_SCRATCH_OWNER:-pv}" ]; then
        printf 'the app-owned copy of the deploy lib does not carry the kind=lane label, so the scratch lint would refuse it.\n' >&2
        fail_step 11
    fi
    cp -r -- "${lib}" "${APP_OWNED_LIB}/deploy" || fail_step 11
    chown -R nobody: -- "${APP_OWNED_LIB}/deploy" || fail_step 11
    chmod -R a-w -- "${APP_OWNED_LIB}/deploy" || fail_step 11
    if [ "$(stat -c %U "${APP_OWNED_LIB}/deploy/summary.sh")" != nobody ]; then
        printf 'the app-owned copy of the deploy lib is not owned by nobody, so its run proves nothing.\n' >&2
        fail_step 11
    fi
    # A one-byte edit to the copy's test.sh: had root run that file, its first line would fail step 11.
    printf ')' | dd of="${APP_OWNED_LIB}/deploy/test.sh" bs=1 count=1 conv=notrunc 2>/dev/null || fail_step 11
    if [ "$(head -c 1 -- "${APP_OWNED_LIB}/deploy/test.sh")" != ')' ]; then
        printf 'the one-byte edit to the app-owned copy did not land, so its run proves nothing.\n' >&2
        fail_step 11
    fi
    printf -- '--- step 11: test.sh again, reading %s/deploy (owner nobody) as the lib under test ---\n' "${APP_OWNED_LIB}"
    DEPLOY_LIB_DIR="${APP_OWNED_LIB}/deploy" bash -- "${lib}/test.sh" || fail_step 11
    # The run reads nothing from this tree: its lib is hidden under an empty tmpfs.
    printf -- '--- step 11: the same again, with %s/scripts/lib/deploy hidden ---\n' "${REPO_ROOT}"
    DEPLOY_LIB_DIR="${APP_OWNED_LIB}/deploy" unshare --mount --propagation private -- bash -c \
        'mount -t tmpfs -o ro,size=1k deploy-lib-hidden "$1" || exit 97; [ -z "$(ls -A -- "$1")" ] || exit 98; exec bash -- "$2"' \
        _ "${REPO_ROOT}/scripts/lib/deploy" "${lib}/test.sh" || fail_step 11
}

step_11b() {
    printf -- '--- step 11b: %s ---\n' "$(step_name 11b)"
    gate_root_tree || fail_step 11b
    bash -- "${GATE_ROOT_TREE}/scripts/lib/deploy/src-test.sh" || fail_step 11b
}

step_12() {
    bash -- "${REPO_ROOT}/scripts/decisions-check-test.sh" || fail_step 12
    bash -- "${REPO_ROOT}/scripts/decisions-rollup-test.sh" || fail_step 12
}

step_13() {
    bash -- "${REPO_ROOT}/scripts/gate-run-test.sh" || fail_step 13
}

for n in 1 2 3 4 5 6 7 8 9 10 11 12 13; do run_step "${n}"; done

# shellcheck disable=SC2034  # the EXIT trap's gate_ledger_record reads it
GATE_SUITE_PASSED=1

printf '=== GATE OK ===\n'
exit 0
