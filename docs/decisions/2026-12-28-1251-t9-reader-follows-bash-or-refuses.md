# T9's reader follows bash through here-documents, arithmetic, backticks and sourced helpers, or refuses

`scripts/gate-image-tags.sh` reads a gate script without running it, so a shape it misreads can hide a later compose call, and a hidden build passes. Cards 761, 762 (with 1117), 1254 and 1838 each found one. The rule for all of them: where the reader follows a shape it follows bash, and where it cannot it refuses the script at that line, with the shape named.

**Here-documents and shifts.** `<<` opens a here-document only in command text; inside `$(( ))`, `(( ))` and `${ }` it does not. Bash calls `$((` arithmetic only when a `))` closes it, so the reader looks ahead for that and otherwise reads a subshell. The delimiter is a whole shell word with its quotes removed. In an unquoted body bash first joins a line ending in an odd number of backslashes to the next line and only then compares it with the delimiter; the reader does the same. Only `<<-` drops leading tabs. Several here-documents on one line are read in order, after the line that really ends the command. `$[ ]` and an array subscript `name[ ]`, where bash allows an assignment, are arithmetic too, so `<<` in them is a shift. Refused: a here-document never closed, a delimiter built by a substitution or missing, a here-document whose `$( )` closes before its body, a body line such as `EOF)` inside `$( )` (bash versions differ on it), a `$( )`, `${ }`, `$[ ]` or `name[ ]` never closed, and a single, double or `$'…'` quote never closed, at the line where it opened. A `case` counts wherever bash reads a command: after `;`, `&`, `|`, `(`, `{`, a function header, or one of `then do else elif if while until ! time time -p coproc`. The reader checks both command positions and command words against that one list. There a pattern's `)` closes no `$( )`. Counted as a closer, it let a here-document inside `$( )` be read as code, and an apostrophe in its body hid the builds below. That happened in two ways: through `${x:-$(case …)}`, and through a `case` after `if` or `!`, which an earlier list left out. Still not read: `a=([1<<2]=x)`, which is read as a here-document and so is normally refused.

**Backticks.** The reader rewrites a backtick substitution as `$( )`, removing one level of backslashes, and reads the result, so nesting needs no second reader. A backtick never closed is refused, and so is a comment that runs up to the closing backtick, because bash ends the comment there and `$( )` does not. An unquoted here-document runs the backticks in its body. The reader refuses one that names any of these: docker; `COMPOSE_FILE`; a compose-like name (`dc`, `DC`, `compose`, `COMPOSE`, or one of them after `_` or `-`); a helper or wrapper already read; or a variable holding a compose call. `composer` alone is not refused. A `$( )` in such a body is still not read, as before.

**Helpers.** A function or array in a followed sourced file that wraps `docker compose` is read at the call: a function reads its variables where it is called, an array where its file was sourced. A helper defined below the function that calls it is read too. If its files cannot be read, only a call that may build is refused; `exec`, `down` and the like pass. A sourced file the reader can read only in part is refused at the line that sources it when a call that may build follows.

The reader does not model the order in which bash runs things. Where that order would decide which files a helper uses, it refuses. Refused cases:
- a call whose prefix sets a variable the helper reads;
- a variable the helper reads that two files (the script and a sourced file, or a nested source and its parent) set to different values;
- a helper defined more than once across the script and its sourced files;
- a helper defined other than plainly at the top level: after `&&` or `||`, in a one-line `if`, or as an array by `local`, `declare` or `export`.

A build through a compose-like name that nothing above it defines is refused, because its `--pull` and its files are unknown. This holds also when the name is quoted, redirected, written `$DC`, `${DC}`, `"${DC[@]}"` or with a hyphen, or called with `"$@"`. When the subcommand cannot be read, the call is refused. A build through a variable that holds a compose call in a string (`X="docker compose …"; $X build`, or `${X:-docker compose …} build`) is refused, because the reader does not read strings. `make build` is not a compose call. A helper and its build on one line (`dc() { …; }; dc build`) is refused as undefined, and so is a build after a source on the same line (`. lib && dc build`), because a source with more on its line is not followed. A sourced helper defined below the call is refused too.

Still not seen:
- a helper under a name that is not compose-like, or a hyphen name such as `e2e-up`;
- a sourced function that runs its own `docker compose build` under such a name;
- `DC+=(…)` and `DC=("${DC[@]}" …)`;
- a source guarded by `[ -f x ] &&`;
- an undefined `dc up $ARGS`, where `ARGS` may hold `--build`;
- a wrapper defined above the helper it wraps.

**Awk failure.** If an awk the check runs stops with an error, the check names the file and exits 2: part of it was not examined, so it is refused, not passed.

**Seam names.** A write to a deploy lib seam name is looked for as written and again with quotes, backslashes, positional parameters and line joins removed. A name spelled through `$'\x45'` escapes or built at run time stays out of reach.
