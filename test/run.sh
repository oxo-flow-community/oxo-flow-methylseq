#!/usr/bin/env bash
# Acceptance test for oxo-flow-methylseq port.
# Usage: ./test/run.sh            (uses ./main.oxoflow)
set -euo pipefail
cd "$(dirname "$0")/.."
OXO=${OXO:-oxo-flow}

# The suite asserts `[run` plan states, but oxo-flow's freshness gate skips a
# rule when its complete output set already exists on disk. results/ is
# gitignored, so leftovers from a previous live run silently flip those
# assertions on re-runs (CI-fresh clones are unaffected) — start every suite
# from a clean slate.
rm -rf results .oxo-flow logs refs
TMPDIR_TEST=$(mktemp -d "${TMPDIR:-/tmp}/oxo-methylseq-test.XXXXXX")
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# Expanded shell for one rule (all instances), comments stripped so assertions
# match executable flags rather than explanatory comments.
expanded_to() {
    local workflow=${2:-main.oxoflow}
    local out=$3
    "$OXO" debug "$workflow" -r "$1" 2>&1 \
        | sed -n '/Shell (expanded):/,$p' \
        | sed '/^[[:space:]]*#/d' > "$out"
}

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

echo "==> validate"
"$OXO" validate main.oxoflow

echo "==> lint (warnings are acceptable, errors are not)"
"$OXO" lint main.oxoflow

echo "==> tool pins match nf-core/methylseq 5.0.0"
grep -q 'bioconda::bismark=3.6.0' envs/bismark.yaml envs/bismark_genomeprep.yaml \
    || fail "Bismark is not pinned to 3.6.0"
grep -q 'bioconda::trim-galore=2.7.0' envs/trimgalore.yaml \
    || fail "Trim Galore is not pinned to 2.7.0"
if grep -q 'trim-galore=0.6.10\|cutadapt=4.9\|pigz=2.8' envs/trimgalore.yaml; then
    fail "Trim Galore 2.7.0 env still carries the 0.6.10 cutadapt/pigz pins"
fi
grep -q 'bioconda::samtools=1.25' envs/samtools.yaml envs/samtools_faidx.yaml \
    || fail "samtools is not pinned to 1.25"
grep -q 'bioconda::samtools=1.22.1' envs/bwa.yaml \
    || fail "the BWA-MEM env must keep the upstream 1.22.1 samtools pin"
grep -q 'bioconda::picard=3.5.0' envs/picard.yaml \
    || fail "markduplicates/addorreplacereadgroups Picard is not pinned to 3.5.0"
grep -q 'bioconda::picard=3.4.0' envs/picard_targeted.yaml \
    || fail "targeted Picard rules are not pinned to the upstream 3.4.0"
grep -A1 'PICARD_MARKDUPLICATES:' main.oxoflow | grep -q 'picard: 3.5.0' \
    || fail "software-versions file does not report Picard 3.5.0 for MarkDuplicates"
grep -A1 'PICARD_COLLECTHSMETRICS:' main.oxoflow | grep -q 'picard: 3.4.0' \
    || fail "software-versions file does not report Picard 3.4.0 for CollectHsMetrics"
grep -q 'bioconda::multiqc=1.35' envs/multiqc.yaml \
    || fail "MultiQC is not pinned to 1.35"
grep -q 'bioconda::bwameth=0.2.10' envs/bwameth.yaml \
    || fail "bwameth is not pinned to 0.2.10"
grep -q '"tag": "5.0.0"' metadata.json \
    || fail "metadata.json source tag is not 5.0.0"
grep -q '"sha": "46c8b0a474ec379d4bd6b20d7f496c7d32455cc5"' metadata.json \
    || fail "metadata.json source sha is not the 5.0.0 tag"

echo "==> dry-run with default config"
# oxo-flow v0.11.0 prints the plan to stderr; capture both streams
"$OXO" dry-run main.oxoflow --samples first:1 > "$TMPDIR_TEST/default.txt" 2>&1
grep -qE "would (run|execute)" "$TMPDIR_TEST/default.txt"

echo "==> debug: expanded commands contain no literal {wildcards}"
"$OXO" debug main.oxoflow > "$TMPDIR_TEST/debug-all.txt" 2>&1 || true
# Extract only the executed shell bodies; descriptions and warnings legitimately
# contain the pattern text.
awk '
  /Shell \(expanded\):/ { sub(/^.*Shell \(expanded\):/, ""); if ($0 != "") print; f=1; next }
  /^── Rule:|^  (Description|Outputs|Dependencies):/ { f=0 }
  f { print }
