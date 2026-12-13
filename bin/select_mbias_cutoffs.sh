#!/usr/bin/env bash
# Choose the rastair 2 M-bias cutoffs for the longest contig, as upstream's
# bam_taps_conversion subworkflow does. rastair writes <contig>_cutoffs.txt;
# a <sample> prefix is tolerated because the module prefixes staged files.
# Usage: select_mbias_cutoffs.sh <prefix> <fai> <out> <cutoffs>...
set -euo pipefail

prefix=$1
fai=$2
out=$3
shift 3

chosen=""
chosen_len=0
for cutoffs in "$@"; do
    [ -e "$cutoffs" ] || continue
    name=${cutoffs##*/}
    base=${name%_cutoffs.txt}
    contig=${base#"$prefix".}
    len=$(awk -v c="$contig" '$1 == c { print $2; exit }' "$fai")
    if [ -n "$len" ] && [ "$len" -gt "$chosen_len" ]; then
        chosen=$cutoffs
        chosen_len=$len
    fi
done

: > "$out"
if [ -n "$chosen" ]; then
    cat "$chosen" > "$out"
fi
