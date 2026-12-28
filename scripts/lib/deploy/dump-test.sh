#!/usr/bin/env bash
# Guards dump.sh with a fake docker, git and database tools: no container, no real git. Runs as any user; the
# one root-only case skips. DEPLOY_LIB_DIR=<copy> TMPDIR=<dir> dump-test.sh [section…]
# shellcheck disable=SC2016
set -uo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="${DEPLOY_LIB_DIR:-${SCRIPT_DIR}}"
SECTIONS='skippable settings dir space pg mysql slow hung publish prune scope carry'
fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
contains() { case "$2" in *"$3"*) pass "$1" ;; *) fail "$1 — no [$3] in:"$'\n'"$2" ;; esac; }
absent() { case "$2" in *"$3"*) fail "$1 — found [$3] in:"$'\n'"$2" ;; *) pass "$1" ;; esac; }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/dump-test.XXXXXXXX")" || { printf 'cannot make a work directory\n' >&2; exit 1; }
trap 'rm -rf "${WORK}"' EXIT
WORK="$(cd -P -- "${WORK}" && pwd)" || exit 1
HOST_BIN="${WORK}/host-bin" BOX_BIN="${WORK}/box-bin" BOUNDED="${WORK}/git-bounded.sh"
SECRET="pw$(tr -dc A-Za-z0-9 </dev/urandom | head -c 24)"
mkdir "${HOST_BIN}" "${BOX_BIN}"

# --- the fakes ------------------------------------------------------------------
tool() { cat >"$1"; chmod 755 "$1"; }
tool "${HOST_BIN}/docker" <<'EOF'
#!/bin/bash
printf '%s\n' "$@" >>"$CASE/argv"
[ "$1 $2 $3" = 'exec -i db' ] || { echo "fake docker: unexpected words $*" >&2; exit 64; }
shift 3
[ "$MODE" != hung ] || { trap '' TERM; exec sleep 40; }
mapfile -t vars <"$BOX_ENV"
exec env -i PATH="$BOX_BIN:/usr/bin:/bin" CASE="$CASE" MODE="$MODE" "${vars[@]}" "$@"
EOF
tool "${HOST_BIN}/git" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$CASE/git-argv"
case "$MODE:$*" in
    changed:*) printf 'database/migrations/1.php\ncomposer.lock\n' ;;
    git-fails:*) echo 'fatal: bad object' >&2; exit 128 ;;
    git-slow:*) exec sleep 20 ;;
    tree-fails:*ls-tree*) echo 'fatal: not a tree object' >&2; exit 128 ;;
    no-lock:*ls-tree*composer.lock) ;;
    image:*' diff '*docker-compose.yml*) echo docker-compose.yml ;;
    *ls-tree*) printf '%s\n' "${!#}" ;;
esac
EOF
tool "${HOST_BIN}/status" <<'EOF'
#!/bin/bash
tr '\0' ' ' <"/proc/$PPID/cmdline" >"$CASE/status-parent"
echo NOISE; echo NOISE >&2
! read -r _
EOF
tool "${BOX_BIN}/pg_dump" <<'EOF'
#!/bin/bash
printf 'pg_dump %s\n' "$*" >>"$CASE/tool-argv"
! read -r _ || { echo 'stdin was not empty' >&2; exit 4; }
case "$MODE" in
    empty) exit 0 ;;
    slow) echo $$ >"$CASE/pid"; exec sleep 20 ;;
    stubborn) trap '' TERM; exec sleep 20 ;;
    unreadable) printf 'PGDMP\nrow 1\n'; exit 0 ;;
esac
printf 'PGDMP\nrow 1\nEND\n'
[ "$MODE" != fails ] || { printf 'error line %s\n' 1 2 3 4 5 6 7 >&2; printf '%0400d\n' 0 >&2; exit 3; }
EOF
tool "${BOX_BIN}/pg_restore" <<'EOF'
#!/bin/bash
printf 'pg_restore %s\n' "$*" >>"$CASE/tool-argv"
[ "$MODE" != slow-restore ] || exec sleep 20
[ "$(tail -n 1)" = END ] || { echo 'pg_restore: error: unexpected end of file' >&2; exit 1; }
EOF
tool "${BOX_BIN}/mysqldump" <<'EOF'
#!/bin/bash
printf 'mysqldump %s\n' "$*" >>"$CASE/tool-argv"
! read -r _ || { echo 'stdin was not empty' >&2; exit 4; }
[ "$MYSQL_PWD" = "$MYSQL_PASSWORD" ] || { echo 'Access denied' >&2; exit 2; }
case "$MODE" in
    empty) exit 0 ;;
    slow) exec sleep 20 ;;
    cut) printf 'INSERT INTO t VALUES (1);\n'; exit 0 ;;
    terminal) printf 'INSERT INTO t VALUES (1);\r\n-- Dump completed on 2026-01-02\r\n'; exit 0 ;;
