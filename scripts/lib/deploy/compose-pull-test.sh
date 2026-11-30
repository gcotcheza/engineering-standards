#!/usr/bin/env bash
# Guards compose.sh's base pull (card 1400) against the stub docker of compose-fixture.sh; test.sh runs it as root.
#   DEPLOY_LIB_DIR=<copy> TMPDIR=<dir> compose-pull-test.sh
# shellcheck disable=SC2016
# shellcheck source-path=SCRIPTDIR source=compose-fixture.sh
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/compose-fixture.sh"

# Card 1400: every build pulls its base, so a cached base with fixed holes never ships; a caller's own --pull
# and a by-hand deploy are left as they are. decision: deploy-builds-pull-their-base
pcalls() { grep -v -e ' config ' -e '^git-as ' "${CF}/bin/argv" | sed "s|.*--env-file ${CENV} ||"; }
cfx pull-build
crun "${INIT}; deploy_compose build app"
equals 'pull: a plain build reaches docker with --pull' "$(pcalls)" 'build --pull app'
cfx pull-own
crun "${INIT}; deploy_compose --profile web build --pull vue symfony symfony-worker"
equals 'pull: a caller'"'"'s own build --pull reaches docker once, unchanged' "$(pcalls)" '--profile web build --pull vue symfony symfony-worker'
cfx pull-own-false
crun "${INIT}; deploy_compose build --pull=false app"
equals 'pull: a caller'"'"'s explicit --pull value is kept' "$(pcalls)" 'build --pull=false app'
cfx pull-up
crun "${INIT}; deploy_compose --profile web up -d --no-deps --build --force-recreate -t 5 web worker"
equals 'pull: up --build first builds the same services with --pull, then runs the caller'"'"'s up unchanged' "$(pcalls)" \
    $'--profile web build --pull web worker\n--profile web up -d --no-deps --build --force-recreate -t 5 web worker'
cfx pull-up-all
crun "${INIT}; deploy_compose up -d --build"
equals 'pull: up --build of every service builds every service with --pull' "$(pcalls)" $'build --pull\nup -d --build'
cfx pull-run
crun "${INIT}; deploy_compose run --build --rm -e X=1 app php artisan migrate --force"
equals 'pull: run --build pulls for its one service, never its command words' "$(pcalls)" \
    $'build --pull app\nrun --build --rm -e X=1 app php artisan migrate --force'
cfx pull-never
crun "${INIT}; deploy_compose up -d --pull never --build web"
equals 'pull: up --build with the caller'"'"'s --pull never builds nothing first' "$(pcalls)" 'up -d --pull never --build web'
cfx pull-never-eq
crun "${INIT}; deploy_compose up -d --pull=never --build web"
equals 'pull: and so does --pull=never' "$(pcalls)" 'up -d --pull=never --build web'
cfx pull-up-always
crun "${INIT}; deploy_compose up --build --pull always web"
equals 'pull: up --build --pull always still builds with --pull first (up --pull pulls images, not the base)' "$(pcalls)" \
    $'build --pull web\nup --build --pull always web'
cfx pull-run-missing
crun "${INIT}; deploy_compose run --build --pull=missing --rm app php artisan migrate"
equals 'pull: run --build --pull=missing still builds its one service with --pull first' "$(pcalls)" \
    $'build --pull app\nrun --build --pull=missing --rm app php artisan migrate'
cfx pull-other-never
crun "${INIT}; deploy_compose run --build --pull always -w never app true"
equals 'pull: a later option whose value is never is no --pull never' "$(pcalls)" \
    $'build --pull app\nrun --build --pull always -w never app true'
cfx pull-plain
crun "${INIT}; deploy_compose up -d; deploy_compose exec -T app true; deploy_compose create app"
equals 'pull: up, exec and create without --build are unchanged' "$(pcalls)" $'up -d\nexec -T app true\ncreate app'
cfx pull-by-hand
crun "BY_HAND=1; ${INIT}; COMPOSE=\$DEPLOY_COMPOSE; \$COMPOSE build app; \$COMPOSE up -d --build web"
equals 'pull: a by-hand deploy (the rescue route) never needs the registry, through $DEPLOY_COMPOSE as the apps call it' "$(pcalls)" $'build app\nup -d --build web'
cfx pull-app-shape
crun "${INIT}; COMPOSE=\$DEPLOY_COMPOSE; \$COMPOSE build app"
equals 'pull: a gated deploy through $DEPLOY_COMPOSE as the apps call it pulls' "$(pcalls)" 'build --pull app'
cfx pull-env-by-hand
crun "${INIT}; DEPLOY_COMPOSE_BY_HAND=1 \$DEPLOY_COMPOSE build app"
equals 'pull: an inherited DEPLOY_COMPOSE_BY_HAND does not skip the pull of a gated deploy' "$(pcalls)" 'build --pull app'
cfx pull-tracked
crun "${INIT}; printf ' M app/Models/User.php\n' >${CF}/bin/tracked; deploy_compose up -d --build web"
contains 'pull: a refused up --build' "${OUT}" 'REFUSED: '
equals 'pull: and no build --pull runs first' "$(pcalls)" ''
cfx pull-policy; cjson '.services.app.privileged = true'
crun "${INIT}; deploy_compose build app"
contains 'pull: a policy refusal' "${OUT}" 'REFUSED: compose app sets privileged'
equals 'pull: and no build reaches docker' "$(pcalls)" ''

if [ "${fails}" -eq 0 ]; then printf '\ncompose-pull-test: all checks passed\n'; exit 0; fi
printf '\ncompose-pull-test: %s check(s) failed\n' "${fails}" >&2
exit 1
