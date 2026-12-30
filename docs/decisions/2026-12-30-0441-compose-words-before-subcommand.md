# Root's compose takes only --profile before the subcommand

`scripts/lib/deploy/compose.sh run` reads the words between `--` and the subcommand strictly: each is `--profile` followed by one plain profile name (a letter or digit, then letters, digits, `_`, `.` or `-`) or `*`. Any other word that starts with `-` is refused, and the refusal names it, joined with `=` or not, single dash or double. The first other word is the subcommand, and it must be one plain lowercase word. The library's own calls and every app's deploy give at most `--profile` there, so no app changes (card 2173).

This replaces card 372's rules in `docs/DECISIONS.md` for the words before the subcommand: the allowed words are named, so a new compose option is refused until a decision adds it. A `--profile` value that starts with `-`, or a `--profile` with nothing after it, is refused too.

After the subcommand nothing changes: `logs -f`, `rm -f` and `up --wait-timeout=5` are that subcommand's own options and pass as before.
