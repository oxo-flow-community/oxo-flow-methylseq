#!/usr/bin/env bash
# Audit 2027-01-01 P4 findings for oxo-flow-methylseq.
#
# Sourced by test/run.sh after the shared helpers and the earlier audit
# suites. Covers the four LOW follow-up findings from the PR #28 review:
#   P4-1: config_guard warning tests must grep emitted '^warning: ' lines
#         (not expanded shell source), with a missing-warning mutation check;
#         sweep the newer P3 warning/error greps for the same vacuity.
#   P4-2: rastair2_summary runs methylation_summary.sh in a private per-sample
#         mktemp dir with an EXIT trap, clears stale outputs, validates the
#         input/tables and fails closed; stale repo-root cwd files can never
#         be published.
#   P4-3: MultiQC stages methylation/targeted summary directories only when
#         the effective upstream 5.0.0 route ran, validates staged tables,
#         and never picks up stale route directories.
#   P4-4: rastair 0.8/2 mbias/call and rastair2_call accept the pre-dedup
#         sorted alignment BAM fallback when the canonical deduplicated BAM
#         is absent (skip_deduplication / rrbs), preferring dedup when both
#         exist, matching upstream isTaps() consuming ch_bam.
# Every finding has executed branch tests, failure injection and mutation
# self-tests.

TMPDIR_TEST=$(cd "$TMPDIR_TEST" && pwd)
P4_ROOT=$PWD
P4_CTRL_FA="$P4_ROOT/test/fixtures/refs/controls.fa"
P4_PANELS="$P4_ROOT/test/fixtures/refs/panels.tsv"
P4_TARGETS="$P4_ROOT/test/fixtures/refs/targets.bed"

p4_make_variant() {
    make_variant "$@"
}

p4_mutate_file() {
    local src=$1 dst=$2 old=$3 new=$4 label=$5
    python3 - "$src" "$dst" "$old" "$new" "$label" <<'PY'
import sys

src, dst, old, new, label = sys.argv[1:]
text = open(src, encoding="utf-8").read()
if old not in text:
    raise SystemExit(f"mutation target missing for {label}: {old!r}")
open(dst, "w", encoding="utf-8").write(text.replace(old, new))
PY
}

p4_assert_scratch_clean() {
    p3_assert_scratch_clean "$@"
}

# ---------------------------------------------------------------------------
echo "==> P4-1 warning greps are anchored to emitted lines, with missing-warning mutation"

python3 - "$P4_ROOT/test/run.sh" "$P4_ROOT/test/audit_2026_12_31_p3.sh" \
    "$P4_ROOT/test/audit_fixes.sh" "$P4_ROOT/test/audit_2026_12_22_optional_any.sh" <<'PY'
import sys

run_sh, p3, fixes, opt_any = [
    open(path, encoding="utf-8").read() for path in sys.argv[1:]
]


def check(cond, msg):
    if not cond:
        raise SystemExit(f"P4-1 static check failed: {msg}")


start = run_sh.index("control_warn_check() {")
end = run_sh.index("control_warn_run() {")
block = run_sh[start:end]
check('expanded_to config_guard "$wf" "$shell" 2>/dev/null' in block,
      "control_warn_check no longer expands config_guard to a shell file")
check('bash "$shell"' in block,
      "control_warn_check no longer executes the expanded shell directly")
check('"$OXO" run' not in block,
      "control_warn_check regressed to an engine run log (source echo makes unanchored grep vacuous)")
check("grep '^warning: ' \"$TMPDIR_TEST/control-warn-$name.log\" | grep -qF -- \"$expected\"" in run_sh,
      "control_warn_check does not anchor the warning grep to '^warning: '")
check(".phase3-cw-mut-nowarn.oxoflow" in run_sh and "control_warn_check mut-missing" in run_sh,
      "control_warn_run lost the missing-emitted-warning mutation self-check")
check('open(dst, "w", encoding="utf-8").write(s.replace(old, \'warn() { :; }\', 1))' in run_sh,
      "control_warn_run mutation no longer suppresses the emitted warning")

for needle, label in [
    ("grep '^warning: ' \"$TMPDIR_TEST/p3-guard-$name.log\" | grep -qF -- \"$expected\"", "p3_guard_ok"),
    ("grep '^warning: ' \"$TMPDIR_TEST/p3-guard-$name.log\" | grep -qF -- \"$forbidden\"", "p3_guard_nowarn"),
    ("grep '^error: ' \"$TMPDIR_TEST/p3-guard-$name.log\" | grep -qF -- \"$expected\"", "p3_guard_fail"),
    ("grep -E '^(warning|error): ' \"$TMPDIR_TEST/p3-cfc-$name.log\" | grep -qF -- \"$expected\"", "p3_cfc"),
    ("grep '^warning: ' \"$TMPDIR_TEST/p3-cw-$name.log\" | grep -qF -- \"$expect\"", "p3_control_warning_case"),
    ("grep '^warning: ' \"$TMPDIR_TEST/p3-mut-cw.log\" | grep -q 'aligned uniquely to the controls, too few'", "p3 control mutation"),
    ("grep '^warning: ' \"$TMPDIR_TEST/p3-mut-cfc.log\" | grep -q 'names and sequences are not checked'", "p3 cfc mutation"),
    ("grep '^error: ' \"$TMPDIR_TEST/p3-mbparser-fail.log\" | grep -q 'plot_mbias.R failed for sample S1'", "p3 mbparser error"),
    ("grep '^error: ' \"$TMPDIR_TEST/p3-bcfstats-fail.log\" | grep -q 'bcftools stats failed for sample S1'", "p3 bcftools error"),
]:
    check(needle in p3, f"P3 {label} grep is not anchored")

for bad in [
    'grep -qF -- "$expected" "$TMPDIR_TEST/p3-guard-$name.log"',
    'grep -qF -- "$forbidden" "$TMPDIR_TEST/p3-guard-$name.log"',
    'grep -q "$expect" "$TMPDIR_TEST/p3-cw-$name.log"',
    'grep -q "$forbidden" "$TMPDIR_TEST/p3-cw-$name.log"',
]:
    check(bad not in p3, f"P3 still contains an unanchored guard grep: {bad}")

check("grep -q '^warning: No spike-in control calls for sample S1'" in fixes,
      "audit_fixes.sh control warning grep is not anchored")
check("grep -q '^warning: rastair 0.8 (--taps_caller rastair) only calls properly paired reads, so single-end sample S3 gets no methylation calls'"
      in opt_any, "optional_any.sh rastair single-end warning grep is not anchored")
for text, label in [
    (opt_any, "optional_any.sh"),
    (fixes, "audit_fixes.sh"),
]:
    check("grep -q '^error: multiqc failed'" in text,
          f"{label} multiqc failure grep is not anchored to '^error: '")
    check("grep -q 'error: multiqc failed'" not in text,
          f"{label} still contains an unanchored multiqc failure grep")
PY

for spec in \
    "taps:not supported in Bismark" \
    "nome:mix the cytosine contexts with --nomeseq" \
    "bwa:only applies with --aligner bismark or bismark_hisat"; do
    name=${spec%%:*}
    expected=${spec#*:}
    log="$TMPDIR_TEST/control-warn-$name.log"
    [ -s "$log" ] || fail "P4-1 control warning log missing for $name"
    grep '^warning: ' "$log" | grep -qF -- "$expected" \
        || { cat "$log" >&2; fail "P4-1 control warning for $name was not an emitted '^warning: ' line"; }
done

mut_log="$TMPDIR_TEST/control-warn-mut-missing.log"
mut_shell="$TMPDIR_TEST/control-warn-mut-missing.sh"
[ -f "$mut_log" ] && [ -s "$mut_shell" ] \
    || fail "P4-1 missing-warning mutation artifacts were not produced"
if grep -q '^warning: ' "$mut_log"; then
    cat "$mut_log" >&2
    fail "P4-1 mutation self-test: suppressed config_guard warning still emitted a warning line"
fi
grep -qF -- 'only applies with --aligner bismark or bismark_hisat' "$mut_shell" \
    || fail "P4-1 mutation self-test: suppressed warning text is absent from the expanded shell"
synth_log="$TMPDIR_TEST/p4-warning-source.log"
cat "$mut_shell" > "$synth_log"
# The expanded shell source contains the warning text (as the engine's run log
# does); an unanchored grep would match it, while the anchored check rejects it.
grep -qF -- 'only applies with --aligner bismark or bismark_hisat' "$synth_log" \
    || fail "P4-1 anchored-vacuity probe: shell source does not contain the warning text"
if grep '^warning: ' "$synth_log" | grep -qF -- 'only applies with --aligner bismark or bismark_hisat'; then
    fail "P4-1 anchored-vacuity probe: anchored grep matched shell source text"
fi

# ---------------------------------------------------------------------------
echo "==> P4-2 rastair2_summary private scratch, stale clearing, validation, mutations"

p4_make_variant .phase3-p4-r2sum.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    accept_rastair2_license=true
p4_make_variant .phase3-p4-r2sum-ctrl.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    control_contigs=chr2 accept_rastair2_license=true
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p4-r2sum.oxoflow \
    "$TMPDIR_TEST/p4-r2sum.sh"
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p4-r2sum-ctrl.oxoflow \
    "$TMPDIR_TEST/p4-r2sum-ctrl.sh"

p4_r2sum_seed_stale() {
    local sb=$1
    local out="$sb/results/rastair2/summary/S1"
    mkdir -p "$out"
    printf 'stale-old\n' > "$out/old.tsv"
    # Stale sample-prefixed files in the shared repo root must never be
    # picked up or moved into the output.
    printf 'STALE_ROOT_GENERAL\n' > "$sb/S1.rastair2_generalstats_mqc.tsv"
    printf 'STALE_ROOT_CONTIGS\n' > "$sb/S1.rastair2_contigs_mqc.tsv"
    printf 'STALE_ROOT_OLD\n' > "$sb/S1.rastair2_old_mqc.tsv"
    printf 'STALE_ROOT_S2\n' > "$sb/S2.rastair2_generalstats_mqc.tsv"
}

p4_r2sum_assert_root_untouched() {
    local sb=$1 context=$2
    grep -qx 'STALE_ROOT_GENERAL' "$sb/S1.rastair2_generalstats_mqc.tsv" \
        || fail "$context touched/moved the stale root generalstats table"
    grep -qx 'STALE_ROOT_CONTIGS' "$sb/S1.rastair2_contigs_mqc.tsv" \
        || fail "$context touched/moved the stale root contigs table"
    grep -qx 'STALE_ROOT_OLD' "$sb/S1.rastair2_old_mqc.tsv" \
        || fail "$context touched/moved the stale root *_old_mqc.tsv table"
    grep -qx 'STALE_ROOT_S2' "$sb/S2.rastair2_generalstats_mqc.tsv" \
        || fail "$context touched/moved another sample's stale root table"
}

# Real bin/methylation_summary.sh run with control_contigs, stale root cwd
# files and stale output files present.
R2S_SB="$TMPDIR_TEST/p4-r2sum-real-sb"
mkdir -p "$R2S_SB/bin" "$R2S_SB/results/rastair2/call" "$R2S_SB/results/rastair2/summary/S1" \
    "$R2S_SB/stubs" "$R2S_SB/tmp"
cp -R "$P4_ROOT/bin/." "$R2S_SB/bin/"
printf '#chrom\tstart\tend\tstrand\tunmod\tmod\tcpg\nchr1\t10\t11\t+\t10\t10\tREF\nchr2\t10\t11\t+\t10\t0\tREF\n' \
    | gzip -c > "$R2S_SB/results/rastair2/call/S1.bed.gz"
p4_r2sum_seed_stale "$R2S_SB"
if ! p3_run_shell "$R2S_SB" "$TMPDIR_TEST/p4-r2sum-ctrl.sh" "$TMPDIR_TEST/p4-r2sum-real.log"; then
    cat "$TMPDIR_TEST/p4-r2sum-real.log" >&2
    fail "P4-2 rastair2_summary real-script shell failed"
fi
R2S_OUT="$R2S_SB/results/rastair2/summary/S1"
[ ! -e "$R2S_OUT/old.tsv" ] || fail "P4-2 rastair2_summary kept a stale output table"
[ ! -e "$R2S_OUT/S1.rastair2_old_mqc.tsv" ] \
    || fail "P4-2 rastair2_summary published a stale repo-root cwd table"
p4_r2sum_assert_root_untouched "$R2S_SB" "P4-2 real rastair2_summary"
awk -F '\t' '$1 == "S1" { if ($2 == "50.00" && $3 == "1") ok=1 } END { exit ok ? 0 : 1 }' \
    "$R2S_OUT/S1.rastair2_generalstats_mqc.tsv" \
    || fail "P4-2 rastair2_summary did not exclude the control contig (expected 50.00/1)"
grep -q '^Sample	chr2$' "$R2S_OUT/S1.rastair2_contigs_mqc.tsv" \
    || fail "P4-2 rastair2_summary did not list the control contig in the contigs table"
grep -q 'genome-wide figures from 1 contig(s): chr1' "$TMPDIR_TEST/p4-r2sum-real.log" \
    || fail "P4-2 rastair2_summary did not pass -c chr2 to methylation_summary.sh"
p4_assert_scratch_clean "$R2S_SB" "P4-2 real rastair2_summary"

# Stub-based branch matrix: cwd, args, tables, fail-closed cases, scratch.
p4_r2sum_prepare_stub_sb() {
    local sb=$1
    mkdir -p "$sb/bin" "$sb/results/rastair2/call" "$sb/results/rastair2/summary/S1" \
        "$sb/stubs" "$sb/tmp"
    printf 'chr1\t10\t11\t+\t10\t10\tREF\n' > "$sb/results/rastair2/call/S1.bed.gz"
    make_stub "$sb/bin/methylation_summary.sh" <<'STUB'
#!/usr/bin/env bash
printf 'PWD=%s\n' "$PWD" >> "${STUB_LOG:?}"
printf 'ARGS=%s\n' "$*" >> "${STUB_LOG:?}"
mode=${STUB_MODE:-ok}
case "$mode" in
    zero)
        exit 0
        ;;
    contigs_only)
        printf 'Sample\tchr2\nS1\t7\n' > S1.rastair2_contigs_mqc.tsv
        exit 0
        ;;
