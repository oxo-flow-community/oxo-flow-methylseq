#!/usr/bin/env bash
# Audit 2027-01-01: branch coverage phase 1 for oxo-flow-methylseq.
#
# Sourced by test/run.sh after the shared helpers and the earlier audit
# suites. Covers:
#   A. Endedness metadata root cause: metadata/samples.tsv is active by
#      default with a schema (enum PE/SE), the undefined-column warning is
#      gone, {meta.endedness} renders non-empty for PE and SE in expanded
#      shells, and endedness_guard fails closed on invalid/missing metadata,
#      mismatched reads, and SE without single_end_mode. Includes schema
#      validation mutations, guard branch execution (exact group-key and
#      sibling-prefix probes, partial multi-unit R1/R2 probes) and mutation
#      self-tests, full-plan/output cat_fastq declared-sibling ownership
#      tests, and a runtime config_guard dependency test.
#   B. Inventory drift checker (test/check_branch_coverage.py): committed
#      inventory recomputation fails on rule/when/atom/config/metadata/plan/
#      evidence drift, verified with mutations in a sandbox.
#   C. Static truth-table evaluator cross-checked against engine dry-run
#      plans for PE/SE gated branch variants, with a negative plan mutation.
#   D. Executed shell branch tests for previously unexecuted rules (see the
#      end of this file and the README coverage matrix).

BC2_ROOT=$PWD
TMPDIR_TEST=$(cd "$TMPDIR_TEST" && pwd)

bc2_variant() {
    local out=$1
    shift
    python3 - "$BC2_ROOT/main.oxoflow" "$out" "$@" <<'PY'
import json
import re
import sys

src, dst, *pairs = sys.argv[1:]
text = open(src, encoding="utf-8").read()
for pair in pairs:
    key, val = pair.split("=", 1)
    if val in ("true", "false") or re.fullmatch(r"-?\d+(?:\.\d+)?", val):
        rendered = val
    else:
        rendered = json.dumps(val)
    pattern = re.compile(rf"^{re.escape(key)} = .*$", re.M)
    text, count = pattern.subn(f"{key} = {rendered}", text, count=1)
    if count != 1:
        raise SystemExit(f"bc2_variant: key {key!r} not found exactly once")
open(dst, "w", encoding="utf-8").write(text)
PY
}

bc2_se_variant() {
    local out=$1
    shift
    bc2_variant "$out" "$@"
    python3 - "$out" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
for old, new in [
    ("single_end_mode = false", "single_end_mode = true"),
    ('samples = ["S1", "S2"]', 'samples = ["S3"]'),
]:
    if text.count(old) != 1:
        raise SystemExit(f"bc2_se_variant: expected one occurrence of {old!r}")
    text = text.replace(old, new, 1)
open(path, "w", encoding="utf-8").write(text)
PY
}

bc2_s3_only_variant() {
    # Keep S1/S2 in the sample group so the workflow DAG still has concrete
    # inputs while single_end_mode=false (with only S3 the SE-skipped rules
    # leave bismark_summary with zero concrete inputs and debug refuses to
    # expand). S3 is the sample whose SE guard branch is executed.
    local out=$1
    shift
    bc2_variant "$out" "$@"
    python3 - "$out" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'samples = ["S1", "S2"]'
if text.count(old) != 1:
    raise SystemExit("bc2_s3_only_variant: expected one default sample group")
text = text.replace(old, 'samples = ["S1", "S2", "S3"]', 1)
open(path, "w", encoding="utf-8").write(text)
PY
}

bc2_meta_variant() {
    local out=$1
    local meta=$2
    cp main.oxoflow "$out"
    python3 - "$out" "$meta" <<'PY'
import json
import sys

path, meta = sys.argv[1:]
text = open(path, encoding="utf-8").read()
old = 'metadata_file = "metadata/samples.tsv"\n'
if text.count(old) != 1:
    raise SystemExit("bc2_meta_variant: active metadata_file line not found exactly once")
text = text.replace(old, f"metadata_file = {json.dumps(meta)}\n", 1)
open(path, "w", encoding="utf-8").write(text)
PY
}

bc2_sibling_variant() {
    local out=$1
    local meta=$2
    local single_end=$3
    local raw_dir=${4:-}
    local out_dir=${5:-}
    bc2_meta_variant "$out" "$meta"
    python3 - "$out" "$single_end" "$raw_dir" "$out_dir" <<'PY'
import json
import re
import sys

path, single_end, raw_dir, out_dir = sys.argv[1:]
text = open(path, encoding="utf-8").read()
old_group = 'samples = ["S1", "S2"]'
if text.count(old_group) != 1:
    raise SystemExit("bc2_sibling_variant: expected one default sample group")
text = text.replace(old_group, 'samples = ["S1", "S1_extra"]', 1)
if single_end == "true":
    old_mode = "single_end_mode = false"
    if text.count(old_mode) != 1:
        raise SystemExit("bc2_sibling_variant: expected one single_end_mode=false")
    text = text.replace(old_mode, "single_end_mode = true", 1)
for key, val in (("raw_dir", raw_dir), ("out_dir", out_dir)):
    if val:
        text, count = re.subn(
            rf"(?m)^{key} = .*$", f"{key} = {json.dumps(val)}", text, count=1
        )
        if count != 1:
            raise SystemExit(f"bc2_sibling_variant: {key} line not found exactly once")
open(path, "w", encoding="utf-8").write(text)
PY
}

bc2_run_in_sb() {
    local sb=$1
    local shell=$2
    local log=$3
    shift 3
    ( cd "$sb" && env TMPDIR="$sb/tmp" "$@" bash "$shell" ) > "$log" 2>&1
}

# ---------------------------------------------------------------------------
echo "==> BC2-A endedness: active metadata, schema validation, placeholder rendering"

if ! "$OXO" validate main.oxoflow > "$TMPDIR_TEST/bc2-validate-main.txt" 2>&1; then
    cat "$TMPDIR_TEST/bc2-validate-main.txt" >&2
    fail "BC2-A main.oxoflow does not validate with the active endedness metadata"
fi
grep -qF 'Loaded 3 metadata rows from metadata/samples.tsv' "$TMPDIR_TEST/bc2-validate-main.txt" \
    || fail "BC2-A validate did not load the three default metadata rows"
if grep -qF "no metadata row defines a column 'endedness'" "$TMPDIR_TEST/bc2-validate-main.txt"; then
    cat "$TMPDIR_TEST/bc2-validate-main.txt" >&2
    fail "BC2-A validate still warns that no metadata row defines endedness"
fi
grep -q '^metadata_file = "metadata/samples.tsv"$' main.oxoflow \
    || fail "BC2-A [workflow] metadata_file is not active by default"

"$OXO" debug main.oxoflow > "$TMPDIR_TEST/bc2-debug-main.txt" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-debug-main.txt" >&2; fail "BC2-A debug main.oxoflow failed"; }
if grep -qF '{meta.' "$TMPDIR_TEST/bc2-debug-main.txt"; then
    fail "BC2-A unexpanded {meta.*} placeholder remains in main.oxoflow debug output"
fi
if grep -qF 'endedness=""' "$TMPDIR_TEST/bc2-debug-main.txt"; then
    fail "BC2-A an endedness placeholder rendered empty under the default metadata"
fi

# Placeholder sweep: every {meta.*} placeholder used in the workflow must have
# a declared schema column, and the default dry-run shell must render the PE
# value rather than an empty or unexpanded placeholder.
python3 - <<'PY' || fail "BC2-A metadata placeholder sweep failed"
import re

text = open("main.oxoflow", encoding="utf-8").read()
columns = set()
for block in re.findall(
    r"(?ms)^\[\[workflow\.metadata_schema\.columns\]\]\n(.*?)(?=^\[|\Z)", text
):
    columns.update(re.findall(r'(?m)^name = "([^"]+)"$', block))
used = set(re.findall(r"\{meta\.([A-Za-z0-9_]+)\}", text))
missing = sorted(used - columns)
if missing:
    raise SystemExit(f"undeclared metadata columns used in placeholders: {missing}")
print(f"metadata schema columns {sorted(columns)} cover placeholders {sorted(used)}")
PY
"$OXO" dry-run main.oxoflow > "$TMPDIR_TEST/bc2-dry-pe.txt" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-dry-pe.txt" >&2; fail "BC2-A dry-run main.oxoflow failed"; }
grep -qF 'endedness="PE"' "$TMPDIR_TEST/bc2-dry-pe.txt" \
    || fail "BC2-A PE dry-run shell does not render endedness=\"PE\""
if grep -qF '{meta.' "$TMPDIR_TEST/bc2-dry-pe.txt" \
    || grep -qF 'endedness=""' "$TMPDIR_TEST/bc2-dry-pe.txt"; then
    fail "BC2-A PE dry-run left an empty or unexpanded endedness placeholder"
fi

expanded_instance endedness_guard endedness_guard_cohort_S1 main.oxoflow \
    "$TMPDIR_TEST/bc2-guard-s1.shell"
grep -qFx 'endedness="PE"' "$TMPDIR_TEST/bc2-guard-s1.shell" \
    || fail "BC2-A endedness_guard S1 shell does not render endedness=\"PE\""
expanded_instance endedness_guard endedness_guard_cohort_S2 main.oxoflow \
    "$TMPDIR_TEST/bc2-guard-s2.shell"
grep -qFx 'endedness="PE"' "$TMPDIR_TEST/bc2-guard-s2.shell" \
    || fail "BC2-A endedness_guard S2 shell does not render endedness=\"PE\""

bc2_variant .phase3-bc2-pe-bwa.oxoflow aligner=bwameth
expanded_instance bwameth_align bwameth_align_cohort_S1 .phase3-bc2-pe-bwa.oxoflow \
    "$TMPDIR_TEST/bc2-pe-bwa.shell"
grep -qFx 'if [ "PE" = "SE" ]; then' "$TMPDIR_TEST/bc2-pe-bwa.shell" \
    || fail "BC2-A PE bwameth_align shell does not render endedness=\"PE\""
bc2_se_variant .phase3-bc2-se.oxoflow
expanded_instance bwameth_align bwameth_align_cohort_S3 .phase3-bc2-se.oxoflow \
    "$TMPDIR_TEST/bc2-se-bwa.shell"
grep -qFx 'if [ "SE" = "SE" ]; then' "$TMPDIR_TEST/bc2-se-bwa.shell" \
    || fail "BC2-A SE bwameth_align shell does not render endedness=\"SE\""
expanded_instance endedness_guard endedness_guard_cohort_S3 .phase3-bc2-se.oxoflow \
    "$TMPDIR_TEST/bc2-guard-s3.shell"
grep -qFx 'endedness="SE"' "$TMPDIR_TEST/bc2-guard-s3.shell" \
    || fail "BC2-A endedness_guard S3 shell in the SE variant does not render endedness=\"SE\""
grep -qF "export OXO_CFG_SINGLE_END_MODE='true'" "$TMPDIR_TEST/bc2-guard-s3.shell" \
    || fail "BC2-A SE guard shell does not carry single_end_mode=true"
if grep -qF 'endedness=""' "$TMPDIR_TEST/bc2-se-bwa.shell" "$TMPDIR_TEST/bc2-guard-s3.shell"; then
    fail "BC2-A an endedness placeholder rendered empty in an SE expanded shell"
fi
"$OXO" dry-run .phase3-bc2-se.oxoflow > "$TMPDIR_TEST/bc2-dry-se.txt" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-dry-se.txt" >&2; fail "BC2-A dry-run SE variant failed"; }
grep -qF 'endedness="SE"' "$TMPDIR_TEST/bc2-dry-se.txt" \
    || fail "BC2-A SE dry-run shell does not render endedness=\"SE\""
if grep -qF '{meta.' "$TMPDIR_TEST/bc2-dry-se.txt" \
    || grep -qF 'endedness=""' "$TMPDIR_TEST/bc2-dry-se.txt"; then
    fail "BC2-A SE dry-run left an empty or unexpanded endedness placeholder"
fi

# Schema validation mutations: bad enum and missing column must fail; a
# missing row validates (coverage off for subset cohorts) but the guard shell
# renders an empty endedness and fails closed at runtime.
printf 'sample\tendedness\nS1\tXX\nS2\tPE\nS3\tSE\n' > "$TMPDIR_TEST/bc2-bad-enum.tsv"
bc2_meta_variant .phase3-bc2-bad-enum.oxoflow "$TMPDIR_TEST/bc2-bad-enum.tsv"
if "$OXO" validate .phase3-bc2-bad-enum.oxoflow > "$TMPDIR_TEST/bc2-bad-enum.log" 2>&1; then
    fail "BC2-A schema accepted metadata with endedness=XX"
fi
grep '^[[:space:]]*error \[META-005\]: ' "$TMPDIR_TEST/bc2-bad-enum.log" \
    | grep -qF -- "column 'endedness' value 'XX' is not one of the declared enum values: PE, SE" \
    || { cat "$TMPDIR_TEST/bc2-bad-enum.log" >&2; fail "BC2-A enum violation lacks the expected META-005 error"; }

printf 'sample\tfoo\nS1\tPE\n' > "$TMPDIR_TEST/bc2-no-col.tsv"
bc2_meta_variant .phase3-bc2-no-col.oxoflow "$TMPDIR_TEST/bc2-no-col.tsv"
if "$OXO" validate .phase3-bc2-no-col.oxoflow > "$TMPDIR_TEST/bc2-no-col.log" 2>&1; then
    fail "BC2-A schema accepted metadata without the required endedness column"
fi
grep '^[[:space:]]*error \[META-001\]: ' "$TMPDIR_TEST/bc2-no-col.log" \
    | grep -qF -- "required column 'endedness' is missing from the metadata table" \
    || { cat "$TMPDIR_TEST/bc2-no-col.log" >&2; fail "BC2-A missing column lacks the expected META-001 error"; }

printf 'sample\tendedness\nS2\tPE\nS3\tSE\n' > "$TMPDIR_TEST/bc2-missing-s1.tsv"
bc2_meta_variant .phase3-bc2-missing-s1.oxoflow "$TMPDIR_TEST/bc2-missing-s1.tsv"
if ! "$OXO" validate .phase3-bc2-missing-s1.oxoflow > "$TMPDIR_TEST/bc2-missing-s1.log" 2>&1; then
    cat "$TMPDIR_TEST/bc2-missing-s1.log" >&2
    fail "BC2-A missing-row metadata should validate (coverage off for subset cohorts)"
fi
grep -qF 'Loaded 2 metadata rows' "$TMPDIR_TEST/bc2-missing-s1.log" \
    || fail "BC2-A missing-row metadata did not load its two rows"
"$OXO" debug .phase3-bc2-missing-s1.oxoflow -r endedness_guard \
    > "$TMPDIR_TEST/bc2-missing-s1.debug" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-missing-s1.debug" >&2; fail "BC2-A debug failed for missing-row metadata"; }
grep -qFx 'endedness=""' "$TMPDIR_TEST/bc2-missing-s1.debug" \
    || fail "BC2-A missing-row metadata did not render an empty endedness for S1"

# Commenting out metadata_file (the pre-fix state) must fail validation with
# both the undefined-column warning and META-001: the mutation self-test for
# the active-metadata fix.
cp main.oxoflow .phase3-bc2-no-meta.oxoflow
python3 - .phase3-bc2-no-meta.oxoflow <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'metadata_file = "metadata/samples.tsv"\n'
if text.count(old) != 1:
    raise SystemExit("metadata_file mutation target missing")
text = text.replace(old, '# metadata_file = "metadata/samples.tsv"\n', 1)
open(path, "w", encoding="utf-8").write(text)
PY
if "$OXO" validate .phase3-bc2-no-meta.oxoflow > "$TMPDIR_TEST/bc2-no-meta.log" 2>&1; then
    fail "BC2-A validate accepted a workflow with no active metadata_file"
fi
grep -qF "WARN no metadata row defines a column 'endedness'" "$TMPDIR_TEST/bc2-no-meta.log" \
    || { cat "$TMPDIR_TEST/bc2-no-meta.log" >&2; fail "BC2-A inactive metadata mutation did not reproduce the undefined-column warning"; }
grep '^[[:space:]]*error \[META-001\]: ' "$TMPDIR_TEST/bc2-no-meta.log" \
    | grep -qF -- "required column 'endedness' is missing from the metadata table" \
    || { cat "$TMPDIR_TEST/bc2-no-meta.log" >&2; fail "BC2-A inactive metadata mutation did not emit META-001"; }

echo "==> BC2-A endedness_guard executed branch matrix (PE/SE/reads/config/missing row)"

bc2_guard_run() {
    local name=$1
    local wf=$2
    local inst=$3
    local mode=$4
    local rawmode=${5:-default}
    local message=${6:-}
    local shell="$TMPDIR_TEST/bc2-grun-$name.sh"
    local sb="$TMPDIR_TEST/bc2-grun-$name-sb"
    local log="$TMPDIR_TEST/bc2-grun-$name.log"
    expanded_instance endedness_guard "endedness_guard_cohort_$inst" "$wf" "$shell"
    mkdir -p "$sb/test/fixtures" "$sb/tmp"
    cp -R "$BC2_ROOT/test/fixtures/raw" "$sb/test/fixtures/raw"
    case "$rawmode" in
        default) ;;
        missing_r2) rm -f "$sb/test/fixtures/raw/${inst}_R2.fastq.gz" ;;
        missing_r1) rm -f "$sb/test/fixtures/raw/${inst}_R1.fastq.gz" ;;
        unit_names)
            rm -f "$sb/test/fixtures/raw/${inst}_R1.fastq.gz" "$sb/test/fixtures/raw/${inst}_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/${inst}_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/${inst}_L001_R2.fastq.gz"
            ;;
        with_r2) printf 'r2\n' | gzip > "$sb/test/fixtures/raw/${inst}_R2.fastq.gz" ;;
        no_reads)
            rm -f "$sb/test/fixtures/raw/${inst}_R1.fastq.gz" "$sb/test/fixtures/raw/${inst}_R2.fastq.gz"
            ;;
        pe_unit_multi_ok)
            rm -f "$sb/test/fixtures/raw/S1_R1.fastq.gz" "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            for u in L001 L002; do
                printf '%s-r1\n' "$u" | gzip > "$sb/test/fixtures/raw/S1_${u}_R1.fastq.gz"
                printf '%s-r2\n' "$u" | gzip > "$sb/test/fixtures/raw/S1_${u}_R2.fastq.gz"
            done
            ;;
        pe_partial_r2_missing)
            rm -f "$sb/test/fixtures/raw/S1_R1.fastq.gz" "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_L002_R1.fastq.gz"
            ;;
        pe_partial_r1_missing)
            rm -f "$sb/test/fixtures/raw/S1_R1.fastq.gz" "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R2.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_L002_R2.fastq.gz"
            ;;
        se_unit_ok)
            rm -f "$sb/test/fixtures/raw/S3_R1.fastq.gz" "$sb/test/fixtures/raw/S3_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S3_L001_R1.fastq.gz"
            ;;
        se_unit_with_r2)
            rm -f "$sb/test/fixtures/raw/S3_R1.fastq.gz" "$sb/test/fixtures/raw/S3_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S3_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S3_L001_R2.fastq.gz"
            ;;
        se_mixed_direct_unit)
            rm -f "$sb/test/fixtures/raw/S3_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S3_L001_R1.fastq.gz"
            ;;
        se_sibling_unit)
            rm -f "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R2.fastq.gz"
            ;;
        se_sibling_direct)
            rm -f "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_extra_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_extra_R2.fastq.gz"
            ;;
        se_no_r1_sibling_unit)
            rm -f "$sb/test/fixtures/raw/S1_R1.fastq.gz" "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R1.fastq.gz"
            ;;
        pe_sibling_unit_ok)
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R2.fastq.gz"
            ;;
        pe_sibling_direct_ok)
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_extra_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_extra_R2.fastq.gz"
            ;;
        pe_missing_r2_sibling_direct)
            rm -f "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_extra_R2.fastq.gz"
            ;;
        pe_missing_r2_sibling_unit)
            rm -f "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R2.fastq.gz"
            ;;
        pe_multi_sibling_ok)
            rm -f "$sb/test/fixtures/raw/S1_R1.fastq.gz" "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_L002_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_L002_R2.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_extra_L001_R2.fastq.gz"
            ;;
        pe_mixed_direct_unit_r2)
            rm -f "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R2.fastq.gz"
            ;;
        pe_mixed_direct_r2_unit_r1)
            rm -f "$sb/test/fixtures/raw/S1_R1.fastq.gz"
            printf 'r1\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R1.fastq.gz"
            printf 'r2\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R2.fastq.gz"
            ;;
        pe_mixed_direct_unit_pairs)
            printf 'direct-r1\n' | gzip > "$sb/test/fixtures/raw/S1_R1.fastq.gz"
            printf 'direct-r2\n' | gzip > "$sb/test/fixtures/raw/S1_R2.fastq.gz"
            printf 'unit-r1\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R1.fastq.gz"
            printf 'unit-r2\n' | gzip > "$sb/test/fixtures/raw/S1_L001_R2.fastq.gz"
            ;;
        *) fail "BC2-A unknown raw mode $rawmode" ;;
    esac
    if bc2_run_in_sb "$sb" "$shell" "$log"; then
        if [ "$mode" != expect_ok ]; then
            cat "$log" >&2
            fail "BC2-A endedness_guard $name unexpectedly succeeded"
        fi
    else
        if [ "$mode" != expect_fail ]; then
            cat "$log" >&2
            fail "BC2-A endedness_guard $name unexpectedly failed"
        fi
        grep '^error: ' "$log" | grep -qF -- "$message" \
            || { cat "$log" >&2; fail "BC2-A endedness_guard $name error lacks: $message"; }
    fi
}

