#!/usr/bin/env bash
# Audit 2026-12-31 P2 (deferred findings) for oxo-flow-methylseq.
#
# Sourced by test/run.sh after the shared helpers and the earlier audit
# suites. Covers three deferred findings from PR #26:
#   M-P2-2: pre-deduplication samtools flagstat/stats/idxstats routing and
#           `samtools stats --reference` for bwameth/bwamem (plus UMI,
#           skip_deduplication and rrbs routes; bwa-mem3 final-BAM checks).
#   M-P2-4: MethylDackel extracts every context (CpG/CHG/CHH) and publishes
#           all requested MethylKit tables when methyl_kit + all_contexts.
#   M-P2-6: Bismark control extractor uses the shared module options
#           (--comprehensive, --cutoff, --ignore, --ignore_3prime,
#           --no_overlap/--include_overlap, --ignore_r2, 3' R2 ignore,
#           --report) plus meta.controls --CX, with SE gating and a
#           published canonical splitting report.
# Every branch has executed plan/shell tests with numeric assertions,
# failure injection, stale clearing/rerun checks and mutation self-tests.

# Normalize TMPDIR_TEST: macOS TMPDIR ends with a slash, so the mktemp
# template in run.sh yields a double slash that shells normalize via $PWD.
TMPDIR_TEST=$(cd "$TMPDIR_TEST" && pwd)

p2_assert_off() {
    local plan=$1 rule=$2 message=$3
    if plan_rule_state "$plan" "$rule" "run:"; then
        fail "$message"
    fi
    if [ "$ENGINE_OPTIONAL_ANY_SKIP" = 1 ] && is_optional_any_rule "$rule" \
        && plan_rule_state "$plan" "$rule" "skip: optional inputs missing\]"; then
        fail "$message"
    fi
}

p2_dryrun() {
    local out=$1
    shift
    if ! "$OXO" dry-run main.oxoflow --samples first:1 "$@" > "$out" 2>&1; then
        cat "$out" >&2
        fail "P2 dry-run failed: $*"
    fi
}

p2_run_shell() {
    local sb=$1 shell=$2 log=$3
    shift 3
    ( cd "$sb" && env TMPDIR="$sb/tmp" PATH="$sb/stubs:$PATH" STUB_LOG="$sb/calls.log" \
        "$@" bash "$shell" ) > "$log" 2>&1
}

p2_assert_scratch_clean() {
    local sb=$1 context=$2
    if [ -n "$(find "$sb/tmp" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        find "$sb/tmp" -mindepth 1 -maxdepth 2 -print >&2
        fail "$context leaked scratch files under TMPDIR"
    fi
}

p2_write_samtools_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "${STUB_LOG:?}"
args=("$@")
sub=${args[0]}
last=""
for a in "${args[@]}"; do last=$a; done
[ -f "$last" ] || { echo "missing BAM argument: $last" >&2; exit 1; }
if [ "${STUB_FAIL:-0}" = 1 ]; then
    case "$sub" in
        flagstat) printf '%s + 0 in total\n' "${STUB_TAG:-1000}" ;;
        stats) printf '# partial stats\nSN\traw total sequences:\t%s\n' "${STUB_TAG:-1000}" ;;
        idxstats) printf 'chr1\t%s\t10\t1\n' "${STUB_TAG:-1000}" ;;
    esac
    echo "injected samtools $sub failure" >&2
    exit 1
fi
[ "${STUB_EMPTY:-0}" = 1 ] && exit 0
tag=${STUB_TAG:-1000}
case "$sub" in
    flagstat)
        printf '%s + 0 in total (QC-passed reads + QC-failed reads)\n100 + 0 duplicates\n' "$tag"
        ;;
    stats)
        printf '# This file was produced by samtools stats\n'
        printf 'SN\traw total sequences:\t%s\n' "$tag"
        printf 'SN\taverage length:\t%s\n' "$((tag / 10))"
        ;;
    idxstats)
        printf 'chr1\t%s\t10\t1\n*\t0\t0\t1\n' "$tag"
        ;;
    *)
        echo "unexpected samtools subcommand: $sub" >&2
        exit 1
        ;;
esac
STUB
}

echo "==> M-P2-2 plan routing: bismark/bismark_hisat have no samtools stats rules"
for a in bismark bismark_hisat; do
    p2_dryrun "$TMPDIR_TEST/p2-st-$a.plan" aligner="$a"
    for r in samtools_flagstat samtools_stats samtools_idxstats \
             samtools_flagstat_bwamem3 samtools_stats_bwamem3 samtools_idxstats_bwamem3; do
        p2_assert_off "$TMPDIR_TEST/p2-st-$a.plan" "$r" \
            "aligner=$a wrongly plans $r"
    done
done

echo "==> M-P2-2 plan routing: bwameth non-UMI vs UMI/rrbs/skip_deduplication"
p2_dryrun "$TMPDIR_TEST/p2-st-bwameth.plan" aligner=bwameth
assert_runs "$TMPDIR_TEST/p2-st-bwameth.plan" samtools_flagstat \
    "bwameth non-UMI does not plan samtools_flagstat"
assert_runs "$TMPDIR_TEST/p2-st-bwameth.plan" samtools_stats \
    "bwameth non-UMI does not plan samtools_stats"
for r in samtools_idxstats samtools_flagstat_bwamem3 samtools_stats_bwamem3 samtools_idxstats_bwamem3; do
    p2_assert_off "$TMPDIR_TEST/p2-st-bwameth.plan" "$r" \
        "bwameth non-UMI wrongly plans $r"
done
p2_dryrun "$TMPDIR_TEST/p2-st-bwameth-umi.plan" aligner=bwameth with_umi=true \
    "umi_read_structure=8M+T 8M+T"
for r in samtools_flagstat samtools_stats samtools_idxstats; do
    assert_runs "$TMPDIR_TEST/p2-st-bwameth-umi.plan" "$r" \
        "bwameth UMI does not plan $r"
done
p2_dryrun "$TMPDIR_TEST/p2-st-bwameth-umi-skip.plan" aligner=bwameth with_umi=true \
    "umi_read_structure=8M+T 8M+T" skip_deduplication=true
for r in samtools_flagstat samtools_stats; do
    assert_runs "$TMPDIR_TEST/p2-st-bwameth-umi-skip.plan" "$r" \
        "bwameth UMI skip_deduplication does not plan $r"
done
p2_assert_off "$TMPDIR_TEST/p2-st-bwameth-umi-skip.plan" samtools_idxstats \
    "bwameth UMI skip_deduplication wrongly plans samtools_idxstats"
p2_dryrun "$TMPDIR_TEST/p2-st-bwameth-rrbs.plan" aligner=bwameth rrbs=true
for r in samtools_flagstat samtools_stats; do
    assert_runs "$TMPDIR_TEST/p2-st-bwameth-rrbs.plan" "$r" \
        "bwameth rrbs does not plan $r"
done
p2_assert_off "$TMPDIR_TEST/p2-st-bwameth-rrbs.plan" samtools_idxstats \
    "bwameth rrbs (non-UMI) wrongly plans samtools_idxstats"

