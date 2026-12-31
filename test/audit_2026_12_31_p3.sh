#!/usr/bin/env bash
# Audit 2026-12-31 P3 findings for oxo-flow-methylseq.
#
# Sourced by test/run.sh after the shared helpers and the earlier audit
# suites. Covers:
#   M-P3-1: dupblaster predicate includes !with_umi in config_guard and rules.
#   M-P3-2: control_fasta / control_reads fail-warn semantics match upstream,
#           plus effective gating of the summary and control rules.
#   M-P3-3: MultiQC Trim Galore/FastQC config module_order matches upstream.
#   M-P3-4: rastair 0.8/2 and bcftools_stats rules are strict, scratch-isolated
#           and fail closed, with stale clearing and output validation.
#   M-P3-5: static multiqc_versions matches upstream 5.0.0 emissions.
#   #6:     meth_cutoff Groovy truthiness (0/empty mean no --cutoff flag).
# Every finding has executed branch tests, failure injection and mutation
# self-tests.

TMPDIR_TEST=$(cd "$TMPDIR_TEST" && pwd)
P3_ROOT=$PWD

p3_make_variant() {
    local out=$1
    shift
    make_variant "$out" "$@"
}

p3_run_shell() {
    local sb=$1 shell=$2 log=$3
    shift 3
    ( cd "$sb" && env TMPDIR="$sb/tmp" PATH="$sb/stubs:$PATH" \
        STUB_LOG="$sb/calls.log" "$@" bash "$shell" ) > "$log" 2>&1
}