bc2_guard_run pe_s1 main.oxoflow S1 expect_ok
bc2_guard_run pe_s2 main.oxoflow S2 expect_ok
bc2_guard_run pe_unit_names main.oxoflow S1 expect_ok unit_names
bc2_guard_run pe_missing_r2 main.oxoflow S2 expect_fail missing_r2 \
    "endedness_guard: sample 'S2' is marked PE in the metadata sheet but no R2 reads exist under"
bc2_guard_run pe_missing_r1 main.oxoflow S1 expect_fail missing_r1 \
    "endedness_guard: sample 'S1' has no R1 reads under"
bc2_guard_run se_ok .phase3-bc2-se.oxoflow S3 expect_ok
bc2_guard_run se_with_r2 .phase3-bc2-se.oxoflow S3 expect_fail with_r2 \
    "endedness_guard: sample 'S3' is marked SE in the metadata sheet but paired-end reads exist under"
bc2_guard_run missing_row .phase3-bc2-missing-s1.oxoflow S1 expect_fail default \
    "endedness_guard: sample 'S1' has endedness '' in the metadata sheet; expected SE or PE"
bc2_s3_only_variant .phase3-bc2-s3-only.oxoflow
bc2_guard_run se_without_flag .phase3-bc2-s3-only.oxoflow S3 expect_fail default \
    "endedness_guard: sample 'S3' is single-end (endedness=SE) but config.single_end_mode is false"

# Exact group-key / per-unit probes: multi-unit PE passes only when every
# unit has both mates; SE rejects unit R2; no reads fails closed.
bc2_guard_run pe_no_reads main.oxoflow S1 expect_fail no_reads \
    "endedness_guard: sample 'S1' has no R1 reads under"
bc2_guard_run pe_multi_ok main.oxoflow S1 expect_ok pe_unit_multi_ok
bc2_guard_run pe_partial_r2_missing main.oxoflow S1 expect_fail pe_partial_r2_missing \
    "endedness_guard: sample 'S1' is marked PE in the metadata sheet but unit 'L002' has R1 and no R2 reads under"
bc2_guard_run pe_partial_r1_missing main.oxoflow S1 expect_fail pe_partial_r1_missing \
    "endedness_guard: sample 'S1' is marked PE in the metadata sheet but unit 'L002' has R2 and no R1 reads under"
bc2_guard_run se_unit_ok .phase3-bc2-se.oxoflow S3 expect_ok se_unit_ok
bc2_guard_run se_unit_with_r2 .phase3-bc2-se.oxoflow S3 expect_fail se_unit_with_r2 \
    "endedness_guard: sample 'S3' is marked SE in the metadata sheet but paired-end reads exist under"

# Mixed direct single-pair/unit-named fixtures fail closed with an accurate
# mismatch message (not "no R2/R1 reads exist" when other units do exist);
# complete mixed direct+unit pairs are rejected as ambiguous naming.
bc2_guard_run pe_direct_unit_r2_mismatch main.oxoflow S1 expect_fail pe_mixed_direct_unit_r2 \
    "endedness_guard: sample 'S1' is marked PE in the metadata sheet but its direct single-pair R1 reads have no matching R2 reads (other R2 units exist) under"
bc2_guard_run pe_direct_r2_unit_mismatch main.oxoflow S1 expect_fail pe_mixed_direct_r2_unit_r1 \
    "endedness_guard: sample 'S1' is marked PE in the metadata sheet but its direct single-pair R2 reads have no matching R1 reads (other R1 units exist) under"
bc2_guard_run pe_mixed_naming main.oxoflow S1 expect_fail pe_mixed_direct_unit_pairs \
    "endedness_guard: sample 'S1' mixes direct single-pair reads with unit-named reads under"
bc2_guard_run se_mixed_naming .phase3-bc2-se.oxoflow S3 expect_fail se_mixed_direct_unit \
    "endedness_guard: sample 'S3' mixes direct single-pair reads with unit-named reads under"

# Sibling-prefix probes (declared S1 and S1_extra): a sibling's R1/R2 files
# (unit-named or direct) must neither satisfy nor fail S1's endedness check,
# and S1_extra must own its own direct and unit-named files.
printf 'sample\tendedness\nS1\tSE\nS1_extra\tPE\n' > "$TMPDIR_TEST/bc2-sibling-se.tsv"
bc2_sibling_variant .phase3-bc2-sibling-se.oxoflow "$TMPDIR_TEST/bc2-sibling-se.tsv" true
printf 'sample\tendedness\nS1\tPE\nS1_extra\tPE\n' > "$TMPDIR_TEST/bc2-sibling-pe.tsv"
bc2_sibling_variant .phase3-bc2-sibling-pe.oxoflow "$TMPDIR_TEST/bc2-sibling-pe.tsv" false
bc2_guard_run se_sibling_unit .phase3-bc2-sibling-se.oxoflow S1 expect_ok se_sibling_unit
bc2_guard_run se_sibling_direct .phase3-bc2-sibling-se.oxoflow S1 expect_ok se_sibling_direct
bc2_guard_run se_no_r1_sibling_unit .phase3-bc2-sibling-se.oxoflow S1 expect_fail se_no_r1_sibling_unit \
    "endedness_guard: sample 'S1' has no R1 reads under"
bc2_guard_run pe_sibling_unit_ok .phase3-bc2-sibling-pe.oxoflow S1 expect_ok pe_sibling_unit_ok
bc2_guard_run pe_sibling_direct_ok .phase3-bc2-sibling-pe.oxoflow S1 expect_ok pe_sibling_direct_ok
bc2_guard_run pe_missing_r2_sibling_direct .phase3-bc2-sibling-pe.oxoflow S1 expect_fail pe_missing_r2_sibling_direct \
    "endedness_guard: sample 'S1' is marked PE in the metadata sheet but no R2 reads exist under"
bc2_guard_run pe_missing_r2_sibling_unit .phase3-bc2-sibling-pe.oxoflow S1 expect_fail pe_missing_r2_sibling_unit \
    "endedness_guard: sample 'S1' is marked PE in the metadata sheet but no R2 reads exist under"
bc2_guard_run pe_multi_sibling_ok .phase3-bc2-sibling-pe.oxoflow S1 expect_ok pe_multi_sibling_ok
bc2_guard_run pe_sibling_direct_self .phase3-bc2-sibling-pe.oxoflow S1_extra expect_ok pe_sibling_direct_ok
bc2_guard_run pe_sibling_unit_self .phase3-bc2-sibling-pe.oxoflow S1_extra expect_ok pe_sibling_unit_ok

# Guard mutation self-tests. Each mutant shell is executed with the
# mutant evidence label so check_branch_coverage.py never counts it as
# production execution evidence.
bc2_guard_mutant_run() {
    local label=$1
    local base=$2
    local mode=$3
    local message=${4:-}
    local shell="$TMPDIR_TEST/bc2-gmut-$label.sh"
    local sb="$TMPDIR_TEST/bc2-grun-$base-sb"
    local log="$TMPDIR_TEST/bc2-gmut-$label.log"
    if bc2_run_in_sb "$sb" "$shell" "$log" OXO_EVIDENCE_LABEL=mutant; then
        if [ "$mode" != expect_ok ]; then
            cat "$log" >&2
            fail "BC2-A guard mutation '$label' unexpectedly succeeded"
        fi
    else
        if [ "$mode" != expect_fail ]; then
            cat "$log" >&2
            fail "BC2-A guard mutation '$label' unexpectedly failed"
        fi
        grep '^error: ' "$log" | grep -qF -- "$message" \
            || { cat "$log" >&2; fail "BC2-A guard mutation '$label' error lacks: $message"; }
    fi
}

