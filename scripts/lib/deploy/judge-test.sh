#!/usr/bin/env bash
# Guards judge.sh against fixture repos: GitHub's merges signed by a fake gpg, a fake gh, and mirror and live gits that fail
# or land a newer main on cue. test.sh runs it; red proofs run DEPLOY_LIB_DIR=<copy> TMPDIR=<dir under /srv/worker-scratch> judge-test.sh.
# shellcheck disable=SC2016
set -uo pipefail
[ "$(id -u)" = 0 ] || { printf 'judge-test: summary.sh runs only from root-owned files and the fixture commits through the fleet hook: run it as root\n' >&2; exit 1; }
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${DEPLOY_LIB_DIR:-${SCRIPT_DIR}}"
fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 — no [$3] in:"$'\n'"$2" ;; esac; }
absent() { case "$2" in *"$3"*) fail "$1 — [$3] is there and must not be:"$'\n'"$2" ;; *) pass "$1" ;; esac; }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }
WORK="$(mktemp -d -p "${TMPDIR:-/srv/worker-scratch}" judge-test.XXXXXXXX)" || { printf 'cannot make a work directory\n' >&2; exit 1; }
trap 'rm -rf "${WORK}"' EXIT
BIN="${WORK}/bin" W="${WORK}/w"
FPR=968479A1AFF927E37D1A566BB5690EEEBB952194
MERGED_TS=1790000000
ROUTE='fleet-deploy fixture <PR#> by the runbook'
mkdir -p "${BIN}" "${WORK}/no-e2e" "${WORK}/lib" || exit 1
cp "${LIB_DIR}/summary.sh" "${LIB_DIR}/ledger.sh" "${LIB_DIR}/judge.sh" "${WORK}/lib/" || exit 1

# The mirror's git runs under env -i, so it finds its case from -C <case>/mirror.git and reads the case's cue files.
cat >"${BIN}/mirror-git" <<'SH'
#!/bin/sh
c=${2%/mirror.git} sub=$5
[ ! -f "$c/fail-mirror-$sub" ] || exit 1
[ "$sub" != fetch ] || [ ! -f "$c/hang" ] || exec sleep 10
[ ! -f "$c/hang-$sub" ] || { h=$(cat "$c/hang-$sub"); [ -n "$h" ] && [ "$h" != "$7" ]; } || exec sleep 10
[ "$sub $6" != 'cat-file commit' ] || [ ! -f "$c/fail-cat" ] || [ "$7" != "$(cat "$c/fail-cat")" ] || exit 1
/usr/bin/git "$@"; rc=$?
[ "$sub" != fetch ] || [ ! -f "$c/land-after-mirror-fetch" ] || /usr/bin/git -C "$c/origin.git" update-ref refs/heads/main "$(cat "$c/land-after-mirror-fetch")"
exit "$rc"
SH
cat >"${BIN}/live-git" <<'SH'
#!/bin/sh
r=$1; shift; c=${r%/root} sub=$1
skip=''
for a; do
    if [ -n "$skip" ]; then skip=''; continue; fi
    case $a in --no-optional-locks) ;; -c) skip=1 ;; *) sub=$a; break ;; esac