p3_assert_scratch_clean() {
    local sb=$1 context=$2
    if [ -n "$(find "$sb/tmp" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        find "$sb/tmp" -mindepth 1 -maxdepth 3 -print >&2
        fail "$context leaked scratch files under TMPDIR"
    fi
}

p3_guard_shell() {
    local wf=$1 name=$2
    shift 2
    local shell="$TMPDIR_TEST/p3-guard-$name.sh"
    local sb="$TMPDIR_TEST/p3-guard-$name-sb"
    expanded_to config_guard "$wf" "$shell" 2>/dev/null
    mkdir -p "$sb/stubs" "$sb/tmp"
    bc_run_shell "$sb" "$shell" "$TMPDIR_TEST/p3-guard-$name.log" "$@"
}

p3_guard_ok() {
    local name=$1 wf=$2 expected=$3
    shift 3
    if ! p3_guard_shell "$wf" "$name" "$@"; then
        cat "$TMPDIR_TEST/p3-guard-$name.log" >&2
        fail "config_guard rejected valid case $name"
    fi
    if [ -n "$expected" ]; then
        grep '^warning: ' "$TMPDIR_TEST/p3-guard-$name.log" | grep -qF -- "$expected" \
            || { cat "$TMPDIR_TEST/p3-guard-$name.log" >&2; fail "config_guard emitted warning for $name lacks: $expected"; }
    fi
}

p3_guard_nowarn() {
    local name=$1 wf=$2 forbidden=$3
    if ! p3_guard_shell "$wf" "$name"; then
        cat "$TMPDIR_TEST/p3-guard-$name.log" >&2
        fail "config_guard rejected valid case $name"
    fi
    if grep '^warning: ' "$TMPDIR_TEST/p3-guard-$name.log" | grep -qF -- "$forbidden"; then
        cat "$TMPDIR_TEST/p3-guard-$name.log" >&2
        fail "config_guard emitted unexpected warning for $name: $forbidden"
    fi
}

p3_guard_fail() {
    local name=$1 wf=$2 expected=$3
    if p3_guard_shell "$wf" "$name"; then
        cat "$TMPDIR_TEST/p3-guard-$name.log" >&2
        fail "config_guard accepted invalid case $name"
    fi
    grep '^error: ' "$TMPDIR_TEST/p3-guard-$name.log" | grep -qF -- "$expected" \
        || { cat "$TMPDIR_TEST/p3-guard-$name.log" >&2; fail "config_guard failure for $name lacks: $expected"; }
}

p3_dryrun() {
    local out=$1 wf=$2
    shift 2
    if ! "$OXO" dry-run "$wf" --samples first:1 "$@" > "$out" 2>&1; then
        cat "$out" >&2
        fail "P3 dry-run failed: $wf $*"
    fi
}

p3_assert_off() {
    local plan=$1 rule=$2 message=$3
    if plan_rule_state "$plan" "$rule" "run:"; then
        fail "$message"
    fi
    if [ "$ENGINE_OPTIONAL_ANY_SKIP" = 1 ] && is_optional_any_rule "$rule" \
        && plan_rule_state "$plan" "$rule" "skip: optional inputs missing\]"; then
        fail "$message"
    fi
}

p3_assert_on() {
    local plan=$1 rule=$2 message=$3
    if ! plan_rule_ran_or_optional_boundary "$plan" "$rule"; then
        fail "$message (not planned to run)"
    fi
}

# ---------------------------------------------------------------------------
echo "==> M-P3-1 config_guard dedup predicate/warnings incl. with_umi combinations"
P3_CTRL_FA="$P3_ROOT/test/fixtures/refs/controls.fa"
p3_make_variant .phase3-p3-dedup-b3.oxoflow aligner=bwamem3
p3_guard_nowarn dedup-b3 .phase3-p3-dedup-b3.oxoflow 'only applies when dupblaster marks duplicates'
p3_make_variant .phase3-p3-dedup-b3flag.oxoflow aligner=bwamem3 dupblaster_sequencing_duplicates=true
p3_guard_nowarn dedup-b3flag .phase3-p3-dedup-b3flag.oxoflow 'only applies when dupblaster marks duplicates'
p3_make_variant .phase3-p3-dedup-b3flag-picard.oxoflow aligner=bwamem3 dedup_tool=picard dupblaster_sequencing_duplicates=true
p3_guard_ok dedup-b3flag-picard .phase3-p3-dedup-b3flag-picard.oxoflow \
    '--dupblaster_sequencing_duplicates only applies when dupblaster marks duplicates'
p3_make_variant .phase3-p3-dedup-b3flag-umi.oxoflow aligner=bwamem3 with_umi=true \
    umi_read_structure='8M+T 8M+T' dupblaster_sequencing_duplicates=true
p3_guard_ok dedup-b3flag-umi .phase3-p3-dedup-b3flag-umi.oxoflow \
    '--dupblaster_sequencing_duplicates only applies when dupblaster marks duplicates'
p3_make_variant .phase3-p3-dedup-b3flag-skip.oxoflow aligner=bwamem3 skip_deduplication=true \
    dupblaster_sequencing_duplicates=true
p3_guard_ok dedup-b3flag-skip .phase3-p3-dedup-b3flag-skip.oxoflow \
    '--dupblaster_sequencing_duplicates only applies when dupblaster marks duplicates'
p3_make_variant .phase3-p3-dedup-b3flag-rrbs.oxoflow aligner=bwamem3 rrbs=true \
    dupblaster_sequencing_duplicates=true
p3_guard_ok dedup-b3flag-rrbs .phase3-p3-dedup-b3flag-rrbs.oxoflow \
    '--dupblaster_sequencing_duplicates only applies when dupblaster marks duplicates'
p3_make_variant .phase3-p3-dedup-b3flag-bismark.oxoflow aligner=bismark \
    dupblaster_sequencing_duplicates=true
p3_guard_ok dedup-b3flag-bismark .phase3-p3-dedup-b3flag-bismark.oxoflow \
    '--dupblaster_sequencing_duplicates only applies when dupblaster marks duplicates'
p3_make_variant .phase3-p3-dedup-b3flag-bwamem.oxoflow aligner=bwamem \
    dupblaster_sequencing_duplicates=true
p3_guard_ok dedup-b3flag-bwamem .phase3-p3-dedup-b3flag-bwamem.oxoflow \
    '--dupblaster_sequencing_duplicates only applies when dupblaster marks duplicates'

p3_make_variant .phase3-p3-dedup-picard-b3.oxoflow aligner=bwamem3 dedup_tool=picard
p3_guard_nowarn dedup-picard-b3 .phase3-p3-dedup-picard-b3.oxoflow 'dedup_tool only applies'
p3_make_variant .phase3-p3-dedup-picard-bismark.oxoflow aligner=bismark dedup_tool=picard
p3_guard_ok dedup-picard-bismark .phase3-p3-dedup-picard-bismark.oxoflow \
    'Bismark marks duplicates with deduplicate_bismark, so it is ignored'
p3_make_variant .phase3-p3-dedup-picard-umi.oxoflow aligner=bwamem3 dedup_tool=picard with_umi=true \
    umi_read_structure='8M+T 8M+T'
p3_guard_ok dedup-picard-umi .phase3-p3-dedup-picard-umi.oxoflow \
    'fgumi marks duplicates with --with_umi, so it is ignored'
p3_make_variant .phase3-p3-dedup-picard-skip.oxoflow aligner=bwamem3 dedup_tool=picard \
    with_umi=true skip_deduplication=true umi_read_structure='8M+T 8M+T'
p3_guard_ok dedup-picard-skip .phase3-p3-dedup-picard-skip.oxoflow \
    '--skip_deduplication marks no duplicates, so it is ignored'
p3_guard_ok dedup-picard-skip .phase3-p3-dedup-picard-skip.oxoflow \
    '--skip_deduplication with --with_umi: no duplicates are marked'
p3_make_variant .phase3-p3-dedup-picard-rrbs.oxoflow aligner=bwamem3 dedup_tool=picard rrbs=true
p3_guard_ok dedup-picard-rrbs .phase3-p3-dedup-picard-rrbs.oxoflow \
    '--rrbs without --with_umi marks no duplicates, so it is ignored'
p3_make_variant .phase3-p3-dedup-picard-rrbs-umi.oxoflow aligner=bwamem3 dedup_tool=picard \
    rrbs=true with_umi=true umi_read_structure='8M+T 8M+T'
p3_guard_ok dedup-picard-rrbs-umi .phase3-p3-dedup-picard-rrbs-umi.oxoflow \
    'fgumi marks duplicates with --with_umi, so it is ignored'
p3_make_variant .phase3-p3-dedup-dup-bwamem.oxoflow aligner=bwamem dedup_tool=dupblaster
p3_guard_fail dedup-dup-bwamem .phase3-p3-dedup-dup-bwamem.oxoflow \
    'dedup_tool = dupblaster needs aligner = bwamem3'

echo "==> M-P3-1 dry-run predicate matrix for dupblaster/mako/picard/fgumi"
p3_dryrun "$TMPDIR_TEST/p3-dedup-default.plan" .phase3-p3-dedup-b3.oxoflow
p3_assert_on "$TMPDIR_TEST/p3-dedup-default.plan" dupblaster "bwamem3 default does not plan dupblaster"
p3_assert_on "$TMPDIR_TEST/p3-dedup-default.plan" mako "bwamem3 default does not plan mako"
p3_assert_off "$TMPDIR_TEST/p3-dedup-default.plan" picard_markduplicates_bwamem3 \
    "bwamem3 default wrongly plans Picard MarkDuplicates"
p3_assert_off "$TMPDIR_TEST/p3-dedup-default.plan" fgumi_dedup_bwamem3 \
    "bwamem3 default wrongly plans fgumi dedup"
p3_dryrun "$TMPDIR_TEST/p3-dedup-umi.plan" .phase3-p3-dedup-b3flag-umi.oxoflow
p3_assert_off "$TMPDIR_TEST/p3-dedup-umi.plan" dupblaster "with_umi wrongly plans dupblaster"
p3_assert_off "$TMPDIR_TEST/p3-dedup-umi.plan" mako "with_umi wrongly plans mako"
p3_assert_off "$TMPDIR_TEST/p3-dedup-umi.plan" picard_markduplicates_bwamem3 \
    "with_umi wrongly plans Picard MarkDuplicates"
p3_assert_on "$TMPDIR_TEST/p3-dedup-umi.plan" fgumi_dedup_bwamem3 \
    "with_umi does not plan fgumi dedup"
p3_dryrun "$TMPDIR_TEST/p3-dedup-umi-skip.plan" .phase3-p3-dedup-picard-skip.oxoflow
for r in dupblaster mako picard_markduplicates_bwamem3 fgumi_dedup_bwamem3; do
    p3_assert_off "$TMPDIR_TEST/p3-dedup-umi-skip.plan" "$r" \
        "with_umi+skip_deduplication wrongly plans $r"
done
p3_dryrun "$TMPDIR_TEST/p3-dedup-picard.plan" .phase3-p3-dedup-picard-b3.oxoflow
p3_assert_on "$TMPDIR_TEST/p3-dedup-picard.plan" picard_markduplicates_bwamem3 \
    "dedup_tool=picard does not plan Picard MarkDuplicates"
p3_assert_off "$TMPDIR_TEST/p3-dedup-picard.plan" dupblaster "dedup_tool=picard wrongly plans dupblaster"
p3_assert_off "$TMPDIR_TEST/p3-dedup-picard.plan" mako "dedup_tool=picard wrongly plans mako"
p3_assert_off "$TMPDIR_TEST/p3-dedup-picard.plan" fgumi_dedup_bwamem3 \
    "dedup_tool=picard wrongly plans fgumi dedup"
p3_dryrun "$TMPDIR_TEST/p3-dedup-skip.plan" .phase3-p3-dedup-b3flag-skip.oxoflow
for r in dupblaster mako picard_markduplicates_bwamem3 fgumi_dedup_bwamem3; do
    p3_assert_off "$TMPDIR_TEST/p3-dedup-skip.plan" "$r" "skip_deduplication wrongly plans $r"
done
p3_dryrun "$TMPDIR_TEST/p3-dedup-rrbs.plan" .phase3-p3-dedup-b3flag-rrbs.oxoflow
for r in dupblaster mako picard_markduplicates_bwamem3 fgumi_dedup_bwamem3; do
    p3_assert_off "$TMPDIR_TEST/p3-dedup-rrbs.plan" "$r" "rrbs wrongly plans $r"
done
p3_dryrun "$TMPDIR_TEST/p3-dedup-rrbs-umi.plan" .phase3-p3-dedup-picard-rrbs-umi.oxoflow
p3_assert_off "$TMPDIR_TEST/p3-dedup-rrbs-umi.plan" dupblaster "rrbs+with_umi wrongly plans dupblaster"
p3_assert_off "$TMPDIR_TEST/p3-dedup-rrbs-umi.plan" mako "rrbs+with_umi wrongly plans mako"
p3_assert_off "$TMPDIR_TEST/p3-dedup-rrbs-umi.plan" picard_markduplicates_bwamem3 \
    "rrbs+with_umi wrongly plans Picard MarkDuplicates"
p3_assert_on "$TMPDIR_TEST/p3-dedup-rrbs-umi.plan" fgumi_dedup_bwamem3 \
    "rrbs+with_umi does not plan fgumi dedup"
p3_make_variant .phase3-p3-dedup-bwameth-umi.oxoflow aligner=bwameth with_umi=true \
    umi_read_structure='8M+T 8M+T'
p3_dryrun "$TMPDIR_TEST/p3-dedup-bwameth-umi.plan" .phase3-p3-dedup-bwameth-umi.oxoflow
p3_assert_on "$TMPDIR_TEST/p3-dedup-bwameth-umi.plan" fgumi_dedup \
    "bwameth with_umi does not plan fgumi_dedup"
for r in dupblaster mako picard_markduplicates_bwamem3 fgumi_dedup_bwamem3; do
    p3_assert_off "$TMPDIR_TEST/p3-dedup-bwameth-umi.plan" "$r" \
        "bwameth with_umi wrongly plans $r"
done

echo "==> M-P3-1 mutation: dropping !with_umi exposes with_umi routes"
python3 - .phase3-p3-dedup-b3flag-umi.oxoflow .phase3-p3-mut-dup-when.oxoflow <<'PY'
import re, sys
src, dst = sys.argv[1:]
s = open(src).read()
old = 'when = "config.aligner == \\"bwamem3\\" && !config.skip_deduplication && !config.rrbs && !config.with_umi && config.dedup_tool != \\"picard\\""'
assert s.count(old) >= 1, "dupblaster when predicate not found"
s2 = s.replace(old, old.replace('&& !config.with_umi ', ''))
open(dst, 'w').write(s2)
PY
p3_dryrun "$TMPDIR_TEST/p3-mut-dup-when.plan" .phase3-p3-mut-dup-when.oxoflow
if ! plan_rule_state "$TMPDIR_TEST/p3-mut-dup-when.plan" dupblaster "run:"; then
    fail "mutation self-test: removing !with_umi from the rule predicate did not make with_umi plan dupblaster (test would not catch it)"
fi
python3 - .phase3-p3-dedup-b3flag-umi.oxoflow .phase3-p3-mut-dup-guard.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
s = open(src).read()
old = '[ "${OXO_CFG_ALIGNER}" = "bwamem3" ] && [ "${OXO_CFG_SKIP_DEDUPLICATION}" != "true" ] && [ "${OXO_CFG_RRBS}" != "true" ] && [ "${OXO_CFG_WITH_UMI}" != "true" ]; then'
assert old in s, "dupblaster_dedup guard not found"
s2 = s.replace(old, old.replace(' && [ "${OXO_CFG_WITH_UMI}" != "true" ]', ''), 1)
open(dst, 'w').write(s2)
PY
if ! p3_guard_shell .phase3-p3-mut-dup-guard.oxoflow mut-dup-guard; then
    cat "$TMPDIR_TEST/p3-guard-mut-dup-guard.log" >&2
    fail "mutation self-test: config_guard failed after removing the with_umi dupblaster condition"
fi
if grep -q -- '--dupblaster_sequencing_duplicates only applies' "$TMPDIR_TEST/p3-guard-mut-dup-guard.log"; then
    fail "mutation self-test: removing with_umi from the dupblaster predicate still warned"
fi

# ---------------------------------------------------------------------------
echo "==> M-P3-2 config_guard control_fasta/control_reads/methyl_kit semantics"
P3_BADFA="$TMPDIR_TEST/p3-control-bad.txt"
printf '>ctrl\nACGT\n' > "$P3_BADFA"
p3_make_variant .phase3-p3-ctrl-missing.oxoflow "control_fasta=$TMPDIR_TEST/p3-missing-control.fa"
p3_guard_fail ctrl-missing .phase3-p3-ctrl-missing.oxoflow 'does not exist'
p3_make_variant .phase3-p3-ctrl-ext.oxoflow "control_fasta=$P3_BADFA"
p3_guard_fail ctrl-ext .phase3-p3-ctrl-ext.oxoflow 'must be a FASTA file named'
p3_make_variant .phase3-p3-ctrl-valid.oxoflow "control_fasta=$P3_CTRL_FA"
p3_guard_nowarn ctrl-valid .phase3-p3-ctrl-valid.oxoflow 'control_fasta'
P3_EMPTYFA="$TMPDIR_TEST/p3-control-empty.fa"
: > "$P3_EMPTYFA"
p3_make_variant .phase3-p3-ctrl-empty.oxoflow "control_fasta=$P3_EMPTYFA"
p3_guard_ok ctrl-empty .phase3-p3-ctrl-empty.oxoflow ''
p3_make_variant .phase3-p3-ctrl-bwameth.oxoflow aligner=bwameth "control_fasta=$P3_CTRL_FA"
p3_guard_ok ctrl-bwameth .phase3-p3-ctrl-bwameth.oxoflow \
    '--control_fasta currently only applies with --aligner bismark or bismark_hisat'
p3_make_variant .phase3-p3-ctrl-taps.oxoflow aligner=bismark taps=true "control_fasta=$P3_CTRL_FA"
p3_guard_ok ctrl-taps .phase3-p3-ctrl-taps.oxoflow \
    "--control_fasta is not supported in Bismark's 5-Base/TAPS mode"
p3_make_variant .phase3-p3-ctrl-nomeseq.oxoflow aligner=bismark nomeseq=true \
    "control_fasta=$P3_CTRL_FA"
p3_guard_ok ctrl-nomeseq .phase3-p3-ctrl-nomeseq.oxoflow \
    'Bismark coverage files mix the cytosine contexts with --nomeseq'
p3_make_variant .phase3-p3-ctrl-hisat.oxoflow aligner=bismark_hisat "control_fasta=$P3_CTRL_FA"
p3_guard_nowarn ctrl-hisat .phase3-p3-ctrl-hisat.oxoflow 'control_fasta'
p3_make_variant .phase3-p3-ctrl-reads-bad.oxoflow aligner=bismark "control_fasta=$P3_CTRL_FA" \
    control_reads=2M
p3_guard_fail ctrl-reads-bad .phase3-p3-ctrl-reads-bad.oxoflow \
    'control_reads must be a whole number'
p3_make_variant .phase3-p3-ctrl-reads-warn.oxoflow aligner=bismark control_reads=5
p3_guard_ok ctrl-reads-warn .phase3-p3-ctrl-reads-warn.oxoflow \
    '--control_reads only applies with --control_fasta'
p3_make_variant .phase3-p3-ctrl-reads-default.oxoflow aligner=bismark
p3_guard_nowarn ctrl-reads-default .phase3-p3-ctrl-reads-default.oxoflow \
    '--control_reads only applies with --control_fasta'
p3_make_variant .phase3-p3-ctrl-reads-zero.oxoflow aligner=bismark "control_fasta=$P3_CTRL_FA" \
    control_reads=0
p3_guard_nowarn ctrl-reads-zero .phase3-p3-ctrl-reads-zero.oxoflow \
    '--control_reads only applies with --control_fasta'
p3_make_variant .phase3-p3-mk-warn.oxoflow aligner=bwameth methyl_kit=true \
    run_methylation_summary=true
p3_guard_ok mk-warn .phase3-p3-mk-warn.oxoflow \
    'MethylDackel writes methylKit files instead of bedGraphs'
p3_make_variant .phase3-p3-mk-taps.oxoflow aligner=bwameth taps=true methyl_kit=true \
    run_methylation_summary=true
p3_guard_nowarn mk-taps .phase3-p3-mk-taps.oxoflow \
    'MethylDackel writes methylKit files instead of bedGraphs'
p3_make_variant .phase3-p3-mk-target.oxoflow aligner=bwameth methyl_kit=true \
    run_targeted_sequencing=true "target_regions_file=$P3_ROOT/test/fixtures/refs/targets.bed"
p3_guard_fail mk-target .phase3-p3-mk-target.oxoflow \
    "methyl_kit can't be combined with run_targeted_sequencing"

echo "==> M-P3-2 control_fasta_check executed cases (missing/empty/present/boundaries)"
p3_ctrl_check_shell() {
    local name=$1 fa=$2
    p3_make_variant ".phase3-p3-cfc-$name.oxoflow" "control_fasta=$fa"
    expanded_instance control_fasta_check control_fasta_check \
        ".phase3-p3-cfc-$name.oxoflow" "$TMPDIR_TEST/p3-cfc-$name.sh"
}
p3_ctrl_check_run() {
    local name=$1 expect_rc=$2 expected=$3 fa=$4
    p3_ctrl_check_shell "$name" "$fa"
    local sb="$TMPDIR_TEST/p3-cfc-$name-sb"
    mkdir -p "$sb/refs" "$sb/tmp"
    printf 'stale\n' > "$sb/refs/control_fasta.checked"
    local rc=0
    p3_run_shell "$sb" "$TMPDIR_TEST/p3-cfc-$name.sh" "$TMPDIR_TEST/p3-cfc-$name.log" || rc=$?
    if [ "$expect_rc" = 0 ] && [ "$rc" -ne 0 ]; then
        cat "$TMPDIR_TEST/p3-cfc-$name.log" >&2
        fail "control_fasta_check unexpectedly failed for $name"
    fi
    if [ "$expect_rc" != 0 ] && [ "$rc" -eq 0 ]; then
        cat "$TMPDIR_TEST/p3-cfc-$name.log" >&2
        fail "control_fasta_check unexpectedly accepted $name"
    fi
    if [ -n "$expected" ]; then
        grep -E '^(warning|error): ' "$TMPDIR_TEST/p3-cfc-$name.log" | grep -qF -- "$expected" \
            || { cat "$TMPDIR_TEST/p3-cfc-$name.log" >&2; fail "control_fasta_check $name log lacks an emitted message: $expected"; }
    fi
    if [ "$expect_rc" = 0 ]; then
        [ -s "$sb/refs/control_fasta.checked" ] \
            || fail "control_fasta_check $name did not write its marker"
    else
        [ ! -e "$sb/refs/control_fasta.checked" ] \
            || fail "control_fasta_check $name left a stale marker after failure"
    fi
}
P3_VALID="$TMPDIR_TEST/p3-control-valid.fa"
printf '>lambda\nACGTACGT\n>pUC19\nTTGGCCAA\n' > "$P3_VALID"
P3_VALID_GZ="$TMPDIR_TEST/p3-control-valid.fa.gz"
printf '>lambda\nACGTACGT\n' | gzip -c > "$P3_VALID_GZ"
P3_EMPTY_GZ="$TMPDIR_TEST/p3-control-empty-ok.fa.gz"
: > "$TMPDIR_TEST/p3-control-empty-ok.fa"
gzip -c "$TMPDIR_TEST/p3-control-empty-ok.fa" > "$P3_EMPTY_GZ"
P3_EMPTYREC="$TMPDIR_TEST/p3-control-emptyrec.fa"
printf '>empty\n>ok\nACGT\n' > "$P3_EMPTYREC"
P3_BADNAME="$TMPDIR_TEST/p3-control-badname.fa"
printf '>bad!name\nACGT\n' > "$P3_BADNAME"
P3_DUP="$TMPDIR_TEST/p3-control-dup.fa"
printf '>dup\nACGT\n>dup\nACGT\n' > "$P3_DUP"
P3_CORRUPT_GZ="$TMPDIR_TEST/p3-control-corrupt.fa.gz"
printf 'not gzip\n' > "$P3_CORRUPT_GZ"
P3_10M="$TMPDIR_TEST/p3-control-10m.fa"
{ printf '>bad!name\n'; head -c 9999990 /dev/zero | tr '\0' 'A'; } > "$P3_10M"
P3_10M1="$TMPDIR_TEST/p3-control-10m1.fa"
{ printf '>bad!name\n'; head -c 9999991 /dev/zero | tr '\0' 'A'; } > "$P3_10M1"
P3_SPACE_DIR="$TMPDIR_TEST/p3 control dir"
mkdir -p "$P3_SPACE_DIR"
P3_SPACE="$P3_SPACE_DIR/control fasta.fa"
printf '>ctrl\nACGT\n' > "$P3_SPACE"
p3_ctrl_check_run valid 0 '' "$P3_VALID"
p3_ctrl_check_run gz-valid 0 '' "$P3_VALID_GZ"
p3_ctrl_check_run space-path 0 '' "$P3_SPACE"
p3_ctrl_check_run empty 1 '--control_fasta p3-control-empty.fa holds no sequences' "$P3_EMPTYFA"
p3_ctrl_check_run empty-gz 1 '--control_fasta p3-control-empty-ok.fa holds no sequences' "$P3_EMPTY_GZ"
p3_ctrl_check_run empty-record 1 'these records have no sequence: empty' "$P3_EMPTYREC"
p3_ctrl_check_run invalid-name 1 "may only hold letters, digits and ._:|+@~-, got: 'bad!name'" "$P3_BADNAME"
p3_ctrl_check_run duplicate 1 'names these sequences more than once: dup' "$P3_DUP"
p3_ctrl_check_run corrupt-gz 1 '' "$P3_CORRUPT_GZ"
p3_ctrl_check_run exact-10m 1 "got: 'bad!name'" "$P3_10M"
p3_ctrl_check_run over-10m 0 'is 10 MB' "$P3_10M1"
p3_ctrl_check_run over-10m 0 'names and sequences are not checked' "$P3_10M1"

echo "==> M-P3-2 mutation: >= 10 MB threshold accepts the exact 10 MB boundary"
python3 - .phase3-p3-cfc-exact-10m.oxoflow .phase3-p3-mut-cfc.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
s = open(src).read()
old = 'if [ "$bytes" -gt 10000000 ]; then'
assert old in s
open(dst, 'w').write(s.replace(old, 'if [ "$bytes" -ge 10000000 ]; then', 1))
PY
expanded_instance control_fasta_check control_fasta_check .phase3-p3-mut-cfc.oxoflow \
    "$TMPDIR_TEST/p3-mut-cfc.sh"
SB="$TMPDIR_TEST/p3-mut-cfc-sb"
mkdir -p "$SB/refs" "$SB/tmp"
if ! p3_run_shell "$SB" "$TMPDIR_TEST/p3-mut-cfc.sh" "$TMPDIR_TEST/p3-mut-cfc.log"; then
    cat "$TMPDIR_TEST/p3-mut-cfc.log" >&2
    fail "mutation self-test: the -ge control FASTA shell unexpectedly failed on the exact 10 MB file"
fi
grep '^warning: ' "$TMPDIR_TEST/p3-mut-cfc.log" | grep -q 'names and sequences are not checked' \
    || fail "mutation self-test: -ge did not turn the exact 10 MB invalid FASTA into a warning (test would not catch it)"

echo "==> M-P3-2 controlReadsWarning executed matrix (wording, thresholds, units)"
p3_control_warning_case() {
    local name=$1 sample=$2 se=$3 cr=$4 analysed=$5 unique=$6 pairs=$7 expect=$8
    local wf=".phase3-p3-cw-$name.oxoflow"
    if [ "$se" = yes ]; then
        make_se_variant "$wf" "control_fasta=$P3_CTRL_FA" control_reads="$cr"
    else
        p3_make_variant "$wf" "control_fasta=$P3_CTRL_FA" control_reads="$cr"
    fi
    local shell="$TMPDIR_TEST/p3-cw-$name.sh"
    local sb="$TMPDIR_TEST/p3-cw-$name-sb"
    expanded_instance control_bismark_calls "control_bismark_calls_cohort_${sample}" "$wf" "$shell"
    p2_control_prep_sb "$sb" "$sample" "$se"
    make_stub "$sb/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "${STUB_LOG:?}"
prefix=""; pe=0; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    case "${args[$i]}" in
        --prefix) prefix=${args[$((i + 1))]} ;;
        -2) pe=1 ;;
    esac
