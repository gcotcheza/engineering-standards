# Decisions

> Newer decisions are one file each in docs/decisions/, until the change that adds the 10th folds them in at the bottom of this file (W7).

Why this repository is shaped the way it is, where the reason is too long for a
comment (C5) and too easy to lose (W7). One entry per decision, newest last; the
code carries a one-line pointer here, never the argument itself.

## What the fleet check calls a deploy-lib copy, and what it calls a project (2026-09-20)

**Three words for a vendored deploy library, not one.** The row used to compare bytes and say
DRIFTED for every difference, so the day the canonical library moved on, ten projects were told
they carried a local edit nobody had made and each one went looking for it. The vendored
`# fleet-deploy-lib <ver> sha256:<h>` header is now read before the bytes are compared, and the
three answers are genuinely different repairs. **DRIFTED** — the body disagrees with its own
header — is a local edit, and the project's own gate fails too. **STALE** — the header version
sorts *before* the canonical — is not a fault at all: re-vendor on the next deploy-lib bump and
it clears. **DIVERGED** is everything else that differs: the same version with different bytes
(a local edit re-stamped to pass its own gate, which only this fleet-wide comparison can see),
or a version sorting *after* the canonical, which is not the project's problem at all — it means
the clone the report was measured against is unpulled, and the row says so rather than blaming
the project for being behind something that is itself behind. A file that is simply absent is
**MISSING** and says so; it is not byte-compared, so it must not claim it was.

**An unlisted repository is attention, and its row shouts.** The project list is the contract —
it is what "the fleet" means — but a list cannot notice a project that joins the box and never
joins the check, which is exactly how a project goes unchecked for months. The check now names
any directory under `$ROOT` that holds a `.git` and is not a project. It gets a
full ALL-CAPS row of its own, in the shape every other row has, rather than a tidy lowercase
summary line: the watchdog reads this output only through `^\s+[A-Z]+\s` (`vps-health-check.sh`
:806), and on exit 1 with no such line it reports *"exit 1 but no parsable project lines — output
format changed?"* (:814). A lowercase line would therefore have converted the one real finding
into a complaint about the format. Lowercase is for rows that are *not* attention (`ok`, `none`);
this one is. Each unlisted project is added to both sides of the `N of M` summary, so the
numerator can never exceed its denominator — the defect this same change fixed.

**`*-staging` and `*-worktrees` are excluded by name, on purpose.** `ghie-writes-staging` and
`health-tracker-staging` are real repositories on this box and they are deliberately not fleet
projects: staging is where a project's own change is tried, it is not a thing the standard is
vendored into, and a worktree is a second checkout of a repository already on the list. Counting
either would put a permanent two-line complaint on a clean report, which is how a check stops
being read. The exclusion is by suffix rather than by a second list because the suffix is the
convention the box already follows; if that ever stops being true, the fix is a named exclusion
list, not a looser pattern.

## The ledger is asked about the merge commit, not the branch head (2026-09-20)
A merge commit that is not a fast-forward has a tree of its own, and that tree is what a deploy
puts live; the branch head's green gate says nothing about it. The old `resolve()` refused that
case outright, which made every PR merged after `main` had moved undeployable. `resolve()` now
names the commit that deploys in `GATE_SHA` and `gated()` asks the ledger about that one, so the
gate covers what ships. `ledger.sh` keeps a `${GATE_SHA-$HEAD_SHA}` default on purpose: a
project vendors these files one at a time, and a half-vendored pair must degrade to the old
behaviour rather than die on `set -u`. The colon is deliberately absent, and putting it back
would be a fail-open: a caller that initialises `GATE_SHA=''` for `set -u` and then skips or
abandons `resolve` would silently be gated on the branch head, which is the squash-and-rebase
case the whole change exists for. Unset falls back to the head; set-but-empty still refuses.

## The gate refuses a missing shellcheck image rather than skipping the step

A linter that is not installed produces no findings, which reads exactly like a
clean run. The step therefore fails loudly when the pinned image is absent (C9),
and the image is pinned by digest-bearing tag so the same input gives the same
verdict tomorrow (S5).

## `--only N` records nothing to the fleet gate ledger

The ledger answers "did this branch pass its gate?". A single step passing is not
an answer to that question, so a partial run is deliberately invisible to it —
otherwise debugging one step would leave a green mark nobody meant.

## `scripts/lib/deploy/` is read-only to the gate

The deploy library is vendored here and consumed by projects. The gate sources its
ledger helper and runs its tests; it never writes under that directory, so a gate
run can never be what changed the library a project is about to install.

## The gate's step order is a measurement, not a guess (2026-09-19)

T3 asks for the cheapest checks first, and this gate did not obey its own rule: the slowest
step ran third and four cheaper ones followed it. The steps were timed individually and
renumbered in that order:

| step | check | seconds |
|---|---|---|
| 1 | `bash -n` | 0.03 |
| 2 | `fleet-versions-test.sh` | 0.30 |
| 3 | `gate-image-tags-test.sh` | 0.32 |
| 4 | `fleet-budget-test.sh` | 1.27 |
| 5 | shellcheck | 1.75 |
| 6 | `queue-start-test.sh` | 2.08 |
| 7 | `scripts/lib/deploy/test.sh` | 4.74 |

Steps 4 and 5 are within run-to-run noise of each other and swapped places on one of the
review's repetitions; their order carries no meaning. The gaps that do are 1 ≪ 2,3 < {4,5} <
6 < 7. Re-measure before reordering again — these numbers rot as the tests grow.

## Three rules describe the check that happens, not the one we wish happened (2026-09-19)

- **C10** names PHPStan and ESLint and what each does not reach, rather than crediting
  "static analysis" with finding dead code most of it cannot see. Wiring an unused-public
  extension is the better fix where a project can afford it; until it is wired, the rule is
  checked by review and says so.
- **S6** recognises two shapes: a gate that refuses to run in a deployed checkout, and a gate
  that isolates its writes from one because it runs in overlay mode. Both are legitimate, and
  a project's `CLAUDE.md` must say in words which one it is — the rule was written as though
  only the first existed, so a project doing the right thing read as non-compliant.
- **C7** names the tool, not a project: this repository is public.

## VERSION is a date, plus a serial when a day carries more than one change (2026-09-19)

Two changes landed on 2026-09-19, and a date alone cannot tell them apart: a project
that vendored the text between them would declare the current version with a body that
differs from canonical, which `scripts/fleet-versions.sh` reports as DIVERGED — "local
edit re-stamped?" — accusing an honest adopter. VERSION therefore takes a `.N` suffix
from the second change of a day onward (`2026-09-19.2`). The header regex already
accepts any non-space token, so nothing else changes.

## S7 is checked by review today, and by two tools that do not exist yet (2026-09-19)

The rule arrived from a near miss: a `docker volume prune --all` handed to the owner to
type would have removed a stopped stack's named volume along with 56 unnamed ones,
because Docker counts a stopped stack's named volume as dangling. A dry run caught it.

Two mechanical halves are owed and are **not** credited in the rule until they run: the
fleet backlog's lint refusing an item whose code block carries a destructive line with no
preview line before it, and the same check over the deploy runbooks in `.claude/commands/`.
Crediting a check that does not exist is the failure the 2026-09-19 entry in `CHANGELOG.md`
records removing from three other rules; the clause will name these once they run.

## Every change to the standards body must move VERSION (2026-09-19)

The serial replaces one invariant with another. "One change per day" used to be enforced by
the date itself; "every change to the body moves VERSION" is enforced by nobody. If a body
change lands without a bump, a project that vendors the new text declares the current version
with a body that matches canonical — reported `ok` — while another project on the *previous*
body also declares that version and is reported DIVERGED, accused of a local edit it never
made. Until a gate step compares `ENGINEERING-STANDARDS.md` against `origin/main` and fails
when VERSION has not moved, this is checked by review of every PR that touches the body.

## The PR-title rule lives inside W4, not in a rule of its own (2026-09-20)

W4 governs what the person deciding to merge reads. The title and the four
headings are one object to that reader, and a standalone W10 would put half the
guidance where someone reading the other half would never meet it. The document
already carries compound rules joined by "and" (S7, T9), so the shape is not new.

The rule's own check is a repair, not a detection: a reviewer notices a
problem-statement title and runs `gh pr edit`. The mechanical half that is owed
is a title lint — a verb first: *Add*, *Added*, *Fix*, *Fixed*, … — in the shape
of `scripts/backlog-owners-lint.py`. Until that exists the rule is held by review,
and this entry is where that is admitted rather than left unsaid.

**Why this change carries no test (T4).** The bug it fixes is a PR whose title
promised a rule its diff did not contain, and nothing caught it. What would have
caught it is the gate step already owed above — compare the body against
`origin/main` — not a test of this repository's own text. The read-back that did
catch it is a human reading the merged file, which is W9 working as intended.

**What the rule is not.** The first release (VERSION 2026-09-20) had added "past-tense" and "no file
names" on its own. Ghie, reviewing it on 2026-09-20: a file name in the
title is fine when the change is one file, and the tense is not the rule — *Fix the
flicker* is as good as *Added caching*. The rule is that the title is the action.

## A build with no `image:` key still has a tag (2026-09-25)

**What the check could not see.** `scripts/gate-image-tags.sh` compared `image:`
keys, and two of this box's projects build every production service without one.
Compose does not leave those untagged: it tags them `<project>-<service>`, and
`docker ps` on this box shows `scribly-symfony` and `reflection-symfony` running
from exactly such a tag. So the check read those projects as *"no built image tag
resolved here — nothing a gate run could overwrite"*, which is the silent pass
dcc8376 set out to remove, arriving by a different door. A gate compose file
holding `image: scribly-symfony` beside a build was called clean while production
ran that tag; so was a gate file that named no tag either, because both sides'
implicit tags are the same string. The check now resolves the implicit tag on both
sides and compares it like a written one.

**Where the project name comes from.** The file's own top-level `name:` if it has
one, else the directory basename lower-cased with everything outside `[a-z0-9_-]`
dropped and leading `-_` trimmed, which is what compose-go's project-name
normalisation does. It is read per file on purpose: these compose files carry
`name:` per file (`memento`, `memento-e2e`, `memento-staging`), and it is that
name — not the one a `-p` flag might carry at run time — that the file itself
claims. A gate run that passes `-p something-else` builds a different tag and this
check will not know; that is a limit of reading files rather than processes, and it
is why the gate side is compared on the value in the file.

**An inherited `image:` is an image.** A service merging `<<: *app` where the
anchor carries `image:` has one, so it gets no implicit tag — Fineprint's three
production services are that shape, and inventing `fineprint-app` for them would
have been a tag nothing builds. Where the merged anchor is not defined in the
file, the tag is *unresolved* and named as such rather than guessed: loud beats
quiet, and a guess here would print a FAIL naming a tag that may not exist.
`extends:` is treated as a build, as it already was for `image:` lines, but it no
longer earns an implicit tag. The extended service usually carries an `image:`
this check does not follow, and inventing `<project>-<service>` printed a tag
nothing builds: on a file whose `worker` extends an `app` with `image:
myapp/api:prod`, real `docker compose config --images` answers `myapp/api:prod`.
A service that extends and names no `image:` of its own is now *unresolved* and
named, like the unknown anchor above. The residue is the opposite direction: where
the extended service builds and names no image anywhere, compose does tag it
`<project>-<service>`, and this check says it could not tell rather than saying so.

**A `name:` on one file is the project of the file beside it.** Compose takes one
project name per invocation, so `-f docker-compose.yml -f docker-compose.ci.yml`
with the name on the base alone builds the overlay's services under the base's
name: a base declaring `name: chosen` beside a nameless overlay gives `chosen-app`
for both, not `<directory>-app`. A file that declares no `name:` of its own is
therefore compared under the names declared beside it *and* the directory, and a
collision on any of them is a finding. `COMPOSE_PROJECT_NAME` and `-p` stay
residue: they are set at run time, not in the file, so a run that passes one builds
a tag this check cannot know — the same limit as reading files rather than processes.

**A body it cannot read is not a pass.** `symfony: {build: ./docker/app, image:
flowproj-symfony}` and `"image": 'demo/app:ci'` are valid compose and invisible to
line regexes; both read as "no image here", which is the silent pass arriving by a
third door. A service whose own line carries a `{` outside a `${…}` default, or whose
`build`/`image`/`extends` key carries one or is written in a form these regexes do
not match, is reported *unresolved*: the flow map is refused, not parsed. A `{` on
any other key is not one — `healthcheck: {test: […]}` is ordinary compose, and
hiding a whole service behind it cost the check the collision it was there to see.
A value that comes back still holding flow punctuation (`p4-app }`, out of a
multi-line `app: {` body) is unresolved for the same reason: a mangled tag compared
as if it were real is worse than a named gap. `build.tags` entries
are read as built tags in the same pass — that is a tag the build writes even when
`image:` beside it names a throwaway one.

**A gate-only `name:` is not production's project (2026-09-25).** Every name
declared in the directory used to be a candidate for every file in it, so a gate
file's `name: p8-ci` beside a nameless `docker-compose.yml` made `p8-ci-app` a
production tag too, and the check failed on a collision with a project name
production is never run under. The names offered to a file that declares none of
its own are now the ones the *production* files declare, plus the directory; a gate
file gets the gate side's names as well, because a name on the base really is the
name a nameless overlay is built under. `COMPOSE_PROJECT_NAME` and `-p` stay
residue either way: set at run time, they are invisible to a check that reads files.

**A quoted `"services":` is still the services key (2026-09-25).** The top-level key
was matched as `^services *:`, so `"services":` — valid YAML, and what a
JSON-flavoured compose file writes — was never found: the service walk never ran,
a gate file whose service builds with no `image:` contributed no tag, and the
verdict was `built tags: 0` on a file that builds. The key is now dequoted like any
other mapping key. When no top-level `services:` is found at all and the file still
carries an `image`/`build` key, that is reported *unresolved* rather than read as an
empty file, because "nothing is built here" and "I could not find the services"
must not look alike.

