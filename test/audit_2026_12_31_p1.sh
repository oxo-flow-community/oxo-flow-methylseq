#!/usr/bin/env bash
# Audit 2026-12-31 P1/P2 fixes for oxo-flow-methylseq.
#
# Sourced by test/run.sh after the shared helpers and the earlier audit
# suites are defined. Covers: bwameth + illumina_5base MethylDackel routing;
# bwa-mem3 inline-UMI 5' clipping guard; rastair2_summary control_contigs;
# Bismark 5-Base with_umi rejection; target_panels_manifest name charset;
# methurator sorted-alignment fallbacks; and pre-deduplication Bismark preseq
# routing. Each fix has executed plan/shell tests and a mutation self-test
# that reverts it and proves the assertion would fail.

p1_assert_off() {
    local plan=$1 rule=$2 message=$3
    if plan_rule_state "$plan" "$rule" "run:"; then
        fail "$message"
    fi
    if [ "$ENGINE_OPTIONAL_ANY_SKIP" = 1 ] && is_optional_any_rule "$rule" \
        && plan_rule_state "$plan" "$rule" "skip: optional inputs missing\]"; then
        fail "$message"
    fi
}

p1_guard_accept() {
    local name=$1
    shift
    rm -rf .oxo-flow
    if ! "$OXO" run main.oxoflow --samples first:1 -t config_guard "$@" \
        > "$TMPDIR_TEST/p1-guard-ok-$name.log" 2>&1; then
        cat "$TMPDIR_TEST/p1-guard-ok-$name.log" >&2
        fail "config_guard rejected an accepted configuration: $name"
    fi
}

echo "==> audit 2026-12-31 P1-1: bwameth + illumina_5base routes to rastair, not MethylDackel"
make_variant .phase3-p1-bwameth-5base.oxoflow aligner=bwameth illumina_5base=true
"$OXO" dry-run .phase3-p1-bwameth-5base.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-bwameth-5base.plan" 2>&1
for r in methyldackel_extract methyldackel_extract_allcontexts methyldackel_extract_methylkit methyldackel_extract_methylkit_allcontexts methyldackel_mbias; do
    p1_assert_off "$TMPDIR_TEST/p1-bwameth-5base.plan" "$r" \
        "aligner=bwameth illumina_5base=true still plans $r"
done
assert_runs "$TMPDIR_TEST/p1-bwameth-5base.plan" rastair_call_bwameth \
    "aligner=bwameth illumina_5base=true did not plan the rastair call rule"
assert_runs "$TMPDIR_TEST/p1-bwameth-5base.plan" rastair_mbias_bwameth \
    "aligner=bwameth illumina_5base=true did not plan the rastair mbias rule"

make_variant .phase3-p1-bwameth-5base-all.oxoflow aligner=bwameth illumina_5base=true \
    all_contexts=true methyl_kit=true
"$OXO" dry-run .phase3-p1-bwameth-5base-all.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-bwameth-5base-all.plan" 2>&1
for r in methyldackel_extract methyldackel_extract_allcontexts methyldackel_extract_methylkit methyldackel_extract_methylkit_allcontexts methyldackel_mbias; do
    p1_assert_off "$TMPDIR_TEST/p1-bwameth-5base-all.plan" "$r" \
        "aligner=bwameth illumina_5base=true all_contexts/methyl_kit still plans $r"
done
assert_runs "$TMPDIR_TEST/p1-bwameth-5base-all.plan" rastair_call_bwameth \
    "aligner=bwameth illumina_5base=true all_contexts/methyl_kit did not plan rastair_call_bwameth"

make_variant .phase3-p1-bwameth-plain.oxoflow aligner=bwameth
"$OXO" dry-run .phase3-p1-bwameth-plain.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-bwameth-plain.plan" 2>&1
assert_runs "$TMPDIR_TEST/p1-bwameth-plain.plan" methyldackel_extract \
    "aligner=bwameth without 5-base stopped planning methyldackel_extract"
assert_runs "$TMPDIR_TEST/p1-bwameth-plain.plan" methyldackel_mbias \
    "aligner=bwameth without 5-base stopped planning methyldackel_mbias"
p1_assert_off "$TMPDIR_TEST/p1-bwameth-plain.plan" rastair_call_bwameth \
    "aligner=bwameth without 5-base planned the rastair call rule"

python3 - main.oxoflow .phase3-p1-mut-bwameth5.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old = 'when = "config.aligner == \\"bwameth\\" && !(config.taps || config.illumina_5base)'
new = 'when = "config.aligner == \\"bwameth\\" && !config.taps'
count = text.count(old)
assert count == 5, f"expected 5 bwameth MethylDackel whens, found {count}"
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
"$OXO" dry-run .phase3-p1-mut-bwameth5.oxoflow --samples first:1 \
    aligner=bwameth illumina_5base=true > "$TMPDIR_TEST/p1-mut-bwameth5.plan" 2>&1
