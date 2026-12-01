# fleet-deploy-lib 2026-12-01.3 sha256:8fc4dc2e5c784f730772cc46889a232c11137035d50a2b166b3ec4ea67d65cde
# shellcheck shell=bash
# deploy-on-merge's judge: main as root's mirror fetched it, pinned as MERGE_SHA, refused unless GitHub's signed merge of a
# head with the same tree, fresh, a fast-forward of root's record. The app classifies next, then judge_rows. decision: deploy-judge-is-one-lib-function
# Source summary.sh and ledger.sh first; the caller sets every name in JUDGE_INPUTS (GIT, GH and CLOCK may carry arguments)
# and may set GATE_CI_BY. judge_main sets MERGE_SHA, HEAD_SHA, PR, RECORD and DEADLINE; judge_rows sets GATED.

JUDGE_INPUTS='APP ROOT GIT GH FLEET_DEPLOY_REPO RECORD_FILE MIRROR MIRROR_URL MIRROR_GIT MIRROR_HOME GNUPG GPG SSH_KEY WEBFLOW_FPR FRESH_S CLOCK LEDGER'

judge_route() { printf 'fleet-deploy %s <PR#> by the runbook' "$APP"; }

judge_record() {
    RECORD=''
    deploy_record_safe "$RECORD_FILE" \
        || refuse "root's record $RECORD_FILE is not a 600 file in a 700 directory, both owned by uid $(id -u): nothing is judged from a record someone else could write."
    [ ! -f "$RECORD_FILE" ] \
        || RECORD=$(awk '$1 == "DONE" || $1 == "ROLLBACK" || $1 == "SEED" { s = $2 } END { printf "%s", s }' "$RECORD_FILE")
    [ -n "$RECORD" ] || refuse "no DONE, ROLLBACK or SEED row in $RECORD_FILE, so root has no live record: fleet-deploy-on-merge --seed $APP writes the first one."
    deploy_is_full_sha "$RECORD" \
        || refuse "root's newest live record ($RECORD in $RECORD_FILE) is not a full sha, and a short one is never expanded: deploy once with $(judge_route), or seed."
}

judge_key_safe() { [ -f "$SSH_KEY" ] && [ ! -L "$SSH_KEY" ] && [ "$(stat -c %u "$SSH_KEY")" = "$(id -u)" ]; }

# Every mirror git is bounded: one that never answers is refused, not waited on.
judge_mirror() {
    local rc=0
    /usr/bin/timeout -k 5 "${DEPLOY_GIT_TIMEOUT:-300}" env -i PATH=/usr/bin:/bin HOME="$MIRROR_HOME" GNUPGHOME="$GNUPG" GIT_NO_REPLACE_OBJECTS=1 \
        GIT_SSH_COMMAND="ssh -i $SSH_KEY -o IdentitiesOnly=yes -o BatchMode=yes" \
        "$MIRROR_GIT" -C "$MIRROR" -c gpg.program="$GPG" "$@" || rc=$?
    case "$rc" in 124|137) refuse "git did not answer in ${DEPLOY_GIT_TIMEOUT:-300}s in the mirror $MIRROR: git $1" ;; esac
    return "$rc"
}

# judge_mirror's stdout in JUDGE_OUT. Inside $(...) its timeout refusal exits only the subshell, so it is refused here.
judge_mirror_out() {
    local what=$1 rc=0
    shift
    JUDGE_OUT=$(judge_mirror "$@") || rc=$?
    case "$rc:$JUDGE_OUT" in 0:*) ;; *:'REFUSED: '*) refuse "$what: ${JUDGE_OUT#REFUSED: }" ;; esac
    return "$rc"
}

