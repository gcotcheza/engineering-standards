# T5 mutants for ES #109 (cards 1641-1643, 1663 + 1995)

Saved, never run on devbox16. Each `<name>.patch` is one hunk against the PR head (30164fc); git apply --check passed
for all 61 there. stub-dir and swap-fails were remade there and the three main-ref-* are new; the others date from f54d6f4. pv runs each, as root, from a checkout of this branch:

    bash <this branch>/red-proof/1641/run.sh <fresh clone at the PR head> <name>

run.sh refuses while run.lock beside it is held, refuses a clone that is not clean, a patch that is not one hunk,
or one that does not apply or changes nothing (MUTANT NOT APPLIED). An EXIT trap restores the file with git
checkout and prints restored (or NOT RESTORED). It runs compose-test.sh for env-*/cache-*, config-cache-test.sh
for stub-dir/link-skip, src-test.sh for src-*/give-*, check.sh --only 11 for nobody-run, and test.sh otherwise.
A fake mutant named <case>.<prog> patches test-bin/<case>/<prog>. Every row below is a test.sh row unless it says
src-test, compose-test, config-cache-test or ownership-test; those run inside test.sh too, so their red also shows
there as '<suite> passes as root'. Remake a patch if its file moves.

Card 1663 (nothing a uid-65534 process can edit steers a root action). Every row below runs as root on pv.
nobody-bound      driver-copy.sh.nobody-bound: as_nobody's /usr/bin/timeout 60 deleted. Its background sleep 75 then
                  exits 0. Red: 'as_nobody ends a command that outlives its bound, as a timeout' (the last row).
swap-fails        driver-copy.sh.swap-fails: swap_in returns 1 without swapping. The `|| fail` liveness checks are
                  assertions, so deleting one cannot go red; this mutant falsifies what they assert instead.
                  Red: 'build hash: the swap happened'; (compose-test) 'env value: the swap happened',
                  'cache: the swap happened (rootowned)', 'cache: the swap happened (rootmissed)'. With no swap,
                  each window's nobody writes land in the real tree, so later rows of those cases go red as well,
                  e.g. 'env value: read as the app user' and 'build hash: nobody could not plant its link'.
link-skip         config-cache-test.sh.link-skip: hand_over's [ ! -L bootstrap/cache ] skip deleted, so root's chown -h
                  of config.php resolves through linkdir's linked cache. Runs config-cache-test.sh.
                  Red (config-cache-test): 'hand_over chowns nothing through a linked cache directory' (54322:54322
                  becomes 65534:65534).
give-link         src-test.sh.give-link: the [ -L ] arm of give_nobody's ancestor walk deleted. Runs src-test.
                  Red (src-test): 'give_nobody refuses a path under a link root owns' (the link is root's, so the
                  owner test passes it and chown -h fails on the missing path instead).
cmp-lib-dir       driver-copy.sh.cmp-lib-dir: same_as_committed's lib cmp compares against LIB_DIR again.
                  Red: 'an edited lib under test (LIB_DIR) is neither copied to nor compared with the root copy'.
tree-commit       driver-copy.sh.tree-commit: root_tree_at's get-tar-commit-id refusal (the if block) deleted.
                  Red: 'a sha whose archive names another commit (an annotated tag) is refused', 'and no tree is made'.
install-lib       driver-copy.sh.install-lib: copy_driver's lib install reads from LIB_DIR instead of SCRIPT_DIR.
                  Red: 'an edited lib under test (LIB_DIR) is neither copied to nor compared with the root copy'.
hex-case          driver-copy.sh.hex-case: root_tree_at's non-hex case line deleted.
                  Red: 'a 40-character sha with a non-hex character is refused', 'and nothing is made for it'.
hex-length        driver-copy.sh.hex-length: root_tree_at's 40-character length line deleted.
                  Red: 'a 39-hex sha is refused', 'and nothing is made for the short one'.
armed-sha         check.sh.armed-sha: gate_root_tree's armed-commit if block deleted. Runs test.sh, which reads
                  gate_root_tree out of check.sh beside it (no --only).
                  Red: 'gate_root_tree refuses a HEAD that is not the armed commit, and makes no tree'.