# 1. Removing the SE-with-R2 check makes the direct and unit R2 fixtures pass.
cp "$TMPDIR_TEST/bc2-grun-se_with_r2.sh" "$TMPDIR_TEST/bc2-gmut-se-r2-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-se-r2-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$endedness" = "SE" ] && [ "${#r2_units[@]}" -ne 0 ]; then'
if text.count(old) != 1:
    raise SystemExit("guard SE/R2 mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run se-r2-off se_with_r2 expect_ok
if grep -qF 'paired-end reads exist' "$TMPDIR_TEST/bc2-gmut-se-r2-off.log"; then
    fail "BC2-A guard mutation 'se-r2-off': removed SE/R2 branch still emitted its error"
fi
cp "$TMPDIR_TEST/bc2-grun-se_unit_with_r2.sh" "$TMPDIR_TEST/bc2-gmut-se-r2-unit-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-se-r2-unit-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$endedness" = "SE" ] && [ "${#r2_units[@]}" -ne 0 ]; then'
if text.count(old) != 1:
    raise SystemExit("guard SE/R2 unit mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run se-r2-unit-off se_unit_with_r2 expect_ok

# 2. Removing the single_end_mode gate makes se_without_flag pass.
cp "$TMPDIR_TEST/bc2-grun-se_without_flag.sh" "$TMPDIR_TEST/bc2-gmut-seflag-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-seflag-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$endedness" = "SE" ] && [ "$single_end_mode" != "true" ]; then'
if text.count(old) != 1:
    raise SystemExit("guard single_end_mode mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run seflag-off se_without_flag expect_ok
if grep -qF 'config.single_end_mode is false' "$TMPDIR_TEST/bc2-gmut-seflag-off.log"; then
    fail "BC2-A guard mutation 'seflag-off': removed SE config gate still emitted its error"
fi

# 3. Disabling the sample-ownership filter makes sibling unit/direct R2 leak
#    into S1's SE check and fail.
cp "$TMPDIR_TEST/bc2-grun-se_sibling_unit.sh" "$TMPDIR_TEST/bc2-gmut-owner-filter-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-owner-filter-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$owner" != "$smp" ]; then'
if text.count(old) != 1:
    raise SystemExit("guard owner filter mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run owner-filter-off se_sibling_unit expect_fail \
    "endedness_guard: sample 'S1' is marked SE in the metadata sheet but paired-end reads exist under"
cp "$TMPDIR_TEST/bc2-grun-se_sibling_direct.sh" "$TMPDIR_TEST/bc2-gmut-owner-filter-direct-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-owner-filter-direct-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$owner" != "$smp" ]; then'
if text.count(old) != 1:
    raise SystemExit("guard owner filter direct mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run owner-filter-direct-off se_sibling_direct expect_fail \
    "endedness_guard: sample 'S1' is marked SE in the metadata sheet but paired-end reads exist under"

# 4. Disabling declared-sibling direct matching lets S1_extra_R1/R2 be parsed
#    as S1 unit "extra" and fail S1's SE check.
cp "$TMPDIR_TEST/bc2-grun-se_sibling_direct.sh" "$TMPDIR_TEST/bc2-gmut-declared-direct-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-declared-direct-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ -n "$s" ] && [ "$rest" = "$s" ]; then'
if text.count(old) != 1:
    raise SystemExit("guard declared direct mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run declared-direct-off se_sibling_direct expect_fail \
    "endedness_guard: sample 'S1' is marked SE in the metadata sheet but paired-end reads exist under"

# 5. Disabling direct single-pair matching for the sample itself makes
#    S1_extra's own S1_extra_R1/R2 look like S1 unit "extra".
cp "$TMPDIR_TEST/bc2-grun-pe_sibling_direct_self.sh" "$TMPDIR_TEST/bc2-gmut-direct-matching-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-direct-matching-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
for old in (
    'if [ "$rest" = "$smp" ]; then',
    'if [ -n "$s" ] && [ "$rest" = "$s" ]; then',
):
    if text.count(old) != 1:
        raise SystemExit(f"guard direct matching mutation target missing: {old}")
    text = text.replace(old, "if false; then", 1)
open(path, "w", encoding="utf-8").write(text)
PY
bc2_guard_mutant_run direct-matching-off pe_sibling_direct_self expect_fail \
    "endedness_guard: sample 'S1_extra' has no R1 reads under"

# 6. Removing the no-R1 check makes an empty PE sample pass; on the R2-only
#    fixture the per-unit R2-without-R1 loop then catches it.
cp "$TMPDIR_TEST/bc2-grun-pe_no_reads.sh" "$TMPDIR_TEST/bc2-gmut-no-r1-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-no-r1-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "${#r1_units[@]}" -eq 0 ]; then'
if text.count(old) != 1:
    raise SystemExit("guard no-R1 mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run no-r1-off pe_no_reads expect_ok
cp "$TMPDIR_TEST/bc2-grun-pe_missing_r1.sh" "$TMPDIR_TEST/bc2-gmut-no-r1-fallback.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-no-r1-fallback.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "${#r1_units[@]}" -eq 0 ]; then'
if text.count(old) != 1:
    raise SystemExit("guard no-R1 fallback mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run no-r1-fallback pe_missing_r1 expect_fail \
    "endedness_guard: sample 'S1' is marked PE in the metadata sheet but R2 reads exist with no R1 reads under"

# 7. Disabling the R1->R2 pairing check lets direct missing R2 and partial
#    multi-unit missing R2 pass.
cp "$TMPDIR_TEST/bc2-grun-pe_missing_r2.sh" "$TMPDIR_TEST/bc2-gmut-r1-r2-direct-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-r1-r2-direct-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$matched" = false ]; then'
if text.count(old) != 2:
    raise SystemExit("guard R1->R2 direct mutation target count != 2")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run r1-r2-direct-off pe_missing_r2 expect_ok
cp "$TMPDIR_TEST/bc2-grun-pe_partial_r2_missing.sh" "$TMPDIR_TEST/bc2-gmut-r1-r2-pairing-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-r1-r2-pairing-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$matched" = false ]; then'
if text.count(old) != 2:
    raise SystemExit("guard R1->R2 pairing mutation target count != 2")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run r1-r2-pairing-off pe_partial_r2_missing expect_ok

# 8. Disabling the R2->R1 pairing check lets partial multi-unit missing R1
#    pass.
cp "$TMPDIR_TEST/bc2-grun-pe_partial_r1_missing.sh" "$TMPDIR_TEST/bc2-gmut-r2-r1-pairing-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-r2-r1-pairing-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$matched" = false ]; then'
if text.count(old) != 2:
    raise SystemExit("guard R2->R1 pairing mutation target count != 2")
first = text.index(old)
second = text.index(old, first + len(old))
text = text[:second] + "if false; then" + text[second + len(old):]
open(path, "w", encoding="utf-8").write(text)
PY
bc2_guard_mutant_run r2-r1-pairing-off pe_partial_r1_missing expect_ok

# 9. Disabling the mixed direct/unit naming check accepts complete mixed pairs.
cp "$TMPDIR_TEST/bc2-grun-pe_mixed_naming.sh" "$TMPDIR_TEST/bc2-gmut-mixed-off.sh"
python3 - "$TMPDIR_TEST/bc2-gmut-mixed-off.sh" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$mixed" = true ]; then'
if text.count(old) != 1:
    raise SystemExit("guard mixed-naming mutation target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
bc2_guard_mutant_run mixed-off pe_mixed_naming expect_ok

# Runtime dependency: config_guard must be blocked when endedness_guard fails
# before expensive work starts; removing depends_on lets the mutant run.
python3 - "$TMPDIR_TEST/bc2-dep-sb" "$TMPDIR_TEST/bc2-dep-mut" "$BC2_ROOT" <<'PY'
import pathlib
import shutil
import sys

orig, mut, root = map(pathlib.Path, sys.argv[1:])
for sb in (orig, mut):
    if sb.exists():
        shutil.rmtree(sb)
    sb.mkdir(parents=True)
    shutil.copy(root / "main.oxoflow", sb / "main.oxoflow")
    shutil.copytree(root / "metadata", sb / "metadata")
    (sb / "envs").symlink_to(root / "envs", target_is_directory=True)
    (sb / "bin").symlink_to(root / "bin", target_is_directory=True)
    raw = sb / "raw_bad"
    raw.mkdir()
    (raw / "S1_R1.fastq.gz").write_bytes(b"r1\n")
text = (mut / "main.oxoflow").read_text(encoding="utf-8")
start = text.index('name = "config_guard"')
end = text.index("[[rules]]", start)
block = text[start:end]
old = 'depends_on = ["endedness_guard"]'
if block.count(old) != 1:
    raise SystemExit("config_guard dependency mutation target missing")
block = block.replace(old, "depends_on = []", 1)
(mut / "main.oxoflow").write_text(text[:start] + block + text[end:], encoding="utf-8")
PY
DEP_SB="$TMPDIR_TEST/bc2-dep-sb"
if ( cd "$DEP_SB" && "$OXO" run main.oxoflow --samples first:1 -t config_guard \
        raw_dir="$DEP_SB/raw_bad" ) > "$TMPDIR_TEST/bc2-dep-orig.log" 2>&1; then
    fail "BC2-A engine run with missing S1 R2 unexpectedly succeeded"
fi
grep '^stderr: error: ' "$TMPDIR_TEST/bc2-dep-orig.log" \
    | grep -qF -- "endedness_guard: sample 'S1' is marked PE in the metadata sheet but no R2 reads exist under $DEP_SB/raw_bad" \
    || { cat "$TMPDIR_TEST/bc2-dep-orig.log" >&2; fail "BC2-A runtime dependency test did not fail at endedness_guard"; }
if grep -qF 'blocked by failed dependency' "$TMPDIR_TEST/bc2-dep-orig.log"; then
    grep -qF "depends on 'endedness_guard_cohort_S1'" "$TMPDIR_TEST/bc2-dep-orig.log" \
        || fail "BC2-A blocked config_guard does not name its endedness_guard dependency"
else
    # oxo-flow v0.36.1 aborts fail-fast as soon as the dependency fails and
    # does not print the blocked-rule line; config_guard must still not run.
    if grep -qE '"event":"rule_(started|completed|failed)".*"rule":"config_guard"' \
            "$TMPDIR_TEST/bc2-dep-orig.log"; then
        cat "$TMPDIR_TEST/bc2-dep-orig.log" >&2
        fail "BC2-A config_guard ran after the failed endedness_guard dependency"
    fi
fi
DEP_MUT="$TMPDIR_TEST/bc2-dep-mut"
if ! ( cd "$DEP_MUT" && "$OXO" run main.oxoflow --samples first:1 -t config_guard \
        raw_dir="$DEP_MUT/raw_bad" ) > "$TMPDIR_TEST/bc2-dep-mut.log" 2>&1; then
    cat "$TMPDIR_TEST/bc2-dep-mut.log" >&2
    fail "BC2-A mutation self-test: config_guard without the endedness_guard dependency failed"
fi
if grep -qF 'endedness_guard' "$TMPDIR_TEST/bc2-dep-mut.log"; then
    fail "BC2-A mutation self-test: config_guard without the dependency still ran endedness_guard"
fi

# ---------------------------------------------------------------------------
echo "==> BC2-A2 cat_fastq declared-sibling ownership and full-plan/output tests"

bc2_cat_sandbox() {
    local sb=$1
    python3 - "$sb" <<'PY'
import pathlib
import shutil
import sys

sb = pathlib.Path(sys.argv[1])
if sb.exists():
    shutil.rmtree(sb)
(sb / "raw").mkdir(parents=True)
(sb / "results").mkdir(parents=True)
PY
}

bc2_cat_plan_check() {
    local plan=$1
    shift
    python3 - "$plan" "$@" <<'PY'
import re
import sys

plan, *expect = sys.argv[1:]
text = open(plan, encoding="utf-8").read()


def state(name):
    m = re.search(r"(?m)^\s*\d+\.\s+" + re.escape(name) + r"\s+\[([^\]]*)\]", text)
    return m.group(1) if m else None


for item in expect:
    name, want = item.split("=", 1)
    got = state(name)
    if want == "run":
        if not (got or "").startswith("run"):
            raise SystemExit(f"{name}: expected plan run, got {got!r}")
    elif want == "skip_when_false":
        if not (got or "").startswith("skip: when condition false"):
            raise SystemExit(f"{name}: expected skip_when_false, got {got!r}")
    elif want == "absent":
        if got is not None:
            raise SystemExit(f"{name}: expected absent, got {got!r}")
    else:
        raise SystemExit(f"unknown expectation {item}")
PY
}

bc2_cat_debug_only() {
    local debug=$1
    local expected=$2
    local forbidden=$3
    local headers
    headers=$(grep '^── Rule:' "$debug" || true)
    if [ "$headers" != "── Rule: $expected ──" ]; then
        cat "$debug" >&2
        fail "BC2-A2 debug expected only instance $expected, got: $headers"
    fi
    if [ -n "$forbidden" ] && grep -qF -- "$forbidden" "$debug"; then
        cat "$debug" >&2
        fail "BC2-A2 debug unexpectedly mentions $forbidden"
    fi
}

bc2_cat_expect_file() {
    local got=$1
    local want=$2
    local label=$3
    [ -f "$got" ] || fail "BC2-A2 $label: missing output $got"
    if ! cmp -s "$got" "$want"; then
        { echo "--- got ---"; cat "$got"; echo "--- want ---"; cat "$want"; } >&2
        fail "BC2-A2 $label output mismatch"
    fi
}

# 1. SE S1 direct + declared sibling S1_extra direct files: the engine creates
#    cat_fastq_r1_S1 from the greedy prefix match, but the shell must select
#    S1's own direct R1 only; no cat_fastq instance exists for S1_extra.
CAT_SB="$TMPDIR_TEST/bc2-cat-se-direct-sb"
bc2_cat_sandbox "$CAT_SB"
printf '@S1_R1\n' > "$CAT_SB/raw/S1_R1.fastq.gz"
printf '@S1_extra_R1\n' > "$CAT_SB/raw/S1_extra_R1.fastq.gz"
printf '@S1_extra_R2\n' > "$CAT_SB/raw/S1_extra_R2.fastq.gz"
bc2_sibling_variant .phase3-bc2-cat-se-direct.oxoflow "$TMPDIR_TEST/bc2-sibling-se.tsv" \
    true "$CAT_SB/raw" "$CAT_SB/results"
if ! "$OXO" dry-run .phase3-bc2-cat-se-direct.oxoflow \
        > "$TMPDIR_TEST/bc2-cat-se-direct.plan" 2>&1; then
    cat "$TMPDIR_TEST/bc2-cat-se-direct.plan" >&2
    fail "BC2-A2 SE sibling-direct dry-run failed"
fi
bc2_cat_plan_check "$TMPDIR_TEST/bc2-cat-se-direct.plan" \
    cat_fastq_r1_S1=run cat_fastq_r1_S1_extra=absent \
    cat_fastq_r2_S1=skip_when_false cat_fastq_r2_S1_extra=absent \
    trimgalore_se_cohort_S1=run
"$OXO" debug .phase3-bc2-cat-se-direct.oxoflow -r cat_fastq_r1 \
    > "$TMPDIR_TEST/bc2-cat-se-direct.debug" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-cat-se-direct.debug" >&2; fail "BC2-A2 SE sibling-direct debug failed"; }
bc2_cat_debug_only "$TMPDIR_TEST/bc2-cat-se-direct.debug" \
    cat_fastq_r1_S1 cat_fastq_r1_S1_extra
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .phase3-bc2-cat-se-direct.oxoflow \
    "$TMPDIR_TEST/bc2-cat-se-direct-r1.sh"
grep -qF "export OXO_CFG_SAMPLES_LIST='S1,S1_extra'" "$TMPDIR_TEST/bc2-cat-se-direct-r1.sh" \
    || fail "BC2-A2 SE sibling-direct shell lacks the declared samples list"
grep -qF 'if [ "$rest" = "S1" ]; then' "$TMPDIR_TEST/bc2-cat-se-direct-r1.sh" \
    || fail "BC2-A2 SE sibling-direct shell lacks the direct S1 ownership branch"
grep -qF 'if [ "$skip_direct" = true ]; then' "$TMPDIR_TEST/bc2-cat-se-direct-r1.sh" \
    || fail "BC2-A2 SE sibling-direct shell lacks the declared-sibling exclusion branch"
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-se-direct-r1.sh" \
    "$TMPDIR_TEST/bc2-cat-se-direct-r1.log" \
    || { cat "$TMPDIR_TEST/bc2-cat-se-direct-r1.log" >&2; fail "BC2-A2 SE sibling-direct cat_fastq_r1 shell failed"; }
printf '@S1_R1\n' > "$TMPDIR_TEST/bc2-cat-want-se-r1"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_R1.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-se-r1" "SE sibling-direct S1_R1"
[ ! -e "$CAT_SB/results/fastq/S1_extra_R1.fastq.gz" ] \
    || fail "BC2-A2 SE sibling-direct unexpectedly produced a sibling output"

# 2. PE S1 direct + declared sibling S1_extra direct files: both cat_fastq
#    instances are keyed S1 by the engine; both must select S1's own mates and
#    no S1_extra cat_fastq instance may exist.
CAT_SB="$TMPDIR_TEST/bc2-cat-pe-direct-sb"
bc2_cat_sandbox "$CAT_SB"
printf '@S1_R1\n' > "$CAT_SB/raw/S1_R1.fastq.gz"
printf '@S1_R2\n' > "$CAT_SB/raw/S1_R2.fastq.gz"
printf '@S1_extra_R1\n' > "$CAT_SB/raw/S1_extra_R1.fastq.gz"
printf '@S1_extra_R2\n' > "$CAT_SB/raw/S1_extra_R2.fastq.gz"
bc2_sibling_variant .phase3-bc2-cat-pe-direct.oxoflow "$TMPDIR_TEST/bc2-sibling-pe.tsv" \
    false "$CAT_SB/raw" "$CAT_SB/results"
if ! "$OXO" dry-run .phase3-bc2-cat-pe-direct.oxoflow \
        > "$TMPDIR_TEST/bc2-cat-pe-direct.plan" 2>&1; then
    cat "$TMPDIR_TEST/bc2-cat-pe-direct.plan" >&2
    fail "BC2-A2 PE sibling-direct dry-run failed"
fi
bc2_cat_plan_check "$TMPDIR_TEST/bc2-cat-pe-direct.plan" \
    cat_fastq_r1_S1=run cat_fastq_r2_S1=run \
    cat_fastq_r1_S1_extra=absent cat_fastq_r2_S1_extra=absent \
    trimgalore_cohort_S1=run trimgalore_cohort_S1_extra=run
"$OXO" debug .phase3-bc2-cat-pe-direct.oxoflow -r cat_fastq_r1 \
    > "$TMPDIR_TEST/bc2-cat-pe-direct-r1.debug" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-cat-pe-direct-r1.debug" >&2; fail "BC2-A2 PE sibling-direct r1 debug failed"; }
bc2_cat_debug_only "$TMPDIR_TEST/bc2-cat-pe-direct-r1.debug" \
    cat_fastq_r1_S1 cat_fastq_r1_S1_extra
"$OXO" debug .phase3-bc2-cat-pe-direct.oxoflow -r cat_fastq_r2 \
    > "$TMPDIR_TEST/bc2-cat-pe-direct-r2.debug" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-cat-pe-direct-r2.debug" >&2; fail "BC2-A2 PE sibling-direct r2 debug failed"; }
bc2_cat_debug_only "$TMPDIR_TEST/bc2-cat-pe-direct-r2.debug" \
    cat_fastq_r2_S1 cat_fastq_r2_S1_extra
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .phase3-bc2-cat-pe-direct.oxoflow \
    "$TMPDIR_TEST/bc2-cat-pe-direct-r1.sh"
expanded_instance cat_fastq_r2 cat_fastq_r2_S1 .phase3-bc2-cat-pe-direct.oxoflow \
    "$TMPDIR_TEST/bc2-cat-pe-direct-r2.sh"
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-pe-direct-r1.sh" \
    "$TMPDIR_TEST/bc2-cat-pe-direct-r1.log" \
    || { cat "$TMPDIR_TEST/bc2-cat-pe-direct-r1.log" >&2; fail "BC2-A2 PE sibling-direct cat_fastq_r1 shell failed"; }
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-pe-direct-r2.sh" \
    "$TMPDIR_TEST/bc2-cat-pe-direct-r2.log" \
    || { cat "$TMPDIR_TEST/bc2-cat-pe-direct-r2.log" >&2; fail "BC2-A2 PE sibling-direct cat_fastq_r2 shell failed"; }
printf '@S1_R1\n' > "$TMPDIR_TEST/bc2-cat-want-pe-r1"
printf '@S1_R2\n' > "$TMPDIR_TEST/bc2-cat-want-pe-r2"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_R1.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-pe-r1" "PE sibling-direct S1_R1"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_R2.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-pe-r2" "PE sibling-direct S1_R2"
[ ! -e "$CAT_SB/results/fastq/S1_extra_R1.fastq.gz" ] \
    || fail "BC2-A2 PE sibling-direct unexpectedly produced a sibling R1 output"
[ ! -e "$CAT_SB/results/fastq/S1_extra_R2.fastq.gz" ] \
    || fail "BC2-A2 PE sibling-direct unexpectedly produced a sibling R2 output"

# 3. PE S1 direct + declared sibling S1_extra unit-named files: S1 has no
#    cat_fastq instance (its direct files are pass-through), while S1_extra's
#    unit instance concatenates only the sibling's unit files.
CAT_SB="$TMPDIR_TEST/bc2-cat-pe-unit-sb"
bc2_cat_sandbox "$CAT_SB"
printf '@S1_R1\n' > "$CAT_SB/raw/S1_R1.fastq.gz"
printf '@S1_R2\n' > "$CAT_SB/raw/S1_R2.fastq.gz"
printf '@S1_extra_L001_R1\n' > "$CAT_SB/raw/S1_extra_L001_R1.fastq.gz"
printf '@S1_extra_L001_R2\n' > "$CAT_SB/raw/S1_extra_L001_R2.fastq.gz"
bc2_sibling_variant .phase3-bc2-cat-pe-unit.oxoflow "$TMPDIR_TEST/bc2-sibling-pe.tsv" \
    false "$CAT_SB/raw" "$CAT_SB/results"
if ! "$OXO" dry-run .phase3-bc2-cat-pe-unit.oxoflow \
        > "$TMPDIR_TEST/bc2-cat-pe-unit.plan" 2>&1; then
    cat "$TMPDIR_TEST/bc2-cat-pe-unit.plan" >&2
    fail "BC2-A2 PE sibling-unit dry-run failed"
fi
bc2_cat_plan_check "$TMPDIR_TEST/bc2-cat-pe-unit.plan" \
    cat_fastq_r1_S1=absent cat_fastq_r2_S1=absent \
    cat_fastq_r1_S1_extra=run cat_fastq_r2_S1_extra=run
"$OXO" debug .phase3-bc2-cat-pe-unit.oxoflow -r cat_fastq_r1 \
    > "$TMPDIR_TEST/bc2-cat-pe-unit-r1.debug" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-cat-pe-unit-r1.debug" >&2; fail "BC2-A2 PE sibling-unit r1 debug failed"; }
bc2_cat_debug_only "$TMPDIR_TEST/bc2-cat-pe-unit-r1.debug" cat_fastq_r1_S1_extra ""
expanded_instance cat_fastq_r1 cat_fastq_r1_S1_extra .phase3-bc2-cat-pe-unit.oxoflow \
    "$TMPDIR_TEST/bc2-cat-pe-unit-r1.sh"
expanded_instance cat_fastq_r2 cat_fastq_r2_S1_extra .phase3-bc2-cat-pe-unit.oxoflow \
    "$TMPDIR_TEST/bc2-cat-pe-unit-r2.sh"
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-pe-unit-r1.sh" \
    "$TMPDIR_TEST/bc2-cat-pe-unit-r1.log" \
    || { cat "$TMPDIR_TEST/bc2-cat-pe-unit-r1.log" >&2; fail "BC2-A2 PE sibling-unit cat_fastq_r1 shell failed"; }
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-pe-unit-r2.sh" \
    "$TMPDIR_TEST/bc2-cat-pe-unit-r2.log" \
    || { cat "$TMPDIR_TEST/bc2-cat-pe-unit-r2.log" >&2; fail "BC2-A2 PE sibling-unit cat_fastq_r2 shell failed"; }
printf '@S1_extra_L001_R1\n' > "$TMPDIR_TEST/bc2-cat-want-unit-r1"
printf '@S1_extra_L001_R2\n' > "$TMPDIR_TEST/bc2-cat-want-unit-r2"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_extra_R1.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-unit-r1" "PE sibling-unit S1_extra_R1"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_extra_R2.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-unit-r2" "PE sibling-unit S1_extra_R2"
[ ! -e "$CAT_SB/results/fastq/S1_R1.fastq.gz" ] \
    || fail "BC2-A2 PE sibling-unit unexpectedly produced an S1 cat_fastq output"

# 4. PE mixed direct/unit files for one sample concatenate deterministically in
#    sorted glob order (the guard rejects this ambiguous naming at runtime).
CAT_SB="$TMPDIR_TEST/bc2-cat-mixed-sb"
bc2_cat_sandbox "$CAT_SB"
printf '@S1_L001_R1\n' > "$CAT_SB/raw/S1_L001_R1.fastq.gz"
printf '@S1_L001_R2\n' > "$CAT_SB/raw/S1_L001_R2.fastq.gz"
printf '@S1_R1\n' > "$CAT_SB/raw/S1_R1.fastq.gz"
printf '@S1_R2\n' > "$CAT_SB/raw/S1_R2.fastq.gz"
bc2_sibling_variant .phase3-bc2-cat-mixed.oxoflow "$TMPDIR_TEST/bc2-sibling-pe.tsv" \
    false "$CAT_SB/raw" "$CAT_SB/results"
if ! "$OXO" dry-run .phase3-bc2-cat-mixed.oxoflow \
        > "$TMPDIR_TEST/bc2-cat-mixed.plan" 2>&1; then
    cat "$TMPDIR_TEST/bc2-cat-mixed.plan" >&2
    fail "BC2-A2 mixed direct/unit dry-run failed"
fi
bc2_cat_plan_check "$TMPDIR_TEST/bc2-cat-mixed.plan" \
    cat_fastq_r1_S1=run cat_fastq_r2_S1=run \
    cat_fastq_r1_S1_extra=absent cat_fastq_r2_S1_extra=absent
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .phase3-bc2-cat-mixed.oxoflow \
    "$TMPDIR_TEST/bc2-cat-mixed-r1.sh"
expanded_instance cat_fastq_r2 cat_fastq_r2_S1 .phase3-bc2-cat-mixed.oxoflow \
    "$TMPDIR_TEST/bc2-cat-mixed-r2.sh"
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-mixed-r1.sh" \
    "$TMPDIR_TEST/bc2-cat-mixed-r1.log" \
    || { cat "$TMPDIR_TEST/bc2-cat-mixed-r1.log" >&2; fail "BC2-A2 mixed cat_fastq_r1 shell failed"; }
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-mixed-r2.sh" \
    "$TMPDIR_TEST/bc2-cat-mixed-r2.log" \
    || { cat "$TMPDIR_TEST/bc2-cat-mixed-r2.log" >&2; fail "BC2-A2 mixed cat_fastq_r2 shell failed"; }
printf '@S1_L001_R1\n@S1_R1\n' > "$TMPDIR_TEST/bc2-cat-want-mixed-r1"
printf '@S1_L001_R2\n@S1_R2\n' > "$TMPDIR_TEST/bc2-cat-want-mixed-r2"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_R1.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-mixed-r1" "mixed direct/unit S1_R1"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_R2.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-mixed-r2" "mixed direct/unit S1_R2"

# 5. Mutations prove the output tests catch the old sibling-leak bug and a
#    dropped direct-read branch; both mutant runs carry the mutant label.
cp .phase3-bc2-cat-pe-direct.oxoflow .phase3-bc2-cat-mut-sibling.oxoflow
python3 - .phase3-bc2-cat-mut-sibling.oxoflow <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$skip_direct" = true ]; then'
if text.count(old) != 2:
    raise SystemExit(f"cat_fastq sibling mutation target count={text.count(old)}")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then"))
PY
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .phase3-bc2-cat-mut-sibling.oxoflow \
    "$TMPDIR_TEST/bc2-cat-mut-sibling-r1.sh"
CAT_SB="$TMPDIR_TEST/bc2-cat-pe-direct-sb"
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-mut-sibling-r1.sh" \
    "$TMPDIR_TEST/bc2-cat-mut-sibling-r1.log" OXO_EVIDENCE_LABEL=mutant \
    || { cat "$TMPDIR_TEST/bc2-cat-mut-sibling-r1.log" >&2; fail "BC2-A2 mutated cat_fastq_r1 shell failed"; }
grep -qFx '@S1_extra_R1' "$CAT_SB/results/fastq/S1_R1.fastq.gz" \
    || fail "BC2-A2 cat_fastq sibling mutation did not reproduce sibling read leakage"

cp .phase3-bc2-cat-mixed.oxoflow .phase3-bc2-cat-mut-mixed.oxoflow
python3 - .phase3-bc2-cat-mut-mixed.oxoflow <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$rest" = "{sample}" ]; then'
if text.count(old) != 2:
    raise SystemExit(f"cat_fastq direct mutation target count={text.count(old)}")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then"))
PY
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .phase3-bc2-cat-mut-mixed.oxoflow \
    "$TMPDIR_TEST/bc2-cat-mut-mixed-r1.sh"
expanded_instance cat_fastq_r2 cat_fastq_r2_S1 .phase3-bc2-cat-mut-mixed.oxoflow \
    "$TMPDIR_TEST/bc2-cat-mut-mixed-r2.sh"
CAT_SB="$TMPDIR_TEST/bc2-cat-mixed-sb"
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-mut-mixed-r1.sh" \
    "$TMPDIR_TEST/bc2-cat-mut-mixed-r1.log" OXO_EVIDENCE_LABEL=mutant \
    || { cat "$TMPDIR_TEST/bc2-cat-mut-mixed-r1.log" >&2; fail "BC2-A2 mutated mixed cat_fastq_r1 shell failed"; }
bc2_run_in_sb "$CAT_SB" "$TMPDIR_TEST/bc2-cat-mut-mixed-r2.sh" \
    "$TMPDIR_TEST/bc2-cat-mut-mixed-r2.log" OXO_EVIDENCE_LABEL=mutant \
    || { cat "$TMPDIR_TEST/bc2-cat-mut-mixed-r2.log" >&2; fail "BC2-A2 mutated mixed cat_fastq_r2 shell failed"; }
printf '@S1_L001_R1\n' > "$TMPDIR_TEST/bc2-cat-want-mut-mixed-r1"
printf '@S1_L001_R2\n' > "$TMPDIR_TEST/bc2-cat-want-mut-mixed-r2"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_R1.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-mut-mixed-r1" "mutated mixed S1_R1 (direct dropped)"
bc2_cat_expect_file "$CAT_SB/results/fastq/S1_R2.fastq.gz" \
    "$TMPDIR_TEST/bc2-cat-want-mut-mixed-r2" "mutated mixed S1_R2 (direct dropped)"

# ---------------------------------------------------------------------------
echo "==> BC2-B inventory drift checker mutations"

BC2_INV_SB="$TMPDIR_TEST/bc2-inv-sb"
BC2_INV_BASE="$TMPDIR_TEST/bc2-inv-base"
BC2_INV_PLAN="$TMPDIR_TEST/bc2-inv-plan.txt"
BC2_INV_EVID="$TMPDIR_TEST/bc2-inv-evidence.tsv"
cp "$TMPDIR_TEST/default-live.txt" "$BC2_INV_PLAN"
cp "$OXO_EVIDENCE_LOG" "$BC2_INV_EVID"
python3 - "$BC2_ROOT" "$BC2_INV_SB" "$BC2_INV_BASE" <<'PY'
import pathlib
import shutil
import sys

root, sb, base = map(pathlib.Path, sys.argv[1:])
for path in (sb, base):
    if path.exists():
        shutil.rmtree(path)
    path.mkdir(parents=True)
shutil.copy(root / "main.oxoflow", sb / "main.oxoflow")
shutil.copytree(root / "metadata", sb / "metadata")
shutil.copytree(root / "test/fixtures/raw", sb / "test/fixtures/raw")
PY

BC2_CHECK=(python3 test/check_branch_coverage.py --root "$BC2_INV_SB" \
    --workflow "$BC2_INV_SB/main.oxoflow" --inventory "$BC2_INV_SB/inventory.json" \
    --plan "$BC2_INV_PLAN" --evidence "$BC2_INV_EVID")

"${BC2_CHECK[@]}" --write > "$TMPDIR_TEST/bc2-inv-write.log" 2>&1 \
    || { cat "$TMPDIR_TEST/bc2-inv-write.log" >&2; fail "BC2-B inventory write failed in the sandbox"; }
cp "$BC2_INV_SB/main.oxoflow" "$BC2_INV_BASE/main.oxoflow"
cp "$BC2_INV_SB/metadata/samples.tsv" "$BC2_INV_BASE/samples.tsv"
cp "$BC2_INV_SB/inventory.json" "$BC2_INV_BASE/inventory.json"
cp "$BC2_INV_PLAN" "$BC2_INV_BASE/plan.txt"
cp "$BC2_INV_EVID" "$BC2_INV_BASE/evidence.tsv"
if ! "${BC2_CHECK[@]}" > "$TMPDIR_TEST/bc2-inv-baseline.log" 2>&1; then
    cat "$TMPDIR_TEST/bc2-inv-baseline.log" >&2
    fail "BC2-B baseline inventory check failed in the sandbox"
fi
grep -q '^branch coverage inventory OK:' "$TMPDIR_TEST/bc2-inv-baseline.log" \
    || fail "BC2-B baseline inventory check did not report OK"

bc2_inv_reset() {
    cp "$BC2_INV_BASE/main.oxoflow" "$BC2_INV_SB/main.oxoflow"
    cp "$BC2_INV_BASE/samples.tsv" "$BC2_INV_SB/metadata/samples.tsv"
    cp "$BC2_INV_BASE/inventory.json" "$BC2_INV_SB/inventory.json"
    cp "$BC2_INV_BASE/plan.txt" "$BC2_INV_PLAN"
    cp "$BC2_INV_BASE/evidence.tsv" "$BC2_INV_EVID"
}

bc2_inv_expect_fail() {
    local name=$1
    local needle=$2
    local log="$TMPDIR_TEST/bc2-inv-$name.log"
    if "${BC2_CHECK[@]}" > "$log" 2>&1; then
        cat "$log" >&2
        fail "BC2-B drift mutation '$name' passed unexpectedly"
    fi
    grep -qF -- "$needle" "$log" \
        || { cat "$log" >&2; fail "BC2-B drift mutation '$name' did not report: $needle"; }
}

# 1. when-expression drift.
bc2_inv_reset
python3 - "$BC2_INV_SB/main.oxoflow" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
start = text.index('name = "endedness_guard"')
end = text.index("[[rules]]", start)
block = text[start:end]
old = 'when = "true"'
if block.count(old) != 1:
    raise SystemExit("when drift target missing")
block = block.replace(old, 'when = "false"', 1)
open(path, "w", encoding="utf-8").write(text[:start] + block + text[end:])
PY
bc2_inv_expect_fail when_drift 'endedness_guard: when drift'

# 2. when-atom drift.
bc2_inv_reset
python3 - "$BC2_INV_SB/main.oxoflow" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
start = text.index('name = "fastqc"')
end = text.index("[[rules]]", start)
block = text[start:end]
old = "!= 'SE'"
if block.count(old) != 1:
    raise SystemExit("atom drift target missing")
block = block.replace(old, "== 'SE'", 1)
open(path, "w", encoding="utf-8").write(text[:start] + block + text[end:])
PY
bc2_inv_expect_fail atom_drift 'fastqc: atom drift'

# 3. new workflow rule missing from the inventory.
bc2_inv_reset
python3 - "$BC2_INV_SB/main.oxoflow" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
needle = '[[rules]]\nname = "endedness_guard"'
if text.count(needle) != 1:
    raise SystemExit("extra-rule target missing")
replacement = (
    '[[rules]]\nname = "bc_inventory_probe"\nwhen = "false"\n'
    'input = []\noutput = []\nshell = "true"\n\n' + needle
)
open(path, "w", encoding="utf-8").write(text.replace(needle, replacement, 1))
PY
bc2_inv_expect_fail extra_rule "inventory is missing rules: ['bc_inventory_probe']"

# 4. inventory rule removed from the workflow.
bc2_inv_reset
python3 - "$BC2_INV_SB/main.oxoflow" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
start = text.index('[[rules]]\nname = "cat_fastq_r1"')
end = text.index('[[rules]]\nname = "cat_fastq_r2"')
open(path, "w", encoding="utf-8").write(text[:start] + text[end:])
PY
bc2_inv_expect_fail removed_rule "inventory has unknown rules: ['cat_fastq_r1']"

# 5. config default drift.
bc2_inv_reset
python3 - "$BC2_INV_SB/main.oxoflow" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = "\nskip_trimming = false\n"
if text.count(old) != 1:
    raise SystemExit("config default drift target missing")
open(path, "w", encoding="utf-8").write(
    text.replace(old, "\nskip_trimming = true\n", 1)
)
PY
bc2_inv_expect_fail config_drift 'fastqc: default.execution drift'

# 6. metadata row drift.
bc2_inv_reset
python3 - "$BC2_INV_SB/metadata/samples.tsv" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = "S1\tPE"
if text.count(old) != 1:
    raise SystemExit("metadata drift target missing")
open(path, "w", encoding="utf-8").write(text.replace(old, "S1\tSE", 1))
PY
bc2_inv_expect_fail metadata_drift 'bismark_align: default.when_true_samples drift'

# 7. engine plan contradicting the static truth table.
bc2_inv_reset
python3 - "$BC2_INV_PLAN" <<'PY'
import re
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
new, count = re.subn(
    r"(?m)^(\s*\d+\.\s+samtools_sort_cohort_S1\s+)\[[^\]]*\]",
    r"\1[skip: when condition false]",
    text,
)
if count != 1:
    raise SystemExit(f"plan conflict target count={count}")
open(path, "w", encoding="utf-8").write(new)
PY
bc2_inv_expect_fail plan_conflict 'samtools_sort: plan eligible samples'

# 8. inventory plan_listing contradiction.
bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["rules"]["endedness_guard"]["plan_listing"] = "absent"
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail plan_listing "endedness_guard: inventory plan_listing 'absent' contradicts execution=run"

# 9. runtime evidence drift.
bc2_inv_reset
python3 - "$BC2_INV_EVID" <<'PY'
import sys

path = sys.argv[1]
lines = open(path, encoding="utf-8").readlines()
kept = [l for l in lines if not l.startswith("executed\tbismark_align\t")]
if len(kept) == len(lines):
    raise SystemExit("evidence drift target missing")
open(path, "w", encoding="utf-8").writelines(kept)
PY
bc2_inv_expect_fail evidence_drift 'bismark_align: evidence instances drift'

# 10. live-default observed list drift.
bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["live_default_run"]["observed_rules_4957d7dc"].pop()
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail observed_drift 'inventory live_default_run observed list drifted'

# 11. inactive metadata_file must be rejected by the checker.
bc2_inv_reset
python3 - "$BC2_INV_SB/main.oxoflow" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'metadata_file = "metadata/samples.tsv"\n'
if text.count(old) != 1:
    raise SystemExit("inactive metadata target missing")
open(path, "w", encoding="utf-8").write(
    text.replace(old, '# metadata_file = "metadata/samples.tsv"\n', 1))
PY
bc2_inv_expect_fail inactive_metadata 'workflow has no active [workflow] metadata_file'

# 11a. summary aggregate drift (rules, executed-shell rules/instances, plan
#      counts and plan_listing totals printed in the OK line).
bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["summary"]["rules"] -= 1
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail summary_rules 'summary.rules drift'

bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["summary"]["executed_shell_rules"] -= 1
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail summary_executed 'summary.executed_shell_rules drift'

bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["summary"]["executed_shell_instances"] -= 1
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail summary_instances 'summary.executed_shell_instances drift'

bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["summary"]["default_plan_run_rules"] += 1
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail summary_plan_rules 'summary.default_plan_run_rules drift'

bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["summary"]["plan_listing"]["run"] += 1
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail summary_plan_listing 'summary.plan_listing drift'

# 11b. evidence instance membership: wrong-rule owner, cross-rule prefix
#      collision (fastqc_se vs fastqc), unknown instance name.
bc2_inv_reset
printf 'executed\tendedness_guard\tbismark_align_cohort_S1\ttest/run.sh\tproduction\n' \
    >> "$BC2_INV_EVID"
bc2_inv_expect_fail evidence_wrong_owner \
    "endedness_guard: evidence instance 'bismark_align_cohort_S1' belongs to rule 'bismark_align'"

bc2_inv_reset
printf 'executed\tfastqc\tfastqc_se_cohort_S3\ttest/run.sh\tproduction\n' \
    >> "$BC2_INV_EVID"
bc2_inv_expect_fail evidence_prefix_owner \
    "fastqc: evidence instance 'fastqc_se_cohort_S3' belongs to rule 'fastqc_se'"

bc2_inv_reset
printf 'executed\tendedness_guard\tnot_a_rule_instance\ttest/run.sh\tproduction\n' \
    >> "$BC2_INV_EVID"
bc2_inv_expect_fail evidence_unknown_instance \
    "endedness_guard: evidence instance 'not_a_rule_instance' does not match any rule instance name"

# 11b-2. A fake suffix under a real rule prefix must be rejected even when the
#        evidence log, inventory instance list and summary count agree.
bc2_inv_reset
python3 - "$BC2_INV_EVID" "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

evid, inv_path = sys.argv[1:]
with open(evid, "a", encoding="utf-8") as fh:
    fh.write("executed\tbismark_align\tbismark_align_cohort_FAKE\ttest/run.sh\tproduction\n")
inv = json.load(open(inv_path, encoding="utf-8"))
rule = inv["rules"]["bismark_align"]
if "bismark_align_cohort_FAKE" in rule["evidence"]["instances"]:
    raise SystemExit("fake evidence instance already present")
rule["evidence"]["instances"] = sorted(
    rule["evidence"]["instances"] + ["bismark_align_cohort_FAKE"]
)
inv["summary"]["executed_shell_instances"] += 1
with open(inv_path, "w", encoding="utf-8") as fh:
    json.dump(inv, fh, indent=2)
    fh.write("\n")
PY
bc2_inv_expect_fail evidence_fake_suffix \
    "bismark_align: evidence instance 'bismark_align_cohort_FAKE' is not a declared instance of rule 'bismark_align'"

# 11b-3. The same fake-suffix check applies to singleton rules.
bc2_inv_reset
python3 - "$BC2_INV_EVID" "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

evid, inv_path = sys.argv[1:]
with open(evid, "a", encoding="utf-8") as fh:
    fh.write("executed\tconfig_guard\tconfig_guard_FAKE\ttest/run.sh\tproduction\n")
inv = json.load(open(inv_path, encoding="utf-8"))
rule = inv["rules"]["config_guard"]
rule["evidence"]["instances"] = sorted(rule["evidence"]["instances"] + ["config_guard_FAKE"])
inv["summary"]["executed_shell_instances"] += 1
with open(inv_path, "w", encoding="utf-8") as fh:
    json.dump(inv, fh, indent=2)
    fh.write("\n")
PY
bc2_inv_expect_fail evidence_fake_singleton \
    "config_guard: evidence instance 'config_guard_FAKE' is not a declared instance of rule 'config_guard'"

# 11b-4. Inventory known_sample_names drift is rejected.
bc2_inv_reset
python3 - "$BC2_INV_SB/inventory.json" <<'PY'
import json
import sys

path = sys.argv[1]
inv = json.load(open(path, encoding="utf-8"))
inv["known_sample_names"].append("FAKE_SAMPLE")
json.dump(inv, open(path, "w", encoding="utf-8"), indent=2)
PY
bc2_inv_expect_fail known_sample_names_drift 'known_sample_names drift'

# 11c. mutant-labeled evidence is recorded but excluded; the same line with a
#      production label is counted and rejected.
bc2_inv_reset
printf 'executed\tbwamem3_align_unsorted\tbwamem3_align_unsorted\ttest/run.sh\tmutant\n' \
    >> "$BC2_INV_EVID"
if ! "${BC2_CHECK[@]}" > "$TMPDIR_TEST/bc2-inv-mutant-label.log" 2>&1; then
    cat "$TMPDIR_TEST/bc2-inv-mutant-label.log" >&2
    fail "BC2-B mutant-labeled evidence was counted as production evidence"
fi
grep -q '^branch coverage inventory OK:' "$TMPDIR_TEST/bc2-inv-mutant-label.log" \
    || fail "BC2-B baseline with mutant-labeled evidence did not report OK"

bc2_inv_reset
printf 'executed\tbwamem3_align_unsorted\tbwamem3_align_unsorted\ttest/run.sh\tproduction\n' \
    >> "$BC2_INV_EVID"
bc2_inv_expect_fail evidence_production_label \
    'bwamem3_align_unsorted: evidence instances drift'

# 11c-2. label allowlist: mutant:* detail labels stay excluded, while any
#        other fifth label (wrong case, empty field, typo) is rejected as an
#        error rather than silently counted as production or excluded.
bc2_inv_reset
printf 'executed\tbwamem3_align_unsorted\tbwamem3_align_unsorted\ttest/run.sh\tmutant:guard-off\n' \
    >> "$BC2_INV_EVID"
if ! "${BC2_CHECK[@]}" > "$TMPDIR_TEST/bc2-inv-mutant-detail.log" 2>&1; then
    cat "$TMPDIR_TEST/bc2-inv-mutant-detail.log" >&2
    fail "BC2-B mutant:<detail>-labeled evidence was counted as production evidence"
fi
grep -q '^branch coverage inventory OK:' "$TMPDIR_TEST/bc2-inv-mutant-detail.log" \
    || fail "BC2-B baseline with mutant:<detail>-labeled evidence did not report OK"

bc2_inv_reset
printf 'executed\tbwamem3_align_unsorted\tbwamem3_align_unsorted\ttest/run.sh\tMUTANT\n' \
    >> "$BC2_INV_EVID"
bc2_inv_expect_fail evidence_label_case \
    "unsupported evidence label 'MUTANT'"

bc2_inv_reset
printf 'executed\tbwamem3_align_unsorted\tbwamem3_align_unsorted\ttest/run.sh\t\n' \
    >> "$BC2_INV_EVID"
bc2_inv_expect_fail evidence_label_empty \
    "unsupported evidence label ''"

bc2_inv_reset
printf 'executed\tbwamem3_align_unsorted\tbwamem3_align_unsorted\ttest/run.sh\tprod\n' \
    >> "$BC2_INV_EVID"
bc2_inv_expect_fail evidence_label_typo \
    "unsupported evidence label 'prod'"

# 12. plan-only checker rejects a plan with a flipped default-eligible rule.
if ! python3 test/check_branch_coverage.py --root "$BC2_ROOT" \
        --workflow main.oxoflow --plan "$TMPDIR_TEST/default-live.txt" --plan-only \
        > "$TMPDIR_TEST/bc2-plan-default.log" 2>&1; then
    cat "$TMPDIR_TEST/bc2-plan-default.log" >&2
    fail "BC2-B plan-only check failed for the default plan"
fi
grep -q '^plan matches static truth table:' "$TMPDIR_TEST/bc2-plan-default.log" \
    || fail "BC2-B default plan-only check did not report a match"
python3 - "$TMPDIR_TEST/default-live.txt" "$TMPDIR_TEST/bc2-plan-neg.txt" <<'PY'
import re
import sys

src, dst = sys.argv[1:]
text = open(src, encoding="utf-8").read()
new, count = re.subn(
    r"(?m)^(\s*\d+\.\s+endedness_guard_cohort_S1\s+)\[[^\]]*\]",
    r"\1[skip: when condition false]",
    text,
)
if count != 1:
    raise SystemExit(f"negative plan target count={count}")
open(dst, "w", encoding="utf-8").write(new)
PY
if python3 test/check_branch_coverage.py --root "$BC2_ROOT" \
        --workflow main.oxoflow --plan "$TMPDIR_TEST/bc2-plan-neg.txt" --plan-only \
        > "$TMPDIR_TEST/bc2-plan-neg.log" 2>&1; then
    fail "BC2-B plan-only accepted a flipped endedness_guard plan"
fi
grep -qF 'endedness_guard: plan eligible samples' "$TMPDIR_TEST/bc2-plan-neg.log" \
    || { cat "$TMPDIR_TEST/bc2-plan-neg.log" >&2; fail "BC2-B negative plan mismatch lacks endedness_guard detail"; }

# ---------------------------------------------------------------------------
echo "==> BC2-C truth table vs engine dry-run plans for PE/SE gated branches"

bc2_plan_check() {
    local name=$1
    shift
    local wf=".phase3-bc2-plan-$name.oxoflow"
    local plan="$TMPDIR_TEST/bc2-plan-$name.txt"
    local log="$TMPDIR_TEST/bc2-plan-$name.check"
    if [ "$name" = default ]; then
        cp main.oxoflow "$wf"
    else
        bc2_variant "$wf" "$@"
    fi
    if ! "$OXO" dry-run "$wf" > "$plan" 2>&1; then
        cat "$plan" >&2
        fail "BC2-C dry-run failed for truth-table variant $name"
    fi
    if ! python3 test/check_branch_coverage.py --root "$BC2_ROOT" --workflow "$wf" \
            --plan "$plan" --plan-only > "$log" 2>&1; then
        cat "$log" >&2
        fail "BC2-C engine plan contradicts the static truth table for variant $name"
    fi
    grep -q '^plan matches static truth table:' "$log" \
        || { cat "$log" >&2; fail "BC2-C variant $name did not report a truth-table match"; }
}

bc2_se_plan_check() {
    local name=$1
    shift
    local wf=".phase3-bc2-plan-se-$name.oxoflow"
    local plan="$TMPDIR_TEST/bc2-plan-se-$name.txt"
    local log="$TMPDIR_TEST/bc2-plan-se-$name.check"
    bc2_se_variant "$wf" "$@"
    if ! "$OXO" dry-run "$wf" > "$plan" 2>&1; then
        cat "$plan" >&2
        fail "BC2-C SE dry-run failed for truth-table variant $name"
    fi
    if ! python3 test/check_branch_coverage.py --root "$BC2_ROOT" --workflow "$wf" \
            --plan "$plan" --plan-only > "$log" 2>&1; then
        cat "$log" >&2
        fail "BC2-C engine plan contradicts the static truth table for SE variant $name"
    fi
    grep -q '^plan matches static truth table:' "$log" \
        || { cat "$log" >&2; fail "BC2-C SE variant $name did not report a truth-table match"; }
}

bc2_plan_check default
bc2_plan_check skipboth skip_fastqc=true skip_trimming=true
bc2_plan_check bwameth aligner=bwameth
bc2_plan_check bwameth_umi aligner=bwameth with_umi=true umi_read_structure='8M+T 8M+T'
bc2_plan_check bwameth_allctx_umi aligner=bwameth all_contexts=true with_umi=true \
    umi_read_structure='8M+T 8M+T'
bc2_plan_check bwamem_umi aligner=bwamem with_umi=true umi_read_structure='8M+T 8M+T'
bc2_plan_check bwamem3 aligner=bwamem3
bc2_plan_check bwamem3_picard aligner=bwamem3 dedup_tool=picard
bc2_plan_check bwamem3_prebuilt aligner=bwamem3 bwamem3_index=prebuilt-index
bc2_plan_check bismark_hisat aligner=bismark_hisat
bc2_plan_check bis5_comprehensive aligner=bismark taps=true comprehensive=true
bc2_plan_check bis5_nomeseq aligner=bismark taps=true nomeseq=true
bc2_plan_check bis5_cytosine aligner=bismark taps=true cytosine_report=true
bc2_plan_check rrbs aligner=bwameth rrbs=true
bc2_plan_check taps_bwameth_r2 aligner=bwameth taps=true taps_caller=rastair2 \
    accept_rastair2_license=true
bc2_plan_check taps_bwamem3_r2 aligner=bwamem3 taps=true taps_caller=rastair2 \
    accept_rastair2_license=true
bc2_plan_check methylsieve aligner=bwamem3 taps=true taps_caller=rastair2 \
    accept_rastair2_license=true run_methylsieve=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed control_contigs=chr1
bc2_plan_check qc run_riker=true run_methurator=true run_qualimap=true run_preseq=true
bc2_plan_check controls control_contigs=chr1,chrM \
    control_fasta=test/fixtures/refs/controls.fa run_methylation_summary=true
bc2_plan_check targeted run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true \
    run_methylation_summary=true
bc2_plan_check panels run_targeted_sequencing=true \
    target_panels_manifest=test/fixtures/refs/panels.tsv collecthsmetrics=true \
    run_methylation_summary=true
bc2_plan_check unmapped unmapped=true
bc2_se_plan_check default
bc2_se_plan_check taps taps=true
bc2_se_plan_check bwameth_umi aligner=bwameth with_umi=true umi_read_structure='8M+T'
bc2_se_plan_check bismark_umi with_umi=true umi_read_structure='8M+T'
bc2_se_plan_check skipdedup skip_deduplication=true
bc2_se_plan_check rrbs rrbs=true
bc2_se_plan_check qc run_riker=true run_qualimap=true run_preseq=true run_methurator=true

# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# BC2-D executed shell tests for previously unexecuted gated rules.
#
# Each test renders the real rule shell through the engine (so config,
# metadata and input/output substitutions are exercised), runs it in a
# private sandbox with deterministic stubs and fixtures, asserts outputs and
# numeric/argument content, injects failures, and mutates the guard where a
# mutation changes the observed behavior. The evidence marker appended by
# test/run.sh records each shell that actually reached its end.
echo "==> BC2-D executed gated rule shells (stubs/fixtures, failure injection, mutations)"

# --- bismark_5base_se_error: SE + 5-Base/TAPS fails fast with a clear error
for base_opt in taps=true illumina_5base=true; do
    tag=${base_opt%%=*}
    wf=".phase3-bc2-5base-se-$tag.oxoflow"
    bc2_se_variant "$wf" "$base_opt"
    shell="$TMPDIR_TEST/bc2-5base-se-$tag.sh"
    expanded_instance bismark_5base_se_error bismark_5base_se_error_cohort_S3 "$wf" "$shell"
    SB="$TMPDIR_TEST/bc2-5base-se-$tag-sb"
    mkdir -p "$SB/tmp"
    if bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-5base-se-$tag.log"; then
        fail "bismark_5base_se_error accepted SE with $base_opt"
    fi
    grep '^error: ' "$TMPDIR_TEST/bc2-5base-se-$tag.log" \
        | grep -qF -- "sample S3 is single-end: Bismark's 5-Base/TAPS mode" \
        || { cat "$TMPDIR_TEST/bc2-5base-se-$tag.log" >&2; fail "bismark_5base_se_error $base_opt error lacks detail"; }
done

# --- control_contigs_check: matching contigs pass, missing contig fails, scratch cleaned
bc2_variant .phase3-bc2-contig.oxoflow aligner=bwameth control_contigs=chr1,chrM
bc2_variant .phase3-bc2-contig-miss.oxoflow aligner=bwameth control_contigs=chr1,chrX
expanded_instance control_contigs_check control_contigs_check \
    .phase3-bc2-contig.oxoflow "$TMPDIR_TEST/bc2-contig.sh"
expanded_instance control_contigs_check control_contigs_check \
    .phase3-bc2-contig-miss.oxoflow "$TMPDIR_TEST/bc2-contig-miss.sh"
SB="$TMPDIR_TEST/bc2-contig-sb"
mkdir -p "$SB/tmp" "$SB/refs/FastaRef"
printf 'chr1\t1000\t0\t60\t61\nchrM\t160\t0\t60\t61\n' > "$SB/refs/FastaRef/reference.fa.fai"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-contig.sh" "$TMPDIR_TEST/bc2-contig.log"; then
    cat "$TMPDIR_TEST/bc2-contig.log" >&2
    fail "control_contigs_check rejected contigs present in the FAI"
fi
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-contig-miss.sh" "$TMPDIR_TEST/bc2-contig-miss.log"; then
    fail "control_contigs_check accepted a missing control contig"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-contig-miss.log" \
    | grep -qF -- '--control_contigs: chrX not in the reference FASTA' \
    || { cat "$TMPDIR_TEST/bc2-contig-miss.log" >&2; fail "control_contigs_check missing error lacks detail"; }
[ -z "$(find "$SB/tmp" -name 'control_contigs_check.*' -print -quit)" ] \
    || fail "control_contigs_check leaked its scratch file"
# Mutation: disabling the contig lookup makes the missing-contig case pass,
# proving the negative test detects removal of the guard.
python3 - main.oxoflow .phase3-bc2-contig-mut.oxoflow <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read()
old = 'if ! cut -f 1 "$fai" | grep -qxF -- "$contig"; then'
if text.count(old) != 1:
    raise SystemExit("control_contigs_check mutation target not found exactly once")
open(sys.argv[2], "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
expanded_instance control_contigs_check control_contigs_check \
    .phase3-bc2-contig-mut.oxoflow "$TMPDIR_TEST/bc2-contig-mut.sh"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-contig-mut.sh" "$TMPDIR_TEST/bc2-contig-mut.log" \
        OXO_EVIDENCE_LABEL=mutant; then
    cat "$TMPDIR_TEST/bc2-contig-mut.log" >&2
    fail "control_contigs_check mutation self-test did not change behavior"
fi

# --- umi_check: inline structure, read-name structure, count/no-M/name errors, mutation
bc2_variant .phase3-bc2-umi-inline.oxoflow with_umi=true umi_read_structure='8M+T 8M+T'
bc2_variant .phase3-bc2-umi-nom.oxoflow with_umi=true umi_read_structure='8T 8T'
bc2_variant .phase3-bc2-umi-count.oxoflow with_umi=true umi_read_structure='8M+T 8M+T 4M+T'
bc2_variant .phase3-bc2-umi-names.oxoflow with_umi=true
expanded_instance umi_check umi_check_cohort_S1 .phase3-bc2-umi-inline.oxoflow \
    "$TMPDIR_TEST/bc2-umi-inline.sh"
expanded_instance umi_check umi_check_cohort_S1 .phase3-bc2-umi-nom.oxoflow \
    "$TMPDIR_TEST/bc2-umi-nom.sh"
expanded_instance umi_check umi_check_cohort_S1 .phase3-bc2-umi-count.oxoflow \
    "$TMPDIR_TEST/bc2-umi-count.sh"
expanded_instance umi_check umi_check_cohort_S1 .phase3-bc2-umi-names.oxoflow \
    "$TMPDIR_TEST/bc2-umi-names.sh"
SB="$TMPDIR_TEST/bc2-umi-sb"
mkdir -p "$SB/tmp" "$SB/test/fixtures/raw"
printf '@r1\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
printf '@r2\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-umi-inline.sh" "$TMPDIR_TEST/bc2-umi-inline.log"; then
    cat "$TMPDIR_TEST/bc2-umi-inline.log" >&2
    fail "umi_check rejected a valid inline 2-read structure"
fi
[ -f "$SB/results/umi/S1.checked" ] \
    && grep -qx 'checked' "$SB/results/umi/S1.checked" \
    || fail "umi_check did not publish the checked marker"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-umi-nom.sh" "$TMPDIR_TEST/bc2-umi-nom.log"; then
    fail "umi_check accepted a read structure with no M segment"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-umi-nom.log" | grep -qF -- 'gives sample S1 no UMI' \
    || { cat "$TMPDIR_TEST/bc2-umi-nom.log" >&2; fail "umi_check no-M error lacks detail"; }
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-umi-count.sh" "$TMPDIR_TEST/bc2-umi-count.log"; then
    fail "umi_check accepted 3 read structures for 2 FASTQs"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-umi-count.log" \
    | grep -qF -- 'has 3 read structure(s), but sample S1 has 2 FASTQ file(s)' \
    || { cat "$TMPDIR_TEST/bc2-umi-count.log" >&2; fail "umi_check count error lacks detail"; }
# Name-based mode rejects names without the last colon-separated UMI field ...
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-umi-names.sh" "$TMPDIR_TEST/bc2-umi-names.log"; then
    fail "umi_check accepted read names with no UMI field"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-umi-names.log" \
    | grep -qF -- 'reads the UMI from the last colon-separated field' \
    || { cat "$TMPDIR_TEST/bc2-umi-names.log" >&2; fail "umi_check name error lacks detail"; }
# ... and accepts names whose last field is the UMI.
printf '@read:1:2:3:4:5:6:ACGT\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
printf '@read:1:2:3:4:5:6:TGCA\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-umi-names.sh" "$TMPDIR_TEST/bc2-umi-names.log"; then
    cat "$TMPDIR_TEST/bc2-umi-names.log" >&2
    fail "umi_check rejected valid read-name UMIs"
fi
# Mutation: removing the structure-count guard lets the 3-structure case pass.
cp .phase3-bc2-umi-count.oxoflow .phase3-bc2-umi-mut.oxoflow
python3 - .phase3-bc2-umi-mut.oxoflow <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'if [ "$n_structures" -ne 2 ] && [ "$n_structures" -ne "$n_fastqs" ]; then'
if text.count(old) != 1:
    raise SystemExit("umi_check mutation target not found exactly once")
open(path, "w", encoding="utf-8").write(text.replace(old, "if false; then", 1))
PY
expanded_instance umi_check umi_check_cohort_S1 .phase3-bc2-umi-mut.oxoflow \
    "$TMPDIR_TEST/bc2-umi-mut.sh"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-umi-mut.sh" "$TMPDIR_TEST/bc2-umi-mut.log" \
        OXO_EVIDENCE_LABEL=mutant; then
    cat "$TMPDIR_TEST/bc2-umi-mut.log" >&2
    fail "umi_check mutation self-test did not change behavior"
fi

# --- bwamem3_untar: directory, single-root/flat/multi-root tar.gz, 7-file
# --- prefix, failures
bc2_variant .phase3-bc2-b3u-dir.oxoflow aligner=bwamem3 bwamem3_index="prebuilt-dir"
bc2_variant .phase3-bc2-b3u-tar.oxoflow aligner=bwamem3 bwamem3_index="prebuilt-idx.tar.gz"
bc2_variant .phase3-bc2-b3u-flat.oxoflow aligner=bwamem3 bwamem3_index="prebuilt-flat.tar.gz"
bc2_variant .phase3-bc2-b3u-multi.oxoflow aligner=bwamem3 bwamem3_index="prebuilt-multi.tar.gz"
bc2_variant .phase3-bc2-b3u-prefix.oxoflow aligner=bwamem3 bwamem3_index="prebuilt-prefix"
bc2_variant .phase3-bc2-b3u-badprefix.oxoflow aligner=bwamem3 bwamem3_index="bad-prefix"
bc2_variant .phase3-bc2-b3u-badext.oxoflow aligner=bwamem3 bwamem3_index="prebuilt.zip"
bc2_variant .phase3-bc2-b3u-empty.oxoflow aligner=bwamem3 bwamem3_index="empty-dir"
for tag in dir tar flat multi prefix badprefix badext empty; do
    expanded_instance bwamem3_untar bwamem3_untar \
        ".phase3-bc2-b3u-$tag.oxoflow" "$TMPDIR_TEST/bc2-b3u-$tag.sh"
done
SB="$TMPDIR_TEST/bc2-b3u-sb"
mkdir -p "$SB/tmp" "$SB/prebuilt-dir" "$SB/empty-dir" "$SB/archive-src/idx" \
    "$SB/archive-flat" "$SB/archive-multi/a" "$SB/archive-multi/b"
printf 'idx\n' > "$SB/prebuilt-dir/ref.meth.amb"
printf 'idx\n' > "$SB/archive-src/idx/ref.meth.amb"
tar -czf "$SB/prebuilt-idx.tar.gz" -C "$SB/archive-src" idx
# No top-level directory: the strip branch must not run (it would extract
# nothing and leave the index missing).
printf 'idx\n' > "$SB/archive-flat/flat.meth.amb"
tar -czf "$SB/prebuilt-flat.tar.gz" -C "$SB/archive-flat" flat.meth.amb
# Two top-level directories: the strip branch must not run either.
printf 'idx\n' > "$SB/archive-multi/a/ref.meth.amb"
printf 'extra\n' > "$SB/archive-multi/b/extra.txt"
tar -czf "$SB/prebuilt-multi.tar.gz" -C "$SB/archive-multi" a b
for ext in amb ann pac meth.amb meth.ann meth.bwt.2bit.64 meth.pac; do
    printf 'x\n' > "$SB/prebuilt-prefix.$ext"
done
for ext in amb ann pac meth.amb meth.ann meth.bwt.2bit.64; do printf 'x\n' > "$SB/bad-prefix.$ext"; done
printf 'zip\n' > "$SB/prebuilt.zip"
mkdir -p "$SB/refs/Bwamem3Index"
printf 'stale\n' > "$SB/refs/Bwamem3Index/stale.txt"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-dir.sh" "$TMPDIR_TEST/bc2-b3u-dir.log"; then
    cat "$TMPDIR_TEST/bc2-b3u-dir.log" >&2
    fail "bwamem3_untar directory source failed"
fi
[ -f "$SB/refs/Bwamem3Index/ref.meth.amb" ] && [ ! -e "$SB/refs/Bwamem3Index/stale.txt" ] \
    || fail "bwamem3_untar directory source did not replace refs/Bwamem3Index cleanly"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-tar.sh" "$TMPDIR_TEST/bc2-b3u-tar.log"; then
    cat "$TMPDIR_TEST/bc2-b3u-tar.log" >&2
    fail "bwamem3_untar tar.gz source failed"
fi
[ -f "$SB/refs/Bwamem3Index/ref.meth.amb" ] \
    || fail "bwamem3_untar did not strip the single top-level tar directory"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-flat.sh" "$TMPDIR_TEST/bc2-b3u-flat.log"; then
    cat "$TMPDIR_TEST/bc2-b3u-flat.log" >&2
    fail "bwamem3_untar flat tar.gz source failed"
fi
[ -f "$SB/refs/Bwamem3Index/flat.meth.amb" ] \
    || fail "bwamem3_untar flat archive (no top-level directory) did not extract without --strip-components"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-multi.sh" "$TMPDIR_TEST/bc2-b3u-multi.log"; then
    cat "$TMPDIR_TEST/bc2-b3u-multi.log" >&2
    fail "bwamem3_untar multi-root tar.gz source failed"
fi
[ -f "$SB/refs/Bwamem3Index/a/ref.meth.amb" ] \
    && [ -f "$SB/refs/Bwamem3Index/b/extra.txt" ] \
    && [ ! -e "$SB/refs/Bwamem3Index/ref.meth.amb" ] \
    || fail "bwamem3_untar multi-root archive did not extract both top-level dirs without --strip-components"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-prefix.sh" "$TMPDIR_TEST/bc2-b3u-prefix.log"; then
    cat "$TMPDIR_TEST/bc2-b3u-prefix.log" >&2
    fail "bwamem3_untar 7-file prefix failed"
fi
[ -f "$SB/refs/Bwamem3Index/prebuilt-prefix.meth.amb" ] \
    && [ "$(ls "$SB/refs/Bwamem3Index" | wc -l | tr -d ' ')" = "7" ] \
    || fail "bwamem3_untar prefix did not copy exactly the seven index files"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-badprefix.sh" "$TMPDIR_TEST/bc2-b3u-badprefix.log"; then
    fail "bwamem3_untar accepted an incomplete 6-file prefix"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-b3u-badprefix.log" | grep -qF -- 'found 6 of 7 index files' \
    || { cat "$TMPDIR_TEST/bc2-b3u-badprefix.log" >&2; fail "bwamem3_untar incomplete-prefix error lacks detail"; }
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-badext.sh" "$TMPDIR_TEST/bc2-b3u-badext.log"; then
    fail "bwamem3_untar accepted a non-.tar.gz archive"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-b3u-badext.log" | grep -qF -- "is an archive format the pipeline can't unpack" \
    || { cat "$TMPDIR_TEST/bc2-b3u-badext.log" >&2; fail "bwamem3_untar bad-format error lacks detail"; }
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b3u-empty.sh" "$TMPDIR_TEST/bc2-b3u-empty.log"; then
    fail "bwamem3_untar accepted a directory with no *.meth.amb"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-b3u-empty.log" \
    | grep -qF -- 'did not yield a bwa-mem3 --meth index (*.meth.amb)' \
    || { cat "$TMPDIR_TEST/bc2-b3u-empty.log" >&2; fail "bwamem3_untar missing-meth.amb error lacks detail"; }

# --- fastqc_se: SE input selection, --memory clamp, with_umi source, failure
bc2_se_variant .phase3-bc2-fqcse.oxoflow skip_trimming=true
bc2_se_variant .phase3-bc2-fqcse-umi.oxoflow skip_trimming=true with_umi=true \
    umi_read_structure='8M+T'
expanded_instance fastqc_se fastqc_se_cohort_S3 .phase3-bc2-fqcse.oxoflow \
    "$TMPDIR_TEST/bc2-fqcse.sh"
expanded_instance fastqc_se fastqc_se_cohort_S3 .phase3-bc2-fqcse-umi.oxoflow \
    "$TMPDIR_TEST/bc2-fqcse-umi.sh"
SB="$TMPDIR_TEST/bc2-fqcse-sb"
mkdir -p "$SB/tmp" "$SB/results/fastqc/zips" "$SB/results/fgumi" "$SB/test/fixtures/raw" "$SB/stubs"
printf '@r\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S3_R1.fastq.gz"
printf 'fgumi\n' | gzip -c > "$SB/results/fgumi/S3.umi_extract.fastq.gz"
make_stub "$SB/stubs/fastqc" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected fastqc failure" >&2; exit 1; fi
printf '<html>SE</html>\n' > S3_fastqc.html
printf 'PK\003\004zip\n' > S3_fastqc.zip
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fqcse.sh" "$TMPDIR_TEST/bc2-fqcse.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-fqcse.log" >&2
    fail "fastqc_se shell failed"
fi
[ "$(readlink "$SB/S3.fastq.gz")" = "test/fixtures/raw/S3_R1.fastq.gz" ] \
    || fail "fastqc_se did not stage raw R1 as S3.fastq.gz"
[ -f "$SB/results/fastqc/S3_fastqc.html" ] && [ -f "$SB/results/fastqc/zips/S3_fastqc.zip" ] \
    || fail "fastqc_se did not publish HTML/ZIP"
python3 - "$SB/calls.log" <<'PY' || fail "fastqc_se arguments are not as expected"
import sys
lines = open(sys.argv[1]).read().splitlines()
assert "ARG=--quiet" in lines
assert "ARG=--threads" in lines
i = lines.index("ARG=--memory")
mem = int(lines[i + 1].replace("ARG=", ""))
assert 100 <= mem <= 10000, mem
PY
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fqcse-umi.sh" "$TMPDIR_TEST/bc2-fqcse-umi.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-fqcse-umi.log" >&2
    fail "fastqc_se with_umi shell failed"
fi
[ "$(readlink "$SB/S3.fastq.gz")" = "results/fgumi/S3.umi_extract.fastq.gz" ] \
    || fail "fastqc_se with_umi did not stage the fgumi FASTQ"
rm -f "$SB/results/fgumi/S3.umi_extract.fastq.gz"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fqcse-umi.sh" "$TMPDIR_TEST/bc2-fqcse-umi.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    fail "fastqc_se with_umi accepted a missing fgumi FASTQ"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-fqcse-umi.log" \
    | grep -qF -- 'with_umi needs the fgumi-fastq read for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-fqcse-umi.log" >&2; fail "fastqc_se missing UMI FASTQ error lacks detail"; }
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fqcse.sh" "$TMPDIR_TEST/bc2-fqcse-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "fastqc_se masked a fastqc failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-fqcse-fail.log" \
    | grep -qF -- 'fastqc (single-end) failed for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-fqcse-fail.log" >&2; fail "fastqc_se failure error lacks detail"; }

# --- trimgalore_se: full args, RRBS/PBAT preset branch, UMI source, failure
bc2_se_variant .phase3-bc2-tgse.oxoflow
bc2_se_variant .phase3-bc2-tgse-preset.oxoflow rrbs=true pbat=true length_trim=20
bc2_se_variant .phase3-bc2-tgse-umi.oxoflow with_umi=true umi_read_structure='8M+T'
expanded_instance trimgalore_se trimgalore_se_cohort_S3 .phase3-bc2-tgse.oxoflow \
    "$TMPDIR_TEST/bc2-tgse.sh"
expanded_instance trimgalore_se trimgalore_se_cohort_S3 .phase3-bc2-tgse-preset.oxoflow \
    "$TMPDIR_TEST/bc2-tgse-preset.sh"
expanded_instance trimgalore_se trimgalore_se_cohort_S3 .phase3-bc2-tgse-umi.oxoflow \
    "$TMPDIR_TEST/bc2-tgse-umi.sh"
SB="$TMPDIR_TEST/bc2-tgse-sb"
mkdir -p "$SB/tmp" "$SB/results/fastqc/zips" "$SB/results/trimgalore/logs" \
    "$SB/results/trimgalore/fastqc/zips" "$SB/results/fgumi" "$SB/test/fixtures/raw" "$SB/stubs"
printf '@r\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S3_R1.fastq.gz"
printf 'fgumi\n' | gzip -c > "$SB/results/fgumi/S3.umi_extract.fastq.gz"
make_stub "$SB/stubs/trim_galore" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected trim_galore failure" >&2; exit 1; fi
printf 'trimmed\n' | gzip -c > S3_trimmed.fq.gz
printf 'report\n' > S3.fastq.gz_trimming_report.txt
printf '{}\n' > S3.fastq.gz_trimming_report.json
printf '<html>raw</html>\n' > S3_raw_fastqc.html
printf 'zip\n' > S3_raw_fastqc.zip
printf '<html>trim</html>\n' > S3_trimmed_fastqc.html
printf 'zip\n' > S3_trimmed_fastqc.zip
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-tgse.sh" "$TMPDIR_TEST/bc2-tgse.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-tgse.log" >&2
    fail "trimgalore_se shell failed"
fi
[ "$(readlink "$SB/S3.fastq.gz")" = "test/fixtures/raw/S3_R1.fastq.gz" ] \
    || fail "trimgalore_se did not stage raw R1"
for f in results/trimgalore/S3_trimmed.fq.gz \
         results/trimgalore/logs/S3.fastq.gz_trimming_report.txt \
         results/trimgalore/logs/S3.fastq.gz_trimming_report.json \
         results/fastqc/S3_raw_fastqc.html results/fastqc/zips/S3_raw_fastqc.zip \
         results/trimgalore/fastqc/S3_trimmed_fastqc.html \
         results/trimgalore/fastqc/zips/S3_trimmed_fastqc.zip; do
    [ -f "$SB/$f" ] || fail "trimgalore_se did not publish $f"
done
grep -q '^ARG=--fastqc_raw$' "$SB/calls.log" && grep -q '^ARG=--fastqc$' "$SB/calls.log" \
    || fail "trimgalore_se default path did not request raw + trimmed FastQC"
grep -q '^ARG=--cores$' "$SB/calls.log" || fail "trimgalore_se did not pass --cores"
: > "$SB/calls.log"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-tgse-preset.sh" "$TMPDIR_TEST/bc2-tgse-preset.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-tgse-preset.log" >&2
    fail "trimgalore_se RRBS/PBAT preset shell failed"
fi
for arg in --rrbs --clip_r1 --three_prime_clip_r1 --length; do
    grep -qxF -- "ARG=$arg" "$SB/calls.log" \
        || fail "trimgalore_se RRBS/PBAT preset missing $arg"
done
python3 - "$SB/calls.log" <<'PY' || fail "trimgalore_se preset values are wrong"
import sys
lines = open(sys.argv[1]).read().splitlines()
def val(flag):
    i = lines.index("ARG=" + flag)
    return lines[i + 1].replace("ARG=", "")
assert val("--clip_r1") == "8", lines
assert val("--three_prime_clip_r1") == "8", lines
assert val("--length") == "20", lines
PY
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-tgse-umi.sh" "$TMPDIR_TEST/bc2-tgse-umi.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-tgse-umi.log" >&2
    fail "trimgalore_se with_umi shell failed"
fi
[ "$(readlink "$SB/S3.fastq.gz")" = "results/fgumi/S3.umi_extract.fastq.gz" ] \
    || fail "trimgalore_se with_umi did not stage the fgumi FASTQ"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-tgse.sh" "$TMPDIR_TEST/bc2-tgse-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "trimgalore_se masked a trim_galore failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-tgse-fail.log" \
    | grep -qF -- 'trim_galore (single-end) failed for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-tgse-fail.log" >&2; fail "trimgalore_se failure error lacks detail"; }

# --- bismark_deduplicate_se: SE -s/--parallel, identity UMI barcode args, failure
bc2_se_variant .phase3-bc2-bdse.oxoflow
bc2_se_variant .phase3-bc2-bdse-identity.oxoflow with_umi=true \
    umi_dedup_strategy=identity
expanded_instance bismark_deduplicate_se bismark_deduplicate_se_cohort_S3 \
    .phase3-bc2-bdse.oxoflow "$TMPDIR_TEST/bc2-bdse.sh"
expanded_instance bismark_deduplicate_se bismark_deduplicate_se_cohort_S3 \
    .phase3-bc2-bdse-identity.oxoflow "$TMPDIR_TEST/bc2-bdse-identity.sh"
SB="$TMPDIR_TEST/bc2-bdse-sb"
mkdir -p "$SB/tmp" "$SB/results/bismark/alignments" "$SB/results/bismark/deduplicated/logs" "$SB/stubs"
: > "$SB/results/bismark/alignments/S3_trimmed_bismark_bt2.bam"
make_stub "$SB/stubs/deduplicate_bismark" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected deduplicate failure" >&2; exit 1; fi
printf 'dedup-bam-%s\n' "${STUB_TAG:-default}" > S3_trimmed_bismark_bt2.deduplicated.bam
printf 'dedup-report-%s\n' "${STUB_TAG:-default}" > S3_trimmed_bismark_bt2.deduplication_report.txt
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-bdse.sh" "$TMPDIR_TEST/bc2-bdse.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=first; then
    cat "$TMPDIR_TEST/bc2-bdse.log" >&2
    fail "bismark_deduplicate_se shell failed"
fi
grep -qE '^ARG=--parallel$' "$SB/calls.log" || fail "bismark_deduplicate_se did not pass --parallel"
grep -qx 'ARG=-s' "$SB/calls.log" || fail "bismark_deduplicate_se did not pass -s"
[ "$(cat "$SB/results/bismark/deduplicated/S3_trimmed_bismark_bt2.deduplicated.bam")" = "dedup-bam-first" ] \
    && [ "$(cat "$SB/results/bismark/deduplicated/logs/S3_trimmed_bismark_bt2.deduplication_report.txt")" = "dedup-report-first" ] \
    || fail "bismark_deduplicate_se did not publish BAM/report"
: > "$SB/calls.log"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-bdse-identity.sh" "$TMPDIR_TEST/bc2-bdse-identity.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=ident; then
    cat "$TMPDIR_TEST/bc2-bdse-identity.log" >&2
    fail "bismark_deduplicate_se identity UMI shell failed"
fi
grep -qx 'ARG=--barcode' "$SB/calls.log" || fail "bismark_deduplicate_se UMI did not pass --barcode"
python3 - "$SB/calls.log" <<'PY' || fail "bismark_deduplicate_se identity mismatch count is wrong"
import sys
lines = open(sys.argv[1]).read().splitlines()
i = lines.index("ARG=--umi_mismatches")
assert lines[i + 1] == "ARG=0", lines[i:i + 2]
PY
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-bdse.sh" "$TMPDIR_TEST/bc2-bdse-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "bismark_deduplicate_se masked a deduplicate_bismark failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-bdse-fail.log" \
    | grep -qF -- 'deduplicate_bismark (single-end) failed for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-bdse-fail.log" >&2; fail "bismark_deduplicate_se failure error lacks detail"; }

# --- bismark_report_se: missing candidate omitted, no candidates fails, failure
bc2_se_variant .phase3-bc2-brse.oxoflow
expanded_instance bismark_report_se bismark_report_se_cohort_S3 \
    .phase3-bc2-brse.oxoflow "$TMPDIR_TEST/bc2-brse.sh"
SB="$TMPDIR_TEST/bc2-brse-sb"
mkdir -p "$SB/tmp" "$SB/results/bismark/alignments/logs" \
    "$SB/results/bismark/methylation_calls/splitting_report" \
    "$SB/results/bismark/methylation_calls/mbias" "$SB/results/bismark/reports" "$SB/stubs"
printf 'align\n' > "$SB/results/bismark/alignments/logs/S3_trimmed_bismark_bt2_SE_report.txt"
printf 'split\n' > "$SB/results/bismark/methylation_calls/splitting_report/S3_trimmed_bismark_bt2.deduplicated_splitting_report.txt"
printf 'mbias\n' > "$SB/results/bismark/methylation_calls/mbias/S3_trimmed_bismark_bt2.deduplicated.M-bias.txt"
make_stub "$SB/stubs/bismark2report" <<'STUB'
#!/usr/bin/env bash
count=0
for link in *.txt; do
    [ -L "$link" ] || continue
    [ -e "$link" ] || { echo "error: dangling link $link" >&2; exit 1; }
    printf 'LINK=%s\n' "$link" >> "$STUB_LOG"
    count=$((count + 1))
done
printf 'COUNT=%s\n' "$count" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected bismark2report failure" >&2; exit 1; fi
printf '<html>SE report</html>\n' > S3_trimmed_bismark_bt2_SE_report.html
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-brse.sh" "$TMPDIR_TEST/bc2-brse.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-brse.log" >&2
    fail "bismark_report_se shell failed"
fi
grep -qx 'COUNT=3' "$SB/calls.log" \
    || fail "bismark_report_se did not stage exactly the three available reports"
[ -f "$SB/results/bismark/reports/S3_trimmed_bismark_bt2_SE_report.html" ] \
    || fail "bismark_report_se did not publish the HTML report"
: > "$SB/calls.log"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-brse.sh" "$TMPDIR_TEST/bc2-brse-nofail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "bismark_report_se masked a bismark2report failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-brse-nofail.log" \
    | grep -qF -- 'bismark2report failed for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-brse-nofail.log" >&2; fail "bismark_report_se failure error lacks detail"; }
# Remove every candidate: the shell must fail closed.
rm -f "$SB/results/bismark/alignments/logs/S3_trimmed_bismark_bt2_SE_report.txt" \
      "$SB/results/bismark/methylation_calls/splitting_report/S3_trimmed_bismark_bt2.deduplicated_splitting_report.txt" \
      "$SB/results/bismark/methylation_calls/mbias/S3_trimmed_bismark_bt2.deduplicated.M-bias.txt"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-brse.sh" "$TMPDIR_TEST/bc2-brse-none.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    fail "bismark_report_se accepted a sample with no reports"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-brse-none.log" \
    | grep -qF -- 'no Bismark reports found for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-brse-none.log" >&2; fail "bismark_report_se missing-reports error lacks detail"; }

# --- bismark_methylationextractor_se_comprehensive: comprehensive context calls
bc2_se_variant .phase3-bc2-bmec.oxoflow comprehensive=true
expanded_instance bismark_methylationextractor_se_comprehensive \
    bismark_methylationextractor_se_comprehensive_cohort_S3 \
    .phase3-bc2-bmec.oxoflow "$TMPDIR_TEST/bc2-bmec.sh"
SB="$TMPDIR_TEST/bc2-bmec-sb"
mkdir -p "$SB/tmp" "$SB/bin" "$SB/results/bismark/deduplicated" "$SB/stubs"
cp -R bin/. "$SB/bin/"
PREFIX="S3_trimmed_bismark_bt2.deduplicated"
: > "$SB/results/bismark/deduplicated/${PREFIX}.bam"
make_stub "$SB/stubs/bismark_methylation_extractor" <<STUB
#!/usr/bin/env bash
printf 'ARG=%s\n' "\$@" >> "\$STUB_LOG"
if [ "\${STUB_FAIL:-0}" = 1 ]; then echo "error: injected extractor failure" >&2; exit 1; fi
prefix="$PREFIX"
: | gzip > "\$prefix.bedGraph.gz"
printf 'chr1\t500\t501\t50\t1\t1\n' | gzip > "\$prefix.bismark.cov.gz"
printf 'splitting report\n' > "\${prefix}_splitting_report.txt"
printf 'mbias\n' > "\$prefix.M-bias.txt"
abs="\$PWD"
for ctx in CpG CHG CHH; do
    base="\${ctx}_context_\${prefix}.txt.gz"
    if [ "\$ctx" = CHH ]; then
        printf '%s/%s was empty ->\tdeleted\n' "\$abs" "\$base"
    else
        printf 'data %s\n' "\$ctx" | gzip > "\$base"
        printf '%s/%s contains data ->\tkept\n' "\$abs" "\$base"
    fi
done
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-bmec.sh" "$TMPDIR_TEST/bc2-bmec.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-bmec.log" >&2
    fail "bismark_methylationextractor_se_comprehensive shell failed"
fi
grep -qx 'ARG=--comprehensive' "$SB/calls.log" \
    || fail "bismark_methylationextractor_se_comprehensive did not pass --comprehensive"
grep -qx 'ARG=-s' "$SB/calls.log" \
    || fail "bismark_methylationextractor_se_comprehensive did not pass -s"
CALLS="$SB/results/bismark/methylation_calls/methylation_calls"
for ctx in CpG CHG; do
    [ -f "$CALLS/${ctx}_context_${PREFIX}.txt.gz" ] \
        && gzip -cd "$CALLS/${ctx}_context_${PREFIX}.txt.gz" | grep -q "data $ctx" \
        || fail "bismark_methylationextractor_se_comprehensive lost $ctx data"
done
[ -f "$CALLS/CHH_context_${PREFIX}.txt.gz" ] \
    && gzip -t "$CALLS/CHH_context_${PREFIX}.txt.gz" \
    && [ "$(gzip -cd "$CALLS/CHH_context_${PREFIX}.txt.gz" | wc -c | tr -d ' ')" = "0" ] \
    || fail "bismark_methylationextractor_se_comprehensive CHH placeholder is not an empty gzip"
grep -q 'bismark_move_calls: 2 call file(s) with data, 1 legitimately empty' "$TMPDIR_TEST/bc2-bmec.log" \
    || fail "bismark_methylationextractor_se_comprehensive counts are wrong"
[ -f "$SB/results/bismark/methylation_calls/bedGraph/${PREFIX}.bedGraph.gz" ] \
    && [ -f "$SB/results/bismark/methylation_calls/methylation_coverage/${PREFIX}.bismark.cov.gz" ] \
    && [ -f "$SB/results/bismark/methylation_calls/splitting_report/${PREFIX}_splitting_report.txt" ] \
    && [ -f "$SB/results/bismark/methylation_calls/mbias/${PREFIX}.M-bias.txt" ] \
    || fail "bismark_methylationextractor_se_comprehensive did not publish all SE outputs"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-bmec.sh" "$TMPDIR_TEST/bc2-bmec-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "bismark_methylationextractor_se_comprehensive masked an extractor failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-bmec-fail.log" \
    | grep -qF -- 'bismark_methylation_extractor (single-end) failed for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-bmec-fail.log" >&2; fail "bismark_methylationextractor_se_comprehensive failure error lacks detail"; }

# --- samtools_sort_alignment: pipeline success, cat failure under pipefail, mutation
bc2_variant .phase3-bc2-sa.oxoflow aligner=bwameth
expanded_instance samtools_sort_alignment samtools_sort_alignment_cohort_S1 \
    .phase3-bc2-sa.oxoflow "$TMPDIR_TEST/bc2-sa.sh"
SB="$TMPDIR_TEST/bc2-sa-sb"
mkdir -p "$SB/tmp" "$SB/results/bwameth/alignments" "$SB/stubs"
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n' > "$SB/results/bwameth/alignments/S1.bam"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
sub=$1
if [ "$sub" = cat ]; then
    [ "${STUB_FAIL_CAT:-0}" = 1 ] && { echo "error: injected samtools cat failure" >&2; exit 1; }
    cat "${@: -1}"
elif [ "$sub" = sort ]; then
    [ "${STUB_FAIL_SORT:-0}" = 1 ] && { echo "error: injected samtools sort failure" >&2; exit 1; }
    cat >/dev/null
    out=""; args=("$@")
    for ((i = 0; i < ${#args[@]}; i++)); do
        [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}
    done
    printf 'sorted-bam-%s\n' "${STUB_TAG:-ok}" > "$out"
fi
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-sa.sh" "$TMPDIR_TEST/bc2-sa.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=ok; then
    cat "$TMPDIR_TEST/bc2-sa.log" >&2
    fail "samtools_sort_alignment shell failed"
fi
[ "$(cat "$SB/results/bwameth/alignments/S1.sorted.bam")" = "sorted-bam-ok" ] \
    || fail "samtools_sort_alignment did not publish the sorted BAM"
grep -qx 'ARG=cat' "$SB/calls.log" && grep -qx 'ARG=sort' "$SB/calls.log" \
    || fail "samtools_sort_alignment did not invoke cat then sort"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-sa.sh" "$TMPDIR_TEST/bc2-sa-sortfail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL_SORT=1; then
    fail "samtools_sort_alignment masked a samtools sort failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-sa-sortfail.log" \
    | grep -qF -- 'samtools cat/sort failed for sample S1' \
    || { cat "$TMPDIR_TEST/bc2-sa-sortfail.log" >&2; fail "samtools_sort_alignment error lacks detail"; }
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-sa.sh" "$TMPDIR_TEST/bc2-sa-catfail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL_CAT=1; then
    fail "samtools_sort_alignment masked a samtools cat failure (pipefail missing)"
fi
# Mutation self-test: removing `set -o pipefail` lets the cat failure pass.
cp .phase3-bc2-sa.oxoflow .phase3-bc2-sa-mut.oxoflow
python3 - .phase3-bc2-sa-mut.oxoflow <<'PY'
import sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
old = 'set -o pipefail\nSCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/samtools_sort_alignment.{sample}.XXXXXX")'
if text.count(old) != 1:
    raise SystemExit("samtools_sort_alignment mutation target not found exactly once")
new = 'SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/samtools_sort_alignment.{sample}.XXXXXX")'
open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
PY
expanded_instance samtools_sort_alignment samtools_sort_alignment_cohort_S1 \
    .phase3-bc2-sa-mut.oxoflow "$TMPDIR_TEST/bc2-sa-mut.sh"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-sa-mut.sh" "$TMPDIR_TEST/bc2-sa-mut.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL_CAT=1 OXO_EVIDENCE_LABEL=mutant; then
    cat "$TMPDIR_TEST/bc2-sa-mut.log" >&2
    fail "samtools_sort_alignment pipefail mutation self-test did not change behavior"
fi

# --- samtools index family: four alignment/deduplicated template shells
bc2_index_case() {
    local rule=$1 aligner=$2 extra=${3:-}
    local wf=".phase3-bc2-idx-$rule.oxoflow"
    if [ -n "$extra" ]; then
        bc2_variant "$wf" aligner="$aligner" "$extra"
    else
        bc2_variant "$wf" aligner="$aligner"
    fi
    local shell="$TMPDIR_TEST/bc2-idx-$rule.sh"
    local SB="$TMPDIR_TEST/bc2-idx-$rule-sb"
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$shell"
    mkdir -p "$SB/tmp" "$SB/stubs"
    local input
    case "$rule" in
        samtools_index_alignment)
            input="results/$aligner/alignments/S1.sorted.bam" ;;
        *)
            input="results/$aligner/deduplicated/S1.markdup.sorted.bam" ;;
    esac
    mkdir -p "$SB/$(dirname "$input")"
    : > "$SB/$input"
    printf 'stale-bai\n' > "$SB/$input.bai"
    make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected samtools index failure" >&2; exit 1; fi
target="${!#}"
printf 'bai-%s\n' "${STUB_TAG:-ok}" > "${target}.bai"
STUB
    if ! bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-idx-$rule.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=ok; then
        cat "$TMPDIR_TEST/bc2-idx-$rule.log" >&2
        fail "$rule shell failed"
    fi
    [ "$(cat "$SB/$input.bai")" = "bai-ok" ] \
        || fail "$rule did not replace the stale index with fresh output"
    grep -qx 'ARG=index' "$SB/calls.log" && grep -qx 'ARG=-@' "$SB/calls.log" \
        || fail "$rule did not invoke samtools index -@"
    if bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-idx-$rule-fail.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
        fail "$rule masked a samtools index failure"
    fi
    [ ! -e "$SB/$input.bai" ] || fail "$rule left an index after failed samtools index"
    grep '^error: ' "$TMPDIR_TEST/bc2-idx-$rule-fail.log" \
        | grep -qF -- 'samtools index failed for sample S1' \
        || { cat "$TMPDIR_TEST/bc2-idx-$rule-fail.log" >&2; fail "$rule failure error lacks detail"; }
}
bc2_index_case samtools_index_alignment bwameth
bc2_index_case samtools_index_deduplicated bwameth
bc2_index_case samtools_index_deduplicated_bwamem bwamem
bc2_index_case samtools_index_deduplicated_bwamem3 bwamem3 dedup_tool=picard

# --- Picard MarkDuplicates family (bwameth/bwamem/bwamem3-picard)
bc2_picard_case() {
    local rule=$1 aligner=$2 input=$3 extra=${4:-}
    local wf=".phase3-bc2-md-$rule.oxoflow"
    if [ -n "$extra" ]; then
        bc2_variant "$wf" aligner="$aligner" "$extra"
    else
        bc2_variant "$wf" aligner="$aligner"
    fi
    local shell="$TMPDIR_TEST/bc2-md-$rule.sh"
    local SB="$TMPDIR_TEST/bc2-md-$rule-sb"
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$shell"
    mkdir -p "$SB/tmp" "$SB/stubs" "$SB/refs/FastaRef" \
        "$SB/results/$aligner/deduplicated/picard_metrics" \
        "$SB/$(dirname "$input")"
    : > "$SB/refs/FastaRef/reference.fa"
    : > "$SB/$input"
    make_stub "$SB/stubs/picard" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected picard failure" >&2; exit 1; fi
out=""; metrics=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--OUTPUT" ] && out=${args[$((i + 1))]}
    [ "${args[$i]}" = "--METRICS_FILE" ] && metrics=${args[$((i + 1))]}
done
[ -n "$out" ] && [ -n "$metrics" ] || { echo "error: stub picard missing OUTPUT/METRICS" >&2; exit 1; }
printf 'markdup-bam-%s\n' "${STUB_TAG:-ok}" > "$out"
printf 'markdup-metrics-%s\n' "${STUB_TAG:-ok}" > "$metrics"
STUB
    if ! bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-md-$rule.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=ok; then
        cat "$TMPDIR_TEST/bc2-md-$rule.log" >&2
        fail "$rule shell failed"
    fi
    local bam="results/$aligner/deduplicated/S1.markdup.sorted.bam"
    local metrics="results/$aligner/deduplicated/picard_metrics/S1.markdup.sorted.metrics.txt"
    [ "$(cat "$SB/$bam")" = "markdup-bam-ok" ] \
        && [ "$(cat "$SB/$metrics")" = "markdup-metrics-ok" ] \
        || fail "$rule did not publish BAM/metrics with expected content"
    grep -qx 'ARG=MarkDuplicates' "$SB/calls.log" \
        || fail "$rule did not invoke Picard MarkDuplicates"
    grep -qE '^ARG=-Xmx[0-9]+M$' "$SB/calls.log" \
        || fail "$rule did not pass a numeric -Xmx heap limit"
    grep -qx 'ARG=--REFERENCE_SEQUENCE' "$SB/calls.log" \
        && grep -qx 'ARG=--TMP_DIR' "$SB/calls.log" \
        || fail "$rule did not pass reference/TMP_DIR"
    rm -f "$SB/$bam" "$SB/$metrics"
    if bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-md-$rule-fail.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
        fail "$rule masked a Picard MarkDuplicates failure"
    fi
    [ ! -e "$SB/$bam" ] && [ ! -e "$SB/$metrics" ] \
        || fail "$rule published outputs after a Picard failure"
    grep '^error: ' "$TMPDIR_TEST/bc2-md-$rule-fail.log" \
        | grep -qF -- 'Picard MarkDuplicates failed for sample S1' \
        || { cat "$TMPDIR_TEST/bc2-md-$rule-fail.log" >&2; fail "$rule failure error lacks detail"; }
}
bc2_picard_case picard_markduplicates bwameth \
    "results/bwameth/alignments/S1.sorted.bam"
bc2_picard_case picard_markduplicates_bwamem bwamem \
    "results/bwamem/deduplicated/S1.bam"
bc2_picard_case picard_markduplicates_bwamem3 bwamem3 \
    "results/bwamem3/alignments/S1.sorted.bam" dedup_tool=picard

# --- picard_bedtointervallist: singleton targeted interval list, failure
bc2_variant .phase3-bc2-b2i.oxoflow run_targeted_sequencing=true collecthsmetrics=true \
    target_regions_file=test/fixtures/refs/targets.bed
expanded_instance picard_bedtointervallist picard_bedtointervallist \
    .phase3-bc2-b2i.oxoflow "$TMPDIR_TEST/bc2-b2i.sh"
SB="$TMPDIR_TEST/bc2-b2i-sb"
mkdir -p "$SB/tmp" "$SB/refs/RefDict" "$SB/results/enrichment_metrics" \
    "$SB/test/fixtures/refs" "$SB/stubs"
cp test/fixtures/refs/targets.bed "$SB/test/fixtures/refs/targets.bed"
printf '@SQ\tSN:chr1\tLN:1000\n' > "$SB/refs/RefDict/reference.dict"
make_stub "$SB/stubs/picard" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected picard failure" >&2; exit 1; fi
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--OUTPUT" ] && out=${args[$((i + 1))]}
done
[ -n "$out" ] || { echo "error: stub picard missing --OUTPUT" >&2; exit 1; }
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\nchr1\t500\t800\t+\ttarget\n' > "$out"
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b2i.sh" "$TMPDIR_TEST/bc2-b2i.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-b2i.log" >&2
    fail "picard_bedtointervallist shell failed"
fi
grep -qx 'ARG=BedToIntervalList' "$SB/calls.log" \
    && grep -qx 'ARG=--SEQUENCE_DICTIONARY' "$SB/calls.log" \
    && grep -qE '^ARG=-Xmx[0-9]+M$' "$SB/calls.log" \
    || fail "picard_bedtointervallist missing expected Picard arguments"
grep -q $'^chr1\t500\t800\t+\ttarget$' \
    "$SB/results/enrichment_metrics/target_regions.intervallist" \
    || fail "picard_bedtointervallist did not publish the interval list content"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-b2i.sh" "$TMPDIR_TEST/bc2-b2i-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "picard_bedtointervallist masked a Picard failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-b2i-fail.log" \
    | grep -qF -- 'Picard BedToIntervalList failed for test/fixtures/refs/targets.bed' \
    || { cat "$TMPDIR_TEST/bc2-b2i-fail.log" >&2; fail "picard_bedtointervallist failure error lacks detail"; }

# --- qualimap_bamqc_alt (PE with --gff/overlap; SE without overlap) and bwamem3
bc2_variant .phase3-bc2-qa-pe.oxoflow aligner=bwameth run_qualimap=true \
    bamqc_regions_file=test/fixtures/refs/targets.bed
bc2_se_variant .phase3-bc2-qa-se.oxoflow aligner=bwameth run_qualimap=true
bc2_variant .phase3-bc2-qa-b3.oxoflow aligner=bwamem3 run_qualimap=true
expanded_instance qualimap_bamqc_alt qualimap_bamqc_alt_cohort_S1 \
    .phase3-bc2-qa-pe.oxoflow "$TMPDIR_TEST/bc2-qa-pe.sh"
expanded_instance qualimap_bamqc_alt qualimap_bamqc_alt_cohort_S3 \
    .phase3-bc2-qa-se.oxoflow "$TMPDIR_TEST/bc2-qa-se.sh"
expanded_instance qualimap_bamqc_bwamem3 qualimap_bamqc_bwamem3_cohort_S1 \
    .phase3-bc2-qa-b3.oxoflow "$TMPDIR_TEST/bc2-qa-b3.sh"
make_stub "$TMPDIR_TEST/stubs-qualimap-template" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected qualimap failure" >&2; exit 1; fi
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "-outdir" ] && out=${args[$((i + 1))]}
done
[ -n "$out" ] || { echo "error: stub qualimap missing -outdir" >&2; exit 1; }
mkdir -p "$out"
printf '<html>qualimap</html>\n' > "$out/qualimapReport.html"
STUB
SB="$TMPDIR_TEST/bc2-qa-pe-sb"
mkdir -p "$SB/tmp" "$SB/results/bwameth/deduplicated" \
    "$SB/results/bwameth/qualimap/bamqc/S1" "$SB/stubs"
mkdir -p "$SB/test/fixtures/refs"; cp test/fixtures/refs/targets.bed "$SB/test/fixtures/refs/targets.bed"
cp "$TMPDIR_TEST/stubs-qualimap-template" "$SB/stubs/qualimap"; chmod +x "$SB/stubs/qualimap"
: > "$SB/results/bwameth/deduplicated/S1.markdup.sorted.bam"
printf 'stale\n' > "$SB/results/bwameth/qualimap/bamqc/S1/old.html"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-qa-pe.sh" "$TMPDIR_TEST/bc2-qa-pe.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-qa-pe.log" >&2
    fail "qualimap_bamqc_alt PE shell failed"
fi
[ ! -e "$SB/results/bwameth/qualimap/bamqc/S1/old.html" ] \
    || fail "qualimap_bamqc_alt kept a stale output file"
[ -f "$SB/results/bwameth/qualimap/bamqc/S1/qualimapReport.html" ] \
    || fail "qualimap_bamqc_alt did not publish the report"
grep -qx 'ARG=--collect-overlap-pairs' "$SB/calls.log" \
    || fail "qualimap_bamqc_alt PE did not pass --collect-overlap-pairs"
grep -qx 'ARG=--gff' "$SB/calls.log" \
    || fail "qualimap_bamqc_alt did not pass --gff for bamqc_regions_file"
grep -qE '^ARG=--java-mem-size=[0-9]+M$' "$SB/calls.log" \
    || fail "qualimap_bamqc_alt did not pass a numeric java heap size"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-qa-pe.sh" "$TMPDIR_TEST/bc2-qa-pe-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "qualimap_bamqc_alt masked a qualimap failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-qa-pe-fail.log" \
    | grep -qF -- 'qualimap bamqc failed for sample S1' \
    || { cat "$TMPDIR_TEST/bc2-qa-pe-fail.log" >&2; fail "qualimap_bamqc_alt failure error lacks detail"; }
SB="$TMPDIR_TEST/bc2-qa-se-sb"
mkdir -p "$SB/tmp" "$SB/results/bwameth/deduplicated" "$SB/stubs"
cp "$TMPDIR_TEST/stubs-qualimap-template" "$SB/stubs/qualimap"; chmod +x "$SB/stubs/qualimap"
: > "$SB/results/bwameth/deduplicated/S3.markdup.sorted.bam"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-qa-se.sh" "$TMPDIR_TEST/bc2-qa-se.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-qa-se.log" >&2
    fail "qualimap_bamqc_alt SE shell failed"
fi
if grep -qx 'ARG=--collect-overlap-pairs' "$SB/calls.log"; then
    fail "qualimap_bamqc_alt SE passed paired-end-only --collect-overlap-pairs"
fi
[ -f "$SB/results/bwameth/qualimap/bamqc/S3/qualimapReport.html" ] \
    || fail "qualimap_bamqc_alt SE did not publish output"
SB="$TMPDIR_TEST/bc2-qa-b3-sb"
mkdir -p "$SB/tmp" "$SB/results/bwamem3/alignments" \
    "$SB/results/bwamem3/qualimap/bamqc" "$SB/stubs"
cp "$TMPDIR_TEST/stubs-qualimap-template" "$SB/stubs/qualimap"; chmod +x "$SB/stubs/qualimap"
: > "$SB/results/bwamem3/alignments/S1.sorted.bam"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-qa-b3.sh" "$TMPDIR_TEST/bc2-qa-b3.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-qa-b3.log" >&2
    fail "qualimap_bamqc_bwamem3 shell failed"
fi
grep -qx 'ARG=--collect-overlap-pairs' "$SB/calls.log" \
    || fail "qualimap_bamqc_bwamem3 PE did not pass --collect-overlap-pairs"
grep -qF -- "results/bwamem3/alignments/S1.sorted.bam" "$SB/calls.log" \
    || fail "qualimap_bamqc_bwamem3 did not fall back to the sorted alignment BAM"
[ -f "$SB/results/bwamem3/qualimap/bamqc/S1/qualimapReport.html" ] \
    || fail "qualimap_bamqc_bwamem3 did not publish output"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-qa-b3.sh" "$TMPDIR_TEST/bc2-qa-b3-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "qualimap_bamqc_bwamem3 masked a qualimap failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-qa-b3-fail.log" \
    | grep -qF -- 'qualimap bamqc failed for sample S1' \
    || { cat "$TMPDIR_TEST/bc2-qa-b3-fail.log" >&2; fail "qualimap_bamqc_bwamem3 failure error lacks detail"; }

# --- riker_multi_se: no-target, target BED, manifest merge, missing BAM, failure
bc2_se_variant .phase3-bc2-rk.oxoflow run_riker=true
bc2_se_variant .phase3-bc2-rk-tgt.oxoflow run_riker=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed
bc2_se_variant .phase3-bc2-rk-pan.oxoflow run_riker=true run_targeted_sequencing=true \
    target_panels_manifest=test/fixtures/refs/panels.tsv
expanded_instance riker_multi_se riker_multi_se_cohort_S3 .phase3-bc2-rk.oxoflow \
    "$TMPDIR_TEST/bc2-rk.sh"
expanded_instance riker_multi_se riker_multi_se_cohort_S3 .phase3-bc2-rk-tgt.oxoflow \
    "$TMPDIR_TEST/bc2-rk-tgt.sh"
expanded_instance riker_multi_se riker_multi_se_cohort_S3 .phase3-bc2-rk-pan.oxoflow \
    "$TMPDIR_TEST/bc2-rk-pan.sh"
make_stub "$TMPDIR_TEST/stubs-riker-template" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected riker failure" >&2; exit 1; fi
prefix=$6
for out in alignment-metrics base-distribution-by-cycle mean-quality-by-cycle \
           quality-score-distribution gcbias-detail gcbias-summary \
           wgs-metrics wgs-coverage; do
    printf 'riker-%s-%s\n' "$out" "${STUB_TAG:-ok}" > "S3.$out.txt"
done
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    if [ "${args[$i]}" = "--hybcap::baits" ]; then
        printf 'BAITS_CONTENT:\n' >> "$STUB_LOG"
        cat "${args[$((i + 1))]}" >> "$STUB_LOG"
    fi
done
if [ "${STUB_HYBCAP:-0}" = 1 ]; then
    printf 'hybcap-metrics\n' > S3.hybcap-metrics.txt
    printf 'hybcap-per-target\n' > S3.hybcap-per-target.txt
fi
STUB
SB="$TMPDIR_TEST/bc2-rk-sb"
mkdir -p "$SB/tmp" "$SB/refs/FastaRef" "$SB/results/bismark/deduplicated" \
    "$SB/results/riker" "$SB/stubs"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/results/bismark/deduplicated/S3.deduplicated.sorted.bam"
printf 'stale\n' > "$SB/results/riker/S3.hybcap-metrics.txt"
printf 'stale\n' > "$SB/results/riker/S3.hybcap-per-target.txt"
cp "$TMPDIR_TEST/stubs-riker-template" "$SB/stubs/riker"; chmod +x "$SB/stubs/riker"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-rk.sh" "$TMPDIR_TEST/bc2-rk.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=no; then
    cat "$TMPDIR_TEST/bc2-rk.log" >&2
    fail "riker_multi_se no-target shell failed"
fi
[ ! -e "$SB/results/riker/S3.hybcap-metrics.txt" ] \
    && [ ! -e "$SB/results/riker/S3.hybcap-per-target.txt" ] \
    || fail "riker_multi_se kept stale hybcap files on the non-targeted path"
for out in alignment-metrics base-distribution-by-cycle mean-quality-by-cycle \
           quality-score-distribution gcbias-detail gcbias-summary \
           wgs-metrics wgs-coverage; do
    [ "$(cat "$SB/results/riker/S3.$out.txt")" = "riker-$out-no" ] \
        || fail "riker_multi_se did not publish $out"
done
grep -qx 'ARG=--wgs::include-unpaired-reads' "$SB/calls.log" \
    || fail "riker_multi_se did not pass --wgs::include-unpaired-reads"
if grep -qx 'ARG=hybcap' "$SB/calls.log"; then
    fail "riker_multi_se passed hybcap without targets"
fi
mkdir -p "$SB/test/fixtures/refs"
cp test/fixtures/refs/targets.bed "$SB/test/fixtures/refs/targets.bed"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-rk-tgt.sh" "$TMPDIR_TEST/bc2-rk-tgt.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=tgt STUB_HYBCAP=1; then
    cat "$TMPDIR_TEST/bc2-rk-tgt.log" >&2
    fail "riker_multi_se target BED shell failed"
fi
grep -qx 'ARG=hybcap' "$SB/calls.log" \
    && grep -qx 'ARG=--hybcap::near-distance' "$SB/calls.log" \
    && grep -qx 'ARG=--hybcap::targets' "$SB/calls.log" \
    || fail "riker_multi_se target path did not pass hybcap arguments"
[ -f "$SB/results/riker/S3.hybcap-metrics.txt" ] \
    && [ -f "$SB/results/riker/S3.hybcap-per-target.txt" ] \
    || fail "riker_multi_se target path did not publish optional hybcap tables"
cp test/fixtures/refs/panels.tsv "$SB/test/fixtures/refs/panels.tsv"
cp test/fixtures/refs/panel_a.bed "$SB/test/fixtures/refs/panel_a.bed"
cp test/fixtures/refs/panel_b.bed "$SB/test/fixtures/refs/panel_b.bed"
make_stub "$SB/stubs/bedtools" <<'STUB'
#!/usr/bin/env bash
printf 'bedtools %s\n' "$*" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected bedtools failure" >&2; exit 1; fi
if [ "$1" = merge ]; then
    awk 'BEGIN{FS=OFS="\t"} NF >= 3 {print $1, $2, $3}' | LC_ALL=C sort -k1,1 -k2,2n
fi
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-rk-pan.sh" "$TMPDIR_TEST/bc2-rk-pan.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=pan; then
    cat "$TMPDIR_TEST/bc2-rk-pan.log" >&2
    fail "riker_multi_se panel manifest shell failed"
fi
grep -q '^bedtools merge -i stdin$' "$SB/calls.log" \
    || fail "riker_multi_se panel manifest did not merge panels with bedtools"
grep -q $'chr1\t400\t700$\|chr1\t800\t1100$' "$SB/calls.log" \
    || fail "riker_multi_se panel manifest did not stage the merged panel union"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-rk-tgt.sh" "$TMPDIR_TEST/bc2-rk-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "riker_multi_se masked a riker failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-rk-fail.log" | grep -qF -- 'injected riker failure' \
    || { cat "$TMPDIR_TEST/bc2-rk-fail.log" >&2; fail "riker_multi_se failure was not reported"; }
rm -f "$SB/results/bismark/deduplicated/S3.deduplicated.sorted.bam"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-rk.sh" "$TMPDIR_TEST/bc2-rk-nobam.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    fail "riker_multi_se accepted a sample with no final BAM"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-rk-nobam.log" \
    | grep -qF -- 'run_riker found no final BAM for sample S3' \
    || { cat "$TMPDIR_TEST/bc2-rk-nobam.log" >&2; fail "riker_multi_se missing-BAM error lacks detail"; }

# --- fgumi UMI family: fastq_se, samtools_dict, zipper, sort template/coordinate,
#     dedup, bwamem3 dedup/sort/nodedup, runall
make_stub "$TMPDIR_TEST/stubs-fgumi-template" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected fgumi failure" >&2; exit 1; fi
sub=$1
out=""; metrics=""; fam=""; bai=0; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    case "${args[$i]}" in
        --output) out=${args[$((i + 1))]} ;;
        --metrics) metrics=${args[$((i + 1))]} ;;
        --family-size-histogram) fam=${args[$((i + 1))]} ;;
        --write-index) bai=1 ;;
    esac