judge_main() {
    local v rc raw parents nparents committer ts sig gf gk subject mtree hraw htree now live gh_main route
    for v in $JUDGE_INPUTS; do [ -n "${!v:-}" ] || refuse "judge_main: $v is not set, so nothing is judged."; done
    route=$(judge_route)
    judge_record
    deploy_git_plain "$ROOT/.git" || refuse "$(deploy_git_plain_refusal "$ROOT")."
    [ -d "$MIRROR" ] || refuse "no mirror at $MIRROR; fleet-deploy-on-merge's INSTALL.md creates it, and nothing is judged from the live checkout's own objects."
    judge_key_safe || refuse "the deploy key $SSH_KEY is not a regular file owned by uid $(id -u): INSTALL.md makes root's copy."
    judge_mirror fetch --quiet --no-tags "$MIRROR_URL" '+refs/heads/main:refs/heads/main' \
        || refuse "fetching main from $MIRROR_URL into $MIRROR failed; nothing is judged on a stale mirror."
    judge_mirror_out "the mirror $MIRROR cannot name main after its fetch" rev-parse --verify --quiet 'refs/heads/main^{commit}' \
        || JUDGE_OUT=''
    MERGE_SHA=$JUDGE_OUT
    deploy_is_full_sha "$MERGE_SHA" || refuse "the mirror $MIRROR names no main after its fetch."
    say "JUDGING main $MERGE_SHA from $MIRROR"
    if [ "$MERGE_SHA" = "$RECORD" ]; then
        say "ALREADY LIVE main $MERGE_SHA is root's record ($RECORD_FILE); nothing to deploy."
        exit 0
    fi
    # shellcheck disable=SC2086
    rc=0 gh_main=$(/usr/bin/timeout -k 5 "${DEPLOY_GIT_TIMEOUT:-300}" $GH api "repos/$FLEET_DEPLOY_REPO/branches/main" --jq .commit.sha) || rc=$?
    case "$rc" in 0) ;; 124|137) refuse "gh did not answer in ${DEPLOY_GIT_TIMEOUT:-300}s for main of $FLEET_DEPLOY_REPO, so nothing is judged." ;; *) gh_main='' ;; esac
    deploy_is_full_sha "$gh_main" || refuse "gh named no full sha for main of $FLEET_DEPLOY_REPO, so nothing is judged."
    [ "$gh_main" = "$MERGE_SHA" ] \
        || refuse "MIRROR DISAGREES: GitHub names main $gh_main, the mirror $MIRROR fetched $MERGE_SHA; the next tick judges again."

    judge_mirror_out "the mirror cannot read main $MERGE_SHA" cat-file commit "$MERGE_SHA" || refuse "the mirror cannot read main $MERGE_SHA."
    raw=$JUDGE_OUT
    parents=$(printf '%s\n' "$raw" | awk '/^$/ { exit } $1 == "parent" { print $2 }')
    nparents=$(printf '%s\n' "$parents" | awk 'NF { n++ } END { print n + 0 }')
    [ "$nparents" -eq 2 ] \
        || refuse "main $MERGE_SHA has $nparents parent(s): only a two-parent merge from GitHub's merge button deploys from main; a person deploys a squash or rebase merge with $route."
    committer=$(printf '%s\n' "$raw" | awk '/^$/ { exit } $1 == "committer"')
    [[ $committer =~ ^committer\ GitHub\ \<noreply@github\.com\>\ ([0-9]+)\ [-+][0-9]{4}$ ]] \
        || refuse "main $MERGE_SHA was not committed by GitHub <noreply@github.com>: a merge made anywhere but GitHub does not deploy itself."
    ts=${BASH_REMATCH[1]}
    judge_mirror_out "the mirror cannot read the signature of main $MERGE_SHA" log -1 --format='%G?|%GF|%GK' "$MERGE_SHA" || JUDGE_OUT=''
    IFS='|' read -r sig gf gk <<<"$JUDGE_OUT"
    case "$sig" in
        G|U) [ "$gf" = "$WEBFLOW_FPR" ] \
                 || refuse "main $MERGE_SHA is signed by ${gf:-an unnamed key}, not GitHub's web-flow key $WEBFLOW_FPR." ;;
        E)   refuse "main $MERGE_SHA carries a signature by key ${gk:-unknown} that $GNUPG cannot check: GitHub may have rotated its web-flow key. Import it as fleet-deploy-on-merge's INSTALL.md says, comparing the fingerprint, and a person deploys this one with $route." ;;
        *)   refuse "main $MERGE_SHA carries no good GitHub signature (%G? ${sig:-empty}): a merge made anywhere but GitHub's merge button does not deploy itself." ;;
    esac
    subject=$(printf '%s\n' "$raw" | awk 'body { print; exit } /^$/ { body = 1 }')
    PR=$(printf '%s\n' "$subject" | sed -n 's/^Merge pull request #\([1-9][0-9]*\) from .*/\1/p')
    PR=${PR:-unnamed}

    HEAD_SHA=$(printf '%s\n' "$parents" | sed -n 2p)
    mtree=$(printf '%s\n' "$raw" | awk 'NR == 1 && $1 == "tree" { print $2 }')
    judge_mirror_out "the mirror cannot read head $HEAD_SHA" cat-file commit "$HEAD_SHA" \
        || refuse "the mirror cannot read head $HEAD_SHA, main's second parent."
    hraw=$JUDGE_OUT
    htree=$(printf '%s\n' "$hraw" | awk 'NR == 1 && $1 == "tree" { print $2 }')
    [[ -n $mtree && $mtree == "$htree" ]] \
        || refuse "the tree of main $MERGE_SHA is not the tree of its head $HEAD_SHA, so what would deploy is not what was gated: merge main into the branch, gate that head, merge again."

    # shellcheck disable=SC2086
    now=$($CLOCK)
    [[ $now =~ ^[0-9]+$ ]] || refuse "the clock read [$now], not a whole number of seconds, so the merge's age is unknown."
    DEADLINE=$(( ts + FRESH_S ))
    [ "$now" -le "$DEADLINE" ] \
        || refuse "main $MERGE_SHA was merged $(( (now - ts) / 60 )) min ago, past the $(( FRESH_S / 60 ))-min window an unattended deploy has: a person deploys it with $route."

    # shellcheck disable=SC2086
    deploy_git_or_refuse $GIT fetch origin || refuse "git fetch origin failed in $ROOT; nothing is judged on a stale remote."
    # shellcheck disable=SC2086
    deploy_git_or_refuse $GIT rev-parse --verify refs/remotes/origin/main || DEPLOY_GIT_OUT=''
    [ "$DEPLOY_GIT_OUT" = "$MERGE_SHA" ] \
        || refuse "MAIN MOVED: origin/main in $ROOT is ${DEPLOY_GIT_OUT:-unreadable}, not $MERGE_SHA, the mirror's main; the next tick judges the new tip."
    live=$(deploy_head_file) || refuse "$ROOT/.git/HEAD does not read as main at a full sha, so the live commit is unknown."
    [ "$live" = "$RECORD" ] \
        || refuse "LIVE TREE MOVED: $ROOT/.git/HEAD is $live but root's record is $RECORD ($RECORD_FILE). Main moved in the live tree without a deploy; find out why before anything deploys."
    judge_mirror merge-base --is-ancestor "$RECORD" "$MERGE_SHA" \
        || refuse "root's record $RECORD is not an ancestor of main $MERGE_SHA in the mirror, so this is not a fast-forward."
    # shellcheck disable=SC2086
    deploy_git_or_refuse $GIT cat-file -e "${MERGE_SHA}^{commit}" \
        || refuse "the live checkout cannot read main $MERGE_SHA after its fetch."
    say "JUDGED #$PR main $MERGE_SHA: GitHub's signed merge of head $HEAD_SHA, same tree, merged $(( (now - ts) / 60 )) min ago, a fast-forward from root's record $RECORD"
}

# The rows the head owes, read in root's mirror against root's record as a hand deploy reads them; never by hand.
# shellcheck disable=SC2034  # gated reads these locals
judge_rows() {
    local GIT="env -i PATH=/usr/bin:/bin HOME=$MIRROR_HOME GIT_NO_REPLACE_OBJECTS=1 $MIRROR_GIT -C $MIRROR"
    local GATE_SHA=$HEAD_SHA GATE_WHAT=head GATE_BASE=$RECORD
    local BY_HAND=0
    local GATE_ROUTE
    GATE_ROUTE="deploy-on-merge deploys a head only when every gate row it owes is green (scripts/ci.sh writes ci, scripts/e2e.sh writes e2e, both run on the head before the merge): gate the head that way, or a person deploys this one with $(judge_route)."
    gated
    GATED="$GATED; deployed by deploy-on-merge"
}
