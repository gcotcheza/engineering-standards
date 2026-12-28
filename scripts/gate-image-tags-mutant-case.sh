#!/usr/bin/env bash
# One row's case for the gate-image-tags-reader-mutants*.txt tables, run by scripts/guard-mutants.sh in an
# empty directory: a copy of scripts/ with MUTANT_TARGET as its file $1, and the suite's case number $2 alone.
set -euo pipefail
cp -r -- "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" scripts
cp -- "${MUTANT_TARGET}" "scripts/$1"
# A mutant awk cannot parse fails every case and proves nothing, so it is left to survive; the runner parses a .sh itself.
case "$1" in *.awk)
    awk -v n=1 -f "scripts/$1" </dev/null >/dev/null 2>parse.log || { [ ! -s parse.log ] || { cat parse.log; exit 0; }; } ;;
esac
GATE_IMAGE_TAGS_ONLY="$2" bash -- scripts/gate-image-tags-test.sh