' "$TMPDIR_TEST/debug-all.txt" > "$TMPDIR_TEST/debug-shells.txt"
if grep -q '{sample}' "$TMPDIR_TEST/debug-shells.txt"; then
    fail "unexpanded wildcards in debug shell output"
fi

echo "==> 5.0.0 default path: combined index + Bismark 3.6 threading"
expanded_to bismark_genomepreparation main.oxoflow "$TMPDIR_TEST/genomeprep.shell"
grep -q -- '--combined_genome' "$TMPDIR_TEST/genomeprep.shell" \
    || fail "genome preparation does not request --combined_genome"
grep -q -- '--parallel $pthreads' "$TMPDIR_TEST/genomeprep.shell" \
    || fail "genome preparation does not request --parallel"
expanded_to bismark_align main.oxoflow "$TMPDIR_TEST/align.shell"
grep -q -- '--combined_index' "$TMPDIR_TEST/align.shell" \
    || fail "Bismark alignment has no --combined_index path"
grep -q -- '-p $pthreads' "$TMPDIR_TEST/align.shell" \
    || fail "Bismark alignment has no Bowtie 2 -p threading"
if grep -q -- '--multicore' "$TMPDIR_TEST/align.shell"; then
    fail "Bismark alignment still uses the 4.x --multicore model"
fi
expanded_to bismark_deduplicate main.oxoflow "$TMPDIR_TEST/dedup.shell"
grep -q -- '--parallel $pthreads' "$TMPDIR_TEST/dedup.shell" \
    || fail "deduplicate_bismark does not request --parallel"

echo "==> 5.0.0 default path: Trim Galore 2.7.0 raw + trimmed FastQC"
expanded_to trimgalore main.oxoflow "$TMPDIR_TEST/trimgalore.shell"
grep -q -- '--fastqc_raw --fastqc' "$TMPDIR_TEST/trimgalore.shell" \
    || fail "Trim Galore does not request raw + trimmed FastQC"
grep -q -- '--fastqc_args' "$TMPDIR_TEST/trimgalore.shell" \
    || fail "Trim Galore FastQC does not receive --fastqc_args"
grep -q -- 'trimming_report.json' "$TMPDIR_TEST/trimgalore.shell" \
    || fail "Trim Galore JSON reports are not produced"
# FastQC runs inside Trim Galore in the default path (upstream 5.0.0)
if grep -qE '^  [0-9]+\. fastqc_cohort_S1 +\[run:' "$TMPDIR_TEST/default.txt"; then
    fail "standalone FastQC should not run when trimming is enabled"
fi

echo "==> 5.0.0 default path: split methylation calls + R2 auto defaults"
grep -A 6 'bismark_methylationextractor_cohort_S1 .*\[run:' "$TMPDIR_TEST/default.txt" \
    > "$TMPDIR_TEST/extractor.section" || true
grep -q 'methylation_calls/CpG_OT_' "$TMPDIR_TEST/extractor.section" \
    || fail "default extraction does not declare the split CpG_OT files"
if grep -q 'CpG_context_' "$TMPDIR_TEST/extractor.section"; then
    fail "default extraction declares merged CpG_context files"
fi
expanded_to bismark_methylationextractor main.oxoflow "$TMPDIR_TEST/extractor.shell"
grep -q -- '--ignore_r2 \$ignore_r2' "$TMPDIR_TEST/extractor.shell" \
    || fail "extraction has no --ignore_r2 path"
grep -q 'ignore_r2=2' "$TMPDIR_TEST/extractor.shell" \
    || fail "default extraction does not fall back to --ignore_r2 2"
grep -q -- '--ignore_3prime_r2 \$ignore_3prime_r2' "$TMPDIR_TEST/extractor.shell" \
    || fail "extraction has no --ignore_3prime_r2 path"
grep -q 'ignore_3prime_r2=2' "$TMPDIR_TEST/extractor.shell" \
    || fail "default extraction does not fall back to --ignore_3prime_r2 2"
if grep -q -e '--multicore' -e '--buffer_size' "$TMPDIR_TEST/extractor.shell"; then
    fail "methylation extractor still passes 4.x --multicore/--buffer_size"
