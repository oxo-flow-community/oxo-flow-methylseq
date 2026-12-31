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

# Mutation: deleting a transitive package from a lock must fail the exact
# closure audit (not just a package-count check).
SB="$TMPDIR_TEST/g4-lock-del"
mkdir -p "$SB/envs/upstream"
cp envs/*.lock.yml "$SB/envs/"
cp envs/upstream/*.yaml "$SB/envs/upstream/"
cp envs/closure-manifest.json "$SB/envs/"
cp main.oxoflow "$SB/"
python3 - "$SB/envs/bwa.lock.yml" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s2, n = re.subn(r'^  - conda-forge::libzlib=\S+\n', '', s, flags=re.M)
assert n == 1, n
open(p, 'w').write(s2)
PY
if python3 test/check_env_locks.py "$SB" > "$TMPDIR_TEST/g4-lock-del.log" 2>&1; then
    fail "mutation: deleting a transitive package still passed the closure audit"
fi
grep -q 'closure differs from the conda solve manifest bwa' "$TMPDIR_TEST/g4-lock-del.log" \
    || fail "mutation: deletion failure lacks the closure-manifest diagnostic"
grep -q 'libzlib' "$TMPDIR_TEST/g4-lock-del.log" \
    || fail "mutation: deletion failure did not name libzlib"
cp envs/bwa.lock.yml "$SB/envs/bwa.lock.yml"

# Mutation: adding an extraneous package must fail the exact closure audit.
printf '  - conda-forge::totally-unrelated-pkg=9.9=0\n' >> "$SB/envs/bwa.lock.yml"
if python3 test/check_env_locks.py "$SB" > "$TMPDIR_TEST/g4-lock-add.log" 2>&1; then
    fail "mutation: adding an unrelated package still passed the closure audit"
fi
grep -q 'closure differs from the conda solve manifest bwa' "$TMPDIR_TEST/g4-lock-add.log" \
    || fail "mutation: addition failure lacks the closure-manifest diagnostic"
grep -q 'totally-unrelated-pkg' "$TMPDIR_TEST/g4-lock-add.log" \
    || fail "mutation: addition failure did not name the extra package"
cp envs/bwa.lock.yml "$SB/envs/bwa.lock.yml"

# Mutation: changing a source spec without re-solving must fail source_sha256.
printf '# changed without re-solving\n' >> "$SB/envs/upstream/bwa.yaml"
if python3 test/check_env_locks.py "$SB" > "$TMPDIR_TEST/g4-lock-src.log" 2>&1; then
    fail "mutation: changed source spec still passed the manifest hash check"
fi
grep -q 'source_sha256 does not match' "$TMPDIR_TEST/g4-lock-src.log" \
    || fail "mutation: source change failure lacks source_sha256 detail"
cp envs/upstream/bwa.yaml "$SB/envs/upstream/bwa.yaml"

# Mutation: unpinning one closure dependency must fail the exact-format check.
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
mkdir -p "$SB/envs/upstream"
cp envs/*.lock.yml "$SB/envs/"
cp envs/upstream/*.yaml "$SB/envs/upstream/"
cp envs/closure-manifest.json "$SB/envs/"
sed -E 's|conda = "envs/([A-Za-z0-9_]+)\.lock\.yml"|conda = "envs/upstream/\1.yaml"|g' main.oxoflow > "$SB/main.oxoflow"
if python3 test/check_env_locks.py "$SB" > "$TMPDIR_TEST/g4-lock-old.log" 2>&1; then
    fail "mutation: direct-pin-only env specs still passed the lock audit"
fi

# Executed solver-comparison path: a stub conda emits the manifest solve so
# --solve passes, then drops/adds a package so --solve must fail.
SB="$TMPDIR_TEST/g4-lock-solver"
mkdir -p "$SB/envs/upstream" "$SB/stubs"
cp envs/*.lock.yml "$SB/envs/"
cp envs/upstream/*.yaml "$SB/envs/upstream/"
cp envs/closure-manifest.json "$SB/envs/"
cp main.oxoflow "$SB/"
make_stub "$SB/stubs/conda" <<'STUB'
#!/usr/bin/env bash
python3 - "$@" <<'PY'
import json, os, re, sys
args = sys.argv[1:]
src = args[args.index('-f') + 1]
stem = os.path.basename(src)[:-5]
man = json.load(open(os.environ['STUB_MANIFEST']))
deps = []
for spec in man['envs'][stem]['packages']:
    m = re.match(r'(conda-forge|bioconda)::([^=]+)=([^=]+)=(\S+)$', spec)
    ch, name, ver, build = m.groups()
    deps.append(f'{ch}/linux-64::{name}=={ver}={build}')
drop = os.environ.get('STUB_DROP', '')
if drop:
    deps = [d for d in deps if f'::{drop}==' not in d]
add = os.environ.get('STUB_ADD', '')
if add:
    ch, rest = add.split('::', 1)
    name, ver, build = rest.split('=', 2)
    deps.append(f'{ch}/linux-64::{name}=={ver}={build}')
print(json.dumps({'dependencies': deps}))
PY
STUB
if ! PATH="$SB/stubs:$PATH" STUB_MANIFEST="$SB/envs/closure-manifest.json" \
    python3 test/check_env_locks.py "$SB" --solve bwa > "$TMPDIR_TEST/g4-lock-solve-ok.log" 2>&1; then
    cat "$TMPDIR_TEST/g4-lock-solve-ok.log" >&2
    fail "stub conda --solve did not verify an exact bwa solve"
fi
grep -q 'live conda solve verified for 1 env' "$TMPDIR_TEST/g4-lock-solve-ok.log" \
    || fail "stub conda --solve summary missing"
if PATH="$SB/stubs:$PATH" STUB_MANIFEST="$SB/envs/closure-manifest.json" STUB_DROP=libzlib \
    python3 test/check_env_locks.py "$SB" --solve bwa > "$TMPDIR_TEST/g4-lock-solve-drop.log" 2>&1; then
    fail "stub conda --solve accepted a solve missing libzlib"
fi
grep -q 'live conda solve differs from bwa.lock.yml' "$TMPDIR_TEST/g4-lock-solve-drop.log" \
    || fail "stub conda --solve drop failure lacks the solve diagnostic"
if PATH="$SB/stubs:$PATH" STUB_MANIFEST="$SB/envs/closure-manifest.json" STUB_ADD='conda-forge::totally-unrelated-pkg=9.9=0' \
    python3 test/check_env_locks.py "$SB" --solve bwa > "$TMPDIR_TEST/g4-lock-solve-add.log" 2>&1; then
    fail "stub conda --solve accepted an extra unrelated package"
fi
grep -q 'live conda solve differs from bwa.lock.yml' "$TMPDIR_TEST/g4-lock-solve-add.log" \
    || fail "stub conda --solve addition failure lacks the solve diagnostic"

echo "==> G4 2: MultiQC title with whitespace (array args) + mutation"
make_variant .g4-mqc-title.oxoflow "multiqc_title=My Report"
expanded_instance multiqc multiqc .g4-mqc-title.oxoflow "$TMPDIR_TEST/g4-mqc-title.sh"
SB="$TMPDIR_TEST/g4-mqc-sb"
mkdir -p "$SB/results/multiqc/bismark/multiqc_data" "$SB/results/pipeline_info" "$SB/stubs"
printf 'versions\n' > "$SB/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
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
old = '[ -n "${OXO_CFG_MULTIQC_TITLE}" ] && args=(--title "${OXO_CFG_MULTIQC_TITLE}")'
old_line = '[ -n "{config.multiqc_title}" ] && args="--title \\"{config.multiqc_title}\\""'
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
mkdir -p "$SB/results/multiqc/bismark/multiqc_data" "$SB/results/pipeline_info" "$SB/stubs"
printf 'versions\n' > "$SB/results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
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
# Mutation: unquote the reference path in gzip; the spaced FASTA must then
# fail (the boundary test would fail on the old unquoted code).
python3 - .g4-space-bisprep.oxoflow .g4-space-mut.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = 'gzip -cd "${OXO_CFG_FASTA}" > refs/BismarkIndex/reference.fa'
new = 'gzip -cd ${OXO_CFG_FASTA} > refs/BismarkIndex/reference.fa'
assert s.count(old) == 1, s.count(old)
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
assert_runs "$TMPDIR_TEST/g4-b3-high.txt" bwamem3_index_high_memory \
    "bwamem3_index_high_memory=true does not select the 192G rule"
grep -qE '(^|[[:space:]])bwamem3_index +\[skip:' "$TMPDIR_TEST/g4-b3-high.txt" \
    || fail "bwamem3_index_high_memory=true still selects the 72G rule"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 \
    > "$TMPDIR_TEST/g4-b3-default.txt" 2>&1
assert_runs "$TMPDIR_TEST/g4-b3-default.txt" bwamem3_index \
    "default bwamem3 branch does not select bwamem3_index"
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


# Non-blocking review note: execute the >192G over-budget failure branch.
python3 - "$SB/over.fa" <<'PY'
import sys
with open(sys.argv[1], 'wb') as f:
    f.truncate(3_600_000_000)  # sparse 3.6 Gb FASTA -> 201600 MB required
PY
make_variant .g4-b3-over.oxoflow aligner=bwamem3 "fasta=$SB/over.fa" \
    bwamem3_index_high_memory=true
expanded_instance bwamem3_index_high_memory bwamem3_index_high_memory \
    .g4-b3-over.oxoflow "$TMPDIR_TEST/g4-b3-over.sh"
rm -rf "$SB/refs/Bwamem3Index" "$SB/over.log"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/over.log" \
    bash "$TMPDIR_TEST/g4-b3-over.sh" ) > "$TMPDIR_TEST/g4-b3-over.log" 2>&1; then
    fail "bwamem3_index_high_memory accepted a 3.6 Gb FASTA over its 192G budget"
fi
grep -q 'needs 201600 MB' "$TMPDIR_TEST/g4-b3-over.log" \
    || fail "over-192G guard error lacks the derived 201600 MB budget"
grep -q '192G high-memory task budget' "$TMPDIR_TEST/g4-b3-over.log" \
    || fail "over-192G guard error does not name the 192G budget"
[ ! -e "$SB/refs/Bwamem3Index/bwamem3/over.fa.meth.amb" ] \
    || fail "bwamem3_index_high_memory invoked the tool despite the >192G guard"
[ ! -e "$SB/over.log" ] \
    || fail "over-192G guard still invoked bwa-mem3"

echo "==> G4 5: targeted_methylation_summary_rastair2 gate follows the rastair route"
make_variant .g4-r2-bis.oxoflow aligner=bismark taps=true taps_caller=rastair2 \
    accept_rastair2_license=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed run_methylation_summary=true
"$OXO" dry-run .g4-r2-bis.oxoflow --samples first:1 > "$TMPDIR_TEST/g4-r2-bis.txt" 2>&1
if grep -q 'targeted_methylation_summary_rastair2.*unreachable' "$TMPDIR_TEST/g4-r2-bis.txt"; then
    fail "fixed rastair2 summary gate still marks the Bismark route unreachable"
fi
if grep -qE '(^|[[:space:]])targeted_methylation_summary_rastair2_cohort_S1 +\[(run:|skip: optional inputs missing\])' "$TMPDIR_TEST/g4-r2-bis.txt"; then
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


# Non-blocking review note: execute both FastQC memory clamp bounds.
# Lower bound: 100M task / 2 threads = 50 MB -> clamped to 100 MB.
python3 - main.oxoflow .g4-fastqc100m.oxoflow <<'PY'
import re, sys
s = open(sys.argv[1]).read()
assert 'skip_trimming = false' in s
s = s.replace('skip_trimming = false', 'skip_trimming = true', 1)
pat = re.compile(r'(name = "fastqc"\n.*?\[rules\.resources\]\nthreads = 2\nmemory = )"8G"', re.S)
s2, n = pat.subn(r'\1"100M"', s, count=1)
assert n == 1, n
open(sys.argv[2], 'w').write(s2)
PY
expanded_instance fastqc fastqc_cohort_S1 .g4-fastqc100m.oxoflow \
    "$TMPDIR_TEST/g4-fastqc100m.sh"
SB="$TMPDIR_TEST/g4-fastqc100m-sb"
mkdir -p "$SB/test/fixtures/raw" "$SB/stubs" "$SB/results/fastqc/zips"
cp test/fixtures/raw/S1_R1.fastq.gz test/fixtures/raw/S1_R2.fastq.gz "$SB/test/fixtures/raw/"
cp -R "$TMPDIR_TEST/g4-fastqc-sb/stubs/." "$SB/stubs/"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-fastqc100m.sh" ) > "$TMPDIR_TEST/g4-fastqc100m.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-fastqc100m.log" >&2; fail "fastqc shell failed under a 100M task"; }
python3 - "$SB/calls.log" <<'PY' || fail "FastQC lower memory clamp did not apply"
import sys
lines = open(sys.argv[1]).read().splitlines()
assert "ARG=--memory" in lines, lines
i = lines.index("ARG=--memory")
assert lines[i + 1] == "ARG=100", lines[i:i + 3]  # 100M / 2 = 50 -> clamp 100
PY
# Upper bound: deterministic rendered-shell fixture (effective_memory_mb is
# host-clamped by the engine, so substitute a fixed 40000 MB numerator in the
# already-expanded shell): 40000 / 2 = 20000 -> clamped to 10000 MB.
python3 - "$TMPDIR_TEST/g4-fastqc4g.sh" "$TMPDIR_TEST/g4-fastqc-max.sh" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
s2, n = re.subn(r'fastqc_mem=\$\(\( \d+ / 2 \)\)', 'fastqc_mem=$(( 40000 / 2 ))', s, count=1)
assert n == 1, n
open(sys.argv[2], 'w').write(s2)
PY
SB="$TMPDIR_TEST/g4-fastqc-max-sb"
mkdir -p "$SB/test/fixtures/raw" "$SB/stubs" "$SB/results/fastqc/zips"
cp test/fixtures/raw/S1_R1.fastq.gz test/fixtures/raw/S1_R2.fastq.gz "$SB/test/fixtures/raw/"
cp -R "$TMPDIR_TEST/g4-fastqc-sb/stubs/." "$SB/stubs/"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-fastqc-max.sh" ) > "$TMPDIR_TEST/g4-fastqc-max.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-fastqc-max.log" >&2; fail "FastQC shell failed under the 40000 MB clamp fixture"; }
python3 - "$SB/calls.log" <<'PY' || fail "FastQC upper memory clamp did not apply"
import sys
lines = open(sys.argv[1]).read().splitlines()
assert "ARG=--memory" in lines, lines
i = lines.index("ARG=--memory")
assert lines[i + 1] == "ARG=10000", lines[i:i + 3]  # 40000 / 2 -> clamp 10000
PY

echo "==> G4 8: static config/envvar, space-safe and fix sweep"
python3 - <<'PY' || fail "G4 static quote/fix sweep failed"
import pathlib, re, sys
src = pathlib.Path("main.oxoflow").read_text()
blocks = re.split(r'(?m)^\[\[rules\]\]\s*$', src)[1:]

def rule_block(name):
    return next(b for b in blocks if re.search(r'(?m)^name = "' + re.escape(name) + r'"', b))

rules = {}
rule_blocks = {}
for b in blocks:
    nm = re.search(r'(?m)^name = "([^"]+)"', b)
    sm = re.search(r'(?ms)^shell = """(.*?)"""', b)
    if nm and sm:
        rules[nm.group(1)] = sm.group(1)
        rule_blocks[nm.group(1)] = b

# 1. Every config value used by a shell is passed through the engine's
# single-quoted [rules.envvars] exports; no raw {config.*} remains in shell.
assert len(rules) > 100, len(rules)
for name, blk in rule_blocks.items():
    if name in ('config_guard', 'endedness_guard'):
        continue
    dm = re.search(r'(?ms)^depends_on = \[(.*?)\]', blk)
    deps = re.findall(r'"([^"]+)"', dm.group(1)) if dm else []
    assert 'config_guard' in deps, f"{name}: does not depend on config_guard (path validation must gate every rule)"
# Pre-flight guards: endedness_guard is the root metadata/read consistency
# guard (no config_guard dependency, which would form a cycle); config_guard
# depends on it so config/path validation and every downstream rule wait for
# the metadata/read check to pass first.
ended_dm = re.search(r'(?ms)^depends_on = \[(.*?)\]', rule_block('endedness_guard'))
assert ended_dm and re.findall(r'"([^"]+)"', ended_dm.group(1)) == [], \
    "endedness_guard must be the dependency root"
config_dm = re.search(r'(?ms)^depends_on = \[(.*?)\]', rule_block('config_guard'))
assert config_dm and 'endedness_guard' in re.findall(r'"([^"]+)"', config_dm.group(1)), \
    "config_guard must depend on endedness_guard"
for name, sh in rules.items():
    assert '{config.' not in sh, f"{name}: raw {{config.*}} placeholder remains in shell"
    assert '{input}' not in sh, f"{name}: bare {{input}} placeholder remains in shell"
    assert '{output}' not in sh, f"{name}: bare {{output}} placeholder remains in shell"
    refs = set(re.findall(r'\$\{OXO_CFG_([A-Z0-9_]+)\}', sh))
    em = re.search(r'(?ms)^\[rules\.envvars\]\n(.*?)(?=^\[|\Z)', rule_blocks[name])
    declared = set(re.findall(r'^OXO_CFG_([A-Z0-9_]+) = ', em.group(1), re.M)) if em else set()
    assert refs <= declared, f"{name}: envvars missing {sorted(refs - declared)}"
    if em:
        for line in em.group(1).splitlines():
            if line.startswith('OXO_CFG_'):
                m = re.match(r'^OXO_CFG_[A-Z0-9_]+ = "\{config\.([A-Za-z0-9_]+)\}"$', line)
                assert m, f"{name}: malformed envvars line {line!r}"

# 2. Shell-quote scanner: no placeholder or envvar reference may sit outside
# double quotes (command substitutions inside double quotes are tracked).
def scan_unquoted(line, token_re):
    state = 'u'
    stack = []
    bad = []
    i = 0
    while i < len(line):
        m = token_re.match(line, i)
        if m:
            if state == 'u':
                bad.append(m.group(0))
            i = m.end()
            continue
        c = line[i]
        if state == 'u':
            if c == '\\':
                i += 2
                continue
            if c == "'":
                state = 's'
            elif c == '"':
                state = 'd'
            elif c == '$' and i + 1 < len(line) and line[i + 1] == '(':
                stack.append(state)
                state = 'u'
                i += 2
                continue
            elif c == ')' and stack:
                state = stack.pop()
        elif state == 's':
            if c == "'":
                state = 'u'
        elif state == 'd':
            if c == '\\':
                i += 2
                continue
            if c == '"':
                state = 'u'
            elif c == '$' and i + 1 < len(line) and line[i + 1] == '(':
                stack.append(state)
                state = 'u'
                i += 2
                continue
            elif c == ')' and stack:
                state = stack.pop()
        i += 1
    return bad

IO_RE = re.compile(r'\{(?:input|output)\[\d+\]\}')
ENV_RE = re.compile(r'\$\{OXO_CFG_[A-Z0-9_]+\}')
for name, sh in rules.items():
    for li, line in enumerate(sh.splitlines(), 1):
        if line.lstrip().startswith('#'):
            continue
        assert not scan_unquoted(line, IO_RE), f"{name}:{li}: unquoted input/output placeholder: {line.strip()}"
        assert not scan_unquoted(line, ENV_RE), f"{name}:{li}: unquoted config envvar: {line.strip()}"

# 3. Path-list variables are arrays, not space-joined strings.
for name in ("bwameth_align", "bwa_mem", "bwamem3_align_unsorted", "bwamem3_align_sorted"):
    sh = rules[name]
    assert 'reads=("$r1" "$r2")' in sh and 'reads=("$r1")' in sh, name
    assert '"${reads[@]}"' in sh, name
for name in ("fgumi_extract", "fgumi_runall"):
    sh = rules[name]
    assert 'reads=("$r1" "$r2")' in sh or 'reads=("{input[0]}" "{input[1]}")' in sh, name
    assert '"${reads[@]}"' in sh, name
    assert 'read -r -a all_structures' in sh, name
    assert '"${all_structures[0]}"' in sh and '"${all_structures[@]}"' in sh, name
assert 'fastqs=(' in rules['umi_check']
assert 'for fastq in "${fastqs[@]}"' in rules['umi_check']
assert 'n_fastqs=${#fastqs[@]}' in rules['umi_check']
assert 'read -r -a structures' in rules['umi_check']
assert 'panel_files=()' in rules['methylation_summary']
assert '"${panel_files[@]}"' in rules['methylation_summary']
for name, sh in rules.items():
    for bad in ('$reads', '$fastqs', '$panel_files', '$bams', '$structures_arg', '$structures'):
        assert not re.search(re.escape(bad) + r'\b', sh), f"{name}: unquoted path-list variable {bad}"

# 4. cat_fastq discovers its input_groups files via quoted glob + exact
# engine-group key filtering + array cat (no unquoted {input}, and no
# <sample>_ prefix glob that would capture longer sample names like S1_extra).
for name in ("cat_fastq_r1", "cat_fastq_r2"):
    sh = rules[name]
    suffix = "_R1.fastq.gz" if name == "cat_fastq_r1" else "_R2.fastq.gz"
    assert 'inputs=()' in sh and 'cat "${inputs[@]}"' in sh, name
    assert 'cat {input}' not in sh and 'for f in {input}' not in sh, name
    assert f'for f in "$raw_abs/"*"{suffix}"; do' in sh, name
    assert 'LC_ALL=C' in sh, name
    assert f'rest=${{base%{suffix}}}' in sh, name
    assert 'case "$base" in' in sh and '*[[:space:]]*) continue' in sh, name
    assert 'stem=${rest%?}' in sh, name
    assert 'group=${stem%_*}' in sh, name
    assert '[ -n "$group" ] && [ "$group" != "$stem" ] || continue' in sh, name
    assert 'offset=$(( ${#group} + 1 ))' in sh, name
    assert 'unit=${rest:$offset}' in sh, name
    assert '[ -n "$unit" ] || continue' in sh, name
    assert 'if [ "$group" != "{sample}" ]; then' in sh, name
    assert f'error: {name} found no' in sh, name
for name, sh in rules.items():
    assert '"$raw_abs/{sample}_"' not in sh, f"{name}: sample-prefix glob remains"
    assert not re.search(r'raw_abs/\{sample\}_', sh), f"{name}: sample-prefix raw_abs pattern remains"

# 5. MultiQC staging derives every declared expand_inputs pattern explicitly
# and fails closed when no input was staged.
for name in ("multiqc", "multiqc_bwameth", "multiqc_bwamem", "multiqc_bwamem3"):
    sh = rules[name]
    assert 'stage_file()' in sh and 'ln -sf "$src" "$WORK/$(basename "$src")"' in sh, name
    assert 'for f in {input}' not in sh, name
    assert 'stage_file "$out_dir_abs/$rel" || exit 1' in sh, name
    assert 'if [ "$staged" -eq 0 ]; then' in sh, name
    assert 'IFS=\',\' read -r -a samples <<< "${OXO_CFG_SAMPLES_LIST}"' in sh, name
    ex = re.search(r'(?ms)^expand_inputs = \[\n(.*?)^\]\n', rule_blocks[name])
    pats = re.findall(r'pattern\s*=\s*"([^"]+)"', ex.group(1))
    total = 0
    for var in ("sample_rel", "fixed_rel"):
        m = re.search(r'(?ms)^' + var + r'=\(\n(.*?)^\)\n', sh)
        total += len(re.findall(r'^\s+"', m.group(1), re.M)) if m else 0
    assert total == len(pats), f"{name}: staged pattern list {total} != expand_inputs {len(pats)}"
    assert 'args=(--title "${OXO_CFG_MULTIQC_TITLE}")' in sh, name
    assert '"${args[@]}"' in sh or '${args[@]+"${args[@]}"}' in sh, name
    assert '$args \\' not in sh and '$cfg \\' not in sh, name
    assert 'panels_config=(--config "${OXO_CFG_OUT_DIR}/targeted/panels/multiqc_config_target_panels.yml")' in sh, name

# 6. Bismark report/summary use candidate arrays and array bams.
for name, count in (("bismark_report", 4), ("bismark_report_se", 4)):
    sh = rules[name]
    assert 'for f in {input}' not in sh and 'candidates=(' in sh, name
    assert 'for f in "${candidates[@]}"' in sh, name
    m = re.search(r'(?ms)^candidates=\(\n(.*?)^\)\n', sh)
    assert len(re.findall(r'^\s+"', m.group(1), re.M)) == count, name
sh = rules['bismark_summary']
assert 'for f in {input}' not in sh
assert 'IFS=\',\' read -r -a samples <<< "${OXO_CFG_SAMPLES_LIST}"' in sh
assert 'bams=()' in sh and '"${bams[@]}"' in sh
assert 'for s in "${samples[@]}"' in sh

# 7. Path config validation lives in config_guard and covers every path key.
PATH_KEYS = [
    'fasta', 'raw_dir', 'out_dir', 'bismark_index', 'bwamem3_index',
    'known_splices', 'target_regions_file', 'target_panels_manifest',
    'control_fasta', 'bamqc_regions_file', 'rastair2_mbias_region',
]
cg = rules['config_guard']
assert 'check_safe_path()' in cg
assert "*'$'*" in cg and "*'`'*" in cg and "*'|'*" in cg and "*'#'*" in cg
assert "*$'\\\\n'*" in cg and "*$'\\\\t'*" in cg
for key in PATH_KEYS:
    assert f'check_safe_path {key} "${{OXO_CFG_{key.upper()}}}"' in cg, key
    assert f'OXO_CFG_{key.upper()} = "{{config.{key}}}"' in rule_blocks['config_guard'], key

# 8. Existing G4 fixes remain present.
assert 'if [[ "${OXO_CFG_FASTA}" == *.gz ]]; then' in rules['bismark_genomepreparation']
assert 'gzip -cd "${OXO_CFG_FASTA}"' in rules['bismark_genomepreparation']
assert 'tar -taf "${OXO_CFG_BISMARK_INDEX}"' in rules['bismark_untar']
assert 'gzip -cd "${OXO_CFG_CONTROL_FASTA}"' in rules['control_bismark_genomepreparation']
assert 'hisat2_extract_splice_sites.py "${OXO_CFG_KNOWN_SPLICES}"' in rules['bismark_align']
assert '--genome "{input[8]}"' in rules['bismark_align']
assert '--genome "{input[4]}"' in rules['bismark_align_se']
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

echo "==> G4 9: shell metacharacters, spaced out_dir staging and argv arrays"
# A. config_guard rejects shell metacharacters in path config keys before any
# rule can expand an engine path placeholder; spaces remain valid.
SB="$TMPDIR_TEST/g4-guard-sb"
mkdir -p "$SB"
make_variant .g4-guard-bad.oxoflow 'out_dir=results $(touch guard_pwned)'
expanded_instance config_guard config_guard .g4-guard-bad.oxoflow \
    "$TMPDIR_TEST/g4-guard-bad.sh"
if ( cd "$SB" && bash "$TMPDIR_TEST/g4-guard-bad.sh" ) \
    > "$TMPDIR_TEST/g4-guard-bad.log" 2>&1; then
    fail "config_guard accepted an out_dir with shell command substitution"
fi
grep -q 'config.out_dir must not contain shell metacharacters' "$TMPDIR_TEST/g4-guard-bad.log" \
    || { cat "$TMPDIR_TEST/g4-guard-bad.log" >&2; fail "config_guard metachar error lacks the key name"; }
[ ! -e "$SB/guard_pwned" ] || fail "config_guard path validation executed the injected command"
make_variant .g4-guard-space.oxoflow 'out_dir=results with space'
expanded_instance config_guard config_guard .g4-guard-space.oxoflow \
    "$TMPDIR_TEST/g4-guard-space.sh"
( cd "$SB" && bash "$TMPDIR_TEST/g4-guard-space.sh" ) \
    > "$TMPDIR_TEST/g4-guard-space.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-guard-space.log" >&2; fail "config_guard rejected a spaces-only out_dir"; }

# B. MultiQC with spaced out_dir + TMPDIR and a command-substitution title:
# every staged symlink resolves to a real existing input, the title is one
# literal argv token, and $(...) is never evaluated.
SB="$TMPDIR_TEST/g4-mq-space-sb"
OUT="$SB/results with space"
mkdir -p "$OUT/fastqc/zips" "$OUT/trimgalore/logs" "$OUT/bismark/summary" \
    "$OUT/pipeline_info" "$OUT/multiqc/bismark" "$SB/tmp dir" "$SB/stubs"
printf 'zip\n' > "$OUT/fastqc/zips/S1_1_fastqc.zip"
printf 'zip\n' > "$OUT/fastqc/zips/S2_1_fastqc.zip"
printf 'json\n' > "$OUT/trimgalore/logs/S1.fastq.gz_trimming_report.json"
printf 'html\n' > "$OUT/bismark/summary/bismark_summary_report.html"
printf 'yml\n' > "$OUT/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
printf 'extra\n' > "$OUT/fastqc/zips/S1_other.zip"
make_stub "$SB/stubs/multiqc" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
args=("$@"); out=""; work=""
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "--outdir" ] && out=${args[$((i + 1))]}
done
work=${args[$((${#args[@]} - 1))]}
[ -d "$work" ] || { echo "BADWORK=$work" >> "$STUB_LOG"; exit 1; }
count=0
while IFS= read -r -d '' link; do
    target=$(readlink "$link")
    if [ ! -e "$target" ]; then
        echo "DANGLING=$link|$target" >> "$STUB_LOG"
        exit 1
    fi
    printf 'LINK=%s|%s\n' "$(basename "$link")" "$target" >> "$STUB_LOG"
    count=$((count + 1))
done < <(find "$work" -maxdepth 1 -type l -print0)
printf 'COUNT=%s\n' "$count" >> "$STUB_LOG"
mkdir -p "$out/multiqc_data" || exit 1
printf '<html>report</html>\n' > "$out/multiqc_report.html"
printf 'log\n' > "$out/multiqc_data/multiqc.log"
STUB
make_variant .g4-mq-space.oxoflow "out_dir=results with space" \
    'multiqc_title=A $(touch title_pwned) B'
expanded_instance multiqc multiqc .g4-mq-space.oxoflow "$TMPDIR_TEST/g4-mq-space.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" TMPDIR="$SB/tmp dir" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-mq-space.sh" ) > "$TMPDIR_TEST/g4-mq-space.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-mq-space.log" >&2; fail "MultiQC shell failed with spaced out_dir/TMPDIR and metachar title"; }
python3 - "$SB" "$OUT" <<'PY' || fail "MultiQC spaced-out_dir staging/title assertions failed"
import os, sys
from pathlib import Path
sb, out = Path(sys.argv[1]), Path(sys.argv[2])
lines = (sb / "calls.log").read_text().splitlines()
assert "ARG=A $(touch title_pwned) B" in lines, [l for l in lines if "title" in l or "ARG=A" in l]
assert not (sb / "title_pwned").exists(), "MultiQC title command substitution executed"
assert "COUNT=5" in lines, [l for l in lines if l.startswith(("COUNT=", "LINK=", "DANGLING="))]
links = {}
for line in lines:
    if line.startswith("LINK="):
        base, target = line[len("LINK="):].split("|", 1)
        links[base] = target
expected = {
    "S1_1_fastqc.zip": out / "fastqc/zips/S1_1_fastqc.zip",
    "S2_1_fastqc.zip": out / "fastqc/zips/S2_1_fastqc.zip",
    "S1.fastq.gz_trimming_report.json": out / "trimgalore/logs/S1.fastq.gz_trimming_report.json",
    "bismark_summary_report.html": out / "bismark/summary/bismark_summary_report.html",
    "nf_core_methylseq_software_mqc_versions.yml": out / "pipeline_info/nf_core_methylseq_software_mqc_versions.yml",
}
assert set(links) == set(expected), (set(links), set(expected))
for base, want in expected.items():
    assert Path(links[base]).exists(), (base, links[base])
    assert os.path.realpath(links[base]) == os.path.realpath(want), (base, links[base], want)
assert not any("S1_other.zip" in l for l in lines)
# --outdir and the staging workdir are each one spaced argv token.
arg_lines = [l[4:] for l in lines if l.startswith("ARG=")]
i = arg_lines.index("--outdir")
assert "tmp dir/multiqc." in arg_lines[i + 1], arg_lines[i:i + 2]
assert arg_lines[-1].endswith("/multiqc_work/"), arg_lines[-1]
assert not any(l in ("ARG=" + str(sb), "ARG=tmp", "ARG=dir") for l in lines)
assert (out / "multiqc/bismark/multiqc_report.html").is_file()
PY
# Mutation: unquote the staged path expansion; spaced out_dir splits and the
# staged count is zero, so the executed spaced-out_dir test would fail.
python3 - .g4-mq-space.oxoflow .g4-mq-space-mut-stage.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = '        stage_file "$out_dir_abs/$rel" || exit 1'
new = '        for f in $out_dir_abs/$rel; do stage_file "$f" || exit 1; done'
assert s.count(old) == 4, s.count(old)
open(sys.argv[2], 'w').write(s.replace(old, new))
PY
SB="$TMPDIR_TEST/g4-mq-space-mut-sb"
OUT="$SB/results with space"
mkdir -p "$OUT/fastqc/zips" "$OUT/multiqc/bismark" "$SB/tmp dir" "$SB/stubs"
printf 'zip\n' > "$OUT/fastqc/zips/S1_1_fastqc.zip"
cp -R "$TMPDIR_TEST/g4-mq-space-sb/stubs/." "$SB/stubs/"
expanded_instance multiqc multiqc .g4-mq-space-mut-stage.oxoflow "$TMPDIR_TEST/g4-mq-space-mut-stage.sh"
if ( cd "$SB" && PATH="$SB/stubs:$PATH" TMPDIR="$SB/tmp dir" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-mq-space-mut-stage.sh" ) > "$TMPDIR_TEST/g4-mq-space-mut-stage.log" 2>&1; then
    fail "mutation: unquoted spaced staging path unexpectedly succeeded"
fi
grep -q 'no declared inputs found' "$TMPDIR_TEST/g4-mq-space-mut-stage.log" \
    || fail "mutation: unquoted spaced staging did not hit the fail-closed staged-count guard"
# Mutation: restore raw double-quoted title interpolation; the metachar title
# must execute the command substitution (the no-pwn test would catch it).
python3 - .g4-mq-space.oxoflow .g4-mq-space-mut-title.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old = '[ -n "${OXO_CFG_MULTIQC_TITLE}" ] && args=(--title "${OXO_CFG_MULTIQC_TITLE}")'
new = '[ -n "{config.multiqc_title}" ] && args=(--title "{config.multiqc_title}")'
assert s.count(old) == 4, s.count(old)
open(sys.argv[2], 'w').write(s.replace(old, new, 1))
PY
SB="$TMPDIR_TEST/g4-mq-space-mut-title-sb"
OUT="$SB/results with space"
mkdir -p "$OUT/pipeline_info" "$OUT/multiqc/bismark" "$SB/tmp dir" "$SB/stubs"
printf 'yml\n' > "$OUT/pipeline_info/nf_core_methylseq_software_mqc_versions.yml"
cp -R "$TMPDIR_TEST/g4-mq-space-sb/stubs/." "$SB/stubs/"
expanded_instance multiqc multiqc .g4-mq-space-mut-title.oxoflow "$TMPDIR_TEST/g4-mq-space-mut-title.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" TMPDIR="$SB/tmp dir" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-mq-space-mut-title.sh" ) > "$TMPDIR_TEST/g4-mq-space-mut-title.log" 2>&1 || true
[ -e "$SB/title_pwned" ] \
    || fail "mutation: raw double-quoted title did not reproduce command-substitution execution"

# C. Bismark report and summary loops with spaced out_dir stage real files
# and pass the BAM names as array arguments.
SB="$TMPDIR_TEST/g4-bis-space-sb"
OUT="$SB/results with space"
mkdir -p "$OUT/bismark/alignments/logs" "$OUT/bismark/deduplicated/logs" \
    "$OUT/bismark/methylation_calls/splitting_report" "$OUT/bismark/methylation_calls/mbias" \
    "$OUT/bismark/reports" "$OUT/bismark/summary" "$SB/stubs"
printf 'align\n' > "$OUT/bismark/alignments/logs/S1_1_val_1_bismark_bt2_PE_report.txt"
printf 'split\n' > "$OUT/bismark/methylation_calls/splitting_report/S1_1_val_1_bismark_bt2_pe.deduplicated_splitting_report.txt"
printf 'mbias\n' > "$OUT/bismark/methylation_calls/mbias/S1_1_val_1_bismark_bt2_pe.deduplicated.M-bias.txt"
printf 'align\n' > "$OUT/bismark/alignments/logs/S2_1_val_1_bismark_bt2_PE_report.txt"
printf 'mbias\n' > "$OUT/bismark/methylation_calls/mbias/S2_1_val_1_bismark_bt2_pe.deduplicated.M-bias.txt"
make_stub "$SB/stubs/bismark2report" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
count=0
while IFS= read -r -d '' link; do
    target=$(readlink "$link")
    [ -e "$target" ] || { echo "DANGLING=$link|$target" >> "$STUB_LOG"; exit 1; }
    printf 'LINK=%s|%s\n' "$(basename "$link")" "$target" >> "$STUB_LOG"
    count=$((count + 1))
done < <(find . -maxdepth 1 -type l -print0)
printf 'COUNT=%s\n' "$count" >> "$STUB_LOG"
[ "$count" -eq 3 ] || { echo "BADCOUNT=$count" >> "$STUB_LOG"; exit 1; }
printf '<html>report</html>\n' > S1_1_val_1_bismark_bt2_PE_report.html
STUB
make_stub "$SB/stubs/bismark2summary" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
printf 'ARG=%s\n' "$@" >> "$STUB_LOG"
count=0
while IFS= read -r -d '' link; do
    target=$(readlink "$link")
    [ -e "$target" ] || { echo "DANGLING=$link|$target" >> "$STUB_LOG"; exit 1; }
    printf 'LINK=%s|%s\n' "$(basename "$link")" "$target" >> "$STUB_LOG"
    count=$((count + 1))
done < <(find . -maxdepth 1 -type l -print0)
printf 'COUNT=%s\n' "$count" >> "$STUB_LOG"
[ "$count" -eq 5 ] || { echo "BADCOUNT=$count" >> "$STUB_LOG"; exit 1; }
printf '<html>summary</html>\n' > bismark_summary_report.html
printf 'summary\n' > bismark_summary_report.txt
STUB
make_variant .g4-bis-space.oxoflow "out_dir=results with space"
expanded_instance bismark_report bismark_report_cohort_S1 .g4-bis-space.oxoflow \
    "$TMPDIR_TEST/g4-bis-report.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/report.log" \
    bash "$TMPDIR_TEST/g4-bis-report.sh" ) > "$TMPDIR_TEST/g4-bis-report.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-bis-report.log" >&2; fail "bismark_report failed with spaced out_dir"; }
grep -q 'COUNT=3' "$SB/report.log" \
    || fail "bismark_report did not stage all three available inputs under spaced out_dir"
grep -q 'DANGLING=' "$SB/report.log" && fail "bismark_report staged a dangling symlink"
[ -f "$OUT/bismark/reports/S1_1_val_1_bismark_bt2_PE_report.html" ] \
    || fail "bismark_report did not publish under spaced out_dir"
expanded_instance bismark_summary bismark_summary .g4-bis-space.oxoflow \
    "$TMPDIR_TEST/g4-bis-summary.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/summary.log" \
    bash "$TMPDIR_TEST/g4-bis-summary.sh" ) > "$TMPDIR_TEST/g4-bis-summary.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-bis-summary.log" >&2; fail "bismark_summary failed with spaced out_dir"; }
grep -q 'COUNT=5' "$SB/summary.log" \
    || fail "bismark_summary did not stage all five available inputs under spaced out_dir"
grep -q 'DANGLING=' "$SB/summary.log" && fail "bismark_summary staged a dangling symlink"
grep -qFx 'ARG=S1_1_val_1_bismark_bt2_pe.bam' "$SB/summary.log" \
    || fail "bismark_summary did not pass S1 BAM as one array argument"
grep -qFx 'ARG=S2_1_val_1_bismark_bt2_pe.bam' "$SB/summary.log" \
    || fail "bismark_summary did not pass S2 BAM as one array argument"
[ -f "$OUT/bismark/summary/bismark_summary_report.html" ] \
    && [ -f "$OUT/bismark/summary/bismark_summary_report.txt" ] \
    || fail "bismark_summary did not publish under spaced out_dir"

# D. bwa_mem receives each spaced read path as one exact argv token.
SB="$TMPDIR_TEST/g4-bwamem-space-sb"
OUT="$SB/results with space"
mkdir -p "$OUT/trimgalore" "$OUT/bwamem/alignments" "$SB/refs/BwaMemIndex" "$SB/stubs"
printf 'fq1\n' > "$OUT/trimgalore/S1_1_val_1.fq.gz"
printf 'fq2\n' > "$OUT/trimgalore/S1_2_val_2.fq.gz"
printf 'idx\n' > "$SB/refs/BwaMemIndex/index.amb"
make_stub "$SB/stubs/bwa" <<'STUB'
#!/usr/bin/env bash
printf 'BWA_ARG=%s\n' "$@" >> "$STUB_LOG"
printf '@HD\tVN:1.6\n@SQ\tSN:chr1\tLN:1000\n'
STUB
make_stub "$SB/stubs/samtools" <<'STUB'
#!/usr/bin/env bash
printf 'SAM_ARG=%s\n' "$@" >> "$STUB_LOG"
out=""; args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    [ "${args[$i]}" = "-o" ] && out=${args[$((i + 1))]}
done
cat > /dev/null
[ -n "$out" ] && printf 'BAM\001' > "$out"
STUB
make_variant .g4-bwamem-space.oxoflow aligner=bwamem "out_dir=results with space"
expanded_instance bwa_mem bwa_mem_cohort_S1 .g4-bwamem-space.oxoflow \
    "$TMPDIR_TEST/g4-bwamem-space.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-bwamem-space.sh" ) > "$TMPDIR_TEST/g4-bwamem-space.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-bwamem-space.log" >&2; fail "bwa_mem failed with spaced out_dir"; }
python3 - "$SB/calls.log" <<'PY' || fail "bwa_mem split spaced read paths into multiple argv tokens"
import sys
lines = open(sys.argv[1]).read().splitlines()
args = [l[len("BWA_ARG="):] for l in lines if l.startswith("BWA_ARG=")]
assert args and args[0] == "mem", args
assert args[-2:] == [
    "results with space/trimgalore/S1_1_val_1.fq.gz",
    "results with space/trimgalore/S1_2_val_2.fq.gz",
], args
assert "results" not in args and "with" not in args, args
assert "refs/BwaMemIndex/index" in args, args
sargs = [l[len("SAM_ARG="):] for l in lines if l.startswith("SAM_ARG=")]
assert sargs and "sort" in sargs, sargs
PY
[ -f "$OUT/bwamem/alignments/S1.bam" ] \
    || fail "bwa_mem did not publish under spaced out_dir"
# Mutation: revert reads arrays to space-joined strings; the read paths split
# into fragments (the exact-argv test would fail).
python3 - .g4-bwamem-space.oxoflow .g4-bwamem-space-mut.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
assert s.count('reads=("$r1" "$r2")') >= 1
s = s.replace('reads=("$r1" "$r2")', 'reads="$r1 $r2"')
assert s.count('"${reads[@]}"') >= 1, s.count('"${reads[@]}"')
s = s.replace('"${reads[@]}"', '$reads')
open(sys.argv[2], 'w').write(s)
PY
SB="$TMPDIR_TEST/g4-bwamem-space-mut-sb"
OUT="$SB/results with space"
mkdir -p "$OUT/trimgalore" "$OUT/bwamem/alignments" "$SB/refs/BwaMemIndex" "$SB/stubs"
printf 'fq1\n' > "$OUT/trimgalore/S1_1_val_1.fq.gz"
printf 'fq2\n' > "$OUT/trimgalore/S1_2_val_2.fq.gz"
printf 'idx\n' > "$SB/refs/BwaMemIndex/index.amb"
cp -R "$TMPDIR_TEST/g4-bwamem-space-sb/stubs/." "$SB/stubs/"
expanded_instance bwa_mem bwa_mem_cohort_S1 .g4-bwamem-space-mut.oxoflow \
    "$TMPDIR_TEST/g4-bwamem-space-mut.sh"
( cd "$SB" && PATH="$SB/stubs:$PATH" STUB_LOG="$SB/calls.log" \
    bash "$TMPDIR_TEST/g4-bwamem-space-mut.sh" ) > "$TMPDIR_TEST/g4-bwamem-space-mut.log" 2>&1 || true
python3 - "$SB/calls.log" <<'PY' || fail "mutation: space-joined reads did not reproduce split argv tokens"
import os, sys
lines = open(sys.argv[1]).read().splitlines()
args = [l[len("BWA_ARG="):] for l in lines if l.startswith("BWA_ARG=")]
assert ("results" in args and "with" in args) or not any("results with space" in a for a in args), args
PY

# E. cat_fastq concatenates multi-pair reads from a spaced raw_dir into a
# spaced out_dir using a quoted glob + array.
SB="$TMPDIR_TEST/g4-cat-space-sb"
RAW="$SB/raw dir"
OUT="$SB/results with space"
mkdir -p "$RAW" "$OUT"
printf 'r1a\n' > "$RAW/S1_L001_R1.fastq.gz"
printf 'r1b\n' > "$RAW/S1_L002_R1.fastq.gz"
printf 'r2a\n' > "$RAW/S1_L001_R2.fastq.gz"
printf 'r2b\n' > "$RAW/S1_L002_R2.fastq.gz"
make_variant .g4-cat-space.oxoflow "raw_dir=$RAW" "out_dir=$OUT"
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .g4-cat-space.oxoflow \
    "$TMPDIR_TEST/g4-cat-r1.sh"
expanded_instance cat_fastq_r2 cat_fastq_r2_S1 .g4-cat-space.oxoflow \
    "$TMPDIR_TEST/g4-cat-r2.sh"
( cd "$SB" && bash "$TMPDIR_TEST/g4-cat-r1.sh" ) > "$TMPDIR_TEST/g4-cat-r1.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-cat-r1.log" >&2; fail "cat_fastq_r1 failed with spaced raw_dir/out_dir"; }
( cd "$SB" && bash "$TMPDIR_TEST/g4-cat-r2.sh" ) > "$TMPDIR_TEST/g4-cat-r2.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-cat-r2.log" >&2; fail "cat_fastq_r2 failed with spaced raw_dir/out_dir"; }
printf 'r1a\nr1b\n' > "$TMPDIR_TEST/want-r1"
printf 'r2a\nr2b\n' > "$TMPDIR_TEST/want-r2"
cmp -s "$OUT/fastq/S1_R1.fastq.gz" "$TMPDIR_TEST/want-r1" \
    || fail "cat_fastq_r1 did not concatenate all spaced-input R1 fastqs in order"
cmp -s "$OUT/fastq/S1_R2.fastq.gz" "$TMPDIR_TEST/want-r2" \
    || fail "cat_fastq_r2 did not concatenate all spaced-input R2 fastqs in order"
# Mutation: unquoted $inputs cats only the first array element (the exact
# concatenation test would fail).
sed 's|cat "${inputs\[@\]}"|cat $inputs|' .g4-cat-space.oxoflow > .g4-cat-space-mut.oxoflow
if cmp -s .g4-cat-space.oxoflow .g4-cat-space-mut.oxoflow; then
    fail "cat_fastq mutation did not change the workflow"
fi
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .g4-cat-space-mut.oxoflow \
    "$TMPDIR_TEST/g4-cat-r1-mut.sh"
rm -rf "$OUT/fastq"
( cd "$SB" && bash "$TMPDIR_TEST/g4-cat-r1-mut.sh" ) > "$TMPDIR_TEST/g4-cat-r1-mut.log" 2>&1 || true
if cmp -s "$OUT/fastq/S1_R1.fastq.gz" "$TMPDIR_TEST/want-r1"; then
    fail "mutation: unquoted \$inputs unexpectedly kept the full concatenation"
fi

# F. cat_fastq exact input-group membership: sample names sharing an
# underscore prefix (S1 vs S1_extra; tumor vs tumor_rep2; Ctrl vs Ctrl_2)
# must never capture each other's lane files; Ctrl's L1_ unit also checks the
# greedy sample split (Ctrl_L1__R1 belongs to Ctrl, not a unit-less name).
SB="$TMPDIR_TEST/g4-cat-prefix-sb"
RAW="$SB/raw dir"
OUT="$SB/results with space"
mkdir -p "$RAW" "$OUT"
python3 - "$RAW" <<'PY'
import pathlib, sys
raw = pathlib.Path(sys.argv[1])
samples = {
    "S1": ["L1", "L2"],
    "S1_extra": ["L1", "L2"],
    "tumor": ["L1", "L2"],
    "tumor_rep2": ["L1", "L2"],
    "Ctrl": ["L1", "L1_"],
    "Ctrl_2": ["L1"],
}
for sample, units in samples.items():
    for unit in units:
        for mate in ("R1", "R2"):
            (raw / f"{sample}_{unit}_{mate}.fastq.gz").write_text(f"{sample}_{unit}_{mate}\n")
PY
python3 - "$RAW" "$OUT" <<'PY'
import re, sys
s = open('main.oxoflow').read()
s = re.sub(r'(?m)^raw_dir = .*$', lambda _m: f'raw_dir = "{sys.argv[1]}"', s, count=1)
s = re.sub(r'(?m)^out_dir = .*$', lambda _m: f'out_dir = "{sys.argv[2]}"', s, count=1)
old = 'samples = ["S1", "S2"]'
new = 'samples = ["S1", "S1_extra", "tumor", "tumor_rep2", "Ctrl", "Ctrl_2"]'
assert s.count(old) == 1, s.count(old)
s = s.replace(old, new, 1)
open('.g4-cat-prefix.oxoflow', 'w').write(s)
PY
for smp in S1 S1_extra tumor tumor_rep2 Ctrl Ctrl_2; do
    for mate in r1 r2; do
        rule="cat_fastq_${mate}"
        expanded_instance "$rule" "${rule}_${smp}" .g4-cat-prefix.oxoflow \
            "$TMPDIR_TEST/g4-cat-prefix-${smp}-${mate}.sh"
        ( cd "$SB" && bash "$TMPDIR_TEST/g4-cat-prefix-${smp}-${mate}.sh" ) \
            > "$TMPDIR_TEST/g4-cat-prefix-${smp}-${mate}.log" 2>&1 \
            || { cat "$TMPDIR_TEST/g4-cat-prefix-${smp}-${mate}.log" >&2; \
                 fail "cat_fastq_${mate} failed for prefix-collision sample $smp"; }
    done
done
python3 - "$OUT" <<'PY' || fail "cat_fastq prefix-collision membership failed"
import pathlib, sys
out = pathlib.Path(sys.argv[1]) / "fastq"
samples = {
    "S1": ["L1", "L2"],
    "S1_extra": ["L1", "L2"],
    "tumor": ["L1", "L2"],
    "tumor_rep2": ["L1", "L2"],
    "Ctrl": ["L1", "L1_"],
    "Ctrl_2": ["L1"],
}
for sample, units in samples.items():
    for mate in ("R1", "R2"):
        want = "".join(f"{sample}_{unit}_{mate}\n" for unit in units)
        got = (out / f"{sample}_{mate}.fastq.gz").read_text()
        assert got == want, f"{sample}_{mate}: got {got!r}, want {want!r}"
PY
# Mutation: restore the old <sample>_ prefix glob and disable the exact group
# filter; S1 then silently pulls in S1_extra's lanes (the new test catches it).
python3 - .g4-cat-prefix.oxoflow .g4-cat-prefix-mut.oxoflow <<'PY'
import sys
s = open(sys.argv[1]).read()
old_filter = 'if [ "$group" != "{sample}" ]; then'
assert s.count(old_filter) == 2, s.count(old_filter)
s = s.replace(old_filter, 'if false; then')
for mate in ("R1", "R2"):
    old_glob = f'for f in "$raw_abs/"*"_{mate}.fastq.gz"; do'
    new_glob = f'for f in "$raw_abs/{{sample}}_"*"_{mate}.fastq.gz"; do'
    assert s.count(old_glob) == 1, (mate, s.count(old_glob))
    s = s.replace(old_glob, new_glob, 1)
open(sys.argv[2], 'w').write(s)
PY
expanded_instance cat_fastq_r1 cat_fastq_r1_S1 .g4-cat-prefix-mut.oxoflow \
    "$TMPDIR_TEST/g4-cat-prefix-mut.sh"
( cd "$SB" && bash "$TMPDIR_TEST/g4-cat-prefix-mut.sh" ) \
    > "$TMPDIR_TEST/g4-cat-prefix-mut.log" 2>&1 \
    || { cat "$TMPDIR_TEST/g4-cat-prefix-mut.log" >&2; fail "mutated cat_fastq_r1 shell failed"; }
grep -q '^S1_extra_L1_R1$' "$OUT/fastq/S1_R1.fastq.gz" \
    || fail "mutation: old cat_fastq prefix glob did not mix S1_extra into S1 (test would not catch it)"