done
report="${prefix}_bismark_bt2_SE_report.txt"
[ "$pe" = 1 ] && report="${prefix}_bismark_bt2_PE_report.txt"
if [ "${P3_OMIT_ANALYSED:-0}" = 1 ]; then
    printf 'Number of alignments with a unique best hit from the different alignments:\t%s\n' "${P3_UNIQUE:-5}" > "$report"
elif [ "${P3_NONNUMERIC:-0}" = 1 ]; then
    printf 'Sequences analysed in total:\tnot a number\nNumber of alignments with a unique best hit from the different alignments:\t%s\n' "${P3_UNIQUE:-5}" > "$report"
elif [ "$pe" = 1 ]; then
    printf 'Sequence pairs analysed in total:\t%s\nNumber of paired-end alignments with a unique best hit:\t%s\n' "$P3_ANALYSED" "$P3_UNIQUE" > "$report"
else
    printf 'Sequences analysed in total:\t%s\nNumber of alignments with a unique best hit from the different alignments:\t%s\n' "$P3_ANALYSED" "$P3_UNIQUE" > "$report"
fi
printf 'BAM\n' > "${prefix}_bismark_bt2.bam"
STUB
    if ! p3_run_shell "$sb" "$shell" "$TMPDIR_TEST/p3-cw-$name.log" \
        P3_ANALYSED="$analysed" P3_UNIQUE="$unique" P3_OMIT_ANALYSED="${9:-0}" P3_NONNUMERIC="${10:-0}"; then
        cat "$TMPDIR_TEST/p3-cw-$name.log" >&2
        fail "control warning case $name shell failed"
    fi
    if [ -n "$expect" ]; then
        grep '^warning: ' "$TMPDIR_TEST/p3-cw-$name.log" | grep -qF -- "$expect" \
            || { cat "$TMPDIR_TEST/p3-cw-$name.log" >&2; fail "control warning case $name lacks emitted warning: $expect"; }
    else
        if grep '^warning: ' "$TMPDIR_TEST/p3-cw-$name.log" | grep -q 'aligned uniquely to the controls'; then
            cat "$TMPDIR_TEST/p3-cw-$name.log" >&2
            fail "control warning case $name emitted an unexpected control alignment warning"
        fi
    fi
    p3_assert_scratch_clean "$sb" "control warning case $name"
}
p3_control_warning_case pe-zero-unsampled S1 no 0 1000 0 0 \
    'none of the 1000 read pairs of sample S1 aligned uniquely to the controls; the library may have none of these controls.'
p3_control_warning_case pe-zero-subsampled S1 no 500 1000 0 0 \
    'none of the first 1000 read pairs of sample S1 aligned uniquely to the controls. Either the library has none of these controls'
p3_control_warning_case pe-low-unsampled S1 no 0 1000 50 0 \
    'only 50 of the 1000 read pairs of sample S1 aligned uniquely to the controls, too few for reliable control figures.'
p3_control_warning_case pe-low-subsampled S1 no 500 1000 50 0 \
    'only 50 of the first 1000 read pairs of sample S1 aligned uniquely to the controls, too few for reliable control figures. Raise --control_reads'
