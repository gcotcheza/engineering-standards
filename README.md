# Engineering standards

One engineering standard for a small fleet of production web apps — Laravel, Symfony and
a couple of static sites — built and maintained by one person with an AI-assisted
workflow, where most of the code is written by AI sessions and reviewed before it ships.

`ENGINEERING-STANDARDS.md` is the standard itself: 42 rules in four groups (Code, Tests,
Security & privacy, Workflow). Each rule is stated three ways — **the rule**, *why it
exists*, and **how it is checked** — on the principle that a rule nothing checks is a
preference, and preferences drift.

`SOURCES.md` is the receipt. Every rule was already practised in at least one project
before it was written down; this file records the text it came from, and the nine places
where two projects had already answered the same question differently and one had to win.

`ROLLOUT.md` is how one file reaches many repositories without becoming many standards: a
vendored `docs/STANDARDS.md` per repo, a `.claude/rules/standards.md` symlink to it, a
drift test in each project's gate, and a canonical clone on the host underneath as a
floor. `scripts/fleet-versions.sh` compares every project against the canonical copy; the
projects are the first column of `/etc/fleet/app-owners`, and an empty or unreadable registry
is an error, never a clean fleet. A checkout that retired its copy (and its
`.claude/rules/standards.md` link) reads `retired`, and one that left the link reads
`HALFRETIRED`; a listed name that is not a checkout, or not a plain name, reads `MISSING`.
The canonical path, the projects root, the registry and the project list itself are all
overridable by environment variable. It also compares each project's vendored
`scripts/lib/deploy/` against canonical, one extra line per project
(`none` / `shared` / `MISSING` / `STALE` / `DRIFTED` / `BADHEADER` / `ok`) in the same shape the
watchdog's line parser already reads; `shared` is an app whose gate pins the canonical clone's
lib instead of vendoring it. Its T5 table is `scripts/fleet-versions-mutants.txt`, run by hand
with `scripts/guard-mutants.sh`.

## The gate

`scripts/check.sh` is this repo's own pre-merge gate: `bash -n` on every tracked script and
`fleet-lint-guard-diff` over `scripts/` first (a missing lint fails the step), then shellcheck on the deploy and gate libs
from outside this root (their `source=` paths must resolve from any directory), then the vendor/
and Dockerfile checks' fixtures, then the one step that judges this repo's own tree — VERSION and
ENGINEERING-STANDARDS.md moved together, or neither moved, W7's decisions check passes on this tree
and W4's closing line still matches its word-count `sed` — then the other fixture-only tests and shellcheck (the pinned image, style
severity — a missing image is a loud failure, never a skip) in measured cost order, cheapest
first. The order is a measurement, not a list to keep in your head; `scripts/check.sh` prints each step
with its number and name as it runs. A full run records to the fleet gate ledger
(`scripts/lib/deploy/ledger.sh`); `scripts/check.sh --only N` runs one step alone and
records nothing, so debugging a step never pollutes the ledger. The long-form why —
including the measurement behind the step order — is in `docs/DECISIONS.md`, because
W7 applies to this repository too: new decisions are files in `docs/decisions/`. The last two steps,
W7's two fixture suites and gate-run's planted attacks, are the dearest: 39s and 107s, measured 2026-11-10.

`scripts/vendor-perms-check.sh <vendor-dir>` fails a composer vendor/ that any uid could write to. It
passes only on `world-writable paths under vendor/: 0 of N` with N above 1, names the first five hits,
and refuses a symlinked vendor/, a missing `autoload.php` and a `find` that fails.
`scripts/dockerfile-unzip-check.sh [--stages N] <Dockerfile>` fails each stage whose last apk change
comes after its last removal of `/usr/bin/unzip`, a Dockerfile where no stage changes apk packages,
and, with `--stages N`, any count of such stages but N. Both are POSIX sh, run from this checkout
against an app's tree, and are not vendored. What each counts and refuses is in its own header;
why: decision: vendor-is-never-world-writable.

`scripts/gitleaks-fleet-config.sh <output>` writes the fleet's gitleaks config, 8.30.1's default with
its path allowlists removed, from the local gitleaks binary to a path outside every git tree; it is
never committed. `scripts/gitleaks-fleet-config-test.sh [<config>]` checks the generator and the
config and, given an app's config, that config;
its T5 tables are `scripts/gitleaks-fleet-config-mutants*.txt`. Why: decision: fleet-gitleaks-no-path-allowlists.

