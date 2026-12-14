# The fleet gitleaks config has no path allowlists

Every app gate ran gitleaks 8.30.1 with its default config, whose allowlists pass a key by where it sits:
the global `[allowlist]` `paths` array skips lock files, `node_modules/`, images (svg included), PDF and
office files, fonts, jquery- and bootstrap-named JS and any path holding `gitleaks.toml`; `github-pat`
and `github-app-token` each skip `@octokit/auth-token/README.md`; and `generic-api-key` skips a LICENSE,
LIC_FILES_CHKSUM or SRC line in a `.bb`, `.bbappend`, `.bbclass` or `.inc` file. A key in any of those
passed every gate unseen. The fleet has no Yocto, and `.inc` is a plausible PHP include name. One global
regex was also wrong: `(?i)^true|false|null$` parses as `^true`, `false` or `null$`, so any secret that
starts with true, holds false or ends in null was allowed. Card 1910, W11 159; the route and the removals
were decided by pv and the advisor.

The fleet config is 8.30.1's own default config with those three allowlists removed and that regex
anchored as `(?i)^(?:true|false|null)$`; every rule, the other global regexes and the stopwords stay. The
stopword `abcdefghijklmnopqrstuvwxyz` stays on purpose: it is narrow, and a whole-alphabet string is
fixture data, not a key. It is a full copy, not `[extend] useDefault = true`, because 8.30.1 cannot drop
an allowlist it extends: run on fixtures, a config that extends the default and redefines `github-pat`
under the same id still skipped the octokit README, and one that disables `github-pat`, adds it under a
new id and declares its own `[allowlist]` still skipped every global path. Extending only adds allowlists.

The config is never committed anywhere, because its text matches one of its own rules and the fleet
pre-commit hook rightly refuses it. `scripts/gitleaks-fleet-config.sh <output>` writes it: it reads the
default text gitleaks embeds in its own binary, so the extraction needs no network, refuses unless that
text's sha256 is 8.30.1's (e163e53b9e7e8a8511e77271e2b323ed057759542a6d988258afe3a1fa329caf, pinned on
the text, never on a binary, since host and image binaries differ around the same text), strips each block
by the block's own text in its own step, and refuses unless the result's sha256 is the pinned output
(a39a3c678cd72923fe79a5e1266a851f6d1d4119386a6f6b584334f15154e94d). It refuses when the output dir, made
absolute with CDPATH empty, or any parent up to / holds an entry named .git of any type, without asking
git, so no GIT_* variable or git error message can let an output into a tree. It removes any
older output once the walk passes: a refusal before the old output is removed (usage, out-dir, the .git
walk, the remove itself) leaves any existing file untouched; any later refusal leaves no output. There
is no fallback to the default config: a gate whose generation is refused fails. `scripts/gitleaks-fleet-config-test.sh` generates into a temp
dir, proves each refusal, and proves the result reports a key in every path class and value shape the
default misses. It refuses any gitleaks but 8.30.1, so every bump fails loudly until both pins are re-cut
from the new default text and each strip is rechecked against it.

For the apps: the generated file lives outside the scanned tree. Dir-mode gates (FP, MW, QP, orbit) give
it its own read-only mount, never under the scanned dir; git-mode gates keep it outside the repo. Each gate
generates it before the scan from its local gitleaks binary, so a `--network none` scan is unaffected. The
file is mode 0644, so a gate container running as non-root can read it. A gate passes its path as
`${VAR:?}` and checks the file exists and is non-empty before the scan, because `gitleaks ... --config ""`
silently falls back to the default config: it exits 0 and misses the leak. An
app with its own rules uses `[extend] path = <the generated file>`, never `useDefault = true`, and adds no
`paths` allowlist. The test takes a config path as its argument, so each app can run it against its own
config: an app config extending the fleet file by path passed it, and one with `useDefault = true` and the
same rule missed 12 of 14 path fixtures.