p3_control_warning_case pe-unique-99 S1 no 0 1000 99 0 \
    'only 99 of the 1000 read pairs of sample S1 aligned uniquely to the controls'
p3_control_warning_case pe-unique-100 S1 no 0 1000 100 0 ''
p3_control_warning_case pe-analysed-zero S1 no 0 0 0 0 ''
p3_control_warning_case pe-cr-boundary-eq S1 no 100 100 5 0 \
    'only 5 of the first 100 read pairs of sample S1 aligned uniquely to the controls'
p3_control_warning_case pe-cr-boundary-gt S1 no 101 100 5 0 \
    'only 5 of the 100 read pairs of sample S1 aligned uniquely to the controls'
p3_control_warning_case se-low S3 yes 0 50 5 0 \
    'only 5 of the 50 reads of sample S3 aligned uniquely to the controls, too few for reliable control figures.'
p3_control_warning_case pe-no-analysed S1 no 0 0 5 0 '' 1
p3_control_warning_case pe-nonnumeric-analysed S1 no 0 0 5 0 '' 0 1

echo "==> M-P3-2 mutation: unique > 100 warns at the 100-read boundary"
python3 - .phase3-p3-cw-pe-unique-100.oxoflow .phase3-p3-mut-cw.oxoflow <<'PY'
import sys
src, dst = sys.argv[1:]
s = open(src).read()
old = 'if (analysed == 0 || unique >= 100) exit 0'
assert old in s
open(dst, 'w').write(s.replace(old, 'if (analysed == 0 || unique > 100) exit 0', 1))
PY
expanded_instance control_bismark_calls control_bismark_calls_cohort_S1 \
    .phase3-p3-mut-cw.oxoflow "$TMPDIR_TEST/p3-mut-cw.sh"
SB="$TMPDIR_TEST/p3-mut-cw-sb"
p2_control_prep_sb "$SB" S1 no
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
prefix=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--prefix" ] && prefix=${args[$((i + 1))]}; done
printf 'Sequence pairs analysed in total:\t1000\nNumber of paired-end alignments with a unique best hit:\t100\n' > "${prefix}_bismark_bt2_PE_report.txt"
printf 'BAM\n' > "${prefix}_bismark_bt2.bam"
STUB
if ! p3_run_shell "$SB" "$TMPDIR_TEST/p3-mut-cw.sh" "$TMPDIR_TEST/p3-mut-cw.log"; then
    cat "$TMPDIR_TEST/p3-mut-cw.log" >&2
    fail "mutation self-test: the >100 control warning shell unexpectedly failed"
fi
grep '^warning: ' "$TMPDIR_TEST/p3-mut-cw.log" | grep -q 'aligned uniquely to the controls, too few' \
    || fail "mutation self-test: >100 did not warn at unique=100 (test would not catch it)"

echo "==> M-P3-2 dry-run effective control_fasta gating for summary/control rules"
# Earlier main-suite tests run control_fasta_check in the repo root and leave
# refs/control_fasta.checked behind; remove it so the dry-run plans are based
# on a clean output tree (CI-fresh behaviour).
rm -f refs/control_fasta.checked
p3_make_variant .phase3-p3-eff-bismark.oxoflow "control_fasta=$P3_CTRL_FA"
p3_dryrun "$TMPDIR_TEST/p3-eff-bismark.plan" .phase3-p3-eff-bismark.oxoflow
for r in control_fasta_check control_bismark_genomepreparation control_bismark_calls methylation_summary; do
    p3_assert_on "$TMPDIR_TEST/p3-eff-bismark.plan" "$r" "bismark+control_fasta does not plan $r"
done
p3_make_variant .phase3-p3-eff-bismark-taps.oxoflow aligner=bismark taps=true "control_fasta=$P3_CTRL_FA"
p3_dryrun "$TMPDIR_TEST/p3-eff-bismark-taps.plan" .phase3-p3-eff-bismark-taps.oxoflow
for r in control_fasta_check control_bismark_genomepreparation control_bismark_calls methylation_summary; do
    p3_assert_off "$TMPDIR_TEST/p3-eff-bismark-taps.plan" "$r" "bismark 5-Base+control_fasta wrongly plans $r"
done
p3_make_variant .phase3-p3-eff-bismark-taps-sum.oxoflow aligner=bismark taps=true \
    "control_fasta=$P3_CTRL_FA" run_methylation_summary=true
p3_dryrun "$TMPDIR_TEST/p3-eff-bismark-taps-sum.plan" .phase3-p3-eff-bismark-taps-sum.oxoflow
for r in control_fasta_check control_bismark_genomepreparation control_bismark_calls; do
    p3_assert_off "$TMPDIR_TEST/p3-eff-bismark-taps-sum.plan" "$r" "bismark 5-Base+summary wrongly plans $r"
done
p3_assert_on "$TMPDIR_TEST/p3-eff-bismark-taps-sum.plan" methylation_summary \
    "bismark 5-Base with run_methylation_summary=true does not plan the summary"
p3_make_variant .phase3-p3-eff-nome.oxoflow aligner=bismark nomeseq=true \
    "control_fasta=$P3_CTRL_FA" run_methylation_summary=true
p3_dryrun "$TMPDIR_TEST/p3-eff-nome.plan" .phase3-p3-eff-nome.oxoflow
for r in control_fasta_check control_bismark_genomepreparation control_bismark_calls methylation_summary; do
    p3_assert_off "$TMPDIR_TEST/p3-eff-nome.plan" "$r" "nomeseq+control_fasta wrongly plans $r"
done
p3_make_variant .phase3-p3-eff-hisat.oxoflow aligner=bismark_hisat "control_fasta=$P3_CTRL_FA"
p3_dryrun "$TMPDIR_TEST/p3-eff-hisat.plan" .phase3-p3-eff-hisat.oxoflow
for r in control_fasta_check control_bismark_genomepreparation control_bismark_calls methylation_summary; do
    p3_assert_on "$TMPDIR_TEST/p3-eff-hisat.plan" "$r" "bismark_hisat+control_fasta does not plan $r"
done
p3_make_variant .phase3-p3-eff-bwameth.oxoflow aligner=bwameth "control_fasta=$P3_CTRL_FA"
p3_dryrun "$TMPDIR_TEST/p3-eff-bwameth.plan" .phase3-p3-eff-bwameth.oxoflow
for r in control_fasta_check control_bismark_genomepreparation control_bismark_calls methylation_summary; do
    p3_assert_off "$TMPDIR_TEST/p3-eff-bwameth.plan" "$r" "bwameth+control_fasta wrongly plans $r"
done
p3_make_variant .phase3-p3-eff-bwameth-sum.oxoflow aligner=bwameth "control_fasta=$P3_CTRL_FA" \
    run_methylation_summary=true
p3_dryrun "$TMPDIR_TEST/p3-eff-bwameth-sum.plan" .phase3-p3-eff-bwameth-sum.oxoflow
for r in control_fasta_check control_bismark_genomepreparation control_bismark_calls; do
    p3_assert_off "$TMPDIR_TEST/p3-eff-bwameth-sum.plan" "$r" \
        "bwameth+control_fasta+summary wrongly plans $r"
done
p3_assert_on "$TMPDIR_TEST/p3-eff-bwameth-sum.plan" methylation_summary \
    "bwameth with run_methylation_summary=true does not plan the summary"
rm -f refs/control_fasta.checked

echo "==> M-P3-2 multiqc staging uses the effective control_fasta condition (all 4 rules)"
p3_mqc_case() {
    local name=$1 rule=$2 wf=$3 expect=$4
    local shell="$TMPDIR_TEST/p3-mqc-$name.sh"
    local sb="$TMPDIR_TEST/p3-mqc-$name-sb"
    expanded_instance "$rule" "$rule" "$wf" "$shell"
    mkdir -p "$sb/config" "$sb/results/pipeline_info" "$sb/results/methylation_summary/S1" \
        "$sb/results/methylation_summary/S2" "$sb/stubs" "$sb/tmp"
    cp "$P3_ROOT/config/"*.yml "$sb/config/"
    printf 'yml\n' > "$sb/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
    printf 'table\n' > "$sb/results/methylation_summary/S1/S1.generalstats_mqc.tsv"
    printf 'table\n' > "$sb/results/methylation_summary/S2/S2.generalstats_mqc.tsv"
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
    if ! p3_run_shell "$sb" "$shell" "$TMPDIR_TEST/p3-mqc-$name.log"; then
        cat "$TMPDIR_TEST/p3-mqc-$name.log" >&2
        fail "multiqc staging case $name shell failed"
    fi
    local out_aligner
    case "$rule" in
        multiqc) out_aligner=bismark ;;
        multiqc_bwameth) out_aligner=bwameth ;;
        multiqc_bwamem) out_aligner=bwamem ;;
        multiqc_bwamem3) out_aligner=bwamem3 ;;
    esac
    [ -s "$sb/results/multiqc/$out_aligner/multiqc_report.html" ] \
        || fail "multiqc staging case $name did not publish the report under multiqc/$out_aligner"
    [ -d "$sb/results/multiqc/$out_aligner/multiqc_data" ] \
        || fail "multiqc staging case $name did not publish multiqc_data under multiqc/$out_aligner"
    if [ "$expect" = yes ]; then
        grep -q '^LINK=methylation_summary_S1$' "$sb/calls.log" \
            || { cat "$sb/calls.log" >&2; fail "multiqc staging case $name did not stage the summary directory"; }
    else
        if grep -q '^LINK=methylation_summary_S1$' "$sb/calls.log"; then
            cat "$sb/calls.log" >&2
            fail "multiqc staging case $name staged the summary directory when the effective gate is false"
        fi
    fi
    p3_assert_scratch_clean "$sb" "multiqc staging case $name"
}
p3_mqc_case bismark-ctrl multiqc .phase3-p3-eff-bismark.oxoflow yes
p3_mqc_case hisat-ctrl multiqc .phase3-p3-eff-hisat.oxoflow yes
p3_mqc_case bismark-taps multiqc .phase3-p3-eff-bismark-taps.oxoflow no
p3_make_variant .phase3-p3-eff-nome-only.oxoflow aligner=bismark nomeseq=true \
    "control_fasta=$P3_CTRL_FA"
p3_mqc_case bismark-nome multiqc .phase3-p3-eff-nome-only.oxoflow no
p3_mqc_case bismark-run multiqc .phase3-p3-eff-bismark-taps-sum.oxoflow yes
p3_mqc_case bwameth-ctrl multiqc_bwameth .phase3-p3-eff-bwameth.oxoflow no
p3_mqc_case bwameth-run multiqc_bwameth .phase3-p3-eff-bwameth-sum.oxoflow yes
p3_make_variant .phase3-p3-eff-bwamem.oxoflow aligner=bwamem "control_fasta=$P3_CTRL_FA"
p3_mcq=".phase3-p3-eff-bwamem-sum.oxoflow"
p3_make_variant "$p3_mcq" aligner=bwamem "control_fasta=$P3_CTRL_FA" run_methylation_summary=true
p3_mqc_case bwamem-ctrl multiqc_bwamem .phase3-p3-eff-bwamem.oxoflow no
p3_mqc_case bwamem-run multiqc_bwamem "$p3_mcq" yes
p3_make_variant .phase3-p3-eff-bwamem3.oxoflow aligner=bwamem3 "control_fasta=$P3_CTRL_FA"
p3_make_variant .phase3-p3-eff-bwamem3-ct.oxoflow aligner=bwamem3 "control_fasta=$P3_CTRL_FA" \
    control_contigs=chr1
