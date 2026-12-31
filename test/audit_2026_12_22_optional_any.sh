# Audit 2026-12-21 follow-up: executed branch tests for the rules that
# oxo-flow 0.38 reports as [skip: optional inputs missing] in dry-run on a
# clean tree (engine issue #1667: plan-time optional="any" evaluation only
# checks files on disk, while execution-time re-evaluation still runs the
# rule when its declared producers are in the plan).
#
# run.sh detects the engine behavior once (ENGINE_OPTIONAL_ANY_SKIP) and
# accepts the optional-missing plan state only for declared optional="any"
# rules, printing each note. This file (a) pins the exact optional-missing
# skip set for the default/cytosine_report/nomeseq/bwameth/bwamem3 plans so
# a new unexpected skip fails, and (b) executes the plan-skipped rule shells
# it covers (including the reg-h1-bwamem and methylsieve branches) with
# deterministic stubs so the branches remain covered even where the plan
# line is skipped; the other plan-skipped rules are executed by
# test/audit_fixes.sh, test/g4_audit_fixes.sh and test/run.sh.
#
# Sourced from test/run.sh: uses fail, make_variant, expanded_instance,
# make_stub, TMPDIR_TEST and the plan files already produced by run.sh.

check_optional_skip_set() {
    local file=$1 expected=$2
    local actual
    actual=$(grep -E '\[skip: optional inputs missing\]' "$file" 2>/dev/null \
        | sed -E 's/^[[:space:]]*[0-9]+\. //; s/[[:space:]]+\[.*//' \
        | sort | tr '\n' ' ') || true
    [ "$actual" = "$expected" ] \
        || fail "$(basename "$file"): optional-missing skip set '$actual' != expected '$expected'"
}

if [ "$ENGINE_OPTIONAL_ANY_SKIP" = 1 ]; then
    check_optional_skip_set "$TMPDIR_TEST/default.txt" \
        "bismark_summary multiqc samtools_sort_cohort_S1 "
    check_optional_skip_set "$TMPDIR_TEST/cyt.txt" \
        "bismark_coverage2cytosine_cohort_S1 bismark_summary multiqc samtools_sort_cohort_S1 "
    check_optional_skip_set "$TMPDIR_TEST/nome.txt" \
        "bismark_coverage2cytosine_nomeseq_cohort_S1 bismark_summary multiqc samtools_sort_cohort_S1 "
    check_optional_skip_set "$TMPDIR_TEST/bwameth.txt" \
        "multiqc_bwameth samtools_flagstat_cohort_S1 samtools_stats_cohort_S1 "
    check_optional_skip_set "$TMPDIR_TEST/bwamem3.txt" \
        "methyldackel_extract_bwamem3_cohort_S1 methyldackel_mbias_bwamem3_cohort_S1 multiqc_bwamem3 samtools_flagstat_bwamem3_cohort_S1 samtools_idxstats_bwamem3_cohort_S1 samtools_stats_bwamem3_cohort_S1 "
else
    for plan in default.txt cyt.txt nome.txt bwameth.txt bwamem3.txt; do
        if grep -q '\[skip: optional inputs missing\]' "$TMPDIR_TEST/$plan" 2>/dev/null; then
            fail "$plan unexpectedly reports optional-missing skips on an engine without the #1667 plan behavior"
        fi
    done
fi

echo "==> executed optional-any branch: samtools_sort (Bismark PE, rerun and failure)"
make_variant .phase3-audit-opt-sort.oxoflow
expanded_instance samtools_sort samtools_sort_cohort_S1 .phase3-audit-opt-sort.oxoflow \
    "$TMPDIR_TEST/opt-sort.sh"
SB="$TMPDIR_TEST/opt-sort-sb"
mkdir -p "$SB/results/bismark/deduplicated" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bismark/deduplicated/S1_1_val_1_bismark_bt2_pe.deduplicated.bam"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "${STUB_LOG:?}"
case "$1" in
    cat)
        [ "${STUB_FAIL:-0}" = 1 ] && { echo "injected cat failure" >&2; exit 1; }
        printf 'CAT-BAM\n'
        ;;
    sort)
        if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected sort failure" >&2; exit 1; fi
        out=""; args=("$@")
        for ((i = 0; i < ${#args[@]}; i++)); do
            [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}
        done
        cat > /dev/null
        [ -n "$out" ] || { echo "no -o path" >&2; exit 1; }
        [ "${STUB_OMIT:-0}" = 1 ] && exit 0
        printf 'SORTED-%s\n' "${STUB_TAG:-v1}" > "$out"
        ;;
    *) echo "unexpected samtools subcommand: $1" >&2; exit 1 ;;
esac
STUB
SORT_OUT="$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/opt-sort.sh" ) \
    > "$TMPDIR_TEST/opt-sort.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-sort.log" >&2; fail "samtools_sort shell failed"; }
grep -qFx 'SORTED-v1' "$SORT_OUT" || fail "samtools_sort did not publish the sorted BAM"
grep -q '^samtools cat .*S1_1_val_1_bismark_bt2_pe.deduplicated.bam' "$SB/calls.log" \
    || fail "samtools_sort did not sort the deduplicated Bismark PE BAM"
grep -q '^samtools sort ' "$SB/calls.log" || fail "samtools_sort did not invoke samtools sort"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=v2 bash "$TMPDIR_TEST/opt-sort.sh" ) \
    > "$TMPDIR_TEST/opt-sort-rerun.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-sort-rerun.log" >&2; fail "samtools_sort rerun failed"; }
grep -qFx 'SORTED-v2' "$SORT_OUT" || fail "samtools_sort rerun did not replace the published BAM"
rm -f "$SORT_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-sort.sh" ) > "$TMPDIR_TEST/opt-sort-fail.log" 2>&1; then
    fail "samtools_sort masked a failing samtools cat/sort pipeline"
fi
[ ! -e "$SORT_OUT" ] || fail "samtools_sort published a BAM after a failed pipeline"
grep -q 'samtools cat/sort failed for sample S1' "$TMPDIR_TEST/opt-sort-fail.log" \
    || fail "samtools_sort failure error lacks detail"
rm -f "$SORT_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=1 \
    bash "$TMPDIR_TEST/opt-sort.sh" ) > "$TMPDIR_TEST/opt-sort-omit.log" 2>&1; then
    fail "samtools_sort accepted a run that wrote no BAM"
fi
[ ! -e "$SORT_OUT" ] || fail "samtools_sort published a missing BAM"
grep -q 'samtools sort wrote no BAM for sample S1' "$TMPDIR_TEST/opt-sort-omit.log" \
    || fail "samtools_sort missing-output error lacks detail"

echo "==> executed optional-any branch: bismark_coverage2cytosine (PE report + failure)"
make_variant .phase3-audit-opt-cyt.oxoflow cytosine_report=true
expanded_instance bismark_coverage2cytosine bismark_coverage2cytosine_cohort_S1 \
    .phase3-audit-opt-cyt.oxoflow "$TMPDIR_TEST/opt-cyt.sh"
SB="$TMPDIR_TEST/opt-cyt-sb"
mkdir -p "$SB/results/bismark/methylation_calls/methylation_coverage" \
    "$SB/refs/BismarkIndex" \
    "$SB/results/bismark/coverage2cytosine/reports" \
    "$SB/results/bismark/coverage2cytosine/summaries" "$SB/stubs"
printf 'COV\n' > "$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
printf 'GENOME\n' > "$SB/refs/BismarkIndex/reference.fa"
make_stub "$SB/stubs/coverage2cytosine" <<'STUB'
#!/usr/bin/env bash
printf 'coverage2cytosine %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected coverage2cytosine failure" >&2; exit 1; fi
out=""; nome=0; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--output" ] && out=${args[$((i + 1))]}
    [ "${args[$i]}" = "--nome-seq" ] && nome=1
done
[ -n "$out" ] || { echo "no --output" >&2; exit 1; }
omit=${STUB_OMIT:-}
if [ "$omit" != "CpG" ]; then
    printf 'CpG report %s\n' "${STUB_TAG:-v1}" > "${out}.CpG_report.txt.gz"
fi
printf 'context summary %s\n' "${STUB_TAG:-v1}" > "${out}.cytosine_context_summary.txt"
if [ "$nome" = 1 ]; then
    [ "$omit" != "NOMeCpG" ] && printf 'NOMe CpG\n' > "${out}.NOMe.CpG_report.txt.gz"
    [ "$omit" != "NOMeGpC" ] && printf 'NOMe GpC\n' > "${out}.NOMe.GpC_report.txt.gz"
    [ "$omit" != "NOMeCpGcov" ] && printf 'NOMe CpG cov\n' > "${out}.NOMe.CpG.cov.gz"
    [ "$omit" != "NOMeGpCcov" ] && printf 'NOMe GpC cov\n' > "${out}.NOMe.GpC.cov.gz"
fi
STUB
CYT_OUT="$SB/results/bismark/coverage2cytosine/reports/S1.CpG_report.txt.gz"
CYT_SUM="$SB/results/bismark/coverage2cytosine/summaries/S1.cytosine_context_summary.txt"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/opt-cyt.sh" ) \
    > "$TMPDIR_TEST/opt-cyt.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-cyt.log" >&2; fail "bismark_coverage2cytosine shell failed"; }
grep -qFx 'CpG report v1' "$CYT_OUT" || fail "bismark_coverage2cytosine did not publish the CpG report"
grep -qFx 'context summary v1' "$CYT_SUM" || fail "bismark_coverage2cytosine did not publish the context summary"
grep -q -- '--gzip' "$SB/calls.log" || fail "bismark_coverage2cytosine did not pass --gzip"
grep -q -- '--genome refs/BismarkIndex' "$SB/calls.log" \
    || fail "bismark_coverage2cytosine did not use the BismarkIndex genome"
if grep -q -- '--nome-seq' "$SB/calls.log"; then
    fail "bismark_coverage2cytosine (base) unexpectedly passed --nome-seq"
fi
rm -f "$CYT_OUT" "$CYT_SUM"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-cyt.sh" ) > "$TMPDIR_TEST/opt-cyt-fail.log" 2>&1; then
    fail "bismark_coverage2cytosine masked a failing coverage2cytosine"
fi
[ ! -e "$CYT_OUT" ] && [ ! -e "$CYT_SUM" ] \
    || fail "bismark_coverage2cytosine published outputs after a failed coverage2cytosine"
rm -f "$CYT_OUT" "$CYT_SUM"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=CpG \
    bash "$TMPDIR_TEST/opt-cyt.sh" ) > "$TMPDIR_TEST/opt-cyt-omit.log" 2>&1; then
    fail "bismark_coverage2cytosine accepted a run that wrote no CpG report"
fi
[ ! -e "$CYT_OUT" ] || fail "bismark_coverage2cytosine published a missing CpG report"

