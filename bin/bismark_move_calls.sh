#!/usr/bin/env bash
#
# Move Bismark 3.6.0 per-context methylation-call files into dest-dir and
# publish valid empty gzip placeholders only for contexts the extractor log
# explicitly reports as empty.
#
# Usage: bismark_move_calls.sh <split|comprehensive> <prefix> <dest-dir> <extractor-log>
#
# Bismark 3.6.0 removes empty per-strand/time-context files at finalize time
# and logs each decision on stderr:
#   <abs-path> contains data ->\tkept
#   <abs-path> was empty ->\tdeleted
#   <abs-path> created empty (no methylation calls) ->\tkept (zero-call runs)
# oxo-flow validates every declared output, so a missing file needs a valid
# empty gzip placeholder. A missing file with no "was empty ->" log line
# means an unexpected missing output (bug/failure) and is fatal: a silent
# placeholder would hide it. Every published context file is checked with
# `gzip -t`, and the counts are logged.

set -euo pipefail

usage() {
    echo "Usage: bismark_move_calls.sh <split|comprehensive> <prefix> <dest-dir> <extractor-log>" >&2
    exit 2
}

[ $# -eq 4 ] || usage
mode=$1
prefix=$2
dest=$3
log=$4
[[ $mode == split || $mode == comprehensive ]] || usage
[ -f "$log" ] || { echo "bismark_move_calls.sh: extractor log '$log' does not exist" >&2; exit 2; }
mkdir -p "$dest"

with_data=0
empty=0

move_one() {
    local src=$1
    local base dst
    base=$(basename "$src")
    dst="$dest/$base"
    if [ -f "$src" ]; then
        mv "$src" "$dst" || { echo "error: bismark_move_calls.sh: could not move $base to $dst" >&2; exit 1; }
        gzip -t -- "$dst" || { echo "error: bismark_move_calls.sh: $base is not a valid gzip file" >&2; exit 1; }
        if grep -Fq -- "$base created empty (no methylation calls) ->" "$log"; then
            empty=$((empty + 1))
        else
            with_data=$((with_data + 1))
        fi
    else
        if ! grep -Fq -- "$base was empty ->" "$log"; then
            echo "error: bismark_move_calls.sh: expected call file $base is missing and the extractor log does not report it as empty; refusing to write a placeholder." >&2
            exit 1
        fi
        printf '' | gzip -c > "$dst" || { echo "error: bismark_move_calls.sh: could not write empty gzip placeholder $dst" >&2; exit 1; }
        gzip -t -- "$dst" || { echo "error: bismark_move_calls.sh: empty placeholder $dst is not valid gzip" >&2; exit 1; }
        empty=$((empty + 1))
    fi
}

if [ "$mode" = comprehensive ]; then
    for ctx in CpG CHG CHH; do
        move_one "${ctx}_context_${prefix}.txt.gz"
    done
else
    for ctx in CpG CHG CHH; do
        for strand in OT OB CTOT CTOB; do
            move_one "${ctx}_${strand}_${prefix}.txt.gz"
        done
    done
fi

echo "bismark_move_calls: $with_data call file(s) with data, $empty legitimately empty context file(s) verified against the extractor log" >&2
