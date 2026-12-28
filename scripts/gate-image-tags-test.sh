#!/usr/bin/env bash
# Fixtures only: compose files written into a temp dir drive the real
# scripts/gate-image-tags.sh. No docker, no network, no project repository.
# GATE_IMAGE_TAGS_SH points at a scratch copy for the red proofs.
#
#   scripts/gate-image-tags-test.sh
#   GATE_IMAGE_TAGS_SH=/tmp/mutant.sh scripts/gate-image-tags-test.sh   the red proofs
#   GATE_IMAGE_TAGS_ONLY=pull scripts/gate-image-tags-test.sh            cases 89-106 alone
#   GATE_IMAGE_TAGS_ONLY=reader scripts/gate-image-tags-test.sh          cases 148-162 alone (or one: =148)
# The root-exec guard pins the own-dir root below only under spelled-out set flags, its name written bare once,
# and reads the check only while this file never names the Laravel CLI (cases 87/88).
set -u -o pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CHECK="${GATE_IMAGE_TAGS_SH:-${SCRIPT_DIR}/gate-image-tags.sh}"
# Before the pull switch's date, so a build without --pull stays a NOTE; cases 103/104 move it.
export GATE_IMAGE_TAGS_TODAY=2026-12-11

fails=0
pass()  { printf 'ok   %s\n' "$*"; }
fail()  { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
equals() { if [ "$2" = "$3" ]; then pass "$1 is [$3]"; else fail "$1 is [$2], expected [$3]"; fi; }
# decision: grep-q-reads-a-here-string-not-a-pipe
matches() { if grep -qE "$3" <<<"$2"; then pass "$1"; else fail "$1 — [$2] does not match /$3/"; fi; }
lacks()   { if grep -qE "$3" <<<"$2"; then fail "$1 — [$2] matches /$3/"; else pass "$1"; fi; }
CF_UNREAD='COMPOSE_FILE is assigned, exported or cleared other than on a plain top-level line above this call'
CF_BELOW='COMPOSE_FILE is assigned, exported or cleared on a line below this call, which runs inside a block or function'

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The check names the central checkout's awk files; the copy under test reads this tree's.
CENTRAL_AWK='/srv/engineering-standards/scripts/gate-image-tags.d/'
UNDER_TEST="${WORK}/under-test/gate-image-tags.sh"
mkdir -p "${WORK}/under-test"
sed "s|${CENTRAL_AWK}|${SCRIPT_DIR}/gate-image-tags.d/|g" "${CHECK}" >"${UNDER_TEST}"

# $1 project, $2 compose file, $3 image value, $4 'build' adds a build: sibling
service() {
    mkdir -p "${WORK}/$1"
    { printf 'services:\n  app:\n'
      [ "${4:-}" = build ] && printf '    build:\n      context: ./docker/app\n'
      printf "    image: %s\n    volumes: ['./:/var/www/html']\n" "$3"
    } >>"${WORK}/$1/$2"
}

# The same service with its build inherited through a merge key instead.
merged() {
    mkdir -p "${WORK}/$1"
    { printf 'x-app: &app\n  build:\n    context: ./docker/app\n'
      printf 'services:\n  app:\n    <<: *app\n    image: %s\n' "$3"
    } >>"${WORK}/$1/$2"
}

# A service that builds and names no image: compose tags it <project>-<service>.
# $4 'extends' builds through extends: instead of build:.
builder() {
    mkdir -p "${WORK}/$1"
    { printf 'services:\n  %s:\n' "$3"
      if [ "${4:-}" = extends ]; then printf '    extends:\n      file: base.yml\n      service: app\n'
      else printf '    build:\n      context: ./docker/app\n'; fi
      printf "    volumes: ['./:/var/www/html']\n"
    } >>"${WORK}/$1/$2"
}

# Starts a compose file with a project name of its own, which compose prefers
# over the directory.
named() { mkdir -p "${WORK}/$1"; printf 'name: %s\n' "$3" >"${WORK}/$1/$2"; }

# An overlay service: an image: with no build: beside it, the shape a gate lays
# over a production base. $4 adds a build: of the file's own.
overlay() {
    mkdir -p "${WORK}/$1"
    [ -s "${WORK}/$1/$2" ] || printf 'services:\n' >>"${WORK}/$1/$2"
    { printf '  %s:\n' "$3"
      [ "${5:-}" = build ] && printf '    build:\n      context: ./docker/app\n'
      printf '    image: %s\n' "$4"
    } >>"${WORK}/$1/$2"
}

# A gate script the check reads for the compose files a gate run passes.
gate_script() { mkdir -p "${WORK}/$1/scripts"; printf '%s\n' "$3" >"${WORK}/$1/scripts/$2"; }

append() { printf '%s\n' "$3" >>"${WORK}/$1/$2"; }

run() { OUT="$(bash -- "${UNDER_TEST}" "${WORK}/$1" 2>&1)"; RC=$?; }

# --- 89-106. a gate build that does not pull its base is a NOTE, and a FAIL from 2026-12-12 (card 1400)
# $1 project, $2 the e2e script; the baseline runs the same files with no build line.
pull_fixture() {
    service "$1" docker-compose.e2e.yml 'pc/app:e2e' build
    service "$1" docker-compose.yml     "${3:-pc/app:latest}"
    gate_script "$1" e2e.sh "$2"
}
runat() { OUT="$(GATE_IMAGE_TAGS_TODAY="$1" bash -- "${UNDER_TEST}" "${WORK}/$2" 2>&1)"; RC=$?; }
NOTE_TAIL='so a cached base can ship holes upstream fixed \(T9/S8, card 1400; refused from [0-9]{4}-[0-9]{2}-[0-9]{2}\)$'
UPBUILD='builds through --build, whose --pull never pulls the base \(build --pull first, then drop --build\)'
pull_cases() {
    pull_fixture pullbase 'true'
    run pullbase; BASE_RC=${RC}
    pull_fixture pullbuild 'docker compose -f docker-compose.e2e.yml build app'
    run pullbuild
    matches 'case 89: a plain build is a NOTE' "${OUT}" "^NOTE: ${WORK}/pullbuild: scripts/e2e\.sh:1 builds without --pull, ${NOTE_TAIL}"
    matches 'case 89: counted' "${OUT}" '^  builds without pull: 1$'
    equals  'case 89: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullpull 'docker compose -f docker-compose.e2e.yml build --pull app'
    run pullpull
    lacks   'case 90: build --pull is no NOTE' "${OUT}" '^NOTE:'
    matches 'case 90: counted as none' "${OUT}" '^  builds without pull: 0$'
    equals  'case 90: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullup 'docker compose -f docker-compose.e2e.yml up -d --build'
    run pullup
    matches 'case 91: up --build is a NOTE' "${OUT}" "^NOTE: ${WORK}/pullup: scripts/e2e\.sh:1 ${UPBUILD}, ${NOTE_TAIL}"
    equals  'case 91: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullupnb 'docker compose -f docker-compose.e2e.yml up -d'
    run pullupnb
    lacks   'case 92: up without --build is no NOTE' "${OUT}" '^NOTE:'
    matches 'case 92: counted as none' "${OUT}" '^  builds without pull: 0$'
    equals  'case 92: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullnever 'docker compose -f docker-compose.e2e.yml up -d --build --pull never'
    run pullnever
    matches 'case 93: up --build --pull never is the same NOTE' "${OUT}" \
        "^NOTE: ${WORK}/pullnever: scripts/e2e\.sh:1 ${UPBUILD}, ${NOTE_TAIL}"
    equals  'case 93: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullrun 'docker run --pull never --rm zricethezav/gitleaks:v8 detect --source .'
    run pullrun
    lacks   'case 94: a pinned tool run is never judged' "${OUT}" '^NOTE:'
    matches 'case 94: counted as none' "${OUT}" '^  builds without pull: 0$'
    equals  'case 94: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullraw 'docker build -t x:e2e .'
    run pullraw
    matches 'case 95: a raw docker build is a NOTE' "${OUT}" "^NOTE: ${WORK}/pullraw: scripts/e2e\.sh:1 builds without --pull, ${NOTE_TAIL}"
    equals  'case 95: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullcount $'docker compose -f docker-compose.e2e.yml build app\ndocker compose -f docker-compose.e2e.yml build --pull=true app\ndocker buildx build --pull=false -t x:e2e .'
    run pullcount
    matches 'case 96: two of three builds counted' "${OUT}" '^  builds without pull: 2$'
    matches 'case 96: the buildx --pull=false is the chosen one' "${OUT}" "^NOTE: ${WORK}/pullcount: scripts/e2e\.sh:3 builds with a --pull that chose not to pull, "
    lacks   'case 96: the pulled build is no NOTE' "${OUT}" "^NOTE: ${WORK}/pullcount: scripts/e2e\.sh:2 "
    equals  'case 96: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullsharedbase 'true' 'pc/app:e2e'
    run pullsharedbase; SHARED_RC=${RC}
    pull_fixture pullshared 'docker compose -f docker-compose.e2e.yml build app' 'pc/app:e2e'
    run pullshared
    matches 'case 97: a NOTE beside a FAIL is still printed' "${OUT}" "^NOTE: ${WORK}/pullshared: scripts/e2e\.sh:1 builds without --pull, "
    equals  'case 97: the FAIL exit code is unchanged' "${RC}" "${SHARED_RC}"
    equals  'case 97: and it is a FAIL' "${RC}" 1
    pull_fixture pullvar "docker build \${BUILD_FLAGS} -t x:e2e ."
    run pullvar
    matches 'case 98: a variable among the words is could-not-tell' "${OUT}" \
        "^NOTE: ${WORK}/pullvar: scripts/e2e\.sh:1 builds, and this check could not tell whether it pulls \(a word there is a variable\), ${NOTE_TAIL}"
    equals  'case 98: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullallow $'docker build --pull -t x:e2e .\ndocker buildx build --pull=true -t x:e2e .\ndocker compose -f docker-compose.e2e.yml build "--pull" app\ndocker compose -f docker-compose.e2e.yml build --pull never app\ndocker compose -f docker-compose.e2e.yml up -d'
    run pullallow
    lacks   'case 99: every allow-listed --pull pulls (a boolean --pull takes no value)' "${OUT}" '^NOTE:'
    matches 'case 99: counted as none' "${OUT}" '^  builds without pull: 0$'
    equals  'case 99: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullchose $'docker build --pull=false -t x:e2e .\ndocker compose -f docker-compose.e2e.yml build --pull=1 app\ndocker compose -f docker-compose.e2e.yml build --pull --pull=false app'
    run pullchose
    matches 'case 100: all three are counted' "${OUT}" '^  builds without pull: 3$'
    for l in 1 2 3; do
        matches "case 100: line ${l} chose not to pull" "${OUT}" \
            "^NOTE: ${WORK}/pullchose: scripts/e2e\.sh:${l} builds with a --pull that chose not to pull, ${NOTE_TAIL}"
    done
    equals  'case 100: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullvalvar $'docker build --pull=${PULL} -t x:e2e .\ndocker compose -f docker-compose.e2e.yml build --pull="${PULL}" app'
    run pullvalvar
    matches 'case 101: a variable value is counted' "${OUT}" '^  builds without pull: 2$'
    for l in 1 2; do
        matches "case 101: line ${l} could not tell" "${OUT}" \
            "^NOTE: ${WORK}/pullvalvar: scripts/e2e\.sh:${l} builds, and this check could not tell whether it pulls \(a word there is a variable\), ${NOTE_TAIL}"
    done
    pull_fixture pullupany $'docker compose -f docker-compose.e2e.yml up -d --build --pull always\ndocker compose -f docker-compose.e2e.yml run --build --pull=always app\ndocker compose -f docker-compose.e2e.yml create --build --pull \'always\'\ndocker compose -f docker-compose.e2e.yml up -d --pull missing --build\ndocker compose -f docker-compose.e2e.yml up -d web --build\ndocker compose -f docker-compose.e2e.yml run -w /app --build app true'
    run pullupany
    matches 'case 105: up, run and create --build are counted whatever their --pull' "${OUT}" '^  builds without pull: 6$'
    for l in 1 2 3 4 5 6; do
        matches "case 105: line ${l} builds through --build" "${OUT}" "^NOTE: ${WORK}/pullupany: scripts/e2e\.sh:${l} ${UPBUILD}, ${NOTE_TAIL}"
    done
    equals  'case 105: exit code' "${RC}" "${BASE_RC}"
    pull_fixture pullrunword $'docker compose -f docker-compose.e2e.yml run --rm app sh -c "make --build"\ndocker compose -f docker-compose.e2e.yml run --rm -w /app app make --build\ndocker compose -f docker-compose.e2e.yml run --pull always -e X=1 app true --build\ndocker compose -f docker-compose.e2e.yml up -d --pull always'
    run pullrunword
    lacks   'case 106: a --build in a run'"'"'s command, or an option'"'"'s value skipped, is no NOTE' "${OUT}" '^NOTE:'
    matches 'case 106: counted as none' "${OUT}" '^  builds without pull: 0$'
    equals  'case 106: exit code' "${RC}" "${BASE_RC}"
    runat 2026-12-11 pullbuild
    matches 'case 102: the day before, still a NOTE' "${OUT}" "^NOTE: ${WORK}/pullbuild: scripts/e2e\.sh:1 builds without --pull, ${NOTE_TAIL}"
    lacks   'case 102: and no FAIL' "${OUT}" '^FAIL|^gate-image-tags: [0-9]+ gate build'
    equals  'case 102: exit code' "${RC}" "${BASE_RC}"
    for d in 2026-12-12 2027-01-01; do
        runat "${d}" pullbuild
        matches "case 103: ${d} the same build is a FAIL naming the app and the call" "${OUT}" \
            "^FAIL ${WORK}/pullbuild: scripts/e2e\.sh:1 builds without --pull, ${NOTE_TAIL}"
        lacks   "case 103: ${d} not a NOTE" "${OUT}" '^NOTE:'
        matches "case 103: ${d} still counted" "${OUT}" '^  builds without pull: 1$'
        matches "case 103: ${d} summed" "${OUT}" '^gate-image-tags: 1 gate build\(s\) do not pull their base \(T9/S8, card 1400\)$'
        equals  "case 103: ${d} exit code" "${RC}" 1
        runat "${d}" pullchose
        matches "case 103: ${d} a chosen --pull is a FAIL too" "${OUT}" "^FAIL ${WORK}/pullchose: scripts/e2e\.sh:3 builds with a --pull that chose not to pull, "
        equals  "case 103: ${d} chosen exit code" "${RC}" 1
        runat "${d}" pullvalvar
        matches "case 103: ${d} could-not-tell is a FAIL too" "${OUT}" "^FAIL ${WORK}/pullvalvar: scripts/e2e\.sh:1 builds, and this check could not tell"
        equals  "case 103: ${d} could-not-tell exit code" "${RC}" 1
        runat "${d}" pullallow
        lacks   "case 103: ${d} builds that pull are no FAIL" "${OUT}" '^FAIL'
        equals  "case 103: ${d} pulling exit code" "${RC}" "${BASE_RC}"
    done
    for d in 2026/12/12 2026-12-1 '' 'today'; do
        runat "${d}" pullbuild
        matches "case 104: GATE_IMAGE_TAGS_TODAY=[${d}] fails loud" "${OUT}" '^gate-image-tags: GATE_IMAGE_TAGS_TODAY is not YYYY-MM-DD: '
        equals  "case 104: [${d}] exit code" "${RC}" 2
    done
}

# --- 148-162. cards 761, 762, 1254 and 1838: what the line reader reads as bash does, or refuses
# $1 case, $2 project, $3 the e2e.sh text, $4 prod|ok|note|unread, $5 the line, $6 the unread reason,
# $7 the text of a scripts/lib/gate/e2e-env.sh the fixture may source, $8 of a second.sh beside it
reader_only() { case "${GATE_IMAGE_TAGS_ONLY:-reader}" in reader|"$1") return 0 ;; *) return 1 ;; esac; }
reader_case() {
    reader_only "$1" || return 0
    service "$2" docker-compose.yml    'x/app:latest' build
    service "$2" docker-compose.ci.yml 'x/app:ci' build
    gate_script "$2" e2e.sh "$3"
    [ -z "${7:-}" ] || { mkdir -p "${WORK}/$2/scripts/lib/gate"; printf '%s\n' "$7" >"${WORK}/$2/scripts/lib/gate/e2e-env.sh"; }
    [ -z "${8:-}" ] || printf '%s\n' "$8" >"${WORK}/$2/scripts/lib/gate/second.sh"
    run "$2"
    case "$4" in
        prod)
            matches "case $1: $2 builds the production tag" "${OUT}" \
                "FAIL .*: the gate run at scripts/e2e\\.sh:$5 builds image tag x/app:latest"
            equals  "case $1: $2 exit code" "${RC}" 1 ;;
        unread)
            matches "case $1: $2 is refused, and says why" "${OUT}" "unread -f values: .*$6 in scripts/e2e\\.sh:$5(;|\$)"
            equals  "case $1: $2 exit code" "${RC}" 1 ;;
        note)
            matches "case $1: $2 builds without --pull, and says so" "${OUT}" "^NOTE: .*: scripts/e2e\\.sh:$5 builds without --pull, "
            equals  "case $1: $2 exit code" "${RC}" 0 ;;
        ok)
            matches "case $1: $2 passes" "${OUT}" '^ok '
            lacks   "case $1: $2 has nothing refused, unjudged or unpulled" "${OUT}" '^(FAIL|NOTE)|unread -f|unjudged calls|^awk'
            [ -z "${5:-}" ] || matches "case $1: $2 is judged at line $5" "${OUT}" "gate runs: .*\\(scripts/e2e\\.sh:$5, [-A-Za-z_]+\\) builds x/app:ci"
            equals  "case $1: $2 exit code" "${RC}" 0 ;;
        *) fail "case $1: $2 names no verdict this suite knows: [$4]" ;;
    esac
}
PROD='docker compose -f docker-compose.yml build --pull app'
GATE='docker compose -f docker-compose.ci.yml build --pull app'
# shellcheck disable=SC2016,SC2006  # the fixtures are scripts, not this one's expansion
reader_cases() {
    # 148: << inside arithmetic or ${ } shifts; a $(( that is a subshell still holds here-documents.
    reader_case 148 shiftsub $'x=$((a<<b))\n'"${PROD}" prod 2
    reader_case 148 shiftsubok $'x=$((a<<b))\n'"${GATE}" ok 2
    reader_case 148 shiftcmd $'(( a<<b ))\n'"${PROD}" prod 2
    reader_case 148 shiftquoted $'echo "$((a<<b))"\n'"${PROD}" prod 2
    reader_case 148 shiftbrace $'echo ${x:0:a<<b}\n'"${PROD}" prod 2
    reader_case 148 bracehash $'echo ${x:- #}\n'"${GATE}" ok 2
    reader_case 148 shiftlines $'x=$(( (a)\n  <<b ))\n'"${PROD}" prod 3
    reader_case 148 shiftparen $'x=$(( ")" + \')\' + \\) <<b ))\n'"${PROD}" prod 2
    reader_case 148 subshelldoc $'x=$((cat <<EOF) | cat\n'"${PROD}"$'\nEOF\n)' ok
    reader_case 148 subshellcmd $'((cat <<EOF) | cat\n'"${PROD}"$'\nEOF\n)' ok
    reader_case 148 docinshift $'x=$(( $(cat <<EOF\n'"${PROD}"$'\nEOF\n) + 1 ))' ok
    reader_case 148 docinbrace $'x=${y:-$(cat <<EOF\n'"${PROD}"$'\nEOF\n)}' ok
    # A case pattern's ) closes no $( ): the apostrophe in the body must not open a quote over line 5.
    reader_case 148 docincase $'x=${y:-$(case x in x) cat <<EOF\nit\'s\nEOF\n;; esac)}\n'"${PROD}"$'\nf() {\n  # don\'t\n  true\n}' prod 5
    reader_case 148 caseparen $'x=${y:-$(case x in x) (true) ;; esac; cat <<EOF)}\nit\'s\nEOF\n'"${GATE}" unread 1 'a here-document whose \$\( \) opens or closes before its body'
    reader_case 148 quotedthenplain $'echo "$(true)"\nx=$(true)\n'"${GATE}" ok 3
    reader_case 148 caseended $'x=$(case x in x) ;; esac)\ny=$(true)\n'"${GATE}" ok 3

    # 149: only the exact delimiter closes a here-document, and only <<- drops tabs.
    reader_case 149 indented $'cat <<EOF\n  EOF\n'"${PROD}"$'\nEOF' ok
    reader_case 149 tabbed $'cat <<EOF\n\tEOF\n'"${PROD}"$'\nEOF' ok
    reader_case 149 trailing $'cat <<EOF\nEOF \n'"${PROD}"$'\nEOF' ok
    reader_case 149 exact $'cat <<EOF\n  EOF\nEOF\n'"${PROD}" prod 4
    reader_case 149 dashtab $'cat <<-EOF\n\t\tEOF\n'"${PROD}" prod 3
    reader_case 149 dashblank $'cat <<-EOF\n  EOF\n'"${PROD}"$'\n\tEOF' ok

    # 150: a delimiter is a shell word; bodies follow the line that ends the command, in order.
    reader_case 150 spaced $'cat <<"END OF"\n'"${PROD}"$'\nEND OF' ok
    reader_case 150 spacedend $'cat <<\'END OF\'\nx\nEND OF\n'"${PROD}" prod 4
    reader_case 150 hyphen $'cat <<EOF-1\nEOF\n'"${PROD}"$'\nEOF-1' ok
    reader_case 150 digit $'cat << 2\n'"${PROD}"$'\n2' ok
    reader_case 150 escaped $'cat <<E\\OF\nx\nEOF\n'"${PROD}" prod 4
    reader_case 150 quotesc $'cat <<"a\\"b"\nx\na"b\n'"${GATE}" ok 4
    reader_case 150 twodocs $'cat <<A - 3<<B\nB\n'"${PROD}"$'\nA\n'"${PROD}"$'\nB' ok
    reader_case 150 continued $'cat <<EOF && \\\n'"${PROD}"$'\nx\nEOF' prod 1
    reader_case 150 quotespan $'cat <<EOF - "/dev/null\nx"; '"${PROD}"$'\nx\nEOF' prod 2
    reader_case 150 computed $'cat <<E$(x)\nx\nE$(x)\n'"${GATE}" unread 1 'a here-document delimiter this reader cannot read'
    reader_case 150 noword $'cat <<\n'"${GATE}" unread 1 'a here-document delimiter this reader cannot read'
    reader_case 150 openquote $'cat <<E\'OF\n'"${GATE}" unread 1 'a here-document delimiter this reader cannot read'

    # 151: what never closes, or closes where bash versions differ, is refused and not passed.
    reader_case 151 neverclosed $'cat <<EOF\n'"${PROD}" unread 1 'a here-document this reader never saw close'
    reader_case 151 closed $'cat <<EOF\n'"${PROD}"$'\nEOF' ok
    reader_case 151 lastline 'cat <<EOF \' unread 1 'a here-document this reader never saw close'
    reader_case 151 parenclosed $'x=$(cat <<EOF\nhi\nEOF)\n'"${PROD}"$'\nEOF\n)' unread 3 'a here-document its \$\( \) may close, which bash versions read differently'
    reader_case 151 parenplain $'cat <<EOF\nEOF)\nEOF\n'"${GATE}" ok 4
    reader_case 151 outlived $'x=$(cat <<EOF)\n'"${PROD}"$'\nEOF' unread 1 'a here-document whose \$\( \) opens or closes before its body'
    reader_case 151 openbrace $'echo ${x\n'"${GATE}" unread 1 'a \$\( \), \$\{ \} or \[ \] this reader never saw close'

    # 152: in $'"'"'…'"'"' a backslash escapes a quote.
    reader_case 152 ansiquote "x=\$'it\\'s'"$'\n'"${PROD}"$'\necho \'x\'' prod 2
    reader_case 152 ansiquoteok "x=\$'it\\'s'"$'\n'"${GATE}"$'\necho \'x\'' ok 2

    # 153: a backtick substitution is read as $( ) is, nested ones too.
    reader_case 153 tick "x=\`${PROD}\`" prod 1
    reader_case 153 tickok "x=\`${GATE}\`" ok 1
    reader_case 153 tickquoted "echo \"\`${PROD}\`\"" prod 1
    reader_case 153 tickquotedok "echo \"\`${GATE}\`\"" ok 1
    reader_case 153 ticknested "x=\`echo \\\`${PROD}\\\`\`" prod 1
    reader_case 153 ticknestedok "x=\`echo \\\`${GATE}\\\`\`" ok 1
    reader_case 153 tickescquote "echo \"\`echo \\\" # \\\"; ${GATE}\`\"" ok 1
    reader_case 153 ticklines $'x=`echo \\`echo a\\`\necho \\`'"${PROD}"$'\\`\necho \\`echo c\\`\n`' prod 1
    reader_case 153 tickfile 'x=`COMPOSE_FILE=docker-compose.yml docker compose build --pull app`' prod 1
    reader_case 153 tickfileok 'x=`COMPOSE_FILE=docker-compose.ci.yml docker compose build --pull app`' ok 1
    reader_case 153 tickparen $'x=`(cat <<EOF\n'"${PROD}"$'\nEOF\n)`' ok
    reader_case 153 tickbackslash $'x=`echo \\\\`\n'"${GATE}" ok 2
    reader_case 153 tickprose "echo 'run \`x' \"\\\`y\" \\\`z # \`"$'\n'"${GATE}" ok 2

    # 154: a backtick shape the reader cannot follow is refused.
    reader_case 154 tickopen "x=\`${GATE}" unread 1 'a backtick this reader never saw close'
    reader_case 154 tickcomment "x=\`true # c\`; ${GATE}" unread 1 'a comment inside backticks, which ends where they close'
    reader_case 154 tickcommentok "x=\`true\`; ${GATE} # c" ok 1
    reader_case 154 tickbody $'cat <<EOF\n`echo\n'"${PROD}"$'`\nEOF' unread 3 'a call in backticks inside a here-document, which this reader does not read'
    reader_case 154 tickbodydc $'cat <<EOF\n`dc build`\nEOF' unread 2 'a call in backticks inside a here-document, which this reader does not read'
    reader_case 154 tickbodytwo $'cat <<EOF\na lone ` here\nEOF\ncat <<EOF\nsee docker\nEOF' ok
    reader_case 154 tickbodyquoted $'cat <<\'EOF\'\n`'"${PROD}"$'`\nEOF' ok
    reader_case 154 tickbodyescaped $'cat <<EOF\n\\`'"${PROD}"$'\\` `ls`\nEOF' ok

    # 155: a compose helper is read from the file that defines it, or its build is refused.
    local src='. "$(dirname "$0")/lib/gate/e2e-env.sh"'
    local env='E2E_FILE="${ROOT}/docker-compose.ci.yml"
dc() { docker compose -p "${E2E_PROJECT}" -f "${E2E_FILE}" "$@"; }'
    local none='a build through dc, which nothing read above this line defines as a compose call'
    local part='scripts/lib/gate/e2e-env\.sh, sourced here, which this reader can read only in part, before a call that may build'
    local root='ROOT="$(cd "$(dirname "$0")/.." && pwd)"
'
    reader_case 155 libnopull "${root}${src}"$'\ndc build app' note 3 '' "${env}"
    reader_case 155 libpull "${root}${src}"$'\ndc build --pull app' ok 3 '' "${env}"
    reader_case 155 libprod "${root}${src}"$'\ndc build --pull app' prod 3 '' "${env/.ci/}"
    reader_case 155 libtwodeep "${src}"$'\ndc build app' note 2 '' 'dc() {
    docker compose -f docker-compose.ci.yml "$@"
}'
    reader_case 155 libsameline '. scripts/lib/gate/e2e-env.sh && dc build --pull app' unread 1 "${none}" 'dc() { docker compose -f docker-compose.ci.yml "$@"; }'
    reader_case 155 libarray "${src}"$'\n"${DC[@]}" build --pull app' prod 2 '' 'F=docker-compose.yml
