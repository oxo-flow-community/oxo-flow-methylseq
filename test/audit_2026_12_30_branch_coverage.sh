#!/usr/bin/env bash
# Branch-coverage audit tests (2026-12-30).
#
# Sourced by test/run.sh after the shared helpers are defined. These tests
# execute the rendered rule shells with deterministic local stubs (preseq,
# Trim Galore, Bismark, extractor, MethylDackel, dupblaster, bwameth.py,
# samtools, Picard, rastair and its methylKit converter) and with an injected
# failing `cat` for the software-versions writer. No network or real tools are
# used. Plan assertions cover the gated rule selection; executed shell tests
# cover the declared outputs, numeric content, failure injection, stale-output
# clearing and mutation self-tests.

bc_assert_gate_off() {
    local plan=$1 rule=$2 message=$3
    if plan_rule_state "$plan" "$rule" "run:"; then
        fail "$message"
    fi
    if [ "$ENGINE_OPTIONAL_ANY_SKIP" = 1 ] && is_optional_any_rule "$rule" \
        && plan_rule_state "$plan" "$rule" "skip: optional inputs missing\]"; then
        fail "$message"
    fi
}

bc_run_shell() {
    local sb=$1 shell=$2 log=$3
    shift 3
    ( cd "$sb" && env TMPDIR="${BC_TMPDIR:-$sb/tmp}" \
        PATH="$sb/stubs:$PATH" STUB_LOG="${BC_STUB_LOG:-$sb/calls.log}" \
        "$@" bash "$shell" ) > "$log" 2>&1
}

bc_assert_scratch_clean() {
    local sb=$1 context=$2
    if [ -n "$(find "$sb/tmp" -mindepth 1 -print -quit 2>/dev/null)" ]; then
        find "$sb/tmp" -mindepth 1 -maxdepth 2 -print >&2
        fail "$context leaked scratch files under TMPDIR"
    fi
}

# Remove the guard line(s) that clear the declared output(s) before running a
# tool, and prove the caller's stale-output assertion fails on the mutation.
bc_mutate_remove_stale_clear() {
    local rule=$1 src=$2 dst=$3
    python3 - "$rule" "$src" "$dst" <<'PY'
import re
import sys

rule, src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
parts = re.split(r"(?=\[\[rules\]\])", text)
found = 0
for i, part in enumerate(parts):
    if not re.search(r'^name = "' + re.escape(rule) + r'"$', part, re.M):
        continue
    match = re.search(r'shell = """\n(.*?)\n"""', part, re.S)
    assert match, f"no shell for {rule}"
    lines = match.group(1).splitlines(True)
    kept = [line for line in lines
            if not line.lstrip().startswith('rm -f "{output[0]}"')]
    removed = len(lines) - len(kept)
    assert removed >= 1, f"no stale-clear line in {rule}"
    new_body = "".join(kept).rstrip("\n")
    parts[i] = part[:match.start(1)] + new_body + part[match.end(1):]
    found += 1
assert found == 1, f"rule {rule} found {found} times"
open(dst, "w", encoding="utf-8").write("".join(parts))
PY
}

# Picard -Xmx is derived from the engine's effective_memory_mb, which is
# host-clamped. Derive the expected heap from the rendered shell instead of
# assuming host RAM, and exercise deterministic low/high memory bounds.
bc_assert_rendered_heap() {
    local shell=$1 calls=$2 label=$3
    python3 - "$shell" "$calls" "$label" <<'PY'
import re
import sys

shell_name, calls_name, label = sys.argv[1:]
shell = open(shell_name, encoding="utf-8").read()
m = re.search(r'(?m)^XMX=\$\(\(\s*(\d+)\s*\*\s*8\s*/\s*10\s*\)\)\s*$', shell)
assert m, f"{label}: rendered shell has no numeric effective-memory XMX formula"
effective_mb = int(m.group(1))
assert effective_mb > 0, (label, effective_mb)
expected = effective_mb * 8 // 10
lines = [line for line in open(calls_name, encoding="utf-8").read().splitlines()
         if line.startswith("picard ")]
assert len(lines) == 1, (label, lines)
args = lines[0].split()[1:]
assert args[0] == f"-Xmx{expected}M", (label, effective_mb, args[0], expected)
PY
}

bc_rewrite_effective_memory_shell() {
    local src=$1 dst=$2 effective_mb=$3
    python3 - "$src" "$dst" "$effective_mb" <<'PY'
import re
import sys

src, dst, effective_mb = sys.argv[1:]
text = open(src, encoding="utf-8").read()
new_text, count = re.subn(
    r'(?m)^XMX=\$\(\(\s*\d+\s*\*\s*8\s*/\s*10\s*\)\)\s*$',
    f'XMX=$(({effective_mb} * 8 / 10))',
    text,
    count=1,
)
assert count == 1, (src, count)
open(dst, "w", encoding="utf-8").write(new_text)
PY
}

bc_assert_picard_heap_bounds() {
    local shell=$1 sb=$2 label=$3 numerator expected rewritten
    for numerator in 4096 73728; do
        expected=$((numerator * 8 / 10))
        rewritten="$sb/heap-$numerator.sh"
        bc_rewrite_effective_memory_shell "$shell" "$rewritten" "$numerator"
        rm -f "$sb/calls.log"
        bc_run_shell "$sb" "$rewritten" "$sb/heap-$numerator.log" STUB_TAG=77 \
            || { sed -n '1,160p' "$sb/heap-$numerator.log" >&2; fail "$label heap bounds shell failed at ${numerator}MB"; }
        python3 - "$sb/calls.log" "$expected" "$label" "$numerator" <<'PY'
import sys
calls_name, expected, label, numerator = sys.argv[1:]
expected = int(expected)
lines = [line for line in open(calls_name, encoding="utf-8").read().splitlines()
         if line.startswith("picard ")]
assert len(lines) == 1, (label, lines)
args = lines[0].split()[1:]
assert args[0] == f"-Xmx{expected}M", (label, numerator, args[0], expected)
PY
    done
    bc_assert_scratch_clean "$sb" "$label heap bounds"
}

bc_write_preseq_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'preseq %s\n' "$*" >> "${STUB_LOG:?}"
args=("$@")
out=""
for ((i = 0; i < ${#args[@]}; i++)); do
    if [ "${args[$i]}" = "-output" ]; then out="${args[$((i + 1))]}"; fi
done
input="${args[${#args[@]} - 1]}"
if [ ! -f "$input" ]; then
    echo "preseq: missing input BAM $input" >&2
    exit 1
fi
if [ "${STUB_FAIL:-0}" = 1 ]; then
    if [ -n "$out" ]; then printf '# partial preseq table\n' > "$out"; fi
    echo "injected preseq failure" >&2
    exit 1
fi
if [ "${STUB_EMPTY:-0}" = 1 ]; then
    echo "injected preseq empty output" >&2
    exit 0
fi
tag=${STUB_TAG:-500}
{
    printf '# TOTAL_READS\tEXPECTED_DISTINCT\tEXPECTED_DISTINCT_SD\n'
    printf '100\t95.5\t1.2\n'
    printf '%s\t400.25\t5.0\n' "$tag"
    printf '1000\t700.5\t8.5\n'
} > "$out"
printf 'preseq lc_extrap done tag=%s input=%s\n' "$tag" "$input" >&2
STUB
}

echo "==> branch coverage: run_preseq gate matrix (all aligners)"
make_variant .phase3-bc-preseq-on.oxoflow run_preseq=true
make_variant .phase3-bc-preseq-off.oxoflow
for a in bismark bismark_hisat bwameth bwamem bwamem3; do
    "$OXO" dry-run .phase3-bc-preseq-on.oxoflow --samples first:1 aligner=$a \
        > "$TMPDIR_TEST/bc-preseq-on-$a.plan" 2>&1
    case "$a" in
        bismark|bismark_hisat) active=preseq_lcextrap ;;
        bwameth|bwamem) active=preseq_lcextrap_alt ;;
        bwamem3) active=preseq_lcextrap_bwamem3 ;;
    esac
    assert_runs "$TMPDIR_TEST/bc-preseq-on-$a.plan" "$active" \
        "run_preseq=true aligner=$a did not plan $active"
    for r in preseq_lcextrap preseq_lcextrap_alt preseq_lcextrap_bwamem3; do
        [ "$r" = "$active" ] && continue
        bc_assert_gate_off "$TMPDIR_TEST/bc-preseq-on-$a.plan" "$r" \
            "run_preseq=true aligner=$a wrongly planned $r"
    done

    "$OXO" dry-run .phase3-bc-preseq-off.oxoflow --samples first:1 aligner=$a \
        > "$TMPDIR_TEST/bc-preseq-off-$a.plan" 2>&1
    for r in preseq_lcextrap preseq_lcextrap_alt preseq_lcextrap_bwamem3; do
        bc_assert_gate_off "$TMPDIR_TEST/bc-preseq-off-$a.plan" "$r" \
            "run_preseq=false aligner=$a wrongly planned $r"
    done
done

echo "==> branch coverage: preseq executed shell (bismark PE/SE, alt, bwamem3 fallback)"
bc_write_preseq_stub "$TMPDIR_TEST/bc-preseq-stub"
make_variant .phase3-bc-preseq-bis.oxoflow run_preseq=true
expanded_instance preseq_lcextrap preseq_lcextrap_cohort_S1 .phase3-bc-preseq-bis.oxoflow \
    "$TMPDIR_TEST/bc-preseq-bis.sh"
SB="$TMPDIR_TEST/bc-preseq-bis-sb"
mkdir -p "$SB/results/bismark/deduplicated" "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
cp "$TMPDIR_TEST/bc-preseq-stub" "$SB/stubs/preseq"
chmod +x "$SB/stubs/preseq"
OUT="$SB/results/bismark/preseq/S1.lc_extrap.txt"
LOG="$SB/results/bismark/preseq/log/S1.command.log"
mkdir -p "$(dirname "$OUT")" "$(dirname "$LOG")"
printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-bis.sh" "$SB/success.log" \
    || { sed -n '1,160p' "$SB/success.log" >&2; fail "preseq_lcextrap bismark PE shell failed"; }
grep -qE '^preseq lc_extrap -verbose -bam -pe -output .+/preseq_lcextrap\.S1\.[A-Za-z0-9]+/S1\.lc_extrap\.txt results/bismark/deduplicated/S1\.deduplicated\.sorted\.bam$' \
    "$SB/calls.log" || fail "preseq_lcextrap did not pass the upstream PE preseq command"
awk -F '\t' '$1 == 500 && $2 == 400.25 && $3 == 5.0 { a=1 } $1 == 1000 && $2 == 700.5 { b=1 } END { exit (a && b) ? 0 : 1 }' \
    "$OUT" || fail "preseq_lcextrap did not publish the deterministic lc_extrap table"
grep -q 'preseq lc_extrap done tag=500 input=results/bismark/deduplicated/S1.deduplicated.sorted.bam' \
    "$LOG" || fail "preseq_lcextrap did not publish the preseq stderr command log"
[ ! -e "$SB/S1.lc_extrap.txt" ] && [ ! -e "$SB/S1.command.log" ] \
    || fail "preseq_lcextrap wrote outputs in the shared cwd"
bc_assert_scratch_clean "$SB" "preseq_lcextrap"

printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-bis.sh" "$SB/rerun.log" STUB_TAG=700 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "preseq_lcextrap rerun shell failed"; }
awk -F '\t' '$1 == 700 && $2 == 400.25 && $3 == 5.0 { ok=1 } END { exit ok ? 0 : 1 }' \
    "$OUT" || fail "preseq_lcextrap rerun did not replace the stale table"
grep -q 'preseq lc_extrap done tag=700' "$LOG" \
    || fail "preseq_lcextrap rerun did not replace the stale command log"
! grep -q stale "$OUT" "$LOG" || fail "preseq_lcextrap rerun kept stale content"
bc_assert_scratch_clean "$SB" "preseq_lcextrap rerun"

printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-bis.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "preseq_lcextrap accepted a failing preseq"
fi
grep -q 'preseq lc_extrap failed for sample S1' "$SB/fail.log" \
    || fail "preseq_lcextrap failure error lacks detail"
[ ! -e "$OUT" ] && [ ! -e "$LOG" ] \
    || fail "preseq_lcextrap left stale or partial outputs after failure"
bc_assert_scratch_clean "$SB" "preseq_lcextrap failure"

printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-bis.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "preseq_lcextrap accepted an empty preseq table"
fi
grep -q 'preseq wrote no lc_extrap output for sample S1' "$SB/empty.log" \
    || fail "preseq_lcextrap empty-output error lacks detail"
[ ! -e "$OUT" ] && [ ! -e "$LOG" ] \
    || fail "preseq_lcextrap published outputs after an empty preseq run"
bc_assert_scratch_clean "$SB" "preseq_lcextrap empty"

bc_mutate_remove_stale_clear preseq_lcextrap .phase3-bc-preseq-bis.oxoflow \
    .phase3-bc-mut-preseq.oxoflow
expanded_instance preseq_lcextrap preseq_lcextrap_cohort_S1 .phase3-bc-mut-preseq.oxoflow \
    "$TMPDIR_TEST/bc-mut-preseq.sh"
printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-preseq.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "preseq mutation unexpectedly succeeded"
fi
grep -qx 'stale_lc' "$OUT" && grep -qx 'stale_log' "$LOG" \
    || fail "preseq mutation self-test did not expose the missing stale-output guard"

make_se_variant .phase3-bc-preseq-se.oxoflow run_preseq=true
expanded_instance preseq_lcextrap preseq_lcextrap_cohort_S3 .phase3-bc-preseq-se.oxoflow \
    "$TMPDIR_TEST/bc-preseq-se.sh"
SB="$TMPDIR_TEST/bc-preseq-se-sb"
mkdir -p "$SB/results/bismark/deduplicated" "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bismark/deduplicated/S3.deduplicated.sorted.bam"
cp "$TMPDIR_TEST/bc-preseq-stub" "$SB/stubs/preseq"
chmod +x "$SB/stubs/preseq"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-se.sh" "$SB/success.log" STUB_TAG=800 \
    || { sed -n '1,160p' "$SB/success.log" >&2; fail "preseq_lcextrap SE shell failed"; }
grep -qE '^preseq lc_extrap -verbose -bam -output .+/preseq_lcextrap\.S3\.[A-Za-z0-9]+/S3\.lc_extrap\.txt results/bismark/deduplicated/S3\.deduplicated\.sorted\.bam$' \
    "$SB/calls.log" || fail "preseq_lcextrap SE did not omit -pe and use the S3 BAM"
if grep -q -- ' -pe ' "$SB/calls.log"; then
    fail "preseq_lcextrap SE still passed -pe"
fi
awk -F '\t' '$1 == 800 && $2 == 400.25 { ok=1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bismark/preseq/S3.lc_extrap.txt" \
    || fail "preseq_lcextrap SE did not publish the S3 table"
bc_assert_scratch_clean "$SB" "preseq_lcextrap SE"

for a in bwameth bwamem; do
    make_variant .phase3-bc-preseq-alt-$a.oxoflow run_preseq=true aligner=$a
    expanded_instance preseq_lcextrap_alt preseq_lcextrap_alt_cohort_S1 \
        .phase3-bc-preseq-alt-$a.oxoflow "$TMPDIR_TEST/bc-preseq-alt-$a.sh"
    SB="$TMPDIR_TEST/bc-preseq-alt-$a-sb"
    mkdir -p "$SB/results/$a/deduplicated" "$SB/results/$a/preseq/log" \
        "$SB/stubs" "$SB/tmp"
    printf 'BAM\n' > "$SB/results/$a/deduplicated/S1.markdup.sorted.bam"
    cp "$TMPDIR_TEST/bc-preseq-stub" "$SB/stubs/preseq"
    chmod +x "$SB/stubs/preseq"
    OUT="$SB/results/$a/preseq/S1.lc_extrap.txt"
    printf 'stale_lc\n' > "$OUT"
    rm -f "$SB/calls.log"
    bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-alt-$a.sh" "$SB/success.log" \
        || { sed -n '1,160p' "$SB/success.log" >&2; fail "preseq_lcextrap_alt $a shell failed"; }
    grep -qE "^preseq lc_extrap -verbose -bam -pe -output .+/preseq_lcextrap_alt\\.S1\\.[A-Za-z0-9]+/S1\\.lc_extrap\\.txt results/$a/deduplicated/S1\\.markdup\\.sorted\\.bam$" \
        "$SB/calls.log" || fail "preseq_lcextrap_alt $a did not pass the expected BAM/output"
    awk -F '\t' '$1 == 500 && $2 == 400.25 { ok=1 } END { exit ok ? 0 : 1 }' "$OUT" \
        || fail "preseq_lcextrap_alt $a did not publish the table"
    bc_assert_scratch_clean "$SB" "preseq_lcextrap_alt $a"
done
# rerun overwrite on the alt branch
SB="$TMPDIR_TEST/bc-preseq-alt-bwameth-sb"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-alt-bwameth.sh" "$SB/rerun.log" STUB_TAG=901 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "preseq_lcextrap_alt rerun shell failed"; }
awk -F '\t' '$1 == 901 && $2 == 400.25 { ok=1 } END { exit ok ? 0 : 1 }' \
    "$SB/results/bwameth/preseq/S1.lc_extrap.txt" \
    || fail "preseq_lcextrap_alt rerun did not replace the stale table"
OUT="$SB/results/bwameth/preseq/S1.lc_extrap.txt"
LOG="$SB/results/bwameth/preseq/log/S1.command.log"
printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-alt-bwameth.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "preseq_lcextrap_alt accepted a failing preseq"
fi
grep -q 'preseq lc_extrap failed for sample S1' "$SB/fail.log" \
    || fail "preseq_lcextrap_alt failure error lacks detail"
[ ! -e "$OUT" ] && [ ! -e "$LOG" ] \
    || fail "preseq_lcextrap_alt left stale or partial outputs after failure"
bc_assert_scratch_clean "$SB" "preseq_lcextrap_alt failure"
printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-alt-bwameth.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "preseq_lcextrap_alt accepted an empty preseq table"
fi
grep -q 'preseq wrote no lc_extrap output for sample S1' "$SB/empty.log" \
    || fail "preseq_lcextrap_alt empty-output error lacks detail"
[ ! -e "$OUT" ] && [ ! -e "$LOG" ] \
    || fail "preseq_lcextrap_alt published outputs after an empty preseq run"
bc_assert_scratch_clean "$SB" "preseq_lcextrap_alt empty"
bc_mutate_remove_stale_clear preseq_lcextrap_alt .phase3-bc-preseq-alt-bwameth.oxoflow \
    .phase3-bc-mut-preseq-alt.oxoflow
expanded_instance preseq_lcextrap_alt preseq_lcextrap_alt_cohort_S1 \
    .phase3-bc-mut-preseq-alt.oxoflow "$TMPDIR_TEST/bc-mut-preseq-alt.sh"
printf 'stale_lc\n' > "$OUT"
printf 'stale_log\n' > "$LOG"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-preseq-alt.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "preseq alt mutation unexpectedly succeeded"
fi
grep -qx 'stale_lc' "$OUT" && grep -qx 'stale_log' "$LOG" \
    || fail "preseq alt mutation self-test did not expose the missing stale-output guard"

make_variant .phase3-bc-preseq-b3.oxoflow run_preseq=true aligner=bwamem3
expanded_instance preseq_lcextrap_bwamem3 preseq_lcextrap_bwamem3_cohort_S1 \
    .phase3-bc-preseq-b3.oxoflow "$TMPDIR_TEST/bc-preseq-b3.sh"
SB="$TMPDIR_TEST/bc-preseq-b3-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/bwamem3/alignments" \
    "$SB/results/bwamem3/preseq/log" "$SB/stubs" "$SB/tmp"
printf 'DEDUP\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'ALIGN\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
cp "$TMPDIR_TEST/bc-preseq-stub" "$SB/stubs/preseq"
chmod +x "$SB/stubs/preseq"
OUT="$SB/results/bwamem3/preseq/S1.lc_extrap.txt"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-b3.sh" "$SB/success.log" STUB_TAG=1001 \
    || { sed -n '1,160p' "$SB/success.log" >&2; fail "preseq_lcextrap_bwamem3 dedup shell failed"; }
grep -qE '^preseq lc_extrap -verbose -bam -pe -output .+/preseq_lcextrap_bwamem3\.S1\.[A-Za-z0-9]+/S1\.lc_extrap\.txt results/bwamem3/deduplicated/S1\.markdup\.sorted\.bam$' \
    "$SB/calls.log" || fail "preseq_lcextrap_bwamem3 did not prefer the deduplicated BAM"
awk -F '\t' '$1 == 1001 && $2 == 400.25 { ok=1 } END { exit ok ? 0 : 1 }' "$OUT" \
    || fail "preseq_lcextrap_bwamem3 did not publish the table"
rm -f "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam" "$SB/calls.log"
printf 'stale_lc\n' > "$OUT"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-b3.sh" "$SB/fallback.log" STUB_TAG=1002 \
    || { sed -n '1,160p' "$SB/fallback.log" >&2; fail "preseq_lcextrap_bwamem3 fallback shell failed"; }
grep -qE '^preseq lc_extrap -verbose -bam -pe -output .+/preseq_lcextrap_bwamem3\.S1\.[A-Za-z0-9]+/S1\.lc_extrap\.txt results/bwamem3/alignments/S1\.sorted\.bam$' \
    "$SB/calls.log" || fail "preseq_lcextrap_bwamem3 did not fall back to the sorted alignment BAM"
awk -F '\t' '$1 == 1002 && $2 == 400.25 { ok=1 } END { exit ok ? 0 : 1 }' "$OUT" \
    || fail "preseq_lcextrap_bwamem3 fallback did not replace the stale table"
rm -f "$SB/results/bwamem3/alignments/S1.sorted.bam"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-preseq-b3.sh" "$SB/missing.log" STUB_TAG=1003; then
    fail "preseq_lcextrap_bwamem3 accepted a missing BAM"
fi
grep -q 'preseq_lc_extrap failed for sample S1\|preseq lc_extrap failed for sample S1' \
    "$SB/missing.log" || fail "preseq_lcextrap_bwamem3 missing-input failure lacks detail"
[ ! -e "$OUT" ] || fail "preseq_lcextrap_bwamem3 left a table after missing-input failure"
bc_assert_scratch_clean "$SB" "preseq_lcextrap_bwamem3"

echo "==> branch coverage: skip_multiqc gate matrix (all aligners)"
make_variant .phase3-bc-skipmqc-on.oxoflow skip_multiqc=true
make_variant .phase3-bc-skipmqc-off.oxoflow
for a in bismark bismark_hisat bwameth bwamem bwamem3; do
    "$OXO" dry-run .phase3-bc-skipmqc-on.oxoflow --samples first:1 aligner=$a \
        > "$TMPDIR_TEST/bc-skipmqc-on-$a.plan" 2>&1
    for r in multiqc multiqc_bwameth multiqc_bwamem multiqc_bwamem3; do
        bc_assert_gate_off "$TMPDIR_TEST/bc-skipmqc-on-$a.plan" "$r" \
            "skip_multiqc=true aligner=$a wrongly planned $r"
    done
    assert_runs "$TMPDIR_TEST/bc-skipmqc-on-$a.plan" multiqc_versions \
        "skip_multiqc=true aligner=$a did not plan multiqc_versions"

    "$OXO" dry-run .phase3-bc-skipmqc-off.oxoflow --samples first:1 aligner=$a \
        > "$TMPDIR_TEST/bc-skipmqc-off-$a.plan" 2>&1
    case "$a" in
        bismark|bismark_hisat) expected=multiqc ;;
        bwameth) expected=multiqc_bwameth ;;
        bwamem) expected=multiqc_bwamem ;;
        bwamem3) expected=multiqc_bwamem3 ;;
    esac
    assert_runs "$TMPDIR_TEST/bc-skipmqc-off-$a.plan" "$expected" \
        "skip_multiqc=false aligner=$a did not plan $expected"
    for r in multiqc multiqc_bwameth multiqc_bwamem multiqc_bwamem3; do
        [ "$r" = "$expected" ] && continue
        bc_assert_gate_off "$TMPDIR_TEST/bc-skipmqc-off-$a.plan" "$r" \
            "skip_multiqc=false aligner=$a wrongly planned $r"
    done
    assert_runs "$TMPDIR_TEST/bc-skipmqc-off-$a.plan" multiqc_versions \
        "skip_multiqc=false aligner=$a did not plan multiqc_versions"
done

