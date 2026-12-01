# The vendor/ permissions check lives in the deploy lib

`vendor-perms-check.sh`, its test and its mutant table moved from `scripts/` to `scripts/lib/deploy/`. A real deploy runs from what `fleet-deploy` exports, and that export holds only the app's `deploy.sh` and this repo's `scripts/lib/deploy/`. From `scripts/` the check was out of a deploy's reach, so a deploy could not refuse a world-writable vendor/ (card 1329, memento) without reading the file some other way. Reading it as a blob of origin/main out of `.git` was ruled out: it would be a second trust route beside the export, one the export's own checks never see.

The check is unchanged and still POSIX sh for bash and busybox ash; the gate's step 3 runs its test from the new path, and step 2 now shellchecks it with the rest of the lib. The test and the mutant table move with it so the check and its proof stay side by side; the test finds the check through its own directory, as before.

Each app's `deploy_lib_ready` lives in that app's `scripts/lib/gate/deploy-lib.sh`, not here, and this repo holds no template of it. An app whose deploy runs the check names `scripts/lib/deploy/vendor-perms-check.sh` among the files that must be present and non-empty, so a lib that lacks it fails before the deploy starts rather than at the step that needs it.

App gates still read the old literal path, `/srv/engineering-standards/scripts/vendor-perms-check.sh`, some of them as `sh -s` on stdin, so the old path stays as a tracked relative symlink to `lib/deploy/vendor-perms-check.sh`, never a wrapper, and those gates keep getting the real file's content. Each app re-points to `scripts/lib/deploy/vendor-perms-check.sh` in its own pull request, and the symlink is removed after the last one lands. This decision supersedes the sentence in decision vendor-is-never-world-writable that has apps read the check by literal path from `/srv/engineering-standards/scripts/`.

The lib's VERSION rises to 2026-12-01.1 and every stamped header moves with it, so one version names one tree (decision: deploy-lib-version-names-one-tree).
