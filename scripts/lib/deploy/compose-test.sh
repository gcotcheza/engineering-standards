#!/usr/bin/env bash
# Guards scripts/lib/deploy/compose.sh against a stub docker. test.sh runs it as root; the red proofs run it
# as nobody, with DEPLOY_ROOT_UID standing in for root and the root-only cases skipped by name.
#   DEPLOY_LIB_DIR=<copy> TMPDIR=<a dir the nobody user can traverse, e.g. mode 755> compose-test.sh
# shellcheck disable=SC2016
# shellcheck source-path=SCRIPTDIR source=compose-fixture.sh
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/compose-fixture.sh"

cfx clean
crun "${INIT}; deploy_compose up -d; deploy_compose exec -T app true"
contains 'compose: a clean export passes the policy' "${OUT}" "COMPOSE root's files: docker-compose.yml at ${COMPOSE_SHA:0:12}, env ${CENV}, policy clean"
equals 'compose: and exits 0' "${RC}" 0
contains 'compose: every call names the exported file, the project directory and root'"'"'s env file' "${ARGV}" \
    "compose --project-directory ${CROOT} -p demo -f ${CRUN}/compose/docker-compose.yml --env-file ${CENV} up -d"
equals 'compose: the policy, the first call, reads every profile'"'"'s services, without resolving env files' "$(head -1 "${CF}/bin/argv")" \
    "compose --project-directory ${CROOT} -p demo -f ${CRUN}/compose/docker-compose.yml --env-file ${CENV} --profile * config --no-env-resolution --format json"
absent 'compose: never the tree'"'"'s docker-compose.yml' "${ARGV}" "${CROOT}/docker-compose.yml"
absent 'compose: never the tree'"'"'s .env' "${ARGV}" "${CROOT}/.env"
equals 'compose: the env-key call, the second, reads the same files and root'"'"'s env file, uninterpolated' "$(sed -n 2p "${CF}/bin/argv")" \
    "compose --project-directory ${CROOT} -p demo -f ${CRUN}/compose/docker-compose.yml --env-file ${CENV} --profile * config --no-interpolate --format json"
equals 'compose: and up makes the same env-key call, by the same argv' "$(grep -- '--no-interpolate' "${CF}/bin/argv" | sort | uniq -c | sed 's/^ *//')" \
    "2 compose --project-directory ${CROOT} -p demo -f ${CRUN}/compose/docker-compose.yml --env-file ${CENV} --profile * config --no-interpolate --format json"
equals 'compose: up checks the policy and the build context, exec does not (config runs twice at init, twice at up)' "$(grep -c ' config ' "${CF}/bin/argv")" 4
equals 'compose: and the build check reads every profile too' "$(grep -c -- "--profile \* config" "${CF}/bin/argv")" 4

cfx env-dropped
C_EXTRA='COMPOSE_FILE=/tmp/evil.yml COMPOSE_PROFILES=evil'
crun "${INIT}; deploy_compose ps"
equals 'compose: no COMPOSE_* from the caller reaches docker' "$(cat "${CF}/bin/env" 2>/dev/null)" ''

cfx caller-file
crun "${INIT}; deploy_compose -f ${CROOT}/docker-compose.yml up -d"
contains 'compose: a caller'"'"'s own -f is refused' "${OUT}" 'REFUSED: a caller names no compose file, env file, project directory or name'
absent 'compose: and that file is never handed to docker' "${ARGV}" "${CROOT}/docker-compose.yml"
# Card 372: every spelling compose parses for its file, name, env file and directory (and its hidden
# --workdir), joined or not.
for a in -f/tmp/evil.yml -f=/tmp/evil.yml --file=/tmp/evil.yml '-pevil' '-p=evil' '--project-name=evil' \
    --env-file=/tmp/x.env --project-directory=/tmp '-p evil' '--file /tmp/evil.yml' '--profile x -f/tmp/evil.yml' \
    '--profile -x -pevil' --workdir=/tmp '--workdir /tmp'; do
    n=$((${n:-0} + 1)); cfx "caller-joined-${n}"
    crun "${INIT}; deploy_compose ${a} up -d"
    contains "compose: a caller's own ${a} is refused" "${OUT}" 'REFUSED: a caller names no compose file, env file, project directory or name'
    absent "compose: and docker never runs up (${a})" "${ARGV}" ' up -d'
done
# -f after the command is the command's own (logs, rm), and --x=y before it is no short option.
for a in '--profile web logs -f app' 'rm -f -s app' '--progress=plain up -d'; do
    n=$((${n:-0} + 1)); cfx "caller-sub-flags-${n}"
    crun "${INIT}; deploy_compose ${a}"
    equals "compose: ${a} exits" "${RC}" 0
    contains "compose: and docker runs ${a}" "${ARGV}" "--env-file ${CENV} ${a}"
done

cfx no-init
crun 'deploy_compose ps'
contains 'compose: deploy_compose before init refuses' "${OUT}" 'REFUSED: deploy_compose_init has not run.'

# B1: a missing piece refuses and names fleet-deploy (an export from the 317 fleet-deploy has none).
cfx no-compose-dir; rm -rf "${CRUN}/compose"
crun "${INIT}"
contains 'pieces: no compose/ beside scripts/ refuses' "${OUT}" "REFUSED: ${CRUN}/compose is missing: this deploy.sh was not exported by a fleet-deploy that carries the compose files (packet 320). Deploy with: fleet-deploy <app> <PR#>"
equals 'pieces: and no docker call is made' "${ARGV}" ''
cfx no-export-sha; rm -f "${CRUN}/export-sha"
crun "${INIT}"
contains 'pieces: no export-sha refuses' "${OUT}" "REFUSED: ${CRUN}/export-sha is missing"
cfx no-named-file
crun 'DEPLOY_COMPOSE_FILES=docker-compose.prod.yml; '"${INIT}"
contains 'pieces: a named file not exported refuses' "${OUT}" "REFUSED: ${CRUN}/compose/docker-compose.prod.yml is missing"
cfx odd-name
crun 'DEPLOY_COMPOSE_FILES=../x.yml; '"${INIT}"
contains 'pieces: a file name with a path refuses' "${OUT}" "REFUSED: '../x.yml' is not a compose file name"
cfx no-env; rm -f "${CENV}"
crun "${INIT}"
contains 'pieces: no root env file refuses' "${OUT}" "REFUSED: ${CENV} is not a root 600 file in a root 700 directory"
cfx env-644; chmod 644 "${CENV}"
crun "${INIT}"
contains 'pieces: a 644 env file refuses' "${OUT}" "REFUSED: ${CENV} is not a root 600 file in a root 700 directory"
cfx env-link; mv "${CENV}" "${CF}/real.env"; ln -s "${CF}/real.env" "${CENV}"
crun "${INIT}"
contains 'pieces: an env file that is a symlink refuses' "${OUT}" "REFUSED: ${CENV} is not a root 600 file in a root 700 directory"
cfx env-dir-755; chmod 755 "${CF}/app-env"
crun "${INIT}"
contains 'pieces: an env dir others can enter refuses' "${OUT}" "REFUSED: ${CENV} is not a root 600 file in a root 700 directory"
if root_only_case 'pieces: an env file the app user owns refuses'; then
    cfx env-nobody; chown nobody "${CENV}"
    crun "${INIT}"
    contains 'pieces: an env file the app user owns refuses' "${OUT}" "REFUSED: ${CENV} is not a root 600 file in a root 700 directory"
fi
cfx sha-moved
crun "deploy_compose_init 2222222222222222222222222222222222222222"
contains 'pieces: compose files exported at another sha refuse' "${OUT}" "REFUSED: the compose files were exported at ${COMPOSE_SHA}, not the merge 2222222222222222222222222222222222222222 this deploy lands."
cfx run-mode-direct; rm -rf "${CRUN}/compose"
OUT="$(bash -- "${CRUN}/scripts/lib/deploy/compose.sh" run "${CROOT}" "${CF}/bin/docker" "${CENV}" docker-compose.yml -- up -d 2>&1)"
contains 'pieces: run mode checks the pieces itself' "${OUT}" "REFUSED: ${CRUN}/compose is missing"
equals 'pieces: and calls no docker' "$(cat "${CF}/bin/argv" 2>/dev/null)" ''