echo "==> branch coverage: config_guard flag routing"
for opt in non_directional pbat zymo single_cell rrbs nomeseq em_seq accel; do
    guard_run "bc-5base-$opt" "can't be combined with --taps/--illumina_5base" \
        aligner=bismark taps=true "$opt=true"
done
for opt in pbat non_directional zymo single_cell; do
    guard_run "bc-b3-$opt" 'aligner = bwamem3 only supports directional libraries' \
        aligner=bwamem3 "$opt=true"
done
# The engine does not surface stderr from successful rules, so execute the
# rendered config_guard shell directly to observe the warning/acceptance.
for bc_case in bismark bwamem3; do
    if [ "$bc_case" = bismark ]; then
        make_variant .phase3-bc-guard-dup-bismark.oxoflow aligner=bismark \
            dupblaster_sequencing_duplicates=true
    else
        make_variant .phase3-bc-guard-dup-bwamem3.oxoflow aligner=bwamem3 \
            dupblaster_sequencing_duplicates=true
    fi
    expanded_to config_guard ".phase3-bc-guard-dup-$bc_case.oxoflow" \
        "$TMPDIR_TEST/bc-guard-dup-$bc_case.sh"
    SB="$TMPDIR_TEST/bc-guard-dup-$bc_case-sb"
    mkdir -p "$SB/stubs" "$SB/tmp"
    bc_run_shell "$SB" "$TMPDIR_TEST/bc-guard-dup-$bc_case.sh" \
        "$SB/run.log" \
        || { sed -n '1,160p' "$SB/run.log" >&2; fail "config_guard rejected dupblaster_sequencing_duplicates on $bc_case"; }
    if [ "$bc_case" = bismark ]; then
        grep -q '^warning: --dupblaster_sequencing_duplicates only applies when dupblaster marks duplicates' \
            "$SB/run.log" \
            || fail "config_guard did not warn about dupblaster_sequencing_duplicates on bismark"
    else
        if grep -q '^warning: --dupblaster_sequencing_duplicates only applies' "$SB/run.log"; then
            fail "config_guard warned about dupblaster_sequencing_duplicates on bwamem3"
        fi
    fi
done
rm -rf .oxo-flow

echo "==> branch coverage: Trim Galore trimming-preset option assembly"
bc_write_trimgalore_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected trim_galore failure" >&2; exit 1; fi
printf '@S1/1\nACGT\n+\nIIII\n' | gzip -c > S1_1_val_1.fq.gz
printf '@S1/2\nTGCA\n+\nIIII\n' | gzip -c > S1_2_val_2.fq.gz
printf 'Trim report R1\n' > S1_1.fastq.gz_trimming_report.txt
printf 'Trim report R2\n' > S1_2.fastq.gz_trimming_report.txt
printf '{"sample":"S1"}\n' > S1_1.fastq.gz_trimming_report.json
printf '{"sample":"S1"}\n' > S1_2.fastq.gz_trimming_report.json
case " $* " in
    *" --fastqc "*)
        for f in S1_1_raw_fastqc.html S1_2_raw_fastqc.html \
            S1_1_raw_fastqc.zip S1_2_raw_fastqc.zip \
            S1_1_val_1_fastqc.html S1_2_val_2_fastqc.html \
            S1_1_val_1_fastqc.zip S1_2_val_2_fastqc.zip; do
            printf 'fastqc %s\n' "$f" > "$f"
        done
        ;;
esac
STUB
}
bc_write_trimgalore_stub "$TMPDIR_TEST/bc-trimgalore-stub"
for tc in pbat single_cell accel em_seq zymo rrbs_nd non_directional skip_presets_accel explicit_clip_accel; do
    case "$tc" in
        pbat) flags=(pbat=true) ;;
        single_cell) flags=(single_cell=true) ;;
        accel) flags=(accel=true) ;;
        em_seq) flags=(em_seq=true) ;;
        zymo) flags=(zymo=true) ;;
        rrbs_nd) flags=(rrbs=true non_directional=true) ;;
        non_directional) flags=(non_directional=true) ;;
        skip_presets_accel) flags=(accel=true skip_trimming_presets=true) ;;
        explicit_clip_accel) flags=(accel=true clip_r1=3 clip_r2=4 three_prime_clip_r1=1 three_prime_clip_r2=2) ;;
    esac
    wf=".phase3-bc-tg-$tc.oxoflow"
    make_variant "$wf" ${flags[@]+"${flags[@]}"}
    expanded_instance trimgalore trimgalore_cohort_S1 "$wf" "$TMPDIR_TEST/bc-tg-$tc.sh"
    SB="$TMPDIR_TEST/bc-tg-$tc-sb"
    mkdir -p "$SB/test/fixtures/raw" "$SB/results/trimgalore/logs" \
        "$SB/results/trimgalore/fastqc/zips" "$SB/results/fastqc/zips" \
        "$SB/stubs" "$SB/tmp"
    printf '@R1\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
    printf '@R2\nTGCA\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
    cp "$TMPDIR_TEST/bc-trimgalore-stub" "$SB/stubs/trim_galore"
    chmod +x "$SB/stubs/trim_galore"
    bc_run_shell "$SB" "$TMPDIR_TEST/bc-tg-$tc.sh" "$SB/run.log" \
        || { sed -n '1,160p' "$SB/run.log" >&2; fail "trimgalore $tc shell failed"; }
    python3 - "$tc" "$SB/calls.log" <<'PY'
import sys
name, path = sys.argv[1:]
args = [line[4:] for line in open(path, encoding="utf-8").read().splitlines()
        if line.startswith("ARG=")]

def has(flag):
    return flag in args

def val(flag):
    idx = [i for i, item in enumerate(args) if item == flag]
    assert len(idx) == 1, f"{name}: {flag} appears {len(idx)} times in {args}"
    return args[idx[0] + 1]

def expect_clip(r1=None, r2=None, tp1=None, tp2=None):
    expected = {
        "--clip_r1": r1, "--clip_r2": r2,
        "--three_prime_clip_r1": tp1, "--three_prime_clip_r2": tp2,
    }
    for flag, value in expected.items():
        if value is None:
            assert flag not in args, f"{name}: unexpected {flag} in {args}"
        else:
            assert val(flag) == str(value), f"{name}: {flag}: {val(flag)} != {value}"

assert has("--fastqc_raw") and has("--fastqc"), args
assert val("--fastqc_args") == "-t 12", args
assert val("--cores") == "8" and has("--paired") and has("--gzip"), args
assert args[-2:] == ["S1_1.fastq.gz", "S1_2.fastq.gz"], args
assert ("--non_directional" in args) == (name == "rrbs_nd"), args
if name == "pbat":
    expect_clip(8, 8, 8, 8)
elif name == "single_cell":
    expect_clip(6, 6, 6, 6)
elif name == "accel":
    expect_clip(10, 15, 10, 10)
elif name in ("em_seq", "zymo"):
    expect_clip(10, 10, 10, 10)
elif name in ("rrbs_nd", "non_directional", "skip_presets_accel"):
    expect_clip()
    if name == "rrbs_nd":
        assert has("--rrbs"), args
    else:
        assert "--rrbs" not in args, args
elif name == "explicit_clip_accel":
    expect_clip(3, 4, 1, 2)
else:
    raise AssertionError(name)
PY
    [ -f "$SB/results/trimgalore/S1_1_val_1.fq.gz" ] \
        && [ -f "$SB/results/trimgalore/fastqc/S1_1_val_1_fastqc.html" ] \
        && [ -f "$SB/results/fastqc/zips/S1_1_raw_fastqc.zip" ] \
        || fail "trimgalore $tc did not publish the declared trimmed/FastQC outputs"
    gzip -t "$SB/results/trimgalore/S1_1_val_1.fq.gz" \
        || fail "trimgalore $tc trimmed R1 is not valid gzip"
done

echo "==> branch coverage: Bismark aligner option assembly"
bc_write_bismark_align_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected bismark failure" >&2; exit 1; fi
printf 'BAM\n' > S1_1_val_1_bismark_bt2_pe.bam
printf 'report\n' > S1_1_val_1_bismark_bt2_PE_report.txt
STUB
}
bc_write_bismark_align_stub "$TMPDIR_TEST/bc-bismark-align-stub"
for bc_case in default pbat single_cell zymo non_directional em_seq; do
    case "$bc_case" in
        default) flags=() ;;
        pbat) flags=(pbat=true) ;;
        single_cell) flags=(single_cell=true) ;;
        zymo) flags=(zymo=true) ;;
        non_directional) flags=(non_directional=true) ;;
        em_seq) flags=(em_seq=true) ;;
    esac
    wf=".phase3-bc-bismark-$bc_case.oxoflow"
    make_variant "$wf" ${flags[@]+"${flags[@]}"}
    expanded_instance bismark_align bismark_align_cohort_S1 "$wf" "$TMPDIR_TEST/bc-bismark-$bc_case.sh"
    SB="$TMPDIR_TEST/bc-bismark-$bc_case-sb"
    mkdir -p "$SB/results/trimgalore" "$SB/results/bismark/alignments/logs" \
        "$SB/refs/BismarkIndex" "$SB/stubs" "$SB/tmp"
    printf '@R1\nACGT\n' | gzip -c > "$SB/results/trimgalore/S1_1_val_1.fq.gz"
    printf '@R2\nTGCA\n' | gzip -c > "$SB/results/trimgalore/S1_2_val_2.fq.gz"
    cp "$TMPDIR_TEST/bc-bismark-align-stub" "$SB/stubs/bismark"
    chmod +x "$SB/stubs/bismark"
    bc_run_shell "$SB" "$TMPDIR_TEST/bc-bismark-$bc_case.sh" "$SB/run.log" \
        || { sed -n '1,160p' "$SB/run.log" >&2; fail "bismark_align $bc_case shell failed"; }
    python3 - "$bc_case" "$SB/calls.log" <<'PY'
import sys
name, path = sys.argv[1:]
lines = [line for line in open(path, encoding="utf-8").read().splitlines()
         if line.startswith("bismark ")]
assert len(lines) == 1, lines
args = lines[0].split()[1:]

def val(flag):
    idx = [i for i, item in enumerate(args) if item == flag]
    assert len(idx) == 1, (name, flag, args)
    return args[idx[0] + 1]

assert "--bowtie2" in args and "--bam" in args, args
assert val("-1") == "results/trimgalore/S1_1_val_1.fq.gz", args
assert val("-2") == "results/trimgalore/S1_2_val_2.fq.gz", args
assert val("--genome") == "refs/BismarkIndex", args
if name == "pbat":
    assert "--pbat" in args and "--non_directional" not in args and "--maxins" not in args, args
    assert val("-p") == "6", args
elif name in ("single_cell", "zymo", "non_directional"):
    assert "--non_directional" in args and "--pbat" not in args and "--maxins" not in args, args
    assert val("-p") == "3", args
elif name == "em_seq":
    assert val("--maxins") == "1000", args
    assert "--pbat" not in args and "--non_directional" not in args, args
    assert val("-p") == "6", args
else:
    assert "--pbat" not in args and "--non_directional" not in args and "--maxins" not in args, args
    assert val("-p") == "6", args
PY
    [ -s "$SB/results/bismark/alignments/S1_1_val_1_bismark_bt2_pe.bam" ] \
        && [ -s "$SB/results/bismark/alignments/logs/S1_1_val_1_bismark_bt2_PE_report.txt" ] \
        || fail "bismark_align $bc_case did not publish its outputs"
done

echo "==> branch coverage: Bismark extractor no_overlap / skip_trimming_presets options"
bc_write_extractor_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'extractor %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected extractor failure" >&2; exit 1; fi
prefix=S1_1_val_1_bismark_bt2_pe.deduplicated
printf 'bedGraph\n' | gzip -c > "$prefix.bedGraph.gz"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip -c > "$prefix.bismark.cov.gz"
printf 'splitting report\n' > "${prefix}_splitting_report.txt"
printf 'mbias\n' > "$prefix.M-bias.txt"
for ctx in CpG CHG CHH; do
    for strand in OT OB CTOT CTOB; do
        printf '%s %s\n' "$ctx" "$strand" | gzip -c > "${ctx}_${strand}_${prefix}.txt.gz"
    done