done
case "$sub" in
    fastq)
        printf '@r\nACGT\n+\nIIII\n' ;;
    zipper)
        [ -n "$out" ] || { echo "error: stub fgumi zipper missing --output" >&2; exit 1; }
        printf 'zipped-%s\n' "${STUB_TAG:-ok}" > "$out" ;;
    sort)
        [ -n "$out" ] || { echo "error: stub fgumi sort missing --output" >&2; exit 1; }
        printf 'sorted-%s\n' "${STUB_TAG:-ok}" > "$out"
        [ "$bai" = 1 ] && printf 'bai-%s\n' "${STUB_TAG:-ok}" > "$out.bai" ;;
    dedup)
        [ -n "$out" ] && [ -n "$metrics" ] && [ -n "$fam" ] \
            || { echo "error: stub fgumi dedup missing outputs" >&2; exit 1; }
        printf 'dedup-%s\n' "${STUB_TAG:-ok}" > "$out"
        printf 'metrics-%s\n' "${STUB_TAG:-ok}" > "$metrics"
        printf 'hist-%s\n' "${STUB_TAG:-ok}" > "$fam" ;;
    runall)
        [ -n "$out" ] || { echo "error: stub fgumi runall missing --output" >&2; exit 1; }
        printf 'runall-template-%s\n' "${STUB_TAG:-ok}" > "$out" ;;