if ! plan_rule_state "$TMPDIR_TEST/p1-mut-bwameth5.plan" methyldackel_extract "run:"; then
    fail "P1-1 mutation self-test: reverting the when did not enable methyldackel_extract"
fi
if ! plan_rule_state "$TMPDIR_TEST/p1-mut-bwameth5.plan" methyldackel_mbias "run:"; then
    fail "P1-1 mutation self-test: reverting the when did not enable methyldackel_mbias"
fi

echo "==> audit 2026-12-31 P1-2: bwa-mem3 inline-UMI 5' clipping guard"
p1_guard_accept umi-b3-default aligner=bwamem3 with_umi=true umi_read_structure=8M+T
p1_guard_accept umi-b3-zero-clip aligner=bwamem3 with_umi=true umi_read_structure=8M+T clip_r1=0 clip_r2=0
p1_guard_accept umi-b3-skip-trim aligner=bwamem3 with_umi=true umi_read_structure=8M+T clip_r1=5 skip_trimming=true
p1_guard_accept umi-b3-skip-presets-accel aligner=bwamem3 with_umi=true umi_read_structure=8M+T accel=true skip_trimming_presets=true
p1_guard_accept umi-b3-skip-presets-emseq aligner=bwamem3 with_umi=true umi_read_structure=8M+T em_seq=true skip_trimming_presets=true
p1_guard_accept umi-b3-no-umi-clip aligner=bwamem3 with_umi=false clip_r1=5
p1_guard_accept umi-b3-no-structure aligner=bwamem3 with_umi=true clip_r1=5
p1_guard_accept umi-bismark-clip aligner=bismark with_umi=true clip_r1=5

guard_run p1-umi-clipr1 "5' clipping" aligner=bwamem3 with_umi=true umi_read_structure=8M+T clip_r1=5
guard_run p1-umi-clipr2 "5' clipping" aligner=bwamem3 with_umi=true umi_read_structure=8M+T clip_r2=5
guard_run p1-umi-clip-presets-skipped "5' clipping" aligner=bwamem3 with_umi=true umi_read_structure=8M+T clip_r1=5 skip_trimming_presets=true
for preset in pbat single_cell accel zymo em_seq; do
    guard_run "p1-umi-preset-$preset" "5' clipping" aligner=bwamem3 with_umi=true \
        umi_read_structure=8M+T "$preset=true"
done

python3 - main.oxoflow .phase3-p1-mut-umi-clip.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old = ('if [ "${OXO_CFG_WITH_UMI}" = "true" ] && [ "${OXO_CFG_ALIGNER}" = "bwamem3" ] '
       '&& [ -n "${OXO_CFG_UMI_READ_STRUCTURE}" ] && [ "$five_prime_clip" = true ]; then')
new = 'if false; then'
count = text.count(old)
assert count == 1, f"expected one UMI clipping guard, found {count}"
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
rm -rf .oxo-flow
if ! "$OXO" run .phase3-p1-mut-umi-clip.oxoflow --samples first:1 -t config_guard \
    aligner=bwamem3 with_umi=true umi_read_structure=8M+T clip_r1=5 \
    > "$TMPDIR_TEST/p1-mut-umi-clip.log" 2>&1; then
    cat "$TMPDIR_TEST/p1-mut-umi-clip.log" >&2
    fail "P1-2 mutation self-test: removing the guard did not make the rejected config pass"
fi

echo "==> audit 2026-12-31 P2-1: rastair2_summary passes control_contigs"
make_variant .phase3-p1-r2sum.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    accept_rastair2_license=true
make_variant .phase3-p1-r2sum-ctrl.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    control_contigs=chr2 accept_rastair2_license=true
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p1-r2sum-ctrl.oxoflow \
    "$TMPDIR_TEST/p1-r2sum-ctrl.sh"
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p1-r2sum.oxoflow \
    "$TMPDIR_TEST/p1-r2sum.sh"
SB="$TMPDIR_TEST/p1-r2sum-sb"
mkdir -p "$SB/bin" "$SB/results/rastair2/call" "$SB/results/rastair2/summary/S1"
cp -R bin/. "$SB/bin/"
printf '#chrom\tstart\tend\tstrand\tunmod\tmod\tcpg\nchr1\t10\t11\t+\t10\t10\tREF\nchr2\t10\t11\t+\t10\t0\tREF\n' \
    | gzip -c > "$SB/results/rastair2/call/S1.bed.gz"
printf 'stale\n' > "$SB/results/rastair2/summary/S1/old.tsv"
( cd "$SB" && bash "$TMPDIR_TEST/p1-r2sum-ctrl.sh" ) > "$TMPDIR_TEST/p1-r2sum-ctrl.log" 2>&1 \
    || { cat "$TMPDIR_TEST/p1-r2sum-ctrl.log" >&2; fail "rastair2_summary control_contigs shell failed"; }
