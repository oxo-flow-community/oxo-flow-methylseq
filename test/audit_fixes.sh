#!/usr/bin/env bash
# Live-audit 2026-12-19 acceptance tests. Sourced by test/run.sh after the
# existing suite (uses its $OXO, $REPO_ROOT, $TMPDIR_TEST and helpers).
#
# Executed tests use boundary stubs and minimal deterministic fixtures; the
# static checks at the end are labelled as such.

echo "==> audit 1: panel/control label normalisation collisions (config_guard)"
printf 'panel\tbed\nA-B\ttest/fixtures/refs/panel_a.bed\nA_B\ttest/fixtures/refs/panel_b.bed\n' > "$TMPDIR_TEST/a1-collide1.tsv"
printf 'panel\tbed\nPanelA\ttest/fixtures/refs/panel_a.bed\npanela\ttest/fixtures/refs/panel_b.bed\n' > "$TMPDIR_TEST/a1-collide2.tsv"
printf 'panel\tbed\nA--B\ttest/fixtures/refs/panel_a.bed\nA__B\ttest/fixtures/refs/panel_b.bed\n' > "$TMPDIR_TEST/a1-collide3.tsv"
printf 'panel\tbed\npanel-1\ttest/fixtures/refs/panel_a.bed\npanel_2\ttest/fixtures/refs/panel_b.bed\n' > "$TMPDIR_TEST/a1-distinct.tsv"
guard_run panel-collide1 'panels collide after sanitisation' run_targeted_sequencing=true \
    "target_panels_manifest=$TMPDIR_TEST/a1-collide1.tsv"
guard_run panel-collide2 'panels collide after sanitisation' run_targeted_sequencing=true \
    "target_panels_manifest=$TMPDIR_TEST/a1-collide2.tsv"
guard_run panel-collide3 'panels collide after sanitisation' run_targeted_sequencing=true \
    "target_panels_manifest=$TMPDIR_TEST/a1-collide3.tsv"
rm -rf .oxo-flow
"$OXO" run main.oxoflow --samples first:1 -t config_guard run_targeted_sequencing=true \
    "target_panels_manifest=$TMPDIR_TEST/a1-distinct.tsv" > "$TMPDIR_TEST/a1-distinct.log" 2>&1 \
    || fail "config_guard rejected distinct panel names (panel-1 / panel_2)"
guard_run contig-collide 'control_contigs entries collide after sanitisation' control_contigs=chr1,Chr1
guard_run contig-collide2 'control_contigs entries collide after sanitisation' control_contigs=chr.1,chr-1
rm -rf .oxo-flow
"$OXO" run main.oxoflow --samples first:1 -t config_guard control_contigs=chr1,chrM \
    > "$TMPDIR_TEST/a1-contig-ok.log" 2>&1 || fail "config_guard rejected distinct control_contigs"
# Both summary scripts must map the same legitimately-valid labels to the
# same canonical id (lower case, non-alphanumeric -> '_').
SB="$TMPDIR_TEST/a1-summary-labels"
mkdir -p "$SB/bin"
cp -R bin/. "$SB/bin/"
printf 'chr1\t500\t501\t50\t1\t1\n' > "$SB/S1.markdup.sorted_CpG.bedGraph"
( cd "$SB" && bash bin/methylation_summary.sh -f bedgraph -n methyldackel -l "A-B" -- S1 S1.markdup.sorted_CpG.bedGraph ) >/dev/null 2>&1 \
    || fail "methylation_summary.sh rejected label A-B"
( cd "$SB" && bash bin/methylation_summary.sh -f bedgraph -n methyldackel -l "A_B" -- S1 S1.markdup.sorted_CpG.bedGraph ) >/dev/null 2>&1 \
    || fail "methylation_summary.sh rejected label A_B"
[ -f "$SB/S1.methyldackel_a_b_generalstats_mqc.tsv" ] \
    || fail "methylation_summary.sh did not normalise A-B/A_B to a_b"
printf 'scope\tgenome\tn_evaluated\tCpG_meth_rate\tCpH_conv_rate\tCpA_conv_rate\tCpC_conv_rate\tCpT_conv_rate\tr1_mask_5p\tr2_mask_5p\tse_mask_5p\tse_mask_3p\n' > "$SB/summary.tsv"
printf 'genome\tgenome\t10\t0.5\t0\t0\t0\t0\t0\t0\t0\t0\n' >> "$SB/summary.tsv"
printf 'read\tend\tcontext\tcycle\tn_total\tn_methylated\n' > "$SB/mbias.tsv"
printf 'r1\t5p\tCpG\t1\t10\t5\n' >> "$SB/mbias.tsv"
( cd "$SB" && bash bin/methylsieve_summary.sh -r "A-B" -k panel -- S1 summary.tsv mbias.tsv ) >/dev/null 2>&1 \
    || fail "methylsieve_summary.sh rejected region A-B"
( cd "$SB" && bash bin/methylsieve_summary.sh -r "A_B" -k panel -- S1 summary.tsv mbias.tsv ) >/dev/null 2>&1 \
    || fail "methylsieve_summary.sh rejected region A_B"
[ -f "$SB/S1.methylsieve_panel_a_b_mqc.tsv" ] \
    || fail "methylsieve_summary.sh did not normalise A-B/A_B to a_b"
# Mutation: reverting the guard's normalisation to the raw panel makes the
# colliding manifest pass; the original guard test above would then fail.
sed 's|panel_key=$(sanitize_label "$panel")|panel_key="$panel"|' main.oxoflow > .phase3-audit-mut-panel.oxoflow
if cmp -s main.oxoflow .phase3-audit-mut-panel.oxoflow; then
    fail "panel collision mutation did not change the workflow"
fi
rm -rf .oxo-flow
if ! "$OXO" run .phase3-audit-mut-panel.oxoflow --samples first:1 -t config_guard \
    run_targeted_sequencing=true "target_panels_manifest=$TMPDIR_TEST/a1-collide1.tsv" \
    > "$TMPDIR_TEST/a1-mut.log" 2>&1; then
    fail "mutation self-test: the un-normalised guard unexpectedly rejected colliding panels"
fi

echo "==> audit 2: unmapped staging/publishing clears stale files and fails closed"
make_variant .phase3-audit-unmapped.oxoflow unmapped=true
expanded_instance bismark_unmapped bismark_unmapped_cohort_S1 .phase3-audit-unmapped.oxoflow \
    "$TMPDIR_TEST/a2-unmapped.sh"
SB="$TMPDIR_TEST/a2-unmapped-sb"
OUT="$SB/results/bismark/alignments/unmapped/S1"
WORK="$SB/results/bismark/alignments/unmapped_work"
mkdir -p "$OUT" "$WORK" "$SB/stubs"
# zero staged: stale publication is cleared and rule succeeds with an empty dir
printf 'stale\n' > "$OUT/S1.stale.fq.gz"
( cd "$SB" && bash "$TMPDIR_TEST/a2-unmapped.sh" ) > "$TMPDIR_TEST/a2-unmapped-0.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-unmapped-0.log" >&2; fail "bismark_unmapped failed with zero unmapped reads"; }
if [ -n "$(find "$OUT" -mindepth 1 -print -quit)" ]; then
    fail "bismark_unmapped did not clear stale publication on a zero-unmapped rerun"
fi
grep -q 'published 0 unmapped FASTQ files' "$TMPDIR_TEST/a2-unmapped-0.log" \
    || fail "bismark_unmapped did not log the zero-unmapped count"
# staged pair: moved, stale cleared, count logged
printf 'r1\n' > "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
printf 'r2\n' > "$WORK/S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz"
printf 'stale\n' > "$OUT/old.txt"
( cd "$SB" && bash "$TMPDIR_TEST/a2-unmapped.sh" ) > "$TMPDIR_TEST/a2-unmapped-2.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-unmapped-2.log" >&2; fail "bismark_unmapped failed with a staged pair"; }
[ -f "$OUT/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] && [ -f "$OUT/S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz" ] \
    || fail "bismark_unmapped did not publish the staged pair"
[ ! -e "$OUT/old.txt" ] || fail "bismark_unmapped kept a stale file alongside the new pair"
[ ! -e "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] \
    || fail "bismark_unmapped left the staged file behind after publishing"
grep -q 'published 2 unmapped FASTQ files' "$TMPDIR_TEST/a2-unmapped-2.log" \
    || fail "bismark_unmapped did not log the published pair"
# incomplete staged pair fails closed
printf 'r1\n' > "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
rm -f "$WORK/S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz"
( cd "$SB" && bash "$TMPDIR_TEST/a2-unmapped.sh" ) > "$TMPDIR_TEST/a2-unmapped-inc.log" 2>&1 \
    && fail "bismark_unmapped accepted an incomplete staged pair"
grep -q 'incomplete staged unmapped read pair' "$TMPDIR_TEST/a2-unmapped-inc.log" \
    || { cat "$TMPDIR_TEST/a2-unmapped-inc.log" >&2; fail "bismark_unmapped incomplete-pair error lacks detail"; }
# injected mv failure must fail the rule (no masked || true)
printf 'r1\n' > "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
printf 'r2\n' > "$WORK/S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz"
make_stub "$SB/stubs/mv" <<'STUB'
#!/usr/bin/env bash
case "$*" in *unmapped/S1*) echo "injected mv failure" >&2; exit 1 ;; esac
exec /bin/mv "$@"
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a2-unmapped.sh" ) \
    > "$TMPDIR_TEST/a2-unmapped-mv.log" 2>&1; then
    fail "bismark_unmapped masked an mv failure"
fi
grep -q 'could not publish unmapped R1' "$TMPDIR_TEST/a2-unmapped-mv.log" \
    || { cat "$TMPDIR_TEST/a2-unmapped-mv.log" >&2; fail "bismark_unmapped mv failure error lacks detail"; }

# Single-end publication: stale cleared, staged read published; failed move fatal
make_se_variant .phase3-audit-unmapped-se.oxoflow unmapped=true
expanded_instance bismark_unmapped_se bismark_unmapped_se_cohort_S3 \
    .phase3-audit-unmapped-se.oxoflow "$TMPDIR_TEST/a2-unmapped-se.sh"
SB="$TMPDIR_TEST/a2-unmapped-se-sb"
OUT="$SB/results/bismark/alignments/unmapped/S3"
WORK="$SB/results/bismark/alignments/unmapped_work"
mkdir -p "$OUT" "$WORK" "$SB/stubs"
printf 'stale\n' > "$OUT/old.fq.gz"
( cd "$SB" && bash "$TMPDIR_TEST/a2-unmapped-se.sh" ) > "$TMPDIR_TEST/a2-unmapped-se-0.log" 2>&1 \
    || fail "bismark_unmapped_se failed with zero unmapped reads"
[ -z "$(find "$OUT" -mindepth 1 -print -quit)" ] \
    || fail "bismark_unmapped_se did not clear stale publication"
printf 'r\n' > "$WORK/S3_trimmed.fq.gz_unmapped_reads.fq.gz"
( cd "$SB" && bash "$TMPDIR_TEST/a2-unmapped-se.sh" ) > "$TMPDIR_TEST/a2-unmapped-se-1.log" 2>&1 \
    || fail "bismark_unmapped_se failed with a staged read"
[ -f "$OUT/S3_trimmed.fq.gz_unmapped_reads.fq.gz" ] \
    || fail "bismark_unmapped_se did not publish the staged read"
make_stub "$SB/stubs/mv" <<'STUB'
#!/usr/bin/env bash
echo "injected mv failure" >&2
exit 1
STUB
printf 'r\n' > "$WORK/S3_trimmed.fq.gz_unmapped_reads.fq.gz"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a2-unmapped-se.sh" ) \
    > "$TMPDIR_TEST/a2-unmapped-se-mv.log" 2>&1; then
    fail "bismark_unmapped_se masked an mv failure"
fi

# Alignment staging: per-sample stale clean-up, explicit pair moves, failure
# injection. Stub Bismark writes the canonical outputs and optionally the
# unmapped pair.
expanded_instance bismark_align bismark_align_cohort_S1 .phase3-audit-unmapped.oxoflow \
    "$TMPDIR_TEST/a2-align.sh"
SB="$TMPDIR_TEST/a2-align-sb"
WORK="$SB/results/bismark/alignments/unmapped_work"
mkdir -p "$SB/refs/BismarkIndex" "$SB/test/fixtures/raw" "$WORK" "$SB/stubs" \
    "$SB/results/bismark/alignments/logs"
: > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "$STUB_LOG"
: > S1_1_val_1_bismark_bt2_pe.bam
printf 'Bismark report\n' > S1_1_val_1_bismark_bt2_PE_report.txt
if [ "${STUB_UNMAPPED:-0}" = both ]; then
    printf 'r1\n' > S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz
    printf 'r2\n' > S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz
elif [ "${STUB_UNMAPPED:-0}" = r1 ]; then
    printf 'r1\n' > S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz
fi
STUB
printf 'stale\n' > "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
printf 'other\n' > "$WORK/S2_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
printf 'stale\n' > "$SB/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=0 \
    bash "$TMPDIR_TEST/a2-align.sh" ) > "$TMPDIR_TEST/a2-align-0.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-align-0.log" >&2; fail "bismark_align failed with zero unmapped reads"; }
[ ! -e "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] \
    || fail "bismark_align did not clear this sample's stale staged unmapped file"
[ -f "$WORK/S2_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] \
    || fail "bismark_align cleared another sample's staged unmapped file"
[ ! -e "$SB/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] \
    || fail "bismark_align did not clear this sample's stale cwd unmapped file"
[ -f "$SB/results/bismark/alignments/S1_1_val_1_bismark_bt2_pe.bam" ] \
    || fail "bismark_align did not publish the BAM"
grep -q 'no unmapped reads written' "$TMPDIR_TEST/a2-align-0.log" \
    || fail "bismark_align did not log the zero-unmapped case"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=both \
    bash "$TMPDIR_TEST/a2-align.sh" ) > "$TMPDIR_TEST/a2-align-both.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-align-both.log" >&2; fail "bismark_align failed when writing unmapped reads"; }
[ -f "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] && [ -f "$WORK/S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz" ] \
    || fail "bismark_align did not stage the unmapped pair"
[ ! -e "$SB/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] && [ ! -e "$SB/S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz" ] \
    || fail "bismark_align left unmapped reads in the shared cwd"
grep -q 'staged the unmapped read pair' "$TMPDIR_TEST/a2-align-both.log" \
    || fail "bismark_align did not log the staged pair"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=r1 \
    bash "$TMPDIR_TEST/a2-align.sh" ) > "$TMPDIR_TEST/a2-align-inc.log" 2>&1; then
    fail "bismark_align accepted an incomplete unmapped pair"
fi
grep -q 'incomplete unmapped read pair' "$TMPDIR_TEST/a2-align-inc.log" \
    || fail "bismark_align incomplete-pair error lacks detail"
make_stub "$SB/stubs/mv" <<'STUB'
#!/usr/bin/env bash
case "$*" in *unmapped_work*) echo "injected mv failure" >&2; exit 1 ;; esac
exec /bin/mv "$@"
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=both \
    bash "$TMPDIR_TEST/a2-align.sh" ) > "$TMPDIR_TEST/a2-align-mv.log" 2>&1; then
    fail "bismark_align masked an unmapped staging mv failure"
fi
rm -f "$SB/stubs/mv"

# Single-end alignment staging
expanded_instance bismark_align_se bismark_align_se_cohort_S3 \
    .phase3-audit-unmapped-se.oxoflow "$TMPDIR_TEST/a2-align-se.sh"
SB="$TMPDIR_TEST/a2-align-se-sb"
WORK="$SB/results/bismark/alignments/unmapped_work"
mkdir -p "$SB/refs/BismarkIndex" "$SB/test/fixtures/raw" "$WORK" "$SB/stubs" \
    "$SB/results/bismark/alignments/logs"
: > "$SB/test/fixtures/raw/S3_R1.fastq.gz"
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "$STUB_LOG"
: > S3_trimmed_bismark_bt2.bam
printf 'Bismark SE report\n' > S3_trimmed_bismark_bt2_SE_report.txt
if [ "${STUB_UNMAPPED:-0}" = 1 ]; then printf 'r\n' > S3_trimmed.fq.gz_unmapped_reads.fq.gz; fi
STUB
printf 'stale\n' > "$WORK/S3_trimmed.fq.gz_unmapped_reads.fq.gz"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=0 \
    bash "$TMPDIR_TEST/a2-align-se.sh" ) > "$TMPDIR_TEST/a2-align-se-0.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-align-se-0.log" >&2; fail "bismark_align_se failed with zero unmapped reads"; }
[ ! -e "$WORK/S3_trimmed.fq.gz_unmapped_reads.fq.gz" ] \
    || fail "bismark_align_se did not clear stale staged unmapped read"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=1 \
    bash "$TMPDIR_TEST/a2-align-se.sh" ) > "$TMPDIR_TEST/a2-align-se-1.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-align-se-1.log" >&2; fail "bismark_align_se failed with an unmapped read"; }
[ -f "$WORK/S3_trimmed.fq.gz_unmapped_reads.fq.gz" ] \
    || fail "bismark_align_se did not stage the unmapped read"

# 5-Base/TAPS alignment staging (paired-end): same stale-clear + explicit move
make_variant .phase3-audit-unmapped-5base.oxoflow aligner=bismark taps=true unmapped=true
expanded_instance bismark_align_5base bismark_align_5base_cohort_S1 \
    .phase3-audit-unmapped-5base.oxoflow "$TMPDIR_TEST/a2-align-5base.sh"
SB="$TMPDIR_TEST/a2-align-5base-sb"
WORK="$SB/results/bismark/alignments/unmapped_work"
mkdir -p "$SB/refs/FastaRef" "$SB/refs/Bwamem3Index" "$SB/test/fixtures/raw" "$WORK" "$SB/stubs" \
    "$SB/results/bismark/alignments/logs"
: > "$SB/refs/Bwamem3Index/index.meth.amb"
: > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "$STUB_LOG"
: > S1_1_val_1_bismark_bwamem3_pe.bam
printf 'Bismark 5-Base report\n' > S1_1_val_1_bismark_bwamem3_PE_report.txt
if [ "${STUB_UNMAPPED:-0}" = 1 ]; then
    printf 'r1\n' > S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz
    printf 'r2\n' > S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz
fi
STUB
printf 'stale\n' > "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=0 \
    bash "$TMPDIR_TEST/a2-align-5base.sh" ) > "$TMPDIR_TEST/a2-align-5base-0.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-align-5base-0.log" >&2; fail "bismark_align_5base failed with zero unmapped reads"; }
[ ! -e "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] \
    || fail "bismark_align_5base did not clear stale staged unmapped file"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bismark.log" STUB_UNMAPPED=1 \
    bash "$TMPDIR_TEST/a2-align-5base.sh" ) > "$TMPDIR_TEST/a2-align-5base-1.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a2-align-5base-1.log" >&2; fail "bismark_align_5base failed with unmapped reads"; }
[ -f "$WORK/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] && [ -f "$WORK/S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz" ] \
    || fail "bismark_align_5base did not stage the unmapped pair"

echo "==> audit 3: declared directory outputs are cleared on rerun (stale removed)"
# methylsieve whole-BAM output dir
expanded_instance methylsieve methylsieve_cohort_S1 .phase3-sieve.oxoflow \
    "$TMPDIR_TEST/a3-sieve.sh"
SB="$TMPDIR_TEST/a3-sieve-sb"
mkdir -p "$SB/bin" "$SB/refs/FastaRef" "$SB/results/methylsieve/collate" \
    "$SB/results/methylsieve/S1" "$SB/stubs"
cp -R bin/. "$SB/bin/"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/results/methylsieve/collate/S1.collated.bam"
printf 'stale\n' > "$SB/results/methylsieve/S1/S1.stale.tsv"
printf 'stale\n' > "$SB/results/methylsieve/S1/S1.conversion-matrix.tsv"
make_stub "$SB/stubs/methylsieve" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
printf 'BAM\001' > S1.masked.bam
printf 'scope\tn_evaluated\tCpG_meth_rate\tCpH_conv_rate\tCpA_conv_rate\tCpC_conv_rate\tCpT_conv_rate\tr1_mask_5p\tr2_mask_5p\tse_mask_5p\tse_mask_3p\n' > S1.summary.tsv
printf 'genome\t100\t0.5\t0\t0\t0\t0\t1\t2\t0\t0\n' >> S1.summary.tsv
printf 'read\tend\tcontext\tcycle\tn_total\tn_methylated\n' > S1.mbias.tsv
printf 'r1\t5p\tCpG\t1\t10\t5\n' >> S1.mbias.tsv
printf 'pdf\n' > S1.mbias.pdf
if [ "${STUB_MATRIX:-1}" = 1 ]; then
    printf 'matrix\n' > S1.conversion-matrix.tsv
    printf 'pdf\n' > S1.conversion-matrix.pdf
fi
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_MATRIX=1 \
    bash "$TMPDIR_TEST/a3-sieve.sh" ) > "$TMPDIR_TEST/a3-sieve.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-sieve.log" >&2; fail "methylsieve shell failed"; }
[ ! -e "$SB/results/methylsieve/S1/S1.stale.tsv" ] \
    || fail "methylsieve kept a stale file in its per-sample output dir"
[ -f "$SB/results/methylsieve/S1/S1.summary.tsv" ] \
    || fail "methylsieve did not publish the summary"
[ -f "$SB/results/methylsieve/S1/S1.conversion-matrix.tsv" ] \
    || fail "methylsieve did not publish the conversion matrix"