esac
exit 0
STUB

# fgumi_fastq_se: Bismark annotates read names, bwameth does not, SE only
bc2_se_variant .phase3-bc2-ffq.oxoflow with_umi=true
bc2_se_variant .phase3-bc2-ffq-bwameth.oxoflow aligner=bwameth with_umi=true
expanded_instance fgumi_fastq_se fgumi_fastq_se_cohort_S3 .phase3-bc2-ffq.oxoflow \
    "$TMPDIR_TEST/bc2-ffq.sh"
expanded_instance fgumi_fastq_se fgumi_fastq_se_cohort_S3 .phase3-bc2-ffq-bwameth.oxoflow \
    "$TMPDIR_TEST/bc2-ffq-bwameth.sh"
SB="$TMPDIR_TEST/bc2-ffq-sb"
mkdir -p "$SB/tmp" "$SB/results/fgumi" "$SB/stubs"
: > "$SB/results/fgumi/S3.ubam"
cp "$TMPDIR_TEST/stubs-fgumi-template" "$SB/stubs/fgumi"; chmod +x "$SB/stubs/fgumi"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-ffq.sh" "$TMPDIR_TEST/bc2-ffq.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-ffq.log" >&2
    fail "fgumi_fastq_se Bismark shell failed"
fi
gzip -cd "$SB/results/fgumi/S3.umi_extract.fastq.gz" | grep -qx '@r' \
    || fail "fgumi_fastq_se did not write gzip FASTQ data"