grep -q 'genome-wide figures from 1 contig(s): chr1' "$TMPDIR_TEST/p1-r2sum-ctrl.log" \
    || fail "rastair2_summary did not pass -c control_contigs to methylation_summary.sh"
[ ! -e "$SB/results/rastair2/summary/S1/old.tsv" ] \
    || fail "rastair2_summary kept a stale table with control_contigs"
awk -F '\t' '$1 == "S1" { if ($2 == "50.00" && $3 == "1") ok=1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv" \
    || fail "rastair2_summary did not exclude the control contig from genome-wide stats"
grep -q '^Sample	chr2$' "$SB/results/rastair2/summary/S1/S1.rastair2_contigs_mqc.tsv" \
    || fail "rastair2_summary did not list the control contig in the contigs table"

rm -rf "$SB/results/rastair2/summary/S1"
mkdir -p "$SB/results/rastair2/summary/S1"
( cd "$SB" && bash "$TMPDIR_TEST/p1-r2sum.sh" ) > "$TMPDIR_TEST/p1-r2sum.log" 2>&1 \
    || { cat "$TMPDIR_TEST/p1-r2sum.log" >&2; fail "rastair2_summary without control_contigs failed"; }
grep -q 'genome-wide figures from 2 contig(s): chr1, chr2' "$TMPDIR_TEST/p1-r2sum.log" \
    || fail "rastair2_summary without control_contigs did not summarise both contigs"
awk -F '\t' '$1 == "S1" { if ($2 == "33.33" && $3 == "2") ok=1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv" \
    || fail "rastair2_summary without control_contigs did not produce the unexcluded stats"

python3 - .phase3-p1-r2sum-ctrl.oxoflow .phase3-p1-mut-r2sum.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "rastair2_summary"$', part, re.M):
        continue
    old = 'if [ -n "${OXO_CFG_CONTROL_CONTIGS}" ]; then\n    control_args=(-c "${OXO_CFG_CONTROL_CONTIGS}")\nfi'
    assert old in part, "rastair2_summary control_args block not found"
    parts[i] = part.replace(old, 'if false; then\n    control_args=(-c "${OXO_CFG_CONTROL_CONTIGS}")\nfi')
    found += 1
assert found == 1, f"rastair2_summary found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p1-mut-r2sum.oxoflow \
    "$TMPDIR_TEST/p1-mut-r2sum.sh"
SB="$TMPDIR_TEST/p1-mut-r2sum-sb"
mkdir -p "$SB/bin" "$SB/results/rastair2/call" "$SB/results/rastair2/summary/S1"
cp -R bin/. "$SB/bin/"
printf '#chrom\tstart\tend\tstrand\tunmod\tmod\tcpg\nchr1\t10\t11\t+\t10\t10\tREF\nchr2\t10\t11\t+\t10\t0\tREF\n' \
    | gzip -c > "$SB/results/rastair2/call/S1.bed.gz"
( cd "$SB" && bash "$TMPDIR_TEST/p1-mut-r2sum.sh" ) > "$TMPDIR_TEST/p1-mut-r2sum.log" 2>&1 \
    || { cat "$TMPDIR_TEST/p1-mut-r2sum.log" >&2; fail "P2-1 mutation shell failed"; }
awk -F '\t' '$1 == "S1" { if ($2 == "33.33" && $3 == "2") ok=1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv" \
    || fail "P2-1 mutation self-test: dropping -c did not change the summary"

echo "==> audit 2026-12-31 P2-3: Bismark 5-Base/TAPS rejects with_umi"
guard_run p1-b5-umi-taps "with_umi can't be combined" aligner=bismark taps=true with_umi=true
guard_run p1-b5-umi-5base "with_umi can't be combined" aligner=bismark illumina_5base=true with_umi=true
p1_guard_accept b5-no-umi aligner=bismark taps=true with_umi=false

python3 - main.oxoflow .phase3-p1-mut-b5umi.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old = "for option in non_directional pbat zymo single_cell rrbs nomeseq em_seq accel local_alignment relax_mismatches with_umi; do"
new = "for option in non_directional pbat zymo single_cell rrbs nomeseq em_seq accel local_alignment relax_mismatches; do"
assert text.count(old) == 1, "expected one Bismark 5-base unsupported loop"
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
rm -rf .oxo-flow
if ! "$OXO" run .phase3-p1-mut-b5umi.oxoflow --samples first:1 -t config_guard \
    aligner=bismark taps=true with_umi=true > "$TMPDIR_TEST/p1-mut-b5umi.log" 2>&1; then
    cat "$TMPDIR_TEST/p1-mut-b5umi.log" >&2
    fail "P2-3 mutation self-test: removing with_umi from the loop did not accept it"
fi