done
printf 'extractor log line\n'
STUB
}
bc_write_extractor_stub "$TMPDIR_TEST/bc-extractor-stub"
for bc_case in default no_overlap_false accel accel_skip_presets; do
    case "$bc_case" in
        default) flags=() ;;
        no_overlap_false) flags=(no_overlap=false) ;;
        accel) flags=(accel=true) ;;
        accel_skip_presets) flags=(accel=true skip_trimming_presets=true) ;;
    esac
    wf=".phase3-bc-extractor-$bc_case.oxoflow"
    make_variant "$wf" ${flags[@]+"${flags[@]}"}
    expanded_instance bismark_methylationextractor bismark_methylationextractor_cohort_S1 \
        "$wf" "$TMPDIR_TEST/bc-extractor-$bc_case.sh"
    SB="$TMPDIR_TEST/bc-extractor-$bc_case-sb"
    mkdir -p "$SB/results/bismark/deduplicated" "$SB/stubs" "$SB/tmp"
    cp -R bin "$SB/bin"
    printf 'BAM\n' > "$SB/results/bismark/deduplicated/S1_1_val_1_bismark_bt2_pe.deduplicated.bam"
    cp "$TMPDIR_TEST/bc-extractor-stub" "$SB/stubs/bismark_methylation_extractor"
    chmod +x "$SB/stubs/bismark_methylation_extractor"
    bc_run_shell "$SB" "$TMPDIR_TEST/bc-extractor-$bc_case.sh" "$SB/run.log" \
        || { sed -n '1,200p' "$SB/run.log" >&2; fail "extractor $bc_case shell failed"; }
    python3 - "$bc_case" "$SB/calls.log" <<'PY'
import sys
name, path = sys.argv[1:]
lines = [line for line in open(path, encoding="utf-8").read().splitlines()
         if line.startswith("extractor ")]
assert len(lines) == 1, lines
args = lines[0].split()[1:]

def val(flag):
    idx = [i for i, item in enumerate(args) if item == flag]
    assert len(idx) == 1, (name, flag, args)
    return args[idx[0] + 1]

assert args[0] == "results/bismark/deduplicated/S1_1_val_1_bismark_bt2_pe.deduplicated.bam", args
assert "--bedGraph" in args and "--counts" in args and "--gzip" in args and "--report" in args, args
if name == "no_overlap_false":
    assert "--include_overlap" in args and "--no_overlap" not in args, args
    assert val("--ignore_r2") == "2", args
    assert val("--ignore_3prime_r2") == "2", args
elif name == "accel":
    assert "--no_overlap" in args and "--include_overlap" not in args, args
    assert "--ignore_r2" not in args, args
    assert "--ignore_3prime_r2" not in args, args
elif name == "accel_skip_presets":
    assert "--no_overlap" in args and "--include_overlap" not in args, args
    assert val("--ignore_r2") == "2", args
    assert val("--ignore_3prime_r2") == "2", args
else:
    assert "--no_overlap" in args and "--include_overlap" not in args, args
    assert val("--ignore_r2") == "2", args
    assert val("--ignore_3prime_r2") == "2", args
PY
    [ -s "$SB/results/bismark/methylation_calls/bedGraph/S1_1_val_1_bismark_bt2_pe.deduplicated.bedGraph.gz" ] \
        && [ -s "$SB/results/bismark/methylation_calls/methylation_calls/CpG_OT_S1_1_val_1_bismark_bt2_pe.deduplicated.txt.gz" ] \
        || fail "extractor $bc_case did not publish declared calls"
    gzip -t "$SB/results/bismark/methylation_calls/methylation_calls/CpG_OT_S1_1_val_1_bismark_bt2_pe.deduplicated.txt.gz" \
        || fail "extractor $bc_case published an invalid gzip call file"
done

echo "==> branch coverage: MethylDackel merge_context / ignore_flags options"
bc_write_methyldackel_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'MethylDackel %s\n' "$*" >> "${STUB_LOG:?}"
[ "$1" = extract ] || { echo "unexpected MethylDackel subcommand $1" >&2; exit 1; }
last=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do last=${args[$i]}; done
printf 'chr1\t500\t501\t50\t1\t1\n' > "${last%.bam}_CpG.bedGraph"
STUB
}
bc_write_methyldackel_stub "$TMPDIR_TEST/bc-methyldackel-stub"
for bc_case in default flags; do
    if [ "$bc_case" = flags ]; then
        flags=(aligner=bwameth merge_context=true ignore_flags=true)
    else
        flags=(aligner=bwameth)
    fi
    wf=".phase3-bc-methyldackel-$bc_case.oxoflow"
    make_variant "$wf" ${flags[@]+"${flags[@]}"}
    expanded_instance methyldackel_extract methyldackel_extract_cohort_S1 "$wf" \
        "$TMPDIR_TEST/bc-methyldackel-$bc_case.sh"
    SB="$TMPDIR_TEST/bc-methyldackel-$bc_case-sb"
    mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/methyldackel" \
        "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
    printf 'BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
    printf 'BAI\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
    printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
    printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
    cp "$TMPDIR_TEST/bc-methyldackel-stub" "$SB/stubs/MethylDackel"
    chmod +x "$SB/stubs/MethylDackel"
    bc_run_shell "$SB" "$TMPDIR_TEST/bc-methyldackel-$bc_case.sh" "$SB/run.log" \
        || { sed -n '1,160p' "$SB/run.log" >&2; fail "methyldackel $bc_case shell failed"; }
    if [ "$bc_case" = flags ]; then
        grep -q 'MethylDackel extract --mergeContext --ignoreFlags ' "$SB/calls.log" \
            || fail "methyldackel_extract did not pass --mergeContext --ignoreFlags"
    else
        if grep -q -- '--mergeContext\|--ignoreFlags' "$SB/calls.log"; then
            fail "methyldackel_extract passed merge/ignore flags when disabled"
        fi
    fi
    grep -q '^chr1	500	501	50	1	1$' "$SB/results/methyldackel/S1.markdup.sorted_CpG.bedGraph" \
        || fail "methyldackel $bc_case did not publish the bedGraph"
    bc_assert_scratch_clean "$SB" "methyldackel $bc_case"
done

echo "==> branch coverage: dupblaster_sequencing_duplicates option assembly"
bc_write_dupblaster_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'dupblaster %s\n' "$*" >> "${STUB_LOG:?}"
printf 'BAM\n' > S1.markdup.bam
printf 'metrics\n' > S1.markdup.duplicate-metrics.tsv
printf 'sampled\n' > S1.markdup.duplication-sampled.tsv
STUB
}
bc_write_dupblaster_stub "$TMPDIR_TEST/bc-dupblaster-stub"
for bc_case in off on; do
    if [ "$bc_case" = on ]; then
        flags=(aligner=bwamem3 dupblaster_sequencing_duplicates=true)
    else
        flags=(aligner=bwamem3)
    fi
    wf=".phase3-bc-dupblaster-$bc_case.oxoflow"
    make_variant "$wf" ${flags[@]+"${flags[@]}"}
    expanded_instance dupblaster dupblaster_cohort_S1 "$wf" \
        "$TMPDIR_TEST/bc-dupblaster-$bc_case.sh"
    SB="$TMPDIR_TEST/bc-dupblaster-$bc_case-sb"
    mkdir -p "$SB/results/bwamem3/alignments" \
        "$SB/results/bwamem3/deduplicated/dupblaster" \
        "$SB/results/bwamem3/deduplicated/dupblaster_metrics" \
        "$SB/stubs" "$SB/tmp"
    printf 'BAM\n' > "$SB/results/bwamem3/alignments/S1.unsorted.bam"
    cp "$TMPDIR_TEST/bc-dupblaster-stub" "$SB/stubs/dupblaster"
    chmod +x "$SB/stubs/dupblaster"
    bc_run_shell "$SB" "$TMPDIR_TEST/bc-dupblaster-$bc_case.sh" "$SB/run.log" \
        || { sed -n '1,160p' "$SB/run.log" >&2; fail "dupblaster $bc_case shell failed"; }
    if [ "$bc_case" = on ]; then
        if grep -q -- '--sequencing-duplicate-detection' "$SB/calls.log"; then
            fail "dupblaster passed --sequencing-duplicate-detection off when enabled"
        fi
    else
        grep -q -- '--sequencing-duplicate-detection off --compression-level 1' "$SB/calls.log" \
            || fail "dupblaster did not disable sequencing-duplicate detection by default"
    fi
    grep -q -- '--single-end-strategy picard-exact' "$SB/calls.log" \
        || fail "dupblaster did not keep the paired-end strategy"
    [ -f "$SB/results/bwamem3/deduplicated/dupblaster/S1.markdup.bam" ] \
        || fail "dupblaster $bc_case did not publish the marked BAM"
done

echo "==> branch coverage: bwameth_index use_mem2 option assembly"
make_variant .phase3-bc-bwameth-mem2.oxoflow aligner=bwameth use_mem2=true
expanded_instance bwameth_index bwameth_index .phase3-bc-bwameth-mem2.oxoflow \
    "$TMPDIR_TEST/bc-bwameth-mem2.sh"
SB="$TMPDIR_TEST/bc-bwameth-mem2-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/stubs" "$SB/tmp"
cp test/fixtures/refs/genome.fa "$SB/test/fixtures/refs/genome.fa"
make_stub "$SB/stubs/bwameth.py" <<'STUB'
#!/usr/bin/env bash
printf 'bwameth.py %s\n' "$*" >> "${STUB_LOG:?}"
last=""
for a in "$@"; do last=$a; done
for ext in amb ann bwt pac sa; do printf 'x\n' > "$last.$ext"; done
STUB
bc_run_shell "$SB" "$TMPDIR_TEST/bc-bwameth-mem2.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "bwameth_index use_mem2 shell failed"; }
grep -qx 'bwameth.py index-mem2 refs/BwamethIndex/genome.fa' "$SB/calls.log" \
    || fail "bwameth_index use_mem2 did not invoke bwameth.py index-mem2"
[ -s "$SB/refs/BwamethIndex/genome.fa.bwt" ] \
    || fail "bwameth_index use_mem2 did not publish the BWA index"

echo "==> branch coverage: samtools index family (executed, failure, stale/rerun)"
bc_write_samtools_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'samtools %s\n' "$*" >> "${STUB_LOG:?}"
args=("$@")
input="${args[${#args[@]} - 1]}"
if [ "${STUB_FAIL:-0}" = 1 ]; then
    printf 'partial\n' > "$input.bai"
    echo "injected samtools index failure" >&2
    exit 1
fi
if [ "${STUB_EMPTY:-0}" = 1 ]; then
    : > "$input.bai"
    echo "injected samtools index empty output" >&2
    exit 0
fi
if [ "${STUB_OMIT:-0}" = 1 ]; then
    echo "injected samtools index omitted output" >&2
    exit 0
fi
printf 'BAI\t%s\n' "${STUB_TAG:-42}" > "$input.bai"
STUB
}
bc_write_samtools_stub "$TMPDIR_TEST/bc-samtools-stub"
bc_samtools_case() {
    local rule=$1 inst=$2 input=$3
    shift 3
    local wf=".phase3-bc-sam-$rule.oxoflow"
    local sh="$TMPDIR_TEST/bc-sam-$rule.sh"
    local sb="$TMPDIR_TEST/bc-sam-$rule-sb"
    local out="$sb/$input.bai"
    make_variant "$wf" "$@"
    expanded_instance "$rule" "$inst" "$wf" "$sh"
    mkdir -p "$sb/$(dirname "$input")" "$sb/stubs" "$sb/tmp"
    printf 'BAM\n' > "$sb/$input"
    cp "$TMPDIR_TEST/bc-samtools-stub" "$sb/stubs/samtools"
    chmod +x "$sb/stubs/samtools"
    printf 'stale\n' > "$out"
    rm -f "$sb/calls.log"
    bc_run_shell "$sb" "$sh" "$sb/success.log" \
        || { sed -n '1,160p' "$sb/success.log" >&2; fail "$rule shell failed"; }
    grep -qx "samtools index -@ 2 $input" "$sb/calls.log" \
        || fail "$rule did not invoke samtools index -@ 2 on the declared BAM"
    grep -Fqx $'BAI\t42' "$out" || fail "$rule did not publish the deterministic index"
    printf 'stale\n' > "$out"
    rm -f "$sb/calls.log"
    bc_run_shell "$sb" "$sh" "$sb/rerun.log" STUB_TAG=43 \
        || { sed -n '1,160p' "$sb/rerun.log" >&2; fail "$rule rerun shell failed"; }
    grep -Fqx $'BAI\t43' "$out" || fail "$rule rerun did not replace the stale index"

    printf 'stale\n' > "$out"
    if bc_run_shell "$sb" "$sh" "$sb/fail.log" STUB_FAIL=1; then
        fail "$rule accepted a failing samtools index"
    fi
    grep -q 'error: samtools index failed for sample S1' "$sb/fail.log" \
        || fail "$rule failure error lacks detail"
    [ ! -e "$out" ] || fail "$rule left a stale/partial index after failure"

    printf 'stale\n' > "$out"
    if bc_run_shell "$sb" "$sh" "$sb/empty.log" STUB_EMPTY=1; then
        fail "$rule accepted an empty index"
    fi
    grep -q 'error: samtools index wrote no index for sample S1' "$sb/empty.log" \
        || fail "$rule empty-index error lacks detail"
    [ ! -e "$out" ] || fail "$rule left an empty index after failure"

    printf 'stale\n' > "$out"
    if bc_run_shell "$sb" "$sh" "$sb/omit.log" STUB_OMIT=1; then
        fail "$rule accepted a samtools run that omitted the index"
    fi
    [ ! -e "$out" ] || fail "$rule left a stale index after omission"
    bc_assert_scratch_clean "$sb" "$rule"
}
bc_samtools_case samtools_index samtools_index_cohort_S1 \
    results/bismark/deduplicated/S1.deduplicated.sorted.bam