DC=(docker compose -f "${F}")'
    reader_case 155 libchain "${src}"$'\ndc build app' note 2 '' 'DC=(docker compose -f docker-compose.ci.yml)
dc() { "${DC[@]}" "$@"; }'
    reader_case 155 ownchain $'DC=(docker compose -f docker-compose.yml)\ndc() { "${DC[@]}" "$@"; }\ndc build --pull app' prod 3
    reader_case 155 libprefix "${src}"$'\ndc build --pull app' ok 2 '' 'dc() { COMPOSE_FILE=docker-compose.ci.yml docker compose "$@"; }'
    reader_case 155 libprefixtwo "${src}"$'\ndc build --pull app' prod 2 '' 'dc() { COMPOSE_FILE=docker-compose.ci.yml:docker-compose.yml docker compose "$@"; }'
    reader_case 155 libenv "${src}"$'\ndc build --pull app' unread 2 'an env option before its call' 'dc() { env -i docker compose -f docker-compose.ci.yml "$@"; }'
    reader_case 155 libarrword "${src}"$'\ndc build --pull app' unread 2 'an array word among its compose options' 'dc() { docker compose -f docker-compose.ci.yml --profile "${X[@]}" "$@"; }'
    reader_case 155 libunread "${src}"$'\ndc build --pull app' unread 2 '"\$\{E2E_DIR\}/docker-compose.ci.yml" \(under a directory only the environment names\)' \
        'dc() { docker compose -f "${E2E_DIR}/docker-compose.ci.yml" "$@"; }'
    reader_case 155 libunreadexec "${src}"$'\ndc exec -T app true\ndc down' ok '' '' 'dc() { docker compose -f "${E2E_DIR}/docker-compose.ci.yml" "$@"; }'
    reader_case 155 libmaybe "${src}"$'\nif [ -n "${X}" ]; then\ndc() { docker compose -f docker-compose.ci.yml "$@"; }\nfi\ndc build --pull app' \
        unread 5 'dc \(more than one file set is possible above this line\)' 'dc() { docker compose -f docker-compose.yml "$@"; }'
    reader_case 155 libopendoc "${src}"$'\ndocker compose build --pull app' unread 1 "${part}" $'cat <<EOF\nCOMPOSE_FILE=x'
    reader_case 155 libfirstbad $'. ./missing.sh\ndocker compose build --pull app\n'"${src}" unread 2 'COMPOSE_FILE, which .*missing\.sh \(sourced at line 1\) may set' $'cat <<EOF\nCOMPOSE_FILE=x'
    reader_case 155 undefined 'dc build --pull app' unread 1 "${none}"
    reader_case 155 undefinedup 'dc --profile e2e up -d --build' unread 1 "${none}"
    reader_case 155 undefinedfile 'dc -f docker-compose.ci.yml build --pull' unread 1 "${none}"
    reader_case 155 undefinedidle $'dc up -d\ndc exec app npm run build\necho dc build\nabc build\nmake X=1 dc build' ok
    reader_case 155 ownbuild $'compose() { docker compose -f docker-compose.ci.yml build --pull "$1"; }\ncompose build' ok 1
    reader_case 155 libenvodd "${src}"$'\ndc build --pull app' unread 2 'an env option before its call' 'dc() { env --chdir=x docker compose -f docker-compose.ci.yml "$@"; }'
    reader_case 155 afterif "${src}"$'\nif dc build a; then :; elif ! dc build b; then :; fi\nwhile dc build c; do :; done\nuntil dc build d; do :; done\ntime dc build e' note 5 '' "${env/\$\{ROOT\}\//}"
    ! reader_only 155 || matches 'case 155: afterif has five builds, one after each keyword' "${OUT}" '^  builds without pull: 5$'
    reader_case 155 afterassign "${src}"$'\nA=1 B=2 dc build app' note 2 '' "${env/\$\{ROOT\}\//}"

    # 156: a deploy lib seam name written in pieces is still a write (card 761).
    reader_only 156 || return 0
    local n=0 want text
    while IFS='|' read -r want text; do
        n=$((n + 1))
        printf '%b\n' "${text}" >"${WORK}/seam.sh"
        BLOCK='' awk -v helper=0 -f "${SCRIPT_DIR}/gate-image-tags.d/deploy-lib-reads-only.awk" "${WORK}/seam.sh"; RC=$?
        equals "case 156.${n}: [${text}] exit code" "${RC}" "${want}"
    done <<'SEAMS'
1|eval DEPLOY\\_LIB_HARNESS=deploy-lib-test
1|declare "DEPLOY_"'LIB'=scripts/vendor
1|declare $'DEPLOY_'LIB=scripts/vendor
1|eval DEPLOY$1_LIB=scripts/vendor
1|eval DEPLOY${1}_LIB$@_HARNESS=x
1|DEPLOY_\\\nLIB=scripts/vendor
1|x=1 \\\nDEPLOY_LIB_\\\nHARNESS=x
1|# a comment\\\nDEPLOY\\\n_LIB=scripts/vendor
1|echo a\\\\\nDEPLOY\\\n_LIB=scripts/vendor
1|DEPLOY\\_LIB=scripts/vendor \\
1|eval $'x=1\\n'DEPLOY_LIB=scripts/vendor
0|. "$DEPLOY_LIB/files.sh"
0|. "${DEPLOY_LIB}"/files.sh \\\n  "$1"
0|DEPLOY\\_LIB_DIR=x MY_"DEPLOY"_LIB=y
0|DEPLOY \\\n_LIB=x
0|DEPLOY\\\\\n_LIB=x
SEAMS
}

# $1 awk file, $2 a condition or nothing, $3 the file its refusal names: that awk dies in a copy of the check
dead_awk() {
    local d
    d="$(mktemp -d "${WORK}/dead.XXXXXX")"
    cp -r -- "${SCRIPT_DIR}/gate-image-tags.d" "${d}/"
    printf '\nBEGIN { %s print "" > "/nonexistent-dir/x" }\n' "$2" >>"${d}/gate-image-tags.d/$1"
    sed "s|${CENTRAL_AWK}|${d}/gate-image-tags.d/|g" "${CHECK}" >"${d}/check.sh"
    OUT="$(bash -- "${d}/check.sh" "${WORK}/deadawk" 2>&1)"; RC=$?
    matches "case 161: $1 [$2] stops, and the check says so" "${OUT}" "awk stopped before the end of ${WORK}/deadawk/$3 "
    equals  "case 161: $1 [$2] exit code" "${RC}" 2
}