p3_mqc_case bwamem3-ctrl multiqc_bwamem3 .phase3-p3-eff-bwamem3.oxoflow no
p3_mqc_case bwamem3-ct multiqc_bwamem3 .phase3-p3-eff-bwamem3-ct.oxoflow yes

# ---------------------------------------------------------------------------
echo "==> M-P3-3 shipped MultiQC configs match upstream 5.0.0 ordering"
python3 - "$P3_ROOT/config/multiqc_config_trimgalore_fastqc.yml" \
    "$P3_ROOT/config/multiqc_config.yml" <<'PY'
import sys

def module_order_text(text):
    lines = text.splitlines()
    out = []
    inside = False
    current = None
    for line in lines:
        if line.startswith("module_order:"):
            inside = True
            continue
        if inside and line and not line.startswith(" "):
            break
        if not inside:
            continue
        stripped = line.strip()
        if line.startswith("  - ") and not line.startswith("    - "):
            current = {"name": stripped[2:].strip().rstrip(":"), "sub": []}
            out.append(current)
        elif stripped and current is not None:
            current["sub"].append(stripped)
    return out

def module_order(path):
    return module_order_text(open(path, encoding="utf-8").read())

def custom_order(path):
    lines = open(path, encoding="utf-8").read().splitlines()
    out = []
    inside = False
    for line in lines:
        if line.strip() == "custom_content:":
            inside = True
            continue
        if inside and line.startswith("  order:"):
            continue
        if inside and line.startswith("    - "):
            out.append(line.strip()[2:].strip())
        elif inside and line and not line.startswith(" "):
            break
    return out

trim_path, base_path = sys.argv[1:]
expected_trim = [
    "bismark", "riker", "custom_content", "qualimap", "preseq", "bcftools",
    "picard", "samtools", "fastqc", "trim_galore", "fastqc",
]
orders = module_order(trim_path)
names = [m["name"] for m in orders]
assert names == expected_trim, f"trimgalore module_order mismatch: {names!r}"
assert orders[8]["sub"] == [
    'name: "FastQC (raw)"',
    'anchor: "fastqc_raw"',
    'info: "FastQC on the input reads, run by Trim Galore before trimming."',
    'path_filters:',
    '- "*_raw_fastqc.zip"',
], orders[8]["sub"]
assert orders[10]["sub"] == [
    'name: "FastQC (trimmed)"',
    'anchor: "fastqc_trimmed"',
    'info: "FastQC on the trimmed reads, run by Trim Galore."',
    'path_filters_exclude:',
    '- "*_raw_fastqc.zip"',
], orders[10]["sub"]
trim_text = open(trim_path, encoding="utf-8").read()
assert "extra_fn_clean_exts:" in trim_text
assert "pattern: '_(val_[12]|trimmed)(?=\\.f(ast)?q(\\.gz)?$)'" in trim_text
assert "module: fastqc_trimmed" in trim_text
expected_custom = [
    "rastair2_contigs", "rastair2_beta_hist", "rastair_contigs",
    "rastair_beta_hist", "methyldackel_contigs", "methyldackel_beta_hist",
    "bismark_contigs", "bismark_beta_hist", "bismark_alignment_mode",
    "fgumi_dedup", "dupblaster",
]
assert custom_order(base_path) == expected_custom, custom_order(base_path)
base_text = open(base_path, encoding="utf-8").read()
for needle in ("top_modules:", '- "bismark"', "export_plots: true",
               "disable_version_detection: true",
               'software_versions:\n    order: -1001'):
    assert needle in base_text, f"base config missing {needle!r}"
# Mutation self-test: the checker rejects removing riker or bcftools.
mutated = open(trim_path, encoding="utf-8").read()
mutated = mutated.replace("  - riker\n", "").replace("  - bcftools\n", "")
mut_names = [m["name"] for m in module_order_text(mutated)]
assert mut_names != expected_trim, "mutation self-test did not change module_order"
assert "riker" not in mut_names and "bcftools" not in mut_names
print("M-P3-3 config checks passed")
PY

echo "==> M-P3-4 rastair_mbiasparser executed success/rerun/failure/mutation"
p3_make_variant .phase3-p3-mbparser.oxoflow aligner=bwameth taps=true
expanded_instance rastair_mbiasparser rastair_mbiasparser_cohort_S1 \
    .phase3-p3-mbparser.oxoflow "$TMPDIR_TEST/p3-mbparser.sh"
SB="$TMPDIR_TEST/p3-mbparser-sb"
mkdir -p "$SB/results/rastair/mbias" "$SB/results/rastair/mbiasparser" "$SB/stubs" "$SB/tmp"
printf 'chr1\t0\t1\t7\t3\t0\n' > "$SB/results/rastair/mbias/S1.rastair_mbias.txt"
make_stub "$SB/stubs/plot_mbias.R" <<'STUB'
#!/usr/bin/env bash
printf 'plot_mbias %s\n' "$*" >> "${STUB_LOG:?}"
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
[ -n "$out" ] || { echo "missing -o" >&2; exit 1; }
if [ "${STUB_FAIL:-0}" = 1 ]; then printf 'partial\n' > "$out"; exit 1; fi
if [ "${STUB_OMIT_TXT:-0}" != 1 ]; then printf 'processed mbias %s\n' "${STUB_TAG:-1}"; fi
if [ "${STUB_OMIT_PDF:-0}" != 1 ]; then printf '%%PDF-1.4\n' > "$out"; fi
STUB
make_stub "$SB/stubs/parse_mbias.R" <<'STUB'
#!/usr/bin/env bash
printf 'parse_mbias %s\n' "$*" >> "${STUB_LOG:?}"
inp=$1; out=$2
[ -s "$inp" ] || { echo "missing input $inp" >&2; exit 1; }
if [ "${STUB_FAIL:-0}" = 1 ]; then exit 1; fi
if [ "${STUB_OMIT_CSV:-0}" != 1 ]; then printf 'chr1\t%s\t12,12,0,0\nchr1\t%s\t14,14,0,0\n' "${STUB_TAG:-1}" "${STUB_TAG:-1}" > "$out"; fi
STUB
OUT_PDF="$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.pdf"
OUT_CSV="$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
printf 'stale\n' > "$OUT_PDF"; printf 'stale\n' > "$OUT_CSV"
if ! p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser.log" STUB_TAG=1; then
    cat "$TMPDIR_TEST/p3-mbparser.log" >&2
    fail "rastair_mbiasparser success shell failed"
fi
[ -s "$OUT_PDF" ] && [ -s "$OUT_CSV" ] && ! grep -q stale "$OUT_PDF" "$OUT_CSV" \
    || fail "rastair_mbiasparser did not replace the stale outputs"
grep -q 'chr1	1	12,12,0,0' "$OUT_CSV" \
    || fail "rastair_mbiasparser did not publish the numeric parsed cutoffs"
grep -q '^plot_mbias .*--pdf -o S1.rastair_mbias_processed.pdf ' "$SB/calls.log" \
    && grep -q '^parse_mbias S1.rastair_mbias_processed.txt S1.rastair_mbias_processed.csv' "$SB/calls.log" \
    || fail "rastair_mbiasparser did not run the plot/parse helpers on scratch paths"
p3_assert_scratch_clean "$SB" "rastair_mbiasparser success"
if ! p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser-rerun.log" STUB_TAG=2; then
    fail "rastair_mbiasparser rerun failed"
fi
grep -q 'chr1	2	12,12,0,0' "$OUT_CSV" || fail "rastair_mbiasparser rerun did not replace the numeric rows"
p3_assert_scratch_clean "$SB" "rastair_mbiasparser rerun"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser-fail.log" STUB_FAIL=1; then
    fail "rastair_mbiasparser masked a failing plot_mbias.R"
fi
grep '^error: ' "$TMPDIR_TEST/p3-mbparser-fail.log" | grep -q 'plot_mbias.R failed for sample S1' \
    || fail "rastair_mbiasparser plot failure lacks detail"
[ ! -e "$OUT_PDF" ] && [ ! -e "$OUT_CSV" ] \
    || fail "rastair_mbiasparser left stale outputs after failure"
p3_assert_scratch_clean "$SB" "rastair_mbiasparser failure"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser-notxt.log" STUB_OMIT_TXT=1; then
    fail "rastair_mbiasparser accepted empty plot_mbias.R stdout"
fi
grep -q 'plot_mbias.R produced no output for sample S1' "$TMPDIR_TEST/p3-mbparser-notxt.log" \
    || fail "rastair_mbiasparser empty-stdout error lacks detail"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser-nopdf.log" STUB_OMIT_PDF=1; then
    fail "rastair_mbiasparser accepted a missing PDF"
fi
grep -q 'plot_mbias.R wrote no PDF for sample S1' "$TMPDIR_TEST/p3-mbparser-nopdf.log" \
    || fail "rastair_mbiasparser missing-PDF error lacks detail"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser-nocsv.log" STUB_OMIT_CSV=1; then
    fail "rastair_mbiasparser accepted a missing CSV"
fi
grep -q 'parse_mbias.R wrote no CSV for sample S1' "$TMPDIR_TEST/p3-mbparser-nocsv.log" \
    || fail "rastair_mbiasparser missing-CSV error lacks detail"
p3_assert_scratch_clean "$SB" "rastair_mbiasparser output-guard cases"
printf 'stale\n' > "$OUT_PDF"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser-noin.log" \
    STUB_FAIL=1 >/dev/null 2>&1; then :; fi
mv "$SB/results/rastair/mbias/S1.rastair_mbias.txt" "$SB/results/rastair/mbias/S1.mbias.bak"
printf 'stale\n' > "$OUT_PDF"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mbparser.sh" "$TMPDIR_TEST/p3-mbparser-missing.log"; then
    fail "rastair_mbiasparser accepted a missing M-bias table"
fi
grep -q 'no M-bias table for sample S1' "$TMPDIR_TEST/p3-mbparser-missing.log" \
    || fail "rastair_mbiasparser missing-input error lacks detail"
[ ! -e "$OUT_PDF" ] || fail "rastair_mbiasparser left a stale PDF after missing input"
bc_mutate_remove_stale_clear rastair_mbiasparser .phase3-p3-mbparser.oxoflow \
    .phase3-p3-mut-mbparser.oxoflow
expanded_instance rastair_mbiasparser rastair_mbiasparser_cohort_S1 \
    .phase3-p3-mut-mbparser.oxoflow "$TMPDIR_TEST/p3-mut-mbparser.sh"
mv "$SB/results/rastair/mbias/S1.mbias.bak" "$SB/results/rastair/mbias/S1.rastair_mbias.txt"
printf 'stale\n' > "$OUT_PDF"; printf 'stale\n' > "$OUT_CSV"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mut-mbparser.sh" "$TMPDIR_TEST/p3-mut-mbparser.log" STUB_FAIL=1; then
    fail "rastair_mbiasparser mutation unexpectedly succeeded"