grep -qx 'ARG=--no-read-suffix' "$SB/calls.log" \
    && grep -qx 'ARG=--annotate-read-names' "$SB/calls.log" \
    || fail "fgumi_fastq_se Bismark did not pass --no-read-suffix/--annotate-read-names"
: > "$SB/calls.log"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-ffq-bwameth.sh" "$TMPDIR_TEST/bc2-ffq-bwameth.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-ffq-bwameth.log" >&2
    fail "fgumi_fastq_se bwameth shell failed"
fi
if grep -qx 'ARG=--annotate-read-names' "$SB/calls.log"; then
    fail "fgumi_fastq_se annotated read names for the bwameth route"
fi
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-ffq.sh" "$TMPDIR_TEST/bc2-ffq-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "fgumi_fastq_se masked a fgumi fastq failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-ffq-fail.log" | grep -qF -- 'injected fgumi failure' \
    || { cat "$TMPDIR_TEST/bc2-ffq-fail.log" >&2; fail "fgumi_fastq_se failure lacks error output"; }

# samtools_dict
bc2_variant .phase3-bc2-sdict.oxoflow aligner=bwameth with_umi=true
expanded_instance samtools_dict samtools_dict .phase3-bc2-sdict.oxoflow \
    "$TMPDIR_TEST/bc2-sdict.sh"