# shellcheck disable=SC2016  # the fixtures are scripts, not this one's expansion
order_cases() {
    local src='. "$(dirname "$0")/lib/gate/e2e-env.sh"' nl=$'\n' n=0 name pre post text
    local ci='docker compose -f docker-compose.ci.yml "$@"; }' prod='docker compose -f docker-compose.yml "$@"; }'
    local call='dc build --pull app' split='dc \(more than one file set is possible above this line\)'
    local two='takes more than one value above this line\)'
    local part='scripts/lib/gate/e2e-env\.sh, sourced here, which this reader can read only in part, before a call that may build'
    local own='compose() { docker compose -f docker-compose.ci.yml build --pull "$1"; }'
    local tick='a call in backticks inside a here-document, which this reader does not read'
    local lib="E2E_FILE=docker-compose.ci.yml${nl}dc() { docker compose -f \"\${E2E_FILE}\" \"\$@\"; }"

    # 157: a case after any word a command follows is a case, so its pattern's ) closes no $( ).
    while IFS='|' read -r name pre post; do
        reader_case 157 "kw${name}" "x=\${y:-\$(${pre} case x in x) cat <<EOF${nl}it's${nl}EOF${nl};; esac${post})}${nl}${PROD}${nl}f() {${nl}  # don't${nl}  true${nl}}" prod 5
    done <<'KEYWORDS'
then|if a; then|; fi
do|while a; do|; done
else|if a; then b; else|; fi
elif|if a; then b; elif|; then c; fi
if|if|; then c; fi
while|while|; do c; done
until|until|; do c; done
bang|!|
time|time|
timep|time -p|
coproc|coproc|
fn|f()|
KEYWORDS
    reader_case 157 kwquoted "x=\"\$(if case a in a) true ;; esac; then ${PROD}; fi)\"" prod 1
    reader_case 157 kwglued $'x=$(docase x)\n'"${GATE}" ok 2
    reader_case 157 kwsuffix $'x=$(undo case x)\n'"${GATE}" ok 2

    # 158: other shifts, lines a \ joins in a here-document, its backticks, and a quote left open.
    reader_case 158 dollarbracket $'x=$[1<<2]\n'"${GATE}" ok 2
    reader_case 158 dollarbracketprod $'x=$[1<<2]\n'"${PROD}" prod 2
    reader_case 158 dollarnested $'x=$[ a[0]<<2 ]\n'"${GATE}" ok 2
    reader_case 158 arrsubs $'a[1<<2]=x\n'"${GATE}" ok 2
    reader_case 158 arrsubsprod $'a[1<<2]=x\n'"${PROD}" prod 2
    reader_case 158 arrsubsif $'if a[1<<2]=x; then :; fi\n'"${GATE}" ok 2
    reader_case 158 arrsubsafter $'b=1 c[0]=2 a[1<<2]=x\n'"${GATE}" ok 2
    reader_case 158 arrsubsarm $'case x in x) a[1<<2]=x;; esac\n'"${GATE}" ok 2
    reader_case 158 bracketword $'cat a[1<<2]\n'"${PROD}"$'\n2]' ok
    reader_case 158 bracketalone $'echo [ <<EOF ]\n'"${PROD}"$'\nEOF' ok
    reader_case 158 arrsubsappend $'b+=1 a[1<<2]=x\n'"${GATE}" ok 2
    reader_case 158 bracketopen $'x=$[1\n'"${GATE}" unread 1 'a \$\( \), \$\{ \} or \[ \] this reader never saw close'
    reader_case 158 docjoin $'cat <<EOF\nfoo \\\nEOF\nit\'s\nEOF\n'"${PROD}"$'\necho \'x\'' prod 6
    reader_case 158 docjoinopen $'cat <<EOF\nfoo \\\nEOF\nit\'s\nEOF\n'"${PROD}" prod 6
    reader_case 158 docjoinsplit $'cat <<EOF\nx\nEO\\\nF\n'"${PROD}"$'\ncat <<EOF\ny\nEOF' prod 5
    reader_case 158 docjoineven $'cat <<EOF\nfoo \\\\\nEOF\n'"${PROD}" prod 4
    reader_case 158 docjoinquoted $'cat <<\'EOF\'\nfoo \\\nEOF\n'"${PROD}" prod 4
    reader_case 158 docjointab $'cat <<-EOF\nEO\\\n\tF\n'"${PROD}"$'\nEOF' ok
    reader_case 158 docjointick $'cat <<EOF\n`d\\\nc build`\nEOF' unread 3 "${tick}"
    reader_case 158 doctickname $'cat <<EOF\n`e2e_dc build app`\nEOF' unread 2 "${tick}"
    reader_case 158 doctickhelper "${src}"$'\ncat <<EOF\n`e2e build app`\nEOF' unread 3 "${tick}" "e2e() { ${prod}"
    reader_case 158 doctickarr "${src}"$'\ncat <<EOF\n`"${RUN[@]}" build app`\nEOF' unread 3 "${tick}" 'RUN=(docker compose -f docker-compose.yml)'
    reader_case 158 doctickstr $'RUN="docker compose"\ncat <<EOF\n`$RUN build app`\nEOF' unread 3 "${tick}"
    reader_case 158 doctickdocker $'cat <<EOF\n`docker build .`\nEOF' unread 2 "${tick}"
    reader_case 158 doctickcf $'cat <<EOF\n`COMPOSE_FILE=x ./up.sh`\nEOF' unread 2 "${tick}"
    reader_case 158 doctickother $'cat <<EOF\n`abdc build` `dcx build` `composer install`\nEOF\n'"${GATE}" ok 4
    reader_case 158 quoteopen "${GATE}"$'\necho \'x\n' unread 2 'a quote this reader never saw close'
    reader_case 158 dquoteopen "${GATE}"$'\necho "x\ny' unread 2 'a quote this reader never saw close'
    reader_case 158 ansiopen "${GATE}"$'\necho $\'x\\\'' unread 2 'a quote this reader never saw close'
    reader_case 158 quoteresumed $':\necho "$(echo \'a\'\necho \'b\')\n'"${GATE}" unread 2 'a quote this reader never saw close'

    # 159: where a sourced file's order against the script is unclear, a helper's build is refused.
    reader_case 159 partlib "${src}${nl}${call}" unread 1 "${part}" "${lib}${nl}cat <<EOF${nl}E2E_FILE=docker-compose.yml"
    reader_case 159 partcf "${src}${nl}${call}" unread 1 "${part}" "export COMPOSE_FILE=docker-compose.ci.yml${nl}dc() { docker compose \"\$@\"; }${nl}cat <<EOF"
    reader_case 159 parttick "${src}${nl}${call}" unread 1 "${part}" "${lib}${nl}cat <<EOF${nl}\`dc build\`${nl}EOF"
    reader_case 159 partinfn "main() { ${GATE}; }${nl}${src}${nl}main" unread 2 "${part}" 'cat <<EOF'
    reader_case 159 partidle "${src}${nl}dc ps${nl}dc down" ok '' '' "${lib}${nl}cat <<EOF"
    reader_case 159 partbelow "${GATE}${nl}${src}" ok 1 '' 'cat <<EOF'
    reader_case 159 subsinlib "${src}${nl}${call}" prod 2 '' "${lib}${nl}a[1<<2]=x${nl}E2E_FILE=docker-compose.yml"
    reader_case 159 prefixcall "${src}${nl}E2E_FILE=docker-compose.yml ${call}" unread 2 'dc \(more than one file set is possible: this call sets E2E_FILE\)' "${lib}"
    reader_case 159 prefixother "${src}${nl}OTHER=docker-compose.yml ${call}" ok 2 '' "${lib}"
    reader_case 159 varafter "E2E_FILE=docker-compose.yml${nl}${src}${nl}${call}" unread 3 "E2E_FILE ${two}" "${lib}"
    reader_case 159 varbefore "${src}${nl}E2E_FILE=docker-compose.yml${nl}${call}" unread 3 "E2E_FILE ${two}" "${lib}"
    reader_case 159 varbelow "${src}${nl}main() { ${call}; }${nl}E2E_FILE=docker-compose.yml${nl}main" unread 2 "E2E_FILE ${two}" "${lib}"
    reader_case 159 varsame "E2E_FILE=docker-compose.ci.yml${nl}${src}${nl}${call}" ok 3 '' "${lib}"
    reader_case 159 varonefile "${src}${nl}${call}" ok 2 '' "E2E_FILE=docker-compose.yml${nl}${lib}"
    reader_case 159 nestorder "${src}${nl}${call}" unread 2 "E2E_FILE ${two}" ". \"\$(dirname \"\$0\")/second.sh\"${nl}${lib}" 'E2E_FILE=docker-compose.yml'
    reader_case 159 arrayorder "${src}${nl}\"\${DC[@]}\" build --pull app" unread 2 "F ${two}" "F=docker-compose.yml${nl}DC=(docker compose -f \"\${F}\")${nl}F=docker-compose.ci.yml"
    reader_case 159 cforder "export COMPOSE_FILE=docker-compose.yml${nl}${src}${nl}${call}" unread 3 'COMPOSE_FILE \(more than one file set is possible: more than one file assigns it\)' \
        "export COMPOSE_FILE=docker-compose.ci.yml${nl}dc() { docker compose \"\$@\"; }"
    reader_case 159 cforderdown "export COMPOSE_FILE=docker-compose.yml${nl}${src}${nl}dc down" ok '' '' "export COMPOSE_FILE=docker-compose.ci.yml${nl}dc() { docker compose \"\$@\"; }"
    reader_case 159 libreplaced "${src}${nl}dc() { ${ci}${nl}${call}" unread 3 "${split}" "dc() { ${prod}"
    reader_case 159 libreplaceddown "${src}${nl}dc() { ${ci}${nl}dc down" ok '' '' "dc() { ${prod}"
    reader_case 159 libtwice "${src}${nl}${src}${nl}${call}" ok 3 '' "${lib}"
    reader_case 159 andredef "${src}${nl}true && dc() { ${prod}${nl}${call}" unread 3 "${split}" "dc() { ${ci}"
    reader_case 159 wordredef "${src}${nl}true && function dc { ${prod}${nl}${call}" unread 3 "${split}" "dc() { ${ci}"
    reader_case 159 libandredef "${src}${nl}${call}" unread 2 "${split}" "dc() { ${ci}${nl}true && dc() { ${prod}"
    reader_case 159 arrayredef "${src}${nl}true && DC=(docker compose -f docker-compose.yml)${nl}\"\${DC[@]}\" build --pull app" unread 3 "DC ${split#dc }" 'DC=(docker compose -f docker-compose.ci.yml)'
    reader_case 159 oneline "dc() { ${ci}${nl}if true; then dc() { ${prod}; fi${nl}${call}" unread 3 "${split}"
    reader_case 159 fnreaduse "dc() { docker compose -f docker-compose.ci.yml up -d; }${nl}${src}${nl}${call}" unread 3 'a build through dc, which nothing read above this line defines as a compose call' "if true; then dc() { ${prod}; fi"
    reader_case 159 lowerredef "${src}${nl}main() { ${call}; }${nl}dc() { ${prod}${nl}main" unread 2 "${split}" "dc() { ${ci}"
    reader_case 159 ownlower "dc() { ${ci}${nl}main() { ${call}; }${nl}dc() { ${prod}${nl}main" unread 2 "${split}"
    reader_case 159 ownbelow "dc() { ${ci}${nl}${call}${nl}dc() { ${prod}" ok 2
    reader_case 159 lowerdef "main() { ${call}; }${nl}dc() { ${ci}${nl}main" ok 1
    reader_case 159 lowerdeflines "main() {${nl}  ${call}${nl}}${nl}dc() { ${prod}${nl}main" prod 2
    reader_case 159 lowerbuild "main() { compose build; }${nl}compose() { docker compose -f docker-compose.ci.yml build --pull \"\$1\"; }${nl}main" ok 2
    reader_case 159 lowerdefmain "main() {${nl}  ${call}${nl}}${nl}dc() { ${ci}${nl}main" ok 2
    reader_case 159 lowerdefhyphen "run-it() {${nl}  ${call}${nl}}${nl}dc() { ${ci}${nl}run-it" ok 2
    reader_case 159 ownlowerhyphen "dc() { ${ci}${nl}run-it() { ${call}; }${nl}dc() { ${prod}${nl}run-it" unread 2 "${split}"
    reader_case 159 ownlowerword "dc() { ${ci}${nl}function run-it { ${call}; }${nl}dc() { ${prod}${nl}run-it" unread 2 "${split}"
    reader_case 159 lowerunread "main() { ${call}; }${nl}dc() { ${ci}${nl}true && dc() { ${prod}${nl}main" unread 1 "${split}"
    reader_case 159 liblater "${src}${nl}${call}${nl}dc() { ${prod}" unread 2 "${split}" "dc() { ${ci}"
    reader_case 159 ownunreadbelow "dc() { ${ci}${nl}${call}${nl}true && dc() { ${prod}" ok 2
    reader_case 159 owntwicebelow "dc() { ${ci}${nl}dc() { ${ci}${nl}${call}${nl}true && dc() { ${prod}" ok 3
    reader_case 159 funcword "function dc() { ${ci}${nl}echo function dc${nl}${call}" ok 3
    reader_case 159 arrayempty "DC=(docker compose -f docker-compose.ci.yml)${nl}false && DC=()${nl}\"\${DC[@]}\" build --pull app" ok 3
    reader_case 159 arrayother "DC=(docker compose -f docker-compose.ci.yml)${nl}false && DC=(true)${nl}\"\${DC[@]}\" build --pull app" ok 3
    reader_case 159 arraydeclare "${src}${nl}declare -a DC=(docker compose -f docker-compose.yml)${nl}\"\${DC[@]}\" build --pull app" unread 3 "DC ${split#dc }" 'DC=(docker compose -f docker-compose.ci.yml)'
    reader_case 159 arraylocal "${src}${nl}main() {${nl}  local DC=(docker compose -f docker-compose.yml)${nl}  \"\${DC[@]}\" build --pull app${nl}}${nl}main" unread 4 "DC ${split#dc }" 'DC=(docker compose -f docker-compose.ci.yml)'
    reader_case 159 arraystring "${src}${nl}C='docker compose'${nl}F=docker-compose.ci.yml${nl}if [ -n \"\$X\" ]; then${nl}  RUN=(\$C -f \$F)${nl}fi${nl}\"\${RUN[@]}\" build --pull app" unread 7 "RUN ${split#dc }" 'true && RUN=(docker compose -f docker-compose.yml)'
    reader_case 159 cfsame "export COMPOSE_FILE=docker-compose.yml${nl}${src}${nl}dc() { docker compose \"\$@\"; }${nl}${call}" unread 4 'COMPOSE_FILE \(more than one file set is possible: more than one file assigns it\)' \
        "export COMPOSE_FILE=docker-compose.ci.yml${nl}dc() { docker compose \"\$@\"; }"
    reader_case 159 varexported "${src}${nl}export E2E_FILE${nl}${call}" ok 3 '' "E2E_FILE=docker-compose.yml${nl}${lib}"
    reader_case 159 prefixstale "${src}${nl}dc down${nl}E2E_FILE=docker-compose.yml e2e build --pull app" ok 3 '' "${lib}${nl}e2e() { ${ci}"
    reader_case 159 prefixunset "${src}${nl}env -u F \"\${DC[@]}\" build --pull app" ok 2 '' "F=docker-compose.ci.yml${nl}DC=(docker compose -f \"\${F}\")"
    reader_case 159 owncallafter "${src}${nl}${call}${nl}G=docker-compose.ci.yml${nl}docker compose -f \"\${G}\" build --pull app" ok 2 '' "G=docker-compose.yml${nl}${lib}"
    reader_case 159 owncallaftercf "${src}${nl}${call}${nl}G=docker-compose.ci.yml${nl}docker compose -f \"\${G}\" build --pull app" ok 2 '' \
        "G=docker-compose.yml${nl}export COMPOSE_FILE=docker-compose.ci.yml${nl}dc() { docker compose \"\$@\"; }"
    reader_case 159 partinfnlines "main() {${nl}  ${GATE}${nl}}${nl}${src}${nl}main" unread 4 "${part}" 'cat <<EOF'
    reader_case 159 fnreadtwo "if true; then${nl}${own}${nl}else${nl}${own}${nl}fi${nl}compose build" ok 2
    reader_case 159 libbuilds "${src}${nl}dc() { ${ci}${nl}${call}" unread 3 "${split}" "dc() { ${PROD}; }"
    reader_case 159 arraycf "${src}${nl}export COMPOSE_FILE=docker-compose.yml${nl}export COMPOSE_FILE=docker-compose.ci.yml${nl}\"\${DC[@]}\" build --pull app" ok 4 '' 'DC=(docker compose)'

    # 160: a build through a helper nothing read defines is refused, however it is spelled.
    while IFS='|' read -r name text; do
        n=$((n + 1))
        reader_case 160 "undef${n}" "${text}" unread 1 "a build through ${name}, which nothing read above this line defines as a compose call"
    done <<'SPELLINGS'
dc|dc "${ARGS[@]}" build app
dc|dc $ARGS build app
dc|dc -p x "build" app
dc|dc bu\ild app
dc|dc {build,x} app
dc|dc >x 2>&1 build app
dc|"dc" build app
dc|\dc build app
dc|>/dev/null dc build app
dc|2>&1 dc build app
dc|A=1 2>/dev/null >>x B=2 dc build app
dc|true; <x dc build app
DC|"${DC[@]}" build app
DC|${DC[@]} build app
DC|$DC build app
DC|${DC} build app
E2E_COMPOSE|"${E2E_COMPOSE}" up --build
e2e-dc|e2e-dc build app
SPELLINGS
    reader_case 160 undefquiet $'echo >x dc build\necho >>x dc build\necho x dc build\necho "$DC" build\n$DCX build\n"$DC/run" build\n"${DC}/run" build\ndc 2>&1 >x up -d\ndc -v\ndc --ansi=$A\n2 >x dc build' ok
    reader_case 160 echoed "dc() { ${prod}"$'\necho dc build --pull app' ok
    reader_case 160 quotedhelper "dc() { ${prod}"$'\nretry "dc" build --pull app' prod 2
    reader_case 160 sameline "dc() { ${ci}; dc build --pull app" unread 1 'a build through dc, which nothing read above this line defines as a compose call'
    reader_case 160 varnotfn "${own}"$'\n"${compose}" build app' unread 2 'a build through compose, which nothing read above this line defines as a compose call'
    reader_case 160 otherstr $'RUN="npm run"\n$RUN build' ok
    text='which holds a compose call in a string this reader does not read \(write the call out, or keep it in an array\)'
    reader_case 160 libstr "${src}"$'\n$RUN build --pull app' unread 2 "a build through RUN, ${text}" 'RUN="docker compose -f docker-compose.yml"'
    reader_case 160 defaultstr '${RUN:-docker compose} -f docker-compose.yml build app' unread 1 "a build through RUN, ${text}"
    reader_case 160 defaultquoted '"${RUN:-docker-compose}" build app' unread 1 "a build through RUN, ${text}"
    reader_case 160 defaultover $'RUN=(docker compose -f docker-compose.ci.yml)\n${RUN:-docker compose -f docker-compose.yml} build --pull app' unread 2 "a build through RUN, ${text}"
    reader_case 160 libhyphen "${src}"$'\ne2e-dc build --pull app' unread 2 'a build through e2e-dc, which nothing read above this line defines as a compose call' "e2e-dc() { ${prod}"
    reader_case 160 bracestr $'DC="docker compose"\n${DC} -f docker-compose.ci.yml build --pull app' ok 2
    reader_case 160 bracestrprod $'DC="docker compose"\n${DC} -f docker-compose.yml build --pull app' prod 2
    reader_case 160 bracearr $'DC=(docker compose -f docker-compose.yml)\n${DC[@]} build --pull app' prod 2

    # 162: card 762 round 3. A name[ bash may read as a plain word is refused when it holds what a word reads differently.
    local subu='a name\[ that bash may read as a plain word, holding text a plain word reads differently'
    local doc="${nl}it's${nl}EOF${nl}" dcdef="dc() { ${prod}${nl}"
    while IFS=: read -r name pre want; do
        if [ "${want}" = prod ]; then n=5; else n=2; fi
        reader_case 162 "word${name}" "${dcdef}${pre}a[ <<EOF ]${doc}${call}${nl}# don't" "${want}" "${n}" "${subu}"
    done <<'WORDS'
escparen:echo \) :unread
subsparen:echo $(date) :unread
kwarg:echo then :unread
braceglued:echo {:prod
braceword:echo x{ :unread
escbrace:echo \{ :unread
escsemi:echo x\;:prod
escpipe:echo x\|:prod
escamp:echo x\&:prod
escopen:echo x\(:prod
escsemiasg:echo x\; b=1 :unread
fnparen:echo f\(\) :unread
timep:echo time -p :unread
WORDS
    reader_case 162 wordcontline "${dcdef}echo \\${nl}  a[ <<EOF ]${doc}${call}${nl}# don't" unread 3 "${subu}"
    reader_case 162 worddirect "echo \$(date) a[ <<EOF ]${doc}${PROD}${nl}# don't" unread 1 "${subu}"
    reader_case 162 wordcomment "${dcdef}echo \\) a[ # it's${nl}${call}${nl}# don't ]" unread 2 "${subu}"
    reader_case 162 wordplain "echo \\) a[1] x[2]${nl}${GATE}" ok 2
    while IFS='|' read -r name stext; do
        reader_case 162 "subs${name}" "${stext}${nl}${GATE}" ok 2
    done <<'SUBSCRIPTS'
fnarm|f() { case $1 in x) a[1<<2]=x;; esac; }
armlines|case $1 in x) a[1<<2]=x;; y) b[1<<2]=y;; esac
group|{ a[1<<2]=x; }
subshell|(a[1<<2]=x)
andand|true && a[1<<2]=x
then|if true; then a[1<<2]=x; fi
arith|x=$(( b + a[1<<2] ))
SUBSCRIPTS

    # 162: $$ is one word, so a quote, ( or [ after it opens nothing of its own.
    reader_case 162 pidquote "${dcdef}echo \$\$'\\'${nl}${call}${nl}# don't" prod 3
    reader_case 162 pidparen "x=\"\$\$(\"${nl}${PROD}${nl}# don't" prod 2
    reader_case 162 pidbracket "echo \$\$[ <<EOF ]${doc}${PROD}${nl}# don't" prod 4

    # 162: an array made by readonly, declare -a or local -a, or in a one-line function, is read as the array.
    reader_case 162 readonlyarr "readonly DC=(docker compose -f docker-compose.ci.yml)${nl}\"\${DC[@]}\" build --pull app" ok 2
    reader_case 162 readonlyarrprod "readonly DC=(docker compose -f docker-compose.yml)${nl}\"\${DC[@]}\" build --pull app" prod 2
    reader_case 162 declarearr "declare -a DC=(docker compose -f docker-compose.ci.yml)${nl}\"\${DC[@]}\" build --pull app" ok 2
    reader_case 162 localarr "main() {${nl}  local -a dc=(docker compose -f docker-compose.ci.yml)${nl}  \"\${dc[@]}\" build --pull app${nl}}${nl}main" ok 3
    reader_case 162 localarrprod "main() {${nl}  local -a dc=(docker compose -f docker-compose.yml)${nl}  \"\${dc[@]}\" build --pull app${nl}}${nl}main" prod 3
    local onefn='x_compose() { E2E_COMPOSE=(docker compose -p "$1" -f docker-compose.ci.yml); }'
    local use="x_compose \"\$P\"${nl}\"\${E2E_COMPOSE[@]}\" build --pull app"
    reader_case 162 onelinefn "${onefn}${nl}${use}" ok 3
    reader_case 162 onelinefnprod "${onefn/.ci/}${nl}${use}" prod 3
    reader_case 162 libonelinefn "${src}${nl}${use}" ok 3 '' "${onefn}"
    reader_case 162 libonelinefnprod "${src}${nl}${use}" prod 3 '' "${onefn/.ci/}"

    # 162: a copy of a list this file fills, NAME=("${OTHER[@]}"), holds that list's file set; a whole copy of one only
    # a sourced file fills is not read, and says so (lane command not judged); one with words added is refused.
    local copy="COMPOSE=(\"\${E2E_COMPOSE[@]}\")${nl}\"\${COMPOSE[@]}\" build --pull app"
    local multifn="x_compose() {${nl}  E2E_COMPOSE=(docker compose -p \"\$1\" -f \"\$3/docker-compose.ci.yml\")${nl}}"
    local lane='lane command not judged: scripts/e2e\.sh:4 \(COMPOSE copies E2E_COMPOSE, which a sourced file fills\)'
    local nodef='a build through COMPOSE, which nothing read above this line defines as a compose call'
    local orbit="${src}${nl}if [ -n \"\$L\" ]; then${nl}  x_compose \"\$P\" \"\$R\" \"\$C\"${nl}  COMPOSE=(\"\${E2E_COMPOSE[@]}\")${nl}else${nl}  COMPOSE=(docker compose -p e2e -f docker-compose.ci.yml)${nl}fi${nl}\"\${COMPOSE[@]}\" build --pull app"
    reader_case 162 owncopy "DC=(docker compose -f docker-compose.yml)${nl}COMPOSE=(\"\${DC[@]}\")${nl}\"\${COMPOSE[@]}\" build --pull app" prod 3
    reader_case 162 owncopyok "DC=(docker compose -f docker-compose.ci.yml)${nl}COMPOSE=(\"\${DC[@]}\")${nl}\"\${COMPOSE[@]}\" build --pull app" ok 3
    reader_case 162 owncopysplit "DC=(docker compose -f docker-compose.yml)${nl}if [ -n \"\$L\" ]; then${nl}  COMPOSE=(\"\${DC[@]}\")${nl}else${nl}  COMPOSE=(docker compose -f docker-compose.ci.yml)${nl}fi${nl}\"\${COMPOSE[@]}\" build --pull app" \
        unread 7 'COMPOSE \(more than one file set is possible above this line\)'
    reader_case 162 orbitshape "${orbit}" ok 8 '' "${multifn}"
    ! reader_only 162 || matches 'case 162: orbitshape says its lane copy is not judged' "${OUT}" "^  ${lane}\$"
    reader_case 162 orbitshapeprod "${orbit/-p e2e -f docker-compose.ci.yml/-p e2e -f docker-compose.yml}" prod 8 '' "${multifn}"
    reader_case 162 libcopy "${src}${nl}x_compose \"\$P\" \"\$R\" \"\$C\"${nl}${copy}" unread 4 "${nodef}" "${multifn}"
    ! reader_only 162 || matches 'case 162: libcopy says its copy is not judged' "${OUT}" "^  ${lane/:4/:3}\$"
    reader_case 162 libcopyone "${src}${nl}x_compose \"\$P\"${nl}${copy}" unread 4 "${nodef}" "${onefn}"
    reader_case 162 libcopywords "${src}${nl}x_compose \"\$P\"${nl}COMPOSE=(\"\${E2E_COMPOSE[@]}\" --profile x)${nl}\"\${COMPOSE[@]}\" build --pull app" \
        unread 4 'COMPOSE \(a copy of E2E_COMPOSE with words added, which this file does not fill\)' "${onefn}"

    # 162: a defined function named like a helper is no compose call unless it is called with a build written out.
    reader_case 162 multiinscript "${multifn}${nl}x_compose \"\$P\" \"\$R\" \"\$C\"${nl}\"\${E2E_COMPOSE[@]}\" build --pull app" ok 5
    reader_case 162 multiinscriptprod "${multifn/.ci/}${nl}x_compose \"\$P\" \"\$R\" \"\$C\"${nl}\"\${E2E_COMPOSE[@]}\" build --pull app" prod 5
    reader_case 162 libmultifn "${src}${nl}x_compose \"\$P\" \"\$R\" \"\$C\"${nl}\"\${E2E_COMPOSE[@]}\" build --pull app" ok 3 '' "${multifn}"
    reader_case 162 checkfn "check_compose() { grep -q services \"\$1\"; }${nl}check_compose \"\$FILE\"${nl}${GATE}" ok 3
    reader_case 162 checkfnbuild "check_compose() { grep -q services \"\$1\"; }${nl}check_compose build" unread 2 \
        'a build through check_compose, which nothing read above this line defines as a compose call'

    # 162: a quote inside a ${ } inside double quotes is that ${ }'s own.
    local qin="q=\"it's\"${nl}esc=\"\${q//\"'\"/}\""
    reader_case 162 quoteinbrace "${qin}${nl}${GATE}" ok 3
    reader_case 162 quoteinbraceprod "${qin}${nl}${PROD}" prod 3
    reader_case 162 quoteinbracedc "${dcdef}esc=\"\${q//\"'\"/}\"${nl}${call}${nl}# don't" prod 3

    # 162: a body line inside $( ) that starts with the delimiter and holds a ) later is refused: bash versions differ.
    reader_case 162 sqldoc "out=\"\$(cat <<SQL${nl}SQLITE_MODE=max(1)${nl}select 1;${nl}SQL${nl})\"${nl}${GATE}" unread 2 'a here-document its \$\( \) may close, which bash versions read differently'
    reader_case 162 sqldocspace "x=\$(cat <<EOF${nl}EOF )${nl}${PROD}${nl}EOF${nl})" unread 2 'a here-document its \$\( \) may close, which bash versions read differently'

    # 162: with two possible file sets, a tear-down or inspection written out passes; a call that may build does not.
    local downfn="cleanup() {${nl}  \"\${DOWN[@]}\" " twosets="${nl}}${nl}trap cleanup EXIT${nl}DOWN=(docker compose -f docker-compose.ci.yml)${nl}if [ -n \"\$X\" ]; then${nl}  DOWN=(docker compose -f docker-compose.ci.yml -f docker-compose.yml)${nl}fi${nl}${GATE}"
    local twobad='DOWN \(more than one file set is possible above this line\)'
    reader_case 162 splitdown "${downfn}down -v --remove-orphans${twosets}" ok 9
    reader_case 162 splitconfig "${downfn}config --services${twosets}" ok 9
    reader_case 162 splitdownunread "${downfn}-f \"\$EXTRA\" down${twosets}" unread 2 '"\$EXTRA"'
    ! reader_only 162 || lacks 'case 162: splitdownunread no longer names the two sets' "${OUT}" 'more than one file set'
    reader_case 162 splitbuild "${downfn}build --pull app${twosets}" unread 2 "${twobad}"
    reader_case 162 splitup "${downfn}up -d app${twosets}" unread 2 "${twobad}"
    reader_case 162 splitpass "${downfn}\"\$@\"${twosets}" unread 2 "${twobad}"
    reader_case 162 splitvar "${downfn}\"\$CMD\" app${twosets}" unread 2 "${twobad}"

    # 162: a string that holds a command is refused only where it is run as one.
    reader_case 162 heldstr "f() {${nl}  local want='docker run --rm -e X \"\$CI_APP_IMAGE\" true'${nl}  [ \"\$1\" = \"\$want\" ]${nl}}${nl}live_reason=\"docker did not answer in 5s\"${nl}echo \"\$live_reason\"${nl}${GATE}" ok 7
    reader_case 162 runstr "DC=\"docker compose -f docker-compose.ci.yml\"${nl}\$DC build --pull app" unread 2 "a build through DC, ${text}"

    # 161: an awk that dies part way has examined only part, so nothing passes on it.
    reader_only 161 || return 0
    service deadawk docker-compose.yml    'x/app:latest' build
    service deadawk docker-compose.ci.yml 'x/app:ci' build
    gate_script deadawk e2e.sh "${src}${nl}${call}"
    mkdir -p "${WORK}/deadawk/scripts/lib/gate"
    printf '%s\n' "${lib}" >"${WORK}/deadawk/scripts/lib/gate/e2e-env.sh"
    run deadawk
    equals 'case 161: the same files pass while every awk lives, exit code' "${RC}" 0
    dead_awk compose-name.awk '' docker-compose.ci.yml
    dead_awk read-images.awk '' docker-compose.ci.yml
    dead_awk deploy-lib-reads-only.awk '' scripts/e2e.sh
    dead_awk source-lines.awk '' scripts/e2e.sh
    dead_awk tag-sourced-assignments.awk '' scripts/lib/gate/e2e-env.sh
    dead_awk read-gate-sets.awk 'if (emit == "assign")' scripts/lib/gate/e2e-env.sh
    dead_awk read-gate-sets.awk 'if (emit != "assign")' scripts/e2e.sh
}
finish() {
    if [ "${fails}" -eq 0 ]; then
        printf 'gate-image-tags-test: all checks passed\n'
        exit 0
    fi
    printf 'gate-image-tags-test: %d check(s) failed\n' "${fails}" >&2
    exit 1
}
# GATE_IMAGE_TAGS_ONLY=pull runs cases 89-106 alone, so a mutant table of them fits one call.
[ "${GATE_IMAGE_TAGS_ONLY:-}" != pull ] || { pull_cases; finish; }
# reader runs cases 148-162 alone, and one of those numbers that case alone.
case "${GATE_IMAGE_TAGS_ONLY:-}" in reader|14[89]|15[0-9]|16[0-2]) reader_cases; order_cases; finish ;; esac