esac
printf 'INSERT INTO t VALUES (1);\n-- Dump completed on 2026-01-02\n'
[ "$MODE" != fails ] || { echo 'mysqldump: Got error: 2013' >&2; exit 3; }
EOF
# summary.sh refuses to be sourced outside a root-only tree, so its one function is read out of it.
sed -n '/^deploy_git_bounded() {$/,/^}$/p' "${SCRIPT_DIR}/summary.sh" >"${BOUNDED}"
for name in docker git status; do
    equals "the fake ${name}" "$(PATH="${HOST_BIN}" type -P "${name}")" "${HOST_BIN}/${name}"
    equals "the kind of ${name}" "$(PATH="${HOST_BIN}" type -t "${name}")" file
done
for name in pg_dump pg_restore mysqldump; do
    equals "the fake ${name}" "$(PATH="${BOX_BIN}" type -P "${name}")" "${BOX_BIN}/${name}"
    equals "the kind of ${name}" "$(PATH="${BOX_BIN}" type -t "${name}")" file
done
equals 'the kind of deploy_git_bounded' "$(bash -c '. "$1"; type -t deploy_git_bounded' _ "${BOUNDED}")" function

# --- the harness ----------------------------------------------------------------
OLD=20200101T000000Z-old-before-migrate.dump
fresh() {  # fresh NAME: an empty case with a good dump directory holding one older dump
    CASE="${WORK}/$1" DIR="${WORK}/$1/db" BOX_ENV="${WORK}/$1.env"
    LABEL=pr7-abc1234 KEEP=3 MIN=1 LIMIT=20 MODE=ok OPTS='' KEPT="${OLD}"
    mkdir -p "${CASE}/tmp"
    mkdir -m 700 "${DIR}"
    printf old >"${DIR}/${OLD}"
    : >"${CASE}/fakes.sh"
    printf '%s\n' POSTGRES_USER=app POSTGRES_DB=appdb MYSQL_USER=app MYSQL_DATABASE=appdb "MYSQL_PASSWORD=${SECRET}" "POSTGRES_PASSWORD=${SECRET}" >"${BOX_ENV}"
}
stub() {  # stub NAME BODY: a shell function NAME in the shell that runs the library
    printf '%s() { %s\n}\n[ "$(type -t %s)" = function ] || exit 99\n' "$1" "$2" "$1" >>"${CASE}/fakes.sh"
}
clean_env() {
    env -i PATH="${HOST_BIN}:/usr/bin:/bin" TMPDIR="${CASE}/tmp" CASE="${CASE}" MODE="${MODE}" BOX_ENV="${BOX_ENV}" \
        BOX_BIN="${BOX_BIN}" DEPLOY_GIT_TIMEOUT="${GIT_LIMIT:-20}" "$@" <<<'a line on stdin'
}
run() {  # run FUNCTION ARGS…: OUT, RC and TOOK
    local started=${SECONDS}
    OUT="$(cd -- "${CASE}" && clean_env bash -c "${OPTS}"' . "$1"; . "$2"; . "$3"; shift 3; "$@"' _ "${BOUNDED}" "${LIB_DIR}/dump.sh" "${CASE}/fakes.sh" "$@" 2>&1)"
    RC=$?
    TOOK=$((SECONDS - started))
}
dump() { run "${CALL:-deploy_dump}" "$1" "${DIR}" "${LABEL}" "${KEEP}" "${MIN}" "${LIMIT}" docker exec -i db; }
listing() { find "${DIR}" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | LC_ALL=C sort; }
new_dump() { listing | grep -E '^20[2-9][0-9]' | grep -F -- "-${LABEL}-before-migrate." ; }
mode() { stat -c %a -- "$1"; }
refused() {  # refused WHAT SENTENCE: one REFUSED line, exit 1, and only ${KEPT} in the directory
    equals "$1: exit" "${RC}" 1
    contains "$1: says why" "${OUT}" "REFUSED: deploy_dump: $2"
    equals "$1: REFUSED lines" "$(grep -c '^REFUSED: ' <<<"${OUT}")" 1
    equals "$1: left in the directory" "$(listing)" "${KEPT}"
}
dumped() {  # dumped WHAT: exit 0, one new dump of mode 0600, no partial and no error file
    equals "$1: exit" "${RC}" 0
    equals "$1: new dumps" "$(new_dump | wc -l)" 1
    equals "$1: the dump's mode" "$(mode "${DIR}/$(new_dump)")" 600
    contains "$1: prints path and bytes" "${OUT}" "database dump ${DIR}/$(new_dump) $(stat -c %s -- "${DIR}/$(new_dump)") bytes"
    equals "$1: hidden files left" "$(listing | grep -c '^\.')" 0
}