echo "==> executed optional-any branch: bismark_coverage2cytosine_nomeseq (CpG/GpC, rerun, failure, missing output)"
make_variant .phase3-audit-opt-nome.oxoflow nomeseq=true
expanded_instance bismark_coverage2cytosine_nomeseq bismark_coverage2cytosine_nomeseq_cohort_S1 \
    .phase3-audit-opt-nome.oxoflow "$TMPDIR_TEST/opt-nome.sh"
SB="$TMPDIR_TEST/opt-nome-sb"
mkdir -p "$SB/results/bismark/methylation_calls/methylation_coverage" \
    "$SB/refs/BismarkIndex" \
    "$SB/results/bismark/coverage2cytosine/reports" \
    "$SB/results/bismark/coverage2cytosine/coverage" \
    "$SB/results/bismark/coverage2cytosine/summaries" "$SB/stubs"
printf 'COV\n' > "$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
printf 'GENOME\n' > "$SB/refs/BismarkIndex/reference.fa"
make_stub "$SB/stubs/coverage2cytosine" <<'STUB'
#!/usr/bin/env bash
printf 'coverage2cytosine %s\n' "$*" >> "${STUB_LOG:?}"
out=""; nome=0; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--output" ] && out=${args[$((i + 1))]}
    [ "${args[$i]}" = "--nome-seq" ] && nome=1
done
[ -n "$out" ] || { echo "no --output" >&2; exit 1; }
omit=${STUB_OMIT:-}
if [ "${STUB_FAIL:-0}" = 1 ]; then
    [ "$omit" != "NOMeCpG" ] && printf 'chr1\t500\t+\t1\t1\tPARTIAL\n' > "${out}.NOMe.CpG_report.txt.gz"
    [ "$omit" != "NOMeGpC" ] && printf 'chr1\t600\t-\t2\t0\tPARTIAL\n' > "${out}.NOMe.GpC_report.txt.gz"
    [ "$omit" != "NOMeCpGcov" ] && printf 'chr1\t500\t+\t1\t1\t5\n' > "${out}.NOMe.CpG.cov.gz"
    [ "$omit" != "NOMeGpCcov" ] && printf 'chr1\t600\t-\t2\t0\t5\n' > "${out}.NOMe.GpC.cov.gz"
    printf 'NOMe context summary PARTIAL\n' > "${out}.cytosine_context_summary.txt"
    echo "injected coverage2cytosine failure" >&2
    exit 1
fi
[ "$omit" != "NOMeCpG" ] && printf 'chr1\t500\t+\t1\t1\t%s\n' "${STUB_TAG:-v1}" > "${out}.NOMe.CpG_report.txt.gz"
[ "$omit" != "NOMeGpC" ] && printf 'chr1\t600\t-\t2\t0\t%s\n' "${STUB_TAG:-v1}" > "${out}.NOMe.GpC_report.txt.gz"
[ "$omit" != "NOMeCpGcov" ] && printf 'chr1\t500\t+\t1\t1\t5\n' > "${out}.NOMe.CpG.cov.gz"
[ "$omit" != "NOMeGpCcov" ] && printf 'chr1\t600\t-\t2\t0\t5\n' > "${out}.NOMe.GpC.cov.gz"
printf 'NOMe context summary %s\n' "${STUB_TAG:-v1}" > "${out}.cytosine_context_summary.txt"
STUB
NOME_CPG="$SB/results/bismark/coverage2cytosine/reports/S1.NOMe.CpG_report.txt.gz"
NOME_GPC="$SB/results/bismark/coverage2cytosine/reports/S1.NOMe.GpC_report.txt.gz"
NOME_CPGC="$SB/results/bismark/coverage2cytosine/coverage/S1.NOMe.CpG.cov.gz"
NOME_GPCC="$SB/results/bismark/coverage2cytosine/coverage/S1.NOMe.GpC.cov.gz"
NOME_SUM="$SB/results/bismark/coverage2cytosine/summaries/S1.cytosine_context_summary.txt"
for f in "$NOME_CPG" "$NOME_GPC" "$NOME_CPGC" "$NOME_GPCC" "$NOME_SUM"; do
    printf 'STALE\n' > "$f"
done
printf 'STALE-CWD\n' > "$SB/S1.NOMe.CpG_report.txt.gz"
printf 'STALE-CWD\n' > "$SB/S1.NOMe.GpC_report.txt.gz"
printf 'STALE-CWD\n' > "$SB/S1.NOMe.CpG.cov.gz"
printf 'STALE-CWD\n' > "$SB/S1.NOMe.GpC.cov.gz"
printf 'STALE-CWD\n' > "$SB/S1.cytosine_context_summary.txt"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/opt-nome.sh" ) \
    > "$TMPDIR_TEST/opt-nome.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-nome.log" >&2; fail "bismark_coverage2cytosine_nomeseq shell failed"; }
awk -F '\t' '$1 == "chr1" && $2 == 500 && $3 == "+" && $4 == 1 && $5 == 1 && $6 == "v1" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$NOME_CPG" || fail "bismark_coverage2cytosine_nomeseq did not replace the stale CpG report"
awk -F '\t' '$1 == "chr1" && $2 == 600 && $3 == "-" && $4 == 2 && $5 == 0 && $6 == "v1" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$NOME_GPC" || fail "bismark_coverage2cytosine_nomeseq did not replace the stale GpC report"
grep -qFx 'NOMe context summary v1' "$NOME_SUM" \
    || fail "bismark_coverage2cytosine_nomeseq did not replace the stale summary"
for f in "$NOME_CPG" "$NOME_GPC" "$NOME_CPGC" "$NOME_GPCC" "$NOME_SUM"; do
    [ -s "$f" ] || fail "bismark_coverage2cytosine_nomeseq did not publish $(basename "$f")"
    ! grep -q STALE "$f" || fail "bismark_coverage2cytosine_nomeseq left stale content in $(basename "$f")"
done
grep -q -- '--nome-seq' "$SB/calls.log" \
    || fail "bismark_coverage2cytosine_nomeseq did not pass --nome-seq"
grep -q -- '--gzip' "$SB/calls.log" || fail "nomeseq coverage2cytosine did not pass --gzip"
for f in "$SB/S1.NOMe.CpG_report.txt.gz" "$SB/S1.NOMe.GpC_report.txt.gz" \
    "$SB/S1.NOMe.CpG.cov.gz" "$SB/S1.NOMe.GpC.cov.gz" "$SB/S1.cytosine_context_summary.txt"; do
    [ ! -e "$f" ] || fail "bismark_coverage2cytosine_nomeseq left cwd output $(basename "$f")"
done
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=v2 \
    bash "$TMPDIR_TEST/opt-nome.sh" ) > "$TMPDIR_TEST/opt-nome-rerun.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-nome-rerun.log" >&2; fail "bismark_coverage2cytosine_nomeseq rerun failed"; }
awk -F '\t' '$6 == "v2" { ok = 1 } END { exit ok ? 0 : 1 }' "$NOME_CPG" \
    && awk -F '\t' '$6 == "v2" { ok = 1 } END { exit ok ? 0 : 1 }' "$NOME_GPC" \
    || fail "bismark_coverage2cytosine_nomeseq rerun did not replace the published reports"
rm -f "$NOME_CPG" "$NOME_GPC" "$NOME_CPGC" "$NOME_GPCC" "$NOME_SUM" \
    "$SB/S1.NOMe.CpG_report.txt.gz" "$SB/S1.NOMe.GpC_report.txt.gz" \
    "$SB/S1.NOMe.CpG.cov.gz" "$SB/S1.NOMe.GpC.cov.gz" "$SB/S1.cytosine_context_summary.txt"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-nome.sh" ) > "$TMPDIR_TEST/opt-nome-fail.log" 2>&1; then
    fail "bismark_coverage2cytosine_nomeseq masked a failing coverage2cytosine"
fi
grep -q 'coverage2cytosine --nome-seq failed for sample S1' "$TMPDIR_TEST/opt-nome-fail.log" \
    || fail "bismark_coverage2cytosine_nomeseq failure error lacks detail"
for f in "$NOME_CPG" "$NOME_GPC" "$NOME_CPGC" "$NOME_GPCC" "$NOME_SUM"; do
    [ ! -e "$f" ] || fail "bismark_coverage2cytosine_nomeseq published partial output $(basename "$f") after a failed coverage2cytosine"
done
rm -f "$SB/S1.NOMe.CpG_report.txt.gz" "$SB/S1.NOMe.GpC_report.txt.gz" \
    "$SB/S1.NOMe.CpG.cov.gz" "$SB/S1.NOMe.GpC.cov.gz" "$SB/S1.cytosine_context_summary.txt"
# Mutation: restoring the masked tool failure lets the failing tool's partial
# files be published; the failure assertion above catches that.
python3 - .phase3-audit-opt-nome.oxoflow .phase3-audit-mut-opt-nome.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = ' || { echo "error: coverage2cytosine --nome-seq failed for sample {sample}" >&2; exit 1; }'
assert old in s
open(sys.argv[2], "w").write(s.replace(old, " || true"))
PY
if cmp -s .phase3-audit-opt-nome.oxoflow .phase3-audit-mut-opt-nome.oxoflow; then
    fail "bismark_coverage2cytosine_nomeseq mutation did not change the workflow"
fi
expanded_instance bismark_coverage2cytosine_nomeseq bismark_coverage2cytosine_nomeseq_cohort_S1 \
    .phase3-audit-mut-opt-nome.oxoflow "$TMPDIR_TEST/opt-nome-mut.sh"
if ! ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-nome-mut.sh" ) > "$TMPDIR_TEST/opt-nome-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/opt-nome-mut.log" >&2
    fail "mutation self-test: the unguarded nomeseq shell unexpectedly failed"
fi
grep -q 'PARTIAL' "$NOME_CPG" \
    || fail "mutation self-test: the unguarded nomeseq shell did not publish partial output (test would not catch it)"
rm -f .phase3-audit-mut-opt-nome.oxoflow "$NOME_CPG" "$NOME_GPC" "$NOME_CPGC" "$NOME_GPCC" "$NOME_SUM" \
    "$SB/S1.NOMe.CpG_report.txt.gz" "$SB/S1.NOMe.GpC_report.txt.gz" \
    "$SB/S1.NOMe.CpG.cov.gz" "$SB/S1.NOMe.GpC.cov.gz" "$SB/S1.cytosine_context_summary.txt"
