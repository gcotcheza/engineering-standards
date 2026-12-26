# fleet-deploy-lib 2026-12-26.1 sha256:3c424f4b526b0231cd2b4edbb5dd124413b4261c6ec54aa7bffa44a8a560ccbe
# shellcheck shell=bash
# A gate's --base <sha> stands only when its range holds all of origin/main..HEAD, or on a merged head all
# the main-line commit taking HEAD in brought. decision: one-base-vet-for-every-gate

_base_vet_refuse() {
    printf '%s\n' "$@" >&2
    return 2
}

# _base_vet_in <a> <b> <given> <git>…: 0 when a is an ancestor of b, 1 when not, any other merge-base exit refuses (2).
_base_vet_in() {
    local a=$1 b=$2 given=$3 rc=0
    shift 3
    "$@" merge-base --is-ancestor "$a" "$b" 2>/dev/null || rc=$?
    [ "$rc" -gt 1 ] || return "$rc"
    _base_vet_refuse "git could not say whether $a is in ${b#refs/remotes/} (merge-base exited $rc), so the base $given cannot be vetted."
}

# _base_vet <head> <given> <rev> <fetch hint> <ancestor hint> <git>…: base_vet's work, judged at <head>.
_base_vet() {
    local head=$1 given=$2 rev=$3 fetch_hint=$4 ancestor_hint=$5 base mainline landed floor c listed
    local in_head=0 in_main=0 merged=0 in_c in_floor=1
    shift 5
    base=$("$@" rev-parse --verify --quiet "${rev}^{commit}" 2>/dev/null) ||
        { _base_vet_refuse "the base $given is not a commit in this clone."; return; }
    _base_vet_in "$base" "$head" "$given" "$@" || in_head=$?
    [ "$in_head" -ne 1 ] || { _base_vet_refuse "the base $given is not an ancestor of $head, so $given..$head is not what this head is made of." ${ancestor_hint:+"$ancestor_hint"}; return; }
    [ "$in_head" -eq 0 ] || return 2
    "$@" rev-parse --verify --quiet refs/remotes/origin/main >/dev/null 2>&1 ||
        { _base_vet_refuse 'origin/main is not in this clone, so nothing here can say the base is behind it.' ${fetch_hint:+"$fetch_hint"}; return; }
    _base_vet_in "$base" refs/remotes/origin/main "$given" "$@" || in_main=$?
    [ "$in_main" -ne 1 ] || { _base_vet_refuse "the base $given is ahead of origin/main, so $given..$head leaves out commits this branch added."; return; }
    [ "$in_main" -eq 0 ] || return 2
    _base_vet_in "$head" refs/remotes/origin/main "$given" "$@" || merged=$?
    [ "$merged" -le 1 ] || return 2
    if [ "$merged" -eq 0 ]; then
        mainline=$("$@" rev-list --first-parent refs/remotes/origin/main 2>/dev/null) ||
            { listed=$?; _base_vet_refuse "git could not list origin/main's first parents (rev-list exited $listed), so no floor is known for the base $given."; return; }
        landed=''
        for c in $mainline; do
            in_c=0
            "$@" merge-base --is-ancestor "$head" "$c" 2>/dev/null || in_c=$?
            [ "$in_c" -ne 1 ] || break
            [ "$in_c" -eq 0 ] || { _base_vet_refuse "git could not say whether $head is in $c (merge-base exited $in_c), so no floor is known for the base $given."; return; }
            landed=$c
        done
        floor=$("$@" rev-parse --verify --quiet "${landed}^1" 2>/dev/null) || floor=''
        [ -z "$floor" ] || { in_floor=0; _base_vet_in "$base" "$floor" "$given" "$@" || in_floor=$?; }
        [ "$in_floor" -ne 1 ] || { _base_vet_refuse "the base $given is inside what $head merged into origin/main (at ${landed:0:12}), so $given..$head leaves some of it out: give ${floor:-its first parent}."; return; }
        [ "$in_floor" -eq 0 ] || return 2
    fi
    printf '%s\n' "$base"
}