fi
grep -q stale "$OUT_PDF" && grep -q stale "$OUT_CSV" \
    || fail "mutation self-test: removing stale clearing did not leave the old outputs"

echo "==> M-P3-4 bcftools_stats executed success/rerun/failure/mutation"
p3_make_variant .phase3-p3-bcfstats.oxoflow aligner=bwameth taps=true \
    taps_caller=rastair2 accept_rastair2_license=true
expanded_instance bcftools_stats bcftools_stats_cohort_S1 .phase3-p3-bcfstats.oxoflow \
    "$TMPDIR_TEST/p3-bcfstats.sh"
SB="$TMPDIR_TEST/p3-bcfstats-sb"
mkdir -p "$SB/results/rastair2/call" "$SB/results/rastair2/bcftools_stats" "$SB/stubs" "$SB/tmp"
printf 'VCF\n' > "$SB/results/rastair2/call/S1.vcf.gz"
printf 'TBI\n' > "$SB/results/rastair2/call/S1.vcf.gz.tbi"
make_stub "$SB/stubs/bcftools" <<'STUB'
#!/usr/bin/env bash
printf 'bcftools %s\n' "$*" >> "${STUB_LOG:?}"
[ "${STUB_FAIL:-0}" = 1 ] && { echo "injected bcftools failure" >&2; exit 1; }
last=""; for a in "$@"; do last=$a; done
[ -s "$last" ] || { echo "missing VCF input: $last" >&2; exit 1; }
[ "${STUB_EMPTY:-0}" = 1 ] && exit 0
printf 'SN\t0\tnumber of samples:\t1\nSN\t0\tnumber of records:\t%s\n' "${STUB_TAG:-7}"
STUB
BCF_OUT="$SB/results/rastair2/bcftools_stats/S1.bcftools_stats.txt"
printf 'stale\n' > "$BCF_OUT"
if ! p3_run_shell "$SB" "$TMPDIR_TEST/p3-bcfstats.sh" "$TMPDIR_TEST/p3-bcfstats.log" STUB_TAG=7; then
    cat "$TMPDIR_TEST/p3-bcfstats.log" >&2
    fail "bcftools_stats success shell failed"
fi
grep -q 'number of records:	7' "$BCF_OUT" || fail "bcftools_stats did not publish numeric statistics"
grep -qx 'bcftools stats results/rastair2/call/S1.vcf.gz' "$SB/calls.log" \
    || fail "bcftools_stats did not invoke bcftools stats on the VCF"
p3_assert_scratch_clean "$SB" "bcftools_stats success"
if ! p3_run_shell "$SB" "$TMPDIR_TEST/p3-bcfstats.sh" "$TMPDIR_TEST/p3-bcfstats-rerun.log" STUB_TAG=9; then
    fail "bcftools_stats rerun failed"
fi
grep -q 'number of records:	9' "$BCF_OUT" || fail "bcftools_stats rerun did not replace the statistics"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-bcfstats.sh" "$TMPDIR_TEST/p3-bcfstats-fail.log" STUB_FAIL=1; then
    fail "bcftools_stats masked a failing bcftools"
fi
grep '^error: ' "$TMPDIR_TEST/p3-bcfstats-fail.log" | grep -q 'bcftools stats failed for sample S1' \
    || fail "bcftools_stats failure error lacks detail"
[ ! -e "$BCF_OUT" ] || fail "bcftools_stats left stale output after failure"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-bcfstats.sh" "$TMPDIR_TEST/p3-bcfstats-empty.log" STUB_EMPTY=1; then
    fail "bcftools_stats accepted empty output"
fi
grep -q 'bcftools stats wrote no output for sample S1' "$TMPDIR_TEST/p3-bcfstats-empty.log" \
    || fail "bcftools_stats empty-output error lacks detail"
[ ! -e "$BCF_OUT" ] || fail "bcftools_stats published an empty output"
p3_assert_scratch_clean "$SB" "bcftools_stats failure/empty"
mv "$SB/results/rastair2/call/S1.vcf.gz" "$SB/results/rastair2/call/S1.vcf.bak"
printf 'stale\n' > "$BCF_OUT"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-bcfstats.sh" "$TMPDIR_TEST/p3-bcfstats-missing.log"; then
    fail "bcftools_stats accepted a missing VCF"
fi
[ ! -e "$BCF_OUT" ] || fail "bcftools_stats left stale output after missing input"
bc_mutate_remove_stale_clear bcftools_stats .phase3-p3-bcfstats.oxoflow \
    .phase3-p3-mut-bcfstats.oxoflow
expanded_instance bcftools_stats bcftools_stats_cohort_S1 .phase3-p3-mut-bcfstats.oxoflow \
    "$TMPDIR_TEST/p3-mut-bcfstats.sh"
mv "$SB/results/rastair2/call/S1.vcf.bak" "$SB/results/rastair2/call/S1.vcf.gz"
printf 'stale\n' > "$BCF_OUT"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mut-bcfstats.sh" "$TMPDIR_TEST/p3-mut-bcfstats.log" STUB_FAIL=1; then
    fail "bcftools_stats mutation unexpectedly succeeded"
fi
grep -qx stale "$BCF_OUT" || fail "mutation self-test: removing stale clearing left the old bcftools output"

echo "==> M-P3-4 rastair2 mbias bwameth/bwamem/bwamem3 executed (stale clear, failure, scratch)"
p3_r2mbias_case() {
    local aligner=$1
    if [ "$aligner" = bwamem ]; then
        p3_make_variant ".phase3-p3-r2mb-$aligner.oxoflow" aligner="$aligner" \
            taps_caller=rastair2 accept_rastair2_license=true
    else
        p3_make_variant ".phase3-p3-r2mb-$aligner.oxoflow" aligner="$aligner" taps=true \
            taps_caller=rastair2 accept_rastair2_license=true
    fi
    expanded_instance "rastair2_mbias_$aligner" "rastair2_mbias_${aligner}_cohort_S1" \
        ".phase3-p3-r2mb-$aligner.oxoflow" "$TMPDIR_TEST/p3-r2mb-$aligner.sh"
    local sb="$TMPDIR_TEST/p3-r2mb-$aligner-sb"
    mkdir -p "$sb/bin" "$sb/results/$aligner/deduplicated" "$sb/results/rastair2/mbias" \
        "$sb/refs/FastaRef" "$sb/tmp" "$sb/stubs"
    cp -R "$P3_ROOT/bin/." "$sb/bin/"
    printf 'BAM\n' > "$sb/results/$aligner/deduplicated/S1.markdup.sorted.bam"
    printf '>chr1\nACGT\n' > "$sb/refs/FastaRef/reference.fa"
    printf 'chr1\t1000\t7\t60\t61\n' > "$sb/refs/FastaRef/reference.fa.fai"
    make_stub "$sb/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected rastair failure" >&2; exit 1; fi
sub=$1; shift
if [ "$sub" = "per-read" ]; then
    bed=""; args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--bed" ] && bed=${args[$((i + 1))]}; done
    printf 'chr1\t0\t1\t0\t0\t0\t0\t0\t0\t3\n' | gzip > "$bed"
elif [ "$sub" = "mbias" ]; then
    printf 'CUTOFF=chr1\t10,10,0,0,0,0\t20,20,0,0,0,0\n' > chr1_cutoffs.txt
    if [ "${STUB_OMIT:-0}" = 1 ]; then
        :
    elif [ "${STUB_EMPTY:-0}" = 1 ]; then
        : > qc_report.html
    else
        printf '<html><body>mbias plot</body></html>\n' > qc_report.html
    fi
else
    echo "unexpected rastair subcommand: $sub" >&2
    exit 1
fi
STUB
    local html="$sb/results/rastair2/mbias/S1.mbias.html"
    local cut="$sb/results/rastair2/mbias/S1.cutoffs.txt"
    printf 'stale\n' > "$html"; printf 'stale\n' > "$cut"
    if ! p3_run_shell "$sb" "$TMPDIR_TEST/p3-r2mb-$aligner.sh" "$TMPDIR_TEST/p3-r2mb-$aligner.log"; then
        cat "$TMPDIR_TEST/p3-r2mb-$aligner.log" >&2
        fail "rastair2_mbias_$aligner success shell failed"
    fi
    grep -q 'mbias plot' "$html" && ! grep -q stale "$html" \
        || fail "rastair2_mbias_$aligner did not replace the stale HTML"
    grep -q 'CUTOFF=chr1' "$cut" \
        || fail "rastair2_mbias_$aligner did not publish the selected cutoffs"
    p3_assert_scratch_clean "$sb" "rastair2_mbias_$aligner success"
    printf 'stale\n' > "$html"; printf 'stale\n' > "$cut"
    if p3_run_shell "$sb" "$TMPDIR_TEST/p3-r2mb-$aligner.sh" "$TMPDIR_TEST/p3-r2mb-$aligner-fail.log" STUB_FAIL=1; then
        fail "rastair2_mbias_$aligner masked a failing per-read"
    fi
    [ ! -e "$html" ] && [ ! -e "$cut" ] \
        || fail "rastair2_mbias_$aligner left stale outputs after failure"
    p3_assert_scratch_clean "$sb" "rastair2_mbias_$aligner failure"
    if p3_run_shell "$sb" "$TMPDIR_TEST/p3-r2mb-$aligner.sh" "$TMPDIR_TEST/p3-r2mb-$aligner-omit.log" STUB_OMIT=1; then
        fail "rastair2_mbias_$aligner accepted a missing M-bias HTML"
    fi
    [ ! -e "$html" ] && [ ! -e "$cut" ] \
        || fail "rastair2_mbias_$aligner published outputs when the HTML was missing"
    p3_assert_scratch_clean "$sb" "rastair2_mbias_$aligner omitted-HTML"
    printf 'stale\n' > "$html"; printf 'stale\n' > "$cut"
    if p3_run_shell "$sb" "$TMPDIR_TEST/p3-r2mb-$aligner.sh" "$TMPDIR_TEST/p3-r2mb-$aligner-empty.log" STUB_EMPTY=1; then
        fail "rastair2_mbias_$aligner accepted an empty M-bias HTML"
    fi
    [ ! -e "$html" ] && [ ! -e "$cut" ] \
        || fail "rastair2_mbias_$aligner left stale outputs after empty HTML failure"
    p3_assert_scratch_clean "$sb" "rastair2_mbias_$aligner empty-HTML"
}
p3_r2mbias_case bwameth
p3_r2mbias_case bwamem
p3_r2mbias_case bwamem3
for aligner in bwameth bwamem3; do
    rule="rastair2_mbias_$aligner"
    bc_mutate_remove_stale_clear "$rule" ".phase3-p3-r2mb-$aligner.oxoflow" \
        ".phase3-p3-mut-r2mb-$aligner.oxoflow"
    expanded_instance "$rule" "${rule}_cohort_S1" \
        ".phase3-p3-mut-r2mb-$aligner.oxoflow" "$TMPDIR_TEST/p3-mut-r2mb-$aligner.sh"
    SB="$TMPDIR_TEST/p3-r2mb-$aligner-sb"
    printf 'stale\n' > "$SB/results/rastair2/mbias/S1.mbias.html"
    printf 'stale\n' > "$SB/results/rastair2/mbias/S1.cutoffs.txt"
    if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mut-r2mb-$aligner.sh" \
        "$TMPDIR_TEST/p3-mut-r2mb-$aligner.log" STUB_FAIL=1; then
        fail "mutation self-test: $rule mutation unexpectedly succeeded"
    fi
    grep -qx stale "$SB/results/rastair2/mbias/S1.mbias.html" \
        && grep -qx stale "$SB/results/rastair2/mbias/S1.cutoffs.txt" \
        || fail "mutation self-test: removing $rule stale clearing did not leave stale outputs"
    p3_assert_scratch_clean "$SB" "mutation $rule"
