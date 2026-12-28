#!/usr/bin/env bash
# Fixtures only: generates the fleet gitleaks config into a temp dir, proves the generator's refusals, then proves
# the config reports a key in every path class and value shape that gitleaks 8.30.1's default config passes.
#
#   scripts/gitleaks-fleet-config-test.sh [<config>]   scan the fixtures with <config> (default: the generated file);
#                                                       an app passes its own config, which extends a generated file
#   GF_GEN, GF_GITLEAKS: the generator and the gitleaks binary, seams for the red proofs
# Tokens are built at run time from pieces, so no key-shaped literal is committed; output names rule and file only.
set -uo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
GEN="${GF_GEN:-${SCRIPT_DIR}/gitleaks-fleet-config.sh}"
GITLEAKS="${GF_GITLEAKS:-gitleaks}"
GITLEAKS="$(command -v -- "${GITLEAKS}")"

fails=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*" >&2; fails=$((fails + 1)); }
refuse() { printf 'gitleaks-fleet-config-test: REFUSED %s\n' "$*" >&2; exit 2; }

[ -x "${GITLEAKS}" ] || refuse "no gitleaks binary at [${GITLEAKS}] (C9: a missing scanner is never a pass)"
[ "$("${GITLEAKS}" version)" = 8.30.1 ] || refuse "gitleaks is not 8.30.1; re-pin and recheck scripts/gitleaks-fleet-config.sh"
[ -n "$(type -P jq)" ] || refuse "jq is missing"
[ -n "$(type -P git)" ] || refuse "git is missing"

WORK="$(mktemp -d)"
trap 'rm -rf -- "${WORK}"' EXIT
mkdir -- "${WORK}/gen"
FLEET="${WORK}/gen/gitleaks-fleet.toml"
bash -- "${GEN}" "${FLEET}" "${GITLEAKS}" || refuse "the generator failed, so there is no fleet config to test"
CONFIG="${1:-${FLEET}}"
[ -f "${CONFIG}" ] || refuse "no config at [${CONFIG}]"

# refused <case> <output> <wanted text> <command...>: exit 1, the wanted text, and no output or temp file left.
refused() {
    local name=$1 out=$2 want=$3 err rc
    shift 3
    err=$("$@" 2>&1); rc=$?
    if [ "${rc}" -eq 1 ] && [[ ${err} == *"${want}"* ]] && [ -z "$(compgen -G "${out}*")" ]; then
        pass "the generator refuses ${name}"
    else
        fail "the generator did not refuse ${name} (exit ${rc}): ${err}"
    fi
}
in_dir() { cd -- "$1" || return 1; shift; "$@"; }
R='gitleaks-fleet-config: REFUSED'
printf 'x\n\0' >"${WORK}/no-start"
printf '# This file has been auto-generated. Do not edit manually.\nx\n' >"${WORK}/no-end"
python3 -I -c '
import sys
raw = open(sys.argv[1], "rb").read()
old = b"\x27\x27\x27(?:^|/)\\.git$\x27\x27\x27,"
assert raw.count(old) == 1
open(sys.argv[2], "wb").write(raw.replace(old, old.replace(b"git$", b"gitx$")))
' "${GITLEAKS}" "${WORK}/other-text" || refuse "cannot build the changed-text fixture"
grep -vF 'text = swap(text, YOCTO,' -- "${GEN}" >"${WORK}/dropped-strip.sh"
cmp -s -- "${GEN}" "${WORK}/dropped-strip.sh" && refuse "the dropped-strip fixture drops nothing"
git init -q -- "${WORK}/tree" || refuse "cannot make the work-tree fixture"
git init -q -- "${WORK}/outer" || refuse "cannot make the outer-repo fixture"
NL=$'d\n'
mkdir -- "${WORK}/out" "${WORK}/tree/sub" "${WORK}/tree/sub/deep" "${WORK}/plain" "${WORK}/plain/sub" "${WORK}/outer/inner" "${WORK}/dangling" \
    "${WORK}/gitfile" "${WORK}/nl" "${WORK}/nl/d" "${WORK}/nlmiss"
git init -q -- "${WORK}/nl/${NL}" || refuse "cannot make the newline-named repo fixture"
printf 'gitdir: /nonexistent\n' >"${WORK}/outer/inner/.git"
printf 'gitdir: /nonexistent\n' >"${WORK}/gitfile/.git"
ln -s -- /nonexistent "${WORK}/dangling/.git"
printf 'old\n' >"${WORK}/out/h.toml"
printf 'old\n' >"${WORK}/out/k.toml"
git init -q -- "${WORK}/tracked" || refuse "cannot make the tracked-file fixture"
printf 'tracked\n' >"${WORK}/tracked/config.toml"
if ! git -C "${WORK}/tracked" add -- config.toml || [ "$(git -C "${WORK}/tracked" ls-files -- config.toml)" != config.toml ]; then
    refuse "cannot track the tracked-file fixture"
