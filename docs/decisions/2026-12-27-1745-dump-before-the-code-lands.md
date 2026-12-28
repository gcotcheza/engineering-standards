# A deploy dumps the database before the code lands

Nine apps run migrations on deploy with no dump of their own: Orbit, Fineprint, Health Tracker, Memento, Scribly, Reflection and MoneyWise on Postgres, KidsQuest and Quizpot on MySQL. The only way back from a bad migration was the nightly dump, up to a day old. `scripts/lib/deploy/dump.sh` gives every app the same step (card 2005). Each app adopts it in its own pull request.

The dump runs after `git fetch` and before the fast-forward. The live checkout is bind-mounted, so a refusal after the merge would leave new code on the old schema. Before it, any failure (the folder, the space, the time limit, the read-back) stops the deploy before the code moves, and the live site is untouched. The cost is that rows written between the dump and the migration are not in the dump.

Every app passes the same values: the folder `/var/backups/db-predeploy/<app>`, keep 3, and a time limit of 300 seconds. The limit applies to the dump and to the Postgres read-back separately. The folder is 0700 and the files are 0600. Root's part of the deploy writes them, because an app user cannot. A folder that exists with another owner or mode is refused and never repaired, since something else made it so. These files hold real personal data, so few are kept.

These copies do not go off the box; the nightly dump already does. They exist to undo a deploy, and nothing else.

A dump is skipped only when two proofs hold: the merge touches none of the paths the app names (its migrations folder, `composer.lock`, since a package can ship a migration, and the compose files production starts from), and the app's own status command exits 0 on the live code. The status command alone cannot see files that have not landed yet. A named path that the merge commit does not have means a dump, so a typo is never read as "nothing changed".

A new database image rewrites or reads the data files without any migration, so a merge that changes a named compose file is never skipped. The library does not read the image out of the compose file: any change to a named compose file means a dump, and a call that names no compose file at all means a dump too. The cost is a dump now and then for a change to another service. The library cannot tell the right compose file from a wrong one, such as Sail's `compose.yaml` next to production's `docker-compose.yml`. So each app's round names every compose file its deploy uses, and also the Dockerfile where the database image is built rather than pulled.

Two changes of the database image are still not seen. A floating tag such as `postgres:18-alpine` can move without a change in git, so each app pins the full version. And when a deploy landed the code but stopped before the database container was recreated, the next run compares the landed commit with itself and finds no change. The dump of the first run is then the way back, or a new one made by calling `deploy_dump` directly; each app's round writes that into its runbook.

An app calls it in one form: `deploy_dump_skippable … || deploy_dump … || exit 1`. `deploy_dump_skippable` exits 0 only when a skip is proved and 1 for every doubt, such as a git error. A function that was not carried into the job exits 127, so that too ends in a dump or in a stopped deploy, never in a skip. The status command is an external command with 60 seconds to answer. A shell function there fails, which means a dump.

Bash refuses a `local` for a global name the caller made readonly, and the function then goes on with the caller's value. So a refused `local` means a dump in `deploy_dump_skippable`, a refusal in `deploy_dump`, and a prune that removes nothing and says so in `deploy_dump_prune`.

A Postgres dump is read back in full with `pg_restore -f /dev/null`. `pg_restore -l` reads only the table of contents: on a real dump cut short it exited 0 on Postgres 16.16 and 18.6, and the full read exited 1. A MySQL dump must be a whole gzip file whose last line starts with `-- Dump completed` and does not end in a carriage return. That character means the dump went through a terminal, so the exec is `exec -T` or `exec -i`, never `-t`. The order is read back, then final name, then prune, so an older good dump is never removed for one that was not proved.

The time limit is set twice. The inner `timeout` runs in the container, because ending the docker client alone leaves the tool there holding its locks. The outer one ends a client that hangs. On MySQL, a server session that was waiting for another session's table lock stays until that lock is released, although `mysqldump` itself is gone.

Two facts for the app rounds. Killing the deploy job's shell does not stop a dump that is running: it finishes by itself. And a MySQL routine created by another user makes the dump refuse, because the app's user may not read it (seen on MySQL 8.4.13).

The library does not restore. Each app's round adds that to its runbook, and it restores into a fresh database: restoring over the live one leaves behind the tables a bad migration added.