[ -f "$SB/results/methylsieve/S1/S1.methylsieve_mqc.tsv" ] \
    || fail "methylsieve did not publish the MultiQC table"
awk -F '\t' '$1 == "S1" && $2 == 100 && $3 == "50.000" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylsieve/S1/S1.methylsieve_mqc.tsv" \
    || fail "methylsieve summary did not carry the stubbed templates/CpG methylation"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_MATRIX=0 \
    bash "$TMPDIR_TEST/a3-sieve.sh" ) > "$TMPDIR_TEST/a3-sieve-2.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-sieve-2.log" >&2; fail "methylsieve rerun failed"; }
if [ -e "$SB/results/methylsieve/S1/S1.conversion-matrix.tsv" ] || [ -e "$SB/results/methylsieve/S1/S1.conversion-matrix.pdf" ]; then
    fail "methylsieve rerun kept a stale optional conversion matrix"
fi

# methylsieve_regions: old region directories (removed panels/controls) cleared
expanded_instance methylsieve_regions methylsieve_regions_cohort_S1 .phase3-sieve.oxoflow \
    "$TMPDIR_TEST/a3-regions.sh"
SB="$TMPDIR_TEST/a3-regions-sb"
mkdir -p "$SB/bin" "$SB/refs/FastaRef" "$SB/results/bwamem3/deduplicated" \
    "$SB/results/methylsieve/regions/S1/panel/OldPanel" "$SB/stubs" \
    "$SB/test/fixtures/refs"
cp -R bin/. "$SB/bin/"
cp test/fixtures/refs/targets.bed "$SB/test/fixtures/refs/targets.bed"
printf 'chr1\t1000\t0\t60\t61\n' > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
printf 'stale\n' > "$SB/results/methylsieve/regions/S1/panel/OldPanel/S1.old.tsv"
printf 'stale\n' > "$SB/results/methylsieve/regions/S1/stale_top.txt"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
sub=$1; shift
case "$sub" in
    view)
        if printf '%s\n' "$*" | grep -q -- '-F'; then printf 'r1\nr2\n'; else printf 'BAM\001'; fi ;;
    collate)
        out=""; args=("$@")
        for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
        cat > /dev/null
        [ -n "$out" ] && printf 'BAM\001' > "$out" ;;
esac
STUB
make_stub "$SB/stubs/methylsieve" <<'STUB'
#!/usr/bin/env bash
printf 'methylsieve %s\n' "$*" >> "$STUB_LOG"
prefix=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--metrics-prefix" ] && prefix=${args[$((i + 1))]}; done
[ -n "$prefix" ] || { echo "missing --metrics-prefix" >&2; exit 1; }
printf 'scope\tn_evaluated\tCpG_meth_rate\tCpH_conv_rate\tCpA_conv_rate\tCpC_conv_rate\tCpT_conv_rate\tr1_mask_5p\tr2_mask_5p\tse_mask_5p\tse_mask_3p\n' > "$prefix.summary.tsv"
printf 'genome\t2\t0.5\t0\t0\t0\t0\t0\t0\t0\t0\n' >> "$prefix.summary.tsv"
printf 'read\tend\tcontext\tcycle\tn_total\tn_methylated\n' > "$prefix.mbias.tsv"
printf 'r1\t5p\tCpG\t1\t4\t2\n' >> "$prefix.mbias.tsv"
printf 'pdf\n' > "$prefix.mbias.pdf"
printf 'matrix\n' > "$prefix.conversion-matrix.tsv"
printf 'pdf\n' > "$prefix.conversion-matrix.pdf"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a3-regions.sh" ) > "$TMPDIR_TEST/a3-regions.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-regions.log" >&2; fail "methylsieve_regions shell failed"; }
[ ! -e "$SB/results/methylsieve/regions/S1/panel/OldPanel" ] \
    || fail "methylsieve_regions kept a stale panel directory"
[ ! -e "$SB/results/methylsieve/regions/S1/stale_top.txt" ] \
    || fail "methylsieve_regions kept a stale top-level file"
[ -f "$SB/results/methylsieve/regions/S1/panel/targets/S1.methylsieve_panel_targets_mqc.tsv" ] \
    || fail "methylsieve_regions did not publish the panel region table"
[ -f "$SB/results/methylsieve/regions/S1/control/chr1/S1.methylsieve_control_chr1_mqc.tsv" ] \
    || fail "methylsieve_regions did not publish the control region table"
awk -F '\t' '$1 == "targets" && $2 == "panel" && $3 == 2 { ok = 1 } $1 == "chr1" && $2 == "control" && $3 == 2 { ok2 = 1 } END { exit (ok && ok2) ? 0 : 1 }' \
    "$SB/results/methylsieve/regions/S1/regions.tsv" \
    || fail "methylsieve_regions regions.tsv did not record the two regions with 2 templates each (numeric assertion)"
# Rerun with a panel manifest: the previous single-panel directory must go
make_variant .phase3-audit-sieve-panels.oxoflow aligner=bwamem3 taps=true run_methylsieve=true \
    run_targeted_sequencing=true target_panels_manifest=test/fixtures/refs/panels.tsv control_contigs=chr1
expanded_instance methylsieve_regions methylsieve_regions_cohort_S1 .phase3-audit-sieve-panels.oxoflow \
    "$TMPDIR_TEST/a3-regions-panels.sh"
cp test/fixtures/refs/panels.tsv test/fixtures/refs/panel_a.bed test/fixtures/refs/panel_b.bed \
    "$SB/test/fixtures/refs/"
printf 'stale\n' > "$SB/results/methylsieve/regions/S1/panel/targets/stale.txt"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a3-regions-panels.sh" ) > "$TMPDIR_TEST/a3-regions-panels.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-regions-panels.log" >&2; fail "methylsieve_regions manifest rerun failed"; }
[ ! -e "$SB/results/methylsieve/regions/S1/panel/targets" ] \
    || fail "methylsieve_regions kept the single-panel directory (and a stale file inside) after switching to a manifest"
[ -f "$SB/results/methylsieve/regions/S1/panel/panel_a/S1.methylsieve_panel_panel_a_mqc.tsv" ] \
    || fail "methylsieve_regions missing panel_a after manifest rerun"
[ -f "$SB/results/methylsieve/regions/S1/panel/panel_b/S1.methylsieve_panel_panel_b_mqc.tsv" ] \
    || fail "methylsieve_regions missing panel_b after manifest rerun"
awk -F '\t' 'NR > 1 { n++ } END { exit (n == 3) ? 0 : 1 }' \
    "$SB/results/methylsieve/regions/S1/regions.tsv" \
    || fail "methylsieve_regions regions.tsv does not have the 3 current regions"
# Mutation: removing the directory-clearing lines leaves the stale panel dir
grep -v 'rm -rf -- \./\*' main.oxoflow > .phase3-audit-mut-clear.oxoflow
if cmp -s main.oxoflow .phase3-audit-mut-clear.oxoflow; then
    fail "directory-clear mutation did not change the workflow"
fi
expanded_instance methylsieve_regions methylsieve_regions_cohort_S1 .phase3-audit-mut-clear.oxoflow \
    "$TMPDIR_TEST/a3-regions-mut.sh"
mkdir -p "$SB/results/methylsieve/regions/S1/panel/OldPanel"
printf 'stale\n' > "$SB/results/methylsieve/regions/S1/panel/OldPanel/old.tsv"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a3-regions-mut.sh" ) > "$TMPDIR_TEST/a3-regions-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-regions-mut.log" >&2; fail "mutated methylsieve_regions shell failed"; }
[ -e "$SB/results/methylsieve/regions/S1/panel/OldPanel/old.tsv" ] \
    || fail "mutation self-test: removing the clear line no longer leaves stale files (test would not catch it)"

# filter_bedgraph_panels: stale per-panel files removed
expanded_instance filter_bedgraph_panels filter_bedgraph_panels_cohort_S1 \
    .phase3-reg-panels.oxoflow "$TMPDIR_TEST/a3-fbp.sh"
SB="$TMPDIR_TEST/a3-fbp-sb"
mkdir -p "$SB/results/methyldackel" "$SB/results/targeted/panels/widened" \
    "$SB/results/targeted/panels/bedgraph/S1" "$SB/stubs" "$SB/test/fixtures/refs"
cp test/fixtures/refs/panels.tsv test/fixtures/refs/panel_a.bed test/fixtures/refs/panel_b.bed \
    "$SB/test/fixtures/refs/"
printf 'chr1\t500\t501\t50\t1\t1\n' > "$SB/results/methyldackel/S1.markdup.sorted_CpG.bedGraph"
: > "$SB/results/targeted/panels/widened/panel_a.widened.bed"
: > "$SB/results/targeted/panels/widened/panel_b.widened.bed"
printf 'stale\n' > "$SB/results/targeted/panels/bedgraph/S1/S1.oldpanel.targeted.bedGraph"
make_stub "$SB/stubs/bedtools" <<'STUB'
#!/usr/bin/env bash
a=""; prev=""
for arg in "$@"; do [ "$prev" = "-a" ] && a=$arg; prev=$arg; done
if [ "$a" = stdin ]; then cat; else cat "$a"; fi
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a3-fbp.sh" ) > "$TMPDIR_TEST/a3-fbp.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-fbp.log" >&2; fail "filter_bedgraph_panels shell failed"; }
[ ! -e "$SB/results/targeted/panels/bedgraph/S1/S1.oldpanel.targeted.bedGraph" ] \
    || fail "filter_bedgraph_panels kept a stale per-panel file"
[ -f "$SB/results/targeted/panels/bedgraph/S1/S1.markdup.sorted_CpG.panel_a.targeted.bedGraph" ] \
    || fail "filter_bedgraph_panels did not publish panel_a output"
[ -f "$SB/results/targeted/panels/bedgraph/S1/S1.markdup.sorted_CpG.panel_b.targeted.bedGraph" ] \
    || fail "filter_bedgraph_panels did not publish panel_b output"
grep -q 'chr1	500	501	50	1	1' \
    "$SB/results/targeted/panels/bedgraph/S1/S1.markdup.sorted_CpG.panel_a.targeted.bedGraph" \
    || fail "filter_bedgraph_panels lost the input data row"

# filter_cov_panels: stale per-panel files removed, data preserved
expanded_instance filter_cov_panels filter_cov_panels_cohort_S1 \
    .phase3-panels.oxoflow "$TMPDIR_TEST/a3-fcov.sh"
SB="$TMPDIR_TEST/a3-fcov-sb"
mkdir -p "$SB/results/bismark/methylation_calls/methylation_coverage" \
    "$SB/results/targeted/panels/widened" "$SB/results/targeted/panels/coverage/S1" \
    "$SB/stubs" "$SB/test/fixtures/refs"
cp test/fixtures/refs/panels.tsv test/fixtures/refs/panel_a.bed test/fixtures/refs/panel_b.bed \
    "$SB/test/fixtures/refs/"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip > \
    "$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
: > "$SB/results/targeted/panels/widened/panel_a.widened.bed"
: > "$SB/results/targeted/panels/widened/panel_b.widened.bed"
printf 'stale\n' > "$SB/results/targeted/panels/coverage/S1/old.cov"
make_stub "$SB/stubs/bedtools" <<'STUB'
#!/usr/bin/env bash
a=""; prev=""
for arg in "$@"; do [ "$prev" = "-a" ] && a=$arg; prev=$arg; done
if [ "$a" = stdin ]; then cat; else cat "$a"; fi
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a3-fcov.sh" ) > "$TMPDIR_TEST/a3-fcov.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-fcov.log" >&2; fail "filter_cov_panels shell failed"; }
[ ! -e "$SB/results/targeted/panels/coverage/S1/old.cov" ] \
    || fail "filter_cov_panels kept a stale coverage file"
for panel in panel_a panel_b; do
    f="$SB/results/targeted/panels/coverage/S1/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.$panel.targeted.cov"
    [ -f "$f" ] || fail "filter_cov_panels did not publish $panel coverage"
    grep -q '^chr1	500	501	50	1	1$' "$f" \
        || fail "filter_cov_panels lost the original 1-based coverage row for $panel"
done

# widen_targets_cpg_panels: singleton output dir cleared, issues/widened moved
expanded_instance widen_targets_cpg_panels widen_targets_cpg_panels \
    .phase3-panels.oxoflow "$TMPDIR_TEST/a3-widenp.sh"
SB="$TMPDIR_TEST/a3-widenp-sb"
mkdir -p "$SB/bin" "$SB/refs/FastaRef" "$SB/results/targeted/panels/widened" \
    "$SB/test/fixtures/refs"
cp -R bin/. "$SB/bin/"
cp test/fixtures/refs/panels.tsv test/fixtures/refs/panel_a.bed test/fixtures/refs/panel_b.bed \
    "$SB/test/fixtures/refs/"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
printf 'stale\n' > "$SB/results/targeted/panels/widened/oldpanel.widened.bed"
printf 'stale\n' > "$SB/results/targeted/panels/widened/oldpanel.issues.txt"
make_stub "$SB/bin/widen_targets_cpg.sh" <<'STUB'
#!/usr/bin/env bash
bed=$1
printf 'chr1\t0\t100\n' > widened_targets.bed
case "$bed" in *panel_b.bed) printf 'clipped\n' > target_issues.txt ;; esac
STUB
( cd "$SB" && bash "$TMPDIR_TEST/a3-widenp.sh" ) > "$TMPDIR_TEST/a3-widenp.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-widenp.log" >&2; fail "widen_targets_cpg_panels shell failed"; }
[ ! -e "$SB/results/targeted/panels/widened/oldpanel.widened.bed" ] \
    && [ ! -e "$SB/results/targeted/panels/widened/oldpanel.issues.txt" ] \
    || fail "widen_targets_cpg_panels kept stale panel files"
[ -f "$SB/results/targeted/panels/widened/panel_a.widened.bed" ] \
    && [ -f "$SB/results/targeted/panels/widened/panel_b.widened.bed" ] \
    && [ -f "$SB/results/targeted/panels/widened/panel_b.issues.txt" ] \
    || fail "widen_targets_cpg_panels did not publish the current panels"
[ "$(wc -l < "$SB/results/targeted/panels/widened/panels.tsv" | tr -d ' ')" = "2" ] \
    || fail "widen_targets_cpg_panels panels.tsv does not list exactly the two current panels"

# picard_collecthsmetrics_panels: stale metrics cleared
expanded_instance picard_collecthsmetrics_panels picard_collecthsmetrics_panels_cohort_S1 \
    .phase3-panels.oxoflow "$TMPDIR_TEST/a3-hsp.sh"
SB="$TMPDIR_TEST/a3-hsp-sb"
mkdir -p "$SB/results/bismark/deduplicated" "$SB/refs/RefDict" "$SB/refs/FastaRef" \
    "$SB/results/targeted/panels/enrichment_metrics/S1" "$SB/stubs" "$SB/test/fixtures/refs"
cp test/fixtures/refs/panels.tsv test/fixtures/refs/panel_a.bed test/fixtures/refs/panel_b.bed \
    "$SB/test/fixtures/refs/"
: > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
: > "$SB/refs/RefDict/reference.dict"
: > "$SB/refs/FastaRef/reference.fa"
printf 'stale\n' > "$SB/results/targeted/panels/enrichment_metrics/S1/old.metrics"
make_stub "$SB/stubs/picard" <<'STUB'
#!/usr/bin/env bash
printf 'picard %s\n' "$*" >> "$STUB_LOG"
sub=""; out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "BedToIntervalList" ] && sub=bed
    [ "${args[$i]}" = "CollectHsMetrics" ] && sub=hs
    [ "${args[$i]}" = "--OUTPUT" ] && out=${args[$((i + 1))]}
done
case "$sub" in
    bed) : > "$out" ;;
    hs) printf 'metrics\n' > "$out" ;;
esac
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a3-hsp.sh" ) > "$TMPDIR_TEST/a3-hsp.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-hsp.log" >&2; fail "picard_collecthsmetrics_panels shell failed"; }
[ ! -e "$SB/results/targeted/panels/enrichment_metrics/S1/old.metrics" ] \
    || fail "picard_collecthsmetrics_panels kept a stale metrics file"
for panel in panel_a panel_b; do
    [ -f "$SB/results/targeted/panels/enrichment_metrics/S1/S1.$panel.CollectHsMetrics.coverage_metrics" ] \
        || fail "picard_collecthsmetrics_panels missing $panel metrics"
    [ -f "$SB/results/targeted/panels/enrichment_metrics/S1/S1.$panel.intervallist" ] \
        || fail "picard_collecthsmetrics_panels missing $panel interval list"
done

# targeted_panels_methylation_summary: stale per-panel tables cleared
expanded_instance targeted_panels_methylation_summary \
    targeted_panels_methylation_summary_cohort_S1 .phase3-reg-panels.oxoflow \
    "$TMPDIR_TEST/a3-tps.sh"
SB="$TMPDIR_TEST/a3-tps-sb"
mkdir -p "$SB/bin" "$SB/results/targeted/panels/bedgraph/S1" \
    "$SB/results/targeted/panels/methylation_summary/S1" "$SB/test/fixtures/refs"
cp -R bin/. "$SB/bin/"
cp test/fixtures/refs/panels.tsv test/fixtures/refs/panel_a.bed test/fixtures/refs/panel_b.bed \
    "$SB/test/fixtures/refs/"
for panel in panel_a panel_b; do
    printf 'chr1\t500\t501\t50\t1\t1\n' > \
        "$SB/results/targeted/panels/bedgraph/S1/S1.markdup.sorted_CpG.$panel.targeted.bedGraph"
done
printf 'stale\n' > "$SB/results/targeted/panels/methylation_summary/S1/S1.methyldackel_panel_old_generalstats_mqc.tsv"
( cd "$SB" && bash "$TMPDIR_TEST/a3-tps.sh" ) > "$TMPDIR_TEST/a3-tps.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-tps.log" >&2; fail "targeted_panels_methylation_summary shell failed"; }
[ ! -e "$SB/results/targeted/panels/methylation_summary/S1/S1.methyldackel_panel_old_generalstats_mqc.tsv" ] \
    || fail "targeted_panels_methylation_summary kept a stale panel table"
for panel in panel_a panel_b; do
    f="$SB/results/targeted/panels/methylation_summary/S1/S1.methyldackel_${panel}_generalstats_mqc.tsv"
    [ -f "$f" ] || fail "targeted_panels_methylation_summary missing $panel table"
    awk -F '\t' -v p="$panel" '$1 == "S1" && $2 == "50.00" && $3 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' "$f" \
        || fail "targeted_panels_methylation_summary $panel numeric row wrong"
done

# targeted_methylation_summary_rastair2: stale tables cleared, mv failure fatal
make_variant .phase3-audit-r2target.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    accept_rastair2_license=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed run_methylation_summary=true
expanded_instance targeted_methylation_summary_rastair2 \
    targeted_methylation_summary_rastair2_cohort_S1 .phase3-audit-r2target.oxoflow \
    "$TMPDIR_TEST/a3-r2s.sh"
SB="$TMPDIR_TEST/a3-r2s-sb"
mkdir -p "$SB/bin" "$SB/results/rastair2/call" "$SB/results/targeted/panel_summary/S1" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf '#chrom\tpos\tref\tcpg\tunmod\tmod\nchr1\t500\tA\tREF\t1\t1\n' > "$SB/results/rastair2/call/S1.targeted.bed"
printf 'stale\n' > "$SB/results/targeted/panel_summary/S1/old.tsv"
( cd "$SB" && bash "$TMPDIR_TEST/a3-r2s.sh" ) > "$TMPDIR_TEST/a3-r2s.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-r2s.log" >&2; fail "targeted_methylation_summary_rastair2 shell failed"; }
[ ! -e "$SB/results/targeted/panel_summary/S1/old.tsv" ] \
    || fail "targeted_methylation_summary_rastair2 kept a stale table"
awk -F '\t' '$1 == "S1" && $2 == "50.00" && $3 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/targeted/panel_summary/S1/S1.rastair2_targets_generalstats_mqc.tsv" \
    || fail "targeted_methylation_summary_rastair2 numeric row wrong"
make_stub "$SB/stubs/mv" <<'STUB'
#!/usr/bin/env bash
echo "injected mv failure" >&2
exit 1
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a3-r2s.sh" ) > "$TMPDIR_TEST/a3-r2s-mv.log" 2>&1; then
    fail "targeted_methylation_summary_rastair2 masked an mv failure"
fi

# methurator_plot: stale plot files cleared
expanded_instance methurator_plot methurator_plot_cohort_S1 .phase3-reg-methurator.oxoflow \
    "$TMPDIR_TEST/a3-mplot.sh"
SB="$TMPDIR_TEST/a3-mplot-sb"
mkdir -p "$SB/results/methurator/summaries" "$SB/results/methurator/plots/S1" "$SB/stubs"
printf 'x\n' > "$SB/results/methurator/summaries/S1.yml"
printf 'old\n' > "$SB/results/methurator/plots/S1/old.html"
make_stub "$SB/stubs/methurator" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
mkdir -p plots
printf '<html>new</html>\n' > plots/S1.html
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a3-mplot.sh" ) > "$TMPDIR_TEST/a3-mplot.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a3-mplot.log" >&2; fail "methurator_plot shell failed"; }
[ ! -e "$SB/results/methurator/plots/S1/old.html" ] \
    || fail "methurator_plot kept a stale plot"
[ -f "$SB/results/methurator/plots/S1/S1.html" ] \
    || fail "methurator_plot did not publish the new plot"

echo "==> audit 4: methylation_summary fails closed on PE/SE/route/control inputs"
make_variant .phase3-audit-summary.oxoflow run_methylation_summary=true
make_variant .phase3-audit-summary-ctl.oxoflow run_methylation_summary=true \
    control_fasta=test/fixtures/refs/controls.fa control_contigs=chr1
