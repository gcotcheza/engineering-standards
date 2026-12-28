#!/usr/bin/env bash
# T9's check: a gate must not build an image tag production runs. Given a
# project root it reads the compose files beside it, splits them into gate ones
# (*e2e*, *ci*) and production ones, resolves `${VAR:-default}`, and fails
# naming the file and line when one BUILT tag appears on both sides.
#
#   scripts/gate-image-tags.sh /var/www/<project>
#
# A compose file judged alone is not what a gate runs: `-f base -f ci` merges
# them, so the tag the gate builds is the overlay's on the base's `build:`. The
# check reads scripts/{check,ci,e2e,gate}.sh for the file sets their compose
# calls pass (-f, an exported COMPOSE_FILE — including one set in a file they
# source — or compose's own default base-and-override pair) and judges each
# merged set. A variable is read from the assignments above the call, never
# from the file's last one. Everything it cannot read is printed, never
# assumed: an unresolved -f value, a call whose subcommand was never reached,
# and any line naming `docker compose` that yielded no call at all. A named
# teardown or inspection (down, ps, logs, …) builds nothing, so an unread
# COMPOSE_FILE above it is not printed; a call that builds or runs still is.
# Here-documents, arithmetic and backticks are read as bash reads them, and a
# script holding one this reader cannot follow is refused at that line. A compose
# helper (dc, compose) is read from the file a gate sources, or its build refused.
#
# A pinned third-party image (postgres:18-alpine) is shared on purpose and is
# never a finding — only a tag something here builds can be overwritten. The
# check never stays silent and never passes on nothing: it prints the files it
# read, the unresolved values and the built-tag count, and refuses (exit 2) a
# root where no `.yml` beside it carries a `services:` key — a wrong root.
#
# A service that builds and names no `image:` is not untagged: compose tags it
# `<project>-<service>`, so that tag is resolved and compared like a written one,
# with the project taken from the file's `name:`, or — when it declares none —
# from the names the production files beside it declare and the directory,
# because one invocation carries one project name; a name only a gate file
# declares is that gate invocation's own and is never offered to production.
# Its file:line is the service's own line, the only line there is. `build.tags`
# entries are built tags too; a service body these line-regexes cannot read is
# reported unresolved rather than skipped.
set -uo pipefail

# A gate build that does not pull its base is a NOTE before this date and a FAIL from it (card 1400).
PULL_REFUSE_FROM=2026-12-12

usage() { printf 'usage: gate-image-tags.sh [project-root]\n' >&2; exit 2; }

case "${1:-}" in -h|--help) usage ;; esac

# decision: gate-image-tags-awk-in-files
MISSING_AWK=''
for awkfile in /srv/engineering-standards/scripts/gate-image-tags.d/read-images.awk \
               /srv/engineering-standards/scripts/gate-image-tags.d/read-gate-sets.awk \
               /srv/engineering-standards/scripts/gate-image-tags.d/compose-name.awk \
               /srv/engineering-standards/scripts/gate-image-tags.d/deploy-lib-reads-only.awk \
               /srv/engineering-standards/scripts/gate-image-tags.d/tag-sourced-assignments.awk \
               /srv/engineering-standards/scripts/gate-image-tags.d/source-lines.awk \
               /srv/engineering-standards/scripts/gate-image-tags.d/judge-records.awk; do
    { [ -f "${awkfile}" ] && [ -r "${awkfile}" ] && [ -s "${awkfile}" ]; } || MISSING_AWK="${MISSING_AWK:-${awkfile}}"
done
[ -z "${MISSING_AWK}" ] || { printf 'gate-image-tags: awk program %s is missing or empty — nothing was examined, so this is refused, not passed (C9)\n' "${MISSING_AWK}" >&2; exit 2; }
ROOT="${1:-.}"
[ -d "${ROOT}" ] || { printf 'gate-image-tags: not a directory: %s\n' "${ROOT}" >&2; exit 2; }
ROOT="$(cd -- "${ROOT}" && pwd)"
TODAY="${GATE_IMAGE_TAGS_TODAY-$(date -u +%F)}"
[[ "${TODAY}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || { printf 'gate-image-tags: GATE_IMAGE_TAGS_TODAY is not YYYY-MM-DD: [%s]\n' "${TODAY}" >&2; exit 2; }

# -L so a symlinked compose file is read rather than skipped. A name outside the
# compose conventions is read when it carries a top-level `services:`, because a
# file compose can be pointed at is a file a gate can build from.
FILES=()
while IFS= read -r f; do
    case "$(basename -- "${f}")" in
        docker-compose*.yml|docker-compose*.yaml|compose*.yml|compose*.yaml) ;;
        *) grep -qE '^"?services"? *:' "${f}" || continue ;;
    esac
    FILES+=("${f}")