# --- the sections ---------------------------------------------------------------
section_skippable() {
    local before=aaa merge=bbb paths='database/migrations composer.lock docker-compose.yml' git='git -C /srv/x' name
    ask() { run deploy_dump_skippable "${git}" "${before}" "${merge}" "${paths}" "$@"; }
    must_dump() {
        equals "skippable: $1: exit" "${RC}" 1
        contains "skippable: $1: says why" "${OUT}" "database dump needed: $2"
        absent "skippable: $1: does not say skipped" "${OUT}" skipped
    }
    may_skip() {
        equals "skippable: $1: exit" "${RC}" 0
        equals "skippable: $1: output" "${OUT}" 'database dump skipped: the merge changes none of [database/migrations composer.lock docker-compose.yml] and no migration is pending'
    }
    fresh skippable; ask true; may_skip 'both proofs hold'
    equals 'skippable: the git calls' "$(cat "${CASE}/git-argv")" '-C /srv/x diff --no-ext-diff --no-renames --name-only aaa bbb -- database/migrations composer.lock docker-compose.yml
-C /srv/x ls-tree --name-only bbb -- database/migrations
-C /srv/x ls-tree --name-only bbb -- composer.lock
-C /srv/x ls-tree --name-only bbb -- docker-compose.yml'
    fresh strict; OPTS='set -euo pipefail;'; ask true; may_skip 'under set -euo pipefail'
    fresh ifs; echo 'IFS=:' >"${CASE}/fakes.sh"; ask true; may_skip 'a caller with its own IFS'
    for name in IFS before merge git paths path n o e wo we rc DEPLOY_GIT_OUT DEPLOY_GIT_ERR DEPLOY_GIT_STDERR; do
        fresh "readonly-${name}"; echo "readonly ${name}=1" >"${CASE}/fakes.sh"; ask true; must_dump "a caller with a readonly ${name}" 'a variable name this check uses is readonly in the caller'
    done
    fresh changed; MODE=changed; ask true
    must_dump 'the merge changes a path' 'the merge changes database/migrations/1.php composer.lock'
    equals 'skippable: one line' "$(wc -l <<<"${OUT}")" 1
    fresh git-fails; MODE='git-fails'; ask true; must_dump 'git fails' 'git could not say what the merge changes'
    fresh git-slow; MODE='git-slow'; GIT_LIMIT=1; ask true; GIT_LIMIT=''; must_dump 'git times out' 'git could not say what the merge changes (git did not answer in 1s)'
    fresh no-bounded; stub unset_it 'unset -f deploy_git_bounded; deploy_dump_skippable "$@"'
    run unset_it "${git}" aaa bbb "${paths}" true; must_dump 'deploy_git_bounded was not carried' 'git could not say'
    fresh no-lock; MODE='no-lock'; ask true; must_dump 'a named path is not in the merge commit' 'the merge commit has no path composer.lock'
    fresh tree-fails; MODE='tree-fails'; ask true; must_dump 'git cannot look a path up' 'git could not say whether database/migrations exists'
    fresh before; before=''; ask true; must_dump 'no live commit' 'the live commit or the merge commit is not known'; before=aaa
    fresh merge; merge=''; ask true; must_dump 'no merge commit' 'the live commit or the merge commit is not known'; merge=bbb
    fresh paths; paths=$' \n'; ask true; must_dump 'no paths' 'no migration paths were named'
    paths=$'database/migrations\ncomposer.lock\ndocker-compose.yml'; ask true
    contains 'skippable: paths on three lines all reach git' "$(cat "${CASE}/git-argv")" '-- database/migrations composer.lock docker-compose.yml'
    : >"${CASE}/m1"; paths='compose.yaml m*'; ask true
    contains 'skippable: a path is not expanded against the current directory' "$(tail -n 1 "${CASE}/git-argv")" '-- m*'
    for paths in 'database/migrations composer.lock' composer.yml my-compose.yml docker-compose.yml.bak docker-compose.yml/x compose-files/x.yml; do
        fresh no-compose; MODE=image; ask true; must_dump "no compose file in [${paths}]" 'no compose file was named'
        rm -r "${CASE}"
    done
    for paths in compose.yaml compose.prod.yml docker-compose.yml docker-compose.prod.yaml deploy/compose.yml; do
        fresh compose; ask true; equals "skippable: a compose file named ${paths}: exit" "${RC}" 0
        rm -r "${CASE}"
    done
    paths='database/migrations composer.lock docker-compose.yml'
    fresh image; MODE=image; ask true; must_dump 'the merge changes the compose file' 'the merge changes docker-compose.yml'
    fresh no-status; ask; must_dump 'no status command' 'no migration status command was given'
    fresh pending; ask false; must_dump 'a migration is pending' 'the migration status command did not say everything has run'
    fresh status-missing; ask no-such-command; must_dump 'the status command is missing' 'the migration status command did not say'
    absent 'skippable: and its error is not relayed' "${OUT}" 'not found'
    fresh status-function; stub all_run 'return 0'; ask all_run; must_dump 'the status command is a shell function' 'the migration status command did not say'
    fresh status-external; ask status; may_skip 'a status command that prints and reads its stdin'
    equals 'skippable: a status command is bounded' "$(cat "${CASE}/status-parent")" '/usr/bin/timeout -k 5 60 status '
}