bc_samtools_case samtools_index_alignment samtools_index_alignment_cohort_S1 \
    results/bwameth/alignments/S1.sorted.bam aligner=bwameth
bc_samtools_case samtools_index_deduplicated samtools_index_deduplicated_cohort_S1 \
    results/bwameth/deduplicated/S1.markdup.sorted.bam aligner=bwameth
bc_samtools_case samtools_index_deduplicated_bwamem samtools_index_deduplicated_bwamem_cohort_S1 \
    results/bwamem/deduplicated/S1.markdup.sorted.bam aligner=bwamem
bc_samtools_case samtools_index_deduplicated_bwamem3 samtools_index_deduplicated_bwamem3_cohort_S1 \
    results/bwamem3/deduplicated/S1.markdup.sorted.bam aligner=bwamem3 dedup_tool=picard

bc_mutate_remove_stale_clear samtools_index .phase3-bc-sam-samtools_index.oxoflow \
    .phase3-bc-mut-samtools.oxoflow
expanded_instance samtools_index samtools_index_cohort_S1 .phase3-bc-mut-samtools.oxoflow \
    "$TMPDIR_TEST/bc-mut-samtools.sh"
SB="$TMPDIR_TEST/bc-sam-samtools_index-sb"
printf 'stale\n' > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam.bai"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-samtools.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "samtools index mutation unexpectedly succeeded"
fi
[ -e "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam.bai" ] \
    || fail "samtools index mutation self-test did not expose the missing stale-clear guard"

echo "==> branch coverage: Picard AddOrReplaceReadGroups and CreateSequenceDictionary"
bc_write_picard_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'picard %s\n' "$*" >> "${STUB_LOG:?}"
out=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    if [ "${args[$i]}" = "--OUTPUT" ]; then out="${args[$((i + 1))]}"; fi
done
[ -n "$out" ] || { echo "picard stub: no --OUTPUT" >&2; exit 1; }
if [ "${STUB_FAIL:-0}" = 1 ]; then
    printf 'partial\n' > "$out"
    echo "injected Picard failure" >&2
    exit 1
fi
if [ "${STUB_EMPTY:-0}" = 1 ] || [ "${STUB_OMIT:-0}" = 1 ]; then
    [ "${STUB_EMPTY:-0}" = 1 ] && : > "$out"
    echo "injected Picard missing output" >&2
    exit 0
fi
case " $* " in
    *" AddOrReplaceReadGroups "*)
        printf 'BAM\t%s\n' "${STUB_TAG:-42}" > "$out" ;;
    *" CreateSequenceDictionary "*)
        printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n' > "$out" ;;
    *" CollectHsMetrics "*)
        printf 'BAIT_SET\tS1\nMEAN_TARGET_COVERAGE\t42.5\nTOTAL_READS\t%s\n' "${STUB_TAG:-123}" > "$out" ;;
    *)
        echo "picard stub: unexpected command" >&2
        exit 1 ;;
esac
printf 'picard stub done\n' >&2
STUB
}
bc_write_picard_stub "$TMPDIR_TEST/bc-picard-stub"

make_variant .phase3-bc-picard-arg.oxoflow aligner=bwamem
expanded_instance picard_addorreplacereadgroups picard_addorreplacereadgroups_cohort_S1 \
    .phase3-bc-picard-arg.oxoflow "$TMPDIR_TEST/bc-picard-arg.sh"
SB="$TMPDIR_TEST/bc-picard-arg-sb"
mkdir -p "$SB/results/bwamem/alignments" "$SB/results/bwamem/deduplicated" \
    "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bwamem/alignments/S1.sorted.bam"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
cp "$TMPDIR_TEST/bc-picard-stub" "$SB/stubs/picard"
chmod +x "$SB/stubs/picard"
OUT="$SB/results/bwamem/deduplicated/S1.bam"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-arg.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "picard_addorreplacereadgroups shell failed"; }
bc_assert_rendered_heap "$TMPDIR_TEST/bc-picard-arg.sh" "$SB/calls.log" \
    "picard_addorreplacereadgroups"
python3 - "$SB/calls.log" <<'PY'
import sys
lines = [line for line in open(sys.argv[1], encoding="utf-8").read().splitlines()
         if line.startswith("picard ")]
assert len(lines) == 1, lines
args = lines[0].split()[1:]
assert args[0].startswith("-Xmx") and args[0].endswith("M"), args
assert args[1] == "AddOrReplaceReadGroups", args
for flag, value in [("--RGID", "1"), ("--RGLB", "lib1"), ("--RGPL", "illumina"),
                    ("--RGPU", "unit1"), ("--RGSM", "sample1"),
                    ("--REFERENCE_SEQUENCE", "refs/FastaRef/reference.fa"),
                    ("--INPUT", "results/bwamem/alignments/S1.sorted.bam")]:
    assert args[args.index(flag) + 1] == value, (flag, args)
out = args[args.index("--OUTPUT") + 1]
assert "/picard_addorreplacereadgroups.S1." in out and out.endswith("/S1.bam"), out
PY
grep -Fqx $'BAM\t42' "$OUT" \
    || fail "picard_addorreplacereadgroups did not replace the stale BAM"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-arg.sh" "$SB/rerun.log" STUB_TAG=43 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "picard_addorreplacereadgroups rerun failed"; }
grep -Fqx $'BAM\t43' "$OUT" || fail "picard_addorreplacereadgroups rerun did not overwrite"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-arg.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "picard_addorreplacereadgroups accepted a failing Picard"
fi
grep -q 'Picard AddOrReplaceReadGroups failed for sample S1' "$SB/fail.log" \
    || fail "picard_addorreplacereadgroups failure lacks detail"
[ ! -e "$OUT" ] || fail "picard_addorreplacereadgroups left a stale BAM after failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-arg.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "picard_addorreplacereadgroups accepted an empty BAM"
fi
[ ! -e "$OUT" ] || fail "picard_addorreplacereadgroups published an empty BAM"
bc_assert_scratch_clean "$SB" "picard_addorreplacereadgroups"

bc_mutate_remove_stale_clear picard_addorreplacereadgroups .phase3-bc-picard-arg.oxoflow \
    .phase3-bc-mut-picard-arg.oxoflow
expanded_instance picard_addorreplacereadgroups picard_addorreplacereadgroups_cohort_S1 \
    .phase3-bc-mut-picard-arg.oxoflow "$TMPDIR_TEST/bc-mut-picard-arg.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-picard-arg.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "picard_addorreplacereadgroups mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "picard_addorreplacereadgroups mutation self-test did not expose missing stale clear"
bc_assert_picard_heap_bounds "$TMPDIR_TEST/bc-picard-arg.sh" "$SB" \
    "picard_addorreplacereadgroups"

make_variant .phase3-bc-picard-seqdict.oxoflow run_targeted_sequencing=true \
    collecthsmetrics=true target_regions_file=test/fixtures/refs/targets.bed
expanded_to picard_createsequencedictionary .phase3-bc-picard-seqdict.oxoflow \
    "$TMPDIR_TEST/bc-picard-seqdict.sh"
SB="$TMPDIR_TEST/bc-picard-seqdict-sb"
mkdir -p "$SB/refs/FastaRef" "$SB/refs/RefDict" "$SB/stubs" "$SB/tmp"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
cp "$TMPDIR_TEST/bc-picard-stub" "$SB/stubs/picard"
chmod +x "$SB/stubs/picard"
OUT="$SB/refs/RefDict/reference.dict"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-seqdict.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "picard_createsequencedictionary shell failed"; }
bc_assert_rendered_heap "$TMPDIR_TEST/bc-picard-seqdict.sh" "$SB/calls.log" \
    "picard_createsequencedictionary"
python3 - "$SB/calls.log" <<'PY'
import sys
lines = [line for line in open(sys.argv[1], encoding="utf-8").read().splitlines()
         if line.startswith("picard ")]
assert len(lines) == 1, lines
args = lines[0].split()[1:]
assert args[0].startswith("-Xmx") and args[0].endswith("M"), args
assert args[1] == "CreateSequenceDictionary", args
assert args[args.index("--REFERENCE") + 1] == "refs/FastaRef/reference.fa", args
out = args[args.index("--OUTPUT") + 1]
assert "/picard_createsequencedictionary." in out and out.endswith("/reference.dict"), out
PY
grep -q '^@SQ	SN:chr1	LN:1000$' "$OUT" \
    || fail "picard_createsequencedictionary did not publish the sequence dictionary"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-seqdict.sh" "$SB/rerun.log" \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "picard_createsequencedictionary rerun failed"; }
grep -q '^@SQ	SN:chr1	LN:1000$' "$OUT" \
    || fail "picard_createsequencedictionary rerun did not publish the dictionary"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-seqdict.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "picard_createsequencedictionary accepted a failing Picard"
fi
grep -q 'Picard CreateSequenceDictionary failed' "$SB/fail.log" \
    || fail "picard_createsequencedictionary failure lacks detail"
[ ! -e "$OUT" ] || fail "picard_createsequencedictionary left stale dictionary after failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-seqdict.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "picard_createsequencedictionary accepted an empty dictionary"
fi
[ ! -e "$OUT" ] || fail "picard_createsequencedictionary published an empty dictionary"
bc_assert_scratch_clean "$SB" "picard_createsequencedictionary"

bc_mutate_remove_stale_clear picard_createsequencedictionary .phase3-bc-picard-seqdict.oxoflow \
    .phase3-bc-mut-picard-seqdict.oxoflow
expanded_to picard_createsequencedictionary .phase3-bc-mut-picard-seqdict.oxoflow \
    "$TMPDIR_TEST/bc-mut-picard-seqdict.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-picard-seqdict.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "picard_createsequencedictionary mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "picard_createsequencedictionary mutation self-test did not expose missing stale clear"
bc_assert_picard_heap_bounds "$TMPDIR_TEST/bc-picard-seqdict.sh" "$SB" \
    "picard_createsequencedictionary"

echo "==> branch coverage: Picard CollectHsMetrics base, alt and bwamem3 branches"
make_variant .phase3-bc-picard-hs.oxoflow run_targeted_sequencing=true \
    collecthsmetrics=true target_regions_file=test/fixtures/refs/targets.bed
expanded_instance picard_collecthsmetrics picard_collecthsmetrics_cohort_S1 \
    .phase3-bc-picard-hs.oxoflow "$TMPDIR_TEST/bc-picard-hs.sh"
SB="$TMPDIR_TEST/bc-picard-hs-sb"
mkdir -p "$SB/results/bismark/deduplicated" "$SB/results/enrichment_metrics" \
    "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bismark/deduplicated/S1.deduplicated.sorted.bam"
printf 'chr1\t1\t100\t+\ttarget\n' > "$SB/results/enrichment_metrics/target_regions.intervallist"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
cp "$TMPDIR_TEST/bc-picard-stub" "$SB/stubs/picard"
chmod +x "$SB/stubs/picard"
OUT="$SB/results/enrichment_metrics/S1.CollectHsMetrics.coverage_metrics"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "picard_collecthsmetrics shell failed"; }
bc_assert_rendered_heap "$TMPDIR_TEST/bc-picard-hs.sh" "$SB/calls.log" \
    "picard_collecthsmetrics"