**Why `unrecognised:` still exits 0 unless it builds.** A compose file named
outside `*ci*`/`*e2e*`/`*prod*` is read as production on its filename alone. Failing
closed on that name was the recommendation, and it is not what this change does:
Fineprint's real-ip proof stack was then named `docker-compose.realip.yml`, a
genuine production-side stack whose name said neither, and an unconditional
refusal would have turned a green project red for a file that builds nothing.
That example has since moved: Fineprint's PR #92 renamed the file
`docker-compose.ci-realip.yml` and put it on the gate's side, because
`scripts/ci.sh` drives it and it runs the tag that gate builds — the `ci-`
prefix is there so this check reads the side off the name instead of guessing
at it. The example is history; the rule it argues for is not.
The narrower rule is the one that
matters — an unrecognised file that **builds** a tag now fails, because that is the
file whose side decides whether a real collision is reported. A non-building
unrecognised file can still hide the case-6 finding (a gate that only *runs*
production's tag), and that residue is named in `ROLLOUT.md` rather than left
unsaid.

**An unreadable commit gets its own refusal, checked before the tip (2026-09-27).**
`resolve()` compared the pull request's head and merge trees with `git diff --quiet`
inside an `if`, so the only two answers it could give were "identical" and
"different". `git diff` has a third: rc 128, when an object is missing or corrupt —
a head branch deleted and gc'd on GitHub, a merge commit never fetched, a truncated
loose object. That 128 landed in the else branch, which says the merge commit has a
tree of its own and must be gated, and a deploy went out on a comparison that never
ran. Both commits are now proved with `git cat-file -e <sha>^{commit}` first, and
the diff's rc is read as 0, 1, or a refusal naming both shas and the rc.
Two choices inside that are deliberate. The object check runs **before** the
`origin/main` tip comparison, because an unreadable merge sha was being reported as
*main moved since the merge: re-gate* — true-looking, and it sends the operator to
re-gate a commit that was never the problem; "git cannot read this sha" is the fact
that is actually known. And an unreadable head **refuses** rather than falling back
to gating the merge commit, even though a merged-and-deleted head branch is ordinary
on GitHub and its commit may genuinely not be in the checkout: the fallback is what
the bug did, silently. The refusal names the sha and the one command that repairs it,
and the ledger's own greens are keyed to shas, so a head nobody can read has no greens
to inherit anyway.
Each refusal carries the command, and the two commands differ on purpose. The head's is
`git fetch origin refs/pull/$PR/head`, because the case that produces it is a merged
branch that was deleted: GitHub keeps that ref forever, while `git fetch origin <sha>`
needs the commit reachable from a ref the remote will serve. The merge's is
`git fetch origin ${MERGE_SHA}`, because a merge commit that is `origin/main` is
reachable by definition, and naming the sha is what tells the operator which one.
The third refusal, an rc that is neither 0 nor 1, carries no command: a store that has
the commits but not their tree is a repair for `git fsck`, not for one line a deploy can
hand over.

## A root with no compose file is refused, not passed (2026-09-28)

**What it did.** `scripts/gate-image-tags.sh` printed *"no compose file beside this
root — nothing was examined"* and exited 0. Every gate on this box reads that exit
status, so a compose file renamed out of `docker-compose*.yml` / `compose*.yml`, or a
root argument pointing one directory too high, was a green T9 step that had read
nothing at all — the silent pass this check exists to remove, arriving by the door the
check itself opened. Seven of the eight call sites on this box had already written the
same `case` branch on that sentence, and the eighth refuses any report carrying no
`built tags:` line — eight hand-written guards against one exit code, which is the sign
the exit code was wrong rather than their parsing. The next caller to wire T9 in would
have had to write a ninth, or be green on a tree nothing read.

**What it does now.** The same sentence, on stderr, in one line naming the root, and
exit 2 — the code the script already uses for "I cannot judge this" (`-h`, a root that
is not a directory), kept distinct from 1, which means a shared tag was found. Callers
need no change: each reds on any non-zero. Their `case` branches on the old sentence
are now unreachable rather than wrong, and are left to the projects to remove.

**No opt-out flag.** Every call site passes its own checkout root and every one of
those roots keeps its compose files in git, so no flag would be passed by anyone today
— and a flag that silences this check is the flag that gets added to a command line the
day it goes red for the right reason (C10, and S6's guard is never worked around). A
project with no containers does not wire T9's check into its gate; it has no gate tag
and no production tag to share. The one place the refusal is newly visible is the
fleet-wide tally in `ROLLOUT.md`, run by hand from this clone against every project
root: the two projects in its *no compose file beside the root* row now answer exit 2
with the reason, which is the honest reading and was always what that row meant.

## The ledger row names the commit the run was armed on (2026-09-29)

**A row was stamped with whatever HEAD said minutes later.** `gate_ledger_record` runs
from the gate's EXIT trap and read HEAD there, so a commit that landed in the tree while
the gate was working was handed a green row no step had ever read — the gate judged one
tree and cleared another. `gate_ledger_arm` now reads HEAD before the first step, and the
trap compares: if HEAD has moved, nothing is recorded and both commits are named. (A
dirty tree was still stamped `<sha>-dirty` here; since 2026-10-03 it gets no row at all —
see the entry below.) The row format is
untouched: `<sha> <kind> <utc> <rc> <log>`, so a project re-vendoring this needs no
change to any reader.

**Why arming is a call the gate makes, not something sourcing does.** Every gate on this
box that names a git seam sets `GATE_LEDGER_GIT="${GIT}"` after sourcing `ledger.sh` —
`git-as <app> -C <worktree>`, because root's own git refuses an app-owned tree (memento's
and orbit's `e2e.sh` name none, so run as root they cannot name HEAD either way). Arming at
source time would therefore read HEAD through the wrong git, get nothing, and refuse every
row afterwards. So `gate_ledger_arm` is explicit and belongs after the seam and before the
first step, which is where health-tracker's `scripts/ci.sh` already puts its own copy of
this guard; the name is health-tracker's too, deliberately, because two spellings of one
idea is how a re-vendor drops one of them.

**A gate that never arms records nothing, loudly.** The alternative — record as before when
`GATE_ARMED` is unset — would let a project take this version and keep the bug it fixes,
silently. A missing row refuses a deploy and says why on stderr; a wrong row clears one. So
the un-armed case fails closed (C9), and re-vendoring this library into a project means
adding one `gate_ledger_arm` line to that project's gate. Sourcing discards an inherited
`GATE_ARMED` for the same reason it discards `GATE_SUITE_PASSED`: neither may be bought from
the environment.

**Pre-flight's own test stopped asserting the serializer's mood.** `preflight()` prints
`heavy-work $($HEAVY --status | head -1)` and the test pinned the literal `heavy-work free`,
which is only ever green because the fixture's stub answers `free`. The stub now answers
whatever the case asks for, the case asks for a busy slot, and the assertion reads that
string back — so the test proves pre-flight quotes the serializer rather than proving the
stub's default. The stub always answers on two lines as well, so `head -1` has a test.

## What a gate runs is a set of compose files, not one file (2026-09-29)

**What the check could not see.** `scripts/gate-image-tags.sh` read every compose
file beside a root on its own. Two shapes fall straight through that. An overlay
that sets only `image:` for a service, with no `build:` next to it, counted as a
tag nothing builds — but `docker compose -f base -f overlay` merges the pair, and
the merged service builds from the base's `build:` under the overlay's tag. And a
gate that passes no `-f` at all does not run its own file: compose resolves its
default file, which is the production one. Both ways the report said *"none shared"*
over an open hole, and — the tell — it said exactly the same thing after the hole
was fixed, because an overlay's tag still read as unbuilt. A check that cannot tell
the fix from the fault is measuring the wrong thing.

**Where the file sets come from: the gate scripts.** Three candidates were weighed.
A *convention* — an overlay named `*ci*` layers on `docker-compose.yml` when it
declares no build of its own — invents a pairing nobody wrote, and would have
missed the case that started this, where the gate passes no overlay at all and
there is nothing to pair. A *declared manifest* is a second place that has to be
kept true, and it is empty exactly where it matters: the project with a T9 hole is
the one that never wrote it. What remains is the running thing (W9): the gate's own
compose calls. `scripts/check.sh`, `ci.sh`, `e2e.sh` and `gate.sh` are the names T1
and T6 give those entry points; each `docker compose` call in them yields a file
set from its `-f` flags, from an exported `COMPOSE_FILE`, or — naming nothing —
from compose's own default-file precedence. Each set is merged as compose merges
it: a later `image:` wins, a `build:` anywhere in the set builds, and the set's own
`name:` decides an implicit `<project>-<service>` tag. A gate that lives under
another name is not guessed at; the report names the scripts it read.

**The shell is lexed, not run.** Quote and heredoc state is tracked across lines, so
`printf '  docker compose up -d app\n'` in a help string is not read as a gate run.
Reading quoted text as code was tried against the nine roots on this box: one project's
usage text invents a run over the production file, and on the project that really is red
the finding moves off the call that causes it and onto a line of help. A `-f` value naming a file this root does not have, a subcommand that was
never reached, a call whose files could not be resolved: each is printed on its own
line and none is judged. Loud beats quiet, but a guess is neither.

**A bare call that only tears down is not a build.** `down`, `ps`, `logs`, `config`
and their like are read as idle, and a wrapper that carries no subcommand of its own
(`DOWN=(docker compose -p "$PROJECT")`) is read as idle too, because the alternative
is a red gate for a teardown. Every idle bare call is still printed — *not judged, no
subcommand read* — so the gap is visible rather than silent. A bare call with a real
subcommand (`up`, `run`, `build`, `exec`) is judged against the production files.

**An overlay with `image:` and no `build:` is not refused outright.** Where the tag
it names is one production builds, nothing new is needed: the shared-tag rule that
has been here since the start already refuses it, and the test says so. Where it
names a tag of its own and no gate run read here passes that file, a refusal would
red a project whose gate is safe and merely written somewhere this check does not
look — one such stack is on this box today. That case is printed as an unjudged
overlay, naming the file, the tag and the build it would merge over, and the pair is
judged the moment a gate script names it.

**Discovery widened to any top-level `services:` file.** A compose file renamed out of
`docker-compose*.yml` / `compose*.yml` was invisible: the root refusal only fired
when there was no recognised file at all, so a root holding one recognised file and
one renamed one judged half of itself. Any `.yml` or `.yaml` beside the root
carrying a `services:` key **at column 0** is now read and classified by name, which means
a renamed builder ends in the existing *named for neither side* FAIL (exit 1) rather
than the whole-root refusal (exit 2). The refusal still stands where nothing beside
the root carries `services:`, which is what "wrong root" now means. A `.yml` that is
not a compose file at all — a `deptrac.yaml` — is left alone, because the
`services:` key is what makes a file one compose can be pointed at. The column
matters: `read_images` only finds a `services:` at indent 0, so a discovery that
accepted an indented one read a `.gitlab-ci.yml` (whose `services:` sits under a
job, beside an `image:`) as a compose file and compared a CI job's image with
production's tags. The two now ask the same question.

**`docker compose config` was weighed as the merge authority, and not adopted.**
The obvious way to stop hand-writing compose's merge rules is to let compose do
it: `docker compose config --no-interpolate` over each discovered set. It does
run without a daemon — proved here with `DOCKER_HOST` pointed at a dead socket —
and it is what proved the default-file order below. It is not the right thing to
*depend* on, for three measured reasons. It is all-or-nothing per set: a service
whose `extends:` names a missing file makes it exit 1 with no output at all, so
every other service in that set goes unread, where this check reports the one it
could not read and judges the rest. It can fail *quietly*: `-f base -f bad.yml`
with an unknown YAML anchor printed `go-yaml load error …` and still exited 0, and
a merge authority that returns nothing on success is worse than none. And it
inlines `env_file` paths into the model it prints, which is a poor thing to hold
in a check whose whole output is a gate log. Against that, the rules it would
replace are small, and a check made of bash and awk runs wherever a gate does,
with no CLI version to pin (S5). So compose stays the *authority we test against*,
not a dependency: the default-file order below was read out of it, and every rule
here is a fixture in `scripts/gate-image-tags-test.sh`.

**Compose's default files are two searches, not one.** When a call names no file,
compose picks a base — the first of `compose.yaml`, `compose.yml`,
`docker-compose.yaml`, `docker-compose.yml` — and then, *independently*, an
override: the first of `compose.override.yaml`, `compose.override.yml`,
`docker-compose.override.yaml`, `docker-compose.override.yml`. The two searches do
not have to agree on an extension, so `compose.yaml` + `docker-compose.override.yml`
is a merged pair, which the check used to miss and read as the base alone. Read out
of `docker compose config --no-interpolate`, which names the file it picked in a
warning when several match (W9), not out of the documentation.

**A variable is read from above the call, not from the file's last line.** The
reader collected every assignment in a gate script and kept the last, so
`export COMPOSE_FILE=base` … call … `export COMPOSE_FILE=base:ci` … call judged the
*first* call on the second value — passing a root whose first call runs production's
own file. Assignments now carry their line, and a call reads only those above it. An
assignment inside a branch (`if … then F=x; fi`) may or may not have run, so it adds
a possible value rather than replacing one: where two values remain possible the call
is printed as unread rather than resolved to whichever the file mentions last. The
same line ordering is what lets a `COMPOSE_FILE` set in a sourced file be followed —
four levels deep, `$(dirname "$0")/lib.sh` and `${BASH_SOURCE[0]%/*}/lib.sh` resolved
against the sourcing script, any other path's leading variable dropped and the rest
resolved under the root — and what makes a bare call under a sourced file this check
*cannot* read unjudged instead of falling through to compose's default.

**A line naming compose that yields no call is printed, and does not fail.**
`eval "docker compose …"`, `sh -c '…'` and a wrapper built from a string read as
*no compose call at all*, which looks exactly like a gate that never calls compose.
Every such line — outside a comment, which the shell provably never runs — is now
printed as an unjudged call. It does not change the exit code, for two reasons. It
is the weakest thing here, because it may not be a call at all: an unread call names
files and will run, a mention may be a sentence in a help string. And it was
measured: across the nine gate scripts on this box every single unjudged mention is
help text — `printf '  docker compose up -d app\n'` and its kin — and nothing else.
A check that goes red on a project's own documentation gets switched off. The line
is named and stable, so a project that wants it fatal greps its gate for
`unjudged calls:`.

**A wrapper is judged where it is used.** `DC=(docker compose -f docker-compose.yml)`
and `dc() { docker compose -f "$FILE" "$@"; }` carry a file set and no subcommand.
Judging them where they are built is wrong both ways: a teardown wrapper reds a gate
that only tears down, and treating them as idle would lose the gate that really does
`"${DC[@]}" up -d`. The file set is remembered under the name and judged at each use,
with the subcommand read there; a wrapper never used, or used somewhere this reader
cannot follow, keeps the idle verdict and is printed as *not judged*.

**A call whose file set cannot be read fails the check.** The first cut printed such a
call and exited 0, on the reasoning that this reader should not red a gate over its
own blind spot. That is backwards for anything that names files and will run: a `-f`
pointing at a file that is not here, a variable with two possible values above the
call, a wrapper defined differently in two branches, a `source` that resolves to
nothing — each is a set that really is merged at run time and might carry
production's tag, reported under a green exit nobody reads (C9). They now end the run
with exit 1 and a line naming the call. Measured before the change: across every root
on this box with a compose file beside it, no gate produces one, so nothing turns red
on this alone. A mention is the one thing left that is printed and not failed, for the
reason above.

**A `-f` directory is this root unless only the environment sets it.** `-f "$X/x.yml"`
used to be matched on its basename, so a file in someone else's tree was judged as the
file of that name here — and the reverse, `-f infra/x.yml`, was refused. The rule is
now the origin of the directory, not its spelling: a directory the script itself
assigns is taken to be this tree and the basename stands; one whose value only the
environment supplies is unknown, and the call is unread. Both live shapes stay
judged — `-f "${COMPOSE_FILE}"` over `COMPOSE_FILE="${REPO_ROOT}/docker-compose.ci.yml"`,
and a bare `-f x.yml` — while `-f "$SHARED/docker-compose.yml"` is not read as the
`docker-compose.yml` beside this root. A directory written out in full must still be
this root.

The known limit is what "the script assigns it" does not check: the value is never
traced back to a literal. A directory a command substitution produces — `$(cd … && pwd)`,
`$(mktemp -d)`, `$(git rev-parse --show-toplevel)` — is *assumed* to be this tree, and an
assignment made only inside a branch is read as if that branch had run. A gate pointing
`-f` at a computed directory in another tree is therefore judged against the file of that
name here. The stricter rule — the basename stands only where the path expands to a
literal — was written and run over the live gates: it reds 23 correct calls across
`/var/www/fineprint` and `/var/www/kidsquest`, every one of them the ordinary
`COMPOSE_FILE="${REPO_ROOT}/docker-compose.ci.yml"` shape. False reds on working gates
cost more than a gap no gate on this box has, so the gap stays and is written down here.

**A wrapper is read the way a variable is.** The file set under a name was kept
last-write-wins, so an `if`/`else` that built `DC=(…)` two ways passed on whichever
branch came last in the file — the safe one, if the unsafe one came first. Definitions
now carry their line and whether they sit inside a branch, exactly as assignments do:
an unconditional one replaces what is possible, one inside a branch adds to it, and two
possible file sets are not a file set. The line that only *defines* a wrapper judged
further down says nothing of its own, so one run is reported once.

**The limit that stays.** A gate that passes `-p` or `COMPOSE_PROJECT_NAME` at run
time still builds implicit tags this check cannot name; that is the limit the
2026-09-25 entry above records, and reading the gate scripts does not lift it.

## A bundled front end audits without `--omit=dev`, rather than policing its imports (2026-09-30)

T1 now names a dependency-advisory step and says what it covers on a project whose
deploy ships a bundle built out of `node_modules`. Two wordings were available and
only one is in the standard; this is the other one and what it would have cost.

**What went wrong first.** A gate audited with `npm audit --omit=dev --audit-level=high`
and exited 0 while a package under a published **High** advisory was in the shipped
bundle: the entrypoint the bundler starts from imports it, and the package is listed
under `devDependencies`. `--omit=dev` asks the lockfile which section a package is in.
A bundler never asks: it follows imports from the entrypoints and ships what it finds.
The two answers agree for a server-rendered app and disagree for a bundled one, and it
is the disagreement that reaches production.

**The option taken (a): drop `--omit=dev` where a bundle is shipped.** One flag, in one
line of one script, and it cannot be got wrong by a later edit somewhere else. Its cost
is real and accepted: the audit then also judges packages that never leave the
developer's machine — the dev server, the test runner, the build tool itself — so an
advisory in one of those turns the gate red although nothing shipped. We take that
trade because the failure is loud, legible and cheap to answer (bump, or record an
exception), whereas the failure it replaces is silent and shipped. Severity does the
narrowing that `--omit=dev` was doing badly: the floor stays High.

**The option not taken (b): keep `--omit=dev`, require every package the bundle imports
to be a `dependency`.** It is the more precise statement — it audits exactly what ships
and nothing else — and it is the one we could not check. Nothing in the fleet
classifies a module graph against the two lockfile sections; it would need a new tool,
wired into every gate, that resolves the bundler's entrypoints and maps each resolved
package back to its section, and that tool would have to understand aliases,
conditional imports and the bundler's own injected runtime. It also starts from a debt
rather than a clean sheet: three of the nine surveyed front-end manifests list an HTTP
client under `devDependencies` today — so (b) would first need those three
reclassified, a dependency rewrite to keep a flag that (a) simply drops. If such a tool
is ever wired, (b) is the better rule and this entry is the argument for revisiting it.

**Why the rule does not simply say "no `--omit=dev`, everywhere".** On a project with no
bundle, `--omit=dev` is the right flag and says something true: what production installs
is what `--no-dev` installs. The scope clause in T1 is the whole content of the rule, so
it is stated as a property of the deploy ("ships a bundle built out of `node_modules`")
rather than as a list of project names, which would go stale the first time a project
adds or drops a front end.

**Moved out of T1 on 2026-10-04, unchanged in force.** The npm floor is High; `composer audit`
has no severity floor and fails on any advisory — stricter on purpose, so it is never narrowed with
`--ignore-severity`. Where the deploy ships a bundle built out of `node_modules`, the npm step
carries no `--omit=dev`: a bundler ships whatever the entrypoints import, and `devDependencies` is a
section of a lockfile, not a boundary the build honours. Proved as T5 asks: pin one devDependency
the bundle imports to a version with a published High advisory, run the gate, quote *the gate's
own* failure line, not npm's — a step can swallow npm's — then revert.

## By hand reads the ledger and overrides it out loud, and the refusal names routes that exist (2026-10-01)

**The rescue path used to be a blindfold.** `gated()` returned on `BY_HAND` before it touched the
ledger, so a tip whose `ci` row was red deployed and the log said only `GATED BY HAND: the ledger
was not read`. Nothing printed the row that was being overridden, and `DONE` recorded the deploy as
`gated by hand` — indistinguishable from a by-hand deploy of a tip every gate had passed. That
mattered most where by-hand is the documented route rather than the exception: a project with no
browser gate cannot satisfy `for kind in ci e2e` at all, so every one of its deploys took the
blindfold. `gated()` now reads the rows first and builds one verdict — `green`, `red` or `absent`
per kind, behind the commit it asked about and whether that commit was the head or the merge — then
by hand prints `GATE NOT GREEN <verdict>` and records `by hand over [<verdict>]`, which is the shape
health-tracker's `deploy.sh` already used over its `gate-row.sh`. What by hand still does **not** do
is refuse: it is the path out of a hole, so a missing ledger, an unresolved commit and a red row are
all printed and all deploy. The one case that is not an override is a by-hand deploy of a tip the
ledger does clear: that records `by hand over [GREEN <verdict>]`, so `DONE` carries a verdict either
way, and the flag is told it was not needed. Reading the ledger on a path that previously did not
touch it is why the per-kind lookup carries `|| v=unreadable` — every caller runs under `set -e`, and
a command substitution that dies there would have turned the rescue path into a silent exit. That is
why the by-hand cases in the suite run under `set -e` too, and why one of them shims `awk` to exit 2:
without the guard, the deploy never reaches the line after `gated`.

**The old refusal named a remedy that could not be followed.** `gate that $what, then deploy` is an
instruction to gate a commit that, by the time `gated()` runs, `resolve()` has already proved is
`origin/main` — and a gate that scans `origin/main..HEAD` refuses an empty range, so following the
sentence burned a gate run and wrote a *red* row for the tree the operator wanted cleared, one step
from hand-writing a row. The sentence now says what is missing (which kind, and what every row says)
and names three routes: gate a commit before it is merged; once it is in main, whatever route that
project's gate documents for it; or `--gated-by-hand`, which deploys and records the deploy as
ungated. It deliberately does not name any project's flag. A base override is the shape such a route
takes where one exists — one project's gate has it, others do not — and a library that claimed
`--base` would send operators of the rest looking for a flag their gate never had. "Where it has
one" is doing real work in that sentence, not hedging.

## Four lessons folded into existing rules rather than written as new ones (2026-10-01)

**Why no new rules.** Each of the four had an obvious shape as a rule of its own — "prove a guard
by deleting it", "a fenced block is a shell", "hooks always run", "count the words" — and all four
were rejected in that shape. A standard is read in full by every session that loads it, so its cost
is its length, and four rules that each restate the check of a rule already present is exactly the
second-copy duplication C1 and C2 warn about: the copies start to disagree, and a reader who finds
two rules about proving a test has to decide which one governs. Folding each into the rule whose
*check* it sharpens keeps one answer per question, and keeps the count at 38 so no project's drift
test changes shape — only its vendored bytes and its declared version.

**Why the hook clause is S1 and not S2, S6 or W6.** The three candidates were real. S2 is about a
guard's output and would have read naturally — but S2 governs what a guard may print *once it has
fired*, and a bypassed hook never fires, so the clause would have sat under a rule it cannot
violate. S6 ends with "that guard is never worked around", which is the same sentiment, but S6's
guard is the gate's refusal to run in a deployed checkout: a different mechanism, a different
failure, and widening S6 to mean every guard everywhere would have made it the rule nobody can
check. W6 is about *what* is staged, not *whether* the commit was inspected. S1 won because the
pre-commit hook is already named as S1's check: a commit made with `--no-verify` has not skipped a
convenience, it has left S1 itself unverified, and the rule and its check then describe one thing.
The clause also names the behaviour and not only the flags — "any other way of standing a commit up
without it" — because the flag list is open-ended (`HUSKY=0` today, the next tool's switch
tomorrow) and a list is a thing to be outside of. Two shapes are named anyway, against that
preference, because they are not flags on a commit line and so are not what a reader checking a
transcript for `--no-verify` would look for: a repo-local or global `core.hooksPath` aimed anywhere
but the fleet hooks directory, and a throwaway `GIT_CONFIG_GLOBAL` that drops it. Both are set once
and then every later commit in that clone is unguarded silently, with nothing in the command and
nothing in the diff to show it — which is why S1's checked-by now reads the hooksPath in effect and
not only the command.

**Why W4's count is a command and not a review item.** "≤150 words of plain language" was checked
by the reviewer reading the body, which is the kind of check that passes when the reader is the
author. The count is mechanical and cheap, so it belongs in the checked-by as the command, run
twice — before create and before ready, because the body is edited between those two points. It is
two commands and not one: before create there is no `<n>` to query, so the count reads the body file
the PR will be made from, and `gh pr view` is the source only for the second run.

**What the 150 counts, and why every pattern is anchored.** The number is prose — the four `## `
headings and the one closing pointer line are required by this same rule, so counting them would
charge an author for obeying it, and the attribution footer and session link add words nobody wrote.
The first form of this check cut the body with `sed '/Generated with/,$d'`, unanchored, and that is a
false pass rather than a loose one: the phrase is ordinary English, so a body that mentions it in
prose is truncated at that line and the count comes back as a passing handful — 19 on a probe whose
real prose was 130. Each pattern is therefore anchored at the start of the line it means: the footer
by `^🤖 Generated with \[Claude Code\]`, the headings by `^## `, the closing line by its whole text.
The alternative considered was a shared script in `scripts/`; it was not taken, because a pipe a
reviewer can paste needs no vendoring round across ten repos.

**Why T5's new half names `<(...)` explicitly.** The general sentence ("the red proof runs against
a saved file") is true but does not teach the trap, and the trap is subtle: a process substitution
behaves correctly for a single-case run, so the habit is formed where it works and then carried into
a suite where the second case reads an empty stream and reports a pass-count of zero. A zero that
looks exactly like the red being sought is worse than a crash, so the mechanism is named in the rule
rather than left to the reader to rediscover.

## The deploy removes the one merged pull request's worktrees and lanes, and never sweeps (2026-10-01)

**The cleanup runs after a deploy because that is the moment something knows which pull request
just shipped.** Nothing removed per-PR worktrees under `/var/www/<app>-worktrees/` or scratch lanes
under `/srv/worker-scratch/` at all: no deploy script mentioned worktrees, and `fleet-scratch-reap`
— which does the lane half properly, per repo and PR, read-only twin first — was scheduled by
nothing and deliberately refuses a worktree of a production checkout, printing the `git-as` line for
Ghie to run by hand. The disk measured 128G on 2026-09-29 and 135G of 150G two days later, and a
hand pass on 2026-10-01 removed 17 merged worktrees. A timer would have to re-derive what a deploy
has already proved one function earlier: `resolve()` has established that the merge commit *is*
`origin/main` before `deploy_cleanup` is reached, so the cleanup asks `gh` once more only for the
facts resolve does not carry — the base branch and the head branch name.

**One named pull request is not the bulk filter S7 is about.** S7's "in bulk" means more than one
object chosen by a filter rather than named, and the counter-example it gives is a filter that reads
as "unused". Nothing here reads as unused: the set is the intersection of one pull request's
`headRefName` with the repository's own `worktree list --porcelain`, which is positive selection by
name, and it is the same pull request number the deploy was invoked with. The lane half keeps S7's
command pair intact rather than reimplementing it — the reaper's read-only run prints
`candidates: N  set: <sha256>`, and the apply is handed back that hash with `--expect`, which the
reaper recomputes before deleting, so a set that changed between the two runs is refused by the tool
itself. Dropping `--expect` would turn a proven set into a fresh one; a mutant that drops it is red
in the suite.

**`git worktree remove` is never given `--force`, and nothing is removed with `rm`.** The remove is
the last guard behind the dirty check, not a formality: the only shape in which it fires is a tree
that went dirty *after* the check passed, and `--force` would turn exactly that race into lost work.
`rm` is worse than useless here — it leaves the parent repository's `worktrees` metadata pointing at
a directory that is gone. A remove that exits non-zero keeps the worktree and names `remove` as the
reason, like every other failed check, and the deploy is not failed by any of it.

**The root-owned check is the one that will keep most trees, and the fix is not here.** Of the 28
merged worktrees measured on 2026-10-01, 11 were kept, and every one of those 11 carried at least
one root-owned file — five of fineprint's seven rows among them, whose gate leaves a root-owned
`.env` behind. The cleanup cannot `chown` and must not, so those trees stay until the gate that wrote them
stops running as root; that is its own item, not this one. `rootfiles` is the most expensive check — it
walks the tree, and `find -print -quit` stops at the first hit — so only the `.env*` listing runs
after it.

**What a removed tree takes with it, and what each check actually matches.** Probed on a throwaway
fixture worktree holding an ignored `.env` and an ignored `node_modules/`: the dirty check's
`status --porcelain` printed `porcelain=[]`, and a plain `git worktree remove` then printed
`dotenv deleted with the worktree` and `node_modules deleted with the worktree` — so gitignored
files go with the tree, and they are the disk this change reclaims. An ignored `.env*` file at the
top of the tree or below it is the one exception: `cleanup_envfiles` keeps such a tree under
`envfiles`, because an app's `.env` holds secrets and configuration that nothing in the repository
can regenerate, and a few kilobytes of it is not reclaimable disk the way a `node_modules/` is. A
listing it could not read keeps the tree too. The probe was top-level only until card 263: `'.env*'`
without magic matches the top of the tree alone, so reflection's `api/.env` went with its tree. It
now adds `':(glob)**/.env*'`, which on git 2.43 printed `api/.env` and `deep/a/b/.env.local` as well
as the top-level `.env` (the plain `'**/.env*'` did not reach the top level; the `glob` magic does),
minus `':(glob,exclude)**/vendor/**'` and `':(glob,exclude)**/node_modules/**'`. Without those two,
the same probe printed `api/vendor/x/.envrc` and `node_modules/y/.env`: a vendored package's own env
file would keep every tree for ever, the failure the `--ignored` reasoning below rejects. The plain
`'.env*'` was added because the glob printed nothing for an ignored `.env.d/prod`. Neither lists a
file inside a `.env*` directory below the top (`api/.env.d/prod`), so a third term,
`':(glob)**/.env*/**'`, does (card 273); it lists `.env.d/prod` and `api/.env.d/prod`, so on a
fixture the probe printed the same four paths with or without the plain term, which is now
redundant. It stays because `check_repo` carries the same terms. One shape is still not matched by name. A nested
repository is not looked inside: an unignored one shows as `?? sub/`
and keeps the tree under `dirty`, and an ignored one is listed by the glob as `sub/` whatever it
holds, so it keeps the tree under `envfiles`. `fleet-scratch-reap`'s `check_repo` uses the same
five terms once its card-273 packet is installed. Root-owned ignored files are not
an exception to that: `cleanup_rootfiles` walks the whole tree with `find -uid`, ignored paths
included, so a tree carrying one is kept under `rootfiles` before any remove is attempted.
`--ignored` is deliberately not added to the dirty check — the same probe printed
`ignored-aware=[!! .env` / `!! node_modules/]`, and every project's tree carries a `node_modules`,
`vendor` or `public/build`, so an ignored-aware dirty check would keep every tree for ever.
`cleanup_mounts` matches a container's mount source against the tree and everything below it and
never against an ancestor, because a container mounting `/var/www/<app>-worktrees` says nothing
about one worktree inside it. The `/proc/[0-9]*` glob in `cleanup_procs` only enumerates process
directories so their `cwd` can be read: nothing it yields is ever a removal target, and a glob that
matched nothing is itself a keep rather than a clean bill of health. It reads `cwd` alone and not
each process's open descriptors, which is accepted: an `fd` walk is a readlink per descriptor for
every process on the box, while a process that holds a file open inside a removed tree but sits
somewhere else keeps reading that file by inode and loses nothing.

**It is wired as an `EXIT` trap because `finish` exits.** `finish()` prints `DONE` and `PAPERWORK`
and calls `exit 0`, so nothing written after a `finish` call ever runs; the trap is armed on the
line before each success-path `finish`, which includes the docs-only landing that five of the eight
projects finish early. Probed under the options the deploy scripts actually set: inside an `EXIT` handler
under `set -e`, a command that fails both cuts the handler short and makes the script exit 1, and
reading an unset name does the same. So `deploy_cleanup` captures every exit code (`rc=0;
out=$(…) || rc=$?`), reads every caller-set name as `${X-}`, and ends in `return 0` — a handler that
returned non-zero as its last act was measured turning a successful deploy into `rc=3`. Two projects
already trap `EXIT` on their success path (ghiecode closes its `APP_HOME`, kidsquest reports
root-owned files); a second `trap … EXIT` replaces the first, so in those two the existing handler
calls `deploy_cleanup` rather than being replaced by it.

**A success marker, not the trap, is what decides the cleanup runs.** An `EXIT` handler fires on
every exit, a refusal included, and the two handlers above call `deploy_cleanup` unconditionally
because they already do their own work on every path. So each project sets `DEPLOY_SUCCEEDED=1` on
the line immediately before every success-path `finish`, and `deploy_cleanup` reads it before it
reads anything else: unset, it says `did not run: the deploy did not reach finish.`, removes nothing
and leaves the refusal's own exit code alone. Deciding it inside the handler rather than at each
`trap` line is what makes an unconditional call safe, and it is one sentence to audit per project
instead of one conditional per handler. Sourcing `cleanup.sh` discards an inherited
`DEPLOY_SUCCEEDED` the way sourcing `ledger.sh` discards `GATE_SUITE_PASSED`: a marker exported by
whatever called the deploy script would otherwise buy the removals of a deploy that refused, so the
only assignment that counts is the one the deploy makes in its own shell.

**The library defaults none of the names it reads.** `PR`, `GIT`, `GH`, `ROOT`, `WT_GIT`, `REAP`,
`DOCKER`, `PROC_ROOT` and `CLEANUP_ROOT_UID` are assigned by each project's `deploy.sh`, in the style
the rest of the library already uses, and a `${REAP:-/usr/local/sbin/fleet-scratch-reap}` is
deliberately absent: a test that forgot its fake would then run the real reaper with `--apply`
against the real scratch root. A deploy that assigned nothing is told which name is missing and
removes nothing, and that is one check over one list rather than a seam check beside a separate
argument check — `PR` unset is the same sentence as `REAP` unset, because to this handler they are
the same kind of mistake.

**Every zero says which zero it is.** Lanes carry a `.fleet-scratch` label now:
`find /srv/worker-scratch -maxdepth 2 -name .fleet-scratch | wc -l` printed `8` on 2026-10-01, in
the spelling the fleet worker rules landed that day — `repo=gcotcheza/<name>` and `pr=<n>`, the
first of which is what `deploy_cleanup` passes as the reaper's first argument. So a candidate set
can be non-empty, and the two readings of `candidates: 0` are never printed as the same sentence:
no lane carries this pull request's label reads
`scratch reaped 0 kept 0 (no lane is labelled <repo> #<PR>)`, while a reaper `kept:` count above
zero means every lane carrying the label was kept on purpose and the summary says
`every labelled lane was kept (N)`. The same rule covers every half that
could not run: a pull request that is not merged, a base that is not `main`, a merge commit that is
not an ancestor of `origin/main`, an unreadable `worktree list` and an unreadable reaper run each put
their reason where their counts would have gone, instead of printing zeros. The run prints one
`CLEANUP` summary line; the per-worktree keep lines go to the deploy log, and the only extra lines on
stdout are the loud ones the reaper's exit 2 and exit 4 are worth.

**`scripts/lib/deploy/VERSION` does not move in this change.** The vendoring header on `cleanup.sh`
carries the same date as the other four files, but `LIB_FILES` in `scripts/fleet-versions.sh` is
untouched, so no project is reported `DIVERGED` for a file it does not vendor yet. The version bump
and the entry in `LIB_FILES` belong to the re-vendor round, where they land together with the eight
`deploy.sh` edits that arm the trap — one change, one report, rather than a week of red rows for
work nobody has done yet.

## VERSION and ENGINEERING-STANDARDS.md move together, and the gate says so (2026-10-02)

**The pair was a habit, and the habit had already been broken once.** The advisor's ruling on
backlog 228 is the rule in one sentence: `VERSION` is bumped exactly when the standards text
changes. Read against `main` the ruling holds in one direction and leaks in the other — all seven
first-parent commits that touched `VERSION` also touched the text, but eight touched the text and
one of those, the merge of PR #10 on 2026-09-19, carried no bump. A version that is sometimes the
version of the text is worse than no version at all, because a reader has no way to tell which
kind they are holding. `scripts/version-text-pair.sh` is that one sentence as a gate step, and it
fails naming the file that moved alone: "the pair is broken" would send the reader off to diff two
files to learn which one it was.

**It judges the tree, not the last commit.** The comparison is `git diff` against
`git merge-base HEAD origin/main` — what this branch does to `main`. `HEAD~1` would be wrong: a
three-commit branch that bumps the version first and edits the text last is correct, and a
per-commit check calls it wrong twice. A committed-only diff would be wrong too, because the gate
runs against a working tree and a forgotten `VERSION` edit should fail before the commit rather
than after it. An empty diff — `main` itself, or a branch carrying nothing — passes: neither file
moved, so the rule has nothing to say.

**A missing `origin/main` fails rather than skips.** A clone that has never fetched has no base to
judge against, and the tempting behaviour is to return 0 and let the gate go green. That is exactly
C9's silently swallowed error: it would turn every offline or shallow clone into a green gate for a
rule nobody checked. The script exits 1 and names the ref it could not find.

**The check and its own test are one step, not two.** The step enforces the pair on this
repository, then proves the enforcer still works against fixtures. Split, they would occupy two
slots that nothing distinguishes — the check alone is 0.01s and its fixtures 0.63s, in the
same run as the table below — and a reader scanning the gate's output for "was the pair checked" would have to
find both.

**The step order, re-measured.** Each step body was timed alone, three repetitions, best of three,
the way the 2026-09-19 entry describes, in two separate runs on 2026-10-02 against the merged tree
that also carries the after-deploy cleanup's cases:

| step | check | run 1 | run 2 |
|---|---|---|---|
| 1 | `bash -n` (with the guard-diff lint from 2026-10-04: 0.29 and 0.29, see that entry) | 0.04 | 0.04 |
| 2 | `version-text-pair.sh` and its test | 0.66 | 0.59 |
| 3 | `fleet-versions-test.sh` | 0.63 | 0.71 |
| 4 | `fleet-budget-test.sh` | 1.24 | 1.26 |
| 5 | `queue-start-test.sh` | 2.01 | 2.05 |
| 6 | shellcheck | 2.80 | 2.80 |
| 7 | `gate-image-tags-test.sh` | 3.39 | 3.10 |
| 8 | `scripts/lib/deploy/test.sh` | 11.39 | 12.70 |

They will rot again. Three things in them carry meaning. The new step and `fleet-versions-test.sh`
swap places between the runs, so nothing should be read into their order. Shellcheck was dearer
than `queue-start-test.sh` in both runs, by 0.79s and 0.75s, so the two swap: shellcheck is now
step 6. `gate-image-tags-test.sh` is not noise: it was step 3 at 0.32s when its fixtures were new
and it is above 3s now, dearer than all four steps that used to run after it, so it moves to 7.

## A gate that never got a slot records nothing, and says NOT RUN (2026-10-02)

`/usr/local/sbin/heavy-work` exits 75 (`EX_TEMPFAIL`, log line `giveup`) when it has waited its
hour for a slot, which means the work never started. On 2026-10-01 a project gate turned that 75
into `=== GATE FAILED (step 10: api unit suite) ===` and `gate_ledger_record` wrote a row with
rc 1 for a suite that never ran. The ledger then holds that commit red, and only a green re-run
undoes it: one give-up cost two gates.

An rc that means "never ran" is not a verdict, so neither half may read it as one.

**`gate_ledger_record` writes no row for rc 75** and prints
`gate-ledger: heavy-work gave up (rc=75), so the <kind> run is NOT recorded — it never ran` on
stderr, beside the refusals for a gate that never armed and a HEAD that moved mid-run. The row
stays absent, which `gated` already reads as absent: the tip is ungated and still needs a run,
which is a different claim from a red it never earned.

**The fleet convention for a project's step runner**, which this library cannot enforce because
it never sees a step: a step that exits 75 ends the gate at once, printing
`=== GATE NOT RUN (step N: name — heavy-work gave up) ===` and exiting 75 — never `GATE FAILED`,
and never carrying on to the next step. The 75 leaves the gate unchanged, so whoever queued the
run can re-run it when the box is quieter, and nobody goes looking for a failure that does not
exist. `ledger.sh`'s header carries the two-line pointer to this entry.

**The option not taken:** recording rc 75 as a third row state (`notrun`). Every reader of the
ledger — `gated`, `scripts/fleet-versions.sh`, each project's own gate row reader — would have to
learn a state that says exactly what an absent row already says, and a reader that did not learn
it would read `notrun` as not-green and refuse the deploy, which is the red we are removing.

## W3 lets a session merge a dependabot pull request, and nothing else (2026-10-02)

**Ghie's rule, 2026-10-02.** A session may merge a pull request once the project's own gate is green
on its head commit, for every ledger kind the project gates, and deploy it by that project's
runbook — but only when every commit on the head is authored by `dependabot[bot]`. Every other pull
request still waits for Ghie, and W2's draft-and-review step carries the same exception.

**Keyed on the commits, not on who opened the PR.** An opener is one field; anyone can push a commit
of their own onto a dependabot branch, and that commit would then ride a merge nobody reviewed. So
the check is `gh pr view <n> --json commits -q '.commits[].authors[].login'`, which must print
`dependabot[bot]` and nothing else, run against the head being merged.

**The record is a PR comment before the merge.** It quotes that command's output and the green
ledger row for each kind on the head sha, so the merge list shows what the session relied on.

**The gate is the only secrets layer these commits get.** Dependabot commits on GitHub, so the fleet
pre-commit hook never sees them; the gate's secrets step is their whole S1 check.

**The permission layer still decides.** `autoMode.hard_deny` in the session settings blocks merging
"by ANY means". Until Ghie amends that sentence the rule is written and the merge is still refused,
and a refusal is never routed around.

**The option not taken:** letting any green pull request merge itself. The adversarial review in
W2 is what a gate cannot do, and every other author has a builder whose diff needs a second reader.

## The deploy library's fixtures commit through the fleet hook, from one template per kind (2026-10-03)

**No fixture skips the hook (S1, backlog 265; advisor ruling, cards 277/274).** `test.sh` used to
build every case's repository with `-c core.hooksPath=/dev/null` and `--no-verify`. Both are gone,
with no environment seam, test mode or carve-out in the hook: fixture content is plain text the
real hook passes.

**What the self-scan covers, and nothing more.** A check at the top of the suite reads its own text,
with `\`-continued lines joined, and fails on: `core.hooksPath` in any letter case (git config
keys ignore case); `--no-verify` and every prefix of it down to `--no-v`; `HUSKY=0`; any
`GIT_CONFIG_*` name (`GLOBAL`, `SYSTEM`, `NOSYSTEM`, `PARAMETERS`, `COUNT`, ...); any `HOME=`
assignment, exported, inline or prefixed; `XDG_CONFIG_HOME=`; the plumbing that stands a commit up
without a hook (`commit-tree`, `fast-import`, `hash-object` with `-w`); and a short `-n` flag
cluster after `commit` or `merge` on the same logical line. It is a text scan, not a parser: a
bypass built at runtime (a flag in a variable, a `-c` key assembled from pieces, an alias) is not
seen, and review stays the check for those. Two false positives are known and fail loudly rather
than pass quietly: merge's own `-n` (no-stat) and a dash-n inside a `-m` message. Rephrase the
line; never widen the scan's exemptions.
An unreadable suite file, or either grep exiting above 1 (a pattern grep cannot compile), fails the
scan: grep's "no match" and "could not run" must never both read as clean.
A `\`-ended last line is flushed at end of file and scanned like the rest (card 547): bash still
runs it, so the join must not drop it.

**Built once per kind, then copied.** Committing through the hook per case meant 245 calls to the
personal-data checker per run and took the suite from 14 s to 145 s. The checker caps every caller
but root at 30 calls a minute, and ghiecode's gate runs this suite as its tree's owner, so a
re-vendored copy would have been refused by the cap. `fixture_template` builds the plain and
`trees-differ` repositories once, the `side` commit included under `refs/fixture/side`, and each
case copies one: 8 checker calls per run, 15 s.

**The option not taken:** `git commit-tree` for the fixture commits. It needs no flag, and it also
never runs a hook, so it is the same bypass under another name.

## A dirty tree gets no ledger row, and the lib suite proves the hook ran and runs only as root (2026-10-03)

**`<sha>-dirty` rows were noise that looked like evidence.** No deploy could resolve one, but
the mistake ledger mined 24 of them as red runs against commits nobody had gated (backlog
268). `gate_ledger_sha` now refuses a dirty tree — `dirty tree: no ledger row — commit, then
gate the tip`, exit 2 — and `gate_ledger_record` prints that and returns 0 without writing,
like every other refusal it makes: it runs from EXIT traps, and under `set -e` (fineprint,
memento, orbit, kidsquest, ghiecode) a non-zero return there replaces the gate's own exit code
and skips its teardown. The capture is `|| shrc=$?` for the same reason. `gated()` keeps
ignoring old `-dirty` rows, and its fixture stays to prove it.

**The suite proves the hook ran, and refuses to run unless root.** The entry below moved the
fixtures through the hook; this one adds the evidence (backlog 264b). A clean fixture commit must
add a `caller=root … result=clean` line to `/var/log/fleet-secrets-check.log`, the whole run must
add more, and a planted random `ghp_` token must be refused without being printed. Per the
advisor's 2026-10-03 ruling (root counted, not capped, by secrets-cap-175; app users stay capped;
no shim, no redirected counter) the suite refuses to start unless it is root — `lib test.sh
commits through the fleet hook: run it as root (advisor ruling 2026-10-03)` — never skips and
never goes hooks-off. Its test probe exits 3, never 0, so a leaked `LIB_TEST_ROOT_PROBE` cannot
pass a gate. This supersedes the entry below's owner-run allowance: scribly and reflection (via
`as_owner`), ghiecode and ghie-writes (whole gate under `runuser`) move the lib-suite step to
root at re-vendor.

## S1 lets a test harness drive git through a candidate guard, in a repository it made (2026-10-03)

**Ghie's approval, 2026-10-03 (advisor + personal-vps).** A merge or `am` hook can only be proved
by running git through it: `pre-merge-commit` fires on `git merge`, `pre-applypatch` on `git am`,
and nothing short of a real merge or `am` invokes either. Without this exception the only way to
see such a hook run is to install it live, untested, as the guard every commit on the box passes
through. The first use is fleet packet 284+285 (orbit), the `pre-merge-commit` and
`pre-applypatch` dispatchers.

**Allowed only when all seven hold:**
- (a) the repository is one the test created itself in a scratch directory, and a trap deletes it
  on every exit the shell can trap; the scratch root is reaped otherwise;
- (b) `core.hooksPath` points only at candidate copies of the fleet guard: a hook-ON path, a
  directory that contains the guard — never `/dev/null` and never an empty directory;
- (c) the repository holds fixture content only and has no push remote;
- (d) the packet's own `DECISIONS` names this exception;
- (e) the setting is written with `git config --local` inside that repository: never `--global`
  or `--system`, never a `GIT_CONFIG_GLOBAL`/`GIT_CONFIG_SYSTEM` redirection, and never
  `-c core.hooksPath=` at all — a command-line `-c` is not repo-local config, and S1 bans it;
- (f) the candidate directory is sha-checked against the packet's `SHA256SUMS` before use, and the
  harness asserts it is hook-ON;
- (g) the harness's last step proves byte-unchanged, by plain text reads (`cat`, `sha256sum`,
  `grep`) and never a `git config` read as root: every real tree's `/var/www/*/.git/config` and
  any per-worktree `config.worktree`, the global `/root/.gitconfig` and the system
  `/etc/gitconfig`, and the fleet hooks directory.

**Everything else stays as it was.** Anything that points hooks away from a guard is an absolute
finding, in a fixture or anywhere else, except a T5 mutant run that meets every condition in the
next paragraph. Every other repo-local `core.hooksPath` is a finding exactly as before, whatever
the diff held; a harness that misses any one condition is not under this exception at all.

**Deliberately broken copies, for T5 (Ghie's approval, 2026-10-03, advisor + personal-vps).** T5
asks for a guard's test to go red with the guard line deleted, so a harness may run a saved mutant
of a hook or of itself only when (a)–(g) hold, with (b) and (f) relaxed for that one file: the
hooks directory may also hold the single mutant `HARNESS_MUTANT` names, sha-checked like every
other entry, and (f)'s hook-ON assert still runs against everything else in it. The rest of
(a)–(g) holds unchanged, and so do:
- (1) mutant mode is switched on by name (`HARNESS_MODE=t5` and `HARNESS_MUTANT=<file>`); without
  it the harness admits only `githooks/` entries of its `SHA256SUMS`, by sha;
- (2) every mutant is listed in the packet's `SHA256SUMS` under a path outside `githooks/`, so
  normal mode can never admit one;
- (3) the real fleet pre-commit, byte-equal to the one in the fleet hooks directory, stays in the
  directory `core.hooksPath` names, so setup commits still pass it;
- (4) the harness makes the repository itself with `mktemp -d` under its own lane, writes a marker
  file into it, and refuses mutant mode unless the repository's top level is that marked
  directory — never under `/var/www`, never a registered worktree, never a path passed in;
- (5) before any mutant runs, it asserts that no remote has a reachable push URL;
- (6) the unmodified harness checks (1)–(5) itself before it starts any mutant, including a mutant
  of the harness, and the mutant runs only as its child.

This applies only inside a T5 harness that meets (1)–(6) as well as (a)–(g). It is no precedent for
any other `core.hooksPath` use: every use that falls under neither this nor the (a)–(g) exception
stays an S1 finding.

**The option not taken:** installing the candidate hook live and watching the next real merge.
That tests the guard on production work, and a broken dispatcher would either refuse every merge
on the box or, worse, pass them all in silence.

## The fleet check discovers its projects, and `docs/STANDARDS.md` is what joins one (2026-10-03)

*Superseded 2026-10-14 in what joins a project: see "The fleet check finds a project by its deploy lib" below.*

The list of ten project names lived in the script, so joining the fleet meant two edits in two
repositories and a pull request nobody thinks of: vendor the standard, then come back here and
add the name. The check now takes its projects from `$ROOT/*/docs/STANDARDS.md` — the very file
the rest of the script measures — so vendoring the file is joining the check, and there is no
second place to forget. The names dropped out of the script; the rows did not change on the day
of the change, only their order, which is now the root's own rather than the order someone typed
them in — pinned to C collation inside the discovery loop, so the report does not reorder itself
when it is run from a session with a different locale than cron's.

`STANDARDS_PROJECTS` still overrides, and still refuses to be empty: set-but-empty is a caller
whose list did not come out, and falling back to discovery there would answer a question nobody
asked. A root where nothing is vendored is the same refusal (exit 2), never a clean fleet of
zero. What keeps an override entry a name and not a pattern is `read -r -a`, which splits on
whitespace and never pathname-expands; `set -f` is defence in depth for the rest of the script,
not the mechanism, and the case-18 test goes red against a rewrite that word-splits an unquoted
expansion instead — deleting `set -f` alone leaves it green. The one glob this script wants is
expanded inside `discover_project_names_c_ordered`, which lifts `set -f` for that loop alone and
orders its names with `LC_ALL=C sort -u`.

`*-staging` and `*-worktrees` are excluded on **both** sides — discovery and the UNLISTED row —
through one helper, `is_fleet_project_name`, because two copies of that pattern are two things to
keep in step and the first version of this change already had them disagree. A deployed staging
checkout mirrors the files of the project it deploys (this box ran two when the change was first
written, and none on the day it merged): once it pulls a vendored `docs/STANDARDS.md`, it would
join the fleet as a project of its own without the exclusion and report STALE on its deploying
project's schedule — a watchdog failure for a directory nobody ever adopted.

Discovery cannot report a project as un-adopted, because an un-adopted directory is no longer a
project, and something *is* lost with that. A project whose directory disappears — renamed,
moved, un-deployed — used to be a MISSING row and exit 1, because its name was written into the
script; it is now invisible, and a fleet of nine reads exactly as clean as a fleet of ten. The
UNLISTED row catches only the narrower case where the directory is still there with a `.git` in
it. We take that trade rather than keep a floor list of names that must exist, because that list
is the hard-coding this change removes and it would have to be maintained by the same forgotten
pull request. Whether a project still exists is the box's inventory to answer, not this script's.

Two consequences for the watchdog, named here rather than changed. Its MISSING-row rollout timer
(`/usr/local/sbin/vps-health-check.sh`, the `standards.armed` / `unarmed-since` arming) is no
longer reachable from the default path: discovery emits no MISSING row, so
only an explicit `STANDARDS_PROJECTS` list can arm it. And a project directory the running user
cannot traverse is now invisible instead of MISSING — the glob cannot expand into it, and the
UNLISTED row's `.git` test fails on the same permission — so a non-root run reports a smaller
fleet, quietly, where it used to report a row.

## Root's deploy record is written by `finish`, by path, after a landed check (2026-10-03)

The deploy log is opened once with `exec >>"$LOG" 2>&1`, so every step after it — app-uid git,
composer, npm, artisan — writes into the file the live tripwire used to trust (backlog 280). The
record is a separate file that nothing holds open: one `printf >>` per row, a single `O_APPEND`
write, so no lock is needed even for projects that take none. It is refused unless it is a 600
file in a 700 directory owned by the uid running the deploy; `stat -c` does not follow a link, so
the mode check alone also turns a symlink away; the explicit `-L` tests are kept from ghie-writes.

**The sha comes from GitHub, and must have landed.** A sha from `$GIT rev-parse` is an app-uid
answer about a tree the app uid owns. `finish` takes only the `MERGE_SHA` resolve read, and only
when main, read by git as the app user through `git-as` (card 363; it was read as files by root
before), is checked out at it — so a HEAD moved under the deploy shows as a refusal, not a recorded row.

**A short sha is refused, not tolerated — option (a): the advisor's ruling, 2026-10-03 16:28Z (message
to the orbit moderator).** A "DONE, but no record" fallback would let
a project re-vendor and keep forgeable logs without anyone noticing; the refusal names the
re-vendor. A refusing `finish` exits 1 after `DEPLOY_SUCCEEDED=1` was set, so `deploy_cleanup`
still runs on its own checks; the REFUSED line and the exit code are what say no record was written.

**The default path is the live one, so only a live tree may use it.** Each project's `deploy-test.sh`
runs on the host as root; with `DEPLOY_RECORD_ROOT` unset, a fake `ROOT` outside `/var/www/` is refused
rather than allowed to append to `/var/lib/fleet/deploy-on-merge`. The record's name is held to the
tripwire's own pattern, so a `ROOT` of `/` or `…/.` cannot name a file the tripwire never reads.

## Root runs a deploy only from fleet-deploy's export of root's own mirror (2026-10-03)

**The attack route.** Every runbook ran `cd /var/www/<app> && scripts/deploy.sh` as root, and that
file and the vendored lib are owned by the app user. Anything that runs as the app user — a web
exploit, a composer or npm script — could edit them and be root at the next deploy, forging rows in
root's deploy record on the way (backlog 317). A deploy script root runs must be one the app user
cannot write, and the sha it was taken at must come from GitHub, not from the app's `.git`.

**The route that closes it.** `/usr/local/sbin/fleet-deploy <app> <PR#>` (a fleet install packet, not
this repo) asks root's `gh` for the merge commit, fetches `main` into `/var/lib/fleet/deploy-src/<app>.git`
(root 700), refuses unless the merge is in `main`, exports every blob under `scripts/` at that commit
into a root 700 run directory, and runs `deploy.sh` from there with `FLEET_DEPLOY_REPO` and
`FLEET_DEPLOY_MERGE_SHA` set and nothing else from the caller's environment.