fi
# an R2 end handled by Trim Galore drops the default ignore
"$OXO" dry-run main.oxoflow --samples first:1 clip_r2=5 > "$TMPDIR_TEST/clip.txt" 2>&1
grep -q 'r2_5p_handled=true' "$TMPDIR_TEST/clip.txt" \
    || fail "R2 ignore auto rule does not react to clip_r2"

echo "==> 5.0.0 --skip_fastqc: Trim Galore runs without FastQC"
"$OXO" dry-run main.oxoflow --samples first:1 skip_fastqc=true > "$TMPDIR_TEST/nofastqc.txt" 2>&1
grep -qE 'trimgalore_nofastqc_cohort_S1 +\[run:' "$TMPDIR_TEST/nofastqc.txt" \
    || fail "skip_fastqc does not select the no-FastQC Trim Galore rule"
if grep -qE 'trimgalore_cohort_S1 +\[run:' "$TMPDIR_TEST/nofastqc.txt"; then
    fail "skip_fastqc still runs the FastQC Trim Galore rule"
fi

echo "==> 5.0.0 --skip_trimming: raw reads reach Bismark, standalone FastQC runs"
"$OXO" dry-run main.oxoflow --samples first:1 skip_trimming=true > "$TMPDIR_TEST/skiptrim.txt" 2>&1
grep -qE 'fastqc_cohort_S1 +\[run:' "$TMPDIR_TEST/skiptrim.txt" \
    || fail "skip_trimming does not run the standalone FASTQC rule"
grep -qE 'bismark_align_cohort_S1 +\[run:' "$TMPDIR_TEST/skiptrim.txt" \
    || fail "skip_trimming does not run Bismark alignment"
if grep -qE 'trimgalore_cohort_S1 +\[run:' "$TMPDIR_TEST/skiptrim.txt"; then
    fail "skip_trimming still runs Trim Galore"
fi
grep -q 'test/fixtures/raw/S1_R1.fastq.gz' "$TMPDIR_TEST/skiptrim.txt" \
    || fail "skip_trimming alignment has no raw-read fallback"

echo "==> 5.0.0 --comprehensive: merged methylation-call variant"
"$OXO" dry-run main.oxoflow --samples first:1 comprehensive=true > "$TMPDIR_TEST/comp.txt" 2>&1
grep -qE 'bismark_methylationextractor_comprehensive_cohort_S1 +\[run:' "$TMPDIR_TEST/comp.txt" \
    || fail "comprehensive=true does not select the merged-call rule"
if grep -qE 'bismark_methylationextractor_cohort_S1 +\[run:' "$TMPDIR_TEST/comp.txt"; then
    fail "comprehensive=true still runs the split-call rule"
fi
grep -A 6 'bismark_methylationextractor_comprehensive_cohort_S1 .*\[run:' "$TMPDIR_TEST/comp.txt" \
    > "$TMPDIR_TEST/comp-extractor.section" || true
grep -q 'CpG_context_' "$TMPDIR_TEST/comp-extractor.section" \
    || fail "comprehensive=true does not declare merged CpG output"
if grep -q 'methylation_calls/CpG_OT_' "$TMPDIR_TEST/comp-extractor.section"; then
    fail "comprehensive=true also declares split CpG_OT files"
fi

echo "==> 5.0.0 bwameth branch: task-local reference + Picard metrics naming"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwameth > "$TMPDIR_TEST/bwameth.txt" 2>&1
grep -q 'bwameth_ref' "$TMPDIR_TEST/bwameth.txt" \
    || fail "bwameth alignment does not build the task-local reference dir"
expanded_to bwameth_align main.oxoflow "$TMPDIR_TEST/bwameth.shell"
grep -q -- '--reference "bwameth_ref/\$fa"' "$TMPDIR_TEST/bwameth.shell" \
    || fail "bwameth alignment does not read the task-local reference"
if grep -q 'ln -sf "$PWD".*refs/BwamethIndex' "$TMPDIR_TEST/bwameth.shell"; then
    fail "bwameth alignment still writes into the shared index"
fi
grep -q 'markdup.sorted.metrics.txt' "$TMPDIR_TEST/bwameth.txt" \
    || fail "Picard MarkDuplicates metrics do not use the 5.0.0 .metrics.txt name"
if grep -q 'MarkDuplicates.metrics.txt' "$TMPDIR_TEST/bwameth.txt"; then
    fail "Picard MarkDuplicates still uses the 4.x metrics file name"
fi