grep -q -- 'CollectHsMetrics --MINIMUM_MAPPING_QUALITY 20 --COVERAGE_CAP 1000 --NEAR_DISTANCE 500' \
    "$SB/calls.log" || fail "picard_collecthsmetrics lost the upstream metric parameters"
grep -q -- '--REFERENCE_SEQUENCE refs/FastaRef/reference.fa --BAIT_INTERVALS results/enrichment_metrics/target_regions.intervallist --TARGET_INTERVALS results/enrichment_metrics/target_regions.intervallist' \
    "$SB/calls.log" || fail "picard_collecthsmetrics lost reference/interval parameters"
grep -q -- '--INPUT results/bismark/deduplicated/S1.deduplicated.sorted.bam' "$SB/calls.log" \
    || fail "picard_collecthsmetrics selected the wrong input BAM"
grep -q '^MEAN_TARGET_COVERAGE	42.5$' "$OUT" && grep -q '^TOTAL_READS	123$' "$OUT" \
    || fail "picard_collecthsmetrics did not publish deterministic numeric metrics"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "picard_collecthsmetrics accepted a failing Picard"
fi
[ ! -e "$OUT" ] || fail "picard_collecthsmetrics left stale metrics after failure"
bc_assert_scratch_clean "$SB" "picard_collecthsmetrics"
bc_assert_picard_heap_bounds "$TMPDIR_TEST/bc-picard-hs.sh" "$SB" \
    "picard_collecthsmetrics"

make_variant .phase3-bc-picard-hs-alt.oxoflow aligner=bwameth \
    run_targeted_sequencing=true collecthsmetrics=true \
    target_regions_file=test/fixtures/refs/targets.bed
expanded_instance picard_collecthsmetrics_alt picard_collecthsmetrics_alt_cohort_S1 \
    .phase3-bc-picard-hs-alt.oxoflow "$TMPDIR_TEST/bc-picard-hs-alt.sh"
SB="$TMPDIR_TEST/bc-picard-hs-alt-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/bwamem/deduplicated" \
    "$SB/results/enrichment_metrics" "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
printf 'BAM-BWAMETH\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'BAM-BWAMEM\n' > "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
printf 'chr1\t1\t100\t+\ttarget\n' > "$SB/results/enrichment_metrics/target_regions.intervallist"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
cp "$TMPDIR_TEST/bc-picard-stub" "$SB/stubs/picard"
chmod +x "$SB/stubs/picard"
OUT="$SB/results/enrichment_metrics/S1.CollectHsMetrics.coverage_metrics"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-alt.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "picard_collecthsmetrics_alt shell failed"; }
bc_assert_rendered_heap "$TMPDIR_TEST/bc-picard-hs-alt.sh" "$SB/calls.log" \
    "picard_collecthsmetrics_alt"
python3 - "$SB/calls.log" <<'PY'
import sys
lines = [line for line in open(sys.argv[1], encoding="utf-8").read().splitlines()
         if line.startswith("picard ")]
assert len(lines) == 1, lines
args = lines[0].split()[1:]
assert args[0].startswith("-Xmx") and args[0].endswith("M"), args
assert args[1] == "CollectHsMetrics", args
for flag, value in [("--MINIMUM_MAPPING_QUALITY", "20"), ("--COVERAGE_CAP", "1000"),
                    ("--NEAR_DISTANCE", "500"),
                    ("--REFERENCE_SEQUENCE", "refs/FastaRef/reference.fa"),
                    ("--BAIT_INTERVALS", "results/enrichment_metrics/target_regions.intervallist"),
                    ("--TARGET_INTERVALS", "results/enrichment_metrics/target_regions.intervallist"),
                    ("--INPUT", "results/bwameth/deduplicated/S1.markdup.sorted.bam")]:
    assert args[args.index(flag) + 1] == value, (flag, args)
out = args[args.index("--OUTPUT") + 1]
assert "/picard_collecthsmetrics_alt.S1." in out and out.endswith("/S1.CollectHsMetrics.coverage_metrics"), out
PY
grep -q '^MEAN_TARGET_COVERAGE	42.5$' "$OUT" && grep -q '^TOTAL_READS	123$' "$OUT" \
    || fail "picard_collecthsmetrics_alt did not publish deterministic numeric metrics"

rm -f "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-alt.sh" "$SB/fallback.log" \
    || { sed -n '1,160p' "$SB/fallback.log" >&2; fail "picard_collecthsmetrics_alt fallback failed"; }
grep -q -- '--INPUT results/bwamem/deduplicated/S1.markdup.sorted.bam' "$SB/calls.log" \
    || fail "picard_collecthsmetrics_alt did not fall back to the bwamem BAM"
grep -q '^MEAN_TARGET_COVERAGE	42.5$' "$OUT" \
    || fail "picard_collecthsmetrics_alt fallback did not publish metrics"

printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-alt.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "picard_collecthsmetrics_alt accepted a failing Picard"
fi
grep -q 'Picard CollectHsMetrics failed for sample S1' "$SB/fail.log" \
    || fail "picard_collecthsmetrics_alt failure lacks detail"
[ ! -e "$OUT" ] || fail "picard_collecthsmetrics_alt left stale metrics after failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-alt.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "picard_collecthsmetrics_alt accepted an empty metrics file"
fi
[ ! -e "$OUT" ] || fail "picard_collecthsmetrics_alt published an empty metrics file"
bc_assert_scratch_clean "$SB" "picard_collecthsmetrics_alt"

bc_mutate_remove_stale_clear picard_collecthsmetrics_alt .phase3-bc-picard-hs-alt.oxoflow \
    .phase3-bc-mut-picard-hs-alt.oxoflow
expanded_instance picard_collecthsmetrics_alt picard_collecthsmetrics_alt_cohort_S1 \
    .phase3-bc-mut-picard-hs-alt.oxoflow "$TMPDIR_TEST/bc-mut-picard-hs-alt.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-picard-hs-alt.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "picard_collecthsmetrics_alt mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "picard_collecthsmetrics_alt mutation self-test did not expose missing stale clear"
bc_assert_picard_heap_bounds "$TMPDIR_TEST/bc-picard-hs-alt.sh" "$SB" \
    "picard_collecthsmetrics_alt"

make_variant .phase3-bc-picard-hs-b3.oxoflow aligner=bwamem3 \
    run_targeted_sequencing=true collecthsmetrics=true \
    target_regions_file=test/fixtures/refs/targets.bed
expanded_instance picard_collecthsmetrics_bwamem3 picard_collecthsmetrics_bwamem3_cohort_S1 \
    .phase3-bc-picard-hs-b3.oxoflow "$TMPDIR_TEST/bc-picard-hs-b3.sh"
SB="$TMPDIR_TEST/bc-picard-hs-b3-sb"
mkdir -p "$SB/results/bwamem3/deduplicated" "$SB/results/bwamem3/alignments" \
    "$SB/results/enrichment_metrics" "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
printf 'BAM-DEDUP\n' > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
printf 'BAM-ALIGN\n' > "$SB/results/bwamem3/alignments/S1.sorted.bam"
printf 'chr1\t1\t100\t+\ttarget\n' > "$SB/results/enrichment_metrics/target_regions.intervallist"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
cp "$TMPDIR_TEST/bc-picard-stub" "$SB/stubs/picard"
chmod +x "$SB/stubs/picard"
OUT="$SB/results/enrichment_metrics/S1.CollectHsMetrics.coverage_metrics"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-b3.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "picard_collecthsmetrics_bwamem3 shell failed"; }
bc_assert_rendered_heap "$TMPDIR_TEST/bc-picard-hs-b3.sh" "$SB/calls.log" \
    "picard_collecthsmetrics_bwamem3"
python3 - "$SB/calls.log" <<'PY'
import sys
lines = [line for line in open(sys.argv[1], encoding="utf-8").read().splitlines()
         if line.startswith("picard ")]
assert len(lines) == 1, lines
args = lines[0].split()[1:]
assert args[0].startswith("-Xmx") and args[0].endswith("M"), args
assert args[1] == "CollectHsMetrics", args
for flag, value in [("--MINIMUM_MAPPING_QUALITY", "20"), ("--COVERAGE_CAP", "1000"),
                    ("--NEAR_DISTANCE", "500"),
                    ("--REFERENCE_SEQUENCE", "refs/FastaRef/reference.fa"),
                    ("--BAIT_INTERVALS", "results/enrichment_metrics/target_regions.intervallist"),
                    ("--TARGET_INTERVALS", "results/enrichment_metrics/target_regions.intervallist"),
                    ("--INPUT", "results/bwamem3/deduplicated/S1.markdup.sorted.bam")]:
    assert args[args.index(flag) + 1] == value, (flag, args)
out = args[args.index("--OUTPUT") + 1]
assert "/picard_collecthsmetrics_bwamem3.S1." in out and out.endswith("/S1.CollectHsMetrics.coverage_metrics"), out
PY
grep -q '^MEAN_TARGET_COVERAGE	42.5$' "$OUT" && grep -q '^TOTAL_READS	123$' "$OUT" \
    || fail "picard_collecthsmetrics_bwamem3 did not publish deterministic numeric metrics"
printf 'stale\n' > "$OUT"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-b3.sh" "$SB/rerun.log" STUB_TAG=124 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "picard_collecthsmetrics_bwamem3 rerun failed"; }
grep -q '^TOTAL_READS	124$' "$OUT" && ! grep -q stale "$OUT" \
    || fail "picard_collecthsmetrics_bwamem3 rerun did not replace the stale metrics"
rm -f "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam" "$SB/calls.log"
printf 'stale\n' > "$OUT"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-b3.sh" "$SB/fallback.log" STUB_TAG=125 \
    || { sed -n '1,160p' "$SB/fallback.log" >&2; fail "picard_collecthsmetrics_bwamem3 fallback failed"; }
grep -q -- '--INPUT results/bwamem3/alignments/S1.sorted.bam' "$SB/calls.log" \
    || fail "picard_collecthsmetrics_bwamem3 did not fall back to the bwamem3 alignment BAM"
grep -q '^TOTAL_READS	125$' "$OUT" \
    || fail "picard_collecthsmetrics_bwamem3 fallback did not publish metrics"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-b3.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "picard_collecthsmetrics_bwamem3 accepted a failing Picard"
fi
grep -q 'Picard CollectHsMetrics failed for sample S1' "$SB/fail.log" \
    || fail "picard_collecthsmetrics_bwamem3 failure lacks detail"
[ ! -e "$OUT" ] || fail "picard_collecthsmetrics_bwamem3 left stale metrics after failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-picard-hs-b3.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "picard_collecthsmetrics_bwamem3 accepted an empty metrics file"
fi
grep -q 'Picard CollectHsMetrics wrote no metrics for sample S1' "$SB/empty.log" \
    || fail "picard_collecthsmetrics_bwamem3 empty-output error lacks detail"
[ ! -e "$OUT" ] || fail "picard_collecthsmetrics_bwamem3 published an empty metrics file"
bc_assert_scratch_clean "$SB" "picard_collecthsmetrics_bwamem3"

bc_mutate_remove_stale_clear picard_collecthsmetrics_bwamem3 .phase3-bc-picard-hs-b3.oxoflow \
    .phase3-bc-mut-picard-hs-b3.oxoflow
expanded_instance picard_collecthsmetrics_bwamem3 picard_collecthsmetrics_bwamem3_cohort_S1 \
    .phase3-bc-mut-picard-hs-b3.oxoflow "$TMPDIR_TEST/bc-mut-picard-hs-b3.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-picard-hs-b3.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "picard_collecthsmetrics_bwamem3 mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "picard_collecthsmetrics_bwamem3 mutation self-test did not expose missing stale clear"
bc_assert_picard_heap_bounds "$TMPDIR_TEST/bc-picard-hs-b3.sh" "$SB" \
    "picard_collecthsmetrics_bwamem3"

echo "==> branch coverage: rastair mbias/call/methylkit bwameth/bwamem branches"
bc_write_rastair_stub() {
    make_stub "$1" <<'STUB'
#!/usr/bin/env bash
printf 'rastair %s\n' "$*" >> "${STUB_LOG:?}"
if [ "${STUB_FAIL:-0}" = 1 ]; then
    echo "partial rastair output"
    echo "injected rastair failure" >&2
    exit 1
fi
if [ "${STUB_EMPTY:-0}" = 1 ]; then
    echo "injected rastair empty output" >&2
    exit 0
fi
case "$1" in
    mbias)
        printf 'chr1\t%s\t97.5\n' "${STUB_TAG:-123}" ;;
    call)
        printf '#chrom\tpos\tstrand\tunmod\tmod\n'
        printf 'chr1\t%s\t+\t7\t3\n' "${STUB_TAG:-123}" ;;
    *)
        echo "rastair stub: unexpected subcommand $1" >&2
        exit 1 ;;