esac
printf 'Sample\tmethylation\tCpGs\nS1\t12.34\t5\n' > S1.rastair2_generalstats_mqc.tsv
printf 'Sample\tbin\nS1\t0.5\n' > S1.rastair2_beta_hist_mqc.tsv
printf 'Sample\tchr\tv\nS1\tchr1\t12.34\n' > S1.rastair2_contigs_mqc.tsv
case "$mode" in
    controls_table)
        printf 'Sample\tv\nS1\t9\n' > S1.rastair2_controls_generalstats_mqc.tsv
        ;;
    empty_table)
        : > S1.rastair2_generalstats_mqc.tsv
        ;;
    partial_fail)
        printf 'Sample\tv\nS1\tbad\n' > S1.rastair2_generalstats_mqc.tsv
        exit 2
        ;;
esac
exit 0
STUB
    p4_r2sum_seed_stale "$sb"
    : > "$sb/calls.log"
}

R2S_STUB_SB="$TMPDIR_TEST/p4-r2sum-stub-sb"
p4_r2sum_prepare_stub_sb "$R2S_STUB_SB"
R2S_STUB_OUT="$R2S_STUB_SB/results/rastair2/summary/S1"
if ! p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum-ctrl.sh" \
    "$TMPDIR_TEST/p4-r2sum-stub-ok.log" STUB_MODE=controls_table; then
    cat "$TMPDIR_TEST/p4-r2sum-stub-ok.log" >&2
    fail "P4-2 rastair2_summary stub success shell failed"
fi
for table in generalstats beta_hist contigs controls_generalstats; do
    f="$R2S_STUB_OUT/S1.rastair2_${table}_mqc.tsv"
    [ -s "$f" ] || fail "P4-2 rastair2_summary did not publish $table table"
done
grep -q 'S1	12.34	5' "$R2S_STUB_OUT/S1.rastair2_generalstats_mqc.tsv" \
    || fail "P4-2 rastair2_summary published unexpected generalstats content"
grep -q 'S1	9' "$R2S_STUB_OUT/S1.rastair2_controls_generalstats_mqc.tsv" \
    || fail "P4-2 rastair2_summary published unexpected controls table content"
[ ! -e "$R2S_STUB_OUT/old.tsv" ] || fail "P4-2 rastair2_summary kept stale old.tsv"
[ ! -e "$R2S_STUB_OUT/S1.rastair2_old_mqc.tsv" ] \
    || fail "P4-2 rastair2_summary published stale root cwd table"
p4_r2sum_assert_root_untouched "$R2S_STUB_SB" "P4-2 stub success"
grep -qF "PWD=$R2S_STUB_SB/tmp/rastair2_summary.S1." "$R2S_STUB_SB/calls.log" \
    || { cat "$R2S_STUB_SB/calls.log" >&2; fail "P4-2 rastair2_summary did not run in a private per-sample scratch dir"; }
grep -qF "ARGS=-f rastair2 -n rastair2 -c chr2 -- S1 $R2S_STUB_SB/results/rastair2/call/S1.bed.gz" \
    "$R2S_STUB_SB/calls.log" \
    || { cat "$R2S_STUB_SB/calls.log" >&2; fail "P4-2 rastair2_summary did not pass the expected tool args/absolute input"; }
p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 stub success"

# Without control_contigs the -c flag must be absent.
: > "$R2S_STUB_SB/calls.log"
p4_r2sum_seed_stale "$R2S_STUB_SB"
if ! p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum.sh" \
    "$TMPDIR_TEST/p4-r2sum-stub-noctrl.log" STUB_MODE=ok; then
    cat "$TMPDIR_TEST/p4-r2sum-stub-noctrl.log" >&2
    fail "P4-2 rastair2_summary without control_contigs failed"
fi
grep -qF "ARGS=-f rastair2 -n rastair2 -- S1 $R2S_STUB_SB/results/rastair2/call/S1.bed.gz" \
    "$R2S_STUB_SB/calls.log" \
    || { cat "$R2S_STUB_SB/calls.log" >&2; fail "P4-2 rastair2_summary passed unexpected args without control_contigs"; }
if grep -q 'ARGS=.* -c ' "$R2S_STUB_SB/calls.log"; then
    fail "P4-2 rastair2_summary passed -c without control_contigs"
fi
p4_r2sum_assert_root_untouched "$R2S_STUB_SB" "P4-2 stub no-control"
p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 stub no-control"

# Control-contig-only run: publishes the single contigs table.
p4_r2sum_seed_stale "$R2S_STUB_SB"
if ! p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum-ctrl.sh" \
    "$TMPDIR_TEST/p4-r2sum-stub-contigs.log" STUB_MODE=contigs_only; then
    cat "$TMPDIR_TEST/p4-r2sum-stub-contigs.log" >&2
    fail "P4-2 rastair2_summary contigs-only run failed"
fi
[ -s "$R2S_STUB_OUT/S1.rastair2_contigs_mqc.tsv" ] \
    && grep -q 'S1	7' "$R2S_STUB_OUT/S1.rastair2_contigs_mqc.tsv" \
    || fail "P4-2 rastair2_summary lost the contigs-only table"
[ ! -e "$R2S_STUB_OUT/S1.rastair2_generalstats_mqc.tsv" ] \
    && [ ! -e "$R2S_STUB_OUT/S1.rastair2_beta_hist_mqc.tsv" ] \
    || fail "P4-2 rastair2_summary published stale tables for a contigs-only run"
p4_r2sum_assert_root_untouched "$R2S_STUB_SB" "P4-2 contigs-only"
p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 contigs-only"

