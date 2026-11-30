#!/usr/bin/env bash
# The split runs add up to the whole: the no-argument host suite's rows equal the host parts' and the
# container parts' plus test.sh's HOST_ONLY sections run on the host. pv's x86 gate only (step 11); run as root. decision: deploy-lib-suite-runs-in-a-container
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SUITE="${SCRIPT_DIR}/test.sh"
HOST_PARTS=('selfscan hook label vendoring repo selflocate resolve gated tree' 'github' 'scope'
    'ledger armed heavywork preflight summary dirty' 'record plantedgit timeouts buildhash' 'cleanup' 'cleanup2'
    'compose ownership configcache basevet literal')
CONTAINER_PARTS=('selfscan hook label vendoring repo selflocate resolve gated tree' 'github' 'scope'
    'ledger armed heavywork preflight summary dirty' 'record plantedgit timeouts' 'cleanup' 'cleanup2'
    'ownership configcache literal')
# shellcheck disable=SC2207 # the one-line list is plain section names
HOST_ONLY=($(sed -n 's/^HOST_ONLY=(\(.*\))$/\1/p' "${SUITE}"))
fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }

# A section's own rows: every ok line but the two each run adds whatever it selects.
rows_of() { grep -E '^ok ' <<<"$1" | grep -cvE '^ok +(/dev/null keeps its mode|the suite container exits )'; }
# run_part <label> <test.sh args...>: sets ROWS, fails the part unless it exits 0 with no FAIL line.
run_part() {
    local label=$1 out rc
    shift
    out="$(bash -- "${SUITE}" "$@" 2>&1)"; rc=$?
    ROWS="$(rows_of "${out}")"
    if [ "${rc}" -eq 0 ] && ! grep -q '^FAIL ' <<<"${out}" && [ "${ROWS}" -gt 0 ]; then
        printf '%s part [%s]: %s rows\n' "${label}" "$*" "${ROWS}"
    else
        fail "${label} part [$*] exited ${rc} with ${ROWS} rows: $(grep '^FAIL ' <<<"${out}" | head -5)"
    fi
}

ALL="$(bash -- "${SUITE}" --list)" || { fail 'test.sh --list did not answer'; ALL=''; }
host_listed="$(printf '%s\n' "${HOST_PARTS[@]}" | tr ' ' '\n')"
[ "${#HOST_ONLY[@]}" -gt 0 ] || fail 'test.sh carries no HOST_ONLY=(...) line to read'
container_listed="$(printf '%s\n' "${CONTAINER_PARTS[@]}" "${HOST_ONLY[@]}" | tr ' ' '\n' | sort)"
if [ -n "${ALL}" ] && [ "${host_listed}" = "${ALL}" ]; then
    pass 'the host parts name every section once, in the suite order'
else
    fail "the host parts and test.sh --list differ: $(diff <(printf '%s\n' "${host_listed}") <(printf '%s\n' "${ALL}") | grep '^[<>]' | tr '\n' ' ')"
fi
if [ -n "${ALL}" ] && [ "${container_listed}" = "$(sort <<<"${ALL}")" ]; then
    pass 'the container parts and the host-only sections name every section once'
else
    fail "the container parts plus the host-only sections and test.sh --list differ"
fi

run_part whole
WHOLE="${ROWS}"
host_sum=0
for p in "${HOST_PARTS[@]}"; do
    # shellcheck disable=SC2086
    run_part host ${p}
    host_sum=$((host_sum + ROWS))
done
container_sum=0
for s in "${HOST_ONLY[@]}"; do
    run_part host "${s}"
    container_sum=$((container_sum + ROWS))
done
for p in "${CONTAINER_PARTS[@]}"; do
    # shellcheck disable=SC2086
    run_part container --container ${p}
    container_sum=$((container_sum + ROWS))
done

if [ "${WHOLE}" -gt 0 ] && [ "${host_sum}" = "${WHOLE}" ]; then
    pass "the host parts add up to the whole suite (${host_sum} rows)"
else
    fail "the host parts give ${host_sum} rows and the whole suite ${WHOLE}"
fi
if [ "${WHOLE}" -gt 0 ] && [ "${container_sum}" = "${WHOLE}" ]; then
    pass "the container parts and the host-only sections add up to the whole suite (${container_sum} rows)"
else
    fail "the container parts and the host-only sections give ${container_sum} rows and the whole suite ${WHOLE}"
fi

if [ "${fails}" -eq 0 ]; then printf '\nparts-sum-test: all checks passed\n'; exit 0; fi
printf '\nparts-sum-test: %s check(s) failed\n' "${fails}" >&2
exit 1
