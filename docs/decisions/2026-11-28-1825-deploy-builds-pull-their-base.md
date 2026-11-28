# Deploy builds pull their base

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
line they cannot see. It leaves a call alone when the caller already names `--pull` in any form
(reflection's `build --pull`, an explicit `--pull never` or `--pull=false`), so a pull is never doubled
and a caller's stated policy is never overridden. It also leaves alone a deploy with `--gated-by-hand`
(`BY_HAND=1`, passed by `deploy_compose` as `DEPLOY_COMPOSE_BY_HAND`): the rescue route must work while
the registry is down. A call through `$DEPLOY_COMPOSE` directly (not the function) does not see
`BY_HAND` and pulls.

What stays open. An implicit build (an `up`, `run` or `create` without `--build` of a service whose
image is missing) is compose's own and does not pull; covering it would mean pre-building every
`up`, which changes what a plain `up` does. A rollback in an app runbook does not go through
`BY_HAND`, so it needs its own route there. The pull happens at build time, after the deploy's
fast-forward, so a registry outage fails a deploy that has already landed; pulling the bases named by
the exported `buildcheck/` Dockerfiles before the fast-forward is the fix, and it needs a call in each
app's `deploy.sh`. Each app runs its own vendored copy of this lib, exported by fleet-deploy from the
app's `scripts/`, so the change reaches a deploy only once that app re-vendors it.