echo "==> audit 2026-12-31 P2-5: target_panels_manifest panel name charset"
for bad in dot dotdot dotted hidden; do
    case "$bad" in
        dot) name='.' ;;
        dotdot) name='..' ;;
        dotted) name='panel.1' ;;
        hidden) name='.hidden' ;;
    esac
    printf 'panel\tbed\n%s\ttest/fixtures/refs/panel_a.bed\n' "$name" \
        > "$TMPDIR_TEST/p1-panel-$bad.tsv"
    guard_run "p1-panel-$bad" "may only use letters, digits, '_' and '-'" \
        run_targeted_sequencing=true "target_panels_manifest=$TMPDIR_TEST/p1-panel-$bad.tsv"
done
printf 'panel\tbed\nPanel_1-A\ttest/fixtures/refs/panel_a.bed\npanel_2\ttest/fixtures/refs/panel_b.bed\n' \
    > "$TMPDIR_TEST/p1-panel-valid.tsv"
rm -rf .oxo-flow
"$OXO" run main.oxoflow --samples first:1 -t config_guard run_targeted_sequencing=true \
    "target_panels_manifest=$TMPDIR_TEST/p1-panel-valid.tsv" \
    > "$TMPDIR_TEST/p1-panel-valid.log" 2>&1 \
    || fail "config_guard rejected valid panel names Panel_1-A / panel_2"

python3 - main.oxoflow .phase3-p1-mut-panel.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old = "grep -Eq '^[A-Za-z0-9_-]+$'"
new = "grep -Eq '^[A-Za-z0-9._-]+$'"
assert text.count(old) == 1, f"expected one panel charset regex, found {text.count(old)}"
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
rm -rf .oxo-flow
if ! "$OXO" run .phase3-p1-mut-panel.oxoflow --samples first:1 -t config_guard \
    run_targeted_sequencing=true "target_panels_manifest=$TMPDIR_TEST/p1-panel-dotted.tsv" \
    > "$TMPDIR_TEST/p1-mut-panel.log" 2>&1; then
    cat "$TMPDIR_TEST/p1-mut-panel.log" >&2
    fail "P2-5 mutation self-test: restoring the dot regex did not accept a dotted panel"
fi

echo "==> audit 2026-12-31 P2-7: methurator sorted-alignment BAM fallbacks"
make_stub "$TMPDIR_TEST/p1-methurator-stub" <<'STUB'
#!/usr/bin/env bash
printf 'methurator %s\n' "$*" >> "${STUB_LOG:?}"
bam=$2
if [ ! -f "$bam" ]; then echo "methurator: missing BAM $bam" >&2; exit 1; fi
printf -- '- minimum_coverage: 1\n  reads: 100\n  asymptote(1000t): 0.5\n  data:\n' > methurator_summary.yml
STUB
for a in bwameth bwamem bwamem3; do
    make_variant ".phase3-p1-methurator-$a.oxoflow" "aligner=$a" skip_deduplication=true run_methurator=true
    expanded_instance methurator_gtestimator methurator_gtestimator_cohort_S1 \
        ".phase3-p1-methurator-$a.oxoflow" "$TMPDIR_TEST/p1-methurator-$a.sh"
    SB="$TMPDIR_TEST/p1-methurator-$a-sb"
    mkdir -p "$SB/results/$a/alignments" "$SB/refs/FastaRef" \
        "$SB/results/methurator/summaries" "$SB/stubs"
    printf 'ALIGN\n' > "$SB/results/$a/alignments/S1.sorted.bam"
    printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
    cp "$TMPDIR_TEST/p1-methurator-stub" "$SB/stubs/methurator"
    chmod +x "$SB/stubs/methurator"
    ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
        bash "$TMPDIR_TEST/p1-methurator-$a.sh" ) > "$TMPDIR_TEST/p1-methurator-$a.log" 2>&1 \
        || { cat "$TMPDIR_TEST/p1-methurator-$a.log" >&2; fail "methurator $a sorted-alignment fallback failed"; }
    grep -q "results/$a/alignments/S1.sorted.bam" "$SB/calls.log" \
        || fail "methurator $a did not use the sorted alignment BAM fallback"
    [ -f "$SB/results/methurator/summaries/S1.yml" ] \
        || fail "methurator $a did not publish the summary YAML"
done

make_variant .phase3-p1-methurator-rrbs.oxoflow aligner=bwamem3 rrbs=true run_methurator=true
expanded_instance methurator_gtestimator methurator_gtestimator_cohort_S1 \
    .phase3-p1-methurator-rrbs.oxoflow "$TMPDIR_TEST/p1-methurator-rrbs.sh"
SB="$TMPDIR_TEST/p1-methurator-rrbs-sb"
mkdir -p "$SB/results/bwamem3/alignments" "$SB/refs/FastaRef" \
    "$SB/results/methurator/summaries" "$SB/stubs"
printf 'ALIGN\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
cp "$TMPDIR_TEST/p1-methurator-stub" "$SB/stubs/methurator"
chmod +x "$SB/stubs/methurator"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/p1-methurator-rrbs.sh" ) > "$TMPDIR_TEST/p1-methurator-rrbs.log" 2>&1 \
    || { cat "$TMPDIR_TEST/p1-methurator-rrbs.log" >&2; fail "methurator rrbs sorted-alignment fallback failed"; }