done
[ ! -f "$c/live-off" ] || exit 1
[ "$sub" != fetch ] || [ ! -f "$c/land-before-live-fetch" ] || /usr/bin/git -C "$c/origin.git" update-ref refs/heads/main "$(cat "$c/land-before-live-fetch")"
[ ! -f "$c/fail-live-$sub" ] || exit 1
/usr/bin/git -C "$r" "$@"; rc=$?
[ "$sub" != fetch ] || [ ! -f "$c/land-after-live-fetch" ] || /usr/bin/git -C "$c/origin.git" update-ref refs/heads/main "$(cat "$c/land-after-live-fetch")"
exit "$rc"
SH
printf '%s\n' '#!/bin/sh' 'shift' 'exec /usr/bin/git "$@"' >"${BIN}/git-as"
cat >"${BIN}/gh" <<'SH'
#!/bin/sh
c=$1; shift
[ "$*" = 'api repos/gcotcheza/fixture/branches/main --jq .commit.sha' ] || exit 1
[ ! -f "$c/gh-hang" ] || exec sleep 10
[ ! -f "$c/gh-says" ] || { cat "$c/gh-says"; exit 0; }
exec /usr/bin/git -C "$c/origin.git" rev-parse refs/heads/main
SH
# Signs for the fixture, and verifies by the mode file in the GNUPGHOME the mirror passes; no key exists anywhere.
cat >"${BIN}/gpg" <<'SH'
#!/bin/sh
case " $* " in
    *' --verify '*)
        cat >/dev/null
        fpr=968479A1AFF927E37D1A566BB5690EEEBB952194
        case "$(cat "${GNUPGHOME:-/nonexistent}/fake-mode" 2>/dev/null)" in
            good) ;;
            wrong-key) fpr=0123456789ABCDEF0123456789ABCDEF01234567 ;;
            no-key) printf '[GNUPG:] NEWSIG\n[GNUPG:] ERRSIG B5690EEEBB952194 1 8 00 1790000000 9 -\n[GNUPG:] NO_PUBKEY B5690EEEBB952194\n'; exit 2 ;;
            *) exit 2 ;;
        esac
        printf '[GNUPG:] NEWSIG\n[GNUPG:] GOODSIG %s GitHub <noreply@github.com>\n' "${fpr#????????????????????????}"
        printf '[GNUPG:] VALIDSIG %s 2026-10-02 1790000000 0 4 0 1 8 00 %s\n[GNUPG:] TRUST_UNDEFINED 0 pgp\n' "$fpr" "$fpr"
        exit 0 ;;