`scripts/decisions-check.sh <project-root>` is W7's check and `scripts/decisions-rollup.sh
<project-root>` its roll-up; both run from this checkout against an app root and are not vendored.
The check is read-only; the roll-up folds every file into the bottom of `docs/DECISIONS.md`,
`git rm`s each by name, stages the log and runs the check. What each fails or refuses on is listed
in its own header. A project that never folds says so itself, in a committed `.fleet/decisions-mode`
reading `no-rollup`; the check then skips the 10-file fold and the opening line, and nothing else,
and the roll-up refuses to run.

`scripts/guard-mutants.sh <target> <table>` is rule T5's guard-deletion sweep. Each table row,
`id@@case@@exact line@@replacement` (an empty replacement deletes the line), changes that one line
in a copy of the target saved on disk and runs the case, a bash command with `MUTANT_TARGET` set to
the copy, in a fresh empty directory of its own. The case must pass on an unmutated copy and fail on
the mutant; a mutant whose case stays green, whose bash copy does not parse, that
`scripts/mutant-sane.sh` refuses (checked before its case runs, never counted red), or whose case runs past
`GUARD_MUTANTS_TIMEOUT` seconds (default 120) fails the run (exit 1) and is named. A row whose line
matches no line, or more than one, is refused (exit 2) before any case runs. Run it as `nobody` when
the target copies, chmods or deletes.

`scripts/mutant-sane.sh <original> <mutant> [<from>[-<to>]]` (a deletion) or
`scripts/mutant-sane.sh <original> <mutant> <line> --replaced-with <text>` (a replacement) is what a
sweep runs before it believes a red; `guard-mutants.sh` runs it on every mutant it writes. Silent and
exit 0 when the mutant is a regular file on disk (a symlink is refused, never followed), differs from the original, keeps its mode, still
parses (`bash -n`, when the original has a bash or sh shebang) and is the original with exactly the
given lines removed (exactly one line when no range is given), or with exactly that line swapped for
exactly that text, matched literally and holding no newline (its final newline, or lack of one, kept); otherwise
one `mutant-sane: REFUSED <why>` line and exit 1. It cannot see a deleted `exit` that still prints the
grepped text, so suites assert the exit code too. Its T5 table is `scripts/mutant-sane-mutants.txt`;
why: decision: mutant-sane-before-red.

`scripts/gate-run.sh <app> <sha40> <script> [--keep] [--artifacts-to <dir>] [--ledger <file>] [-- args]`
runs one app's gate script as root from a root-owned export of that sha, fetched from GitHub only, in
`/run/<app>-gate/<id>`; it never reads the app's worktree. The script gets `$GATE_COMPOSE` for its
docker compose calls (read-only tree, root's override and bind check, `--build` for composer/npm/vite
as the app uid) and the ledger seams pointed into the run; gate-run writes the one ledger row for the
exported sha after re-hashing the tree. A deliberate red proof (rule 20) passes `--ledger <file>`, a
file named `*ledger*` only root can write, so no real row is written; a non-empty `GATE_LEDGER` without `--ledger` is refused. Refusals exit 2 with `gate-run: REFUSED: <why>`.
The export-tree block it shares with fleet-deploy is `scripts/lib/gate/export.sh`. Its tests are
`scripts/gate-run-test.sh` (root; one gate step; `GR_CASES="A3 L"` picks cases, `GR_AS_NOBODY=1` runs
gate-run as nobody, `GR_ENTRY`/`GR_RUN_SH`/`GR_COMPOSE_SH`/`GR_EXPORT_SH` test a mutant copy,
`GR_REAL_DOCKER=1` is the one real-docker smoke run, `GR_CALLERS` judges export-tree callers) and four
`scripts/gate-run*-mutants.txt` tables. Why: `docs/DECISIONS.md#gate-run-exports-one-sha`.

`scripts/gate-image-tags.sh <project-root>` is rule T9's check, and one of this repo's gate steps
runs its fixtures. Point it at a project root and it names the compose files it read, the image
values it could not resolve, and any tag that project builds for both its gate and production. It
never passes in silence, so "nothing is built here" and "I could not tell" cannot be confused. A
service that builds and names no `image:` is not untagged either: compose tags it
`<project>-<service>`, so that tag is resolved from the file's `name:` or its directory and
compared like a written one. A compose file whose name places it on neither side and that builds a
tag is refused, because that is the file whose side decides whether a collision is reported. A
root where no `.yml` carries a top-level `services:` is refused too — exit 2, one line — because a
wrong root would otherwise read as nothing-to-overwrite.