make_se_variant .phase3-audit-summary-se.oxoflow run_methylation_summary=true
make_variant .phase3-audit-summary-rastair.oxoflow aligner=bwamem taps=true run_methylation_summary=true
make_variant .phase3-audit-summary-mdc.oxoflow aligner=bwameth all_contexts=true run_methylation_summary=true
make_variant .phase3-audit-summary-mdc-cpg.oxoflow aligner=bwameth run_methylation_summary=true
expanded_instance methylation_summary methylation_summary_cohort_S1 .phase3-audit-summary.oxoflow \
    "$TMPDIR_TEST/a4-pe.sh"
expanded_instance methylation_summary methylation_summary_cohort_S1 .phase3-audit-summary-ctl.oxoflow \
    "$TMPDIR_TEST/a4-ctl.sh"
expanded_instance methylation_summary methylation_summary_cohort_S3 .phase3-audit-summary-se.oxoflow \
    "$TMPDIR_TEST/a4-se.sh"
expanded_instance methylation_summary methylation_summary_cohort_S1 .phase3-audit-summary-rastair.oxoflow \
    "$TMPDIR_TEST/a4-rastair.sh"
expanded_instance methylation_summary methylation_summary_cohort_S1 .phase3-audit-summary-mdc.oxoflow \
    "$TMPDIR_TEST/a4-mdc.sh"
expanded_instance methylation_summary methylation_summary_cohort_S1 .phase3-audit-summary-mdc-cpg.oxoflow \
    "$TMPDIR_TEST/a4-mdc-cpg.sh"
PE_COV="results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
SE_COV="results/bismark/methylation_calls/methylation_coverage/S1_trimmed_bismark_bt2.deduplicated.bismark.cov.gz"
write_pe_cov() { # $1 file: two CpGs, pooled methylation 3/4 = 75%
    { printf 'chr1\t500\t501\t50\t1\t1\n'; printf 'chr1\t600\t601\t100\t2\t0\n'; } | gzip > "$1"
}
write_se_cov() { # $1 file: one CpG, 1/4 = 25%
    printf 'chr1\t500\t501\t25\t1\t3\n' | gzip > "$1"
}

# --- Bismark paired-end route: explicit PE file, stale tables cleared, numeric row
SB="$TMPDIR_TEST/a4-pe-sb"
mkdir -p "$SB/bin" "$SB/results/methylation_summary/S1" "$SB/stubs"
cp -R bin/. "$SB/bin/"
mkdir -p "$(dirname "$SB/$PE_COV")"
write_pe_cov "$SB/$PE_COV"
printf 'stale\n' > "$SB/results/methylation_summary/S1/S1.bismark_oldpanel_generalstats_mqc.tsv"
printf 'stale\n' > "$SB/results/methylation_summary/S1/S1.bismark_controls_generalstats_mqc.tsv"
( cd "$SB" && bash "$TMPDIR_TEST/a4-pe.sh" ) > "$TMPDIR_TEST/a4-pe.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-pe.log" >&2; fail "methylation_summary PE Bismark shell failed"; }
[ ! -e "$SB/results/methylation_summary/S1/S1.bismark_oldpanel_generalstats_mqc.tsv" ] \
    || fail "methylation_summary kept a stale panel table"
[ ! -e "$SB/results/methylation_summary/S1/S1.bismark_controls_generalstats_mqc.tsv" ] \
    || fail "methylation_summary kept a stale controls table"
awk -F '\t' '$1 == "S1" && $2 == "75.00" && $3 == 2 && $4 == "2.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.bismark_generalstats_mqc.tsv" \
    || fail "methylation_summary PE numeric row wrong (expected 75.00% over 2 CpGs / mean depth 2.00)"
grep -q 'route=bismark call_files=1 controls=false' "$TMPDIR_TEST/a4-pe.log" \
    || fail "methylation_summary did not log its route/count"
# missing selected PE file fails closed
mv "$SB/$PE_COV" "$SB/$PE_COV.off"
if ( cd "$SB" && bash "$TMPDIR_TEST/a4-pe.sh" ) > "$TMPDIR_TEST/a4-pe-miss.log" 2>&1; then
    fail "methylation_summary accepted a missing PE coverage file"
fi
grep -q 'no paired-end Bismark coverage file' "$TMPDIR_TEST/a4-pe-miss.log" \
    || fail "methylation_summary PE missing-file error lacks detail"
# copy failure injection
mv "$SB/$PE_COV.off" "$SB/$PE_COV"
make_stub "$SB/stubs/cp" <<'STUB'
#!/usr/bin/env bash
case "$*" in *bismark.cov.gz*) echo "injected cp failure" >&2; exit 1 ;; esac
exec /bin/cp "$@"
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a4-pe.sh" ) \
    > "$TMPDIR_TEST/a4-pe-cp.log" 2>&1; then
    fail "methylation_summary masked a selected-input cp failure"
fi
grep -q 'could not copy paired-end Bismark coverage' "$TMPDIR_TEST/a4-pe-cp.log" \
    || fail "methylation_summary cp-failure error lacks detail"
rm -f "$SB/stubs/cp"
# non-empty calls but summary script writes no tables -> fail closed
SB2="$TMPDIR_TEST/a4-pe-notable"
mkdir -p "$SB2/bin" "$(dirname "$SB2/$PE_COV")"
cp -R bin/. "$SB2/bin/"
write_pe_cov "$SB2/$PE_COV"
make_stub "$SB2/bin/methylation_summary.sh" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
if ( cd "$SB2" && bash "$TMPDIR_TEST/a4-pe.sh" ) > "$TMPDIR_TEST/a4-pe-notable.log" 2>&1; then
    fail "methylation_summary accepted a summary script that wrote no tables for non-empty calls"
fi
grep -q 'wrote no sample methylation tables' "$TMPDIR_TEST/a4-pe-notable.log" \
    || fail "methylation_summary no-tables error lacks detail"

# --- Bismark single-end route: metadata selects the SE file even when a
# stale PE file is also present; missing SE fails closed
SB="$TMPDIR_TEST/a4-se-sb"
SE_COV_S3="results/bismark/methylation_calls/methylation_coverage/S3_trimmed_bismark_bt2.deduplicated.bismark.cov.gz"
mkdir -p "$SB/bin" "$(dirname "$SB/$SE_COV_S3")"
cp -R bin/. "$SB/bin/"
write_se_cov "$SB/$SE_COV_S3"
write_pe_cov "$SB/results/bismark/methylation_calls/methylation_coverage/S3_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
( cd "$SB" && bash "$TMPDIR_TEST/a4-se.sh" ) > "$TMPDIR_TEST/a4-se.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-se.log" >&2; fail "methylation_summary SE Bismark shell failed"; }
awk -F '\t' '$1 == "S3" && $2 == "25.00" && $3 == 1 && $4 == "4.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S3/S3.bismark_generalstats_mqc.tsv" \
    || fail "methylation_summary selected the stale PE file instead of the metadata SE file (expected 25.00%)"
grep -q 'route=bismark call_files=1' "$TMPDIR_TEST/a4-se.log" \
    || fail "methylation_summary SE did not log its route/count"
mv "$SB/$SE_COV_S3" "$SB/$SE_COV_S3.off"
if ( cd "$SB" && bash "$TMPDIR_TEST/a4-se.sh" ) > "$TMPDIR_TEST/a4-se-miss.log" 2>&1; then
    fail "methylation_summary accepted a missing SE coverage file (stale PE must not be used)"
fi
grep -q 'no single-end Bismark coverage file' "$TMPDIR_TEST/a4-se-miss.log" \
    || fail "methylation_summary SE missing-file error lacks detail"
# mutation: hard-wiring the PE input makes the SE run succeed with the wrong (PE) value
sed 's|call_in="{input\[1\]}"|call_in="{input[0]}"|' .phase3-audit-summary-se.oxoflow \
    > .phase3-audit-mut-summary-se.oxoflow
if cmp -s .phase3-audit-summary-se.oxoflow .phase3-audit-mut-summary-se.oxoflow; then
    fail "methylation_summary SE mutation did not change the workflow"
fi
expanded_instance methylation_summary methylation_summary_cohort_S3 \
    .phase3-audit-mut-summary-se.oxoflow "$TMPDIR_TEST/a4-se-mut.sh"
( cd "$SB" && bash "$TMPDIR_TEST/a4-se-mut.sh" ) > "$TMPDIR_TEST/a4-se-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-se-mut.log" >&2; fail "mutated SE shell failed"; }
awk -F '\t' '$1 == "S3" && $2 == "75.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S3/S3.bismark_generalstats_mqc.tsv" \
    || fail "mutation self-test: the mutated SE shell did not pick the PE file (test would not catch it)"

# --- rastair 0.8 route: explicit call file, numeric row, missing/copy failure
SB="$TMPDIR_TEST/a4-rastair-sb"
mkdir -p "$SB/bin" "$SB/results/rastair/call" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t500\t+\t1\t1\n' > "$SB/results/rastair/call/S1.rastair_call.txt"
( cd "$SB" && bash "$TMPDIR_TEST/a4-rastair.sh" ) > "$TMPDIR_TEST/a4-rastair.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-rastair.log" >&2; fail "methylation_summary rastair shell failed"; }
awk -F '\t' '$1 == "S1" && $2 == "50.00" && $3 == 1 && $4 == "2.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.rastair_generalstats_mqc.tsv" \
    || fail "methylation_summary rastair numeric row wrong"
grep -q 'route=rastair call_files=1' "$TMPDIR_TEST/a4-rastair.log" \
    || fail "methylation_summary rastair did not log its route/count"
rm -f "$SB/results/rastair/call/S1.rastair_call.txt"
if ( cd "$SB" && bash "$TMPDIR_TEST/a4-rastair.sh" ) > "$TMPDIR_TEST/a4-rastair-miss.log" 2>&1; then
    fail "methylation_summary accepted a missing rastair call file"
fi
grep -q 'no rastair 0.8 call file' "$TMPDIR_TEST/a4-rastair-miss.log" \
    || fail "methylation_summary rastair missing-file error lacks detail"
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t500\t+\t1\t1\n' > "$SB/results/rastair/call/S1.rastair_call.txt"
make_stub "$SB/stubs/cp" <<'STUB'
#!/usr/bin/env bash
case "$*" in *rastair_call.txt*) echo "injected cp failure" >&2; exit 1 ;; esac
exec /bin/cp "$@"
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a4-rastair.sh" ) \
    > "$TMPDIR_TEST/a4-rastair-cp.log" 2>&1; then
    fail "methylation_summary masked a rastair call cp failure"
fi

# --- MethylDackel route: all_contexts vs CpG-only (stale CHG/CHH ignored)
SB="$TMPDIR_TEST/a4-mdc-sb"
mkdir -p "$SB/bin" "$SB/results/methyldackel" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf 'chr1\t500\t501\t50\t1\t1\n' > "$SB/results/methyldackel/S1.markdup.sorted_CpG.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$SB/results/methyldackel/S1.markdup.sorted_CHG.bedGraph"
printf 'chr1\t500\t501\t100\t2\t0\n' > "$SB/results/methyldackel/S1.markdup.sorted_CHH.bedGraph"
( cd "$SB" && bash "$TMPDIR_TEST/a4-mdc.sh" ) > "$TMPDIR_TEST/a4-mdc.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-mdc.log" >&2; fail "methylation_summary MethyDackel all_contexts shell failed"; }
awk -F '\t' '$1 == "S1" && $2 == "50.00" && $3 == 1 && $4 == "2.00" && $5 == "0.00" && $6 == "100.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.methyldackel_generalstats_mqc.tsv" \
    || fail "methylation_summary MethyDackel all_contexts numeric row wrong"
grep -q 'route=methyldackel call_files=3' "$TMPDIR_TEST/a4-mdc.log" \
    || fail "methylation_summary MethyDackel all_contexts did not log 3 call files"
( cd "$SB" && bash "$TMPDIR_TEST/a4-mdc-cpg.sh" ) > "$TMPDIR_TEST/a4-mdc-cpg.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-mdc-cpg.log" >&2; fail "methylation_summary MethyDackel CpG-only shell failed"; }
if grep -q 'methyldackel_chg_meth' "$SB/results/methylation_summary/S1/S1.methyldackel_generalstats_mqc.tsv"; then
    fail "methylation_summary CpG-only route summarised stale CHG/CHH bedGraphs"
fi
awk -F '\t' '$1 == "S1" && $2 == "50.00" && $3 == 1 && $4 == "2.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.methyldackel_generalstats_mqc.tsv" \
    || fail "methylation_summary CpG-only numeric row wrong"
grep -q 'route=methyldackel call_files=1' "$TMPDIR_TEST/a4-mdc-cpg.log" \
    || fail "methylation_summary CpG-only did not log 1 call file"
rm -f "$SB/results/methyldackel/S1.markdup.sorted_CpG.bedGraph"
if ( cd "$SB" && bash "$TMPDIR_TEST/a4-mdc-cpg.sh" ) > "$TMPDIR_TEST/a4-mdc-miss.log" 2>&1; then
    fail "methylation_summary accepted a missing MethylDackel CpG bedGraph"
fi
grep -q 'no MethylDackel bedGraph' "$TMPDIR_TEST/a4-mdc-miss.log" \
    || fail "methylation_summary MethyDackel missing-file error lacks detail"

# --- spike-in controls: staged + numeric; missing control input fails closed
SB="$TMPDIR_TEST/a4-ctl-sb"
mkdir -p "$SB/bin" "$SB/results/controls/alignments" "$SB/results/controls/methylation_calls" \
    "$(dirname "$SB/$PE_COV")" "$SB/stubs"
cp -R bin/. "$SB/bin/"
{ printf 'chr2\t500\t501\t50\t1\t1\n'; printf 'chr2\t600\t601\t100\t2\t0\n'; } | gzip > "$SB/$PE_COV"
printf 'Bismark report for: controls.fa\nSequence pairs analysed in total:\t100\nNumber of paired-end alignments with a unique best hit:\t80\n' \
    > "$SB/results/controls/alignments/S1.controls_align_report.txt"
printf 'chrCtrl\t100\t+\t5\t5\tCG\tCGA\n' | gzip > \
    "$SB/results/controls/methylation_calls/S1.controls.CX_report.txt.gz"
( cd "$SB" && bash "$TMPDIR_TEST/a4-ctl.sh" ) > "$TMPDIR_TEST/a4-ctl.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-ctl.log" >&2; fail "methylation_summary controls shell failed"; }
awk -F '\t' '$1 == "S1" && $2 == "80.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.bismark_controls_generalstats_mqc.tsv" \
    || fail "methylation_summary controls numeric row wrong (expected 80.00 unique reads)"
awk -F '\t' '$1 == "S1" && $2 == "75.00" && $3 == 2 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.bismark_generalstats_mqc.tsv" \
    || fail "methylation_summary controls run lost the sample summary row"
grep -q 'route=bismark call_files=1 controls=true' "$TMPDIR_TEST/a4-ctl.log" \
    || fail "methylation_summary controls run did not log controls=true"
# Upstream 5.0.0 warns and continues without controls when a sample's control
# calls/report are missing (main.nf log.warn), rather than failing the rule.
mv "$SB/results/controls/methylation_calls/S1.controls.CX_report.txt.gz" "$SB/cx.off"
( cd "$SB" && bash "$TMPDIR_TEST/a4-ctl.sh" ) > "$TMPDIR_TEST/a4-ctl-miss.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-ctl-miss.log" >&2; fail "methylation_summary failed instead of warning on missing control CX report"; }
grep -q '^warning: No spike-in control calls for sample S1' "$TMPDIR_TEST/a4-ctl-miss.log" \
    || fail "methylation_summary missing-control warning lacks detail"
grep -q 'route=bismark call_files=1 controls=false' "$TMPDIR_TEST/a4-ctl-miss.log" \
    || fail "methylation_summary missing-control run did not continue without controls"
[ ! -e "$SB/results/methylation_summary/S1/S1.bismark_controls_generalstats_mqc.tsv" ] \
    || fail "methylation_summary left a stale controls table after control calls went missing"
awk -F '\t' '$1 == "S1" && $2 == "75.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.bismark_generalstats_mqc.tsv" \
    || fail "methylation_summary missing-control run lost the sample summary row"
mv "$SB/cx.off" "$SB/results/controls/methylation_calls/S1.controls.CX_report.txt.gz"
rm -f "$SB/results/controls/alignments/S1.controls_align_report.txt"
( cd "$SB" && bash "$TMPDIR_TEST/a4-ctl.sh" ) > "$TMPDIR_TEST/a4-ctl-miss2.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a4-ctl-miss2.log" >&2; fail "methylation_summary failed instead of warning on missing control alignment report"; }
grep -q '^warning: No spike-in control calls for sample S1' "$TMPDIR_TEST/a4-ctl-miss2.log" \
    || fail "methylation_summary missing-control-report warning lacks detail"
grep -q 'route=bismark call_files=1 controls=false' "$TMPDIR_TEST/a4-ctl-miss2.log" \
    || fail "methylation_summary missing-control-report run did not continue without controls"
printf 'Bismark report for: controls.fa\nSequence pairs analysed in total:\t100\nNumber of paired-end alignments with a unique best hit:\t80\n' \
    > "$SB/results/controls/alignments/S1.controls_align_report.txt"
make_stub "$SB/stubs/cp" <<'STUB'
#!/usr/bin/env bash
case "$*" in *controls*) echo "injected cp failure" >&2; exit 1 ;; esac
exec /bin/cp "$@"
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a4-ctl.sh" ) \
    > "$TMPDIR_TEST/a4-ctl-cp.log" 2>&1; then
    fail "methylation_summary masked a control cp failure"
fi

echo "==> audit 6: bismark empty-context placeholders are log-verified and gzip-checked"
# Direct helper tests: split mode, legitimate empties, missing-log failure,
# corrupt gzip, comprehensive mode, zero-call force-create.
A6_PREFIX="S1_1_val_1_bismark_bt2_pe.deduplicated"
a6_write_split() { # $1 src dir, $2 log, $3 mode: mix|missing|called_empty
    local src=$1 log=$2 mode=$3 ctx st base
    mkdir -p "$src"
    : > "$log"
    for ctx in CpG CHG CHH; do
        for st in OT OB CTOT CTOB; do
            base="${ctx}_${st}_${A6_PREFIX}.txt.gz"
            case "$mode" in
                mix)
                    if [ "$ctx" = CpG ] || { [ "$ctx" = CHG ] && { [ "$st" = OT ] || [ "$st" = OB ]; }; }; then
                        printf 'call %s %s\n' "$ctx" "$st" | gzip > "$src/$base"
                        printf '%s/%s contains data ->\tkept\n' "$src" "$base" >> "$log"
                    else
                        printf '%s/%s was empty ->\tdeleted\n' "$src" "$base" >> "$log"
                    fi ;;
                called_empty)
                    printf '' | gzip > "$src/$base"
                    printf '%s/%s created empty (no methylation calls) ->\tkept\n' "$src" "$base" >> "$log" ;;
                missing)
                    # all present except CHG_OT, which has no "was empty" log line
                    if [ "$ctx" = CHG ] && [ "$st" = OT ]; then continue; fi
                    printf 'call\n' | gzip > "$src/$base"
                    printf '%s/%s contains data ->\tkept\n' "$src" "$base" >> "$log" ;;
            esac
        done
    done
}
SB="$TMPDIR_TEST/a6-helper"
mkdir -p "$SB/bin"
cp -R bin/. "$SB/bin/"
a6_write_split "$SB/src-mix" "$SB/mix.log" mix
( cd "$SB/src-mix" && bash "$SB/bin/bismark_move_calls.sh" split "$A6_PREFIX" "$SB/dst-mix" "$SB/mix.log" ) \
    > "$TMPDIR_TEST/a6-helper-mix.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a6-helper-mix.log" >&2; fail "bismark_move_calls.sh failed on a mixed split set"; }
[ "$(find "$SB/dst-mix" -type f | wc -l | tr -d ' ')" = "12" ] \
    || fail "bismark_move_calls.sh did not publish all 12 split context files"
