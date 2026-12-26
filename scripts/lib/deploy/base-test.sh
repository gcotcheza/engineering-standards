#!/usr/bin/env bash
# Guards base.sh against fixture repos and a git that fails on cue. test.sh runs it; red proofs run
# DEPLOY_LIB_DIR=<copy> TMPDIR=<dir under /srv/worker-scratch> base-test.sh. Fixture commits run the fleet hook (S1).
# shellcheck disable=SC2016
set -uo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${DEPLOY_LIB_DIR:-${SCRIPT_DIR}}"
fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 — no [$3] in:"$'\n'"$2" ;; esac; }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }
WORK="$(mktemp -d -p "${TMPDIR:-/srv/worker-scratch}" base-test.XXXXXXXX)" || { printf 'cannot make a work directory\n' >&2; exit 1; }
trap 'rm -rf "${WORK}"' EXIT
R="${WORK}/repo"
FETCH='  git fetch origin — this gate never moves its own comparison point.'
HINT='  Name the commit this head was built on, or leave the base out and let origin/main answer.'

g() { git -C "$R" -c user.name=t -c user.email=t@example.invalid "$@"; }
commit() { printf '%s\n' "$1" >"$R/$1.txt" && g add "$1.txt" && g commit -q -m "$1" && g rev-parse HEAD; }
# main: m0 m1 M(m1, f2) m3; f1 f2 merged by M; x1 off m0, never merged; g1 off m3, not merged yet.
git init -q -b main "$R" || exit 1
M0=$(commit m0) M1=$(commit m1) || exit 1
g switch -q -c feat "$M0" && g merge -q --ff-only "$M1" || exit 1
F1=$(commit f1) F2=$(commit f2) || exit 1
g switch -q main && g merge -q --no-ff -m M feat || exit 1
MM=$(g rev-parse HEAD) M3=$(commit m3) || exit 1
g switch -q -c side "$M0" && X1=$(commit x1) || exit 1
g switch -q -c next "$M3" && G1=$(commit g1) || exit 1
g switch -q -c feat3 "$F2" && F3=$(commit f3) || exit 1
g update-ref refs/remotes/origin/main "$M3" || exit 1
[ -n "$M0$M1$F1$F2$F3$MM$M3$X1$G1" ] || exit 1

# A git that exits 128 on merge-base --is-ancestor when its two arguments are FAIL_A and FAIL_B, and on
# rev-list after its first line when FAIL_LIST is set, and after its whole answer when its words hold FAIL_CALL.
FAKE="${WORK}/fake-git"
printf '%s\n' '#!/bin/bash' 'd=$2; shift 2' \
    'if [ "$1" = rev-list ] && [ -n "${FAIL_LIST}" ]; then git -C "$d" "$@" | head -1; exit 128; fi' \
    'if [ "$1 $2" = "merge-base --is-ancestor" ] && [ "$3" = "${FAIL_A}" ] && [ "$4" = "${FAIL_B}" ]; then exit 128; fi' \
    'if [ -n "${FAIL_CALL}" ]; then case "$*" in *"${FAIL_CALL}"*) git -C "$d" "$@"; exit 128 ;; esac; fi' \
    'exec git -C "$d" "$@"' >"$FAKE"

# vet <head> <base> <ancestor hint> [fail a] [fail b]: OUT is stdout, ERR stderr, RC the exit.
vet() {
    g -c advice.detachedHead=false checkout -q "$1" || exit 1
    OUT=$(cd "$R" && FAIL_A=${4:-} FAIL_B=${5:-} FAIL_LIST=${FAIL_LIST:-} bash -c '. "$1"; base_vet "$2" "$3" "$4" bash "$5" -C "$6"' \
        _ "${LIB_DIR}/base.sh" "$2" "$FETCH" "$3" "$FAKE" "$R" 2>"${WORK}/err")
    RC=$?
    ERR=$(cat "${WORK}/err")
}
armed() {
    OUT=$(FAIL_A=${4:-} FAIL_B=${5:-} bash -c '. "$1"; base_vet_armed "$2" "$3" "$4" "$5" "" bash "$6" -C "$7"' \
        _ "${LIB_DIR}/base.sh" "$1" "$2" "$3" "$FETCH" "$FAKE" "$R" 2>"${WORK}/err")
    RC=$?
    ERR=$(cat "${WORK}/err")
}