fi
cp -- "${WORK}/tracked/config.toml" "${WORK}/tracked-copy" || refuse "cannot save the tracked-file fixture"
WP=$(cd -P -- "${WORK}" && pwd -P) || refuse "cannot resolve the temp dir"
IN="${R} the output dir is inside a git work tree: [${WP}"
refused 'a binary with no start marker' "${WORK}/out/a.toml" "${R}" bash -- "${GEN}" "${WORK}/out/a.toml" "${WORK}/no-start"
refused 'a binary with no end marker' "${WORK}/out/b.toml" "${R}" bash -- "${GEN}" "${WORK}/out/b.toml" "${WORK}/no-end"
refused 'a default text whose sha256 is not 8.30.1s' "${WORK}/out/c.toml" "${R}" bash -- "${GEN}" "${WORK}/out/c.toml" "${WORK}/other-text"
refused 'an output whose sha256 is not the pinned one' "${WORK}/out/d.toml" "${R}" \
    bash -- "${WORK}/dropped-strip.sh" "${WORK}/out/d.toml" "${GITLEAKS}"
refused 'an output inside a git work tree' "${WORK}/tree/e.toml" "${IN}/tree]" bash -- "${GEN}" "${WORK}/tree/e.toml" "${GITLEAKS}"
refused 'a relative output in a git tree while CDPATH names a plain dir' "${WORK}/tree/sub/f.toml" "${IN}/tree]" \
    in_dir "${WORK}/tree" env CDPATH="${WORK}/plain" bash -- "${GEN}" sub/f.toml "${GITLEAKS}"
refused 'an output two levels below a repo root' "${WORK}/tree/sub/deep/b.toml" "${IN}/tree]" \
    bash -- "${GEN}" "${WORK}/tree/sub/deep/b.toml" "${GITLEAKS}"
refused 'an output in a git tree while GIT_CEILING_DIRECTORIES and GIT_DIR point git away' "${WORK}/tree/sub/g.toml" "${IN}/tree]" \
    env GIT_CEILING_DIRECTORIES="${WORK}/tree" GIT_DIR=/nonexistent bash -- "${GEN}" "${WORK}/tree/sub/g.toml" "${GITLEAKS}"
refused 'an output beside a .git file naming no repo, inside an outer repo' "${WORK}/outer/inner/a.toml" "${IN}/outer/inner]" \
    bash -- "${GEN}" "${WORK}/outer/inner/a.toml" "${GITLEAKS}"
refused 'an output beside a .git file naming no repo, as in a worktree' "${WORK}/gitfile/a.toml" "${IN}/gitfile]" \
    bash -- "${GEN}" "${WORK}/gitfile/a.toml" "${GITLEAKS}"
refused 'an output in a repo whose dir name ends in a newline, beside a plain twin' "${WORK}/nl/${NL}/a.toml" "${IN}/nl/${NL}]" \
    bash -- "${GEN}" "${WORK}/nl/${NL}/a.toml" "${GITLEAKS}"
refused 'an output beside a dangling .git symlink' "${WORK}/dangling/c.toml" "${IN}/dangling]" \
    bash -- "${GEN}" "${WORK}/dangling/c.toml" "${GITLEAKS}"
refused 'a wrong text and leaves no older output behind' "${WORK}/out/h.toml" "${R}" bash -- "${GEN}" "${WORK}/out/h.toml" "${WORK}/other-text"
refused 'an output dir that does not exist' "${WORK}/missing/i.toml" "${R} the output dir is not a directory" \
    in_dir "${WORK}/out" bash -- "${GEN}" "${WORK}/missing/i.toml" "${GITLEAKS}"
refused 'a missing output dir by its own newline-ending name' "${WORK}/nlmiss"$'\n'"/i.toml" \
    "${R} the output dir is not a directory: [${WORK}/nlmiss"$'\n'"]" \
    in_dir "${WORK}/out" bash -- "${GEN}" "${WORK}/nlmiss"$'\n'"/i.toml" "${GITLEAKS}"
refused 'a missing binary and leaves no older output behind' "${WORK}/out/k.toml" "${R} no gitleaks binary" \
    bash -- "${GEN}" "${WORK}/out/k.toml" "${WORK}/no-binary"
err=$(bash -- "${GEN}" "${WORK}/tracked/config.toml" "${WORK}/no-binary" 2>&1); rc=$?
if [ "${rc}" -eq 1 ] && [[ ${err} == *"${IN}/tracked]"* ]] && cmp -s -- "${WORK}/tracked-copy" "${WORK}/tracked/config.toml"; then
    pass 'the generator refuses a tracked file as output with a missing binary, and leaves it byte-identical'
else
    fail "the generator did not refuse a tracked file as output with a missing binary, or changed it (exit ${rc}): ${err}"