echo "==> config_guard: removed and incompatible keys fail fast"
# undeclared keys are ignored by the engine (with a warning) — document that
"$OXO" dry-run main.oxoflow --samples first:1 definitely_not_a_key=1 > "$TMPDIR_TEST/unknown-key.txt" 2>&1
grep -q 'not a declared \[config\] key' "$TMPDIR_TEST/unknown-key.txt" \
    || fail "engine no longer warns about undeclared config keys"
grep -q 'Plan:' "$TMPDIR_TEST/unknown-key.txt" \
    || fail "an undeclared key unexpectedly stopped the plan"
# the slamseq tombstone and invalid 5.0.0 combinations are rejected
for bad in "slamseq=true" "combined_index=true local_alignment=true" "combined_index=true aligner=bwameth" "local_alignment=true relax_mismatches=true"; do
    # shellcheck disable=SC2086
    "$OXO" dry-run main.oxoflow --samples first:1 $bad > "$TMPDIR_TEST/guard-dry.txt" 2>&1
    grep -qE 'config_guard +\[run:' "$TMPDIR_TEST/guard-dry.txt" \
        || fail "config_guard was not selected for: $bad"
done
# and a real run fails before doing any work
rm -rf .oxo-flow
if "$OXO" run main.oxoflow --samples first:1 -t config_guard slamseq=true > "$TMPDIR_TEST/guard-run.txt" 2>&1; then
    fail "slamseq=true did not fail fast"
fi
grep -q 'slamseq was removed' "$TMPDIR_TEST/guard-run.txt" \
    || fail "slamseq guard did not explain the removal"
rm -rf .oxo-flow
if "$OXO" run main.oxoflow --samples first:1 -t config_guard combined_index=true local_alignment=true > "$TMPDIR_TEST/guard-run2.txt" 2>&1; then
    fail "combined_index=true + local_alignment did not fail fast"
fi
grep -q 'combined_index = true cannot be combined with local_alignment' "$TMPDIR_TEST/guard-run2.txt" \
    || fail "combined_index guard did not explain the conflict"
rm -rf .oxo-flow

echo "==> coverage2cytosine: Bismark 3.6.0 report names"
"$OXO" dry-run main.oxoflow --samples first:1 cytosine_report=true > "$TMPDIR_TEST/cyt.txt" 2>&1
grep -A 8 'bismark_coverage2cytosine_cohort_S1 .*\[run:' "$TMPDIR_TEST/cyt.txt" \
    > "$TMPDIR_TEST/cyt.section" || true
grep -q 'CpG_report.txt.gz' "$TMPDIR_TEST/cyt.section" \
    || fail "cytosine_report does not declare the 3.6.0 CpG_report.txt.gz output"
if grep -q 'coverage/{sample}.cov.gz\|/S1.cov.gz' "$TMPDIR_TEST/cyt.section"; then
    fail "cytosine_report still declares a CpG .cov.gz that Bismark 3.6.0 does not write"
fi
"$OXO" dry-run main.oxoflow --samples first:1 nomeseq=true > "$TMPDIR_TEST/nome.txt" 2>&1
grep -A 10 'bismark_coverage2cytosine_nomeseq_cohort_S1 .*\[run:' "$TMPDIR_TEST/nome.txt" \
    > "$TMPDIR_TEST/nome.section" || true
grep -q 'NOMe.CpG_report.txt.gz' "$TMPDIR_TEST/nome.section" \
    || fail "nomeseq does not declare the NOMe.CpG report"
grep -q 'NOMe.GpC.cov.gz' "$TMPDIR_TEST/nome.section" \
    || fail "nomeseq does not declare the NOMe.GpC coverage"

echo "==> absolute fasta and out_dir paths"
FASTA_ABS="$PWD/test/fixtures/refs/genome.fa"
OUT_ABS="$PWD/abs-results"
"$OXO" dry-run main.oxoflow --samples first:1 "fasta=$FASTA_ABS" "out_dir=$OUT_ABS" > "$TMPDIR_TEST/abs.txt" 2>&1
grep -q 'case "'"$FASTA_ABS"'" in' "$TMPDIR_TEST/abs.txt" \
    || fail "genome preparation has no absolute-path case for fasta"
grep -q 'fasta_abs="'"$FASTA_ABS"'"' "$TMPDIR_TEST/abs.txt" \
    || fail "genome preparation does not use the absolute fasta path"