section_settings() {
    local bad
    fresh engine; dump sqlite; refused 'an unknown engine' 'unknown engine sqlite'
    fresh words; run deploy_dump pg "${DIR}" x 3 1 20; refused 'no exec words' 'it needs an engine'
    for bad in '' 'a b' 'a/b' $'a\nb' 'a;b' $'caf\xc3\xa9'; do
        fresh label; LABEL="${bad}"; dump pg; refused "the label $(printf %q "${bad}")" 'the label '
        rm -r "${CASE}"
    done
    for bad in '' 0 -1 1.5 x 08 9999999999; do
        fresh number; KEEP="${bad}"; dump pg; refused "keep [${bad}]" 'keep, min free KiB and the timeout are whole numbers above 0'
        rm -r "${CASE}"; fresh number; MIN="${bad}"; dump pg; refused "min free [${bad}]" 'keep, min free KiB and the timeout'
        rm -r "${CASE}"; fresh number; LIMIT="${bad}"; dump pg; refused "timeout [${bad}]" 'keep, min free KiB and the timeout'
        rm -r "${CASE}"
    done
}

section_dir() {
    local bad
    fresh dir-new; DIR="${CASE}/new/parent/app"; dump pg; dumped 'a missing directory is made'
    equals 'the made directory' "$(mode "${DIR}")" 700
    equals 'the parent it had to make' "$(mode "${CASE}/new/parent")" 700
    equals "the parent's parent it had to make" "$(mode "${CASE}/new")" 700
    fresh dir-parent; mkdir -m 755 "${CASE}/there"; DIR="${CASE}/there/app"; dump pg; dumped 'a parent that was there'
    equals 'a parent that was there keeps its mode' "$(mode "${CASE}/there")" 755
    for bad in 755 750 701 1700 500; do
        fresh "dir-${bad}"; chmod "${bad}" "${DIR}"; dump pg; refused "a directory of mode ${bad}" "${DIR} is not owned by uid $(id -u) with mode 0700"
        equals "a directory of mode ${bad} is not repaired" "$(mode "${DIR}")" "${bad}"
        chmod 700 "${DIR}"
    done
    if [ "$(id -u)" = 0 ]; then
        fresh dir-owner; chown nobody "${DIR}"; dump pg; refused 'a directory another uid owns' "${DIR} is not owned by uid 0"
        equals 'a directory another uid owns is not repaired' "$(stat -c %U -- "${DIR}")" nobody
    else
        printf 'skip a directory another uid owns (root only)\n'
    fi
    fresh dir-link; ln -s "${DIR}" "${CASE}/link"; DIR="${CASE}/link"; KEPT=''; dump pg; refused 'a directory that is a link' "${DIR} is not a plain path"
    equals 'nothing was written through the link' "$(find "${CASE}/db" -type f | wc -l)" 1
    for bad in "/db/" "/./db" "/x/../db"; do
        fresh "dir-spelled-${#bad}"; DIR="${CASE}${bad}"; dump pg; KEPT="$(listing)"; refused "a directory spelled ${bad}" "${DIR} is not a plain path"
        equals "a directory spelled ${bad}: nothing written" "$(find "${CASE}/db" -type f | wc -l)" 1
    done
    fresh dir-relative; DIR=db; KEPT=''; dump pg; refused 'a relative directory' 'db is not an absolute directory'
    fresh dir-none; DIR=''; KEPT=''; dump pg; refused 'no directory' "'' is not an absolute directory"
    fresh dir-file; DIR="${CASE}/file"; : >"${DIR}"; chmod 700 "${DIR}"; KEPT=''; dump pg; refused 'a file where the directory goes' "${DIR} is not a directory"
    fresh dir-unmakeable; : >"${CASE}/file"; DIR="${CASE}/file/app"; KEPT=''; dump pg; refused 'a directory that cannot be made' "${DIR} could not be made"
    for bad in partial errors; do
        fresh "link-${bad}"; printf mine >"${CASE}/victim"; ln -s "${CASE}/victim" "${DIR}/.deploy-dump.${bad}"
        KEPT=".deploy-dump.${bad}"$'\n'"${OLD}"; dump pg; refused "a ${bad} that is a link" "${DIR}/.deploy-dump.${bad} is a symlink"
        equals "a ${bad} that is a link: its target" "$(cat "${CASE}/victim")" mine
    done
    fresh leftover; printf 'half a dump' >"${DIR}/.deploy-dump.partial"; chmod 644 "${DIR}/.deploy-dump.partial"
    dump pg; dumped 'a leftover partial is replaced'
    fresh leftover-stuck; : >"${DIR}/.deploy-dump.partial"; KEPT=".deploy-dump.partial"$'\n'"${OLD}"; stub rm 'return 1'
    dump pg; refused 'a leftover that cannot be removed' "a leftover ${DIR}/.deploy-dump.partial could not be removed"
}