done < <(
    find -L "${ROOT}" -maxdepth 1 -type f \
        \( -name '*.yml' -o -name '*.yaml' \) | LC_ALL=C sort)

printf 'gate-image-tags: %s\n' "${ROOT}"
if [ "${#FILES[@]}" -eq 0 ]; then
    printf 'gate-image-tags: no compose file beside this root — nothing was examined, so %s is refused, not passed (T9)\n' "${ROOT}" >&2
    exit 2
fi

RECORDS="$(mktemp)"
trap 'rm -f "${RECORDS}"' EXIT

# An awk that stops part way has read less than the file holds, so what it printed is not a verdict.
awk_died() {
    printf 'gate-image-tags: awk stopped before the end of %s — part of it was not examined, so this is refused, not passed (C9)\n' "$1" >&2
    exit 2
}

# img|unres, side, file, line, tag, built, inherited — one record per `image:`.
read_images() {
    awk -v side="$2" -v file="$3" -v dir="$4" -v cands="$5" -f /srv/engineering-standards/scripts/gate-image-tags.d/read-images.awk "$1"
}

# One `set` record per compose call a gate script makes: the files it passes and
# whether they can be judged. A shell read by regex is read in part, so what this
# cannot resolve becomes a `setbad` record and is printed, never assumed away.
read_gate_sets() {
    awk -v script="$2" -v known="$3" -v defset="$4" -v root="$5" \
        -v prefile="$6" -v srcbad="$7" -v emit="$8" -f /srv/engineering-standards/scripts/gate-image-tags.d/read-gate-sets.awk "$1"
}

GATE_FILES=()
PROD_FILES=()
ODD_FILES=()
SIDES=()
for f in "${FILES[@]}"; do
    rel="${f#"${ROOT}"/}"
    side=production
    case "${rel}" in
        *e2e*|*ci*) side=gate; GATE_FILES+=("${rel}") ;;
        docker-compose.yml|docker-compose.yaml|compose.yml|compose.yaml|*prod*|*staging*|*local*)
            PROD_FILES+=("${rel}") ;;
        *) PROD_FILES+=("${rel}"); ODD_FILES+=("${rel}") ;;
    esac
    SIDES+=("${side}")
done

# The names a file that declares none of its own can be built under: what the
# production files declare, plus the directory. A gate file may also be run
# under its own side's names; production is never run under a gate-only one.
TAB="$(printf '\t')"
BASE="$(basename -- "${ROOT}")"
CANDS_PROD=''
CANDS_GATE=''
NAMES=()
for i in "${!FILES[@]}"; do
    n="$(awk -f /srv/engineering-standards/scripts/gate-image-tags.d/compose-name.awk "${FILES[${i}]}")" || awk_died "${FILES[${i}]}"
    NAMES+=("${n}")
    [ -n "${n}" ] || continue
    if [ "${SIDES[${i}]}" = gate ]; then CANDS_GATE="${CANDS_GATE}${n}${TAB}"
    else CANDS_PROD="${CANDS_PROD}${n}${TAB}"; fi
done
CANDS_GATE="${CANDS_PROD}${CANDS_GATE}${BASE}"
CANDS_PROD="${CANDS_PROD}${BASE}"

for i in "${!FILES[@]}"; do
    cands="${CANDS_PROD}"
    [ "${SIDES[${i}]}" != gate ] || cands="${CANDS_GATE}"
    read_images "${FILES[${i}]}" "${SIDES[${i}]}" "${FILES[${i}]#"${ROOT}"/}" "${BASE}" "${cands}" >>"${RECORDS}" ||
        awk_died "${FILES[${i}]}"
    printf 'fname\t%s\t%s\t%s\n' "${FILES[${i}]#"${ROOT}"/}" "${SIDES[${i}]}" "${NAMES[${i}]}" >>"${RECORDS}"