vet "$G1" "$M3" ''
equals 'happy: a base at origin/main under an unmerged head prints its sha' "$RC:$OUT:$ERR" "0:$M3:"
vet "$G1" "${M3:0:9}" ''
equals 'happy: a short base resolves to the full sha' "$RC:$OUT" "0:$M3"
OUT=$(R_DIR=$R bash -c '. "$1"; gitfn() { git -C "$R_DIR" "$@"; }; base_vet "$2" "" "" gitfn' _ "${LIB_DIR}/base.sh" "$M3" 2>&1)
equals 'happy: the git can be a function name' "$OUT" "$M3"

vet "$G1" nosuchref ''
equals 'not a commit: refused with 2 and nothing on stdout' "$RC:$OUT" '2:'
equals 'not a commit: the sentence' "$ERR" 'the base nosuchref is not a commit in this clone.'

vet "$G1" "$X1" ''
equals 'not an ancestor: refused with 2' "$RC:$OUT" '2:'
equals 'not an ancestor: the sentence, and no hint line when none is given' "$ERR" "the base $X1 is not an ancestor of HEAD, so $X1..HEAD is not what this head is made of."
vet "$G1" "$X1" "$HINT"
equals 'not an ancestor: the caller'\''s hint is the second line' "$ERR" "the base $X1 is not an ancestor of HEAD, so $X1..HEAD is not what this head is made of."$'\n'"$HINT"

vet "$G1" "$G1" ''
equals 'ahead of origin/main: refused with 2' "$RC:$OUT" '2:'
equals 'ahead of origin/main: the sentence' "$ERR" "the base $G1 is ahead of origin/main, so $G1..HEAD leaves out commits this branch added."

g update-ref -d refs/remotes/origin/main || exit 1
vet "$G1" "$M3" ''
equals 'no origin/main: refused with 2' "$RC:$OUT" '2:'
equals 'no origin/main: the sentence and the caller'\''s fetch hint' "$ERR" 'origin/main is not in this clone, so nothing here can say the base is behind it.'$'\n'"$FETCH"
g update-ref refs/remotes/origin/main "$M3" || exit 1

vet "$F2" "$M1" ''
equals 'merged head: a base at the floor (the first parent of the merge) is accepted' "$RC:$OUT:$ERR" "0:$M1:"
vet "$F2" "$M0" ''
equals 'merged head: a base below the floor is accepted' "$RC:$OUT" "0:$M0"
vet "$F2" "$F1" ''
equals 'merged head: a base inside the merge is refused with 2' "$RC:$OUT" '2:'
equals 'merged head: the inside sentence names the merge and the floor' "$ERR" "the base $F1 is inside what HEAD merged into origin/main (at ${MM:0:12}), so $F1..HEAD leaves some of it out: give $M1."

vet "$M0" "$M0" ''
equals 'merged head: a head that landed as the root commit has no floor, so its base is refused' "$RC:$OUT" '2:'
equals 'merged head: the no-floor sentence asks for its first parent' "$ERR" "the base $M0 is inside what HEAD merged into origin/main (at ${M0:0:12}), so $M0..HEAD leaves some of it out: give its first parent."

vet "$F3" "$F1" ''
equals 'unmerged child of a merged head: a base inside that merge is accepted at the child' "$RC:$OUT" "0:$F1"
FAIL_LIST=1 vet "$F2" "$F1" ''
equals 'floor list: rev-list failing after a truncated list refuses with 2' "$RC:$OUT" '2:'
equals 'floor list: the sentence names the exit' "$ERR" "git could not list origin/main's first parents (rev-list exited 128), so no floor is known for the base $F1."
g -c advice.detachedHead=false checkout -q "$G1" || exit 1
OUT=$(cd "$R" && bash -c '. "$1"; base_vet --head "$2" "$3" "" "" git' _ "${LIB_DIR}/base.sh" "$F2" "$F1" 2>&1)
RC=$?
equals 'head: --head judges the named commit, not the checked-out HEAD' "$RC:$OUT" "2:the base $F1 is inside what $F2 merged into origin/main (at ${MM:0:12}), so $F1..$F2 leaves some of it out: give $M1."
OUT=$(bash -c '. "$1"; base_vet --head "" x "" "" git' _ "${LIB_DIR}/base.sh" 2>&1)
RC=$?
equals 'head usage: an empty --head is refused with 2' "$RC" 2
contains 'head usage: and names the call' "$OUT" 'base_vet: usage:'
OUT=$(cd "$R" && bash -ec '. "$1"; base_vet "$2" "" "" git; echo after' _ "${LIB_DIR}/base.sh" "$X1" 2>&1)
RC=$?
equals 'errexit: a bare base_vet under set -e exits 2 with its sentence' "$RC:$OUT" "2:the base $X1 is not an ancestor of HEAD, so $X1..HEAD is not what this head is made of."