nobody-run        check.sh.nobody-run: step 11's second run executes the nobody-owned copy's test.sh again.
                  Runs check.sh --only 11 (records nothing). Red: === GATE FAILED (step 11: deploy-lib test.sh) ===,
                  after a bash syntax error on line 1 of that copy's test.sh (the planted one-byte edit).
build-append      test.sh.build-append: build_append's as_nobody deleted, so root appends to app.js after the hand-over.
                  Red: 'build hash: nothing root writes after the hand-over goes through the build'.
build-plant       test.sh.build-plant: build_plant's as_nobody deleted, so root makes planted.js after the hand-over.
                  Red: the same row.
env-write         compose-test.sh.env-write: the old root printf and chown of CROOT/.env, added back after the
                  hand-over (inside the swap window). Runs compose-test.sh.
                  Red (compose-test): 'env value: nothing root writes after the hand-over goes through the app tree'.
env-link          compose-test.sh.env-link: env_link_root_only's rm -f runs as root again. Runs compose-test.sh.
                  Red (compose-test): the same row.
cache-owned       compose-test.sh.cache-owned: the old root chown root:root of the cached config, added back after
                  hfx rootowned's hand-over. Runs compose-test.sh.
                  Red (compose-test): 'cache: nothing root writes after the hand-over goes through bootstrap (root-owned)'.
cache-missed      compose-test.sh.cache-missed: the same for hfx rootmissed. Runs compose-test.sh.
                  Red (compose-test): 'cache: nothing root writes after the hand-over goes through bootstrap (root-missed)'.
stub-dir          config-cache-test.sh.stub-dir: stub's STUB_DIR is the app tree's bin again, so root writes the stub
                  through nobody's planted link and puts nobody's planted stat on its PATH. Runs config-cache-test.sh.
                  Red (config-cache-test): 'planted: no stub is written through a link nobody planted in the app tree',
                  'planted: and root never ran the stat nobody planted there'.

stat-check        driver-copy.sh.stat-check: root_dir's stat guard line deleted.
                  Red: 'root_dir refuses a directory with another mode', 'root_dir refuses a link to a directory'.
cmp-driver        driver-copy.sh.cmp-driver: same_as_committed's driver cmp line deleted.
                  Red: 'a root copy of the driver that differs by one byte is refused'.
cmp-lib           driver-copy.sh.cmp-lib: same_as_committed's lib-loop cmp line deleted.
                  Red: 'a root copy of a lib that differs by one byte is refused'.
flock             driver-copy.sh.flock: under_driver_lock's exec flock line deleted, so the suite runs unlocked.
                  Red: 'another root run cannot take /srv/deploy-test/es-driver.lock while this one holds it'.
lock-stat         driver-copy.sh.lock-stat: root_lock's stat guard line deleted.
                  Red: 'root_lock refuses a file with another mode', 'root_lock refuses a link to a lock'.
src-symlink       summary.sh.src-symlink: deploy_src_root_only's symlink check deleted. Runs src-test.
                  Red (src-test): 'a driver that is a symlink is refused, even to a root file',
                  'before anything past the libs runs (symlink)'. ('and exits 1 (symlink)' can stay green: the
                  driver then dies on its first unset DEPLOY_ variable, with status 1.)
src-owner         summary.sh.src-owner: the owner check deleted. Runs src-test.
                  Red (src-test): 'a copy the app user owns is refused', 'the old command, the tree's own deploy.sh,
                  is refused', 'and nothing of it runs', 'a root driver beside a summary.sh the app user owns is
                  refused', 'and nothing past the libs runs', and src-app-owned's 'before anything past the libs runs'.
src-writable      summary.sh.src-writable: the group-or-others-writable check deleted. Runs src-test.
                  Red (src-test): 'a copy under a group-writable directory is refused', and src-group-writable's
                  'before anything past the libs runs'.
give-outside      src-test.sh.give-outside: give_nobody's es-src-cases check deleted. Runs src-test.
                  Red (src-test): 'give_nobody refuses a path outside es-src-cases': the ancestor walk now refuses
                  that path itself, with 'is in a directory root does not own' (it walks into es-src-cases//srv, which
                  does not exist), not the expected 'is outside es-src-cases', so no chown is reached.
give-dots         src-test.sh.give-dots: give_nobody's .. check deleted. Runs src-test.
                  Red (src-test): 'give_nobody refuses a path with a .. part inside it',
                  'give_nobody refuses a path that ends in ..' (both name paths that do not exist).