section_space() {
    fresh space-fails; stub df 'echo Avail; echo 999999; return 1'; dump pg; refused 'df fails' "the free space in ${DIR} could not be read"
    fresh space-garbage; stub df 'printf "Avail\n    -\n"'; dump pg; refused 'df prints no number' "the free space in ${DIR} could not be read"
    fresh space-low; MIN=100; stub df 'printf "Avail\n   99\n"'; dump pg; refused 'under the minimum' "${DIR} has 99 KiB free and a dump needs 100 KiB"
    fresh space-enough; MIN=100; stub df 'printf "Avail\n  100\n"'; dump pg; dumped 'exactly the minimum'
    fresh space-twice; stub df 'printf "Avail\n   20\n"'
    head -c 99999 /dev/zero >"${DIR}/${OLD}"; head -c 10241 /dev/zero >"${DIR}/20210101T000000Z-b-before-migrate.sql.gz"
    KEPT="$(listing)"; dump pg; refused 'under twice the newest dump' "${DIR} has 20 KiB free and a dump needs 21 KiB"
    head -c 10240 /dev/zero >"${DIR}/20210101T000000Z-b-before-migrate.sql.gz"; dump pg; dumped 'exactly twice the newest dump'
    fresh space-unlisted; stub find 'return 1'; dump pg
    equals 'the older dumps cannot be listed: exit' "${RC}" 1
    contains 'the older dumps cannot be listed: says why' "${OUT}" "REFUSED: deploy_dump: the older dumps in ${DIR} could not be listed"
    fresh space-unmeasured; stub stat 'case "$*" in *%s*) return 1 ;; esac; command stat "$@"'; dump pg
    refused 'the newest dump cannot be measured' "the newest dump in ${DIR} could not be measured"
}

section_pg() {
    local name
    fresh pg-ok; dump pg; dumped pg
    contains 'pg: the name' "$(new_dump)" "Z-${LABEL}-before-migrate.dump"
    equals 'pg: the name is only the stamp and the label' "$(new_dump | grep -cE '^[0-9]{8}T[0-9]{6}Z-pr7-abc1234-before-migrate\.dump$')" 1
    equals 'pg: the content' "$(cat "${DIR}/$(new_dump)")" $'PGDMP\nrow 1\nEND'
    equals 'pg: the tools and their arguments' "$(cat "${CASE}/tool-argv")" $'pg_dump -Fc --no-password -U app -d appdb\npg_restore -f /dev/null'
    absent 'pg: no password in any host argument' "$(cat "${CASE}/argv")" "${SECRET}"
    fresh pg-fails; MODE=fails; dump pg; refused 'pg_dump fails' 'pg_dump failed (exit 3)'
    contains 'pg_dump fails: the end of its error is relayed' "${OUT}" 'error line 7'
    absent 'pg_dump fails: but not all of it' "${OUT}" 'error line 3'
    equals 'pg_dump fails: and no line is long' "$(awk 'length > 304' <<<"${OUT}" | wc -l)" 0
    absent 'pg_dump fails: and not the command' "${OUT}" 'sh -c'
    fresh pg-empty; MODE=empty; dump pg; refused 'an empty pg dump' 'pg_dump wrote an empty dump'
    fresh pg-unreadable; MODE=unreadable; dump pg; refused 'a dump pg_restore cannot read in full' 'reading the dump back with pg_restore failed (exit 1)'
    contains 'a dump pg_restore cannot read in full: its error is relayed' "${OUT}" 'unexpected end of file'
    for name in POSTGRES_USER POSTGRES_DB; do
        fresh "pg-no-${name}"; sed -i "/^${name}=/d" "${BOX_ENV}"; dump pg; refused "a container with no ${name}" 'pg_dump failed'
    done
}

