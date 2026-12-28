# The hook-bypass scan names a skipped line's rules, never its text

Card 1169. Since card 946 (`the-hook-bypass-scan-skips-one-line-by-its-hash`) every applied line skip was printed with the whole statement, every line of it, so a reviewer could read the text the hash stands for. That printed a guard's catch: S2 says a guard never prints what it caught, and a long continued statement put about 5 KB into each log. This replaces that one sentence of card 946's decision; the rest of it stands.

An applied skip now prints `hook-bypass-scan: skipped <path>:<n> sha256 <hash> (<k> finding statement(s) hash to it): <rule names>`, one line per skipped statement, in argument order. The rule names are the ones a finding line prints, unchanged, because the health check's baselines hold `file: rule names` and a renamed rule would turn an app's row red. A reviewer who wants the text reads the file at that line; the hash still pins exactly which statement was permitted.

The test holds it with a case whose skipped statement carries a marker word on each of its two lines, neither of which may appear on stdout or stderr, and mutant `hb-line-text-back` puts the text back after the rule names and must go red.
