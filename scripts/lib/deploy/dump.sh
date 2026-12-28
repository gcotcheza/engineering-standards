# fleet-deploy-lib 2026-12-27 sha256:4a494a78a4888d5eed828bfece46bb0531650230cfd59fe3a03149c6b9d51de4
# shellcheck shell=bash
# Dumps an app's database before a deploy lands new code. decision: dump-before-the-code-lands
# A deploy job that is its own bash carries all of it: put the output of deploy_dump_carry in the job's text.

deploy_dump_carry() {
    declare -f deploy_git_bounded deploy_dump_skippable deploy_dump deploy_dump_refuse deploy_dump_settings_ok \
        deploy_dump_dir_ready deploy_dump_clear deploy_dump_names deploy_dump_space deploy_dump_exec \
        deploy_dump_failed deploy_dump_pg deploy_dump_mysql deploy_dump_publish deploy_dump_prune deploy_dump_carry
}

# deploy_dump_skippable "<git words>" <before> <merge> "<paths>" <status command…> || deploy_dump … || exit 1
# It is 0 only when a skip is proved, 1 for every doubt. The paths include every compose file production starts from; the status command is external, not a shell function.
deploy_dump_skippable() {
    # shellcheck disable=SC2034 # n and on are deploy_git_bounded's: assigning to a readonly one drops the caller's whole line
    local IFS=$' \t\n' before=${2-} merge=${3-} git=() paths=() path n o e wo we rc DEPLOY_GIT_OUT DEPLOY_GIT_ERR DEPLOY_GIT_STDERR || { printf 'database dump needed: a variable name this check uses is readonly in the caller\n'; return 1; }
    read -r -d '' -a git <<<"${1-}" || :
    read -r -d '' -a paths <<<"${4-}" || :
    [[ -n $before && -n $merge ]] || { printf 'database dump needed: the live commit or the merge commit is not known\n'; return 1; }
    [ "${#paths[@]}" -gt 0 ] || { printf 'database dump needed: no migration paths were named\n'; return 1; }
    [[ " ${paths[*]} " =~ [[:space:]/](docker-)?compose([.-][^[:space:]/]*)?\.ya?ml[[:space:]] ]] || { printf 'database dump needed: no compose file was named, so a changed database image would not be seen\n'; return 1; }
    [ "$#" -gt 4 ] || { printf 'database dump needed: no migration status command was given\n'; return 1; }
    deploy_git_bounded "${git[@]}" diff --no-ext-diff --no-renames --name-only "$before" "$merge" -- "${paths[@]}" || { printf 'database dump needed: git could not say what the merge changes (%s)\n' "${DEPLOY_GIT_ERR:-git diff failed}"; return 1; }
    [ -z "$DEPLOY_GIT_OUT" ] || { printf 'database dump needed: the merge changes %s\n' "${DEPLOY_GIT_OUT//$'\n'/ }"; return 1; }
    for path in "${paths[@]}"; do
        deploy_git_bounded "${git[@]}" ls-tree --name-only "$merge" -- "$path" || { printf 'database dump needed: git could not say whether %s exists (%s)\n' "$path" "${DEPLOY_GIT_ERR:-git ls-tree failed}"; return 1; }
        [ -n "$DEPLOY_GIT_OUT" ] || { printf 'database dump needed: the merge commit has no path %s\n' "$path"; return 1; }
    done
    /usr/bin/timeout -k 5 60 "${@:5}" </dev/null >/dev/null 2>&1 || { printf 'database dump needed: the migration status command did not say everything has run\n'; return 1; }
    printf 'database dump skipped: the merge changes none of [%s] and no migration is pending\n' "${paths[*]}"
}