grep -q "results/bwamem3/alignments/S1.sorted.bam" "$SB/calls.log" \
    || fail "methurator rrbs did not use the sorted alignment BAM fallback"

make_variant .phase3-p1-methurator-b3.oxoflow aligner=bwamem3 run_methurator=true
expanded_instance methurator_gtestimator methurator_gtestimator_cohort_S1 \
    .phase3-p1-methurator-b3.oxoflow "$TMPDIR_TEST/p1-methurator-b3.sh"
SB="$TMPDIR_TEST/p1-methurator-b3-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/bwamem3/alignments" \
    "$SB/refs/FastaRef" "$SB/results/methurator/summaries" "$SB/stubs"
printf 'DEDUP\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'ALIGN\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
cp "$TMPDIR_TEST/p1-methurator-stub" "$SB/stubs/methurator"
chmod +x "$SB/stubs/methurator"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/p1-methurator-b3.sh" ) > "$TMPDIR_TEST/p1-methurator-b3.log" 2>&1 \
    || { cat "$TMPDIR_TEST/p1-methurator-b3.log" >&2; fail "methurator bwamem3 dedup shell failed"; }
grep -q "results/bwamem3/deduplicated/S1.markdup.sorted.bam" "$SB/calls.log" \
    || fail "methurator did not prefer the deduplicated BAM when both exist"
if grep -q "results/bwamem3/alignments/S1.sorted.bam" "$SB/calls.log"; then
    fail "methurator chose the alignment BAM when the deduplicated BAM exists"
fi
python3 - .phase3-p1-methurator-b3.oxoflow .phase3-p1-mut-methurator.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "methurator_gtestimator"$', part, re.M):
        continue
    old = 'for cand in "{input[0]}" "{input[2]}" "{input[4]}" "{input[6]}" "{input[3]}" "{input[5]}" "{input[7]}"; do'
    new = 'for cand in "{input[0]}" "{input[2]}" "{input[4]}" "{input[6]}"; do'
    assert old in part, "methurator candidate list not found"
    parts[i] = part.replace(old, new)
    found += 1
assert found == 1, f"methurator_gtestimator found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance methurator_gtestimator methurator_gtestimator_cohort_S1 \
    .phase3-p1-mut-methurator.oxoflow "$TMPDIR_TEST/p1-mut-methurator.sh"
SB="$TMPDIR_TEST/p1-mut-methurator-sb"
mkdir -p "$SB/results/bwamem3/alignments" "$SB/refs/FastaRef" \
    "$SB/results/methurator/summaries" "$SB/stubs"
printf 'ALIGN\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
cp "$TMPDIR_TEST/p1-methurator-stub" "$SB/stubs/methurator"
chmod +x "$SB/stubs/methurator"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/p1-mut-methurator.sh" ) > "$TMPDIR_TEST/p1-mut-methurator.log" 2>&1; then
    fail "P2-7 mutation self-test: dropping the sorted fallbacks still succeeded"
fi
grep -q 'found no final BAM' "$TMPDIR_TEST/p1-mut-methurator.log" \
    || fail "P2-7 mutation self-test: missing final BAM error lacks detail"

echo "==> audit 2026-12-31 P2-8: Bismark preseq uses the pre-deduplication sorted alignment BAM"
make_variant .phase3-p1-preseq-bis.oxoflow run_preseq=true
"$OXO" dry-run .phase3-p1-preseq-bis.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-preseq-bis.plan" 2>&1
assert_runs "$TMPDIR_TEST/p1-preseq-bis.plan" samtools_sort_preseq \
    "run_preseq=true aligner=bismark did not plan samtools_sort_preseq"
assert_runs "$TMPDIR_TEST/p1-preseq-bis.plan" preseq_lcextrap \
    "run_preseq=true aligner=bismark did not plan preseq_lcextrap"
make_variant .phase3-p1-preseq-bis-skip.oxoflow run_preseq=true skip_deduplication=true
"$OXO" dry-run .phase3-p1-preseq-bis-skip.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-preseq-bis-skip.plan" 2>&1
p1_assert_off "$TMPDIR_TEST/p1-preseq-bis-skip.plan" samtools_sort_preseq \
    "skip_deduplication=true still planned samtools_sort_preseq"
assert_runs "$TMPDIR_TEST/p1-preseq-bis-skip.plan" preseq_lcextrap \
    "skip_deduplication=true did not plan preseq_lcextrap"
make_variant .phase3-p1-preseq-bis-rrbs.oxoflow run_preseq=true rrbs=true
"$OXO" dry-run .phase3-p1-preseq-bis-rrbs.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-preseq-bis-rrbs.plan" 2>&1
p1_assert_off "$TMPDIR_TEST/p1-preseq-bis-rrbs.plan" samtools_sort_preseq \
    "rrbs without with_umi still planned samtools_sort_preseq"
