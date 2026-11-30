#!/usr/bin/env bash
# Static rows over test.sh's selector, its host-only list and its one suite-container line; run as root (test.sh
# refuses anyone else). container-test.sh [test.sh copy] judges a saved mutant. decision: deploy-lib-suite-runs-in-a-container
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SUITE="${1:-${SCRIPT_DIR}/test.sh}"
fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }

in_order() { sed -n '/^SECTIONS=(/,/)$/p' "${SUITE}" | tr -d '()' | sed 's/^SECTIONS=//' | tr -s ' \n' '\n' | grep -v '^$'; }
listed="$(in_order | sort)"
defined="$(grep -oE '^section_[a-z0-9]+\(\) \{' "${SUITE}" | sed -E 's/^section_([a-z0-9]+).*/\1/' | sort)"
if [ -z "${defined}" ]; then
    fail 'test.sh defines no section_* function, so the list below judges nothing'
elif [ "${listed}" = "${defined}" ] && [ -z "$(uniq -d <<<"${listed}")" ]; then
    pass "SECTIONS names every section_* function exactly once ($(grep -c . <<<"${defined}") sections)"
else
    fail "SECTIONS and the section_* functions differ: $(diff <(printf '%s\n' "${listed}") <(printf '%s\n' "${defined}") | grep '^[<>]' | tr '\n' ' ')"
fi

if [ -n "${defined}" ] && [ "$(in_order)" = "$(grep -oE '^section_[a-z0-9]+\(\) \{' "${SUITE}" | sed -E 's/^section_([a-z0-9]+).*/\1/')" ]; then
    pass 'a run with no section named runs them in the order the file defines them'
else
    fail 'SECTIONS is not in the order the file defines the section_* functions'
fi

OUT="$(bash -- "${SUITE}" '' 2>&1)"; RC=$?
case "${RC}:${OUT}" in 2:*'an empty section name selects nothing'*) pass 'an empty section name exits 2, naming it' ;;
    *) fail "an empty section name gave rc ${RC}: ${OUT}" ;; esac
OUT="$(bash -- "${SUITE}" nosuchsection 2>&1)"; RC=$?
case "${RC}:${OUT}" in 2:*'no section [nosuchsection]'*) pass 'an unknown section name exits 2, naming it' ;;
    *) fail "an unknown section name gave rc ${RC}: ${OUT}" ;; esac

HOST_ONLY="$(sed -n 's/^HOST_ONLY=(\(.*\))$/\1/p' "${SUITE}")"
if [ "$(grep -c '^HOST_ONLY=(' "${SUITE}")" != 1 ] || [ -z "${HOST_ONLY}" ]; then
    fail 'test.sh carries no single one-line HOST_ONLY=(...) list'
fi
for s in ${HOST_ONLY}; do
    grep -qx "${s}" <<<"${listed}" || fail "the host-only ${s} is not a section"
    for named in "${s}" "hook ${s}"; do
        # shellcheck disable=SC2086 # two names are two words
        OUT="$(bash -- "${SUITE}" --container ${named} 2>&1)"; RC=$?
        case "${RC}:${OUT}" in 2:*"the ${s} section is host-only"*)
            pass "--container ${named} refuses the host-only ${s} by name with rc 2, never a NOTE" ;;
            *) fail "--container ${named} gave rc ${RC}: ${OUT}" ;; esac
    done
done

# A commit outside the fleet hook breaks S1: the suite container has no hook, so only host-only sections commit.
# Bracketed letters keep this list off the hook-bypass scan's own list.
GIT_COMMITS='(^|[^A-Za-z0-9_./-])(git|git_at|g|rg|/usr/bin/git|"?\$\{?GIT\}?"?)([[:space:]]+(-[Cc][[:space:]]+[^[:space:]]+|-[A-Za-z-]+[^[:space:]]*))*[[:space:]]+"?(commit|commit-tre[e]|merge|rebase|cherry-pick|am|stash|tag|revert|pull|notes|replace|fast-impor[t]|mktag|filter-branch|write-tree)"?([[:space:]);]|$)'
uncommented() { grep -vE '^[[:space:]]*#'; }
code_lines() { uncommented | sed -e ':a' -e '/\\$/N; s/\\\n//; ta'; }
# Raw and joined both scanned: a hit in either is a commit (decision: deploy-lib-suite-runs-in-a-container).
both_forms() { local text; text="$(cat)"; uncommented <<<"${text}"; code_lines <<<"${text}"; }
commits_in() { both_forms | grep -cE -- "${GIT_COMMITS}"; }
scan_commits() { RE="${GIT_COMMITS}" awk '
    BEGIN { re = ENVIRON["RE"]; guard = "[ -z \"${DEPLOY_LIB_TEST_BUNDLES:-}\" ] || { from_bundle" }
    /^[a-z_][a-z0-9_]*\(\) \{/ { fn = $1; sub(/\(\)$/, "", fn); delete guarded[fn]; if ($0 ~ /\}$/) { one = 1 } }
    { key = fn == "" ? "TOP" : fn; at = index($0, guard) }
    at && substr($0, 1, at - 1) ~ /^[[:space:]]*$/ { guarded[fn] = 1 }
    $0 ~ re { hit[key] = 1; if (!guarded[key]) bare[key] = 1 }
    /^\}/ || one { fn = ""; one = 0 }
    END { for (f in hit) print f, (f in bare ? "commits" : "bundled") }