give-parent       src-test.sh.give-parent: give_nobody's parent-owner check deleted. Runs src-test.
                  Red (src-test): 'give_nobody refuses a path in a directory nobody already owns' (its path is
                  nobody's already).
give-ancestor     src-test.sh.give-ancestor: give_nobody's walk starts at the path's parent, not at es-src-cases, so
                  only the parent's owner is checked. Runs src-test.
                  Red (src-test): 'give_nobody refuses a path whose parent is root's but whose grandparent nobody owns'
                  (keep is root's, app above it is nobody's; the chown then fails on the missing path).
driver-in-place   test.sh.driver-in-place: run_lib launches test-bin/lib/driver in the checkout.
                  Red: 'every lib the driver sources is read from /srv/deploy-test/es-driver', and every
                  run_lib row (the in-place driver finds no summary.sh beside it).
exec-path         ownership.sh.exec-path: the PATH=DEPLOY_EXEC_PATH prefix on chown_root_owned's find deleted.
                  Red (ownership-test): 'chown: a file in a subdirectory is named', 'path: a caller PATH of ., then
                  a chown that must never run, still hands over (find runs on DEPLOY_EXEC_PATH)'.
ls-files-exit3    test-bin/ls-files-exit3/git with its ls-files exit 3 line deleted.
                  Red: '${fn} refuses a git ls-files that fails, never reading it as no flag set' with fn
                  refuse_if_dirty, the same row for
                  deploy_refuse_if_tracked_dirty, and 'a tree whose ignored .env files cannot be listed is kept on doubt'.
record-head-hangs test-bin/record-head-hangs/git-as with its symbolic-ref hang line deleted.
                  Red: 'a HEAD read that never answers is refused as a timeout, not as no main sha'.
tree-treefail.git ^{tree} exit 128 line deleted.
                  Red: 'a deploy tree git cannot read accepts nothing by tree, and a set -e caller carries on',
                  'a tree git cannot read is written as -'.
tree-late.git     the second-status change line deleted.
                  Red: 'a tree dirty by the time its tree is read is written as -'.
tree-fail.git     status's exit 128 deleted (the arm falls through to real git).
                  Red: 'a status that could not run writes -, never a tree'.
config.git        test-bin/config/git with the config-at answer line deleted, so every read is real git.
                  Red: every config_refused case ('$1 is refused', '$1: exits 1', with $1 the case name).
                  Stays green: 'config: and its reads went through the logged shim'.
hang.git          exec sleep 600 deleted.
                  Red: 'bounded: a git that never answers is refused', 'bounded: and the refusal says git did not answer'.
ignore-term.git   trap "" TERM deleted.
                  Red: 'bounded: and it took ${took}s, so the KILL ended it' (TERM ends it in about 1s).
readback.git-out  the guarded chmod 000 of fd 1 (only when fd 1 is a /tmp/deploy-git.* file) deleted.
                  Red: 'bounded: a std${which} that cannot be read back is refused' (which=out).
readback.git-err  the guarded chmod 000 of fd 2 deleted.
                  Red: 'bounded: a std${which} that cannot be read back is refused' (which=err).
hang-on.git       the FAKE_GIT_HANG_ON hang line deleted.
                  Red: 'cleanup: a merge-base that never answers is named as a timeout, not as a merge outside main',
                  'cleanup: a worktree whose merge-base never answers is kept', and the ledger-read hang rows.
bounded-term.names-git  the readlink line deleted.
                  Red: 'bounded TERM (${caller} TERM trap): git wrote to two named temp files', caller default and own.
worktree-exit3.git   the worktree exit 3 line deleted.
                  Red: 'a worktree list that fails says so rather than reading as no worktrees'.
worktree-no-head.git the HEAD-dropping line deleted.
                  Red: 'a worktree listed with no HEAD line is kept on doubt, not judged'.
status-hangs.git  the status hang line deleted.
                  Red: 'cleanup: a worktree whose git status never answers is kept, not waited on'.
status-exit3.git  the status exit 3 line deleted.
                  Red: 'a status that could not be read is its own reason, not dirty'.
bait.fsmonitor    the mark line deleted.
                  Red: 'and a plain tracked-only status does run it, so the fixture is live',
                  'and a plain tracked-only status in the gate tree does run it, so the fixture is live',
                  'and a plain status in that tree does run it, so the fixture is live',
                  'a plain status in that worktree runs it before the cleanup, so the fixture is live'.
bait.filter       the mark line deleted.
                  Red: 'and a status with fsmonitor off does run it, so the fixture is live',
                  'and a status does run it, so the empty-name fixture is live'.
bait.post-index-change  the mark line deleted.
                  Red: 'a status that takes locks in that tree fires the hook, so the fixture is live'.
vanish.git        the mv line deleted.
                  Red: 'a worktree whose real path cannot be read is kept, and the reason says so', 'and it is still on disk'.
find-late.find    the late git config line deleted.
                  Red: 'a filter named after status but before remove still keeps the tree'.
timed-out.timeout exit 124 deleted.
                  Red: 'a lane label whose read timed out keeps the worktree'.
chown-log.chown   the path-logging case arm deleted.
                  Red (ownership-test): 'chown: a file in a subdirectory is named', 'chown: the planted link itself is named',
                  'swap: the swap happened', 'path: and the files are named'.
sudo-as-caller.sudo  exec of the command deleted.
                  Red (compose-test): 'env plain: a regular .env is still read',
                  'env value: a key on line 1 of a big .env is read under pipefail'.
sudo-fails.sudo   exit 1 deleted.
                  Red (compose-test): 'env value: a failed sudo refuses on stderr'.
filter-system     test-bin/filter-system/git with its --show-scope answer-and-mark line deleted (fakes/filter-system.git).
                  Red: 'and the filter read went through the filter-system git, so the fixture is live'
                  ('a filter named only in the system config does not keep the tree' stays green: real git has no filter).

Card 1995 (main is read by its full ref name, so a planted tag named origin/main is not taken for it). Each patch
turns one refs/remotes/origin/main back into the short origin/main. The body changes, so '<file>.sh header' goes
red too: the row that proves the guard is the case row named here, not the header row.
main-ref-resolve        resolve.sh: the rev-parse of main. Red: 'a tag named origin/main on the merge is not taken
                        for main' (case main-moved-tag-planted).
main-ref-cleanup-head   cleanup.sh: the merge-base of a worktree head. Red: 'a tag named origin/main on an unmerged
                        head is not taken for main' (case cleanup-main-tag-planted; it prints removed 1).
main-ref-cleanup-merge  cleanup.sh: the merge-base of the merge commit. Red: the same row (it prints not examined,
                        mergeInMain).

No mutant, and why:
chown-never/chown  a must-never-run fake: deleting its lines cannot turn a row red. exec-path above is its proof.
under_driver_lock's parent check  deleting it makes the suite rerun itself under a second flock that waits an hour
                   on the first: a hang, not a red row, so no saved mutant; the flock mutant proves the lock.
build-root-file    removed: the old root cp into build/assets/root.js ran after the first legitimate build_hash, so
                   the mutant could only add it back outside any window a swap could use; it proved nothing.
planted/stat       fixture, not a guard; liveness via row 'planted: and root never ran the stat nobody planted there'
                   (config-cache-test), which stub-dir above turns red.
compose/docker     fixture, not a guard; liveness via row 'direct: a well-formed run reaches docker' (compose-test:419).
compose/git-as     fixture, not a guard; liveness via row 'plain: a regular HEAD still reaches git-as and up'
                   (compose-test:308; the brief's :307 is that case's crun line).
compose/deploy.sh  fixture, not a guard; liveness via row 'binds up: the policy at up reads the same list' (compose-test:411).
real-git/git-as    fixture, not a guard; liveness via row 'real: a clean tree at the merge runs up under real git'
                   (compose-test:270).
lib/driver         fixture, not a guard; liveness via row 'every lib the driver sources is read from
                   /srv/deploy-test/es-driver' (and every run_lib row).
lib/gh             fixture, not a guard; liveness via row 'a merged PR whose merge is the tip resolves'.
lib/docker         fixture, not a guard; liveness via row 'a worktree a running container mounts is kept'.
lib/reap           fixture, not a guard; liveness via row 'and --apply ran with the hash the read-only run printed'.
lib/heavy-work     fixture, not a guard; liveness via row 'pre-flight prints load, memory and whatever the serializer answers'.
lib/git-as         fixture, not a guard; liveness via row 'a tree the app user owns is read through git-as'.