**What the lib does about it.** `summary.sh`, the first file every `deploy.sh` sources, refuses when
the running `deploy.sh` or `summary.sh` itself, or any directory above either up to `/`, is a
symlink, not root's, or writable by group or others — and, once `deploy_log_open` knows `ROOT`, when
`deploy.sh` sits at or inside it. The check is not an option: there is no variable that turns it off,
because a switch the deploy reads from its environment is a switch the next operator flips for
convenience. It is not a boundary: it lives in code the app user can write, so an app user who edits
`deploy.sh` deletes it, and a `bash -s` fed from a root directory passes it. It catches the old habit of
running the tree's copy; the boundary is `fleet-deploy` and the runbooks that call it. `stat -L` is used so the explicit `-L` test is the one that refuses a link; without it
a link's own mode 777 refuses it too, and the `-L` line could be deleted with nothing going red.
`resolve` takes `REPO` from `FLEET_DEPLOY_REPO` only. The origin URL lives in the app-owned
`.git/config`, so `gh_repo` and the `DEPLOY_GH_REPO` override are gone; with the variable unset the
deploy refuses and names `fleet-deploy`. When `FLEET_DEPLOY_MERGE_SHA` is set, gh's merge commit
must equal it, so the export and the deploy cannot be about two different commits.

**What the walk does not refuse, and why that is enough.** A root-owned copy outside the app tree, in
a scratch lane or root's own clone, passes the walk: the app user cannot write it. It still refuses in
`resolve` unless someone sets `FLEET_DEPLOY_REPO` by hand, which is root's own act, not the app
user's. The walk reads `BASH_SOURCE`, so `deploy.sh` is started by absolute path, as `fleet-deploy`
and `fleet-deploy-on-merge` do; a relative one resolves against `ROOT` after the `cd` and refuses in
`deploy_log_open`, never passes.

**Rejected.** Hashing the lib before sourcing it: the expected hash would have to live somewhere the
app user cannot write, which is this design again. A per-app copy of `deploy.sh` installed by hand:
it drifts from what each repository merges. A refusal by path (`/var/www/*`): it misses a copy in any
other app-writable place, where an ownership walk does not.

**The suite.** Every driver runs from a work directory fixed under `/srv/worker-scratch` (root 755,
exec-capable), never from `TMPDIR`: `/tmp` is writable by everyone, so the guard refuses it, `/run` is
mounted `noexec` (the fakes are executables), and ghiecode's and scribly's gates refuse any name the
suite reads with a default that is exported, so the suite reads no `TMPDIR` at all.
The guard cases make their copies for real — app-owned with `chown nobody`, group-writable, a symlink,
inside `ROOT` — and the old command, the tree's own copy run by root, is one of them.

## Root's compose reads only files root alone wrote (2026-10-04)

**The attack route.** After backlog 317 root runs only scripts exported from its own mirror, but those
scripts still ran root's `docker compose` with its working directory in `/var/www/<app>`, reading the
app-owned `docker-compose*.yml`, `.env` (untracked, so the clean-tree check never sees it; compose
honours `COMPOSE_FILE` and interpolation from it) and the build context. Nothing re-checked a tracked
compose file after the fast-forward. Either route lets the app user add a host bind and be root at the
next deploy (backlog 320).

**The route that closes it.** `fleet-deploy` (fleet install packet 320) also exports, at the merge
commit, every tracked top-level `docker-compose*.yml`/`compose*.yml` into `<run>/compose/` and every
tracked `docker/**`, `Dockerfile*` and `.dockerignore` into `<run>/buildcheck/`, judged blob by blob as
`scripts/` is, and refuses a compose file with a top-level `include:` or an `extends:` with `file:`
(both would read app-tree files back in). Root's interpolation variables live in
`/etc/fleet/app-env/<app>.env` (root 600, seeded once from today's `.env` by that packet, key names
only in its preview). `compose.sh` builds the one argv from those and finds `<run>` from its own
location, so no new variable can point it elsewhere; with `--env-file` given, compose never loads the
project directory's `.env` (measured with compose 5.5.1). No app's deploy compose file uses `env_file:`,
so the allow-list below refuses it; its path rule stays as a second line.

**The policy is a tripwire, not the boundary.** Main is the boundary: a merged PR is reviewed. The jq
check catches one that slipped in a host escape. It reads `--profile '*'`, because `config` hides a
service whose profile is not active, and `--no-env-resolution`, so no `.env` value is ever in its input. Paths are judged by `realpath -m`, so a symlink inside `ROOT` that points out is
outside at check time only (see the known gap below). Fix round 2 added `device_cgroup_rules`, a
`container:` `network_mode`/`pid`/`ipc` or `volumes_from`, a `provider:` service, build `privileged`/
`entitlements`/`network: host`, an external volume, a `host` network and an external network not on
`FLEET_COMPOSE_SHARED_NETWORKS`; `compose watch` is refused.
Two exceptions are the moderator's rulings (backlog 320 fix round): `security_opt` may hold only
`no-new-privileges`, which only hardens; and a bind source outside `ROOT` passes only when it equals a
path in root's `/etc/fleet/app-binds/<app>`, never a prefix and never a host path the box needs kept
(`/etc`, `/usr`, `/var/lib/docker`, …). The list is root's file, so a merged PR cannot widen it.

**Deviation from the design: the build context is checked against root's mirror, not with `git status`
as the app user.** The app user controls its own `.git` (index, config, hooks), so its `git status` is
the app user's answer. Instead every tracked build-context file is compared with `cmp` to the blob
`fleet-deploy` exported, `find -P` lists nothing untracked under `docker/`, each build context's
Dockerfile (and a `.dockerignore` beside it or at the context root, when one exists) is tracked, and
the Dockerfile lies inside its context. What remains: a race between the check and compose reading the files, since the tree stays
app-writable; a full fix builds from a root-owned copy of the context, left as follow-up work. Context
files outside `docker/`, the Dockerfile and `.dockerignore` (scribly's and reflection's `api/` source)
are not compared: they run inside the build container, never on the host.

**Known gap: check to daemon start.** The policy runs at init and again in `deploy_compose_exec` right
before every `build`/`up`/`run`/`create`, so a bind source swapped to an outward symlink after init is
refused (case `policy swap`). After that last check the tree is still app-writable, and the review of
fix round 1 proved both routes open in that window: dockerd follows a symlinked bind source to its
target, and compose inlines a symlinked `env_file`'s content (now refused outright, so only the bind route
is left). Closing it needs binds root alone can write; the moderator files that structural fix as its own card.

**Last round: allow-lists, so an unknown key is refused (Ghie via advisor, 2026-10-04).** Deny-lists
missed a key each round, so the policy now refuses any key not on a list, each list being exactly what
the seven apps' deploy compose files use today (normalised `config --format json`, every profile):
- top level (4): `name`, `networks`, `services`, `volumes`; plus any `x-` key, the one extra: compose ignores extension fields.
- service (21): `build`, `cap_drop`, `command`, `depends_on`, `entrypoint`, `environment`, `healthcheck`, `image`, `mem_limit`, `memswap_limit`, `networks`, `ports`, `profiles`, `read_only`, `restart`, `security_opt`, `stop_grace_period`, `tmpfs`, `user`, `volumes`, `working_dir`.
- `build` (3): `args`, `context`, `dockerfile`.
  `provenance` is now allowed too, only when false; decision: compose-build-provenance.
- a service's volume entry (6): `bind`, `read_only`, `source`, `target`, `type`, `volume`; `type` (2): `bind`, `volume`.
- top-level volume (2): `driver`, `name`; top-level network (4): `driver`, `external`, `ipam`, `name`.

A key off a list is refused as "compose <service> sets <key>, which is not on root's compose list". Every
earlier rule stays and still judges a listed key by value (`security_opt`, binds, build context, a
`host` network); those lines come first, so a key both refuse is named by its own rule, and each rule's
mutant stays red. Value pins on listed keys, from the apps' values (a driver plugin is never trusted to be absent):
- a top-level volume's `driver`, when set, is `local`.
- a top-level network's `driver`, when set, is `bridge` (the only one the apps set).
- a top-level network's `ipam` is empty (compose writes `{}`; no app sets one): its `driver` or `config` subnet could claim the host's.

Other sub-keys below these levels (`bind.propagation`, `healthcheck`, `ports`) are not listed: they reach
no host path. Cost check: newly refuses 0 of 7 real app deploys (policy-apps.sh on
86fb073, 2026-10-04 13:23Z); on this round's candidate, 0 of 7 (same replay over the policy committed here, 2026-10-04 13:38Z).

**The keys earlier rounds left unjudged, now refused by absence** (no app uses any of them):
`build.network` (so `container:` too), `cgroup_parent`, `runtime`, `sysctls` and `group_add`; also
`env_file`, and `volumes_from` and `network_mode` in every form. None remains allowed.

**Rejected (card 320).** Hashing compose files against a list: the list needs a root-owned source, which
is this design again. Running compose as the app user: membership of the docker group is root.
A per-app allow-list in the mirror as the boundary: main already is, and a list there is one more file
the same PR can change.

**Red proofs run unprivileged (fleet rule 26).** The compose mutants run `compose-test.sh` as `nobody`.
`DEPLOY_ROOT_UID` is the uid the env and bind-list files must belong to; it exists for that run alone.
A deploy never sets it (fleet-deploy's `env -i` passes none, and a `deploy.sh` that set it is main's
code). `summary.sh`'s self-location walk keeps uid 0 with no switch, so `compose-test.sh` defines its
own `say`/`refuse` instead of sourcing it. Two cases still run only as root, against fakes: an env
file another user owns, and a `.env` read through a real `sudo -u nobody`. The failed-sudo case uses
a stub `sudo`, so it runs as `nobody`.