rm -rf "$SB/results/bismark/coverage2cytosine/reports"/* \
    "$SB/results/bismark/coverage2cytosine/coverage"/* \
    "$SB/results/bismark/coverage2cytosine/summaries"/*
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=NOMeGpCcov \
    bash "$TMPDIR_TEST/opt-nome.sh" ) > "$TMPDIR_TEST/opt-nome-omit.log" 2>&1; then
    fail "bismark_coverage2cytosine_nomeseq accepted a run missing a NOMe output"
fi
[ ! -e "$NOME_GPCC" ] || fail "bismark_coverage2cytosine_nomeseq published a missing GpC cov"
grep -q 'wrote no NOMe.GpC cov for sample S1' "$TMPDIR_TEST/opt-nome-omit.log" \
    || fail "bismark_coverage2cytosine_nomeseq missing-output error lacks detail"

run_samtools_metric_rule() {
    local rule=$1 variant=$2 bam_rel=$3 out_rel=$4 ref_required=$5
    local workflow=".phase3-audit-opt-$rule.oxoflow"
    local shell="$TMPDIR_TEST/opt-$rule.sh"
    local sb="$TMPDIR_TEST/opt-$rule-sb"
    local sub=${rule%%_*}
    [ "$rule" = "samtools_stats" ] && sub=stats
    [ "$rule" = "samtools_stats_bwamem3" ] && sub=stats
    [ "$rule" = "samtools_flagstat_bwamem3" ] && sub=flagstat
    make_variant "$workflow" "$variant"
    expanded_instance "$rule" "${rule}_cohort_S1" "$workflow" "$shell"
    mkdir -p "$(dirname "$sb/$bam_rel")" "$(dirname "$sb/$out_rel")" \
        "$sb/refs/FastaRef" "$sb/stubs"
    printf 'BAM\n' > "$sb/$bam_rel"
    printf 'BAI\n' > "$sb/$bam_rel.bai"
    printf '>chr1\nACGT\n' > "$sb/refs/FastaRef/reference.fa"
    printf 'chr1\t4\t7\t8\t9\n' > "$sb/refs/FastaRef/reference.fa.fai"
    make_stub "$sb/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected samtools failure" >&2; exit 1; fi
if [ "${STUB_EMPTY:-0}" = 1 ]; then exit 0; fi
case "$1" in
    stats) printf 'SN\traw total sequences:\t42\n' ;;
    flagstat) printf '42 + 0 in total (QC-passed reads + QC-failed reads)\n' ;;
    *) echo "unexpected samtools subcommand: $1" >&2; exit 1 ;;
esac
STUB
    ( cd "$sb" && PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" bash "$shell" ) \
        > "$TMPDIR_TEST/opt-$rule.log" 2>&1 \
        || { cat "$TMPDIR_TEST/opt-$rule.log" >&2; fail "$rule shell failed"; }
    [ -s "$sb/$out_rel" ] || fail "$rule did not publish its output"
    grep -q '42' "$sb/$out_rel" || fail "$rule did not publish the stub metric value"
    grep -q '^samtools ' "$sb/calls.log" || fail "$rule did not invoke samtools"
    grep -q "^samtools $sub " "$sb/calls.log" || fail "$rule did not invoke samtools $sub"
    if [ "$ref_required" = 1 ]; then
        grep -q -- '--reference ' "$sb/calls.log" || fail "$rule did not pass --reference"
    fi
    rm -f "$sb/$out_rel"
    if ( cd "$sb" && PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" STUB_FAIL=1 \
        bash "$shell" ) > "$TMPDIR_TEST/opt-$rule-fail.log" 2>&1; then
        fail "$rule masked a failing samtools"
    fi
    [ ! -e "$sb/$out_rel" ] || fail "$rule published output after a failed samtools"
    if ( cd "$sb" && PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" STUB_EMPTY=1 \
        bash "$shell" ) > "$TMPDIR_TEST/opt-$rule-empty.log" 2>&1; then
        fail "$rule accepted empty samtools output"
    fi
    [ ! -e "$sb/$out_rel" ] || fail "$rule published an empty output"
}

echo "==> executed optional-any branches: samtools_stats, samtools_flagstat_bwamem3, samtools_stats_bwamem3"
run_samtools_metric_rule samtools_stats "aligner=bwameth" \
    "results/bwameth/alignments/S1.sorted.bam" \
    "results/bwameth/alignments/samtools_stats/S1.stats" 1
run_samtools_metric_rule samtools_flagstat_bwamem3 "aligner=bwamem3" \
    "results/bwamem3/deduplicated/S1.markdup.sorted.bam" \
    "results/bwamem3/alignments/samtools_stats/S1.flagstat" 0
run_samtools_metric_rule samtools_stats_bwamem3 "aligner=bwamem3" \
    "results/bwamem3/deduplicated/S1.markdup.sorted.bam" \
    "results/bwamem3/alignments/samtools_stats/S1.stats" 1

echo "==> executed optional-any branch: samtools_idxstats (bwamem pre-dedup/fallback candidates, rerun, failure)"
make_variant .phase3-audit-opt-idx.oxoflow aligner=bwamem
expanded_instance samtools_idxstats samtools_idxstats_cohort_S1 \
    .phase3-audit-opt-idx.oxoflow "$TMPDIR_TEST/opt-idx.sh"
SB="$TMPDIR_TEST/opt-idx-sb"
mkdir -p "$SB/results/bwamem/deduplicated" \
    "$SB/results/bwamem/alignments/samtools_stats" "$SB/stubs"
printf 'DEDUP-BAM\n' > "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
printf 'ALIGN-BAM\n' > "$SB/results/bwamem/alignments/S1.sorted.bam"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "${STUB_LOG:?}"
[ "$1" = "idxstats" ] || { echo "unexpected samtools subcommand: $1" >&2; exit 1; }
for bam; do :; done
if [ "${STUB_FAIL:-0}" = 1 ]; then
    printf 'chr1\tpartial\trow\t0\n'
    echo "injected samtools failure" >&2
    exit 1
fi
[ -f "$bam" ] || { echo "missing BAM: $bam" >&2; exit 1; }
[ "${STUB_EMPTY:-0}" = 1 ] && exit 0
printf 'chr1\t%s\t10\t1\n*\t0\t0\t1\n' "${STUB_TAG:-1000}"
STUB
IDX_OUT="$SB/results/bwamem/alignments/samtools_stats/S1.idxstats"
printf 'stale published\n' > "$IDX_OUT"
printf 'stale cwd\n' > "$SB/S1.idxstats"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-idx.sh" ) > "$TMPDIR_TEST/opt-idx.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-idx.log" >&2; fail "samtools_idxstats shell failed"; }
awk -F '\t' '$1 == "chr1" && $2 == 1000 && $3 == 10 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$IDX_OUT" || fail "samtools_idxstats did not publish the numeric chr1 row"
awk -F '\t' '$1 == "*" && $2 == 0 && $3 == 0 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$IDX_OUT" || fail "samtools_idxstats dropped the unplaced * row"
[ ! -e "$SB/S1.idxstats" ] || fail "samtools_idxstats left its cwd output behind"
grep -q '^samtools idxstats --threads 0 results/bwamem/alignments/S1.sorted.bam$' \
    "$SB/calls.log" || fail "samtools_idxstats did not select the pre-deduplication bwamem alignment BAM with --threads 0"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=2000 \
    bash "$TMPDIR_TEST/opt-idx.sh" ) > "$TMPDIR_TEST/opt-idx-rerun.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-idx-rerun.log" >&2; fail "samtools_idxstats rerun failed"; }
awk -F '\t' '$1 == "chr1" && $2 == 2000 && $3 == 10 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$IDX_OUT" || fail "samtools_idxstats rerun did not replace the stale published rows"
rm -f "$SB/results/bwamem/alignments/S1.sorted.bam" "$IDX_OUT"
: > "$SB/calls.log"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-idx.sh" ) > "$TMPDIR_TEST/opt-idx-fallback.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-idx-fallback.log" >&2; fail "samtools_idxstats deduplicated-BAM fallback failed"; }
grep -q '^samtools idxstats --threads 0 results/bwamem/deduplicated/S1.markdup.sorted.bam$' \
    "$SB/calls.log" || fail "samtools_idxstats did not fall back to the deduplicated BAM (UMI route)"
[ -s "$IDX_OUT" ] || fail "samtools_idxstats did not publish the deduplicated-BAM idxstats"
rm -f "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam" "$IDX_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-idx.sh" ) > "$TMPDIR_TEST/opt-idx-missing.log" 2>&1; then
    fail "samtools_idxstats accepted a missing BAM"
fi
grep -q 'samtools idxstats failed for sample S1' "$TMPDIR_TEST/opt-idx-missing.log" \
    || fail "samtools_idxstats missing-input error lacks detail"
[ ! -e "$IDX_OUT" ] || fail "samtools_idxstats published output for a missing BAM"
printf 'ALIGN-BAM\n' > "$SB/results/bwamem/alignments/S1.sorted.bam"
printf 'stale cwd\n' > "$SB/S1.idxstats"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-idx.sh" ) > "$TMPDIR_TEST/opt-idx-fail.log" 2>&1; then
    fail "samtools_idxstats masked a failing samtools idxstats"
fi
grep -q 'samtools idxstats failed for sample S1' "$TMPDIR_TEST/opt-idx-fail.log" \
    || fail "samtools_idxstats failure error lacks detail"
[ ! -e "$IDX_OUT" ] || fail "samtools_idxstats published partial output after a failed samtools run"
[ ! -e "$SB/S1.idxstats" ] || fail "samtools_idxstats left a partial cwd output after a failed run"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_EMPTY=1 \
    bash "$TMPDIR_TEST/opt-idx.sh" ) > "$TMPDIR_TEST/opt-idx-empty.log" 2>&1; then
    fail "samtools_idxstats accepted an empty idxstats output"
fi
grep -q 'samtools idxstats wrote no output for sample S1' "$TMPDIR_TEST/opt-idx-empty.log" \
    || fail "samtools_idxstats empty-output error lacks detail"
[ ! -e "$IDX_OUT" ] || fail "samtools_idxstats published an empty idxstats file"
python3 - .phase3-audit-opt-idx.oxoflow .phase3-audit-mut-opt-idx.oxoflow <<'PY'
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
pat = re.compile(r'(name = "samtools_idxstats".*?shell = """\n).*?(\n""")', re.S)
s2, n = pat.subn(lambda m: m.group(1) + old + m.group(2), s, count=1)
assert n == 1
open(sys.argv[2], "w").write(s2)
PY
if cmp -s .phase3-audit-opt-idx.oxoflow .phase3-audit-mut-opt-idx.oxoflow; then
    fail "samtools_idxstats mutation did not change the workflow"
fi
expanded_instance samtools_idxstats samtools_idxstats_cohort_S1 \
    .phase3-audit-mut-opt-idx.oxoflow "$TMPDIR_TEST/opt-idx-mut.sh"
rm -f "$IDX_OUT" "$SB/S1.idxstats"
if ! ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-idx-mut.sh" ) > "$TMPDIR_TEST/opt-idx-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/opt-idx-mut.log" >&2
    fail "mutation self-test: the bare samtools_idxstats unexpectedly failed"
fi
grep -q '^chr1	partial	row	0$' "$IDX_OUT" \
    || fail "mutation self-test: the bare idxstats command did not publish partial output (test would not catch it)"
rm -f .phase3-audit-mut-opt-idx.oxoflow

echo "==> executed optional-any branch: methyldackel_mbias_bwamem3 (staged symlink + failure)"
make_variant .phase3-audit-opt-mbias.oxoflow aligner=bwamem3
expanded_instance methyldackel_mbias_bwamem3 methyldackel_mbias_bwamem3_cohort_S1 \
    .phase3-audit-opt-mbias.oxoflow "$TMPDIR_TEST/opt-mbias.sh"
SB="$TMPDIR_TEST/opt-mbias-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/methyldackel/mbias" \
    "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
make_stub "$SB/stubs/MethylDackel" <<'STUB'
#!/usr/bin/env bash
printf 'MethylDackel %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected MethylDackel failure" >&2; exit 1; fi
[ -L "S1.markdup.sorted.bam" ] || { echo "bam input is not a staged symlink in scratch" >&2; exit 1; }
[ -e "$(readlink S1.markdup.sorted.bam)" ] || { echo "staged symlink is dangling" >&2; exit 1; }
printf 'LINK=%s\n' "$(readlink S1.markdup.sorted.bam)" >> "$STUB_LOG"
[ "${STUB_OMIT:-0}" = 1 ] && exit 0
printf 'chr1\t0\t1\t90\t10\n'
STUB
MB_OUT="$SB/results/methyldackel/mbias/S1.mbias.txt"
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-mbias.sh" ) > "$TMPDIR_TEST/opt-mbias.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-mbias.log" >&2; fail "methyldackel_mbias_bwamem3 shell failed"; }
grep -q '^chr1	0	1	90	10$' "$MB_OUT" \
    || fail "methyldackel_mbias_bwamem3 did not publish the mbias rows"
grep -q '^MethylDackel mbias .*refs/FastaRef/reference.fa S1.markdup.sorted.bam S1 --txt' "$SB/calls.log" \
    || fail "methyldackel_mbias_bwamem3 did not invoke MethylDackel mbias on the canonical input"
grep -q '^LINK=/' "$SB/calls.log" \
    && grep -qE '^LINK=.*/results/bwamem3/deduplicated/S1\.markdup\.sorted\.bam$' "$SB/calls.log" \
    || fail "methyldackel_mbias_bwamem3 staged a non-canonical or relative symlink"