# --- 1. one tag built by the gate and run in production -> FAIL ----------------
service shared docker-compose.e2e.yml 'demo/app:latest' build
service shared docker-compose.yml     'demo/app:latest' build
run shared
matches 'case 1: the shared tag is named' "${OUT}" 'FAIL .*: image tag demo/app:latest is built for the gate and run in production'
matches 'case 1: the gate file and line'  "${OUT}" 'gate: +docker-compose\.e2e\.yml:5$'
matches 'case 1: the production file and line' "${OUT}" 'production: +docker-compose\.yml:5$'
equals  'case 1: exit code' "${RC}" 1

# --- 2. separate tags, and a pinned image on both sides -> PASS ----------------
service separate docker-compose.e2e.yml 'demo/app:ci' build
service separate docker-compose.yml     'demo/app:latest' build
append  separate docker-compose.e2e.yml '  postgres:
    image: postgres:18-alpine'
append  separate docker-compose.yml '  postgres:
    image: postgres:18-alpine'
run separate
matches 'case 2: separate tags pass' "${OUT}" '^ok .*: 2 built image tag\(s\), none shared'
equals  'case 2: exit code' "${RC}" 0
matches 'case 2: a pinned image shared on both sides is not a finding' "${OUT}" '^ok '
matches 'case 2: the files it read are named' "${OUT}" 'gate files: +docker-compose\.e2e\.yml$'
matches 'case 2: every value resolved' "${OUT}" 'images: +4 resolved, 0 unresolved$'

# --- 3. ${CI_APP_IMAGE:-x/app:ci} resolves to its default -> PASS --------------
service defaulted docker-compose.e2e.yml "'\${CI_APP_IMAGE:-x/app:ci}'" build
service defaulted docker-compose.yml     'x/app:latest' build
run defaulted
matches 'case 3: a resolved default that differs passes' "${OUT}" '^ok .*: 2 built image tag\(s\), none shared'
equals  'case 3: exit code' "${RC}" 0

# --- 3b. the default IS the production tag -> FAIL (the resolver really runs) --
service resolved docker-compose.ci.yml "'\${CI_APP_IMAGE:-x/app:latest}'" build
service resolved docker-compose.yml    'x/app:latest' build
run resolved
matches 'case 3b: a default equal to the production tag fails' "${OUT}" 'FAIL .*: image tag x/app:latest is built'
equals  'case 3b: exit code' "${RC}" 1

# --- 4. no app image at all (bind mounts) -> PASS, and never silently ----------
mkdir -p "${WORK}/bindmount"
printf 'services:\n  postgres:\n    image: postgres:16-alpine\n' >"${WORK}/bindmount/docker-compose.yml"
run bindmount
matches 'case 4: a project with no built image says so' "${OUT}" '^ok .*: no built image tag resolved here'
matches 'case 4: and names the file it read' "${OUT}" 'production files: +docker-compose\.yml$'
equals  'case 4: exit code' "${RC}" 0

# --- 5. ${VAR:?msg} has no default -> counted and named, never dropped ---------
service required docker-compose.e2e.yml "'\${E2E_APP_IMAGE:?set by scripts/e2e.sh}'" build
run required
matches 'case 5: an unresolvable value is counted and named' "${OUT}" 'images: +0 resolved, 1 unresolved — \$\{E2E_APP_IMAGE:\?set by scripts/e2e\.sh\} in docker-compose\.e2e\.yml:5$'
matches 'case 5: and the verdict does not claim a clean sweep' "${OUT}" '^ok .*: no built image tag resolved here'
equals  'case 5: exit code' "${RC}" 0

# --- 6. the gate only RUNS the production tag, builds nothing -> FAIL ----------
service runsit docker-compose.e2e.yml 'demo/app:latest'
service runsit docker-compose.yml     'demo/app:latest' build
run runsit
matches 'case 6: running the production tag in the gate fails too' "${OUT}" 'FAIL .*: image tag demo/app:latest is built'
equals  'case 6: exit code' "${RC}" 1

# --- 7. a directory with no compose file at all -> REFUSED, never a pass ------
mkdir -p "${WORK}/empty"
run empty
matches 'case 7: a root with nothing to read is refused in one line' "${OUT}" \
    '^gate-image-tags: no compose file beside this root — nothing was examined, so .*/empty is refused, not passed \(T9\)$'
equals  'case 7: exit code' "${RC}" 2

# --- 7b. a compose file renamed out of the pattern -> read, and judged --------
mkdir -p "${WORK}/renamed"
printf 'services:\n  app:\n    build: ./docker/app\n    image: demo/app:latest\n' >"${WORK}/renamed/stack.yml"
run renamed
matches 'case 7b: a yml carrying services: is read whatever its name' "${OUT}" 'production files: +stack\.yml$'
matches 'case 7b: and a tag it builds is refused, not hidden' "${OUT}" 'FAIL .*: stack\.yml builds an image tag and is named neither for the gate nor for production'
equals  'case 7b: exit code' "${RC}" 1

# --- 7c. a yml that is not a compose file at all -> not read, root refused ----
mkdir -p "${WORK}/notcompose"
printf 'paths:\n  only_dir_groups:\n    app: ["src/App"]\n' >"${WORK}/notcompose/deptrac.yaml"
run notcompose
matches 'case 7c: a yml with no top-level services: is not read as compose' "${OUT}" \
    '^gate-image-tags: no compose file beside this root — nothing was examined, so .*/notcompose is refused, not passed \(T9\)$'
equals  'case 7c: exit code' "${RC}" 2

# --- 8. the build is inherited through a merge key on both sides -> FAIL ------
merged anchored docker-compose.e2e.yml 'demo/app:latest'
merged anchored docker-compose.yml     'demo/app:latest'
run anchored
matches 'case 8: a build inherited through <<: *anchor still counts as built' "${OUT}" 'FAIL .*: image tag demo/app:latest is built'
matches 'case 8: the inheritance is reported' "${OUT}" 'built tags: +1 \(2 value\(s\) inherit a build through <<: or extends\)$'
equals  'case 8: exit code' "${RC}" 1

# --- 9. a missing tag is the same image as :latest -> FAIL --------------------
service untagged docker-compose.e2e.yml 'demo/app:latest' build
service untagged docker-compose.yml     "'demo/app'" build
run untagged
matches 'case 9: an untagged production image normalises to :latest' "${OUT}" 'FAIL .*: image tag demo/app:latest is built'
equals  'case 9: exit code' "${RC}" 1

# --- 10. a compose file the classifier does not recognise -> named, not hidden -
service oddname docker-compose.test.yml 'demo/app:latest' build
service oddname docker-compose.yml      'demo/app:latest' build
run oddname
matches 'case 10: an unrecognised compose filename is named' "${OUT}" 'unrecognised: +docker-compose\.test\.yml — read as production, on filename alone$'
matches 'case 10: and a tag built there is refused, not guessed at' "${OUT}" 'FAIL .*: docker-compose\.test\.yml builds an image tag and is named neither for the gate nor for production — rename it \*ci\* or \*e2e\* if a gate run builds it, \*prod\* if production runs it$'
matches 'case 10: the trailer says which half failed' "${OUT}" '^gate-image-tags: 1 unrecognised compose file\(s\) build a tag — which side builds it is a guess \(T9\)$'
equals  'case 10: exit code' "${RC}" 1

# --- 11. a double-quoted value is the same tag as a bare one -> FAIL ----------
service quoted docker-compose.e2e.yml '"demo/app:ci"' build
service quoted docker-compose.yml     'demo/app:ci' build
run quoted
matches 'case 11: a double-quoted image value is unquoted like a bare one' "${OUT}" 'FAIL .*: image tag demo/app:ci is built'
equals  'case 11: exit code' "${RC}" 1

# --- 12. compose.yaml is a compose file too -> FAIL ---------------------------
service modern docker-compose.e2e.yml 'demo/app:latest' build
service modern compose.yaml           'demo/app:latest' build
run modern
matches 'case 12: compose.yaml is read' "${OUT}" 'production files: +compose\.yaml$'
matches 'case 12: and its tag is compared' "${OUT}" 'FAIL .*: image tag demo/app:latest is built'
equals  'case 12: exit code' "${RC}" 1

# --- 13. a symlinked compose file is followed, not skipped -> FAIL ------------
mkdir -p "${WORK}/symlinked" "${WORK}/elsewhere"
printf 'services:\n  app:\n    build:\n      context: .\n    image: demo/app:latest\n' >"${WORK}/elsewhere/prod.yml"
ln -s "${WORK}/elsewhere/prod.yml" "${WORK}/symlinked/docker-compose.yml"
service symlinked docker-compose.e2e.yml 'demo/app:latest' build
run symlinked
matches 'case 13: a symlinked compose file is read' "${OUT}" 'FAIL .*: image tag demo/app:latest is built'
equals  'case 13: exit code' "${RC}" 1

# --- 14. a CRLF file matches an LF one -> FAIL -------------------------------
mkdir -p "${WORK}/crlf"
printf 'services:\r\n  app:\r\n    build:\r\n      context: .\r\n    image: demo/app:latest\r\n' >"${WORK}/crlf/docker-compose.e2e.yml"
service crlf docker-compose.yml 'demo/app:latest' build
run crlf
matches 'case 14: a trailing carriage return does not hide a shared tag' "${OUT}" 'FAIL .*: image tag demo/app:latest is built'
equals  'case 14: exit code' "${RC}" 1

# --- 15. production builds with no image: -> its implicit tag is compared -> FAIL
service implicit docker-compose.ci.yml 'implicit-symfony' build
builder implicit docker-compose.yml     symfony
run implicit
matches 'case 15: a production build with no image: still has a tag' "${OUT}" 'FAIL .*: image tag implicit-symfony:latest is built for the gate and run in production'
matches 'case 15: located at the service line, the only line there is' "${OUT}" 'production: +docker-compose\.yml:2$'
equals  'case 15: exit code' "${RC}" 1

# --- 16. a gate service that builds through extends: -> unresolved, not invented
builder extended docker-compose.ci.yml app extends
service extended docker-compose.yml    'extended-app' build
run extended
matches 'case 16: an extends: build carries no tag this check can resolve' "${OUT}" 'images: +1 resolved, 1 unresolved — the image of app \(extends a service, whose image: is not read here\) in docker-compose\.ci\.yml:2$'
matches 'case 16: and no tag is invented from the project name' "${OUT}" '^ok .*: 1 built image tag\(s\), none shared between the gate and production — 1 value\(s\) unresolved and not judged$'
equals  'case 16: exit code' "${RC}" 0

# --- 17. a file's own name: beats the directory -> FAIL on the chosen project ---
named   named-proj docker-compose.yml chosen
builder named-proj docker-compose.yml app
service named-proj docker-compose.ci.yml 'chosen-app' build
run named-proj
matches 'case 17: name: decides the project, not the directory' "${OUT}" 'FAIL .*: image tag chosen-app:latest is built for the gate and run in production'
equals  'case 17: exit code' "${RC}" 1

# --- 17b. the directory is lower-cased and stripped the way compose does it ----
builder 'My.Proj_1' docker-compose.yml app
service 'My.Proj_1' docker-compose.ci.yml 'myproj_1-app:latest' build
run 'My.Proj_1'
matches 'case 17b: the directory becomes a compose project name' "${OUT}" 'FAIL .*: image tag myproj_1-app:latest is built for the gate and run in production'
equals  'case 17b: exit code' "${RC}" 1

# --- 18. both sides build the same service and name nothing -> FAIL -----------
builder bothways docker-compose.ci.yml app
builder bothways docker-compose.yml    app
run bothways
matches 'case 18: two implicit tags of the same service are one tag' "${OUT}" 'FAIL .*: image tag bothways-app:latest is built for the gate and run in production'
matches 'case 18: the gate side is located too' "${OUT}" 'gate: +docker-compose\.ci\.yml:2$'
equals  'case 18: exit code' "${RC}" 1

# --- 19. an unrecognised file that builds nothing -> named, and still passes ---
service oddquiet docker-compose.test.yml 'postgres:18-alpine'
service oddquiet docker-compose.yml      'demo/app:latest' build
run oddquiet
matches 'case 19: an unrecognised file that builds nothing is named' "${OUT}" 'unrecognised: +docker-compose\.test\.yml — read as production, on filename alone$'
matches 'case 19: and the verdict still passes' "${OUT}" '^ok .*: 1 built image tag\(s\), none shared'
equals  'case 19: exit code' "${RC}" 0

# --- 20. implicit tags that differ -> PASS, and an inert override is not one ---
builder distinct docker-compose.ci.yml app-ci
builder distinct docker-compose.yml    app
append  distinct docker-compose.yml "  web:
    ports: ['8080:8080']"
run distinct
matches 'case 20: two implicit tags that differ are not a finding' "${OUT}" '^ok .*: 2 built image tag\(s\), none shared'
matches 'case 20: a service that neither builds nor names an image is not tagged' "${OUT}" 'images: +2 resolved, 0 unresolved$'
equals  'case 20: exit code' "${RC}" 0

# --- 21. a merge key this file does not define -> unresolved, never guessed ----
mkdir -p "${WORK}/foreign"
printf 'services:\n  app:\n    <<: *elsewhere\n' >"${WORK}/foreign/docker-compose.yml"
run foreign
matches 'case 21: an unknown anchor leaves the tag unresolved, and says so' "${OUT}" 'images: +0 resolved, 1 unresolved — the image of app \(merges \*elsewhere, not defined here\) in docker-compose\.yml:2$'
equals  'case 21: exit code' "${RC}" 0

# --- 22. a flow-style service body -> unresolved, never a silent pass ----------
builder flowbody docker-compose.yml symfony
printf 'services:\n  symfony: {build: ./docker/app, image: flowbody-symfony}\n' >"${WORK}/flowbody/docker-compose.ci.yml"
run flowbody
matches 'case 22: a service written as a flow map is read as unresolved, not as nothing' "${OUT}" 'images: +1 resolved, 1 unresolved — the body of symfony \(written in a form this check cannot read\) in docker-compose\.ci\.yml:2$'
equals  'case 22: exit code' "${RC}" 0

# --- 23. quoted mapping keys -> unresolved, not read as a service with no image -
service quotedkeys docker-compose.yml 'demo/app:ci' build
printf 'services:\n  app:\n    "build": ./d\n    "image": "demo/app:ci"\n' >"${WORK}/quotedkeys/docker-compose.ci.yml"
run quotedkeys
matches 'case 23: a quoted image: key leaves the service unresolved' "${OUT}" 'images: +1 resolved, 1 unresolved — the body of app \(written in a form this check cannot read\) in docker-compose\.ci\.yml:2$'
equals  'case 23: exit code' "${RC}" 0

# --- 24. extends: a service in this root -> unresolved, not an invented tag -----
service extfile docker-compose.yml 'myapp/api:prod' build
printf 'services:\n  worker:\n    extends:\n      file: docker-compose.yml\n      service: app\n' >"${WORK}/extfile/docker-compose.ci.yml"
run extfile
matches 'case 24: an extends: with no image: of its own is named, not guessed at' "${OUT}" 'images: +1 resolved, 1 unresolved — the image of worker \(extends a service, whose image: is not read here\) in docker-compose\.ci\.yml:2$'
matches 'case 24: and the verdict says what it could not judge' "${OUT}" '^ok .*: 1 built image tag\(s\), none shared between the gate and production — 1 value\(s\) unresolved and not judged$'
equals  'case 24: exit code' "${RC}" 0

# --- 25. a build.tags entry is a tag the build writes -> FAIL ------------------
builder tagsonly docker-compose.yml symfony
printf 'services:\n  symfony:\n    build:\n      context: ./docker/app\n      tags:\n        - tagsonly-symfony\n    image: throwaway:ci\n' >"${WORK}/tagsonly/docker-compose.ci.yml"
run tagsonly
matches 'case 25: a build.tags entry is compared like an image: value' "${OUT}" 'FAIL .*: image tag tagsonly-symfony:latest is built for the gate and run in production'
matches 'case 25: located at the entry line' "${OUT}" 'gate: +docker-compose\.ci\.yml:6$'
equals  'case 25: exit code' "${RC}" 1

# --- 26. a file with no name: beside one that has it -> FAIL on that project ----
named   overlay docker-compose.yml chosen
builder overlay docker-compose.yml    app
builder overlay docker-compose.ci.yml app
run overlay
matches 'case 26: a file declaring no name: is compared under the name declared beside it' "${OUT}" 'FAIL .*: image tag chosen-app:latest is built for the gate and run in production'
matches 'case 26: and its own directory stays a candidate project' "${OUT}" 'built tags: +2$'
equals  'case 26: exit code' "${RC}" 1

# --- 27. a flow map on a key that is not the image: -> the service is still read
builder flowsibling docker-compose.ci.yml app
builder flowsibling docker-compose.yml    app
append  flowsibling docker-compose.yml "    healthcheck: {test: ['CMD','true'], interval: 10s}"
run flowsibling
matches 'case 27: a flow map on healthcheck: does not hide the image' "${OUT}" 'FAIL .*: image tag flowsibling-app:latest is built for the gate and run in production'
matches 'case 27: and nothing is left unresolved' "${OUT}" 'images: +2 resolved, 0 unresolved$'
equals  'case 27: exit code' "${RC}" 1

# --- 28. a quoted top-level "services": key -> dequoted and read --------------
builder quotedsvcs docker-compose.yml app
printf '"services":\n  app:\n    build: ./docker/app\n' >"${WORK}/quotedsvcs/docker-compose.ci.yml"
run quotedsvcs
matches 'case 28: a quoted services: key is read like a bare one' "${OUT}" 'FAIL .*: image tag quotedsvcs-app:latest is built for the gate and run in production'
matches 'case 28: located at the service line' "${OUT}" 'gate: +docker-compose\.ci\.yml:2$'
equals  'case 28: exit code' "${RC}" 1

# --- 28b. no top-level services: this check can read -> unresolved, not empty --
mkdir -p "${WORK}/nosvcs"
printf '{"services": {"app": {"build": "./d"}}}\n' >"${WORK}/nosvcs/docker-compose.yml"
run nosvcs
matches 'case 28b: a file whose services: was never found is unresolved' "${OUT}" 'images: +0 resolved, 1 unresolved — the services of this file \(no top-level services: line this check can read\) in docker-compose\.yml:1$'
equals  'case 28b: exit code' "${RC}" 0

# --- 29. a name: only a gate file declares -> not production's project --------
named   gatename docker-compose.ci.yml gatename-ci
builder gatename docker-compose.ci.yml app
builder gatename docker-compose.yml    app
run gatename
matches 'case 29: a gate-only project name is not a candidate for production' "${OUT}" '^ok .*: 2 built image tag\(s\), none shared'
equals  'case 29: exit code' "${RC}" 0

# --- 30. a value carried out of a flow map -> unresolved, never a tag ---------
service flowvalue docker-compose.yml 'flowvalue-app' build
printf 'services:\n  app: {\n    build: ./d,\n    image: flowvalue-app }\n' >"${WORK}/flowvalue/docker-compose.ci.yml"
run flowvalue
matches 'case 30: a value left holding flow punctuation is not resolved' "${OUT}" 'images: +1 resolved, 2 unresolved'
matches 'case 30: and no mangled tag is counted' "${OUT}" 'built tags: +1$'
equals  'case 30: exit code' "${RC}" 0

# --- 31. an overlay that only retags, merged over the base that builds -> PASS -
service overlaid docker-compose.yml 'x/app:latest' build
overlay overlaid docker-compose.ci.yml app 'x/app:ci'
gate_script overlaid check.sh 'docker compose -f docker-compose.yml -f docker-compose.ci.yml up -d'
run overlaid
matches 'case 31: the two files a gate passes are read as one run' "${OUT}" \
    'gate runs: +docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:1, -f\) builds x/app:ci$'
matches 'case 31: an image: with no build: beside it is not a tag nothing builds' "${OUT}" '^ok '
equals  'case 31: exit code' "${RC}" 0

# --- 32. the overlay retags one service and leaves its sibling -> FAIL ---------
service halfway docker-compose.yml 'x/app:latest' build
append  halfway docker-compose.yml '  queue:
    build:
      context: ./docker/app
    image: x/app:latest'
overlay halfway docker-compose.ci.yml app 'x/app:ci'
gate_script halfway check.sh 'docker compose -f docker-compose.yml -f docker-compose.ci.yml up -d'
run halfway
matches 'case 32: the service the overlay forgot still builds production tag' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:1 builds image tag x/app:latest, which production is recreated from'
matches 'case 32: and the service is named' "${OUT}" 'services: +queue \(build at docker-compose\.yml:[0-9]+\)$'
equals  'case 32: exit code' "${RC}" 1

# --- 33. a gate that passes no -f at all runs the production file -> FAIL ------
service bare docker-compose.yml     'orb/app:latest' build
service bare docker-compose.e2e.yml 'orb/app:e2e' build
gate_script bare check.sh 'docker compose run --rm --no-deps app php vendor/bin/phpunit'
run bare
matches 'case 33: a bare compose call is read as compose reads it' "${OUT}" \
    'gate runs: +docker-compose\.yml \(scripts/check\.sh:1, default\) builds orb/app:latest'
matches 'case 33: and building production tag in the gate fails' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:1 builds image tag orb/app:latest'
matches 'case 33: the call is quoted back' "${OUT}" 'gate run: +docker compose run over docker-compose\.yml \(default\)$'
equals  'case 33: exit code' "${RC}" 1