make_variant .phase3-p1-preseq-bis-rrbs-umi.oxoflow run_preseq=true rrbs=true with_umi=true
"$OXO" dry-run .phase3-p1-preseq-bis-rrbs-umi.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-preseq-bis-rrbs-umi.plan" 2>&1
assert_runs "$TMPDIR_TEST/p1-preseq-bis-rrbs-umi.plan" samtools_sort_preseq \
    "rrbs with with_umi did not plan samtools_sort_preseq"
make_variant .phase3-p1-preseq-hisat.oxoflow run_preseq=true aligner=bismark_hisat
"$OXO" dry-run .phase3-p1-preseq-hisat.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-preseq-hisat.plan" 2>&1
assert_runs "$TMPDIR_TEST/p1-preseq-hisat.plan" samtools_sort_preseq \
    "run_preseq=true aligner=bismark_hisat did not plan samtools_sort_preseq"
make_variant .phase3-p1-preseq-off.oxoflow run_preseq=false
"$OXO" dry-run .phase3-p1-preseq-off.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-preseq-off.plan" 2>&1
p1_assert_off "$TMPDIR_TEST/p1-preseq-off.plan" samtools_sort_preseq \
    "run_preseq=false planned samtools_sort_preseq"
p1_assert_off "$TMPDIR_TEST/p1-preseq-off.plan" preseq_lcextrap \
    "run_preseq=false planned preseq_lcextrap"
for a in bwameth bwamem bwamem3; do
    make_variant ".phase3-p1-preseq-$a.oxoflow" run_preseq=true "aligner=$a"
    "$OXO" dry-run ".phase3-p1-preseq-$a.oxoflow" --samples first:1 \
        > "$TMPDIR_TEST/p1-preseq-$a.plan" 2>&1
    p1_assert_off "$TMPDIR_TEST/p1-preseq-$a.plan" samtools_sort_preseq \
        "run_preseq=true aligner=$a planned the Bismark preseq sort rule"
done

expanded_instance samtools_sort_preseq samtools_sort_preseq_cohort_S1 \
    .phase3-p1-preseq-bis.oxoflow "$TMPDIR_TEST/p1-presort.sh"
SB="$TMPDIR_TEST/p1-presort-sb"
mkdir -p "$SB/results/bismark/alignments" "$SB/stubs" "$SB/tmp"
printf 'ALIGNRAW\n' > "$SB/results/bismark/alignments/S1_1_val_1_bismark_bt2_pe.bam"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected samtools failure" >&2; exit 1; fi
case "$1" in
    cat)
        last=""
        for arg in "$@"; do last=$arg; done
        cat "$last"
        ;;
    sort)
        out=""; prev=""
        for arg in "$@"; do
            if [ "$prev" = "-o" ]; then out=$arg; fi
            prev=$arg
        done
        [ -n "$out" ] || { echo "no -o output" >&2; exit 1; }
        if [ "${STUB_EMPTY:-0}" = 1 ]; then cat > /dev/null; : > "$out"; else cat > "$out"; fi
        ;;
    *)
        echo "unexpected samtools subcommand: $1" >&2
        exit 1
        ;;
esac
STUB
chmod +x "$SB/stubs/samtools"
OUT="$SB/results/bismark/alignments/S1.preseq.sorted.bam"
printf 'stale\n' > "$OUT"
bc_run_shell "$SB" "$TMPDIR_TEST/p1-presort.sh" "$SB/success.log" \
    || { sed -n '1,160p' "$SB/success.log" >&2; fail "samtools_sort_preseq shell failed"; }
grep -q '^samtools cat results/bismark/alignments/S1_1_val_1_bismark_bt2_pe.bam$' "$SB/calls.log" \
    || fail "samtools_sort_preseq did not sort the paired-end raw alignment BAM"
grep -qE '^samtools sort -T .+/samtools_sort_preseq\.S1\.[A-Za-z0-9]+/S1\.preseq\.sorted --threads 6 -o .+/samtools_sort_preseq\.S1\.[A-Za-z0-9]+/S1\.preseq\.sorted\.bam -$' \
    "$SB/calls.log" || fail "samtools_sort_preseq did not run the upstream samtools sort command"
grep -qx 'ALIGNRAW' "$OUT" || fail "samtools_sort_preseq did not publish the sorted alignment BAM"
bc_assert_scratch_clean "$SB" "samtools_sort_preseq"

printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/p1-presort.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "samtools_sort_preseq accepted a failing samtools"
fi
grep -q 'samtools sort preseq failed for sample S1' "$SB/fail.log" \
    || fail "samtools_sort_preseq failure error lacks detail"
[ ! -e "$OUT" ] || fail "samtools_sort_preseq left a stale output after failure"
bc_assert_scratch_clean "$SB" "samtools_sort_preseq failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/p1-presort.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "samtools_sort_preseq accepted an empty BAM"
fi
grep -q 'samtools sort preseq wrote no BAM for sample S1' "$SB/empty.log" \
    || fail "samtools_sort_preseq empty-output error lacks detail"