**The project and its resource names are pinned (2026-10-04, card 320's last round).** The project is
the app root names: the repository part of `FLEET_DEPLOY_REPO`, which fleet-deploy sets and which must
equal `basename ROOT` (never the `run.*` export directory the compose files sit in). The lib passes
`-p <app>`, so a file's own `name:` cannot choose, and the policy refuses a normalised `.name` other than
the app. Every non-external top-level volume and network must be named `<app>_…`, so one app's compose
file cannot open another's `memento_pgdata`. An external network passes only by exact name from
`FLEET_COMPOSE_SHARED_NETWORKS` (`whisper-net`: scribly and reflection share one whisper stack by design);
`host` stays refused and an external volume stays refused. Cost: newly refuses 0 of 7 real app deploys
(policy-apps.sh on the final candidate, 2026-10-04). The policy, including FLEET_COMPOSE_SHARED_NETWORKS,
ships in the merged tree and is protected by merge review like the compose file it judges; fleet-deploy
does not pin its content yet; card 335 (deploy lib pinned by sha from root's ES mirror) closes that.
The env files root reads are written by `fleet-app-env-seed`, installed by packet 320 as a maintained
tool; the missing-env refusal names it.

## Step 1 runs the box's guard-diff lint on the host, folded into step 1 (2026-10-04)

**On the host, not in a container.** `/usr/local/sbin/fleet-lint-guard-diff` is the box's own
installed guard, not a project dependency with a version a production image could disagree with,
so there is no image to run it in; Orbit's `scripts/guard-lint.sh` runs it the same way. A missing
or non-executable binary fails the step, because a skipped lint is a silent pass (C9).

**A canary keeps its green honest.** After `scripts/`, the step lints a one-line file holding a
bare diff call and fails unless the lint exits 1 naming `--no-ext-diff`: a lint that passes
everything would otherwise turn the step green on nothing. The pattern is `guard-lint.sh`'s.

**Re-measured.** Step 1 with the lint and the canary, `scripts/check.sh --only 1` timed whole,
best of three, two runs on 2026-10-04: 0.29s and 0.29s (it was 0.04s as `bash -n` alone). That is
still under step 2's 0.59 to 0.66s, so the order stands.

**Inside step 1, not a step of its own.** A new step 2 would renumber every step after it, and
PR #38 renumbers the same list to add its own step; two renumberings of one list are a conflict
for no gain. Both halves of step 1 are static reads of the scripts, so they share a slot.

## The deploy owes ledger rows by test scope, from an allowlist the project declares (2026-10-04)

**Ghie's rule.** Browser tests only when a change touches what a browser sees; docs-only changes
need no test run. For a deploy that became: a docs-only diff owes no row, a non-UI diff owes one
green `ci` row on the gated commit, anything else owes `ci` and `e2e` as before. Without it, every
scripts-only deploy needed `--gated-by-hand`, which records a reviewed, gated change as ungated.

**An allowlist, and the library ships none.** A path is docs or non-UI only when the project's
`.fleet/test-scope` names it; everything else is UI. A denylist ("these paths are UI") fails open on
every directory nobody thought of, and the first new top-level directory would have skipped the
browser. The library carries no default list for the same reason: what is served differs per app
(one serves `docs/`, another renders Markdown mail from `resources/`), so only the app can say.
Dependency manifests are never meant to be declared: a bump changes what serves the browser.
`*.ext` reaches root-level files only, because `*.md` deep in `resources/` can be a template.
A manifest or lockfile (`composer.json`, `composer.lock`, `package.json`, `package-lock.json`,
`npm-shrinkwrap.json`, `yarn.lock`, `pnpm-lock.yaml`, `bun.lock`, `bun.lockb`, `Gemfile.lock`, at
any depth) is matched only by an entry naming its exact path, so
`non-ui *.json` or `non-ui scripts/` cannot sweep a dependency change into the non-UI class.

**Overlapping entries: the most specific wins, a tie goes to non-UI.** Exact path beats directory
beats `*.ext`, a longer directory beats a shorter one, and the same entry under both classes is
non-UI, the stricter. "Docs wins" was the first rule and the wrong one: `docs docs/` with
`non-ui docs/tools/` made a script under `docs/tools/` deploy with no row at all.

**A symlink or submodule anywhere in the diff makes the whole diff UI.** The path names where the
link sits, not what it serves, so `docs/x -> ../resources/x` is not documentation; the classifier
reads `--raw` modes (120000, 160000) for that and `--ignore-submodules=none` so no configured
`diff.ignoreSubmodules` can hide a gitlink. The raw diff goes to its readers as here-strings, never
a pipe: an `awk` that exited at the first symlink SIGPIPEd its `printf` on a diff over 64 KB, and
under the callers' `pipefail` the symlink was read as absent (review round 2). `fleet-pr-lint` sees no modes in GitHub's compare and
leaves this to the deploy.

**One classifier, later.** This is meant to become the one path classifier that replaces the
per-app `scripts/docs-only.sh` copies (fineprint, health-tracker, kidsquest, memento, orbit; C1)
in a later round; until then a project's docs-only landing keeps its own allowlist. And
health-tracker defines its own `gated()` (`deploy.sh` over `gate-row.sh`), so none of this
applies there until its re-vendor.

**Three things no declaration can make non-UI.** `e2e/`: the browser tests are what the browser
sees, so a declaration naming it is refused whole rather than partly honoured, and the refusal is
loud in the `SCOPE` line. The declaration itself: a change that widens it would otherwise skip the
browser run on the very commit that widened it. And anything the library could not read — no
declaration, an unreadable one, a malformed line, a git command that failed, an empty diff — is UI.

**The diff is the deploy's, not the branch's.** `gated` compares the checkout's HEAD (what is
running: every vendoring caller on this box runs `gated` before its fast-forward, read 2026-10-04)
with the gated commit, not the merge base with the branch. A merge-base diff sees only this pull
request, so an earlier merged-but-undeployed UI change riding along would ship behind a `ci`-only
verdict; the checkout diff sees it. Before a merge there is no deploy to compare, so `fleet-pr-lint`
reads the branch's diff (`main...<head>`, a rename's old name included, as `--no-renames`
gives it here), and the deploy re-judges the wider one.

**The declaration is read from the gated commit.** It is the tree the ledger names and the tree that
deploys; reading the checkout's copy instead would judge a project's first declaration by its
absence. Since a change to the file is UI, a widened declaration is browser-tested once before it
can excuse anything.

**The docs class overlaps a project's docs-only landing, deliberately.** Projects that land
docs-only merges before `gated` keep doing so; for a project whose `gated` runs first, or that has
no landing, a docs-only diff no longer needs `--gated-by-hand`. Root's `fleet-pr-lint` reads the
same file in the same grammar (its packet carries a parity test against this classifier).


## A gate's literal is guarded once, in the library, by a scan of every form (2026-10-04)

**The bug (card 318).** A gate names the suite root runs by a literal, `GATE_LIB_SUITE=<canonical
path>`, so a branch cannot aim root at a suite nobody reviewed. The apps proved it by counting
`^GATE_LIB_SUITE=` lines, which passes with a second write that is indented (inside an `if`), a
`: "${GATE_LIB_SUITE:=…}"`, an `export GATE_LIB_SUITE=…`, or a quoted name (`"GATE_LIB_SUITE"=…`,
`export "GATE_LIB_SUITE=…"`). Two apps count lines that way and a third carries a stronger scan of
its own; three copies is the point to extract (C1), so `literal.sh` carries one for every app.

**Scan for the name, not for an assignment.** Listing the ways bash can write a variable is the
approach that already failed; there is always one more (`declare`, `read`, `printf -v`, a
backslash-split name). So the scan strips quotes and backslashes, joins continued lines, removes
every `${NAME}` read, and treats any word-bounded mention left over as a write. The one allowed
write is an exact line at column 0, and a `${NAME}` read before it is refused too, because it
reads what the environment preset. Comments are scanned like code: skipping `#` lines let a
`# note \` swallow the next line and let a `#`-led line inside a multi-line string run unseen, and
a text scan cannot tell a comment from a string, so it fails closed. `$NAME`, `${NAME:-…}`, a
comment or a heredoc naming it are refused although some are harmless.

**What it cannot see.** A name assembled at run time (`eval`, `declare -n` or `printf -v` over a
computed name), a write in a file the gate sources, and the literal at column 0 where it never
runs: inside a block (`if false; then` on the line above), a here-doc or a multi-line string. Those need the runtime test the apps already
carry: a preset in the environment never reaches the suite root runs.

**Adoption rides each app's next re-vendor**; this change opens no app PR.

## A hand deploy may count a GitHub Actions e2e run, on the exact commit and nothing looser (2026-10-05)

**The gap (card 352).** `gated` read only the box ledger, so a deploy whose e2e ran green on GitHub
for the very commit being deployed still needed `--gated-by-hand`, which records it as ungated.