# --- 34. the same gate with an exported COMPOSE_FILE pair -> PASS, and credited -
service fixed docker-compose.yml 'orb/app:latest' build
overlay fixed docker-compose.ci.yml app 'orb/app:ci'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script fixed check.sh 'here=$(dirname "$0")
export COMPOSE_FILE="$here/docker-compose.yml:$here/docker-compose.ci.yml"
docker compose run --rm --no-deps app php vendor/bin/phpunit'
run fixed
matches 'case 34: an exported COMPOSE_FILE is the file set of a bare call' "${OUT}" \
    'gate runs: +docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:3, COMPOSE_FILE\) builds orb/app:ci$'
matches 'case 34: and the gate tag of its own passes' "${OUT}" '^ok '
equals  'case 34: exit code' "${RC}" 0

# --- 34b. COMPOSE_FILE assigned but never exported -> compose reads its default -
service unexported docker-compose.yml 'orb/app:latest' build
overlay unexported docker-compose.ci.yml app 'orb/app:ci'
gate_script unexported check.sh 'COMPOSE_FILE="docker-compose.yml:docker-compose.ci.yml"
docker compose up -d'
run unexported
matches 'case 34b: a variable compose never sees does not decide the file set' "${OUT}" \
    'gate runs: +docker-compose\.yml \(scripts/check\.sh:2, default\) builds orb/app:latest'
equals  'case 34b: exit code' "${RC}" 1

# --- 35. the overlay carries its own build:, passed as a pair -> PASS ----------
service withbuild docker-compose.yml 'mem/app:latest' build
overlay withbuild docker-compose.ci.yml app 'mem/app:ci' build
gate_script withbuild check.sh 'compose() { docker compose -f docker-compose.yml -f docker-compose.ci.yml "$@"; }
compose up -d'
run withbuild
matches 'case 35: a -f pair inside a wrapper is read at the line that runs it' "${OUT}" \
    'gate runs: +docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:2, -f\) builds mem/app:ci$'
equals  'case 35: exit code' "${RC}" 0

# --- 36. a bare call that only tears down -> named, not judged, and passes -----
service teardown docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script teardown e2e.sh 'DOWN=(docker compose -p "$PROJECT")
"${DOWN[@]}" down -v --remove-orphans'
run teardown
matches 'case 36: the wrapper is judged where it is used, by the subcommand there' "${OUT}" \
    'gate runs: +docker-compose\.yml \(scripts/e2e\.sh:2, default\) down builds nothing$'
lacks   'case 36: and the line that only defined it says nothing' "${OUT}" 'scripts/e2e\.sh:1'
equals  'case 36: exit code' "${RC}" 0

# --- 37. an overlay naming production's own built tag -> FAIL, as it always did -
service takesprod docker-compose.yml 'x/app:latest' build
overlay takesprod docker-compose.ci.yml app 'x/app:latest'
run takesprod
matches 'case 37: an overlay on production tag is a shared tag with no gate script' "${OUT}" \
    'FAIL .*: image tag x/app:latest is built for the gate and run in production'
equals  'case 37: exit code' "${RC}" 1

# --- 38. an overlay in no gate run this check can read -> named, and passes ----
service unpaired docker-compose.yml 'x/app:latest' build
overlay unpaired docker-compose.ci.yml app 'x/app:ci'
run unpaired
matches 'case 38: an overlay no gate run here pairs is named, not assumed' "${OUT}" \
    'overlay tags: +docker-compose\.ci\.yml:2 tags app x/app:ci, over the build at docker-compose\.yml:2 — in no gate run read here$'
matches 'case 38: and the root still passes' "${OUT}" '^ok '
equals  'case 38: exit code' "${RC}" 0

# --- 39. a -f value naming a file that is not here -> printed, never dropped ---
service missingf docker-compose.yml 'x/app:latest' build
gate_script missingf check.sh 'docker compose -f docker-compose.gone.yml up -d'
run missingf
matches 'case 39: a -f value this root has no file for is named' "${OUT}" \
    'unread -f values: +docker-compose\.gone\.yml in scripts/check\.sh:1$'
matches 'case 39: and a call this reader could not read is refused, not passed' "${OUT}" \
    '^gate-image-tags: 1 unread compose call\(s\) — a set this check cannot read is a set it cannot clear \(T9\)$'
equals  'case 39: exit code' "${RC}" 1

# --- 40. a compose call inside a quoted help string is not a gate run ----------
service helptext docker-compose.yml 'x/app:latest' build
gate_script helptext check.sh "printf '  docker compose up -d app\n'
printf \"  or: docker compose run --rm app sh\n\"
echo 'nothing here runs compose'"
run helptext
matches 'case 40: a compose line inside a string is not read as a run' "${OUT}" 'gate runs: +none read beside this root$'
equals  'case 40: exit code' "${RC}" 0

# --- 40b. a service in a gate run that extends: -> no tag invented for it -----
builder extset docker-compose.ci.yml app extends
service extset docker-compose.yml 'extset-app' build
gate_script extset check.sh 'docker compose -f docker-compose.ci.yml up -d'
run extset
matches 'case 40b: a gate run invents no tag the file alone would not carry' "${OUT}" \
    'images: +1 resolved, 1 unresolved — the image of app \(extends a service, whose image: is not read here\) in docker-compose\.ci\.yml:2$'
matches 'case 40b: so the gate run claims no built tag' "${OUT}" \
    'gate runs: +docker-compose\.ci\.yml \(scripts/check\.sh:1, -f\) builds nothing$'
equals  'case 40b: exit code' "${RC}" 0

# --- 41. the gate scripts read are named, even when there are none ------------
service noscripts docker-compose.yml 'x/app:latest' build
run noscripts
matches 'case 41: a root with no gate script says which names it looked for' "${OUT}" \
    'gate scripts: +none — scripts/\{check,ci,e2e,gate\}\.sh$'
equals  'case 41: exit code' "${RC}" 0

# --- 42. a call continued over lines keeps every -f it names -> PASS -----------
service contpair docker-compose.yml 'x/app:latest' build
overlay contpair docker-compose.ci.yml app 'x/app:ci'
gate_script contpair check.sh 'docker compose \
  -f docker-compose.yml \
  -f docker-compose.ci.yml \
  up -d'
run contpair
matches 'case 42: a call continued over lines keeps its -f flags' "${OUT}" \
    'gate runs: +docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:1, -f\) builds x/app:ci$'
equals  'case 42: exit code' "${RC}" 0

# --- 43. the same, with production named last -> FAIL (the hole a \ was hiding) -
service contlast docker-compose.yml 'x/app:latest' build
overlay contlast docker-compose.ci.yml app 'x/app:ci'
gate_script contlast check.sh 'docker compose -f docker-compose.ci.yml \
  -f docker-compose.yml \
  up -d'
run contlast
matches 'case 43: the later file of a continued call still wins the tag' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:1 builds image tag x/app:latest'
equals  'case 43: exit code' "${RC}" 1

# --- 44. COMPOSE_FILE re-exported -> each call reads what was set above it -----
service cfseq docker-compose.yml 'x/app:latest' build
overlay cfseq docker-compose.ci.yml app 'x/app:ci'
gate_script cfseq check.sh 'export COMPOSE_FILE="docker-compose.yml"
docker compose up -d
export COMPOSE_FILE="docker-compose.yml:docker-compose.ci.yml"
docker compose run --rm app phpunit'
run cfseq
matches 'case 44: a call reads the COMPOSE_FILE set above it, not the last in the file' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:2 builds image tag x/app:latest'
matches 'case 44: and the later pair is judged on its own' "${OUT}" \
    'docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:4, COMPOSE_FILE\) builds x/app:ci'
equals  'case 44: exit code' "${RC}" 1

# --- 45. a -f variable reassigned between two calls -> both read in order ------
service fseq docker-compose.yml 'x/app:latest' build
overlay fseq docker-compose.ci.yml app 'x/app:ci'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script fseq check.sh 'F=docker-compose.yml
docker compose -f "$F" up -d
F=docker-compose.ci.yml
docker compose -f "$F" run --rm app phpunit'
run fseq
matches 'case 45: the first call reads the first value, not the last' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:2 builds image tag x/app:latest'
equals  'case 45: exit code' "${RC}" 1

# --- 46. a -f variable set twice in an order this cannot read -> not resolved --
service fbranch docker-compose.yml 'x/app:latest' build
overlay fbranch docker-compose.ci.yml app 'x/app:ci'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script fbranch check.sh 'F=docker-compose.ci.yml
if [ -n "${CI:-}" ]; then F=docker-compose.yml; fi
docker compose -f "$F" up -d'
run fbranch
# shellcheck disable=SC2016  # the expected text quotes the fixture's own $F
matches 'case 46: a variable given two values this cannot order is printed, not picked' "${OUT}" \
    'unread -f values: +"\$F" \(F takes more than one value above this line\) in scripts/check\.sh:3$'
equals  'case 46: exit code' "${RC}" 1

# --- 47. COMPOSE_FILE set in a sourced file -> followed one level -------------
service srcset docker-compose.yml 'x/app:latest' build
overlay srcset docker-compose.ci.yml app 'x/app:ci'
gate_script srcset lib.sh 'export COMPOSE_FILE="docker-compose.yml:docker-compose.ci.yml"'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script srcset check.sh 'here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/scripts/lib.sh"
docker compose up -d'
run srcset
matches 'case 47: a COMPOSE_FILE set in a sourced file decides the file set' "${OUT}" \
    'gate runs: +docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:3, COMPOSE_FILE\) builds x/app:ci$'
equals  'case 47: exit code' "${RC}" 0

# --- 48. a sourced file this check cannot read -> unjudged, not the default set -
service srcgone docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script srcgone check.sh '. "$here/scripts/missing-lib.sh"
docker compose up -d'
run srcgone
# shellcheck disable=SC2016  # the expected text quotes the fixture's own $here
matches 'case 48: a bare call under an unreadable sourced file is named' "${OUT}" \
    'unread -f values: +COMPOSE_FILE, which \$here/scripts/missing-lib\.sh \(sourced at line 1\) may set in scripts/check\.sh:2$'
matches 'case 48: and no default file set is invented for it' "${OUT}" 'gate runs: +none read beside this root$'
equals  'case 48: exit code' "${RC}" 1

# --- 48a. a teardown through an array under an unreadable source -> not unread --
# $1 project, $2 the subcommand the DOWN array is used with
idle_src() {
    service "$1" docker-compose.yml 'x/app:latest' build
    overlay "$1" docker-compose.ci.yml app 'x/app:ci'
    # shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
    gate_script "$1" e2e.sh 'source "$here/scripts/missing-lib.sh"
DOWN=(docker compose -p "$PROJECT")
"${DOWN[@]}" '"$2"' -v
docker compose -f docker-compose.ci.yml up -d'
    run "$1"
}
idle_src srcdown down
lacks   'case 48a: an array teardown builds nothing, so its unread source is not named' "${OUT}" 'unread -f values'
matches 'case 48a: and the -f run beside it carries the verdict' "${OUT}" '^ok '
equals  'case 48a: exit code' "${RC}" 0

# --- 48b. the same array with up or build -> still unread -----------------------
for sub in up build; do
    idle_src "srcidle${sub}" "${sub}"
    # shellcheck disable=SC2016  # the expected text quotes the fixture's own $here
    matches "case 48b: an array ${sub} under an unreadable source is still named" "${OUT}" \
        'unread -f values: +COMPOSE_FILE, which \$here/scripts/missing-lib\.sh \(sourced at line 1\) may set in scripts/e2e\.sh:3$'
    equals  "case 48b: ${sub} exit code" "${RC}" 1
done

# --- 48c. a literal teardown under an unreadable source -> a call, not a mention -
service srclit docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script srclit e2e.sh '. "$here/scripts/missing-lib.sh"
docker compose -p acme down -v'
run srclit
lacks   'case 48c: a literal teardown is not an unread call' "${OUT}" 'unread -f values'
lacks   'case 48c: nor a line that yielded no call' "${OUT}" 'e2e\.sh:2'

# --- 48d. COMPOSE_FILE set inside an if: a teardown is let through, up is not ---
for sub in down up; do
    service "cfsplit${sub}" docker-compose.yml 'x/app:latest' build
    # shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
    gate_script "cfsplit${sub}" e2e.sh 'export COMPOSE_FILE=docker-compose.yml
if [ -n "${CI:-}" ]; then export COMPOSE_FILE=docker-compose.ci.yml; fi
docker compose '"${sub}"
done
run cfsplitdown
lacks   'case 48d: a teardown under a COMPOSE_FILE set inside an if is not unread' "${OUT}" 'unread -f values'
run cfsplitup
matches 'case 48d: an up under a COMPOSE_FILE set inside an if is still unread' "${OUT}" \
    "unread -f values: +${CF_UNREAD} in scripts/e2e\\.sh:3\$"
equals  'case 48d: up exit code' "${RC}" 1

# --- 48e. the array teardown inside x="$( … )", Fineprint's e2e.sh:427 -> read --
# $1 project, $2 the subcommand, $3 what runs before it inside the $( )
subst_src() {
    service "$1" docker-compose.yml 'x/app:latest' build
    overlay "$1" docker-compose.ci.yml app 'x/app:ci'
    # shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
    gate_script "$1" e2e.sh 'source "$here/scripts/missing-lib.sh"
DOWN=(docker compose -p "$PROJECT")
out="$('"$3"'"${DOWN[@]}" '"$2"' -v --remove-orphans 2>&1)" || rc=$?
docker compose -f docker-compose.ci.yml up -d'
    run "$1"
}
subst_src substdown down ''
lacks   'case 48e: a teardown inside a quoted command substitution is read, so its unread source is not named' "${OUT}" 'unread -f values'
matches 'case 48e: and the -f run beside it carries the verdict' "${OUT}" '^ok '
equals  'case 48e: exit code' "${RC}" 0
for sub in up build; do
    subst_src "substidle${sub}" "${sub}" ''
    # shellcheck disable=SC2016  # the expected text quotes the fixture's own $here
    matches "case 48e: an ${sub} inside \"\$( )\" under an unreadable source is still named" "${OUT}" \
        'unread -f values: +COMPOSE_FILE, which \$here/scripts/missing-lib\.sh \(sourced at line 1\) may set in scripts/e2e\.sh:3$'
    equals  "case 48e: ${sub} exit code" "${RC}" 1
done

# --- 48f. a ( ) inside the "$( )" does not end it early --------------------------
subst_src substnest down ' (cd /tmp) && '
lacks   'case 48f: a teardown after a nested ( ) is still read' "${OUT}" 'unread -f values'
matches 'case 48f: and the line below is code again, a call read' "${OUT}" \
    'gate runs: +docker-compose\.ci\.yml \(scripts/e2e\.sh:4, -f\) builds nothing$'
equals  'case 48f: exit code' "${RC}" 0

# --- 48g. after the $( )'s own ), the rest of the string is quoted again --------
service substquote docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script substquote e2e.sh 'echo "$(date) then docker compose -f docker-compose.yml build"'
run substquote
matches 'case 48g: quoted text after a command substitution is a mention, not a call' "${OUT}" 'scripts/e2e\.sh:1'
lacks   'case 48g: and no call is read from it' "${OUT}" 'docker-compose\.yml \(scripts/e2e\.sh:1'

# --- 48h. a COMPOSE_FILE held by one command or one ( ) does not decide a later build --
# $1 project, $2 the line that sets it before `up --build` on line 2
scoped() {
    service "$1" docker-compose.yml 'x/app:latest' build
    overlay "$1" docker-compose.ci.yml app 'x/app:ci'
    gate_script "$1" e2e.sh "$2
docker compose up -d --build"
    run "$1"
    matches "case 48h: $1 leaves unset as possible, so the build is unread" "${OUT}" \
        "unread -f values: +${CF_UNREAD} in scripts/e2e\\.sh:2\$"
    equals  "case 48h: $1 exit code" "${RC}" 1
}
# shellcheck disable=SC2016  # the fixtures are scripts, not this one's expansion
{
    scoped scopeqsub 'cfg="$(COMPOSE_FILE=docker-compose.ci.yml docker compose config -q)"'
    scoped scopeqexp 'cfg="$(export COMPOSE_FILE=docker-compose.ci.yml; docker compose config -q)"'
    scoped scopeusub 'cfg=$(COMPOSE_FILE=docker-compose.ci.yml docker compose config -q)'
    scoped scopesubsh '(export COMPOSE_FILE=docker-compose.ci.yml; docker compose config -q)'
    scoped scopeprefix 'COMPOSE_FILE=docker-compose.ci.yml docker compose config -q'
}

# --- 48k. the same export inside a ( ) spread over lines -> still scoped --------------
# $1 project, $2 the opener, $3 the closer; the build is on line 5
scoped_lines() {
    service "$1" docker-compose.yml 'x/app:latest' build
    overlay "$1" docker-compose.ci.yml app 'x/app:ci'
    gate_script "$1" e2e.sh "$2
  export COMPOSE_FILE=docker-compose.ci.yml
  docker compose config -q
$3
docker compose up -d --build"
    run "$1"
    matches "case 48k: $1 is read inside its ( ), so the build is unread" "${OUT}" \
        "unread -f values: +${CF_UNREAD} in scripts/e2e\\.sh:5\$"
    equals  "case 48k: $1 exit code" "${RC}" 1
}
# shellcheck disable=SC2016  # the fixtures are scripts, not this one's expansion
{
    scoped_lines linesqsub 'cfg="$(' ')"'
    scoped_lines linesusub 'cfg=$(' ')'
    scoped_lines linessubsh '(' ')'
}

# --- 48l. a prefix decides its own call, and only that one ----------------------------
service prefixown docker-compose.yml 'x/app:latest' build
overlay prefixown docker-compose.ci.yml app 'x/app:ci'
gate_script prefixown e2e.sh 'COMPOSE_FILE=docker-compose.ci.yml docker compose up -d --build'
run prefixown
matches 'case 48l: a COMPOSE_FILE prefix names its own call'"'"'s files' "${OUT}" \
    'gate runs: +docker-compose\.ci\.yml \(scripts/e2e\.sh:1, COMPOSE_FILE\) builds nothing$'
equals  'case 48l: exit code' "${RC}" 0

# --- 48i. a build inside "$( )" is judged like any other -----------------------------
# $1 project, $2 the script; the build is expected at line $3
subst_build() {
    service "$1" docker-compose.yml 'x/app:latest' build
    gate_script "$1" e2e.sh "$2"
    run "$1"
    matches "case 48i: $1 builds the production tag" "${OUT}" \
        "FAIL .*: the gate run at scripts/e2e\\.sh:$3 builds image tag x/app:latest"
    equals  "case 48i: $1 exit code" "${RC}" 1
    lacks   "case 48i: $1 closes its substitution" "${OUT}" 'never saw close'
}
# shellcheck disable=SC2016  # the fixtures are scripts, not this one's expansion
{
    subst_build substbuild 'x="$(docker compose -f docker-compose.yml build)"' 1
    subst_build substbrace 'v="$(echo ${x//(/})"
docker compose -f docker-compose.yml build' 2
    subst_build substcase 'x="$(case "$1" in a) docker compose -f docker-compose.yml build;; esac)"' 1
    subst_build substcasethen 'x="$(if true; then case "$1" in a) docker compose -f docker-compose.yml build;; esac; fi)"' 1
    subst_build substcasenest 'x="$( (case "$m" in a) : ;; esac); docker compose -f docker-compose.yml build)"' 1
}

# --- 48m. the word case as an argument opens no case -----------------------------------
service caseword docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script caseword e2e.sh 'v="$(echo case closed)"'
run caseword
lacks   'case 48m: an argument named case leaves the substitution closed' "${OUT}" 'never saw close'
equals  'case 48m: exit code' "${RC}" 0

# --- 48j. a quoted command substitution never closed -> unread, not passed -----------
service substopen docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script substopen e2e.sh 'x="$(echo ( "
docker compose -f docker-compose.yml build'
run substopen
# shellcheck disable=SC2016  # the expected text names the fixture's own $( )
matches 'case 48j: an unclosed quoted command substitution is named' "${OUT}" \
    'unread -f values: +a quoted \$\( \) this reader never saw close in scripts/e2e\.sh:1$'
equals  'case 48j: exit code' "${RC}" 1

# --- 49. a -f wrapper carrying no subcommand -> not judged, whatever it names --
service teardownf docker-compose.yml 'x/app:latest' build
overlay teardownf docker-compose.ci.yml app 'x/app:ci'
gate_script teardownf e2e.sh 'DOWN=(docker compose -f docker-compose.yml -p acme)
docker compose -f docker-compose.yml -f docker-compose.ci.yml up -d'
run teardownf
matches 'case 49: a -f wrapper with no subcommand of its own is not judged' "${OUT}" \
    'docker-compose\.yml \(scripts/e2e\.sh:1, -f\) not judged — no subcommand read'
matches 'case 49: and the run that names one carries the verdict' "${OUT}" '^ok '
equals  'case 49: exit code' "${RC}" 0

# --- 49b. the same wrapper used with up -> judged where it is used -------------
service wrapup docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script wrapup check.sh 'DC=(docker compose -f docker-compose.yml)
"${DC[@]}" up -d app'
run wrapup
matches 'case 49b: a wrapper is judged by the subcommand it is used with' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:2 builds image tag x/app:latest'
equals  'case 49b: exit code' "${RC}" 1

# --- 50. services: indented under a CI job -> not a compose file --------------
service gitlabci docker-compose.yml 'x/app:latest' build
printf 'stages: [test]\ntest:\n  image: x/app:latest\n  services:\n    - name: postgres:18-alpine\n' \
    >"${WORK}/gitlabci/.gitlab-ci.yml"
run gitlabci
matches 'case 50: a services: key under a job is not a top-level one' "${OUT}" 'production files: +docker-compose\.yml$'
matches 'case 50: so the image: beside it is not read as a tag' "${OUT}" 'images: +1 resolved, 0 unresolved$'
equals  'case 50: exit code' "${RC}" 0

# --- 51. the default set pairs a base and an override across extensions -------
service overpair compose.yaml 'x/app:latest' build
overlay overpair docker-compose.override.yml app 'x/app:over'
gate_script overpair check.sh 'docker compose up -d'
run overpair
matches 'case 51: compose.yaml pairs with docker-compose.override.yml' "${OUT}" \
    'gate runs: +compose\.yaml \+ docker-compose\.override\.yml \(scripts/check\.sh:1, default\) builds x/app:over$'
matches 'case 51: and an override is production, not an unrecognised name' "${OUT}" \
    'production files: +compose\.yaml, docker-compose\.override\.yml$'