A compose file on its own is not what a gate runs, so the check also reads `scripts/check.sh`,
`ci.sh`, `e2e.sh` and `gate.sh` for the files each `docker compose` call passes — `-f`, an
exported `COMPOSE_FILE` (including one set in a file the gate sources, in its tree or as
`$DEPLOY_LIB/` from this clone's `scripts/lib/deploy` once the app's pinning helper
`scripts/lib/gate/deploy-lib.sh` has run above it and nothing else in the chain writes `DEPLOY_LIB`
or its test seam's names), or compose's own default
base-and-override pair — and judges each merged set the way compose merges it: a later `image:`
wins, a `build:` anywhere in the set builds. A variable is read from the assignments above the
call, never from the file's last one. It prints what each gate run builds, and names every call it
could not read — an unresolved `-f`, a subcommand it never reached, or a line naming
`docker compose` that yielded no call at all — rather than assuming it away. A call whose file set
it could not read is a refusal (exit 1), not a note under a green run; a line that merely mentions
`docker compose` is printed and changes nothing.

## Vendored scripts

`scripts/lib/deploy/` is the half of a project's `scripts/deploy.sh` that is the same
everywhere: `summary.sh` (what a deploy prints, and its log), `resolve.sh` (which commit a pull
request number means), `ledger.sh` (the gate ledger), `preflight.sh`, `cleanup.sh` (the
after-deploy worktree reaper), `compose.sh` (root's compose, from `fleet-deploy`'s export only),
`literal.sh` (a gate's literal guard, below), `ownership.sh` (root's ownership repair, which follows
no link, and the gate's root-owned check), `config-cache.sh` (Laravel's cached config made owner-only after a
`config:cache`, and its check), `base.sh` (a gate's `--base` vetting, and `history_whole`, which refuses a clone that can hide commits from the secrets scan; both held by `base-test.sh`) and `judge.sh`
(deploy-on-merge's judge and the rows it owes, held by `judge-test.sh`). Nothing vendors them: a
project's gate and deploy source the one copy on the box, `/srv/engineering-standards/scripts/lib/deploy`, through the `DEPLOY_LIB`
pin in its own `scripts/lib/gate/deploy-lib.sh` (decision: t9-follows-the-deploy-lib). An app gate that shellchecks the lib must hand it
every `deploy/*.sh`, or pass `--external-sources`; gate step 2 here checks only that the `source=` paths resolve. Four of root's reads in the app tree go through the app user:
`deploy_head_file` and the pre-build tracked-file check through `git-as`, `deploy_app_env_value` and
`deploy_build_hash` through `sudo -u`; `deploy_compose_buildcheck`'s `cmp` still reads as root (card 320).
Before any git call in `ROOT` the lib refuses a `.git` that is not a plain directory, or a link, FIFO
or non-file at the files where a FIFO was seen to hang git, and `deploy_app_env_value` reads only a
plain `.env`. That list is a fast path for known hangs, not a complete one. Every git call the
library makes at deploy time also runs under `timeout` (`DEPLOY_GIT_TIMEOUT`, 300 seconds), so in those
calls other FIFOs under `.git`, `core.fsmonitor` and a redirected worktree gitfile stop the deploy
instead of hanging it. A project's own `deploy.sh` git calls are not bounded unless it routes them
through `deploy_git_or_refuse` (`docs/DECISIONS.md`, card 441).

Line 1 of each file is `# fleet-deploy-lib <VERSION> sha256:<sha256 of line 2 to EOF>`, and the
lib's `test.sh` recomputes it, so an edit without a re-stamp is a failing test. After
changing a file here, raise `VERSION` first (gate step 4 checks it), then re-stamp it: `h=$(tail -n +2 f.sh | sha256sum | cut -d' ' -f1); sed -i
"1s|.*|# fleet-deploy-lib $(cat VERSION) sha256:$h|" f.sh`

Taking an update is merging here: the box copy is what every project reads next, so a project's own PR
only changes how it calls the lib.
`scripts/lib/deploy/test.sh` proves the library against fakes alone — no checkout, no docker.
The standards `VERSION` is **not** bumped for a library change: the library carries its own.

**A deploy script finds its helpers in its own directory.** Before any `cd`, `scripts/deploy.sh`
captures its own directory as an absolute path — `SCRIPT_DIR="$(cd -- "$(dirname --
"${BASH_SOURCE[0]}")" && pwd)"`, the pattern this repo's own scripts already use — and resolves
`docs-only.sh`, `verify.sh` and every other helper from `SCRIPT_DIR`, never from `ROOT`. `ROOT`
names only the checkout being deployed: on a first deploy its `scripts/` are not on the box yet,
so a helper resolved through it exits 127 and the landing gets done by hand instead. A project's
standards test greps `deploy.sh` for `"$ROOT/scripts/` and fails the gate on a match.

**Root runs a deploy only through `fleet-deploy <app> <PR#>`**, which exports `scripts/` at the merge
commit from root's own mirror; `summary.sh` refuses a copy anyone but root can write, and `resolve`
refuses without the `FLEET_DEPLOY_REPO` it sets (`docs/DECISIONS.md`). That is also the first
landing, once per project — never a hand landing.

**Root's compose needs every name it reads in root's env file.** Before root's compose builds or
starts anything, a value-less `environment` entry and every `${X}`, `${X?}`, `${X:?}` or `$X` without
a default must be a key in `/etc/fleet/app-env/<app>.env`; an empty value passes, `$$` is literal, and
the refusal names the service and the key, never a value (`docs/DECISIONS.md`).

**The gate ledger.** The EXIT trap is what records a run, and a trap that fires on a kill sees
`$?` from the last command that finished, not from the suite. Sourcing `ledger.sh` discards
any `GATE_SUITE_PASSED` inherited from the environment, so an operator's `export` or a CI
wrapper's cannot fake a pass; a gate script must set `GATE_SUITE_PASSED=1` itself, in its own
shell, immediately after its suite returns 0. Without that flag an rc of 0 is recorded as a
failure and says so on stderr. A gate also calls `gate_ledger_arm` itself, on the line after
it sets `GATE_LEDGER_GIT` and before its first step: that pins the commit the run is judging,
and the trap records nothing if HEAD has moved under it — a gate that never arms records
nothing either, and says which of the two it was. Reading is
newest-wins: the last line for a (sha, kind) decides, so a later red overrides an earlier green
and a genuine re-run's green overrides an earlier red. A row's sixth field is the tree its
commit pointed at, or `-` when the gated tree was not clean by a status that ran. When the gated
commit has no row of a kind, the newest 6-field row of that kind on its tree stands in, and `gated`
prints `<kind> accepted by identical tree <tree12> from <sha7>`; ci and e2e are matched each on its
own, a red exact row is never overruled, and a 5-field row matches its own sha only. `--gated-by-hand` never refuses — it is the
rescue path — but it reads the same rows first, prints the verdict it is overriding (`green`,
`red` or `absent` per kind) and the deploy records `by hand over [<verdict>]`.

**An e2e run on GitHub.** When the ledger's `e2e` for the gated commit is absent or red, `gated` may
take it from GitHub Actions instead; `ci` comes from the ledger alone. The route is off unless root
holds two files. `/etc/fleet/github-e2e/<app>` (`<app>` is `ROOT`'s directory name, as for
`/etc/fleet/app-env`) is root-owned, in a directory only root can write, with four lines:
`R=<owner/repo>`, `N=<check-run name>`, `W=<workflow path>` and `W_SHA256=<sha256 of that workflow
file>`. `/etc/fleet/github-e2e/token` is root 600: a fine-grained read-only token, checks:read and
actions:read on the repositories named. A run counts only when it is the newest `N` check run by
GitHub Actions (app 15368) on the gated sha whose workflow run is `W` in `R` itself, from `push` or
`workflow_dispatch` (never `pull_request`, which tests a merge ref, and never a fork), and it
finished `success`, and `W` at that sha hashes to `W_SHA256`. When `gated` reads a head whose tree is
the merge's, a run on the merge commit `resolve` read counts too, under the same rules. Any gh or jq failure is
`unreadable`, which is not green. The verdict adds `e2e github:green run <id> on <head|merge> <sha7>`, `e2e github: none
for <sha7>`, `e2e github: unreadable` or `e2e github: off (no config|no token)`; GATED reads
`ledger ci + github e2e <R> run <id> (<W>, <N>) on <head|merge> <sha7>`. Nothing is written to the ledger.
`DEPLOY_GITHUB_E2E_DIR` and `DEPLOY_GITHUB_E2E_TOKEN` move both files, for tests.

**Test scope.** `gated` classifies what the deploy changes (the checkout's HEAD against the gated
commit) by the project's `.fleet/test-scope` in that commit. A project declares it one entry per
line, `#` starting a comment:

```
docs docs/
docs *.md
non-ui scripts/
non-ui tests/Unit/
```

The grammar is `<docs|non-ui> <entry>`, an entry being `dir/`, a root-level `*.ext` or one exact
path; anything else on a line refuses the whole file. Each changed path takes the class of the most
specific entry that matches it (exact path, then directory, then `*.ext`; a tie goes to non-UI),
and the diff takes the strictest class among its paths: all docs owes no row, docs and non-UI owe
`ci`, anything else owes `ci` and `e2e`. Undeclared paths, `e2e/` and the declaration itself are
UI, and no file at all, a malformed one, or a symlink or submodule in the diff makes every path
UI. A manifest or lockfile is non-UI only by its exact path. Its `SCOPE` line names the class and why.

**A gate's literal.** A gate that names what root runs by a variable (`GATE_LIB_SUITE`, the suite
root runs) proves it with `literal.sh`, from its own test: `. scripts/lib/deploy/literal.sh;
gate_literal_once scripts/check.sh GATE_LIB_SUITE <canonical path>` is 0 and silent only when the
gate writes the name once, as `NAME=<value>` (bare, `'…'` or `"…"`) at column 0, and otherwise
names it only as `${NAME}`, after that line. Anything else prints one `LITERAL … refused:` line and
returns 1: an indented copy, `${NAME:=…}`, `export`, `declare`, a quoted or backslash-split name,
`$NAME`, a read before the write, or any comment naming it.

**Who it is for.** Anyone running several small apps alone, or with AI agents doing the
typing, who wants one answer to "how do we do things here" that is enforced rather than
hoped for. It is not a proposal or a wishlist — it is in daily use, and the rules are
loaded into every coding session as context.

**A note on reading it.** Files referenced by the rules — `docs/DECISIONS.md`,
`scripts/check.sh`, `.claude/commands/deploy.md` — live in the individual project repos,
which are private. The rules describe what those files must contain, not where to find
them. Rule W3 says only Ghie merges: Ghie is the fleet's owner and sole merger, so the
rule reads as "the person who reviewed the change is the person who ships it".

**Licence.** Documentation CC BY 4.0, `scripts/` MIT. See `LICENSE`.

`scripts/queue-start.sh` starts queued backlog work without anyone watching for the moment to
start it. Every half hour it asks `scripts/fleet-budget.sh` whether there is headroom — the
three meters from the CLI's own usage endpoint against the caps in `/root/fleet-budget.conf`
(`FIVE_HOUR_MAX`, `WEEK_ALL_MAX`, `WEEK_FABLE_MAX`, defaults 50/60/60), plus the box's capacity —
and on `ok` it types one sentence into the pane of each idle session that owns a queued item:
`[queue-start automation] budget ok (<numbers>): next queued item for <session> is <N> — <title>.
Start it by your rules, or mark it hold in /root/backlog-owners.` Anything unreadable is a hold.
Ownership and priority live in `/root/backlog-owners` (`<item> <session> [hold]`, order =
priority), checked by `scripts/backlog-owners-lint.py`. Ghie's cron line, in
`/etc/cron.d/queue-start`: `*/30 * * * * root /usr/local/sbin/queue-start >>/var/log/queue-start.log 2>&1`,
with a logrotate stanza beside merge-notify's. `--dry-run` prints the pane and the sentence and
delivers nothing; `--once <session>` runs one session for real.

Installing queue-start is two copies, in the same box packet: `scripts/queue-start.sh` to
`/usr/local/sbin/queue-start`, and `scripts/lib/dialog-lib.sh` to
`/usr/local/lib/fleet/dialog-lib.sh` beside the fleet libs. Before it touches any pane, a tick
sources that lib; if it is missing or defines no `dialog_on`, the tick logs one line, types
nothing and exits 1. `scripts/lib/dialog-lib.sh` is the master copy of the fleet's one "is a
dialog on this pane?" check: `dialog_on <screen>` returns 0 (a dialog, its lines on stdout), 1
(none) or 2 (no C.UTF-8 locale), and anything but 1 counts as a dialog. The Pi's session-autoclear
vendors it byte-identical, so a change here is re-vendored there. The T5 tables for queue-start's
guards, the dialog check's locale pin and the owners lint's sessions are
`scripts/queue-start-mutants.txt`, `scripts/dialog-lib-mutants.txt` and
`scripts/backlog-owners-lint-mutants.txt`, run by hand with `scripts/guard-mutants.sh`, as is
`scripts/hook-bypass-scan-mutants.txt`, the hook-bypass scan's.
`scripts/hook-bypass-scan.sh <app-root> [<path> | <path>:<sha256>...]` skips a bare path whole and a
`<path>:<sha256>` one statement (all its physical lines), by the sha256 of its exact text, lines joined by
a newline and no final one (`printf '%s' "$(sed -n '<first>,<last>p' <file>)" | sha256sum`).
