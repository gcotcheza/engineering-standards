# A security fix that is not truly urgent rides in the app's round PR

S8 said a security fix is "its own pull request never folded into unrelated work". On 2026-11-28 Ghie ruled that every change for an app that is not held, S8 fixes included unless one is truly urgent, rides in that app's one round PR, so the app runs one gate per round: "we had a rule to bundle task to avoid small changes running multiple times the guard". The standard had not caught up, so all five of orbit's round reviewers that day flagged card 1414's folded fix as an S8 violation, and each flag cost a review round.

S8 now carries the exception. A truly urgent fix is a hole a stranger can reach in what production runs today, or one Ghie calls urgent. It stays its own PR, goes first and reaches Ghie as soon as it is reviewed. Any other fix still starts the same day, ahead of card work, but rides in the round PR (opening it if none is open). The round PR's body names the fix and says why it is not urgent, so a reviewer checks the call instead of the fold.

What did not change: the same-day start, the full-severity audit on a finding, the W2 order, and W3's dependabot merges, which are their own PRs by nature. The audit-row check now counts any open PR carrying the fix, a round PR included.