equals  'case 51: exit code' "${RC}" 0

# --- 52. a call this reader cannot read -> printed, never silent --------------
service invisible docker-compose.yml 'x/app:latest' build
gate_script invisible check.sh 'eval "docker compose -f docker-compose.yml up -d"
sh -c "docker compose -f docker-compose.yml up -d"'
run invisible
matches 'case 52: an eval and an sh -c naming compose are printed as unjudged' "${OUT}" \
    'unjudged calls: +scripts/check\.sh:1; scripts/check\.sh:2 — a line naming docker compose that this reader could not read as a call$'
matches 'case 52: and neither is read as a gate run' "${OUT}" 'gate runs: +none read beside this root$'
equals  'case 52: exit code' "${RC}" 0

# --- 52b. a commented-out call is not an unjudged one ------------------------
service commentedout docker-compose.yml 'x/app:latest' build
gate_script commentedout check.sh '# docker compose -f docker-compose.yml up -d
true'
run commentedout
lacks   'case 52b: a line the shell never runs is not printed as unjudged' "${OUT}" 'unjudged calls:'
equals  'case 52b: exit code' "${RC}" 0

# --- 53. a build: contributed by a later file in the set still builds ---------
service laterbuild docker-compose.yml 'x/app:latest' build
overlay laterbuild docker-compose.e2e.yml app 'x/app:latest'
printf 'services:\n  app:\n    build:\n      context: ./docker/app\n' \
    >"${WORK}/laterbuild/docker-compose.ci.yml"
gate_script laterbuild check.sh 'docker compose -f docker-compose.e2e.yml -f docker-compose.ci.yml up -d'
run laterbuild
matches 'case 53: a build: from the later file of a set is credited to the set' "${OUT}" \
    'docker-compose\.e2e\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:1, -f\) builds x/app:latest'
matches 'case 53: so the run builds the tag rather than merely running it' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:1 builds image tag x/app:latest, which production is recreated from'
equals  'case 53: exit code' "${RC}" 1

# --- 54. two calls over one set -> the finding names the one that can build ----
service whichcall docker-compose.yml 'x/app:latest' build
gate_script whichcall check.sh 'docker compose -f docker-compose.yml exec -T app php vendor/bin/phpunit
docker compose -f docker-compose.yml up -d app'
run whichcall
matches 'case 54: the finding names the call that can build the set' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:2 builds image tag x/app:latest'
matches 'case 54: and quotes that call, not the one beside it' "${OUT}" \
    'gate run: +docker compose up over docker-compose\.yml \(-f\)$'
equals  'case 54: exit code' "${RC}" 1

# --- 55. -f=value names a file the way -f value does -> FAIL ------------------
service feqval docker-compose.yml 'x/app:latest' build
gate_script feqval check.sh 'docker compose -f=docker-compose.yml up -d'
run feqval
matches 'case 55: -f=value is read as a file name' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:1 builds image tag x/app:latest'
equals  'case 55: exit code' "${RC}" 1

# --- 56. -f in another directory is not the file of the same name here --------
service subdirf docker-compose.yml 'x/app:latest' build
gate_script subdirf check.sh 'docker compose -f infra/docker-compose.yml up -d'
run subdirf
matches 'case 56: a -f under another directory is named, not resolved here' "${OUT}" \
    'unread -f values: +infra/docker-compose\.yml \(not beside this root\) in scripts/check\.sh:1$'
matches 'case 56: and the root is not passed on it either' "${OUT}" \
    '^FAIL .*: 1 compose call\(s\) here name files this check could not read, so what they build is not judged$'
equals  'case 56: exit code' "${RC}" 1

# --- 57. a -f wrapper defined differently in two branches -> not one file set --
service wrapbranch docker-compose.yml 'x/app:latest' build
overlay wrapbranch docker-compose.ci.yml app 'x/app:ci'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script wrapbranch check.sh 'if [ -n "${FAST:-}" ]; then
  DC=(docker compose -f docker-compose.yml)
else
  DC=(docker compose -f docker-compose.yml -f docker-compose.ci.yml)
fi
"${DC[@]}" up -d app'
run wrapbranch
matches 'case 57: a wrapper with two possible file sets is not read as the last one' "${OUT}" \
    'unread -f values: +DC \(more than one file set is possible above this line\) in scripts/check\.sh:6$'
lacks   'case 57: so the safe branch does not clear the root' "${OUT}" '^ok '
equals  'case 57: exit code' "${RC}" 1

# --- 58. -f under a directory only the environment names -> not a name match ---
service vardirf docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script vardirf check.sh 'docker compose -f "$SHARED/docker-compose.yml" up -d'
run vardirf
# shellcheck disable=SC2016  # the expected text quotes the fixture's own $SHARED
matches 'case 58: a -f under an unknown directory is named, not matched by basename' "${OUT}" \
    'unread -f values: +"\$SHARED/docker-compose\.yml" \(under a directory only the environment names\) in scripts/check\.sh:1$'
lacks   'case 58: and the file of that name here is not judged in its place' "${OUT}" 'builds x/app:latest'
equals  'case 58: exit code' "${RC}" 1

# --- 59. a source written as $(dirname "$0")/lib.sh is followed ---------------
service srcdyn docker-compose.yml 'x/app:latest' build
gate_script srcdyn lib.sh 'export COMPOSE_FILE=docker-compose.yml'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script srcdyn check.sh '. "$(dirname "$0")/lib.sh"
docker compose up -d'
run srcdyn
matches 'case 59: a source naming the script own directory is resolved' "${OUT}" \
    'gate runs: +docker-compose\.yml \(scripts/check\.sh:2, COMPOSE_FILE\) builds x/app:latest$'
equals  'case 59: exit code' "${RC}" 1

# --- 59b. the same source, unreadable -> the whole argument is named ----------
service srcdyngone docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script srcdyngone check.sh '. "$(dirname "$0")/missing-lib.sh"
docker compose up -d'
run srcdyngone
# shellcheck disable=SC2016  # the expected text quotes the fixture's own $(dirname "$0")
matches 'case 59b: the message carries the whole source argument' "${OUT}" \
    'COMPOSE_FILE, which \$\(dirname \$0\)/missing-lib\.sh \(sourced at line 1\) may set in scripts/check\.sh:2$'
equals  'case 59b: exit code' "${RC}" 1

# --- 60. COMPOSE_FILE set two sources deep -> still the file set --------------
service srcnest docker-compose.yml 'x/app:latest' build
gate_script srcnest inner.sh 'export COMPOSE_FILE=docker-compose.yml'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script srcnest outer.sh '. "$(dirname "$0")/inner.sh"'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script srcnest check.sh '. "$(dirname "$0")/outer.sh"
docker compose up -d'
run srcnest
matches 'case 60: a chain of sources is followed, not read as compose default' "${OUT}" \
    'gate runs: +docker-compose\.yml \(scripts/check\.sh:2, COMPOSE_FILE\) builds x/app:latest$'
equals  'case 60: exit code' "${RC}" 1

# --- 61. a call that cannot build -> the finding says it runs the tag ---------
service execonly docker-compose.yml 'x/app:latest' build
gate_script execonly check.sh 'docker compose exec -T app php vendor/bin/phpunit'
run execonly
matches 'case 61: a call with no build in it runs the tag' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:1 runs image tag x/app:latest, which production is recreated from$'
lacks   'case 61: and is never reported as building it' "${OUT}" 'scripts/check\.sh:1 builds image tag'
equals  'case 61: exit code' "${RC}" 1

# --- 62. a call continued over nine lines -> its subcommand is still read -----
service longcall docker-compose.yml 'x/app:latest' build
gate_script longcall check.sh 'docker compose \
  -f docker-compose.yml \
  --ansi never \
  --progress plain \
  -p acme \
  --project-directory . \
  --env-file .env \
  --parallel 2 \
  --profile ci \
  up -d app'
run longcall
matches 'case 62: the subcommand past the eighth continuation is read' "${OUT}" \
    'gate run: +docker compose up over docker-compose\.yml \(-f\)$'
lacks   'case 62: and the \ that joined the lines is not the subcommand' "${OUT}" 'docker compose \\ over'
equals  'case 62: exit code' "${RC}" 1

# --- 62b. the same call ending in an idle subcommand -> named, and passes -----
service longidle docker-compose.yml 'x/app:latest' build
gate_script longidle check.sh 'docker compose \
  -f docker-compose.yml \
  --ansi never \
  --progress plain \
  -p acme \
  --project-directory . \
  --env-file .env \
  --parallel 2 \
  --profile ci \
  config --services'
run longidle
matches 'case 62b: the subcommand it really runs is the one reported' "${OUT}" \
    'gate runs: +docker-compose\.yml \(scripts/check\.sh:1, -f\) config builds nothing$'
equals  'case 62b: exit code' "${RC}" 0

# --- 63. a compose line inside a heredoc body is not a call -------------------
service hdoc docker-compose.yml 'x/app:latest' build
gate_script hdoc check.sh 'cat <<EOF
docker compose -f docker-compose.yml up -d app
EOF'
run hdoc
lacks   'case 63: a heredoc body is not a line naming a call' "${OUT}" 'unjudged calls'
matches 'case 63: and the root passes on what is really run' "${OUT}" '^ok '
equals  'case 63: exit code' "${RC}" 0

# --- 64. a wrapper consumed by a later call -> judged once, where it is used --
service arrwrap docker-compose.yml 'x/app:latest' build
overlay arrwrap docker-compose.ci.yml app 'x/app:ci'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrwrap check.sh 'DC=(docker compose -f docker-compose.yml)
"${DC[@]}" -f docker-compose.ci.yml up -d app'
run arrwrap
matches 'case 64: the set is judged at the line that uses the wrapper' "${OUT}" \
    'gate runs: +docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:2, -f\) builds x/app:ci$'
lacks   'case 64: and the line that only defines it is not a run of its own' "${OUT}" 'scripts/check\.sh:1'
equals  'case 64: exit code' "${RC}" 0

# --- 64b. the helpers read a big output whose first line matches (card 704) --
# Line 1 matches, then ~1.4 MB more: a piped grep -q would quit early and SIGPIPE
# the writer. Each helper runs in a subshell; only its verdict word is counted.
BIG="needle$(printf '\nfiller%.0s' {1..200000})"
equals 'case 64b: matches sees the match' "$( (matches x "${BIG}" 'needle') 2>/dev/null | grep -c '^ok ')" 1
equals 'case 64b: lacks reports the match' "$( (lacks x "${BIG}" 'needle') 2>&1 >/dev/null | grep -c '^FAIL x ')" 1

# A standards clone in the fixture: the check under test, with a deploy lib beside it.
mkdir -p "${WORK}/es/scripts/lib/deploy" "${WORK}/esbare/scripts" "${WORK}/elsewhere"
cp -- "${UNDER_TEST}" "${WORK}/es/scripts/gate-image-tags.sh"
cp -- "${UNDER_TEST}" "${WORK}/esbare/scripts/gate-image-tags.sh"
printf 'gate_ledger_arm() { :; }\n' >"${WORK}/es/scripts/lib/deploy/ledger.sh"
printf 'export COMPOSE_FILE="docker-compose.yml:docker-compose.ci.yml"\n' >"${WORK}/es/scripts/lib/deploy/files.sh"
printf 'export COMPOSE_FILE="docker-compose.yml"\n' | tee "${WORK}/es/scripts/lib/outside.sh" >"${WORK}/elsewhere/lib.sh"
run_es() { OUT="$(timeout 60 bash -- "${WORK}/$2/scripts/gate-image-tags.sh" "${WORK}/$1" 2>&1)"; RC=$?; }

# The app's pinning helper, in the exact shape the check accepts.
PIN_HELPER="$(cat <<'HELPER'
# shellcheck shell=bash
# Pinned, never read from the caller.
DEPLOY_LIB_CLONE=/srv/engineering-standards
DEPLOY_LIB=/srv/engineering-standards/scripts/lib/deploy
DEPLOY_LIB_SEAM_REFUSED=''
if [[ -n "${DEPLOY_LIB_TEST_CLONE+x}" ]]; then
    if [[ "${DEPLOY_LIB_HARNESS:-}" != deploy-lib-test ]] || (( EUID == 0 )); then
        DEPLOY_LIB_SEAM_REFUSED='DEPLOY_LIB_TEST_CLONE is set, and it is honoured only for deploy-lib-test.sh run unprivileged'
    else
        DEPLOY_LIB_CLONE=$DEPLOY_LIB_TEST_CLONE
        DEPLOY_LIB=$DEPLOY_LIB_CLONE/scripts/lib/gate/../deploy
    fi
fi

deploy_lib_ready() { [[ -s "$DEPLOY_LIB/ledger.sh" ]] || printf '%s missing\n' "${DEPLOY_LIB}" >&2; }
HELPER
)"
PIN_HELPER="${PIN_HELPER/gate\/..\/deploy/deploy}"
pin_helper() { mkdir -p "${WORK}/$1/scripts/lib/gate"; printf '%s\n' "${2:-${PIN_HELPER}}" >"${WORK}/$1/scripts/lib/gate/deploy-lib.sh"; }
# shellcheck disable=SC2016  # the fixture's own text
PIN_SRC='. "$(dirname "$0")/lib/gate/deploy-lib.sh"'

# --- 65. the deploy lib sourced below the helper, above a bare call -> followed, judged
service eslib docker-compose.yml 'x/app:latest' build
pin_helper eslib
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eslib e2e.sh "${PIN_SRC}"'
. "${DEPLOY_LIB}/ledger.sh"
gate_ledger_arm
DOWN=(docker compose -p acme)
"${DOWN[@]}" down -v'
run_es eslib es
lacks   'case 65: the deploy lib is followed, not an unread source' "${OUT}" 'sourced at line'
matches 'case 65: and the bare call below the arm is judged' "${OUT}" '^ok '
equals  'case 65: exit code' "${RC}" 0

# --- 65b. what the deploy lib assigns is read, braces or none -----------------
service eslibset docker-compose.yml 'x/app:latest' build
overlay eslibset docker-compose.ci.yml app 'x/app:ci'
pin_helper eslibset
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eslibset check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es eslibset es
matches 'case 65b: a COMPOSE_FILE the deploy lib sets decides the file set' "${OUT}" \
    'gate runs: +docker-compose\.yml \+ docker-compose\.ci\.yml \(scripts/check\.sh:3, COMPOSE_FILE\) builds x/app:ci$'
equals  'case 65b: exit code' "${RC}" 0

# --- 66. $DEPLOY_LIB/.. leaves the deploy lib -> not followed, unjudged ----------
service esescape docker-compose.yml 'x/app:latest' build
pin_helper esescape
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esescape check.sh "${PIN_SRC}"'
. "${DEPLOY_LIB}/../outside.sh"
docker compose up -d'
run_es esescape es
# shellcheck disable=SC2016  # the expected text quotes the fixture's own ${DEPLOY_LIB}
matches 'case 66: a path climbing out of the deploy lib is not followed' "${OUT}" \
    'COMPOSE_FILE, which \$\{DEPLOY_LIB\}/\.\./outside\.sh \(sourced at line 2\) may set in scripts/check\.sh:3$'
equals  'case 66: exit code' "${RC}" 1

# --- 67. a clone with no deploy lib -> nothing outside this root is followed ----
service esnone docker-compose.yml 'x/app:latest' build
gate_script esnone check.sh ". \"${WORK}/elsewhere/lib.sh\"
docker compose up -d"
run_es esnone esbare
matches 'case 67: with no deploy lib beside the check, an outside path is unread' "${OUT}" \
    'COMPOSE_FILE, which .*/elsewhere/lib\.sh \(sourced at line 1\) may set in scripts/check\.sh:2$'
equals  'case 67: exit code' "${RC}" 1

unread() { # $1 case, $2 why: the source line is not followed, so the bare call is unjudged
    matches "case $1: $2" "${OUT}" '\(sourced at line [0-9]+\) may set in scripts/check\.sh:[0-9]+$'
    equals  "case $1: exit code" "${RC}" 1
}
followed() { # $1 case, $2 why, $3 the compose call's line: the lib's COMPOSE_FILE decides the set
    matches "case $1: $2" "${OUT}" \
        "gate runs: +docker-compose\\.yml \\+ docker-compose\\.ci\\.yml \\(scripts/check\\.sh:$3, COMPOSE_FILE\\) builds x/app:ci\$"
    equals  "case $1: exit code" "${RC}" 0
}
# The same root each time: what the deploy lib sets would pass it, its own vendor copy would not.
lib_root() {
    service "$1" docker-compose.yml 'x/app:latest' build
    overlay "$1" docker-compose.ci.yml app 'x/app:ci'
    mkdir -p "${WORK}/$1/scripts/vendor"
    printf 'export COMPOSE_FILE="docker-compose.yml"\n' | tee "${WORK}/$1/scripts/vendor/files.sh" >"${WORK}/$1/ledger.sh"
    printf 'scripts/vendor\n' >"${WORK}/$1/lib.conf"
}

# --- 68. the helper pins, then the gate points DEPLOY_LIB at its own copy -> unjudged
lib_root esvendor
pin_helper esvendor
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esvendor check.sh "${PIN_SRC}"'
DEPLOY_LIB="$(dirname "$0")/vendor"
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es esvendor es
unread 68 'a DEPLOY_LIB the gate sets after the helper is not read as the clone lib'

# --- 68b. the gate pins DEPLOY_LIB itself, with no helper -> unjudged ------------
lib_root espinned
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script espinned check.sh 'DEPLOY_LIB=/srv/engineering-standards/scripts/lib/deploy
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es espinned es
unread 68b 'a pin written anywhere but the helper is not proof'

# --- 68c/68d. DEPLOY_LIB set by expansion or read after the helper -> unjudged ---
lib_root esdefault
pin_helper esdefault
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esdefault check.sh "${PIN_SRC}"'
: "${DEPLOY_LIB:=scripts/vendor}"
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es esdefault es
unread 68c 'a := default expansion is not a plain read'
lib_root esread
pin_helper esread
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esread check.sh "${PIN_SRC}"'
read -r DEPLOY_LIB <lib.conf
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es esread es
unread 68d 'a DEPLOY_LIB read from input is not read as the clone lib'

# --- 69/70. the clone lib reached by any other path -> not followed -------------
lib_root esliteral
gate_script esliteral check.sh ". \"${WORK}/es/scripts/lib/deploy/files.sh\"
docker compose up -d"
run_es esliteral es
unread 69 'a literal path into the clone lib is not followed'
lib_root esother
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esother check.sh '. "$OTHER/scripts/lib/deploy/files.sh"
docker compose up -d'
OUT="$(cd "${WORK}/es" && bash -- "${WORK}/es/scripts/gate-image-tags.sh" "${WORK}/esother" 2>&1)"; RC=$?
unread 70 'another variable landing in the clone lib from its cwd is not followed'

# --- 71. a symlink in the lib pointing outside it -> not followed ---------------
ln -s "${WORK}/elsewhere/lib.sh" "${WORK}/es/scripts/lib/deploy/away.sh"
lib_root essymlink
pin_helper essymlink
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script essymlink check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/away.sh"
docker compose up -d'
run_es essymlink es
unread 71 'a lib file that links outside the lib is not followed'

# --- 72. no deploy lib beside the check -> $DEPLOY_LIB/ is not read from the app root
lib_root esnolib
pin_helper esnolib
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esnolib check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/ledger.sh"
docker compose up -d'
run_es esnolib esbare
unread 72 'with no deploy lib, a same-named file in the app is not read as it'

# --- 73. the check run through a symlinked clone path -> still followed ---------
ln -s "${WORK}/es" "${WORK}/eslink"
lib_root eslinked
pin_helper eslinked
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eslinked check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es eslinked eslink
followed 73 'a clone reached through a symlink still follows its lib' 3

# --- 74. every way round the pin the review found -> unjudged, helper or none ---
# shellcheck disable=SC2016  # the fixtures are scripts, not this one's expansion
forms=('eval "DEPLOY_LIB=$(dirname "$0")/vendor"'
    'IFS= read -r DEPLOY_LIB <lib.conf'
    'if DEPLOY_LIB=scripts/vendor; then :; fi'
    'export A=1 DEPLOY_LIB=scripts/vendor'
    'declare -n r=DEPLOY_LIB
r=scripts/vendor'
    'while read -r DEPLOY_LIB; do break; done <lib.conf'
    'unset DEPLOY_LIB'
    'exec {DEPLOY_LIB}</dev/null'
    ': "${DEPLOY_LIB%/*}"')
# An eval above the call is refused by its own reason before the source line's (card 1256).
form_unread() {
    if [[ "${form}" == eval* ]]; then
        matches "case $1: $2" "${OUT}" "unread -f values: +${CF_UNREAD} in scripts/check\\.sh:[0-9]+\$"
        equals  "case $1: exit code" "${RC}" 1
    else
        unread "$1" "$2"
    fi
}
i=0
for form in "${forms[@]}"; do
    i=$((i + 1))
    lib_root "esform${i}"
    # shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
    gate_script "esform${i}" check.sh "${form}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
    run_es "esform${i}" es
    form_unread "74.${i}" "with no helper: ${form%%$'\n'*}"
    pin_helper "esform${i}"
    # shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
    gate_script "esform${i}" check.sh "${PIN_SRC}
${form}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
    run_es "esform${i}" es
    form_unread "74.${i}h" "below the helper: ${form%%$'\n'*}"
done

# --- 74b. DEPLOY_LIB set in another sourced file, or only inherited -> unjudged --
lib_root esother1
pin_helper esother1
mkdir -p "${WORK}/esother1/scripts/lib"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
printf 'DEPLOY_LIB="$(dirname "${BASH_SOURCE[0]}")/../vendor"\n' >"${WORK}/esother1/scripts/lib/set.sh"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esother1 check.sh "${PIN_SRC}"'
. "$(dirname "$0")/lib/set.sh"
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es esother1 es
unread 74b 'a DEPLOY_LIB another sourced file sets is not read as the clone lib'
lib_root esinherit
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esinherit check.sh '. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es esinherit es
unread 74c 'a DEPLOY_LIB only inherited from the caller is not read as the clone lib'

# --- 74d. review probe p1: the helper path holds a vendor assignment, not the pin
lib_root esprobe1
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
pin_helper esprobe1 'DEPLOY_LIB="$(dirname "${BASH_SOURCE[0]}")/../../vendor"'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esprobe1 check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es esprobe1 es
unread 74d 'a helper that sets DEPLOY_LIB to a vendor copy is not the pin'