# deploy_dump <pg|mysql> <dir> <label> <keep> <min free KiB> <timeout seconds> <exec words, ending in the service…>
# Every app: /var/backups/db-predeploy/<app>, keep 3, timeout 300, as root. The exec is `exec -T` or `exec -i`, never -t.
deploy_dump() (
    umask 077
    export LC_ALL=C || deploy_dump_refuse 'LC_ALL is readonly in the caller' || return 1
    [ "$#" -ge 7 ] || deploy_dump_refuse 'it needs an engine, a directory, a label, keep, min free KiB, a timeout and the exec words' || return 1
    # The names from number on belong to the functions below, so one guard covers every `local` they have.
    local engine=$1 dir=$2 label=$3 keep=$4 min_free=$5 limit=$6 partial errors stamp suffix name number file names free need size twice setup tool started codes last final || deploy_dump_refuse 'a variable name it uses is readonly in the caller' || return 1
    shift 6
    partial=$dir/.deploy-dump.partial errors=$dir/.deploy-dump.errors
    deploy_dump_settings_ok "$engine" "$label" "$keep" "$min_free" "$limit" || return 1
    deploy_dump_dir_ready "$dir" || return 1
    deploy_dump_clear "$partial" "$errors" || return 1
    trap 'rm -f -- "$partial" "$errors"' EXIT
    deploy_dump_space "$dir" "$min_free" || return 1
    stamp=$(date -u +%Y%m%dT%H%M%SZ) || deploy_dump_refuse 'the clock could not be read' || return 1
    case $engine in
        pg) suffix=dump; deploy_dump_pg "$partial" "$errors" "$limit" "$@" || return 1 ;;
        mysql) suffix=sql.gz; deploy_dump_mysql "$partial" "$errors" "$limit" "$@" || return 1 ;;
    esac
    name=$stamp-$label-before-migrate.$suffix
    deploy_dump_publish "$partial" "$dir/$name" || return 1
    printf 'database dump %s %s bytes\n' "$dir/$name" "$(stat -c %s -- "$dir/$name")"
    deploy_dump_prune "$dir" "$keep" "$name"
    return 0
)

deploy_dump_refuse() { printf 'REFUSED: deploy_dump: %s\n' "$*" >&2; return 1; }

deploy_dump_settings_ok() {
    local engine=$1 label=$2 number
    [[ $engine == pg || $engine == mysql ]] || deploy_dump_refuse "unknown engine $(printf %q "$engine"): it is pg or mysql" || return 1
    [[ $label =~ ^[A-Za-z0-9._-]+$ ]] || deploy_dump_refuse "the label $(printf %q "$label") has something other than letters, digits, . _ or -" || return 1
    for number in "$3" "$4" "$5"; do
        [[ $number =~ ^[1-9][0-9]{0,8}$ ]] || deploy_dump_refuse "keep, min free KiB and the timeout are whole numbers above 0, not $(printf %q "$number")" || return 1
    done
}