[ ! -e "$OUT" ] || fail "samtools_sort_preseq published an empty BAM"
bc_assert_scratch_clean "$SB" "samtools_sort_preseq empty"

make_se_variant .phase3-p1-preseq-se.oxoflow run_preseq=true
expanded_instance samtools_sort_preseq samtools_sort_preseq_cohort_S3 \
    .phase3-p1-preseq-se.oxoflow "$TMPDIR_TEST/p1-presort-se.sh"
SB="$TMPDIR_TEST/p1-presort-se-sb"
mkdir -p "$SB/results/bismark/alignments" "$SB/stubs" "$SB/tmp"
printf 'SEALIGN\n' > "$SB/results/bismark/alignments/S3_trimmed_bismark_bt2.bam"
cp "$TMPDIR_TEST/p1-presort-sb/stubs/samtools" "$SB/stubs/samtools"
chmod +x "$SB/stubs/samtools"
bc_run_shell "$SB" "$TMPDIR_TEST/p1-presort-se.sh" "$SB/success.log" \
    || { sed -n '1,160p' "$SB/success.log" >&2; fail "samtools_sort_preseq SE shell failed"; }
grep -q '^samtools cat results/bismark/alignments/S3_trimmed_bismark_bt2.bam$' "$SB/calls.log" \
    || fail "samtools_sort_preseq SE did not sort the single-end raw alignment BAM"
grep -qx 'SEALIGN' "$SB/results/bismark/alignments/S3.preseq.sorted.bam" \
    || fail "samtools_sort_preseq SE did not publish the sorted alignment BAM"
bc_assert_scratch_clean "$SB" "samtools_sort_preseq SE"

expanded_instance preseq_lcextrap preseq_lcextrap_cohort_S1 \
    .phase3-p1-preseq-bis.oxoflow "$TMPDIR_TEST/p1-preseq-bis.sh"
SB="$TMPDIR_TEST/p1-preseq-bis-sb"
mkdir -p "$SB/results/bismark/alignments" "$SB/results/bismark/deduplicated" \
    "$SB/stubs" "$SB/tmp"
printf 'PRESORT\n' > "$SB/results/bismark/alignments/S1.preseq.sorted.bam"
printf 'DEDUP\n' > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
bc_write_preseq_stub "$SB/stubs/preseq"
chmod +x "$SB/stubs/preseq"
SB_CALLS="$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/p1-preseq-bis.sh" "$SB/success.log" \
    || { sed -n '1,160p' "$SB/success.log" >&2; fail "preseq_lcextrap pre-dedup shell failed"; }
grep -qE '^preseq lc_extrap -verbose -bam -pe -output .+ results/bismark/alignments/S1\.preseq\.sorted\.bam$' \
    "$SB_CALLS" || fail "preseq_lcextrap did not prefer the pre-deduplication sorted alignment BAM"
bc_assert_scratch_clean "$SB" "preseq_lcextrap pre-dedup"
rm -f "$SB/results/bismark/alignments/S1.preseq.sorted.bam" "$SB_CALLS"
bc_run_shell "$SB" "$TMPDIR_TEST/p1-preseq-bis.sh" "$SB/fallback.log" \
    || { sed -n '1,160p' "$SB/fallback.log" >&2; fail "preseq_lcextrap skip-dedup fallback shell failed"; }
grep -qE '^preseq lc_extrap -verbose -bam -pe -output .+ results/bismark/deduplicated/S1\.deduplicated\.sorted\.bam$' \
    "$SB_CALLS" || fail "preseq_lcextrap did not fall back to the final sorted BAM"

python3 - .phase3-p1-preseq-bis.oxoflow .phase3-p1-mut-preseq-sel.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "preseq_lcextrap"$', part, re.M):
        continue
    old = 'bam="{input[0]}"\nif [ ! -f "$bam" ]; then bam="{input[1]}"; fi'
    new = 'bam="{input[1]}"\nif [ ! -f "$bam" ]; then bam="{input[0]}"; fi'
    assert old in part, "preseq_lcextrap selection block not found"
    parts[i] = part.replace(old, new)
    found += 1
assert found == 1, f"preseq_lcextrap found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance preseq_lcextrap preseq_lcextrap_cohort_S1 .phase3-p1-mut-preseq-sel.oxoflow \
    "$TMPDIR_TEST/p1-mut-preseq-sel.sh"
SB="$TMPDIR_TEST/p1-mut-preseq-sel-sb"
mkdir -p "$SB/results/bismark/alignments" "$SB/results/bismark/deduplicated" \
    "$SB/stubs" "$SB/tmp"