SB="$TMPDIR_TEST/bc2-sdict-sb"
mkdir -p "$SB/tmp" "$SB/refs/FastaRef" "$SB/stubs"
: > "$SB/refs/FastaRef/reference.fa"
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
if [ "${STUB_FAIL:-0}" = 1 ]; then echo "error: injected samtools dict failure" >&2; exit 1; fi
[ "$1" = dict ] || { echo "error: expected samtools dict" >&2; exit 1; }
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}; done
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n' > "$out"
STUB
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-sdict.sh" "$TMPDIR_TEST/bc2-sdict.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    cat "$TMPDIR_TEST/bc2-sdict.log" >&2
    fail "samtools_dict shell failed"
fi
grep -q '^@SQ' "$SB/refs/FastaRef/reference.dict" \
    || fail "samtools_dict did not publish the reference dictionary"
grep -qx 'ARG=dict' "$SB/calls.log" && grep -qx 'ARG=-o' "$SB/calls.log" \
    || fail "samtools_dict did not invoke samtools dict -o"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-sdict.sh" "$TMPDIR_TEST/bc2-sdict-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "samtools_dict masked a samtools dict failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-sdict-fail.log" | grep -qF -- 'injected samtools dict failure' \
    || { cat "$TMPDIR_TEST/bc2-sdict-fail.log" >&2; fail "samtools_dict failure lacks error output"; }