**e2e only.** `ci` stays ledger-only (T2: the gate runs in the production image's containers); the
route is asked only when the ledger's `e2e` for `GATE_SHA` is absent or red, and never writes a row.

**What makes a run the commit's.** A check run's name is chosen by whoever writes the workflow, so
the name is matched together with the app (GitHub Actions, 15368), the sha, and the workflow run
behind it: `W` in `R`, head repository `R`. A `pull_request` run is refused because it tests
`refs/pull/N/merge`, not the head sha it is filed under. `W`'s blob at the sha must hash to the
`W_SHA256` root pinned, so a branch that edits the workflow into a no-op is not green. The newest
such run by `completed_at` decides (a run still in progress counts as newest), so a rerun's failure
beats an older success; a newer `pull_request` run is not such a run, so it neither counts nor blocks.

**Root's files, never the checkout's.** The config sits under `/etc/fleet`, root-owned in a
root-only directory, and `<app>` is `ROOT`'s basename as for `app-env`. The token is read inside a
child `bash` that turns tracing off and execs gh, so a caller's `set -x` never prints it (S2).

**Fail closed.** gh's exit status is read before its output (gh prints a JSON body on a 404), jq
reads with `-n input` so an empty answer is an error, a page that holds fewer runs than it counts
and a check suite with other than one workflow run are errors, and every error is `unreadable`.

**The merge stands in for an identical head.** When the head and merge trees match, `GATE_SHA` is
the head, but the `push` run on `main` is filed under the merge commit. Identical trees run the same
code, so that run counts for the head, under every rule above, `W`'s pin checked at the merge, and
the newest across both commits decides. The merge is the one `resolve` read, never computed here; a
head whose tree differs never borrows it. The report says which commit the run was on.

## A gate run counts for every commit of an identical tree, by a tree the writer recorded (2026-10-05)

**The gap (card 329).** The ledger was keyed on the exact sha, so a deploy whose ci ran on one
commit and e2e on another commit of byte-identical code (a rebase, an empty re-commit, the merge of
an identical head) needed `--gated-by-hand`, which records it as ungated.

**The writer records the tree, and only of a tree it saw clean.** The sixth field is
`git rev-parse <armed sha>^{tree}`, written only when `status --porcelain` ran and printed nothing;
otherwise `-`, which can never equal a tree. A dirty tree already gets no row at all (2026-10-03),
so `-` is what a status that cannot run leaves (`gate_ledger_sha` reads its empty output as clean),
or a tree that changed between the two reads. Ignored files (`vendor/`, `node_modules/`) are outside
`--porcelain`: a tree row vouches for the tracked files only, exactly as a sha row always has.

**Exact first, and nothing looser.** A kind with any row on the gated sha is decided by its newest
such row, as before, so a red exact row is never overruled by a tree. Only a kind with none takes the
newest row of that kind whose sixth field is the gated commit's tree, newest-wins in append order like
the exact rows; rc 0 is green, anything else is red. A gated commit whose tree git cannot read is `-`, and a `-` on the deploy side skips every tree match, so `-` never meets `-`. Fields compare as strings, so no hex reads as a number. ci and e2e are each matched on their own, by sha
or by tree, and both are still owed. A row of other than six fields is never read for a tree: a
5-field row predates the field and a 7-field one has a log path with a space in it, whose sixth field
is not a tree. Old rows are not backfilled; a tree written after the fact would be a claim no gate made.

**Said out loud.** Each tree acceptance prints `<kind> accepted by identical tree <tree12> from
<sha7>`, and DONE's GATED names the kinds and commits that came by tree, so the deploy record shows
the run was on another commit.

**Readers.** The fleet tools read fields 1 to 4 by position (`fleet-ghie-queue`, `fleet-pr-lint`,
`fleet-dependabot-merge`) or take everything after the rc as a note (`fleet-mistake-mine`), so a
sixth field breaks none of them. They match the exact sha only, so they do not credit a tree row.

## Root's ownership repair, head read and build hash follow no app-user link; a build re-reads the tracked files (2026-10-05)

**The route (card 363).** Root's deploy still touched app-writable paths itself: five copies of
`find "$ROOT" -user root -exec chown app:app {} +` (three without `-h`, so a root-owned file a planted
link names was handed to the app user), `deploy_head_file` opening `$ROOT/.git` as root, `.env` greps,
and memento's `public/build` hash, which `sha256sum`'d whatever a link named. The app user owns every
one of those paths, so each is a read or a write root makes on the app user's say-so.

**What replaces them.** `ownership.sh`'s `chown_root_owned <dir> <user>:<group> [<skip pattern>…]` is
the one ownership repair: `/usr/bin/find -P <dir> -xdev -user 0 … -execdir chown -h <owner> {} +`.
`-P` lists a link as a link, `-h` changes the link and never its target, `-xdev` stays off other
mounts. `-exec chown -h` would still resolve every parent of a full path at chown time, so a directory
swapped for a link between the walk and the batch would redirect it; `-execdir` runs each batch inside
the directory find already holds open, by `./name`. The suite makes that swap deterministic: its stub
chown swaps `a/sub` for a link to the outside on the call that names `./sub`, after find has listed
it, and the files are still chowned in the real directory; under `-exec` they reach the outside.
`find` refuses `-execdir` when `PATH` holds a relative entry, so the helper sets its own absolute
`PATH` (`DEPLOY_EXEC_PATH`, a test seam); a caller's `.` in `PATH` changes nothing. The limit: no case
covers `-xdev`, because a mount cannot be made without root on the host; `-h` does nothing for a hard
link, which `fs.protected_hardlinks = 1` keeps the app user from making to a file it does not own;
`! -L` guards only `<dir>`'s last part, so a caller passes `$ROOT`, whose parent only root can write,
never a directory inside it; and the helper decides nothing about policy — a caller that treats the
repair as loud but not fatal keeps doing so on its return 1.

`deploy_head_file` asks `git-as <app> -C "$ROOT"` for `symbolic-ref HEAD` and `refs/heads/main`, the
route the runbooks' rollback blocks already use. A link in `.git` is now read with the app user's
rights, so a link to a file the app user could read anyway is not refused; one to a file only root can
read is, and so is a `.git` that is itself a link to a root-only repository, which the file reads
followed. `deploy_app_user` (`DEPLOY_APP_USER`, else `ROOT`'s last part) names the user;
`compose.sh` keeps its own `deploy_compose_user` for the `.env` read and the tracked-file check,
because `compose.sh run` is its own process, without summary.sh.

`deploy_build_hash <dir>` hashes as the app user (`sudo -n -u`), `find -P . -type f`, under
`pipefail`, so a link is never hashed and an unreadable file or directory is a refusal rather than a
shorter list; a `<dir>` that is not absolute is refused, since an empty one would hash the caller's
working directory.

**The recheck before a build.** Nothing re-read the tracked files between the fast-forward and the
build, so an edit in that window was built and run as if merged. `compose.sh run`
(`deploy_compose_exec`) re-reads them through `git-as <app> status --untracked-files=no` before every
`build`, `up` and `create`, ahead of `compose config`. It sits there, not in `deploy_compose`, because
that is where every compose call lands: an app that sets `COMPOSE=$DEPLOY_COMPOSE` and runs its build
inside a job's own `bash -c` never calls the shell function. A git status that fails is a refusal
naming its exit code, never a clean tree. The window is narrowed, not closed: an edit after the check
is still built; an untracked file added in it is not seen; and `exec` is not rechecked. Every `run` is
(card 371), not only `run --build`: compose v5.5.1 builds a missing image on a plain `run` too, as its
`--dry-run` shows, so a plain `run` over an edited tree (orbit's assets build) is refused like an `up`.
A deploy whose own steps rewrite a tracked file before `up` or `run` is refused, which is the point.
Compose's hidden `--workdir`, an alias of `--project-directory`, refuses before the subcommand like it.
`preflight.sh`'s `deploy_refuse_if_tracked_dirty` (lifted from ghiecode, `deploy_`-prefixed so an
app's own copy cannot shadow it) is the same judgement for a caller's own `$GIT`; `refuse_if_dirty`
now fails closed the same way.

**Follow-up (card 320).** `deploy_compose_buildcheck` still `cmp`s the app's `docker/` files as root
after a `realpath -e` check; a link or a FIFO swapped in between leaks one equality bit or hangs the
deploy. That read moves to the app user in its own change.

**Every spelling of a caller's own file or name (card 372).** compose parses `-fx.yml`, `-f=x.yml`,
`-pX` and `-p=X` like their separated forms, and `-f` and `-p` are its only global short options, so
before the subcommand any single-dash argument refuses, as `--file=`, `--project-name=`,
`--env-file=` and `--project-directory=` already did. After the subcommand `-f` is the subcommand's own
(`logs -f`, `rm -f`) and passes. The word after `--profile`, `--progress`, `--ansi` or `--parallel` is
that option's value whatever it looks like, as compose reads it, so `--profile -x up` is still an `up`.
Replaced for the words before the subcommand by decision `compose-words-before-subcommand` (card 2173).

**Version.** `VERSION` is `2026-10-05.4`, the next after main's `2026-10-05.3` (ES #44); `.2`, reserved
by the compose env-keys branch, never landed.

## Root's compose refuses a name its env file does not hold (2026-10-11, card 432)

**Ported.** Written as deploy-lib 2026-10-05.2 against the 2026-10-05.1 lib and never merged; it ships
unchanged in substance in 2026-10-11.1. Card 371 since put a tracked-file re-read ahead of the same
`build`/`up`/`run`/`create` calls, which runs before this policy and leaves it intact; nothing was dropped.

**The gap (backlog 320, found by the kq session).** Root's `--env-file` replaces the project `.env`, so
a value-less `environment` entry or a `${VAR}` whose key root's file lacks resolved to nothing, and
the service started without its secret while every check was green.

**Uninterpolated, through root's own argv.** The policy's first call interpolates, so a missing
`${VAR}` has already become `""` there. A second call, `config --no-interpolate`, keeps every
reference as written; it goes through the same argv as every root compose call (`deploy_compose` at
init, the exec argv before `build`/`up`/`run`/`create`), so it reads only the exported files and
root's env file. That this call carries no value from that file, keeps a value-less list entry as a
bare name (`- DATABASE_URL`, a string without `=`) and a value-less map entry as `null` is unverified:
the probe that would show it prints a resolved config and is refused by the fleet's credential guard.
The policy counts both shapes either way.

**What counts as a name.** `${X}`, `${X?}`, `${X:?}` and bare `$X`, in any string value, after `$$`
is dropped (compose's literal `$`). `?` and `:?` are rewritten to `${X}` before every other operator
form is dropped as carrying a default (`-`, `:-`, `+`, `:+`), so one deletable line decides each. A
key present with an empty value passes: an empty value is a choice, and `:?` refusing it at run time
is compose's job. A name in a default (`${X:-${Y}}`) is not read.

**Keys only, never values (S2).** Root's file is read with a keys-only `sed` (`KEY=` at column 0), so
no value reaches a variable that can be printed; the refusal names the service and the key. A line
written `export KEY=…`, which compose itself honours, is not read as a key and so is refused: a
false refusal is loud, a false pass is the bug.

**Fail closed.** A failed call, an answer jq cannot read, or an env file `sed` cannot read refuses,
as every policy error does. An empty or blank `config` answer refuses on either call (`compose config
returned nothing, so the policy could not be checked`): jq reads no input as no rules, so the first,
interpolated call passed an empty answer clean before this round. One guard line per call.

**Cost, not measured against root's files.** The seven apps' current deploy compose files were
surveyed for the names they need (2026-10-05); root's files were not read here, so each app's first
deploy after its re-vendor is where a missing key shows, as a refusal before anything starts.

## A planted .git file is refused before git runs, and the lib's reads in an app tree (2026-10-11)

**The regression (ES #45, deploy-lib 2026-10-05.4).** `deploy_head_file` moved from reading `.git/HEAD`
as a plain file to asking `git-as`, and git opens `HEAD` on every call: a FIFO there blocks it forever,
as the app user, while root's deploy waits. Ghie Writes' deploy-test case 18 went from a refusal to a
timeout. The guard goes back in front of git, by `stat` only: root opens nothing in the app tree.

**What is checked: a fast path, not a complete list.** `deploy_git_plain <ROOT>/.git` needs a plain
directory and a plain `HEAD`, and refuses a link, FIFO or other non-file at the files where a FIFO was
seen to hang the lib's calls (2026-10-11, as `nobody`, `timeout 5`): `HEAD`, `config`, `commondir`,
`packed-refs`, `refs/heads/main`, `index` (status only), `info/attributes`, `info/exclude` (status),
and in each `worktrees/*/` `HEAD`, `commondir`, `gitdir`, `locked` (`worktree list`) and `index`. It
refuses the known cases fast; it does not close the class. A link is refused even to a readable file:
the old file read refused it too. A gitfile `.git` is refused, since what it names would go unchecked;
every live `ROOT` holds a `.git` directory. `compose.sh run` cannot source `summary.sh`, so it carries
the function as `deploy_compose_git_plain`; `test.sh` compares the two bodies and the two refusal
sentences.

**Not closed by this.** Each of these still hangs git as the app user while root's deploy waits:
- a FIFO at `objects/pack/*.idx`, `objects/info/alternates`, `objects/info/commit-graph`, `shallow` or
  `info/grafts` passes the check (rc 0) and hangs `status` and `rev-parse` (rc 124; review, 2026-10-11);
- a `core.fsmonitor` command in `.git/config`, a plain file the check passes, hangs `status`;
- a FIFO `.gitignore` at any depth blocks a full `status` (`refuse_if_dirty`, cleanup's worktree
  status), and a FIFO `.gitattributes` blocks `--untracked-files=no` too; there is no fixed list to stat;
- the app user can rewrite a worktree's `.git` gitfile to name a directory with a FIFO `HEAD`: the check
  on `ROOT` passes, and `cleanup_worktree`'s `status` and `cleanup_envfiles`' `ls-files` in that
  worktree hang;
- the race: the check and git's open are two steps, so a plant between them stalls the deploy, with no
  privilege gained.
The fix for all of them is a bounded timeout on root's git calls, a design change left to its own
follow-up card, not built here. Card 441 built it (2026-10-15): see its entry below.

**The sweep: every read the lib makes in an app tree, or through git, as of 2026-10-11.1.** Behind the
check, each with a case and a guard-deleted mutant: `deploy_head_file`, `refuse_if_dirty`,
`deploy_refuse_if_tracked_dirty`, `resolve` (before the fetch), `deploy_cleanup` (before every cleanup
git call, worktree admin files included), `deploy_compose_tracked`, and `deploy_app_env_value` (the app
user reads `.env` only as a plain file, so a FIFO is never opened). Behind the same check, in the same
run with nothing app-run between: `resolve`'s later git reads, `test_scope_of`, `github_e2e_same_tree`,
`github_e2e`'s blob read and `gated` (after `resolve`'s check), and `cleanup_worktree`'s
`merge-base`/`branch`/`worktree remove` and `cleanup_worktrees` (after `deploy_cleanup`'s check).
Safe: `deploy_compose_buildcheck`'s `cmp` (as root only after `-f` and a `realpath` match; the race is
a compare that prints nothing); `deploy_build_hash`, `chown_root_owned`, `cleanup_rootfiles` and
`deploy_compose_buildcheck`'s two `find`s (`find -P` opens no file, `sha256sum` only `-type f`);
`deploy_compose_binds`, `deploy_compose_init`'s `export-sha` read, `github_e2e_api` and `github_e2e`'s
config read (root's own files, root-owned checks first); `gate_ledger_arm`, `gate_ledger_sha` and
`gate_ledger_tree` (the gate's own checkout, no deploy). Not closed: `cleanup_envfiles`' `ls-files` and
`cleanup_worktree`'s `status` (the gitfile redirect above), and every path in **Not closed by this**.

## W2 asks the builder to review their own diff before the gate (2026-10-11)

**Ghie's rule, 2026-10-11.** Fleet workers already carried it (BRIEF-COMMON rule 24, Ghie
2026-10-03): before the final gate, read the whole diff as the reviewer will, against the change's
acceptance checklist or brief, and fix what turns up. W2 now says so for every builder: before the
gate, or before review where T1 needs no gate run, and with the dependabot exemption covering all of
W2. A bounce found by the reviewer costs a fix and another full gate run.

**The proof is written down.** The PR's "How it was checked", or the builder's report, says what
the self-review checked and what it changed. A PR that lacks it goes back, so "I reviewed it" is
never only a claim.

**The option not taken:** letting the self-review replace the adversarial review. The builder is
still the worst reader of their own diff; the self-review only makes the second reader's bounce the
exception.

**Size.** The loaded standard grew about 238 bytes (18472 to 18710 over c876908); this is accepted,
as S1's growth was (0b04aad). Trimming the standard back under budget is a separate change for Ghie to decide.

## A lane label with keep= holds the worktrees inside it from the deploy's clean-up (2026-10-14, card 488)

**The gap.** Card 481 taught `fleet-scratch-reap` and `fleet-merged-reap` to keep any lane whose
`.fleet-scratch` carries a `keep=<reason>` line (BRIEF-COMMON rule 18). The deploy's own clean-up
never read the label: `cleanup_worktrees` removed a clean, merged PR-branch worktree under
`/srv/worker-scratch/<lane>/` even when that lane was held. On this lib before the fix, the new
`cleanup-lane-held` case printed `FAIL and it is still on disk is [gone], expected [there]`.

**The rule.** `cleanup_lanekeep` runs first in `cleanup_worktree`. For a worktree under
`/srv/worker-scratch` (`CLEANUP_SCRATCH_ROOT`), it looks for a `.fleet-scratch` in every directory
between that root and the worktree, and keeps the tree under `laneKeep` when one has a line starting
`keep=` — the reapers' `grep -m 1 '^keep='`, so an indented `keep=` does not count. A blank reason
still holds: the reapers treat it as an error and keep the lane, and the clean-up keeps the tree the
same way rather than deciding the label is wrong. The reason itself is never printed: it is free text
from a lane, and the log only needs the label's path.

**The label itself is never followed or waited on.** The clean-up runs as root in the deploy's EXIT
handler, and the directories it walks can be written by app users. A label that is a symbolic link, to
anything or to nothing, keeps the tree without being opened — the reaper's `[ -L "$lbl" ] || [ ! -f "$lbl" ]`:
a link to a blocking or endless regular file (`/proc/kmsg`, a trace pipe, a huge sparse file) would
pass `-f` and hang the handler. A label that is not a plain file (a FIFO, a directory) keeps it too.
A plain label is read by the pinned `grep` under the pinned `timeout` (5 seconds); a timeout or any
read error keeps the tree. A symbolic-linked directory between the root and the worktree is followed,
but what it can do is bounded: at most it keeps the tree, and each label read stops at 5 seconds.

**Why a scratch root and no new seam.** Lanes live only under `/srv/worker-scratch`, so the walk
starts there and goes no higher: a worktree outside it, such as one under `/var/www/<app>-worktrees`,
is not looked at at all, even when a `.fleet-scratch` sits above it. The root is a lib constant, as
`find` is pinned, because every name the clean-up reads from outside is assigned by `deploy.sh`, and a
new one would mean editing every project's deploy script.

**Not shared with the reapers (C1/C2).** `fleet-scratch-reap`'s `keep_reason` is the same decision,
but it lives in an installed `/usr/local/sbin` script and this lib is vendored into project repos
that cannot source it; the clean-up also has no use for the reason text it returns. The match rule
(`^keep=`) is the part that must agree, and `cleanup-lane-keep-not-indented` holds it.

## The fleet check finds a project by its deploy lib as well as its standards copy (2026-10-14)

Apps are retiring their vendored `docs/STANDARDS.md`, because every session already loads the
standard from this canonical clone (Scribly #50 first). Discovery keyed on that file alone, so a
project that retired it dropped out of the report silently, and with it the STALE check on its
`scripts/lib/deploy/` — the one row that still matters for it. Discovery is now the union of
`$ROOT/*/docs/STANDARDS.md` and `$ROOT/*/scripts/lib/deploy/VERSION`, de-duplicated and C-ordered
by `LC_ALL=C sort -u`, still filtered by `is_fleet_project_name`. A project with the lib but no
copy and no `.claude/rules/standards.md` reads `retired` in the standards column: lowercase, so
the watchdog's ALL-CAPS parser ignores it as it ignores `ok` and `none`, and not a failure; the
summary adds "(K retired)". If the link is still there the copy was half-removed, so the row is
HALFRETIRED and counts as attention. A lib with no `scripts/deploy.sh` stays `none`, worded as
present but not compared rather than "not adopted": the deploy-lib row has always keyed on
`deploy.sh`. A project with neither marker in an explicit `STANDARDS_PROJECTS` list is still MISSING.

## The deploy library's own git calls run under a timeout (2026-10-15, card 441)

**Scope.** The library's deploy-time git calls in `summary.sh`, `preflight.sh`, `resolve.sh`,
`cleanup.sh`, `compose.sh` and `ledger.sh`. A project's own `deploy.sh` git calls (its
`merge --ff-only`, its `rev-parse`) are not bounded by this: they are that project's to route through
`deploy_git_or_refuse`.

**The gap.** `deploy_git_plain` stats a fixed list of files, so it refuses the known FIFOs fast but
cannot close the class (the **Not closed by this** list above: a FIFO at `objects/info/alternates`, a
pack `.idx`, `commit-graph`, `shallow` or `info/grafts`; a `core.fsmonitor` command; a worktree gitfile
naming a directory with a FIFO `HEAD`; the race between the stat and git's open). Each hangs git as
the app user while root's deploy waits. It is self-DoS only: no privilege is gained.

**The rule.** `deploy_git_bounded <git argv…>` runs git under `/usr/bin/timeout -k 5
"${DEPLOY_GIT_TIMEOUT:-300}"` and returns git's exit code; a timeout (124, or 137 after the KILL) sets
`DEPLOY_GIT_ERR="git did not answer in Ns"`. `deploy_git_or_refuse` stops the deploy on it with
`REFUSED: git did not answer in Ns: <argv>`; `resolve`, `refuse_if_dirty` and
`deploy_refuse_if_tracked_dirty` use it. `deploy_head_file` and the clean-up use the bounded call
alone: the clean-up keeps the tree on any non-zero exit and never fails the deploy, and
`deploy_record_row` refuses a HEAD it could not read. `deploy_git_plain` stays as the fast path.
`test.sh` has a git that ignores TERM, so only the KILL ends it (137), and expects the same refusal
as for 124.

**A timeout is named as one.** `deploy_head_file` runs inside `$(...)`, so `DEPLOY_GIT_ERR` cannot
reach its caller: it returns git's 124 or 137 instead of 1, and `deploy_record_row` says `git did not
answer in Ns reading <ROOT>/.git/HEAD`, not "reads no main sha". In the clean-up, a merge-base that
timed out is reported as `merge-base: git did not answer in Ns` (in `deploy_cleanup` and per
worktree), not as a merge or a head outside main, and no `branch -r` follows it, so one hang costs
one wait, not two. A `branch -r` that timed out says so too. `compose.sh`'s tracked check puts
`DEPLOY_GIT_ERR` in its refusal.

**A failed read-back is a failure.** If `$(<"/dev/fd/N")` cannot reopen a file, bash prints an error and
the assignment is empty. Without a check, `refuse_if_dirty` read a dirty tree as clean. Both read-backs
set `DEPLOY_GIT_ERR='git output could not be read back'` and rc 1, so `deploy_git_or_refuse` refuses.
Under `set -e`, bash 5.2 exits on the failed `x=$(<f)` before the `||` runs, so such a deploy stops with
rc 1 and no REFUSED line: still closed, only less plainly said. No code changes for it.
`test.sh` makes the read-back fail with a fake git that sets its own output file to mode 000. As root,
the case drops `CAP_DAC_OVERRIDE` and `CAP_DAC_READ_SEARCH` for that one shell, using `setpriv`.

**`$GIT` stays a string.** `GIT`, `WT_GIT` and `DEPLOY_GIT` are strings every project's `deploy.sh`
sets, so turning them into arrays would change the vendored interface. Each call that splits them
carries its own `# shellcheck disable=SC2086`. `test_scope_of`'s `if`/`elif` chain is the exception: a
directive cannot sit inside the chain, so one directive sits above the `if`.

**Why files, not `$(...)`.** git can leave a `setsid` grandchild (a hook, an fsmonitor daemon) that
inherits its stdout. A command substitution waits for every holder of its pipe to close it, so the
timeout would kill git and the deploy would still wait. Stdout and stderr go to two root `mktemp`
files in `/tmp` (not `$TMPDIR`, which the deploy inherits from whoever started it), opened and then
unlinked before git starts, and read back through `/dev/fd/N` into `DEPLOY_GIT_OUT` and
`DEPLOY_GIT_STDERR`. Stdin is `/dev/null` and fd 3,
the deploy's summary channel, is closed for git, since a grandchild holding it holds `fleet-deploy`'s
reader. The cleanup's `status` and `ls-files` still count stderr as output, as their `2>&1` did.

**The timeout.** 300 seconds: a `fetch` on a slow link must not be refused. `DEPLOY_GIT_TIMEOUT` must be
1 to 99999: GNU `timeout` reads 0 as no limit, so 0 is refused, not honoured.

**The copy.** `compose.sh run` cannot source `summary.sh`, so it carries `deploy_compose_git_bounded`,
body for body, as it carries `deploy_compose_git_plain`; `test.sh` compares the two.

**The ledger's reads.** `ledger.sh`'s deploy-time reads (`test_scope_of`'s four, `github_e2e_same_tree`,
`github_e2e`'s workflow `rev-parse` and blob hash, `gated`'s tree read) go through
`deploy_git_or_refuse`: a timeout stops the deploy, and every other failure reads as before (every
path UI, not the same tree, tree `-`, no workflow). `summary.sh` is sourced before `ledger.sh` at
deploy time, so no copy is needed. The blob is hashed inside the bounded call (`bash -c '… cat-file
blob … | sha256sum'`), because read back through a variable it would lose its trailing newlines. The
gate-side reads (`gate_ledger_arm`, `gate_ledger_sha`, `gate_ledger_tree`, through `GATE_LEDGER_GIT`)
are left alone: they run in the gate's own checkout, not a deploy.

**No temp file outlives a kill, and no trap is touched.** The files are unlinked while open, before git
starts, so a deploy killed mid-git (TERM, INT, anything) leaves no `/tmp/deploy-git.*` name; only the
few builtins between `mktemp` and the unlink can leave one. A trap that removed them was built first
and dropped: saving a caller's traps with `trap -p` and putting them back is wrong in a subshell,
where `trap -p` lists the parent's traps although none is active. Inside `$(deploy_head_file)` the
restore armed `deploy_cleanup` as the subshell's EXIT trap; measured, 11 checks failed, the clean-up
ran three times and its output landed in the HEAD the deploy read. **A TERM still waits for git:**
bash runs a caller's TERM or INT trap only after the foreground `timeout` returns, so a trapped signal
takes effect within N+5 seconds; with no trap, bash dies at once and `timeout` still ends git within
N+5 seconds. `test.sh` kills a call mid-git with and without a caller's TERM trap and finds neither
file, and checks that a caller's traps are the same after a call.

## The deploy lib's suite runs twice in the gate: in place, and from an app-owned copy (2026-10-15, card 506)

**What broke.** `summary.sh` refuses to load from any file not owned by root (`deploy_src_root_only`).
Every case that loads it is meant to load the root-owned copy `write_driver` makes under the case's
own directory. Three #51 cases (the read-back refusal, the TERM kill, the trap restore) loaded
`${LIB_DIR}/summary.sh` in place instead. In this repo the tree is root's, so they passed; in an app,
whose `ci.sh` runs its vendored `test.sh` from a tree the app user owns with `DEPLOY_LIB_DIR` unset,
`summary.sh` refused to load and the suite went red with 7 failures, blocking every re-vendor.

**The rule.** A case runs library code from `${CASE}/lib/`, never from `${LIB_DIR}`; reading
`${LIB_DIR}` (headers, function bodies) is fine. Step 8 holds it: after the in-place run it copies
`scripts/lib/deploy/` to a fresh `/srv/worker-scratch` directory, hands it to `nobody`, makes it
read-only, and runs that copy's `test.sh` with `DEPLOY_LIB_DIR` unset, as an app's gate does. It
refuses to count the run if the copy is not owned by `nobody`. The step is in the gate script, not a
new wrapper, because the gate already owns step 8 and one more run there is the smallest change; it
roughly doubles step 8's time, which stays the last and dearest step.

**`scripts/lib/deploy/VERSION` does not move.** No library file changed; only `test.sh` and the gate.

**An app prints its own merge summary.** `deploy_git_or_refuse` captures git's stdout into
`DEPLOY_GIT_OUT`, so an app whose `land()` routes `merge --ff-only` through it must print that itself.

## The deploy lib counts root-owned paths with `.claude/**` left out (2026-10-16, card 527)

`ownership.sh` gains `root_owned_count <dir>`: the number of paths under `<dir>` owned by root
(`DEPLOY_ROOT_UID` in tests), skipping `<dir>/.claude/*` in the exact shape orbit's and reflection's
deploys already use, because agent sessions write there as root and that is not a deploy fault. A
failing `find` refuses and prints no number (C9): kidsquest's old `find … 2>/dev/null | wc -l` read a
find error as 0. `-ignore_readdir_race` keeps a file deleted mid-walk (a cache file) from failing a
deploy; any other find error still refuses. It has no case: a test cannot time a file vanishing
between find's readdir and its stat without a ptrace or FUSE hook, so it rests on review.
The count walks with `-xdev`, as `chown_root_owned` does, so it counts only what that repair can
reach; a root-owned path on a mount inside the tree is the mount's business. No case either: a
mount needs `CAP_SYS_ADMIN`, which the suite run as nobody does not have.
The skip goes into a `find -path` glob, so a `<dir>` holding `*`, `?`, `[` or `\` is refused rather
than escaped: no app tree has one. Its cases live in `ownership-test.sh`, the nested
`app/x/.claude/f` (counted) among them. deploy-lib `VERSION` moves to `2026-10-16`.

### decisions-are-one-file-each

*2026-10-22 — Decisions are one file each, and the change that adds the 10th rolls them up*

**One file per decision.** Every branch that recorded a why appended to the bottom of one
`docs/DECISIONS.md`, so any two branches in flight conflicted there, and the second to merge
spent a rebase on prose. A file per decision, named `YYYY-MM-DD-HHMM-<slug>.md`, never collides
with another branch's, and its name sorts newest last. Fineprint has worked this way since
2026-09-05 (`docs/decisions/` there, with a frozen `DECISIONS.md` above it); W7 takes its file
form unchanged: `# <Title>`, a blank line, then prose.

**The roll-up rides in the change that adds the 10th file (Ghie, 2026-10-22).** A directory of
hundreds of files is not a history anyone reads, so the files are folded back into
`docs/DECISIONS.md`. The cadence is ten files, not a calendar: one roll-up per ten decisions, and
no separate pull request for Ghie to merge, because the change that adds the 10th runs
`scripts/decisions-rollup.sh` in the same branch and `decisions-check.sh` fails until it does.
Make the roll-up its own commit inside that change, titled `Rolled up N decisions into
DECISIONS.md`, so a reviewer can read the feature and the fold apart. A change that only rolls up
is docs-only and needs no test run (T1).

**A roll-up only appends.** Each entry is `### <slug>`, `*YYYY-MM-DD — <Title>*` and the body
unchanged, in filename order, at the bottom; nothing above moves. Two branches that both roll up
append at the same place, so the second either meets a conflict or, resolved carelessly, carries
one slug twice; the check names both, and a rolled `### <slug>` whose file changed or appeared on
main since the branch began, with "rebase onto main and re-run decisions-rollup.sh". The roll-up
itself refuses, writing nothing, on anything it could not fold faithfully, and is a no-op when there
is nothing to fold; the full list of refusals and findings lives in each script's header only, so it
cannot drift between copies. It refuses rather than repairs a file not in the full form, because it
copies from line 3 on and would otherwise drop line-2 prose, and it never follows a symlink, which
could fold in a file from outside the tree.

**Pointers are slugs, never line numbers.** `decision: <slug>` resolves to a file or to a rolled
`### <slug>`, so it survives the roll-up; a line number in either place moves with every roll-up
and every edit, so the check rejects it outright. The legacy `docs/DECISIONS.md: <slug>` form
resolves the same way. A slug is two or more lowercase words joined by hyphens: a one-word slug
made English prose read as a pointer (`the floor decision: the machine-wide floor` in this repo's
CHANGELOG was the first false hit). A comma list (`, `, ` and `, ` or `) names every slug in it, and
one that ends a line with a comma carries on to the next, because KidsQuest's `CLAUDE.md` wraps a
three-slug list that way; `DECISIONS:` and `` `DECISIONS.md`: `` spell the same pointer. Pointers are
judged in every tracked file, fenced blocks included: a fenced example is still read and copied as
real, so an example writes `<slug>`, which no slug matches.

**Where it runs, and what it refuses to judge.** Both scripts take the root and a git seam,
`DECISIONS_GIT`, which may be several words: on the box an app tree is app-owned, so it is
`DECISIONS_GIT="git-as <app> -C <tree>"`. They refuse, with git's own message, a root git does not
know, and a root that is not the top of its work tree (`rev-parse --show-toplevel` against
`pwd -P`): a subdirectory or a mistyped root holds no `docs/decisions/`, so it would pass by
judging nothing. `docs/decisions/.gitkeep` is the one other file allowed there and the roll-up
leaves it, so an emptied directory survives. A file saved with CRLF endings gets its own finding,
not a misleading "line 2 is not blank".

**The opening line.** While `docs/decisions/` holds files, a reader who opens `docs/DECISIONS.md`
must be told the newest decisions are elsewhere, so its first ten lines carry one exact line, the
one W7 quotes, and the check fails without it.

**Where the check runs in this repo's gate.** The check on this tree and the W4 closing-line test
take well under a second and sit in step 2 beside the other check of this tree's own text. The two
fixture suites take about ten seconds each and are step 10, placed last without a measurement; the
order in `scripts/check.sh` should be re-measured before anyone moves them. Their guard-deletion
mutants run as root in a scratch directory, not as `nobody`: the fixtures commit through the fleet
hook, which blocks a `nobody` commit (its personal-data layer hop fails) and is never bypassed.

**Apps migrate one owner at a time** (`ROLLOUT.md`, a row per app). Measured 2026-10-23 on fresh
clones: KidsQuest and Orbit already pass (their logs are `### <slug>` entries), and Fineprint does
not: 102 unrolled files beside a log it froze on 2026-09-05, whose `## Title` entries its pointers
cannot reach.

### one-guard-mutant-runner

*2026-10-23 — One guard-mutant runner, holding only what every packet's copy meant the same way*

Card 578, 2026-10-23.

Six hand-written T5 sweeps existed (card 434b `run-mutants.sh` and `run-install-mutants.sh`, their
434c copies and `run-reap-mutants.sh`, card 491 `guard-mutants.sh`). `scripts/guard-mutants.sh` takes
what all six do the same way (C1) and nothing that only some do (C2):

| | every copy | where they differ — left to the caller |
|---|---|---|
| mutation | one line changed in a copy saved on disk | exact-line text (434b/c) or a grep-picked line number (install, 491) |
| no-op | a copy equal to the original is not a mutant | it exits (434b/c) or counts as not red (install, reap, 491) |
| verdict | the suite run against the mutant | named `FAIL <case>` lines (434b/c) or a last line not `0 failed` (install, 491) |
| result | a line per mutant, a count, non-zero unless all red | serial or `xargs -P 3`; root (reap) or nobody; temp under `TMPDIR`, `/tmp` or a dir aside |

**The table is exact text, never a line number.** A number cannot be refused when it hits the wrong
line; text that matches no line, or more than one, is refused before any case runs, so a mutant can
never silently no-op. A target with two identical guard lines needs one of them reworded first.

**A case is a shell command and its verdict is its exit code**, run with `MUTANT_TARGET` set to the
copy. That covers both verdict styles (a case can grep a log for `^FAIL T3 `) and both ways a suite
was handed its mutant (an env var, or the copy dropped into a packet tree). Who runs it and how
parallel is the caller's: a sweep of a script that copies, chmods or deletes still runs as `nobody`.

**New: the case must be green on an unmutated copy.** No source copy checked this, and a case already
red on the original makes every mutant "red" and proves nothing. Each distinct case runs once on the
original, and a red one refuses the run.

**A red only counts when the case really ran (review of #57).** A mutant whose copy fails `bash -n`
is refused, not red: a syntax error fails almost any case. A target that is not bash on the original
(491's Python) skips that check, and says so. Each case runs in a fresh empty directory, so state a
case leaves cannot fake red on the next run nor land in the caller's cwd, and under `timeout`
(`GUARD_MUTANTS_TIMEOUT`, default 120s, fractions allowed so the suite stays quick); a timeout is a
failure, never red. The case runs as a background job the runner `wait`s on, because bash defers a
trap until a foreground child exits; bash runs the EXIT trap on TERM and HUP itself (measured: an
extra `trap 'exit 143' TERM` survived deletion), and that trap stops the case and removes the temp dir.

**Step 3, by measurement.** Best of three on 2026-10-23: `version-text-pair` 0.64s, then
`guard-mutants-test.sh` 1.30, `fleet-versions-test.sh` 1.38, `fleet-budget-test.sh` 1.30 — the last
three within noise — so it runs third and the old steps 3–8 are now 4–9. Proven on card 491's 40-line
selection, converted in a lane: `40, 40 red`, matching that packet's own sweep (before this round's
changes). Moving the packets onto the runner is later work.

### one-shared-dialog-check

*2026-10-23 — One shared dialog check, sourced by queue-start and vendored by the Pi autoclear*

Card 581, 2026-10-23.

**One master, not one regex per tool.** queue-start held its own `DIALOG_RE`, and the Pi's
session-autoclear held another; each fix landed in one and not the other. queue-start's copy read a
numbered Yes/No line anywhere, so a reply ending in a list ("1. Merge PR #19") was taken for a
dialog, and it read the screen with its escapes in, so a cursor drawn in colour
(`\e[38;5;153m❯\e[0m 1. Yes`), an underline with colon parameters or an OSC 8 link split the
line and the dialog was missed. It had no locale pin, and saw neither an option picker nor an exit
confirmation. `scripts/lib/dialog-lib.sh` is now the one check (`dialog_on <screen>`: 0 dialog, 1
none, 2 no C.UTF-8 locale); the autoclear vendors it byte-identical, and the dialog screens in
`scripts/queue-start-test.sh` are the same literals as the autoclear's suite.

**Only rc 1 means no dialog.** A check that cannot read the pane (rc 2, or any surprise) defers,
because typing into a dialog answers it and waiting costs one tick. That holds inside the Enter
loop too: every capture is checked before the next key, and a dialog stops the loop with no
further key at all, since an Enter answers it "1. Yes" and even a C-u lands on it.

**A lib that does not load stops the tick, with exit 1.** queue-start otherwise exits 0, since a
cron job that fails loudly at 3am is a pager. Without the lib it cannot tell a dialog from a reply,
so it types nothing and says so in one line, and the non-zero exit makes the missed install step
visible to anyone reading the run. The lib is sourced at the top, before any pane is read, so a
half-installed box never reaches the typing code. It installs beside the fleet libs in
`/usr/local/lib/fleet/`, in the same packet as the queue-start copy, behind a `QS_DIALOG_LIB` seam
like the others.

**The T5 table is run by hand.** `scripts/queue-start-mutants.txt` holds the guard mutants
(both load guards, the defer, rc 2 counting as a dialog, and the checks after typing: a dialog,
or a screen that could not be read). On 2026-10-23 all are red but qs-busy-no-dialog: the Enter
loop now checks the same screen first, so that post-loop check cannot fire (confirmed in review
round 3). It stays as a documented equivalent mutant: removing the dead check was refused by the
Pi session's permission classifier, so whether it goes is Ghie's call. Each mutant
runs the whole queue-start suite, so the sweep is several times its cost; it stays out of
`scripts/check.sh` until the step order is re-measured with it.

### deploy-lib-version-names-one-tree

*2026-10-24 — A deploy-lib version names one tree, and the gate makes every lib change raise it*

**What went wrong.** `scripts/lib/deploy/VERSION` was set to 2026-10-16 by card 527, and the lib then
changed three more times without moving it: `ownership.sh` twice more for card 527 the same morning,
and `test.sh` for card 547 on 2026-10-19. An app that vendored 2026-10-16 early holds different files
from GhieCode's fresh copy (GhieCode #37), and nothing in either tree says so. The fleet check reads
the per-file headers, so it caught neither case: `ownership.sh` is not in its `LIB_FILES`, and
`test.sh` carries no header.

**The rule.** Any change to a file under `scripts/lib/deploy/`, tests included, raises `VERSION` in
the same change. `scripts/deploy-lib-version.sh` checks that in gate step 2, beside
`version-text-pair.sh`, on the commits from the merge base with `origin/main` to HEAD. The working
tree is not judged, and rename detection is off, so a file moved out of the lib counts as changed.
It fails when a lib file moved and `VERSION` did not, and when `VERSION` is not one dated line. It
also fails when `VERSION` does not rise above both the merge base's value and `origin/main`'s. The
second comparison catches two branches from one base that both bump to the same value: whichever is
re-gated after the other merges fails. A missing `origin/main`, no merge base, or a failed git call
exits 2 and judges nothing.

**The limit.** Two branches gated before either merges both pass. Merging the second without a
re-gate on main's new tip would still leave one name for two trees. Merging main into a branch
before it lands, which the fleet already does, closes that gap.

**Why tests count.** An app runs the lib's own `test.sh` and `*-test.sh` from its vendored copy
(gate step 9 proves that path), so two copies with different suites are two different trees.

**Rising means `sort -V`.** Serials compare as numbers, so `.10` follows `.9`. The fleet check still
compares with a string `<`, which would order `.10` before `.9`. No day has needed ten serials, so
that is left as it is and named here.

**This change takes 2026-10-24.** The bump re-stamps every header, and no body changes. Every
project reads STALE in the fleet check until it re-vendors, which is the usual re-vendor round
after a standards merge. The bump does not touch `LIB_FILES` or arm `cleanup.sh` (`ROLLOUT.md`).

### test-scratch-lanes-carry-a-kind-lane-label

*2026-10-24 — The deploy-lib suite's scratch directories stay in /srv/worker-scratch and carry a kind=lane label*

**Why they stay there.** card 499's lint (block 5) will refuse an unlabelled directory under `/srv/worker-scratch`.
Moving the directories to `TMPDIR` would avoid the rule, but neither can move. The suite's work directory
must sit under a root-owned 755 chain: `summary.sh`'s guard refuses `/tmp`, because everyone can
write there, and `/run` is `noexec`. Gate step 9's app-owned copy stands in for an app's tree, so it
sits under the same non-world-writable parent, and its refusals name the app-owned file as an app's
would.

**The label.** Of the label forms the lint accepts, a directory with no PR takes the `kind=lane` form:
`kind=lane`, `card=537`, `owner=${FLEET_SCRATCH_OWNER:-pv}`, with no `keep=`. A `repo=`/`pr=`
label would be refused without a real PR, and `kind=test` or `pr=none` are refused outright.

**The limit.** The reapers select by `repo=`/`pr=`, so a directory that leaks past the suite's EXIT
trap is not reaped automatically. It shows up as labelled lane work, owned by pv, for a person to
remove. A label with no `keep=` changes nothing in the deploy's own `cleanup_lanekeep` walk.

### gated-takes-a-callers-base-and-ci

*2026-10-25 — gated takes a caller's base, ci evidence and refusal route*

**Card 684.** Ghie decided on 2026-10-24 that deploy-on-merge requires the browser tests: a head
deploys from main only when every row its test scope owes is green, the same rule a hand deploy
follows. Ghie Writes' `--from-main` judge read ci alone and recorded "e2e not read". Card 614 will
roll deploy-on-merge out to every app, so the rule stays in one place, `gated()`, and the judge
calls it instead of keeping its own copy.

The rule is the same; only what the judge reads from differs. So `gated()` gains three optional
inputs, each unset by every existing caller, which keeps today's behaviour and today's sentences:

- `GATE_BASE`: the live commit the test scope is read against. `test_scope_of` otherwise takes the
  checkout's HEAD. A deploy-on-merge judge reads from root's mirror, and a bare mirror's HEAD is the
  merge itself, which would make every diff empty and every scope UI. The caller passes its own
  record, which it has already proved is the live commit. `test_scope_of` still checks it: a base
  that is empty or not a full 40-hex sha, not an ancestor of the commit, or the commit itself reads every
  path as UI, because a base the caller got wrong must never make a diff look docs-only.
- `GATE_CI_BY`: the caller's own ci evidence for the commit, such as Ghie Writes' GitHub Actions ci
  for the exact head. It fills only an absent ci row, never a red one, matching the rule that red
  wins. It never stands in for e2e: GitHub e2e evidence keeps its own root-owned route
  (`github_e2e`). The label is printed in the verdict and in GATED, so DONE says what was read.
  `GATE_CI_BY` is the caller's route, not the lib's: Ghie Writes' `--from-main` judge already read
  GitHub ci before card 684, and the lib only carries that evidence through, so card 352's rule
  that the lib's own GitHub route stands in for e2e "never for ci" still holds.
- `GATE_ROUTE`: the second half of the not-green refusal. The default names `--gated-by-hand`,
  which a deploy-on-merge judge cannot take, so that judge says what to do instead.

**The limit.** The no-ledger refusal still comes first whenever a row is owed. A judge whose ci
came from GitHub and whose e2e would come from GitHub refuses when the box has no ledger file at
all; every deploying box has one.

### a-linked-worktree-is-kept-never-removed

*2026-10-25 — The after-deploy cleanup keeps every worktree reached through a link and never removes it*

**What went wrong.** Card 676 (#63) made the root-owned check look behind a worktree that git lists
by a link path, but left a clean linked worktree removable. `git worktree remove <link>` deletes
the files in the real folder and then fails on the link itself ("Not a directory"). The summary
then said `kept 1 (remove)`, while the folder had been emptied: a report that is not true (C9).
The same comparison by text also missed a process in the real folder, since a process's working
directory always reads as the real path (card 677).

**The rule.** `cleanup_worktree` reads the worktree's `realpath -e` (pinned, as `find` is) and runs
the process, mount, root-owned-file and ignored-`.env` checks on that real path. When one refuses,
its reason is reported and nothing more is printed. When all pass and the real path differs from
the path git lists, because the worktree or a folder above it is a link, the worktree is kept with
the reason `link`, and the summary prints one line:
`kept <link> -> <real>: linked worktree, not removed; remove by hand with: git -C <repo> worktree repair <real> && { [ ! -L <link> ] || unlink -- <link>; } && git -C <repo> worktree remove <real>`,
every path quoted with `printf %q`, so a space or a shell character in a path cannot widen the command.
Just before it, the ignored paths `worktree remove` would delete are previewed and counted (S7):
a read-only `ls-files -o -i --exclude-standard --directory` with `core.fsmonitor` forced off prints
the count and the first five, or `0 ignored paths`; when they cannot be listed, no line is printed.
When the real path cannot be read, the worktree is kept with the reason `realpath`. A mount source
is compared both as written and as its own `realpath -m`.

**Why disk stays watched.** The scratch reaper (W10) still lists and reports these trees, so a kept
linked worktree does not grow unseen; removing one is a human step.

**Why that sequence.** Tried on git 2.39 against a worktree moved and linked back:
`worktree remove <link>` and `worktree remove <real>` both emptied the real folder, dropped the
record and failed on the link ("Not a directory"); `rm <link>` then `worktree prune` dropped the
record but left the folder. Repairing the record to the real path first, then unlinking the link,
lets the ordinary `worktree remove <real>` end clean: no record, no link, no folder. It is never
run with `--force`, so a tree with modified or untracked files still refuses and is left whole, its
record now naming the real path. Ignored files do not make it refuse: git deletes them with the
tree. An ignored `.env*` is held back by the `envfiles` check, which runs first, so no line is
printed for a tree carrying one; any other ignored file is still deleted by the printed sequence,
which is why it is previewed and counted first.
Under a linked parent folder the `[ ! -L <link> ]` test skips the unlink, and the parent link stays.

**The limit.** The cleanup only prints the sequence; a person runs it.

### every-worktree-git-call-forces-fsmonitor-off

*2026-10-25 — Every git call the cleanup makes in a worktree forces core.fsmonitor off*

**Card 694.** A worktree belongs to the app user, and its config can name a program as
`core.fsmonitor`. Card 677 forced that setting off on the preview's `ls-files`, but the dirty
check's `status --porcelain` and the `.env` probe's `ls-files` still read it. Probed on git 2.39.5
in a throwaway container: with a worktree-only `core.fsmonitor` naming a script, a plain `status`
and a plain `ls-files -o -i` each started the script, and with `-c core.fsmonitor=false` neither
did. So every git call the cleanup makes through `WT_GIT` now carries the override, and the rule is
one sentence to audit: a `${WT_GIT-}` line without `-c core.fsmonitor=false` is a bug.

**`-C` comes first.** The seam is `WT_GIT="git-as <app>"`, and every other `git-as` call in the
library is `git-as <user> -C <tree> ...`; `test.sh`'s fake checks the tree's owner only when `-C`
follows the user, as the real one does. The preview's call put its options before `-C`, so it now
puts `-C` first like the other two.

**Why `ROLLOUT.md` names the seam's value.** Root runs the deploy. With `WT_GIT=git`, root's git
refuses a worktree root does not own (`fatal: detected dubious ownership`, exit 128, probed the same
day), `status` fails, and `cleanup_worktree` keeps the tree on its `status` line. Nothing is lost,
but no worktree is ever removed, so a project that forgot the value would look armed and reclaim
nothing.

**The limit.** `${GIT} worktree remove` does not pass through `WT_GIT` and is not changed here.
It runs a `status` of its own inside the worktree, and in the same probe a plain `worktree remove`
started the worktree's fsmonitor script while `git -c core.fsmonitor=false worktree remove` did not.
That call is left to its own card, as are the `status` calls in `preflight.sh` and `compose.sh`
(in `ROOT`) and in `ledger.sh` (the gate's tree, at gate time), none of which force it off.

### the-gate-runs-once-after-review

*2026-10-25 — The full gate runs once per pull request, on the final commit, after the adversarial review*

**What went wrong.** W2 put the gate before the adversarial review. Every finding the reviewer
returned meant a fix commit and another full gate run, and on 2026-10-25 the VPS gate queue held
runs for 20 to 55 minutes. With two review rounds, a pull request would wait in that queue three
times for the one result that counted.

**The rule (Ghie, 2026-10-25).** Self-review, then the adversarial review, then the full gate once
on the final commit; only a green row on that head lets the pull request go ready. While building
and fixing findings, the builder runs narrow checks (the changed file's own suite, a lint, a probe)
and quotes their output, so the reviewer judges evidence, not a claim. The gate reruns only if it
fails on that commit; any commit after it is a new final commit, which needs its own gate run. A
fix after a red gate goes back to the reviewer for that diff before the gate reruns.

**What stays.** T1's scope: a docs-only change needs no test run, so it has no gate step; a
script-only change runs its own small suite. The reviewer is still never the builder.

**The option not taken.** Gating every fix commit "to be safe". The reviewer reads the diff either
way, and only the final commit can merge, so earlier gate runs prove nothing that ships.

### gate-run-exports-one-sha

*2026-10-25 — Root gates run from a hash-verified export of one sha*

Root ran an app's scripts/check.sh, scripts/e2e.sh and docker compose straight from an app-owned
worktree. bash reads a script as it runs and compose re-reads its files, so the app user could
rewrite either before or during a run and have root execute it; that undid the root-owned env copy
(card 716) and is a root escalation. A commit landing mid-run could also earn a ledger row for a sha
that never ran (card 717).

A gate now runs only through `scripts/gate-run.sh <app> <sha40> <script>`. The entry copies
scripts/lib/gate and scripts/lib/deploy blob by blob from the box clone's origin/main, with
fleet-deploy's clone_lib checks, and execs that copy. It takes an explicit 40-hex sha and fetches it
from GitHub, and only from GitHub, so git hashes every object; an unpushed sha is refused. The
objects land in the run's own `repo.git`, which borrows root's mirror through alternates (root writes
the mirror's literal path, and only when the mirror's objects, every parent and everything beneath
them are root's alone, with no link), so the
mirror keeps holding main only, as fleet-deploy-on-merge requires; origin/main comes from GitHub in
the same fetch, never from the app's repo. Every entry is judged before a byte is written (links,
submodules, odd paths, compose include and extends file, a committed .env), and the tree is written
by root into /run/<app>-gate/<id>, after a check that /run has twice the tree's size free.

Scripts, compose files and env files are read from there only. The gate script runs under `env -i`
from `cd /`, with the existing ledger seams pointed into the run: GATE_LEDGER at `<run>/status` and
the CI_GIT, CHECK_GIT, E2E_GIT and GATE_LEDGER_GIT seams at `repo.git` with the exported tree, so
the deploy lib's own record rules (75 not recorded, rc 0 needs suite-passed) apply unchanged. After
the run gate-run re-hashes the tree against its manifest; a changed or added file means rc 1. Then
`<run>/status` must hold exactly one row, for the exported sha and the script's kind: zero rows, two,
or another sha's row is refused with no ledger row at all, and a row whose rc differs from the
script's real exit is written as rc 1. Only then does it append to the real ledger. A deliberate red
proof (rule 20) passes `--ledger <file>`, refused unless the file is named `*ledger*` and it and its
directory chain are root's alone, so its row never reaches the real ledger. `env -i` drops a
GATE_LEDGER the caller set, so a set GATE_LEDGER without `--ledger` is refused rather than letting
that proof's row land in the real ledger.

Compose goes through `$GATE_COMPOSE`, which runs docker compose with the tree as project directory,
the deploy compose policy over the tree's files, and a root-written override that makes every tree
bind read-only and lays the build dirs over each service that mounts the tree. Both its `config
--format json` renders take `--profile '*'`, as the deploy policy does, so a service behind
`profiles:` gets the override and the check too; a `-f`, `-p`, `--project-directory` or `--env-file`
in any spelling after the leading options is refused, because compose would still read it. A
subcommand's own `-f` or `-p` (logs, rm, run) is therefore spelled long. The config is checked
before every call: a read-write bind under the run, a bind that is neither in the run nor exactly
one build dir, a build context outside the run, or a volume or network whose name is
outside the gate's own project (so `down -v` cannot reach production's) is refused. Every `-f` file,
whatever its name, is checked for `include:` and `extends.file`. The gate grants no extra binds, so the
deploy policy's /etc/fleet/app-binds list is not read. composer, npm and vite run as the app uid
(`--build`, `run --user <uid>:<gid>`) in /var/tmp/<app>-gate-build/<id>. Both of those directories
are root's, 0755; root creates each build dir in `<id>` and hands only it to the app. Docker follows a
bind source that is a symlink, and a check of the link alone races the app; ownership closes it,
because the app cannot rename or replace an entry in a directory it cannot write. Before every compose
call each build dir is still checked (not a link, the app's, in root's `<id>` in root's parent) as a
backstop. Root never executes from them; at cleanup the app uid empties each one, then root removes the
empty directories.

Not closed: the sha's own code still runs as root, so review remains the guard on what a commit
contains; the app-writable build dirs can still fake a result, but cannot reach root; host steps
other than docker still run as root (backlog 720). The export-tree block is now one lib file;
fleet-deploy and fleet-deploy-on-merge are installed under /usr/local/sbin and still carry their own
copies until a packet makes them source it. Rejected: git archive through git-as, whose bytes
nothing ties to the sha; and a pack route from the app user, which gate-once makes unnecessary.

### a-worktree-whose-git-config-names-a-filter-is-kept

*2026-10-25 — A worktree whose git config names a filter is kept, and every status forces fsmonitor off*

**Card 714.** Card 694 left three gaps, each a program a tree's own git config can make git run.

**`worktree remove`.** Root's `${GIT} worktree remove` runs a `status` of its own inside the
worktree, which started the tree's `core.fsmonitor` program, and that `status` refreshed and wrote
the index, which fired `post-index-change` as root from a `core.hooksPath` in the tree's
`config.worktree` (it outranks the fleet's global one) or from `.git/hooks` (ES #70's review). It
is now `${GIT} --no-optional-locks -c core.fsmonitor=false worktree remove`, options after the
seam as every other `${GIT}` call puts them; both reach the inner `status`. Probed on git 2.39.5
with a script for every hook git names, in both places: without `--no-optional-locks` only
`post-index-change` ran, and with it none did.

**The other `status` calls.** `preflight.sh`'s two read `ROOT`, the app's checkout, which the app
user can configure; `compose.sh`'s reads the same tree as the app user; `ledger.sh`'s two read the
gate's tree, which the developer owns. A non-root user can set `core.fsmonitor` in each, so all
five force it off. None was safe without it. All five already pass `--no-optional-locks`, so none
writes the index or fires a hook; the `.env` probe's `ls-files` never writes the index.

**Filters.** A `filter.<name>.clean` or `.process` program is run by `status` (and by `worktree
remove`'s inner `status`) on a tracked file whose stat changed, with fsmonitor off too (probed on
git 2.39.5 in a throwaway container). No single `-c` turns every filter off. So `cleanup_filters`
reads `git config --show-scope --get-regexp '^filter\..*\.(clean|process)$'` through `WT_GIT`
before `status`, and again just before `worktree remove`; a match in any scope but `system` (which
only root can write) keeps the tree as `filter`, and a failed read keeps it too. `diff.*.textconv`
is not checked: the same probe showed `status` never runs it. The pattern is `.*`, not `.+`: a
filter may have an empty name (`[filter ""]`, selected by `* filter=`), which `.+` missed while
`status` and root's `worktree remove` both ran it (ES #70's review).

**The limits, plainly.** The read is not atomic with the git call after it: an app that writes a
filter in that instant still has its program run, by `status` as its own uid through `git-as`
(no escalation), or by root's `worktree remove` in the shorter window the second read leaves. A
submodule's own config is not read, and `status` recurses into submodules; `worktree remove`
refuses a tree with submodules. A box whose app-user global config names a filter (git-lfs, say)
keeps every worktree as `filter` until that changes. The hook probe covers git 2.39.5 only: a
later git that runs a hook from `worktree remove` itself, or from a `status` that takes no locks,
would reach root again. The `status` calls in `preflight.sh`, `compose.sh` and `ledger.sh` read
no filter guard: a filter that `ROOT`'s or the gate tree's own config names still runs there, as
whichever user that call's git runs as. A test that set one in `ROOT` saw the deploy's own checks
run it before the cleanup began.

**The rest of the library.** Its other git calls (`rev-parse`, `merge-base`, `branch -r`,
`cat-file`, `show`, `fetch`, `worktree list`, and the commit-to-commit `diff`s in `resolve.sh` and
`ledger.sh`) never read a working tree, so fsmonitor and filters never start; they are unchanged.

### grep-q-reads-a-here-string-not-a-pipe

*2026-10-25 — grep -q never reads a pipe; a guard that must fail closed reads all its input*

Under `set -o pipefail`, `<writer> | grep -q <pattern>` can give the wrong answer. grep -q exits at
the first matching line; if the writer then writes again, it gets SIGPIPE and exits 141, and
pipefail makes the whole pipeline fail. A match then reads as a miss, and a negated check
(`! ... | grep -q`) passes. All it takes is one more write after the matched line. Output past the
64 KiB pipe buffer does that every time. A short multi-line output does it now and then, because
bash's printf builtin may write a few lines in several calls: on the VPS's bash 5.2.21, case 30 of
gate-image-tags-test (577 bytes) went out in 7 writes with the match in the 6th, and the old pipe
missed it about once in 3000 runs (card 730).

So a guard that must fail closed reads its input fully: keep the pipe and drop -q
(`<writer> | grep <pattern> >/dev/null`). grep then reads to the end, so the writer never takes
SIGPIPE, and nothing touches disk. A here-string is no cure for such a guard: bash 5.2 keeps one
larger than the pipe buffer in a temp file, and with the temp dir full it prints "cannot create temp
file for here-document", grep reads nothing and the guard reads a miss (card 745, ES #83 review).
A here-string (`grep -q <pattern> <<<"$text"`) is safe only when its failure fails closed or its
input is small. The test helpers keep it, `matches` in the deploy lib's test.sh too: there a failed
here-string is a FAIL. A reader that consumes all its input (`grep -c`, `wc`, `sort`, `sha256sum`)
is safe in a pipe, and so is `head -n 1 | grep -q`: head has written its one line before grep can
match it. Cards 704, 730 and 745.

The same holds for any reader that quits before the end of its input: `grep -m1`, `head`, `sed q`.
Its writer still has bytes to write, takes SIGPIPE, and under pipefail the pipeline fails with 141.
In `deploy_app_env_value` (the deploy lib's compose.sh) a key on line 1 of a .env past 64 KiB was
printed right, yet the read failed. The fix keeps the pipe and makes every stage read to the end
(`grep "^KEY=" | sed -n 1p | cut -d= -f2-`). A here-string is no cure there either: with the temp
dir full it reads as an empty value, which looks like a missing key, and the function promises never
to guess a value. Card 934.

### the-hook-bypass-scan-has-one-copy

*2026-10-26 — The hook-bypass scan has one copy, here, run against an app root*

Card 746 (S1). `scripts/hook-bypass-scan.sh` and its cases, `scripts/hook-bypass-scan-test.sh`, are lifted from Memento at 466b957 (its scan was Fineprint's, widened with the routes this repository's deploy-library suite scan names; Fineprint keeps an older copy). Like `decisions-check.sh`, an app runs it from the central checkout against its own root, through its gate: `HOOK_BYPASS_GIT="$GIT" bash <standards>/scripts/hook-bypass-scan.sh <app-root> [<skipped path>...]`. Exit 0 clean, 1 with one line per finding, 2 when nothing was judged. This repository's gate runs it over its own tree and runs its cases in step 2. Apps move to this copy, and delete theirs, in follow-up cards; until then their own copies are findings when this one scans them.

**What is skipped, and nothing else.** Every file git lists under `docs/`, in every app. The scanner itself, by its resolved path, since it names every route; an app's own copy of it is judged. And each path the caller names after the root, exact (never a directory or a prefix), skipped whole. The skips are arguments, not a file the scanner reads: the smallest form, in the one line of the app's gate that a reviewer already reads, with no file format to validate. This repository skips seven: `CHANGELOG.md`, `ENGINEERING-STANDARDS.md` and `ROLLOUT.md` name the routes in prose, and `scripts/gate-run-mutants.txt`, `scripts/gate-run-lib-run-mutants.txt` and `scripts/hook-bypass-scan-mutants.txt` are test data, mutant rows that rewrite the root gate's `env -i` lines or the scanner's own (advisor ruling, card 746). The seventh, `scripts/lib/deploy/test.sh`, came with the `env -u` rule below: its `git-as` shim runs git as another user with HOME unset on purpose, and the deploy lib changes only with a VERSION bump. The skip is temporary: card 759 reworks that shim to keep HOME out without `env -u HOME`, and then the skip is dropped. It was deferred past the 2026-11-02 lib version (card 863, which changed no shim); its trigger is now the next deploy-lib version change that touches `test.sh`'s `git-as` shim, or card 759 itself, whichever comes first. A path git lists that is not in the root (and is not a symlink) means git listed another tree, so the scan exits 2; an unstaged delete of a tracked file does the same until it is staged.

**Three passes: Memento's two and one for root (advisor ruling, card 746).** `-e HOME=` or `--env HOME=` after the word `docker run` or `docker compose run`, before that command ends or a `$(` or backtick opens; `git config --get core.hooksPath` with nothing after the key but a command end; and `env -i`, assignments, exactly `HOME=/root`, assignments, then any command word in the same command, which hands root back its own home and so its own hooks. Any other HOME value or a suffix on it, a second `HOME=`, one after the command word or in a later command, a separator before the command, `env` without `-i` or no `env -i` at all stays a finding. **The gap this pass leaves:** the scanner cannot know who runs a line, so a non-root user running `env -i HOME=/root git commit` on the Pi, where the fleet hook lives in `~/.gitconfig`, would drop the hook and pass this scan.

**One deliberate difference from this repository's suite scan, in the short `-n` rule only.** After `commit` or `merge`, quoted or not, the rest of the logical line is judged up to a command separator (`;`, `&` or `|` outside quotes; the `&` of `>&`, `<&` or `&>` and the `|` of `>|` are redirections), and a quoted string holding a blank or a shell operator is blanked to one word. So a dash-n inside a `-m` message or after `&&` is not a finding here. Everywhere else the scan matches the suite scan or is wider (comment lines are judged, the hooks key in any case).

**Two rules new in this copy (the advisor's review of 466b957).** An empty quote pair, `''` or `""`, splits a word for nothing: ``git c''ommit -n`` is a commit with the short flag, and `core.hooks''Path` is the hooks key, yet both got past every text rule. Each pair is now dropped from a line before anything is judged, even inside the other quotes, which can only add findings. The cases therefore hide their own routes with a `@` that the fixture writer drops, never with a quote pair. And the read pass now needs `--get` as its own word: `git config --unset --no-get core.hooksPath` unsets the key, and was found only because the read pattern happened to need two dashes before `get`.

**Bash drops quotes and backslashes inside a word, so the scan reads words as bash does (the advisor's review of 9ac4ffa).** `--no-"verify"`, `HOME\=/tmp`, `GIT_CONFIG_"GLOBAL"` and `commit"-tree"` are the routes, yet each passed. Every rule but `-n` now also judges a de-quoted copy of each line: each `"`, `'` and `\` removed, and the `$` of `$'…'` or `$"…"`. `-n` stays quote-aware, so a `-m` message is still no flag, but a quoted string with no blank or shell operator in it joins its word as bash joins it (`-"q"n`, `$'-n'`, `c"ommit"`), unless it opens the value of `-m` or another value option; a backslash outside quotes keeps the next character (`-\n`); and a redirection after `commit` ends the word (`commit>/dev/null -n`). `HOME+=` and `XDG_CONFIG_HOME+=` count as `=`. `scripts/hook-bypass-scan-mutants.txt` holds a mutant for each rule, pass and anchor and for the de-quoted copy. **The limit left:** the scan reads text, not values, so a route built from a variable, an alias or a function (`${v:-commit}`, `alias c=commit`) passes it. Nor does it join strings: Python's `"--no-" "verify"` or JavaScript's `'--no-' + 'verify'` is two strings to it, and passes.

**A home taken away, or set by a builtin, is another home; an include key is the hooks key (the advisor's review of c0a845a).** `unset HOME`, in any of its forms, and `env -u HOME` (`--unset`, glued, after other options) drop the home git reads `~/.gitconfig` from, as `HOME=` replaces it, and the same holds for `XDG_CONFIG_HOME`. `HOME[0]=`, `read` (any options, any of its names), `readarray`, `mapfile`, `printf -v`, `declare`, `typeset`, `local`, `export -n`, `getopts`, `wait -p`, `for` or `select` over the name, a `coproc` named it, and `let` or `(( ))` that sets it, are findings too; a longer name (`MY_HOME`, `HOMEDIR`), a read of `$HOME` and a plain `export HOME` are not. `git -c include.path=`, `--config-env=include.path=` and `includeIf.<cond>.path` load a file that can set `core.hooksPath`, so they are findings in any case. `env -i` (or `-`, or `--ignore-environment`) is a finding only with a git word next, after its assignments: git, a path ending in it, or `"$GIT_BIN"`. The deploy lib runs `env -i` with no home before python3, bash and `"$@"` on purpose, so **the gaps this leaves**, pinned as passing cases, are `env -i … bash -c 'git …'`, a shell or script that runs git, and `env -i … "$@"` as in `scripts/lib/gate/run.sh`, where the caller decides whether git runs; the root pass above still passes `env -i HOME=/root`. A nameref (`declare -n r=HOME`, `local -n`, `typeset -n`) is a finding too. **Known limits, for card 747:** `exec -c git`, which clears the environment; `env -i` before `nice`, `timeout` or `sudo` and then git, the same wrapper family as `bash -c`; `-c 'includeIf.onbranch:a|b.path=…'`, as the rule stops reading at the `|`; and `(( ++HOME ))`.

**The long flag is each prefix git takes for `--no-verify`, whole (card 928).** The rule was any `--no-ver…` text, so `--no-verbose`, a `wget` argument in a compose healthcheck, was a finding. It is now `--no-v`, `--no-ve`, `--no-ver`, `--no-veri`, `--no-verif` or `--no-verify`, ended by anything but a letter or a dash, in the as-written and the de-quoted copy. Git 2.54 in a throwaway container: for `commit`, `merge`, `push` and `rebase`, `--no-v` to `--no-ver` are refused as "ambiguous option: no-ver (could be --no-verbose or --no-verify)" and `--no-veri` is taken; `git am`, which has no `--verbose`, takes `--no-v` and `--no-ver` as `--no-verify`, so the short ones stay findings. `--no-verb` and `--no-verbose` are never `--no-verify` and pass, and so does merge's `--no-verify-signatures`, which checks signatures and runs no fewer hooks.

**ANSI-C strings are decoded (review round 1 of cards 928 and 929).** Bash reads `$'\x2d-no-verify'` and `$'\055-no-verify'` as the long flag, and `$'-\x6e'` or `$'-\156'` as the short one, yet each passed: the de-quoted copy only drops the `$` and the quotes. Each line is now judged twice, by every rule and the `-n` rule, as written and with each `$'…'` decoded, and a finding in either copy is a finding (review round 2: decoding alone let a stray `$'`, as in `grep -q '^ok$' f && git commit --no-\verify`, open a string bash never sees and hide the rest of the line). In the decoded copy `\x` (one or two hex digits), `\u` (one to four), `\U` (one to eight) and octal (one to three digits) escapes become their character, as `$'\u002d'` is a dash; a quote, a blank, a control or non-ASCII character, a letter escape (`\n`), and `\c` with the character after it each become one `_`, so `IFS=$'\n'` and a `-m $'a\nb'` message are still no flag. The copy as written still reads `$'\c--no-verify'` as the long flag: a false finding, never a miss. `$"…"` is read as `"…"`, as before.

The mirror pass for a read-only git under an isolated home (card 929) has its own decision: the-mirror-pass-reads-its-own-arguments.

### t9-follows-the-deploy-lib

*2026-10-26 — T9's check follows the shared deploy lib*

Apps no longer vendor the deploy lib: their gates source `${DEPLOY_LIB}/ledger.sh`, with `DEPLOY_LIB` pinned to `/srv/engineering-standards/scripts/lib/deploy` by the app's own `scripts/lib/gate/deploy-lib.sh`. `gate-image-tags.sh` followed only sources inside the app tree, so every bare `docker compose` call below that source line came out unjudged and the check went red. Reflection's browser gate moved its ledger arm below such a call to get past it, which card 717 (arm before anything runs) forbids.

The check now resolves a source path that starts with `$DEPLOY_LIB/` or `${DEPLOY_LIB}/` against `scripts/lib/deploy` of the standards clone the check itself runs from, and only on positive proof that the gate pinned it there. Proof is two things. First, the chain of files the gate sources, above that line, sources the app's `scripts/lib/gate/deploy-lib.sh`, and that file's first code (comment lines aside, whitespace normalised, nothing else) is exactly the pin block every app carries: `DEPLOY_LIB_CLONE` and `DEPLOY_LIB` set to the standards clone, then the test seam that points `DEPLOY_LIB` at `$DEPLOY_LIB_TEST_CLONE` only inside the guard that requires `DEPLOY_LIB_HARNESS=deploy-lib-test` and a non-root user. The guard refuses the seam for root, who runs every real gate, and a non-root run cannot write a ledger row a deploy trusts (the ledger is root's, mode 644). A non-root gate that sets both names itself would still get a stand-in lib, so its compose calls could build over the production tag while the check judged the real lib; that is why a write to either name taints the chain (below). Code before the block (a wrapping `if`, a `return`) breaks the match. Second, no file in the chain, the helper's rest included, mentions `DEPLOY_LIB`, `DEPLOY_LIB_TEST_CLONE` or `DEPLOY_LIB_HARNESS` except as a plain read, `$NAME` or `${NAME}`. Any other use (an assignment, `export`, `read`, `eval`, a nameref, `unset`, `exec {DEPLOY_LIB}<`, `${DEPLOY_LIB:=}`, a `-e DEPLOY_LIB=` argument) leaves every `$DEPLOY_LIB/` line of that gate script unjudged, wherever it sits in the chain, because a function or a loop makes "below the line" meaningless. Each name is matched as a whole token, so `GATE_DEPLOY_LIB_SUITE` does not count. `DEPLOY_LIB_CLONE` does not either: outside the seam branch nothing derives `DEPLOY_LIB` from it, so a write moves only the clone `deploy_lib_ready` inspects, never the lib a gate sources. Comments are not exempt: telling a comment from code needs a shell parser, and an `eval`'d string can turn a `#` line back into code.

Round 2 enumerated assignment forms instead; review found nine it missed (another sourced file, `eval`, `IFS= read`, `if X=`, an export list, a nameref, `while read`, an inherited value), so the enumeration was removed. What this still cannot see is a name built at run time (`eval "DEPLOY_""LIB=x"`, `printf -v "$n"`), and a helper sourced inside a branch that does not run; both need a shell evaluator, not a text check. The scan also reads raw text with no eval, so a name split before the shell joins it passes too: a quote (`DEPLOY_LIB_HAR''NESS=`, `DEPLOY_L''IB=`, which passed before this change as well), a backslash (`DEPLOY\_LIB_HARNESS=`), a line continuation (`DEPLOY_LIB_HAR\` then `NESS=` on the next line) or a positional parameter (`$1DEPLOY_LIB_HARNESS=`). Normalising the text before the scan is backlog 761.

A followed file is accepted only when its fully resolved path (`readlink -f`, so a symlink inside the lib counts by its target) lies inside the lib's physical path (`pwd -P`). Only a path that came through `$DEPLOY_LIB/` is held to the lib; a literal path into the lib, or another variable whose rest happens to land there, is judged by the app-tree rule and stays unjudged. A copy of the check with no `lib/deploy` beside it reads no `$DEPLOY_LIB/` path at all.

Cases 65 to 81 in `gate-image-tags-test.sh` hold each part; the mutant sweep is in the PR's commit message.

### mutant-sane-before-red

*2026-10-26 — A mutant is checked before its red is believed*

A deletion mutant can go red for a reason that has nothing to do with the guard it removed, and the
red then reads as proof. Three of these have happened: deleting one line inside an if-block left the
script unparseable, so every case failed on a syntax error; a mutant copied without its exec bit
failed on "permission denied"; and a stale sed range removed more lines than the one under test.
`scripts/mutant-sane.sh <original> <mutant> [<from>[-<to>]]` refuses each of these before a sweep
trusts the red, and also refuses a mutant that is not a regular file on disk (a FIFO or a `<(...)`
path is read once, so a multi-case suite sees it empty on every later case) and one identical to the
original.

Each check looks removable and is not. The mode comparison looks redundant when a sweep copies with
`cp -p`, but a hand-made mutant is often `sed ... > copy` and loses the exec bit. The parse check runs
only when the original has a bash or sh shebang, because other files are not bash and would fail it
for no reason. The exact-deletion check compares bytes, not "some line went missing": with a range,
the mutant must equal the original with exactly those lines removed (and the range must lie inside
the original), and without one, `diff` must show one removed line and nothing added or changed.
A symlink is refused, not followed, for the original as well as the mutant: `/dev/fd/N` is one, and it
names whatever descriptor N holds in the process that opens it, so a case's child can read something
else, or nothing. `[ -L ]` looks at the last name after the kernel has resolved `//`, `..` and every
symlinked directory before it, so `//dev/fd/N`, a `..` route and a link to `/dev/fd` are all caught.
Resolving first (`realpath -e`, `readlink -f`) would not do: in the checker's own process it turns
`/dev/fd/N` into the file N holds there and passes it. A link a sweep made to a good file is refused
too, which costs nothing, because sweeps write real files. A hardlink is a regular file and is judged
by its bytes: one to the original is byte-identical, so it is refused.

A replacement mutant, `<line> --replaced-with <text>`, must equal the original with exactly that line
swapped for exactly that text, matched byte for byte, so `&` and backslashes mean themselves; the
line keeps its newline or its lack of one, so a sweep that adds a final newline is refused. Text with
a newline is a usage error, since it would swap one line for several. Text equal to the line's own is
refused as byte-identical, and a line past the end is refused before the comparison, which would
otherwise accept text appended to the file. Both forms count lines as awk does, so a last line with no
newline counts and may be deleted. `scripts/guard-mutants.sh` runs the check on every mutant it writes, after
its own `bash -n`, which stays a separate outcome: it parse-checks any target `bash -n` accepts,
including sourced libs with no shebang that this check skips. A refused mutant is never counted red,
and the summary line only gains a last field, so anything reading the older fields still matches.

It cannot see a deleted `exit` after which the script still prints the message a suite greps for:
the mutant is sane and the suite is weak. Suites assert the exit code as well as the text.

### fleet-versions-reads-app-owners

*2026-10-31 — The fleet check reads its projects from app-owners*

Card 609 retired the vendored `docs/STANDARDS.md` and card 623 the vendored `scripts/lib/deploy/`, and the fleet check still found projects by those two files. By 2026-10-31 it reported 11 of 11 projects needing attention: nine apps it could no longer find came out UNLISTED, and the standards health row had been red for 27 days with nobody reading it, because a row that is always red says nothing.

The projects are now the first column of `/etc/fleet/app-owners` (blank and `#`-led lines are notes, an unterminated last line counts), the registry every fleet tool already uses to say which apps exist. Walking `/var/www` for markers was removed as a way to find projects: it found a project by what it vendored, and the fleet has stopped vendoring. The UNLISTED row still walks the root, now asking "is this repository in the registry?", so a new repo that skips the registry is still named. `STANDARDS_APP_OWNERS` overrides the path for the test; `STANDARDS_PROJECTS` still wins over both.

A registry that is missing, not a regular file, or lists no app makes the check exit 2 with a message: zero projects is never a clean fleet (C9).

A listed app with no `docs/STANDARDS.md` and no `.claude/rules/standards.md` reads `retired (609)` whether or not it vendors a deploy lib, and counts as fine, but only when the directory is a checkout (it has a `.git`): an empty directory would otherwise read retired and the fleet clean. A left-behind link is still HALFRETIRED. A listed name with no directory, a directory with no `.git`, or a name that is `.`, `..` or contains `/` (which would point the check at the root, its parent or a nested path) is MISSING, since nothing there could be checked, and gets no deploy-lib row.

An app with `scripts/deploy.sh` and no `scripts/lib/deploy/` reads `shared` (lowercase, so the watchdog's ALL-CAPS parser ignores it) when its `scripts/lib/gate/deploy-lib.sh` has the exact line `DEPLOY_LIB=<canonical>/scripts/lib/deploy`, the pin every de-vendored app carries; the version shown is the canonical clone's, because that is the lib the gate reads. Without that line it is still MISSING. An app that still vendors the lib (health-tracker until its #154) keeps the byte and VERSION comparison even when it also carries the pin, so its STALE row stays.

### ghie-acknowledges-important-reports

*2026-11-01 — Ghie acknowledges important reports*

On 2026-11-01, in the advisor session, Ghie asked for this rule in their own words: "you know that i can not always read all your messages. Good that you requires recognition from me about important things, this should be a fleet rule from now on". That session had been holding one report at the top of every reply until Ghie answered it, and Ghie wanted every session to do the same.

The reason is the hooks bypass found on the dev box on 2026-10-25. It was written into a merge-order file and stayed there for four days; it reached Ghie only when it surfaced again on 2026-10-29. Nobody hid it, and nobody delivered it either: a line in a file, a handoff or a journal is read by whoever opens that file, and Ghie does not open them. So W11 says a report Ghie must see counts as delivered only when Ghie acknowledges it in their own words, and the session keeps it as the first sentence of every reply until then. The acknowledgement (date and Ghie's words) goes in the session's fleet-docs journal page, `docs/journal/<date>-<session>.md`, and the daily review reads those pages: a security finding or incident with no acknowledgement line is the finding. Nothing checks this mechanically yet; `ROLLOUT.md` carries it as open work.

Delivery has an owner. A session that receives such an item from a worker or a peer owns its delivery, so the item cannot fall between the one who found it and the one who talks to Ghie. A session Ghie is not talking to hands the item to the session Ghie does read, the advisor, which then holds it at the top of its replies. An acknowledgement says only that Ghie has seen the item; it is not approval of the step, and W3 still decides who merges.

W11 covers three kinds only: a security finding, an incident (a site down, data lost or wrong, a guard bypassed), and a blocked step whose wait does harm, such as a security fix waiting for a merge or an install, or a site still down. A routine PR waiting for merge and a routine approval are not covered, nor are ordinary questions and decisions. An S8 advisory that a session already closed under W3, with a dependabot-only merge, goes in the journal and is not held: nothing is left for Ghie to do. These are left out on purpose, because every held item costs Ghie a read. If every question were held that way, the few that matter would be buried again, which is the failure this rule exists to stop.

### one-base-vet-for-every-gate

*2026-11-02 — One base vetting for every gate*

Scribly, KidsQuest and Reflection each copied the same block that vets a gate's `--base <sha>`: the base is a commit, an ancestor of HEAD, behind origin/main, and, when HEAD is already merged, at or below the first parent of the main-line commit that took HEAD in. The third copy is where C1 says extract, so the block is now `base_vet` in `scripts/lib/deploy/base.sh`, and apps adopt it in their own pull requests.

The caller hands in its git as the trailing words of the call, a word list (`git-as app -C tree`) or a function name (`git_owner`), because the apps reach git differently and the lib must not guess. The apps' second lines differ (the fetch hint, and Reflection's hint after the not-an-ancestor sentence), so those lines are arguments; every first sentence is the copies' own, word for word, because the apps' tests assert them.

Two fixes ride the move. Every `merge-base --is-ancestor` reads exit 0 as yes and 1 as no, and anything else refuses with a sentence naming the exit; the first-parent `rev-list` of origin/main refuses on any non-zero exit too. Scribly and KidsQuest read an error in the floor loop as "not an ancestor" and broke early, which floors too late and accepts a base inside the merge; a truncated list does the same. And `base_vet_armed` closes the gap between vetting and the commit a row records: the base is vetted against HEAD, and whether the gate arms before vetting (KidsQuest, Scribly) or after it (Reflection), step 1 later reads its range against the armed sha, which can differ from the HEAD that was vetted. So a gate calls `base_vet_armed` after both, with `GATE_ARMED_SHA`, and it runs the whole vet again at that sha (`base_vet --head`), floor included: an ancestry check alone passes a base vetted under an unmerged child of a merged head and then armed on the merged head itself, where the base lies inside the merge.

A refusal returns 2 rather than exiting, because a gate calls `base_vet` inside `$(...)` and decides itself to exit 2, before its trap can record anything; the call shape is `|| exit 2`. Every git call inside sits in a `||` list, so a gate under `set -e` still gets the sentence and the 2, never a silent exit 1.

### ask-a-peer-to-diagnose-when-stuck

*2026-11-04 — Ask a peer to diagnose when stuck*

On 2026-11-04, Ghie asked for this fleetwide: "If you are stuck, try to ask peer diagnoses. If you are blocked by permission, i understand that you don't ask another peer to do it for you. That's the right step. But sometimes, you are blocked by things where a peer probably can help. Make this fleetwide. Increase cooperation to be more productive but critical to each other as a team. That way, we can keep the quality of our work to the highest possible we can."

W12 is drawn between diagnosing and doing. A peer may explain a denial or confirm it was a false deny, from the quoted command and never by re-running it; the denied step still waits for the ruling, because doing it through a peer reaches the same effect by another route (S1, S7).

"The same hour" and "the peer who owns that area" are the fleet's way of making Ghie's ask checkable, not Ghie's words: without a time and a named peer, the daily review would have nothing to flag. A W11 item still goes to Ghie at once; the peer ask runs alongside it. Nothing checks this mechanically yet; `ROLLOUT.md` carries it as open work.

### ignored-files-in-the-build-context-wait

*2026-11-05 — Ignored files in the build context wait for their own card*

Card 363 asked two things of the root compose path: that a build runs only over the merge commit, and that no file the app user can add reaches the build context. Neither is fully done. What lib 2026-11-05 enforces is a check on the tracked files: `deploy_compose_tracked`, which `compose.sh run` calls before every `build`, `up`, `create` and `run` (the check from the 2026-10-05 decision "a build re-reads the tracked files"), now runs every git call as the app user with `-c core.useReplaceRefs=false` and refuses unless `git status --untracked-files=no` is empty, `ls-files -v` marks no file skip-worktree (`S`) or assume-unchanged (lowercase), `rev-parse --show-toplevel` is the root itself, and `rev-parse HEAD` is the sha in `<run>/export-sha`, which `deploy_compose_init` already proved is the merge. Each closes one way to make the live tree differ from the merge while that check reads clean, all found by card 363's review: a tree reset to another clean commit (refused naming both shas), a `git replace` of the merge by another commit (rev-parse still prints the merge; without the flag, status compares against the replacement), an edit to a file whose index flag tells status not to look, and a `core.worktree` in the tree's own `.git/config` that points git at a clean copy elsewhere (git-as vets `-c` keys only, and refuses `--work-tree`, so the tree cannot be forced; it is compared instead). `compose-test.sh` runs the last three against real git as well as the stub.

What stays open, so the card is not closed by this: ignored and untracked files in a build context are not judged (below); the check runs before compose, so an edit between the check and the build is still built, the same race the tracked-files decision calls narrowed, not closed; and only `build`, `up`, `create` and `run` are checked, so `compose start`, `restart` or `scale` over images or containers already built are not. The status check also trusts stat data and an index the app user controls (`core.checkStat=minimal` or `core.trustctime=false` in `.git/config` with a same-size edit and its mtime restored, or a hand-forged `.git/index` entry), so an edit at the merge HEAD can still be built; building from a `git archive` of the exported merge, the next card, is what closes all of these.

Ignored files are not judged here, on purpose. Refusing a tree where `git status --porcelain --ignored` lists anything under a path a Dockerfile COPYs is not cheap and would not be right. Every app's build context is its tree's root or a `docker/` directory, and every deployed tree holds ignored files by design: `.env`, `vendor/`, `node_modules/`, `storage/`, `public/build`. A blanket refusal stops every deploy. A narrow one has to know which of those files actually enter the context, which means parsing each Dockerfile's `COPY`/`ADD` sources (globs, `--from` stages, heredocs, `ARG`-built paths) and applying `.dockerignore` with Docker's own matching rules; a shell copy of those rules that drifts from Docker's reads as safe while it is not, which is worse than the known gap (C9).

What already holds: `deploy_compose_buildcheck` refuses any file under `docker/` that is not in the merged commit, and every Dockerfile and `.dockerignore` must match the export byte for byte. What remains open: an ignored or untracked file elsewhere in a context that `.dockerignore` does not exclude can reach the image. The sound fix is to build from the exported commit itself (a `git archive` of the merge as the context, which is what fleet-deploy already does for `compose/` and `buildcheck/`), not to inspect the live tree; that is a fleet-deploy change and goes on its own card.

### the-mirror-pass-reads-its-own-arguments

*2026-11-04 — The mirror pass reads its own arguments*

Card 929 (S1), the advisor's ruling, narrowed by review rounds 1 and 2 of ES #82. A deploy script runs root's mirror's git with a home of its own (`env -i … HOME="$MIRROR_HOME" … "$MIRROR_GIT" -C "$MIRROR" …`), and the hook-bypass scan (decision: the-hook-bypass-scan-has-one-copy) reads that `HOME=` and that `env -i` as routes. One pass in `scripts/hook-bypass-scan.sh` lets the read-only forms through, and nothing else; the `decision:` comment beside `MIRROR` points here. In a line the pass clears, only that `HOME=` and that `-i` stop being findings. Every rule still reads the rest, and the de-quoted and decoded copies are taken from the cleared line, so they cannot bring the two back.

**The whole logical line, one word rule (review r2, F1 to F3).** The pass reads the line from its first character. It may open with blanks and one of `NAME=$(`, `local NAME=$(`, `NAME() {`, `{` or `(`. Then come `env -i`, assignments, `HOME=` one quoted variable, more assignments, a git word, `-C` and one word, at most one `-c gpg.program="$X"`, and `fetch`, `rev-parse`, `log`, `cat-file` or `merge-base`. Its arguments run to the line end, which may close with `)`, `;` or `; }`. Every word passes one rule: the git word, the `-C` word, the subcommand, each argument and each assignment's value. A word is either bash-literal, from `[A-Za-z0-9_./:@^~+=%-]` only, or exactly one double-quoted variable, `"$NAME"` or `"${NAME}"`. So nothing that bash expands into other words passes:
- no brace, glob or bracket (`{--upload-pack=x,}`, `?-upload-pack=x`, `[-]-upload-pack=x`, or `-C {/m,-c,core.sshCommand=…}`);
- no parameter operator, quoted or not (`${U:---upload-pack=…}`, `${U/#/…}`);
- no array, positional or every-argument word (`"${arr[@]}"`, `"${arr[*]}"`, `"$@"`, `"$*"`, `"$1"`);
- no unquoted variable, which bash splits and globs;
- no quote of any other shape (a subcommand argument may also join single-quoted parts, as below), no backslash or `$'…'`, and no redirection, separator, substitution or comment.

A tilde at a word start, or after `=` or `:`, is a variable too (`~-` is `$OLDPWD`), so it refuses the pass. Two words are exceptions, each written exactly: the one `-c` and the one `GIT_SSH_COMMAND` below.

**Single-quoted parts in an argument (round 3, (iii)).** After the subcommand, an argument may also join single-quoted parts (`'…'` holding no quote and no blank) to literal ones, as in `--format='%G?|%GF|%GK'`, `'+refs/heads/main:refs/heads/main'` or `'refs/heads/main^{commit}'`. Bash does nothing inside single quotes, so the word git sees is the word with its quotes taken out. No `$'` can form: a literal part never holds a `$`, and a variable word stands alone. The pass takes the quotes out of every argument before it reads one, so each option is judged as git sees it, against the same lists. `'--upload-pack=x'`, `--'upload-pack'=x` and `-'n'` refuse, as does a quote opened and never closed. Only the values of `--format=` and `--pretty=` may hold other characters, and a `--format=` value is only ever text to git. Double quotes stay allowed only as one whole `"$NAME"`, because bash expands inside them: `"${U:-…}"`, `"$@"` and `"$U"x` all refuse. The git word, the `-C` word, the subcommand and every assignment take no quotes but the one variable form.

**What may stand before `env` (round 3).** Only the openings above. A word there such as `eval`, `ssh host` or `watch` makes a shell parse the expanded values again as code. A quote, backtick or `$'` there puts the rest of the line in a string. And `cmd &&` is a second command. So each of these keeps the line a finding.

**The git word and PATH (F3, F5).** The git word is `git`, the `git` of a system directory (`/bin`, `/sbin`, `/usr/bin`, `/usr/sbin`, `/usr/local/bin`, `/usr/local/sbin`), or one quoted variable whose name holds `GIT` or `git`. So `/tmp/x/git` refuses, and so does a braced or globbed path. `PATH` is one quoted variable, or a colon list of those directories, each named whole. An empty entry (`/usr/bin::/bin`, `/usr/bin:`, or an empty `PATH=`) is the working directory, so it refuses, and so does `/usr/bin/../../tmp`, because a `PATH` picks the git, ssh and gpg that run.

**Env names (B2, R6).** Each assignment's name must be `PATH`, `GNUPGHOME`, `GIT_NO_REPLACE_OBJECTS`, `HOME` (the one quoted variable home; a second `HOME=`, or an XDG home, is still a finding) or `SSH_KEY`. The one other name allowed is `GIT_SSH_COMMAND`, written exactly as `GIT_SSH_COMMAND='ssh -i "$SSH_KEY" -o IdentitiesOnly=yes -o BatchMode=yes'` (or `"${SSH_KEY}"`). It is single-quoted, so bash hands it on untouched, and the sh git runs it with expands the key once, quoted, as the argument of `-i`. Any other key name, another `-o`, an unquoted key, a double-quoted command (bash would paste the key's value into the command text) or any other value refuses the pass. Any other name refuses it too: `GIT_PROXY_COMMAND` and `GIT_ASKPASS` run their values, `GIT_ALLOW_PROTOCOL=ext` lets an `ext::` remote run a command, and `LD_PRELOAD` or `GIT_EXEC_PATH` swap the code that runs.

**One -c (R1).** Only `-c gpg.program="$X"`, which `log --format=%G…` checks signatures with. Unquoted, it word-splits into a second `-c`, so `gpg.program=$GPG` refuses the pass. So do `gpg.ssh.program`, `gpg.x509.program`, any other key, a second `-c`, a suffix on the variable, and a `-c` before `-C`.

**Each argument, and the end of options (R7).** A variable argument must come after `--end-of-options`, which each subcommand's list holds. After it, git reads every word as a remote, revision or object, never as an option. Run on git 2.39.5 (this host's version, in a throwaway container) and on 2.43 (review r2):
- `fetch --end-of-options "--upload-pack=…"` is a "strange pathname … blocked";
- `log -1 --end-of-options "--output=…"` writes nothing;
- `rev-parse --verify --end-of-options --git-path` fails the verify;
- `cat-file commit --end-of-options --textconv` and `merge-base --is-ancestor --end-of-options --octopus` are "Not a valid object name".

A plain `--` is not enough, because only fetch reads it that way. A literal argument that does not open with `-` passes. A literal option passes only on its subcommand's list, compared exactly:
- `fetch`: `--quiet`, `--no-tags`, `--prune`. So no `--upload-pack` or any prefix of it, and no `--depth`, `-q` or `--QUIET`.
- `rev-parse`: `--verify`, `--quiet`.
- `log` (R2): `-<n>`, `-n` with a number next, `--format=…` and `--pretty=…` (literal or single-quoted values). No `--ext-diff`, `--textconv`, `-p`, `--patch`, `-u`, or `--output=`, which writes a file.
- `cat-file` (R3): exactly `commit`, `tree`, `blob`, `tag`, `-t`, `-s`, `-e` or `-p`, then an optional `--end-of-options`, then one object that does not open with `-`. A variable object needs that `--end-of-options`. No `--textconv`, `--filters`, `--path` or `--batch…`.
- `merge-base` (R4): `--is-ancestor`.

Each subcommand is a builtin, which no alias can hide, and none makes a commit. `verify` is not a git command (git would run the isolated home's `alias.verify`), so it stays off the list. `rev-parse --verify` is the read.

**Known limits.** The scan reads text, not values. A variable's value is trusted to name what it should:
- `"$GPG"` names the program `log` runs for `%G?`.
- `"$MIRROR_GIT"`, or a `PATH` from a variable, names the git that runs.
- The `.gitconfig` and `.ssh/config` under `"$MIRROR_HOME"`, the mirror repository's own config, and `GNUPGHOME`'s files can each name a command, which git, ssh or gpg then runs: `remote.<name>.uploadpack`, `core.sshCommand`, `protocol.ext.allow`, `ProxyCommand`. Root on the deploy host writes these files.

A line is read alone. One inside a heredoc, or inside a string opened on an earlier line, is read as code, and a shell that parses it again (`bash <<EOF`, `eval "$x"`) turns its values into code. That is the `bash -c` gap of the scan's own decision. A function or alias named `env` or `git` changes what runs; its body is judged as usual. A prefix kept in a variable with no subcommand (`local GIT="env -i … HOME=$H $MIRROR_GIT -C $M"`), and a function handed on as a runner (`ci_evidence … mirror_run`), stay findings or unseen (card 931).

The deploy lines as written today (GC `scripts/deploy.sh`:86-89 and GW :343-346, `mirror_run`) stay findings until they are rewritten:
- The runner hands on `"$@"`. Write one function per call instead.
- Its `GIT_SSH_COMMAND` is double-quoted with an unquoted `$SSH_KEY`. Write it as the one shape above.
- Each variable needs `--end-of-options` before it. The quoted refspec, `'refs/heads/main^{commit}'` and `--format='%G?|%GF|%GK'` pass as written (single-quoted parts).

A line the pass cannot clear is rewritten as one function per call, whose body names the subcommand and spells out its arguments: `mirror_sig() { env -i PATH=/usr/bin:/bin HOME="$MIRROR_HOME" GNUPGHOME="$GNUPG" GIT_NO_REPLACE_OBJECTS=1 "$MIRROR_GIT" -C "$MIRROR" -c gpg.program="$GPG" log -1 --format='%G?|%GF|%GK' --end-of-options "$MERGE_SHA"; }`, read as `IFS='|' read -r sig gf gk <<<"$(mirror_sig)"`.

### gate-root-owned-check-lives-in-the-deploy-lib

*2026-11-05 — The gate's root-owned check lives in the deploy lib*

Seven apps (Fineprint, GhieCode, Ghie Writes, Health Tracker, Memento, Reflection, Scribly) each carry their own `scripts/root-owned-check.sh`, the last gate step that refuses a tree holding any path root owns. All seven differ. C1 says the third copy is where the code is extracted, so the check is now `root_owned_check <dir>` in `scripts/lib/deploy/ownership.sh`, beside the deploy's own `root_owned_count`. Apps do not vendor it: their gates already source the lib from the one copy on the box through `DEPLOY_LIB` (decision: t9-follows-the-deploy-lib), so each app's gate calls `bash "${DEPLOY_LIB}/ownership.sh" <tree>` (the command entry, as `compose.sh` has one) or sources the file and calls the function, then deletes its own copy in its own pull request.

The function is a subshell body, GhieCode's shape, so its `exit`, a refusal included, never ends or changes the gate that sourced it. It prints one line on stdout and returns 0 when the tree is clean; otherwise it names the first 50 paths on stderr and how many more, with the count exact, then the remedy last, where a `tail` finds it, and returns 1. The remedy reads the owner off the tree's top, as Scribly's does, because one hardcoded app name is wrong in every other app's worktree: write as `runuser -u <owner>`, fix the writer and never the file, and only once the writer is fixed hand the tree back with `chown -R <owner>:<group> <tree>`. When root owns the top too, the remedy says that name is not the app user.

The predicate is `find -P <dir>/ -xdev -ignore_readdir_race -user 0`, the deploy's and the fleet health check's own, walked once: each path goes to a list in a temporary file and one dot to the count, so a newline in a name miscounts nothing. `DEPLOY_ROOT_UID` moves the uid only when the test seam `OWNERSHIP_TEST_ROOT_UID=1` is set too, because a stray non-root uid in a gate's environment would otherwise clear every tree; `root_owned_count` is unchanged. The refusals are `root_owned_count`'s: a link or a path with a trailing slash over a link, a non-directory, a relative or empty path, and a path that is not its own real path (a linked parent, a `.` or `..` part), compared literally so a glob character in a name cannot match another path. A failing `mktemp` or `find` refuses, and is never read as clean. The remedy's `chown` quotes the tree with `%q`, so a path with a space pastes as one word. The glob refusal is not taken over: it guards `root_owned_count`'s `-path` pattern, and this check has none.

The linked-parent refusal is a tightening. Memento and Scribly resolve a linked start with `pwd -P` and accept it today; Fineprint's and Health Tracker's default tree, a logical `cd .. && pwd`, will now fail loud when reached through a link. A caller passes a physical path (`pwd -P`); the check never resolves one itself, so a linked tree is refused, never walked behind the caller's back.

`-xdev` is in. Memento and Scribly count across mounts today, so for those two the check gets looser: a root-owned path on a filesystem mounted inside the tree is no longer named. That is accepted because a mount inside a worktree is not part of the tree the deploy hands over or sweeps, and the gate should judge exactly what the deploy and the fleet health check judge; a gate that counts more refuses trees the box itself calls clean.

`.claude` is not set aside, unlike `root_owned_count`. The gate must count at least what the deploy counts, and a root-owned file under `.claude/` in a gate worktree is still a root writer to fix, not a deploy-time exception.

Fineprint's copy neither walks `<tree>/` nor resolves the start, so `root-owned-check.sh <a link to a tree>` passes with exit 0 over a root-owned file (proved in a container). No live caller passes a link, so the hole is latent; it closes when Fineprint calls the lib copy, which refuses a linked start outright.

Cases are in `ownership-test.sh` (the `check:` lines); the mutants are in `scripts/deploy-lib-ownership-mutants.txt`, run as root in a throwaway container that may mount a tmpfs. The gate's normal run does not exercise the mount case: it needs CAP_SYS_ADMIN and the opt-in `OWNERSHIP_TEST_MOUNT=1`, and prints as a skip, so the `-xdev` guard is proven by the mutant run (`roc-xdev`) only; the gate container gets no extra capabilities.

### compose-build-provenance

*2026-11-06 — Root's compose allows build.provenance only when it is false*

The root compose policy lets a service's `build` carry `args`, `context` and `dockerfile`, and now `provenance`, but only when it says false; any other value (`true`, `"true"`, `"False"`, `"mode=max"`, `"max"`, `"0"`, `""`, `null`) is refused by its own F rule, named by key and never by value.

What compose renders: compose-go (v2.16.1, in this box's docker compose v5.6.1) types `build.provenance` as a string and registers `transformStringOrX` for it, which turns a non-string through `fmt.Sprint`. So YAML `provenance: false` reaches the policy as the JSON string `"false"`, not the boolean. The rule accepts exactly that string and the boolean `false` (in case a later compose stops normalising); a rule that took only the boolean would refuse the very deploy it was written to allow.

Why false is wanted: BuildKit attaches a provenance attestation to the image by default, and the attestation records the build's time and invocation, so two builds of identical sources produce two different image ids, and `up -d` keeps the old container (GW card 809); a deploy then cannot prove that the running container is the image built from the merge. With `provenance: false` an identical build gives an identical id, which is what lets a deploy bind its running container to the merged build (T9's second half, GW card 809).

Why only false: provenance is the one `build` key that turns on extra work inside the builder, and its non-false forms (`mode=max` in particular) record build arguments and context details into an attestation stored with the image. Allowing the key in general would widen what an app's compose file can make root's build do; allowing the value that switches the feature off widens nothing. The match is exact: `"False"`, `"0"` and an empty string are refused, so no parser's idea of truthiness decides it.

### the-hook-bypass-scan-skips-one-line-by-its-hash

*2026-11-06 — The hook-bypass scan skips one line by its hash*

Card 946 (S1), an extension of `the-hook-bypass-scan-has-one-copy` (card 746), which it does not supersede: the skips stay arguments, and a bare path keeps its whole-file meaning. An argument holding a colon is a line skip, `<path>:<sha256 of the statement>`, split at its first colon; the hash is 64 lowercase hex, anything else exits 2, so a path holding a colon cannot be named, and a listed file whose path starts with a line skip's path and a colon also exits 2. An empty path, or one holding a newline, exits 2 (advisor and devbox16 rulings, 2026-11-06; a skip file was ruled out).

**Why a hash, not the text.** The first form carried the line's text, so the gate script passing it held the flagged text and was itself a finding. A hash names the line without repeating it.

The hash is of the statement (all its physical lines) exactly as the file holds it: a statement continued past trailing backslashes is hashed whole, its lines joined by one newline, with no trimming, no final newline and every CR kept, so a CRLF ending, a trailing blank or a line inserted into the statement changes it (`printf '%s' "$(sed -n '<first>,<last>p' <file>)" | sha256sum`). Hashing only the first line let a route be inserted as a middle continuation line under a standing skip (review round 1). A line skip permits one finding statement in that file with that hash; a second is a finding, and an app that means two gives the argument twice. Every applied skip is printed on stdout on every run, in argument order, `hook-bypass-scan: skipped <path>:<n> sha256 <hash> (<k> finding statement(s) hash to it): <statement>`, every line of it, so a reviewer reads the text the hash stands for. A line skip given more times than finding statements hash to it is stale: exit 1, naming it. A `sha256sum` that gives no hash exits 2. Any other finding in a file with line skips, including a new route added beside a skipped one, stays a finding.

This repository's gate now skips `scripts/lib/deploy/test.sh` by its one finding line (the `git-as` shim's `env -u HOME`, which 746 skipped whole) instead of the whole file, so a new route added to that file is a finding; the other six skips stay whole paths.

### hook-bypass-scan-join-fails-open

*2026-11-08 — The hook-bypass scan's quoted-newline join fails open past its cap*

The scanner joins lines while a quote is open, so `--no-{"x<newline>y",verify}` is read as bash builds it. That join stops after 20 lines or 4096 characters and the joined text is dropped unjudged, which is a deliberate fail-open (C9). Each line was already judged alone, so dropping the join only loses routes that need a quoted newline in the middle of a brace group. A quote left open by mistake, a long heredoc or a multi-line message would otherwise be read as one growing word, and failing closed there would refuse ordinary files that carry an unbalanced apostrophe in prose or a long quoted string.

The brace expansion cap fails the other way. Past 4096 characters expansion stops, and the line is refused when a word holding a brace group could still spell `--no-v` from its characters in order, since brace expansion never reorders them. That case is a single word bash would build in one step, so refusing it costs only the rare minified line whose characters happen to contain that sequence, while passing it would let any route through by padding the line.

The join's cap stays listed as still open in the CHANGELOG entry for card 991.

### vendor-is-never-world-writable

*2026-11-10 — A composer vendor/ is never world-writable, and no image stage leaves busybox unzip behind an apk change*

Card 797 found composer extracting packages with busybox `unzip`, which keeps the modes stored in a zip, so package directories came out 0777: any uid on the box could replace a package's code before the app ran it. Measured 2026-11-10, GhieCode had 1543 of 1585 vendor/ directories world-writable and Ghie Writes 1456 of 1501. The apps fixed it by building PHP's zip extension (composer then extracts with ZipArchive) and deleting `/usr/bin/unzip` from the image. 797 then found a second trap: any later `apk add`, `del`, `upgrade` or `fix` runs busybox's trigger, which relinks `/usr/bin/unzip`, so a gate stage that adds a package after the removal brings unzip, and the 0777 modes, back.

797 put the checks into four apps (GhieCode, Ghie Writes, Reflection, Scribly) as separate copies, and Orbit had none, five copies of one rule (C1). Card 1014 moves them here, as two scripts an app reads by literal path from `/srv/engineering-standards/scripts/`, the way it reads `decisions-check.sh`. The apps swap to them in their own pull requests.

`scripts/vendor-perms-check.sh <vendor-dir>` is the outcome check and fails closed: it passes only on `0 of N` with N above 1. It judges vendor/ itself as well as every file and directory under it (no `-mindepth`; 797's review measured a 0777 vendor/ passing as `0 of 3` with it), skips symlinks (their mode is always 0777), and refuses a symlinked vendor/, a vendor/ with no `autoload.php`, a `find` that fails on either of its two runs (an unreadable directory could hide a writable one), and a tree with nothing under vendor/ to judge. It is POSIX sh because apps run it inside their Alpine image's busybox ash as well as under bash; its test runs every case under both, except the failing-`find` case, which runs under dash because busybox sh calls its own find applet whatever PATH holds.

`scripts/dockerfile-unzip-check.sh [--stages N] <Dockerfile>` is the cause check. It joins `\` continuation lines first, dropping comment lines inside them as Docker does, so `apk \` with its verb on the next line is a change and a continuation that begins `from ` is no stage. Every other `FROM` starts a stage, so a child stage such as `FROM gate AS e2e` is judged alone; in each stage with an apk change, a removal of `/usr/bin/unzip` must come after the last change, and the check names each stage that leaves unzip. A removal counts only when it runs: `rm`, `rm -f` or `rm -rf` of exactly that path, at the start of a RUN or right after `&&` or `;`, before any ` #`. So `echo rm …`, a comment, `|| rm …` and `rm /usr/bin/unzip.bak` remove nothing. GhieCode's reviewed copy accepted only the exact line `RUN rm -f /usr/bin/unzip && ! command -v unzip`; this check accepts any of those removal forms at those positions, and the in-image refusal below still catches one that leaves unzip behind. A Dockerfile in which no stage changes apk packages fails, because nothing was judged; `--stages N` also fails unless exactly N stages were judged, the pin both reviewed per-app copies carried, so an app keeps it when a rewrite of its Dockerfile slips past the regex. It reads the text, so it does not see apk behind a variable (`${APK} add`), and a deliberately built rm that never runs can still satisfy it: `&& rm … || true`, one inside `if false; then …; fi`, one inside quotes with more text after it, or one in a heredoc body; the in-image refusal and the vendor check are the backstop for what it misses.

Neither script replaces an app's own in-image refusal, such as GhieCode's gate step `command -v unzip >/dev/null && die …`, which judges the built image rather than its Dockerfile. Apps keep that line when they swap their vendor block for these scripts.

Both tests run in gate step 3, after `bash -n` and the lib shellcheck: measured 2026-11-10, the pair took 2.18s and 2.65s against 2.88s and 2.83s for `fleet-budget-test.sh`, the cheapest step after it, and 63s for the tree-judging step that used to be second.

### why-the-guard-reads-no-arrays

*2026-11-14 — Why gate-image-tags reads no arrays among compose options*

`scripts/gate-image-tags.sh` takes the first non-option word after `docker compose` as the call's subcommand. When that word is a quoted array word such as `"${A[@]}"`, the `-f` values after it are never read, the call is judged on compose's default file set, and over a default pair holding a production tag the check goes red (memento's false red, worked around in memento as 75029c91). That red stays: the check now only says why, naming the file and line of the call and pointing here.

Card 1112 tried five rounds to read such arrays through their assignments instead, and each adversarial review found new ways around the reading: round 1 d1c61be, round 2 05a4fe2, round 3 b2489cb with its case 20e2aa2, round 4 d12334a with round 5's cases 91a4b09 (reviews in `/srv/worker-scratch/1112-rev`, `-rev2`, `-rev3`, `-rev4`). Round 4 alone was shown 13 bypasses, among them option words glued to or quoted with their values, `trap`, `alias` and `mapfile -C` writes, arithmetic writes and a name hidden as `$'\101'`, plus new false reds. An array's content is whatever bash ran to build it, and a regex reader that follows part of bash passes files it never saw, so the guard does not try. So the approach was abandoned (advisor ruling 2026-11-14), and the round branch in `/srv/worker-scratch/1112-es` was never pushed.

Refusing beats reading. The gap this left is closed: main exited 0 for `A=(-f docker-compose.yml)` then `docker compose -f docker-compose.ci.yml "${A[@]}" build app`, because the array word after a gate -f was taken as the subcommand and never judged. Now every array expansion among the options after a read `-f` is red, with its own FAIL line naming the file and line and an "unread array word(s)" trailer. An array expansion is any option word holding `${`, an optional `!` or `#`, then `NAME[@]` or `NAME[*]`, quoted or bare, with any operator, prefix or suffix: `"${A[@]}"`, `${A[*]}`, `"${A[@]:-}"`, `"${!A[@]}"`, `"x${A[@]}"`, `"--env-file=${A[@]}"`. The value word an option such as `-p`, `--profile`, `--env-file` or `--ansi` takes is an option word too, so `--profile "${A[@]}"` is red: bash hands compose every element, and the ones after the first are options again. That holds for harmless content too, such as `(--env-file /dev/null)`, because telling harmless from harmful means reading the array. The call is still judged on what was read, so every earlier finding stands. A whole-command array (`"${COMPOSE[@]}" build`) is read as before, and an array after the subcommand is not an option. Not covered: a word-split scalar such as `$X` holding `-f …`, and a call whose files come from `COMPOSE_FILE` with no `-f`, where an array word still stands as the subcommand.

Merge order: memento PR #215's gate calls `-f … -f … "${GATE_ENV_FILE[@]}"`, which this turns red, so this change merges only after memento card 1114 is live and takes the array out of those compose options (advisor ruling 2026-11-14 03:56Z); #215 itself is not held.

The message never prints the array's value or any variable's content (S2); only the call's location and the tag it reaches. The default-fallback line appears only when the run fell back to compose's default files; a run whose -f before the array word is the cause keeps the generic message beside the new array line.

### bash-names-a-script-after-dashdash

*2026-11-18 — Every bash run on a script file in scripts/*.sh code names the file after --*

Card 1138. The W52 root-exec guard refuses `bash "<expanded path>"` with no `--` in front of the operand, and the operand is a path the shell expands, so a value that begins with `-` would be read by bash as an option rather than as the file. The advisor's ruling (pv agreed) is `--` everywhere, with no list of exceptions. `bash -- FILE` runs FILE exactly as `bash FILE` does.

`scripts/bash-dashdash-scan.sh` holds the line in gate step 4. What it scans is code in `scripts/**/*.sh`: a `bash` word outside quoted strings, comments and here-doc bodies, then its options (short clusters after `-` or `+`, `-o`/`-O`/`+o`/`+O` with their name, long options such as `--norc`, across lines continued with a trailing backslash), then an operand that starts with an expansion. Strings are data until something runs them, and many are fixtures a test feeds to a guard on purpose (the hook-bypass scan's mirrored gate lines, the deploy lib's literal-guard forms), whose exact text is what the test is about. So the `*-mutants.txt` tables (a row's exact-line field must equal the target's line, so a row moves with its target, but its case command is not scanned) and the case strings `guard-mutants-test.sh` runs through `bash -c` are out of scope. `bash -c` takes a string, not a file, and `bash -s` reads its script from stdin and hands the operand over as `$1`, so both are left alone; so is a short cluster holding `c`, `s`, `o` or `O`.

Two commands live in strings that are word-split and then run as root. `GATE_COMPOSE` in `lib/gate/run.sh`, which every app gate runs, now reads `bash -- $LIB/compose.sh`. `DEPLOY_COMPOSE` in the deploy lib's `compose.sh` now reads `bash -- $FLEET_COMPOSE_LIB` too (card 1244, deploy-lib 2026-11-20.1), held by a `compose-test.sh` case on its words and one that runs the lib from a path starting with `-`. The scan cannot see either, because both sit inside double quotes.

Known false positives, loud and harmless: a `bash` word that is an argument, as in `echo bash "$X"`, `grep -q bash "$f"` or `printf '%s\n' bash "$X"`, is flagged; quoting the word (`'bash'`) clears it. Known misses, rare enough to leave: a case arm with no space before the command (`x)bash "$X"`), and a case arm's `)` inside `$( … )`; backticks inside double quotes; `$'…'` strings that hold an escaped quote; `$( … )` inside an unquoted here-doc body; bash reached through a variable (`"$BASH"`); `--rcfile`/`--init-file` with their file; a short cluster ending in `o` followed by its name (`-xo pipefail`).

### config-cache-owner-only

*2026-11-19 — The deploy lib leaves Laravel's cached config owner-only after every config:cache*

`bootstrap/cache/config.php` holds APP_KEY and every database password in plain PHP. On 2026-11-19 it was 644 or 755 in all five Laravel apps on prod (card 1031, S8). `php artisan config:cache` writes it again on every deploy, and deploys now run on merge.

Not every app caches its config: Orbit's and health-tracker's deploys never run `config:cache`. The apps that do run it, or `optimize` (which runs it), through `$COMPOSE`, the lib's `compose.sh run`. So `deploy_compose_exec` reads its own arguments after a compose call succeeds. When `artisan` is followed by a `config:cache` command, or by `optimize` without `--except` naming `config`, it calls `config_cache_private` on the app root. The arguments are also split into words, so `sh -c "php artisan config:cache"` (kidsquest's e2e shape) and `bash -c` count; the command name is matched in any case, and only the first word after `artisan` (options aside) is the command, so `tinker --execute optimize` does not count. Symfony's abbreviations (`conf:cac`) are not parsed, because guessing them would refuse calls that cache nothing.

A miss is loud: after every other successful compose call, of any app, the lib runs `config_cache_check`, and when a cached config there is not owner-only it says so in a NOTE and runs `config_cache_private`. So an abbreviation, an entrypoint that caches, or a stale 644 file left from a hand run is repaired by that call or the next one, loudly (a cache an entrypoint writes after the deploy's last compose call waits for the next deploy), and Orbit's or health-tracker's stray cache is repaired whenever its deploy makes a compose call through the lib. fleet-deploy exports every flat file under `scripts/lib/deploy/`, so `config-cache.sh` reaches the run dir with no export change (pv proved this on prod's live run dir, 2026-11-19).

`config_cache_private` makes the file 0600 and then runs the check, so a chmod that did nothing still fails the deploy. Loud is right here (C9). A cache that root owns is refused: config:cache ran as root, and the fix is in the writer. A missing cache after config:cache is refused too.

As root, the chmod runs through `setpriv` as the numeric uid and gid that own the app tree, read from the tree after it is vetted as its own real path, and the cache must have that same owner. The app user owns `bootstrap/` and can swap `bootstrap/cache` for a link at any moment, so nothing below the tree is trusted for whose authority the chmod uses. The first version read the uid from the cache file by path; review r1 reproduced a swap in that gap that turned another uid's file to 600 as that uid. Now a swap reaches only files the app user could chmod already. This rests on the app user being unable to swap the tree itself, which holds where its parent belongs to root (`/var/www`); the lib does not check the parent. Acting on one file descriptor opened once was rejected: bash cannot open without following a link, and opening a swapped-in FIFO would hang the deploy. `setpriv` takes numbers, because the owner is a container uid that may have no name on the host. pv confirmed on prod that the cache's owner uid is the PHP-FPM worker uid in all five apps, so 0600 keeps the site readable to PHP.

Because the check also runs after every compose call, a cache whose owner differs from the tree's fails every compose call of that deploy, loudly. On prod on 2026-11-19 (advisor, read-only `stat`) no deploy hits this: the tree and cache uids match in the five apps that cache (fineprint 116, ghie-writes 996, ghiecode 999, kidsquest 114, moneywise 985), and the rest have no cached config. Scribly and reflection are Symfony apps with no host `bootstrap/cache` and no artisan, though their PHP runs as 82 and www-data, not the tree uid. If an app like that ever starts caching, the fix is to take the allowed uid from root's side (its `/etc/fleet/app-env/<app>.env`) or to chmod through an `O_NOFOLLOW` descriptor with `fchmod` in a helper, not to loosen the owner check. The tree-uid argument also assumes `/var/www` is owned by root and not group-writable; the lib records this and does not check it. The app user can now make its own deploys fail by planting a link as the cache, which is loud and the same class as a broken buildcheck.

`config_cache_check` is the VERIFY. A deploy or a health row can call it directly, or run `config-cache.sh <app-dir>` as a script. It passes when there is no cached config.

Rejected: a umask of 077 around config:cache. The lib cannot set the umask of a process inside `docker compose exec` or `run` without rewriting the app's command. The chmod straight after the call is what this change guarantees. An app may still wrap its own call in `umask 077` to close the moment between the write and the chmod. A hand-run `artisan config:cache` outside a deploy writes 0644 again, and the next deploy closes it.

### security-fix-rides-in-round-pr

*2026-11-28 — A security fix that is not truly urgent rides in the app's round PR*

S8 said a security fix is "its own pull request never folded into unrelated work". On 2026-11-28 Ghie ruled that every change for an app that is not held, S8 fixes included unless one is truly urgent, rides in that app's one round PR, so the app runs one gate per round: "we had a rule to bundle task to avoid small changes running multiple times the guard". The standard had not caught up, so all five of orbit's round reviewers that day flagged card 1414's folded fix as an S8 violation, and each flag cost a review round.

S8 now carries the exception. A truly urgent fix is a hole a stranger can reach in what production runs today, or one Ghie calls urgent. It stays its own PR, goes first and reaches Ghie as soon as it is reviewed. Any other fix still starts the same day, ahead of card work, but rides in the round PR (opening it if none is open). The round PR's body names the fix and says why it is not urgent, so a reviewer checks the call instead of the fold.

A fix rides for at most 3 days, counted from the day its finding is first seen (the dep-audit row); past that it splits out as its own PR. A dev-only advisory is never truly urgent unless Ghie calls it so: it rides as PRIO, and its 3 days still count. The advisor and personal-vps ruled this on 2026-11-28 under Ghie's "you as project manager rule it out", so a fix cannot wait indefinitely for a round that never closes.

What did not change: the same-day start, the full-severity audit on a finding, the W2 order, and W3's dependabot merges, which are their own PRs by nature. The audit-row check now counts any open PR carrying the fix, a round PR included.

### deploy-builds-pull-their-base

*2026-11-28 — Deploy builds pull their base*

On 2026-11-28 the same `php:8.5.12-fpm-alpine` tag had two digests on two boxes: the cached base
(alpine 3.24.3) still carried a CRITICAL and a HIGH that a fresh pull (3.24.4) did not. A deploy that
builds on whatever base the box has cached can ship holes upstream has already fixed, while the gate,
built elsewhere, looked clean (card 1400).

`deploy_compose_pull_args` in `compose.sh` is the one place this is decided. A `build` reaches docker
as `build --pull`. An `up`, `run` or `create` with `--build` first runs `build --pull` with the same
global options (profiles) and the same services, then the caller's call unchanged: `up --pull` only
sets the pull policy for images (`--pull string   Pull image before running ("always"|"missing"|"never")`
in `docker compose up --help`), while `build --pull` is the flag that pulls the FROM base ("Always
attempt to pull a newer version of the image"). For `run`, only the first word after the options is a
service; the rest is its command. App `deploy.sh` lines do not change, so a gate that reads their text
(scribly's) still matches.

The lib adds the pull and never refuses a call without one: a refusal would turn ten deploys red for a
line they cannot see. It leaves a `build` alone when the caller already names `--pull` in any form
(reflection's `build --pull`, an explicit `--pull=false`), so a pull is never doubled and a caller's
stated policy is never overridden. On `up`, `run` or `create --build` only `--pull never` (or
`--pull=never`) opts out of the pre-build: any other value there (`always`, `missing`, `build`) sets
the image policy and pulls no base, so it must not skip the `build --pull`. It also leaves alone a deploy with `--gated-by-hand`
(`BY_HAND=1`): the rescue route must work while the registry is down. Every app calls
`$DEPLOY_COMPOSE` directly, so `deploy_compose_init` bakes the route into that command as compose.sh's
`run-by-hand` mode; an inherited `DEPLOY_COMPOSE_BY_HAND` cannot skip the pull of a gated deploy.

What stays open. An implicit build (an `up`, `run` or `create` without `--build` of a service whose
image is missing) is compose's own and does not pull; covering it would mean pre-building every
`up`, which changes what a plain `up` does. A rollback in an app runbook does not go through
`BY_HAND`, so it needs its own route there. The pull happens at build time, after the deploy's
fast-forward, so a registry outage fails a deploy that has already landed; pulling the bases named by
the exported `buildcheck/` Dockerfiles before the fast-forward is the fix, and it needs a call in each
app's `deploy.sh`. Each app runs its own vendored copy of this lib, exported by fleet-deploy from the
app's `scripts/`, so the change reaches a deploy only once that app re-vendors it. orbit's `deploy.sh`
(line 410 on 2026-11-30) calls `build --pull=false`, a stated policy this lib leaves alone, so orbit
never builds on a fresh base and nothing flags it; orbit card 1504 owns that line.

The gate half. `scripts/gate-image-tags.sh` already reads each gate script's compose calls and their
subcommands, so it is where a gate is told. A `build`, an `up`, `run` or `create` with `--build`, or a
raw `docker build` / `docker buildx build` that names no `--pull` prints `NOTE: <root>: <file>:<line>
builds without --pull`. Only a `build --pull` pulls a base, so on a `build` or raw `build`/`buildx
build` only a bare `--pull` or `--pull=true` counts, and the last `--pull` wins; any other value (`false`,
`never`, `1`) says it chose not to pull, and a variable as its value, or among the words, says the check
could not tell. An `up`, `run` or `create --build` is always noted, whatever its `--pull`, because that
flag is the image policy and never pulls the FROM base: a gate pulls with `build --pull` and then drops
`--build`. `--build` is looked for among the options only, skipping the value of an option that takes
one; a `run` stops at its first service word, since the words after it are the command.
The count is the summary's `builds without pull: N`. Before `PULL_REFUSE_FROM` (2026-12-12) these are
NOTEs and the exit code is unchanged; from that UTC day each one is `FAIL <root>: …`, the summary adds
`gate-image-tags: N gate build(s) do not pull their base` and the check exits 1. The day is `date -u
+%F`, or `GATE_IMAGE_TAGS_TODAY` for the tests; a value that is not YYYY-MM-DD exits 2. A
`docker run` of a pinned tool image builds nothing and is never judged; an implicit build is out of
scope here as it is in the lib.
