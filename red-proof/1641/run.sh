#!/usr/bin/env bash
# run.sh <clone> <mutant>: apply one saved mutant to a fresh clone at the PR head, run its suite as root, restore.
# For pv only, under GATE_LEDGER=<lane>/ledger-redproof; never run on devbox16.
set -u
C=${1:?clone}; M=${2:?mutant}; D=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd); P="$D/$M.patch"
[ -f "$P" ] || { echo "no such mutant: $M"; exit 2; }
O=$(sed -n 's|^+++ b/||p' "$P"); L="$C/scripts/lib/deploy"; S="$L/test.sh"; ARGS=()
case "$M" in
    env-write|env-link|cache-owned|cache-missed) S="$L/compose-test.sh" ;;
    stub-dir|link-skip) S="$L/config-cache-test.sh" ;;
    src-*|give-*) S="$L/src-test.sh" ;;
    nobody-run) S="$C/scripts/check.sh"; ARGS=(--only 11) ;;
esac
exec 8>>"$D/run.lock" || exit 2
flock -n 8 || { echo "REFUSED: $D/run.lock is held, so another mutant run is going"; exit 2; }
git -C "$C" diff --quiet || { echo "REFUSED: $C is not clean before the mutant"; exit 2; }
[ "$(grep -c '^@@' "$P")" = 1 ] || { echo "REFUSED: $M is not one hunk"; exit 2; }
trap 'git -C "$C" checkout -- "$O" && git -C "$C" diff --quiet && echo restored || echo "NOT RESTORED: $O"' EXIT
git -C "$C" apply -- "$P" || { echo "MUTANT NOT APPLIED"; exit 2; }
! git -C "$C" diff --quiet -- "$O" || { echo 'MUTANT NOT APPLIED'; exit 2; }
bash -- "$S" "${ARGS[@]}" >"$D/out.$M" 2>&1 8>&-
echo "rc=$?"
grep -c '^FAIL' "$D/out.$M"