done

KNOWN="${TAB}"
for f in "${FILES[@]}"; do KNOWN="${KNOWN}${f#"${ROOT}"/}${TAB}"; done

# Compose's two searches when a call names no file: a base, then an override.
# Each runs its own extension order and neither depends on the other, so
# compose.yaml pairs with docker-compose.override.yml — see docs/DECISIONS.md.
DEFSET=''
for c in compose.yaml compose.yml docker-compose.yaml docker-compose.yml; do
    [ ! -f "${ROOT}/${c}" ] || { DEFSET="${c}"; break; }
done
for o in compose.override.yaml compose.override.yml \
         docker-compose.override.yaml docker-compose.override.yml; do
    [ -n "${DEFSET}" ] || break
    [ ! -f "${ROOT}/${o}" ] || { DEFSET="${DEFSET},${o}"; break; }
done

# A sourced path resolves under this root, or as `$DEPLOY_LIB/` into this clone's lib once the app's
# pinning helper has run above it; anything else stays unjudged. decision: t9-follows-the-deploy-lib
ES_LIB="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/lib/deploy" 2>/dev/null && pwd -P)"
DEPLOY_LIB_HELPER=scripts/lib/gate/deploy-lib.sh
DEPLOY_LIB_PIN_BLOCK="$(cat <<'BLOCK'
DEPLOY_LIB_CLONE=/srv/engineering-standards
DEPLOY_LIB=/srv/engineering-standards/scripts/lib/deploy
DEPLOY_LIB_SEAM_REFUSED=''
if [[ -n "${DEPLOY_LIB_TEST_CLONE+x}" ]]; then
if [[ "${DEPLOY_LIB_HARNESS:-}" != deploy-lib-test ]] || (( EUID == 0 )); then
DEPLOY_LIB_SEAM_REFUSED='DEPLOY_LIB_TEST_CLONE is set, and it is honoured only for deploy-lib-test.sh run unprivileged'
else
DEPLOY_LIB_CLONE=$DEPLOY_LIB_TEST_CLONE
DEPLOY_LIB=$DEPLOY_LIB_CLONE/scripts/lib/deploy
fi
fi
BLOCK
)"

deploy_lib_reads_only() { # $1 file, $2 1 when it is the helper: its first code is the pin block
    local rc=0
    BLOCK="${DEPLOY_LIB_PIN_BLOCK}" awk -v helper="$2" -f /srv/engineering-standards/scripts/gate-image-tags.d/deploy-lib-reads-only.awk "$1" || rc=$?
    [ "${rc}" -le 1 ] || awk_died "$1"
    return "${rc}"
}