section_mysql() {
    local name
    fresh mysql-ok; dump mysql; dumped mysql
    equals 'mysql: the name is only the stamp and the label' "$(new_dump | grep -cE '^[0-9]{8}T[0-9]{6}Z-pr7-abc1234-before-migrate\.sql\.gz$')" 1
    equals 'mysql: the content' "$(gzip -dc "${DIR}/$(new_dump)")" $'INSERT INTO t VALUES (1);\n-- Dump completed on 2026-01-02'
    equals 'mysql: the tool and its arguments' "$(cat "${CASE}/tool-argv")" 'mysqldump -uapp --single-transaction --quick --no-tablespaces --routines --events appdb'
    absent 'mysql: no password in any host argument' "$(cat "${CASE}/argv")" "${SECRET}"
    absent 'mysql: no password in the output' "${OUT}" "${SECRET}"
    equals 'mysql: no password in any host file' "$(grep -rlF -- "${SECRET}" "${CASE}" | wc -l)" 0
    fresh mysql-fails; MODE=fails; dump mysql; refused 'mysqldump fails' 'mysqldump failed (exit 3)'
    contains 'mysqldump fails: its error is relayed' "${OUT}" 'Got error: 2013'
    absent 'mysqldump fails: no password in the output' "${OUT}" "${SECRET}"
    fresh mysql-empty; MODE=empty; dump mysql; refused 'an empty mysql dump' 'mysqldump wrote an empty dump'
    fresh mysql-cut; MODE='cut'; dump mysql; refused 'a mysql dump cut short' 'the dump does not end in -- Dump completed'
    fresh mysql-terminal; MODE=terminal; dump mysql; refused 'a mysql dump that went through a terminal' 'the dump went through a terminal'
    fresh mysql-gzip-write; stub gzip 'command gzip "$@"; [ "$1" != -c ]'; dump mysql; refused 'gzip cannot write' 'gzip could not write the dump (exit 1)'
    fresh mysql-gzip-test; stub gzip '[ "$1" != -t ] || return 1; command gzip "$@"'; dump mysql; refused 'a broken gzip file' 'the dump is not a whole gzip file'
    for name in MYSQL_USER MYSQL_PASSWORD MYSQL_DATABASE; do
        fresh "mysql-no-${name}"; sed -i "/^${name}=/d" "${BOX_ENV}"; dump mysql; refused "a container with no ${name}" 'mysqldump failed'
    done
}

# Under 9 seconds means the limit inside the container ended the tool, not the outer one at 11.
section_slow() {
    fresh slow-pg; MODE=slow LIMIT=1; dump pg; refused 'a slow pg_dump' 'pg_dump timed out: it was not done in 1s'
    equals 'a slow pg_dump ends inside the container' "$((TOOK < 9))" 1
    equals 'a slow pg_dump is gone' "$(kill -0 "$(cat "${CASE}/pid")" 2>/dev/null && echo running)" ''
    fresh slow-mysql; MODE=slow LIMIT=1; dump mysql; refused 'a slow mysqldump' 'mysqldump timed out: it was not done in 1s'
    fresh slow-restore; MODE=slow-restore LIMIT=1; dump pg; refused 'a slow read-back' 'reading the dump back with pg_restore timed out: it was not done in 1s'
    fresh stubborn; MODE=stubborn LIMIT=1; dump pg; refused 'a pg_dump that ignores TERM' 'pg_dump timed out'
    equals 'a pg_dump that ignores TERM is killed inside the container' "$((TOOK < 9))" 1
}

section_hung() {
    fresh hung; MODE=hung LIMIT=1; dump pg; refused 'a docker client that hangs' 'pg_dump timed out: it was not done in 1s'
    equals 'a docker client that hangs and ignores TERM is killed' "$((TOOK < 25))" 1
}

section_publish() {
    local taken=20260102T030405Z-pr7-abc1234-before-migrate.dump
    fresh name-taken; stub date 'echo 20260102T030405Z'; printf mine >"${DIR}/${taken}"; KEPT="$(listing)"; dump pg
    refused 'a final name that exists' "${DIR}/${taken} already exists"
    equals 'a final name that exists keeps its content' "$(cat "${DIR}/${taken}")" mine
    fresh name-link; stub date 'echo 20260102T030405Z'; ln -s nowhere "${DIR}/${taken}"; KEPT="$(listing)"; dump pg
    refused 'a final name that is a dangling link' "${DIR}/${taken} already exists"
    fresh move-fails; stub mv 'return 1'; dump pg; refused 'the move fails' "the dump could not be moved to ${DIR}/"
    fresh move-late-dir; stub date 'echo 20260102T030405Z'; stub mv 'mkdir -- "${!#}"; command mv "$@"'; KEPT="${OLD}"$'\n'"${taken}"; dump pg
    refused 'a directory that takes the final name just before the move' "the dump could not be moved to ${DIR}/${taken}"
    fresh clock; stub date 'return 1'; dump pg; refused 'the clock cannot be read' 'the clock could not be read'
}