# fgumi_zipper
bc2_variant .phase3-bc2-fzip.oxoflow aligner=bwameth with_umi=true
expanded_instance fgumi_zipper fgumi_zipper_cohort_S1 .phase3-bc2-fzip.oxoflow \
    "$TMPDIR_TEST/bc2-fzip.sh"
SB="$TMPDIR_TEST/bc2-fzip-sb"
mkdir -p "$SB/tmp" "$SB/results/bwameth/alignments" "$SB/results/fgumi" \
    "$SB/refs/FastaRef" "$SB/stubs"
cp "$TMPDIR_TEST/stubs-fgumi-template" "$SB/stubs/fgumi"; chmod +x "$SB/stubs/fgumi"
: > "$SB/results/bwameth/alignments/S1.bam"
: > "$SB/results/fgumi/S1.ubam"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/refs/FastaRef/reference.dict"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fzip.sh" "$TMPDIR_TEST/bc2-fzip.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=zip; then
    cat "$TMPDIR_TEST/bc2-fzip.log" >&2
    fail "fgumi_zipper shell failed"
fi
[ "$(cat "$SB/results/bwameth/alignments/S1.zipped.bam")" = "zipped-zip" ] \
    || fail "fgumi_zipper did not publish the zipped BAM"
grep -qx 'ARG=zipper' "$SB/calls.log" \
    && grep -qx 'ARG=--exclude-missing-reads' "$SB/calls.log" \
    && grep -qx 'ARG=--input' "$SB/calls.log" \
    && grep -qx 'ARG=--unmapped' "$SB/calls.log" \
    && grep -qx 'ARG=--reference' "$SB/calls.log" \
    || fail "fgumi_zipper missing expected arguments"
rm -f "$SB/results/bwameth/alignments/S1.zipped.bam"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fzip.sh" "$TMPDIR_TEST/bc2-fzip-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "fgumi_zipper masked a fgumi zipper failure"
fi
[ ! -e "$SB/results/bwameth/alignments/S1.zipped.bam" ] \
    || fail "fgumi_zipper published output after failure"
grep '^error: ' "$TMPDIR_TEST/bc2-fzip-fail.log" | grep -qF -- 'injected fgumi failure' \
    || { cat "$TMPDIR_TEST/bc2-fzip-fail.log" >&2; fail "fgumi_zipper failure lacks error output"; }

# fgumi sort rules: template, coordinate (bwameth/bwamem and bwamem3), nodedup
bc2_fgumi_sort_case() {
    local rule=$1 wf=$2 input_rel=$3 bam_rel=$4 bai_rel=$5 scratch=$6 order_val=$7
    local shell="$TMPDIR_TEST/bc2-sort-$rule.sh"
    local SB="$TMPDIR_TEST/bc2-sort-$rule-sb"
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$shell"
    mkdir -p "$SB/tmp" "$SB/stubs" "$SB/$(dirname "$input_rel")"
    cp "$TMPDIR_TEST/stubs-fgumi-template" "$SB/stubs/fgumi"; chmod +x "$SB/stubs/fgumi"
    : > "$SB/$input_rel"
    if ! bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-sort-$rule.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=one; then
        cat "$TMPDIR_TEST/bc2-sort-$rule.log" >&2
        fail "$rule shell failed"
    fi
    [ "$(cat "$SB/$bam_rel")" = "sorted-one" ] \
        || fail "$rule did not publish the sorted BAM"
    if [ -n "$bai_rel" ]; then
        [ "$(cat "$SB/$bai_rel")" = "bai-one" ] \
            || fail "$rule did not publish the BAI"
        grep -qx 'ARG=--write-index' "$SB/calls.log" \
            || fail "$rule did not pass --write-index"
    fi
    python3 - "$SB/calls.log" "$order_val" <<'PY' || fail "$rule sort order is wrong"
import sys
lines = open(sys.argv[1]).read().splitlines()
i = lines.index("ARG=--order")
assert lines[i + 1] == "ARG=" + sys.argv[2], lines[i:i + 2]
PY
    [ -z "$(find "$SB/tmp" -name "$scratch.*" -print -quit)" ] \
        || fail "$rule leaked scratch: $scratch"
    rm -f "$SB/$bam_rel"
    [ -n "$bai_rel" ] && rm -f "$SB/$bai_rel"
    if bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-sort-$rule-fail.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
        fail "$rule masked a fgumi sort failure"
    fi
    [ ! -e "$SB/$bam_rel" ] || fail "$rule published a BAM after failure"
    if [ -n "$bai_rel" ]; then
        [ ! -e "$SB/$bai_rel" ] || fail "$rule published a BAI after failure"
    fi
    [ -z "$(find "$SB/tmp" -name "$scratch.*" -print -quit)" ] \
        || fail "$rule leaked scratch after failure"
    grep '^error: ' "$TMPDIR_TEST/bc2-sort-$rule-fail.log" | grep -qF -- 'injected fgumi failure' \
        || { cat "$TMPDIR_TEST/bc2-sort-$rule-fail.log" >&2; fail "$rule failure lacks error output"; }
}
bc2_variant .phase3-bc2-fsort.oxoflow aligner=bwameth with_umi=true
bc2_variant .phase3-bc2-fsort-b3.oxoflow aligner=bwamem3 with_umi=true
bc2_variant .phase3-bc2-fsort-b3-nd.oxoflow aligner=bwamem3 with_umi=true \
    skip_deduplication=true
bc2_fgumi_sort_case fgumi_sort_template .phase3-bc2-fsort.oxoflow \
    results/bwameth/alignments/S1.zipped.bam \
    results/bwameth/alignments/S1.template.bam "" fgumi_sort_template \
    template-coordinate
bc2_fgumi_sort_case fgumi_sort_coordinate .phase3-bc2-fsort.oxoflow \
    results/bwameth/deduplicated/S1.umi_dedup.bam \
    results/bwameth/deduplicated/S1.markdup.sorted.bam \
    results/bwameth/deduplicated/S1.markdup.sorted.bam.bai fgumi_sort_coordinate \
    coordinate
bc2_fgumi_sort_case fgumi_sort_bwamem3 .phase3-bc2-fsort-b3.oxoflow \
    results/bwamem3/deduplicated/S1.umi_dedup.bam \
    results/bwamem3/deduplicated/S1.markdup.sorted.bam \
    results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai fgumi_sort_bwamem3 \
    coordinate
bc2_fgumi_sort_case fgumi_sort_bwamem3_nodedup .phase3-bc2-fsort-b3-nd.oxoflow \
    results/bwamem3/alignments/S1.template.bam \
    results/bwamem3/alignments/S1.sorted.bam \
    results/bwamem3/alignments/S1.sorted.bam.bai fgumi_sort_bwamem3_nodedup \
    coordinate

# fgumi_dedup (bwameth/bwamem route) and fgumi_dedup_bwamem3
bc2_fgumi_dedup_case() {
    local rule=$1 wf=$2 input_rel=$3 out_dir=$4
    local shell="$TMPDIR_TEST/bc2-dedup-$rule.sh"
    local SB="$TMPDIR_TEST/bc2-dedup-$rule-sb"
    expanded_instance "$rule" "${rule}_cohort_S1" "$wf" "$shell"
    mkdir -p "$SB/tmp" "$SB/stubs" "$SB/$(dirname "$input_rel")"
    cp "$TMPDIR_TEST/stubs-fgumi-template" "$SB/stubs/fgumi"; chmod +x "$SB/stubs/fgumi"
    : > "$SB/$input_rel"
    if ! bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-dedup-$rule.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=one; then
        cat "$TMPDIR_TEST/bc2-dedup-$rule.log" >&2
        fail "$rule shell failed"
    fi
    local bam="$out_dir/S1.umi_dedup.bam"
    local metrics="$out_dir/fgumi_metrics/S1.markdup.metrics.txt"
    local hist="$out_dir/fgumi_metrics/S1.markdup.family_size_histogram.txt"
    [ "$(cat "$SB/$bam")" = "dedup-one" ] \
        && [ "$(cat "$SB/$metrics")" = "metrics-one" ] \
        && [ "$(cat "$SB/$hist")" = "hist-one" ] \
        || fail "$rule did not publish dedup BAM/metrics/histogram"
    grep -qx 'ARG=dedup' "$SB/calls.log" \
        && grep -qx 'ARG=--include-unmapped' "$SB/calls.log" \
        && grep -qx 'ARG=--include-non-pf-reads' "$SB/calls.log" \
        && grep -qx 'ARG=--strategy' "$SB/calls.log" \
        || fail "$rule missing expected dedup arguments"
    # Rerun replaces stale outputs with fresh content.
    if ! bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-dedup-$rule-rerun.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=two; then
        cat "$TMPDIR_TEST/bc2-dedup-$rule-rerun.log" >&2
        fail "$rule rerun shell failed"
    fi
    [ "$(cat "$SB/$bam")" = "dedup-two" ] \
        && [ "$(cat "$SB/$metrics")" = "metrics-two" ] \
        && [ "$(cat "$SB/$hist")" = "hist-two" ] \
        || fail "$rule rerun did not overwrite stale outputs"
    rm -f "$SB/$bam" "$SB/$metrics" "$SB/$hist"
    if bc2_run_in_sb "$SB" "$shell" "$TMPDIR_TEST/bc2-dedup-$rule-fail.log" \
            PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
        fail "$rule masked a fgumi dedup failure"
    fi
    [ ! -e "$SB/$bam" ] && [ ! -e "$SB/$metrics" ] && [ ! -e "$SB/$hist" ] \
        || fail "$rule published outputs after failure"
    grep '^error: ' "$TMPDIR_TEST/bc2-dedup-$rule-fail.log" | grep -qF -- 'injected fgumi failure' \
        || { cat "$TMPDIR_TEST/bc2-dedup-$rule-fail.log" >&2; fail "$rule failure lacks error output"; }
}
bc2_fgumi_dedup_case fgumi_dedup .phase3-bc2-fsort.oxoflow \
    results/bwameth/alignments/S1.template.bam results/bwameth/deduplicated
bc2_fgumi_dedup_case fgumi_dedup_bwamem3 .phase3-bc2-fsort-b3.oxoflow \
    results/bwamem3/alignments/S1.template.bam results/bwamem3/deduplicated

# fgumi_runall: PE default structure/name branches, SE, TAPS, index count error, failure
bc2_variant .phase3-bc2-fra-pe.oxoflow aligner=bwamem3 with_umi=true
bc2_variant .phase3-bc2-fra-pe-str.oxoflow aligner=bwamem3 with_umi=true \
    umi_read_structure='8M+T 8M+T'
bc2_variant .phase3-bc2-fra-pe-taps.oxoflow aligner=bwamem3 with_umi=true taps=true
bc2_se_variant .phase3-bc2-fra-se.oxoflow aligner=bwamem3 with_umi=true
for tag in pe pe-str pe-taps; do
    expanded_instance fgumi_runall fgumi_runall_cohort_S1 \
        ".phase3-bc2-fra-$tag.oxoflow" "$TMPDIR_TEST/bc2-fra-$tag.sh"
done
expanded_instance fgumi_runall fgumi_runall_cohort_S3 .phase3-bc2-fra-se.oxoflow \
    "$TMPDIR_TEST/bc2-fra-se.sh"
bc2_runall_sb() {
    local SB=$1
    mkdir -p "$SB/tmp" "$SB/stubs" "$SB/refs/FastaRef" \
        "$SB/refs/Bwamem3Index" "$SB/results/bwamem3/alignments" \
        "$SB/test/fixtures/raw"
    cp "$TMPDIR_TEST/stubs-fgumi-template" "$SB/stubs/fgumi"; chmod +x "$SB/stubs/fgumi"
    : > "$SB/refs/FastaRef/reference.fa"
    : > "$SB/refs/FastaRef/reference.fa.fai"
    : > "$SB/refs/FastaRef/reference.dict"
    : > "$SB/refs/Bwamem3Index/idx.amb"
    : > "$SB/refs/Bwamem3Index/idx.bwt.2bit.64"
    for s in S1 S2 S3; do
        printf '@r\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/${s}_R1.fastq.gz"
    done
    printf '@r\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
    printf '@r\nACGT\n+\nIIII\n' | gzip -c > "$SB/test/fixtures/raw/S2_R2.fastq.gz"
}
SB="$TMPDIR_TEST/bc2-fra-sb"
bc2_runall_sb "$SB"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fra-pe.sh" "$TMPDIR_TEST/bc2-fra-pe.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=pe; then
    cat "$TMPDIR_TEST/bc2-fra-pe.log" >&2
    fail "fgumi_runall PE shell failed"
fi
[ "$(cat "$SB/results/bwamem3/alignments/S1.template.bam")" = "runall-template-pe" ] \
    || fail "fgumi_runall did not publish the PE template BAM"
grep -qx 'ARG=--start-from' "$SB/calls.log" \
    && grep -qx 'ARG=--stop-after' "$SB/calls.log" \
    && grep -qx 'ARG=--extract::extract-umis-from-read-names' "$SB/calls.log" \
    || fail "fgumi_runall PE missing extraction arguments"
grep -q 'bwa-mem3 mem --bam=0 --meth -p ' "$SB/calls.log" \
    || fail "fgumi_runall PE aligner command missing -p/--meth"
grep -q 'S1_R1.fastq.gz' "$SB/calls.log" && grep -q 'S1_R2.fastq.gz' "$SB/calls.log" \
    || fail "fgumi_runall PE did not pass both raw reads"
: > "$SB/calls.log"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fra-pe-str.sh" "$TMPDIR_TEST/bc2-fra-pe-str.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=str; then
    cat "$TMPDIR_TEST/bc2-fra-pe-str.log" >&2
    fail "fgumi_runall PE explicit-structure shell failed"
fi
python3 - "$SB/calls.log" <<'PY' || fail "fgumi_runall PE explicit read structures are wrong"
import sys
lines = open(sys.argv[1]).read().splitlines()
i = lines.index("ARG=--extract::read-structures")
assert lines[i + 1:i + 3] == ["ARG=8M+T", "ARG=8M+T"], lines[i:i + 4]
PY
: > "$SB/calls.log"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fra-pe-taps.sh" "$TMPDIR_TEST/bc2-fra-pe-taps.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=taps; then
    cat "$TMPDIR_TEST/bc2-fra-pe-taps.log" >&2
    fail "fgumi_runall PE TAPS shell failed"
fi
grep -q 'bwa-mem3 mem --bam=0 --meth=taps -p ' "$SB/calls.log" \
    || fail "fgumi_runall TAPS aligner command missing --meth=taps"
SB="$TMPDIR_TEST/bc2-fra-se-sb"
bc2_runall_sb "$SB"
if ! bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fra-se.sh" "$TMPDIR_TEST/bc2-fra-se.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_TAG=se; then
    cat "$TMPDIR_TEST/bc2-fra-se.log" >&2
    fail "fgumi_runall SE shell failed"
fi
[ "$(cat "$SB/results/bwamem3/alignments/S3.template.bam")" = "runall-template-se" ] \
    || fail "fgumi_runall SE did not publish the template BAM"
grep -q 'S3_R1.fastq.gz' "$SB/calls.log" && ! grep -q 'S3_R2.fastq.gz' "$SB/calls.log" \
    || fail "fgumi_runall SE did not pass exactly the single R1 read"
grep -qE 'bwa-mem3 mem --bam=0 --meth +-K ' "$SB/calls.log" \
    && ! grep -qE 'bwa-mem3 mem --bam=0 --meth(=[^ ]+)? +-p ' "$SB/calls.log" \
    || fail "fgumi_runall SE aligner command unexpectedly has the pair flag"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fra-se.sh" "$TMPDIR_TEST/bc2-fra-se-fail.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" STUB_FAIL=1; then
    fail "fgumi_runall masked a fgumi runall failure"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-fra-se-fail.log" | grep -qF -- 'injected fgumi failure' \
    || { cat "$TMPDIR_TEST/bc2-fra-se-fail.log" >&2; fail "fgumi_runall failure lacks error output"; }
: > "$SB/refs/Bwamem3Index/other.amb"
if bc2_run_in_sb "$SB" "$TMPDIR_TEST/bc2-fra-se.sh" "$TMPDIR_TEST/bc2-fra-se-twoidx.log" \
        PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log"; then
    fail "fgumi_runall accepted two bwa-mem3 index prefixes"
fi
grep '^error: ' "$TMPDIR_TEST/bc2-fra-se-twoidx.log" \
    | grep -qF -- 'bwamem3 index must hold exactly one bwa-mem3 index' \
    || { cat "$TMPDIR_TEST/bc2-fra-se-twoidx.log" >&2; fail "fgumi_runall index-count error lacks detail"; }
