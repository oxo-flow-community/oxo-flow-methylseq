#!/usr/bin/env bash
# Move the MultiQC custom-content tables written in a rule's per-sample
# scratch directory into its declared output directory.
#
# Usage: collect_mqc_outputs.sh <dest-dir> <scratch-dir>
#
# Globs the scratch directory rather than matching sample/region labels, so
# case-normalised file names (methylsieve lowercases its region ids) are
# collected too.
set -euo pipefail
dest=$1
scratch=$2
[ -d "$scratch" ] || { echo "collect_mqc_outputs.sh: no scratch dir $scratch" >&2; exit 2; }
[ -d "$dest" ] || mkdir -p "$dest"
found=0
for f in "$scratch"/*_mqc.tsv "$scratch"/*_mqc.yaml; do
    [ -f "$f" ] || continue
    mv "$f" "$dest/"
    found=$((found + 1))
done
[ "$found" -gt 0 ] || { echo "collect_mqc_outputs.sh: no *_mqc tables in $scratch" >&2; exit 1; }
