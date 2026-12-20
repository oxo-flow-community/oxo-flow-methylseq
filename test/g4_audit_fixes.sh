#!/usr/bin/env bash
# G4 scientific-audit fixes (2026-12-20): executed boundary tests, mutation
# self-tests, and static sweeps. Sourced by test/run.sh after the existing
# suite; uses its $OXO, $TMPDIR_TEST, helpers and repo-root working directory.

echo "==> G4 1: exact conda closures and pin audit"
python3 test/check_env_locks.py . || fail "env lock closure pin audit failed"
"$OXO" lint main.oxoflow --json > "$TMPDIR_TEST/g4-lint.json" 2>/dev/null \
    || fail "oxo-flow lint --json failed"
python3 - "$TMPDIR_TEST/g4-lint.json" <<'PY' || fail "lockfile lint W016 check failed"
import json, sys
d = json.load(open(sys.argv[1]))
diags = d.get("diagnostics") or []
w016 = [x for x in diags if x.get("code") == "W016"]
assert d.get("error_count", 0) == 0, d.get("error_count")
assert not w016, f"W016 still present: {len(w016)} ({w016[:2]})"
PY
# Mutation: unpinning one closure dependency must fail the pin audit.
SB="$TMPDIR_TEST/g4-lock-mut"
mkdir -p "$SB/envs"
cp envs/*.lock.yml envs/*.yaml "$SB/envs/"
cp main.oxoflow "$SB/"
python3 - "$SB/envs/fastqc.lock.yml" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s2, n = re.subn(r'^(  - (?:conda-forge|bioconda)::fastqc=\S+)=\S+$',
                r'\1', s, count=1, flags=re.M)
assert n == 1
open(p, 'w').write(s2)
PY
if python3 test/check_env_locks.py "$SB" > "$TMPDIR_TEST/g4-lock-mut.log" 2>&1; then
    fail "mutation: unpinned closure dependency still passed the pin audit"
fi
grep -q 'not exact' "$TMPDIR_TEST/g4-lock-mut.log" \
    || fail "mutation: pin audit did not report the unpinned closure dependency"
# Mutation: the old direct-pin specs as the rule environments fail the audit.
SB="$TMPDIR_TEST/g4-lock-old"
mkdir -p "$SB/envs"
cp envs/*.yaml "$SB/envs/"
sed -E 's|conda = "envs/([A-Za-z0-9_]+)\.lock\.yml"|conda = "envs/\1.yaml"|g' main.oxoflow > "$SB/main.oxoflow"
if python3 test/check_env_locks.py "$SB" > "$TMPDIR_TEST/g4-lock-old.log" 2>&1; then
    fail "mutation: direct-pin-only env specs still passed the lock audit"
fi

echo "==> G4 2: MultiQC title with whitespace (array args) + mutation"
make_variant .g4-mqc-title.oxoflow "multiqc_title=My Report"
expanded_instance multiqc multiqc .g4-mqc-title.oxoflow "$TMPDIR_TEST/g4-mqc-title.sh"
SB="$TMPDIR_TEST/g4-mqc-sb"
mkdir -p "$SB/results/multiqc/bismark/multiqc_data" "$SB/stubs"
printf 'stale\n' > "$SB/results/multiqc/bismark/multiqc_data/stale.txt"
printf 'stale\n' > "$SB/results/multiqc/bismark/multiqc_report.html"
make_stub "$SB/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do printf 'ARG=%s\n' "$a" >> "$STUB_LOG"; done
outdir=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--outdir" ] && outdir=${args[$((i + 1))]}
done
mkdir -p "$outdir/multiqc_data"
printf '<html>report</html>\n' > "$outdir/multiqc_report.html"
printf 'log\n' > "$outdir/multiqc_data/multiqc.log"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-mqc-title.sh" ) > "$TMPDIR_TEST/g4-mqc-title.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-mqc-title.log" >&2; fail "MultiQC shell failed with a whitespace title"; }
python3 - "$SB/calls.log" <<'PY' || fail "MultiQC title was split or missing"
import sys
lines = open(sys.argv[1]).read().splitlines()
assert lines.count("ARG=--title") == 1, lines
i = lines.index("ARG=--title")
assert i + 1 < len(lines) and lines[i + 1] == "ARG=My Report", lines[i:i + 3]
assert lines.count("ARG=My Report") == 1
PY
[ -f "$SB/results/multiqc/bismark/multiqc_report.html" ] \
    || fail "MultiQC did not publish its report with a whitespace title"
# Mutation: restore the old string-built unquoted title and verify the test
# assertion would fail.
python3 - .g4-mqc-title.oxoflow .g4-mqc-title-mut.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = '[ -n "{config.multiqc_title}" ] && args=(--title "{config.multiqc_title}")'
old_line = old.replace('args=(--title "{config.multiqc_title}")',
                      'args="--title \\"{config.multiqc_title}\\""')
new = 'args=""\n' + old_line
assert s.count(old) == 4, s.count(old)
s = s.replace(old, new)
old_exp = '    ${args[@]+"${args[@]}"}'
assert s.count(old_exp) >= 4, s.count(old_exp)
s = s.replace(old_exp, '    $args')
open(sys.argv[2], 'w').write(s)
PY
expanded_instance multiqc multiqc .g4-mqc-title-mut.oxoflow "$TMPDIR_TEST/g4-mqc-title-mut.sh"
SB="$TMPDIR_TEST/g4-mqc-mut-sb"
mkdir -p "$SB/results/multiqc/bismark/multiqc_data" "$SB/stubs"
cp -R "$TMPDIR_TEST/g4-mqc-sb/stubs/." "$SB/stubs/"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-mqc-title-mut.sh" ) > "$TMPDIR_TEST/g4-mqc-title-mut.log" 2>&1 || true
if grep -qE '^ARG=(My Report|--title)$' "$SB/calls.log" 2>/dev/null; then
    fail "mutation: old unquoted MultiQC title unexpectedly stayed an argument"
fi
grep -q 'Report: command not found' "$TMPDIR_TEST/g4-mqc-title-mut.log" \
    || fail "mutation: old title did not reproduce the shell failure (test would not catch it)"

echo "==> G4 3: config paths with spaces (executed boundary tests + mutation)"
make_variant .g4-space-bisprep.oxoflow \
    "fasta=test/fixtures/refs/my genome.fa.gz"
make_variant .g4-space-untar.oxoflow \
    "fasta=test/fixtures/refs/my genome.fa.gz" \
    "bismark_index=my archive.tar.gz"
make_variant .g4-space-ctrl.oxoflow \
    "fasta=test/fixtures/refs/my genome.fa.gz" \
    "control_fasta=test/fixtures/refs/my control.fa.gz" \
    "known_splices=test/fixtures/refs/my splices.gtf" \
    "target_regions_file=test/fixtures/refs/my targets.bed" \
    "bamqc_regions_file=test/fixtures/refs/my regions.gff"
SB="$TMPDIR_TEST/g4-space-sb"
mkdir -p "$SB/test/fixtures/refs" "$SB/stubs" "$SB/tar_src"
cp test/fixtures/refs/genome.fa "$SB/test/fixtures/refs/my genome.fa"
gzip -c "$SB/test/fixtures/refs/my genome.fa" > "$SB/test/fixtures/refs/my genome.fa.gz"
cp test/fixtures/refs/controls.fa "$SB/test/fixtures/refs/my control.fa"
gzip -c "$SB/test/fixtures/refs/my control.fa" > "$SB/test/fixtures/refs/my control.fa.gz"
printf 'chr1\tsrc\tgene\t1\t100\t.\t+\t.\t.\n' > "$SB/test/fixtures/refs/my splices.gtf"
printf 'chr1\t1\t100\n' > "$SB/test/fixtures/refs/my targets.bed"
printf 'chr1\tsrc\tgene\t1\t100\t.\t+\t.\t.\n' > "$SB/test/fixtures/refs/my regions.gff"
printf 'index\n' > "$SB/tar_src/marker.txt"
tar -czf "$SB/my archive.tar.gz" -C "$SB/tar_src" marker.txt
make_stub "$SB/stubs/bismark_genome_preparation" <<'STUB'
#!/usr/bin/env bash
printf 'bismark_genome_preparation %s\n' "$*" >> "$STUB_LOG"
STUB
make_stub "$SB/stubs/bwa" <<'STUB'
#!/usr/bin/env bash
printf 'bwa %s\n' "$*" >> "$STUB_LOG"
last=""; for a in "$@"; do last=$a; done
: > "$last.amb"; : > "$last.ann"; : > "$last.bwt"
STUB
make_stub "$SB/stubs/bwameth.py" <<'STUB'
#!/usr/bin/env bash
printf 'bwameth.py %s\n' "$*" >> "$STUB_LOG"
last=""; for a in "$@"; do last=$a; done
mkdir -p "$(dirname "$last")"
printf 'x\n' > "$last.amb"
printf 'x\n' > "$last.ann"
printf 'x\n' > "$last.bwt.2bit.64"
STUB
make_stub "$SB/stubs/bwa-mem3" <<'STUB'
#!/usr/bin/env bash
printf 'bwa-mem3 %s\n' "$*" >> "$STUB_LOG"
prefix=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-p" ] && prefix=${args[$((i + 1))]}; done
mkdir -p "$(dirname "$prefix")"
for ext in amb ann meth.amb meth.ann meth.bwt.2bit.64 meth.pac pac; do printf 'x\n' > "$prefix.$ext"; done
STUB
expanded_instance bismark_genomepreparation bismark_genomepreparation \
    .g4-space-bisprep.oxoflow "$TMPDIR_TEST/g4-space-bisprep.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/bisprep.log" \
    bash "$TMPDIR_TEST/g4-space-bisprep.sh" ) > "$TMPDIR_TEST/g4-space-bisprep.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-space-bisprep.log" >&2; fail "bismark_genomepreparation failed with a spaced gz FASTA"; }
cmp -s "$SB/refs/BismarkIndex/reference.fa" "$SB/test/fixtures/refs/my genome.fa" \
    || fail "bismark_genomepreparation did not decompress the spaced gz FASTA"
grep -q 'bismark_genome_preparation ' "$SB/bisprep.log" \
    || fail "bismark_genomepreparation did not invoke the indexer"

expanded_instance bismark_untar bismark_untar .g4-space-untar.oxoflow \
    "$TMPDIR_TEST/g4-space-untar.sh"
( cd "$SB" && bash "$TMPDIR_TEST/g4-space-untar.sh" ) \
    > "$TMPDIR_TEST/g4-space-untar.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-space-untar.log" >&2; fail "bismark_untar failed with a spaced archive path"; }
[ -f "$SB/refs/BismarkIndex/marker.txt" ] \
    || fail "bismark_untar did not extract the spaced archive"

expanded_instance control_bismark_genomepreparation control_bismark_genomepreparation \
    .g4-space-ctrl.oxoflow "$TMPDIR_TEST/g4-space-ctrlprep.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/ctrlprep.log" \
    bash "$TMPDIR_TEST/g4-space-ctrlprep.sh" ) > "$TMPDIR_TEST/g4-space-ctrlprep.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-space-ctrlprep.log" >&2; fail "control_bismark_genomepreparation failed with a spaced gz control FASTA"; }
cmp -s "$SB/refs/ControlBismarkIndex/control.fa" "$SB/test/fixtures/refs/my control.fa" \
    || fail "control_bismark_genomepreparation did not decompress the spaced control FASTA"

for pair in "bwameth:bwameth_index:bwameth.py" "bwamem:bwa_index:bwa " "bwamem3:bwamem3_index:bwa-mem3 "; do
    aligner=${pair%%:*}; rest=${pair#*:}; rule=${rest%%:*}; tool=${rest#*:}
    make_variant ".g4-space-$aligner.oxoflow" aligner="$aligner" \
        "fasta=test/fixtures/refs/my genome.fa.gz"
    expanded_instance "$rule" "$rule" ".g4-space-$aligner.oxoflow" \
        "$TMPDIR_TEST/g4-space-$rule.sh"
    rm -rf "$SB/refs/BwamethIndex" "$SB/refs/BwaMemIndex" "$SB/refs/Bwamem3Index"
    ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/$rule.log" \
        bash "$TMPDIR_TEST/g4-space-$rule.sh" ) > "$TMPDIR_TEST/g4-space-$rule.log" 2>&1 \
        || { cat "$TMPDIR_TEST/g4-space-$rule.log" >&2; fail "$rule failed with a spaced gz FASTA"; }
    grep -q "$tool" "$SB/$rule.log" \
        || fail "$rule did not invoke $tool with the spaced reference"
done
grep -q -- '--max-memory 560M' "$SB/bwamem3_index.log" \
    || fail "bwamem3_index did not derive 560M for the tiny spaced FASTA"

make_variant .g4-space-align.oxoflow aligner=bismark_hisat \
    "known_splices=test/fixtures/refs/my splices.gtf"
expanded_instance bismark_align bismark_align_cohort_S1 .g4-space-align.oxoflow \
    "$TMPDIR_TEST/g4-space-align.sh"
mkdir -p "$SB/test/fixtures/raw" "$SB/results/bismark/alignments/logs"
: > "$SB/test/fixtures/raw/S1_R1.fastq.gz"
: > "$SB/test/fixtures/raw/S1_R2.fastq.gz"
make_stub "$SB/stubs/hisat2_extract_splice_sites.py" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
STUB
make_stub "$SB/stubs/bismark" <<'STUB'
#!/usr/bin/env bash
printf 'bismark %s\n' "$*" >> "$STUB_LOG"
: > S1_1_val_1_bismark_hisat2_pe.bam
printf 'report\n' > S1_1_val_1_bismark_hisat2_PE_report.txt
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/align.log" \
    bash "$TMPDIR_TEST/g4-space-align.sh" ) > "$TMPDIR_TEST/g4-space-align.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-space-align.log" >&2; fail "bismark_align failed with a spaced known_splices path"; }
grep -qFx 'ARG=test/fixtures/refs/my splices.gtf' "$SB/align.log" \
    || fail "bismark_align split the spaced known_splices path"
[ -f "$SB/results/bismark/alignments/S1_1_val_1_bismark_bt2_pe.bam" ] \
    || fail "bismark_align did not publish its BAM with a spaced known_splices path"

make_variant .g4-space-qual.oxoflow aligner=bismark run_qualimap=true \
    "out_dir=results with space" "bamqc_regions_file=test/fixtures/refs/my regions.gff"
expanded_instance qualimap_bamqc qualimap_bamqc_cohort_S1 \
    .g4-space-qual.oxoflow "$TMPDIR_TEST/g4-space-qual.sh"
mkdir -p "$SB/results with space/bismark/deduplicated"
: > "$SB/results with space/bismark/deduplicated/S1.deduplicated.sorted.bam"
make_stub "$SB/stubs/qualimap" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-outdir" ] && out=${args[$((i + 1))]}; done
mkdir -p "$out"; printf 'html\n' > "$out/qualimapReport.html"
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/qual.log" \
    bash "$TMPDIR_TEST/g4-space-qual.sh" ) > "$TMPDIR_TEST/g4-space-qual.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-space-qual.log" >&2; fail "qualimap_bamqc failed with spaced out_dir/regions"; }
grep -qFx 'ARG=test/fixtures/refs/my regions.gff' "$SB/qual.log" \
    || fail "qualimap_bamqc split the spaced --gff path"
grep -qFx 'ARG=results with space/bismark/deduplicated/S1.deduplicated.sorted.bam' "$SB/qual.log" \
    || fail "qualimap_bamqc split the spaced BAM path"
[ -f "$SB/results with space/bismark/qualimap/bamqc/S1/qualimapReport.html" ] \
    || fail "qualimap_bamqc did not publish under a spaced out_dir"
# Mutation: remove one pair of quotes from the reference path; the spaced
# FASTA must then fail (the boundary test would fail on the old unquoted code).
python3 - .g4-space-bisprep.oxoflow .g4-space-mut.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = 'if [[ "{config.fasta}" == *.gz ]]; then'
new = 'if [[ {config.fasta} == *.gz ]]; then'
assert s.count(old) >= 1, s.count(old)
open(sys.argv[2], 'w').write(s.replace(old, new, 1))
PY
expanded_instance bismark_genomepreparation bismark_genomepreparation \
    .g4-space-mut.oxoflow "$TMPDIR_TEST/g4-space-mut.sh"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/mut.log" \
    bash "$TMPDIR_TEST/g4-space-mut.sh" ) > "$TMPDIR_TEST/g4-space-mut.log" 2>&1; then
    fail "mutation: unquoted spaced FASTA path unexpectedly succeeded"
fi

echo "==> G4 4: bwa-mem3 index memory from FASTA + high-memory override"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 \
    bwamem3_index_high_memory=true > "$TMPDIR_TEST/g4-b3-high.txt" 2>&1
grep -qE '(^|[[:space:]])bwamem3_index_high_memory +\[run:' "$TMPDIR_TEST/g4-b3-high.txt" \
    || fail "bwamem3_index_high_memory=true does not select the 192G rule"
grep -qE '(^|[[:space:]])bwamem3_index +\[skip:' "$TMPDIR_TEST/g4-b3-high.txt" \
    || fail "bwamem3_index_high_memory=true still selects the 72G rule"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 \
    > "$TMPDIR_TEST/g4-b3-default.txt" 2>&1
grep -qE '(^|[[:space:]])bwamem3_index +\[run:' "$TMPDIR_TEST/g4-b3-default.txt" \
    || fail "default bwamem3 branch does not select bwamem3_index"
grep -qE '(^|[[:space:]])bwamem3_index_high_memory +\[skip:' "$TMPDIR_TEST/g4-b3-default.txt" \
    || fail "default bwamem3 branch still selects the high-memory rule"

SB="$TMPDIR_TEST/g4-b3-human-sb"
mkdir -p "$SB/stubs"
python3 - "$SB/human.fa" <<'PY'
import sys
with open(sys.argv[1], 'wb') as f:
    f.truncate(3_000_000_000)  # sparse 3 Gb human-scale FASTA
PY
make_stub "$SB/stubs/bwa-mem3" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
prefix=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "-p" ] && prefix=${args[$((i + 1))]}; done
mkdir -p "$(dirname "$prefix")"
for ext in amb ann meth.amb meth.ann meth.bwt.2bit.64 meth.pac pac; do printf 'x\n' > "$prefix.$ext"; done
STUB
make_variant .g4-b3-human.oxoflow aligner=bwamem3 "fasta=$SB/human.fa"
expanded_instance bwamem3_index bwamem3_index .g4-b3-human.oxoflow \
    "$TMPDIR_TEST/g4-b3-human.sh"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-b3-human.sh" ) > "$TMPDIR_TEST/g4-b3-human.log" 2>&1; then
    fail "bwamem3_index accepted a 3 Gb FASTA under the default 72G budget"
fi
grep -q 'needs 168000 MB' "$TMPDIR_TEST/g4-b3-human.log" \
    || fail "human-scale guard error lacks the derived 168000 MB budget"
grep -q 'bwamem3_index_high_memory = true' "$TMPDIR_TEST/g4-b3-human.log" \
    || fail "human-scale guard error does not name the high-memory override"
[ ! -e "$SB/refs/Bwamem3Index/bwamem3/human.fa.meth.amb" ] \
    || fail "bwamem3_index invoked the tool despite the human-scale guard"

make_variant .g4-b3-human-high.oxoflow aligner=bwamem3 \
    "fasta=$SB/human.fa" bwamem3_index_high_memory=true
expanded_instance bwamem3_index_high_memory bwamem3_index_high_memory \
    .g4-b3-human-high.oxoflow "$TMPDIR_TEST/g4-b3-human-high.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/high.log" \
    bash "$TMPDIR_TEST/g4-b3-human-high.sh" ) > "$TMPDIR_TEST/g4-b3-human-high.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-b3-human-high.log" >&2; fail "high-memory bwamem3 rule failed for a 3 Gb FASTA"; }
grep -qFx 'ARG=168000M' "$SB/high.log" \
    || fail "bwamem3_index_high_memory did not pass the derived 168000M --max-memory"
[ -s "$SB/refs/Bwamem3Index/bwamem3/human.fa.meth.amb" ] \
    || fail "bwamem3_index_high_memory did not publish the --meth index"
# Mutation: remove the FASTA-size guard and restore the fixed budget; the
# human-scale run then silently proceeds with 72G (the guard test would fail).
python3 - .g4-b3-human.oxoflow .g4-b3-human-mut.oxoflow <<'PY'
import re, sys
s = open(sys.argv[1]).read()
s2, n = re.subn(r'fasta_bytes=.*?\n# --meth-only', '# --meth-only', s, count=1, flags=re.S)
assert n == 1, n
old = '--max-memory "${required_mb}M"'
assert s2.count(old) >= 1, s2.count(old)
s2 = s2.replace(old, '--max-memory {effective_memory_mb}M', 1)
open(sys.argv[2], 'w').write(s2)
PY
expanded_instance bwamem3_index bwamem3_index .g4-b3-human-mut.oxoflow \
    "$TMPDIR_TEST/g4-b3-human-mut.sh"
rm -rf "$SB/refs/Bwamem3Index" "$SB/mut.log" "$SB/high.log"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/mut.log" \
    bash "$TMPDIR_TEST/g4-b3-human-mut.sh" ) > "$TMPDIR_TEST/g4-b3-human-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-b3-human-mut.log" >&2; fail "mutated bwamem3_index unexpectedly failed"; }
grep -qFx 'ARG=--max-memory' "$SB/mut.log" \
    || fail "mutation: fixed-budget bwamem3_index did not invoke bwa-mem3 (test would not catch it)"
if grep -qFx 'ARG=168000M' "$SB/mut.log"; then
    fail "mutation: fixed-budget bwamem3_index somehow passed the derived 168000M budget"
fi

echo "==> G4 5: targeted_methylation_summary_rastair2 gate follows the rastair route"
make_variant .g4-r2-bis.oxoflow aligner=bismark taps=true taps_caller=rastair2 \
    accept_rastair2_license=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed run_methylation_summary=true
"$OXO" dry-run .g4-r2-bis.oxoflow --samples first:1 > "$TMPDIR_TEST/g4-r2-bis.txt" 2>&1
if grep -q 'targeted_methylation_summary_rastair2.*unreachable' "$TMPDIR_TEST/g4-r2-bis.txt"; then
    fail "fixed rastair2 summary gate still marks the Bismark route unreachable"
fi
if grep -qE '(^|[[:space:]])targeted_methylation_summary_rastair2_cohort_S1 +\[run:' "$TMPDIR_TEST/g4-r2-bis.txt"; then
    fail "fixed rastair2 summary gate runs on the Bismark route"
fi
# Mutation: restore the over-broad old gate; dry-run must mark it unreachable.
python3 - .g4-r2-bis.oxoflow .g4-r2-bis-mut.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = 'when = "config.run_targeted_sequencing && config.target_regions_file != \\"\\" && config.taps_caller == \\"rastair2\\" && ((config.aligner == \\"bwameth\\" && (config.taps || config.illumina_5base)) || config.aligner == \\"bwamem\\" || (config.aligner == \\"bwamem3\\" && (config.taps || config.illumina_5base))) && (config.run_methylation_summary || config.control_contigs != \\"\\")"'
new = 'when = "config.run_targeted_sequencing && config.target_regions_file != \\"\\" && config.taps_caller == \\"rastair2\\" && (config.taps || config.illumina_5base || config.aligner == \\"bwamem\\") && (config.run_methylation_summary || config.control_contigs != \\"\\")"'
assert s.count(old) == 1, s.count(old)
open(sys.argv[2], 'w').write(s.replace(old, new, 1))
PY
"$OXO" dry-run .g4-r2-bis-mut.oxoflow --samples first:1 > "$TMPDIR_TEST/g4-r2-bis-mut.txt" 2>&1
grep -q 'targeted_methylation_summary_rastair2.*unreachable' "$TMPDIR_TEST/g4-r2-bis-mut.txt" \
    || fail "mutation: old over-broad gate did not reproduce the unreachable warning"

echo "==> G4 6: methylsieve fails closed when mbias.tsv is missing"
make_variant .g4-sieve.oxoflow aligner=bwamem3 taps=true run_methylsieve=true
expanded_instance methylsieve methylsieve_cohort_S1 .g4-sieve.oxoflow \
    "$TMPDIR_TEST/g4-sieve.sh"
SB="$TMPDIR_TEST/g4-sieve-sb"
mkdir -p "$SB/bin" "$SB/refs/FastaRef" "$SB/results/methylsieve/collate" "$SB/stubs"
cp -R bin/. "$SB/bin/"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/results/methylsieve/collate/S1.collated.bam"
make_stub "$SB/stubs/methylsieve" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
printf 'BAM\001' > S1.masked.bam
printf 'scope\tn_evaluated\tCpG_meth_rate\tCpH_conv_rate\tCpA_conv_rate\tCpC_conv_rate\tCpT_conv_rate\tr1_mask_5p\tr2_mask_5p\tse_mask_5p\tse_mask_3p\n' > S1.summary.tsv
printf 'genome\t100\t0.5\t0\t0\t0\t0\t1\t2\t0\t0\n' >> S1.summary.tsv
# Another MultiQC table lets the old conditional path succeed while it
# silently omits the M-bias summary (the regression being fixed).
printf 'x\n' > S1.other_mqc.tsv
# Deliberately omit S1.mbias.tsv.
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-sieve.sh" ) > "$TMPDIR_TEST/g4-sieve-missing.log" 2>&1; then
    fail "methylsieve accepted a run with summary.tsv but no mbias.tsv"
fi
grep -q 'summary.tsv or mbias.tsv' "$TMPDIR_TEST/g4-sieve-missing.log" \
    || fail "methylsieve missing M-bias error lacks detail"
# Mutation: restore the old conditional summary + summary-only validation.
python3 - .g4-sieve.oxoflow .g4-sieve-mut.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = '''if [ ! -f "$SCRATCH/{sample}.summary.tsv" ] || [ ! -f "$SCRATCH/{sample}.mbias.tsv" ]; then
    echo "error: methylsieve wrote no summary.tsv or mbias.tsv for sample {sample}" >&2
    exit 1
fi
( cd "$SCRATCH" && "$root/bin/methylsieve_summary.sh" -- {sample} "{sample}.summary.tsv" "{sample}.mbias.tsv" )'''
new = '''if [ -f "$SCRATCH/{sample}.summary.tsv" ] && [ -f "$SCRATCH/{sample}.mbias.tsv" ]; then
    ( cd "$SCRATCH" && "$root/bin/methylsieve_summary.sh" -- {sample} "{sample}.summary.tsv" "{sample}.mbias.tsv" )
fi'''
assert s.count(old) == 1, s.count(old)
s = s.replace(old, new, 1)
old2 = '''if [ ! -f "$out/{sample}.mbias.tsv" ]; then
    echo "error: methylsieve wrote no M-bias table for sample {sample}" >&2
    exit 1
fi
'''
assert s.count(old2) == 1, s.count(old2)
s = s.replace(old2, '', 1)
open(sys.argv[2], 'w').write(s)
PY
expanded_instance methylsieve methylsieve_cohort_S1 .g4-sieve-mut.oxoflow \
    "$TMPDIR_TEST/g4-sieve-mut.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-sieve-mut.sh" ) > "$TMPDIR_TEST/g4-sieve-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-sieve-mut.log" >&2; fail "mutated methylsieve unexpectedly failed"; }
[ ! -e "$SB/results/methylsieve/S1/S1.mbias.tsv" ] \
    || fail "mutation self-test: missing mbias fixture unexpectedly existed"

# The region loops share the same M-bias validation.
make_variant .g4-sieve-regions.oxoflow aligner=bwamem3 taps=true run_methylsieve=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed \
    control_contigs=chr1
expanded_instance methylsieve_regions methylsieve_regions_cohort_S1 \
    .g4-sieve-regions.oxoflow "$TMPDIR_TEST/g4-sieve-regions.sh"
SB="$TMPDIR_TEST/g4-sieve-regions-sb"
mkdir -p "$SB/bin" "$SB/refs/FastaRef" "$SB/results/bwamem3/deduplicated" \
    "$SB/test/fixtures/refs" "$SB/stubs"
cp -R bin/. "$SB/bin/"
cp test/fixtures/refs/targets.bed "$SB/test/fixtures/refs/targets.bed"
printf 'chr1\t1000\t0\t60\t61\n' > "$SB/refs/FastaRef/reference.fa.fai"
: > "$SB/refs/FastaRef/reference.fa"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam"
: > "$SB/results/bwamem3/deduplicated/S1.markdup.sorted.bam.bai"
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
prefix=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do [ "${args[$i]}" = "--metrics-prefix" ] && prefix=${args[$((i + 1))]}; done
printf 'scope\tn_evaluated\n' > "$prefix.summary.tsv"
printf 'genome\t2\n' >> "$prefix.summary.tsv"
# Deliberately omit "$prefix.mbias.tsv".
STUB
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-sieve-regions.sh" ) > "$TMPDIR_TEST/g4-sieve-regions.log" 2>&1; then
    fail "methylsieve_regions accepted a region with summary.tsv but no mbias.tsv"
fi
grep -q 'summary.tsv or mbias.tsv for sample S1 region' "$TMPDIR_TEST/g4-sieve-regions.log" \
    || fail "methylsieve_regions missing M-bias error lacks region detail"

echo "==> G4 7: FastQC --memory derives from effective memory"
python3 - main.oxoflow .g4-fastqc4g.oxoflow <<'PY'
import re, sys
s = open(sys.argv[1]).read()
assert 'skip_trimming = false' in s
s = s.replace('skip_trimming = false', 'skip_trimming = true', 1)
pat = re.compile(r'(name = "fastqc"\n.*?\[rules\.resources\]\nthreads = 2\nmemory = )"8G"', re.S)
s2, n = pat.subn(r'\1"4G"', s, count=1)
assert n == 1, n
open(sys.argv[2], 'w').write(s2)
PY
expanded_instance fastqc fastqc_cohort_S1 .g4-fastqc4g.oxoflow \
    "$TMPDIR_TEST/g4-fastqc4g.sh"
SB="$TMPDIR_TEST/g4-fastqc-sb"
mkdir -p "$SB/test/fixtures/raw" "$SB/stubs" "$SB/results/fastqc/zips"
cp test/fixtures/raw/S1_R1.fastq.gz test/fixtures/raw/S1_R2.fastq.gz "$SB/test/fixtures/raw/"
make_stub "$SB/stubs/fastqc" <<'STUB'
#!/usr/bin/env bash
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
for f in S1_1_fastqc.html S1_2_fastqc.html S1_1_fastqc.zip S1_2_fastqc.zip; do printf 'x\n' > "$f"; done
STUB
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-fastqc4g.sh" ) > "$TMPDIR_TEST/g4-fastqc4g.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-fastqc4g.log" >&2; fail "fastqc shell failed under a 4G task"; }
python3 - "$SB/calls.log" <<'PY' || fail "FastQC --memory is not derived from effective memory"
import sys
lines = open(sys.argv[1]).read().splitlines()
assert "ARG=--memory" in lines, lines
i = lines.index("ARG=--memory")
assert lines[i + 1] == "ARG=2048", lines[i:i + 3]  # 4G / 2 threads = 2048 MB
PY
[ -f "$SB/results/fastqc/S1_1_fastqc.html" ] \
    || fail "fastqc did not publish its HTML output"
# Mutation: the old hardcoded 4096 remains 4096 even with the 4G task.
sed 's|--memory "$fastqc_mem"|--memory 4096|' .g4-fastqc4g.oxoflow > .g4-fastqc4g-mut.oxoflow
expanded_instance fastqc fastqc_cohort_S1 .g4-fastqc4g-mut.oxoflow \
    "$TMPDIR_TEST/g4-fastqc4g-mut.sh"
SB="$TMPDIR_TEST/g4-fastqc-mut-sb"
mkdir -p "$SB/test/fixtures/raw" "$SB/stubs" "$SB/results/fastqc/zips"
cp test/fixtures/raw/S1_R1.fastq.gz test/fixtures/raw/S1_R2.fastq.gz "$SB/test/fixtures/raw/"
cp -R "$TMPDIR_TEST/g4-fastqc-sb/stubs/." "$SB/stubs/"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-fastqc4g-mut.sh" ) > "$TMPDIR_TEST/g4-fastqc4g-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-fastqc4g-mut.log" >&2; fail "mutated fastqc shell failed"; }
grep -qFx 'ARG=4096' "$SB/calls.log" \
    || fail "mutation: old hardcoded FastQC memory did not stay 4096"

echo "==> G4 8: static quote and fix sweep"
python3 - <<'PY' || fail "G4 static quote/fix sweep failed"
import pathlib, re, sys
src = pathlib.Path("main.oxoflow").read_text()
blocks = re.split(r'(?m)^\[\[rules\]\]\s*$', src)[1:]
PATH_KEYS = [
    'fasta', 'raw_dir', 'out_dir', 'bismark_index', 'bwamem3_index',
    'known_splices', 'target_regions_file', 'target_panels_manifest',
    'bamqc_regions_file', 'control_fasta', 'control_contigs', 'samples_list',
]
TOKEN_RE = re.compile(
    r'\{config\.(?:' + '|'.join(PATH_KEYS) + r')\}'
    r'|\{(?:input\[[0-9]+\]|output\[[0-9]+\])\}'
)

def unquoted(line):
    state = 'u'
    stack = []
    i = 0
    bad = []
    while i < len(line):
        m = TOKEN_RE.match(line, i)
        if m:
            if state == 'u':
                bad.append(m.group(0))
            i = m.end()
            continue
        c = line[i]
        if state == 'u':
            if c == '\\':
                i += 2; continue
            if c == "'":
                state = 's'
            elif c == '"':
                state = 'd'
            elif c == '$' and i + 1 < len(line) and line[i + 1] == '(':
                stack.append(state); state = 'u'; i += 2; continue
            elif c == ')' and stack:
                state = stack.pop()
        elif state == 's':
            if c == "'":
                state = 'u'
        elif state == 'd':
            if c == '\\':
                i += 2; continue
            if c == '"':
                state = 'u'
            elif c == '$' and i + 1 < len(line) and line[i + 1] == '(':
                stack.append(state); state = 'u'; i += 2; continue
        i += 1
    return bad

rules = {}
for b in blocks:
    nm = re.search(r'(?m)^name = "([^"]+)"', b)
    sm = re.search(r'(?ms)^shell = """(.*?)"""', b)
    if nm and sm:
        rules[nm.group(1)] = sm.group(1)
for name, sh in rules.items():
    for li, line in enumerate(sh.splitlines(), 1):
        bad = unquoted(line)
        assert not bad, f"{name}:{li}: unquoted placeholders {bad}: {line.strip()}"
assert 'if [[ "{config.fasta}" == *.gz ]]; then' in rules['bismark_genomepreparation']
assert 'gzip -cd "{config.fasta}"' in rules['bismark_genomepreparation']
assert 'tar -taf "{config.bismark_index}"' in rules['bismark_untar']
assert 'gzip -cd "{config.control_fasta}"' in rules['control_bismark_genomepreparation']
assert 'hisat2_extract_splice_sites.py "{config.known_splices}"' in rules['bismark_align']
assert '--genome "{input[8]}"' in rules['bismark_align']
assert '--genome "{input[4]}"' in rules['bismark_align_se']
for name in ("multiqc", "multiqc_bwameth", "multiqc_bwamem", "multiqc_bwamem3"):
    sh = rules[name]
    assert 'args=(--title "{config.multiqc_title}")' in sh, name
    assert "${args[@]+\"${args[@]}\"}" in sh, name
    assert '$args \\' not in sh and '$cfg \\' not in sh, name
    assert 'panels_config=(--config "{config.out_dir}/targeted/panels/multiqc_config_target_panels.yml")' in sh, name
for name in ("fastqc", "fastqc_se"):
    sh = rules[name]
    assert 'fastqc_mem=$(( {effective_memory_mb} / {threads} ))' in sh, name
    assert '--memory "$fastqc_mem"' in sh, name
    assert '--memory 4096' not in sh, name
for name in ("bwamem3_index", "bwamem3_index_high_memory"):
    sh = rules[name]
    assert 'blocks=$(( (fasta_bytes + 9999999) / 10000000 ))' in sh, name
    assert 'required_mb=$(( 560 * blocks ))' in sh, name
    assert '--max-memory "${required_mb}M"' in sh, name
    assert 'declared_memory="{memory}"' in sh, name
    assert '*G) budget_mb=$(( ${declared_memory%G} * 1024 ))' in sh, name
def rule_block(name):
    return next(b for b in blocks if re.search(r'(?m)^name = "' + re.escape(name) + r'"', b))
assert '!config.bwamem3_index_high_memory' in rule_block('bwamem3_index')
high_block = rule_block('bwamem3_index_high_memory')
assert ' && config.bwamem3_index_high_memory"' in high_block
assert '!config.bwamem3_index_high_memory' not in high_block.split('[[rules]]')[0]
r2_block = rule_block('targeted_methylation_summary_rastair2')
r2_when = next(line for line in r2_block.splitlines() if line.startswith('when = '))
assert r'config.aligner == \"bwamem3\"' in r2_when, r2_when
assert r'config.aligner == \"bwamem\"' in r2_when, r2_when
assert r'config.aligner == \"bismark\"' not in r2_when, r2_when
ms = rules['methylsieve']
assert 'if [ ! -f "$SCRATCH/{sample}.summary.tsv" ] || [ ! -f "$SCRATCH/{sample}.mbias.tsv" ]; then' in ms
assert 'if [ ! -f "$out/{sample}.mbias.tsv" ]; then' in ms
assert 'if [ ! -f "$scratch/$prefix.summary.tsv" ] || [ ! -f "$scratch/$prefix.mbias.tsv" ]; then' in rules['methylsieve_regions']
print('G4 static sweep passed:', len(rules), 'rule shells')
PY