'; }
committing="$({ uncommented <"${SUITE}" | scan_commits; code_lines <"${SUITE}" | scan_commits; } | sort -u)"
leaks=''
while read -r fn how; do
    [ -n "${fn}" ] || continue
    case " ${HOST_ONLY} hook " in *" ${fn#section_} "*) [ "${fn#section_}" != "${fn}" ] && continue ;; esac
    [ "${how}" = bundled ] || leaks+=" [test.sh ${fn}]"
done <<<"${committing}"
files_run=()
for s in ${listed}; do
    case " ${HOST_ONLY} hook " in *" ${s} "*) continue ;; esac
    # shellcheck disable=SC2016
    while read -r f; do files_run+=("${f}"); done < <(sed -n "/^section_${s}() {/,/^}/p" "${SUITE}" \
        | grep -oE '\$\{SCRIPT_DIR\}/[a-z0-9-]+\.sh' | sed 's|^\${SCRIPT_DIR}/||')
done
for f in "${SCRIPT_DIR}"/*.sh; do
    case "${f##*/}" in test.sh|*-test.sh) ;; *) files_run+=("${f##*/}") ;; esac
done
for f in "${files_run[@]}"; do
    [ -r "${SCRIPT_DIR}/${f}" ] || { leaks+=" [${f} unreadable]"; continue; }
    [ "$(commits_in <"${SCRIPT_DIR}/${f}")" = 0 ] || leaks+=" [${f}]"
done
if [ -z "${committing}" ]; then
    fail 'the commit scan found no commit in test.sh at all, so it judges nothing'
elif [ -z "${leaks}" ]; then
    pass "no section the suite container may run makes a commit (host-only: ${HOST_ONLY}; hook stays on the host)"
else
    fail "a section the suite container may run makes a commit:${leaks}"
fi
joined_comments=''
for f in "${SUITE}" "${files_run[@]/#/${SCRIPT_DIR}/}"; do
    [ "$(uncommented <"${f}" | grep -cE '(^|[[:space:];&|()])#.*\\$')" = 0 ] || joined_comments+=" [${f##*/}]"
done
if [ -z "${joined_comments}" ]; then
    pass 'no trailing comment ends in a backslash, so the joined scan reads lines as bash does'
else
    fail "a trailing comment ends in a backslash, which the scans join and bash does not:${joined_comments}"
fi

# shellcheck disable=SC2016
EXPECTED_RUN='docker run --rm --network none --cap-drop ALL --cap-add CHOWN --cap-add FOWNER --cap-add DAC_OVERRIDE --cap-add SETUID --cap-add SETGID --cap-add SETPCAP --security-opt no-new-privileges:true -e DEPLOY_LIB_TEST_BUNDLES=/bundles -v "${SCRIPT_DIR}:/src:ro" -v "${WORK}/bundles:/bundles:ro" engineering-standards/deploy-lib-suite:ci bash -- /src/test.sh "$@"'
LINES="$(code_lines <"${SUITE}" | grep -F 'deploy-lib-suite:ci' | grep -E '(^|[^a-z_-])run([^a-z_-]|$)' \
    | tr -s ' \t' ' ' | sed 's/^ //')"
if [ "$(grep -c . <<<"${LINES}")" -ne 1 ]; then
    fail "test.sh carries $(grep -c . <<<"${LINES}") suite-container run lines, not exactly one"
elif [ "${LINES}" != "${EXPECTED_RUN}" ]; then
    fail "the suite-container line is not the one expected docker run: ${LINES}"
else
    pass 'the suite container starts from exactly the expected docker run line'
fi

if [ "${fails}" -eq 0 ]; then printf '\ncontainer-test: all checks passed\n'; exit 0; fi
printf '\ncontainer-test: %s check(s) failed\n' "${fails}" >&2
exit 1
