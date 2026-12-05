# fleet-deploy-lib 2026-12-04 sha256:1452699577389f973bbe646cd600a1739ab9469b4f242a5037675b24a90084e8
# shellcheck shell=bash
# preflight prints what the box looked like and never refuses; refuse_if_dirty sits ahead of every
# command that moves the checkout. Both checks refuse a failing git status and a file the index hides from it.

preflight() {
    local load avail status
    load=$(cut -d' ' -f1-3 /proc/loadavg)
    avail=$(free -m | awk '/^Mem:/ { print $7 }')
    status=$($HEAVY --status 2>&1 | head -1)
    say "PRE-FLIGHT load $load available ${avail}MB heavy-work $status"
}

refuse_if_dirty() {
    local status rc=0
    deploy_git_plain "$ROOT/.git" || refuse "$(deploy_git_plain_refusal "$ROOT")."
    deploy_live_git deploy_git_or_refuse "$GIT" status --porcelain || rc=$?
    status=$DEPLOY_GIT_OUT
    [ "$rc" = 0 ] || refuse "git status exited $rc in $ROOT, so the checkout is not known to be clean; a deploy never fast-forwards over it."
    [ -z "$status" ] || refuse "the checkout is dirty; a deploy never fast-forwards over uncommitted work."
    deploy_refuse_if_index_hides_edits
}

# A skip-worktree (S) or assume-unchanged (lowercase) file is one git status never reads (card 753).
deploy_refuse_if_index_hides_edits() {
    local rc=0 kind=assume-unchanged flagged=$'\n([[:lower:]]|S) ([^\n]*)'
    deploy_live_git deploy_git_or_refuse "$GIT" ls-files -v || rc=$?
    [ "$rc" = 0 ] || refuse "git ls-files exited $rc in $ROOT, so no tracked file is known to be read by git status; a deploy never runs over it."
    [[ $'\n'$DEPLOY_GIT_OUT =~ $flagged ]] || return 0
    [ "${BASH_REMATCH[1]}" != S ] || kind=skip-worktree
    refuse "$ROOT marks ${BASH_REMATCH[2]} $kind, so git status never read it and a deploy never runs over it. Clear the flag (git update-index --no-$kind), then deploy."
}

# Tracked files only: an untracked file is the app's own. A status git could not give is no clean tree.
deploy_refuse_if_tracked_dirty() {
    local tracked rc=0
    deploy_git_plain "$ROOT/.git" || refuse "$(deploy_git_plain_refusal "$ROOT")."
    deploy_live_git deploy_git_or_refuse "$GIT" status --porcelain --untracked-files=no || rc=$?
    tracked=$DEPLOY_GIT_OUT
    [ "$rc" = 0 ] || refuse "git status exited $rc in $ROOT, so the tracked files are not known to be the merge and nothing runs over them."
    [ -z "$tracked" ] || {
        detail "$tracked"
        refuse "tracked files in $ROOT are modified, so the tree is not the merged commit and neither a fast-forward nor a build runs over it. Commit them or restore them, then deploy."
    }
    deploy_refuse_if_index_hides_edits
    say 'TREE tracked files clean'
}

# Before resolve and any live fetch: refuses filter.*, core.fsmonitor, a non-fleet hooks setting and hook files
# only; credential, askPass, uploadpack and protocol keys are not covered. decision: live-git-goes-through-one-seam
deploy_refuse_live_git_config() {
    deploy_git_plain "$ROOT/.git" || refuse "$(deploy_git_plain_refusal "$ROOT")."
    deploy_refuse_if_config_runs_code
    deploy_refuse_unless_fleet_hooks
    deploy_refuse_if_live_hooks
}

# Keys only, never a value (S2).
deploy_refuse_if_config_runs_code() {
    local rc=0
    deploy_live_git_config deploy_git_or_refuse "$GIT" --name-only --get-regexp '^(filter\.|core\.fsmonitor$)' || rc=$?
    [ "$rc" -le 1 ] || refuse "the filter and fsmonitor keys in the effective config of $ROOT could not be read (rc=$rc), so what the status would run is not known; nothing moved."
    [ -z "$DEPLOY_GIT_OUT" ] || refuse "the effective config of $ROOT sets ${DEPLOY_GIT_OUT//$'\n'/ }, a program the status or the fast-forward would run; nothing moved."
}

# The value read is never printed (S2).
deploy_refuse_unless_fleet_hooks() {
    local rc=0 hooks='' fleet=${DEPLOY_FLEET_HOOKS:-/usr/local/lib/fleet-githooks}
    deploy_live_git_config deploy_git_or_refuse "$GIT" --show-origin --get core.hooksPath || rc=$?
    [ "$rc" -le 1 ] || refuse "the effective hooks directory of $ROOT could not be read (rc=$rc), so which hooks a fetch would run is not known; nothing moved."
    [ "$rc" -ne 0 ] || hooks=${DEPLOY_GIT_OUT#*$'\t'}
    [ "$hooks" = "$fleet" ] || refuse "the effective hooks directory of $ROOT is unset or not the fleet hooks directory $fleet, so a fetch would run hooks that are not the fleet's; nothing moved."
}

# Any entry but a plain *.sample file is a hook, whatever the hooks setting names. decision: live-git-goes-through-one-seam
deploy_refuse_if_live_hooks() {
    local d="$ROOT/.git/hooks" e named=''
    [ ! -L "$d" ] || refuse "$d is a symlink, so the hooks git falls back to are not known; nothing moved."
    [ -e "$d" ] || return 0
    for e in "$d"/* "$d"/.[!.]* "$d"/..?*; do
        [ -e "$e" ] || [ -L "$e" ] || continue
        [[ ! -L $e && -f $e && $e == *.sample ]] || named="${named}${named:+, }$(printf '%q' "${e##*/}")"
    done
    [ -z "$named" ] || refuse "$d holds $named, which git runs as hooks the moment the hooks setting is not the fleet's; nothing moved. Remove them, then deploy."
}