fi
# usage_case <case> <args...>: exit 2, the usage line, and no j.toml written.
usage_case() {
    local name=$1 err rc
    shift
    err=$(in_dir "${WORK}/out" bash -- "${GEN}" "$@" 2>&1); rc=$?
    if [ "${rc}" -eq 2 ] && [[ ${err} == 'usage: gitleaks-fleet-config.sh'* ]] && [ ! -e "${WORK}/out/j.toml" ]; then
        pass "the generator answers ${name} with usage, exit 2"
    else
        fail "the generator did not answer ${name} with usage (exit ${rc}): ${err}"
    fi
}
usage_case 'an empty output argument' '' "${GITLEAKS}"
usage_case 'no arguments'
usage_case 'three arguments' "${WORK}/out/j.toml" "${GITLEAKS}" extra
if [ "$(stat -c %a -- "${FLEET}")" = 644 ]; then
    pass 'the fleet config is mode 644, readable by a non-root gate'
else
    fail "the fleet config is mode $(stat -c %a -- "${FLEET}"), not 644"
fi

if awk '/^\[allowlist\]$/ { g = 1; next } /^\[/ { g = 0 } g && /^paths[ =]/ { found = 1 } END { exit !found }' "${FLEET}"; then
    fail 'the fleet config has a paths array under the global [allowlist]'
else
    pass 'no paths array under the global [allowlist]'
fi
for stripped in '@octokit/auth-token' "'''\\.bb\$'''" 'LIC_FILES_CHKSUM' "'''(?i)^true|false|null\$'''"; do
    if grep -qF -- "${stripped}" "${FLEET}"; then fail "the fleet config still holds ${stripped}"; else pass "the fleet config holds no ${stripped}"; fi
done

FX="${WORK}/fx"
rand36() { tr -dc 'A-DF-KM-Za-df-km-z0-9' </dev/urandom | head -c36; }
token() { printf '%s_%s' "$1" "$(rand36)"; }
put() { mkdir -p -- "${FX}/$(dirname -- "$2")"; printf '%s\n' "$3" >"${FX}/$2"; printf '%s %s\n' "$1" "$2" >>"${WORK}/$4"; }
p=gh
put github-pat plain/notes.txt "$(token "${p}p")" both
put github-pat composer.lock "$(token "${p}p")" both
put github-pat package-lock.json "$(token "${p}p")" fleet-only
put github-pat node_modules/pkg/index.js "$(token "${p}p")" fleet-only
put github-pat img/x.png "$(token "${p}p")" fleet-only
put github-pat img/logo.svg "$(token "${p}p")" fleet-only
put github-pat doc/x.pdf "$(token "${p}p")" fleet-only
put github-pat doc/x.docx "$(token "${p}p")" fleet-only
put github-pat font/x.woff2 "$(token "${p}p")" fleet-only
put github-pat js/jquery-3.7.1.min.js "$(token "${p}p")" fleet-only
put github-pat conf/gitleaks.toml.bak "$(token "${p}p")" fleet-only
put github-pat a/@octokit/auth-token/README.md "$(token "${p}p")" fleet-only
put github-app-token b/@octokit/auth-token/README.md "$(token "${p}s")" fleet-only
put generic-api-key inc/x.inc "LICENSE_API_KEY = \"$(rand36)\"" fleet-only
put github-pat plain/holds-false.txt "${p}p_$(rand36 | cut -c1-31)false" fleet-only

# scan <name> <config|DEFAULT>: the findings as sorted "RuleID file" lines in ${WORK}/<name>.
scan() {
    local args=(dir . --redact --no-banner --ignore-gitleaks-allow --report-format json --report-path "${WORK}/$1.json")
    [ "$2" = DEFAULT ] || args+=(--config "$2")
    (cd -- "${FX}" && env -u GITLEAKS_CONFIG -u GITLEAKS_CONFIG_TOML "${GITLEAKS}" "${args[@]}" >"${WORK}/$1.log" 2>&1)
    local rc=$?
    [ "${rc}" -eq 1 ] || fail "$1: gitleaks exit ${rc}, expected 1 (leaks found)"
    jq -r '.[] | "\(.RuleID) \(.File)"' "${WORK}/$1.json" | LC_ALL=C sort >"${WORK}/$1"
}
# expect <name> <file of wanted lines>: the scan found exactly those, no more and no fewer.
expect() {
    LC_ALL=C sort -- "$2" >"$2.sorted"
    if cmp -s "${WORK}/$1" "$2.sorted"; then
        while IFS= read -r line; do pass "$1 reports ${line}"; done <"$2.sorted"
    else
        fail "$1 found other than expected (- expected, + found):"
        diff -- "$2.sorted" "${WORK}/$1" | grep -E '^[<>]' | sed -e 's/^</  -/' -e 's/^>/  +/' >&2
    fi
}

cat -- "${WORK}/both" "${WORK}/fleet-only" >"${WORK}/all"
scan with-config "${CONFIG}"
expect with-config "${WORK}/all"
scan default-control DEFAULT
expect default-control "${WORK}/both"

if [ "${fails}" -gt 0 ]; then printf '%s failure(s)\n' "${fails}" >&2; exit 1; fi
printf 'gitleaks-fleet-config-test: all cases passed\n'
