#!/usr/bin/env bash
# Static rows over test.sh's selector and its one suite-container line; run as root (test.sh refuses
# anyone else). container-test.sh [test.sh copy] judges a saved mutant. decision: deploy-lib-suite-runs-in-a-container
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

for named in 'buildhash' 'hook buildhash'; do
    # shellcheck disable=SC2086 # two names are two words
    OUT="$(bash -- "${SUITE}" --container ${named} 2>&1)"; RC=$?
    case "${RC}:${OUT}" in 2:*'the buildhash section reads through sudo, which the suite container never has'*)
        pass "--container ${named} refuses buildhash by name with rc 2, never a NOTE" ;;
        *) fail "--container ${named} gave rc ${RC}: ${OUT}" ;; esac
done

LINES="$(sed -e ':a' -e '/\\$/N; s/\\\n//; ta' "${SUITE}" | grep -E '^[^#]*docker run .*deploy-lib-suite:ci')"
if [ "$(grep -c . <<<"${LINES}")" -ne 1 ]; then
    fail "test.sh carries $(grep -c . <<<"${LINES}") suite-container lines, not exactly one"
elif ! grep -qE '^[[:space:]]+docker run .* engineering-standards/deploy-lib-suite:ci bash -- /src/test\.sh "\$@"$' <<<"${LINES}"; then
    fail "the suite-container line is not one literal docker run of the literal image: ${LINES}"
else
    pass 'the suite container starts from one literal docker run of the literal image'
fi
if grep -q 'docker\.sock' <<<"${LINES}"; then fail 'the suite container mounts docker.sock, which is root on the host'
else pass 'the suite container never mounts docker.sock'; fi
if grep -qiE 'gitconfig|hooks|personal-identifiers|sudo' <<<"${LINES}"; then
    fail 'the suite container reaches a gitconfig, the hooks dir, personal-identifiers or sudo'
else pass 'the suite container reaches no gitconfig, hooks dir, personal-identifiers or sudo'; fi
volumes="$(grep -oE -- '(^|[[:space:]])(-v|--volume)([= ]+[^ ]+|$)' <<<"${LINES}" | sed -E 's/^[[:space:]]*(-v|--volume)[= ]*//')"
hardening=''
for flag in '--rm' '--network none' '--cap-drop ALL' '--security-opt no-new-privileges:true'; do
    [[ "${LINES}" == *" ${flag} "* ]] || hardening+=" [lacks ${flag}]"
done
# shellcheck disable=SC2016 # the literal text test.sh carries, not an expansion
[ "${volumes}" = '"${SCRIPT_DIR}:/src:ro"'$'\n''"${WORK}/bundles:/bundles:ro"' ] || hardening+=" [volumes: ${volumes//$'\n'/ }]"
reach="$(grep -oE -- '--privileged|--(pid|ipc|uts|userns|cgroupns|device[a-z-]*|mount|volumes-from|tmpfs)([= ][^ ]+)?|(seccomp|apparmor)[=:]unconfined' <<<"${LINES}")"
[ -z "${reach}" ] || hardening+=" [${reach//$'\n'/ }]"
while read -r cap; do
    [[ -z "${cap}" || "${cap}" =~ ^(CHOWN|FOWNER|DAC_OVERRIDE|SETUID|SETGID|SETPCAP)$ ]] || hardening+=" [adds ${cap}]"
done < <(grep -oE -- '--cap-add[= ][^ ]+' <<<"${LINES}" | sed -E 's/^--cap-add[= ]//')
if [ -z "${hardening}" ]; then
    pass 'the suite container drops all caps, adds only named ones, has no network, no new privileges and mounts only the lib and the bundles, read-only'
else
    fail "the suite container is not hardened:${hardening}"
fi

if [ "${fails}" -eq 0 ]; then printf '\ncontainer-test: all checks passed\n'; exit 0; fi
printf '\ncontainer-test: %s check(s) failed\n' "${fails}" >&2
exit 1