resolve_sourced() {
    local v="$1" dir="$2" helper="$3" rest c pre lib='' base
    # shellcheck disable=SC2016  # these are the sourcing script's own text, not ours
    for pre in '$(dirname $0)' '$(dirname $BASH_SOURCE)' '$(dirname ${BASH_SOURCE[0]})' \
               '${BASH_SOURCE%/*}' '${BASH_SOURCE[0]%/*}' '${0%/*}'; do
        case "${v}" in "${pre}/"*) v="${dir}/${v#"${pre}/"}"; break ;; esac
    done
    # shellcheck disable=SC2016  # the sourcing script's own text, not ours
    case "${v}" in '$DEPLOY_LIB/'*|'${DEPLOY_LIB}/'*)
        [ -n "${ES_LIB}" ] && [ -n "${helper}" ] || return 1
        v="${ES_LIB}/${v#*/}"
        lib=1 ;;
    esac
    rest="${v}"
    case "${v}" in *'$'*) rest="${v#*/}" ;; esac
    case "${rest}" in *'$'*|'') return 1 ;; esac
    for c in "${rest}" "${ROOT}/${rest}" "${ROOT}/scripts/${rest}"; do
        [ -f "${c}" ] || continue
        if [ -n "${lib}" ]; then
            c="$(readlink -f -- "${c}")"
            base="${ES_LIB}"
        else
            c="$(cd -- "$(dirname -- "${c}")" && pwd)/$(basename -- "${c}")"
            base="${ROOT}"
        fi
        case "${c}" in "${base}"/*) printf '%s' "${c}"; return 0 ;; esac
    done
    return 1
}

PRE="$(mktemp)"
ASG="$(mktemp)"
trap 'rm -f "${RECORDS}" "${PRE}" "${ASG}"' EXIT

# Every assignment a gate script reaches through source, credited to the line
# that sourced it. A chain deeper than this, or a link that resolves to nothing
# readable, leaves that script's bare calls unjudged.
SRCDEPTH=4
scan_sources() {
    local g="$1" att="$2" depth="$3" dir ln pin raw sources sp use
    dir="$(dirname -- "${g}")"
    sources="$(awk -f /srv/engineering-standards/scripts/gate-image-tags.d/source-lines.awk "${g}")" || awk_died "${g}"
    if [ "${g}" = "${ROOT}/${DEPLOY_LIB_HELPER}" ] && deploy_lib_reads_only "${g}" 1; then
        DL_HELPER=1
    elif ! deploy_lib_reads_only "${g}" 0; then
        DL_TAINT=1
    fi
    while IFS="${TAB}" read -r ln raw; do
        [ -n "${ln}" ] || continue
        use="${att:-${ln}}"
        if [ "${depth}" -ge "${SRCDEPTH}" ]; then
            [ -n "${SRCBAD}" ] || SRCBAD="${use}:${raw}"
            continue
        fi
        pin="${DL_HELPER}"
        [ -z "${DL_TAINT}" ] || pin=''
        if sp="$(resolve_sourced "${raw}" "${dir}" "${pin}")"; then
            read_gate_sets "${sp}" "${sp#"${ROOT}"/}" '' '' "${ROOT}" '' '' assign >"${ASG}" || awk_died "${sp}"
            awk -F'\t' -v ln="${use}" -v src="${sp#"${ROOT}"/}" -f /srv/engineering-standards/scripts/gate-image-tags.d/tag-sourced-assignments.awk "${ASG}" >>"${PRE}" ||
                awk_died "${sp}"
            scan_sources "${sp}" "${use}" "$((depth + 1))"
        elif [ -z "${SRCBAD}" ]; then
            SRCBAD="${use}:${raw}"
        fi
    done <<<"${sources}"
}

# The gate entry points T1 and T6 name. A gate that lives under another name is
# not guessed at: the output says which scripts were read and which were not.
GATE_SCRIPTS=()
for s in check ci e2e gate; do
    g="${ROOT}/scripts/${s}.sh"
    [ -f "${g}" ] || continue
    GATE_SCRIPTS+=("scripts/${s}.sh")
    : >"${PRE}"
    SRCBAD='' DL_HELPER='' DL_TAINT=''
    scan_sources "${g}" '' 0
    if [ -n "${DL_TAINT}" ]; then
        : >"${PRE}"
        SRCBAD=''
        scan_sources "${g}" '' 0
    fi
    read_gate_sets "${g}" "scripts/${s}.sh" "${KNOWN}" "${DEFSET}" "${ROOT}" \
        "${PRE}" "${SRCBAD}" '' >>"${RECORDS}" || awk_died "${g}"
done

ODD_LIST='|'
for rel in ${ODD_FILES[@]+"${ODD_FILES[@]}"}; do ODD_LIST="${ODD_LIST}${rel}|"; done

list() { local out='' s; for s in "$@"; do out="${out:+${out}, }${s}"; done; printf '%s' "${out:-none}"; }
printf '  gate files:       %s\n' "$(list "${GATE_FILES[@]}")"
printf '  production files: %s\n' "$(list "${PROD_FILES[@]}")"
[ "${#ODD_FILES[@]}" -eq 0 ] ||
    printf '  unrecognised:     %s — read as production, on filename alone\n' "$(list "${ODD_FILES[@]}")"
if [ "${#GATE_SCRIPTS[@]}" -eq 0 ]; then
    printf '  gate scripts:     none — scripts/{check,ci,e2e,gate}.sh\n'
else
    printf '  gate scripts:     %s\n' "$(list "${GATE_SCRIPTS[@]}")"
fi

awk -F'\t' -v root="${ROOT}" -v odd="${ODD_LIST}" -v base="${BASE}" -v refuse="${PULL_REFUSE_FROM}" -v today="${TODAY}" -f /srv/engineering-standards/scripts/gate-image-tags.d/judge-records.awk "${RECORDS}"