# B2: one case per refusal; the message names service and key, never a value.
policy_case() { # key, jq edit, expected sentence; "sets <key>," means its F rule, not the allow-list
    local want=$3
    [[ $want != *, ]] || want="$want which root's compose does not run"
    cfx "policy-$1"
    cjson "$2"
    crun "${INIT}; deploy_compose up -d"
    contains "policy $1: refused" "${OUT}" "REFUSED: ${want}"
    absent "policy $1: nothing runs" "${ARGV}" ' up -d'
}
policy_case privileged '.services.app.privileged = true' 'compose app sets privileged, which root'"'"'s compose does not run (policy, backlog 320)'
policy_case pid '.services.app.pid = "host"' 'compose app sets pid,'
policy_case ipc '.services.app.ipc = "host"' 'compose app sets ipc,'
policy_case network_mode '.services.app.network_mode = "host"' 'compose app sets network_mode,'
policy_case cap_add '.services.app.cap_add = ["SYS_ADMIN"]' 'compose app sets cap_add,'
policy_case devices '.services.app.devices = [{source: "/dev/kmsg", target: "/dev/kmsg"}]' 'compose app sets devices,'
policy_case security_opt '.services.app.security_opt = ["label:disable"]' 'compose app sets security_opt,'
policy_case docker_sock '.services.app.volumes += [{type: "bind", source: "/var/run/docker.sock", target: "/var/run/docker.sock"}]' 'compose app sets volumes (docker.sock),'
policy_case build_secrets '.services.app.build.secrets = [{source: "s"}]' 'compose app sets build.secrets,'
policy_case build_ssh '.services.app.build.ssh = ["default"]' 'compose app sets build.ssh,'
policy_case build_contexts '.services.app.build.additional_contexts = {extra: "/etc"}' 'compose app sets build.additional_contexts,'
policy_case bind_outside '.services.app.volumes[0].source = "/etc"' 'compose app: volumes reaches outside'
policy_case env_file_outside '.services.app.env_file = [{path: "/etc/shadow"}]' 'compose app: env_file reaches outside'
policy_case context_outside '.services.app.build.context = "/"' 'compose app: build.context reaches outside'
policy_case driver_opts '.volumes.data.driver_opts = {type: "none", o: "bind", device: "/etc"}' 'compose volume data sets driver_opts,'
policy_case secret_file '.secrets = {s: {file: "/etc/hostname"}}' 'compose secret s: file reaches outside'
policy_case config_file '.configs = {c: {file: "/etc/hostname"}}' 'compose config c: file reaches outside'
cfx policy-bind-link; ln -s /etc "${CROOT}/storage"
crun "${INIT}"
contains 'policy bind_link: a bind inside ROOT that is a symlink out is refused' "${OUT}" 'REFUSED: compose app: volumes reaches outside'
cfx policy-relative; cjson '.services.app.volumes[0].source = "storage"'
crun "${INIT}"
contains 'policy relative: a path that is not absolute is refused' "${OUT}" 'REFUSED: compose app: volumes reaches outside'
cfx policy-jq; printf 'not json\n' >"${CF}/config.json"
crun "${INIT}"
contains 'policy jq: config jq cannot read refuses' "${OUT}" 'REFUSED: jq could not read the compose config'