if grep -qF 'ln -sf "$PWD"/'"$FASTA_ABS" "$TMPDIR_TEST/abs.txt"; then
    fail "genome preparation still prefixes an absolute fasta with \$PWD"
fi
grep -q 'out_dir_abs="'"$OUT_ABS"'"' "$TMPDIR_TEST/abs.txt" \
    || fail "MultiQC has no absolute out_dir case"
grep -q 'case "\$f" in' "$TMPDIR_TEST/abs.txt" \
    || fail "report/MultiQC staging has no absolute input-path case"
# absolute cleanup must be relative-deletion based (engine safety guard)
grep -qF '(cd '"$OUT_ABS"'/multiqc/bismark && rm -rf multiqc_data)' "$TMPDIR_TEST/abs.txt" \
    || fail "MultiQC does not clean its absolute data dir with a relative deletion"
if grep -qF 'rm -rf '"$OUT_ABS" "$TMPDIR_TEST/abs.txt"; then
    fail "an absolute recursive deletion is still present"
fi
"$OXO" dry-run main.oxoflow --samples first:1 "out_dir=$OUT_ABS" run_qualimap=true > "$TMPDIR_TEST/abs-qual.txt" 2>&1
grep -qF '(cd '"$OUT_ABS"'/bismark/qualimap/bamqc && rm -rf S1)' "$TMPDIR_TEST/abs-qual.txt" \
    || fail "qualimap does not clean its absolute output dir with a relative deletion"

echo "==> single-end mode: engine metadata capability probe"
# Metadata binding ({meta.*} + [workflow] metadata_file) landed in the engine
# after the 0.16.0 release. Old engines render the placeholder literally in
# the dry-run plan; the resolved engine bakes the metadata row in. The
# single-end dry-run below needs the resolved engine, so skip it otherwise.
"$OXO" dry-run test/fixtures/metaprobe/probe.oxoflow > "$TMPDIR_TEST/metaprobe.txt" 2>&1
if grep -q '{meta\.' "$TMPDIR_TEST/metaprobe.txt"; then
    echo "SKIP single-end test (engine does not resolve {meta.*}; needs oxo-flow >= 0.17.0)"
else
    echo "==> single-end mode dry-run (metadata_file + single_end_mode = true, sample S3)"
    # Materialize the single-end configuration: the default file keeps both
    # switches off so every sample stays paired-end.
    sed -e 's|^# metadata_file = "metadata/samples.tsv"|metadata_file = "metadata/samples.tsv"|' \
        -e 's/^single_end_mode = false$/single_end_mode = true/' \
        main.oxoflow > .se-tmp.oxoflow
    trap 'rm -f .se-tmp.oxoflow; rm -rf "$TMPDIR_TEST"' EXIT
    "$OXO" dry-run .se-tmp.oxoflow --samples @test/fixtures/samples_se.tsv > "$TMPDIR_TEST/sedry.txt" 2>&1
    grep -qE "would (run|execute)" "$TMPDIR_TEST/sedry.txt"
    # the single-end chain runs for S3 ...
    for se_rule in trimgalore_se bismark_align_se bismark_deduplicate_se bismark_methylationextractor_se bismark_report_se; do
        grep -qE "${se_rule}_cohort_S3 +\[run:" "$TMPDIR_TEST/sedry.txt"
    done
    # ... with the 5.0.0 raw + trimmed FastQC reports and JSON logs ...
    grep -q -- '--fastqc_raw --fastqc' "$TMPDIR_TEST/sedry.txt" \
        || fail "single-end Trim Galore does not request raw + trimmed FastQC"
    grep -q -- 'S3.fastq.gz_trimming_report.json' "$TMPDIR_TEST/sedry.txt" \
        || fail "single-end Trim Galore JSON reports are not produced"
    grep -q -- 'S3_raw_fastqc.html' "$TMPDIR_TEST/sedry.txt" \
        || fail "single-end raw FastQC output is not written"
    # ... and the paired-end chain stays off. Since engine 0.17.0 (#293/#239)
    # when-false instances are pruned from the plan instead of being listed
    # with [skip: when condition false], so assert they never run.
    for pe_rule in fastqc trimgalore bismark_align bismark_deduplicate bismark_methylationextractor bismark_report; do
        if grep -qE "${pe_rule}_cohort_S3 +\[run:" "$TMPDIR_TEST/sedry.txt"; then
            echo "FAIL: ${pe_rule}_cohort_S3 should not run in single-end mode"; exit 1
        fi
    done
fi

echo "PASS"