# --- 74e. review probe p2: the gate sets DEPLOY_LIB, a sourced file holds the line
lib_root esprobe2
pin_helper esprobe2
mkdir -p "${WORK}/esprobe2/scripts/lib"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
printf '. "$DEPLOY_LIB/files.sh"\n' >"${WORK}/esprobe2/scripts/lib/use.sh"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esprobe2 check.sh "${PIN_SRC}"'
DEPLOY_LIB="$(dirname "$0")/vendor"
. "$(dirname "$0")/lib/use.sh"
docker compose up -d'
run_es esprobe2 es
unread 74e 'a line in a sourced file is unjudged when the gate rewrites DEPLOY_LIB'

# --- 75. the helper reached through another sourced file, plain reads elsewhere -> followed
lib_root esnested
pin_helper esnested
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
printf '. "$(dirname "${BASH_SOURCE[0]}")/gate/deploy-lib.sh"\nGATE_DEPLOY_LIB_SUITE=x MY_DEPLOY_LIB=y DEPLOY_LIB_DIR=z\n' >"${WORK}/esnested/scripts/lib/boot.sh"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esnested check.sh '. "$(dirname "$0")/lib/boot.sh"
. "$DEPLOY_LIB/files.sh"
docker run -v "$DEPLOY_LIB:${DEPLOY_LIB}:ro" busybox true
docker compose up -d'
run_es esnested es
followed 75 'a helper sourced through another file pins the line below it' 4

# --- 76. a helper not in the exact shape -> unjudged ---------------------------
helper_case() { # $1 case, $2 why, $3 the helper's text
    lib_root "eshelp$1"
    pin_helper "eshelp$1" "$3"
    # shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
    gate_script "eshelp$1" check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
    run_es "eshelp$1" es
    unread "76$1" "$2"
}
helper_case a 'a helper with an extra DEPLOY_LIB line' "${PIN_HELPER}
DEPLOY_LIB=scripts/vendor"
helper_case b 'a helper pinning another path' "${PIN_HELPER/scripts\/lib\/deploy$'\n'/scripts\/vendor$'\n'}"
helper_case c 'a helper running code before its pin' "if false; then
${PIN_HELPER}
fi"
helper_case d 'a helper whose seam is not inside the root guard' "${PIN_HELPER/ || (( EUID == 0 ))/}"
helper_case e 'a helper cut off inside its pin block' "${PIN_HELPER%%$'\n'if \[\[*}"
helper_case f 'a helper with its seam line moved' "${PIN_HELPER/        DEPLOY_LIB_CLONE=\$DEPLOY_LIB_TEST_CLONE$'\n'/}"
lib_root eshelpg
mkdir -p "${WORK}/eshelpg/scripts/lib"
printf '%s\n' "${PIN_HELPER}" >"${WORK}/eshelpg/scripts/lib/deploy-lib.sh"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eshelpg check.sh '. "$(dirname "$0")/lib/deploy-lib.sh"
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es eshelpg es
unread 76g 'the helper text at any other path is not the helper'
helper_case h 'whitespace is normalised, nothing else' "${PIN_HELPER/DEPLOY_LIB_CLONE=\/srv\/engineering-standards/DEPLOY_LIB_CLONE=\"\/srv\/engineering-standards\"}"
helper_case i 'a blank line inside the pin block' "${PIN_HELPER/$'\n'if \[\[ -n/$'\n\n'if [[ -n}"

# --- 76j. the same helper, reindented with tabs and trailing blanks -> followed --
lib_root eshelpj
pin_helper eshelpj "$(printf '%s\n' "${PIN_HELPER}" | sed -e 's/^    /\t/' -e 's/$/  /')"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eshelpj check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es eshelpj es
followed 76j 'only whitespace differs, so the helper still pins' 3

# --- 77. the helper sourced below the line -> unjudged ------------------------
lib_root esbelow
pin_helper esbelow
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esbelow check.sh '. "$DEPLOY_LIB/files.sh"
'"${PIN_SRC}"'
docker compose up -d'
run_es esbelow es
unread 77 'a helper sourced below the line does not pin it'

# --- 78. the token in a comment of another file -> unjudged (comments are not parsed)
lib_root escomment
pin_helper escomment
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script escomment check.sh "${PIN_SRC}"'
# DEPLOY_LIB=scripts/vendor would vendor it
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es escomment es
unread 78 'a DEPLOY_LIB write in a comment still makes the line unjudged'

# --- 79. a write in a file sourced after the line -> unjudged ------------------
lib_root eslater
pin_helper eslater
printf 'DEPLOY_LIB=scripts/vendor\n' >"${WORK}/eslater/scripts/vendor/later.sh"
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eslater check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
. "$(dirname "$0")/vendor/later.sh"
docker compose up -d'
run_es eslater es
matches 'case 79: a write anywhere in the chain unjudges the lib line' "${OUT}" \
    'files\.sh \(sourced at line 2\) may set in scripts/check\.sh:4$'
equals  'case 79: exit code' "${RC}" 1
lib_root eslater2
pin_helper eslater2
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eslater2 check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d
. "$NOPE/unread.sh"
. "$(dirname "$0")/vendor/later.sh"'
printf 'DEPLOY_LIB=scripts/vendor\n' >"${WORK}/eslater2/scripts/vendor/later.sh"
run_es eslater2 es
matches 'case 79b: the lib line, not a later unread one, unjudges the call' "${OUT}" \
    'files\.sh \(sourced at line 2\) may set in scripts/check\.sh:3$'
equals  'case 79b: exit code' "${RC}" 1

# --- 80. each gate script proves its own pin -> nothing carries over between them
service eseach docker-compose.yml 'x/app:latest' build
overlay eseach docker-compose.ci.yml app 'x/app:ci'
pin_helper eseach
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eseach check.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script eseach e2e.sh '. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es eseach es
matches 'case 80: a helper one gate script sources does not pin another' "${OUT}" \
    'files\.sh \(sourced at line 1\) may set in scripts/e2e\.sh:2$'
equals  'case 80: exit code' "${RC}" 1
service esclean docker-compose.yml 'x/app:latest' build
overlay esclean docker-compose.ci.yml app 'x/app:ci'
pin_helper esclean
gate_script esclean check.sh 'DEPLOY_LIB=scripts/vendor'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script esclean e2e.sh "${PIN_SRC}"'
. "$DEPLOY_LIB/files.sh"
docker compose up -d'
run_es esclean es
matches 'case 80b: a write in one gate script does not unjudge another' "${OUT}" \
    'docker-compose\.ci\.yml \(scripts/e2e\.sh:3, COMPOSE_FILE\) builds x/app:ci$'
equals  'case 80b: exit code' "${RC}" 0

# --- 81. a write to a seam name outside the pin block -> unjudged; DEPLOY_LIB_CLONE never moves the lib
seam_case() { # $1 case, $2 the gate's text above the helper, $3 the line that sources the helper
    lib_root "es81$1"
    pin_helper "es81$1"
    # shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
    gate_script "es81$1" check.sh "$2
$3"'
. "$DEPLOY_LIB/files.sh"
docker compose build'
    run_es "es81$1" es
}
seam_case a 'export DEPLOY_LIB_HARNESS=deploy-lib-test DEPLOY_LIB_TEST_CLONE=/x' "${PIN_SRC}"
unread 81a 'an exported DEPLOY_LIB_HARNESS and DEPLOY_LIB_TEST_CLONE unjudge the lib line'
seam_case b 'DEPLOY_LIB_HARNESS=deploy-lib-test' "${PIN_SRC}"
unread 81b 'a plain DEPLOY_LIB_HARNESS assignment unjudges the lib line'
seam_case c 'true' "${PIN_SRC}
DEPLOY_LIB_TEST_CLONE=/x env"
unread 81c 'a DEPLOY_LIB_TEST_CLONE env prefix on a command unjudges the lib line'
seam_case d 'true' "${PIN_SRC}
DEPLOY_LIB_CLONE=/x"
followed 81d 'a DEPLOY_LIB_CLONE write leaves DEPLOY_LIB pinned, so the lib is followed' 5
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
seam_case e 'true' "${PIN_SRC}"'
echo "${DEPLOY_LIB_HARNESS}"'
followed 81e 'a plain read of a seam name is not a write' 5
seam_case f 'export DEPLOY\_LIB_HARNESS=deploy-lib-test' "${PIN_SRC}"
unread 81f 'a seam name written in pieces unjudges the lib line'

# --- 82. a here-string is not a heredoc -> the build below it is still judged --
service hstr docker-compose.yml 'x/app:latest' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script hstr check.sh 'read -r a <<<y
read -r b <<< "$v"
read -r c <<<'"'"'EOF'"'"'
x=1; read -r d <<<EOF
docker compose -f docker-compose.yml build app'
run hstr
matches 'case 82: the build below four here-strings is found' "${OUT}" \
    'FAIL .*: the gate run at scripts/check\.sh:5 builds image tag x/app:latest'
equals  'case 82: exit code' "${RC}" 1

# --- 83. a quoted <<- heredoc still hides its body ------------------------------
service hdocq docker-compose.yml 'x/app:latest' build
gate_script hdocq check.sh "cat <<-'EOF'
	docker compose -f docker-compose.yml build app
	EOF"
run hdocq
lacks   'case 83: a <<- heredoc body is not a call' "${OUT}" 'builds image tag|unjudged calls'
equals  'case 83: exit code' "${RC}" 0

# --- 84. an array word among the compose options -> still FAIL, and says why --
service arropt docker-compose.yml    'mem/app:latest' build
service arropt docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arropt ci.sh 'A=(--env-file .env.arrvalue)
docker compose --project-directory . "${A[@]}" -f docker-compose.yml -f docker-compose.ci.yml up -d app'
run arropt
matches 'case 84: the array word is named by file and line, and why it is not read' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read \(decision why-the-guard-reads-no-arrays\), so no -f after it was read and the run runs image tag mem/app:latest, which production is recreated from$'
lacks   "case 84: and the array's value is never printed" "${OUT}" 'arrvalue|env-file'
equals  'case 84: exit code' "${RC}" 1

# --- 84b. the same with "${A[*]}" -> the same line ----------------------------
service arrstar docker-compose.yml    'mem/app:latest' build
service arrstar docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrstar ci.sh 'A=(--env-file .env.arrvalue)
docker compose "${A[*]}" -f docker-compose.yml -f docker-compose.ci.yml up -d app'
run arrstar
matches 'case 84b: a [*] array word gets the same line' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read \(decision why-the-guard-reads-no-arrays\)'
lacks   "case 84b: and the array's value is never printed" "${OUT}" 'arrvalue|env-file'
equals  'case 84b: exit code' "${RC}" 1

# --- 84c. a production -f before the array word is the cause -> generic line --
service arrpre docker-compose.yml    'mem/app:latest' build
service arrpre docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrpre ci.sh 'docker compose -f docker-compose.yml "${A[@]}" up -d app'
run arrpre
matches 'case 84c: the -f read before the array word is blamed' "${OUT}" \
    '^FAIL .*: the gate run at scripts/ci\.sh:1 runs image tag mem/app:latest, which production is recreated from$'
lacks   'case 84c: and not the default-fallback array line' "${OUT}" 'so no -f after it was read'
equals  'case 84c: exit code' "${RC}" 1

# --- 85. an array word after a read -f holding the production file -> FAIL -----
service arrafter docker-compose.yml    'mem/app:latest' build
service arrafter docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrafter ci.sh 'A=(--env-file .env.arrvalue -f docker-compose.yml)
docker compose -f docker-compose.ci.yml "${A[@]}" build app'
run arrafter
matches 'case 85: the unread array word is named by file and line' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read \(decision why-the-guard-reads-no-arrays\), so the files it may name are not judged$'
matches 'case 85: and counted' "${OUT}" '^gate-image-tags: 1 unread array word\(s\) among compose options'
lacks   "case 85: and the array's value is never printed" "${OUT}" 'arrvalue|env-file'
equals  'case 85: exit code' "${RC}" 1

# --- 85b. the same array word holding only harmless options -> FAIL too ---------
service arrharm docker-compose.yml    'mem/app:latest' build
service arrharm docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrharm ci.sh 'A=(--env-file .env.arrvalue)
docker compose -f docker-compose.ci.yml "${A[*]}" build app'
run arrharm
matches 'case 85b: an array word is refused, not read' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read'
lacks   "case 85b: and the array's value is never printed" "${OUT}" 'arrvalue|env-file'
equals  'case 85b: exit code' "${RC}" 1

# --- 85c. the bare ${A[@]} form after a read -f -> FAIL --------------------------
service arrbare docker-compose.yml    'mem/app:latest' build
service arrbare docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrbare ci.sh 'A=(-f docker-compose.yml)
docker compose -f docker-compose.ci.yml ${A[@]} build app'
run arrbare
matches 'case 85c: the bare array word is refused too' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read'
equals  'case 85c: exit code' "${RC}" 1

# --- 85d. an array that is the whole command is read as before -> PASS ----------
service arrcmd docker-compose.yml    'mem/app:latest' build
service arrcmd docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrcmd ci.sh 'COMPOSE=(docker compose -f docker-compose.ci.yml)
"${COMPOSE[@]}" build app'
run arrcmd
lacks   'case 85d: a whole-command array is not an unread option' "${OUT}" 'array word'
equals  'case 85d: exit code' "${RC}" 0

# --- 85e. an array in the value slot of --profile after a read -f -> FAIL --------
service arrprof docker-compose.yml    'mem/app:latest' build
service arrprof docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrprof ci.sh 'A=(arrvalue -f docker-compose.yml)
docker compose -f docker-compose.ci.yml --profile "${A[@]}" build app'
run arrprof
matches 'case 85e: an array in a value slot is refused' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read'
lacks   "case 85e: and the array's value is never printed" "${OUT}" 'arrvalue'
equals  'case 85e: exit code' "${RC}" 1

# --- 85f. an array in the value slot of -p after a read -f -> FAIL ---------------
service arrpval docker-compose.yml    'mem/app:latest' build
service arrpval docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrpval ci.sh 'A=(arrvalue -f docker-compose.yml)
docker compose -f docker-compose.ci.yml -p "${A[@]}" build app'
run arrpval
matches 'case 85f: an array in the -p value slot is refused' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read'
lacks   "case 85f: and the array's value is never printed" "${OUT}" 'arrvalue'
equals  'case 85f: exit code' "${RC}" 1

# --- 85g. an array expansion with an operator after a read -f -> FAIL ------------
service arrop docker-compose.yml    'mem/app:latest' build
service arrop docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrop ci.sh 'A=(--env-file .env.arrvalue -f docker-compose.yml)
docker compose -f docker-compose.ci.yml "${A[@]:-}" build app'
run arrop
matches 'case 85g: an array expansion with an operator is refused' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read'
lacks   "case 85g: and the array's value is never printed" "${OUT}" 'arrvalue'
equals  'case 85g: exit code' "${RC}" 1

# --- 85h. an array glued to an option after a read -f -> FAIL --------------------
service arrglue docker-compose.yml    'mem/app:latest' build
service arrglue docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrglue ci.sh 'A=(.env.arrvalue -f docker-compose.yml)
docker compose -f docker-compose.ci.yml "--env-file=${A[@]}" build app'
run arrglue
matches 'case 85h: an array glued to an option is refused' "${OUT}" \
    '^FAIL .*: an array word among the compose options at scripts/ci\.sh:2 is not read'
lacks   "case 85h: and the array's value is never printed" "${OUT}" 'arrvalue'
equals  'case 85h: exit code' "${RC}" 1

# --- 85i. sentinel: a refused array's value never reaches the output -------------
service arrsent docker-compose.yml    'mem/app:latest' build
service arrsent docker-compose.ci.yml 'mem/app:ci' build
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script arrsent ci.sh 'A=(SENTINEL-85i -f docker-compose.yml)
docker compose -f docker-compose.ci.yml --ansi "${A[@]}" build app'
run arrsent
equals  'case 85i: exit code' "${RC}" 1
lacks   "case 85i: the array's value never appears" "${OUT}" 'SENTINEL-85i'

# --- 86. a *local* compose file is production-side, not unrecognised -> PASS ----
service localprod docker-compose.yml       'qp/app:latest' build
service localprod docker-compose.local.yml 'qp/app:local' build
service localprod docker-compose.ci.yml    'qp/app:ci' build
gate_script localprod ci.sh 'docker compose -f docker-compose.ci.yml build app'
run localprod
lacks   'case 86: a *local* file is not unrecognised' "${OUT}" 'unrecognised|named neither'
equals  'case 86: exit code' "${RC}" 0

# --- 86b. a *local* file building a gate tag still shares it -> FAIL -------------
service localshared docker-compose.local.yml 'qp/app:ci' build
service localshared docker-compose.ci.yml    'qp/app:ci' build
run localshared
matches 'case 86b: the shared tag is named' "${OUT}" 'FAIL .*: image tag qp/app:ci is built for the gate and run in production'
matches 'case 86b: the *local* file is the production side' "${OUT}" 'production: +docker-compose\.local\.yml:5$'
equals  'case 86b: exit code' "${RC}" 1

# --- 86c. a gate run over a *local* file reaches production -> FAIL -------------
service localrun docker-compose.local.yml 'qp/app:local' build
service localrun docker-compose.ci.yml    'qp/app:ci' build
gate_script localrun ci.sh 'docker compose -f docker-compose.local.yml build app'
run localrun
matches 'case 86c: the gate run is refused' "${OUT}" \
    'FAIL .*: the gate run at scripts/ci\.sh:1 builds image tag qp/app:local, which production is recreated from'
equals  'case 86c: exit code' "${RC}" 1

# --- 86d. *local-e2e* stays gate-side: the e2e arm is read first -> FAIL ---------
service locale2e docker-compose.local-e2e.yml 'qp/app:latest' build
service locale2e docker-compose.yml           'qp/app:latest' build
run locale2e
matches 'case 86d: the e2e file is the gate side' "${OUT}" 'gate: +docker-compose\.local-e2e\.yml:5$'
equals  'case 86d: exit code' "${RC}" 1

# --- 107. any one awk program file missing, or empty -> refused before anything is read
for awkname in read-images read-gate-sets compose-name deploy-lib-reads-only \
               tag-sourced-assignments source-lines judge-records; do
    for broken in missing empty; do
        dir="${WORK}/awk-${broken}-${awkname}"
        mkdir -p "${dir}"
        cp -p "${SCRIPT_DIR}/gate-image-tags.d/"*.awk "${dir}/"
        if [ "${broken}" = missing ]; then rm -f "${dir:?}/${awkname:?}.awk"; else : >"${dir}/${awkname}.awk"; fi
        sed "s|${CENTRAL_AWK}|${dir}/|g" "${CHECK}" >"${dir}/gate-image-tags.sh"
        OUT="$(timeout 60 bash -- "${dir}/gate-image-tags.sh" "${WORK}/eslib" 2>&1)"; RC=$?
        matches "case 107 ${broken} ${awkname}: the awk program is refused, by name" "${OUT}" \
            "^gate-image-tags: awk program .*/awk-${broken}-${awkname}/${awkname}\\.awk is missing or empty — nothing was examined, so this is refused, not passed \\(C9\\)\$"
        lacks   "case 107 ${broken} ${awkname}: and no root was examined" "${OUT}" '^gate-image-tags: /'
        equals  "case 107 ${broken} ${awkname}: exit code" "${RC}" 2
    done
done

# --- 108-119. card 1256: shapes the line reader misread after ES #100 ---------------
# $1 case, $2 project, $3 the e2e.sh text, $4 unread|below|envodd|prod|gate, $5 the call's line
shape_case() {
    service "$2" docker-compose.yml 'x/app:latest' build
    overlay "$2" docker-compose.ci.yml app 'x/app:ci'
    gate_script "$2" e2e.sh "$3"
    run "$2"
    case "$4" in
        unread)
            matches "case $1: $2 sets COMPOSE_FILE off a plain top-level line, so the build is unread" "${OUT}" \
                "unread -f values: +${CF_UNREAD} in scripts/e2e\\.sh:$5\$"
            equals  "case $1: $2 exit code" "${RC}" 1 ;;
        below)
            matches "case $1: $2 sets COMPOSE_FILE below a call in a block or function, so the build is unread" "${OUT}" \
                "unread -f values: +${CF_BELOW} in scripts/e2e\\.sh:$5\$"
            equals  "case $1: $2 exit code" "${RC}" 1 ;;
        envodd)
            matches "case $1: $2 names an env option this check does not read, so the build is unread" "${OUT}" \
                "unread -f values: +env --[^ ]+ \\(an env option this check does not read\\) in scripts/e2e\\.sh:$5\$"
            equals  "case $1: $2 exit code" "${RC}" 1 ;;
        prod)
            matches "case $1: $2 builds the production tag" "${OUT}" \
                "FAIL .*: the gate run at scripts/e2e\\.sh:$5 builds image tag x/app:latest"
            equals  "case $1: $2 exit code" "${RC}" 1 ;;
        gate)
            matches "case $1: $2 builds only the gate tag" "${OUT}" \
                "gate runs: +docker-compose\\.yml \\+ docker-compose\\.ci\\.yml \\(scripts/e2e\\.sh:$5, [-A-Z_f]+\\) builds x/app:ci\$"
            equals  "case $1: $2 exit code" "${RC}" 0 ;;
    esac
    lacks   "case $1: $2 leaves no call unjudged and no substitution open" "${OUT}" 'never saw close|unjudged calls'
}
CF_GATE='COMPOSE_FILE=docker-compose.yml:docker-compose.ci.yml'
# shellcheck disable=SC2016  # the fixtures are scripts, not this one's expansion
{
    # 108: an export behind if, && or ||, or sharing its line, is not a plain top-level line.
    shape_case 108 condif "if [ -n \"\${CI:-}\" ]; then export ${CF_GATE}; fi
docker compose up -d --build" unread 2
    shape_case 108 condand "[ -n \"\${CI:-}\" ] && export ${CF_GATE}
docker compose up -d --build" unread 2
    shape_case 108 condor "[ -z \"\${CI:-}\" ] || export ${CF_GATE}
docker compose up -d --build" unread 2
    shape_case 108 condsame "export ${CF_GATE}
[ -n \"\${CI:-}\" ] && export ${CF_GATE}
docker compose up -d --build" unread 3
    shape_case 108 condreset "[ -n \"\${CI:-}\" ] && echo ci; export ${CF_GATE}
docker compose up -d --build" unread 2

    # 109: unset, declare -x and local make the call unread; env before the call is read.
    shape_case 109 unsetcf "export ${CF_GATE}
unset COMPOSE_FILE
docker compose up -d --build" unread 3
    shape_case 109 unsetfn "export ${CF_GATE}
unset -f COMPOSE_FILE
docker compose up -d --build" unread 3
    shape_case 109 envunset "export ${CF_GATE}
env -u COMPOSE_FILE docker compose up -d --build" prod 2
    shape_case 109 envclear "export ${CF_GATE}
env -i docker compose up -d --build" prod 2
    shape_case 109 envset "export ${CF_GATE}
env COMPOSE_FILE=docker-compose.yml docker compose up -d --build" prod 2
    shape_case 109 envkeep "export ${CF_GATE}
env -u OTHER FOO=1 docker compose up -d --build" gate 2
    shape_case 109 envunset2 "export ${CF_GATE}
env -u OTHER -u COMPOSE_FILE docker compose up -d --build" prod 2
    shape_case 109 exportn "export COMPOSE_FILE=docker-compose.yml
export -n ${CF_GATE}
docker compose up -d --build" unread 3
    shape_case 109 declx "declare -x ${CF_GATE}
docker compose up -d --build" unread 2
    shape_case 109 declxprod "export ${CF_GATE}
declare -x COMPOSE_FILE=docker-compose.yml
docker compose up -d --build" unread 3
    shape_case 109 localfn "export ${CF_GATE}
f() {
  local COMPOSE_FILE=docker-compose.yml
  docker compose up -d --build
}" unread 4

    # 110: pv's v8_multiline_case_call, a case nested straight after a pattern's ) in "$( )".
    shape_case 110 v8case 'out="$(
case "$m" in
  a) case "$n" in
       b) : ;;
     esac ;;
  c) docker compose -f docker-compose.yml build ;;