done

echo "==> M-P3-4 rastair 0.8/2 call and bwamem3 mbias stale-clear mutation self-tests"
# rastair_mbias_bwamem3 (candidate BAM fallback route)
p3_make_variant .phase3-p3-mut-r8mb-bwamem3.oxoflow aligner=bwamem3 taps=true
bc_mutate_remove_stale_clear rastair_mbias_bwamem3 \
    .phase3-p3-mut-r8mb-bwamem3.oxoflow .phase3-p3-mut-r8mb-bwamem3-mut.oxoflow
expanded_instance rastair_mbias_bwamem3 rastair_mbias_bwamem3_cohort_S1 \
    .phase3-p3-mut-r8mb-bwamem3-mut.oxoflow "$TMPDIR_TEST/p3-mut-r8mb.sh"
SB="$TMPDIR_TEST/p3-mut-r8mb-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/rastair/mbias" \
    "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
printf 'stale mbias\n' > "$SB/results/rastair/mbias/S1.rastair_mbias.txt"
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mut-r8mb.sh" "$TMPDIR_TEST/p3-mut-r8mb.log"; then
    fail "mutation self-test: rastair_mbias_bwamem3 mutation unexpectedly succeeded"
fi
grep -qx 'stale mbias' "$SB/results/rastair/mbias/S1.rastair_mbias.txt" \
    || fail "mutation self-test: removing rastair_mbias_bwamem3 stale clearing did not leave the stale output"
p3_assert_scratch_clean "$SB" "rastair_mbias_bwamem3 mutation"

# rastair_call_bwamem / rastair_call_bwamem3
p3_stale_mutation_call() {
    local aligner=$1
    p3_make_variant ".phase3-p3-mut-r8call-$aligner.oxoflow" aligner="$aligner" taps=true
    bc_mutate_remove_stale_clear "rastair_call_$aligner" \
        ".phase3-p3-mut-r8call-$aligner.oxoflow" ".phase3-p3-mut-r8call-$aligner-mut.oxoflow"
    expanded_instance "rastair_call_$aligner" "rastair_call_${aligner}_cohort_S1" \
        ".phase3-p3-mut-r8call-$aligner-mut.oxoflow" "$TMPDIR_TEST/p3-mut-r8call-$aligner.sh"
    local sb="$TMPDIR_TEST/p3-mut-r8call-$aligner-sb"
    mkdir -p "$sb/results/$aligner/deduplicated" "$sb/results/rastair/mbiasparser" \
        "$sb/results/rastair/call" "$sb/refs/FastaRef" "$sb/stubs" "$sb/tmp"
    printf 'BAM\n' > "$sb/results/$aligner/deduplicated/S1.markdup.sorted.bam"
    printf '1,2,3,4\n5,6,7,8\n' > "$sb/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
    printf '>chr1\nACGT\n' > "$sb/refs/FastaRef/reference.fa"
    make_stub "$sb/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
    printf 'stale call\n' > "$sb/results/rastair/call/S1.rastair_call.txt"
    if p3_run_shell "$sb" "$TMPDIR_TEST/p3-mut-r8call-$aligner.sh" \
        "$TMPDIR_TEST/p3-mut-r8call-$aligner.log"; then
        fail "mutation self-test: rastair_call_$aligner mutation unexpectedly succeeded"
    fi
    grep -qx 'stale call' "$sb/results/rastair/call/S1.rastair_call.txt" \
        || fail "mutation self-test: removing rastair_call_$aligner stale clearing did not leave the stale output"
    p3_assert_scratch_clean "$sb" "rastair_call_$aligner mutation"
}
p3_stale_mutation_call bwamem
p3_stale_mutation_call bwamem3

# rastair2_call
p3_make_variant .phase3-p3-mut-r2call.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true
bc_mutate_remove_stale_clear rastair2_call .phase3-p3-mut-r2call.oxoflow \
    .phase3-p3-mut-r2call-mut.oxoflow
expanded_instance rastair2_call rastair2_call_cohort_S1 \
    .phase3-p3-mut-r2call-mut.oxoflow "$TMPDIR_TEST/p3-mut-r2call.sh"
SB="$TMPDIR_TEST/p3-mut-r2call-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/rastair2/call" \
    "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
make_stub "$SB/stubs/rastair" <<'STUB'
#!/usr/bin/env bash
exit 1
STUB
for ext in vcf.gz vcf.gz.tbi bed.gz bed.gz.tbi; do
    printf 'stale %s\n' "$ext" > "$SB/results/rastair2/call/S1.$ext"
done
if p3_run_shell "$SB" "$TMPDIR_TEST/p3-mut-r2call.sh" "$TMPDIR_TEST/p3-mut-r2call.log"; then
    fail "mutation self-test: rastair2_call mutation unexpectedly succeeded"
fi
for ext in vcf.gz vcf.gz.tbi bed.gz bed.gz.tbi; do
    grep -qx "stale $ext" "$SB/results/rastair2/call/S1.$ext" \
        || fail "mutation self-test: removing rastair2_call stale clearing did not leave stale $ext"
done
p3_assert_scratch_clean "$SB" "rastair2_call mutation"

# ---------------------------------------------------------------------------
echo "==> M-P3-5 multiqc_versions executed exact upstream 5.0.0 keys/values"
expanded_to multiqc_versions main.oxoflow "$TMPDIR_TEST/p3-versions.sh"
SB="$TMPDIR_TEST/p3-versions-sb"
mkdir -p "$SB/results/pipeline_info" "$SB/tmp"
if ! p3_run_shell "$SB" "$TMPDIR_TEST/p3-versions.sh" "$TMPDIR_TEST/p3-versions.log"; then
    cat "$TMPDIR_TEST/p3-versions.log" >&2
    fail "multiqc_versions shell failed"
fi
python3 - "$SB/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml" <<'PY'
import sys

def parse(path):
    out = {}
    cur = None
    for line in open(path, encoding="utf-8"):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if not line.startswith(" "):
            cur = line.split(":", 1)[0].strip()
            out[cur] = {}
        else:
            k, v = line.strip().split(":", 1)
            out[cur][k.strip()] = v.strip()
    return out

got = parse(sys.argv[1])
new_keys = {
    "GUNZIP": {"gunzip": "1.13"},
    "CAT_FASTQ": {"cat": "9.5"},
    "BISMARK_GENOMEPREPARATION_BOWTIE": {"bismark": "3.6.0"},
    "BISMARK_GENOMEPREPARATION_HISAT": {"bismark": "3.6.0"},
    "SAMTOOLS_SORT_PRESEQ": {"samtools": "1.25"},
    "SAMTOOLS_INDEX_ALIGNMENTS": {"samtools": "1.25"},
    "SAMTOOLS_INDEX_DEDUPLICATED": {"samtools": "1.25"},
    "SAMTOOLS_COLLATE": {"samtools": "1.25"},
    "SELECT_REGION_PAIRS": {"samtools": "1.25"},
    "BWA_INDEX": {"bwa": "0.7.19-r1273"},
    "BWA_MEM": {"bwa": "0.7.19-r1273", "samtools": "1.22.1"},
    "UNTAR_BISMARK": {"untar": "1.34"},
    "UNTAR_BWAMETH": {"untar": "1.34"},
    "UNTAR_BWAMEM": {"untar": "1.34"},
    "METHYLSIEVE_REGIONS": {"methylsieve": "0.3.0"},
    "FGUMI_SORT_TEMPLATE": {"fgumi": "0.9.0"},
    "FGUMI_SORT_COORDINATE": {"fgumi": "0.9.0"},
    "METHYLATION_SUMMARY_TARGETS": {"gawk": "5.3.1"},
    "WIDEN_TARGETS_CPG": {"bedtools": "2.31.1"},
    "FILTER_BEDGRAPH_TARGETS": {"bedtools": "2.31.1"},
    "FILTER_COV_TARGETS": {"bedtools": "2.31.1"},
    "MERGE_TARGETS": {"bedtools": "2.31.1"},
}
def check_versions(got):
    for k, v in new_keys.items():
        assert got.get(k) == v, f"version key {k}: expected {v}, got {got.get(k)}"
    assert got.get("METHYLATION_SUMMARY") == {"gawk": "5.3.1"}, got.get("METHYLATION_SUMMARY")
    assert got.get("METHYLATION_SUMMARY_TARGETS") == {"gawk": "5.3.1"}
    assert got.get("FGUMI_FASTQ") == {"fgumi": "0.9.0", "gzip": "1.14"}
    assert got.get("SAMTOOLS_COLLATE") == {"samtools": "1.25"}
    assert not any(k.startswith("PARABRICKS") for k in got), "Parabricks versions must be omitted"

check_versions(got)
# Mutation self-tests: altering a newly added value or deleting a key must
# make the checker fail.
mut = {k: dict(v) for k, v in got.items()}
mut["GUNZIP"]["gunzip"] = "1.14"
try:
    check_versions(mut)
except AssertionError:
    pass
else:
    raise SystemExit("mutation self-test: altered GUNZIP version was still accepted")
mut2 = {k: dict(v) for k, v in got.items()}
del mut2["CAT_FASTQ"]
try:
    check_versions(mut2)
except AssertionError:
    pass
else:
    raise SystemExit("mutation self-test: removed CAT_FASTQ key was still accepted")
print(f"M-P3-5 versions checks passed: {len(got)} keys")
PY
python3 - "$P3_ROOT/main.oxoflow" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
part = re.search(r'name = "multiqc_versions".*?shell = """(.*?)"""', text, re.S).group(1)
for key in ("GUNZIP", "CAT_FASTQ", "SAMTOOLS_COLLATE", "SELECT_REGION_PAIRS",
            "BISMARK_GENOMEPREPARATION_BOWTIE", "METHYLATION_SUMMARY_TARGETS"):
    assert key + ":" in part, f"multiqc_versions shell missing {key}"
assert "PARABRICKS" not in part
assert re.search(r'METHYLATION_SUMMARY:\n  gawk: 5\.3\.1\n(?:[A-Z]|$)', part), \
    "METHYLATION_SUMMARY must emit only gawk like upstream 5.0.0"
print("M-P3-5 static versions shell checks passed")
PY

