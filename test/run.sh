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
        | awk '
            /Shell \(expanded\):/ { sub(/^.*Shell \(expanded\): */, ""); if ($0 != "") print; f = 1; next }
            /^── Rule:/ { f = 0 }
            /^  (Description|Outputs|Dependencies):/ { f = 0 }
            f { print }
          ' \
        | sed '/^[[:space:]]*#/d' > "$out"
}

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

assert_runs() {
    # A rule may be a singleton (no {sample}) or a cohort instance.
    grep -qE "(^|[[:space:]])$2(_cohort_S1)? +\[run:" "$1" \
        || fail "$3"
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
python3 - <<'PY' || fail "metadata scope does not equal the actual rule names / rule_count"
import json, re, sys
meta = json.load(open("metadata.json"))
text = open("main.oxoflow").read()
rules = re.findall(r'(?m)^name = "([^"]+)"', text)
# The first two name= entries are [workflow] and [[sample_groups]].
rules = [r for r in rules if r not in ("oxo-flow-methylseq", "cohort")]
if sorted(meta["scope"]) != sorted(rules):
    missing = sorted(set(rules) - set(meta["scope"]))
    extra = sorted(set(meta["scope"]) - set(rules))
    print("scope missing:", missing, "scope extra:", extra, file=sys.stderr)
    sys.exit(1)
if meta["rule_count"] != len(rules):
    print("rule_count", meta["rule_count"], "!= actual", len(rules), file=sys.stderr)
    sys.exit(1)
PY
grep -q 'bioconda::bwa-mem3=0.18.0' envs/bwamem3.yaml envs/bwamem3_index.yaml envs/bismark.yaml \
    || fail "bwa-mem3 is not pinned to 0.18.0"
grep -q 'bioconda::dupblaster=0.3.1' envs/dupblaster.yaml \
    || fail "dupblaster is not pinned to 0.3.1"
grep -q 'bioconda::fg-mako=0.1.8' envs/mako.yaml \
    || fail "mako is not pinned to 0.1.8"
grep -q 'bioconda::rastair=2.2.0' envs/rastair2.yaml \
    || fail "rastair 2 is not pinned to 2.2.0"
grep -q 'bioconda::bcftools=1.25' envs/bcftools.yaml \
    || fail "bcftools is not pinned to 1.25"
grep -q 'conda-forge::gawk=5.3.1' envs/methylation_summary.yaml \
    || fail "the rastair2 summary gawk is not pinned to 5.3.1"
grep -q 'bioconda::riker=0.5.0' envs/riker.yaml \
    || fail "riker is not pinned to 0.5.0"
grep -q 'bioconda::methurator=2.2.0' envs/methurator.yaml \
    || fail "methurator is not pinned to 2.2.0"
grep -q 'bioconda::methylsieve=0.3.0' envs/methylsieve.yaml \
    || fail "methylsieve is not pinned to 0.3.0"
grep -q 'bioconda::samtools=1.25' envs/methylsieve.yaml \
    || fail "the methylsieve region env does not pin samtools 1.25"
grep -q 'bioconda::fgumi=0.9.0' envs/fgumi.yaml envs/fgumi_runall.yaml \
    || fail "fgumi is not pinned to 0.9.0"
grep -q 'bioconda::bwa-mem3=0.18.0' envs/fgumi_runall.yaml \
    || fail "the fgumi runall env does not pin bwa-mem3 0.18.0"
grep -q 'conda-forge::gzip=1.14' envs/fgumi.yaml \
    || fail "the fgumi fastq gzip is not pinned to 1.14"
for entry in BWAMEM3_INDEX BWAMEM3_MEM DUPBLASTER MAKO RASTAIR2_MBIAS RASTAIR2_CALL RASTAIR2_SUMMARY BCFTOOLS_STATS \
    RIKER_MULTI METHURATOR_GTESTIMATOR METHYLSIEVE FGUMI_RUNALL FGUMI_DEDUP METHYLATION_SUMMARY; do
    grep -q "^$entry:" main.oxoflow || fail "software-versions file has no $entry entry"
done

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

echo "==> every rule's expanded shell is valid bash"
for rule_name in $(awk '/^\[\[rules\]\]/{f=1;next} f&&/^name = /{gsub(/name = "|"/,""); print; f=0}' main.oxoflow); do
    # input_groups-only rules (cat_fastq_*) are not expanded by debug on a
    # clean tree; skip them rather than failing the check.
    expanded_to "$rule_name" main.oxoflow "$TMPDIR_TEST/rule-shell.sh" || true
    if [ -s "$TMPDIR_TEST/rule-shell.sh" ] && ! bash -n "$TMPDIR_TEST/rule-shell.sh" 2> "$TMPDIR_TEST/rule-shell.err"; then
        cat "$TMPDIR_TEST/rule-shell.err" >&2
        fail "rule '$rule_name' expands to invalid bash"
    fi
done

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

echo "==> Phase 2: new config_guard checks"
guard_run() {
    local name=$1 expected=$2
    shift 2
    rm -rf .oxo-flow
    if "$OXO" run main.oxoflow --samples first:1 -t config_guard "$@" > "$TMPDIR_TEST/guard-$name.txt" 2>&1; then
        fail "config_guard did not reject: $name"
    fi
    grep -q "$expected" "$TMPDIR_TEST/guard-$name.txt" \
        || { cat "$TMPDIR_TEST/guard-$name.txt" >&2; fail "config_guard rejection for $name does not explain: $expected"; }
}
guard_run taps5base 'taps and --illumina_5base' taps=true illumina_5base=true
guard_run hisat5base 'not supported with aligner = bismark_hisat' aligner=bismark_hisat taps=true
guard_run b3pbat 'only supports directional libraries' aligner=bwamem3 pbat=true
guard_run dedupbad 'needs aligner = bwamem3' aligner=bwameth dedup_tool=dupblaster
guard_run r2license 'accept_rastair2_license' aligner=bwamem3 taps=true taps_caller=rastair2
guard_run combined5 '5-Base/TAPS mode aligns with bwa-mem3' aligner=bismark taps=true combined_index=true
guard_run trimbad 'four comma-separated whole numbers' aligner=bwamem3 taps=true trim_OT=1,2
guard_run mlbad 'rastair2_ml_threshold must be a number' aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_ml_threshold=abc
guard_run mlrange 'rastair2_ml_threshold must be a number' aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_ml_threshold=1.5
guard_run panels 'multi-panel targeted sequencing' run_targeted_sequencing=true target_regions_file=a.bed,b.bed
guard_run nofile 'target_regions_file must be specified' run_targeted_sequencing=true
# the license gate accepts an explicit acceptance
rm -rf .oxo-flow
"$OXO" run main.oxoflow --samples first:1 -t config_guard aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true > "$TMPDIR_TEST/guard-r2ok.txt" 2>&1 \
    || fail "config_guard rejected an accepted rastair2 license"
grep -q 'free for non-commercial research use only' "$TMPDIR_TEST/guard-r2ok.txt" \
    || fail "config_guard did not print the rastair2 license notice"

echo "==> Phase 2: bwa-mem3 index/align/dedup branches"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 > "$TMPDIR_TEST/bwamem3.txt" 2>&1
for rule in bwamem3_index bwamem3_align_unsorted dupblaster mako methyldackel_extract_bwamem3 methyldackel_mbias_bwamem3 samtools_flagstat_bwamem3 samtools_stats_bwamem3 samtools_idxstats_bwamem3 multiqc_bwamem3; do
    assert_runs "$TMPDIR_TEST/bwamem3.txt" "$rule" "bwamem3 default branch does not run $rule"
done
if grep -qE 'picard_markduplicates_bwamem3_cohort_S1 +\[run:' "$TMPDIR_TEST/bwamem3.txt"; then
    fail "bwamem3 default branch runs Picard MarkDuplicates (dupblaster is the default)"
fi
# bwa-mem3 alignment command: --meth, fixed batch size, read group, plain index
make_variant() {
    local out=$1
    shift
    cp main.oxoflow "$out"
    for pair in "$@"; do
        local key=${pair%%=*}
        local val=${pair#*=}
        sed -E "s|^$key = .*|$key = \"$val\"|" "$out" > "$out.tmp"
        mv "$out.tmp" "$out"
    done
}
trap 'rm -f .phase2-*.oxoflow .phase3-*.oxoflow .se-tmp.oxoflow; rm -rf "$TMPDIR_TEST"' EXIT
make_variant .phase2-b3.oxoflow aligner=bwamem3
expanded_to bwamem3_align_unsorted .phase2-b3.oxoflow "$TMPDIR_TEST/b3-align.shell"
grep -q 'meth="--meth"' "$TMPDIR_TEST/b3-align.shell" \
    || fail "bwa-mem3 alignment does not pass --meth"
grep -q -- '-K 150000000' "$TMPDIR_TEST/b3-align.shell" \
    || fail "bwa-mem3 alignment does not fix the batch size"
grep -q "ID:%s" "$TMPDIR_TEST/b3-align.shell" \
    || fail "bwa-mem3 alignment does not add the read group"
grep -q 'output-fmt-option level=1' "$TMPDIR_TEST/b3-align.shell" \
    || fail "dupblaster-path bwa-mem3 alignment is not lightly compressed"
grep -q '\[ "false" = "true" \]' "$TMPDIR_TEST/b3-align.shell" \
    || fail "plain bwa-mem3 alignment does not select bare --meth"
make_variant .phase2-b3taps.oxoflow aligner=bwamem3 taps=true
expanded_to bwamem3_align_unsorted .phase2-b3taps.oxoflow "$TMPDIR_TEST/b3taps-align.shell"
grep -q '\[ "true" = "true" \]' "$TMPDIR_TEST/b3taps-align.shell" \
    || fail "TAPS bwa-mem3 alignment does not select --meth=taps"
# Picard dedup path
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 dedup_tool=picard > "$TMPDIR_TEST/b3picard.txt" 2>&1
grep -qE 'bwamem3_align_sorted_cohort_S1 +\[run:' "$TMPDIR_TEST/b3picard.txt" \
    || fail "dedup_tool = picard does not sort the bwa-mem3 alignment"
grep -qE 'picard_markduplicates_bwamem3_cohort_S1 +\[run:' "$TMPDIR_TEST/b3picard.txt" \
    || fail "dedup_tool = picard does not run Picard MarkDuplicates"
if grep -qE 'dupblaster_cohort_S1 +\[run:' "$TMPDIR_TEST/b3picard.txt"; then
    fail "dedup_tool = picard still runs dupblaster"
fi
# skip_deduplication uses the sorted alignment downstream
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 skip_deduplication=true > "$TMPDIR_TEST/b3nodedup.txt" 2>&1
grep -qE 'bwamem3_align_sorted_cohort_S1 +\[run:' "$TMPDIR_TEST/b3nodedup.txt" \
    || fail "skip_deduplication does not use the sorted bwa-mem3 alignment"
if grep -qE 'mako_cohort_S1 +\[run:' "$TMPDIR_TEST/b3nodedup.txt"; then
    fail "skip_deduplication still runs mako"
fi
# a prebuilt bwa-mem3 index selects the staging rule instead of the build
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 bwamem3_index=prebuilt-index > "$TMPDIR_TEST/b3prebuilt.txt" 2>&1
grep -qE 'bwamem3_untar +\[run:' "$TMPDIR_TEST/b3prebuilt.txt" \
    || fail "bwamem3_index does not select the prebuilt-index rule"
if grep -qE 'bwamem3_index +\[run:' "$TMPDIR_TEST/b3prebuilt.txt"; then
    fail "bwamem3_index still builds an index when one is supplied"
fi

echo "==> Phase 2: Bismark 5-Base/TAPS mode"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bismark taps=true > "$TMPDIR_TEST/bis5.txt" 2>&1
for rule in bwamem3_index bismark_align_5base bismark_deduplicate bismark_methylationextractor samtools_faidx; do
    assert_runs "$TMPDIR_TEST/bis5.txt" "$rule" "Bismark 5-Base/TAPS mode does not run $rule"
done
if grep -qE 'bismark_genomepreparation .*\[run:' "$TMPDIR_TEST/bis5.txt"; then
    fail "Bismark 5-Base/TAPS mode still builds a Bismark index"
fi
make_variant .phase2-bis5.oxoflow aligner=bismark taps=true cytosine_report=true
expanded_to bismark_align_5base .phase2-bis5.oxoflow "$TMPDIR_TEST/bis5-align.shell"
grep -q -- '--taps --bwamem3' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode does not pass --taps --bwamem3"
grep -q -- '--five_base_index' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode has no --five_base_index"
grep -q -- '--genome refs/FastaRef' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode does not align against the FASTA"
grep -q 'bismark_bwamem3_pe.bam' "$TMPDIR_TEST/bis5-align.shell" \
    || fail "Bismark 5-Base/TAPS mode does not rename the bwa-mem3 outputs"
make_variant .phase2-bis5q.oxoflow aligner=bismark illumina_5base=true five_base_baseq=20
expanded_to bismark_align_5base .phase2-bis5q.oxoflow "$TMPDIR_TEST/bis5q-align.shell"
grep -q -- '--illumina_5base --bwamem3' "$TMPDIR_TEST/bis5q-align.shell" \
    || fail "Illumina 5-Base mode does not pass --illumina_5base --bwamem3"
grep -q -- '--five_base_baseq 20' "$TMPDIR_TEST/bis5q-align.shell" \
    || fail "Illumina 5-Base mode does not pass --five_base_baseq"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bismark taps=true cytosine_report=true > "$TMPDIR_TEST/bis5cyt.txt" 2>&1
grep -qE 'bismark_coverage2cytosine_5base_cohort_S1 +\[run:' "$TMPDIR_TEST/bis5cyt.txt" \
    || fail "5-Base/TAPS cytosine_report does not use the FASTA-genome coverage2cytosine"
if grep -qE 'bismark_coverage2cytosine_cohort_S1 +\[run:' "$TMPDIR_TEST/bis5cyt.txt"; then
    fail "5-Base/TAPS cytosine_report still uses the Bismark-index rule"
fi
expanded_to bismark_coverage2cytosine_5base .phase2-bis5.oxoflow "$TMPDIR_TEST/bis5cyt.shell"
# the expanded command must use the FASTA folder as the genome
grep -q -- '--genome refs/FastaRef' "$TMPDIR_TEST/bis5cyt.shell" \
    || fail "5-Base coverage2cytosine does not use refs/FastaRef"

echo "==> Phase 2: rastair 2 license, calling options and trim overrides"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true > "$TMPDIR_TEST/r2.txt" 2>&1
for rule in rastair2_mbias_bwamem3 rastair2_call bcftools_stats rastair2_summary; do
    assert_runs "$TMPDIR_TEST/r2.txt" "$rule" "rastair2 branch does not run $rule"
done
if grep -qE 'rastair_call_bwamem3_cohort_S1 +\[run:' "$TMPDIR_TEST/r2.txt"; then
    fail "rastair2 branch still runs the rastair 0.8 caller"
fi
make_variant .phase2-r2.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true
expanded_to rastair2_call .phase2-r2.oxoflow "$TMPDIR_TEST/r2-call.shell"
grep -q -- '--cpgs-only' "$TMPDIR_TEST/r2-call.shell" \
    || fail "rastair2 call does not keep CpG-only calls by default"
grep -q -- '--fasta-file refs/FastaRef/reference.fa' "$TMPDIR_TEST/r2-call.shell" \
    || fail "rastair2 call has no FASTA"
grep -q 'unpaired="--unpaired"' "$TMPDIR_TEST/r2-call.shell" \
    || fail "rastair2 call has no --unpaired path"
make_variant .phase2-r2noml.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_no_ml=true
expanded_to rastair2_call .phase2-r2noml.oxoflow "$TMPDIR_TEST/r2noml.shell"
grep -q 'if \[ "true" = "true" \]; then' "$TMPDIR_TEST/r2noml.shell" \
    || fail "rastair2_no_ml does not select --no-ml"
make_variant .phase2-r2ml.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_ml_threshold=0.7
expanded_to rastair2_call .phase2-r2ml.oxoflow "$TMPDIR_TEST/r2ml.shell"
grep -q -- '--ml 0.7' "$TMPDIR_TEST/r2ml.shell" \
    || fail "rastair2_ml_threshold does not select --ml"
make_variant .phase2-r2all.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_all_sites=true
expanded_to rastair2_call .phase2-r2all.oxoflow "$TMPDIR_TEST/r2all.shell"
grep -q '\[ "true" = "true" \] && cpgs=""' "$TMPDIR_TEST/r2all.shell" \
    || fail "rastair2_all_sites does not drop --cpgs-only"
# trim_OT/trim_OB replace the M-bias estimate for both callers
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true trim_OT=0,0,10,0 trim_OB=0,0,3,0 > "$TMPDIR_TEST/r2trim.txt" 2>&1
if grep -qE 'rastair2_mbias_bwamem3_cohort_S1 +\[run:' "$TMPDIR_TEST/r2trim.txt"; then
    fail "trim_OT/trim_OB still run rastair2 mbias"
fi
grep -qE 'rastair2_call_cohort_S1 +\[run:' "$TMPDIR_TEST/r2trim.txt" \
    || fail "trim_OT/trim_OB do not run rastair2 call"
make_variant .phase2-r2trim.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true trim_OT=0,0,10,0 trim_OB=0,0,3,0
expanded_to rastair2_call .phase2-r2trim.oxoflow "$TMPDIR_TEST/r2trim.shell"
grep -q 'trim_OT="0,0,10,0"; trim_OB="0,0,3,0"' "$TMPDIR_TEST/r2trim.shell" \
    || fail "rastair2 call does not use the explicit trim_OT/trim_OB values"
make_variant .phase2-r2region.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true rastair2_mbias_region=chr1:1-500
expanded_to rastair2_mbias_bwamem3 .phase2-r2region.oxoflow "$TMPDIR_TEST/r2region.shell"
grep -q 'region="chr1:1-500"' "$TMPDIR_TEST/r2region.shell" \
    || fail "rastair2_mbias_region does not reach rastair per-read"
grep -q -- '--bed "$scratch/per_read.bed.gz"' "$TMPDIR_TEST/r2region.shell" \
    || fail "rastair2 mbias does not run in its per-sample scratch directory"
[ "$(grep -c 'bin/select_mbias_cutoffs.sh' main.oxoflow)" -eq 3 ] \
    || fail "not every rastair2 mbias rule uses the shared cutoffs selector"

echo "==> Phase 2: rastair2 M-bias cutoffs selection (longest contig, non-empty)"
mkdir -p "$TMPDIR_TEST/mbias"
printf 'chr1\t1000\nchr2\t5000\nchrM\t16000\n' > "$TMPDIR_TEST/mbias/reference.fa.fai"
printf '1,2,3,4\n5,6,7,8\n' > "$TMPDIR_TEST/mbias/chr1_cutoffs.txt"
printf '9,10,11,12\n13,14,15,16\n' > "$TMPDIR_TEST/mbias/chr2_cutoffs.txt"
printf '17,18,19,20\n21,22,23,24\n' > "$TMPDIR_TEST/mbias/chrM_cutoffs.txt"
bin/select_mbias_cutoffs.sh S1 "$TMPDIR_TEST/mbias/reference.fa.fai" \
    "$TMPDIR_TEST/mbias/out.txt" "$TMPDIR_TEST/mbias"/*_cutoffs.txt
[ -s "$TMPDIR_TEST/mbias/out.txt" ] \
    || fail "mbias cutoffs selection wrote an empty file"
[ "$(cat "$TMPDIR_TEST/mbias/out.txt")" = "$(cat "$TMPDIR_TEST/mbias/chrM_cutoffs.txt")" ] \
    || fail "mbias cutoffs selection did not choose the longest contig"
# sample-prefixed names are accepted too
mkdir -p "$TMPDIR_TEST/mbias/prefixed"
printf '1,2,3,4\n5,6,7,8\n' > "$TMPDIR_TEST/mbias/prefixed/S1.chr1_cutoffs.txt"
bin/select_mbias_cutoffs.sh S1 "$TMPDIR_TEST/mbias/reference.fa.fai" \
    "$TMPDIR_TEST/mbias/prefixed/out.txt" "$TMPDIR_TEST/mbias/prefixed"/*_cutoffs.txt
[ "$(cat "$TMPDIR_TEST/mbias/prefixed/out.txt")" = "$(cat "$TMPDIR_TEST/mbias/prefixed/S1.chr1_cutoffs.txt")" ] \
    || fail "mbias cutoffs selection does not accept sample-prefixed cutoffs files"
# no estimate: the call must still run, with an empty cutoffs file
mkdir -p "$TMPDIR_TEST/mbias/empty"
bin/select_mbias_cutoffs.sh S1 "$TMPDIR_TEST/mbias/reference.fa.fai" \
    "$TMPDIR_TEST/mbias/empty/out.txt" "$TMPDIR_TEST/mbias/empty"/*_cutoffs.txt
[ -f "$TMPDIR_TEST/mbias/empty/out.txt" ] && [ ! -s "$TMPDIR_TEST/mbias/empty/out.txt" ] \
    || fail "mbias cutoffs selection without cutoffs did not write an empty file"
# rastair 0.8 with explicit trims
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true trim_OT=2,0,2,0 > "$TMPDIR_TEST/r8trim.txt" 2>&1
if grep -qE 'rastair_mbias_bwamem3_cohort_S1 +\[run:' "$TMPDIR_TEST/r8trim.txt"; then
    fail "trim_OT still runs rastair 0.8 mbias"
fi
if grep -qE 'rastair_mbiasparser_cohort_S1 +\[run:' "$TMPDIR_TEST/r8trim.txt"; then
    fail "trim_OT still runs the rastair 0.8 mbias parser"
fi
grep -qE 'rastair_call_bwamem3_cohort_S1 +\[run:' "$TMPDIR_TEST/r8trim.txt" \
    || fail "trim_OT does not run the rastair 0.8 call"
make_variant .phase2-r8trim.oxoflow aligner=bwamem3 taps=true trim_OT=2,0,2,0
expanded_to rastair_call_bwamem3 .phase2-r8trim.oxoflow "$TMPDIR_TEST/r8trim.shell"
grep -q 'trim_OT="2,0,2,0"; trim_OB=""' "$TMPDIR_TEST/r8trim.shell" \
    || fail "rastair 0.8 call does not use the explicit trim_OT value"

echo "==> Phase 2: 5.0.0 targeted filters and targeted TAPS"
"$OXO" dry-run main.oxoflow --samples first:1 run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true > "$TMPDIR_TEST/target.txt" 2>&1
for rule in widen_targets_cpg bedtools_intersect filter_cov_targets picard_collecthsmetrics; do
    assert_runs "$TMPDIR_TEST/target.txt" "$rule" "targeted bismark branch does not run $rule"
done
make_variant .phase2-target.oxoflow run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
expanded_to widen_targets_cpg .phase2-target.oxoflow "$TMPDIR_TEST/widen.shell"
grep -q -- 'bin/widen_targets_cpg.sh' "$TMPDIR_TEST/widen.shell" \
    || fail "targets are not widened with the vendored widen_targets_cpg.sh"
expanded_to filter_cov_targets .phase2-target.oxoflow "$TMPDIR_TEST/cov.shell"
grep -q -- 'cut -f 4-' "$TMPDIR_TEST/cov.shell" \
    || fail "Bismark coverage is not filtered with the 5.0.0 FILTER_COV_TARGETS logic"
grep -q -- '.targeted.cov' "$TMPDIR_TEST/cov.shell" \
    || fail "Bismark coverage gets no *.targeted.cov"
expanded_to bedtools_intersect .phase2-target.oxoflow "$TMPDIR_TEST/bed.shell"
grep -q -- 'bedtools intersect -header -a stdin -b' "$TMPDIR_TEST/bed.shell" \
    || fail "the bedGraph filter is not the 5.0.0 header-preserving intersect"
# bwameth all contexts filters each context against the widened targets
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwameth all_contexts=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed > "$TMPDIR_TEST/targetctx.txt" 2>&1
for rule in bedtools_intersect_bwameth bedtools_intersect_bwameth_chg bedtools_intersect_bwameth_chh; do
    assert_runs "$TMPDIR_TEST/targetctx.txt" "$rule" "bwameth all_contexts targeted branch does not run $rule"
done
# targeted TAPS filters the caller output and skips the CpG widening
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true > "$TMPDIR_TEST/targettaps.txt" 2>&1
for rule in bedtools_intersect_rastair2 picard_collecthsmetrics_bwamem3; do
    assert_runs "$TMPDIR_TEST/targettaps.txt" "$rule" "targeted TAPS branch does not run $rule"
done
if grep -qE 'widen_targets_cpg_cohort_S1 +\[run:' "$TMPDIR_TEST/targettaps.txt"; then
    fail "targeted TAPS still widens targets (rastair calls carry their strand)"
fi
make_variant .phase2-targettaps.oxoflow aligner=bwamem3 taps=true taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
expanded_to bedtools_intersect_rastair2 .phase2-targettaps.oxoflow "$TMPDIR_TEST/rastair2target.shell"
grep -q -- '.targeted.bed' "$TMPDIR_TEST/rastair2target.shell" \
    || fail "targeted rastair2 calls are not written to *.targeted.bed"

echo "==> Phase 3: riker multi"
"$OXO" dry-run main.oxoflow --samples first:1 run_riker=true > "$TMPDIR_TEST/riker.txt" 2>&1
assert_runs "$TMPDIR_TEST/riker.txt" riker_multi "run_riker does not run riker_multi"
grep -q 'results/riker/S1.alignment-metrics.txt' "$TMPDIR_TEST/riker.txt" \
    || fail "run_riker does not declare the alignment metrics"
grep -q 'results/riker/S1.isize-metrics.txt' "$TMPDIR_TEST/riker.txt" \
    || fail "run_riker does not declare the paired-end insert-size metrics"
make_variant .phase3-riker.oxoflow run_riker=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed collecthsmetrics=true
expanded_to riker_multi .phase3-riker.oxoflow "$TMPDIR_TEST/riker.shell"
grep -q -- '--tools alignment basic isize wgs gcbias' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not request the upstream tools"
grep -q -- 'args="\$args hybcap"' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not add the hybcap collector with targeted sequencing"
grep -q -- '--hybcap::near-distance 500' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not pass --hybcap::near-distance 500"
grep -q -- '--reference refs/FastaRef/reference.fa' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not get the FASTA"
grep -q -- '--hybcap::baits' "$TMPDIR_TEST/riker.shell" \
    || fail "riker does not get the targets as baits"

echo "==> Phase 3: methurator"
"$OXO" dry-run main.oxoflow --samples first:1 run_methurator=true > "$TMPDIR_TEST/methurator.txt" 2>&1
for rule in methurator_gtestimator methurator_plot; do
    assert_runs "$TMPDIR_TEST/methurator.txt" "$rule" "run_methurator does not run $rule"
done
grep -q 'results/methurator/summaries/S1.yml' "$TMPDIR_TEST/methurator.txt" \
    || fail "methurator does not declare the per-sample summary YAML"
make_variant .phase3-methurator.oxoflow run_methurator=true methurator_compute_ci=true methurator_minimum_coverage=2,20 methurator_t_max=4 rrbs=true
expanded_to methurator_gtestimator .phase3-methurator.oxoflow "$TMPDIR_TEST/methurator.shell"
for flag in '--compute_ci' '--rrbs' '--minimum-coverage 2,20' '--t-max 4' '--fasta refs/FastaRef/reference.fa'; do
    grep -q -- "$flag" "$TMPDIR_TEST/methurator.shell" \
        || fail "methurator gtestimator does not pass $flag"
done

echo "==> Phase 3: methylsieve (rastair route, whole BAM + regions)"
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true run_methylsieve=true \
    run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed control_contigs=chr1 \
    > "$TMPDIR_TEST/methylsieve.txt" 2>&1
for rule in methylsieve_collate methylsieve methylsieve_regions; do
    assert_runs "$TMPDIR_TEST/methylsieve.txt" "$rule" "run_methylsieve does not run $rule"
done
make_variant .phase3-sieve.oxoflow aligner=bwamem3 taps=true run_methylsieve=true run_targeted_sequencing=true target_regions_file=test/fixtures/refs/targets.bed control_contigs=chr1
expanded_to methylsieve .phase3-sieve.oxoflow "$TMPDIR_TEST/methylsieve.shell"
for flag in 'chem="taps"' '--chemistry "$chem"' '--mbias-mask' '--compression-level 1' '--sample S1' '--control-contig "$contig"'; do
    grep -q -- "$flag" "$TMPDIR_TEST/methylsieve.shell" \
        || fail "methylsieve does not pass $flag"
done
expanded_to methylsieve_regions .phase3-sieve.oxoflow "$TMPDIR_TEST/sieve-regions.shell"
grep -q -- '-F 0xD04 -M -L' "$TMPDIR_TEST/sieve-regions.shell" \
    || fail "methylsieve region selection does not use the upstream template filter"
grep -q -- '-P -L "$scratch/region.bed" -F 0xD00 -N' "$TMPDIR_TEST/sieve-regions.shell" \
    || fail "methylsieve region selection does not use the upstream pair filter"
grep -q -- 'no read pairs of sample S1 overlap the' "$TMPDIR_TEST/sieve-regions.shell" \
    || fail "methylsieve region selection has no zero-template warning"
make_variant .phase3-sieve5.oxoflow aligner=bwamem3 illumina_5base=true run_methylsieve=true
expanded_to methylsieve .phase3-sieve5.oxoflow "$TMPDIR_TEST/methylsieve5.shell"
grep -q 'chem="illumina-5base"' "$TMPDIR_TEST/methylsieve5.shell" \
    || fail "methylsieve does not select illumina-5base chemistry"
# absent FASTA index / non-rastair route are rejected at launch
guard_run sievebismark 'run_methylsieve only applies to the rastair route' run_methylsieve=true
make_variant .phase3-sieveidx.oxoflow aligner=bwamem3 taps=true run_methylsieve=true
"$OXO" debug .phase3-sieveidx.oxoflow -r methylsieve > "$TMPDIR_TEST/sieve-index.shell" 2>&1
grep -q 'samtools_faidx' "$TMPDIR_TEST/sieve-index.shell" \
    || fail "methylsieve does not depend on the FASTA index"

echo "==> Phase 3: general methylation summary and spike-in controls"
"$OXO" dry-run main.oxoflow --samples first:1 run_methylation_summary=true \
    control_fasta=test/fixtures/refs/controls.fa > "$TMPDIR_TEST/summary.txt" 2>&1
for rule in methylation_summary control_bismark_genomepreparation control_bismark_calls; do
    assert_runs "$TMPDIR_TEST/summary.txt" "$rule" "run_methylation_summary/control_fasta does not run $rule"
done
make_variant .phase3-summary.oxoflow run_methylation_summary=true control_fasta=test/fixtures/refs/controls.fa control_contigs=chr1
expanded_to methylation_summary .phase3-summary.oxoflow "$TMPDIR_TEST/summary.shell"
grep -q -- '-f bedgraph -n bismark' "$TMPDIR_TEST/summary.shell" \
    || fail "the Bismark summary does not use the bedgraph/bismark modes"
grep -q -- '-c chr1' "$TMPDIR_TEST/summary.shell" \
    || fail "the methylation summary does not pass control_contigs"
grep -q 'controls.S1_report.txt' "$TMPDIR_TEST/summary.shell" \
    || fail "the methylation summary does not stage the control alignment report"
expanded_to control_bismark_calls .phase3-summary.oxoflow "$TMPDIR_TEST/controls.shell"
grep -q -- '--CX' "$TMPDIR_TEST/controls.shell" \
    || fail "the control extractor/caller does not request --CX"
grep -q -- '--upto' "$TMPDIR_TEST/controls.shell" \
    || fail "the control alignment has no control_reads --upto slice"
grep -q 'aligned uniquely to the controls, too few' "$TMPDIR_TEST/controls.shell" \
    || fail "the control alignment has no low-read warning"
# control_fasta is a plain-Bismark feature only
guard_run controltaps 'control_fasta is not available in Bismark' aligner=bismark taps=true control_fasta=test/fixtures/refs/controls.fa
guard_run controlnome 'control_fasta is not available with nomeseq' nomeseq=true control_fasta=test/fixtures/refs/controls.fa
guard_run controlbwa 'control_fasta (Bismark spike-in control alignment)' aligner=bwameth control_fasta=test/fixtures/refs/controls.fa

echo "==> Phase 3: UMI / fgumi"
"$OXO" dry-run main.oxoflow --samples first:1 with_umi=true umi_read_structure='8M+T 8M+T' \
    > "$TMPDIR_TEST/umi-bismark.txt" 2>&1
for rule in umi_check fgumi_extract fgumi_fastq bismark_deduplicate; do
    assert_runs "$TMPDIR_TEST/umi-bismark.txt" "$rule" "the Bismark UMI route does not run $rule"
done
make_variant .phase3-umi.oxoflow with_umi=true umi_read_structure='8M+T 8M+T' umi_dedup_strategy=identity
expanded_to bismark_deduplicate .phase3-umi.oxoflow "$TMPDIR_TEST/umi-dedup.shell"
grep -q -- '--barcode --umi_mismatches \$mismatches' "$TMPDIR_TEST/umi-dedup.shell" \
    || fail "Bismark UMI dedup does not pass --barcode/--umi_mismatches"
grep -q '\[ "identity" = "identity" \] && mismatches=0' "$TMPDIR_TEST/umi-dedup.shell" \
    || fail "Bismark UMI dedup does not use identity mismatches for umi_dedup_strategy = identity"
grep -q 'with_umi needs the fgumi-fastq reads' "$TMPDIR_TEST/umi-bismark.txt" \
    || fail "Trim Galore/FastQC has no UMI-read guard"
expanded_to fgumi_fastq .phase3-umi.oxoflow "$TMPDIR_TEST/umi-fastq.shell"
grep -q -- '--annotate-read-names' "$TMPDIR_TEST/umi-fastq.shell" \
    || fail "fgumi fastq does not annotate read names for Bismark"
grep -q -- '--read-structures 8M+T 8M+T' "$TMPDIR_TEST/umi-bismark.txt" \
    || fail "fgumi extract does not receive the read structures"
# bwa-mem3 route: fgumi runall then dedup + coordinate sort
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 with_umi=true umi_read_structure='8M+T 8M+T' \
    > "$TMPDIR_TEST/umi-b3.txt" 2>&1
for rule in umi_check fgumi_runall fgumi_dedup_bwamem3 fgumi_sort_bwamem3; do
    assert_runs "$TMPDIR_TEST/umi-b3.txt" "$rule" "the bwa-mem3 UMI route does not run $rule"
done
if grep -qE 'bwamem3_align_unsorted_cohort_S1 +\[run:' "$TMPDIR_TEST/umi-b3.txt"; then
    fail "the bwa-mem3 UMI route still runs the plain bwa-mem3 alignment"
fi
make_variant .phase3-umi-b3.oxoflow aligner=bwamem3 taps=true with_umi=true umi_read_structure='8M+T 8M+T'
expanded_to fgumi_runall .phase3-umi-b3.oxoflow "$TMPDIR_TEST/umi-runall.shell"
grep -q -- '--meth=taps' "$TMPDIR_TEST/umi-runall.shell" \
    || fail "fgumi runall does not select bwa-mem3 --meth=taps"
grep -q -- '--start-from extract' "$TMPDIR_TEST/umi-runall.shell" \
    || fail "fgumi runall does not start from extract"
grep -q -- '--stop-after sort' "$TMPDIR_TEST/umi-runall.shell" \
    || fail "fgumi runall does not stop after sort"
# skip_deduplication keeps the fgumi runall BAM, coordinate-sorted
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 with_umi=true skip_deduplication=true \
    > "$TMPDIR_TEST/umi-b3-nodedup.txt" 2>&1
assert_runs "$TMPDIR_TEST/umi-b3-nodedup.txt" fgumi_sort_bwamem3_nodedup "skip_deduplication + UMI does not sort the runall BAM"
if grep -qE 'fgumi_dedup_bwamem3_cohort_S1 +\[run:' "$TMPDIR_TEST/umi-b3-nodedup.txt"; then
    fail "skip_deduplication + UMI still runs fgumi dedup"
fi
# UMI validation failures (umi_check runs per sample)
umi_check_run() {
    local name=$1 expected=$2
    shift 2
    rm -rf .oxo-flow
    if "$OXO" run main.oxoflow --samples first:1 -t umi_check with_umi=true "$@" > "$TMPDIR_TEST/umi-$name.txt" 2>&1; then
        fail "umi_check did not reject: $name"
    fi
    grep -q "$expected" "$TMPDIR_TEST/umi-$name.txt" \
        || { cat "$TMPDIR_TEST/umi-$name.txt" >&2; fail "umi_check rejection for $name does not explain: $expected"; }
}
umi_check_run rrbs 'would remove the start of an inline read 2 UMI' aligner=bwamem3 rrbs=true umi_read_structure='8M+T 8M+T'
umi_check_run m 'gives sample S1 no UMI' umi_read_structure='8T 8T'
umi_check_run count 'has 3 read structure(s)' umi_read_structure='8M+T 8M+T 4M+T'
guard_run umistrategy 'umi_dedup_strategy must be' with_umi=true umi_dedup_strategy=bogus

echo "==> Phase 3: multi-panel targeted sequencing (manifest)"
"$OXO" dry-run main.oxoflow --samples first:1 run_targeted_sequencing=true \
    target_panels_manifest=test/fixtures/refs/panels.tsv collecthsmetrics=true run_methylation_summary=true \
    > "$TMPDIR_TEST/panels.txt" 2>&1
for rule in widen_targets_cpg_panels filter_bedgraph_panels filter_cov_panels picard_collecthsmetrics_panels \
    target_panels_multiqc_config targeted_panels_methylation_summary; do
    assert_runs "$TMPDIR_TEST/panels.txt" "$rule" "the multi-panel branch does not run $rule"
done
if grep -qE 'widen_targets_cpg_cohort_S1 +\[run:' "$TMPDIR_TEST/panels.txt"; then
    fail "the multi-panel branch still runs the single-panel widen rule"
fi
if grep -qE 'picard_collecthsmetrics_cohort_S1 +\[run:' "$TMPDIR_TEST/panels.txt"; then
    fail "the multi-panel branch still runs the single-panel HsMetrics rule"
fi
make_variant .phase3-panels.oxoflow run_targeted_sequencing=true target_panels_manifest=test/fixtures/refs/panels.tsv collecthsmetrics=true run_methylation_summary=true
expanded_to filter_cov_panels .phase3-panels.oxoflow "$TMPDIR_TEST/panels-cov.shell"
grep -q 'panels/widened/\$panel.widened.bed' "$TMPDIR_TEST/panels-cov.shell" \
    || fail "the per-panel coverage filter does not use the widened BED"
grep -q '\.\$panel\.targeted\.cov' "$TMPDIR_TEST/panels-cov.shell" \
    || fail "the per-panel coverage filter does not use the panel label"
expanded_to picard_collecthsmetrics_panels .phase3-panels.oxoflow "$TMPDIR_TEST/panels-picard.shell"
grep -q '\.\$panel\.CollectHsMetrics\.coverage_metrics' "$TMPDIR_TEST/panels-picard.shell" \
    || fail "per-panel CollectHsMetrics does not use the upstream <sample>.<panel> name"
expanded_to target_panels_multiqc_config .phase3-panels.oxoflow "$TMPDIR_TEST/panels-mqc.shell"
grep -q 'picard_hsmetrics_%s' "$TMPDIR_TEST/panels-mqc.shell" \
    || fail "the generated MultiQC config has no per-panel anchors"
expanded_to targeted_panels_methylation_summary .phase3-panels.oxoflow "$TMPDIR_TEST/panels-summary.shell"
grep -q -- '-l \$panel -H' "$TMPDIR_TEST/panels-summary.shell" \
    || fail "the per-panel summary does not use the methylation_summary -l label"
# manifest validation: duplicates, missing/empty BEDs, mixed modes
printf 'panel\tbed\npanel_a\ttest/fixtures/refs/panel_a.bed\npanel_a\ttest/fixtures/refs/panel_b.bed\n' > "$TMPDIR_TEST/dup.tsv"
printf 'panel\tbed\npanel_a\ttest/fixtures/refs/does-not-exist.bed\n' > "$TMPDIR_TEST/missing.tsv"
: > "$TMPDIR_TEST/empty.bed"
printf 'panel\tbed\npanel_a\t%s\n' "$TMPDIR_TEST/empty.bed" > "$TMPDIR_TEST/empty.tsv"
printf 'panel\tbed\n' > "$TMPDIR_TEST/no-rows.tsv"
for bad in "dup:$TMPDIR_TEST/dup.tsv" "missing:$TMPDIR_TEST/missing.tsv" "empty:$TMPDIR_TEST/empty.tsv" "norows:$TMPDIR_TEST/no-rows.tsv"; do
    name=${bad%%:*}; path=${bad#*:}
    guard_run "panel-$name" 'target_panels_manifest' run_targeted_sequencing=true "target_panels_manifest=$path"
done
guard_run panelboth 'mutually exclusive' run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed target_panels_manifest=test/fixtures/refs/panels.tsv
guard_run panelnoflag 'requires run_targeted_sequencing' target_panels_manifest=test/fixtures/refs/panels.tsv
# single-panel rastair 2 targeted summary (the genome-wide summary is skipped)
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true run_targeted_sequencing=true \
    target_regions_file=test/fixtures/refs/targets.bed run_methylation_summary=true \
    > "$TMPDIR_TEST/panel-r2.txt" 2>&1
assert_runs "$TMPDIR_TEST/panel-r2.txt" targeted_methylation_summary_rastair2 \
    "the single-panel rastair 2 targeted summary does not run"
if grep -qE 'methylation_summary_cohort_S1 +\[run:' "$TMPDIR_TEST/panel-r2.txt"; then
    fail "the rastair 2 route still runs the genome-wide methylation summary"
fi

echo "==> Phase 3: --unmapped publication"
"$OXO" dry-run main.oxoflow --samples first:1 unmapped=true > "$TMPDIR_TEST/unmapped.txt" 2>&1
assert_runs "$TMPDIR_TEST/unmapped.txt" bismark_unmapped "unmapped=true does not publish the unmapped FASTQs"
grep -q 'S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz' "$TMPDIR_TEST/unmapped.txt" \
    || fail "the unmapped FASTQ 1 is not declared"
grep -q 'S1_2_val_2.fq.gz_unmapped_reads_2.fq.gz' "$TMPDIR_TEST/unmapped.txt" \
    || fail "the unmapped FASTQ 2 is not declared"
if grep -qE 'bismark_unmapped_cohort_S1 +\[run:' "$TMPDIR_TEST/default.txt"; then
    fail "the default run publishes unmapped FASTQs without --unmapped"
fi

echo "==> Phase 3: skip_deduplication/rrbs canonical staging"
"$OXO" dry-run main.oxoflow --samples first:1 skip_deduplication=true > "$TMPDIR_TEST/skipdedup.txt" 2>&1
assert_runs "$TMPDIR_TEST/skipdedup.txt" bismark_stage_skipdedup "skip_deduplication does not stage the Bismark alignment BAM"
assert_runs "$TMPDIR_TEST/skipdedup.txt" bismark_methylationextractor "skip_deduplication leaves the extractor without its BAM"
if grep -qE 'bismark_deduplicate_cohort_S1 +\[run:' "$TMPDIR_TEST/skipdedup.txt"; then
    fail "skip_deduplication still runs deduplicate_bismark"
fi
"$OXO" dry-run main.oxoflow --samples first:1 aligner=bwameth rrbs=true > "$TMPDIR_TEST/rrbs-bwameth.txt" 2>&1
assert_runs "$TMPDIR_TEST/rrbs-bwameth.txt" bwa_stage_skipdedup "rrbs does not stage the bwameth alignment BAM"
if grep -qE 'picard_markduplicates_cohort_S1 +\[run:' "$TMPDIR_TEST/rrbs-bwameth.txt"; then
    fail "rrbs still runs Picard MarkDuplicates on bwameth"
fi
# with UMIs, rrbs keeps deduplication (upstream: the UMI makes the reads unique)
"$OXO" dry-run main.oxoflow --samples first:1 rrbs=true with_umi=true umi_read_structure='8M+T 8M+T' > "$TMPDIR_TEST/rrbs-umi.txt" 2>&1
assert_runs "$TMPDIR_TEST/rrbs-umi.txt" bismark_deduplicate "rrbs + UMI does not deduplicate with the barcode"
if grep -qE 'bismark_stage_skipdedup_cohort_S1 +\[run:' "$TMPDIR_TEST/rrbs-umi.txt"; then
    fail "rrbs + UMI still stages the skipped-dedup BAM"
fi

echo "==> Phase 3: rastair 0.8 single-end warning"
expanded_to rastair_call_bwamem3 main.oxoflow "$TMPDIR_TEST/rastair-se.shell"
grep -q 'only calls properly paired reads' "$TMPDIR_TEST/rastair-se.shell" \
    || fail "rastair 0.8 call has no single-end warning"
grep -q 'Use --taps_caller rastair2 for single-end TAPS data' "$TMPDIR_TEST/rastair-se.shell" \
    || fail "the rastair 0.8 single-end warning does not name the alternative"

echo "==> Phase 3: NOMe GpC audit"
make_variant .phase3-nome.oxoflow nomeseq=true cytosine_report=true
expanded_to bismark_methylationextractor .phase3-nome.oxoflow "$TMPDIR_TEST/nome-extract.shell"
grep -q -- '--CX' "$TMPDIR_TEST/nome-extract.shell" \
    || fail "NOMe extraction does not pass --CX"
expanded_to bismark_coverage2cytosine_nomeseq .phase3-nome.oxoflow "$TMPDIR_TEST/nome-cov.shell"
grep -q -- '--nome-seq' "$TMPDIR_TEST/nome-cov.shell" \
    || fail "NOMe coverage2cytosine does not pass --nome-seq"
grep -q 'NOMe.CpG' "$TMPDIR_TEST/nome-cov.shell" \
    || fail "NOMe coverage2cytosine does not produce the NOMe.CpG files"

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
    trap 'rm -f .phase2-*.oxoflow .phase3-*.oxoflow .se-tmp.oxoflow; rm -rf "$TMPDIR_TEST"' EXIT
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
    # Single-end samples fail fast in Bismark's 5-Base/TAPS mode (upstream
    # validates this per sample); the error rule is selected for S3.
    "$OXO" dry-run .se-tmp.oxoflow --samples @test/fixtures/samples_se.tsv taps=true > "$TMPDIR_TEST/se5base.txt" 2>&1
    grep -qE 'bismark_5base_se_error_cohort_S3 +\[run:' "$TMPDIR_TEST/se5base.txt" \
        || fail "single-end + Bismark 5-Base/TAPS mode does not select the per-sample error rule"
    if grep -qE 'bismark_align_5base_cohort_S3 +\[run:' "$TMPDIR_TEST/se5base.txt"; then
        fail "single-end sample still runs the paired-end Bismark 5-Base alignment"
    fi
fi

echo "PASS"
