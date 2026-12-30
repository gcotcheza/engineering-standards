# Words after a run or exec service name go to the container

`$GATE_COMPOSE` refuses any word that docker compose could read as another compose file, project or env file: `-f`, `-p`, `--file`, `--project-name`, `--project-directory`, `--env-file`, and any short cluster holding an `f` or `p`. Until card 734 it checked every word, so `run app php -dpcov.enabled=1 vendor/bin/phpunit` was refused: `-dpcov…` is a cluster holding a `p`, though it is php's flag, not compose's. This narrows the rule in `gate-run-exports-one-sha` that such a word is refused in any spelling after the leading options: after a `run` or `exec` service name, it is no longer refused.

Compose's `run` and `exec` stop reading their own flags at the service name. Every word after it is the container's command, whatever it looks like. On devbox16 (Docker Compose v5.6.1, 2026-12-30), `docker compose --dry-run run --rm -T app php -f /nonexistent.yml -p other --env-file=/etc/shadow` went on to create the container, so compose never read those flags. Placed before the service, `run --rm -f /nonexistent.yml app php` failed with `unknown shorthand flag: 'f' in -f`. So when the first compose word is `run` or `exec`, the check stops at the service name. Everything before it is still checked, flag values included. Any other command, or a compose flag placed before `run`, is checked word by word as before.

To find the service name, the lib follows compose only where it knows exactly what compose does. It knows four forms of word, copied from `docker compose run --help` and `exec --help`:
- a flag on the standalone list, or a cluster of standalone letters: takes no value;
- a flag on the value list: takes the next word, whatever that word is;
- `--flag=value`: carries its own value;
- the first word with no dash: the service.

Any other flag word stops the search, and every word is then checked as before. That covers an attached value (`-u1000`, `-eA=1`), a mixed cluster, `--`, an unlisted or hidden flag, and a word holding a space other than `--flag=value`.

The lib follows a form only when its meaning is known, and checks everything else word by word; it never guesses whether an unknown flag takes a value. Refusing what it cannot follow exactly costs a few forms such as `run -it app php -dpcov`. They work when written with listed flags (`run -i -T app …`). A new compose version may add flags, so read that version's help text before adding one to either list. Each list must hold only what compose itself says: standalone flags on the standalone list, flags that take a value on the value list.
