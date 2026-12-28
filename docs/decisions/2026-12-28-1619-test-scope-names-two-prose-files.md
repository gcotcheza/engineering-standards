# The test scope names two prose files as docs, and nothing else

A pull request that changes only CHANGELOG.md or ROLLOUT.md owes no gate run (T1). Everything else stays in full scope, which T1 gives any path the file leaves out, so the file names no `non-ui` entry. A `non-ui` entry would still owe the ci row, and the pull request linter asks for e2e only where the ledger already holds an e2e row for this repository, which it does not.

Four prose paths look like docs but are left out, because a step of `scripts/check.sh` judges what they say, and a docs-only change runs no step:

- ENGINEERING-STANDARDS.md: every session loads it, and the version-pair check ties it to VERSION.
- README.md and SOURCES.md: the hook-bypass scan (S1) judges every file outside docs/ that its skip list does not name, and these two are not on that list. CHANGELOG.md and ROLLOUT.md are on it.
- docs/: decisions-check judges every file there: its shape, its slug and the roll-up's opening line.

What still goes unjudged: decisions-check reads pointers in every tracked file, so a pointer that resolves nowhere, typed into CHANGELOG.md or ROLLOUT.md, is first seen by the next full run of `scripts/check.sh`, on another pull request.

Test-only changes still owe the ci row, and ES ci runs as root. That is not solved here; it belongs to card 1660's line of work (card 1737).