p4_r2sum_expect_failure() {
    local name=$1 mode=$2 expected=$3
    p4_r2sum_seed_stale "$R2S_STUB_SB"
    local log="$TMPDIR_TEST/p4-r2sum-$name.log"
    if p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum-ctrl.sh" "$log" \
        STUB_MODE="$mode"; then
        fail "P4-2 rastair2_summary accepted failure case: $name"
    fi
    grep -qF -- "$expected" "$log" \
        || { cat "$log" >&2; fail "P4-2 rastair2_summary failure $name lacks: $expected"; }
    if [ -n "$(find "$R2S_STUB_OUT" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        find "$R2S_STUB_OUT" -mindepth 1 -maxdepth 2 -print >&2
        fail "P4-2 rastair2_summary left output tables after failure: $name"
    fi
    p4_r2sum_assert_root_untouched "$R2S_STUB_SB" "P4-2 failure $name"
    p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 failure $name"
}
p4_r2sum_expect_failure zero zero 'wrote no summary tables'
p4_r2sum_expect_failure empty-table empty_table 'empty summary table'
p4_r2sum_expect_failure partial-fail partial_fail 'methylation_summary.sh failed'

# Missing and empty rastair 2 CpG BED fail closed and clear stale outputs.
p4_r2sum_seed_stale "$R2S_STUB_SB"
mv "$R2S_STUB_SB/results/rastair2/call/S1.bed.gz" "$R2S_STUB_SB/results/rastair2/call/S1.bed.bak"
if p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum.sh" \
    "$TMPDIR_TEST/p4-r2sum-missing.log"; then
    fail "P4-2 rastair2_summary accepted a missing input BED"
fi
grep -qF -- 'no rastair 2 CpG BED for sample S1' "$TMPDIR_TEST/p4-r2sum-missing.log" \
    || { cat "$TMPDIR_TEST/p4-r2sum-missing.log" >&2; fail "P4-2 missing-input error lacks detail"; }
[ ! -e "$R2S_STUB_OUT/old.tsv" ] || fail "P4-2 rastair2_summary kept stale output after missing input"
p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 missing-input"
: > "$R2S_STUB_SB/results/rastair2/call/S1.bed.gz"
p4_r2sum_seed_stale "$R2S_STUB_SB"
if p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum.sh" \
    "$TMPDIR_TEST/p4-r2sum-empty-input.log"; then
    fail "P4-2 rastair2_summary accepted an empty input BED"
fi
grep -qF -- 'no rastair 2 CpG BED for sample S1' "$TMPDIR_TEST/p4-r2sum-empty-input.log" \
    || { cat "$TMPDIR_TEST/p4-r2sum-empty-input.log" >&2; fail "P4-2 empty-input error lacks detail"; }
[ ! -e "$R2S_STUB_OUT/old.tsv" ] || fail "P4-2 rastair2_summary kept stale output after empty input"
p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 empty-input"
mv "$R2S_STUB_SB/results/rastair2/call/S1.bed.bak" "$R2S_STUB_SB/results/rastair2/call/S1.bed.gz"

# Mutation self-tests: stale clearing, private scratch isolation, fail-closed
# zero-table validation.
p4_mutate_file .phase3-p4-r2sum-ctrl.oxoflow .phase3-p4-r2sum-mut-clear.oxoflow \
    '( cd "$out" && rm -rf -- ./* ./.[!.]* ) || { echo "error: rastair2_summary: could not clear stale summary tables for sample {sample}" >&2; exit 1; }' \
    ': # mutation: stale clearing removed' 'rastair2_summary stale clear'
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p4-r2sum-mut-clear.oxoflow \
    "$TMPDIR_TEST/p4-r2sum-mut-clear.sh"
p4_r2sum_prepare_stub_sb "$R2S_STUB_SB"
if ! p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum-mut-clear.sh" \
    "$TMPDIR_TEST/p4-r2sum-mut-clear.log"; then
    cat "$TMPDIR_TEST/p4-r2sum-mut-clear.log" >&2
    fail "P4-2 mutation self-test: stale-clear mutation unexpectedly failed"
fi
grep -qx 'stale-old' "$R2S_STUB_OUT/old.tsv" \
    || fail "P4-2 mutation self-test: removing stale clearing did not leave old.tsv"
p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 mutation stale-clear"

python3 - .phase3-p4-r2sum.oxoflow .phase3-p4-r2sum-mut-scratch.oxoflow <<'PY'
import sys

src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
old_scratch = ('SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/rastair2_summary.{sample}.XXXXXX") '
               '|| { echo "error: rastair2_summary: could not create scratch for sample {sample}" >&2; exit 1; }')
new_scratch = 'SCRATCH="$root" # mutation: shared repo-root cwd'
old_trap = "trap 'rm -rf \"$SCRATCH\"' EXIT"
new_trap = ": # mutation: no scratch cleanup"
for old, new in [(old_scratch, new_scratch), (old_trap, new_trap)]:
    assert old in text, old
    text = text.replace(old, new)
open(dst, "w", encoding="utf-8").write(text)
PY
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p4-r2sum-mut-scratch.oxoflow \
    "$TMPDIR_TEST/p4-r2sum-mut-scratch.sh"
p4_r2sum_prepare_stub_sb "$R2S_STUB_SB"
if ! p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum-mut-scratch.sh" \
    "$TMPDIR_TEST/p4-r2sum-mut-scratch.log"; then
    cat "$TMPDIR_TEST/p4-r2sum-mut-scratch.log" >&2
    fail "P4-2 mutation self-test: shared-cwd mutation unexpectedly failed"
fi
[ -s "$R2S_STUB_OUT/S1.rastair2_old_mqc.tsv" ] \
    && grep -qx 'STALE_ROOT_OLD' "$R2S_STUB_OUT/S1.rastair2_old_mqc.tsv" \
    || fail "P4-2 mutation self-test: running in shared cwd did not leak the stale root table into output"

p4_mutate_file .phase3-p4-r2sum.oxoflow .phase3-p4-r2sum-mut-empty-guard.oxoflow \
    'if [ "${#tables[@]}" -eq 0 ]; then
    echo "error: rastair2_summary: methylation_summary.sh wrote no summary tables for sample {sample}" >&2
    exit 1
fi' \
    ': # mutation: zero-table guard removed' 'rastair2_summary zero-table guard'
expanded_instance rastair2_summary rastair2_summary_cohort_S1 .phase3-p4-r2sum-mut-empty-guard.oxoflow \
    "$TMPDIR_TEST/p4-r2sum-mut-empty-guard.sh"
p4_r2sum_prepare_stub_sb "$R2S_STUB_SB"
: > "$R2S_STUB_SB/calls.log"
if ! p3_run_shell "$R2S_STUB_SB" "$TMPDIR_TEST/p4-r2sum-mut-empty-guard.sh" \
    "$TMPDIR_TEST/p4-r2sum-mut-empty-guard.log" STUB_MODE=zero; then
    cat "$TMPDIR_TEST/p4-r2sum-mut-empty-guard.log" >&2
    fail "P4-2 mutation self-test: zero-table mutation shell failed"
fi
if [ -n "$(find "$R2S_STUB_OUT" -mindepth 1 -print -quit 2>/dev/null)" ]; then
    fail "P4-2 mutation self-test: zero-table mutation produced unexpected tables"
fi
p4_assert_scratch_clean "$R2S_STUB_SB" "P4-2 mutation zero-table"

# ---------------------------------------------------------------------------
echo "==> P4-3 MultiQC route-aware summary staging (all 4 rules; seeded stale dirs)"

p4_mqc_prepare_sb() {
    local sb=$1
    mkdir -p "$sb/config" "$sb/results/pipeline_info" "$sb/stubs" "$sb/tmp" \
        "$sb/results/methylation_summary/S1" "$sb/results/methylation_summary/S2" \
        "$sb/results/rastair2/bcftools_stats" \
        "$sb/results/rastair2/summary/S1" "$sb/results/rastair2/summary/S2" \
        "$sb/results/targeted/panels/methylation_summary/S1" \
        "$sb/results/targeted/panels/methylation_summary/S2" \
        "$sb/results/targeted/panel_summary/S1" "$sb/results/targeted/panel_summary/S2"
    cp "$P4_ROOT/config/"*.yml "$sb/config/"
    printf 'yml\n' > "$sb/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
    printf 'table\n' > "$sb/results/methylation_summary/S1/S1.generalstats_mqc.tsv"
    printf 'table\n' > "$sb/results/methylation_summary/S2/S2.generalstats_mqc.tsv"
    printf 'stats\n' > "$sb/results/rastair2/bcftools_stats/S1.bcftools_stats.txt"
    printf 'stats\n' > "$sb/results/rastair2/bcftools_stats/S2.bcftools_stats.txt"
    printf 'table\n' > "$sb/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv"
    printf 'table\n' > "$sb/results/rastair2/summary/S2/S2.rastair2_generalstats_mqc.tsv"
    printf 'table\n' > "$sb/results/targeted/panels/methylation_summary/S1/S1.methyldackel_panelA_generalstats_mqc.tsv"
    printf 'table\n' > "$sb/results/targeted/panels/methylation_summary/S2/S2.methyldackel_panelA_generalstats_mqc.tsv"
    printf 'table\n' > "$sb/results/targeted/panel_summary/S1/S1.rastair2_targets_generalstats_mqc.tsv"
    printf 'table\n' > "$sb/results/targeted/panel_summary/S2/S2.rastair2_targets_generalstats_mqc.tsv"
    make_stub "$sb/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
args=("$@")
out=""
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--outdir" ] && out=${args[$((i + 1))]}
done
work=${args[$((${#args[@]} - 1))]}
[ -d "$work" ] || { echo "bad work dir: $work" >&2; exit 1; }
for link in "$work"/*; do
    [ -e "$link" ] || continue
    printf 'LINK=%s\n' "$(basename "$link")" >> "${STUB_LOG:?}"
done
mkdir -p "$out/multiqc_data" || exit 1
printf '<html>m</html>\n' > "$out/multiqc_report.html"
printf 'log\n' > "$out/multiqc_data/multiqc.log"
STUB
}

p4_mqc_expect_link() {
    local log=$1 case_name=$2 link=$3 expect=$4
    if [ "$expect" = yes ]; then
        grep -qx "LINK=$link" "$log" \
            || { cat "$log" >&2; fail "P4-3 multiqc route case $case_name did not stage $link"; }
    elif grep -qx "LINK=$link" "$log"; then
        cat "$log" >&2
        fail "P4-3 multiqc route case $case_name staged stale/unrelated $link"
    fi
}

p4_mqc_check_links() {
    local log=$1 case_name=$2 eg=$3 er=$4 ep=$5 epanel=$6 s
    for s in S1 S2; do
        p4_mqc_expect_link "$log" "$case_name" "methylation_summary_$s" "$eg"
        p4_mqc_expect_link "$log" "$case_name" "$s.bcftools_stats.txt" "$er"
        p4_mqc_expect_link "$log" "$case_name" "$s" "$er"
        p4_mqc_expect_link "$log" "$case_name" "panels_summary_$s" "$ep"
        p4_mqc_expect_link "$log" "$case_name" "panel_summary_$s" "$epanel"
    done
}

p4_mqc_case() {
    local name=$1 rule=$2 wf=$3 eg=$4 er=$5 ep=$6 epanel=$7
    local shell="$TMPDIR_TEST/p4-mqc-$name.sh"
    local sb="$TMPDIR_TEST/p4-mqc-$name-sb"
    expanded_instance "$rule" "$rule" "$wf" "$shell"
    p4_mqc_prepare_sb "$sb"
    if ! p3_run_shell "$sb" "$shell" "$TMPDIR_TEST/p4-mqc-$name.log"; then
        cat "$TMPDIR_TEST/p4-mqc-$name.log" >&2
        fail "P4-3 multiqc route case $name shell failed"
    fi
    local out_aligner
    case "$rule" in
        multiqc) out_aligner=bismark ;;
        multiqc_bwameth) out_aligner=bwameth ;;
        multiqc_bwamem) out_aligner=bwamem ;;
        multiqc_bwamem3) out_aligner=bwamem3 ;;
    esac
    [ -s "$sb/results/multiqc/$out_aligner/multiqc_report.html" ] \
        || fail "P4-3 multiqc route case $name did not publish the report"
    p4_mqc_check_links "$sb/calls.log" "$name" "$eg" "$er" "$ep" "$epanel"
    p4_assert_scratch_clean "$sb" "P4-3 multiqc route case $name"
}

# Bismark/MultiQC rule.
p4_make_variant .phase3-p4-mqc-bis-ctrl.oxoflow aligner=bismark "control_fasta=$P4_CTRL_FA"
p4_mqc_case bis-ctrl multiqc .phase3-p4-mqc-bis-ctrl.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bis-run-nome.oxoflow aligner=bismark nomeseq=true \
    run_methylation_summary=true
p4_mqc_case bis-run-nome multiqc .phase3-p4-mqc-bis-run-nome.oxoflow no no no no
p4_make_variant .phase3-p4-mqc-bis-taps-run.oxoflow aligner=bismark taps=true \
    run_methylation_summary=true
p4_mqc_case bis-taps-run multiqc .phase3-p4-mqc-bis-taps-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bis-mk-run.oxoflow aligner=bismark methyl_kit=true \
    run_methylation_summary=true
p4_mqc_case bis-mk-run multiqc .phase3-p4-mqc-bis-mk-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bis-panels-run.oxoflow aligner=bismark \
    run_targeted_sequencing=true "target_panels_manifest=$P4_PANELS" run_methylation_summary=true
p4_mqc_case bis-panels-run multiqc .phase3-p4-mqc-bis-panels-run.oxoflow yes no yes no
p4_make_variant .phase3-p4-mqc-bis-panels-nome.oxoflow aligner=bismark nomeseq=true \
    run_targeted_sequencing=true "target_panels_manifest=$P4_PANELS" run_methylation_summary=true
p4_mqc_case bis-panels-nome multiqc .phase3-p4-mqc-bis-panels-nome.oxoflow no no no no
p4_make_variant .phase3-p4-mqc-bis-panels-off.oxoflow aligner=bismark \
    run_targeted_sequencing=true "target_panels_manifest=$P4_PANELS"
p4_mqc_case bis-panels-off multiqc .phase3-p4-mqc-bis-panels-off.oxoflow no no no no

# bwameth MultiQC rule.
p4_make_variant .phase3-p4-mqc-bwa-run.oxoflow aligner=bwameth run_methylation_summary=true
p4_mqc_case bwa-run multiqc_bwameth .phase3-p4-mqc-bwa-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bwa-mk-run.oxoflow aligner=bwameth methyl_kit=true \
    run_methylation_summary=true
p4_mqc_case bwa-mk-run multiqc_bwameth .phase3-p4-mqc-bwa-mk-run.oxoflow no no no no
p4_make_variant .phase3-p4-mqc-bwa-r2-taps-run.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 accept_rastair2_license=true run_methylation_summary=true
p4_mqc_case bwa-r2-taps-run multiqc_bwameth .phase3-p4-mqc-bwa-r2-taps-run.oxoflow no yes no no
p4_make_variant .phase3-p4-mqc-bwa-r2-5b-run.oxoflow aligner=bwameth illumina_5base=true \
    taps_caller=rastair2 accept_rastair2_license=true run_methylation_summary=true
p4_mqc_case bwa-r2-5b-run multiqc_bwameth .phase3-p4-mqc-bwa-r2-5b-run.oxoflow no yes no no
p4_make_variant .phase3-p4-mqc-bwa-taps-r8-run.oxoflow aligner=bwameth taps=true \
    run_methylation_summary=true
p4_mqc_case bwa-taps-r8-run multiqc_bwameth .phase3-p4-mqc-bwa-taps-r8-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bwa-mk-taps-run.oxoflow aligner=bwameth taps=true \
    methyl_kit=true run_methylation_summary=true
p4_mqc_case bwa-mk-taps-run multiqc_bwameth .phase3-p4-mqc-bwa-mk-taps-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bwa-panels-run.oxoflow aligner=bwameth \
    run_targeted_sequencing=true "target_panels_manifest=$P4_PANELS" run_methylation_summary=true
p4_mqc_case bwa-panels-run multiqc_bwameth .phase3-p4-mqc-bwa-panels-run.oxoflow yes no yes no
p4_make_variant .phase3-p4-mqc-bwa-r2-panel-run.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true \
    "target_regions_file=$P4_TARGETS" run_methylation_summary=true
p4_mqc_case bwa-r2-panel-run multiqc_bwameth .phase3-p4-mqc-bwa-r2-panel-run.oxoflow no yes no yes
p4_make_variant .phase3-p4-mqc-bwa-r8-panel-run.oxoflow aligner=bwameth taps=true \
    run_targeted_sequencing=true "target_regions_file=$P4_TARGETS" run_methylation_summary=true
p4_mqc_case bwa-r8-panel-run multiqc_bwameth .phase3-p4-mqc-bwa-r8-panel-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bwa-r2-panel-off.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true \
    "target_regions_file=$P4_TARGETS"
p4_mqc_case bwa-r2-panel-off multiqc_bwameth .phase3-p4-mqc-bwa-r2-panel-off.oxoflow no yes no no
p4_make_variant .phase3-p4-mqc-bwa-r2-panel-ctrl.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 accept_rastair2_license=true control_contigs=chr2 \
    run_targeted_sequencing=true "target_regions_file=$P4_TARGETS"
p4_mqc_case bwa-r2-panel-ctrl multiqc_bwameth .phase3-p4-mqc-bwa-r2-panel-ctrl.oxoflow no yes no yes

# bwamem MultiQC rule.
p4_make_variant .phase3-p4-mqc-bwm-run.oxoflow aligner=bwamem run_methylation_summary=true
p4_mqc_case bwm-run multiqc_bwamem .phase3-p4-mqc-bwm-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bwm-r2-run.oxoflow aligner=bwamem taps_caller=rastair2 \
    accept_rastair2_license=true run_methylation_summary=true
p4_mqc_case bwm-r2-run multiqc_bwamem .phase3-p4-mqc-bwm-r2-run.oxoflow no yes no no
p4_make_variant .phase3-p4-mqc-bwm-r2-ctrl.oxoflow aligner=bwamem taps_caller=rastair2 \
    accept_rastair2_license=true control_contigs=chr2
p4_mqc_case bwm-r2-ctrl multiqc_bwamem .phase3-p4-mqc-bwm-r2-ctrl.oxoflow no yes no no
p4_make_variant .phase3-p4-mqc-bwm-mk-run.oxoflow aligner=bwamem methyl_kit=true \
    run_methylation_summary=true
p4_mqc_case bwm-mk-run multiqc_bwamem .phase3-p4-mqc-bwm-mk-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-bwm-panels-run.oxoflow aligner=bwamem \
    run_targeted_sequencing=true "target_panels_manifest=$P4_PANELS" run_methylation_summary=true
p4_mqc_case bwm-panels-run multiqc_bwamem .phase3-p4-mqc-bwm-panels-run.oxoflow yes no yes no
p4_make_variant .phase3-p4-mqc-bwm-r2-panel-run.oxoflow aligner=bwamem taps_caller=rastair2 \
    accept_rastair2_license=true run_targeted_sequencing=true \
    "target_regions_file=$P4_TARGETS" run_methylation_summary=true
p4_mqc_case bwm-r2-panel-run multiqc_bwamem .phase3-p4-mqc-bwm-r2-panel-run.oxoflow no yes no yes
p4_make_variant .phase3-p4-mqc-bwm-r8-panel-run.oxoflow aligner=bwamem \
    run_targeted_sequencing=true "target_regions_file=$P4_TARGETS" run_methylation_summary=true
p4_mqc_case bwm-r8-panel-run multiqc_bwamem .phase3-p4-mqc-bwm-r8-panel-run.oxoflow yes no no no

# bwamem3 MultiQC rule.
p4_make_variant .phase3-p4-mqc-b3-run.oxoflow aligner=bwamem3 run_methylation_summary=true
p4_mqc_case b3-run multiqc_bwamem3 .phase3-p4-mqc-b3-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-b3-mk-run.oxoflow aligner=bwamem3 methyl_kit=true \
    run_methylation_summary=true
p4_mqc_case b3-mk-run multiqc_bwamem3 .phase3-p4-mqc-b3-mk-run.oxoflow no no no no
p4_make_variant .phase3-p4-mqc-b3-r2-plain.oxoflow aligner=bwamem3 taps_caller=rastair2 \
    accept_rastair2_license=true run_methylation_summary=true
p4_mqc_case b3-r2-plain multiqc_bwamem3 .phase3-p4-mqc-b3-r2-plain.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-b3-taps-r2-run.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true run_methylation_summary=true
p4_mqc_case b3-taps-r2-run multiqc_bwamem3 .phase3-p4-mqc-b3-taps-r2-run.oxoflow no yes no no
p4_make_variant .phase3-p4-mqc-b3-5b-r2-ctrl.oxoflow aligner=bwamem3 illumina_5base=true \
    taps_caller=rastair2 accept_rastair2_license=true control_contigs=chr2
p4_mqc_case b3-5b-r2-ctrl multiqc_bwamem3 .phase3-p4-mqc-b3-5b-r2-ctrl.oxoflow no yes no no
p4_make_variant .phase3-p4-mqc-b3-taps-r8-run.oxoflow aligner=bwamem3 taps=true \
    run_methylation_summary=true
p4_mqc_case b3-taps-r8-run multiqc_bwamem3 .phase3-p4-mqc-b3-taps-r8-run.oxoflow yes no no no
p4_make_variant .phase3-p4-mqc-b3-panels-run.oxoflow aligner=bwamem3 \
    run_targeted_sequencing=true "target_panels_manifest=$P4_PANELS" run_methylation_summary=true
p4_mqc_case b3-panels-run multiqc_bwamem3 .phase3-p4-mqc-b3-panels-run.oxoflow yes no yes no
p4_make_variant .phase3-p4-mqc-b3-taps-r2-panel-run.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true \
    "target_regions_file=$P4_TARGETS" run_methylation_summary=true
p4_mqc_case b3-taps-r2-panel-run multiqc_bwamem3 .phase3-p4-mqc-b3-taps-r2-panel-run.oxoflow no yes no yes
p4_make_variant .phase3-p4-mqc-b3-plain-r2-panel-run.oxoflow aligner=bwamem3 \
    taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true \
    "target_regions_file=$P4_TARGETS" run_methylation_summary=true
p4_mqc_case b3-plain-r2-panel-run multiqc_bwamem3 .phase3-p4-mqc-b3-plain-r2-panel-run.oxoflow yes no no no

# Staged summary tables are validated fail-closed when active; stale empty
# tables from an inactive route are ignored.
p4_mqc_outdir() {
    case "$1" in
        multiqc) echo bismark ;;
        multiqc_bwameth) echo bwameth ;;
        multiqc_bwamem) echo bwamem ;;
        multiqc_bwamem3) echo bwamem3 ;;
        *) return 1 ;;
    esac
}
p4_mqc_empty_case() {
    local name=$1 rule=$2 wf=$3 truncate=$4 expected=$5
    local shell="$TMPDIR_TEST/p4-mqc-empty-$name.sh"
    local sb="$TMPDIR_TEST/p4-mqc-empty-$name-sb"
    local outdir
    outdir=$(p4_mqc_outdir "$rule") \
        || fail "P4-3 empty-table case $name: unknown MultiQC rule $rule"
    expanded_instance "$rule" "$rule" "$wf" "$shell"
    p4_mqc_prepare_sb "$sb"
    eval "$truncate"
    if p3_run_shell "$sb" "$shell" "$TMPDIR_TEST/p4-mqc-empty-$name.log"; then
        fail "P4-3 multiqc empty-table case $name unexpectedly succeeded"
    fi
    grep -qF -- "$expected" "$TMPDIR_TEST/p4-mqc-empty-$name.log" \
        || { cat "$TMPDIR_TEST/p4-mqc-empty-$name.log" >&2; fail "P4-3 empty-table case $name lacks: $expected"; }
    [ ! -e "$sb/results/multiqc/$outdir/multiqc_report.html" ] \
        || fail "P4-3 empty-table case $name published a report"
    p4_assert_scratch_clean "$sb" "P4-3 empty-table case $name"
}
p4_mqc_empty_case general multiqc_bwameth .phase3-p4-mqc-bwa-run.oxoflow \
    ': > "$sb/results/methylation_summary/S1/S1.generalstats_mqc.tsv"' \
    'summary table'
p4_mqc_empty_case r2sum multiqc_bwameth .phase3-p4-mqc-bwa-r2-taps-run.oxoflow \
    ': > "$sb/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv"' \
    'summary table'
p4_mqc_empty_case r2stats multiqc_bwameth .phase3-p4-mqc-bwa-r2-taps-run.oxoflow \
    ': > "$sb/results/rastair2/bcftools_stats/S1.bcftools_stats.txt"' \
    'rastair2 bcftools stats'
p4_mqc_empty_case r2-panels multiqc_bwameth .phase3-p4-mqc-bwa-r2-panel-run.oxoflow \
    ': > "$sb/results/targeted/panel_summary/S1/S1.rastair2_targets_generalstats_mqc.tsv"' \
    'summary table'
p4_mqc_empty_case panels multiqc .phase3-p4-mqc-bis-panels-run.oxoflow \
    ': > "$sb/results/targeted/panels/methylation_summary/S1/S1.methyldackel_panelA_generalstats_mqc.tsv"' \
    'summary table'

# Inactive route with stale empty files must not fail or stage them.
R2_PLAIN_SB="$TMPDIR_TEST/p4-mqc-empty-r2-inactive-sb"
expanded_instance multiqc_bwamem3 multiqc_bwamem3 .phase3-p4-mqc-b3-r2-plain.oxoflow \
    "$TMPDIR_TEST/p4-mqc-empty-r2-inactive.sh"
p4_mqc_prepare_sb "$R2_PLAIN_SB"
: > "$R2_PLAIN_SB/results/rastair2/summary/S1/S1.rastair2_generalstats_mqc.tsv"
: > "$R2_PLAIN_SB/results/rastair2/bcftools_stats/S1.bcftools_stats.txt"
if ! p3_run_shell "$R2_PLAIN_SB" "$TMPDIR_TEST/p4-mqc-empty-r2-inactive.sh" \
    "$TMPDIR_TEST/p4-mqc-empty-r2-inactive.log"; then
    cat "$TMPDIR_TEST/p4-mqc-empty-r2-inactive.log" >&2
    fail "P4-3 inactive rastair2 route failed on stale empty tables"
fi
p4_mqc_expect_link "$R2_PLAIN_SB/calls.log" "r2-inactive" "methylation_summary_S1" yes
p4_mqc_expect_link "$R2_PLAIN_SB/calls.log" "r2-inactive" "S1" no
p4_mqc_expect_link "$R2_PLAIN_SB/calls.log" "r2-inactive" "S1.bcftools_stats.txt" no
p4_assert_scratch_clean "$R2_PLAIN_SB" "P4-3 rastair2 inactive empty stale"

# Mutation self-tests: each route gate must be needed to keep the stale dir out.
p4_mqc_mutation_case() {
    local name=$1 rule=$2 base_wf=$3 mutated_wf=$4 forbidden=$5
    expanded_instance "$rule" "$rule" "$mutated_wf" "$TMPDIR_TEST/p4-mqc-mut-$name.sh"
    local sb="$TMPDIR_TEST/p4-mqc-mut-$name-sb"
    p4_mqc_prepare_sb "$sb"
    if ! p3_run_shell "$sb" "$TMPDIR_TEST/p4-mqc-mut-$name.sh" \
        "$TMPDIR_TEST/p4-mqc-mut-$name.log"; then
        cat "$TMPDIR_TEST/p4-mqc-mut-$name.log" >&2
        fail "P4-3 mutation self-test $name: mutated shell failed"
    fi
    grep -qx "LINK=$forbidden" "$sb/calls.log" \
        || { cat "$sb/calls.log" >&2; fail "P4-3 mutation self-test $name: removing the gate did not leak $forbidden"; }
    p4_assert_scratch_clean "$sb" "P4-3 mutation $name"
}

p4_mutate_file .phase3-p4-mqc-bwa-r2-taps-run.oxoflow \
    .phase3-p4-mqc-mut-r2reset.oxoflow \
    'if [ "$summary_active" = true ] && [ "$rastair2_active" = true ]; then summary_active=false; fi' \
    ': # mutation: rastair2 summary exclusion removed' 'P4-3 rastair2 summary exclusion'
p4_mqc_mutation_case r2reset multiqc_bwameth .phase3-p4-mqc-bwa-r2-taps-run.oxoflow \
    .phase3-p4-mqc-mut-r2reset.oxoflow methylation_summary_S1

p4_mutate_file .phase3-p4-mqc-bis-run-nome.oxoflow .phase3-p4-mqc-mut-nomereset.oxoflow \
    'if [ "$summary_active" = true ] && { [ "${OXO_CFG_ALIGNER}" = "bismark" ] || [ "${OXO_CFG_ALIGNER}" = "bismark_hisat" ]; } && [ "${OXO_CFG_NOMESEQ}" = "true" ]; then summary_active=false; fi' \
    ': # mutation: Bismark nomeseq summary exclusion removed' 'P4-3 nomeseq summary exclusion'
p4_mqc_mutation_case nomereset multiqc .phase3-p4-mqc-bis-run-nome.oxoflow \
    .phase3-p4-mqc-mut-nomereset.oxoflow methylation_summary_S1

p4_mutate_file .phase3-p4-mqc-bwa-mk-run.oxoflow .phase3-p4-mqc-mut-mkreset.oxoflow \
    'if [ "$summary_active" = true ] && [ "${OXO_CFG_METHYL_KIT}" = "true" ] && [ "$taps_route" != true ] && [ "${OXO_CFG_ALIGNER}" != "bismark" ] && [ "${OXO_CFG_ALIGNER}" != "bismark_hisat" ]; then summary_active=false; fi' \
    ': # mutation: methyl_kit summary exclusion removed' 'P4-3 methyl_kit summary exclusion'
p4_mqc_mutation_case mkreset multiqc_bwameth .phase3-p4-mqc-bwa-mk-run.oxoflow \
    .phase3-p4-mqc-mut-mkreset.oxoflow methylation_summary_S1

p4_mutate_file .phase3-p4-mqc-b3-r2-plain.oxoflow .phase3-p4-mqc-mut-r2gate.oxoflow \
    'if [ "${OXO_CFG_TAPS_CALLER}" = "rastair2" ] && [ "${OXO_CFG_ALIGNER}" != "bismark" ] && [ "${OXO_CFG_ALIGNER}" != "bismark_hisat" ] && { [ "${OXO_CFG_TAPS}" = "true" ] || [ "${OXO_CFG_ILLUMINA_5BASE}" = "true" ] || [ "${OXO_CFG_ALIGNER}" = "bwamem" ]; }; then' \
    'if [ "${OXO_CFG_TAPS_CALLER}" = "rastair2" ]; then # mutation: route gate reverted' 'P4-3 rastair2 route gate'
p4_mqc_mutation_case r2gate multiqc_bwamem3 .phase3-p4-mqc-b3-r2-plain.oxoflow \
    .phase3-p4-mqc-mut-r2gate.oxoflow S1

p4_mutate_file .phase3-p4-mqc-bis-panels-nome.oxoflow .phase3-p4-mqc-mut-panelsgate.oxoflow \
    'if [ "${OXO_CFG_RUN_TARGETED_SEQUENCING}" = "true" ] && [ -n "${OXO_CFG_TARGET_PANELS_MANIFEST}" ] \
        && { [ "${OXO_CFG_RUN_METHYLATION_SUMMARY}" = "true" ] || [ "${OXO_CFG_CONTROL_CONTIGS}" != "" ]; } \
        && ! { { [ "${OXO_CFG_ALIGNER}" = "bismark" ] || [ "${OXO_CFG_ALIGNER}" = "bismark_hisat" ]; } && [ "${OXO_CFG_NOMESEQ}" = "true" ]; } \
        && ! { [ "${OXO_CFG_METHYL_KIT}" = "true" ] && [ "$taps_route" != true ] && [ "${OXO_CFG_ALIGNER}" != "bismark" ] && [ "${OXO_CFG_ALIGNER}" != "bismark_hisat" ]; }; then' \
    'if [ "${OXO_CFG_RUN_TARGETED_SEQUENCING}" = "true" ] && [ -n "${OXO_CFG_TARGET_PANELS_MANIFEST}" ] \
        && { [ "${OXO_CFG_RUN_METHYLATION_SUMMARY}" = "true" ] || [ "${OXO_CFG_CONTROL_CONTIGS}" != "" ]; }; then # mutation' \
    'P4-3 targeted panels gate'
p4_mqc_mutation_case panelsgate multiqc .phase3-p4-mqc-bis-panels-nome.oxoflow \
    .phase3-p4-mqc-mut-panelsgate.oxoflow panels_summary_S1

p4_mutate_file .phase3-p4-mqc-bwa-r8-panel-run.oxoflow .phase3-p4-mqc-mut-panelgate.oxoflow \
    'if [ "${OXO_CFG_RUN_TARGETED_SEQUENCING}" = "true" ] \
    && [ -n "${OXO_CFG_TARGET_REGIONS_FILE}" ] \
    && [ "${OXO_CFG_TAPS_CALLER}" = "rastair2" ] && [ "$rastair2_active" = true ] \
    && { [ "${OXO_CFG_RUN_METHYLATION_SUMMARY}" = "true" ] || [ "${OXO_CFG_CONTROL_CONTIGS}" != "" ]; }; then' \
    'if [ "${OXO_CFG_RUN_TARGETED_SEQUENCING}" = "true" ] \
    && [ -n "${OXO_CFG_TARGET_REGIONS_FILE}" ] \
    && { [ "${OXO_CFG_RUN_METHYLATION_SUMMARY}" = "true" ] || [ "${OXO_CFG_CONTROL_CONTIGS}" != "" ]; }; then # mutation' \
    'P4-3 single panel gate'
p4_mqc_mutation_case panelgate multiqc_bwameth .phase3-p4-mqc-bwa-r8-panel-run.oxoflow \
    .phase3-p4-mqc-mut-panelgate.oxoflow panel_summary_S1

# Dry-run gates for summary/targeted rules (before/after fix pins).
p4_make_variant .phase3-p4-plan-bwa-mk.oxoflow aligner=bwameth methyl_kit=true \
    run_methylation_summary=true
p3_dryrun "$TMPDIR_TEST/p4-plan-bwa-mk.txt" .phase3-p4-plan-bwa-mk.oxoflow
p3_assert_off "$TMPDIR_TEST/p4-plan-bwa-mk.txt" methylation_summary \
    "bwameth methyl_kit+run_methylation_summary wrongly plans the general summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bwa-mk-taps.txt" .phase3-p4-mqc-bwa-mk-taps-run.oxoflow
p3_assert_on "$TMPDIR_TEST/p4-plan-bwa-mk-taps.txt" methylation_summary \
    "bwameth taps+methyl_kit+run_summary should still plan the rastair general summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bwa-r2.txt" .phase3-p4-mqc-bwa-r2-taps-run.oxoflow
p3_assert_off "$TMPDIR_TEST/p4-plan-bwa-r2.txt" methylation_summary \
    "bwameth rastair2 route wrongly plans the general summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bis-nome.txt" .phase3-p4-mqc-bis-run-nome.oxoflow
p3_assert_off "$TMPDIR_TEST/p4-plan-bis-nome.txt" methylation_summary \
    "bismark nomeseq+run_summary wrongly plans the general summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bis-taps.txt" .phase3-p4-mqc-bis-taps-run.oxoflow
p3_assert_on "$TMPDIR_TEST/p4-plan-bis-taps.txt" methylation_summary \
    "bismark taps+run_summary does not plan the general summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-b3-plain-r2.txt" .phase3-p4-mqc-b3-r2-plain.oxoflow
p3_assert_on "$TMPDIR_TEST/p4-plan-b3-plain-r2.txt" methylation_summary \
    "plain bwamem3 with taps_caller=rastair2 should plan the general summary"
p3_assert_off "$TMPDIR_TEST/p4-plan-b3-plain-r2.txt" rastair2_summary \
    "plain bwamem3 (not taps route) wrongly plans rastair2_summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bwm-r2.txt" .phase3-p4-mqc-bwm-r2-run.oxoflow
p3_assert_off "$TMPDIR_TEST/p4-plan-bwm-r2.txt" methylation_summary \
    "bwamem rastair2 route wrongly plans the general summary"
p3_assert_on "$TMPDIR_TEST/p4-plan-bwm-r2.txt" rastair2_summary \
    "bwamem rastair2 route does not plan rastair2_summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bis-panels-nome.txt" .phase3-p4-mqc-bis-panels-nome.oxoflow
p3_assert_off "$TMPDIR_TEST/p4-plan-bis-panels-nome.txt" targeted_panels_methylation_summary \
    "bismark nomeseq wrongly plans targeted_panels_methylation_summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bis-panels-run.txt" .phase3-p4-mqc-bis-panels-run.oxoflow
p3_assert_on "$TMPDIR_TEST/p4-plan-bis-panels-run.txt" targeted_panels_methylation_summary \
    "bismark targeted panels with run_summary does not plan targeted_panels_methylation_summary"
p3_dryrun "$TMPDIR_TEST/p4-plan-bwa-r2-panel-run.txt" .phase3-p4-mqc-bwa-r2-panel-run.oxoflow
p3_assert_on "$TMPDIR_TEST/p4-plan-bwa-r2-panel-run.txt" targeted_methylation_summary_rastair2 \
    "bwameth taps+rastair2 targeted panel does not plan targeted_methylation_summary_rastair2"
p3_dryrun "$TMPDIR_TEST/p4-plan-b3-plain-r2-panel-run.txt" .phase3-p4-mqc-b3-plain-r2-panel-run.oxoflow
p3_assert_off "$TMPDIR_TEST/p4-plan-b3-plain-r2-panel-run.txt" targeted_methylation_summary_rastair2 \
    "plain bwamem3 targeted panel wrongly plans targeted_methylation_summary_rastair2"

# ---------------------------------------------------------------------------
echo "==> P4-4 rastair/rastair2 alignment fallback across bwameth/bwamem/bwamem3 routes"

p4_bam_sb() {
    local sb=$1 aligner=$2 mode=$3
    mkdir -p "$sb/stubs" "$sb/tmp" "$sb/refs/FastaRef" \
        "$sb/results/rastair/mbiasparser" "$sb/results/rastair/mbias" \
        "$sb/results/rastair/call" "$sb/results/rastair2/mbias" \
        "$sb/results/rastair2/call" "$sb/results/$aligner/deduplicated" \
        "$sb/results/$aligner/alignments"
    printf '>chr1\nACGT\n' > "$sb/refs/FastaRef/reference.fa"
    printf 'chr1\t1000\t7\t60\t61\n' > "$sb/refs/FastaRef/reference.fa.fai"
    case "$mode" in
        both|dedup)
            printf 'DEDUP_BAM\n' > "$sb/results/$aligner/deduplicated/S1.markdup.sorted.bam"
            printf 'DEDUP_BAI\n' > "$sb/results/$aligner/deduplicated/S1.markdup.sorted.bam.bai"
            ;;
    esac
    case "$mode" in
        both|align)
            printf 'ALIGN_BAM\n' > "$sb/results/$aligner/alignments/S1.sorted.bam"
            printf 'ALIGN_BAI\n' > "$sb/results/$aligner/alignments/S1.sorted.bam.bai"
            ;;
    esac
}

p4_assert_bam_exact() {
    local log=$1 expected=$2 forbidden=$3 context=$4
    grep -qxF "BAM=$expected" "$log" \
        || { cat "$log" >&2; fail "$context did not select BAM $expected"; }
    if grep -qF -- "$forbidden" "$log"; then
        cat "$log" >&2
        fail "$context selected/referenced forbidden BAM path $forbidden"
    fi
}

p4_make_r8_mbias_stub() {
    make_stub "$1/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'RASTAIR %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${1:-}" != "mbias" ]; then
    echo "unexpected rastair subcommand: ${1:-}" >&2
    exit 1
fi
printf 'chr1\t10\t0\t1\t2\t3\t4\t5\t6\t7\n'
STUB
}

p4_make_r8_call_stub() {
    make_stub "$1/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'RASTAIR %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${1:-}" != "call" ]; then
    echo "unexpected rastair subcommand: ${1:-}" >&2
    exit 1
fi
printf 'chr1\t10\t+\t10\t10\t50.00\n'
STUB
}

p4_run_r8_mbias_case() {
    local name=$1 rule=$2 wf=$3 aligner=$4 mode=$5 expected=$6 forbidden=$7
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$TMPDIR_TEST/p4-$name.sh"
    local sb="$TMPDIR_TEST/p4-$name-sb"
    p4_bam_sb "$sb" "$aligner" "$mode"
    p4_make_r8_mbias_stub "$sb"
    printf 'stale mbias\n' > "$sb/results/rastair/mbias/S1.rastair_mbias.txt"
    : > "$sb/calls.log"
    if ! p3_run_shell "$sb" "$TMPDIR_TEST/p4-$name.sh" "$TMPDIR_TEST/p4-$name.log"; then
        cat "$TMPDIR_TEST/p4-$name.log" >&2
        fail "P4-4 rastair mbias case $name shell failed"
    fi
    local out="$sb/results/rastair/mbias/S1.rastair_mbias.txt"
    grep -qx $'chr1\t10\t0\t1\t2\t3\t4\t5\t6\t7' "$out" \
        || fail "P4-4 rastair mbias case $name published unexpected content"
    if grep -q 'stale mbias' "$out"; then
        fail "P4-4 rastair mbias case $name kept stale output"
    fi
    grep -qxF "RASTAIR mbias --threads 6 --fasta-file refs/FastaRef/reference.fa $expected" \
        "$sb/calls.log" \
        || { cat "$sb/calls.log" >&2; fail "P4-4 rastair mbias case $name did not invoke rastair on $expected"; }
    if grep -qF -- "$forbidden" "$sb/calls.log"; then
        cat "$sb/calls.log" >&2
        fail "P4-4 rastair mbias case $name referenced forbidden BAM $forbidden"
    fi
    p4_assert_scratch_clean "$sb" "P4-4 rastair mbias case $name"
}

p4_run_r8_call_case() {
    local name=$1 rule=$2 wf=$3 aligner=$4 mode=$5 expected=$6 forbidden=$7
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$TMPDIR_TEST/p4-$name.sh"
    local sb="$TMPDIR_TEST/p4-$name-sb"
    p4_bam_sb "$sb" "$aligner" "$mode"
    printf '1,2,3,4\n5,6,7,8\n' > "$sb/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
    p4_make_r8_call_stub "$sb"
    printf 'stale call\n' > "$sb/results/rastair/call/S1.rastair_call.txt"
    : > "$sb/calls.log"
    if ! p3_run_shell "$sb" "$TMPDIR_TEST/p4-$name.sh" "$TMPDIR_TEST/p4-$name.log"; then
        cat "$TMPDIR_TEST/p4-$name.log" >&2
        fail "P4-4 rastair call case $name shell failed"
    fi
    local out="$sb/results/rastair/call/S1.rastair_call.txt"
    grep -qx $'chr1\t10\t+\t10\t10\t50.00' "$out" \
        || fail "P4-4 rastair call case $name published unexpected numeric content"
    if grep -q 'stale call' "$out"; then
        fail "P4-4 rastair call case $name kept stale output"
    fi
    grep -qxF "RASTAIR call --threads 6 --nOT 1,2,3,4 --nOB 5,6,7,8 --fasta-file refs/FastaRef/reference.fa $expected" \
        "$sb/calls.log" \
        || { cat "$sb/calls.log" >&2; fail "P4-4 rastair call case $name did not invoke rastair on $expected with parsed trims"; }
    if grep -qF -- "$forbidden" "$sb/calls.log"; then
        cat "$sb/calls.log" >&2
        fail "P4-4 rastair call case $name referenced forbidden BAM $forbidden"
    fi
    p4_assert_scratch_clean "$sb" "P4-4 rastair call case $name"
}

# rastair 0.8 mbias: bwameth/bwamem/bwamem3 default dedup vs skip_deduplication/rrbs.
p4_make_variant .phase3-p4-r8-mb-bwameth-def.oxoflow aligner=bwameth taps=true
p4_make_variant .phase3-p4-r8-mb-bwameth-skip.oxoflow aligner=bwameth taps=true skip_deduplication=true
p4_make_variant .phase3-p4-r8-mb-bwameth-rrbs.oxoflow aligner=bwameth taps=true rrbs=true
p4_make_variant .phase3-p4-r8-mb-bwamem-def.oxoflow aligner=bwamem
p4_make_variant .phase3-p4-r8-mb-bwamem-skip.oxoflow aligner=bwamem skip_deduplication=true
p4_make_variant .phase3-p4-r8-mb-bwamem-rrbs.oxoflow aligner=bwamem rrbs=true
p4_make_variant .phase3-p4-r8-mb-bwamem3-def.oxoflow aligner=bwamem3 taps=true
p4_make_variant .phase3-p4-r8-mb-bwamem3-skip.oxoflow aligner=bwamem3 taps=true skip_deduplication=true
p4_make_variant .phase3-p4-r8-mb-bwamem3-rrbs.oxoflow aligner=bwamem3 taps=true rrbs=true
p4_run_r8_mbias_case r8mb-bwa-def rastair_mbias_bwameth .phase3-p4-r8-mb-bwameth-def.oxoflow \
    bwameth both results/bwameth/deduplicated/S1.markdup.sorted.bam results/bwameth/alignments/S1.sorted.bam
p4_run_r8_mbias_case r8mb-bwa-skip rastair_mbias_bwameth .phase3-p4-r8-mb-bwameth-skip.oxoflow \
    bwameth align results/bwameth/alignments/S1.sorted.bam results/bwameth/deduplicated/S1.markdup.sorted.bam
p4_run_r8_mbias_case r8mb-bwa-rrbs rastair_mbias_bwameth .phase3-p4-r8-mb-bwameth-rrbs.oxoflow \
    bwameth align results/bwameth/alignments/S1.sorted.bam results/bwameth/deduplicated/S1.markdup.sorted.bam
p4_run_r8_mbias_case r8mb-bwm-def rastair_mbias_bwamem .phase3-p4-r8-mb-bwamem-def.oxoflow \
    bwamem both results/bwamem/deduplicated/S1.markdup.sorted.bam results/bwamem/alignments/S1.sorted.bam
p4_run_r8_mbias_case r8mb-bwm-skip rastair_mbias_bwamem .phase3-p4-r8-mb-bwamem-skip.oxoflow \
    bwamem align results/bwamem/alignments/S1.sorted.bam results/bwamem/deduplicated/S1.markdup.sorted.bam
p4_run_r8_mbias_case r8mb-bwm-rrbs rastair_mbias_bwamem .phase3-p4-r8-mb-bwamem-rrbs.oxoflow \
    bwamem align results/bwamem/alignments/S1.sorted.bam results/bwamem/deduplicated/S1.markdup.sorted.bam
p4_run_r8_mbias_case r8mb-b3-def rastair_mbias_bwamem3 .phase3-p4-r8-mb-bwamem3-def.oxoflow \
    bwamem3 both results/bwamem3/deduplicated/S1.markdup.sorted.bam results/bwamem3/alignments/S1.sorted.bam
p4_run_r8_mbias_case r8mb-b3-skip rastair_mbias_bwamem3 .phase3-p4-r8-mb-bwamem3-skip.oxoflow \
    bwamem3 align results/bwamem3/alignments/S1.sorted.bam results/bwamem3/deduplicated/S1.markdup.sorted.bam
p4_run_r8_mbias_case r8mb-b3-rrbs rastair_mbias_bwamem3 .phase3-p4-r8-mb-bwamem3-rrbs.oxoflow \
    bwamem3 align results/bwamem3/alignments/S1.sorted.bam results/bwamem3/deduplicated/S1.markdup.sorted.bam

# rastair 0.8 call: same route matrix, numeric output + parsed trims.
p4_make_variant .phase3-p4-r8-call-bwameth-def.oxoflow aligner=bwameth taps=true
p4_make_variant .phase3-p4-r8-call-bwameth-skip.oxoflow aligner=bwameth taps=true skip_deduplication=true
p4_make_variant .phase3-p4-r8-call-bwameth-rrbs.oxoflow aligner=bwameth taps=true rrbs=true
p4_make_variant .phase3-p4-r8-call-bwamem-def.oxoflow aligner=bwamem
p4_make_variant .phase3-p4-r8-call-bwamem-skip.oxoflow aligner=bwamem skip_deduplication=true
p4_make_variant .phase3-p4-r8-call-bwamem-rrbs.oxoflow aligner=bwamem rrbs=true
p4_make_variant .phase3-p4-r8-call-bwamem3-def.oxoflow aligner=bwamem3 taps=true
p4_make_variant .phase3-p4-r8-call-bwamem3-skip.oxoflow aligner=bwamem3 taps=true skip_deduplication=true
p4_make_variant .phase3-p4-r8-call-bwamem3-rrbs.oxoflow aligner=bwamem3 taps=true rrbs=true
p4_run_r8_call_case r8call-bwa-def rastair_call_bwameth .phase3-p4-r8-call-bwameth-def.oxoflow \
    bwameth both results/bwameth/deduplicated/S1.markdup.sorted.bam results/bwameth/alignments/S1.sorted.bam
p4_run_r8_call_case r8call-bwa-skip rastair_call_bwameth .phase3-p4-r8-call-bwameth-skip.oxoflow \
    bwameth align results/bwameth/alignments/S1.sorted.bam results/bwameth/deduplicated/S1.markdup.sorted.bam
p4_run_r8_call_case r8call-bwa-rrbs rastair_call_bwameth .phase3-p4-r8-call-bwameth-rrbs.oxoflow \
    bwameth align results/bwameth/alignments/S1.sorted.bam results/bwameth/deduplicated/S1.markdup.sorted.bam
p4_run_r8_call_case r8call-bwm-def rastair_call_bwamem .phase3-p4-r8-call-bwamem-def.oxoflow \
    bwamem both results/bwamem/deduplicated/S1.markdup.sorted.bam results/bwamem/alignments/S1.sorted.bam
p4_run_r8_call_case r8call-bwm-skip rastair_call_bwamem .phase3-p4-r8-call-bwamem-skip.oxoflow \
    bwamem align results/bwamem/alignments/S1.sorted.bam results/bwamem/deduplicated/S1.markdup.sorted.bam
p4_run_r8_call_case r8call-bwm-rrbs rastair_call_bwamem .phase3-p4-r8-call-bwamem-rrbs.oxoflow \
    bwamem align results/bwamem/alignments/S1.sorted.bam results/bwamem/deduplicated/S1.markdup.sorted.bam
p4_run_r8_call_case r8call-b3-def rastair_call_bwamem3 .phase3-p4-r8-call-bwamem3-def.oxoflow \
    bwamem3 both results/bwamem3/deduplicated/S1.markdup.sorted.bam results/bwamem3/alignments/S1.sorted.bam
p4_run_r8_call_case r8call-b3-skip rastair_call_bwamem3 .phase3-p4-r8-call-bwamem3-skip.oxoflow \
    bwamem3 align results/bwamem3/alignments/S1.sorted.bam results/bwamem3/deduplicated/S1.markdup.sorted.bam
p4_run_r8_call_case r8call-b3-rrbs rastair_call_bwamem3 .phase3-p4-r8-call-bwamem3-rrbs.oxoflow \
    bwamem3 align results/bwamem3/alignments/S1.sorted.bam results/bwamem3/deduplicated/S1.markdup.sorted.bam

# Dry-run route plan checks for the bwameth/bwamem/bwamem3 matrices.
for plan_spec in \
    ".phase3-p4-r8-mb-bwameth-def.oxoflow:rastair_mbias_bwameth:bwameth-default" \
    ".phase3-p4-r8-mb-bwameth-skip.oxoflow:rastair_mbias_bwameth:bwameth-skip" \
    ".phase3-p4-r8-mb-bwameth-rrbs.oxoflow:rastair_mbias_bwameth:bwameth-rrbs" \
    ".phase3-p4-r8-mb-bwamem-def.oxoflow:rastair_mbias_bwamem:bwamem-default" \
    ".phase3-p4-r8-mb-bwamem-skip.oxoflow:rastair_mbias_bwamem:bwamem-skip" \
    ".phase3-p4-r8-mb-bwamem-rrbs.oxoflow:rastair_mbias_bwamem:bwamem-rrbs" \
    ".phase3-p4-r8-mb-bwamem3-def.oxoflow:rastair_mbias_bwamem3:bwamem3-default" \
    ".phase3-p4-r8-mb-bwamem3-skip.oxoflow:rastair_mbias_bwamem3:bwamem3-skip" \
    ".phase3-p4-r8-mb-bwamem3-rrbs.oxoflow:rastair_mbias_bwamem3:bwamem3-rrbs" \
    ".phase3-p4-r8-call-bwameth-def.oxoflow:rastair_call_bwameth:bwameth-call-default" \
    ".phase3-p4-r8-call-bwameth-skip.oxoflow:rastair_call_bwameth:bwameth-call-skip" \
    ".phase3-p4-r8-call-bwameth-rrbs.oxoflow:rastair_call_bwameth:bwameth-call-rrbs" \
    ".phase3-p4-r8-call-bwamem-def.oxoflow:rastair_call_bwamem:bwamem-call-default" \
    ".phase3-p4-r8-call-bwamem-skip.oxoflow:rastair_call_bwamem:bwamem-call-skip" \
    ".phase3-p4-r8-call-bwamem-rrbs.oxoflow:rastair_call_bwamem:bwamem-call-rrbs" \
    ".phase3-p4-r8-call-bwamem3-def.oxoflow:rastair_call_bwamem3:bwamem3-call-default" \
    ".phase3-p4-r8-call-bwamem3-skip.oxoflow:rastair_call_bwamem3:bwamem3-call-skip" \
    ".phase3-p4-r8-call-bwamem3-rrbs.oxoflow:rastair_call_bwamem3:bwamem3-call-rrbs"; do
    wf=${plan_spec%%:*}
    rest=${plan_spec#*:}
    rule=${rest%%:*}
    label=${rest#*:}
    plan="$TMPDIR_TEST/p4-plan-$label.txt"
    p3_dryrun "$plan" "$wf"
    p3_assert_on "$plan" "$rule" "P4-4 $label does not plan $rule"
    case "$label" in
        bwameth-skip|bwameth-rrbs|bwameth-call-skip|bwameth-call-rrbs)
            p3_assert_on "$plan" bwa_stage_skipdedup "P4-4 $label does not plan bwa_stage_skipdedup"
            p3_assert_off "$plan" picard_markduplicates "P4-4 $label wrongly plans Picard MarkDuplicates"
            ;;
        bwameth-default|bwameth-call-default)
            p3_assert_on "$plan" picard_markduplicates "P4-4 $label does not plan Picard MarkDuplicates"
            p3_assert_off "$plan" bwa_stage_skipdedup "P4-4 $label wrongly plans bwa_stage_skipdedup"
            ;;
        bwamem-skip|bwamem-rrbs|bwamem-call-skip|bwamem-call-rrbs)
            p3_assert_on "$plan" bwa_stage_skipdedup "P4-4 $label does not plan bwa_stage_skipdedup"
            p3_assert_off "$plan" picard_markduplicates_bwamem "P4-4 $label wrongly plans Picard MarkDuplicates"
            ;;
        bwamem-default|bwamem-call-default)
            p3_assert_on "$plan" picard_markduplicates_bwamem "P4-4 $label does not plan Picard MarkDuplicates"
            p3_assert_off "$plan" bwa_stage_skipdedup "P4-4 $label wrongly plans bwa_stage_skipdedup"
            ;;
        bwamem3-default|bwamem3-call-default)
            p3_assert_on "$plan" mako "P4-4 $label does not plan mako canonical BAM"
            p3_assert_off "$plan" bwa_stage_skipdedup "P4-4 $label wrongly plans bwa_stage_skipdedup"
            ;;
        bwamem3-skip|bwamem3-rrbs|bwamem3-call-skip|bwamem3-call-rrbs)
            p3_assert_off "$plan" bwa_stage_skipdedup "P4-4 $label wrongly plans bwa_stage_skipdedup"
            p3_assert_off "$plan" dupblaster "P4-4 $label wrongly plans dupblaster"
            ;;
    esac
done

# rastair 2 mbias: private scratch, cutoffs/HTML content, dedup preference and
# alignment fallback for all three aligners across dedup/skip/rrbs variants.
p4_make_rastair2_mbias_stub() {
    make_stub "$1/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'RASTAIR %s\n' "$*" >> "${STUB_LOG:?}"
sub=${1:-}
shift
case "$sub" in
    per-read)
        bed=""
        args=("$@")
        bam="${args[$((${#args[@]} - 1))]}"
        for ((i = 0; i < ${#args[@]}; i++)); do
            [ "${args[$i]}" = "--bed" ] && bed=${args[$((i + 1))]}
        done
        printf 'BAM=%s\n' "$bam" >> "${STUB_LOG:?}"
        printf 'chr1\t0\t1\t0\t0\t0\t0\t0\t0\t3\n' | gzip > "$bed"
        ;;
    mbias)
        printf '<html><body>mbias plot</body></html>\n' > qc_report.html
        printf '10,10,0,0,0,0\n20,20,0,0,0,0\n' > chr1_cutoffs.txt
        ;;
    *)
        echo "unexpected rastair subcommand: $sub" >&2
        exit 1
        ;;
esac
STUB
}

p4_run_r2_mbias_case() {
    local name=$1 rule=$2 wf=$3 aligner=$4 mode=$5 expected=$6 forbidden=$7
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$TMPDIR_TEST/p4-$name.sh"
    local sb="$TMPDIR_TEST/p4-$name-sb"
    p4_bam_sb "$sb" "$aligner" "$mode"
    mkdir -p "$sb/bin"
    cp -R "$P4_ROOT/bin/." "$sb/bin/"
    p4_make_rastair2_mbias_stub "$sb"
    local html="$sb/results/rastair2/mbias/S1.mbias.html"
    local cut="$sb/results/rastair2/mbias/S1.cutoffs.txt"
    printf 'stale html\n' > "$html"
    printf 'stale cut\n' > "$cut"
    : > "$sb/calls.log"
    if ! p3_run_shell "$sb" "$TMPDIR_TEST/p4-$name.sh" "$TMPDIR_TEST/p4-$name.log"; then
        cat "$TMPDIR_TEST/p4-$name.log" >&2
        fail "P4-4 rastair2 mbias case $name shell failed"
    fi
    grep -q 'mbias plot' "$html" && ! grep -q stale "$html" \
        || fail "P4-4 rastair2 mbias case $name did not replace the stale HTML"
    [ "$(head -n 1 "$cut")" = '10,10,0,0,0,0' ] \
        || fail "P4-4 rastair2 mbias case $name published unexpected cutoffs"
    [ "$(sed -n 2p "$cut")" = '20,20,0,0,0,0' ] \
        || fail "P4-4 rastair2 mbias case $name published unexpected OB cutoffs"
    p4_assert_bam_exact "$sb/calls.log" "$expected" "$forbidden" "P4-4 rastair2 mbias case $name"
    p4_assert_scratch_clean "$sb" "P4-4 rastair2 mbias case $name"
}

p4_make_variant .phase3-p4-r2mb-bwameth-def.oxoflow aligner=bwameth taps=true taps_caller=rastair2 \
    accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwameth-skip.oxoflow aligner=bwameth taps=true taps_caller=rastair2 \
    skip_deduplication=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwameth-rrbs.oxoflow aligner=bwameth taps=true taps_caller=rastair2 \
    rrbs=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwamem-def.oxoflow aligner=bwamem taps_caller=rastair2 \
    accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwamem-skip.oxoflow aligner=bwamem taps_caller=rastair2 \
    skip_deduplication=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwamem-rrbs.oxoflow aligner=bwamem taps_caller=rastair2 \
    rrbs=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwamem3-def.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwamem3-skip.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    skip_deduplication=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2mb-bwamem3-rrbs.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 \
    rrbs=true accept_rastair2_license=true
for spec in \
    "r2mb-bwa-def:rastair2_mbias_bwameth:.phase3-p4-r2mb-bwameth-def.oxoflow:bwameth:both:results/bwameth/deduplicated/S1.markdup.sorted.bam:results/bwameth/alignments/S1.sorted.bam" \
    "r2mb-bwa-skip:rastair2_mbias_bwameth:.phase3-p4-r2mb-bwameth-skip.oxoflow:bwameth:align:results/bwameth/alignments/S1.sorted.bam:results/bwameth/deduplicated/S1.markdup.sorted.bam" \
    "r2mb-bwa-rrbs:rastair2_mbias_bwameth:.phase3-p4-r2mb-bwameth-rrbs.oxoflow:bwameth:align:results/bwameth/alignments/S1.sorted.bam:results/bwameth/deduplicated/S1.markdup.sorted.bam" \
    "r2mb-bwm-def:rastair2_mbias_bwamem:.phase3-p4-r2mb-bwamem-def.oxoflow:bwamem:both:results/bwamem/deduplicated/S1.markdup.sorted.bam:results/bwamem/alignments/S1.sorted.bam" \
    "r2mb-bwm-skip:rastair2_mbias_bwamem:.phase3-p4-r2mb-bwamem-skip.oxoflow:bwamem:align:results/bwamem/alignments/S1.sorted.bam:results/bwamem/deduplicated/S1.markdup.sorted.bam" \
    "r2mb-bwm-rrbs:rastair2_mbias_bwamem:.phase3-p4-r2mb-bwamem-rrbs.oxoflow:bwamem:align:results/bwamem/alignments/S1.sorted.bam:results/bwamem/deduplicated/S1.markdup.sorted.bam" \
    "r2mb-b3-def:rastair2_mbias_bwamem3:.phase3-p4-r2mb-bwamem3-def.oxoflow:bwamem3:both:results/bwamem3/deduplicated/S1.markdup.sorted.bam:results/bwamem3/alignments/S1.sorted.bam" \
    "r2mb-b3-skip:rastair2_mbias_bwamem3:.phase3-p4-r2mb-bwamem3-skip.oxoflow:bwamem3:align:results/bwamem3/alignments/S1.sorted.bam:results/bwamem3/deduplicated/S1.markdup.sorted.bam" \
    "r2mb-b3-rrbs:rastair2_mbias_bwamem3:.phase3-p4-r2mb-bwamem3-rrbs.oxoflow:bwamem3:align:results/bwamem3/alignments/S1.sorted.bam:results/bwamem3/deduplicated/S1.markdup.sorted.bam"; do
    IFS=: read -r name rule wf aligner mode expected forbidden <<< "$spec"
    p4_run_r2_mbias_case "$name" "$rule" "$wf" "$aligner" "$mode" "$expected" "$forbidden"
done

# rastair 2 call: all three aligners, dedup/skip/rrbs input selection and
# numeric/content output checks.
p4_make_rastair2_call_stub() {
    make_stub "$1/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'RASTAIR %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${1:-}" != "call" ]; then
    echo "unexpected rastair subcommand: ${1:-}" >&2
    exit 1
fi
args=("$@")
bam="${args[$((${#args[@]} - 1))]}"
vcf=""
bed=""
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--vcf" ] && vcf=${args[$((i + 1))]}
    [ "${args[$i]}" = "--bed" ] && bed=${args[$((i + 1))]}
done
[ -n "$vcf" ] && [ -n "$bed" ] || { echo "missing --vcf/--bed" >&2; exit 1; }
printf 'BAM=%s\n' "$bam" >> "${STUB_LOG:?}"
printf 'chr1\t10\t.\tC\tT\t50\tPASS\t.\n' | gzip > "$vcf"
printf 'chr1\t10\t11\t+\t10\t10\n' | gzip > "$bed"
# rastair call declares both the VCF and BED indexes; the shell runs tabix on
# the VCF and expects the BED index from rastair, as upstream does.
printf 'TBI\n' > "$bed.tbi"
STUB
    make_stub "$1/stubs/tabix" <<'STUB'
#!/usr/bin/env bash
printf 'TABIX %s\n' "$*" >> "${STUB_LOG:?}"
args=("$@")
f="${args[$((${#args[@]} - 1))]}"
printf 'TBI\n' > "$f.tbi"
STUB
}

p4_run_r2_call_case() {
    local name=$1 rule=$2 wf=$3 aligner=$4 mode=$5 expected=$6 forbidden=$7
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$TMPDIR_TEST/p4-$name.sh"
    local sb="$TMPDIR_TEST/p4-$name-sb"
    p4_bam_sb "$sb" "$aligner" "$mode"
    printf '10,10,0,0,0,0\n20,20,0,0,0,0\n' > "$sb/results/rastair2/mbias/S1.cutoffs.txt"
    p4_make_rastair2_call_stub "$sb"
    local outdir="$sb/results/rastair2/call"
    for ext in vcf.gz vcf.gz.tbi bed.gz bed.gz.tbi; do
        printf 'stale %s\n' "$ext" > "$outdir/S1.$ext"
    done
    : > "$sb/calls.log"
    if ! p3_run_shell "$sb" "$TMPDIR_TEST/p4-$name.sh" "$TMPDIR_TEST/p4-$name.log"; then
        cat "$TMPDIR_TEST/p4-$name.log" >&2
        fail "P4-4 rastair2 call case $name shell failed"
    fi
    for ext in vcf.gz vcf.gz.tbi bed.gz bed.gz.tbi; do
        [ -s "$outdir/S1.$ext" ] || fail "P4-4 rastair2 call case $name missing $ext"
        if grep -q "stale $ext" "$outdir/S1.$ext" 2>/dev/null; then
            fail "P4-4 rastair2 call case $name kept stale $ext"
        fi
    done
    gzip -dc "$outdir/S1.vcf.gz" | grep -q $'chr1\t10\t.\tC\tT\t50\tPASS' \
        || fail "P4-4 rastair2 call case $name VCF content wrong"
    gzip -dc "$outdir/S1.bed.gz" | grep -q $'chr1\t10\t11\t+\t10\t10' \
        || fail "P4-4 rastair2 call case $name BED content wrong"
    grep -qxF 'TABIX -p vcf' "$sb/calls.log" \
        || grep -q '^TABIX -p vcf ' "$sb/calls.log" \
        || { cat "$sb/calls.log" >&2; fail "P4-4 rastair2 call case $name did not index the VCF"; }
    grep -qF -- '--cpgs-only' "$sb/calls.log" \
        || { cat "$sb/calls.log" >&2; fail "P4-4 rastair2 call case $name lost --cpgs-only"; }
    grep -qF -- '--nOT 10,10,0,0,0,0 --nOB 20,20,0,0,0,0' "$sb/calls.log" \
        || { cat "$sb/calls.log" >&2; fail "P4-4 rastair2 call case $name did not pass the cutoffs trims"; }
    grep -qF -- "--fasta-file refs/FastaRef/reference.fa" "$sb/calls.log" \
        || { cat "$sb/calls.log" >&2; fail "P4-4 rastair2 call case $name lost the reference"; }
    p4_assert_bam_exact "$sb/calls.log" "$expected" "$forbidden" "P4-4 rastair2 call case $name"
    p4_assert_scratch_clean "$sb" "P4-4 rastair2 call case $name"
}

p4_make_variant .phase3-p4-r2call-bwameth-def.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwameth-skip.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 skip_deduplication=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwameth-rrbs.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 rrbs=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwamem-def.oxoflow aligner=bwamem \
    taps_caller=rastair2 accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwamem-skip.oxoflow aligner=bwamem \
    taps_caller=rastair2 skip_deduplication=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwamem-rrbs.oxoflow aligner=bwamem \
    taps_caller=rastair2 rrbs=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwamem3-def.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwamem3-skip.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 skip_deduplication=true accept_rastair2_license=true
p4_make_variant .phase3-p4-r2call-bwamem3-rrbs.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 rrbs=true accept_rastair2_license=true
for spec in \
    "r2call-bwa-def:rastair2_call:.phase3-p4-r2call-bwameth-def.oxoflow:bwameth:both:results/bwameth/deduplicated/S1.markdup.sorted.bam:results/bwameth/alignments/S1.sorted.bam" \
    "r2call-bwa-skip:rastair2_call:.phase3-p4-r2call-bwameth-skip.oxoflow:bwameth:align:results/bwameth/alignments/S1.sorted.bam:results/bwameth/deduplicated/S1.markdup.sorted.bam" \
    "r2call-bwa-rrbs:rastair2_call:.phase3-p4-r2call-bwameth-rrbs.oxoflow:bwameth:align:results/bwameth/alignments/S1.sorted.bam:results/bwameth/deduplicated/S1.markdup.sorted.bam" \
    "r2call-bwm-def:rastair2_call:.phase3-p4-r2call-bwamem-def.oxoflow:bwamem:both:results/bwamem/deduplicated/S1.markdup.sorted.bam:results/bwamem/alignments/S1.sorted.bam" \
    "r2call-bwm-skip:rastair2_call:.phase3-p4-r2call-bwamem-skip.oxoflow:bwamem:align:results/bwamem/alignments/S1.sorted.bam:results/bwamem/deduplicated/S1.markdup.sorted.bam" \
    "r2call-bwm-rrbs:rastair2_call:.phase3-p4-r2call-bwamem-rrbs.oxoflow:bwamem:align:results/bwamem/alignments/S1.sorted.bam:results/bwamem/deduplicated/S1.markdup.sorted.bam" \
    "r2call-b3-def:rastair2_call:.phase3-p4-r2call-bwamem3-def.oxoflow:bwamem3:both:results/bwamem3/deduplicated/S1.markdup.sorted.bam:results/bwamem3/alignments/S1.sorted.bam" \
    "r2call-b3-skip:rastair2_call:.phase3-p4-r2call-bwamem3-skip.oxoflow:bwamem3:align:results/bwamem3/alignments/S1.sorted.bam:results/bwamem3/deduplicated/S1.markdup.sorted.bam" \
    "r2call-b3-rrbs:rastair2_call:.phase3-p4-r2call-bwamem3-rrbs.oxoflow:bwamem3:align:results/bwamem3/alignments/S1.sorted.bam:results/bwamem3/deduplicated/S1.markdup.sorted.bam"; do
    IFS=: read -r name rule wf aligner mode expected forbidden <<< "$spec"
    p4_run_r2_call_case "$name" "$rule" "$wf" "$aligner" "$mode" "$expected" "$forbidden"
done

# Failure injection: missing BAM/BAI on all routes fails closed, clears stale
# outputs and reports the expected error.
p4_r2_call_expect_missing() {
    local name=$1 wf=$2 aligner=$3 expected=$4
    expanded_instance rastair2_call rastair2_call_cohort_S1 "$wf" "$TMPDIR_TEST/p4-$name.sh"
    local sb="$TMPDIR_TEST/p4-$name-sb"
    p4_bam_sb "$sb" "$aligner" none
    printf '10,10,0,0,0,0\n20,20,0,0,0,0\n' > "$sb/results/rastair2/mbias/S1.cutoffs.txt"
    p4_make_rastair2_call_stub "$sb"
    local outdir="$sb/results/rastair2/call"
    for ext in vcf.gz vcf.gz.tbi bed.gz bed.gz.tbi; do
        printf 'stale %s\n' "$ext" > "$outdir/S1.$ext"
    done
    if p3_run_shell "$sb" "$TMPDIR_TEST/p4-$name.sh" "$TMPDIR_TEST/p4-$name.log"; then
        fail "P4-4 rastair2 call $name accepted missing BAM/BAI"
    fi
    grep -qF -- "$expected" "$TMPDIR_TEST/p4-$name.log" \
        || { cat "$TMPDIR_TEST/p4-$name.log" >&2; fail "P4-4 rastair2 call $name error lacks: $expected"; }
    for ext in vcf.gz vcf.gz.tbi bed.gz bed.gz.tbi; do
        [ ! -e "$outdir/S1.$ext" ] \
            || fail "P4-4 rastair2 call $name left stale $ext after missing BAM/BAI"
    done
    p4_assert_scratch_clean "$sb" "P4-4 rastair2 call $name"
}
p4_r2_call_expect_missing r2call-miss-bwa .phase3-p4-r2call-bwameth-def.oxoflow bwameth \
    'no final BAM/BAI for sample S1 on the rastair2 route'
p4_r2_call_expect_missing r2call-miss-bwm .phase3-p4-r2call-bwamem-def.oxoflow bwamem \
    'no final BAM/BAI for sample S1 on the rastair2 route'
p4_r2_call_expect_missing r2call-miss-b3 .phase3-p4-r2call-bwamem3-def.oxoflow bwamem3 \
    'no final BAM/BAI for sample S1 on the rastair2 route'

# rastair 0.8 missing-BAM errors for bwameth/bwamem/bwamem3 mbias/call.
p4_r8_expect_missing() {
    local name=$1 rule=$2 wf=$3 aligner=$4 kind=$5 expected=$6
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$TMPDIR_TEST/p4-$name.sh"
    local sb="$TMPDIR_TEST/p4-$name-sb"
    p4_bam_sb "$sb" "$aligner" none
    if [ "$kind" = mbias ]; then
        p4_make_r8_mbias_stub "$sb"
        printf 'stale\n' > "$sb/results/rastair/mbias/S1.rastair_mbias.txt"
    else
        printf '1,2,3,4\n5,6,7,8\n' > "$sb/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
        p4_make_r8_call_stub "$sb"
        printf 'stale\n' > "$sb/results/rastair/call/S1.rastair_call.txt"
    fi
    if p3_run_shell "$sb" "$TMPDIR_TEST/p4-$name.sh" "$TMPDIR_TEST/p4-$name.log"; then
        fail "P4-4 rastair $kind $name accepted a missing BAM"
    fi
    grep -qF -- "$expected" "$TMPDIR_TEST/p4-$name.log" \
        || { cat "$TMPDIR_TEST/p4-$name.log" >&2; fail "P4-4 rastair $kind $name error lacks: $expected"; }
    if [ "$kind" = mbias ]; then
        [ ! -e "$sb/results/rastair/mbias/S1.rastair_mbias.txt" ] \
            || fail "P4-4 rastair mbias $name left stale output after missing BAM"
    else
        [ ! -e "$sb/results/rastair/call/S1.rastair_call.txt" ] \
            || fail "P4-4 rastair call $name left stale output after missing BAM"
    fi
    p4_assert_scratch_clean "$sb" "P4-4 rastair $kind $name"
}
p4_r8_expect_missing r8mb-miss-bwa rastair_mbias_bwameth .phase3-p4-r8-mb-bwameth-skip.oxoflow \
    bwameth mbias 'no bwameth BAM found'
p4_r8_expect_missing r8mb-miss-bwm rastair_mbias_bwamem .phase3-p4-r8-mb-bwamem-skip.oxoflow \
    bwamem mbias 'no bwamem BAM found'
p4_r8_expect_missing r8mb-miss-b3 rastair_mbias_bwamem3 .phase3-p4-r8-mb-bwamem3-skip.oxoflow \
    bwamem3 mbias 'no bwamem3 BAM found'
p4_r8_expect_missing r8call-miss-bwa rastair_call_bwameth .phase3-p4-r8-call-bwameth-skip.oxoflow \
    bwameth call 'no bwameth BAM found'
p4_r8_expect_missing r8call-miss-bwm rastair_call_bwamem .phase3-p4-r8-call-bwamem-skip.oxoflow \
    bwamem call 'no bwamem BAM found'
p4_r8_expect_missing r8call-miss-b3 rastair_call_bwamem3 .phase3-p4-r8-call-bwamem3-skip.oxoflow \
    bwamem3 call 'no bwamem3 BAM found'

p4_r2_mbias_expect_missing() {
    local name=$1 wf=$2 aligner=$3 expected=$4
    local rule="rastair2_mbias_$aligner"
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$TMPDIR_TEST/p4-$name.sh"
    local sb="$TMPDIR_TEST/p4-$name-sb"
    p4_bam_sb "$sb" "$aligner" none
    mkdir -p "$sb/bin"
    cp -R "$P4_ROOT/bin/." "$sb/bin/"
    p4_make_rastair2_mbias_stub "$sb"
    printf 'stale\n' > "$sb/results/rastair2/mbias/S1.mbias.html"
    printf 'stale\n' > "$sb/results/rastair2/mbias/S1.cutoffs.txt"
    if p3_run_shell "$sb" "$TMPDIR_TEST/p4-$name.sh" "$TMPDIR_TEST/p4-$name.log"; then
        fail "P4-4 rastair2 mbias $name accepted a missing BAM"
    fi
    grep -qF -- "$expected" "$TMPDIR_TEST/p4-$name.log" \
        || { cat "$TMPDIR_TEST/p4-$name.log" >&2; fail "P4-4 rastair2 mbias $name error lacks: $expected"; }
    [ ! -e "$sb/results/rastair2/mbias/S1.mbias.html" ] \
        && [ ! -e "$sb/results/rastair2/mbias/S1.cutoffs.txt" ] \
        || fail "P4-4 rastair2 mbias $name left stale outputs after missing BAM"
    p4_assert_scratch_clean "$sb" "P4-4 rastair2 mbias $name"
}
p4_r2_mbias_expect_missing r2mb-miss-bwa .phase3-p4-r2mb-bwameth-def.oxoflow bwameth \
    'no bwameth BAM found'
p4_r2_mbias_expect_missing r2mb-miss-bwm .phase3-p4-r2mb-bwamem-def.oxoflow bwamem \
    'no bwamem BAM found'
p4_r2_mbias_expect_missing r2mb-miss-b3 .phase3-p4-r2mb-bwamem3-def.oxoflow bwamem3 \
    'no bwamem3 BAM found'

# Mutation self-tests: removing each alignment fallback must make the
# alignments-only fixture fail (proving the executed tests cover the fix).
p4_fallback_mutation_case() {
    local name=$1 base_wf=$2 old=$3 label=$4 rule=$5 aligner=$6 kind=$7 expected=$8
    local mut_wf=".phase3-p4-mut-$name.oxoflow"
    p4_mutate_file "$base_wf" "$mut_wf" "$old" ': # mutation: alignment fallback removed' "$label"
    expanded_instance "$rule" "${rule}_cohort_S1" "$mut_wf" "$TMPDIR_TEST/p4-mut-$name.sh"
    local sb="$TMPDIR_TEST/p4-mut-$name-sb"
    p4_bam_sb "$sb" "$aligner" align
    case "$rule" in
        rastair_mbias_*)
            p4_make_r8_mbias_stub "$sb"
            ;;
        rastair_call_*)
            printf '1,2,3,4\n5,6,7,8\n' > "$sb/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
            p4_make_r8_call_stub "$sb"
            ;;
        rastair2_mbias_*)
            mkdir -p "$sb/bin"
            cp -R "$P4_ROOT/bin/." "$sb/bin/"
            p4_make_rastair2_mbias_stub "$sb"
            ;;
        rastair2_call)
            printf '10,10,0,0,0,0\n20,20,0,0,0,0\n' > "$sb/results/rastair2/mbias/S1.cutoffs.txt"
            p4_make_rastair2_call_stub "$sb"
            ;;
    esac
    if p3_run_shell "$sb" "$TMPDIR_TEST/p4-mut-$name.sh" "$TMPDIR_TEST/p4-mut-$name.log"; then
        fail "P4-4 mutation self-test $name: removing the alignment fallback still succeeded"
    fi
    grep -qF -- "$expected" "$TMPDIR_TEST/p4-mut-$name.log" \
        || { cat "$TMPDIR_TEST/p4-mut-$name.log" >&2; fail "P4-4 mutation self-test $name failed without expected error: $expected"; }
    p4_assert_scratch_clean "$sb" "P4-4 mutation $name"
}

p4_fallback_mutation_case r8mb-bwa .phase3-p4-r8-mb-bwameth-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[4]}"; fi' 'rastair_mbias_bwameth fallback' \
    rastair_mbias_bwameth bwameth mbias 'no bwameth BAM found'
p4_fallback_mutation_case r8mb-bwm .phase3-p4-r8-mb-bwamem-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[4]}"; fi' 'rastair_mbias_bwamem fallback' \
    rastair_mbias_bwamem bwamem mbias 'no bwamem BAM found'
p4_fallback_mutation_case r8mb-b3 .phase3-p4-r8-mb-bwamem3-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[2]}"; fi' 'rastair_mbias_bwamem3 fallback' \
    rastair_mbias_bwamem3 bwamem3 mbias 'no bwamem3 BAM found'
p4_fallback_mutation_case r8call-bwa .phase3-p4-r8-call-bwameth-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[3]}"; fi' 'rastair_call_bwameth fallback' \
    rastair_call_bwameth bwameth call 'no bwameth BAM found'
p4_fallback_mutation_case r8call-bwm .phase3-p4-r8-call-bwamem-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[3]}"; fi' 'rastair_call_bwamem fallback' \
    rastair_call_bwamem bwamem call 'no bwamem BAM found'
p4_fallback_mutation_case r8call-b3 .phase3-p4-r8-call-bwamem3-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[2]}"; fi' 'rastair_call_bwamem3 fallback' \
    rastair_call_bwamem3 bwamem3 call 'no bwamem3 BAM found'
p4_fallback_mutation_case r2mb-bwa .phase3-p4-r2mb-bwameth-def.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[4]}"; fi' 'rastair2_mbias_bwameth fallback' \
    rastair2_mbias_bwameth bwameth mbias 'no bwameth BAM found'
p4_fallback_mutation_case r2mb-bwm .phase3-p4-r2mb-bwamem-def.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[4]}"; fi' 'rastair2_mbias_bwamem fallback' \
    rastair2_mbias_bwamem bwamem mbias 'no bwamem BAM found'
p4_fallback_mutation_case r2mb-b3 .phase3-p4-r2mb-bwamem3-def.oxoflow \
    'if [ ! -f "$bam" ]; then
    bam="{input[2]}"
fi' 'rastair2_mbias_bwamem3 fallback' \
    rastair2_mbias_bwamem3 bwamem3 mbias 'no bwamem3 BAM found'
p4_fallback_mutation_case r2call-bwa .phase3-p4-r2call-bwameth-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[11]}"; bai="{input[12]}"; fi' 'rastair2_call bwameth fallback' \
    rastair2_call bwameth call 'no final BAM/BAI for sample S1 on the rastair2 route'
p4_fallback_mutation_case r2call-bwm .phase3-p4-r2call-bwamem-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[13]}"; bai="{input[14]}"; fi' 'rastair2_call bwamem fallback' \
    rastair2_call bwamem call 'no final BAM/BAI for sample S1 on the rastair2 route'
p4_fallback_mutation_case r2call-b3 .phase3-p4-r2call-bwamem3-skip.oxoflow \
    'if [ ! -f "$bam" ]; then bam="{input[6]}"; bai="{input[7]}"; fi' 'rastair2_call bwamem3 fallback' \
    rastair2_call bwamem3 call 'no final BAM/BAI for sample S1 on the rastair2 route'