esac
STUB
}
bc_write_rastair_stub "$TMPDIR_TEST/bc-rastair-stub"

make_variant .phase3-bc-rastair-mbias.oxoflow aligner=bwameth taps=true
expanded_instance rastair_mbias_bwameth rastair_mbias_bwameth_cohort_S1 \
    .phase3-bc-rastair-mbias.oxoflow "$TMPDIR_TEST/bc-rastair-mbias.sh"
SB="$TMPDIR_TEST/bc-rastair-mbias-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/refs/FastaRef" \
    "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
cp "$TMPDIR_TEST/bc-rastair-stub" "$SB/stubs/rastair"
chmod +x "$SB/stubs/rastair"
OUT="$SB/results/rastair/mbias/S1.rastair_mbias.txt"
mkdir -p "$(dirname "$OUT")"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "rastair_mbias_bwameth shell failed"; }
grep -qx 'rastair mbias --threads 6 --fasta-file refs/FastaRef/reference.fa results/bwameth/deduplicated/S1.markdup.sorted.bam' \
    "$SB/calls.log" || fail "rastair_mbias_bwameth did not pass the upstream mbias command"
grep -q '^chr1	123	97.5$' "$OUT" \
    || fail "rastair_mbias_bwameth did not publish the numeric mbias output"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias.sh" "$SB/rerun.log" STUB_TAG=124 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "rastair_mbias_bwameth rerun failed"; }
grep -q '^chr1	124	97.5$' "$OUT" \
    || fail "rastair_mbias_bwameth rerun did not replace the stale output"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "rastair_mbias_bwameth accepted a failing rastair"
fi
grep -q 'rastair mbias failed for sample S1' "$SB/fail.log" \
    || fail "rastair_mbias_bwameth failure lacks detail"
[ ! -e "$OUT" ] || fail "rastair_mbias_bwameth left stale output after failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "rastair_mbias_bwameth accepted an empty mbias output"
fi
grep -q 'rastair mbias produced no output for sample S1' "$SB/empty.log" \
    || fail "rastair_mbias_bwameth empty-output error lacks detail"
[ ! -e "$OUT" ] || fail "rastair_mbias_bwameth published an empty mbias output"
bc_assert_scratch_clean "$SB" "rastair_mbias_bwameth"

bc_mutate_remove_stale_clear rastair_mbias_bwameth .phase3-bc-rastair-mbias.oxoflow \
    .phase3-bc-mut-rastair-mbias.oxoflow
expanded_instance rastair_mbias_bwameth rastair_mbias_bwameth_cohort_S1 \
    .phase3-bc-mut-rastair-mbias.oxoflow "$TMPDIR_TEST/bc-mut-rastair-mbias.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-rastair-mbias.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "rastair mbias mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "rastair mbias mutation self-test did not expose missing stale clear"

make_variant .phase3-bc-rastair-mbias-bwamem.oxoflow aligner=bwamem taps=true
expanded_instance rastair_mbias_bwamem rastair_mbias_bwamem_cohort_S1 \
    .phase3-bc-rastair-mbias-bwamem.oxoflow "$TMPDIR_TEST/bc-rastair-mbias-bwamem.sh"
SB="$TMPDIR_TEST/bc-rastair-mbias-bwamem-sb"
mkdir -p "$SB/results/bwamem/deduplicated" "$SB/refs/FastaRef" \
    "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwamem/deduplicated/S1.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
cp "$TMPDIR_TEST/bc-rastair-stub" "$SB/stubs/rastair"
chmod +x "$SB/stubs/rastair"
OUT="$SB/results/rastair/mbias/S1.rastair_mbias.txt"
mkdir -p "$(dirname "$OUT")"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias-bwamem.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "rastair_mbias_bwamem shell failed"; }
grep -qx 'rastair mbias --threads 6 --fasta-file refs/FastaRef/reference.fa results/bwamem/deduplicated/S1.markdup.sorted.bam' \
    "$SB/calls.log" || fail "rastair_mbias_bwamem did not pass the upstream mbias command"
grep -q '^chr1	123	97.5$' "$OUT" \
    || fail "rastair_mbias_bwamem did not publish the numeric mbias output"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias-bwamem.sh" "$SB/rerun.log" STUB_TAG=124 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "rastair_mbias_bwamem rerun failed"; }
grep -q '^chr1	124	97.5$' "$OUT" \
    || fail "rastair_mbias_bwamem rerun did not replace the stale output"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias-bwamem.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "rastair_mbias_bwamem accepted a failing rastair"
fi
grep -q 'rastair mbias failed for sample S1' "$SB/fail.log" \
    || fail "rastair_mbias_bwamem failure lacks detail"
[ ! -e "$OUT" ] || fail "rastair_mbias_bwamem left stale output after failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-mbias-bwamem.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "rastair_mbias_bwamem accepted an empty mbias output"
fi
grep -q 'rastair mbias produced no output for sample S1' "$SB/empty.log" \
    || fail "rastair_mbias_bwamem empty-output error lacks detail"
[ ! -e "$OUT" ] || fail "rastair_mbias_bwamem published an empty mbias output"
bc_assert_scratch_clean "$SB" "rastair_mbias_bwamem"

bc_mutate_remove_stale_clear rastair_mbias_bwamem .phase3-bc-rastair-mbias-bwamem.oxoflow \
    .phase3-bc-mut-rastair-mbias-bwamem.oxoflow
expanded_instance rastair_mbias_bwamem rastair_mbias_bwamem_cohort_S1 \
    .phase3-bc-mut-rastair-mbias-bwamem.oxoflow "$TMPDIR_TEST/bc-mut-rastair-mbias-bwamem.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-rastair-mbias-bwamem.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "rastair mbias bwamem mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "rastair mbias bwamem mutation self-test did not expose missing stale clear"

make_variant .phase3-bc-rastair-call.oxoflow aligner=bwameth taps=true
expanded_instance rastair_call_bwameth rastair_call_bwameth_cohort_S1 \
    .phase3-bc-rastair-call.oxoflow "$TMPDIR_TEST/bc-rastair-call.sh"
SB="$TMPDIR_TEST/bc-rastair-call-sb"
mkdir -p "$SB/results/bwameth/deduplicated" "$SB/results/rastair/mbiasparser" \
    "$SB/refs/FastaRef" "$SB/stubs" "$SB/tmp"
printf 'BAM\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'BAI\n' > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam.bai"
printf '1,2,3,4\n5,6,7,8\n' > "$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
printf '>chr1\nACGT\n' > "$SB/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB/refs/FastaRef/reference.fa.fai"
cp "$TMPDIR_TEST/bc-rastair-stub" "$SB/stubs/rastair"
chmod +x "$SB/stubs/rastair"
OUT="$SB/results/rastair/call/S1.rastair_call.txt"
mkdir -p "$(dirname "$OUT")"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-call.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "rastair_call_bwameth shell failed"; }
grep -qx 'rastair call --threads 6 --nOT 1,2,3,4 --nOB 5,6,7,8 --fasta-file refs/FastaRef/reference.fa results/bwameth/deduplicated/S1.markdup.sorted.bam' \
    "$SB/calls.log" || fail "rastair_call_bwameth did not parse the mbias CSV trims correctly"
grep -q '^chr1	123	+	7	3$' "$OUT" \
    || fail "rastair_call_bwameth did not publish the numeric call output"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-call.sh" "$SB/rerun.log" STUB_TAG=124 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "rastair_call_bwameth rerun failed"; }
grep -q '^chr1	124	+	7	3$' "$OUT" \
    || fail "rastair_call_bwameth rerun did not replace the stale output"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-call.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "rastair_call_bwameth accepted a failing rastair"
fi
grep -q 'rastair call failed for sample S1' "$SB/fail.log" \
    || fail "rastair_call_bwameth failure lacks detail"
[ ! -e "$OUT" ] || fail "rastair_call_bwameth left stale output after failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-call.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "rastair_call_bwameth accepted an empty call output"
fi
grep -q 'rastair call produced no output for sample S1' "$SB/empty.log" \
    || fail "rastair_call_bwameth empty-output error lacks detail"
[ ! -e "$OUT" ] || fail "rastair_call_bwameth published an empty call output"
bc_assert_scratch_clean "$SB" "rastair_call_bwameth"

rm -f "$SB/results/rastair/mbiasparser/S1.rastair_mbias_processed.csv"
make_variant .phase3-bc-rastair-call-ot.oxoflow aligner=bwameth taps=true trim_OT=2,0,2,0
expanded_instance rastair_call_bwameth rastair_call_bwameth_cohort_S1 \
    .phase3-bc-rastair-call-ot.oxoflow "$TMPDIR_TEST/bc-rastair-call-ot.sh"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-call-ot.sh" "$SB/otrun.log" \
    || { sed -n '1,160p' "$SB/otrun.log" >&2; fail "rastair_call_bwameth explicit trim_OT shell failed"; }
grep -qx 'rastair call --threads 6 --nOT 2,0,2,0 --nOB 0,0,0,0 --fasta-file refs/FastaRef/reference.fa results/bwameth/deduplicated/S1.markdup.sorted.bam' \
    "$SB/calls.log" || fail "rastair_call_bwameth did not default an unset trim_OB to 0,0,0,0"

printf 'stale\n' > "$OUT"
expanded_instance rastair_call_bwameth rastair_call_bwameth_cohort_S1 \
    .phase3-bc-rastair-call.oxoflow "$TMPDIR_TEST/bc-rastair-call.sh"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-call.sh" "$SB/missing-trim.log"; then
    fail "rastair_call_bwameth accepted missing trims"
fi
grep -q 'no rastair trims from the M-bias parser and no trim_OT/trim_OB given' \
    "$SB/missing-trim.log" || fail "rastair_call_bwameth missing-trim error lacks detail"
[ ! -e "$OUT" ] || fail "rastair_call_bwameth left stale output after missing trims"

make_se_variant .phase3-bc-rastair-call-se.oxoflow aligner=bwameth taps=true \
    trim_OT=1,1,1,1 trim_OB=2,2,2,2
expanded_instance rastair_call_bwameth rastair_call_bwameth_cohort_S3 \
    .phase3-bc-rastair-call-se.oxoflow "$TMPDIR_TEST/bc-rastair-call-se.sh"
SB_SE="$TMPDIR_TEST/bc-rastair-call-se-sb"
mkdir -p "$SB_SE/results/bwameth/deduplicated" "$SB_SE/refs/FastaRef" \
    "$SB_SE/stubs" "$SB_SE/tmp"
printf 'BAM\n' > "$SB_SE/results/bwameth/deduplicated/S3.markdup.sorted.bam"
printf 'BAI\n' > "$SB_SE/results/bwameth/deduplicated/S3.markdup.sorted.bam.bai"
printf '>chr1\nACGT\n' > "$SB_SE/refs/FastaRef/reference.fa"
printf 'chr1\t4\t7\t8\t9\n' > "$SB_SE/refs/FastaRef/reference.fa.fai"
cp "$TMPDIR_TEST/bc-rastair-stub" "$SB_SE/stubs/rastair"
chmod +x "$SB_SE/stubs/rastair"
bc_run_shell "$SB_SE" "$TMPDIR_TEST/bc-rastair-call-se.sh" "$SB_SE/run.log" \
    || { sed -n '1,160p' "$SB_SE/run.log" >&2; fail "rastair_call_bwameth SE shell failed"; }
grep -q 'only calls properly paired reads' "$SB_SE/run.log" \
    || fail "rastair_call_bwameth did not warn for a single-end sample"
grep -qx 'rastair call --threads 6 --nOT 1,1,1,1 --nOB 2,2,2,2 --fasta-file refs/FastaRef/reference.fa results/bwameth/deduplicated/S3.markdup.sorted.bam' \
    "$SB_SE/calls.log" || fail "rastair_call_bwameth SE command is not as expected"
[ -s "$SB_SE/results/rastair/call/S3.rastair_call.txt" ] \
    || fail "rastair_call_bwameth SE did not publish the S3 call output"
bc_assert_scratch_clean "$SB_SE" "rastair_call_bwameth SE"