a6_nonempty=0; a6_empty=0
for f in "$SB/dst-mix"/*.txt.gz; do
    gzip -t "$f" || fail "bismark_move_calls.sh published an invalid gzip: $(basename "$f")"
    if [ "$(gzip -cd "$f" | wc -c | tr -d ' ')" -gt 0 ]; then a6_nonempty=$((a6_nonempty + 1)); else a6_empty=$((a6_empty + 1)); fi
done
[ "$a6_nonempty" = "6" ] && [ "$a6_empty" = "6" ] \
    || fail "bismark_move_calls.sh published $a6_nonempty data / $a6_empty empty files (expected 6 / 6)"
grep -q '6 call file(s) with data, 6 legitimately empty' "$TMPDIR_TEST/a6-helper-mix.log" \
    || fail "bismark_move_calls.sh did not log the mixed counts"
# Missing context without a log confession must fail and publish no placeholder
a6_write_split "$SB/src-missing" "$SB/missing.log" missing
if ( cd "$SB/src-missing" && bash "$SB/bin/bismark_move_calls.sh" split "$A6_PREFIX" "$SB/dst-missing" "$SB/missing.log" ) \
    > "$TMPDIR_TEST/a6-helper-missing.log" 2>&1; then
    fail "bismark_move_calls.sh wrote a placeholder for a missing context with no empty log line"
fi
grep -q 'CHG_OT_.*is missing and the extractor log does not report it as empty' "$TMPDIR_TEST/a6-helper-missing.log" \
    || fail "bismark_move_calls.sh missing-context error lacks detail"
[ ! -e "$SB/dst-missing/CHG_OT_${A6_PREFIX}.txt.gz" ] \
    || fail "bismark_move_calls.sh created a placeholder despite the missing log line"
# Corrupt gzip context must fail validation
mkdir -p "$SB/src-corrupt"; : > "$SB/corrupt.log"
for ctx in CpG CHG CHH; do for st in OT OB CTOT CTOB; do
    base="${ctx}_${st}_${A6_PREFIX}.txt.gz"
    if [ "$ctx" = CpG ] && [ "$st" = OT ]; then printf 'NOT GZIP\n' > "$SB/src-corrupt/$base"
    else printf 'ok\n' | gzip > "$SB/src-corrupt/$base"; fi
    printf '%s/%s contains data ->\tkept\n' "$SB/src-corrupt" "$base" >> "$SB/corrupt.log"
done; done
if ( cd "$SB/src-corrupt" && bash "$SB/bin/bismark_move_calls.sh" split "$A6_PREFIX" "$SB/dst-corrupt" "$SB/corrupt.log" ) \
    > "$TMPDIR_TEST/a6-helper-corrupt.log" 2>&1; then
    fail "bismark_move_calls.sh accepted a corrupt gzip context file"
fi
grep -q 'is not a valid gzip file' "$TMPDIR_TEST/a6-helper-corrupt.log" \
    || fail "bismark_move_calls.sh corrupt-gzip error lacks detail"
# Comprehensive mode: 3 merged context files
mkdir -p "$SB/src-comp"; : > "$SB/comp.log"
for ctx in CpG CHG CHH; do
    base="${ctx}_context_${A6_PREFIX}.txt.gz"
    if [ "$ctx" = CHH ]; then
        printf '%s/%s was empty ->\tdeleted\n' "$SB/src-comp" "$base" >> "$SB/comp.log"
    else
        printf 'data %s\n' "$ctx" | gzip > "$SB/src-comp/$base"
        printf '%s/%s contains data ->\tkept\n' "$SB/src-comp" "$base" >> "$SB/comp.log"
    fi
done
( cd "$SB/src-comp" && bash "$SB/bin/bismark_move_calls.sh" comprehensive "$A6_PREFIX" "$SB/dst-comp" "$SB/comp.log" ) \
    > "$TMPDIR_TEST/a6-helper-comp.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a6-helper-comp.log" >&2; fail "bismark_move_calls.sh comprehensive mode failed"; }
[ -f "$SB/dst-comp/CHH_context_${A6_PREFIX}.txt.gz" ] && gzip -t "$SB/dst-comp/CHH_context_${A6_PREFIX}.txt.gz" \
    || fail "bismark_move_calls.sh comprehensive placeholder is not valid gzip"
[ "$(gzip -cd "$SB/dst-comp/CHH_context_${A6_PREFIX}.txt.gz" | wc -c | tr -d ' ')" = "0" ] \
    || fail "bismark_move_calls.sh comprehensive placeholder is not empty"
grep -q '2 call file(s) with data, 1 legitimately empty' "$TMPDIR_TEST/a6-helper-comp.log" \
    || fail "bismark_move_calls.sh comprehensive counts wrong"
# Zero-call force-create: all 12 present, valid empty gzip, logged as created empty
a6_write_split "$SB/src-zero" "$SB/zero.log" called_empty
( cd "$SB/src-zero" && bash "$SB/bin/bismark_move_calls.sh" split "$A6_PREFIX" "$SB/dst-zero" "$SB/zero.log" ) \
    > "$TMPDIR_TEST/a6-helper-zero.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a6-helper-zero.log" >&2; fail "bismark_move_calls.sh zero-call set failed"; }
grep -q '0 call file(s) with data, 12 legitimately empty' "$TMPDIR_TEST/a6-helper-zero.log" \
    || fail "bismark_move_calls.sh zero-call counts wrong"
for f in "$SB/dst-zero"/*.txt.gz; do
    gzip -t "$f" && [ "$(gzip -cd "$f" | wc -c | tr -d ' ')" = "0" ] \
        || fail "bismark_move_calls.sh zero-call output is not a valid empty gzip: $(basename "$f")"
done
# Mutation: disabling the log verification lets the missing-context case pass
sed 's|if ! grep -Fq -- "$base was empty ->" "$log"; then|if false; then|' \
    "$SB/bin/bismark_move_calls.sh" > "$SB/bin/bismark_move_calls_mut.sh"
chmod +x "$SB/bin/bismark_move_calls_mut.sh"
if ! ( cd "$SB/src-missing" && bash "$SB/bin/bismark_move_calls_mut.sh" split "$A6_PREFIX" "$SB/dst-mut" "$SB/missing.log" ) \
    > "$TMPDIR_TEST/a6-helper-mut.log" 2>&1; then
    fail "mutation self-test: disabling the empty-log check still failed on a missing context"
fi
[ -f "$SB/dst-mut/CHG_OT_${A6_PREFIX}.txt.gz" ] \
    || fail "mutation self-test: the un-guarded helper did not write a placeholder"

# Rule-level extractor shells (PE split, PE comprehensive, SE)
expanded_instance bismark_methylationextractor bismark_methylationextractor_cohort_S1 \
    main.oxoflow "$TMPDIR_TEST/a6-rule.sh"
expanded_instance bismark_methylationextractor_comprehensive \
    bismark_methylationextractor_comprehensive_cohort_S1 .phase3-audit-comp.oxoflow \
    "$TMPDIR_TEST/a6-comp.sh"
expanded_instance bismark_methylationextractor_se bismark_methylationextractor_se_cohort_S3 \
    .phase3-audit-se.oxoflow "$TMPDIR_TEST/a6-se.sh"
a6_extractor_stub() { # $1 path, $2 prefix, $3 mode: split|comp|missing|corrupt|fail, $4 flag
    make_stub "$1" <<STUB
#!/usr/bin/env bash
printf 'extractor %s\n' "\$*" >> "\$STUB_LOG"
if [ "$3" = fail ]; then
    printf 'partial\n' > "$2.bedGraph.gz"
    exit 1
fi
prefix="$2"
: | gzip > "\$prefix.bedGraph.gz"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip > "\$prefix.bismark.cov.gz"
printf 'splitting report\n' > "\${prefix}_splitting_report.txt"
printf 'mbias\n' > "\$prefix.M-bias.txt"
abs="\$PWD"
if [ "$3" = comp ]; then
    for ctx in CpG CHG CHH; do
        base="\${ctx}_context_\${prefix}.txt.gz"
        if [ "\$ctx" = CHH ]; then
            printf '%s/%s was empty ->\tdeleted\n' "\$abs" "\$base"
        else
            printf 'data %s\n' "\$ctx" | gzip > "\$base"
            printf '%s/%s contains data ->\tkept\n' "\$abs" "\$base"
        fi
    done
else
    for ctx in CpG CHG CHH; do
        for st in OT OB CTOT CTOB; do
            base="\${ctx}_\${st}_\${prefix}.txt.gz"
            if [ "$3" = corrupt ] && [ "\$ctx" = CpG ] && [ "\$st" = OT ]; then
                printf 'NOT GZIP\n' > "\$base"
                printf '%s/%s contains data ->\tkept\n' "\$abs" "\$base"
            elif [ "$3" = missing ] && [ "\$ctx" = CHG ] && [ "\$st" = OT ]; then
                :
            elif [ "\$ctx" = CpG ]; then
                printf 'data %s %s\n' "\$ctx" "\$st" | gzip > "\$base"
                printf '%s/%s contains data ->\tkept\n' "\$abs" "\$base"
            else
                printf '%s/%s was empty ->\tdeleted\n' "\$abs" "\$base"
            fi
        done
    done
fi
STUB
}
SB="$TMPDIR_TEST/a6-rule-sb"
mkdir -p "$SB/bin" "$SB/results/bismark/deduplicated" "$SB/stubs"
cp -R bin/. "$SB/bin/"
: > "$SB/results/bismark/deduplicated/S1_1_val_1_bismark_bt2_pe.deduplicated.bam"
# Stale extractor residue in the shared cwd must be cleared before the run:
# CHG_CTOT is reported empty by the stub, so a stale data file here would
# masquerade as a non-empty context if the shell did not clear it.
printf 'stale data\n' | gzip > "$SB/CHG_CTOT_${A6_PREFIX}.txt.gz"
a6_extractor_stub "$SB/stubs/bismark_methylation_extractor" "$A6_PREFIX" split ""
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/a6-rule.sh" ) \
    > "$TMPDIR_TEST/a6-rule.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a6-rule.log" >&2; fail "bismark_methylationextractor shell failed"; }
CALLS="$SB/results/bismark/methylation_calls/methylation_calls"
[ -f "$CALLS/CpG_OT_${A6_PREFIX}.txt.gz" ] && [ -s "$CALLS/CpG_OT_${A6_PREFIX}.txt.gz" ] \
    || fail "extractor rule did not publish a non-empty CpG_OT context"
gzip -cd "$CALLS/CpG_OT_${A6_PREFIX}.txt.gz" | grep -q 'data CpG OT' \
    || fail "extractor rule lost the CpG_OT call data"
for f in CHG_OT CHG_OB CHG_CTOT CHG_CTOB CHH_OT CHH_OB CHH_CTOT CHH_CTOB; do
    p="$CALLS/${f}_${A6_PREFIX}.txt.gz"
    [ -f "$p" ] && gzip -t "$p" && [ "$(gzip -cd "$p" | wc -c | tr -d ' ')" = "0" ] \
        || fail "extractor rule placeholder for $f is not a valid empty gzip"
done
grep -q 'bismark_move_calls: 4 call file(s) with data, 8 legitimately empty' "$TMPDIR_TEST/a6-rule.log" \
    || fail "extractor rule did not log the verified counts"
grep -q '^extractor ' "$SB/calls.log" \
    || fail "extractor rule did not invoke bismark_methylation_extractor"
# Missing context with no log line fails the rule
a6_extractor_stub "$SB/stubs/bismark_methylation_extractor" "$A6_PREFIX" missing ""
rm -rf "$SB/results/bismark/methylation_calls"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/a6-rule.sh" ) \
    > "$TMPDIR_TEST/a6-rule-missing.log" 2>&1; then
    fail "extractor rule accepted a missing non-empty context"
fi
grep -q 'CHG_OT_.*is missing and the extractor log does not report it as empty' \
    "$TMPDIR_TEST/a6-rule-missing.log" || fail "extractor missing-context error lacks detail"
[ ! -e "$CALLS/CHG_OT_${A6_PREFIX}.txt.gz" ] \
    || fail "extractor rule wrote a placeholder for a missing unlogged context"
# Corrupt gzip context fails the rule
a6_extractor_stub "$SB/stubs/bismark_methylation_extractor" "$A6_PREFIX" corrupt ""
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/a6-rule.sh" ) \
    > "$TMPDIR_TEST/a6-rule-corrupt.log" 2>&1; then
    fail "extractor rule accepted a corrupt gzip context"
fi
grep -q 'is not a valid gzip file' "$TMPDIR_TEST/a6-rule-corrupt.log" \
    || fail "extractor corrupt-gzip error lacks detail"
# Extractor non-zero exit fails the rule before any publication
a6_extractor_stub "$SB/stubs/bismark_methylation_extractor" "$A6_PREFIX" fail ""
rm -rf "$SB/results/bismark/methylation_calls"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/a6-rule.sh" ) \
    > "$TMPDIR_TEST/a6-rule-fail.log" 2>&1; then
    fail "extractor rule masked a non-zero extractor exit"
fi
grep -q 'bismark_methylation_extractor failed for sample S1' "$TMPDIR_TEST/a6-rule-fail.log" \
    || fail "extractor failure error lacks detail"
[ ! -e "$CALLS/CpG_OT_${A6_PREFIX}.txt.gz" ] \
    || fail "extractor rule published outputs after an extractor failure"
# Comprehensive extractor rule: CHH_context placeholder verified via log
a6_extractor_stub "$SB/stubs/bismark_methylation_extractor" "$A6_PREFIX" comp ""
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/a6-comp.sh" ) \
    > "$TMPDIR_TEST/a6-comp.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a6-comp.log" >&2; fail "comprehensive extractor shell failed"; }
[ -f "$CALLS/CHH_context_${A6_PREFIX}.txt.gz" ] && gzip -t "$CALLS/CHH_context_${A6_PREFIX}.txt.gz" \
    || fail "comprehensive extractor placeholder is not valid gzip"
grep -q '2 call file(s) with data, 1 legitimately empty' "$TMPDIR_TEST/a6-comp.log" \
    || fail "comprehensive extractor counts wrong"
# Single-end extractor rule: SE prefix and --report/-s path
SE_PREFIX="S3_trimmed_bismark_bt2.deduplicated"
SB="$TMPDIR_TEST/a6-se-sb"
mkdir -p "$SB/bin" "$SB/results/bismark/deduplicated" "$SB/stubs"
cp -R bin/. "$SB/bin/"
: > "$SB/results/bismark/deduplicated/${SE_PREFIX}.bam"
a6_extractor_stub "$SB/stubs/bismark_methylation_extractor" "$SE_PREFIX" split ""
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/a6-se.sh" ) \
    > "$TMPDIR_TEST/a6-se.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a6-se.log" >&2; fail "single-end extractor shell failed"; }
CALLS="$SB/results/bismark/methylation_calls/methylation_calls"
[ -f "$SB/results/bismark/methylation_calls/bedGraph/${SE_PREFIX}.bedGraph.gz" ] \
    && [ -f "$SB/results/bismark/methylation_calls/methylation_coverage/${SE_PREFIX}.bismark.cov.gz" ] \
    || fail "single-end extractor rule did not publish the SE bedGraph/coverage"
[ -f "$CALLS/CHH_CTOB_${SE_PREFIX}.txt.gz" ] && gzip -t "$CALLS/CHH_CTOB_${SE_PREFIX}.txt.gz" \
    || fail "single-end extractor placeholder missing or invalid"
grep -q -- '-s' "$SB/calls.log" || fail "single-end extractor did not pass -s"
grep -q 'bismark_move_calls: 4 call file(s) with data, 8 legitimately empty' "$TMPDIR_TEST/a6-se.log" \
    || fail "single-end extractor counts wrong"

echo "==> audit 5: declared symlink outputs accepted by engine v0.36.1 (bounded probe)"
realpath_py() { python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1"; }
SB="$TMPDIR_TEST/a5-probe"
mkdir -p "$SB"
printf 'outside\n' > "$SB/outside.txt"
cat > "$SB/probe.oxoflow" <<'EOF'
[workflow]
name = "symlink-probe"
version = "0.1.0"
description = "Probe engine output validation for declared symlink outputs"
author = "audit"

[config]
out_dir = "results"

[[sample_groups]]
name = "cohort"
samples = ["S1"]

[[rules]]
name = "make_ref"
description = "Write a source file"
input = []
output = ["refs/orig.txt"]
when = "true"
shell = """
mkdir -p refs
printf 'hello\n' > refs/orig.txt
"""
[rules.resources]
threads = 1
memory = "1G"
time_limit = "1h"

[[rules]]
name = "link_out"
description = "Declare an absolute symlink to a workdir file"
input = ["refs/orig.txt"]
output = ["results/{sample}/link.txt"]
when = "true"
depends_on = ["make_ref"]
shell = """
mkdir -p results/{sample}
ln -sf "$PWD/refs/orig.txt" results/{sample}/link.txt
"""
[rules.resources]
threads = 1
memory = "1G"
time_limit = "1h"

[[rules]]
name = "ext_link_out"
description = "Declare an absolute symlink to a file outside the workdir"
input = ["refs/orig.txt"]
output = ["results/{sample}/ext.txt"]
when = "true"
depends_on = ["make_ref"]
shell = """
mkdir -p results/{sample}
ln -sf "@OUTSIDE@" results/{sample}/ext.txt
"""
[rules.resources]
threads = 1
memory = "1G"
time_limit = "1h"

[[rules]]
name = "dir_link_out"
description = "Declare a directory output containing a symlink"
input = ["refs/orig.txt"]
output = ["results/{sample}/dir/"]
when = "true"
depends_on = ["make_ref"]
shell = """
mkdir -p results/{sample}/dir
ln -sf "$PWD/refs/orig.txt" results/{sample}/dir/link.txt
"""
[rules.resources]
threads = 1
memory = "1G"
time_limit = "1h"

[[rules]]
name = "copy_out"
description = "Declare a regular copied output"
input = ["refs/orig.txt"]
output = ["results/{sample}/copy.txt"]
when = "true"
depends_on = ["make_ref"]
shell = """
mkdir -p results/{sample}
cp "$PWD/refs/orig.txt" results/{sample}/copy.txt
"""
[rules.resources]
threads = 1
memory = "1G"
time_limit = "1h"
EOF
sed "s|@OUTSIDE@|$SB/outside.txt|" "$SB/probe.oxoflow" > "$SB/probe.oxoflow.tmp"
mv "$SB/probe.oxoflow.tmp" "$SB/probe.oxoflow"
( cd "$SB" && "$OXO" run probe.oxoflow --samples first:1 --verify-outputs ) \
    > "$TMPDIR_TEST/a5-probe.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a5-probe.log" >&2; fail "engine v0.36.1 rejected declared symlink outputs (regression of audit finding 5)"; }
grep -q '5 output files verified' "$TMPDIR_TEST/a5-probe.log" \
    || fail "symlink probe did not verify all 5 declared outputs"
( cd "$SB" && "$OXO" run probe.oxoflow --samples first:1 --verify-outputs --rerun ) \
    > "$TMPDIR_TEST/a5-probe-rerun.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a5-probe-rerun.log" >&2; fail "engine --rerun rejected symlink outputs"; }

# samtools_faidx: uncompressed FASTA is declared as an absolute symlink;
# a gzipped FASTA is decompressed into a regular file (never a dangling link).
make_variant .phase3-audit-faidx.oxoflow aligner=bwameth
expanded_instance samtools_faidx samtools_faidx .phase3-audit-faidx.oxoflow \
    "$TMPDIR_TEST/a5-faidx.sh"
SB="$TMPDIR_TEST/a5-faidx-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/stubs"
cp test/fixtures/refs/genome.fa "$SB/test/fixtures/refs/genome.fa"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
last=""; for a in "$@"; do last=$a; done
printf 'chr1\t1000\t5\t60\t61\n' > "$last.fai"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/samtools.log" \
    bash "$TMPDIR_TEST/a5-faidx.sh" ) > "$TMPDIR_TEST/a5-faidx.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a5-faidx.log" >&2; fail "samtools_faidx shell failed on an uncompressed FASTA"; }
[ -L "$SB/refs/FastaRef/reference.fa" ] \
    || fail "samtools_faidx does not stage the uncompressed FASTA as a symlink"
[ "$(realpath_py "$SB/refs/FastaRef/reference.fa")" = "$(realpath_py "$SB/test/fixtures/refs/genome.fa")" ] \
    || fail "samtools_faidx symlink does not resolve to the configured FASTA"
[ -f "$SB/refs/FastaRef/reference.fa.fai" ] \
    || fail "samtools_faidx did not create the .fai"
grep -q '^samtools faidx refs/FastaRef/reference.fa' "$SB/samtools.log" \
    || fail "samtools_faidx did not index the staged reference"

make_variant .phase3-audit-faidx-gz.oxoflow aligner=bwameth fasta=test/fixtures/refs/genome.fa.gz
expanded_instance samtools_faidx samtools_faidx .phase3-audit-faidx-gz.oxoflow \
    "$TMPDIR_TEST/a5-faidx-gz.sh"
SB="$TMPDIR_TEST/a5-faidx-gz-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/stubs"
gzip -c test/fixtures/refs/genome.fa > "$SB/test/fixtures/refs/genome.fa.gz"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
last=""; for a in "$@"; do last=$a; done
printf 'chr1\t1000\t5\t60\t61\n' > "$last.fai"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/samtools.log" \
    bash "$TMPDIR_TEST/a5-faidx-gz.sh" ) > "$TMPDIR_TEST/a5-faidx-gz.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a5-faidx-gz.log" >&2; fail "samtools_faidx shell failed on a gzipped FASTA"; }
[ -f "$SB/refs/FastaRef/reference.fa" ] && [ ! -L "$SB/refs/FastaRef/reference.fa" ] \
    || fail "samtools_faidx did not decompress the gzipped FASTA to a regular file"
cmp -s "$SB/refs/FastaRef/reference.fa" test/fixtures/refs/genome.fa \
    || fail "samtools_faidx decompressed content differs from the fixture"
[ -f "$SB/refs/FastaRef/reference.fa.fai" ] \
    || fail "samtools_faidx did not index the decompressed FASTA"

# B4: corrupt / truncated / empty gzip references fail closed before samtools
# runs; no reference or .fai is published.
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
last=""; for a in "$@"; do last=$a; done
printf 'chr1\t1000\t5\t60\t61\n' > "$last.fai"
STUB
gzip -c test/fixtures/refs/genome.fa | head -c 300 > "$SB/test/fixtures/refs/genome.fa.gz"
rm -rf "$SB/refs/FastaRef"; rm -f "$SB/samtools.log"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/samtools.log" \
    bash "$TMPDIR_TEST/a5-faidx-gz.sh" ) > "$TMPDIR_TEST/a5-faidx-gz-trunc.log" 2>&1; then
    fail "samtools_faidx accepted a truncated gzip reference"
fi
grep -q 'could not decompress reference .*genome.fa.gz' "$TMPDIR_TEST/a5-faidx-gz-trunc.log" \
    || { cat "$TMPDIR_TEST/a5-faidx-gz-trunc.log" >&2; fail "samtools_faidx truncated-gzip error lacks detail"; }
[ ! -e "$SB/refs/FastaRef/reference.fa" ] && [ ! -e "$SB/refs/FastaRef/reference.fa.fai" ] \
    || fail "samtools_faidx published a reference/index from a truncated gzip"
[ ! -e "$SB/samtools.log" ] \
    || fail "samtools_faidx invoked samtools on a truncated gzip reference"

printf 'NOT A GZIP FILE\n' > "$SB/test/fixtures/refs/genome.fa.gz"
rm -rf "$SB/refs/FastaRef"; rm -f "$SB/samtools.log"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/samtools.log" \
    bash "$TMPDIR_TEST/a5-faidx-gz.sh" ) > "$TMPDIR_TEST/a5-faidx-gz-corrupt.log" 2>&1; then
    fail "samtools_faidx accepted a corrupt gzip reference"
fi
grep -q 'could not decompress reference .*genome.fa.gz' "$TMPDIR_TEST/a5-faidx-gz-corrupt.log" \
    || { cat "$TMPDIR_TEST/a5-faidx-gz-corrupt.log" >&2; fail "samtools_faidx corrupt-gzip error lacks detail"; }
[ ! -e "$SB/refs/FastaRef/reference.fa" ] && [ ! -e "$SB/refs/FastaRef/reference.fa.fai" ] \
    || fail "samtools_faidx published a reference/index from a corrupt gzip"
[ ! -e "$SB/samtools.log" ] \
    || fail "samtools_faidx invoked samtools on a corrupt gzip reference"

printf '' | gzip > "$SB/test/fixtures/refs/genome.fa.gz"
rm -rf "$SB/refs/FastaRef"; rm -f "$SB/samtools.log"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/samtools.log" \
    bash "$TMPDIR_TEST/a5-faidx-gz.sh" ) > "$TMPDIR_TEST/a5-faidx-gz-empty.log" 2>&1; then
    fail "samtools_faidx accepted an empty gzip reference"
fi
grep -q 'decompressed reference .* is empty' "$TMPDIR_TEST/a5-faidx-gz-empty.log" \
    || { cat "$TMPDIR_TEST/a5-faidx-gz-empty.log" >&2; fail "samtools_faidx empty-gzip error lacks detail"; }
[ ! -e "$SB/refs/FastaRef/reference.fa" ] && [ ! -e "$SB/refs/FastaRef/reference.fa.fai" ] \
    || fail "samtools_faidx published a reference/index from an empty gzip"
[ ! -e "$SB/samtools.log" ] \
    || fail "samtools_faidx invoked samtools on an empty gzip reference"

# samtools failure must fail the rule and remove the partial staged reference
gzip -c test/fixtures/refs/genome.fa > "$SB/test/fixtures/refs/genome.fa.gz"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
echo "injected samtools faidx failure" >&2
exit 1
STUB
rm -rf "$SB/refs/FastaRef"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/samtools.log" \
    bash "$TMPDIR_TEST/a5-faidx-gz.sh" ) > "$TMPDIR_TEST/a5-faidx-gz-samfail.log" 2>&1; then
    fail "samtools_faidx masked a samtools faidx failure"
fi
grep -q 'samtools faidx failed for .*genome.fa.gz' "$TMPDIR_TEST/a5-faidx-gz-samfail.log" \
    || fail "samtools_faidx samtools-failure error lacks detail"
[ ! -e "$SB/refs/FastaRef/reference.fa" ] && [ ! -e "$SB/refs/FastaRef/reference.fa.fai" ] \
    || fail "samtools_faidx kept partial outputs after a samtools failure"

# Mutation: restoring the old unguarded `gzip -cd > refs/...` lets a corrupt
# gzip pass (samtools succeeds on the empty/partial file); the test above
# catches that regression.
printf 'NOT A GZIP FILE\n' > "$SB/test/fixtures/refs/genome.fa.gz"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
last=""; for a in "$@"; do last=$a; done
printf 'chr1\t1000\t5\t60\t61\n' > "$last.fai"
STUB
python3 - .phase3-audit-faidx-gz.oxoflow .phase3-audit-mut-faidx.oxoflow <<'PY'
import re, sys
s = open(sys.argv[1]).read()
old = '''rm -rf refs/FastaRef
mkdir -p refs/FastaRef
if [[ {config.fasta} == *.gz ]]; then
    gzip -cd {config.fasta} > refs/FastaRef/reference.fa
else
    case "{config.fasta}" in
        /*) fasta_abs="{config.fasta}" ;;
        *)  fasta_abs="$PWD/{config.fasta}" ;;
    esac
    ln -sf "$fasta_abs" refs/FastaRef/reference.fa
fi
samtools \\\\
    faidx \\\\
    refs/FastaRef/reference.fa'''
pat = re.compile(r'(name = "samtools_faidx".*?shell = """\n).*?(\n""")', re.S)
s2, n = pat.subn(lambda m: m.group(1) + old + m.group(2), s, count=1)
assert n == 1
open(sys.argv[2], "w").write(s2)
PY
if cmp -s .phase3-audit-faidx-gz.oxoflow .phase3-audit-mut-faidx.oxoflow; then
    fail "samtools_faidx decompression mutation did not change the workflow"
fi
expanded_instance samtools_faidx samtools_faidx .phase3-audit-mut-faidx.oxoflow \
    "$TMPDIR_TEST/a5-faidx-mut.sh"
rm -rf "$SB/refs/FastaRef"
if ! ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/samtools.log" \
    bash "$TMPDIR_TEST/a5-faidx-mut.sh" ) > "$TMPDIR_TEST/a5-faidx-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/a5-faidx-mut.log" >&2
    fail "mutation self-test: the unguarded samtools_faidx unexpectedly rejected a corrupt gzip"
fi
[ -e "$SB/refs/FastaRef/reference.fa" ] && [ -e "$SB/refs/FastaRef/reference.fa.fai" ] \
    || fail "mutation self-test: the unguarded samtools_faidx did not publish the corrupt-gzip reference (test would not catch it)"

# Stage-skipdedup outputs resolve to the alignment BAMs
expanded_instance bismark_stage_skipdedup bismark_stage_skipdedup_cohort_S1 \
    .phase3-check-skipdedup.oxoflow "$TMPDIR_TEST/a5-stage.sh"
SB="$TMPDIR_TEST/a5-stage-sb"
mkdir -p "$SB/results/bismark/alignments" "$SB/results/bismark/deduplicated"
: > "$SB/results/bismark/alignments/S1_1_val_1_bismark_bt2_pe.bam"
( cd "$SB" && bash "$TMPDIR_TEST/a5-stage.sh" ) > "$TMPDIR_TEST/a5-stage.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a5-stage.log" >&2; fail "bismark_stage_skipdedup shell failed"; }
[ -L "$SB/results/bismark/deduplicated/S1_1_val_1_bismark_bt2_pe.deduplicated.bam" ] \
    || fail "bismark_stage_skipdedup output is not a symlink"
[ "$(realpath_py "$SB/results/bismark/deduplicated/S1_1_val_1_bismark_bt2_pe.deduplicated.bam")" = \
  "$(realpath_py "$SB/results/bismark/alignments/S1_1_val_1_bismark_bt2_pe.bam")" ] \
    || fail "bismark_stage_skipdedup symlink does not resolve to the alignment BAM"

expanded_instance bismark_stage_skipdedup_se bismark_stage_skipdedup_se_cohort_S3 \
    .phase3-check-se.oxoflow "$TMPDIR_TEST/a5-stage-se.sh"
SB="$TMPDIR_TEST/a5-stage-se-sb"
mkdir -p "$SB/results/bismark/alignments" "$SB/results/bismark/deduplicated"
: > "$SB/results/bismark/alignments/S3_trimmed_bismark_bt2.bam"
( cd "$SB" && bash "$TMPDIR_TEST/a5-stage-se.sh" ) > "$TMPDIR_TEST/a5-stage-se.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a5-stage-se.log" >&2; fail "bismark_stage_skipdedup_se shell failed"; }
[ -L "$SB/results/bismark/deduplicated/S3_trimmed_bismark_bt2.deduplicated.bam" ] \
    || fail "bismark_stage_skipdedup_se output is not a symlink"
[ "$(realpath_py "$SB/results/bismark/deduplicated/S3_trimmed_bismark_bt2.deduplicated.bam")" = \
  "$(realpath_py "$SB/results/bismark/alignments/S3_trimmed_bismark_bt2.bam")" ] \
    || fail "bismark_stage_skipdedup_se symlink does not resolve to the SE alignment BAM"

echo "==> audit 7: single-panel targeted methylation_summary is per-sample and fail-closed"
# B2: the single-panel targeted summary must stage only this sample's exact
# filtered file(s), never glob the shared directory (S1 100% + S2 0% must
# stay 100.00 for S1, not pool to 50.00; a missing S1 file must not be
# masked by S2's file).
make_variant .phase3-audit-target-summary-bismark.oxoflow run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed run_methylation_summary=true
expanded_instance methylation_summary methylation_summary_cohort_S1 \
    .phase3-audit-target-summary-bismark.oxoflow "$TMPDIR_TEST/a7-tsum-bis-s1.sh"
SB="$TMPDIR_TEST/a7-tsum-bis-sb"
COV_DIR="$SB/results/bismark/methylation_calls/methylation_coverage"
mkdir -p "$SB/bin" "$COV_DIR" "$SB/results/methylation_summary" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf 'chr1\t500\t501\t100\t2\t0\n' | gzip > \
    "$COV_DIR/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
printf 'chr1\t500\t501\t100\t2\t0\n' > \
    "$COV_DIR/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
printf 'chr1\t500\t501\t0\t0\t2\n' > \
    "$COV_DIR/S2_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-bis-s1.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-bis-s1.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tsum-bis-s1.log" >&2; fail "single-panel targeted Bismark summary shell failed"; }
awk -F '\t' '$1 == "S1" && $2 == "100.00" && $3 == 1 && $4 == "2.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.bismark_targets_generalstats_mqc.tsv" \
    || fail "single-panel targeted summary pooled S2 into S1 (expected 100.00%, not 50.00%)"
grep -q 'bismark_targets_cpg_meth' \
    "$SB/results/methylation_summary/S1/S1.bismark_targets_generalstats_mqc.tsv" \
    || fail "single-panel targeted summary did not use the target label"
# missing S1 panel file must fail even while S2's file exists
rm -f "$COV_DIR/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
if ( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-bis-s1.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-bis-miss.log" 2>&1; then
    fail "single-panel targeted summary accepted a missing S1 file while S2's was present"
fi
grep -q 'no targeted Bismark coverage file' "$TMPDIR_TEST/a7-tsum-bis-miss.log" \
    || { cat "$TMPDIR_TEST/a7-tsum-bis-miss.log" >&2; fail "missing-S1 targeted-summary error lacks detail"; }
[ ! -e "$SB/results/methylation_summary/S1/S1.bismark_targets_generalstats_mqc.tsv" ] \
    || fail "single-panel targeted summary kept a stale panel table after failing on missing S1"

# SE Bismark targeted file: filter_cov_targets publishes the fixed PE-style
# name even for a single-end sample, and the summary selects that exact path.
make_se_variant .phase3-audit-target-summary-se.oxoflow run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed run_methylation_summary=true
expanded_instance methylation_summary methylation_summary_cohort_S3 \
    .phase3-audit-target-summary-se.oxoflow "$TMPDIR_TEST/a7-tsum-bis-se.sh"
SB="$TMPDIR_TEST/a7-tsum-bis-se-sb"
COV_DIR="$SB/results/bismark/methylation_calls/methylation_coverage"
mkdir -p "$SB/bin" "$COV_DIR" "$SB/results/methylation_summary" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf 'chr1\t500\t501\t25\t1\t3\n' | gzip > \
    "$COV_DIR/S3_trimmed_bismark_bt2.deduplicated.bismark.cov.gz"
printf 'chr1\t500\t501\t25\t1\t3\n' > \
    "$COV_DIR/S3_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
printf 'chr1\t500\t501\t0\t0\t4\n' > \
    "$COV_DIR/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-bis-se.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-bis-se.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tsum-bis-se.log" >&2; fail "single-panel targeted SE summary shell failed"; }
awk -F '\t' '$1 == "S3" && $2 == "25.00" && $3 == 1 && $4 == "4.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S3/S3.bismark_targets_generalstats_mqc.tsv" \
    || fail "single-panel targeted SE summary did not use the fixed PE-style targeted file"

# Mutation: restoring the shared-directory glob makes S1 pool S2's 0% file
# to 50.00 and lets S2's file mask a missing S1 file; the tests above catch
# both failures.
python3 - .phase3-audit-target-summary-bismark.oxoflow .phase3-audit-mut-b2.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
new = '''    if [ "${OXO_CFG_ALIGNER}" = "bismark" ] || [ "${OXO_CFG_ALIGNER}" = "bismark_hisat" ]; then
        panel_src="${OXO_CFG_OUT_DIR}/bismark/methylation_calls/methylation_coverage/{sample}_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
        if [ ! -f "$panel_src" ]; then
            echo "error: methylation_summary: run_targeted_sequencing is enabled but sample {sample} has no targeted Bismark coverage file ($panel_src)" >&2
            exit 1
        fi
        cp "$panel_src" "$SCRATCH/panel_calls/" || { echo "error: methylation_summary: could not copy panel coverage $panel_src for sample {sample}" >&2; exit 1; }
        panel_files+=("panel_calls/$(basename "$panel_src")")
    elif [ "$taps_route" = true ]; then'''
old = '''    if [ "${OXO_CFG_ALIGNER}" = "bismark" ] || [ "${OXO_CFG_ALIGNER}" = "bismark_hisat" ]; then
        for f in ${OXO_CFG_OUT_DIR}/bismark/methylation_calls/methylation_coverage/*.targeted.cov; do
            if [ -f "$f" ]; then
                cp "$f" "$SCRATCH/panel_calls/" || { echo "error: methylation_summary: could not copy panel coverage $f" >&2; exit 1; }
                panel_files+=("panel_calls/$(basename "$f")")
            fi
        done
    elif [ "$taps_route" = true ]; then'''
assert s.count(new) == 1, s.count(new)
open(sys.argv[2], "w").write(s.replace(new, old, 1))
PY
if cmp -s .phase3-audit-target-summary-bismark.oxoflow .phase3-audit-mut-b2.oxoflow; then
    fail "targeted-summary glob mutation did not change the workflow"
fi
expanded_instance methylation_summary methylation_summary_cohort_S1 \
    .phase3-audit-mut-b2.oxoflow "$TMPDIR_TEST/a7-tsum-bis-mut.sh"
SB="$TMPDIR_TEST/a7-tsum-bis-sb"
COV_DIR="$SB/results/bismark/methylation_calls/methylation_coverage"
printf 'chr1\t500\t501\t100\t2\t0\n' > \
    "$COV_DIR/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-bis-mut.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-bis-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tsum-bis-mut.log" >&2; fail "mutated glob targeted-summary shell failed on S1+S2"; }
awk -F '\t' '$1 == "S1" && $2 == "50.00" && $3 == 2 && $4 == "2.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.bismark_targets_generalstats_mqc.tsv" \
    || fail "mutation self-test: the glob did not pool S1 and S2 to 50.00 (test would not catch contamination)"
rm -f "$COV_DIR/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
if ! ( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-bis-mut.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-bis-mut-miss.log" 2>&1; then
    cat "$TMPDIR_TEST/a7-tsum-bis-mut-miss.log" >&2
    fail "mutation self-test: the glob unexpectedly failed when only S2's file was present"
fi
awk -F '\t' '$1 == "S1" && $2 == "0.00" && $3 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.bismark_targets_generalstats_mqc.tsv" \
    || fail "mutation self-test: the glob did not use S2's file for a missing S1 (missing-S1 test would not catch it)"

# MethyDackel targeted route (all_contexts): exact per-sample CpG/CHG/CHH
# targeted bedGraphs; S2's CpG file is not pooled in; missing CHG fails.
make_variant .phase3-audit-target-summary-mdc.oxoflow aligner=bwameth all_contexts=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed \
    run_methylation_summary=true
expanded_instance methylation_summary methylation_summary_cohort_S1 \
    .phase3-audit-target-summary-mdc.oxoflow "$TMPDIR_TEST/a7-tsum-mdc.sh"
SB="$TMPDIR_TEST/a7-tsum-mdc-sb"
MDC="$SB/results/methyldackel"
mkdir -p "$SB/bin" "$MDC" "$SB/results/methylation_summary" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf 'chr1\t500\t501\t100\t2\t0\n' > "$MDC/S1.markdup.sorted_CpG.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$MDC/S1.markdup.sorted_CHG.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$MDC/S1.markdup.sorted_CHH.bedGraph"
printf 'chr1\t500\t501\t100\t2\t0\n' > "$MDC/S1.markdup.sorted_CpG.targeted.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$MDC/S1.markdup.sorted_CHG.targeted.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$MDC/S1.markdup.sorted_CHH.targeted.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$MDC/S2.markdup.sorted_CpG.targeted.bedGraph"
( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-mdc.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-mdc.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tsum-mdc.log" >&2; fail "targeted MethyDackel all_contexts summary shell failed"; }
awk -F '\t' '$1 == "S1" && $2 == "100.00" && $3 == 1 && $4 == "2.00" && $5 == "0.00" && $6 == "0.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.methyldackel_targets_generalstats_mqc.tsv" \
    || fail "targeted MethyDackel all_contexts summary pooled S2 or lost a context"
rm -f "$MDC/S1.markdup.sorted_CHG.targeted.bedGraph"
if ( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-mdc.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-mdc-chgmiss.log" 2>&1; then
    fail "targeted MethyDackel all_contexts summary accepted a missing CHG file"
fi
grep -q 'requires the targeted CHG bedGraph' "$TMPDIR_TEST/a7-tsum-mdc-chgmiss.log" \
    || { cat "$TMPDIR_TEST/a7-tsum-mdc-chgmiss.log" >&2; fail "missing targeted CHG error lacks detail"; }
[ ! -e "$SB/results/methylation_summary/S1/S1.methyldackel_targets_generalstats_mqc.tsv" ] \
    || fail "targeted MethyDackel summary kept a stale panel table after failing on missing CHG"

# MethyDackel targeted CpG-only: only the CpG targeted file is staged; a decoy
# S2 CpG file or stray targeted CHG/CHH files cannot enter the panel summary.
make_variant .phase3-audit-target-summary-mdc-cpg.oxoflow aligner=bwameth \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed \
    run_methylation_summary=true
expanded_instance methylation_summary methylation_summary_cohort_S1 \
    .phase3-audit-target-summary-mdc-cpg.oxoflow "$TMPDIR_TEST/a7-tsum-mdc-cpg.sh"
SB="$TMPDIR_TEST/a7-tsum-mdc-cpg-sb"
MDC="$SB/results/methyldackel"
mkdir -p "$SB/bin" "$MDC" "$SB/results/methylation_summary" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf 'chr1\t500\t501\t100\t2\t0\n' > "$MDC/S1.markdup.sorted_CpG.bedGraph"
printf 'chr1\t500\t501\t100\t2\t0\n' > "$MDC/S1.markdup.sorted_CpG.targeted.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$MDC/S2.markdup.sorted_CpG.targeted.bedGraph"
printf 'chr1\t500\t501\t0\t0\t2\n' > "$MDC/S1.markdup.sorted_CHG.targeted.bedGraph"
( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-mdc-cpg.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-mdc-cpg.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tsum-mdc-cpg.log" >&2; fail "targeted MethyDackel CpG-only summary shell failed"; }
PANEL="$SB/results/methylation_summary/S1/S1.methyldackel_targets_generalstats_mqc.tsv"
awk -F '\t' '$1 == "S1" && $2 == "100.00" && $3 == 1 && $4 == "2.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$PANEL" || fail "targeted MethyDackel CpG-only summary pooled S2 or counted contexts"
if grep -q 'chg_meth' "$PANEL"; then
    fail "targeted MethyDackel CpG-only summary picked up a stray CHG targeted file"
fi
rm -f "$MDC/S1.markdup.sorted_CpG.targeted.bedGraph"
if ( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-mdc-cpg.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-mdc-cpg-miss.log" 2>&1; then
    fail "targeted MethyDackel CpG-only summary accepted a missing CpG file"
fi
grep -q 'no targeted MethylDackel CpG bedGraph' "$TMPDIR_TEST/a7-tsum-mdc-cpg-miss.log" \
    || { cat "$TMPDIR_TEST/a7-tsum-mdc-cpg-miss.log" >&2; fail "missing targeted MethylDackel CpG error lacks detail"; }

# rastair 0.8 TAPS targeted route: exact S1.targeted.bed; S2 decoy ignored;
# missing S1 targeted call fails closed.
make_variant .phase3-audit-target-summary-rastair.oxoflow aligner=bwamem taps=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed \
    run_methylation_summary=true
expanded_instance methylation_summary methylation_summary_cohort_S1 \
    .phase3-audit-target-summary-rastair.oxoflow "$TMPDIR_TEST/a7-tsum-rastair.sh"
SB="$TMPDIR_TEST/a7-tsum-rastair-sb"
mkdir -p "$SB/bin" "$SB/results/rastair/call" "$SB/results/methylation_summary" "$SB/stubs"
cp -R bin/. "$SB/bin/"
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t500\t+\t1\t1\n' \
    > "$SB/results/rastair/call/S1.rastair_call.txt"
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t500\t+\t1\t1\n' \
    > "$SB/results/rastair/call/S1.targeted.bed"
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t500\t+\t2\t0\n' \
    > "$SB/results/rastair/call/S2.targeted.bed"
( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-rastair.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-rastair.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tsum-rastair.log" >&2; fail "targeted rastair summary shell failed"; }
awk -F '\t' '$1 == "S1" && $2 == "50.00" && $3 == 1 && $4 == "2.00" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/methylation_summary/S1/S1.rastair_targets_generalstats_mqc.tsv" \
    || fail "targeted rastair summary pooled S2 or lost the numeric value"
rm -f "$SB/results/rastair/call/S1.targeted.bed"
if ( cd "$SB" && bash "$TMPDIR_TEST/a7-tsum-rastair.sh" ) \
    > "$TMPDIR_TEST/a7-tsum-rastair-miss.log" 2>&1; then
    fail "targeted rastair summary accepted a missing S1 targeted call while S2's existed"
fi
grep -q 'no targeted rastair call file' "$TMPDIR_TEST/a7-tsum-rastair-miss.log" \
    || { cat "$TMPDIR_TEST/a7-tsum-rastair-miss.log" >&2; fail "missing targeted rastair error lacks detail"; }
[ ! -e "$SB/results/methylation_summary/S1/S1.rastair_targets_generalstats_mqc.tsv" ] \
    || fail "targeted rastair summary kept a stale panel table after failing"

echo "==> audit sweep: fail-closed pipelines, masked-exit fixes, scratch isolation"
# bwameth_index: tool failure is not masked by the trailing rm; index files checked
make_variant .phase3-audit-bwameth.oxoflow aligner=bwameth
expanded_instance bwameth_index bwameth_index .phase3-audit-bwameth.oxoflow \
    "$TMPDIR_TEST/a7-bwidx.sh"
SB="$TMPDIR_TEST/a7-bwidx-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/stubs"
cp test/fixtures/refs/genome.fa "$SB/test/fixtures/refs/genome.fa"
make_stub "$SB/stubs/bwameth.py" <<'STUB'
#!/usr/bin/env bash
printf 'bwameth.py %s\n' "$*" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
last=""; for a in "$@"; do last=$a; done
for ext in amb ann bwt pac sa; do printf 'x\n' > "$last.$ext"; done
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a7-bwidx.sh" ) > "$TMPDIR_TEST/a7-bwidx-fail.log" 2>&1; then
    fail "bwameth_index masked a bwameth.py index failure"
fi
grep -q 'bwameth.py index failed' "$TMPDIR_TEST/a7-bwidx-fail.log" \
    || fail "bwameth_index failure error lacks detail"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a7-bwidx.sh" ) > "$TMPDIR_TEST/a7-bwidx.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bwidx.log" >&2; fail "bwameth_index success shell failed"; }
[ -s "$SB/refs/BwamethIndex/genome.fa.amb" ] && [ -s "$SB/refs/BwamethIndex/genome.fa.ann" ] \
    && [ -s "$SB/refs/BwamethIndex/genome.fa.bwt" ] \
    || fail "bwameth_index did not publish the index files"
[ ! -e "$SB/refs/BwamethIndex/genome.fa" ] \
    || fail "bwameth_index kept the uncompressed FASTA symlink in the index dir"
# gzipped FASTA: decompressed reference.fa is retained for alignment
make_variant .phase3-audit-bwameth-gz.oxoflow aligner=bwameth fasta=test/fixtures/refs/genome.fa.gz
expanded_instance bwameth_index bwameth_index .phase3-audit-bwameth-gz.oxoflow \
    "$TMPDIR_TEST/a7-bwidx-gz.sh"
SB="$TMPDIR_TEST/a7-bwidx-gz-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/stubs"
gzip -c test/fixtures/refs/genome.fa > "$SB/test/fixtures/refs/genome.fa.gz"
make_stub "$SB/stubs/bwameth.py" <<'STUB'
#!/usr/bin/env bash
last=""; for a in "$@"; do last=$a; done
for ext in amb ann bwt pac sa; do printf 'x\n' > "$last.$ext"; done
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a7-bwidx-gz.sh" ) \
    > "$TMPDIR_TEST/a7-bwidx-gz.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bwidx-gz.log" >&2; fail "bwameth_index gz shell failed"; }
[ -f "$SB/refs/BwamethIndex/reference.fa" ] && cmp -s "$SB/refs/BwamethIndex/reference.fa" test/fixtures/refs/genome.fa \
    || fail "bwameth_index gz did not retain the decompressed reference FASTA"
[ -s "$SB/refs/BwamethIndex/reference.fa.amb" ] && [ -s "$SB/refs/BwamethIndex/reference.fa.bwt" ] \
    || fail "bwameth_index gz did not publish the index files"

# bwameth_align: gz FASTA must align against the decompressed index FASTA
expanded_instance bwameth_align bwameth_align_cohort_S1 .phase3-audit-bwameth-gz.oxoflow \
    "$TMPDIR_TEST/a7-bwalign-gz.sh"
SB="$TMPDIR_TEST/a7-bwalign-gz-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/refs/BwamethIndex" "$SB/results/trimgalore" \
    "$SB/results/bwameth/alignments" "$SB/stubs"
gzip -c test/fixtures/refs/genome.fa > "$SB/test/fixtures/refs/genome.fa.gz"
printf '>chr1\nACGTACGT\n' > "$SB/refs/BwamethIndex/reference.fa"
for ext in amb ann bwt pac sa; do : > "$SB/refs/BwamethIndex/reference.fa.$ext"; done
: > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
: > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
make_stub "$SB/stubs/bwameth.py" <<'STUB'
#!/usr/bin/env bash
printf 'bwameth.py %s\n' "$*" >> "$STUB_LOG"
ref=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--reference" ] && ref=${args[$((i + 1))]}; done
printf 'REF=%s\n' "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$ref")" >> "$STUB_LOG"
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n'
STUB
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
cat > /dev/null
[ -n "$out" ] && printf 'BAM\001' > "$out"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a7-bwalign-gz.sh" ) > "$TMPDIR_TEST/a7-bwalign-gz.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bwalign-gz.log" >&2; fail "bwameth_align gz shell failed"; }
grep -qF "REF=$(realpath_py "$SB/refs/BwamethIndex/reference.fa")" "$SB/calls.log" \
    || fail "bwameth_align gz used the gzipped FASTA instead of the decompressed index reference"
[ -f "$SB/results/bwameth/alignments/S1.bam" ] \
    || fail "bwameth_align gz did not publish the BAM"
# mutation: always linking the configured FASTA makes the gz run point at the .gz file
sed 's|if \[\[ "${OXO_CFG_FASTA}" != \*.gz \]\]; then|if true; then|' .phase3-audit-bwameth-gz.oxoflow \
    > .phase3-audit-mut-bwalign-gz.oxoflow
expanded_instance bwameth_align bwameth_align_cohort_S1 .phase3-audit-mut-bwalign-gz.oxoflow \
    "$TMPDIR_TEST/a7-bwalign-gz-mut.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls-mut.log" \
    bash "$TMPDIR_TEST/a7-bwalign-gz-mut.sh" ) > "$TMPDIR_TEST/a7-bwalign-gz-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bwalign-gz-mut.log" >&2; fail "mutated bwameth_align gz shell failed"; }
grep -qF "REF=$(realpath_py "$SB/test/fixtures/refs/genome.fa.gz")" "$SB/calls-mut.log" \
    || fail "mutation self-test: the mutated bwameth_align did not use the gz FASTA (test would not catch it)"
# uncompressed path: missing FASTA in index dir is linked from config.fasta
expanded_instance bwameth_align bwameth_align_cohort_S1 .phase3-audit-bwameth.oxoflow \
    "$TMPDIR_TEST/a7-bwalign.sh"
SB="$TMPDIR_TEST/a7-bwalign-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/refs/BwamethIndex" "$SB/results/trimgalore" \
    "$SB/results/bwameth/alignments" "$SB/stubs"
cp test/fixtures/refs/genome.fa "$SB/test/fixtures/refs/genome.fa"
for ext in amb ann bwt pac sa; do : > "$SB/refs/BwamethIndex/genome.fa.$ext"; done
: > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
: > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
make_stub "$SB/stubs/bwameth.py" <<'STUB'
#!/usr/bin/env bash
ref=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--reference" ] && ref=${args[$((i + 1))]}; done
printf 'REF=%s\n' "$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$ref")" >> "$STUB_LOG"
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n'
STUB
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
cat > /dev/null
[ -n "$out" ] && printf 'BAM\001' > "$out"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a7-bwalign.sh" ) > "$TMPDIR_TEST/a7-bwalign.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bwalign.log" >&2; fail "bwameth_align uncompressed shell failed"; }
grep -qF "REF=$(realpath_py "$SB/test/fixtures/refs/genome.fa")" "$SB/calls.log" \
    || fail "bwameth_align uncompressed did not link the configured FASTA"
# failure injection: aligner failure must fail the pipeline and leave no BAM
make_stub "$SB/stubs/bwameth.py" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
rm -f "$SB/results/bwameth/alignments/S1.bam"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls-fail.log" \
    bash "$TMPDIR_TEST/a7-bwalign.sh" ) > "$TMPDIR_TEST/a7-bwalign-fail.log" 2>&1; then
    fail "bwameth_align masked a bwameth.py/samtools pipeline failure"
fi
grep -q 'bwameth.py or samtools view failed' "$TMPDIR_TEST/a7-bwalign-fail.log" \
    || fail "bwameth_align pipeline failure error lacks detail"
[ ! -e "$SB/results/bwameth/alignments/S1.bam" ] \
    || fail "bwameth_align published a BAM after a pipeline failure"

# bwa_mem: pipeline failure (bwa fails, samtools sort writes a file) must fail
make_variant .phase3-audit-bwamem.oxoflow aligner=bwamem
expanded_instance bwa_mem bwa_mem_cohort_S1 .phase3-audit-bwamem.oxoflow \
    "$TMPDIR_TEST/a7-bwamem.sh"
SB="$TMPDIR_TEST/a7-bwamem-sb"
mkdir -p "$SB/refs/BwaMemIndex" "$SB/results/trimgalore" "$SB/results/bwamem/alignments" "$SB/stubs"
: > "$SB/refs/BwaMemIndex/genome.fa.amb"
: > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
: > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
make_stub "$SB/stubs/bwa" <<'STUB'
#!/usr/bin/env bash
printf 'bwa %s\n' "$*" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n'
STUB
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "$STUB_LOG"
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
cat > /dev/null
[ -n "$out" ] && printf 'BAM\001' > "$out"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a7-bwamem.sh" ) > "$TMPDIR_TEST/a7-bwamem.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bwamem.log" >&2; fail "bwa_mem success shell failed"; }
[ -f "$SB/results/bwamem/alignments/S1.bam" ] \
    || fail "bwa_mem did not publish the BAM"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls-fail.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a7-bwamem.sh" ) > "$TMPDIR_TEST/a7-bwamem-fail.log" 2>&1; then
    fail "bwa_mem masked a bwa mem pipeline failure"
fi
grep -q 'bwa mem or samtools' "$TMPDIR_TEST/a7-bwamem-fail.log" \
    || fail "bwa_mem pipeline failure error lacks detail"
# UMI branch: samtools view (input order), not sort
make_variant .phase3-audit-bwamem-umi.oxoflow aligner=bwamem with_umi=true umi_read_structure='8M+T 8M+T'
expanded_instance bwa_mem bwa_mem_cohort_S1 .phase3-audit-bwamem-umi.oxoflow \
    "$TMPDIR_TEST/a7-bwamem-umi.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls-umi.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a7-bwamem-umi.sh" ) > "$TMPDIR_TEST/a7-bwamem-umi.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bwamem-umi.log" >&2; fail "bwa_mem UMI shell failed"; }
grep -q '^samtools view ' "$SB/calls-umi.log" && ! grep -q '^samtools sort ' "$SB/calls-umi.log" \
    || fail "bwa_mem UMI route did not use samtools view (input-order BAM) exclusively"

# samtools_flagstat: a failed tool must not publish an empty file
expanded_instance samtools_flagstat samtools_flagstat_cohort_S1 .phase3-audit-bwameth.oxoflow \
    "$TMPDIR_TEST/a7-flagstat.sh"
SB="$TMPDIR_TEST/a7-flagstat-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/bwameth/alignments/samtools_stats" "$SB/stubs"
: > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "flagstat failed" >&2; exit 1; fi
printf '100 + 0 in total (QC-passed reads + QC-failed reads)\n'
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a7-flagstat.sh" ) > "$TMPDIR_TEST/a7-flagstat-fail.log" 2>&1; then
    fail "samtools_flagstat masked a samtools failure and published an empty file"
fi
[ ! -e "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat" ] \
    || fail "samtools_flagstat published a file after a failed samtools run"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a7-flagstat.sh" ) > "$TMPDIR_TEST/a7-flagstat.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-flagstat.log" >&2; fail "samtools_flagstat success shell failed"; }
grep -q '^100 + 0 in total' "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat" \
    || fail "samtools_flagstat did not publish the numeric output"

# B1: samtools_idxstats_bwamem3 (bwa-mem3 branch) must fail closed like the
# other five samtools family rules; failed or empty runs publish nothing.
make_variant .phase3-audit-bwamem3.oxoflow aligner=bwamem3
expanded_instance samtools_idxstats_bwamem3 samtools_idxstats_bwamem3_cohort_S1 \
    .phase3-audit-bwamem3.oxoflow "$TMPDIR_TEST/a7-idxstats-b3.sh"
SB="$TMPDIR_TEST/a7-idxstats-b3-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" \
    "$SB/results/bwamem3/alignments/samtools_stats" "$SB/stubs"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'stale cwd\n' > "$SB/S1.idxstats"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
if [ "${STUB_FAIL:-0}" = 1 ]; then
    # Partial stdout from a failing tool: the shell must discard it.
    printf 'chr1\t1000\t10\t1\n'
    echo "injected samtools failure" >&2
    exit 1
fi
printf 'chr1\t1000\t10\t1\n*\t0\t0\t1\n'
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a7-idxstats-b3.sh" ) > "$TMPDIR_TEST/a7-idxstats-b3-fail.log" 2>&1; then
    fail "samtools_idxstats_bwamem3 masked a samtools failure and published a partial file"
fi
grep -q 'samtools idxstats failed for sample S1' "$TMPDIR_TEST/a7-idxstats-b3-fail.log" \
    || { cat "$TMPDIR_TEST/a7-idxstats-b3-fail.log" >&2; fail "samtools_idxstats_bwamem3 failure error lacks detail"; }
[ ! -e "$SB/results/bwamem3/alignments/samtools_stats/S1.idxstats" ] \
    || fail "samtools_idxstats_bwamem3 published a file after a failed samtools run"
[ ! -e "$SB/S1.idxstats" ] \
    || fail "samtools_idxstats_bwamem3 left its partial cwd output behind"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a7-idxstats-b3.sh" ) \
    > "$TMPDIR_TEST/a7-idxstats-b3-empty.log" 2>&1; then
    fail "samtools_idxstats_bwamem3 accepted an empty idxstats output"
fi
grep -q 'samtools idxstats wrote no output for sample S1' "$TMPDIR_TEST/a7-idxstats-b3-empty.log" \
    || { cat "$TMPDIR_TEST/a7-idxstats-b3-empty.log" >&2; fail "samtools_idxstats_bwamem3 empty-output error lacks detail"; }
[ ! -e "$SB/results/bwamem3/alignments/samtools_stats/S1.idxstats" ] \
    || fail "samtools_idxstats_bwamem3 published an empty idxstats file"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'chr1\t1000\t10\t1\n*\t0\t0\t1\n'
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a7-idxstats-b3.sh" ) \
    > "$TMPDIR_TEST/a7-idxstats-b3.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-idxstats-b3.log" >&2; fail "samtools_idxstats_bwamem3 success shell failed"; }
awk -F '\t' '$1 == "chr1" && $2 == 1000 && $3 == 10 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwamem3/alignments/samtools_stats/S1.idxstats" \
    || fail "samtools_idxstats_bwamem3 did not publish the numeric idxstats row"
awk -F '\t' '$1 == "*" && $2 == 0 && $3 == 0 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwamem3/alignments/samtools_stats/S1.idxstats" \
    || fail "samtools_idxstats_bwamem3 dropped the unplaced row"

# Mutation: reverting samtools_idxstats_bwamem3 to the old bare command lets
# a failing samtools publish its partial stdout; the test above catches it.
python3 - .phase3-audit-bwamem3.oxoflow .phase3-audit-mut-b1.oxoflow <<'PY'
import re, sys
s = open(sys.argv[1]).read()
old = '''bam="{input[0]}"
[ ! -f "$bam" ] && bam="{input[1]}"
samtools \\\\
    idxstats \\\\
    --threads $(({threads} - 1)) \\\\
    "$bam" \\\\
    > {sample}.idxstats
mv {sample}.idxstats {output[0]}'''
pat = re.compile(r'(name = "samtools_idxstats_bwamem3".*?shell = """\n).*?(\n""")', re.S)
s2, n = pat.subn(lambda m: m.group(1) + old + m.group(2), s, count=1)
assert n == 1
open(sys.argv[2], "w").write(s2)
PY
if cmp -s .phase3-audit-bwamem3.oxoflow .phase3-audit-mut-b1.oxoflow; then
    fail "samtools_idxstats_bwamem3 mutation did not change the workflow"
fi
expanded_instance samtools_idxstats_bwamem3 samtools_idxstats_bwamem3_cohort_S1 \
    .phase3-audit-mut-b1.oxoflow "$TMPDIR_TEST/a7-idxstats-b3-mut.sh"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'partial\trow\n'
echo "injected samtools failure" >&2
exit 1
STUB
rm -f "$SB/results/bwamem3/alignments/samtools_stats/S1.idxstats" "$SB/S1.idxstats"
if ! ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a7-idxstats-b3-mut.sh" ) \
    > "$TMPDIR_TEST/a7-idxstats-b3-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/a7-idxstats-b3-mut.log" >&2
    fail "mutation self-test: the bare samtools_idxstats_bwamem3 unexpectedly failed"
fi
grep -q '^partial	row$' "$SB/results/bwamem3/alignments/samtools_stats/S1.idxstats" \
    || fail "mutation self-test: the bare idxstats command did not publish partial output (test would not catch it)"

# dupblaster: a failed tool writing partial files must fail (trailing rm no
# longer masks the status)
make_variant .phase3-audit-bwamem3.oxoflow aligner=bwamem3
expanded_instance dupblaster dupblaster_cohort_S1 .phase3-audit-bwamem3.oxoflow \
    "$TMPDIR_TEST/a7-dupblaster.sh"
SB="$TMPDIR_TEST/a7-dupblaster-sb"
mkdir -p "$SB/results/bwamem3/alignments" "$SB/results/bwamem3/deduplicated/dupblaster" \
    "$SB/results/bwamem3/deduplicated/dupblaster_metrics" "$SB/stubs"
: > "$SB/results/bwamem3/alignments/S1.unsorted.bam"
make_stub "$SB/stubs/dupblaster" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
printf 'BAM\001' > S1.markdup.bam
printf 'metrics\n' > S1.markdup.duplicate-metrics.tsv
printf 'sampled\n' > S1.markdup.duplication-sampled.tsv
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a7-dupblaster.sh" ) > "$TMPDIR_TEST/a7-dupblaster-fail.log" 2>&1; then
    fail "dupblaster masked a non-zero dupblaster exit via its trailing rm"
fi
grep -q 'dupblaster failed' "$TMPDIR_TEST/a7-dupblaster-fail.log" \
    || fail "dupblaster failure error lacks detail"
[ ! -e "$SB/results/bwamem3/deduplicated/dupblaster/S1.markdup.bam" ] \
    || fail "dupblaster published a BAM after a failed tool run"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a7-dupblaster.sh" ) > "$TMPDIR_TEST/a7-dupblaster.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-dupblaster.log" >&2; fail "dupblaster success shell failed"; }
[ -f "$SB/results/bwamem3/deduplicated/dupblaster/S1.markdup.bam" ] \
    && [ -f "$SB/results/bwamem3/deduplicated/dupblaster_metrics/S1.markdup.duplicate-metrics.tsv" ] \
    || fail "dupblaster did not publish its outputs on success"

# riker: stale optional hybcap files cleared; mv failure not masked
make_variant .phase3-audit-riker.oxoflow run_riker=true
expanded_instance riker_multi riker_multi_cohort_S1 .phase3-reg-riker.oxoflow \
    "$TMPDIR_TEST/a7-riker.sh"
SB="$TMPDIR_TEST/a7-riker-sb"
mkdir -p "$SB/refs/FastaRef" "$SB/results/bismark/deduplicated" "$SB/results/riker" \
    "$SB/results/bismark/alignments" "$SB/stubs"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
make_stub "$SB/stubs/riker" <<'STUB'
#!/usr/bin/env bash
printf 'riker %s\n' "$*" >> "$STUB_LOG"
for out in alignment-metrics base-distribution-by-cycle mean-quality-by-cycle \
           quality-score-distribution gcbias-detail gcbias-summary \
           isize-histogram isize-metrics wgs-metrics wgs-coverage; do
    printf 'x\n' > "S1.$out.txt"
done
printf 'x\n' > S1.hybcap-metrics.txt
# no per-target table (BED3 targets)
STUB
printf 'stale\n' > "$SB/results/riker/S1.hybcap-per-target.txt"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a7-riker.sh" ) > "$TMPDIR_TEST/a7-riker.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-riker.log" >&2; fail "riker_multi shell failed"; }
[ ! -e "$SB/results/riker/S1.hybcap-per-target.txt" ] \
    || fail "riker_multi kept a stale hybcap per-target table"
[ -f "$SB/results/riker/S1.hybcap-metrics.txt" ] \
    || fail "riker_multi did not publish hybcap metrics"
grep -q -- '--hybcap::targets' "$SB/calls.log" || fail "riker did not receive the target BED"
make_stub "$SB/stubs/mv" <<'STUB'
#!/usr/bin/env bash
case "$*" in *hybcap-metrics*) echo "injected mv failure" >&2; exit 1 ;; esac
exec /bin/mv "$@"
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a7-riker.sh" ) > "$TMPDIR_TEST/a7-riker-mv.log" 2>&1; then
    fail "riker_multi masked a hybcap mv failure"
fi
rm -f "$SB/stubs/mv"
# non-targeted riker clears stale hybcap files too
expanded_instance riker_multi riker_multi_cohort_S1 .phase3-audit-riker.oxoflow \
    "$TMPDIR_TEST/a7-riker-plain.sh"
printf 'stale\n' > "$SB/results/riker/S1.hybcap-metrics.txt"
printf 'stale\n' > "$SB/results/riker/S1.hybcap-per-target.txt"
make_stub "$SB/stubs/riker" <<'STUB'
#!/usr/bin/env bash
for out in alignment-metrics base-distribution-by-cycle mean-quality-by-cycle \
           quality-score-distribution gcbias-detail gcbias-summary \
           isize-histogram isize-metrics wgs-metrics wgs-coverage; do
    printf 'x\n' > "S1.$out.txt"
done
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a7-riker-plain.sh" ) \
    > "$TMPDIR_TEST/a7-riker-plain.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-riker-plain.log" >&2; fail "non-targeted riker_multi shell failed"; }
[ ! -e "$SB/results/riker/S1.hybcap-metrics.txt" ] && [ ! -e "$SB/results/riker/S1.hybcap-per-target.txt" ] \
    || fail "non-targeted riker_multi kept stale optional hybcap files"

# bedtools_intersect: pipeline failure fails closed (per-sample scratch)
expanded_instance bedtools_intersect bedtools_intersect_cohort_S1 \
    .phase3-audit-target-bismark.oxoflow "$TMPDIR_TEST/a7-bedtools.sh"
SB="$TMPDIR_TEST/a7-bedtools-sb"
mkdir -p "$SB/results/bismark/methylation_calls/bedGraph" \
    "$SB/results/targeted" "$SB/stubs"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip > \
    "$SB/results/bismark/methylation_calls/bedGraph/S1_1_val_1_bismark_bt2_pe.deduplicated.bedGraph.gz"
: > "$SB/results/targeted/widened_targets.bed"
make_stub "$SB/stubs/bedtools" <<'STUB'
#!/usr/bin/env bash
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "bedtools failed" >&2; exit 1; fi
cat
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a7-bedtools.sh" ) > "$TMPDIR_TEST/a7-bedtools-fail.log" 2>&1; then
    fail "bedtools_intersect masked a bedtools pipeline failure"
fi
grep -q 'bedtools_intersect failed' "$TMPDIR_TEST/a7-bedtools-fail.log" \
    || fail "bedtools_intersect failure error lacks detail"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a7-bedtools.sh" ) > "$TMPDIR_TEST/a7-bedtools.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-bedtools.log" >&2; fail "bedtools_intersect success shell failed"; }
OUT="$SB/results/bismark/methylation_calls/bedGraph/S1_1_val_1_bismark_bt2_pe.deduplicated.bedGraph.targeted.bedGraph"
[ -f "$OUT" ] && grep -q '^chr1	500	501	50	1	1$' "$OUT" \
    || fail "bedtools_intersect did not publish the filtered row"

# rastair2_summary: stale tables cleared, script failure propagates
make_variant .phase3-audit-r2sum.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    accept_rastair2_license=true
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-audit-r2sum.oxoflow \
    "$TMPDIR_TEST/a7-r2sum.sh"
SB="$TMPDIR_TEST/a7-r2sum-sb"
mkdir -p "$SB/bin" "$SB/results/rastair2/call" "$SB/results/rastair2/summary/S1"
printf 'stale\n' > "$SB/results/rastair2/summary/S1/old.tsv"
printf 'chr1\t10\t11\t+\t10\t10\tREF\n' > "$SB/results/rastair2/call/S1.bed.gz"
make_stub "$SB/bin/methylation_summary.sh" <<'STUB'
#!/usr/bin/env bash
printf 'Sample\tv\nS1\t7\n' > S1.rastair2_generalstats_mqc.tsv
printf 'Sample\tv\nS1\t3\n' > S1.rastair2_beta_hist_mqc.tsv
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 2; fi
STUB
( cd "$SB" && STUB_FAIL=0 bash "$TMPDIR_TEST/a7-r2sum.sh" ) \
    > "$TMPDIR_TEST/a7-r2sum.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-r2sum.log" >&2; fail "rastair2_summary success shell failed"; }
[ ! -e "$SB/results/rastair2/summary/S1/old.tsv" ] \
    || fail "rastair2_summary kept a stale table"
[ -f "$SB/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv" ] \
    && grep -q 'S1	7' "$SB/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv" \
    || fail "rastair2_summary did not publish the new table"
if ( cd "$SB" && STUB_FAIL=1 bash "$TMPDIR_TEST/a7-r2sum.sh" ) \
    > "$TMPDIR_TEST/a7-r2sum-fail.log" 2>&1; then
    fail "rastair2_summary masked a non-zero methylation_summary.sh exit"
fi
grep -q 'methylation_summary.sh failed' "$TMPDIR_TEST/a7-r2sum-fail.log" \
    || fail "rastair2_summary failure error lacks detail"

# MethyDackel private scratch: no shared cwd symlinks, no write beside the
# input BAM, concurrent samples safe, stale CHG/CHH cleared on CpG-only runs.
expanded_instance methyldackel_extract methyldackel_extract_cohort_S1 \
    .phase3-audit-md-bwameth-bedgraph.oxoflow "$TMPDIR_TEST/a7-md-s1.sh"
expanded_instance methyldackel_extract methyldackel_extract_cohort_S2 \
    .phase3-audit-md-bwameth-bedgraph.oxoflow "$TMPDIR_TEST/a7-md-s2.sh"
SB="$TMPDIR_TEST/a7-md-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/methyldackel" \
    "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
for s in S1 S2; do
    : > "$SB/results/bwameth/deduplicated/$s.markdup.sorted.bam"
    : > "$SB/results/bwameth/deduplicated/$s.markdup.sorted.bam.bai"
    printf 'stale\n' > "$SB/results/methyldackel/$s.markdup.sorted_CHG.bedGraph"
    printf 'stale\n' > "$SB/results/methyldackel/$s.markdup.sorted_CHH.bedGraph"
done
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
make_stub "$SB/stubs/MethylDackel" <<'STUB'
#!/usr/bin/env bash
printf 'MethylDackel %s\n' "$*" >> "$STUB_LOG"
printf 'CWD=%s\n' "$PWD" >> "$STUB_LOG"
if [ "$1" != extract ]; then echo "unexpected MethylDackel subcommand $1" >&2; exit 1; fi
last=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do last=${args[$i]}; done
[ -L "$last" ] || { echo "input is not a staged symlink: $last" >&2; exit 1; }
base=$(basename "$last")
[ "$base" = "${METHYL_EXPECT:-}" ] || { echo "unexpected staged input name $base" >&2; exit 1; }
sample=${base%%.*}
printf 'chr1\t500\t501\t50\t1\t1\n' > "${last%.bam}_CpG.bedGraph"
printf 'METHYL_OK=%s\n' "$sample" >> "$STUB_LOG"
STUB
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/s1.log" METHYL_EXPECT="S1.markdup.sorted.bam" \
    bash "$TMPDIR_TEST/a7-md-s1.sh" ) > "$TMPDIR_TEST/a7-md-s1.log" 2>&1 &
MD_PID1=$!
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/s2.log" METHYL_EXPECT="S2.markdup.sorted.bam" \
    bash "$TMPDIR_TEST/a7-md-s2.sh" ) > "$TMPDIR_TEST/a7-md-s2.log" 2>&1 &
MD_PID2=$!
MD_RC=0
wait "$MD_PID1" || MD_RC=1
wait "$MD_PID2" || MD_RC=1
if [ "$MD_RC" -ne 0 ]; then
    cat "$TMPDIR_TEST/a7-md-s1.log" "$TMPDIR_TEST/a7-md-s2.log" >&2
    fail "concurrent MethyDackel scratch shells failed"
fi
for s in S1 S2; do
    [ -f "$SB/results/methyldackel/$s.markdup.sorted_CpG.bedGraph" ] \
        || fail "methyldackel_extract did not publish $s CpG bedGraph"
    [ ! -e "$SB/results/methyldackel/$s.markdup.sorted_CHG.bedGraph" ] \
        && [ ! -e "$SB/results/methyldackel/$s.markdup.sorted_CHH.bedGraph" ] \
        || fail "methyldackel_extract kept stale CHG/CHH bedGraphs for $s"
    [ ! -e "$SB/results/bwameth/deduplicated/$s.markdup.sorted_CpG.bedGraph" ] \
        || fail "methyldackel_extract wrote beside the input BAM for $s"
done
[ ! -e "$SB/S1.markdup.sorted.bam" ] && [ ! -e "$SB/S2.markdup.sorted.bam" ] \
    || fail "methyldackel_extract left fixed staging symlinks in the shared cwd"
if [ -n "$(find "$SB/tmp" -mindepth 1 -print -quit)" ]; then
    fail "methyldackel_extract leaked its per-sample scratch dir"
fi
grep -q 'METHYL_OK=S1' "$SB/s1.log" && grep -q 'METHYL_OK=S2' "$SB/s2.log" \
    || fail "methyldackel_extract did not run both concurrent samples in their own scratch"

# MethyDackel bwamem3 branch: canonical staged symlink lives in scratch, not cwd
expanded_instance methyldackel_extract_bwamem3 methyldackel_extract_bwamem3_cohort_S1 \
    .phase3-audit-md-bwamem3-bedgraph.oxoflow "$TMPDIR_TEST/a7-md3.sh"
SB="$TMPDIR_TEST/a7-md3-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/methyldackel" \
    "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
make_stub "$SB/stubs/MethylDackel" <<'STUB'
#!/usr/bin/env bash
printf 'MethylDackel %s\n' "$*" >> "$STUB_LOG"
last=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do last=${args[$i]}; done
[ -L "$last" ] || { echo "input is not staged in scratch: $last" >&2; exit 1; }
[ "$(basename "$last")" = "S1.markdup.sorted.bam" ] || { echo "wrong name $last" >&2; exit 1; }
printf 'chr1\t500\t501\t50\t1\t1\n' > "${last%.bam}_CpG.bedGraph"
STUB
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a7-md3.sh" ) > "$TMPDIR_TEST/a7-md3.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-md3.log" >&2; fail "methyldackel_extract_bwamem3 shell failed"; }
[ -f "$SB/results/methyldackel/S1.markdup.sorted_CpG.bedGraph" ] \
    || fail "methyldackel_extract_bwamem3 did not publish the bedGraph"
[ ! -e "$SB/S1.markdup.sorted.bam" ] && [ ! -e "$SB/S1.markdup.sorted.bam.bai" ] \
    || fail "methyldackel_extract_bwamem3 left fixed staging symlinks in the shared cwd"

# Trim Galore --skip_fastqc + --with_umi uses the fgumi-stripped reads (PE + SE)
make_variant .phase3-audit-nofastqc-umi.oxoflow with_umi=true skip_fastqc=true \
    umi_read_structure='8M+T 8M+T'
expanded_instance trimgalore_nofastqc trimgalore_nofastqc_cohort_S1 \
    .phase3-audit-nofastqc-umi.oxoflow "$TMPDIR_TEST/a7-tgnf.sh"
SB="$TMPDIR_TEST/a7-tgnf-sb"
mkdir -p "$SB/results/fgumi" "$SB/results/trimgalore/logs" "$SB/test/fixtures/raw" "$SB/stubs"
: > "$SB/results/fgumi/S1.umi_extract_1.fastq.gz"
: > "$SB/results/fgumi/S1.umi_extract_2.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
make_stub "$SB/stubs/trim_galore" <<'STUB'
#!/usr/bin/env bash
printf 'trim_galore %s\n' "$*" >> "$STUB_LOG"
printf 'r1\n' | gzip > S1_1_val_1.fq.gz
printf 'r2\n' | gzip > S1_2_val_2.fq.gz
printf 'report\n' > S1_1.fastq.gz_trimming_report.txt
printf 'report\n' > S1_2.fastq.gz_trimming_report.txt
printf '{}\n' > S1_1.fastq.gz_trimming_report.json
printf '{}\n' > S1_2.fastq.gz_trimming_report.json
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a7-tgnf.sh" ) > "$TMPDIR_TEST/a7-tgnf.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tgnf.log" >&2; fail "trimgalore_nofastqc UMI shell failed"; }
[ "$(readlink "$SB/S1_1.fastq.gz")" = "results/fgumi/S1.umi_extract_1.fastq.gz" ] \
    || fail "trimgalore_nofastqc staged R1 from the raw pair instead of the fgumi FASTQ"
[ "$(readlink "$SB/S1_2.fastq.gz")" = "results/fgumi/S1.umi_extract_2.fastq.gz" ] \
    || fail "trimgalore_nofastqc staged R2 from the raw pair instead of the fgumi FASTQ"
[ -f "$SB/results/trimgalore/S1_1_val_1.fq.gz" ] && [ -f "$SB/results/trimgalore/logs/S1_1.fastq.gz_trimming_report.json" ] \
    || fail "trimgalore_nofastqc did not publish the trimmed reads/JSON reports"
make_se_variant .phase3-audit-nofastqc-umi-se.oxoflow with_umi=true skip_fastqc=true \
    umi_read_structure='8M+T'
expanded_instance trimgalore_se_nofastqc trimgalore_se_nofastqc_cohort_S3 \
    .phase3-audit-nofastqc-umi-se.oxoflow "$TMPDIR_TEST/a7-tgnf-se.sh"
SB="$TMPDIR_TEST/a7-tgnf-se-sb"
mkdir -p "$SB/results/fgumi" "$SB/results/trimgalore/logs" "$SB/test/fixtures/raw" "$SB/stubs"
: > "$SB/results/fgumi/S3.umi_extract.fastq.gz"
: > "$SB/test/fixtures/raw/S3_R1.fastq.gz"
make_stub "$SB/stubs/trim_galore" <<'STUB'
#!/usr/bin/env bash
printf 'r1\n' | gzip > S3_trimmed.fq.gz
printf 'report\n' > S3.fastq.gz_trimming_report.txt
printf '{}\n' > S3.fastq.gz_trimming_report.json
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a7-tgnf-se.sh" ) \
    > "$TMPDIR_TEST/a7-tgnf-se.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-tgnf-se.log" >&2; fail "trimgalore_se_nofastqc UMI shell failed"; }
[ "$(readlink "$SB/S3.fastq.gz")" = "results/fgumi/S3.umi_extract.fastq.gz" ] \
    || fail "trimgalore_se_nofastqc staged the raw read instead of the fgumi FASTQ"
[ -f "$SB/results/trimgalore/S3_trimmed.fq.gz" ] \
    || fail "trimgalore_se_nofastqc did not publish the trimmed SE read"

# bwa-mem3 unsorted pipeline: aligner failure fails closed and removes stale output
expanded_instance bwamem3_align_unsorted bwamem3_align_unsorted_cohort_S1 \
    .phase3-audit-bwamem3.oxoflow "$TMPDIR_TEST/a7-b3u.sh"
SB="$TMPDIR_TEST/a7-b3u-sb"
mkdir -p "$SB/refs/Bwamem3Index" "$SB/results/trimgalore" \
    "$SB/results/bwamem3/alignments" "$SB/stubs"
: > "$SB/refs/Bwamem3Index/index.amb"
: > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
: > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
make_stub "$SB/stubs/bwa-mem3" <<'STUB'
#!/usr/bin/env bash
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n'
STUB
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
cat > /dev/null
[ -n "$out" ] && printf 'BAM\001' > "$out"
STUB
: > "$SB/S1.unsorted.bam"   # stale cwd residue from a prior failed run
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a7-b3u.sh" ) > "$TMPDIR_TEST/a7-b3u-fail.log" 2>&1; then
    fail "bwamem3_align_unsorted masked a bwa-mem3/samtools pipeline failure"
fi
grep -q 'bwa-mem3 or samtools view failed' "$TMPDIR_TEST/a7-b3u-fail.log" \
    || fail "bwamem3_align_unsorted failure error lacks detail"
[ ! -e "$SB/S1.unsorted.bam" ] && [ ! -e "$SB/results/bwamem3/alignments/S1.unsorted.bam" ] \
    || fail "bwamem3_align_unsorted left a stale/partial BAM after a failure"

# Mutation: removing the per-sample stale clear from bismark_align makes the
# zero-unmapped rerun keep the stale staged file (the audit-2 test catches it)
sed 's|rm -f "$unmapped_work/{sample}_1_val_1|true "$unmapped_work/{sample}_1_val_1|' \
    .phase3-audit-unmapped.oxoflow > .phase3-audit-mut-unmapped.oxoflow
if cmp -s .phase3-audit-unmapped.oxoflow .phase3-audit-mut-unmapped.oxoflow; then
    fail "unmapped stale-clear mutation did not change the workflow"
fi
expanded_instance bismark_align bismark_align_cohort_S1 .phase3-audit-mut-unmapped.oxoflow \
    "$TMPDIR_TEST/a7-mut-align.sh"
SB="$TMPDIR_TEST/a7-mut-align-sb"
mkdir -p "$SB/refs/BismarkIndex" "$SB/test/fixtures/raw" \
    "$SB/results/bismark/alignments/logs" \
    "$SB/results/bismark/alignments/unmapped_work" "$SB/stubs"
: > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
: > S1_1_val_1_bismark_bt2_pe.bam
printf 'report\n' > S1_1_val_1_bismark_bt2_PE_report.txt
STUB
printf 'stale\n' > "$SB/results/bismark/alignments/unmapped_work/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz"
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a7-mut-align.sh" ) \
    > "$TMPDIR_TEST/a7-mut-align.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a7-mut-align.log" >&2; fail "mutated bismark_align shell failed"; }
[ -f "$SB/results/bismark/alignments/unmapped_work/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz" ] \
    || fail "mutation self-test: the un-cleared bismark_align did not keep the stale staged file (test would not catch it)"

echo "==> audit sweep 2: remaining Phase 2/3 gated shells executed with boundary stubs"
make_variant .phase3-audit-bwamem3.oxoflow aligner=bwamem3
# bwa-mem3 index: stub creates the --meth index; failure fails closed
expanded_instance bwamem3_index bwamem3_index .phase3-audit-bwamem3.oxoflow \
    "$TMPDIR_TEST/a8-b3idx.sh"
SB="$TMPDIR_TEST/a8-b3idx-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/stubs"
cp test/fixtures/refs/genome.fa "$SB/test/fixtures/refs/genome.fa"
make_stub "$SB/stubs/bwa-mem3" <<'STUB'
#!/usr/bin/env bash
printf 'bwa-mem3 %s\n' "$*" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
prefix=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-p" ] && prefix=${args[$((i + 1))]}; done
mkdir -p "$(dirname "$prefix")"
for ext in amb ann meth.amb meth.ann meth.bwt.2bit.64 meth.pac pac; do printf 'x\n' > "$prefix.$ext"; done
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a8-b3idx.sh" ) > "$TMPDIR_TEST/a8-b3idx-fail.log" 2>&1; then
    fail "bwamem3_index masked a bwa-mem3 index failure"
fi
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a8-b3idx.sh" ) > "$TMPDIR_TEST/a8-b3idx.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-b3idx.log" >&2; fail "bwamem3_index success shell failed"; }
[ -s "$SB/refs/Bwamem3Index/bwamem3/genome.fa.meth.amb" ] \
    || fail "bwamem3_index did not publish the --meth index"
grep -q -- '--meth-only' "$SB/calls.log" || fail "bwamem3_index did not pass --meth-only"
grep -q -- '--max-memory 560M' "$SB/calls.log"     || fail "bwamem3_index did not derive --max-memory 560M from the tiny FASTA"

# mako sort/index: success and failure injection
expanded_instance mako mako_cohort_S1 .phase3-audit-bwamem3.oxoflow \
    "$TMPDIR_TEST/a8-mako.sh"
SB="$TMPDIR_TEST/a8-mako-sb"
mkdir -p "$SB/results/bwamem3/deduplicated/dupblaster" \
    "$SB/results/bwamem3/deduplicated" "$SB/stubs"
: > "$SB/results/bwamem3/deduplicated/dupblaster/S1.markdup.bam"
make_stub "$SB/stubs/mako" <<'STUB'
#!/usr/bin/env bash
printf 'mako %s\n' "$*" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--output" ] && out=${args[$((i + 1))]}; done
printf 'BAM\001' > "$out"
printf 'BAI' > "$out.bai"
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a8-mako.sh" ) > "$TMPDIR_TEST/a8-mako-fail.log" 2>&1; then
    fail "mako masked a mako failure"
fi
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a8-mako.sh" ) > "$TMPDIR_TEST/a8-mako.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-mako.log" >&2; fail "mako success shell failed"; }
[ -f "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam" ] \
    && [ -f "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai" ] \
    || fail "mako did not publish the sorted BAM/BAI"

# bwa-mem3 sorted alignment: success path writes BAM+BAI via ##idx##
expanded_instance bwamem3_align_sorted bwamem3_align_sorted_cohort_S1 \
    .phase3-audit-bwamem3.oxoflow "$TMPDIR_TEST/a8-b3s.sh"
SB="$TMPDIR_TEST/a8-b3s-sb"
mkdir -p "$SB/refs/Bwamem3Index" "$SB/results/trimgalore" \
    "$SB/results/bwamem3/alignments" "$SB/stubs"
: > "$SB/refs/Bwamem3Index/index.amb"
: > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
: > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
make_stub "$SB/stubs/bwa-mem3" <<'STUB'
#!/usr/bin/env bash
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n'
STUB
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
cat > /dev/null
case "$out" in
    *'##idx##'*)
        bam=${out%%##idx##*}; bai=${out#*##idx##}
        printf 'BAM\001' > "$bam"; printf 'BAI' > "$bai" ;;
    *) [ -n "$out" ] && printf 'BAM\001' > "$out" ;;
esac
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a8-b3s.sh" ) \
    > "$TMPDIR_TEST/a8-b3s.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-b3s.log" >&2; fail "bwamem3_align_sorted success shell failed"; }
[ -f "$SB/results/bwamem3/alignments/S1.sorted.bam" ] \
    && [ -f "$SB/results/bwamem3/alignments/S1.sorted.bam.bai" ] \
    || fail "bwamem3_align_sorted did not publish BAM/BAI"

# rastair 2 call: stub caller+tabix, options, stale publication
make_variant .phase3-audit-r2call.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true
expanded_instance rastair2_call rastair2_call_cohort_S1 .phase3-audit-r2call.oxoflow \
    "$TMPDIR_TEST/a8-r2call.sh"
SB="$TMPDIR_TEST/a8-r2call-sb"
mkdir -p "$SB/refs/FastaRef" "$SB/results/bwamem3/deduplicated" \
    "$SB/results/rastair2/call" "$SB/stubs"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "$STUB_LOG"
vcf=""; bed=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--vcf" ] && vcf=${args[$((i + 1))]}
    [ "${args[$i]}" = "--bed" ] && bed=${args[$((i + 1))]}
done
printf 'vcf\n' > "$vcf"; printf 'bed\n' > "$bed"
# rastair 2 writes the BED index itself; tabix (stubbed below) writes the VCF index.
printf 'tbi' > "$bed.tbi"
STUB
make_stub "$SB/stubs/tabix" <<'STUB'
#!/usr/bin/env bash
last=""; for a in "$@"; do last=$a; done
printf 'tbi' > "$last.tbi"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a8-r2call.sh" ) > "$TMPDIR_TEST/a8-r2call.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-r2call.log" >&2; fail "rastair2_call shell failed"; }
for f in S1.vcf.gz S1.vcf.gz.tbi S1.bed.gz S1.bed.gz.tbi; do
    [ -f "$SB/results/rastair2/call/$f" ] || fail "rastair2_call missing $f"
done
grep -q -- '--cpgs-only' "$SB/calls.log" || fail "rastair2_call did not keep --cpgs-only by default"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" bash "$TMPDIR_TEST/a8-r2call.sh" ) \
    > "$TMPDIR_TEST/a8-r2call-fail.log" 2>&1; then
    fail "rastair2_call masked a caller failure"
fi

# methurator gt-estimator: stub writes summary YAML, options passed through
expanded_instance methurator_gtestimator methurator_gtestimator_cohort_S1 \
    .phase3-reg-methurator.oxoflow "$TMPDIR_TEST/a8-mg.sh"
SB="$TMPDIR_TEST/a8-mg-sb"
mkdir -p "$SB/results/bismark/deduplicated" "$SB/refs/FastaRef" \
    "$SB/results/methurator/summaries" "$SB/stubs"
: > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
: > "$SB/refs/FastaRef/reference.fa"
make_stub "$SB/stubs/methurator" <<'STUB'
#!/usr/bin/env bash
printf 'methurator %s\n' "$*" >> "$STUB_LOG"
printf -- '- minimum_coverage: 1\n  reads: 100\n  asymptote(1000t): 0.5\n  data:\n' > methurator_summary.yml
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a8-mg.sh" ) > "$TMPDIR_TEST/a8-mg.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-mg.log" >&2; fail "methurator_gtestimator shell failed"; }
[ -f "$SB/results/methurator/summaries/S1.yml" ] \
    || fail "methurator_gtestimator did not publish the summary YAML"
grep -q -- 'gt-estimator' "$SB/calls.log" || fail "methurator_gtestimator did not run gt-estimator"

# fgumi extract + fastq (Bismark UMI route): outputs and --annotate-read-names
expanded_instance fgumi_extract fgumi_extract_cohort_S1 .phase3-check-umi.oxoflow \
    "$TMPDIR_TEST/a8-fex.sh"
expanded_instance fgumi_fastq fgumi_fastq_cohort_S1 .phase3-check-umi.oxoflow \
    "$TMPDIR_TEST/a8-ffq.sh"
SB="$TMPDIR_TEST/a8-fgumi-sb"
mkdir -p "$SB/results/fgumi" "$SB/results/trimgalore" "$SB/stubs"
cp test/fixtures/raw/S1_R1.fastq.gz "$SB/results/trimgalore/S1_1_val_1.fq.gz"
cp test/fixtures/raw/S1_R2.fastq.gz "$SB/results/trimgalore/S1_2_val_2.fq.gz"
make_stub "$SB/stubs/fgumi" <<'STUB'
#!/usr/bin/env bash
printf 'fgumi %s\n' "$*" >> "$STUB_LOG"
sub=$1; shift
if [ "$sub" = extract ]; then
    out=""; args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--output" ] && out=${args[$((i + 1))]}; done
    printf 'UBAM' > "$out"
elif [ "$sub" = fastq ]; then
    o1=""; o2=""; args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [ "${args[$i]}" = "--out1" ] && o1=${args[$((i + 1))]}
        [ "${args[$i]}" = "--out2" ] && o2=${args[$((i + 1))]}
    done
    printf 'fq1\n' | gzip -c > "$o1"; printf 'fq2\n' | gzip -c > "$o2"
fi
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/a8-fex.sh" ) > "$TMPDIR_TEST/a8-fex.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-fex.log" >&2; fail "fgumi_extract shell failed"; }
[ -f "$SB/results/fgumi/S1.ubam" ] || fail "fgumi_extract did not publish the ubam"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls2.log" \
    bash "$TMPDIR_TEST/a8-ffq.sh" ) > "$TMPDIR_TEST/a8-ffq.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-ffq.log" >&2; fail "fgumi_fastq shell failed"; }
[ -s "$SB/results/fgumi/S1.umi_extract_1.fastq.gz" ] && [ -s "$SB/results/fgumi/S1.umi_extract_2.fastq.gz" ] \
    || fail "fgumi_fastq did not publish the UMI-stripped FASTQs"
grep -q -- '--annotate-read-names' "$SB/calls2.log" \
    || fail "fgumi_fastq did not annotate read names for Bismark"

# QualiMap BamQC: stale output dir cleared, failure injection
expanded_instance qualimap_bamqc qualimap_bamqc_cohort_S1 .phase3-w40-bismark.oxoflow \
    "$TMPDIR_TEST/a8-qual.sh"
SB="$TMPDIR_TEST/a8-qual-sb"
mkdir -p "$SB/results/bismark/deduplicated" "$SB/results/bismark/qualimap/bamqc/S1" "$SB/stubs"
: > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
printf 'stale\n' > "$SB/results/bismark/qualimap/bamqc/S1/old.html"
make_stub "$SB/stubs/qualimap" <<'STUB'
#!/usr/bin/env bash
printf 'qualimap %s\n' "$*" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-outdir" ] && out=${args[$((i + 1))]}; done
mkdir -p "$out"; printf 'html\n' > "$out/qualimapReport.html"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a8-qual.sh" ) > "$TMPDIR_TEST/a8-qual.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-qual.log" >&2; fail "qualimap_bamqc shell failed"; }
[ ! -e "$SB/results/bismark/qualimap/bamqc/S1/old.html" ] \
    || fail "qualimap_bamqc kept a stale output file"
[ -f "$SB/results/bismark/qualimap/bamqc/S1/qualimapReport.html" ] \
    || fail "qualimap_bamqc did not publish the report"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a8-qual.sh" ) > "$TMPDIR_TEST/a8-qual-fail.log" 2>&1; then
    fail "qualimap_bamqc masked a qualimap failure"
fi

# MultiQC staging/cleanup is fail-closed: success clears stale data; failed
# multiqc or staging ln aborts the rule with a clear error.
expanded_instance multiqc multiqc main.oxoflow "$TMPDIR_TEST/a8-multiqc.sh"
SB="$TMPDIR_TEST/a8-multiqc-sb"
mkdir -p "$SB/results/multiqc/bismark/multiqc_data" "$SB/results/pipeline_info" "$SB/stubs"
printf 'versions\n' > "$SB/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
printf 'stale\n' > "$SB/results/multiqc/bismark/multiqc_data/stale.txt"
printf 'stale\n' > "$SB/results/multiqc/bismark/multiqc_report.html"
make_stub "$SB/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
printf 'multiqc %s\n' "$*" >> "$STUB_LOG"
outdir=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--outdir" ] && outdir=${args[$((i + 1))]}
done
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected multiqc failure" >&2; exit 1; fi
mkdir -p "$outdir/multiqc_data"
printf '<html>report</html>\n' > "$outdir/multiqc_report.html"
printf 'log\n' > "$outdir/multiqc_data/multiqc.log"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a8-multiqc.sh" ) > "$TMPDIR_TEST/a8-multiqc.log" 2>&1 \
    || { cat "$TMPDIR_TEST/a8-multiqc.log" >&2; fail "multiqc shell failed"; }
[ ! -e "$SB/results/multiqc/bismark/multiqc_data/stale.txt" ] \
    || fail "multiqc kept a stale multiqc_data file"
[ -f "$SB/results/multiqc/bismark/multiqc_report.html" ] \
    && [ -f "$SB/results/multiqc/bismark/multiqc_data/multiqc.log" ] \
    || fail "multiqc did not publish its report/data"
grep -q '^multiqc ' "$SB/calls.log" || fail "multiqc was not invoked"
printf 'stale\n' > "$SB/results/multiqc/bismark/multiqc_report.html"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/a8-multiqc.sh" ) > "$TMPDIR_TEST/a8-multiqc-fail.log" 2>&1; then
    fail "multiqc masked a multiqc failure"
fi
grep -q '^error: multiqc failed' "$TMPDIR_TEST/a8-multiqc-fail.log" \
    || fail "multiqc failure error lacks detail"
make_stub "$SB/stubs/ln" <<'STUB'
#!/usr/bin/env bash
echo "injected ln failure" >&2
exit 1
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=0 \
    bash "$TMPDIR_TEST/a8-multiqc.sh" ) > "$TMPDIR_TEST/a8-multiqc-ln.log" 2>&1; then
    fail "multiqc masked an input staging ln failure"
fi
grep -q 'could not stage input' "$TMPDIR_TEST/a8-multiqc-ln.log" \
    || fail "multiqc staging failure error lacks detail"

echo "==> static sweep: env pins, container-free workflow, CI pin, dir cleanup idioms"
AUDIT_TMPDIR="$TMPDIR_TEST" python3 - <<'PY' || fail "static env/container/CI sweep failed"
import os, re, subprocess, sys, tempfile, pathlib
root = pathlib.Path(".")
errors = []
def check(cond, msg):
    if not cond:
        errors.append(msg)

source_files = sorted(root.glob("envs/upstream/*.yaml"))
env_files = sorted(root.glob("envs/*.lock.yml"))
check(source_files, "no direct-pin env source specs found")
check(env_files, "no exact-closure env lockfiles found")
check(
    {p.name[:-len(".yaml")] for p in source_files}
    == {p.name[:-len(".lock.yml")] for p in env_files},
    "env source specs and lockfiles do not pair one-to-one",
)
for p in source_files:
    txt = p.read_text()
    m = re.search(r'(?m)^name:\s*(\S+)\s*$', txt)
    check(bool(m) and m.group(1) == p.stem, f"{p}: name does not match filename stem")
    check(re.search(r'(?m)^channels:\s*$', txt) is not None, f"{p}: no channels block")
    deps = []
    in_deps = False
    for line in txt.splitlines():
        if re.match(r'^[A-Za-z_]+:\s*$', line):
            in_deps = line.strip() == "dependencies:"
            continue
        if in_deps:
            m = re.match(r'^\s*-\s+(\S+)\s*$', line)
            if m:
                deps.append(m.group(1))
    check(bool(deps), f"{p}: no dependencies")
    for d in deps:
        if '=' not in d:
            errors.append(f"{p}: dependency is not version-pinned: {d}")
            continue
        left, _, right = d.partition('=')
        if left.strip() == '' or right.strip() == '':
            errors.append(f"{p}: malformed dependency {d}")
        if re.search(r'[<>~^]', right) or right == '*':
            errors.append(f"{p}: dependency is not exact-pinned: {d}")

for p in env_files:
    txt = p.read_text()
    stem = p.name[:-len(".lock.yml")]
    m = re.search(r'(?m)^name:\s*(\S+)\s*$', txt)
    check(bool(m) and m.group(1) == stem, f"{p}: lock name does not match filename stem")
    check(re.search(r'(?m)^channels:\s*$', txt) is not None, f"{p}: no channels block")
    check(re.search(r'(?m)^dependencies:\s*$', txt) is not None, f"{p}: no dependencies block")

src = (root / "main.oxoflow").read_text()
refs = set(re.findall(r'conda\s*=\s*"envs/([^"]+)"', src))
envs = {p.name for p in env_files}
check(refs <= envs, f"main.oxoflow references missing env specs: {sorted(refs - envs)}")
check(envs <= refs, f"unreferenced env specs: {sorted(envs - refs)}")
check(all(r.endswith(".lock.yml") for r in refs),
      f"main.oxoflow still points at non-lockfile env specs: {sorted(r for r in refs if not r.endswith('.lock.yml'))}")
check(re.search(r'(?mi)^\s*container\s*=', src) is None, "workflow still declares a container")

blocks = re.split(r'(?m)^\[\[rules\]\]$', src)[1:]
shells = {}
dir_rules = []
for b in blocks:
    n = re.search(r'(?m)^name = "([^"]+)"', b)
    if not n:
        continue
    name = n.group(1)
    shm = re.search(r'(?ms)^shell = """(.*?)"""', b)
    sh = shm.group(1) if shm else ''
    shells[name] = sh
    om = re.search(r'(?ms)^output = \[(.*?)\]', b)
    outs = re.findall(r'"([^"]+)"', om.group(1)) if om else []
    if any(o.endswith('/') for o in outs):
        dir_rules.append(name)
for name, sh in shells.items():
    for bad in ("docker ", "singularity ", "apptainer", "podman "):
        check(bad not in sh, f"{name}: container runtime reference remains in shell")
    check("|| true" not in sh, f"{name}: masked '|| true' remains")
    check(re.search(r'\|\|\s*:', sh) is None, f"{name}: masked '|| :' remains")
    check(not re.search(r'(?m)^\s*touch\b', sh), f"{name}: touch placeholder remains")
for name in dir_rules:
    sh = shells.get(name, '')
    cleared = ('rm -rf -- ./*' in sh) or ('rm -rf multiqc_data' in sh) or bool(re.search(r'rm -rf \{sample\}', sh))
    check(cleared, f"{name}: declared directory output is not cleared before publishing")
check(bool(dir_rules), "no declared directory outputs found")

# B1: all six samtools flagstat/stats/idxstats rules (bwameth/bwamem and
# bwa-mem3) must guard tool failure, reject empty redirected output, and
# check the publishing mv.
samtools_family = [
    "samtools_flagstat", "samtools_stats", "samtools_idxstats",
    "samtools_flagstat_bwamem3", "samtools_stats_bwamem3",
    "samtools_idxstats_bwamem3",
]
for name in samtools_family:
    sh = shells.get(name, '')
    check("if ! samtools" in sh, f"{name}: samtools invocation is not guarded")
    check('|| { echo "error: could not publish' in sh, f"{name}: publication mv is not guarded")
    check(re.search(r'\[ -s \{sample\}\.[A-Za-z]+ \] \|\|', sh) is not None,
          f"{name}: empty redirected output is not rejected")

# B2: methylation_summary must stage exact per-sample filtered files, never
# glob the shared coverage/bedGraph directories, and depend on the filter rules.
ms_block = next((b for b in blocks if re.search(r'(?m)^name = "methylation_summary"', b)), '')
ms_sh = shells.get("methylation_summary", '')
check("*.targeted.cov" not in ms_sh, "methylation_summary still globs shared .targeted.cov files")
check("*.targeted.bedGraph" not in ms_sh, "methylation_summary still globs shared .targeted.bedGraph files")
for exact in (
    "{sample}_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov",
    "{sample}.markdup.sorted_CpG.targeted.bedGraph",
    "{sample}.markdup.sorted_${ctx}.targeted.bedGraph",
    "{sample}.targeted.bed",
):
    check(exact in ms_sh, f"methylation_summary missing exact targeted path {exact}")
check("for ctx in CHG CHH; do" in ms_sh,
      "methylation_summary does not iterate the CHG/CHH targeted bedGraphs")
check('if [ "${OXO_CFG_ALL_CONTEXTS}" = "true" ]; then' in ms_sh,
      "methylation_summary does not gate targeted CHG/CHH on all_contexts")
for dep in ("filter_cov_targets", "bedtools_intersect_bwameth",
            "bedtools_intersect_bwameth_chg", "bedtools_intersect_bwameth_chh",
            "bedtools_intersect_rastair", "bedtools_intersect_rastair2"):
    check(dep in ms_block, f"methylation_summary does not depend on {dep}")

# B4: samtools_faidx must be strict, decompress to a temp file, validate both
# gzip status and non-empty output, and guard samtools/faidx failures.
faidx = shells.get("samtools_faidx", '')
check(faidx.lstrip().startswith("set -euo pipefail"), "samtools_faidx shell is not strict")
check("if ! gzip -cd -- \"$fasta\" > \"$tmp\"; then" in faidx,
      "samtools_faidx does not guard gzip decompression into a temp file")
check("trap 'rm -f \"$tmp\"' EXIT" in faidx, "samtools_faidx does not clean its temp reference")
check('if [ ! -s "$tmp" ]; then' in faidx, "samtools_faidx does not reject an empty decompressed reference")
check("if ! samtools faidx refs/FastaRef/reference.fa; then" in faidx,
      "samtools_faidx does not guard samtools faidx")

ci = (root / ".github/workflows/ci.yml").read_text()
check("oxo-flow-v0.36.1-x86_64-unknown-linux-gnu.tar.gz" in ci, "CI does not install the versioned v0.36.1 linux asset")
check("bd5bd067a211aea105c5c8ddb33ab4e17fa243f7a1b9669b13aed504775b158f" in ci, "CI has no pinned SHA-256 for the engine asset")
check("sha256sum -c" in ci, "CI does not verify the engine asset checksum")
check("v0.35.0" not in ci, "CI still references the old v0.35.0 engine")

readme = (root / "README.md").read_text()
check("v0.36.1" in readme, "README does not document the v0.36.1 engine pin")
meta = (root / "metadata.json").read_text()
check("0.36.1" in meta, "metadata.json does not record the v0.36.1 engine pin")

# Expanded-shell bash -n across all branch debug files (check-* and w40-*):
# covers every rule touched by the audit plus the default/Phase 2/3 branches.
tmpdir = pathlib.Path(os.environ.get("AUDIT_TMPDIR", ""))
debug_files = sorted(list(tmpdir.glob("check-*.debug")) + list(tmpdir.glob("w40-*.debug")))
check(bool(debug_files), "no branch debug files found for expanded-shell syntax check")
expanded = {}
for dp in debug_files:
    cur = None
    collecting = False
    lines = []
    for line in dp.read_text(errors="replace").splitlines():
        if line.startswith("── Rule: "):
            if cur and collecting:
                expanded[cur] = "\n".join(lines).strip()
            cur = line[len("── Rule: "):].rstrip(" ──")
            collecting = False
            lines = []
            continue
        if cur is None:
            continue
        if "Shell (expanded):" in line:
            collecting = True
            rest = line.split("Shell (expanded):", 1)[1].strip()
            if rest:
                lines.append(rest)
            continue
        if collecting:
            if line.startswith("  Dependencies:") or line.startswith("  Outputs:"):
                expanded[cur] = "\n".join(lines).strip()
                collecting = False
                continue
            lines.append(line)
    if cur and collecting:
        expanded[cur] = "\n".join(lines).strip()
checked = 0
with tempfile.TemporaryDirectory() as td:
    for inst, shell in sorted(expanded.items()):
        if not shell:
            continue
        sf = pathlib.Path(td) / "x.sh"
        sf.write_text(shell)
        r = subprocess.run(["bash", "-n", str(sf)], capture_output=True, text=True)
        if r.returncode != 0:
            errors.append(f"expanded shell for {inst} fails bash -n: {r.stderr.strip()}")
        checked += 1
check(checked >= 100, f"expanded-shell syntax check only saw {checked} instances")

if errors:
    for e in errors:
        print("FAIL:", e, file=sys.stderr)
    sys.exit(1)
print(f"static sweep passed: {len(env_files)} env specs, {len(shells)} rule shells, {len(dir_rules)} cleared dir outputs, {checked} expanded-shell syntax checks")
PY