if [ -n "$(find "$SB/tmp" -mindepth 1 -print -quit)" ]; then
    fail "methyldackel_mbias_bwamem3 leaked its per-sample scratch directory"
fi
rm -f "$MB_OUT"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-mbias.sh" ) > "$TMPDIR_TEST/opt-mbias-fail.log" 2>&1; then
    fail "methyldackel_mbias_bwamem3 masked a failing MethylDackel"
fi
[ ! -e "$MB_OUT" ] || fail "methyldackel_mbias_bwamem3 published output after a failed tool"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=1 \
    bash "$TMPDIR_TEST/opt-mbias.sh" ) > "$TMPDIR_TEST/opt-mbias-omit.log" 2>&1; then
    fail "methyldackel_mbias_bwamem3 accepted a run that wrote no mbias output"
fi
[ ! -e "$MB_OUT" ] || fail "methyldackel_mbias_bwamem3 published a missing output"
grep -q 'MethylDackel mbias wrote no output for sample S1' "$TMPDIR_TEST/opt-mbias-omit.log" \
    || fail "methyldackel_mbias_bwamem3 missing-output error lacks detail"

echo "==> executed branch: methyldackel_mbias (bwameth) rejects empty output and publishes rows"
make_variant .phase3-audit-opt-mdb-w.oxoflow aligner=bwameth
expanded_instance methyldackel_mbias methyldackel_mbias_cohort_S1 \
    .phase3-audit-opt-mdb-w.oxoflow "$TMPDIR_TEST/opt-mdb-w.sh"
SB="$TMPDIR_TEST/opt-mdb-w-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/methyldackel/mbias" \
    "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
make_stub "$SB/stubs/MethylDackel" <<'STUB'
#!/usr/bin/env bash
printf 'MethylDackel %s\n' "$*" >> "${STUB_LOG:?}"
[ "${STUB_OMIT:-0}" = 1 ] && exit 0
printf 'chr1\t0\t1\t90\t10\n'
STUB
MDB_OUT="$SB/results/methyldackel/mbias/S1.mbias.txt"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=1 \
    bash "$TMPDIR_TEST/opt-mdb-w.sh" ) > "$TMPDIR_TEST/opt-mdb-w-omit.log" 2>&1; then
    fail "methyldackel_mbias (bwameth) accepted a run that wrote no mbias output"
fi
grep -q 'MethylDackel mbias wrote no output for sample S1' "$TMPDIR_TEST/opt-mdb-w-omit.log" \
    || fail "methyldackel_mbias (bwameth) missing-output error lacks detail"
[ ! -e "$MDB_OUT" ] || fail "methyldackel_mbias (bwameth) published an empty mbias file"
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-mdb-w.sh" ) > "$TMPDIR_TEST/opt-mdb-w.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-mdb-w.log" >&2; fail "methyldackel_mbias (bwameth) shell failed"; }
grep -q '^chr1	0	1	90	10$' "$MDB_OUT" \
    || fail "methyldackel_mbias (bwameth) did not publish the mbias rows"