section_prune() {
    local day foreign name
    olds() { for day in 03 01 05 02 04; do printf old >"${DIR}/202101${day}T000000Z-x-before-migrate.$([ "${day}" = 04 ] && echo sql.gz || echo dump)"; done; }
    fresh prune; olds; stub rm 'printf "RM %s\n" "$*"; command rm "$@"'
    foreign=("${OLD}.bak" "x${OLD}" notes.txt '20200101T000000Z-a b-before-migrate.dump' 20200101T000000Z-before-migrate.dump 2020-before-migrate.dump $'a\n20200102T000000Z-n-before-migrate.dump')
    for day in "${foreign[@]}"; do printf keep >"${DIR}/${day}"; done
    ln -s notes.txt "${DIR}/20200103T000000Z-link-before-migrate.dump"
    mkdir "${DIR}/20200104T000000Z-dir-before-migrate.dump"
    dump pg; dumped prune
    equals 'prune: keeps exactly three of its own' "$(find "${DIR}" -maxdepth 1 -type f -name '202*-before-migrate.*' ! -name '2020*' -printf '%f\n' | LC_ALL=C sort)" \
        $'20210104T000000Z-x-before-migrate.sql.gz\n20210105T000000Z-x-before-migrate.dump\n'"$(new_dump)"
    for day in "${foreign[@]}"; do equals "prune: leaves $(printf %q "${day}")" "$(cat "${DIR}/${day}" 2>&1)" keep; done
    equals 'prune: leaves a link with its own kind of name' "$(readlink "${DIR}/20200103T000000Z-link-before-migrate.dump")" notes.txt
    equals 'prune: leaves a directory with its own kind of name' "$([ -d "${DIR}/20200104T000000Z-dir-before-migrate.dump" ] && echo there)" there
    contains 'prune: says how many and which' "${OUT}" "pruning 4 older dump(s) from ${DIR}, keeping 3:"$'\n    20210103T000000Z-x-before-migrate.dump\n    20210102T000000Z-x-before-migrate.dump\n    20210101T000000Z-x-before-migrate.dump\n    '"${OLD}"$'\n'
    contains 'prune: before it removes any' "${OUT%%RM -f -- "${DIR}"/2*}" "    ${OLD}"
    contains 'prune: only after the new dump is in place' "${OUT%%pruning *}" "database dump ${DIR}/"
    fresh prune-one; KEEP=1; olds; dump pg; dumped 'prune to one'; equals 'prune to one: left' "$(listing)" "$(new_dump)"
    fresh prune-future; KEEP=1; printf old >"${DIR}/29990101T000000Z-x-before-migrate.dump"; dump pg
    dumped 'prune: a dump stamped in the future'
    equals 'prune: the new dump outlives one stamped in the future' "$(listing)" "$(new_dump)"
    fresh prune-none; dump pg; absent 'prune: nothing to prune says nothing' "${OUT}" pruning
    equals 'prune: nothing to prune keeps the old one' "$(listing | head -n 1)" "${OLD}"
    fresh prune-stuck; KEEP=1; stub rm 'case "$*" in *-before-migrate*) return 1 ;; esac; command rm "$@"'; dump pg
    dumped 'a prune that fails'; contains 'a prune that fails is a NOTE' "${OUT}" "NOTE: ${DIR}/${OLD} could not be removed"
    fresh prune-unlisted; KEEP=1; stub find '[ ! -e "$CASE/listed" ] || return 1; : >"$CASE/listed"; command find "$@"'; dump pg
    dumped 'a prune that cannot list'; contains 'a prune that cannot list is a NOTE' "${OUT}" "NOTE: the older dumps in ${DIR} could not be listed"
    for name in new old; do
        fresh "prune-readonly-${name}"; KEEP=1; echo "readonly ${name}=${OLD}" >"${CASE}/fakes.sh"; dump pg; dumped "a caller with a readonly ${name}"
        contains "a caller with a readonly ${name}: a NOTE" "${OUT}" 'NOTE: a variable name the prune uses is readonly in the caller, so no older dump was pruned'
        equals "a caller with a readonly ${name}: the old dump stays" "$(listing | head -n 1)" "${OLD}"
    done
}