vet "$F2" "$F1" '' HEAD "$MM"
equals 'floor loop: merge-base exiting 128 refuses (fail closed), not a break that floors too late' "$RC:$OUT" '2:'
equals 'floor loop: the sentence names the commit and the exit' "$ERR" "git could not say whether HEAD is in $MM (merge-base exited 128), so no floor is known for the base $F1."
vet "$G1" "$M3" '' "$M3" HEAD
equals 'base in HEAD: merge-base exiting 128 refuses with 2' "$RC:$OUT" '2:'
equals 'base in HEAD: the sentence names the exit' "$ERR" "git could not say whether $M3 is in HEAD (merge-base exited 128), so the base $M3 cannot be vetted."
vet "$G1" "$M3" '' "$M3" refs/remotes/origin/main
equals 'base in origin/main: merge-base exiting 128 refuses with 2' "$RC:$OUT" '2:'
contains 'base in origin/main: the sentence names the exit' "$ERR" "is in origin/main (merge-base exited 128)"
vet "$G1" "$M3" '' HEAD refs/remotes/origin/main
equals 'head in origin/main: merge-base exiting 128 refuses with 2' "$RC:$OUT" '2:'
contains 'head in origin/main: the sentence names the exit' "$ERR" 'git could not say whether HEAD is in origin/main (merge-base exited 128)'
vet "$F2" "$M0" '' "$M0" "$M1"
equals 'base in the floor: merge-base exiting 128 refuses with 2' "$RC:$OUT" '2:'
contains 'base in the floor: the sentence names the exit' "$ERR" "git could not say whether $M0 is in $M1 (merge-base exited 128)"

OUT=$(bash -c '. "$1"; base_vet "" "" "" git' _ "${LIB_DIR}/base.sh" 2>&1)
RC=$?
equals 'usage: an empty base is refused with 2' "$RC" 2
contains 'usage: and names the call' "$OUT" 'base_vet: usage:'

armed "$M3" "$M3" "$G1"
equals 'armed: a recorded head that holds the base passes silently' "$RC:$OUT:$ERR" '0::'
armed "$M3" "$M3" "$X1"
equals 'armed: a recorded head without the base is refused with 2' "$RC" 2
equals 'armed: the sentence names the armed commit' "$ERR" "the base $M3 is not an ancestor of $X1, so $M3..$X1 is not what this head is made of."
armed "$F1" "$F1" "$F2"
equals 'armed: a base vetted under an unmerged head is vetted in full again at the merged armed head' "$RC" 2
equals 'armed: the inside sentence names the armed commit' "$ERR" "the base $F1 is inside what $F2 merged into origin/main (at ${MM:0:12}), so $F1..$F2 leaves some of it out: give $M1."
OUT=$(bash -ec '. "$1"; base_vet_armed "$2" "$2" "$3" "" "" git -C "$4"; echo after' _ "${LIB_DIR}/base.sh" "$M3" "$X1" "$R" 2>&1)
RC=$?
equals 'errexit: a bare base_vet_armed under set -e exits 2 with its sentence, not 1 in silence' "$RC:$OUT" "2:the base $M3 is not an ancestor of $X1, so $M3..$X1 is not what this head is made of."
armed "$M3" "$M3" ''
equals 'armed: no armed commit is refused with 2' "$RC" 2
equals 'armed: the no-commit sentence' "$ERR" "the gate armed no commit, so nothing says the base $M3 is in the head this run records."
armed "$M3" "$M3" "$G1" "$M3" "$G1"
equals 'armed: merge-base exiting 128 refuses with 2' "$RC" 2
contains 'armed: the sentence names the exit' "$ERR" "git could not say whether $M3 is in $G1 (merge-base exited 128)"
armed "$M3" '' "$G1"
equals 'armed usage: no vetted sha is refused with 2' "$RC" 2
equals 'armed usage: and names the call' "$ERR" 'base_vet_armed: usage: base_vet_armed <base> <vetted sha> <armed sha> <fetch hint> <ancestor hint or empty> <git command>...'