echo "==> M-P2-2 plan routing: bwamem (default, skip_deduplication, rrbs, UMI)"
for spec in plain: skip:skip_deduplication=true rrbs:rrbs=true umi:with_umi=true,umi_read_structure=8M+T\ 8M+T; do
    name=${spec%%:*}
    rest=${spec#*:}
    args=(aligner=bwamem)
    if [ -n "$rest" ]; then
        IFS=',' read -r -a extra <<< "$rest"
        args+=("${extra[@]}")
    fi
    p2_dryrun "$TMPDIR_TEST/p2-st-bwamem-$name.plan" "${args[@]}"
    for r in samtools_flagstat samtools_stats samtools_idxstats; do
        assert_runs "$TMPDIR_TEST/p2-st-bwamem-$name.plan" "$r" \
            "bwamem $name route does not plan $r"
    done
    for r in samtools_flagstat_bwamem3 samtools_stats_bwamem3 samtools_idxstats_bwamem3; do
        p2_assert_off "$TMPDIR_TEST/p2-st-bwamem-$name.plan" "$r" \
            "bwamem $name route wrongly plans $r"
    done
done

echo "==> M-P2-2 plan routing: bwamem3 (default, skip_deduplication, rrbs, UMI)"
for spec in plain: skip:skip_deduplication=true rrbs:rrbs=true umi:with_umi=true,umi_read_structure=8M+T\ 8M+T; do
    name=${spec%%:*}
    rest=${spec#*:}
    args=(aligner=bwamem3)
    if [ -n "$rest" ]; then
        IFS=',' read -r -a extra <<< "$rest"
        args+=("${extra[@]}")
    fi
    p2_dryrun "$TMPDIR_TEST/p2-st-bwamem3-$name.plan" "${args[@]}"
    for r in samtools_flagstat_bwamem3 samtools_stats_bwamem3 samtools_idxstats_bwamem3; do
        assert_runs "$TMPDIR_TEST/p2-st-bwamem3-$name.plan" "$r" \
            "bwamem3 $name route does not plan $r"
    done
    for r in samtools_flagstat samtools_stats samtools_idxstats; do
        p2_assert_off "$TMPDIR_TEST/p2-st-bwamem3-$name.plan" "$r" \
            "bwamem3 $name route wrongly plans $r"
    done
done

echo "==> M-P2-2 executed: samtools_flagstat prefers pre-dedup sorted alignment (bwameth)"
make_variant .phase3-p2-st-bwameth.oxoflow aligner=bwameth
expanded_instance samtools_flagstat samtools_flagstat_cohort_S1 \
    .phase3-p2-st-bwameth.oxoflow "$TMPDIR_TEST/p2-flagstat.sh"
SB="$TMPDIR_TEST/p2-flagstat-sb"
mkdir -p "$SB/results/bwameth/alignments" "$SB/results/bwameth/deduplicated" \
    "$SB/results/bwameth/alignments/samtools_stats" "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
printf 'ALIGN-BAM\n' > "$SB/results/bwameth/alignments/S1.sorted.bam"
printf 'DEDUP-BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
p2_write_samtools_stub "$SB/stubs/samtools"
printf 'stale published\n' > "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat"
printf 'stale cwd\n' > "$SB/S1.flagstat"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-flagstat.sh" "$TMPDIR_TEST/p2-flagstat.log" STUB_TAG=1000; then
    cat "$TMPDIR_TEST/p2-flagstat.log" >&2
    fail "samtools_flagstat shell failed"
fi
grep -qxF 'samtools flagstat --threads 4 results/bwameth/alignments/S1.sorted.bam' "$SB/calls.log" \
    || { cat "$SB/calls.log" >&2; fail "samtools_flagstat did not run on the pre-deduplication sorted alignment"; }
grep -q '^1000 + 0 in total' "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat" \
    || fail "samtools_flagstat did not publish the numeric flagstat row"
[ ! -e "$SB/S1.flagstat" ] || fail "samtools_flagstat left its cwd output behind"
rm -f "$SB/results/bwameth/alignments/S1.sorted.bam"
: > "$SB/calls.log"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-flagstat.sh" "$TMPDIR_TEST/p2-flagstat-fallback.log" STUB_TAG=2000; then
    cat "$TMPDIR_TEST/p2-flagstat-fallback.log" >&2
    fail "samtools_flagstat dedup fallback shell failed"
fi
grep -qxF 'samtools flagstat --threads 4 results/bwameth/deduplicated/S1.markdup.sorted.bam' "$SB/calls.log" \
    || fail "samtools_flagstat did not fall back to the deduplicated UMI BAM"
grep -q '^2000 + 0 in total' "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat" \
    || fail "samtools_flagstat fallback did not replace the stale numeric row"
rm -f "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-flagstat.sh" "$TMPDIR_TEST/p2-flagstat-missing.log"; then
    fail "samtools_flagstat accepted a missing BAM"
fi
grep -q 'samtools flagstat failed for sample S1: no input BAM' "$TMPDIR_TEST/p2-flagstat-missing.log" \
    || fail "samtools_flagstat missing-BAM error lacks detail"
[ ! -e "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat" ] \
    || fail "samtools_flagstat published output for a missing BAM"
printf 'ALIGN-BAM\n' > "$SB/results/bwameth/alignments/S1.sorted.bam"
printf 'stale\n' > "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat"
printf 'stale cwd\n' > "$SB/S1.flagstat"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-flagstat.sh" "$TMPDIR_TEST/p2-flagstat-fail.log" STUB_FAIL=1; then
    fail "samtools_flagstat masked a failing samtools flagstat"
fi
grep -q 'samtools flagstat failed for sample S1' "$TMPDIR_TEST/p2-flagstat-fail.log" \
    || fail "samtools_flagstat failure error lacks detail"
[ ! -e "$SB/results/bwameth/alignments/samtools_stats/S1.flagstat" ] \
    && [ ! -e "$SB/S1.flagstat" ] \
    || fail "samtools_flagstat published partial output after failure"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-flagstat.sh" "$TMPDIR_TEST/p2-flagstat-empty.log" STUB_EMPTY=1; then
    fail "samtools_flagstat accepted an empty flagstat"
fi
grep -q 'samtools flagstat wrote no output for sample S1' "$TMPDIR_TEST/p2-flagstat-empty.log" \
    || fail "samtools_flagstat empty-output error lacks detail"
p2_assert_scratch_clean "$SB" "samtools_flagstat"

echo "==> M-P2-2 executed: samtools_stats passes --reference and prefers pre-dedup sorted alignment"
expanded_instance samtools_stats samtools_stats_cohort_S1 \
    .phase3-p2-st-bwameth.oxoflow "$TMPDIR_TEST/p2-stats.sh"
SB="$TMPDIR_TEST/p2-stats-sb"
mkdir -p "$SB/results/bwameth/alignments" "$SB/results/bwameth/deduplicated" \
    "$SB/results/bwameth/alignments/samtools_stats" "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
printf 'ALIGN-BAM\n' > "$SB/results/bwameth/alignments/S1.sorted.bam"
printf 'DEDUP-BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
p2_write_samtools_stub "$SB/stubs/samtools"
printf 'stale published\n' > "$SB/results/bwameth/alignments/samtools_stats/S1.stats"
printf 'stale cwd\n' > "$SB/S1.stats"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-stats.sh" "$TMPDIR_TEST/p2-stats.log" STUB_TAG=1000; then
    cat "$TMPDIR_TEST/p2-stats.log" >&2
    fail "samtools_stats shell failed"
fi
grep -qxF 'samtools stats --threads 1 --reference refs/FastaRef/reference.fa results/bwameth/alignments/S1.sorted.bam' "$SB/calls.log" \
    || { cat "$SB/calls.log" >&2; fail "samtools_stats did not pass --reference and the pre-dedup alignment"; }
awk -F '\t' '$1 == "SN" && $2 == "raw total sequences:" && $3 == 1000 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwameth/alignments/samtools_stats/S1.stats" \
    || fail "samtools_stats did not publish the numeric raw-sequence row"
[ ! -e "$SB/S1.stats" ] || fail "samtools_stats left its cwd output behind"
rm -f "$SB/results/bwameth/alignments/S1.sorted.bam"
: > "$SB/calls.log"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-stats.sh" "$TMPDIR_TEST/p2-stats-fallback.log" STUB_TAG=2000; then
    cat "$TMPDIR_TEST/p2-stats-fallback.log" >&2
    fail "samtools_stats dedup fallback shell failed"
fi
grep -qxF 'samtools stats --threads 1 --reference refs/FastaRef/reference.fa results/bwameth/deduplicated/S1.markdup.sorted.bam' "$SB/calls.log" \
    || fail "samtools_stats did not fall back to the deduplicated UMI BAM with --reference"
awk -F '\t' '$1 == "SN" && $2 == "raw total sequences:" && $3 == 2000 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwameth/alignments/samtools_stats/S1.stats" \
    || fail "samtools_stats fallback did not replace the stale numeric row"
rm -f "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-stats.sh" "$TMPDIR_TEST/p2-stats-missing-bam.log"; then
    fail "samtools_stats accepted a missing BAM"
fi
grep -q 'samtools stats failed for sample S1: no input BAM' "$TMPDIR_TEST/p2-stats-missing-bam.log" \
    || fail "samtools_stats missing-BAM error lacks detail"
printf 'ALIGN-BAM\n' > "$SB/results/bwameth/alignments/S1.sorted.bam"
rm -f "$SB/refs/FastaRef/reference.fa"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-stats.sh" "$TMPDIR_TEST/p2-stats-missing-ref.log"; then
    fail "samtools_stats accepted a missing reference FASTA"
fi
grep -q 'samtools stats failed for sample S1: no reference FASTA' "$TMPDIR_TEST/p2-stats-missing-ref.log" \
    || fail "samtools_stats missing-reference error lacks detail"
[ ! -e "$SB/results/bwameth/alignments/samtools_stats/S1.stats" ] \
    || fail "samtools_stats published output without a reference FASTA"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'stale\n' > "$SB/results/bwameth/alignments/samtools_stats/S1.stats"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-stats.sh" "$TMPDIR_TEST/p2-stats-fail.log" STUB_FAIL=1; then
    fail "samtools_stats masked a failing samtools stats"
fi
grep -q 'samtools stats failed for sample S1' "$TMPDIR_TEST/p2-stats-fail.log" \
    || fail "samtools_stats failure error lacks detail"
[ ! -e "$SB/results/bwameth/alignments/samtools_stats/S1.stats" ] \
    && [ ! -e "$SB/S1.stats" ] \
    || fail "samtools_stats published partial output after failure"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-stats.sh" "$TMPDIR_TEST/p2-stats-empty.log" STUB_EMPTY=1; then
    fail "samtools_stats accepted an empty stats file"
fi
grep -q 'samtools stats wrote no output for sample S1' "$TMPDIR_TEST/p2-stats-empty.log" \
    || fail "samtools_stats empty-output error lacks detail"
p2_assert_scratch_clean "$SB" "samtools_stats"

echo "==> M-P2-2 executed: samtools_idxstats (bwamem pre-dedup, fallback, failures)"
make_variant .phase3-p2-st-bwamem.oxoflow aligner=bwamem
expanded_instance samtools_idxstats samtools_idxstats_cohort_S1 \
    .phase3-p2-st-bwamem.oxoflow "$TMPDIR_TEST/p2-idxstats.sh"
SB="$TMPDIR_TEST/p2-idxstats-sb"
mkdir -p "$SB/results/bwamem/alignments" "$SB/results/bwamem/deduplicated" \
    "$SB/results/bwamem/alignments/samtools_stats" "$SB/tmp" "$SB/stubs"
printf 'ALIGN-BAM\n' > "$SB/results/bwamem/alignments/S1.sorted.bam"
printf 'DEDUP-BAM\n' > "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
p2_write_samtools_stub "$SB/stubs/samtools"
printf 'stale published\n' > "$SB/results/bwamem/alignments/samtools_stats/S1.idxstats"
printf 'stale cwd\n' > "$SB/S1.idxstats"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-idxstats.sh" "$TMPDIR_TEST/p2-idxstats.log" STUB_TAG=1000; then
    cat "$TMPDIR_TEST/p2-idxstats.log" >&2
    fail "samtools_idxstats shell failed"
fi
grep -qxF 'samtools idxstats --threads 0 results/bwamem/alignments/S1.sorted.bam' "$SB/calls.log" \
    || { cat "$SB/calls.log" >&2; fail "samtools_idxstats did not select the pre-deduplication bwamem alignment BAM"; }
awk -F '\t' '$1 == "chr1" && $2 == 1000 && $3 == 10 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwamem/alignments/samtools_stats/S1.idxstats" \
    || fail "samtools_idxstats did not publish the numeric chr1 row"
[ ! -e "$SB/S1.idxstats" ] || fail "samtools_idxstats left its cwd output behind"
rm -f "$SB/results/bwamem/alignments/S1.sorted.bam"
: > "$SB/calls.log"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-idxstats.sh" "$TMPDIR_TEST/p2-idxstats-fallback.log" STUB_TAG=2000; then
    cat "$TMPDIR_TEST/p2-idxstats-fallback.log" >&2
    fail "samtools_idxstats fallback shell failed"
fi
grep -qxF 'samtools idxstats --threads 0 results/bwamem/deduplicated/S1.markdup.sorted.bam' "$SB/calls.log" \
    || fail "samtools_idxstats did not fall back to the deduplicated BAM"
awk -F '\t' '$1 == "chr1" && $2 == 2000 && $3 == 10 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwamem/alignments/samtools_stats/S1.idxstats" \
    || fail "samtools_idxstats fallback did not replace the stale numeric row"
rm -f "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-idxstats.sh" "$TMPDIR_TEST/p2-idxstats-missing.log"; then
    fail "samtools_idxstats accepted a missing BAM"
fi
grep -q 'samtools idxstats failed for sample S1: no input BAM' "$TMPDIR_TEST/p2-idxstats-missing.log" \
    || fail "samtools_idxstats missing-BAM error lacks detail"
printf 'ALIGN-BAM\n' > "$SB/results/bwamem/alignments/S1.sorted.bam"
printf 'stale\n' > "$SB/results/bwamem/alignments/samtools_stats/S1.idxstats"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-idxstats.sh" "$TMPDIR_TEST/p2-idxstats-fail.log" STUB_FAIL=1; then
    fail "samtools_idxstats masked a failing samtools idxstats"
fi
grep -q 'samtools idxstats failed for sample S1' "$TMPDIR_TEST/p2-idxstats-fail.log" \
    || fail "samtools_idxstats failure error lacks detail"
[ ! -e "$SB/results/bwamem/alignments/samtools_stats/S1.idxstats" ] \
    && [ ! -e "$SB/S1.idxstats" ] \
    || fail "samtools_idxstats published partial output after failure"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-idxstats.sh" "$TMPDIR_TEST/p2-idxstats-empty.log" STUB_EMPTY=1; then
    fail "samtools_idxstats accepted an empty idxstats file"
fi
grep -q 'samtools idxstats wrote no output for sample S1' "$TMPDIR_TEST/p2-idxstats-empty.log" \
    || fail "samtools_idxstats empty-output error lacks detail"
p2_assert_scratch_clean "$SB" "samtools_idxstats"

echo "==> M-P2-2 executed: samtools_idxstats UMI bwameth route reads final deduplicated BAM"
make_variant .phase3-p2-st-bwameth-umi.oxoflow aligner=bwameth with_umi=true \
    "umi_read_structure=8M+T 8M+T"
expanded_instance samtools_idxstats samtools_idxstats_cohort_S1 \
    .phase3-p2-st-bwameth-umi.oxoflow "$TMPDIR_TEST/p2-idxstats-umi.sh"
SB="$TMPDIR_TEST/p2-idxstats-umi-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/bwameth/alignments/samtools_stats" \
    "$SB/tmp" "$SB/stubs"
printf 'DEDUP-UMI-BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
p2_write_samtools_stub "$SB/stubs/samtools"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-idxstats-umi.sh" "$TMPDIR_TEST/p2-idxstats-umi.log" STUB_TAG=3000; then
    cat "$TMPDIR_TEST/p2-idxstats-umi.log" >&2
    fail "samtools_idxstats UMI shell failed"
fi
grep -qxF 'samtools idxstats --threads 0 results/bwameth/deduplicated/S1.markdup.sorted.bam' "$SB/calls.log" \
    || { cat "$SB/calls.log" >&2; fail "samtools_idxstats UMI route did not select the deduplicated BAM"; }
awk -F '\t' '$1 == "chr1" && $2 == 3000 && $3 == 10 && $4 == 1 { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwameth/alignments/samtools_stats/S1.idxstats" \
    || fail "samtools_idxstats UMI route did not publish numeric rows"
p2_assert_scratch_clean "$SB" "samtools_idxstats UMI"

echo "==> M-P2-2 executed: bwa-mem3 final-BAM samtools rules (dedup-first, fallback, failures)"
make_variant .phase3-p2-st-bwamem3.oxoflow aligner=bwamem3
for sub in flagstat stats idxstats; do
    rule="samtools_${sub}_bwamem3"
    expanded_instance "$rule" "${rule}_cohort_S1" .phase3-p2-st-bwamem3.oxoflow \
        "$TMPDIR_TEST/p2-$rule.sh"
    SB="$TMPDIR_TEST/p2-$rule-sb"
    mkdir -p "$SB/results/bwamem3/alignments" "$SB/results/bwamem3/deduplicated" \
        "$SB/results/bwamem3/alignments/samtools_stats" "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
    printf 'ALIGN-BAM\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
    printf 'DEDUP-BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
    printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
    p2_write_samtools_stub "$SB/stubs/samtools"
    out_rel="results/bwamem3/alignments/samtools_stats/S1.$sub"
    threads=4
    [ "$sub" = stats ] && threads=1
    [ "$sub" = idxstats ] && threads=0
    if [ "$sub" = stats ]; then
        dedup_args="samtools stats --threads 1 --reference refs/FastaRef/reference.fa results/bwamem3/deduplicated/S1.markdup.sorted.bam"
        align_args="samtools stats --threads 1 --reference refs/FastaRef/reference.fa results/bwamem3/alignments/S1.sorted.bam"
    else
        dedup_args="samtools $sub --threads $threads results/bwamem3/deduplicated/S1.markdup.sorted.bam"
        align_args="samtools $sub --threads $threads results/bwamem3/alignments/S1.sorted.bam"
    fi
    printf 'stale published\n' > "$SB/$out_rel"
    printf 'stale cwd\n' > "$SB/S1.$sub"
    if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-$rule.sh" "$TMPDIR_TEST/p2-$rule.log" STUB_TAG=4000; then
        cat "$TMPDIR_TEST/p2-$rule.log" >&2
        fail "$rule shell failed"
    fi
    grep -qxF "$dedup_args" "$SB/calls.log" \
        || { cat "$SB/calls.log" >&2; fail "$rule did not select the final deduplicated BAM"; }
    [ -s "$SB/$out_rel" ] || fail "$rule did not publish its output"
    grep -q '4000' "$SB/$out_rel" || fail "$rule did not publish the numeric row"
    [ ! -e "$SB/S1.$sub" ] || fail "$rule left its cwd output behind"
    rm -f "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
    : > "$SB/calls.log"
    if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-$rule.sh" "$TMPDIR_TEST/p2-$rule-fallback.log" STUB_TAG=5000; then
        cat "$TMPDIR_TEST/p2-$rule-fallback.log" >&2
        fail "$rule fallback shell failed"
    fi
    grep -qxF "$align_args" "$SB/calls.log" \
        || fail "$rule did not fall back to the sorted alignment BAM"
    grep -q '5000' "$SB/$out_rel" || fail "$rule fallback did not replace the numeric row"
    rm -f "$SB/results/bwamem3/alignments/S1.sorted.bam"
    if p2_run_shell "$SB" "$TMPDIR_TEST/p2-$rule.sh" "$TMPDIR_TEST/p2-$rule-missing.log"; then
        fail "$rule accepted a missing BAM"
    fi
    grep -q "samtools $sub failed for sample S1: no input BAM" "$TMPDIR_TEST/p2-$rule-missing.log" \
        || fail "$rule missing-BAM error lacks detail"
    [ ! -e "$SB/$out_rel" ] || fail "$rule published output for a missing BAM"
    if [ "$sub" = stats ]; then
        printf 'DEDUP-BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
        rm -f "$SB/refs/FastaRef/reference.fa"
        if p2_run_shell "$SB" "$TMPDIR_TEST/p2-$rule.sh" "$TMPDIR_TEST/p2-$rule-missing-ref.log"; then
            fail "$rule accepted a missing reference FASTA"
        fi
        grep -q "samtools $sub failed for sample S1: no reference FASTA" "$TMPDIR_TEST/p2-$rule-missing-ref.log" \
            || fail "$rule missing-reference error lacks detail"
        [ ! -e "$SB/$out_rel" ] || fail "$rule published output without a reference FASTA"
        printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
    else
        printf 'DEDUP-BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
    fi
    printf 'stale\n' > "$SB/$out_rel"
    if p2_run_shell "$SB" "$TMPDIR_TEST/p2-$rule.sh" "$TMPDIR_TEST/p2-$rule-fail.log" STUB_FAIL=1; then
        fail "$rule masked a failing samtools run"
    fi
    grep -q "samtools $sub failed for sample S1" "$TMPDIR_TEST/p2-$rule-fail.log" \
        || fail "$rule failure error lacks detail"
    [ ! -e "$SB/$out_rel" ] && [ ! -e "$SB/S1.$sub" ] \
        || fail "$rule published partial output after failure"
    if p2_run_shell "$SB" "$TMPDIR_TEST/p2-$rule.sh" "$TMPDIR_TEST/p2-$rule-empty.log" STUB_EMPTY=1; then
        fail "$rule accepted an empty output"
    fi
    grep -q "samtools $sub wrote no output for sample S1" "$TMPDIR_TEST/p2-$rule-empty.log" \
        || fail "$rule empty-output error lacks detail"
    p2_assert_scratch_clean "$SB" "$rule"
done

echo "==> M-P2-2 executed: multiqc_bwameth stages the new idxstats input"
expanded_instance multiqc_bwameth multiqc_bwameth .phase3-p2-st-bwameth.oxoflow \
    "$TMPDIR_TEST/p2-mqc-bwameth.sh"
SB="$TMPDIR_TEST/p2-mqc-bwameth-sb"
mkdir -p "$SB/results/fastqc/zips" "$SB/results/pipeline_info" \
    "$SB/results/bwameth/alignments/samtools_stats" "$SB/stubs" "$SB/tmp"
printf 'zip\n' > "$SB/results/fastqc/zips/S1_1_fastqc.zip"
printf 'yml\n' > "$SB/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
printf 'chr1\t10\t10\t1\n' > "$SB/results/bwameth/alignments/samtools_stats/S1.idxstats"
make_stub "$SB/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
args=("$@")
out=""; work=""
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--outdir" ] && out=${args[$((i + 1))]}
done
work=${args[$((${#args[@]} - 1))]}
[ -d "$work" ] || { echo "bad staging dir: $work" >&2; exit 1; }
count=0
for link in "$work"/*; do
    [ -L "$link" ] || continue
    printf 'LINK=%s|%s\n' "$(basename "$link")" "$(readlink "$link")" >> "${STUB_LOG:?}"
    count=$((count + 1))
done
printf 'COUNT=%s\n' "$count" >> "${STUB_LOG:?}"
mkdir -p "$out/multiqc_data" || exit 1
printf '<html>report</html>\n' > "$out/multiqc_report.html"
printf 'log\n' > "$out/multiqc_data/multiqc.log"
STUB
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-mqc-bwameth.sh" "$TMPDIR_TEST/p2-mqc-bwameth.log"; then
    cat "$TMPDIR_TEST/p2-mqc-bwameth.log" >&2
    fail "multiqc_bwameth shell failed with an idxstats input"
fi
grep -q '^COUNT=3$' "$SB/calls.log" \
    || { cat "$SB/calls.log" >&2; fail "multiqc_bwameth did not stage the idxstats with the other fixtures"; }
grep -q '^LINK=S1.idxstats|' "$SB/calls.log" \
    || fail "multiqc_bwameth did not stage S1.idxstats"
p2_assert_scratch_clean "$SB" "multiqc_bwameth"

echo "==> M-P2-2 mutations: dedup-first selection, missing --reference, missing idxstats gate"
python3 - .phase3-p2-st-bwameth.oxoflow .phase3-p2-mut-samtools-select.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old = 'bam="{input[0]}"\nif [ ! -f "$bam" ]; then bam="{input[1]}"; fi\n'
new = 'bam="{input[1]}"\nif [ ! -f "$bam" ]; then bam="{input[0]}"; fi\n'
targets = {"samtools_flagstat", "samtools_stats", "samtools_idxstats"}
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    m = re.search(r'^name = "([^"]+)"$', part, re.M)
    if not m or m.group(1) not in targets:
        continue
    assert old in part, f"selection block missing in {m.group(1)}"
    parts[i] = part.replace(old, new)
    found += 1
assert found == 3, f"expected 3 generic samtools selection blocks, found {found}"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance samtools_flagstat samtools_flagstat_cohort_S1 \
    .phase3-p2-mut-samtools-select.oxoflow "$TMPDIR_TEST/p2-mut-flagstat-select.sh"
SB="$TMPDIR_TEST/p2-mut-flagstat-select-sb"
mkdir -p "$SB/results/bwameth/alignments" "$SB/results/bwameth/deduplicated" \
    "$SB/results/bwameth/alignments/samtools_stats" "$SB/tmp" "$SB/stubs"
printf 'ALIGN-BAM\n' > "$SB/results/bwameth/alignments/S1.sorted.bam"
printf 'DEDUP-BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
p2_write_samtools_stub "$SB/stubs/samtools"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-mut-flagstat-select.sh" \
    "$TMPDIR_TEST/p2-mut-flagstat-select.log" STUB_TAG=1000; then
    cat "$TMPDIR_TEST/p2-mut-flagstat-select.log" >&2
    fail "M-P2-2 mutation self-test: dedup-first shell failed unexpectedly"
fi
if grep -q '^samtools flagstat --threads 4 results/bwameth/alignments/S1.sorted.bam$' "$SB/calls.log"; then
    fail "M-P2-2 mutation self-test: reverted selection still matched the pre-dedup assertion"
fi
grep -qxF 'samtools flagstat --threads 4 results/bwameth/deduplicated/S1.markdup.sorted.bam' "$SB/calls.log" \
    || fail "M-P2-2 mutation self-test: reverted shell did not choose the deduplicated BAM"
p2_assert_scratch_clean "$SB" "M-P2-2 selection mutation"

python3 - .phase3-p2-st-bwameth.oxoflow .phase3-p2-mut-samtools-ref.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "samtools_stats"$', part, re.M):
        continue
    old = '    --reference "$ref" \\\\\n'
    assert old in part, "samtools_stats reference line not found"
    parts[i] = part.replace(old, "")
    found += 1
assert found == 1, f"samtools_stats found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance samtools_stats samtools_stats_cohort_S1 \
    .phase3-p2-mut-samtools-ref.oxoflow "$TMPDIR_TEST/p2-mut-stats-ref.sh"
SB="$TMPDIR_TEST/p2-mut-stats-ref-sb"
mkdir -p "$SB/results/bwameth/alignments" "$SB/results/bwameth/alignments/samtools_stats" \
    "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
printf 'ALIGN-BAM\n' > "$SB/results/bwameth/alignments/S1.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
p2_write_samtools_stub "$SB/stubs/samtools"
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-mut-stats-ref.sh" "$TMPDIR_TEST/p2-mut-stats-ref.log"; then
    cat "$TMPDIR_TEST/p2-mut-stats-ref.log" >&2
    fail "M-P2-2 mutation self-test: --reference mutation shell failed unexpectedly"
fi
if grep -q '^samtools stats --threads 1 --reference refs/FastaRef/reference.fa ' "$SB/calls.log"; then
    fail "M-P2-2 mutation self-test: removing --reference still matched the stats assertion"
fi
if grep -q -- '--reference' "$SB/calls.log"; then
    fail "M-P2-2 mutation self-test: mutated stats command still carries --reference"
fi
p2_assert_scratch_clean "$SB" "M-P2-2 reference mutation"

python3 - main.oxoflow .phase3-p2-mut-samtools-idxgate.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old = 'when = "config.aligner == \\"bwamem\\" || (config.aligner == \\"bwameth\\" && config.with_umi && !config.skip_deduplication)"'
new = 'when = "config.aligner == \\"bwamem\\" || config.aligner == \\"bwameth\\""'
count = text.count(old)
assert count == 1, f"expected one idxstats when, found {count}"
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
"$OXO" dry-run .phase3-p2-mut-samtools-idxgate.oxoflow --samples first:1 aligner=bwameth \
    > "$TMPDIR_TEST/p2-mut-idxgate.plan" 2>&1
if ! plan_rule_state "$TMPDIR_TEST/p2-mut-idxgate.plan" samtools_idxstats "run:"; then
    fail "M-P2-2 mutation self-test: removing the UMI gate did not enable idxstats on bwameth"
fi

# ---------------------------------------------------------------------------
# M-P2-4: every MethylDackel context/format combination
# ---------------------------------------------------------------------------
echo "==> M-P2-4 plan matrix: bedGraph/methylKit x CpG/all_contexts on bwameth and bwamem3"
p2_md_plan_check() {
    local plan=$1 aligner=$2 active=$3 all_rule=$4
    local rules
    if [ "$aligner" = bwameth ]; then
        rules="methyldackel_extract methyldackel_extract_allcontexts methyldackel_extract_methylkit methyldackel_extract_methylkit_allcontexts"
    else
        rules="methyldackel_extract_bwamem3 methyldackel_extract_allcontexts_bwamem3 methyldackel_extract_methylkit_bwamem3 methyldackel_extract_methylkit_allcontexts_bwamem3"
    fi
    local r
    for r in $rules; do
        if [ "$r" = "$active" ]; then
            assert_runs "$plan" "$r" "M-P2-4 aligner=$aligner should plan $r"
        else
            p2_assert_off "$plan" "$r" "M-P2-4 aligner=$aligner wrongly plans $r"
        fi
    done
    [ "$all_rule" = "" ] || true
    if [ "$aligner" = bwameth ]; then
        assert_runs "$plan" methyldackel_mbias "M-P2-4 aligner=$aligner did not plan mbias"
    else
        assert_runs "$plan" methyldackel_mbias_bwamem3 "M-P2-4 aligner=$aligner did not plan mbias"
    fi
}
for aligner in bwameth bwamem3; do
    suffix=; [ "$aligner" = bwamem3 ] && suffix=_bwamem3
    p2_dryrun "$TMPDIR_TEST/p2-md-plan-$aligner-bedgraph.plan" aligner="$aligner"
    p2_md_plan_check "$TMPDIR_TEST/p2-md-plan-$aligner-bedgraph.plan" "$aligner" \
        "methyldackel_extract${suffix}" ""
    p2_dryrun "$TMPDIR_TEST/p2-md-plan-$aligner-all-bedgraph.plan" aligner="$aligner" all_contexts=true
    p2_md_plan_check "$TMPDIR_TEST/p2-md-plan-$aligner-all-bedgraph.plan" "$aligner" \
        "methyldackel_extract_allcontexts${suffix}" ""
    p2_dryrun "$TMPDIR_TEST/p2-md-plan-$aligner-methylkit.plan" aligner="$aligner" methyl_kit=true
    p2_md_plan_check "$TMPDIR_TEST/p2-md-plan-$aligner-methylkit.plan" "$aligner" \
        "methyldackel_extract_methylkit${suffix}" ""
    p2_dryrun "$TMPDIR_TEST/p2-md-plan-$aligner-all-methylkit.plan" aligner="$aligner" \
        all_contexts=true methyl_kit=true
    p2_md_plan_check "$TMPDIR_TEST/p2-md-plan-$aligner-all-methylkit.plan" "$aligner" \
        "methyldackel_extract_methylkit_allcontexts${suffix}" ""
done
for flag in taps=true illumina_5base=true; do
    p2_dryrun "$TMPDIR_TEST/p2-md-plan-bwamem3-$flag.plan" aligner=bwamem3 "$flag"
    for r in methyldackel_extract_bwamem3 methyldackel_extract_allcontexts_bwamem3 \
             methyldackel_extract_methylkit_bwamem3 \
             methyldackel_extract_methylkit_allcontexts_bwamem3; do
        p2_assert_off "$TMPDIR_TEST/p2-md-plan-bwamem3-$flag.plan" "$r" \
            "M-P2-4 bwamem3 $flag wrongly plans $r"
    done
done

p2_md_write_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'MethylDackel %s\n' "$*" >> "${STUB_LOG:?}"
args=("$@")
[ "${args[0]}" = "extract" ] || { echo "unexpected MethylDackel subcommand ${args[0]}" >&2; exit 1; }
last="${args[${#args[@]}-1]}"
ref="${args[${#args[@]}-2]}"
[ -L "$last" ] || { echo "input is not a staged symlink: $last" >&2; exit 1; }
[ -e "$last" ] || { echo "missing staged BAM target: $last" >&2; exit 1; }
[ -L "${last}.bai" ] || { echo "missing staged BAI symlink" >&2; exit 1; }
[ -f "$ref" ] || { echo "missing reference FASTA: $ref" >&2; exit 1; }
printf 'LINK=%s\n' "$(readlink "$last")" >> "${STUB_LOG:?}"
mk=false; chg=false; chh=false
for a in "${args[@]}"; do
    case "$a" in
        --methylKit) mk=true ;;
        --CHG) chg=true ;;
        --CHH) chh=true ;;
    esac
done
if [ "$chg" != "$chh" ]; then echo "unpaired --CHG/--CHH flags" >&2; exit 1; fi
if [ "${STUB_FAIL:-0}" = 1 ]; then
    echo "injected MethylDackel failure" >&2
    exit 1
fi
base="${last%.bam}"
tag=${STUB_TAG:-1}
skip=${STUB_SKIP:-}
ctxs=(CpG)
if [ "$chg" = true ]; then ctxs=(CpG CHG CHH); fi
for ctx in "${ctxs[@]}"; do
    [ "$ctx" = "$skip" ] && continue
    case "$ctx" in
        CpG) v=$((50 + tag)) ;;
        CHG) v=$((60 + tag)) ;;
        CHH) v=$((70 + tag)) ;;
    esac
    if [ "$mk" = true ]; then
        out="${base}_${ctx}.methylKit"
        if [ "${STUB_EMPTY:-0}" = 1 ]; then
            : > "$out"
        else
            printf 'chrBase\tchr\tbase\tstrand\tcoverage\tfreqC\tfreqT\nchr1.500\tchr1\t500\tF\t20\t%s.0\t10.0\n' "$v" > "$out"
        fi
    else
        out="${base}_${ctx}.bedGraph"
        if [ "${STUB_EMPTY:-0}" = 1 ]; then
            : > "$out"
        else
            printf 'chr1\t500\t501\t%s\t10\t10\n' "$v" > "$out"
        fi
    fi
done
STUB
}

p2_md_execute_case() {
    local name=$1 rule=$2 inst=$3 wf=$4 aligner=$5 expected_extra=$6 contexts=$7
    local shell="$TMPDIR_TEST/p2-md-$name.sh"
    local sb="$TMPDIR_TEST/p2-md-$name-sb"
    expanded_instance "$rule" "$inst" "$wf" "$shell"
    mkdir -p "$sb/results/$aligner/deduplicated" "$sb/results/$aligner/alignments" \
        "$sb/results/methyldackel" "$sb/refs/FastaRef" "$sb/tmp" "$sb/stubs"
    # Normalize the sandbox path (TMPDIR may end with a slash) so absolute
    # paths printed by the shell match the expected argument string.
    sb=$(cd "$sb" && pwd)
    printf 'BAM\n' > "$sb/results/$aligner/deduplicated/S1.markdup.sorted.bam"
    printf 'BAI\n' > "$sb/results/$aligner/deduplicated/S1.markdup.sorted.bam.bai"
    printf '>chr1\nACGT\n' > "$sb/refs/FastaRef/reference.fa"
    printf 'chr1\t4\t7\t8\t9\n' > "$sb/refs/FastaRef/reference.fa.fai"
    p2_md_write_stub "$sb/stubs/MethylDackel"
    local base="$sb/results/methyldackel"
    printf 'other sample\n' > "$base/S9.markdup.sorted_CpG.bedGraph"
    local fmt=bedGraph
    case "$expected_extra" in *--methylKit*) fmt=methylKit ;; esac
    local expected="MethylDackel extract"
    if [ -n "$expected_extra" ]; then expected="$expected $expected_extra"; fi
    expected="$expected $sb/refs/FastaRef/reference.fa S1.markdup.sorted.bam"
    local run_tag ctx ext active f exp
    for run_tag in 1 2; do
        for ctx in CpG CHG CHH; do
            printf 'stale\n' > "$base/S1.markdup.sorted_${ctx}.bedGraph"
            printf 'stale\n' > "$base/S1.markdup.sorted_${ctx}.methylKit"
        done
        : > "$sb/calls.log"
        if ! p2_run_shell "$sb" "$shell" "$TMPDIR_TEST/p2-md-$name-$run_tag.log" STUB_TAG=$run_tag; then
            cat "$TMPDIR_TEST/p2-md-$name-$run_tag.log" >&2
            fail "MethylDackel $name run $run_tag failed"
        fi
        grep -qxF "$expected" "$sb/calls.log" \
            || { cat "$sb/calls.log" >&2; fail "MethylDackel $name run $run_tag did not pass the upstream argument order"; }
        grep -qxF "LINK=$sb/results/$aligner/deduplicated/S1.markdup.sorted.bam" "$sb/calls.log" \
            || fail "MethylDackel $name did not stage the deduplicated BAM"
        for ctx in CpG CHG CHH; do
            active=0
            case " $contexts " in *" $ctx "*) active=1 ;; esac
            for ext in bedGraph methylKit; do
                f="$base/S1.markdup.sorted_${ctx}.${ext}"
                if [ "$active" = 1 ] && [ "$ext" = "$fmt" ]; then
                    [ -s "$f" ] || fail "MethylDackel $name run $run_tag did not publish $ctx $fmt"
                    case "$ctx" in
                        CpG) exp=$((50 + run_tag)) ;;
                        CHG) exp=$((60 + run_tag)) ;;
                        CHH) exp=$((70 + run_tag)) ;;
                    esac
                    if [ "$fmt" = methylKit ]; then
                        awk -F '\t' -v v="${exp}.0" '
                            NR == 1 && $1 == "chrBase" && $2 == "chr" && $3 == "base" && $4 == "strand" && $5 == "coverage" && $6 == "freqC" && $7 == "freqT" { hdr = 1 }
                            $1 == "chr1.500" && $2 == "chr1" && $3 == 500 && $4 == "F" && $5 == 20 && $6 == v && $7 == "10.0" { row = 1 }
                            END { exit (hdr && row) ? 0 : 1 }
                        ' "$f" || fail "MethylDackel $name $ctx methylKit numeric/header content wrong"
                    else
                        awk -F '\t' -v v="$exp" '$1 == "chr1" && $2 == 500 && $3 == 501 && $4 == v && $5 == 10 && $6 == 10 { ok = 1 } END { exit ok ? 0 : 1 }' \
                            "$f" || fail "MethylDackel $name $ctx bedGraph numeric content wrong"
                    fi
                else
                    [ ! -e "$f" ] || fail "MethylDackel $name kept stale/inactive $ctx $ext"
                fi
            done
        done
        [ -f "$base/S9.markdup.sorted_CpG.bedGraph" ] \
            || fail "MethylDackel $name deleted another sample's stale file"
        [ ! -e "$sb/S1.markdup.sorted.bam" ] && [ ! -e "$sb/S1.markdup.sorted.bam.bai" ] \
            || fail "MethylDackel $name left staging symlinks in the shared cwd"
        p2_assert_scratch_clean "$sb" "MethylDackel $name run $run_tag"
    done
}

echo "==> M-P2-4 executed shell matrix: four output modes on bwameth and bwamem3"
make_variant .phase3-p2-md-bwameth-bed.oxoflow aligner=bwameth \
    merge_context=true ignore_flags=true min_depth=4
make_variant .phase3-p2-md-bwameth-all.oxoflow aligner=bwameth all_contexts=true \
    merge_context=true ignore_flags=true min_depth=4
make_variant .phase3-p2-md-bwameth-mk.oxoflow aligner=bwameth methyl_kit=true \
    ignore_flags=true min_depth=4
make_variant .phase3-p2-md-bwameth-mk-all.oxoflow aligner=bwameth all_contexts=true \
    methyl_kit=true ignore_flags=true min_depth=4
make_variant .phase3-p2-md-bwamem3-bed.oxoflow aligner=bwamem3
make_variant .phase3-p2-md-bwamem3-all.oxoflow aligner=bwamem3 all_contexts=true
make_variant .phase3-p2-md-bwamem3-mk.oxoflow aligner=bwamem3 methyl_kit=true
make_variant .phase3-p2-md-bwamem3-mk-all.oxoflow aligner=bwamem3 all_contexts=true \
    methyl_kit=true ignore_flags=true min_depth=4

p2_md_execute_case bwa-bedgraph methyldackel_extract methyldackel_extract_cohort_S1 \
    .phase3-p2-md-bwameth-bed.oxoflow bwameth \
    "--mergeContext --ignoreFlags --minDepth 4" "CpG"
p2_md_execute_case bwa-all-bedgraph methyldackel_extract_allcontexts methyldackel_extract_allcontexts_cohort_S1 \
    .phase3-p2-md-bwameth-all.oxoflow bwameth \
    "--CHG --CHH --mergeContext --ignoreFlags --minDepth 4" "CpG CHG CHH"
p2_md_execute_case bwa-methylkit methyldackel_extract_methylkit methyldackel_extract_methylkit_cohort_S1 \
    .phase3-p2-md-bwameth-mk.oxoflow bwameth \
    "--ignoreFlags --methylKit --minDepth 4" "CpG"
p2_md_execute_case bwa-all-methylkit methyldackel_extract_methylkit_allcontexts methyldackel_extract_methylkit_allcontexts_cohort_S1 \
    .phase3-p2-md-bwameth-mk-all.oxoflow bwameth \
    "--CHG --CHH --ignoreFlags --methylKit --minDepth 4" "CpG CHG CHH"
p2_md_execute_case b3-bedgraph methyldackel_extract_bwamem3 methyldackel_extract_bwamem3_cohort_S1 \
    .phase3-p2-md-bwamem3-bed.oxoflow bwamem3 "" "CpG"
p2_md_execute_case b3-all-bedgraph methyldackel_extract_allcontexts_bwamem3 methyldackel_extract_allcontexts_bwamem3_cohort_S1 \
    .phase3-p2-md-bwamem3-all.oxoflow bwamem3 "--CHG --CHH" "CpG CHG CHH"
p2_md_execute_case b3-methylkit methyldackel_extract_methylkit_bwamem3 methyldackel_extract_methylkit_bwamem3_cohort_S1 \
    .phase3-p2-md-bwamem3-mk.oxoflow bwamem3 "--methylKit" "CpG"
p2_md_execute_case b3-all-methylkit methyldackel_extract_methylkit_allcontexts_bwamem3 methyldackel_extract_methylkit_allcontexts_bwamem3_cohort_S1 \
    .phase3-p2-md-bwamem3-mk-all.oxoflow bwamem3 \
    "--CHG --CHH --ignoreFlags --methylKit --minDepth 4" "CpG CHG CHH"

echo "==> M-P2-4 executed: bwamem3 sorted-alignment fallback and missing-context fail-closed"
MD_SB="$TMPDIR_TEST/p2-md-b3-all-methylkit-sb"
MD_SHELL="$TMPDIR_TEST/p2-md-b3-all-methylkit.sh"
rm -f "$MD_SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam" \
    "$MD_SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
printf 'ALIGN-BAM\n' > "$MD_SB/results/bwamem3/alignments/S1.sorted.bam"
printf 'ALIGN-BAI\n' > "$MD_SB/results/bwamem3/alignments/S1.sorted.bam.bai"
: > "$MD_SB/calls.log"
if ! p2_run_shell "$MD_SB" "$MD_SHELL" "$TMPDIR_TEST/p2-md-b3-all-methylkit-fallback.log" STUB_TAG=3; then
    cat "$TMPDIR_TEST/p2-md-b3-all-methylkit-fallback.log" >&2
    fail "MethylDackel bwamem3 sorted-alignment fallback failed"
fi
grep -qxF "LINK=$MD_SB/results/bwamem3/alignments/S1.sorted.bam" "$MD_SB/calls.log" \
    || fail "MethylDackel bwamem3 did not stage the sorted alignment BAM on fallback"
awk -F '\t' '$1 == "chr1.500" && $6 == "53.0" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$MD_SB/results/methyldackel/S1.markdup.sorted_CpG.methylKit" \
    || fail "MethylDackel bwamem3 fallback did not publish refreshed numeric CpG data"
awk -F '\t' '$1 == "chr1.500" && $6 == "73.0" { ok = 1 } END { exit ok ? 0 : 1 }' \
    "$MD_SB/results/methyldackel/S1.markdup.sorted_CHH.methylKit" \
    || fail "MethylDackel bwamem3 fallback did not publish refreshed numeric CHH data"
rm -f "$MD_SB/results/bwamem3/alignments/S1.sorted.bam"
if p2_run_shell "$MD_SB" "$MD_SHELL" "$TMPDIR_TEST/p2-md-b3-missing-bam.log"; then
    fail "MethylDackel bwamem3 accepted a missing BAM"
fi
grep -q 'methyldackel_extract_methylkit_allcontexts_bwamem3 failed for sample S1: no input BAM' \
    "$TMPDIR_TEST/p2-md-b3-missing-bam.log" \
    || fail "MethylDackel bwamem3 missing-BAM error lacks detail"
[ ! -e "$MD_SB/results/methyldackel/S1.markdup.sorted_CpG.methylKit" ] \
    || fail "MethylDackel bwamem3 published output for a missing BAM"

echo "==> M-P2-4 executed: missing inputs, missing/empty outputs, failure injection (bwameth)"
SB="$TMPDIR_TEST/p2-md-fail-sb"
SHELL="$TMPDIR_TEST/p2-md-bwa-all-methylkit.sh"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/bwameth/alignments" \
    "$SB/results/methyldackel" "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
p2_md_write_stub "$SB/stubs/MethylDackel"
rm -f "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
if p2_run_shell "$SB" "$SHELL" "$TMPDIR_TEST/p2-md-missing-bam.log"; then
    fail "MethylDackel accepted a missing BAM"
fi
grep -q 'methyldackel_extract_methylkit_allcontexts failed for sample S1: no input BAM' \
    "$TMPDIR_TEST/p2-md-missing-bam.log" || fail "MethylDackel missing-BAM error lacks detail"
printf 'BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
rm -f "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
if p2_run_shell "$SB" "$SHELL" "$TMPDIR_TEST/p2-md-missing-bai.log"; then
    fail "MethylDackel accepted a missing BAI"
fi
grep -q 'methyldackel_extract_methylkit_allcontexts failed for sample S1: no input BAI' \
    "$TMPDIR_TEST/p2-md-missing-bai.log" || fail "MethylDackel missing-BAI error lacks detail"
printf 'BAI\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
rm -f "$SB/refs/FastaRef/reference.fa"
if p2_run_shell "$SB" "$SHELL" "$TMPDIR_TEST/p2-md-missing-ref.log"; then
    fail "MethylDackel accepted a missing reference FASTA"
fi
grep -q 'methyldackel_extract_methylkit_allcontexts failed for sample S1: no reference FASTA' \
    "$TMPDIR_TEST/p2-md-missing-ref.log" || fail "MethylDackel missing-reference error lacks detail"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
for ctx in CpG CHG CHH; do
    printf 'stale\n' > "$SB/results/methyldackel/S1.markdup.sorted_${ctx}.methylKit"
done
if p2_run_shell "$SB" "$SHELL" "$TMPDIR_TEST/p2-md-fail.log" STUB_FAIL=1; then
    fail "MethylDackel masked a failing extract"
fi
grep -q 'injected MethylDackel failure' "$TMPDIR_TEST/p2-md-fail.log" \
    || fail "MethylDackel failure log lost the injected failure"
for ctx in CpG CHG CHH; do
    [ ! -e "$SB/results/methyldackel/S1.markdup.sorted_${ctx}.methylKit" ] \
        || fail "MethylDackel kept/published $ctx methylKit after failure"
done
p2_assert_scratch_clean "$SB" "MethylDackel failure"
for ctx in CpG CHG CHH; do
    printf 'stale\n' > "$SB/results/methyldackel/S1.markdup.sorted_${ctx}.methylKit"
done
if p2_run_shell "$SB" "$SHELL" "$TMPDIR_TEST/p2-md-empty.log" STUB_EMPTY=1; then
    fail "MethylDackel accepted empty outputs"
fi
grep -q 'MethylDackel wrote no CpG methylKit table for sample S1' "$TMPDIR_TEST/p2-md-empty.log" \
    || fail "MethylDackel empty-output error lacks detail"
[ ! -e "$SB/results/methyldackel/S1.markdup.sorted_CpG.methylKit" ] \
    || fail "MethylDackel published an empty CpG methylKit table"
p2_assert_scratch_clean "$SB" "MethylDackel empty"
if p2_run_shell "$SB" "$SHELL" "$TMPDIR_TEST/p2-md-skip-chg.log" STUB_SKIP=CHG; then
    fail "MethylDackel accepted a missing CHG output under all_contexts"
fi
grep -q 'MethylDackel wrote no CHG methylKit table for sample S1' "$TMPDIR_TEST/p2-md-skip-chg.log" \
    || fail "MethylDackel missing-CHG error lacks detail"
[ ! -e "$SB/results/methyldackel/S1.markdup.sorted_CHH.methylKit" ] \
    || fail "MethylDackel published CHH after CHG validation failed"
SHELL_ALL="$TMPDIR_TEST/p2-md-bwa-all-bedgraph.sh"
if p2_run_shell "$SB" "$SHELL_ALL" "$TMPDIR_TEST/p2-md-skip-chg-bed.log" STUB_SKIP=CHG; then
    fail "MethylDackel accepted a missing CHG bedGraph under all_contexts"
fi
grep -q 'MethylDackel wrote no CHG bedGraph for sample S1' "$TMPDIR_TEST/p2-md-skip-chg-bed.log" \
    || fail "MethylDackel missing-CHG bedGraph error lacks detail"
[ ! -e "$SB/results/methyldackel/S1.markdup.sorted_CHH.bedGraph" ] \
    || fail "MethylDackel published CHH bedGraph after CHG validation failed"
p2_assert_scratch_clean "$SB" "MethylDackel missing CHG"

echo "==> M-P2-4 mutations: methyl_kit gate reversion and dropped --CHG --CHH args"
python3 - main.oxoflow .phase3-p2-mut-md-gate.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old = 'when = "config.aligner == \\"bwameth\\" && !(config.taps || config.illumina_5base) && !config.all_contexts && !config.methyl_kit"'
new = 'when = "config.aligner == \\"bwameth\\" && !(config.taps || config.illumina_5base) && !config.all_contexts"'
count = text.count(old)
assert count == 1, f"expected one bedGraph when, found {count}"
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
"$OXO" dry-run .phase3-p2-mut-md-gate.oxoflow --samples first:1 aligner=bwameth methyl_kit=true \
    > "$TMPDIR_TEST/p2-mut-md-gate.plan" 2>&1
if ! plan_rule_state "$TMPDIR_TEST/p2-mut-md-gate.plan" methyldackel_extract "run:"; then
    fail "M-P2-4 mutation self-test: removing !methyl_kit did not enable the bedGraph rule"
fi

python3 - .phase3-p2-md-bwameth-mk-all.oxoflow .phase3-p2-mut-md-args.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "methyldackel_extract_methylkit_allcontexts"$', part, re.M):
        continue
    old = 'args+=(--CHG --CHH)\n'
    assert old in part, "methylkit_allcontexts --CHG --CHH line not found"
    parts[i] = part.replace(old, "", 1)
    found += 1
assert found == 1, f"methylkit_allcontexts found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance methyldackel_extract_methylkit_allcontexts \
    methyldackel_extract_methylkit_allcontexts_cohort_S1 \
    .phase3-p2-mut-md-args.oxoflow "$TMPDIR_TEST/p2-mut-md-args.sh"
SB="$TMPDIR_TEST/p2-mut-md-args-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/bwameth/alignments" \
    "$SB/results/methyldackel" "$SB/refs/FastaRef" "$SB/tmp" "$SB/stubs"
printf 'BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
p2_md_write_stub "$SB/stubs/MethylDackel"
if p2_run_shell "$SB" "$TMPDIR_TEST/p2-mut-md-args.sh" "$TMPDIR_TEST/p2-mut-md-args.log"; then
    fail "M-P2-4 mutation self-test: dropping --CHG --CHH still passed"
fi
if grep -q -- '--CHG --CHH' "$SB/calls.log"; then
    fail "M-P2-4 mutation self-test: mutated command still passed --CHG --CHH"
fi
grep -q 'MethylDackel wrote no CHG methylKit table for sample S1' "$TMPDIR_TEST/p2-mut-md-args.log" \
    || fail "M-P2-4 mutation self-test: expected missing-CHG failure did not occur"
p2_assert_scratch_clean "$SB" "M-P2-4 arguments mutation"

# ---------------------------------------------------------------------------
# M-P2-6: control Bismark extractor shared options
# ---------------------------------------------------------------------------
echo "==> M-P2-6 control extractor: stubs and exact-argument checker"
P2_CTRL_STUBS="$TMPDIR_TEST/p2-control-stubs"
make_stub "$P2_CTRL_STUBS/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "${STUB_LOG:?}"
prefix=""; pe=0
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    case "${args[$i]}" in
        --prefix) prefix=${args[$((i + 1))]} ;;
        -2) pe=1 ;;
    esac
done
[ -n "$prefix" ] || { echo "bismark stub: missing --prefix" >&2; exit 1; }
if [ "${BISMARK_FAIL:-0}" = 1 ]; then echo "injected bismark failure" >&2; exit 1; fi
if [ "${BISMARK_OMIT_REPORT:-0}" != 1 ]; then
    if [ "$pe" = 1 ]; then
        printf 'Sequence pairs analysed in total:\t1000\nNumber of paired-end alignments with a unique best hit:\t900\n' \
            > "${prefix}_bismark_bt2_PE_report.txt"
    else
        printf 'Sequences analysed in total:\t1000\nNumber of alignments with a unique best hit from the different alignments:\t900\n' \
            > "${prefix}_bismark_bt2_SE_report.txt"
    fi
fi
if [ "${BISMARK_OMIT_BAM:-0}" != 1 ]; then
    printf 'BAM\n' > "${prefix}_bismark_bt2.bam"
fi
STUB
make_stub "$P2_CTRL_STUBS/bismark_methylation_extractor" <<'STUB'
#!/usr/bin/env bash
printf 'extractor %s\n' "$*" >> "${STUB_LOG:?}"
bam=$1
[ -f "$bam" ] || { echo "missing BAM argument: $bam" >&2; exit 1; }
prefix=${bam%%_bismark_bt2.bam}
if [ "$prefix" = "$bam" ]; then prefix=${bam%.bam}; fi
if [ "${EXTRACTOR_FAIL:-0}" = 1 ]; then
    printf 'partial\n' > "${prefix}.bismark.cov.gz"
    echo "injected extractor failure" >&2
    exit 1
fi
if [ "${EXTRACTOR_OMIT:-}" != "cov" ]; then
    if [ "${EXTRACTOR_EMPTY:-0}" = 1 ]; then
        : > "${prefix}.bismark.cov.gz"
    else
        printf 'chr1\t500\t501\t50\t%s\t1\n' "${STUB_TAG:-1}" | gzip -c > "${prefix}.bismark.cov.gz"
    fi
fi
if [ "${EXTRACTOR_OMIT:-}" != "splitting" ]; then
    printf 'Total methylated C\x27s in CpG context:\t%s0\n' "${STUB_TAG:-1}" \
        > "${prefix}_bismark_bt2_pe_splitting_report.txt"
fi
STUB
make_stub "$P2_CTRL_STUBS/coverage2cytosine" <<'STUB'
#!/usr/bin/env bash
printf 'cov2cyt %s\n' "$*" >> "${STUB_LOG:?}"
cov=$1
[ -s "$cov" ] || { echo "missing coverage input: $cov" >&2; exit 1; }
[ -e tmp/reference.fa ] || { echo "missing tmp/reference.fa" >&2; exit 1; }
prefix=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    if [ "${args[$i]}" = "--output" ]; then prefix=${args[$((i + 1))]}; fi
done
[ -n "$prefix" ] || { echo "missing --output" >&2; exit 1; }
if [ "${COV2CYT_FAIL:-0}" = 1 ]; then
    printf 'partial\n' | gzip -c > "${prefix}.CX_report.txt.gz"
    echo "injected coverage2cytosine failure" >&2
    exit 1
fi
if [ "${COV2CYT_OMIT:-}" != "CX" ]; then
    printf 'chr1\t500\t501\t+\t%s\t10\tCGA\n' "${STUB_TAG:-1}" | gzip -c > "${prefix}.CX_report.txt.gz"
fi
if [ "${COV2CYT_OMIT:-}" != "summary" ]; then
    printf 'CpG\t100\t%s0\t10\n' "${STUB_TAG:-1}" > "${prefix}.cytosine_context_summary.txt"
fi
STUB

p2_control_prep_sb() {
    local sb=$1 sample=$2 se=$3
    mkdir -p "$sb/refs/ControlBismarkIndex" "$sb/results/trimgalore" \
        "$sb/results/controls/alignments" "$sb/results/controls/methylation_calls" \
        "$sb/stubs" "$sb/tmp"
    printf '>chr1\nACGT\n' > "$sb/refs/ControlBismarkIndex/control.fa"
    if [ "$se" = yes ]; then
        printf '@R1\nACGT\n' | gzip -c > "$sb/results/trimgalore/${sample}_trimmed.fq.gz"
    else
        printf '@R1\nACGT\n' | gzip -c > "$sb/results/trimgalore/${sample}_1_val_1.fq.gz"
        printf '@R2\nTGCA\n' | gzip -c > "$sb/results/trimgalore/${sample}_2_val_2.fq.gz"
    fi
    cp "$P2_CTRL_STUBS/bismark" "$P2_CTRL_STUBS/bismark_methylation_extractor" \
        "$P2_CTRL_STUBS/coverage2cytosine" "$sb/stubs/"
    chmod +x "$sb/stubs/bismark" "$sb/stubs/bismark_methylation_extractor" \
        "$sb/stubs/coverage2cytosine"
}

p2_control_precreate_stale() {
    local sb=$1 sample=$2
    mkdir -p "$sb/results/controls/alignments" "$sb/results/controls/methylation_calls"
    printf 'stale\n' > "$sb/results/controls/alignments/${sample}.controls_align_report.txt"
    printf 'stale\n' > "$sb/results/controls/methylation_calls/${sample}.controls.CX_report.txt.gz"
    printf 'stale\n' > "$sb/results/controls/methylation_calls/${sample}.controls.cytosine_context_summary.txt"
    printf 'stale\n' > "$sb/results/controls/methylation_calls/${sample}.controls_splitting_report.txt"
}

p2_control_check_extractor() {
    local calls=$1 sample=$2 case_name=$3
    python3 - "$calls" "$sample" "$case_name" <<'PY'
import sys
calls_path, sample, case = sys.argv[1:]
lines = [line for line in open(calls_path, encoding="utf-8").read().splitlines()
         if line.startswith("extractor ")]
if len(lines) != 1:
    sys.exit(f"{case}: expected one extractor call, got {lines!r}")
args = lines[0].split()[1:]
bam = f"{sample}.controls_bismark_bt2.bam"
fixed = [bam, "--bedGraph", "--counts", "--gzip", "--report"]
sec_r2 = "--ignore_3prime_r2"
tails = {
    "pe-default": ["-p", "--no_overlap", "--ignore_r2", "2", sec_r2, "2", "--CX"],
    "pe-all-opts": ["-p", "--comprehensive", "--cutoff", "5", "--ignore", "3",
                    "--ignore_3prime", "4", "--include_overlap", "--ignore_r2", "7",
                    sec_r2, "8", "--CX"],
    "pe-zero-overrides": ["-p", "--no_overlap", "--CX"],
    "pe-clip-both": ["-p", "--no_overlap", "--CX"],
    "pe-clip-one": ["-p", "--no_overlap", sec_r2, "2", "--CX"],
    "pe-preset": ["-p", "--no_overlap", "--CX"],
    "pe-preset-skipped": ["-p", "--no_overlap", "--ignore_r2", "2", sec_r2, "2", "--CX"],
    "pe-rrbs": ["-p", "--no_overlap", "--CX"],
    "pe-skip-trim": ["-p", "--no_overlap", "--ignore_r2", "2", sec_r2, "2", "--CX"],
    "se-default": ["-s", "--CX"],
    "se-all-opts": ["-s", "--comprehensive", "--cutoff", "5", "--ignore", "3",
                    "--ignore_3prime", "4", "--CX"],
}
if case not in tails:
    sys.exit(f"unknown control extractor case {case}")
expected = fixed + tails[case]
if args != expected:
    sys.exit(f"{case}: extractor args mismatch\n expected={expected}\n actual  ={args}")
PY
}

p2_control_check_outputs() {
    local sb=$1 sample=$2 tag=$3 context=$4
    local outd="$sb/results/controls"
    local report="$outd/alignments/${sample}.controls_align_report.txt"
    local cx="$outd/methylation_calls/${sample}.controls.CX_report.txt.gz"
    local summary="$outd/methylation_calls/${sample}.controls.cytosine_context_summary.txt"
    local splitting="$outd/methylation_calls/${sample}.controls_splitting_report.txt"
    [ -s "$report" ] || fail "$context did not publish the control alignment report"
    grep -q '1000' "$report" || fail "$context control alignment report lacks numeric totals"
    [ -s "$cx" ] && gzip -t "$cx" 2>/dev/null || fail "$context did not publish a valid gzip CX report"
    gzip -dc "$cx" | awk -F '\t' -v t="$tag" '
        $1 == "chr1" && $2 == 500 && $3 == 501 && $4 == "+" && $5 == t && $6 == 10 && $7 == "CGA" { ok = 1 }
        END { exit ok ? 0 : 1 }
    ' || fail "$context CX report lacks the expected numeric context row"
    awk -F '\t' -v t="${tag}0" '$1 == "CpG" && $2 == 100 && $3 == t && $4 == 10 { ok = 1 } END { exit ok ? 0 : 1 }' \
        "$summary" || fail "$context cytosine context summary lacks numeric totals"
    awk -F '\t' -v t="${tag}0" '$2 == t { ok = 1 } END { exit ok ? 0 : 1 }' \
        "$splitting" || fail "$context splitting report lacks numeric totals"
    local file
    for file in "$report" "$cx" "$summary" "$splitting"; do
        if grep -q stale "$file" 2>/dev/null; then
            fail "$context kept stale content in $file"
        fi
    done
}

p2_control_execute_case() {
    local case_name=$1 wf=$2 sample=$3 se=$4
    local shell="$TMPDIR_TEST/p2-control-$case_name.sh"
    local sb="$TMPDIR_TEST/p2-control-$case_name-sb"
    expanded_instance control_bismark_calls "control_bismark_calls_cohort_${sample}" "$wf" "$shell"
    p2_control_prep_sb "$sb" "$sample" "$se"
    local run_tag
    for run_tag in 1 2; do
        p2_control_precreate_stale "$sb" "$sample"
        : > "$sb/calls.log"
        if ! p2_run_shell "$sb" "$shell" "$TMPDIR_TEST/p2-control-$case_name-$run_tag.log" \
            STUB_TAG=$run_tag; then
            cat "$TMPDIR_TEST/p2-control-$case_name-$run_tag.log" >&2
            fail "control $case_name run $run_tag failed"
        fi
        if ! p2_control_check_extractor "$sb/calls.log" "$sample" "$case_name"; then
            fail "control $case_name run $run_tag passed the wrong extractor arguments"
        fi
        grep -qxF "cov2cyt ${sample}.controls.bismark.cov.gz --genome tmp --output ${sample}.controls --gzip --CX" \
            "$sb/calls.log" \
            || { cat "$sb/calls.log" >&2; fail "control $case_name did not run coverage2cytosine with the expected args"; }
        p2_control_check_outputs "$sb" "$sample" "$run_tag" "control $case_name run $run_tag"
        p2_assert_scratch_clean "$sb" "control $case_name run $run_tag"
        [ ! -e "$sb/${sample}.controls_bismark_bt2.bam" ] \
            && [ ! -e "$sb/${sample}.controls.bismark.cov.gz" ] \
            || fail "control $case_name leaked files into the shared cwd"
    done
}

echo "==> M-P2-6 executed matrix: PE and SE control extractor options on/off"
make_variant .phase3-p2-control-pe-default.oxoflow control_fasta=test/fixtures/refs/controls.fa
make_variant .phase3-p2-control-pe-all.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    comprehensive=true meth_cutoff=5 ignore_r1=3 ignore_3prime_r1=4 \
    no_overlap=false ignore_r2=7 ignore_3prime_r2=8
make_variant .phase3-p2-control-pe-zero.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    ignore_r1=0 ignore_3prime_r1=0 ignore_r2=0 ignore_3prime_r2=0
make_variant .phase3-p2-control-pe-clip-both.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    clip_r2=5 three_prime_clip_r2=6
make_variant .phase3-p2-control-pe-clip-one.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    clip_r2=5
make_variant .phase3-p2-control-pe-preset.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    accel=true
make_variant .phase3-p2-control-pe-preset-skipped.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    accel=true skip_trimming_presets=true
make_variant .phase3-p2-control-pe-rrbs.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    rrbs=true
make_variant .phase3-p2-control-pe-skip-trim.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    clip_r2=5 skip_trimming=true
make_se_variant .phase3-p2-control-se-default.oxoflow control_fasta=test/fixtures/refs/controls.fa
make_se_variant .phase3-p2-control-se-all.oxoflow control_fasta=test/fixtures/refs/controls.fa \
    comprehensive=true meth_cutoff=5 ignore_r1=3 ignore_3prime_r1=4 \
    no_overlap=false ignore_r2=7 ignore_3prime_r2=8

p2_control_execute_case pe-default .phase3-p2-control-pe-default.oxoflow S1 no
p2_control_execute_case pe-all-opts .phase3-p2-control-pe-all.oxoflow S1 no
p2_control_execute_case pe-zero-overrides .phase3-p2-control-pe-zero.oxoflow S1 no
p2_control_execute_case pe-clip-both .phase3-p2-control-pe-clip-both.oxoflow S1 no
p2_control_execute_case pe-clip-one .phase3-p2-control-pe-clip-one.oxoflow S1 no
p2_control_execute_case pe-preset .phase3-p2-control-pe-preset.oxoflow S1 no
p2_control_execute_case pe-preset-skipped .phase3-p2-control-pe-preset-skipped.oxoflow S1 no
p2_control_execute_case pe-rrbs .phase3-p2-control-pe-rrbs.oxoflow S1 no
p2_control_execute_case pe-skip-trim .phase3-p2-control-pe-skip-trim.oxoflow S1 no
p2_control_execute_case se-default .phase3-p2-control-se-default.oxoflow S3 yes
p2_control_execute_case se-all-opts .phase3-p2-control-se-all.oxoflow S3 yes

echo "==> M-P2-6 executed: control extractor failures and missing outputs/inputs"
SHELL="$TMPDIR_TEST/p2-control-pe-all-opts.sh"
SB="$TMPDIR_TEST/p2-control-fail-sb"
p2_control_prep_sb "$SB" S1 no
p2_control_expect_fail() {
    local name=$1 expected=$2
    shift 2
    p2_control_precreate_stale "$SB" S1
    if p2_run_shell "$SB" "$SHELL" "$TMPDIR_TEST/p2-control-fail-$name.log" "$@"; then
        fail "control accepted failure/missing case: $name"
    fi
    grep -q "$expected" "$TMPDIR_TEST/p2-control-fail-$name.log" \
        || { cat "$TMPDIR_TEST/p2-control-fail-$name.log" >&2; fail "control $name error lacks detail: $expected"; }
    local file
    for file in \
        "$SB/results/controls/alignments/S1.controls_align_report.txt" \
        "$SB/results/controls/methylation_calls/S1.controls.CX_report.txt.gz" \
        "$SB/results/controls/methylation_calls/S1.controls.cytosine_context_summary.txt" \
        "$SB/results/controls/methylation_calls/S1.controls_splitting_report.txt"; do
        [ ! -e "$file" ] || fail "control $name kept/published $file after failure"
    done
    p2_assert_scratch_clean "$SB" "control $name"
}
p2_control_expect_fail bismark-no-report 'wrote no Bismark report' BISMARK_OMIT_REPORT=1
p2_control_expect_fail bismark-no-bam 'wrote no BAM' BISMARK_OMIT_BAM=1
p2_control_expect_fail bismark-fail 'injected bismark failure' BISMARK_FAIL=1
p2_control_expect_fail extractor-no-cov 'wrote no coverage file' EXTRACTOR_OMIT=cov
p2_control_expect_fail extractor-empty-cov 'wrote no coverage file' EXTRACTOR_EMPTY=1
p2_control_expect_fail extractor-no-splitting 'wrote no splitting report' EXTRACTOR_OMIT=splitting
p2_control_expect_fail extractor-fail 'the control methylation extractor failed for sample S1' EXTRACTOR_FAIL=1
p2_control_expect_fail cov2cyt-no-cx 'wrote no CX report' COV2CYT_OMIT=CX
p2_control_expect_fail cov2cyt-no-summary 'wrote no cytosine context summary' COV2CYT_OMIT=summary
p2_control_expect_fail cov2cyt-fail 'coverage2cytosine failed for control sample S1' COV2CYT_FAIL=1
rm -f "$SB/results/trimgalore/S1_1_val_1.fq.gz" "$SB/results/trimgalore/S1_2_val_2.fq.gz"
p2_control_expect_fail reads-missing 'the control alignment has no input reads'
# Paired-end detection sees the trimmed R2, but only the raw R1 fallback
# exists (raw R2 is missing), so the paired-end R2 guard must fail closed.
printf '@R1\nACGT\n' | gzip -c > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
printf '@R2\nTGCA\n' | gzip -c > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
rm -f "$SB/results/trimgalore/S1_1_val_1.fq.gz"
mkdir -p "$SB/test/fixtures/raw"
printf '@R1\nACGT\n' | gzip -c > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
p2_control_expect_fail r2-missing 'the control alignment has no input R2 reads'

echo "==> M-P2-6 mutations: dropped --include_overlap and dropped --report"
python3 - .phase3-p2-control-pe-all.oxoflow .phase3-p2-mut-control-overlap.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "control_bismark_calls"$', part, re.M):
        continue
    old = '        ext_args+=(--include_overlap)\n'
    assert old in part, "control --include_overlap line not found"
    parts[i] = part.replace(old, '        :\n', 1)
    found += 1
assert found == 1, f"control_bismark_calls found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance control_bismark_calls control_bismark_calls_cohort_S1 \
    .phase3-p2-mut-control-overlap.oxoflow "$TMPDIR_TEST/p2-mut-control-overlap.sh"
SB="$TMPDIR_TEST/p2-mut-control-overlap-sb"
p2_control_prep_sb "$SB" S1 no
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-mut-control-overlap.sh" \
    "$TMPDIR_TEST/p2-mut-control-overlap.log" STUB_TAG=1; then
    cat "$TMPDIR_TEST/p2-mut-control-overlap.log" >&2
    fail "M-P2-6 mutation self-test: --include_overlap mutation shell failed unexpectedly"
fi
if p2_control_check_extractor "$SB/calls.log" S1 pe-all-opts; then
    fail "M-P2-6 mutation self-test: dropping --include_overlap still matched the extractor assertion"
fi
if grep -q -- '--include_overlap' "$SB/calls.log"; then
    fail "M-P2-6 mutation self-test: mutated extractor still passed --include_overlap"
fi
p2_assert_scratch_clean "$SB" "M-P2-6 overlap mutation"

python3 - .phase3-p2-control-pe-all.oxoflow .phase3-p2-mut-control-report.oxoflow <<'PY'
import re
import sys
src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "control_bismark_calls"$', part, re.M):
        continue
    old = 'bismark_methylation_extractor "$bam_name" --bedGraph --counts --gzip --report "$seq_flag"'
    new = 'bismark_methylation_extractor "$bam_name" --bedGraph --counts --gzip "$seq_flag"'
    assert old in part, "control extractor fixed-args line not found"
    parts[i] = part.replace(old, new, 1)
    found += 1
assert found == 1, f"control_bismark_calls found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
expanded_instance control_bismark_calls control_bismark_calls_cohort_S1 \
    .phase3-p2-mut-control-report.oxoflow "$TMPDIR_TEST/p2-mut-control-report.sh"
SB="$TMPDIR_TEST/p2-mut-control-report-sb"
p2_control_prep_sb "$SB" S1 no
if ! p2_run_shell "$SB" "$TMPDIR_TEST/p2-mut-control-report.sh" \
    "$TMPDIR_TEST/p2-mut-control-report.log" STUB_TAG=1; then
    cat "$TMPDIR_TEST/p2-mut-control-report.log" >&2
    fail "M-P2-6 mutation self-test: --report mutation shell failed unexpectedly"
fi
if p2_control_check_extractor "$SB/calls.log" S1 pe-all-opts; then
    fail "M-P2-6 mutation self-test: dropping --report still matched the extractor assertion"
fi
if grep -q -- ' --report ' "$SB/calls.log"; then
    fail "M-P2-6 mutation self-test: mutated extractor still passed --report"
fi
p2_assert_scratch_clean "$SB" "M-P2-6 report mutation"

echo "==> P2 static guards: new rules, metadata scope, README fidelity entries"
python3 - <<'PY' || fail "P2 static guards failed"
import json
import re
import sys

text = open("main.oxoflow", encoding="utf-8").read()
blocks = {}
for match in re.finditer(r"\[\[rules\]\](.*?)(?=\n\[\[rules\]\]|\Z)", text, re.S):
    block = match.group(1)
    name = re.search(r'name = "([^"]+)"', block)
    if name:
        blocks[name.group(1)] = block

def need_rule(name, needles):
    assert name in blocks, f"missing rule {name}"
    for needle in needles:
        assert needle in blocks[name], f"{name} missing {needle!r}"

need_rule("methyldackel_extract_methylkit_allcontexts", [
    "config.methyl_kit && config.all_contexts",
    "markdup.sorted_CpG.methylKit",
    "markdup.sorted_CHG.methylKit",
    "markdup.sorted_CHH.methylKit",
    "args+=(--CHG --CHH)",
    "args+=(--methylKit)",
    'for ctx in CpG CHG CHH; do',
    'bedGraph" "${OXO_CFG_OUT_DIR}/methyldackel/{sample}.markdup.sorted_${ctx}.methylKit"',
])
need_rule("methyldackel_extract_methylkit_allcontexts_bwamem3", [
    "config.methyl_kit && config.all_contexts",
    "markdup.sorted_CpG.methylKit",
    "markdup.sorted_CHG.methylKit",
    "markdup.sorted_CHH.methylKit",
    "args+=(--CHG --CHH)",
    "args+=(--methylKit)",
])
need_rule("methyldackel_extract", [
    "&& !config.methyl_kit",
    'markdup.sorted_CpG.bedGraph"',
])
need_rule("methyldackel_extract_methylkit", [
    "config.methyl_kit && !config.all_contexts",
    "args+=(--methylKit)",
])
need_rule("samtools_flagstat", [
    "alignments/{sample}.sorted.bam",
    'bam="{input[0]}"',
    "no input BAM",
])
need_rule("samtools_stats", [
    "alignments/{sample}.sorted.bam",
    "refs/FastaRef/reference.fa",
    "--reference \"$ref\"",
    "no reference FASTA",
])
need_rule("samtools_idxstats", [
    "config.aligner == \\\"bwamem\\\" || (config.aligner == \\\"bwameth\\\" && config.with_umi && !config.skip_deduplication)",
    "--threads $(({threads} - 1))",
])
for sub in ("flagstat", "stats", "idxstats"):
    need_rule(f"samtools_{sub}_bwamem3", ["no input BAM"])
need_rule("samtools_stats_bwamem3", ["no reference FASTA", "--reference"])
need_rule("control_bismark_calls", [
    "controls/methylation_calls/{sample}.controls_splitting_report.txt",
    "OXO_CFG_COMPREHENSIVE", "OXO_CFG_METH_CUTOFF", "OXO_CFG_IGNORE_R1",
    "OXO_CFG_IGNORE_3PRIME_R1", "OXO_CFG_IGNORE_3PRIME_R2",
    "ext_args+=(--comprehensive)", "ext_args+=(--cutoff", "ext_args+=(--ignore",
    "ext_args+=(--ignore_3prime", "ext_args+=(--no_overlap)", "ext_args+=(--include_overlap)",
    "ext_args+=(--ignore_r2", "ext_args+=(--ignore_3prime_r2", "ext_args+=(--CX)",
    "--bedGraph --counts --gzip --report \"$seq_flag\"",
    "wrote no splitting report",
])

meta = json.load(open("metadata.json", encoding="utf-8"))
scope = meta.get("scope", [])
assert meta.get("rule_count") == len(scope), (meta.get("rule_count"), len(scope))
for name in ("methyldackel_extract_methylkit_allcontexts",
             "methyldackel_extract_methylkit_allcontexts_bwamem3"):
    assert name in scope, f"metadata scope missing {name}"

readme = open("README.md", encoding="utf-8").read()
for needle in (
    "methyldackel_extract_methylkit_allcontexts",
    "methyldackel_extract_methylkit_allcontexts_bwamem3",
    "controls_splitting_report.txt",
    "controls/methylation_calls",
    "samtools stats",
    "--reference",
):
    assert needle in readme, f"README missing {needle!r}"
PY

echo "P2 audit tests complete"