esac
cat >/dev/null
printf -- '-----BEGIN PGP SIGNATURE-----\n\nZml4dHVyZQ==\n-----END PGP SIGNATURE-----\n'
printf '[GNUPG:] SIG_CREATED D 1 8 00 1790000000 968479A1AFF927E37D1A566BB5690EEEBB952194\n' >&2
SH
chmod 0755 "${BIN}"/* || exit 1

gw() { git -C "$W" -c user.name=t -c user.email=t@example.invalid -c gpg.program="${BIN}/gpg" -c user.signingkey=B5690EEEBB952194 "$@"; }
as_github() { GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com GIT_COMMITTER_DATE="@${MERGED_TS} +0000" gw "$@"; }
change() { gw switch -q -c "$1" "$2" && printf '%s\n' "$1" >>"$W/$3" && gw add -- "$3" && gw commit -q -m "$1" && gw rev-parse HEAD; }
# merge <onto> <branch> <subject> [-S]: GitHub's merge button, on a detached HEAD.
merge() { gw switch -q --detach "$1" && as_github merge -q --no-ff ${4:+"$4"} -m "$3" "$2" && gw rev-parse HEAD; }

# L is root's record; HC a code head, HD a docs head, HN a docs head that drops .fleet/test-scope.
git init -q -b main "$W" && mkdir -p "$W/app" "$W/docs" "$W/.fleet" || exit 1
printf 'base\n' >"$W/app/a.php" && printf '# guide\n' >"$W/docs/GUIDE.md" && printf 'docs docs/\n' >"$W/.fleet/test-scope" || exit 1
gw add -A && gw commit -q -m base && L=$(gw rev-parse HEAD) || exit 1
HC=$(change hc "$L" app/b.php) && HD=$(change hd "$L" docs/GUIDE.md) || exit 1
gw switch -q -c hn "$L" && printf 'more\n' >>"$W/docs/GUIDE.md" && gw rm -q .fleet/test-scope && gw commit -qam hn && HN=$(gw rev-parse HEAD) || exit 1
MC=$(merge "$L" hc 'Merge pull request #9 from gcotcheza/hc' -S) || exit 1
MD=$(merge "$L" hd 'Merge pull request #10 from gcotcheza/hd' -S) || exit 1
MN=$(merge "$L" hn 'Merge pull request #11 from gcotcheza/hn' -S) || exit 1
MU=$(merge "$L" hc 'Merge pull request #9 from gcotcheza/hc') || exit 1
MO=$(gw switch -q --detach "$L" && GIT_COMMITTER_NAME=Someone GIT_COMMITTER_EMAIL=someone@example.invalid GIT_COMMITTER_DATE="@${MERGED_TS} +0000" \
    gw merge -q --no-ff -S -m 'Merge pull request #9 from gcotcheza/hc' hc && gw rev-parse HEAD) || exit 1
MS=$(gw switch -q --detach "$HC" && printf 'squashed\n' >>"$W/app/b.php" && gw add app/b.php && as_github commit -q -S -m 'Squashed (#9)' && gw rev-parse HEAD) || exit 1
MT=$(change side "$L" app/side.php >/dev/null && merge side hc 'Merge pull request #9 from gcotcheza/hc' -S) || exit 1
MNEW=$(change hy "$MC" app/y.php >/dev/null && merge "$MC" hy 'Merge pull request #12 from gcotcheza/hy' -S) || exit 1
for n in MC MD MN MU MO MS MT MNEW; do gw branch -q -f "m-${n,,}" "${!n}" || exit 1; done
git clone -q --bare "$W" "${WORK}/origin.git" || exit 1

# fixture <name> <main> [record] [live]: GitHub's main, a fresh mirror, root's record and the live checkout at the record.
fixture() {
    CASE="${WORK}/case-$1"
    local record=${3:-$L}
    mkdir -p "${CASE}/record" "${CASE}/gnupg" "${CASE}/home" && chmod 700 "${CASE}/record" || exit 1
    git clone -q --bare "${WORK}/origin.git" "${CASE}/origin.git" && git -C "${CASE}/origin.git" update-ref refs/heads/main "$2" || exit 1
    git init -q --bare "${CASE}/mirror.git" && git clone -q "${CASE}/origin.git" "${CASE}/root" || exit 1
    git -C "${CASE}/root" checkout -q -B main "${4:-$record}" || exit 1
    ( umask 077; printf 'DONE %s 2026-11-30T09:00:00Z /logs/x.log\n' "$record" >"${CASE}/record/fixture.record" ) || exit 1
    printf 'good\n' >"${CASE}/gnupg/fake-mode" && : >"${CASE}/key" && : >"${CASE}/ledger" || exit 1
    NOW=$((MERGED_TS + 120))
}
row() { printf '%s %s 2026-11-30T08:00:00Z 0 -\n' "$1" "$2" >>"${CASE}/ledger"; }
cue() { printf '%s\n' "${2:-}" >"${CASE}/$1"; }

# judge [code after judge_main]: PRE runs after sourcing; OUT is stdout and stderr, RC the exit.
judge() {
    OUT=$(cd / && env APP=fixture ROOT="${CASE}/root" GIT="${BIN}/live-git ${CASE}/root" GH="${BIN}/gh ${CASE}" \
        FLEET_DEPLOY_REPO=gcotcheza/fixture RECORD_FILE="${CASE}/record/fixture.record" MIRROR="${CASE}/mirror.git" \
        MIRROR_URL="${CASE}/origin.git" MIRROR_GIT="${BIN}/mirror-git" MIRROR_HOME="${CASE}/home" GNUPG="${CASE}/gnupg" \
        GPG="${BIN}/gpg" SSH_KEY="${CASE}/key" WEBFLOW_FPR="${FPR}" FRESH_S=1800 CLOCK="printf %s ${NOW}" LEDGER="${CASE}/ledger" \
        DEPLOY_GIT_AS="${BIN}/git-as" DEPLOY_GITHUB_E2E_DIR="${WORK}/no-e2e" BY_HAND="${BY_HAND:-0}" PR='' CASE_DIR="${CASE}" \
        DEPLOY_GIT_TIMEOUT="${GIT_TIMEOUT:+${GIT_TIMEOUT}}" \
        bash -c '. "$1/summary.sh" && . "$1/ledger.sh" && . "$1/judge.sh" || exit 9; '"${PRE:-}"'
            judge_main; printf "PINNED %s %s %s\n" "$MERGE_SHA" "$HEAD_SHA" "$PR"; '"${1:-}" _ "${WORK}/lib" 3>>"${WORK}/summary" 2>&1)
    RC=$?
    PRE='' BY_HAND='' GIT_TIMEOUT=''
}
refused() { equals "$1: exits 1" "$RC" 1; contains "$1: the sentence" "$OUT" "REFUSED: $2"; absent "$1: nothing judged" "$OUT" 'JUDGED'; }

fixture happy "$MC"; judge
equals 'same tree: judged' "$RC" 0
contains 'same tree: the judged line' "$OUT" "JUDGED #9 main $MC: GitHub's signed merge of head $HC, same tree, merged 2 min ago, a fast-forward from root's record $L"
contains 'same tree: MERGE_SHA, HEAD_SHA and PR are set' "$OUT" "PINNED $MC $HC 9"

read -r -a INPUTS <<<"$(sed -n "s/^JUDGE_INPUTS='\(.*\)'$/\1/p" "${LIB_DIR}/judge.sh")"
equals 'JUDGE_INPUTS names every input' "${#INPUTS[@]}" 17
for v in "${INPUTS[@]}"; do
    fixture "unset-$v" "$MC"; PRE="unset $v;"; judge
    refused "$v unset" "judge_main: $v is not set, so nothing is judged."
done

fixture record-mode "$MC"; chmod 644 "${CASE}/record/fixture.record"; judge
refused 'record not 600' "root's record ${CASE}/record/fixture.record is not a 600 file in a 700 directory, both owned by uid 0"
fixture record-none "$MC"; ( umask 077; printf 'FAIL %s\n' "$L" >"${CASE}/record/fixture.record" ); judge
refused 'no live row' "no DONE, ROLLBACK or SEED row in ${CASE}/record/fixture.record, so root has no live record: fleet-deploy-on-merge --seed fixture writes the first one."
fixture record-short "$MC"; ( umask 077; printf 'DONE %s\n' "${L:0:7}" >"${CASE}/record/fixture.record" ); judge
refused 'short record' "root's newest live record (${L:0:7} in ${CASE}/record/fixture.record) is not a full sha, and a short one is never expanded: deploy once with ${ROUTE}, or seed."
fixture not-plain "$MC"; mv "${CASE}/root/.git/config" "${CASE}/root/.git/config.real" && ln -s config.real "${CASE}/root/.git/config"; judge
refused 'a linked .git/config' "${CASE}/root/.git is not a plain git directory"
fixture no-mirror "$MC"; PRE="MIRROR=${CASE}/none.git;"; judge
refused 'no mirror' "no mirror at ${CASE}/none.git; fleet-deploy-on-merge's INSTALL.md creates it"
fixture key-link "$MC"; ln -s key "${CASE}/key-link"; PRE="SSH_KEY=${CASE}/key-link;"; judge
refused 'a linked deploy key' "the deploy key ${CASE}/key-link is not a regular file owned by uid 0: INSTALL.md makes root's copy."
fixture fetch-fails "$MC"; cue fail-mirror-fetch; judge
refused 'mirror fetch fails' "fetching main from ${CASE}/origin.git into ${CASE}/mirror.git failed; nothing is judged on a stale mirror."
fixture hang "$MC"; cue hang; GIT_TIMEOUT=1; judge
refused 'mirror git hangs' "git did not answer in 1s in the mirror ${CASE}/mirror.git: git fetch"
fixture no-main "$MC"; cue fail-mirror-rev-parse; judge
refused 'mirror names no main' "the mirror ${CASE}/mirror.git names no main after its fetch."
fixture hang-rev-parse "$MC"; cue hang-rev-parse; GIT_TIMEOUT=1; judge
refused 'mirror rev-parse hangs' "the mirror ${CASE}/mirror.git cannot name main after its fetch: git did not answer in 1s in the mirror ${CASE}/mirror.git: git rev-parse"
fixture live "$MC" "$MC"; judge
equals 'already live: exits 0' "$RC" 0
contains 'already live: the sentence' "$OUT" "ALREADY LIVE main $MC is root's record (${CASE}/record/fixture.record); nothing to deploy."
absent 'already live: nothing pinned past it' "$OUT" 'PINNED'

fixture gh-none "$MC"; cue gh-says nope; judge
refused 'gh names no sha' 'gh named no full sha for main of gcotcheza/fixture, so nothing is judged.'
fixture gh-hang "$MC"; cue gh-hang; GIT_TIMEOUT=1; judge
refused 'gh hangs' 'gh did not answer in 1s for main of gcotcheza/fixture, so nothing is judged.'
fixture disagrees "$MC"; cue land-after-mirror-fetch "$MNEW"; judge
refused 'main lands after the mirror fetch' "MIRROR DISAGREES: GitHub names main $MNEW, the mirror ${CASE}/mirror.git fetched $MC; the next tick judges again."
fixture cat-main "$MC"; cue fail-cat "$MC"; judge
refused 'mirror cannot read main' "the mirror cannot read main $MC."
fixture hang-cat-main "$MC"; cue hang-cat-file "$MC"; GIT_TIMEOUT=1; judge
refused 'mirror cat-file of main hangs' "the mirror cannot read main $MC: git did not answer in 1s in the mirror ${CASE}/mirror.git: git cat-file"
fixture hang-log "$MC"; cue hang-log; GIT_TIMEOUT=1; judge
refused 'mirror log hangs' "the mirror cannot read the signature of main $MC: git did not answer in 1s in the mirror ${CASE}/mirror.git: git log"
fixture squash "$MS"; judge
refused 'one parent' "main $MS has 1 parent(s): only a two-parent merge from GitHub's merge button deploys from main; a person deploys a squash or rebase merge with ${ROUTE}."
fixture someone "$MO"; judge
refused 'not committed by GitHub' "main $MO was not committed by GitHub <noreply@github.com>: a merge made anywhere but GitHub does not deploy itself."
fixture wrong-key "$MC"; cue gnupg/fake-mode wrong-key; judge
refused 'signed by another key' "main $MC is signed by 0123456789ABCDEF0123456789ABCDEF01234567, not GitHub's web-flow key $FPR."
fixture no-key "$MC"; cue gnupg/fake-mode no-key; judge
refused 'a key gpg cannot check' "main $MC carries a signature by key B5690EEEBB952194 that ${CASE}/gnupg cannot check: GitHub may have rotated its web-flow key. Import it as fleet-deploy-on-merge's INSTALL.md says, comparing the fingerprint, and a person deploys this one with ${ROUTE}."
fixture unsigned "$MU"; judge
refused 'unsigned' "main $MU carries no good GitHub signature (%G? N): a merge made anywhere but GitHub's merge button does not deploy itself."
fixture cat-head "$MC"; cue fail-cat "$HC"; judge
refused 'mirror cannot read head' "the mirror cannot read head $HC, main's second parent."
fixture hang-cat-head "$MC"; cue hang-cat-file "$HC"; GIT_TIMEOUT=1; judge
refused 'mirror cat-file of head hangs' "the mirror cannot read head $HC: git did not answer in 1s in the mirror ${CASE}/mirror.git: git cat-file"
fixture tree "$MT"; judge
refused 'tree differs' "the tree of main $MT is not the tree of its head $HC, so what would deploy is not what was gated: merge main into the branch, gate that head, merge again."
fixture clock "$MC"; NOW=soon; judge
refused 'a clock that reads no seconds' "the clock read [soon], not a whole number of seconds, so the merge's age is unknown."
fixture stale "$MC"; NOW=$((MERGED_TS + 3600)); judge
refused 'stale' "main $MC was merged 60 min ago, past the 30-min window an unattended deploy has: a person deploys it with ${ROUTE}."
fixture fresh-edge "$MC"; NOW=$((MERGED_TS + 1800)); judge
equals 'on the window edge: judged' "$RC" 0
fixture live-fetch "$MC"; cue fail-live-fetch; judge
refused 'live fetch fails' "git fetch origin failed in ${CASE}/root; nothing is judged on a stale remote."
fixture moved "$MC"; cue land-before-live-fetch "$MNEW"; judge
refused 'main lands before the live fetch' "MAIN MOVED: origin/main in ${CASE}/root is $MNEW, not $MC, the mirror's main; the next tick judges the new tip."
fixture tag-shadow "$MC"; git -C "${CASE}/root" tag origin/main "$L"; judge
equals 'a tag named origin/main does not shadow the remote: judged' "$RC" 0
fixture pinned "$MC"; cue land-after-live-fetch "$MNEW"; judge
equals 'main lands after the live fetch: judged' "$RC" 0
contains 'main lands after the live fetch: the pinned merge is returned' "$OUT" "PINNED $MC $HC 9"
contains 'main lands after the live fetch: the pinned merge is judged' "$OUT" "JUDGED #9 main $MC:"
absent 'main lands after the live fetch: the newer main is not judged' "$OUT" "$MNEW"
equals 'main lands after the live fetch: GitHub main did move' "$(git -C "${CASE}/origin.git" rev-parse refs/heads/main)" "$MNEW"
fixture detached "$MC"; git -C "${CASE}/root" switch -q --detach; judge
refused 'live HEAD detached' "${CASE}/root/.git/HEAD does not read as main at a full sha, so the live commit is unknown."
fixture tree-moved "$MC" "$L" "$HD"; judge
refused 'live tree moved' "LIVE TREE MOVED: ${CASE}/root/.git/HEAD is $HD but root's record is $L (${CASE}/record/fixture.record)."
fixture not-ff "$MC" "$HD"; judge
refused 'record not an ancestor' "root's record $HD is not an ancestor of main $MC in the mirror, so this is not a fast-forward."
fixture live-cat "$MC"; cue fail-live-cat-file; judge
refused 'live checkout cannot read main' "the live checkout cannot read main $MC after its fetch."

ROWS='touch "$CASE_DIR/live-off"; judge_rows; printf "GATED_IS %s\n" "$GATED"'
fixture rows-none "$MC"; judge "$ROWS"
equals 'rows: no green row refused' "$RC" 1
contains 'rows: the refusal names the head and the route' "$OUT" "REFUSED: the ledger holds no green ci for ${HC:0:7} (ci absent, e2e absent, e2e github: off (no config)): deploy-on-merge deploys a head only when every gate row it owes is green (scripts/ci.sh writes ci, scripts/e2e.sh writes e2e, both run on the head before the merge): gate the head that way, or a person deploys this one with ${ROUTE}."
fixture rows-green "$MC"; row "$HC" ci; row "$HC" e2e; judge "$ROWS"
equals 'rows: every owed row green accepted' "$RC" 0
contains 'rows: GATED names the head and deploy-on-merge' "$OUT" "GATED_IS ledger head ${HC:0:7}; deployed by deploy-on-merge"
fixture rows-ci-by-unset "$MC"; row "$HC" e2e; judge "$ROWS"
contains 'rows: GATE_CI_BY unset, an absent ci is refused' "$OUT" "REFUSED: the ledger holds no green ci for ${HC:0:7} (ci absent, e2e green)"
fixture rows-ci-by "$MC"; row "$HC" e2e; PRE="GATE_CI_BY='github ci head ${HC:0:7}';"; judge "$ROWS"
equals 'rows: GATE_CI_BY set fills the absent ci' "$RC" 0
contains 'rows: GATED names the caller ci' "$OUT" "GATED_IS github ci head ${HC:0:7} + e2e ledger head ${HC:0:7}; deployed by deploy-on-merge"
fixture rows-by-hand "$MC"; BY_HAND=1; judge "$ROWS"
contains 'rows: a caller BY_HAND=1 is not a by-hand deploy' "$OUT" "REFUSED: the ledger holds no green ci for ${HC:0:7}"
absent 'rows: no GATED BY HAND line' "$OUT" 'BY HAND'
fixture rows-docs "$MD"; judge "$ROWS"
equals 'rows: a docs-only merge with .fleet/test-scope owes no row' "$RC" 0
contains 'rows: the docs-only scope is read against the record' "$OUT" "GATED_IS no row owed head ${HD:0:7} (docs-only); deployed by deploy-on-merge"
fixture rows-noscope "$MN"; judge "$ROWS"
contains 'rows: a docs-only merge without .fleet/test-scope is UI' "$OUT" "SCOPE ui: ${HN:0:7} declares no .fleet/test-scope, so every path is UI"
contains 'rows: and owes ci and e2e' "$OUT" "REFUSED: the ledger holds no green ci for ${HN:0:7} (ci absent, e2e absent, e2e github: off (no config))"

[ "$fails" -eq 0 ] || { printf 'judge-test: %s check(s) failed\n' "$fails" >&2; exit 1; }
printf 'judge-test: all checks passed\n'