printf 'PRESORT\n' > "$SB/results/bismark/alignments/S1.preseq.sorted.bam"
printf 'DEDUP\n' > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
bc_write_preseq_stub "$SB/stubs/preseq"
chmod +x "$SB/stubs/preseq"
bc_run_shell "$SB" "$TMPDIR_TEST/p1-mut-preseq-sel.sh" "$SB/mut.log" \
    || { sed -n '1,160p' "$SB/mut.log" >&2; fail "P2-8 selection mutation shell failed"; }
grep -qE '^preseq lc_extrap -verbose -bam -pe -output .+ results/bismark/deduplicated/S1\.deduplicated\.sorted\.bam$' \
    "$SB/calls.log" || fail "P2-8 selection mutation self-test did not expose the dedup-BAM selection"

python3 - .phase3-p1-preseq-bis.oxoflow .phase3-p1-mut-preseq-when.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "samtools_sort_preseq"$', part, re.M):
        continue
    new_part, n = re.subn(r'(?m)^when = ".*"$', 'when = "false"', part, count=1)
    assert n == 1, "samtools_sort_preseq when not found"
    parts[i] = new_part
    found += 1
assert found == 1, f"samtools_sort_preseq found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
"$OXO" dry-run .phase3-p1-mut-preseq-when.oxoflow --samples first:1 \
    > "$TMPDIR_TEST/p1-mut-preseq-when.plan" 2>&1
if plan_rule_state "$TMPDIR_TEST/p1-mut-preseq-when.plan" samtools_sort_preseq "run:"; then
    fail "P2-8 when mutation self-test: disabling the rule still planned it"
fi

echo "==> audit 2026-12-31 static guards"
python3 - <<'PY'
import re

text = open("main.oxoflow", encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
rules = {}
for block in parts[1:]:
    name = re.search(r'^name = "([^"]+)"$', block, re.M)
    if name:
        rules[name.group(1)] = block

for name in ("methyldackel_extract", "methyldackel_extract_allcontexts",
             "methyldackel_extract_methylkit",
             "methyldackel_extract_methylkit_allcontexts", "methyldackel_mbias"):
    when = re.search(r'^when = "(.*)"$', rules[name], re.M).group(1)
    assert '!(config.taps || config.illumina_5base)' in when, f"{name}: 5-base not excluded"
    assert 'config.aligner == \\"bwameth\\"' in when, f"{name}: not gated on bwameth"

guard = rules["config_guard"]
assert "five_prime_clip=false" in guard
assert 'for option in non_directional pbat zymo single_cell rrbs nomeseq em_seq accel local_alignment relax_mismatches with_umi; do' in guard
assert 'with_umi) value="${OXO_CFG_WITH_UMI}" ;;' in guard
assert "if [ \"${OXO_CFG_WITH_UMI}\" = \"true\" ] && [ \"${OXO_CFG_ALIGNER}\" = \"bwamem3\" ]" in guard
assert "5' clipping" in guard
for key in ("OXO_CFG_CLIP_R1", "OXO_CFG_CLIP_R2", "OXO_CFG_SKIP_TRIMMING",
            "OXO_CFG_SKIP_TRIMMING_PRESETS"):
    assert re.search(r'^' + key + r' = ', guard, re.M), f"config_guard missing envvars {key}"
assert "grep -Eq '^[A-Za-z0-9_-]+$'" in guard
assert "grep -Eq '^[A-Za-z0-9._-]+$'" not in guard

r2sum = rules["rastair2_summary"]
assert 'OXO_CFG_CONTROL_CONTIGS = "{config.control_contigs}"' in r2sum
assert 'control_args=(-c "${OXO_CFG_CONTROL_CONTIGS}")' in r2sum
assert '-n rastair2 ${control_args[@]+"${control_args[@]}"} --' in r2sum

meth = rules["methurator_gtestimator"]
assert 'for cand in "{input[0]}" "{input[2]}" "{input[4]}" "{input[6]}" "{input[3]}" "{input[5]}" "{input[7]}"; do' in meth

sortp = rules["samtools_sort_preseq"]
assert "config.run_preseq && (config.aligner == \\\"bismark\\\" || config.aligner == \\\"bismark_hisat\\\")" in sortp
assert "!(config.skip_deduplication || (config.rrbs && !config.with_umi))" in sortp
assert 'output = ["{config.out_dir}/bismark/alignments/{sample}.preseq.sorted.bam"]' in sortp
preseq = rules["preseq_lcextrap"]
assert '"results' not in preseq
assert '"{config.out_dir}/bismark/alignments/{sample}.preseq.sorted.bam"' in preseq
assert '"{config.out_dir}/bismark/deduplicated/{sample}.deduplicated.sorted.bam"' in preseq
assert 'optional = "any"' in preseq

readme = open("README.md", encoding="utf-8").read()
assert "the port still uses the final (deduplicated) BAM" not in readme
assert "39. **Preseq pre-deduplication BAM publication**" in readme
assert "`[A-Za-z0-9._-]`" not in readme
print("audit 2026-12-31 static guards: OK")
PY

echo "==> audit 2026-12-31 P1/P2 tests passed"