# sha=$(base_vet [--head <sha>] <base> <fetch hint> <ancestor hint, or ''> <git>…) || exit 2: refusal on stderr.
base_vet() {
    local head=HEAD
    if [ "${1:-}" = --head ]; then
        head=${2:-}
        shift 2 || shift
    fi
    if [ "$#" -lt 4 ] || [ -z "${1:-}" ] || [ -z "$head" ]; then
        _base_vet_refuse 'base_vet: usage: base_vet [--head <sha>] <base> <fetch hint> <ancestor hint or empty> <git command>...'
        return
    fi
    _base_vet "$head" "$1" "$@"
}

# base_vet_armed <base> <vetted sha> <armed sha> <fetch hint> <ancestor hint, or ''> <git>… || exit 2: base_vet again, at the armed sha.
base_vet_armed() {
    local given=${1:-} base=${2:-} armed=${3:-}
    if [ "$#" -lt 6 ] || [ -z "$given" ] || [ -z "$base" ]; then
        _base_vet_refuse 'base_vet_armed: usage: base_vet_armed <base> <vetted sha> <armed sha> <fetch hint> <ancestor hint or empty> <git command>...'
        return
    fi
    shift 3
    [ -n "$armed" ] || { _base_vet_refuse "the gate armed no commit, so nothing says the base $given is in the head this run records."; return; }
    _base_vet "$armed" "$given" "$base" "$@" >/dev/null || return 2
}

# history_whole <git>… || exit 2: refuses a clone that can leave commits out of origin/main..HEAD. decision: one-whole-history-check
history_whole() {
    local var shallow replaced common shadows named
    [ "$#" -gt 0 ] || { _base_vet_refuse 'history_whole: usage: history_whole <git command>...'; return; }
    for var in GIT_GRAFT_FILE GIT_REPLACE_REF_BASE GIT_SHALLOW_FILE; do
        [ -z "${!var+set}" ] || { _base_vet_refuse "$var is set, so git can be told to leave commits out."; return; }
    done
    shallow=$("$@" rev-parse --is-shallow-repository 2>/dev/null) || shallow=unknown
    [ "$shallow" = false ] || { _base_vet_refuse 'this clone is shallow, or git could not say it is not, so commits can be missing from it.'; return; }
    replaced=$("$@" for-each-ref --format='%(refname)' refs/replace/ 2>/dev/null) || replaced='(git could not list them)'
    [ -z "$replaced" ] || { _base_vet_refuse "replacement refs can hide commits here: ${replaced//$'\n'/ }"; return; }
    common=$("$@" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || common=''
    [ -x "$common" ] || { _base_vet_refuse 'the common git dir cannot be searched from here, so nothing says it holds no grafts file.'; return; }
    [ ! -e "$common/info" ] || [ -x "$common/info" ] || { _base_vet_refuse 'info in the common git dir cannot be searched, so nothing says it holds no grafts file.'; return; }
    [ ! -e "$common/info/grafts" ] || { _base_vet_refuse 'info/grafts exists in the common git dir, so commits can be hidden here.'; return; }
    "$@" rev-parse --verify --quiet 'refs/remotes/origin/main^{commit}' >/dev/null 2>&1 || { _base_vet_refuse 'refs/remotes/origin/main does not resolve, so there is no range to scan.'; return; }
    shadows=$("$@" for-each-ref --format='%(refname)' refs/heads/origin/main refs/tags/origin/main refs/origin/main 2>/dev/null) || shadows='(git could not list them)'
    [ -z "$shadows" ] || { _base_vet_refuse "these refs hide refs/remotes/origin/main behind its short name: ${shadows//$'\n'/ }"; return; }
    named=$("$@" rev-parse --symbolic-full-name origin/main 2>/dev/null) || named=''
    [ "$named" = refs/remotes/origin/main ] || { _base_vet_refuse 'origin/main does not name refs/remotes/origin/main alone here; look for a file origin/main in the git dir, or a remote ref that is a symbolic ref.'; return; }
}