section_scope() {
    local names name
    fresh scope; stub probe 'umask 027; trap "echo CALLER TRAP" EXIT; deploy_dump "$@"; echo "UMASK $(umask) PARTIAL ${partial-unset}"'
    CALL=probe; dump pg; CALL=''
    dumped 'a caller with its own umask'
    contains "the caller's umask and variables are unchanged" "${OUT}" 'UMASK 0027 PARTIAL unset'
    equals "the caller's own trap still runs, once" "$(grep -c 'CALLER TRAP' <<<"${OUT}")" 1
    fresh noclobber; OPTS='set -Cf;'; dump pg; dumped 'a caller with noclobber and noglob'
    fresh locale; stub df 'printenv LC_ALL >"$CASE/locale"; command df "$@"'; echo 'export LC_ALL=C.UTF-8' >>"${CASE}/fakes.sh"; dump pg
    dumped 'a caller with its own locale'; equals 'a caller with its own locale: the tools run in' "$(cat "${CASE}/locale")" C
    fresh readonly-locale; echo 'readonly LC_ALL=C.UTF-8' >"${CASE}/fakes.sh"; dump pg; refused 'a caller with a readonly LC_ALL' 'LC_ALL is readonly in the caller'
    # Every `local` of deploy_dump and the functions after it; new and old are the prune's, which only notes them.
    names="$(sed -n '/^deploy_dump() (/,$s/^    local \(.*\)/\1/p' "${LIB_DIR}/dump.sh" | sed 's/ || .*//' | tr ' ' '\n' | sed 's/=.*//' | sort -u | grep -vxE 'new|old')"
    equals 'the local names were found' "$(grep -cxE 'engine|stamp|file|started|final' <<<"${names}")" 5
    for name in ${names}; do
        fresh "readonly-${name}"; echo "readonly ${name}=1" >"${CASE}/fakes.sh"; dump mysql; refused "a caller with a readonly ${name}" 'a variable name it uses is readonly in the caller'
    done
    for OPTS_CASE in 'set +e;' 'set -euo pipefail;'; do
        for engine in pg mysql; do
            fresh "options-${engine}-${#OPTS_CASE}"; OPTS="${OPTS_CASE}"; dump "${engine}"; dumped "${engine} under ${OPTS_CASE}"
            fresh "options-fail-${engine}-${#OPTS_CASE}"; OPTS="${OPTS_CASE}" MODE=fails; dump "${engine}"; refused "${engine} failing under ${OPTS_CASE}" "${engine/pg/pg_}"
        done
    done
}

section_carry() {
    local opts carried form ask='deploy_dump_skippable "git -C /srv/x" aaa bbb "composer.lock docker-compose.yml"'
    fresh carry; stub everything 'deploy_dump_carry | sed -n "s/^\(deploy[a-z_]*\) () *$/\1/p" | LC_ALL=C sort'
    run everything; carried="${OUT}"
    equals 'the carried functions are the library, and the bounded git' "${carried}" \
        "$({ echo deploy_git_bounded; sed -n 's/^\(deploy_dump[a-z_]*\)() .*/\1/p' "${LIB_DIR}/dump.sh"; } | LC_ALL=C sort)"
    stub without 'unset -f deploy_git_bounded; deploy_dump_carry >/dev/null'; run without
    equals 'carry fails when the bounded git is missing: exit' "${RC}" 1
    for opts in ':' 'set -euo pipefail'; do
        fresh "carried-${#opts}"; run deploy_dump_carry
        printf '%s\n%s\n' "${opts}" "${OUT}" >"${CASE}/job.sh"
        printf '%s\n' "${ask} \"\$1\" || deploy_dump mysql \"\$2\" ${LABEL} 3 1 20 docker exec -i db || exit 1" 'echo AFTER' >>"${CASE}/job.sh"
        job() { OUT="$(clean_env bash -- "${WORK}/carried-${#opts}/job.sh" "$1" "${DIR}" 2>&1)"; RC=$?; }
        job false; dumped "carried into a fresh bash with [${opts}]"
        contains "carried into a fresh bash with [${opts}]: and the job goes on" "${OUT}" AFTER
        fresh "carried-skip-${#opts}"; job true
        contains "carried with [${opts}]: a proved skip" "${OUT}" 'database dump skipped'
        contains "carried with [${opts}]: a proved skip goes on" "${OUT}" AFTER
        equals "carried with [${opts}]: a proved skip dumps nothing" "$(listing)" "${KEPT}"
        fresh "carried-fail-${#opts}"; MODE=fails; job false; refused "carried with [${opts}]: a failing dump" 'mysqldump failed (exit 3)'
        absent "carried with [${opts}]: a refusal ends the job" "${OUT}" AFTER
    done
    form="${ask} true || deploy_dump pg \"\$1\" ${LABEL} 3 1 20 docker exec -i db || exit 1; echo AFTER"
    fresh lost-both; OUT="$(clean_env bash -c "${form}" _ "${DIR}" 2>&1)"; RC=$?
    equals 'both functions are missing: exit' "${RC}" 1
    absent 'both functions are missing: the job ends' "${OUT}" AFTER
    fresh lost-one; stub lost "unset -f deploy_dump_skippable; ${form}"; run lost "${DIR}"
    dumped 'only deploy_dump_skippable is missing'; contains 'only deploy_dump_skippable is missing: the job goes on' "${OUT}" AFTER
}

[ "$#" -gt 0 ] || read -ra chosen <<<"${SECTIONS}"
[ "$#" -eq 0 ] || chosen=("$@")
for section in "${chosen[@]}"; do
    case " ${SECTIONS} " in *" ${section} "*) "section_${section}" ;; *) fail "there is no section ${section}" ;; esac
done
[ "${fails}" = 0 ] || { printf 'dump-test: %s check(s) failed\n' "${fails}" >&2; exit 1; }
printf 'dump-test: all checks passed\n'