# B3: the build context is the merged one, checked right before anything that can build.
build_case() { # name, setup, expected sentence
    cfx "build-$1"
    eval "$2"
    crun "${INIT}; deploy_compose build app"
    local want=${3//@ROOT@/${CROOT}}
    contains "build $1: refused" "${OUT}" "REFUSED: ${want//@RUN@/${CRUN}}"
    absent "build $1: nothing is built" "${ARGV}" ' build '
}
cfx build-clean
crun "${INIT}; deploy_compose build app"
contains 'build clean: a clean context builds' "${ARGV}" "--env-file ${CENV} build --pull app"
build_case differs 'printf "RUN id\n" >>"${CROOT}/docker/app/Dockerfile"' "@ROOT@/docker/app/Dockerfile differs from the merged commit, so nothing is built"
build_case missing 'printf x >"${CRUN}/buildcheck/docker/app/entry.sh"' "@ROOT@/docker/app/entry.sh is missing, not a plain file, or reached through a symlink"
build_case link 'mv "${CROOT}/docker/app/Dockerfile" "${CF}/Df"; ln -s "${CF}/Df" "${CROOT}/docker/app/Dockerfile"' "@ROOT@/docker/app/Dockerfile is missing, not a plain file, or reached through a symlink"
build_case untracked 'printf x >"${CROOT}/docker/app/extra"' "@ROOT@/docker/app/extra is not in the merged commit (untracked, or a link), so nothing is built"
build_case ctx_dockerfile 'mkdir -p "${CROOT}/api"; printf "FROM x\n" >"${CROOT}/api/Dockerfile"; cjson ".services.app.build.context = \"\(\$r)/api\""' "@ROOT@/api/Dockerfile is not in the merged commit, so nothing is built"
build_case ctx_dockerignore 'mkdir -p "${CROOT}/api" "${CRUN}/buildcheck/api"; printf "FROM x\n" | tee "${CROOT}/api/Dockerfile" >"${CRUN}/buildcheck/api/Dockerfile"; printf "*\n" >"${CROOT}/api/.dockerignore"; cjson ".services.app.build.context = \"\(\$r)/api\""' "@ROOT@/api/.dockerignore is not in the merged commit, so nothing is built"
build_case no_buildcheck 'rm -rf "${CRUN}/buildcheck"' "@RUN@/buildcheck is missing"
cfx build-up-dirty; printf 'RUN id\n' >>"${CROOT}/docker/app/Dockerfile"
crun "${INIT}; deploy_compose --profile build up -d"
contains 'build up: up (after a --profile) checks the context too' "${OUT}" "REFUSED: ${CROOT}/docker/app/Dockerfile differs"

# Card 363: a build or an up re-reads the tracked files as the app user inside compose.sh run, so
# every route to it does: deploy_compose, and $DEPLOY_COMPOSE in a job's own bash -c.
cfx tracked-clean
GITC='--no-optional-locks -c core.fsmonitor=false -c core.useReplaceRefs=false'
STATUS="-C ${CROOT} ${GITC} status --porcelain --untracked-files=no"
crun "${INIT}; deploy_compose build app; deploy_compose up -d; deploy_compose create; deploy_compose ps; deploy_compose exec -T app true"
equals 'tracked: build, up and create each re-read the tracked files as the app user, ps and exec do not' \
    "$(grep -cxF -- "git-as demo ${STATUS}" <<<"${ARGV}")" 3
contains 'tracked: the check, status, flags then HEAD, comes before the build' "${ARGV}" \
    "git-as demo ${STATUS}"$'\n'"git-as demo -C ${CROOT} ${GITC} ls-files -v"$'\n'"git-as demo -C ${CROOT} ${GITC} rev-parse --show-toplevel --verify -q HEAD"$'\ncompose --project-directory '"${CROOT}"
cfx tracked-edited
crun "${INIT}; printf ' M app/Models/User.php\n' >${CF}/bin/tracked; deploy_compose --profile web up -d"
contains 'tracked: a tracked file edited between the merge and the up is refused' "${OUT}" \
    "REFUSED: tracked files in ${CROOT} are modified since the fast-forward, so nothing is built over them:  M app/Models/User.php"
absent 'tracked: and compose never runs up' "${ARGV}" ' up -d'
cfx tracked-job
crun "${INIT}; printf ' M app/Models/User.php\n' >${CF}/bin/tracked; COMPOSE=\$DEPLOY_COMPOSE; job=\"\$COMPOSE build app; \$COMPOSE up -d\"; bash -c \"\$job\""
equals 'tracked: $DEPLOY_COMPOSE in a bash -c job refuses the build and the up' \
    "$(grep -c "^REFUSED: tracked files in ${CROOT} are modified since the fast-forward" <<<"${OUT}")" 2
absent 'tracked: and compose never builds (job)' "${ARGV}" ' build '
absent 'tracked: and compose never runs up (job)' "${ARGV}" ' up -d'
cfx tracked-git-fails
crun "${INIT}; echo 128 >${CF}/bin/git-rc; deploy_compose up -d"
contains 'tracked: a git status that fails is refused, never read as clean' "${OUT}" \
    "REFUSED: git status exited 128 in ${CROOT}, so the tracked files are not known to be the merge and nothing is built over them"
absent 'tracked: and compose never runs up (git failed)' "${ARGV}" ' up -d'
cfx tracked-git-hangs
: >"${CF}/bin/git-hangs"
C_EXTRA='DEPLOY_GIT_TIMEOUT=1'
C_TIMEOUT=60
crun "${INIT}; deploy_compose up -d"
contains 'tracked: a git status that never answers is refused as a timeout' "${OUT}" \
    "REFUSED: git did not answer in 1s in ${CROOT}, so the tracked files are not known to be the merge and nothing is built over them"
absent 'tracked: and compose never runs up (git hung)' "${ARGV}" ' up -d'
# Card 371: compose builds a missing image on any run, so every run re-reads the tracked files like build and up.
cfx tracked-run-build
crun "${INIT}; printf ' M app/Models/User.php\n' >${CF}/bin/tracked; deploy_compose run --build --rm app true"
contains 'tracked: run --build over a tracked file edited after the merge is refused' "${OUT}" \
    "REFUSED: tracked files in ${CROOT} are modified since the fast-forward, so nothing is built over them:  M app/Models/User.php"
absent 'tracked: and compose never runs run --build' "${ARGV}" ' run --build'
cfx tracked-run-plain
crun "${INIT}; printf ' M app/Models/User.php\n' >${CF}/bin/tracked; deploy_compose run --rm app true; deploy_compose --profile web run --rm app true"
equals 'tracked: a plain run over a tracked file edited after the merge is refused, with and without --profile' \
    "$(grep -c "^REFUSED: tracked files in ${CROOT} are modified since the fast-forward" <<<"${OUT}")" 2
absent 'tracked: and compose never runs a plain run' "${ARGV}" ' run --rm app true'
cfx tracked-run-clean
crun "${INIT}; deploy_compose run --rm app true"
equals 'tracked: a clean plain run passes after one re-read' "$(grep -cxF -- "git-as demo -C ${CROOT} ${GITC} status --porcelain --untracked-files=no" <<<"${ARGV}")" 1
contains 'tracked: and it runs' "${ARGV}" ' run --rm app true'
equals 'tracked: and exits 0' "${RC}" 0

# Card 363: a tree reset to another clean commit is refused too; HEAD is read as the app user after status.
OTHER_SHA=3333333333333333333333333333333333333333
cfx head-match
STATUS="-C ${CROOT} ${GITC} status --porcelain --untracked-files=no"
LSFILES="git-as demo -C ${CROOT} ${GITC} ls-files -v"
REVPARSE="git-as demo -C ${CROOT} ${GITC} rev-parse --show-toplevel --verify -q HEAD"
crun "${INIT}; deploy_compose build app; deploy_compose up -d"
equals 'head: build and up each read HEAD as the app user' "$(grep -cxF -- "${REVPARSE}" <<<"${ARGV}")" 2
contains 'head: after the tracked files and their flags' "${ARGV}" "git-as demo ${STATUS}"$'\n'"${LSFILES}"$'\n'"${REVPARSE}"
contains 'head: a HEAD at the exported merge builds' "${ARGV}" ' build --pull app'
contains 'head: and runs up' "${ARGV}" ' up -d'
equals 'head: and exits 0' "${RC}" 0
cfx head-reset
crun "${INIT}; echo ${OTHER_SHA} >${CF}/bin/head; deploy_compose up -d"
contains 'head: a clean tree reset to another commit is refused, naming both shas' "${OUT}" \
    "REFUSED: HEAD in ${CROOT} is ${OTHER_SHA}, not the merge ${COMPOSE_SHA} fleet-deploy exported, so nothing is built over it"
absent 'head: and compose never runs up (reset)' "${ARGV}" ' up -d'
cfx head-reset-job
crun "${INIT}; echo ${OTHER_SHA} >${CF}/bin/head; COMPOSE=\$DEPLOY_COMPOSE; job=\"\$COMPOSE build app; \$COMPOSE run --rm app true\"; bash -c \"\$job\""
equals 'head: $DEPLOY_COMPOSE in a bash -c job refuses the build and the run' \
    "$(grep -c "^REFUSED: HEAD in ${CROOT} is ${OTHER_SHA}, not the merge" <<<"${OUT}")" 2
absent 'head: and compose never builds (job)' "${ARGV}" ' build '
cfx head-git-fails
crun "${INIT}; echo 128 >${CF}/bin/head-rc; deploy_compose up -d"
contains 'head: a rev-parse that fails is refused, never read as the merge' "${OUT}" \
    "REFUSED: git rev-parse HEAD failed in ${CROOT}, so HEAD is not known to be the merge ${COMPOSE_SHA} and nothing is built over it"
absent 'head: and compose never runs up (rev-parse failed)' "${ARGV}" ' up -d'
cfx head-export-empty
crun "${INIT}; : >${CRUN}/export-sha; : >${CF}/bin/head; deploy_compose up -d"
contains 'head: an empty export and an empty HEAD are refused, never equal' "${OUT}" \
    "REFUSED: HEAD in ${CROOT} is nothing, not the merge (none) fleet-deploy exported, so nothing is built over it"
absent 'head: and compose never runs up (empty export)' "${ARGV}" ' up -d'
cfx head-dirty-still
crun "${INIT}; printf ' M app/Models/User.php\n' >${CF}/bin/tracked; deploy_compose up -d"
contains 'head: an edited tracked file at the merge HEAD is still refused' "${OUT}" \
    "REFUSED: tracked files in ${CROOT} are modified since the fast-forward, so nothing is built over them:  M app/Models/User.php"
absent 'head: and compose never runs up (dirty at the merge)' "${ARGV}" ' up -d'
cfx flags-skip
crun "${INIT}; printf 'H docker-compose.yml\nS docker/app/Dockerfile\n' >${CF}/bin/flags; deploy_compose up -d"
contains 'flags: a skip-worktree file is refused, by name' "${OUT}" \
    "REFUSED: ${CROOT} marks docker/app/Dockerfile skip-worktree or assume-unchanged, so git status never read it and nothing is built over it"
absent 'flags: and compose never runs up (skip-worktree)' "${ARGV}" ' up -d'
cfx flags-assume
crun "${INIT}; printf 'H docker-compose.yml\nh .env\n' >${CF}/bin/flags; deploy_compose up -d"
contains 'flags: an assume-unchanged file is refused, by name' "${OUT}" "REFUSED: ${CROOT} marks .env skip-worktree or assume-unchanged"
absent 'flags: and compose never runs up (assume-unchanged)' "${ARGV}" ' up -d'
cfx toplevel-moved
crun "${INIT}; echo ${CF}/elsewhere >${CF}/bin/top; deploy_compose up -d"
contains 'toplevel: a core.worktree pointing git at another tree is refused' "${OUT}" \
    "REFUSED: git in ${CROOT} reads the work tree ${CF}/elsewhere (a core.worktree), so nothing is built over it"
absent 'toplevel: and compose never runs up' "${ARGV}" ' up -d'

# Card 363 review: the same attacks against real git, through a git-as that drops the user and runs git.
rg() { /usr/bin/git -C "${CROOT}" -c user.name=t -c user.email=t@t "$@"; }
real_git() { # name; CROOT becomes a repo at one commit, export-sha that commit
    cfx "real-$1"
    rm -rf -- "${CROOT:?}/.git"
    cat >"${CF}/bin/git-as" <<'SH'
#!/bin/sh
printf 'git-as %s\n' "$*" >>"$(dirname "$0")/argv"
shift
exec /usr/bin/git "$@"
SH
    printf 'merged\n' >"${CROOT}/app.php"
    rg init -q -b main && rg add app.php docker docker-compose.yml .env && rg commit -qm merge && rg rev-parse HEAD >"${CRUN}/export-sha" && RINIT="deploy_compose_init $(cat "${CRUN}/export-sha")"
}
real_git clean || fail 'real: fixture (clean)'
crun "${RINIT}; deploy_compose up -d"
contains 'real: a clean tree at the merge runs up under real git' "${ARGV}" ' up -d'
real_git replace || fail 'real: fixture (replace)'
printf 'evil\n' >"${CROOT}/app.php"
{ rg commit -qam evil && rg replace "$(cat "${CRUN}/export-sha")" "$(rg rev-parse HEAD)" && rg update-ref refs/heads/main "$(cat "${CRUN}/export-sha")" && rg checkout -qf main; } || fail 'real: fixture (replace ref)'
equals 'real: HEAD names the merge' "$(rg rev-parse HEAD)" "$(cat "${CRUN}/export-sha")"
equals 'real: while the tree holds the evil file' "$(cat "${CROOT}/app.php")" 'evil'
crun "${RINIT}; deploy_compose up -d"
contains 'real: a replace ref over the merge is refused' "${OUT}" "REFUSED: tracked files in ${CROOT} are modified since the fast-forward"
absent 'real: and compose never runs up (replace)' "${ARGV}" ' up -d'
real_git skip || fail 'real: fixture (skip)'
rg update-index --skip-worktree app.php && printf 'evil\n' >"${CROOT}/app.php"
crun "${RINIT}; deploy_compose up -d"
contains 'real: an edit hidden by skip-worktree is refused' "${OUT}" "REFUSED: ${CROOT} marks app.php skip-worktree"
absent 'real: and compose never runs up (skip-worktree)' "${ARGV}" ' up -d'
real_git worktree || fail 'real: fixture (worktree)'
mkdir "${CF}/clean" && cp -a "${CROOT}/app.php" "${CROOT}/docker" "${CROOT}/docker-compose.yml" "${CROOT}/.env" "${CF}/clean/" && printf 'evil\n' >"${CROOT}/app.php"
rg config core.worktree "${CF}/clean"
crun "${RINIT}; deploy_compose up -d"
contains 'real: a core.worktree at a clean copy is refused' "${OUT}" "REFUSED: git in ${CROOT} reads the work tree ${CF}/clean (a core.worktree)"
absent 'real: and compose never runs up (core.worktree)' "${ARGV}" ' up -d'

# 2026-10-11.1: a planted .git is refused before git-as runs; the stub opens HEAD as git does.
plain_case() { # name, setup run in CROOT/.git
    cfx "plain-$1"
    (cd "${CROOT}/.git" && eval "$2")
    C_TIMEOUT=30 crun "${INIT}; deploy_compose up -d"
    equals "plain $1: refused, not waited on" "RC=${RC}" 'RC=1'
    contains "plain $1: and says why" "${OUT}" "REFUSED: ${CROOT}/.git is not a plain git directory (a link, a FIFO or a non-file where git reads), so git is not run in it"
    absent "plain $1: and git-as never runs" "${ARGV}" 'git-as '
    absent "plain $1: and nothing runs" "${ARGV}" ' up -d'
}
plain_case head_fifo 'rm HEAD; mkfifo HEAD'
plain_case head_link 'mv HEAD ../HEAD-file; ln -s ../HEAD-file HEAD'
plain_case config_fifo 'mkfifo config'
plain_case worktree_fifo 'mkdir -p worktrees/w; mkfifo worktrees/w/HEAD'
plain_case gitdir_link 'cd .. && mv .git real.git && ln -s real.git .git'
cfx plain-regular
crun "${INIT}; deploy_compose up -d"
contains 'plain: a regular HEAD still reaches git-as and up' "${ARGV}" "git-as demo -C ${CROOT} ${GITC} status"

# B4: a value from the app's .env is read as the app user, never through root's eyes.
if root_only_case 'env value: read as the app user (sudo)'; then
    cfx env-value; chown -R nobody "${CF}/www"; chmod 711 "${WORK}" "${CF}"
    printf 'APP_URL=https://demo.invalid\n' >"${CROOT}/.env"; chown nobody "${CROOT}/.env"
    crun 'printf "VAL=%s\n" "$(DEPLOY_APP_USER=nobody deploy_app_env_value APP_URL)"'
    contains 'env value: read as the app user' "${OUT}" 'VAL=https://demo.invalid'
    rm -f "${CROOT}/.env"; printf 'APP_URL=root-only\n' >"${CF}/root-only"; chmod 600 "${CF}/root-only"; ln -s "${CF}/root-only" "${CROOT}/.env"
    crun 'printf "VAL=%s\n" "$(DEPLOY_APP_USER=nobody deploy_app_env_value APP_URL)"'
    contains 'env value: a link to a root-only file refuses' "${OUT}" "REFUSED: ${CROOT}/.env could not be read as nobody (sudo)"
    absent 'env value: and never its content' "${OUT}" 'root-only'
fi

# Fix round 1: security_opt allows only no-new-privileges; host uts/userns/cgroup; root's bind list.
for form in 'no-new-privileges:true' 'no-new-privileges=true' 'no-new-privileges'; do
    cfx "secopt-ok-${form//[:=]/-}"; cjson ".services.app.security_opt = [\"${form}\"]"
    crun "${INIT}"
    contains "policy security_opt allows ${form}" "${OUT}" 'policy clean'
done
policy_case secopt_seccomp '.services.app.security_opt = ["seccomp:unconfined"]' 'compose app sets security_opt,'
policy_case secopt_apparmor '.services.app.security_opt = ["apparmor=unconfined"]' 'compose app sets security_opt,'
policy_case secopt_mixed '.services.app.security_opt = ["no-new-privileges:true", "label:disable"]' 'compose app sets security_opt,'
policy_case uts '.services.app.uts = "host"' 'compose app sets uts,'
policy_case userns_mode '.services.app.userns_mode = "host"' 'compose app sets userns_mode,'
policy_case cgroup '.services.app.cgroup = "host"' 'compose app sets cgroup,'

bind_case() { # name, list content, bind source, expect: clean or a refusal sentence
    cfx "binds-$1"
    mkdir -p "${CF}/audio/sub"
    printf '%s' "${2//@CF@/${CF}}" >"${CBINDS}"
    cjson ".services.app.volumes += [{type: \"bind\", source: \"${3//@CF@/${CF}}\", target: \"/a\"}]"
    crun "${INIT}"
    if [ "$4" = clean ]; then contains "binds $1: passes" "${OUT}" 'policy clean'
    else contains "binds $1: refused" "${OUT}" "REFUSED: ${4//@CF@/${CF}}"; fi
}
bind_case listed $'# audio\n\n@CF@/audio\n' '@CF@/audio' clean
bind_case unlisted $'@CF@/audio\n' '@CF@/other' 'compose app: volumes reaches outside'
bind_case prefix $'@CF@/audio\n' '@CF@/audio/sub' 'compose app: volumes reaches outside'
bind_case hard $'/var/lib/fleet/x\n' '/var/lib/fleet/x' 'compose app: volumes reaches outside'
bind_case relative $'audio\n' '@CF@/audio' '@CF@/app-binds/demo has a line that is not an absolute path'
cfx binds-link; mkdir -p "${CF}/audio"; ln -s "${CF}/audio" "${CF}/audio-link"; printf '%s\n' "${CF}/audio-link" >"${CBINDS}"
cjson ".services.app.volumes += [{type: \"bind\", source: \"${CF}/audio\", target: \"/a\"}]"
crun "${INIT}"
contains 'binds link: a listed symlink is compared by its real path' "${OUT}" 'policy clean'
cfx binds-writable; printf '%s\n' "${CF}/audio" >"${CBINDS}"; chmod 664 "${CBINDS}"
cjson ".services.app.volumes += [{type: \"bind\", source: \"${CF}/audio\", target: \"/a\"}]"
crun "${INIT}"
contains 'binds writable: a group-writable list refuses' "${OUT}" "REFUSED: ${CBINDS} is not a root-owned file in a root-owned directory that only root can write"
cfx binds-dir-writable; printf '%s\n' "${CF}/audio" >"${CBINDS}"; chmod 775 "${CF}/app-binds"
crun "${INIT}"
contains 'binds dir writable: a group-writable list directory refuses' "${OUT}" "REFUSED: ${CBINDS} is not a root-owned file"
cfx binds-not-volumes; printf '%s\n' "${CF}/audio" >"${CBINDS}"; cjson ".services.app.env_file = [{path: \"${CF}/audio\"}]"
crun "${INIT}"
contains 'binds not-volumes: the list frees binds only, not env_file' "${OUT}" 'REFUSED: compose app: env_file reaches outside'

# Fix round 2: more host escapes, watch, the dockerfile's place, the policy again at exec, the seven argv guards.
policy_case device_cgroup_rules '.services.app.device_cgroup_rules = ["c 1:3 mr"]' 'compose app sets device_cgroup_rules,'
policy_case net_container '.services.app.network_mode = "container:abc"' 'compose app sets network_mode (container:),'
policy_case pid_container '.services.app.pid = "container:abc"' 'compose app sets pid (container:),'
policy_case ipc_container '.services.app.ipc = "container:abc"' 'compose app sets ipc (container:),'
policy_case volumes_from '.services.app.volumes_from = ["container:abc"]' 'compose app sets volumes_from (container:),'
policy_case provider '.services.app.provider = {type: "model"}' 'compose app sets provider,'
policy_case build_privileged '.services.app.build.privileged = true' 'compose app sets build.privileged,'
policy_case build_entitlements '.services.app.build.entitlements = ["network.host"]' 'compose app sets build.entitlements,'
policy_case build_network '.services.app.build.network = "host"' 'compose app sets build.network,'
while read -r name v; do
    policy_case "build_provenance_${name}" ".services.app.build.provenance = ${v}" 'compose app sets build.provenance other than false,'
done <<'CASES'
bool_true true
str_true "true"
str_cap_false "False"
str_mode_max "mode=max"
str_max "max"
str_zero "0"
str_empty ""
null null
CASES
for v in str_false:'"false"' bool_false:false; do
    cfx "build-provenance-${v%%:*}"; cjson ".services.app.build.provenance = ${v#*:}"
    crun "${INIT}; deploy_compose up -d"
    absent "build provenance ${v%%:*}: not refused" "${OUT}" 'REFUSED'
    contains "build provenance ${v%%:*}: compose runs" "${ARGV}" "--env-file ${CENV} up -d"
done
policy_case volume_external '.volumes.data.external = true' 'compose volume data sets external,'
policy_case network_driver_host '.networks = {n: {driver: "host"}}' 'compose network n sets driver host,'
policy_case network_external_host '.networks = {n: {external: true, name: "host"}}' 'compose network n sets external host,'
cfx policy-listed-forms; cjson '.networks = {"whisper-net": {external: true, name: "whisper-net"}, m: {driver: "bridge", ipam: {}}} | .volumes.data.driver = "local" | ."x-common" = {a: 1}'
crun "${INIT}"
contains 'policy listed forms: the shared external whisper-net, bridge, an empty ipam, a local volume and an x- key pass' "${OUT}" 'policy clean'
cfx watch
crun "${INIT}; deploy_compose watch"
contains 'compose: watch is refused' "${OUT}" 'REFUSED: compose watch copies the app tree into running containers, so root does not run it'
absent 'compose: and never reaches docker' "${ARGV}" ' watch'
build_case dockerfile_outside 'printf "FROM x\n" | tee "${CROOT}/Dockerfile" >"${CRUN}/buildcheck/Dockerfile"; cjson ".services.app.build.dockerfile = \"../../Dockerfile\""' "build.dockerfile @ROOT@/docker/app/../../Dockerfile is outside its context @ROOT@/docker/app, so nothing is built"
cfx policy-swap
crun "${INIT}; ln -s /etc ${CROOT}/storage; deploy_compose up -d"
contains 'policy swap: init passed before the swap' "${OUT}" 'policy clean'
contains 'policy swap: a bind swapped to a symlink out after init is refused at up' "${OUT}" 'REFUSED: compose app: volumes reaches outside'
absent 'policy swap: and nothing runs' "${ARGV}" ' up -d'
cfx binds-up; mkdir -p "${CF}/audio"; printf '%s\n' "${CF}/audio" >"${CBINDS}"
cjson ".services.app.volumes += [{type: \"bind\", source: \"${CF}/audio\", target: \"/a\"}]"
crun "${INIT}; deploy_compose up -d"
contains 'binds up: the policy at up reads the same list' "${ARGV}" "--env-file ${CENV} up -d"

drun() { # direct run mode, as a job's text calls it
    OUT="$(${C_TIMEOUT:+timeout "${C_TIMEOUT}"} env -i PATH=/usr/bin:/bin FLEET_DEPLOY_REPO=gcotcheza/demo ${C_UID:+DEPLOY_ROOT_UID=${C_UID}} bash -- "${CRUN}/scripts/lib/deploy/compose.sh" "$@" 2>&1)"
    ARGV="$(cat "${CF}/bin/argv" 2>/dev/null)"
}
cfx direct-ok
drun run "${CROOT}" "${CF}/bin/docker" "${CENV}" docker-compose.yml -- ps
contains 'direct: a well-formed run reaches docker' "${ARGV}" "--env-file ${CENV} ps"
cfx direct-argnum
drun walk "${CROOT}" "${CF}/bin/docker" "${CENV}" docker-compose.yml -- ps
contains 'direct: a first word other than run is refused' "${OUT}" 'REFUSED: compose.sh runs only as:'
equals 'direct: and calls no docker (run word)' "${ARGV}" ''
cfx direct-dashdash
drun run "${CROOT}" "${CF}/bin/docker" "${CENV}" docker-compose.yml ps
contains 'direct: no -- before the compose arguments is refused' "${OUT}" 'REFUSED: compose.sh run has no -- before the compose arguments'
cfx direct-docker-word; cp "${CF}/bin/docker" "${CF}/bin/dock er"
drun run "${CROOT}" "${CF}/bin/dock er" "${CENV}" docker-compose.yml -- ps
contains 'direct: a docker command that is not one word is refused' "${OUT}" 'REFUSED: the docker command is not one plain word'
equals 'direct: and calls no docker (docker word)' "${ARGV}" ''
cfx direct-root-link; mkdir -p "${CF}/alt"; ln -s "${CROOT}" "${CF}/alt/demo"
drun run "${CF}/alt/demo" "${CF}/bin/docker" "${CENV}" docker-compose.yml -- ps
contains 'direct: a ROOT reached through a symlink is refused' "${OUT}" "REFUSED: ROOT '${CF}/alt/demo' is not a plain absolute directory"
equals 'direct: and calls no docker (ROOT)' "${ARGV}" ''
cfx direct-env-word; mkdir -m 700 "${CF}/app env"; cp -p "${CENV}" "${CF}/app env/demo.env"
drun run "${CROOT}" "${CF}/bin/docker" "${CF}/app env/demo.env" docker-compose.yml -- ps
contains 'direct: an env file path that is not one word is refused' "${OUT}" "REFUSED: the env file path '${CF}/app env/demo.env' is not one plain word"
equals 'direct: and calls no docker (env word)' "${ARGV}" ''
cfx direct-env-name; cp -p "${CENV}" "${CF}/app-env/other.env"
drun run "${CROOT}" "${CF}/bin/docker" "${CF}/app-env/other.env" docker-compose.yml -- ps
contains 'direct: an env file not named after ROOT is refused' "${OUT}" "REFUSED: ${CF}/app-env/other.env is not named after ${CROOT}"
equals 'direct: and calls no docker (env name)' "${ARGV}" ''
cfx init-docker-glob
crun "DOCKER='${CF}/bin/docke?'; ${INIT}; deploy_compose ps"
contains 'init: a DOCKER that is not one word (a glob) is refused' "${OUT}" "REFUSED: DOCKER '${CF}/bin/docke?' is not one plain word."
equals 'init: and calls no docker (DOCKER)' "${ARGV}" ''
# 2026-10-11.1: a sudo that runs its command as the caller, so the plain-file check runs unprivileged too.
env_plain_case() { # name, setup in CROOT
    cfx "env-plain-$1"; printf '#!/bin/sh\nshift 4\nexec "$@"\n' >"${CF}/bin/sudo"; chmod 755 "${CF}/bin/sudo"
    (cd "${CROOT}" && eval "$2")
    C_EXTRA="PATH=${CF}/bin:/usr/bin:/bin" C_TIMEOUT=30
    crun 'v=$(DEPLOY_APP_USER=nobody deploy_app_env_value APP_URL) || printf "RC=%s\n" "$?"; printf "VAL=[%s]\n" "${v:-}"'
    equals "env plain $1: not waited on" "$(grep -c '^RC=1$' <<<"${OUT}")" 1
    contains "env plain $1: refused with no value" "${OUT}" "REFUSED: ${CROOT}/.env could not be read as nobody (sudo), so no value is guessed"
    absent "env plain $1: and never its content" "${OUT}" 'linked.invalid'
}
env_plain_case fifo 'rm .env; mkfifo .env'
env_plain_case link 'printf "APP_URL=https://linked.invalid\n" >linked; rm .env; ln -s linked .env'
cfx env-plain-regular; printf '#!/bin/sh\nshift 4\nexec "$@"\n' >"${CF}/bin/sudo"; chmod 755 "${CF}/bin/sudo"
printf 'APP_URL=https://demo.invalid\n' >"${CROOT}/.env"
C_EXTRA="PATH=${CF}/bin:/usr/bin:/bin"
crun 'printf "VAL=%s\n" "$(DEPLOY_APP_USER=nobody deploy_app_env_value APP_URL)"'
contains 'env plain: a regular .env is still read' "${OUT}" 'VAL=https://demo.invalid'
# The key on line 1 of a .env past the pipe buffer: grep -m1 quit early, SIGPIPEd printf, and under
# pipefail the read failed (card 934). A missing key keeps today's status: 1 under pipefail, no value.
cfx env-value-big; printf '#!/bin/sh\nshift 4\nexec "$@"\n' >"${CF}/bin/sudo"; chmod 755 "${CF}/bin/sudo"
{ printf 'APP_URL=https://demo.invalid\n'; printf 'FILLER=%0100d\n' {1..5000}; } >"${CROOT}/.env"
C_EXTRA="PATH=${CF}/bin:/usr/bin:/bin"
crun 'set -o pipefail; for k in APP_URL NO_SUCH_KEY; do v=$(DEPLOY_APP_USER=nobody deploy_app_env_value "$k"); printf "%s RC=%s VAL=[%s]\n" "$k" "$?" "$v"; done'
contains 'env value: a key on line 1 of a big .env is read under pipefail' "${OUT}" 'APP_URL RC=0 VAL=[https://demo.invalid]'
contains 'env value: a missing key in a big .env is 1 with no value under pipefail' "${OUT}" 'NO_SUCH_KEY RC=1 VAL=[]'
cfx env-value-sudo-fails; printf '#!/bin/sh\nexit 1\n' >"${CF}/bin/sudo"; chmod 755 "${CF}/bin/sudo"
C_EXTRA="PATH=${CF}/bin:/usr/bin:/bin"
crun 'v=$(DEPLOY_APP_USER=nobody deploy_app_env_value APP_URL) || printf "RC=%s\n" "$?"; printf "VAL=[%s]\n" "${v:-}"'
contains 'env value: a failed sudo refuses on stderr' "${OUT}" "REFUSED: ${CROOT}/.env could not be read as nobody (sudo), so no value is guessed"
contains 'env value: and returns 1 with no value' "${OUT}" $'RC=1\nVAL=[]'

# Last round: an allow-list per level; anything not on it is refused by name, and a listed key is still judged by value.
allow_case() { # name, jq edit, "<service> sets <key>"
    cfx "allow-$1"
    cjson "$2"
    crun "${INIT}; deploy_compose up -d"
    contains "allow $1: refused" "${OUT}" "REFUSED: compose $3, which is not on root's compose list (policy, backlog 320)"
    absent "allow $1: nothing runs" "${ARGV}" ' up -d'
}
allow_case top '.secrets = {s: {environment: "S"}}' 'top level sets secrets'
allow_case service '.services.app.sysctls = {"net.core.somaxconn": "1024"}' 'app sets sysctls'
allow_case service_runtime '.services.app.runtime = "runsc"' 'app sets runtime'
allow_case service_cgroup_parent '.services.app.cgroup_parent = "/x"' 'app sets cgroup_parent'
allow_case service_group_add '.services.app.group_add = ["docker"]' 'app sets group_add'
allow_case service_env_file '.services.app.env_file = [{path: "\($r)/.env"}]' 'app sets env_file'
allow_case service_volumes_from '.services.app.volumes_from = ["db"]' 'app sets volumes_from'
allow_case build '.services.app.build.network = "container:abc"' 'app sets build.network'
allow_case volume_key '.services.app.volumes += [{type: "volume", source: "data", target: "/e", consistency: "cached"}]' 'app sets volumes.consistency'
allow_case volume_type '.services.app.volumes += [{type: "tmpfs", target: "/t"}]' 'app sets volumes.type tmpfs'
allow_case top_volume '.volumes.data.labels = {a: "b"}' 'volume data sets labels'
allow_case top_network '.networks = {n: {driver_opts: {"com.docker.network.bridge.name": "docker0"}}}' 'network n sets driver_opts'
policy_case volume_driver '.volumes.data.driver = "plugin"' 'compose volume data sets driver,'
policy_case network_driver '.networks = {n: {driver: "macvlan"}}' 'compose network n sets driver,'
policy_case network_ipam '.networks = {n: {ipam: {config: [{subnet: "10.0.0.0/8"}]}}}' 'compose network n sets ipam,'
policy_case network_internal_string '.networks = {n: {internal: "yes"}}' 'compose network n sets internal other than a boolean,'
cfx network-internal
cjson '.networks = {n: {internal: true}}'
crun "${INIT}; deploy_compose up -d"
contains 'network internal: an internal network only restricts, so it passes' "${ARGV}" "--env-file ${CENV} up -d"
policy_case allow_value '.services.app.security_opt = ["apparmor:unconfined"]' 'compose app sets security_opt,'

# The project is the app root names (FLEET_DEPLOY_REPO), forced with -p; volume and network names carry its prefix.
C_RUNDIR=run.Ab12Cd34 cfx export-dir
crun "${INIT}; deploy_compose up -d"
contains 'export dir: the project is the app, not the run.* directory the files sit in' "${ARGV}" "compose --project-directory ${CROOT} -p demo -f ${CF}/run.Ab12Cd34/compose/docker-compose.yml --env-file ${CENV} up -d"
cfx repo-other
C_EXTRA='FLEET_DEPLOY_REPO=gcotcheza/other'
crun "${INIT}"
contains 'repo: a FLEET_DEPLOY_REPO naming another app is refused' "${OUT}" "REFUSED: FLEET_DEPLOY_REPO names other, not demo"
equals 'repo: and no docker call is made (other)' "${ARGV}" ''
cfx repo-unset
C_EXTRA='FLEET_DEPLOY_REPO='
crun "${INIT}"
contains 'repo: an unset FLEET_DEPLOY_REPO is refused' "${OUT}" "REFUSED: FLEET_DEPLOY_REPO '' names no app: root names it. Deploy with: fleet-deploy <app> <PR#>"
cfx policy-no-app
crun 'deploy_compose_policy "$ROOT" "{}" || printf "ERR=%s\n" "$DEPLOY_COMPOSE_ERR"'
contains 'policy no_app: the policy refuses without an app name' "${OUT}" 'ERR=the policy was given no app name'
policy_case top_name '.name = "memento"' 'compose top level sets name,'
policy_case volume_name '.volumes.data.name = "memento_pgdata"' 'compose volume data sets name,'
policy_case network_name '.networks = {n: {name: "memento_default"}}' 'compose network n sets name,'
policy_case network_external_unlisted '.networks = {n: {external: true, name: "proxy"}}' "compose network n sets external (not on the shared list),"
policy_case base_name_without_p '.name = "demo-base"' 'compose top level sets name,'

# The gate judges its config rendered with -p <gate project> and passes that project as the app (decision: gate-compose-policy-scope).
gate_policy() { # case, jq edit, app -> OUT: POLICY=clean or ERR=<sentence>
    cfx "gate-$1"; cjson "$2"
    crun "deploy_compose_policy \"\$ROOT\" \"\$(cat -- '${CF}/config.json')\" '$3' \"\$C_ENV_DIR/demo.env\" \"\$DOCKER\" compose && echo POLICY=clean || printf 'ERR=%s\n' \"\$DEPLOY_COMPOSE_ERR\""
}
gate_policy project_name '.name = "demo-gate-6162" | .volumes.data.name = "demo-gate-6162_data"' demo-gate-6162
contains 'gate name: a config rendered with -p <gate project> passes as that project' "${OUT}" 'POLICY=clean'
gate_policy static_name '.name = "demo"' demo-gate-6162
contains 'gate name: the static name judged without -p is refused for the gate project' "${OUT}" "ERR=compose top level sets name, which root's compose does not run (policy, backlog 320)"
gate_policy app_volume_name '.name = "demo-gate-6162" | .volumes.data.name = "demo_data"' demo-gate-6162
contains 'gate name: a volume named for the app, not the gate project, is refused' "${OUT}" "ERR=compose volume data sets name, which root's compose does not run (policy, backlog 320)"

# Gate cache volumes (card 739): demo's gate opens external volume cache only when root's list names it for demo, no
# live volume of demo's project has its name, and no deploy file in CF/www/demo declares it. decision: gate-cache-volume-allowlist
gate_cache() { # case, jq edit, setup run in CF -> OUT: POLICY=clean or ERR=<sentence>
    cfx "gate-cache-$1"
    cjson ".name = \"demo-gate-6162\" | .services.app.volumes += [{type: \"volume\", source: \"cache\", target: \"/cache\"}] | .volumes.cache = {external: true, name: \"demo-ci-cache\"} | $2"
    mkdir -m 755 "${CF}/gate-cache"
    printf '# gate caches\n\nother demo-other-cache\ndemo demo-ci-cache\ndemo demo_ci-cache\ndemo kq_ci-cache\n' >"${CF}/gate-cache/list"
    chmod 644 "${CF}/gate-cache/list"
    printf 'services:\n  app:\n    volumes: [demo-ci-cache:/cache]\nvolumes:\n  demo-ci-cache:\n    external: true\n    name: demo-ci-cache\n' >"${CROOT}/docker-compose.ci.yml"
    cat >"${CF}/bin/gate-docker" <<'SH'
#!/bin/sh
d=$(dirname "$0")
printf 'gate-docker %s\n' "$*" >>"$d/argv"
[ ! -e "$d/volume-ls-fails" ] || exit 1
cat "$d/live" 2>/dev/null
exit 0
SH
    chmod 0755 "${CF}/bin/gate-docker"
    (cd "${CF}" && eval "$3") || fail "gate cache $1: setup"
    crun ". '${SCRIPT_DIR}/../gate/export.sh'; DEPLOY_COMPOSE_GATE_APP=demo DEPLOY_COMPOSE_GATE_DOCKER='${CF}/bin/gate-docker' DEPLOY_GATE_CACHE_VOLUMES='${CF}/gate-cache/list' DEPLOY_APP_TREES_DIR='${CF}/www'; deploy_compose_policy \"\$ROOT\" \"\$(cat -- '${CF}/config.json')\" demo-gate-6162 \"\$C_ENV_DIR/demo.env\" \"\$DOCKER\" compose && echo POLICY=clean || printf 'ERR=%s\n' \"\$DEPLOY_COMPOSE_ERR\""
}
gate_cache listed '.' ':'
contains 'gate cache listed: a listed cache that a deploy file only references as external passes' "${OUT}" 'POLICY=clean'
contains 'gate cache listed: and the live check asks docker for the app project'"'"'s volumes' "${ARGV}" 'gate-docker volume ls --filter label=com.docker.compose.project=demo --format {{.Name}}'
gate_cache listed_unnamed '.' 'printf "volumes:\n  demo-ci-cache:\n    external: true\n" >www/demo/docker-compose.ci.yml'
contains 'gate cache listed_unnamed: an external reference with no name: also passes' "${OUT}" 'POLICY=clean'
gate_cache unlisted '.volumes.cache.name = "demo-new-cache"' ':'
contains 'gate cache unlisted: an external volume root does not list is refused' "${OUT}" "ERR=compose volume cache is external and ${CF}/gate-cache/list does not list it for demo (policy, card 739)"
gate_cache other_app '.volumes.cache.name = "demo-other-cache"' ':'
contains 'gate cache other_app: a name listed only for another app is refused' "${OUT}" "ERR=compose volume cache is external and ${CF}/gate-cache/list does not list it for demo (policy, card 739)"
gate_cache live '.' 'printf "demo_data\ndemo-ci-cache\n" >bin/live'
contains 'gate cache live: a live volume of the app project with the name is refused' "${OUT}" "ERR=compose volume cache is listed, but a live volume of demo's compose project has its name, so the gate does not open it"
gate_cache ls_fails '.' 'touch bin/volume-ls-fails'
contains 'gate cache ls_fails: a failed volume ls is refused' "${OUT}" "ERR=docker volume ls for demo's compose project failed, so compose volume cache may be production's and the gate does not open it"
gate_cache declared '.' 'printf "volumes:\n  cache:\n    name: demo-ci-cache\n" >www/demo/compose.prod.yml'
contains 'gate cache declared: a deploy file declaring the name is refused' "${OUT}" "ERR=compose volume cache is listed, but a compose file in ${CF}/www/demo declares a volume of its name, so the gate does not open it"
gate_cache declared_default_name '.volumes.cache.name = "demo_ci-cache"' 'printf "volumes:\n  ci-cache: {}\n" >www/demo/compose.prod.yml'
contains 'gate cache declared_default_name: a declared key named <app>_<key> is refused' "${OUT}" "ERR=compose volume cache is listed, but a compose file in ${CF}/www/demo declares a volume of its name"
gate_cache list_missing '.' 'rm gate-cache/list'
contains 'gate cache list_missing: no list is refused' "${OUT}" "ERR=${CF}/gate-cache/list is missing, or not a root-owned file in a root-owned directory that only root can write, so the gate opens no external volume"
gate_cache list_writable '.' 'chmod 664 gate-cache/list'
contains 'gate cache list_writable: a group-writable list is refused' "${OUT}" "ERR=${CF}/gate-cache/list is missing, or not a root-owned file in a root-owned directory that only root can write"
gate_cache list_dir_writable '.' 'chmod 0757 gate-cache && chmod 644 gate-cache/list'
contains 'gate cache list_dir_writable: a list in an others-writable directory is refused' "${OUT}" "ERR=${CF}/gate-cache/list is missing, or not a root-owned file in a root-owned directory that only root can write"
gate_cache var_name '.' 'printf "volumes:\n  cache:\n    name: \${CACHE_NAME_C1}\n" >www/demo/compose.prod.yml'
contains 'gate cache var_name: a declared volume name holding a variable is refused' "${OUT}" "ERR=compose.prod.yml in ${CF}/www/demo names its volume cache with a variable, so its volume names are not known and the gate does not open compose volume cache"
absent 'gate cache var_name: and the sentence names no value' "${OUT}" 'CACHE_NAME_C1'
gate_cache var_prefix '.' 'printf "name: \${PROJECT_C1}\nvolumes:\n  cache: {}\n" >www/demo/compose.prod.yml'
contains 'gate cache var_prefix: a top-level name holding a variable is refused' "${OUT}" "ERR=compose.prod.yml in ${CF}/www/demo names its top-level name with a variable"
gate_cache no_files '.' 'rm www/demo/docker-compose.yml www/demo/docker-compose.ci.yml'
contains 'gate cache no_files: no deploy compose file is refused' "${OUT}" "ERR=${CF}/www/demo holds no compose file, so compose volume cache is not known to be absent from demo's deploy and the gate does not open it"
gate_cache link '.' 'ln -s docker-compose.ci.yml www/demo/compose.link.yml'
contains 'gate cache link: a compose file that is a symlink is unreadable and refused' "${OUT}" "ERR=a compose file in ${CF}/www/demo could not be read or parsed, so compose volume cache is not known to be absent from demo's deploy and the gate does not open it"
gate_cache fifo '.' 'mkfifo www/demo/compose.fifo.yml'
contains 'gate cache fifo: a compose file that is a FIFO is unreadable and refused' "${OUT}" "ERR=a compose file in ${CF}/www/demo could not be read or parsed"
gate_cache unparsed '.' 'printf "volumes: !!python/name:SECRET_C2_MARK\n" >www/demo/compose.prod.yml'
contains 'gate cache unparsed: a compose file safe YAML cannot load is refused' "${OUT}" "ERR=a compose file in ${CF}/www/demo could not be read or parsed"
absent 'gate cache unparsed: and the loader error, which quotes the file, is never printed' "${OUT}" 'SECRET_C2_MARK'
gate_cache own_name_passes '.volumes.cache.name = "demo_ci-cache"' 'printf "name: kq\nvolumes:\n  ci-cache: {}\n" >www/demo/compose.prod.yml'
contains 'gate cache own_name_passes: a file named kq in www/demo prefixes its volumes kq_, so demo_ci-cache passes' "${OUT}" 'POLICY=clean'
gate_cache own_name_refused '.volumes.cache.name = "kq_ci-cache"' 'printf "name: kq\nvolumes:\n  ci-cache: {}\n" >www/demo/compose.prod.yml'
contains 'gate cache own_name_refused: and kq_ci-cache, which that file declares, is refused' "${OUT}" "ERR=compose volume cache is listed, but a compose file in ${CF}/www/demo declares a volume of its name"
gate_cache odd_name '.volumes.cache.name = "demo ci"' ':'
contains 'gate cache odd_name: an external name that is not a plain word is refused' "${OUT}" "ERR=compose volume cache sets external name other than a plain word, which root's compose does not run"
gate_cache external_string '.volumes.cache.external = "true"' ':'
contains 'gate cache external_string: external other than a boolean is refused' "${OUT}" "ERR=compose volume cache sets external other than a boolean, which root's compose does not run"
C_EXTRA="DEPLOY_COMPOSE_GATE_APP=demo DEPLOY_COMPOSE_GATE_DOCKER=/bin/true DEPLOY_GATE_CACHE_VOLUMES=${WORK}/no-list"
policy_case volume_external_gate_env '.volumes.data.external = true' 'compose volume data sets external,'
cfx names-own
cjson '.volumes.data.name = "demo_data" | .networks = {n: {name: "demo_n"}, "whisper-net": {external: true, name: "whisper-net"}}'
crun "${INIT}; deploy_compose up -d"
contains 'shared: own-prefixed names and the shared whisper-net pass' "${ARGV}" "--env-file ${CENV} up -d"
equals "shared: root's list is exactly whisper-net" "$(bash -c '. "$1"; printf %s "$FLEET_COMPOSE_SHARED_NETWORKS"' _ "${LIB_DIR}/compose.sh")" whisper-net

cfx no-file-named
crun "DEPLOY_COMPOSE_FILES=' '; ${INIT}"
contains 'pieces: no compose file named refuses' "${OUT}" 'REFUSED: no compose file is named'
cfx init-root-missing
crun "ROOT='${CF}/nowhere'; ${INIT}"
contains 'init: a ROOT that is not a directory refuses' "${OUT}" "REFUSED: ROOT '${CF}/nowhere' is not a directory."
cfx init-policy; cjson '.services.app.privileged = true'
crun "${INIT}"
contains 'init: the policy refuses at init, before any other call' "${OUT}" 'REFUSED: compose app sets privileged'
absent 'init: and says nothing clean' "${OUT}" 'policy clean'
cfx env-key
crun 'deploy_app_env_value "bad key"'
contains 'env value: a key that is not a name refuses' "${OUT}" "REFUSED: 'bad key' is not an env key."
# 2026-10-05.2: every name compose reads from root's env file is a key there (backlog 320); a value is never printed.
ENV_KEYS=$'PRESENT=SECRET_VALUE_9f3a\nEMPTYV=\nOPT=\nREQ=\nexport SHADOW=SECRET_VALUE_9f3a_2\n# COMMENTED=x\n'
env_case() { # name, raw config as a jq expression, expect: clean or "<service>: <KEY>"
    cfx "envkeys-$1"
    jq -n "$2" >"${CF}/raw.json"
    printf '%s' "${ENV_KEYS}" >"${CENV}"
    crun "${INIT}; deploy_compose up -d"
    if [ "$3" = clean ]; then contains "env keys $1: passes" "${ARGV}" "--env-file ${CENV} up -d"
    else
        contains "env keys $1: refused" "${OUT}" "REFUSED: compose $3 has no value in root's env file (policy, backlog 320)"
        absent "env keys $1: nothing runs" "${ARGV}" ' up -d'
    fi
    absent "env keys $1: no value of root's env file is printed (S2)" "${OUT}${ARGV}" 'SECRET_VALUE_9f3a'
}
env_case present_list '{name: "demo", services: {app: {environment: ["PRESENT", "A=${PRESENT}"]}}}' clean
env_case present_map '{name: "demo", services: {app: {environment: {PRESENT: null, A: "${PRESENT}"}}}}' clean
env_case empty_value '{name: "demo", services: {app: {environment: ["EMPTYV", "A=${EMPTYV}", "B=$EMPTYV"]}}}' clean
env_case default_dash '{name: "demo", services: {app: {environment: ["A=${X-d}"]}}}' clean
env_case default_colon_dash '{name: "demo", services: {app: {environment: ["A=${X:-d}"], image: "x:${X:-latest}"}}}' clean
env_case default_plus '{name: "demo", services: {app: {environment: ["A=${X+d}", "B=${X:+d}"]}}}' clean
env_case dollar_escape '{name: "demo", services: {app: {command: ["sh", "-c", "echo $$NAME $${NAME}"]}}}' clean
env_case opt_empty '{name: "demo", services: {app: {environment: ["A=${OPT?}"]}}}' clean
env_case req_empty '{name: "demo", services: {app: {environment: ["A=${REQ:?set REQ}"]}}}' clean
env_case null_list '{name: "demo", services: {app: {environment: ["PRESENT", "DATABASE_URL"]}}}' 'app: DATABASE_URL'
env_case null_map '{name: "demo", services: {app: {environment: {PRESENT: null, DATABASE_URL: null}}}}' 'app: DATABASE_URL'
env_case brace '{name: "demo", services: {app: {environment: ["PRESENT", "A=${APP_SECRET}"]}}}' 'app: APP_SECRET'
env_case opt_absent '{name: "demo", services: {web: {environment: ["A=${MISSING_OPT?}"]}}}' 'web: MISSING_OPT'
env_case req_absent '{name: "demo", services: {app: {environment: {A: "${MISSING_REQ:?set it}"}}}}' 'app: MISSING_REQ'
env_case bare '{name: "demo", services: {app: {command: ["echo", "$CMDVAR"]}}}' 'app: CMDVAR'
env_case escape_then_bare '{name: "demo", services: {app: {command: ["echo", "$$$BARE"]}}}' 'app: BARE'
env_case export_line '{name: "demo", services: {app: {environment: ["SHADOW"]}}}' 'app: SHADOW'
env_case top_level '{name: "demo", services: {app: {image: "x"}}, volumes: {data: {name: "demo_${VOLNAME}"}}}' 'top level: VOLNAME'
cfx envkeys-at-up; printf '%s' "${ENV_KEYS}" >"${CENV}"; jq -n '{name: "demo", services: {app: {environment: ["PRESENT"]}}}' >"${CF}/raw.json"
crun "${INIT}; printf 'EMPTYV=\n' >${CENV}; deploy_compose up -d"
contains 'env keys at up: init passed with the key there' "${OUT}" 'policy clean'
contains 'env keys at up: a key gone before up is refused at up' "${OUT}" "REFUSED: compose app: PRESENT has no value in root's env file (policy, backlog 320)"
absent 'env keys at up: and nothing runs' "${ARGV}" ' up -d'
cfx envkeys-config-fails; touch "${CF}/bin/raw-fails"
crun "${INIT}"
contains 'env keys: a failed uninterpolated config refuses' "${OUT}" "REFUSED: compose config --no-interpolate failed, so root's env file was not checked and no compose call runs"
cfx envkeys-jq; printf 'not json\n' >"${CF}/raw.json"
crun "${INIT}"
contains 'env keys: an uninterpolated config jq cannot read refuses' "${OUT}" 'REFUSED: jq could not read the uninterpolated compose config, so no compose call runs'
empty_case() { # name, setup, calls: an empty or blank config answer refuses, and nothing runs
    cfx "empty-$1"
    eval "$2"
    crun "$3"
    contains "empty config $1: refused" "${OUT}" 'REFUSED: compose config returned nothing, so the policy could not be checked'
    absent "empty config $1: nothing runs" "${ARGV}" ' up -d'
}
empty_case first 'touch "${CF}/bin/config-empty"' "${INIT}"
empty_case first_blank 'printf " \n\t\n" >"${CF}/config.json"' "${INIT}"
empty_case first_at_up ':' "${INIT}"'; touch "$(dirname "$C_DOCKER")/config-empty"; deploy_compose up -d'
empty_case raw ': >"${CF}/raw.json"' "${INIT}"
empty_case raw_blank 'printf " \n\t\n" >"${CF}/raw.json"' "${INIT}"
cfx envkeys-unreadable
crun 'deploy_compose_policy "$ROOT" "{\"name\": \"demo\"}" demo "$C_ENV_DIR/none.env" "$C_DOCKER" compose || printf "ERR=%s\n" "$DEPLOY_COMPOSE_ERR"'
contains 'env keys: an env file that cannot be read refuses' "${OUT}" "ERR=root's env file could not be read for its keys, so no compose call runs"
equals '/dev/null keeps its mode and owner across the suite (rule 26)' "$(stat -c '%a %u %g %F' /dev/null)" "${DEVNULL_BEFORE}"
# A compose.sh sourced by a relative path names its own copy, never a CDPATH decoy (card 532).
cfx cdpath
mkdir -p "${WORK}/decoy/lib/deploy"
C_EXTRA="CDPATH=${WORK}/decoy"
crun "cd -- '${CRUN}/scripts' && . lib/deploy/compose.sh && printf 'LIB=%s\\n' \"\${FLEET_COMPOSE_LIB}\"; ${INIT}"
contains 'compose: a relative source under a CDPATH decoy names its own copy' "${OUT}" "LIB=${CRUN}/scripts/lib/deploy/compose.sh"
contains 'compose: and the export it reads is its own' "${OUT}" "COMPOSE root's files: docker-compose.yml at ${COMPOSE_SHA:0:12}"
equals 'compose: and exits 0' "${RC}" 0
# DEPLOY_COMPOSE names the lib after --, so a lib path bash could read as options still runs as the script (card 1244).
cfx dashdash
crun "${INIT}"'; read -ra w <<<"$DEPLOY_COMPOSE"; printf "WORDS=%s|%s|%s\n" "${w[0]}" "${w[1]}" "${w[2]}"'
contains 'compose: DEPLOY_COMPOSE is bash, --, then the lib' "${OUT}" "WORDS=bash|--|${CRUN}/scripts/lib/deploy/compose.sh"
cfx dashdash-path
mkdir -p "${CRUN}/scripts/-lib"
crun "cd -- '${CRUN}/scripts' && FLEET_COMPOSE_LIB=-lib/../lib/deploy/compose.sh; ${INIT}; deploy_compose ps"
contains 'compose: a lib path that starts with - passes the policy' "${OUT}" "COMPOSE root's files: docker-compose.yml at ${COMPOSE_SHA:0:12}"
contains 'compose: and runs the lib as the script, not as bash options' "${ARGV}" "--env-file ${CENV} ps"
equals 'compose: and exits 0 (dash path)' "${RC}" 0

# --- card 1031: a compose call running artisan config:cache or optimize leaves the cached config owner-only ---
hcall() { # hcall ARGS…: a direct run of compose ARGS; OUT ends with RC=, CACHE_MODE is the cache's mode after it
    OUT="$(env -i PATH=/usr/bin:/bin FLEET_DEPLOY_REPO=gcotcheza/demo ${C_UID:+DEPLOY_ROOT_UID=${C_UID}} \
        bash -- "${CRUN}/scripts/lib/deploy/compose.sh" run "${CROOT}" "${CF}/bin/docker" "${CENV}" docker-compose.yml -- "$@" 2>&1; printf 'RC=%s\n' "$?")"
    CACHE_MODE="$(stat -c %a -- "${CROOT}/bootstrap/cache/config.php" 2>&1)"
}
hfx() { # hfx NAME MODE: a fixture whose app tree holds a cached config at MODE, owned by nobody when root builds it
    cfx "cache-$1"
    mkdir -p "${CROOT}/bootstrap/cache"
    printf '<?php return [];\n' >"${CROOT}/bootstrap/cache/config.php"
    chmod "$2" "${CROOT}/bootstrap/cache/config.php"
    [ "$(id -u)" != 0 ] || chown -R nobody:nogroup "${CROOT}/bootstrap"
    [ "$(id -u)" != 0 ] || { chown nobody:nogroup "${CROOT}"; chmod 711 "${WORK}"; }
}
hfx cc 644; hcall exec -T app php artisan config:cache
equals 'cache: exec artisan config:cache leaves the cache' "${CACHE_MODE}" 600
contains 'cache: and exits 0' "${OUT}" 'RC=0'
absent 'cache: and says nothing of a missed config:cache' "${OUT}" 'NOTE: compose'
hfx opt 755; crun "${INIT}; deploy_compose run --rm --no-deps -T app php artisan optimize"
equals 'cache: run artisan optimize, through deploy_compose, leaves the cache' "$(stat -c %a -- "${CROOT}/bootstrap/cache/config.php")" 600
equals 'cache: and that deploy exits 0' "${RC}" 0
# Apps that never run config:cache (orbit, memento, …) and gate trees hold no config.php.
cfx cache-nodir; hcall exec -T app php artisan migrate --force
contains 'cache: no bootstrap/cache: a call passes' "${OUT}" 'RC=0'
absent 'cache: no bootstrap/cache: and nothing is noted' "${OUT}" 'NOTE: compose'
absent 'cache: no bootstrap/cache: and nothing is refused' "${OUT}" 'REFUSED'
cfx cache-nofile; mkdir -p "${CROOT}/bootstrap/cache"; hcall exec -T app php artisan migrate --force
contains 'cache: no config.php: a call passes' "${OUT}" 'RC=0'
absent 'cache: no config.php: and nothing is noted' "${OUT}" 'NOTE: compose'
absent 'cache: no config.php: and nothing is refused' "${OUT}" 'REFUSED'
hfx missed 644; hcall exec -T app php artisan migrate --force
contains 'cache: a call that left a cache not owner-only says so' "${OUT}" 'NOTE: compose exec left a cached config that is not owner-only'
equals 'cache: and makes it owner-only' "${CACHE_MODE}" 600
contains 'cache: and exits 0' "${OUT}" 'RC=0'
hfx missedok 600; hcall exec -T app php artisan migrate --force
absent 'cache: an owner-only cache after a call is left alone, silently' "${OUT}" 'NOTE: compose'
contains 'cache: and that call exits 0' "${OUT}" 'RC=0'
# Each runs where config:cache left no cache: a call that counts as one is refused, one that does not passes.
hnone() { # hnone NAME EXPECT ARGS…: EXPECT is counted or passed
    local name=$1 expect=$2
    shift 2
    cfx "cache-none-${name}"; hcall exec -T app "$@"
    if [ "${expect}" = counted ]; then
        contains "cache: counts as config:cache: $*" "${OUT}" 'REFUSED: config_cache_private: no '
        contains "cache: and exits 1: $*" "${OUT}" 'RC=1'
    else
        contains "cache: is not config:cache: $*" "${OUT}" 'RC=0'
    fi
}
hnone sh counted sh -c 'php artisan config:cache'
hnone path counted php /var/www/html/artisan config:cache
hnone bash counted bash -c 'cd /var/www/html && php artisan config:cache && php artisan route:cache'
hnone quoted counted sh -c "php artisan 'config:cache' "
hnone trailing counted php artisan 'config:cache '
hnone upper counted php artisan Config:Cache
hnone option counted php artisan --env=production config:cache
hnone optend counted sh -c 'php artisan optimize; php artisan queue:restart'
hnone optopt counted php artisan optimize -v
hnone except counted php artisan optimize --except=events,views
hnone exceptsp counted php artisan optimize --except views
hnone echo passed echo config:cache
hnone clear passed php artisan config:clear
hnone optclear passed php artisan optimize:clear
hnone before passed config:cache artisan
hnone tinker passed php artisan tinker --execute optimize
hnone exceptcfg passed php artisan optimize --except=config
hnone exceptlist passed php artisan optimize --except=events,config
hnone exceptsep passed php artisan optimize --except config
hnone optvexcept passed php artisan optimize -v --except=config
cfx cache-none; hcall exec -T app php artisan config:cache
contains 'cache: config:cache that left no cache fails the call' "${OUT}" 'REFUSED: config_cache_private: no '
contains 'cache: and exits 1' "${OUT}" 'RC=1'
hfx dockerfails 644; : >"${CF}/bin/exec-fails"; hcall exec -T app php artisan config:cache
contains "cache: a failed config:cache keeps docker's exit code" "${OUT}" 'RC=3'
equals 'cache: and the cache is left as it was' "${CACHE_MODE}" 644
if root_only_case 'cache: a root-owned cache fails the call'; then
    hfx rootowned 644; chown root:root "${CROOT}/bootstrap/cache/config.php"; hcall exec -T app php artisan config:cache
    contains 'cache: a root-owned cache is refused' "${OUT}" 'REFUSED: config_cache_private: root owns'
    contains 'cache: and the call exits 1' "${OUT}" 'RC=1'
    hfx rootmissed 644; chown root:root "${CROOT}/bootstrap/cache/config.php"; hcall exec -T app php artisan migrate --force
    contains 'cache: a root-owned cache after any call is refused' "${OUT}" 'REFUSED: config_cache_private: root owns'
    contains 'cache: and that call exits 1' "${OUT}" 'RC=1'
fi

if [ "${fails}" -eq 0 ]; then printf '\ncompose-test: all checks passed\n'; exit 0; fi
printf '\ncompose-test: %s check(s) failed\n' "${fails}" >&2
exit 1