# deploy_dump's umask 077 is what leaves a parent made here at 0700; -m reaches only the last directory.
# Not `install -d`: GNU's makes a missing parent 0755 whatever the umask.
deploy_dump_dir_ready() {
    local dir=$1
    [[ $dir == /* ]] || deploy_dump_refuse "$(printf %q "$dir") is not an absolute directory" || return 1
    [ "$(realpath -m -- "$dir")" = "$dir" ] || deploy_dump_refuse "$(printf %q "$dir") is not a plain path: it goes through a link, a dot part or a spare slash" || return 1
    [ -e "$dir" ] || mkdir -p -m 700 -- "$dir" || deploy_dump_refuse "$dir could not be made" || return 1
    [ -d "$dir" ] || deploy_dump_refuse "$dir is not a directory" || return 1
    [ "$(stat -c '%u %a' -- "$dir")" = "$(id -u) 700" ] || deploy_dump_refuse "$dir is not owned by uid $(id -u) with mode 0700, and it is left as it is" || return 1
}

deploy_dump_clear() {
    local file
    for file in "$@"; do
        [ ! -L "$file" ] || deploy_dump_refuse "$file is a symlink, so nothing is written there" || return 1
        rm -f -- "$file" || deploy_dump_refuse "a leftover $file could not be removed" || return 1
    done
}

# This function's own dumps, newest first; links, directories and every other name are not listed.
deploy_dump_names() {
    local names
    names=$(cd -- "$1" && find . -maxdepth 1 -regextype posix-extended -type f \
        -regex '\./[0-9]{8}T[0-9]{6}Z-[A-Za-z0-9._-]+-before-migrate\.(dump|sql\.gz)' -printf '%f\n') || return 1
    sort -r <<<"$names"
}

deploy_dump_space() {
    local dir=$1 need=$2 free names size twice
    free=$(df -k --output=avail -- "$dir") || free=''
    free=${free##*$'\n'} free=${free// /}
    [[ $free =~ ^[0-9]{1,15}$ ]] || deploy_dump_refuse "the free space in $dir could not be read" || return 1
    names=$(deploy_dump_names "$dir") || deploy_dump_refuse "the older dumps in $dir could not be listed" || return 1
    if [ -n "$names" ]; then
        size=$(stat -c %s -- "$dir/${names%%$'\n'*}") || deploy_dump_refuse "the newest dump in $dir could not be measured" || return 1
        twice=$(((size * 2 + 1023) / 1024))
        [ "$need" -ge "$twice" ] || need=$twice
    fi
    [ "$free" -ge "$need" ] || deploy_dump_refuse "$dir has $free KiB free and a dump needs $need KiB" || return 1
}

# The inner timeout ends the tool and its locks; the outer one, 10s later, ends a docker client that hangs.
deploy_dump_exec() {
    local limit=$1 setup=$2 tool=$3
    shift 3
    /usr/bin/timeout -k 5 "$((limit + 10))" "$@" sh -c "${setup}exec timeout -k 5 $limit $tool"
}

# deploy_dump_failed <what> <exit> <started> <limit> <errors file>
deploy_dump_failed() {
    if [ "$((SECONDS - $3))" -ge "$4" ]; then
        deploy_dump_refuse "$1 timed out: it was not done in ${4}s"
    else
        deploy_dump_refuse "$1 failed (exit $2)"
    fi
    tail -n 5 -- "$5" 2>/dev/null | cut -c 1-300 | sed 's/^/    /' >&2
    return 1
}

# shellcheck disable=SC2016 # the container's shell expands its own variables, so no value is on the host
deploy_dump_pg() {
    local partial=$1 errors=$2 limit=$3 started=$SECONDS
    shift 3
    deploy_dump_exec "$limit" '' 'pg_dump -Fc --no-password -U "${POSTGRES_USER:?}" -d "${POSTGRES_DB:?}"' "$@" \
        </dev/null >|"$partial" 2>|"$errors" || deploy_dump_failed pg_dump "$?" "$started" "$limit" "$errors" || return 1
    [ -s "$partial" ] || deploy_dump_refuse 'pg_dump wrote an empty dump' || return 1
    started=$SECONDS
    # `pg_restore -l` reads only the table of contents; this reads every row back.
    deploy_dump_exec "$limit" '' 'pg_restore -f /dev/null' "$@" \
        <"$partial" >/dev/null 2>|"$errors" || deploy_dump_failed 'reading the dump back with pg_restore' "$?" "$started" "$limit" "$errors" || return 1
}

# shellcheck disable=SC2016 # as deploy_dump_pg
deploy_dump_mysql() {
    local partial=$1 errors=$2 limit=$3 started=$SECONDS codes last
    shift 3
    deploy_dump_exec "$limit" 'export MYSQL_PWD="${MYSQL_PASSWORD:?}"; ' \
        'mysqldump -u"${MYSQL_USER:?}" --single-transaction --quick --no-tablespaces --routines --events "${MYSQL_DATABASE:?}"' "$@" \
        </dev/null 2>|"$errors" | gzip -c >|"$partial"
    codes=("${PIPESTATUS[@]}")
    [ "${codes[0]}" = 0 ] || deploy_dump_failed mysqldump "${codes[0]}" "$started" "$limit" "$errors" || return 1
    [ "${codes[1]}" = 0 ] || deploy_dump_refuse "gzip could not write the dump (exit ${codes[1]})" || return 1
    gzip -t -- "$partial" 2>/dev/null || deploy_dump_refuse 'the dump is not a whole gzip file' || return 1
    last=$(gzip -dc -- "$partial" | tail -n 1)
    [ -n "$last" ] || deploy_dump_refuse 'mysqldump wrote an empty dump' || return 1
    [[ $last != *$'\r' ]] || deploy_dump_refuse 'the dump went through a terminal, which changed its line ends: use exec -T or exec -i, never -t' || return 1
    [[ $last == '-- Dump completed'* ]] || deploy_dump_refuse 'the dump does not end in -- Dump completed, so it is cut short' || return 1
}

deploy_dump_publish() {
    local partial=$1 final=$2
    [[ ! -e $final && ! -L $final ]] || deploy_dump_refuse "$final already exists" || return 1
    mv -T -- "$partial" "$final" || deploy_dump_refuse "the dump could not be moved to $final" || return 1
}

# The new dump is never a candidate, even when a clock step makes an older one sort above it.
deploy_dump_prune() {
    local dir=$1 keep=$2 new=$3 names old=() name || { printf 'NOTE: a variable name the prune uses is readonly in the caller, so no older dump was pruned\n'; return 0; }
    names=$(deploy_dump_names "$dir") || { printf 'NOTE: the older dumps in %s could not be listed, so none was pruned\n' "$dir"; return 0; }
    mapfile -t old < <(grep -vxF -- "$new" <<<"$names" | tail -n "+$keep")
    [ "${#old[@]}" -gt 0 ] || return 0
    printf 'pruning %s older dump(s) from %s, keeping %s:\n' "${#old[@]}" "$dir" "$keep"
    printf '    %s\n' "${old[@]}"
    for name in "${old[@]}"; do
        rm -f -- "$dir/$name" || printf 'NOTE: %s could not be removed; the new dump is good\n' "$dir/$name"
    done
}