bc_mutate_remove_stale_clear rastair_call_bwameth .phase3-bc-rastair-call-ot.oxoflow \
    .phase3-bc-mut-rastair-call.oxoflow
expanded_instance rastair_call_bwameth rastair_call_bwameth_cohort_S1 \
    .phase3-bc-mut-rastair-call.oxoflow "$TMPDIR_TEST/bc-mut-rastair-call.sh"
SB="$TMPDIR_TEST/bc-rastair-call-sb"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-rastair-call.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "rastair call mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "rastair call mutation self-test did not expose missing stale clear"

make_variant .phase3-bc-rastair-methylkit.oxoflow aligner=bwameth taps=true
expanded_instance rastair_methylkit rastair_methylkit_cohort_S1 \
    .phase3-bc-rastair-methylkit.oxoflow "$TMPDIR_TEST/bc-rastair-methylkit.sh"
SB="$TMPDIR_TEST/bc-rastair-methylkit-sb"
mkdir -p "$SB/results/rastair/call" "$SB/stubs" "$SB/tmp"
printf 'rastair-call-marker\n' > "$SB/results/rastair/call/S1.rastair_call.txt"
make_stub "$SB/stubs/rastair_call_to_methylkit.sh" <<'STUB'
#!/usr/bin/env bash
printf 'rastair_call_to_methylkit args=%s\n' "$*" >> "${STUB_LOG:?}"
input=$(cat)
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "injected converter failure" >&2; exit 1; fi
if [ "${STUB_EMPTY:-0}" = 1 ]; then echo "injected converter empty output" >&2; exit 0; fi
case "$input" in
    *rastair-call-marker*) ;;
    *) echo "converter did not receive the call table" >&2; exit 1 ;;
esac
printf 'chr1.500.501\tS1\t%s\t1\t1\n' "${STUB_TAG:-50}"
STUB
OUT="$SB/results/rastair/methylkit/S1.rastair_methylkit.txt.gz"
mkdir -p "$(dirname "$OUT")"
printf 'stale\n' > "$OUT"
rm -f "$SB/calls.log"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-methylkit.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "rastair_methylkit shell failed"; }
gzip -t "$OUT" || fail "rastair_methylkit did not publish valid gzip"
gzip -cd "$OUT" > "$SB/decoded.txt"
grep -q '^chr1.500.501	S1	50	1	1$' "$SB/decoded.txt" \
    || fail "rastair_methylkit did not publish the deterministic numeric table"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-methylkit.sh" "$SB/rerun.log" STUB_TAG=51 \
    || { sed -n '1,160p' "$SB/rerun.log" >&2; fail "rastair_methylkit rerun failed"; }
gzip -cd "$OUT" > "$SB/decoded-rerun.txt"
grep -q '^chr1.500.501	S1	51	1	1$' "$SB/decoded-rerun.txt" \
    || fail "rastair_methylkit rerun did not replace the stale table"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-methylkit.sh" "$SB/fail.log" STUB_FAIL=1; then
    fail "rastair_methylkit accepted a failing converter"
fi
grep -q 'rastair_call_to_methylkit.sh failed for sample S1' "$SB/fail.log" \
    || fail "rastair_methylkit converter failure lacks detail"
[ ! -e "$OUT" ] || fail "rastair_methylkit left stale output after converter failure"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-rastair-methylkit.sh" "$SB/empty.log" STUB_EMPTY=1; then
    fail "rastair_methylkit accepted an empty converter table"
fi
grep -q 'rastair_call_to_methylkit.sh wrote an empty table for sample S1' "$SB/empty.log" \
    || fail "rastair_methylkit empty-table error lacks detail"
[ ! -e "$OUT" ] || fail "rastair_methylkit published an empty table"
bc_assert_scratch_clean "$SB" "rastair_methylkit"

bc_mutate_remove_stale_clear rastair_methylkit .phase3-bc-rastair-methylkit.oxoflow \
    .phase3-bc-mut-rastair-methylkit.oxoflow
expanded_instance rastair_methylkit rastair_methylkit_cohort_S1 \
    .phase3-bc-mut-rastair-methylkit.oxoflow "$TMPDIR_TEST/bc-mut-rastair-methylkit.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-rastair-methylkit.sh" "$SB/mut.log" STUB_FAIL=1; then
    fail "rastair methylkit mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "rastair methylkit mutation self-test did not expose missing stale clear"

echo "==> branch coverage: multiqc_versions (skip_multiqc gate, failure, stale/rerun)"
make_variant .phase3-bc-multiqc-versions.oxoflow skip_multiqc=true
expanded_to multiqc_versions .phase3-bc-multiqc-versions.oxoflow \
    "$TMPDIR_TEST/bc-multiqc-versions.sh"
SB="$TMPDIR_TEST/bc-multiqc-versions-sb"
mkdir -p "$SB/results/pipeline_info" "$SB/stubs" "$SB/tmp"
OUT="$SB/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
printf 'stale\n' > "$OUT"
bc_run_shell "$SB" "$TMPDIR_TEST/bc-multiqc-versions.sh" "$SB/run.log" \
    || { sed -n '1,160p' "$SB/run.log" >&2; fail "multiqc_versions shell failed"; }
grep -q '^PRESEQ_LCEXTRAP:$' "$OUT" && grep -A1 '^PRESEQ_LCEXTRAP:$' "$OUT" | grep -q '^  preseq: 3.2.0$' \
    || fail "multiqc_versions did not write the preseq version"
grep -A1 '^MULTIQC:$' "$OUT" | grep -q '^  multiqc: 1.35$' \
    || fail "multiqc_versions did not write the MultiQC version"
grep -A2 '^FGUMI_FASTQ:$' "$OUT" | grep -q '^  gzip: 1.14$' \
    || fail "multiqc_versions did not write the gzip version"
[ "$(grep -c ':$' "$OUT")" -gt 30 ] \
    || fail "multiqc_versions did not write the full software versions table"
if grep -q '^stale$' "$OUT"; then
    fail "multiqc_versions did not clear the stale versions file"
fi
bc_assert_scratch_clean "$SB" "multiqc_versions"

make_stub "$SB/stubs/cat" <<'STUB'
#!/usr/bin/env bash
echo "injected cat failure" >&2
exit 1
STUB
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-multiqc-versions.sh" "$SB/fail.log"; then
    fail "multiqc_versions accepted a failing versions write"
fi
[ ! -e "$OUT" ] || fail "multiqc_versions left a stale versions file after failure"
bc_assert_scratch_clean "$SB" "multiqc_versions failure"

bc_mutate_remove_stale_clear multiqc_versions .phase3-bc-multiqc-versions.oxoflow \
    .phase3-bc-mut-multiqc-versions.oxoflow
expanded_to multiqc_versions .phase3-bc-mut-multiqc-versions.oxoflow \
    "$TMPDIR_TEST/bc-mut-multiqc-versions.sh"
printf 'stale\n' > "$OUT"
if bc_run_shell "$SB" "$TMPDIR_TEST/bc-mut-multiqc-versions.sh" "$SB/mut.log"; then
    fail "multiqc_versions mutation unexpectedly succeeded"
fi
grep -qx 'stale' "$OUT" \
    || fail "multiqc_versions mutation self-test did not expose missing stale clear"

echo "==> branch coverage: static shell guards for hardened rules (mutation-covered classes)"
python3 - <<'PY'
import re

text = open("main.oxoflow", encoding="utf-8").read()
rules = {}
for block in re.split(r"(?=\[\[rules\]\])", text)[1:]:
    name = re.search(r'^name = "([^"]+)"$', block, re.M)
    shell = re.search(r'shell = """\n(.*?)\n"""', block, re.S)
    if name and shell:
        rules[name.group(1)] = shell.group(1)

sample_rules = [
    "preseq_lcextrap", "preseq_lcextrap_alt", "preseq_lcextrap_bwamem3",
    "picard_addorreplacereadgroups", "picard_collecthsmetrics",
    "picard_collecthsmetrics_alt", "picard_collecthsmetrics_bwamem3",
    "rastair_mbias_bwameth", "rastair_mbias_bwamem", "rastair_call_bwameth",
    "rastair_methylkit",
]
single_rules = ["picard_createsequencedictionary", "multiqc_versions"]
for name in sample_rules + single_rules:
    shell = rules[name]
    assert shell.startswith("set -euo pipefail\n"), f"{name}: missing strict mode"
    if name in sample_rules:
        scratch = f'SCRATCH=$(mktemp -d "${{TMPDIR:-/tmp}}/{name}.{{sample}}.XXXXXX")'
    else:
        scratch = f'SCRATCH=$(mktemp -d "${{TMPDIR:-/tmp}}/{name}.XXXXXX")'
    assert scratch in shell, f"{name}: missing per-run scratch template"
    assert "trap 'rm -rf \"$SCRATCH\"' EXIT" in shell, f"{name}: missing scratch trap"
    assert 'rm -f "{output[0]}"' in shell, f"{name}: missing stale-output clear"
    assert '[ -s "$SCRATCH/' in shell, f"{name}: missing non-empty output guard"
    assert 'mv "$SCRATCH/' in shell, f"{name}: missing atomic publish from scratch"

for name in [
    "samtools_index", "samtools_index_alignment", "samtools_index_deduplicated",
    "samtools_index_deduplicated_bwamem", "samtools_index_deduplicated_bwamem3",
]:
    shell = rules[name]
    assert "set -euo pipefail" in shell, f"{name}: missing strict mode"
    assert 'rm -f "{output[0]}"' in shell, f"{name}: missing stale index clear"
    assert "if ! samtools \\" in shell, f"{name}: missing explicit tool failure branch"
    assert "[ -s \"{output[0]}\" ]" in shell, f"{name}: missing non-empty index guard"
    assert "samtools index failed for sample {sample}" in shell, f"{name}: missing failure message"

# option-assembly / scientific command pins retained in the hardened shells
for name in [
    "picard_addorreplacereadgroups", "picard_createsequencedictionary",
    "picard_collecthsmetrics", "picard_collecthsmetrics_alt",
    "picard_collecthsmetrics_bwamem3",
]:
    assert 'XMX=$(({effective_memory_mb} * 8 / 10))' in rules[name], f"{name}: missing effective-memory heap wiring"
    assert '-Xmx${XMX}M' in rules[name], f"{name}: missing derived -Xmx flag"
for name in ("picard_collecthsmetrics", "picard_collecthsmetrics_alt",
             "picard_collecthsmetrics_bwamem3"):
    assert '--MINIMUM_MAPPING_QUALITY 20 --COVERAGE_CAP 1000 --NEAR_DISTANCE 500' in rules[name], name
    assert '--TARGET_INTERVALS' in rules[name], name
assert 'if [ ! -f "$bam" ]; then bam="{input[1]}"; fi' in rules["picard_collecthsmetrics_bwamem3"]
assert 'if [ "{meta.endedness}" = "SE" ]; then pe=""; fi' in rules["preseq_lcextrap"]
assert 'if [ "{meta.endedness}" = "SE" ]; then pe=""; fi' in rules["preseq_lcextrap_alt"]
assert 'if [ "{meta.endedness}" = "SE" ]; then pe=""; fi' in rules["preseq_lcextrap_bwamem3"]
assert 'if [ ! -f "$bam" ]; then bam="{input[1]}"; fi' in rules["preseq_lcextrap_bwamem3"]
assert 'if [ ! -f "$bam" ]; then bam="{input[1]}"; fi' in rules["picard_collecthsmetrics_alt"]
assert 'if [ -z "$trim_OT" ]; then trim_OT="0,0,0,0"; fi' in rules["rastair_call_bwameth"]
assert 'if [ -z "$trim_OB" ]; then trim_OB="0,0,0,0"; fi' in rules["rastair_call_bwameth"]
assert 'gzip -cd "$SCRATCH/{sample}.rastair_methylkit.txt.gz" > "$SCRATCH/decoded.txt"' in rules["rastair_methylkit"]
assert '[ -s "$SCRATCH/decoded.txt" ]' in rules["rastair_methylkit"]
assert 'OXO_CFG_OUT_DIR' in rules["multiqc_versions"]
assert 'PRESEQ_LCEXTRAP:\n  preseq: 3.2.0' in rules["multiqc_versions"]
assert 'MULTIQC:\n  multiqc: 1.35' in rules["multiqc_versions"]
print("branch coverage static guards: OK")
PY

echo "==> branch coverage tests passed"