run_multiqc_variant() {
    local aligner=$1
    local rule="multiqc_$aligner"
    local workflow=".phase3-audit-opt-mqc-$aligner.oxoflow"
    local shell="$TMPDIR_TEST/opt-$rule.sh"
    local sb="$TMPDIR_TEST/opt-$rule-sb"
    local out="$sb/results"
    make_variant "$workflow" "aligner=$aligner"
    expanded_instance "$rule" "$rule" "$workflow" "$shell"
    mkdir -p "$out/fastqc/zips" "$out/pipeline_info" "$sb/stubs"
    printf 'zip\n' > "$out/fastqc/zips/S1_1_fastqc.zip"
    printf 'yml\n' > "$out/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
    make_stub "$sb/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected multiqc failure" >&2; exit 1; fi
args=("$@"); out=""; work=""
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--outdir" ] && out=${args[$((i + 1))]}
done
work=${args[$((${#args[@]} - 1))]}
[ -d "$work" ] || { echo "BADWORK=$work" >&2; exit 1; }
count=0
for link in "$work"/*; do
    [ -L "$link" ] || continue
    target=$(readlink "$link")
    [ -e "$target" ] || { echo "DANGLING=$link|$target" >&2; exit 1; }
    count=$((count + 1))
done
printf 'COUNT=%s\n' "$count" >> "$STUB_LOG"
[ "${STUB_OMIT:-0}" = 1 ] && exit 0
mkdir -p "$out/multiqc_data" || exit 1
printf '<html>report</html>\n' > "$out/multiqc_report.html"
printf 'log\n' > "$out/multiqc_data/multiqc.log"
STUB
    ( cd "$sb" && PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" bash "$shell" ) \
        > "$TMPDIR_TEST/opt-$rule.log" 2>&1 \
        || { cat "$TMPDIR_TEST/opt-$rule.log" >&2; fail "$rule shell failed"; }
    [ -s "$out/multiqc/$aligner/multiqc_report.html" ] \
        || fail "$rule did not publish the HTML report"
    [ -s "$out/multiqc/$aligner/multiqc_data/multiqc.log" ] \
        || fail "$rule did not publish multiqc_data"
    grep -q '^COUNT=2$' "$sb/calls.log" \
        || fail "$rule did not stage exactly the two fixture inputs"
    grep -q -- "--outdir" "$sb/calls.log" || fail "$rule did not pass --outdir"
    printf 'stale\n' > "$out/multiqc/$aligner/multiqc_data/stale.txt"
    printf 'stale\n' > "$out/multiqc/$aligner/multiqc_report.html"
    ( cd "$sb" && PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" bash "$shell" ) \
        > "$TMPDIR_TEST/opt-$rule-rerun.log" 2>&1 \
        || { cat "$TMPDIR_TEST/opt-$rule-rerun.log" >&2; fail "$rule rerun failed"; }
    [ ! -e "$out/multiqc/$aligner/multiqc_data/stale.txt" ] \
        || fail "$rule rerun kept a stale multiqc_data file"
    [ -s "$out/multiqc/$aligner/multiqc_report.html" ] \
        || fail "$rule rerun did not restore the report"
    if ( cd "$sb" && PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" STUB_FAIL=1 \
        bash "$shell" ) > "$TMPDIR_TEST/opt-$rule-fail.log" 2>&1; then
        fail "$rule masked a failing multiqc"
    fi
    grep -q 'error: multiqc failed' "$TMPDIR_TEST/opt-$rule-fail.log" \
        || fail "$rule failure error lacks detail"
    rm -rf "$out/multiqc/$aligner"
    if ( cd "$sb" && PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" STUB_OMIT=1 \
        bash "$shell" ) > "$TMPDIR_TEST/opt-$rule-omit.log" 2>&1; then
        fail "$rule accepted a run that wrote no MultiQC report"
    fi
    [ ! -e "$out/multiqc/$aligner/multiqc_report.html" ] \
        && [ ! -e "$out/multiqc/$aligner/multiqc_data" ] \
        || fail "$rule published missing MultiQC outputs"
    grep -q 'multiqc wrote no HTML report' "$TMPDIR_TEST/opt-$rule-omit.log" \
        || fail "$rule missing-output error lacks detail"
}

echo "==> executed optional-any branches: multiqc_bwameth and multiqc_bwamem3 (rerun + failure)"
run_multiqc_variant bwameth
run_multiqc_variant bwamem3

echo "==> executed optional-any branch: multiqc_bwamem (bwamem UMI inputs, stale, missing input, failure)"
make_variant .phase3-audit-opt-mqc-bwamem.oxoflow aligner=bwamem with_umi=true \
    skip_trimming=true umi_read_structure='8M+T 8M+T' run_methylsieve=true
expanded_instance multiqc_bwamem multiqc_bwamem .phase3-audit-opt-mqc-bwamem.oxoflow \
    "$TMPDIR_TEST/opt-multiqc-bwamem.sh"
SB="$TMPDIR_TEST/opt-multiqc-bwamem-sb"
mkdir -p "$SB/results/fastqc/zips" \
    "$SB/results/bwamem/alignments/samtools_stats" \
    "$SB/results/bwamem/deduplicated/fgumi_metrics" \
    "$SB/results/pipeline_info" "$SB/results/methylsieve/S1" \
    "$SB/results/multiqc/bwamem/multiqc_data" "$SB/stubs"
printf 'zip\n' > "$SB/results/fastqc/zips/S1_1_fastqc.zip"
printf 'flagstat\n' > "$SB/results/bwamem/alignments/samtools_stats/S1.flagstat"
printf 'stats\n' > "$SB/results/bwamem/alignments/samtools_stats/S1.stats"
printf 'idxstats\n' > "$SB/results/bwamem/alignments/samtools_stats/S1.idxstats"
printf 'yml\n' > "$SB/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
printf 'library\ttotal_templates\tunique_templates\tduplicate_templates\tpercent_duplication\tfiltered_missing_umi\tfiltered_ns_in_umi\tfiltered_templates\nAll Reads\t100\t80\t20\t0.20\t1\t0\t0\n' \
    > "$SB/results/bwamem/deduplicated/fgumi_metrics/S1.markdup.metrics.txt"
printf 'table\n' > "$SB/results/methylsieve/S1/methylsieve.tsv"
printf 'stale\n' > "$SB/results/multiqc/bwamem/multiqc_data/stale.txt"
printf 'stale\n' > "$SB/results/multiqc/bwamem/multiqc_report.html"
make_stub "$SB/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "${STUB_LOG:?}"
args=("$@"); out=""; work=""
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--outdir" ] && out=${args[$((i + 1))]}
done
work=${args[$((${#args[@]} - 1))]}
[ -d "$work" ] || { echo "BADWORK=$work" >&2; exit 1; }
count=0
for link in "$work"/*; do
    [ -L "$link" ] || continue
    target=$(readlink "$link")
    [ -e "$target" ] || { echo "DANGLING=$link|$target" >&2; exit 1; }
    printf 'LINK=%s|%s\n' "$(basename "$link")" "$target" >> "$STUB_LOG"
    count=$((count + 1))
done
printf 'COUNT=%s\n' "$count" >> "$STUB_LOG"
if [ -f "$work/fgumi_dedup_mqc.tsv" ]; then
    sed -n 's/^/ROW=/p' "$work/fgumi_dedup_mqc.tsv" >> "$STUB_LOG"
fi
if [ "${STUB_OMIT:-0}" = 1 ]; then exit 0; fi
mkdir -p "$out/multiqc_data" || exit 1
printf '<html>%s report</html>\n' "${STUB_TAG:-v1}" > "$out/multiqc_report.html"
printf 'log %s\n' "${STUB_TAG:-v1}" > "$out/multiqc_data/multiqc.log"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected multiqc failure" >&2; exit 1; fi
STUB
MQ_OUT="$SB/results/multiqc/bwamem"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-multiqc-bwamem.sh" ) > "$TMPDIR_TEST/opt-multiqc-bwamem.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-multiqc-bwamem.log" >&2; fail "multiqc_bwamem shell failed"; }
grep -qFx '<html>v1 report</html>' "$MQ_OUT/multiqc_report.html" \
    || fail "multiqc_bwamem did not publish the HTML report"
grep -qFx 'log v1' "$MQ_OUT/multiqc_data/multiqc.log" \
    || fail "multiqc_bwamem did not publish multiqc_data"
[ ! -e "$MQ_OUT/multiqc_data/stale.txt" ] || fail "multiqc_bwamem kept a stale multiqc_data file"
grep -q '^COUNT=6$' "$SB/calls.log" \
    || fail "multiqc_bwamem did not stage the bwamem, FastQC, versions and methylsieve inputs"
grep -q '^LINK=S1.flagstat|' "$SB/calls.log" \
    && grep -q '^LINK=S1.stats|' "$SB/calls.log" \
    && grep -q '^LINK=S1.idxstats|' "$SB/calls.log" \
    || fail "multiqc_bwamem did not stage the bwamem samtools metrics"
awk -F '\t' '$1 == "ROW=S1" && $2 == 100 && $3 == 80 && $4 == 20 && $5 == "20.00" && $6 == 1 && $7 == 0 && $8 == 0 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/calls.log" || fail "multiqc_bwamem fgumi dedup custom content row wrong"
grep -q '^ARG=config/multiqc_config.yml$' "$SB/calls.log" \
    || fail "multiqc_bwamem did not pass the base config"
if grep -q 'multiqc_config_trimgalore_fastqc.yml' "$SB/calls.log"; then
    fail "multiqc_bwamem passed the Trim Galore FastQC split config with skip_trimming=true"
fi
printf 'stale\n' > "$MQ_OUT/multiqc_data/stale.txt"
printf 'stale\n' > "$MQ_OUT/multiqc_report.html"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=v2 \
    bash "$TMPDIR_TEST/opt-multiqc-bwamem.sh" ) > "$TMPDIR_TEST/opt-multiqc-bwamem-rerun.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-multiqc-bwamem-rerun.log" >&2; fail "multiqc_bwamem rerun failed"; }
[ ! -e "$MQ_OUT/multiqc_data/stale.txt" ] || fail "multiqc_bwamem rerun kept a stale multiqc_data file"
grep -qFx '<html>v2 report</html>' "$MQ_OUT/multiqc_report.html" \
    || fail "multiqc_bwamem rerun did not replace the report"
grep -qFx 'log v2' "$MQ_OUT/multiqc_data/multiqc.log" \
    || fail "multiqc_bwamem rerun did not replace multiqc_data"
MISS_SB="$TMPDIR_TEST/opt-multiqc-bwamem-miss-sb"
mkdir -p "$MISS_SB/results" "$MISS_SB/stubs"
make_stub "$MISS_SB/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
echo "multiqc should not run without inputs" >&2
exit 1
STUB
if ( cd "$MISS_SB" && PATH="$MISS_SB/stubs:$PATH" STUB_LOG="$MISS_SB/calls.log" \
    bash "$TMPDIR_TEST/opt-multiqc-bwamem.sh" ) > "$TMPDIR_TEST/opt-multiqc-bwamem-missing.log" 2>&1; then
    fail "multiqc_bwamem accepted a run with no declared inputs"
fi
grep -q 'multiqc: no declared inputs found under' "$TMPDIR_TEST/opt-multiqc-bwamem-missing.log" \
    || fail "multiqc_bwamem missing-input error lacks detail"
[ ! -e "$MISS_SB/results/multiqc" ] || fail "multiqc_bwamem published output with no declared inputs"
rm -rf "$MQ_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-multiqc-bwamem.sh" ) > "$TMPDIR_TEST/opt-multiqc-bwamem-fail.log" 2>&1; then
    fail "multiqc_bwamem masked a failing multiqc"
fi
grep -q 'error: multiqc failed' "$TMPDIR_TEST/opt-multiqc-bwamem-fail.log" \
    || fail "multiqc_bwamem failure error lacks detail"
[ ! -e "$MQ_OUT/multiqc_report.html" ] && [ ! -e "$MQ_OUT/multiqc_data" ] \
    || fail "multiqc_bwamem published partial output after a failed multiqc"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=1 \
    bash "$TMPDIR_TEST/opt-multiqc-bwamem.sh" ) > "$TMPDIR_TEST/opt-multiqc-bwamem-omit.log" 2>&1; then
    fail "multiqc_bwamem accepted a run that wrote no MultiQC report"
fi
grep -q 'multiqc wrote no HTML report' "$TMPDIR_TEST/opt-multiqc-bwamem-omit.log" \
    || fail "multiqc_bwamem missing-output error lacks detail"
[ ! -e "$MQ_OUT/multiqc_report.html" ] && [ ! -e "$MQ_OUT/multiqc_data" ] \
    || fail "multiqc_bwamem published missing MultiQC outputs"
python3 - .phase3-audit-opt-mqc-bwamem.oxoflow .phase3-audit-mut-opt-mqc-bwamem.oxoflow <<'PY'
import re, sys
s = open(sys.argv[1]).read()
old = ' || { echo "error: multiqc failed" >&2; exit 1; }'
pat = re.compile(r'(name = "multiqc_bwamem".*?shell = """\n)(.*?)(\n""")', re.S)
def mut(m):
    assert old in m.group(2)
    return m.group(1) + m.group(2).replace(old, " || true") + m.group(3)
s2, n = pat.subn(mut, s, count=1)
assert n == 1
open(sys.argv[2], "w").write(s2)
PY
if cmp -s .phase3-audit-opt-mqc-bwamem.oxoflow .phase3-audit-mut-opt-mqc-bwamem.oxoflow; then
    fail "multiqc_bwamem mutation did not change the workflow"
fi
expanded_instance multiqc_bwamem multiqc_bwamem .phase3-audit-mut-opt-mqc-bwamem.oxoflow \
    "$TMPDIR_TEST/opt-multiqc-bwamem-mut.sh"
rm -rf "$MQ_OUT"
if ! ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 STUB_TAG=mut \
    bash "$TMPDIR_TEST/opt-multiqc-bwamem-mut.sh" ) > "$TMPDIR_TEST/opt-multiqc-bwamem-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/opt-multiqc-bwamem-mut.log" >&2
    fail "mutation self-test: the unguarded multiqc_bwamem shell unexpectedly failed"
fi
grep -qFx '<html>mut report</html>' "$MQ_OUT/multiqc_report.html" \
    || fail "mutation self-test: the unguarded multiqc_bwamem published no partial report (test would not catch it)"
rm -f .phase3-audit-mut-opt-mqc-bwamem.oxoflow

echo "==> executed optional-any branch: rastair_call_bwamem3 (mbias-parser trims, output validation, failure)"
make_variant .phase3-audit-opt-r8call.oxoflow aligner=bwamem3 taps=true
expanded_instance rastair_call_bwamem3 rastair_call_bwamem3_cohort_S1 \
    .phase3-audit-opt-r8call.oxoflow "$TMPDIR_TEST/opt-r8call.sh"
SB="$TMPDIR_TEST/opt-r8call-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/rastair/mbiasparser" \
    "$SB/results/rastair/call" "$SB/refs/FastaRef" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf '0,0,0,0\n0,0,0,0\n' > "$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected rastair call failure" >&2; exit 1; fi
[ "$1" = "call" ] || { echo "unexpected rastair subcommand: $1" >&2; exit 1; }
if [ "${STUB_EMPTY:-0}" = 1 ]; then exit 0; fi
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t500\t+\t1\t1\n'
STUB
R8_OUT="$SB/results/rastair/call/S1.rastair_call.txt"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/opt-r8call.sh" ) \
    > "$TMPDIR_TEST/opt-r8call.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8call.log" >&2; fail "rastair_call_bwamem3 shell failed"; }
awk -F '\t' '$1 == "chr1" && $2 == 500 && $3 == "+" && $4 == 1 && $5 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$R8_OUT" || fail "rastair_call_bwamem3 did not publish the call row"
grep -q -- 'rastair call .*--nOT 0,0,0,0 --nOB 0,0,0,0 --fasta-file refs/FastaRef/reference.fa .*S1.markdup.sorted.bam' \
    "$SB/calls.log" || fail "rastair_call_bwamem3 did not pass parser trims, FASTA and BAM"
rm -f "$R8_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-r8call.sh" ) > "$TMPDIR_TEST/opt-r8call-fail.log" 2>&1; then
    fail "rastair_call_bwamem3 masked a failing rastair call"
fi
[ ! -e "$R8_OUT" ] || fail "rastair_call_bwamem3 published output after a failed call"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_EMPTY=1 \
    bash "$TMPDIR_TEST/opt-r8call.sh" ) > "$TMPDIR_TEST/opt-r8call-empty.log" 2>&1; then
    fail "rastair_call_bwamem3 accepted an empty call output"
fi
[ ! -e "$R8_OUT" ] || fail "rastair_call_bwamem3 published an empty call output"

echo "==> executed optional-any branch: rastair_call_bwamem (trims, SE warning, rerun, failure)"
make_variant .phase3-audit-opt-r8call-wm.oxoflow aligner=bwamem taps=true
expanded_instance rastair_call_bwamem rastair_call_bwamem_cohort_S1 \
    .phase3-audit-opt-r8call-wm.oxoflow "$TMPDIR_TEST/opt-r8wm.sh"
SB="$TMPDIR_TEST/opt-r8wm-sb"
mkdir -p "$SB/results/bwamem/deduplicated" "$SB/results/rastair/mbiasparser" \
    "$SB/results/rastair/call" "$SB/refs/FastaRef" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
printf '1,2,3,4\n5,6,7,8\n' > "$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "${STUB_LOG:?}"
[ "$1" = "call" ] || { echo "unexpected rastair subcommand: $1" >&2; exit 1; }
for bam; do :; done
if [ "${STUB_FAIL:-0}" = 1 ]; then
    printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t500\t+\tpartial\t1\n'
    echo "injected rastair call failure" >&2
    exit 1
fi
[ -f "$bam" ] || { echo "missing BAM: $bam" >&2; exit 1; }
[ "${STUB_EMPTY:-0}" = 1 ] && exit 0
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t%s\t+\t1\t1\n' "${STUB_TAG:-500}"
STUB
R8W_OUT="$SB/results/rastair/call/S1.rastair_call.txt"
printf 'stale published\n' > "$R8W_OUT"
printf 'stale cwd\n' > "$SB/S1.rastair_call.txt"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8wm.sh" ) > "$TMPDIR_TEST/opt-r8wm.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8wm.log" >&2; fail "rastair_call_bwamem shell failed"; }
grep -q '^chr1	500	+	1	1$' "$R8W_OUT" \
    || fail "rastair_call_bwamem did not publish the call row or dropped the mbias-parser trims"
grep -q '^rastair call --threads 6 --nOT 1,2,3,4 --nOB 5,6,7,8 --fasta-file refs/FastaRef/reference.fa results/bwamem/deduplicated/S1.markdup.sorted.bam$' \
    "$SB/calls.log" || fail "rastair_call_bwamem did not pass parser trims, FASTA and BAM"
[ ! -e "$SB/S1.rastair_call.txt" ] || fail "rastair_call_bwamem left its cwd output behind"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=700 \
    bash "$TMPDIR_TEST/opt-r8wm.sh" ) > "$TMPDIR_TEST/opt-r8wm-rerun.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8wm-rerun.log" >&2; fail "rastair_call_bwamem rerun failed"; }
grep -q '^chr1	700	+	1	1$' "$R8W_OUT" \
    || fail "rastair_call_bwamem rerun did not replace the stale published call"
make_variant .phase3-audit-opt-r8wm-trim.oxoflow aligner=bwamem taps=true trim_OT=2,0,2,0
expanded_instance rastair_call_bwamem rastair_call_bwamem_cohort_S1 \
    .phase3-audit-opt-r8wm-trim.oxoflow "$TMPDIR_TEST/opt-r8wm-trim.sh"
rm -f "$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv" "$SB/calls.log"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8wm-trim.sh" ) > "$TMPDIR_TEST/opt-r8wm-trim.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8wm-trim.log" >&2; fail "rastair_call_bwamem explicit-trim shell failed"; }
grep -q '^rastair call --threads 6 --nOT 2,0,2,0 --nOB 0,0,0,0 --fasta-file refs/FastaRef/reference.fa ' \
    "$SB/calls.log" || fail "rastair_call_bwamem did not default the unset trim_OB to 0,0,0,0"
rm -f "$R8W_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8wm.sh" ) > "$TMPDIR_TEST/opt-r8wm-notrim.log" 2>&1; then
    fail "rastair_call_bwamem accepted missing parser trims and no trim_OT/trim_OB"
fi
grep -q 'no rastair trims from the M-bias parser and no trim_OT/trim_OB given' \
    "$TMPDIR_TEST/opt-r8wm-notrim.log" || fail "rastair_call_bwamem missing-trim error lacks detail"
[ ! -e "$R8W_OUT" ] || fail "rastair_call_bwamem published output without trims"
printf '1,2,3,4\n5,6,7,8\n' > "$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
rm -f "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8wm.sh" ) > "$TMPDIR_TEST/opt-r8wm-nobam.log" 2>&1; then
    fail "rastair_call_bwamem accepted a missing BAM"
fi
grep -q 'rastair call failed for sample S1' "$TMPDIR_TEST/opt-r8wm-nobam.log" \
    || fail "rastair_call_bwamem missing-BAM error lacks detail"
[ ! -e "$R8W_OUT" ] || fail "rastair_call_bwamem published output for a missing BAM"
printf 'BAM\n' > "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
rm -f "$R8W_OUT" "$SB/S1.rastair_call.txt"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-r8wm.sh" ) > "$TMPDIR_TEST/opt-r8wm-fail.log" 2>&1; then
    fail "rastair_call_bwamem masked a failing rastair call"
fi
grep -q 'rastair call failed for sample S1' "$TMPDIR_TEST/opt-r8wm-fail.log" \
    || fail "rastair_call_bwamem failure error lacks detail"
[ ! -e "$R8W_OUT" ] || fail "rastair_call_bwamem published partial output after a failed call"
rm -f "$SB/S1.rastair_call.txt"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_EMPTY=1 \
    bash "$TMPDIR_TEST/opt-r8wm.sh" ) > "$TMPDIR_TEST/opt-r8wm-empty.log" 2>&1; then
    fail "rastair_call_bwamem accepted an empty call output"
fi
grep -q 'rastair call produced no output for sample S1' "$TMPDIR_TEST/opt-r8wm-empty.log" \
    || fail "rastair_call_bwamem empty-output error lacks detail"
[ ! -e "$R8W_OUT" ] || fail "rastair_call_bwamem published an empty call output"
# Single-end warning branch: metadata resolves endedness=SE; the call still runs.
make_se_variant .phase3-audit-opt-r8wm-se.oxoflow aligner=bwamem taps=true
expanded_instance rastair_call_bwamem rastair_call_bwamem_cohort_S3 \
    .phase3-audit-opt-r8wm-se.oxoflow "$TMPDIR_TEST/opt-r8wm-se.sh"
SB="$TMPDIR_TEST/opt-r8wm-se-sb"
mkdir -p "$SB/results/bwamem/deduplicated" "$SB/results/rastair/mbiasparser" \
    "$SB/results/rastair/call" "$SB/refs/FastaRef" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwamem/deduplicated/S3.markdup.sorted.bam"
printf '1,2,3,4\n5,6,7,8\n' > "$SB/results/rastair/mbiasparser/S3.rastair_mbias_processed.csv"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "${STUB_LOG:?}"
printf '#chrom\tpos\tstrand\tunmod\tmod\nchr1\t900\t+\t1\t1\n'
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8wm-se.sh" ) > "$TMPDIR_TEST/opt-r8wm-se.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8wm-se.log" >&2; fail "rastair_call_bwamem single-end shell failed"; }
grep -q 'warning: rastair 0.8 (--taps_caller rastair) only calls properly paired reads, so single-end sample S3 gets no methylation calls' \
    "$TMPDIR_TEST/opt-r8wm-se.log" || fail "rastair_call_bwamem single-end warning missing"
grep -q '^chr1	900	+	1	1$' "$SB/results/rastair/call/S3.rastair_call.txt" \
    || fail "rastair_call_bwamem single-end branch did not continue and publish the call"
python3 - .phase3-audit-opt-r8call-wm.oxoflow .phase3-audit-mut-opt-r8wm.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = ' || { echo "error: rastair call failed for sample {sample}" >&2; exit 1; }'
assert old in s
open(sys.argv[2], "w").write(s.replace(old, " || true"))
PY
if cmp -s .phase3-audit-opt-r8call-wm.oxoflow .phase3-audit-mut-opt-r8wm.oxoflow; then
    fail "rastair_call_bwamem mutation did not change the workflow"
fi
expanded_instance rastair_call_bwamem rastair_call_bwamem_cohort_S1 \
    .phase3-audit-mut-opt-r8wm.oxoflow "$TMPDIR_TEST/opt-r8wm-mut.sh"
SB="$TMPDIR_TEST/opt-r8wm-sb"
rm -f "$R8W_OUT" "$SB/S1.rastair_call.txt"
if ! ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-r8wm-mut.sh" ) > "$TMPDIR_TEST/opt-r8wm-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/opt-r8wm-mut.log" >&2
    fail "mutation self-test: the unguarded rastair_call_bwamem shell unexpectedly failed"
fi
grep -q '^chr1	500	+	partial	1$' "$R8W_OUT" \
    || fail "mutation self-test: the unguarded rastair call did not publish partial output (test would not catch it)"
rm -f .phase3-audit-mut-opt-r8wm.oxoflow .phase3-audit-opt-r8wm-trim.oxoflow .phase3-audit-opt-r8wm-se.oxoflow

echo "==> executed optional-any branch: rastair_mbias_bwamem3 (candidate fallback, rerun, failure)"
make_variant .phase3-audit-opt-r8mb.oxoflow aligner=bwamem3 taps=true
expanded_instance rastair_mbias_bwamem3 rastair_mbias_bwamem3_cohort_S1 \
    .phase3-audit-opt-r8mb.oxoflow "$TMPDIR_TEST/opt-r8mb.sh"
SB="$TMPDIR_TEST/opt-r8mb-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/bwamem3/alignments" \
    "$SB/results/rastair/mbias" "$SB/refs/FastaRef" "$SB/stubs"
printf 'DEDUP-BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
printf 'ALIGN-BAM\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
printf 'BAI\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "${STUB_LOG:?}"
[ "$1" = "mbias" ] || { echo "unexpected rastair subcommand: $1" >&2; exit 1; }
for bam; do :; done
if [ "${STUB_FAIL:-0}" = 1 ]; then
    printf 'chr1\t10\tPARTIAL\n'
    echo "injected rastair mbias failure" >&2
    exit 1
fi
[ -f "$bam" ] || { echo "missing BAM: $bam" >&2; exit 1; }
[ "${STUB_EMPTY:-0}" = 1 ] && exit 0
printf 'chr1\t%s\t97.5\n' "${STUB_TAG:-10}"
STUB
R8MB_OUT="$SB/results/rastair/mbias/S1.rastair_mbias.txt"
printf 'stale published\n' > "$R8MB_OUT"
printf 'STALE-CWD\n' > "$SB/S1.rastair_mbias.txt"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8mb.sh" ) > "$TMPDIR_TEST/opt-r8mb.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8mb.log" >&2; fail "rastair_mbias_bwamem3 shell failed"; }
grep -q '^chr1	10	97.5$' "$R8MB_OUT" \
    || fail "rastair_mbias_bwamem3 did not replace the stale published mbias rows"
[ ! -e "$SB/S1.rastair_mbias.txt" ] || fail "rastair_mbias_bwamem3 left its cwd output behind"
grep -q '^rastair mbias --threads 6 --fasta-file refs/FastaRef/reference.fa results/bwamem3/deduplicated/S1.markdup.sorted.bam$' \
    "$SB/calls.log" || fail "rastair_mbias_bwamem3 did not select the deduplicated bwamem3 BAM"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=20 \
    bash "$TMPDIR_TEST/opt-r8mb.sh" ) > "$TMPDIR_TEST/opt-r8mb-rerun.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8mb-rerun.log" >&2; fail "rastair_mbias_bwamem3 rerun failed"; }
grep -q '^chr1	20	97.5$' "$R8MB_OUT" || fail "rastair_mbias_bwamem3 rerun did not replace the rows"
rm -f "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam" \
    "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai" "$R8MB_OUT"
: > "$SB/calls.log"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8mb.sh" ) > "$TMPDIR_TEST/opt-r8mb-fallback.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r8mb-fallback.log" >&2; fail "rastair_mbias_bwamem3 candidate-BAM fallback failed"; }
grep -q '^rastair mbias --threads 6 --fasta-file refs/FastaRef/reference.fa results/bwamem3/alignments/S1.sorted.bam$' \
    "$SB/calls.log" || fail "rastair_mbias_bwamem3 did not fall back to the alignments BAM"
[ -s "$R8MB_OUT" ] || fail "rastair_mbias_bwamem3 did not publish from the candidate BAM"
rm -f "$SB/results/bwamem3/alignments/S1.sorted.bam" "$R8MB_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r8mb.sh" ) > "$TMPDIR_TEST/opt-r8mb-missing.log" 2>&1; then
    fail "rastair_mbias_bwamem3 accepted missing candidate BAMs"
fi
grep -q 'rastair mbias failed for sample S1' "$TMPDIR_TEST/opt-r8mb-missing.log" \
    || fail "rastair_mbias_bwamem3 missing-input error lacks detail"
[ ! -e "$R8MB_OUT" ] || fail "rastair_mbias_bwamem3 published output without a BAM"
printf 'ALIGN-BAM\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
printf 'STALE-CWD\n' > "$SB/S1.rastair_mbias.txt"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-r8mb.sh" ) > "$TMPDIR_TEST/opt-r8mb-fail.log" 2>&1; then
    fail "rastair_mbias_bwamem3 masked a failing rastair mbias"
fi
grep -q 'rastair mbias failed for sample S1' "$TMPDIR_TEST/opt-r8mb-fail.log" \
    || fail "rastair_mbias_bwamem3 failure error lacks detail"
[ ! -e "$R8MB_OUT" ] || fail "rastair_mbias_bwamem3 published partial output after a failed tool"
rm -f "$SB/S1.rastair_mbias.txt"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_EMPTY=1 \
    bash "$TMPDIR_TEST/opt-r8mb.sh" ) > "$TMPDIR_TEST/opt-r8mb-empty.log" 2>&1; then
    fail "rastair_mbias_bwamem3 accepted an empty mbias output"
fi
grep -q 'rastair mbias produced no output for sample S1' "$TMPDIR_TEST/opt-r8mb-empty.log" \
    || fail "rastair_mbias_bwamem3 empty-output error lacks detail"
[ ! -e "$R8MB_OUT" ] || fail "rastair_mbias_bwamem3 published an empty mbias file"
python3 - .phase3-audit-opt-r8mb.oxoflow .phase3-audit-mut-opt-r8mb.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = ' || { echo "error: rastair mbias failed for sample {sample}" >&2; exit 1; }'
assert old in s
open(sys.argv[2], "w").write(s.replace(old, " || true"))
PY
if cmp -s .phase3-audit-opt-r8mb.oxoflow .phase3-audit-mut-opt-r8mb.oxoflow; then
    fail "rastair_mbias_bwamem3 mutation did not change the workflow"
fi
expanded_instance rastair_mbias_bwamem3 rastair_mbias_bwamem3_cohort_S1 \
    .phase3-audit-mut-opt-r8mb.oxoflow "$TMPDIR_TEST/opt-r8mb-mut.sh"
rm -f "$R8MB_OUT" "$SB/S1.rastair_mbias.txt"
if ! ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-r8mb-mut.sh" ) > "$TMPDIR_TEST/opt-r8mb-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/opt-r8mb-mut.log" >&2
    fail "mutation self-test: the unguarded rastair_mbias_bwamem3 shell unexpectedly failed"
fi
grep -q '^chr1	10	PARTIAL$' "$R8MB_OUT" \
    || fail "mutation self-test: the unguarded rastair mbias did not publish partial output (test would not catch it)"
rm -f .phase3-audit-mut-opt-r8mb.oxoflow

echo "==> executed optional-any branch: rastair2_mbias_bwamem3 (CpG/mbias, zero-CpG, failure)"
make_variant .phase3-audit-opt-r2mbias.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true
expanded_instance rastair2_mbias_bwamem3 rastair2_mbias_bwamem3_cohort_S1 \
    .phase3-audit-opt-r2mbias.oxoflow "$TMPDIR_TEST/opt-r2mbias.sh"
SB="$TMPDIR_TEST/opt-r2mbias-sb"
mkdir -p "$SB/bin" "$SB/results/bwamem3/deduplicated" "$SB/results/rastair2/mbias" \
    "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
cp -R "$REPO_ROOT/bin/." "$SB/bin/"
printf 'BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t1000\t7\t60\t61\n' > "$SB/refs/FastaRef/reference.fa.fai"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected rastair failure" >&2; exit 1; fi
sub=$1; shift
if [ "$sub" = "per-read" ]; then
    bed=""; args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [ "${args[$i]}" = "--bed" ] && bed=${args[$((i + 1))]}
    done
    [ -n "$bed" ] || { echo "no --bed path" >&2; exit 1; }
    if [ "${STUB_ZERO:-0}" = 1 ]; then
        printf 'chr1\t0\t1\t0\t0\t0\t0\t0\t0\t0\n' | gzip > "$bed"
    else
        printf 'chr1\t0\t1\t0\t0\t0\t0\t0\t0\t3\n' | gzip > "$bed"
    fi
elif [ "$sub" = "mbias" ]; then
    [ -d . ] || exit 1
    printf 'CUTOFF=chr1\t10,10,0,0,0,0\t20,20,0,0,0,0\n' > chr1_cutoffs.txt
    [ "${STUB_OMIT:-0}" = 1 ] || printf '<html><body>mbias plot</body></html>\n' > qc_report.html
else
    echo "unexpected rastair subcommand: $sub" >&2
    exit 1
fi
STUB
R2_HTML="$SB/results/rastair2/mbias/S1.mbias.html"
R2_CUT="$SB/results/rastair2/mbias/S1.cutoffs.txt"
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-r2mbias.sh" ) > "$TMPDIR_TEST/opt-r2mbias.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r2mbias.log" >&2; fail "rastair2_mbias_bwamem3 shell failed"; }
grep -q 'mbias plot' "$R2_HTML" || fail "rastair2_mbias_bwamem3 did not publish the M-bias HTML"
grep -q 'CUTOFF=chr1' "$R2_CUT" \
    || fail "rastair2_mbias_bwamem3 did not select the longest-contig cutoffs"
grep -q -- 'rastair per-read .*--count-clipped --region chr1:1-1000 .*--fasta-file refs/FastaRef/reference.fa' \
    "$SB/calls.log" || fail "rastair2_mbias_bwamem3 did not pass the derived longest-contig region and FASTA"
grep -q -- 'rastair mbias .*--no-vbias --no-gc .*--output-prefix \.' "$SB/calls.log" \
    || fail "rastair2_mbias_bwamem3 did not invoke rastair mbias with the expected flags"
: > "$SB/calls.log"
rm -f "$R2_HTML" "$R2_CUT"
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_ZERO=1 \
    bash "$TMPDIR_TEST/opt-r2mbias.sh" ) > "$TMPDIR_TEST/opt-r2mbias-zero.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-r2mbias-zero.log" >&2; fail "rastair2_mbias_bwamem3 zero-CpG shell failed"; }
grep -q 'no reads with CpGs in range' "$R2_HTML" \
    || fail "rastair2_mbias_bwamem3 zero-CpG branch did not publish the explicit placeholder"
if grep -q '^rastair mbias ' "$SB/calls.log"; then
    fail "rastair2_mbias_bwamem3 zero-CpG branch still invoked rastair mbias"
fi
rm -f "$R2_HTML" "$R2_CUT"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-r2mbias.sh" ) > "$TMPDIR_TEST/opt-r2mbias-fail.log" 2>&1; then
    fail "rastair2_mbias_bwamem3 masked a failing rastair per-read"
fi
[ ! -e "$R2_HTML" ] && [ ! -e "$R2_CUT" ] \
    || fail "rastair2_mbias_bwamem3 published outputs after a failed per-read"
if [ -n "$(find "$SB/tmp" -mindepth 1 -print -quit)" ]; then
    fail "rastair2_mbias_bwamem3 leaked its per-sample scratch directory"
fi
rm -f "$R2_HTML" "$R2_CUT"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=1 \
    bash "$TMPDIR_TEST/opt-r2mbias.sh" ) > "$TMPDIR_TEST/opt-r2mbias-omit.log" 2>&1; then
    fail "rastair2_mbias_bwamem3 accepted a run that wrote no M-bias HTML"
fi
[ ! -e "$R2_HTML" ] && [ ! -e "$R2_CUT" ] \
    || fail "rastair2_mbias_bwamem3 published a missing M-bias HTML"
if [ -n "$(find "$SB/tmp" -mindepth 1 -print -quit)" ]; then
    fail "rastair2_mbias_bwamem3 omitted-HTML run leaked its per-sample scratch directory"
fi

echo "==> executed optional-any branch: filter_cov_targets (PE coverage row, failure)"
make_variant .phase3-audit-opt-fcov.oxoflow run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed
expanded_instance filter_cov_targets filter_cov_targets_cohort_S1 \
    .phase3-audit-opt-fcov.oxoflow "$TMPDIR_TEST/opt-fcov.sh"
SB="$TMPDIR_TEST/opt-fcov-sb"
mkdir -p "$SB/results/bismark/methylation_calls/methylation_coverage" \
    "$SB/results/targeted" "$SB/stubs"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip > \
    "$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
printf 'chr1\t0\t600\n' > "$SB/results/targeted/widened_targets.bed"
make_stub "$SB/stubs/bedtools" <<'STUB'
#!/usr/bin/env bash
printf 'bedtools %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected bedtools failure" >&2; exit 1; fi
cat
STUB
FCOV_OUT="$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.targeted.cov"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/opt-fcov.sh" ) \
    > "$TMPDIR_TEST/opt-fcov.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-fcov.log" >&2; fail "filter_cov_targets shell failed"; }
awk -F '\t' '$1 == "chr1" && $2 == 500 && $3 == 501 && $4 == 50 && $5 == 1 && $6 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$FCOV_OUT" || fail "filter_cov_targets did not preserve the 1-based Bismark coverage row"
grep -q -- 'intersect -a stdin -b results/targeted/widened_targets.bed -wa -u' "$SB/calls.log" \
    || fail "filter_cov_targets did not intersect with the widened targets"
rm -f "$FCOV_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-fcov.sh" ) > "$TMPDIR_TEST/opt-fcov-fail.log" 2>&1; then
    fail "filter_cov_targets masked a failing bedtools pipeline"
fi
[ ! -e "$FCOV_OUT" ] || fail "filter_cov_targets published output after a failed pipeline"
grep -q 'filter_cov_targets failed for sample S1' "$TMPDIR_TEST/opt-fcov-fail.log" \
    || fail "filter_cov_targets failure error lacks detail"
rm -f "$SB/results/bismark/methylation_calls/methylation_coverage/S1_1_val_1_bismark_bt2_pe.deduplicated.bismark.cov.gz"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-fcov.sh" ) > "$TMPDIR_TEST/opt-fcov-missing.log" 2>&1; then
    fail "filter_cov_targets accepted a missing coverage input"
fi
grep -q 'no Bismark coverage file for sample S1' "$TMPDIR_TEST/opt-fcov-missing.log" \
    || fail "filter_cov_targets missing-input error lacks detail"
[ ! -e "$FCOV_OUT" ] || fail "filter_cov_targets published output for a missing input"

echo "==> executed optional-any branches: bedtools_intersect_bwameth CpG/CHG/CHH (track filtering, failure)"
make_variant .phase3-audit-opt-b3ctx.oxoflow aligner=bwameth all_contexts=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed
for ctx in CpG:bedtools_intersect_bwameth CHG:bedtools_intersect_bwameth_chg CHH:bedtools_intersect_bwameth_chh; do
    suffix=${ctx%%:*}; rule=${ctx#*:}
    expanded_instance "$rule" "${rule}_cohort_S1" .phase3-audit-opt-b3ctx.oxoflow \
        "$TMPDIR_TEST/opt-$rule.sh"
    SB="$TMPDIR_TEST/opt-$rule-sb"
    mkdir -p "$SB/results/methyldackel" "$SB/results/targeted" "$SB/stubs"
    printf 'track name=test\nchr1\t500\t501\t50\t1\t1\n' > \
        "$SB/results/methyldackel/S1.markdup.sorted_${suffix}.bedGraph"
    printf 'chr1\t0\t600\n' > "$SB/results/targeted/widened_targets.bed"
    make_stub "$SB/stubs/bedtools" <<'STUB'
#!/usr/bin/env bash
printf 'bedtools %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected bedtools failure" >&2; exit 1; fi
cat
STUB
    OUT="$SB/results/methyldackel/S1.markdup.sorted_${suffix}.targeted.bedGraph"
    ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
        bash "$TMPDIR_TEST/opt-$rule.sh" ) > "$TMPDIR_TEST/opt-$rule.log" 2>&1 \
        || { cat "$TMPDIR_TEST/opt-$rule.log" >&2; fail "$rule shell failed"; }
    awk -F '\t' '$1 == "chr1" && $2 == 500 && $3 == 501 && $4 == 50 && $5 == 1 && $6 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
        "$OUT" || fail "$rule did not publish the filtered $suffix row"
    if grep -q '^track' "$OUT"; then fail "$rule kept a track header line"; fi
    grep -q -- 'intersect -header -a stdin -b results/targeted/widened_targets.bed -wa -u' \
        "$SB/calls.log" || fail "$rule did not pass the expected bedtools flags"
    rm -f "$OUT"
    if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
        bash "$TMPDIR_TEST/opt-$rule.sh" ) > "$TMPDIR_TEST/opt-$rule-fail.log" 2>&1; then
        fail "$rule masked a failing bedtools pipeline"
    fi
    [ ! -e "$OUT" ] || fail "$rule published output after a failed pipeline"
    grep -q "$rule failed for sample S1" "$TMPDIR_TEST/opt-$rule-fail.log" \
        || fail "$rule failure error lacks detail"
    rm -f "$SB/results/methyldackel/S1.markdup.sorted_${suffix}.bedGraph"
    if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
        bash "$TMPDIR_TEST/opt-$rule.sh" ) > "$TMPDIR_TEST/opt-$rule-missing.log" 2>&1; then
        fail "$rule accepted a missing $suffix bedGraph"
    fi
    grep -q "no MethylDackel $suffix bedGraph for sample S1" "$TMPDIR_TEST/opt-$rule-missing.log" \
        || fail "$rule missing-input error lacks detail"
    [ ! -e "$OUT" ] || fail "$rule published output for a missing input"
done

echo "==> executed optional-any branch: picard_collecthsmetrics_bwamem3 (metrics + failure)"
make_variant .phase3-audit-opt-hs.oxoflow aligner=bwamem3 run_targeted_sequencing=true \
    collecthsmetrics=true target_regions_file=test/fixtures/refs/targets.bed
expanded_instance picard_collecthsmetrics_bwamem3 picard_collecthsmetrics_bwamem3_cohort_S1 \
    .phase3-audit-opt-hs.oxoflow "$TMPDIR_TEST/opt-hs.sh"
SB="$TMPDIR_TEST/opt-hs-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/enrichment_metrics" \
    "$SB/refs/FastaRef" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'chr1\t1\t100\t+\ttarget\n' > "$SB/results/enrichment_metrics/target_regions.intervallist"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
make_stub "$SB/stubs/picard" <<'STUB'
#!/usr/bin/env bash
printf 'picard %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected Picard failure" >&2; exit 1; fi
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--OUTPUT" ] && out=${args[$((i + 1))]}
done
[ -n "$out" ] || { echo "no --OUTPUT" >&2; exit 1; }
[ "${STUB_OMIT:-0}" = 1 ] && exit 0
printf 'BAIT_SET\tS1\nMEAN_TARGET_COVERAGE\t42.5\n' > "$out"
STUB
HS_OUT="$SB/results/enrichment_metrics/S1.CollectHsMetrics.coverage_metrics"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" bash "$TMPDIR_TEST/opt-hs.sh" ) \
    > "$TMPDIR_TEST/opt-hs.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-hs.log" >&2; fail "picard_collecthsmetrics_bwamem3 shell failed"; }
grep -q '^MEAN_TARGET_COVERAGE	42.5$' "$HS_OUT" \
    || fail "picard_collecthsmetrics_bwamem3 did not publish the metrics"
grep -q -- 'CollectHsMetrics --MINIMUM_MAPPING_QUALITY 20 --COVERAGE_CAP 1000 --NEAR_DISTANCE 500' \
    "$SB/calls.log" || fail "picard_collecthsmetrics_bwamem3 did not pass the upstream metric parameters"
grep -q -- '--REFERENCE_SEQUENCE refs/FastaRef/reference.fa --BAIT_INTERVALS results/enrichment_metrics/target_regions.intervallist' \
    "$SB/calls.log" || fail "picard_collecthsmetrics_bwamem3 did not pass reference and interval list"
rm -f "$HS_OUT"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-hs.sh" ) > "$TMPDIR_TEST/opt-hs-fail.log" 2>&1; then
    fail "picard_collecthsmetrics_bwamem3 masked a failing Picard"
fi
[ ! -e "$HS_OUT" ] || fail "picard_collecthsmetrics_bwamem3 published metrics after a failure"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=1 \
    bash "$TMPDIR_TEST/opt-hs.sh" ) > "$TMPDIR_TEST/opt-hs-omit.log" 2>&1; then
    fail "picard_collecthsmetrics_bwamem3 accepted a run that wrote no metrics"
fi
[ ! -e "$HS_OUT" ] || fail "picard_collecthsmetrics_bwamem3 published missing metrics"
grep -q 'Picard CollectHsMetrics wrote no metrics for sample S1' "$TMPDIR_TEST/opt-hs-omit.log" \
    || fail "picard_collecthsmetrics_bwamem3 missing-output error lacks detail"

echo "==> executed optional-any branch: methylsieve_collate (candidate selection, scratch, failure)"
make_variant .phase3-audit-opt-sieve.oxoflow aligner=bwamem3 run_methylsieve=true
expanded_instance methylsieve_collate methylsieve_collate_cohort_S1 \
    .phase3-audit-opt-sieve.oxoflow "$TMPDIR_TEST/opt-sieve.sh"
SB="$TMPDIR_TEST/opt-sieve-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/methylsieve/collate" \
    "$SB/tmp" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected samtools failure" >&2; exit 1; fi
[ "$1" = "collate" ] || { echo "unexpected samtools subcommand: $1" >&2; exit 1; }
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}
done
[ -n "$out" ] || { echo "no -o path" >&2; exit 1; }
[ "${STUB_OMIT:-0}" = 1 ] && exit 0
printf 'COLLATED-BAM\n' > "$out"
STUB
SIEVE_OUT="$SB/results/methylsieve/collate/S1.collated.bam"
( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-sieve.sh" ) > "$TMPDIR_TEST/opt-sieve.log" 2>&1 \
    || { cat "$TMPDIR_TEST/opt-sieve.log" >&2; fail "methylsieve_collate shell failed"; }
grep -qFx 'COLLATED-BAM' "$SIEVE_OUT" \
    || fail "methylsieve_collate did not publish the collated BAM"
grep -q 'samtools collate --input-fmt-option filter=!(flag & 0xD00) -T ' "$SB/calls.log" \
    && grep -qE -- '-T .*/methylsieve_collate\.S1\.[^/]+/collate_tmp ' "$SB/calls.log" \
    || fail "methylsieve_collate did not use a per-sample scratch collate temp dir"
grep -q 'results/bwamem3/deduplicated/S1.markdup.sorted.bam' "$SB/calls.log" \
    || fail "methylsieve_collate did not select the bwamem3 final BAM"
if [ -n "$(find "$SB/tmp" -mindepth 1 -print -quit)" ]; then
    fail "methylsieve_collate leaked its per-sample scratch directory"
fi
rm -f "$SIEVE_OUT"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1 \
    bash "$TMPDIR_TEST/opt-sieve.sh" ) > "$TMPDIR_TEST/opt-sieve-fail.log" 2>&1; then
    fail "methylsieve_collate masked a failing samtools collate"
fi
[ ! -e "$SIEVE_OUT" ] || fail "methylsieve_collate published output after a failed collate"
rm -f "$SIEVE_OUT"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_OMIT=1 \
    bash "$TMPDIR_TEST/opt-sieve.sh" ) > "$TMPDIR_TEST/opt-sieve-omit.log" 2>&1; then
    fail "methylsieve_collate accepted a run that wrote no collated BAM"
fi
[ ! -e "$SIEVE_OUT" ] || fail "methylsieve_collate published a missing collated BAM"
rm -f "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
if ( cd "$SB" && TMPDIR="$SB/tmp" PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/opt-sieve.sh" ) > "$TMPDIR_TEST/opt-sieve-missing.log" 2>&1; then
    fail "methylsieve_collate accepted missing candidate BAMs"
fi
grep -q 'run_methylsieve found no final BAM for sample S1' "$TMPDIR_TEST/opt-sieve-missing.log" \
    || fail "methylsieve_collate missing-input error lacks detail"
[ ! -e "$SIEVE_OUT" ] || fail "methylsieve_collate published output without a candidate BAM"