# A tag named origin/main wins the short name; base_vet must read the remote ref all the same (card 1993).
g tag origin/main "$G1" || exit 1
vet "$G1" "$G1" ''
equals 'shadowed origin/main: a base ahead of the remote ref is still refused' "$RC:$OUT:$ERR" "2::the base $G1 is ahead of origin/main, so $G1..HEAD leaves out commits this branch added."
g tag -f origin/main "$M0" >/dev/null || exit 1
vet "$F2" "$F1" ''
equals 'shadowed origin/main: a merged head is still judged at the merge the remote ref took it in by' "$RC:$OUT:$ERR" "2::the base $F1 is inside what HEAD merged into origin/main (at ${MM:0:12}), so $F1..HEAD leaves some of it out: give $M1."
g tag -f origin/main "$M3" >/dev/null && g update-ref -d refs/remotes/origin/main || exit 1
vet "$G1" "$M3" ''
equals 'shadowed origin/main: a tag does not stand in for a missing remote ref' "$RC:$OUT:$ERR" '2::origin/main is not in this clone, so nothing here can say the base is behind it.'$'\n'"$FETCH"
g update-ref refs/remotes/origin/main "$M3" && g tag -d origin/main >/dev/null || exit 1

# whole <repo> [VAR=value]…: history_whole over <repo> through the fake git; OUT holds stdout and stderr, RC the exit.
whole() {
    local repo=$1
    shift
    OUT=$(env "$@" bash -c '. "$1"; history_whole bash "$2" -C "$3"' _ "${LIB_DIR}/base.sh" "$FAKE" "$repo" 2>&1)
    RC=$?
}
C="${WORK}/clone"
git clone -q "file://$R" "$C" && git -C "$C" worktree add -q --detach "${WORK}/linked" origin/main || exit 1
SHARED="$C/.git"

whole "$C"
equals 'history: a full clone is whole, and says nothing' "$RC:$OUT" '0:'
whole "${WORK}/linked"
equals 'history: a linked worktree of it is whole' "$RC:$OUT" '0:'
g -c advice.detachedHead=false checkout -q "$F2" || exit 1
whole "$R"
equals 'history: a merged head is whole' "$RC:$OUT" '0:'
OUT=$(cd "$C" && bash -ec '. "$1"; history_whole git; echo after' _ "${LIB_DIR}/base.sh" 2>&1)
equals 'history: a gate under set -e goes on after a whole history' "$OUT" 'after'
OUT=$(bash -c '. "$1"; history_whole' _ "${LIB_DIR}/base.sh" 2>&1)
RC=$?
equals 'history usage: no git command is refused with 2' "$RC:$OUT" '2:history_whole: usage: history_whole <git command>...'

for var in GIT_GRAFT_FILE GIT_REPLACE_REF_BASE GIT_SHALLOW_FILE; do
    whole "$C" "$var="
    equals "history: $var in the environment is refused, even empty" "$RC:$OUT" "2:$var is set, so git can be told to leave commits out."
done

SHALLOW='2:this clone is shallow, or git could not say it is not, so commits can be missing from it.'
git clone -q --depth 1 --branch main "file://$R" "${WORK}/shallow" || exit 1
whole "${WORK}/shallow"
equals 'history: a shallow clone is refused' "$RC:$OUT" "$SHALLOW"
whole "$C" FAIL_CALL=--is-shallow-repository
equals 'history: a failed shallow question is refused, whatever it printed' "$RC:$OUT" "$SHALLOW"
OUT=$(cd "${WORK}/shallow" && bash -ec '. "$1"; history_whole git; echo after' _ "${LIB_DIR}/base.sh" 2>&1)
RC=$?
equals 'history: under set -e a refusal exits 2 with its sentence' "$RC:$OUT" "$SHALLOW"