# ---------------------------------------------------------------------------
echo "==> #6 config_guard meth_cutoff validation matrix (Groovy truthiness)"
p3_guard_nowarn cutoff-empty .phase3-p3-dedup-b3.oxoflow 'meth_cutoff must be'
for case_def in "zero:0" "minuszero:-0" "pluszero:+0" "zzero:00" "zzzero:000" \
                "positive:5" "minusone:-1" "plusfive:+5" "maxint:2147483647" "minint:-2147483648"; do
    tag=${case_def%%:*}
    v=${case_def#*:}
    p3_make_variant ".phase3-p3-cut-ok-$tag.oxoflow" meth_cutoff="$v"
    p3_guard_nowarn "cut-ok-$tag" ".phase3-p3-cut-ok-$tag.oxoflow" 'meth_cutoff'
done
for case_def in "abc:must be empty" "1.5:must be empty" "1e3:must be empty" "overmax:outside the signed 32-bit" "undermin:outside the signed 32-bit" "doubleminus:must be empty"; do
    tag=${case_def%%:*}
    expected=${case_def#*:}
    case "$tag" in
        overmax) v=2147483648 ;;
        undermin) v=-2147483649 ;;
        doubleminus) v=--1 ;;
        *) v=$tag ;;
    esac
    p3_make_variant ".phase3-p3-cut-bad-$tag.oxoflow" meth_cutoff="$v"
    p3_guard_fail "cut-bad-$tag" ".phase3-p3-cut-bad-$tag.oxoflow" "$expected"
done

echo "==> #6 extractor shell executes 0/empty/-0/+0/positive/negative cutoff branches"
p3_make_variant .phase3-p3-cut-base.oxoflow
P3_A6_PREFIX="S1_1_val_1_bismark_bt2_pe.deduplicated"
p3_make_extractor_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'extractor %s\n' "$*" >> "$STUB_LOG"
prefix="S1_1_val_1_bismark_bt2_pe.deduplicated"
: | gzip > "$prefix.bedGraph.gz"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip > "$prefix.bismark.cov.gz"
printf 'splitting report\n' > "${prefix}_splitting_report.txt"
printf 'mbias\n' > "$prefix.M-bias.txt"
abs="$PWD"
for ctx in CpG CHG CHH; do
    for st in OT OB CTOT CTOB; do
        base="${ctx}_${st}_${prefix}.txt.gz"
        if [ "$ctx" = CpG ]; then
            printf 'data %s %s\n' "$ctx" "$st" | gzip > "$base"
            printf '%s/%s contains data ->\tkept\n' "$abs" "$base"
        else
            printf '%s/%s was empty ->\tdeleted\n' "$abs" "$base"
        fi
    done
done
STUB
}
P3_EXT_SB="$TMPDIR_TEST/p3-cut-ext-sb"
mkdir -p "$P3_EXT_SB/bin" "$P3_EXT_SB/results/bismark/deduplicated" "$P3_EXT_SB/stubs" "$P3_EXT_SB/tmp"
cp -R "$P3_ROOT/bin/." "$P3_EXT_SB/bin/"
: > "$P3_EXT_SB/results/bismark/deduplicated/${P3_A6_PREFIX}.bam"
p3_make_extractor_stub "$P3_EXT_SB/stubs/bismark_methylation_extractor"
for case_def in "empty::no" "zero:0:no" "minuszero:-0:no" "pluszero:+0:no" "zzero:00:no" "positive:5:yes" "negative:-1:yes" "plusfive:+5:yes"; do
    tag=${case_def%%:*}
    rest=${case_def#*:}
    v=${rest%%:*}
    expected=${rest##*:}
    wf=".phase3-p3-cut-ext-$tag.oxoflow"
    p3_make_variant "$wf" meth_cutoff="$v"
    expanded_instance bismark_methylationextractor bismark_methylationextractor_cohort_S1 \
        "$wf" "$TMPDIR_TEST/p3-cut-ext-$tag.sh"
    : > "$P3_EXT_SB/calls.log"
    if ! p3_run_shell "$P3_EXT_SB" "$TMPDIR_TEST/p3-cut-ext-$tag.sh" "$TMPDIR_TEST/p3-cut-ext-$tag.log"; then
        cat "$TMPDIR_TEST/p3-cut-ext-$tag.log" >&2
        fail "extractor meth_cutoff=$v shell failed"
    fi
    if [ "$expected" = yes ]; then
        grep -q -- "extractor .*--cutoff $v" "$P3_EXT_SB/calls.log" \
            || { cat "$P3_EXT_SB/calls.log" >&2; fail "extractor did not pass --cutoff $v"; }
    else
        if grep -q -- 'extractor .*--cutoff' "$P3_EXT_SB/calls.log"; then
            cat "$P3_EXT_SB/calls.log" >&2
            fail "extractor passed --cutoff for zero/empty meth_cutoff=$v"
        fi
    fi
    p3_assert_scratch_clean "$P3_EXT_SB" "extractor meth_cutoff=$v"
done

echo "==> #6 control_bismark_calls extractor executes the same cutoff branches"
p3_ctrl_cut_case() {
    local tag=$1 v=$2 expected=$3
    local wf=".phase3-p3-cut-ctrl-$tag.oxoflow"
    p3_make_variant "$wf" "control_fasta=$P3_CTRL_FA" meth_cutoff="$v"
    expanded_instance control_bismark_calls control_bismark_calls_cohort_S1 \
        "$wf" "$TMPDIR_TEST/p3-cut-ctrl-$tag.sh"
    local sb="$TMPDIR_TEST/p3-cut-ctrl-$tag-sb"
    p2_control_prep_sb "$sb" S1 no
    if ! p3_run_shell "$sb" "$TMPDIR_TEST/p3-cut-ctrl-$tag.sh" "$TMPDIR_TEST/p3-cut-ctrl-$tag.log"; then
        cat "$TMPDIR_TEST/p3-cut-ctrl-$tag.log" >&2
        fail "control_bismark_calls meth_cutoff=$v shell failed"
    fi
    if [ "$expected" = yes ]; then
        grep -q -- "extractor .*--cutoff $v" "$sb/calls.log" \
            || { cat "$sb/calls.log" >&2; fail "control extractor did not pass --cutoff $v"; }
    else
        if grep -q -- 'extractor .*--cutoff' "$sb/calls.log"; then
            cat "$sb/calls.log" >&2
            fail "control extractor passed --cutoff for zero/empty meth_cutoff=$v"
        fi
    fi
    p3_assert_scratch_clean "$sb" "control extractor meth_cutoff=$v"
}
p3_ctrl_cut_case empty '' no
p3_ctrl_cut_case zero 0 no
p3_ctrl_cut_case minuszero -0 no
p3_ctrl_cut_case zzero 00 no
p3_ctrl_cut_case positive 5 yes
p3_ctrl_cut_case negative -1 yes

echo "==> #6 static: all extractor and control shells share the zero guard"
python3 - "$P3_ROOT/main.oxoflow" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
rules = {}
for part in parts:
    m = re.search(r'^name = "([^"]+)"$', part, re.M)
    if m:
        rules[m.group(1)] = part
guard = r'''if [ -n "${OXO_CFG_METH_CUTOFF}" ] && ! printf '%s\n' "${OXO_CFG_METH_CUTOFF}" | grep -Eq '^[+-]?0+$'; then'''
for rule in ("bismark_methylationextractor", "bismark_methylationextractor_comprehensive",
             "bismark_methylationextractor_se", "bismark_methylationextractor_se_comprehensive",
             "control_bismark_calls"):
    assert guard in rules[rule], f"{rule} does not use the zero-aware cutoff guard"
assert 'OXO_CFG_METH_CUTOFF = "{config.meth_cutoff}"' in rules["bismark_methylationextractor"]
assert 'OXO_CFG_METH_CUTOFF = "{config.meth_cutoff}"' in rules["control_bismark_calls"]
# Control reads cutoff guard must be in config_guard.
assert "meth_cutoff must be empty (no flag) or a whole number" in rules["config_guard"]
assert "outside the signed 32-bit integer range" in rules["config_guard"]
print("meth_cutoff static guard checks passed for 5 shells")
PY

echo "==> #6 mutation: plain -n guard emits --cutoff 0; no validation accepts abc"
python3 - "$P3_ROOT/.phase3-p3-cut-ext-zero.oxoflow" "$P3_ROOT/.phase3-p3-mut-cut-ext.oxoflow" <<'PY'
import re, sys
src, dst = sys.argv[1:]
s = open(src).read()
old = '''if [ -n "${OXO_CFG_METH_CUTOFF}" ] && ! printf '%s\\n' "${OXO_CFG_METH_CUTOFF}" | grep -Eq '^[+-]?0+$'; then args="$args --cutoff ${OXO_CFG_METH_CUTOFF}"; fi'''
new = '''if [ -n "${OXO_CFG_METH_CUTOFF}" ]; then args="$args --cutoff ${OXO_CFG_METH_CUTOFF}"; fi'''
pat = re.compile(r'(name = "bismark_methylationextractor".*?shell = """\n)(.*?)(\n""")', re.S)
def mut(m):
    assert old in m.group(2)
    return m.group(1) + m.group(2).replace(old, new, 1) + m.group(3)
s2, n = pat.subn(mut, s, count=1)
assert n == 1
open(dst, 'w').write(s2)
PY
expanded_instance bismark_methylationextractor bismark_methylationextractor_cohort_S1 \
    .phase3-p3-mut-cut-ext.oxoflow "$TMPDIR_TEST/p3-mut-cut-ext.sh"
: > "$P3_EXT_SB/calls.log"
if ! p3_run_shell "$P3_EXT_SB" "$TMPDIR_TEST/p3-mut-cut-ext.sh" "$TMPDIR_TEST/p3-mut-cut-ext.log"; then
    cat "$TMPDIR_TEST/p3-mut-cut-ext.log" >&2
    fail "mutation self-test: the plain -n extractor mutation unexpectedly failed"
fi
grep -q -- 'extractor .*--cutoff 0' "$P3_EXT_SB/calls.log" \
    || fail "mutation self-test: plain -n did not emit --cutoff 0 (test would not catch it)"
python3 - "$P3_ROOT/.phase3-p3-cut-bad-abc.oxoflow" "$P3_ROOT/.phase3-p3-mut-cut-guard.oxoflow" <<'PY'
import sys
src, dst = sys.argv[1:]
s = open(src).read()
old = '''if [ -n "${OXO_CFG_METH_CUTOFF}" ]; then
    if ! printf '%s\\n' "${OXO_CFG_METH_CUTOFF}" | grep -Eq '^[+-]?[0-9]+$'; then
        fail "meth_cutoff must be empty (no flag) or a whole number (e.g. 0, 5 or -1), got '${OXO_CFG_METH_CUTOFF}'"
    elif ! awk -v v="${OXO_CFG_METH_CUTOFF}" 'BEGIN { exit !(v >= -2147483648 && v <= 2147483647) }'; then
        fail "meth_cutoff '${OXO_CFG_METH_CUTOFF}' is outside the signed 32-bit integer range accepted upstream"
    fi
fi'''
assert old in s, "config_guard meth_cutoff validation block not found"
open(dst, 'w').write(s.replace(old, "if false; then\n    :\nfi", 1))
PY
if ! p3_guard_shell .phase3-p3-mut-cut-guard.oxoflow mut-cut-guard; then
    cat "$TMPDIR_TEST/p3-guard-mut-cut-guard.log" >&2
    fail "mutation self-test: config_guard failed with the meth_cutoff validation disabled"
fi
if grep -q 'meth_cutoff must be' "$TMPDIR_TEST/p3-guard-mut-cut-guard.log"; then
    fail "mutation self-test: disabling meth_cutoff validation still rejected abc"
fi