esac
)"' prod 6
    shape_case 110 v8caseok 'out="$(
case "$m" in
  a) case "$n" in
       b) : ;;
     esac ;;
  c) docker compose -f docker-compose.yml -f docker-compose.ci.yml build ;;
esac
)"' gate 6
    shape_case 110 v8caseword 'v="$(case "$m" in a) echo case closed ;; esac)"
docker compose -f docker-compose.yml -f docker-compose.ci.yml build' gate 2

    # 111: an assignment later on the line is not above the call.
    shape_case 111 laterprod "export COMPOSE_FILE=docker-compose.yml
docker compose up -d --build; export ${CF_GATE}" prod 2
    shape_case 111 latergate "export ${CF_GATE}
docker compose up -d --build; export COMPOSE_FILE=docker-compose.yml" gate 2
    shape_case 111 laterbare "docker compose up -d --build; export ${CF_GATE}" prod 1

    # 112: an assignment sharing its line with another word is not a plain line.
    shape_case 112 asgonly "${CF_GATE} OUT=\$(docker compose config -q)
docker compose up -d --build" unread 2
    shape_case 112 asgonlyq "${CF_GATE} OUT=\"\$(docker compose config -q)\"
docker compose up -d --build" unread 2
    shape_case 112 asgexport "export ${CF_GATE} OUT=\$(docker compose config -q)
docker compose up -d --build" unread 2

    # 113: a line ending in &&, || or | runs on into the next, so the export there is behind it.
    shape_case 113 andnl "[ -n \"\${CI:-}\" ] &&
  export ${CF_GATE}
docker compose up -d --build" unread 3
    shape_case 113 ornl "[ -z \"\${CI:-}\" ] ||
  export ${CF_GATE}
docker compose up -d --build" unread 3
    shape_case 113 andnlor "test -n \"\${CI:-}\" &&
export ${CF_GATE} || true
docker compose up -d --build" unread 3
    shape_case 113 andnote "[ -n \"\${CI:-}\" ] && # only in CI
  export ${CF_GATE}
docker compose up -d --build" unread 3
    shape_case 113 pipenl "echo hi |
  export ${CF_GATE}
docker compose up -d --build" unread 3
    shape_case 113 andnlok "export ${CF_GATE}
[ -n \"\${CI:-}\" ] &&
  echo ci
docker compose up -d --build" gate 4

    # 114: a bare export -n NAME, declare +x NAME or typeset +x NAME makes the call unread.
    shape_case 114 exportnbare "export ${CF_GATE}
export -n COMPOSE_FILE
docker compose up -d --build" unread 3
    shape_case 114 declplusxbare "export ${CF_GATE}
declare +x COMPOSE_FILE
docker compose up -d --build" unread 3
    shape_case 114 typesetplusxbare "export ${CF_GATE}
typeset +x OTHER COMPOSE_FILE
docker compose up -d --build" unread 3
    shape_case 114 exportnother "export ${CF_GATE}
export -n OTHER
docker compose up -d --build" gate 3

    # 115: export -- is not on the plain list, so it makes the call unread.
    shape_case 115 exportdd "export ${CF_GATE}
export -- COMPOSE_FILE=docker-compose.yml
docker compose up -d --build" unread 3
    shape_case 115 declxdd "export ${CF_GATE}
declare -x -- COMPOSE_FILE=docker-compose.yml
docker compose up -d --build" unread 3
    shape_case 115 unsetdd "export ${CF_GATE}
unset -- COMPOSE_FILE
docker compose up -d --build" unread 3
    shape_case 115 exportddok "export COMPOSE_FILE=docker-compose.yml
export -- ${CF_GATE}
docker compose up -d --build" unread 3

    # 116: readonly makes the call unread.
    shape_case 116 readonly "export ${CF_GATE}
readonly COMPOSE_FILE=docker-compose.yml
docker compose up -d --build" unread 3
    shape_case 116 readonlyok "export COMPOSE_FILE=docker-compose.yml
readonly ${CF_GATE}
docker compose up -d --build" unread 3

    # 117: env reads a short option cluster; one holding i clears, one ending in u unsets the next word.
    shape_case 117 enviv "export ${CF_GATE}
env -iv docker compose up -d --build" prod 2
    shape_case 117 envvi "export ${CF_GATE}
env -vi docker compose up -d --build" prod 2
    shape_case 117 env0i "export ${CF_GATE}
env -0i docker compose up -d --build" prod 2
    shape_case 117 envquoted "export ${CF_GATE}
env \"-i\" docker compose up -d --build" prod 2
    shape_case 117 envuquoted "export ${CF_GATE}
env \"-u\" \"COMPOSE_FILE\" docker compose up -d --build" prod 2
    shape_case 117 envvu "export ${CF_GATE}
env -vu COMPOSE_FILE docker compose up -d --build" prod 2
    shape_case 117 envv "export ${CF_GATE}
env -v -u OTHER docker compose up -d --build" gate 2

    # 118: an export in a function body or { } group is not a plain top-level line (ruled 2026-12-12).
    shape_case 118 mainfn "main() {
  export ${CF_GATE}
  docker compose up -d --build
}
main \"\$@\"" unread 3
    shape_case 118 bracegroup "{ export ${CF_GATE}; }
docker compose up -d --build" unread 2
    shape_case 118 fnbranch "f() {
  if [ -n \"\${CI:-}\" ]; then export ${CF_GATE}; fi
  docker compose up -d --build
}" unread 3

    # 119: an export in a pipeline, before a lone & or beside a redirect is not a plain line.
    shape_case 119 pipeexport "echo hi | export ${CF_GATE}
docker compose up -d --build" unread 2
    shape_case 119 exportpipe "export ${CF_GATE} | cat
docker compose up -d --build" unread 2
    shape_case 119 exportbg "export ${CF_GATE} &
docker compose up -d --build" unread 2
    shape_case 119 exportredir "export ${CF_GATE} 2>&1 &>out.log
docker compose up -d --build" unread 2

    # 120-123: the plain shapes count as set; a keyword written as an argument opens no block.
    shape_case 120 plainexport "export ${CF_GATE}
docker compose up -d --build" gate 2
    shape_case 120 plainquoted "export COMPOSE_FILE=\"docker-compose.yml:docker-compose.ci.yml\"
docker compose up -d --build" gate 2
    shape_case 121 orbit "here=\"\$(cd \"\$(dirname \"\$0\")/..\" && pwd)\"
export COMPOSE_FILE=\"\$here/docker-compose.yml:\$here/docker-compose.ci.yml\"
docker compose up -d --build" gate 3
    shape_case 122 assignthenexport "${CF_GATE}
echo waiting
export COMPOSE_FILE
docker compose up -d --build" gate 4
    shape_case 122 assignnoexport "${CF_GATE}
docker compose up -d --build" prod 2
    shape_case 123 echofor "echo waiting for db
export ${CF_GATE}
docker compose up -d --build" gate 3

    # 124-137: round-2 shapes, each refused.
    shape_case 124 fnnevercalled "setup() {
  export ${CF_GATE}
}
docker compose up -d --build" unread 4
    shape_case 125 heredocpipe "cat <<EOF |
body line
EOF
export ${CF_GATE}
docker compose up -d --build" unread 5
    shape_case 126 envignoreabbr "export ${CF_GATE}
env --ignore-env PATH=\"\$PATH\" docker compose up -d --build" envodd 2
    shape_case 127 fnandcalled "setup() {
  export ${CF_GATE}
}
[ -n \"\${CI:-}\" ] && setup
docker compose up -d --build" unread 5
    shape_case 128 groupbg "{ export ${CF_GATE}; } &
wait
docker compose up -d --build" unread 3
    shape_case 129 andbg "export ${CF_GATE} && echo ok &
wait
docker compose up -d --build" unread 3
    shape_case 130 envunsabbr "export ${CF_GATE}
env --uns=COMPOSE_FILE docker compose up -d --build" envodd 2
    shape_case 131 localx "setup() { local -x ${CF_GATE}; }; setup
docker compose up -d --build" unread 2
    shape_case 132 ifechobrace "if [ -n \"\${CI:-}\" ]; then
  echo }
  export ${CF_GATE}
fi
docker compose up -d --build" unread 5
    shape_case 133 ortruebg "export ${CF_GATE} || true &
wait
docker compose up -d --build" unread 3
    shape_case 134 fnpipe "setup() {
  export ${CF_GATE}
}
setup | tee -a gate.log
docker compose up -d --build" unread 5
    shape_case 135 declarefn "setup() { declare -x ${CF_GATE}; }; setup
docker compose up -d --build" unread 2
    shape_case 136 ifechodone "if [ -n \"\${CI:-}\" ]; then
  echo done
  export ${CF_GATE}
fi
docker compose up -d --build" unread 5
    shape_case 137 grouppipe "{ export ${CF_GATE}; } 2>&1 | tee -a gate.log
docker compose up -d --build" unread 2

    # 138: a call in a function body runs after the lines below its definition too.
    shape_case 138 unsetafterdef "export ${CF_GATE}
run() { docker compose up -d --build; }
unset COMPOSE_FILE
run" below 2

    # 143: a closing keyword continued by \ or inside a multi-line string closes nothing.
    shape_case 143 contfi "if [ -n \"\${CI:-}\" ]; then
  echo using ci files \\
fi
  export ${CF_GATE}
fi
docker compose up -d --build" unread 6
    shape_case 143 quotefi "if [ -n \"\${CI:-}\" ]; then
  MSG=\"using ci
fi
files\"
  export ${CF_GATE}
fi
docker compose up -d --build" unread 7
    shape_case 143 contdone "while [ -n \"\${CI:-}\" ]; do
  echo waiting \\
done
  export ${CF_GATE}
  break
done
docker compose up -d --build" unread 7
    shape_case 143 quotedone "while [ -n \"\${CI:-}\" ]; do
  MSG=\"waiting
done
on db\"
  export ${CF_GATE}
  break
done
docker compose up -d --build" unread 8
    shape_case 143 contesac "case \"\${CI:-}\" in
  1) echo ci \\
esac
  export ${CF_GATE}
  ;;
esac
docker compose up -d --build" unread 7
    shape_case 143 quoteesac "case \"\${CI:-}\" in
  1) MSG=\"ci
esac
run\"
  export ${CF_GATE}
  ;;
esac
docker compose up -d --build" unread 8
    shape_case 143 contbrace "[ -n \"\${CI:-}\" ] && {
  echo ci \\
}
  export ${CF_GATE}
}
docker compose up -d --build" unread 6
    shape_case 143 quotebrace "[ -n \"\${CI:-}\" ] && {
  MSG=\"ci
}
run\"
  export ${CF_GATE}
}
docker compose up -d --build" unread 7
    shape_case 143 contthen "if [ -n \"\${CI:-}\" ]; then
  echo using \\
then fi
  export ${CF_GATE}
fi
docker compose up -d --build" unread 6
    shape_case 143 contdo "while [ -n \"\${CI:-}\" ]; do
  echo waiting \\
do done
  export ${CF_GATE}
  break
done
docker compose up -d --build" unread 7
    shape_case 143 contsemi "if [ -n \"\${CI:-}\" ]; then echo ci; \\
fi
export ${CF_GATE}
docker compose up -d --build" gate 4
    shape_case 143 contblank "if [ -n \"\${CI:-}\" ]; then echo ci \\

fi
export ${CF_GATE}
docker compose up -d --build" gate 5
    shape_case 143 quoteok "MSG=\"waiting
fi on db\"
export ${CF_GATE}
docker compose up -d --build" gate 4

    # 144-145: eval or env -S, or a $'…' command word, is not parsed, so the calls below are unread.
    shape_case 144 envS "export ${CF_GATE}
env -S \"COMPOSE_FILE=docker-compose.yml\" docker compose up -d --build" unread 2
    shape_case 144 envSattached "export ${CF_GATE}
env -S'COMPOSE_FILE=docker-compose.yml' docker compose up -d --build" unread 2
    shape_case 144 envvS "export ${CF_GATE}
env -vS \"COMPOSE_FILE=docker-compose.yml\" docker compose up -d --build" unread 2
    shape_case 144 envsplitlong "export ${CF_GATE}
env --split-string=\"COMPOSE_FILE=docker-compose.yml\" docker compose up -d --build" envodd 2
    shape_case 145 evalexport "export ${CF_GATE}
eval \"export COMPOSE_FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 evalheredoc "export ${CF_GATE}
eval \"\$(cat <<'EOF'
export COMPOSE_FILE=docker-compose.yml
EOF
)\"
docker compose up -d --build" unread 6
    shape_case 145 evalstdin "export ${CF_GATE}
eval \"\$(cat)\" <<'EOF'
export COMPOSE_FILE=docker-compose.yml
EOF
docker compose up -d --build" unread 5
    shape_case 145 ansieval "export ${CF_GATE}
\$'eval' \"export COMPOSE_FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 localeeval "export ${CF_GATE}
\$\"eval\" \"export COMPOSE_FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 escapeeval "export ${CF_GATE}
\$'\\145val' \"export COMPOSE_FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 midwordeval "export ${CF_GATE}
e\$'val' \"export COMPOSE_FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 ansienv "export ${CF_GATE}
\$'env' -S \"COMPOSE_FILE=docker-compose.yml\" docker compose up -d --build" unread 2
    shape_case 145 evalother "export ${CF_GATE}
eval \"echo hi\"
docker compose up -d --build" unread 3
    shape_case 145 evalsplitname "export ${CF_GATE}
eval \"export COMPOSE_\"\"FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 evalescname "export ${CF_GATE}
eval 'export COMPOSE\\_FILE=docker-compose.yml'
docker compose up -d --build" unread 3
    shape_case 145 envSother "export ${CF_GATE}
env -S 'true' && echo ok
docker compose up -d --build" unread 3
    shape_case 145 commandansi "export ${CF_GATE}
command \$'eval' \"export COMPOSE_\"\"FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 rediransi "export ${CF_GATE}
2>/dev/null \$'eval' \"export COMPOSE_\"\"FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 prefixansi "export ${CF_GATE}
X=1 \$'eval' \"export COMPOSE_\"\"FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 seqansi "export ${CF_GATE}
true; \$'eval' \"export COMPOSE_\"\"FILE=docker-compose.yml\"
docker compose up -d --build" unread 3
    shape_case 145 ifansi "export ${CF_GATE}
if \$'eval' \"export COMPOSE_\"\"FILE=docker-compose.yml\"; then :; fi
docker compose up -d --build" unread 3
    shape_case 145 ansivalues "export ${CF_GATE}
RED=\$'\\e[31m'
readonly NL=\$'\\n'
printf '%s' \$'\\n' \"\$RED\" >/dev/null
env FOO=\$'x' true
docker compose up -d --build" gate 6
    shape_case 145 ansiinexp "export ${CF_GATE}
X=\${Y%%\$'\\t'*} Z=\${Y#*\$'\\t'}
dirty+=\"\${dirty:+\$'\\n'}\$e\"
sep+=\$'\\n'
body=\"line one
\${body%\$'\\n'}\"
command printf '%s' \$'\\n'
docker compose up -d --build" gate 8
    shape_case 145 evalinexp "export ${CF_GATE}
: \${X:=\$(eval \"echo hi\")}
docker compose up -d --build" unread 3

    # 146: a plain line below a call in a function makes that call unread, by its own message.
    shape_case 146 helpersfirst "build() { docker compose up -d --build; }
export ${CF_GATE}
build" below 1
}

# --- 147. a -f value read from COMPOSE_FILE set in a branch names that reason ----------
service fcfif docker-compose.yml 'x/app:latest' build
overlay fcfif docker-compose.ci.yml app 'x/app:ci'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script fcfif e2e.sh 'if [ -n "${CI:-}" ]; then COMPOSE_FILE=docker-compose.ci.yml; fi
docker compose -f "${COMPOSE_FILE}" up -d --build'
run fcfif
matches 'case 147: the unread -f value carries the reason COMPOSE_FILE is unread' "${OUT}" \
    "unread -f values: +\"\\\$\\{COMPOSE_FILE\\}\" \\(${CF_UNREAD}\\) in scripts/e2e\\.sh:2\$"
equals  'case 147: exit code' "${RC}" 1

# --- 139-141. pv's app gate lines: a plain top-level assign read through -f in a wrapper -
# $1 case, $2 project, $3 gate file, $4 the e2e.sh text, $5 the call's line
app_case() {
    service "$2" docker-compose.yml 'x/app:latest' build
    overlay "$2" "$3" app 'x/app:ci' build
    gate_script "$2" e2e.sh "$4"
    run "$2"
    matches "case $1: $2 builds only the gate tag" "${OUT}" \
        "gate runs: +${3//./\\.} \\(scripts/e2e\\.sh:$5, -f\\) builds x/app:ci\$"
    equals  "case $1: $2 exit code" "${RC}" 0
}
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
APP_ROOT='R="$(cd "$(dirname "$0")/.." && pwd)"'
# shellcheck disable=SC2016  # the fixtures are scripts, not this one's expansion
{
    app_case 139 appa docker-compose.ci.yml "${APP_ROOT}"'
COMPOSE_FILE="${R}/docker-compose.ci.yml"
[[ -f "${COMPOSE_FILE}" ]] || die "missing"
dc() { docker compose -p "${PROJECT}" -f "${COMPOSE_FILE}" "$@"; }
dc up -d --build' 5
    app_case 140 appa2 docker-compose.e2e.yml "${APP_ROOT}"'
COMPOSE_FILE="${R}/docker-compose.e2e.yml"
[[ -f "${COMPOSE_FILE}" ]] || die "missing"
dc() { docker compose -p "${PROJECT}" -f "${COMPOSE_FILE}" --env-file "${X}" "$@"; }
dc up -d --build' 5
    app_case 141 appb docker-compose.ci.yml "${APP_ROOT}"'
COMPOSE_FILE="${R}/docker-compose.ci.yml"
[[ -f "${COMPOSE_FILE}" ]] || die "missing"
compose() {
    docker compose -p "${PROJECT}" -f "${COMPOSE_FILE}" \
        --env-file "${X}" \
        "$@"
}
compose up -d --build' 9
}

# --- 142. a -f variable set on the line after a heredoc fed to a pipe -> not resolved --
service fheredoc docker-compose.yml 'x/app:latest' build
overlay fheredoc docker-compose.ci.yml app 'x/app:ci'
# shellcheck disable=SC2016  # the fixture is a script, not this one's expansion
gate_script fheredoc check.sh 'F=docker-compose.yml
cat <<EOF |
hello
EOF
F=docker-compose.ci.yml
docker compose -f "$F" up -d --build'
run fheredoc
# shellcheck disable=SC2016  # the expected text quotes the fixture's own $F
matches 'case 142: an assignment in the pipe after a heredoc is not a plain line' "${OUT}" \
    'unread -f values: +"\$F" \(F takes more than one value above this line\) in scripts/check\.sh:6$'
equals  'case 142: exit code' "${RC}" 1

# --- 87/88. the repo's own check, by a relative path and by its exec bit -> case 65's verdict
# Paths a root-exec guard resolves from this file's own dir, so it reads the check; a mutant runs from a copied scripts/.
# In place the check reads the central awk files, so these run only where they match this tree's.
if [ "${CHECK}" = "${SCRIPT_DIR}/gate-image-tags.sh" ] &&
    diff -rq -- "${SCRIPT_DIR}/gate-image-tags.d" "${CENTRAL_AWK}" >/dev/null 2>&1; then
    OUT="$(cd "${SCRIPT_DIR}" && timeout 60 bash gate-image-tags.sh "${WORK}/eslib" 2>&1)"; RC=$?
    matches 'case 87: from a relative path the deploy lib still resolves' "${OUT}" \
        'gate runs: +docker-compose\.yml \(scripts/e2e\.sh:5, default\) down builds nothing$'
    equals  'case 87: exit code' "${RC}" 0
    OUT="$(cd "${SCRIPT_DIR}" && timeout 60 ./gate-image-tags.sh "${WORK}/eslib" 2>&1)"; RC=$?
    matches 'case 88: run by its exec bit and shebang, the check runs' "${OUT}" '^ok '
    equals  'case 88: exit code' "${RC}" 0
else
    printf 'skip case 87/88: GATE_IMAGE_TAGS_SH names another file, or %s differs from this tree; mutate a copied scripts/ dir instead\n' "${CENTRAL_AWK}"
fi

pull_cases
reader_cases
order_cases
finish