git -C "$C" update-ref "refs/replace/$M3" "$M0" || exit 1
whole "${WORK}/linked"
equals 'history: a replacement ref is refused by name, from a linked worktree too' "$RC:$OUT" "2:replacement refs can hide commits here: refs/replace/$M3"
git -C "$C" update-ref -d "refs/replace/$M3" || exit 1
whole "$C" FAIL_CALL=refs/replace/
equals 'history: replacement refs git cannot list are refused' "$RC:$OUT" '2:replacement refs can hide commits here: (git could not list them)'

mkdir -p "$SHARED/info" && printf '%s\n' "$M3" >"$SHARED/info/grafts" || exit 1
whole "${WORK}/linked"
equals 'history: a grafts file in the common git dir is refused from a linked worktree' "$RC:$OUT" '2:info/grafts exists in the common git dir, so commits can be hidden here.'
rm -rf -- "${SHARED:?}/info" && : >"$SHARED/info" || exit 1
whole "$C"
equals 'history: an info that cannot be searched is refused' "$RC:$OUT" '2:info in the common git dir cannot be searched, so nothing says it holds no grafts file.'
rm -f -- "${SHARED:?}/info" || exit 1
whole "$C"
equals 'history: no info dir at all is whole' "$RC:$OUT" '0:'
NO_COMMON='2:the common git dir cannot be searched from here, so nothing says it holds no grafts file.'
whole "$C" FAIL_CALL=--git-common-dir
equals 'history: a common git dir git fails to name is refused' "$RC:$OUT" "$NO_COMMON"
OUT=$(R_DIR=$C bash -c '. "$1"; gitfn() { case "$*" in *--git-common-dir*) echo /nonexistent/git-dir ;; *) git -C "$R_DIR" "$@" ;; esac; }; history_whole gitfn' _ "${LIB_DIR}/base.sh" 2>&1)
RC=$?
equals 'history: a common git dir this shell cannot see is refused' "$RC:$OUT" "$NO_COMMON"

for ref in refs/heads/origin/main refs/tags/origin/main refs/origin/main; do
    git -C "$C" update-ref "$ref" "$M0" || exit 1
    whole "$C"
    equals "history: $ref shadowing the remote ref is refused by name" "$RC:$OUT" "2:these refs hide refs/remotes/origin/main behind its short name: $ref"
    git -C "$C" update-ref -d "$ref" || exit 1
done
whole "$C" FAIL_CALL=refs/tags/origin/main
equals 'history: shadowing refs git cannot list are refused' "$RC:$OUT" '2:these refs hide refs/remotes/origin/main behind its short name: (git could not list them)'
NOT_ALONE='2:origin/main does not name refs/remotes/origin/main alone here; look for a file origin/main in the git dir, or a remote ref that is a symbolic ref.'
mkdir -p "$SHARED/origin" && printf '%s\n' "$M0" >"$SHARED/origin/main" || exit 1
whole "$C"
equals 'history: a plain file origin/main in the git dir is refused' "$RC:$OUT" "$NOT_ALONE"
rm -f -- "${SHARED:?}/origin/main" || exit 1
whole "$C" FAIL_CALL=--symbolic-full-name
equals 'history: a failed short-name question is refused, whatever it printed' "$RC:$OUT" "$NOT_ALONE"

git -C "$C" update-ref refs/remotes/origin/main "$M3^{tree}" || exit 1
whole "$C"
equals 'history: a remote main ref that names no commit is refused' "$RC:$OUT" '2:refs/remotes/origin/main does not resolve, so there is no range to scan.'
git -C "$C" update-ref -d refs/remotes/origin/main || exit 1
whole "$C"
equals 'history: a missing refs/remotes/origin/main is refused' "$RC:$OUT" '2:refs/remotes/origin/main does not resolve, so there is no range to scan.'

if [ "$fails" -eq 0 ]; then
    printf 'base-test: all checks passed\n'
    exit 0
fi
printf 'base-test: %s check(s) failed\n' "$fails" >&2
exit 1
