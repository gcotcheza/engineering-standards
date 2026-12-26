# One check that refuses a clone known to hide commits

Every app's gate scans `origin/main..HEAD` for secrets and compares the number of commits scanned with the number git counts. Both numbers come from the same clone, so a clone that leaves commits out gives a scan that covers "N of N" and still misses some. Card 1993 puts one check for that beside `base_vet` in `scripts/lib/deploy/base.sh`, because a check per app would be the fourth copy (C1): `history_whole <git command>...` returns 0 in silence, or 2 with one line that names the cause and ref names, never contents. Apps call it in their own pull requests (card 1990).

It refuses the following. Each way of hiding a commit was seen to work in a throwaway repository with git 2.53 on 2026-12-26:

- A shallow clone, or `GIT_SHALLOW_FILE` in the environment.
- Any ref under `refs/replace/`, or `GIT_REPLACE_REF_BASE`, which moves where git looks for them.
- `info/grafts` in the common git dir, or `GIT_GRAFT_FILE`, which moves that file. Three commits counted as one in each of these cases.
- A missing `refs/remotes/origin/main`.
- Anything that makes the short name `origin/main` mean another commit. Git tries `origin/main` in the git dir, `refs/origin/main`, a tag and a branch before the remote ref, and `git rev-parse origin/main` answers the wrong commit with exit 0. The three refs are listed by name; the plain file is caught by `rev-parse --symbolic-full-name`, which prints nothing when the name is ambiguous.

The three variables are refused when set at all, even empty: an ordinary run sets none of them. A git call that fails is a refusal too, whatever it printed, so "could not list" is never read as "nothing there". The grafts file is looked for by this shell, not by git, so a common git dir this shell cannot search is refused as well; the git command and the caller must see the same filesystem. They must also share one environment, because this shell reads the three variables from its own.

`base_vet` now reads `refs/remotes/origin/main` in full. Its sentences still say `origin/main`, because the apps' tests assert them word for word (decision: one-base-vet-for-every-gate).

Not covered: the commit-graph file. Git takes parents from `objects/info/commit-graph` without comparing them with the commits. In the review of this change, one parent altered there made `origin/main..HEAD` count 2 commits instead of 3 with exit 0, and `history_whole` passes such a clone. `git commit-graph verify` exited 1 on it. That is not a rule here yet because two things are not measured: whether a graph left stale by a prune would refuse an honest clone, and whether the command sees a graph borrowed through alternates (card 1996). A commit object overwritten in the object store is not covered either; that is `git fsck`'s work.

It does not judge whether `refs/remotes/origin/main` is current, and a partial clone is not refused: git fetches a missing object or fails, it does not skip the commit.
