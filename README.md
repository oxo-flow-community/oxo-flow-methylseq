# oxo-flow-methylseq — Bisulfite methylation analysis: alignment, methylation calls and QC

<!-- oxo-flow-badges:start -->
[![oxo-flow](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-rating.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
[![live](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-live.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
[![upstream](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-upstream.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
<!-- oxo-flow-badges:end -->

[![CI](https://github.com/oxo-flow-community/oxo-flow-methylseq/actions/workflows/ci.yml/badge.svg)](https://github.com/oxo-flow-community/oxo-flow-methylseq/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

> End-to-end bisulfite, EM-seq, Illumina 5-Base and TAPS methylation analysis:
> FastQC/Trim Galore, five aligners, duplicate marking, methylation calls,
> reports and MultiQC.

Official port of [`nf-core/methylseq`](https://github.com/nf-core/methylseq) @
`5.0.0` — same tool versions and equivalent analysis steps, invoked through
oxo-flow. Part of the [oxo-flow-community catalog](https://oxo-flow-community.github.io/).

## Overview

Run whole-genome, RRBS-compatible, EM-seq, Illumina 5-Base and TAPS
methylation analysis on paired-end (default) or single-end cohorts. The
default path trims reads with Trim Galore 2.7.0 (raw and trimmed FastQC
reports), aligns with Bismark 3.6.0 against a combined CT+GA bowtie2 index,
deduplicates with `deduplicate_bismark`, calls methylation with Bismark's
extractor, builds per-sample and project-wide Bismark HTML reports and
summarises everything in MultiQC 1.35.

Five upstream aligners are ported: **Bismark (default)**, Bismark HISAT2,
**bwameth**, **BWA-MEM** and **bwa-mem3**. Optional upstream branches cover
TAPS and 5-Base calling (rastair 0.8 or rastair 2 on the bwa routes, Bismark
5-Base/TAPS mode on `bismark`), targeted sequencing with single-BED or
multi-panel manifests, QualiMap, preseq, riker, methurator, methylsieve, the
general methylation summary with spike-in controls, UMI-aware duplicate
marking (fgumi or `deduplicate_bismark --barcode`) and `--unmapped` FASTQ
publication. The nf-core/methylseq 5.0.0 feature set is ported except the
exclusions listed under
[Supported branches and upstream coverage](#supported-branches-and-upstream-coverage).

**Supported runners and verification scope.** The workflow runs on the
oxo-flow local CLI and Slurm; the CI acceptance suite is pinned to
oxo-flow **v0.36.1**. The default paired-end Bismark path passes live cluster
runs on tiny bundled/synthetic fixtures with engine-managed conda
environments; branch behavior for gated and optional paths is covered by
dry-run plan flips and deterministic boundary-stub tests executed with
numeric assertions and failure/rerun injection. The 2026-12-30
branch-coverage audit extended the executed
stub matrix to the gated preseq rules, `skip_multiqc`, trimming/config flags,
the `samtools_index*` family, Picard, RASTAir and `multiqc_versions` rules.
The 2027-01-01 branch-coverage audit activates the schema-validated
`metadata/samples.tsv` endedness binding with a fail-closed
`endedness_guard`, adds a 143-rule inventory drift checker fed by
executed-shell evidence, extends the truth-table plan checks to 29 PE/SE
variants, and executes 32 additional rules (37 instances) with
deterministic stubs (137 of 143 rules executed as rendered shells overall).
These branch tests validate rendered shells and option assembly, not live
cluster tool execution. No full-size reference or byte-identical comparison
against upstream container runs is claimed. The Web runner has a
symlink-staging boundary — see [Known limitations](#known-limitations).

## Installation

### 1. Install oxo-flow

Requires **oxo-flow >= 0.35.0** (the workflow uses the metadata binding,
`input_groups`, `expand_inputs` and rule `extends`; CI pins **v0.36.1** with
a SHA-256 check). Recommended: the prebuilt release binary for Linux x86_64:

```bash
curl -fL -o oxo-flow.tar.gz \
  https://github.com/Traitome/oxo-flow/releases/download/v0.36.1/oxo-flow-v0.36.1-x86_64-unknown-linux-gnu.tar.gz
echo "bd5bd067a211aea105c5c8ddb33ab4e17fa243f7a1b9669b13aed504775b158f  oxo-flow.tar.gz" | sha256sum -c -
tar xzf oxo-flow.tar.gz
sudo mv oxo-flow /usr/local/bin/
```

Alternatively via conda:

```bash
conda install -c bioconda oxo-flow-cli
```

The conda package may lag behind releases; other platform binaries are on the
[releases page](https://github.com/Traitome/oxo-flow/releases).

### 2. Get this workflow

```bash
git clone https://github.com/oxo-flow-community/oxo-flow-methylseq.git
cd oxo-flow-methylseq
```

### 3. Requirements

- **Reference genome** — a FASTA passed as `config.fasta` (a `.gz` FASTA is
  decompressed automatically before indexing). By default the Bismark
  (bowtie2) index is built on first run under `refs/BismarkIndex` with the
  combined CT+GA set (`combined_index = "auto"`); a prebuilt index archive can
  be supplied as `config.bismark_index`. A prebuilt index without a complete
  `Bisulfite_Genome/Combined/` set falls back to per-strand alignment with a
  warning; `combined_index = "true"` requires the combined set.
- **Reads** — paired-end `<raw_dir>/<sample>_R1.fastq.gz` and
  `<sample>_R2.fastq.gz`; samples with multiple pairs use
  `<raw_dir>/<sample>_<unit>_R1.fastq.gz` and `_R2.fastq.gz` per unit and are
  concatenated before QC/trimming (`cat_fastq = true`). Single-end samples
  ship only `<raw_dir>/<sample>_R1.fastq.gz` and are routed by
  `metadata/samples.tsv` with `single_end_mode = true` (see
  [Single-end mode](#single-end-mode)).
- **Compute** — up to 12 CPUs / 72 GB RAM per rule by default (heavy rules:
  genome preparation, trimming, alignment, deduplication, methylation
  extraction, index builds). Building a human/mouse-scale bwa-mem3 `--meth`
  index needs the opt-in 192 GB rule: `bwamem3_index_high_memory = true` (or
  supply a prebuilt `bwamem3_index`). Scale `-j` to your machine.
- **Tools / environments** — conda or mamba is required. Every rule uses an
  exact Linux x86_64 conda lockfile (`envs/<name>.lock.yml`, built from the
  direct upstream pins in `envs/upstream/<name>.yaml`). `oxo-flow run`
  auto-creates each content-addressed environment
  (`<name>-<sha256(lockfile)[:8]>`) on first use and reuses it. Inspect and
  check readiness with `oxo-flow env list main.oxoflow` and
  `oxo-flow env check main.oxoflow` (`env check` verifies spec/backend
  readiness; it does not build). To pre-stage an environment on an offline
  host, create it at the engine's content-addressed name, for example:

  ```bash
  conda env create -n "bismark-$(sha256sum envs/bismark.lock.yml | cut -c1-8)" \
      -f envs/bismark.lock.yml
  ```

  `test/check_env_locks.py` checks every lockfile against the committed
  `envs/closure-manifest.json` (exact package set plus source SHA-256); its
  optional `--solve` re-solves and compares. The lockfiles target Linux
  x86_64; other platforms can recreate environments from
  `envs/upstream/*.yaml`. No Docker or Singularity runtime is required.
- **Disk** — allow space in `config.out_dir` (default `results/`) for aligned
  BAMs, methylation calls and reports. Path config values may contain spaces;
  shell metacharacters, quotes, backslashes, `#` and control characters are
  rejected by `config_guard`.
- **Network / offline** — no network is needed at run time once the
  environments and reference are available; the bundled fixture run is fully
  offline. Real-data runs build the Bismark/bwa-mem3 index from your FASTA
  unless a prebuilt index is supplied.

## Usage

### Quickstart on the bundled fixtures

The repository defaults point at tiny deterministic fixtures (`raw_dir =
test/fixtures/raw`, `fasta = test/fixtures/refs/genome.fa`, paired-end
samples `S1`/`S2`). They exercise the workflow code paths on a 2 kb genome;
they are **not** a substitute for real data.

```bash
oxo-flow validate main.oxoflow
oxo-flow lint main.oxoflow
oxo-flow dry-run main.oxoflow
oxo-flow run main.oxoflow -j 8
# subset / final-rule run
oxo-flow run main.oxoflow -t multiqc --samples first:1
# alternative branches (examples; see Run on your own data below)
oxo-flow run main.oxoflow --arg aligner=bwameth --arg taps=true --arg run_qualimap=true
oxo-flow run main.oxoflow --arg aligner=bwamem3 --arg taps=true
```

### Run on your own data

**1. Reads and cohort.** Put your reads under one directory and declare the
samples for this run. The default `[[sample_groups]]` table in `main.oxoflow`
lists the fixture samples:

```toml
[[sample_groups]]
name = "cohort"
samples = ["S1", "S2"]
```

For your own samples, either edit that table or pass a cohort TSV with
`--samples @cohort.tsv` (the sheet selects samples from the workflow; read
files are still located under `raw_dir` from their names):

```tsv
name	samples
cohort	P1,P2
```

Read naming under `raw_dir`:

- paired-end: `<sample>_R1.fastq.gz` and `<sample>_R2.fastq.gz`;
- multi-pair / lanes: `<sample>_<unit>_R1.fastq.gz` and `_R2.fastq.gz` per
  unit (concatenated automatically before QC/trimming);
- single-end: only `<sample>_R1.fastq.gz` (requires the single-end switch
  below).

**2. Copy-paste paired-end run (default Bismark path).**

```bash
oxo-flow dry-run main.oxoflow --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads \
    --arg fasta=/data/ref/genome.fa \
    --arg out_dir=/data/project/results
# replace dry-run with run and add parallelism
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads \
    --arg fasta=/data/ref/genome.fa \
    --arg out_dir=/data/project/results
```

The default run builds the Bismark index under `refs/BismarkIndex` (in the
working directory) on first use. To reuse a prebuilt index pass
`--arg bismark_index=/data/ref/bismark_index.tar.gz`. For a `.gz` reference no
extra key is needed; it is decompressed before indexing.

**3. Alternative aligners and TAPS/5-Base.** `taps = true` does not change
the aligner automatically: set `aligner` explicitly (see
[Documented deviations](#documented-deviations) item 20).

```bash
# WGBS with bwameth + MethylDackel
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa \
    --arg out_dir=/data/project/results --arg aligner=bwameth

# bisulfite/EM-seq with bwa-mem3 (dupblaster + mako dedup by default)
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa \
    --arg aligner=bwamem3 --arg bwamem3_index_high_memory=true

# TAPS/EM-seq with BWA-MEM (rastair 0.8 default caller)
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa \
    --arg aligner=bwamem --arg taps=true

# TAPS with rastair 2 (non-commercial license gate; explicit acceptance)
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa \
    --arg aligner=bwamem3 --arg taps=true \
    --arg taps_caller=rastair2 --arg accept_rastair2_license=true

# Illumina 5-Base / TAPS via Bismark's own mode (aligns with bwa-mem3)
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa \
    --arg aligner=bismark --arg taps=true
```

**4. Targeted sequencing, QC branches and UMI.**

```bash
# single target BED with CpG-boundary widening/filtering and HsMetrics
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa \
    --arg run_targeted_sequencing=true \
    --arg target_regions_file=/data/ref/targets.bed --arg collecthsmetrics=true

# multi-panel targeted sequencing (manifest: header panel<TAB>bed)
oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv \
    --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa \
    --arg run_targeted_sequencing=true \
    --arg target_panels_manifest=/data/ref/panels.tsv \
    --arg collecthsmetrics=true --arg run_methylation_summary=true --arg run_riker=true

# optional QC branches
oxo-flow run main.oxoflow -j 8 --arg run_qualimap=true --arg run_preseq=true
oxo-flow run main.oxoflow -j 8 --arg run_riker=true --arg run_methurator=true
oxo-flow run main.oxoflow -j 8 --arg aligner=bwamem3 --arg taps=true \
    --arg run_methylsieve=true

# methylation summary + spike-in controls
oxo-flow run main.oxoflow -j 8 --arg run_methylation_summary=true \
    --arg control_fasta=/data/ref/controls.fa --arg control_reads=2000000 \
    --arg control_contigs=lambda,pUC19

# UMI-aware duplicate marking (inline structures; two for paired-end)
oxo-flow run main.oxoflow -j 8 --arg with_umi=true \
    --arg umi_read_structure='8M+T 8M+T'

# publish Bismark unmapped FASTQs
oxo-flow run main.oxoflow -j 8 --arg unmapped=true
```

`target_panels_manifest` is a TSV with a `panel<TAB>bed` header (a
`panel,bed` CSV header is also accepted); panel names are unique and use
only `[A-Za-z0-9_-]`, and every BED must exist and be non-empty (validated
by `config_guard`). `target_regions_file` and `target_panels_manifest` are
mutually exclusive. `run_methylsieve = true` applies only to the rastair
(TAPS/5-Base) route.

### Single-end mode

Endedness is decided per sample from `metadata/samples.tsv` via the engine's
metadata binding. `[workflow] metadata_file = "metadata/samples.tsv"` is
**active by default** with a schema (`id_column = "sample"`,
`required_columns = ["endedness"]`, `enum = ["PE", "SE"]`), so the undefined
`{meta.endedness}` column warning is gone and the metadata rows loaded at
validation are `S1 PE`, `S2 PE`, `S3 SE` in the shipped fixture.
`config.single_end_mode` remains `false` by default, so the shipped PE rows
take the byte-identical paired-end path; a sample's endedness is still looked
up at plan time and checked by `endedness_guard` (which runs before
`config_guard` and every tool rule):

- a missing or invalid metadata sheet/column fails validation (`META-001` for
  a missing required column, `META-005` for a value outside `PE`/`SE`);
- a missing row (allowed by `coverage = "off"` so subset cohorts can use the
  sheet as a lookup) leaves `{meta.endedness}` empty and fails closed in
  `endedness_guard` at runtime; **compatibility note:** this means
  `validate`/`dry-run` accept a cohort containing a sample with no row, but
  the run fails at `endedness_guard` for that sample — every sample in a run
  must have a row in `metadata/samples.tsv` (upstream likewise requires each
  sample to appear in the samplesheet);
- raw read files are assigned to samples with the same ownership rules used
  by `cat_fastq_r1`/`cat_fastq_r2`: a direct `<sample>_R{1,2}.fastq.gz` file
  belongs to the declared sample of that exact name, remaining files use the
  exact greedy `input_groups` group-key parser, and both the guard and
  `cat_fastq_*` include the sample's own direct file while excluding files
  directly owned by a declared sibling. A declared sibling sharing a name
  prefix (e.g. `S1` vs `S1_extra`) therefore never contributes reads to
  another sample, and the concatenated `cat_fastq` outputs contain only the
  sample's own reads (direct+unit inputs concatenate in sorted glob order).
  With nested declared direct siblings (`S1`, `S1_extra`, `S1_extra_more`)
  the engine's greedy `input_groups` parser can still instantiate
  `cat_fastq_r1_S1_extra` (from `S1_extra_more_R1.fastq.gz` matching sample
  `S1_extra`, unit `more`), but the shell excludes the declared sibling's
  direct file so its output remains own-only.
  Every PE unit must have both R1 and R2 and SE samples must have no R2 unit;
  partial multi-unit pairs, mixed direct/unit naming for one sample, and
  mixed single/paired-end units fail closed (with a message distinguishing
  missing/mismatched direct mates from absent mates), matching upstream
  5.0.0's rejection of mixed datatypes across runs of one sample;
- a PE row with no `_R2` reads (direct or any unit), an SE row with `_R2`
  reads, an SE row with `single_end_mode = false`, or a sample with no `_R1`
  reads fails in `endedness_guard` with `error: endedness_guard: ...` when the
  guard executes. Two engine-level caveats: (1) for an SE-only selection
  (e.g. an `SE` metadata row with `single_end_mode = false` and
  `--samples first:1 -t endedness_guard`), engine planning validation can
  reject the run before the guard runs
  (`validation error: rule 'bismark_summary' declares expand_inputs but has
  zero concrete inputs`, rc=1, still fail-closed) because the SE-skipped
  rules leave no concrete inputs; in a mixed PE/SE cohort the guard executes
  and fails with its own message. (2) Because `endedness_guard` declares no
  inputs/outputs, after a successful run in the same `out_dir`/`.oxo-flow`,
  changing raw reads without changing metadata or the shell and re-running
  without `--rerun` can report
  `endedness_guard_cohort_<sample> (already completed)` (rc=0); pass
  `--rerun` or use fresh state to re-execute the guard and fail;
- upstream nf-core/methylseq derives `single_end` per row from the absence of
  `fastq_2` in the samplesheet; the port instead looks the row up at plan
  time and verifies the sheet against the actual reads in `endedness_guard`
  (documented deviation 13). SE with Bismark 5-Base/TAPS remains a fail-fast
  error rule, matching upstream.

To run a single-end cohort:

1. Edit `metadata/samples.tsv` so every sample in the run has an `endedness`
   value (`PE` or `SE`; `#` comments allowed):

   ```tsv
   sample	endedness
   S1	PE
   S3	SE
   ```

2. Set `single_end_mode = true` in `main.oxoflow` (or via `--arg`).
   `metadata_file` is already set and is a parse-time `[workflow]` setting,
   not an `--arg` override; to use another sheet, point `metadata_file` at it
   in `main.oxoflow`.

3. Ship `<raw_dir>/<sample>_R1.fastq.gz` only for each `SE` sample (no `_R2`)
   and run as usual, e.g.:
   `oxo-flow run main.oxoflow -j 8 --samples @cohort.tsv --arg raw_dir=/data/project/reads --arg fasta=/data/ref/genome.fa`

Each `SE` sample runs the upstream single-end chain: Trim Galore SE,
`bismark_align_se` (no `--minins`/`--maxins`), `bismark_deduplicate -s`,
`bismark_methylationextractor -s` (no R2 overlap/ignore flags),
`bismark2report` on `*_SE_report.txt` and MultiQC with the SE report names,
while paired-end rules stay gated off for that sample. The bwameth/bwamem
branches also support mixed PE/SE cohorts by selecting per-sample reads in
the shared downstream rules. Bismark is the only end-to-end live-tested
single-end branch; upstream's SE support is unconditional across aligners.
For single-end TAPS use `taps_caller = "rastair2"`; rastair 0.8 logs the
upstream warning that it calls properly paired reads only.

## Outputs and QC

Representative deliverables under `out_dir` (default `results/`):

| stage | primary paths |
|---|---|
| Read QC / trimming | raw `results/fastqc/<sample>_1_raw_fastqc.html` + `results/fastqc/zips/<sample>_1_raw_fastqc.zip` (R2 analogous); trimmed `results/trimgalore/fastqc/<sample>_1_val_1_fastqc.html` + `.../zips/<sample>_1_val_1_fastqc.zip`; `results/trimgalore/<sample>_1_val_1.fq.gz` + `_2_val_2.fq.gz`; `results/trimgalore/logs/*_trimming_report.{txt,json}`. With `skip_trimming`, standalone FastQC writes `results/fastqc/<sample>_{1,2}_fastqc.html` and `results/fastqc/zips/<sample>_{1,2}_fastqc.zip` |
| Bismark alignment / dedup | `results/bismark/alignments/<sample>_1_val_1_bismark_bt2_pe.bam` + `alignments/logs/*_PE_report.txt`; `results/bismark/deduplicated/*.deduplicated.bam` + `deduplicated/logs/*.deduplication_report.txt`; SE names use `_trimmed_bismark_bt2` |
| Bismark methylation calls | `results/bismark/methylation_calls/methylation_calls/{CpG,CHG,CHH}_{OT,OB,CTOT,CTOB}_*.txt.gz` (split default); `comprehensive = true` writes `*_context_*.txt.gz`; `bedGraph/*.bedGraph.gz`, `methylation_coverage/*.bismark.cov.gz`, `mbias/*.M-bias.txt`, `splitting_report/*.txt` |
| Bismark reports / MultiQC | `results/bismark/reports/<sample>_*_report.html`; `results/bismark/summary/bismark_summary_report.{html,txt}`; `results/multiqc/bismark/multiqc_report.html` + `multiqc_data/`; `results/pipeline_info/nf_core_methylseq_software_mqc_versions.yml` |
| bwameth / BWA-MEM / bwa-mem3 | `results/<aligner>/alignments/<sample>*.bam`; dedup under `results/<aligner>/deduplicated/` (`picard_metrics/*.metrics.txt`; bwa-mem3 `dupblaster/` + `mako` / Picard metrics); `alignments/samtools_stats/{flagstat,stats,idxstats}` (flagstat/stats on the pre-dedup sorted alignment for non-UMI bwameth/bwamem, `samtools stats --reference <fasta>`; idxstats on bwamem's pre-dedup alignment and on the final UMI-deduplicated BAM for bwameth/bwamem; final BAM for bwamem3); MultiQC under `results/multiqc/<aligner>/` |
| MethylDackel (bwameth / bwa-mem3 non-TAPS) | `results/methyldackel/<sample>.markdup.sorted_CpG.bedGraph` (+ `_CHG`/`_CHH` with `all_contexts`), `mbias/<sample>.mbias.txt`; with `methyl_kit` instead `_CpG.methylKit` (+ `_CHG`/`_CHH` with `all_contexts`); `--mergeContext`, `--ignoreFlags`, `--minDepth` apply to both |
| TAPS / 5-Base calls | rastair 0.8: `results/rastair/call/<sample>.rastair_call.txt`, `mbias/`, `mbiasparser/`, `methylkit/`; rastair 2: `results/rastair2/call/<sample>.{vcf.gz,bed.gz}` + tabix, `mbias/<sample>.{mbias.html,cutoffs.txt}`, `bcftools_stats/`, `summary/<sample>/`; Bismark 5-Base/TAPS uses the Bismark call/report paths |
| Optional QC | `results/<aligner>/qualimap/bamqc/<sample>/`; `results/<aligner>/preseq/<sample>.lc_extrap.txt` (+ `log/`); `results/riker/<sample>.*.txt`; `results/methurator/summaries/<sample>.yml` + `plots/<sample>/`; `results/methylsieve/<sample>/` and `regions/<sample>/`; `results/methylation_summary/<sample>/`; `results/controls/alignments/` and `results/controls/methylation_calls/` |
| Targeted / panels | `results/targeted/widened_targets.bed` + `target_issues.txt`; filtered `*.targeted.bedGraph` beside calls and `*.targeted.cov` under methylation coverage; `results/enrichment_metrics/<sample>.CollectHsMetrics.coverage_metrics`; panels under `results/targeted/panels/{widened,bedgraph,coverage,enrichment_metrics,methylation_summary}/...` plus `panels.tsv` and `multiqc_config_target_panels.yml` |
| UMI / unmapped / extras | `results/umi/<sample>.checked`; `results/fgumi/` intermediates; `results/<aligner>/deduplicated/fgumi_metrics/*.metrics.txt`; `results/bismark/alignments/unmapped/<sample>/`; `results/bismark/coverage2cytosine/` (when `cytosine_report`/`nomeseq`) |

**QC checklist before interpreting methylation calls:**

- **Conversion and M-bias:** inspect `bismark/methylation_calls/mbias/*.M-bias.txt`
  (or rastair/rastair2 M-bias outputs), the extractor splitting report and
  `methylsieve` conversion tables on TAPS/5-Base; verify the expected
  conversion (C→T / G→A) and no strong read-end bias.
- **Duplication and library complexity:** check deduplication reports /
  Picard `*.metrics.txt` / fgumi metrics, plus preseq `*.lc_extrap.txt` when
  enabled.
- **Alignment and coverage:** review `samtools_stats/{flagstat,stats,idxstats}`,
  the Bismark alignment report, QualiMap BamQC, riker tables and (for targeted
  runs) `target_issues.txt` and CollectHsMetrics.
- **Methylation summary:** verify call counts/mean coverage per sample in the
  Bismark reports, `methylation_summary/<sample>/` tables and MultiQC.
- **MultiQC:** open `results/multiqc/<aligner>/multiqc_report.html`; raw and
  trimmed FastQC appear as separate sections, and optional modules appear
  only when their rule produced files.
- **Tiny-fixture caveats:** with ultra-small synthetic data, MultiQC 1.35 can
  crash in its degenerate samtools BarPlot (`skip_multiqc=true` avoids it);
  preseq needs duplicate counts >= 4; rastair 0.8 M-bias on the synthetic
  `bwamem` fixture may be header-only (use real TAPS/EM-seq data).

## Configuration

All 85 `[config]` keys are listed below with defaults and units/allowed
values. Scope notes:

- `[workflow]` also carries `name`, `version`, `description`, `author`,
  the active `metadata_file = "metadata/samples.tsv"` and its
  `[workflow.metadata_schema]` (required `endedness` column, `PE`/`SE` enum,
  `coverage = "off"`). Other workflow-level settings include the
  `[[sample_groups]]` table (`name = "cohort"`, `samples = [...]`).
- `metadata_file` is a parse-time `[workflow]` key: edit it in
  `main.oxoflow`; it is not a `[config]` `--arg` override. It is active by
  default, and `endedness_guard` fails closed if the sheet or a sample's
  endedness disagrees with the reads.
- The upstream-removed `slamseq` key is kept as a false tombstone so
  `config_guard` fails fast when set true. On oxo-flow 0.35 other undeclared
  keys are ignored with a warning, so remove obsolete keys.

### Reference, reads and output

| key | default | allowed / units / notes |
|---|---|---|
| `fasta` | "test/fixtures/refs/genome.fa" | path; reference genome FASTA; `.gz` is decompressed automatically before indexing |
| `raw_dir` | "test/fixtures/raw" | directory; `<sample>_R1.fastq.gz` + `_R2.fastq.gz` (PE) or `<sample>_<unit>_R{1,2}.fastq.gz` for multi-pair samples; fixture default `test/fixtures/raw` |
| `out_dir` | "results" | directory; output root (absolute or relative; spaces allowed) |
| `bismark_index` | (empty) | path; optional prebuilt Bismark index archive (`.tar.gz`/`.tar.bz2`); empty builds from `fasta` |
| `bwamem3_index` | (empty) | path; optional prebuilt bwa-mem3 `--meth` index (`.tar.gz`, directory or prefix); empty builds from `fasta` |
| `bwamem3_index_high_memory` | false | bool; use the 192 GB task for building a human/mouse-scale bwa-mem3 index (~170 GB for 3 Gb) |
| `known_splices` | (empty) | path; GTF splice-site file for `aligner = "bismark_hisat"` |
| `use_mem2` | false | bool; use `bwameth.py index-mem2` (only for `aligner = "bwameth"`) |

### Aligner, protocol, methylation calls and alignment options

| key | default | allowed / units / notes |
|---|---|---|
| `aligner` | "bismark" | `bismark` (default), `bismark_hisat`, `bwameth`, `bwamem`, `bwamem3` |
| `taps` | false | bool; TAPS protocol (methylated C reads as T); with `bwamem3`/`bwameth`/`bwamem` selects rastair calling, with `bismark` selects Bismark 5-Base/TAPS mode |
| `illumina_5base` | false | bool; Illumina 5-Base library; same routes as `taps` |
| `five_base_baseq` | 0 | int (Phred); minimum base quality for Bismark 5-Base/TAPS mode; 0 = Bismark default |
| `taps_caller` | "rastair" | `rastair` (default, rastair 0.8) or `rastair2` (rastair 2.2.0; license gate) |
| `accept_rastair2_license` | false | bool; required true for `taps_caller = "rastair2"` (non-commercial research use only) |
| `rastair2_mbias_region` | (empty) | string; `chrom:start-end` M-bias region for rastair 2; empty = first 10 Mb of the longest contig |
| `rastair2_no_ml` | false | bool; pass `--no-ml` to rastair 2 (mutually exclusive with `rastair2_ml_threshold`) |
| `rastair2_ml_threshold` | (empty) | number/string; pass `--ml <threshold>` to rastair 2; empty = no `--ml` flag |
| `rastair2_all_sites` | false | bool; call all sites instead of CpG-only (`--cpgs-only` is the default) |
| `trim_OT` | (empty) | string; explicit `r1_start,r1_end,r2_start,r2_end` TAPS trim; empty = M-bias estimate; skips M-bias |
| `trim_OB` | (empty) | string; explicit `r1_start,r1_end,r2_start,r2_end` TAPS trim; if only one is set the other is treated as `0,0,0,0` |
| `dedup_tool` | (empty) | `""` (auto: dupblaster for `bwamem3`, Picard otherwise), `dupblaster` (only with `bwamem3`), or `picard` |
| `dupblaster_sequencing_duplicates` | false | bool; also mark optical/sequencing duplicates in dupblaster (default marks library duplicates only); warns and is ignored unless dupblaster marks duplicates (i.e. `aligner = bwamem3` and not `dedup_tool = picard`, `with_umi`, `rrbs`, or `skip_deduplication`) |
| `combined_index` | "auto" | `auto` (default; build with `--combined_genome`, use combined set when present, otherwise fall back per strand), `true` (require combined set), `false` (per-strand) |
| `minins` | (empty) | int (bp); minimum insert size for paired-end Bismark alignments; empty = no flag |
| `maxins` | (empty) | int (bp); maximum insert size for paired-end Bismark alignments; empty = no flag (`em_seq` forces 1000) |
| `unmapped` | false | bool; pass `--unmapped` to Bismark and publish unmapped FASTQs under `results/bismark/alignments/unmapped/<sample>/` |
| `cytosine_report` | false | bool; run Bismark `coverage2cytosine --cytosine_report` after extraction |
| `nomeseq` | false | bool; Bismark NOMe-seq mode (`--CX` extraction + `coverage2cytosine --nome-seq`) |
| `comprehensive` | false | bool; merged `CpG_context`/`CHG_context`/`CHH_context` call files instead of per-strand split files |
| `meth_cutoff` | (empty) | signed 32-bit int (string); minimum Bismark methylation-extractor coverage (`--cutoff`); empty or any zero spelling (`0`, `-0`, `00`, `+0`) = no flag, matching upstream Groovy truthiness; non-integers and values outside signed 32-bit range fail in `config_guard` |
| `no_overlap` | true | bool; ignore read-2 methylation overlapping read 1 (paired-end; default true) |
| `ignore_r1` | 0 | int (bases); Bismark `--ignore_r1` 5' R1 ignore |
| `ignore_r2` | (empty) | int (bases) or empty; empty = auto (0 when Trim Galore handles the R2 end, else 2) |
| `ignore_3prime_r1` | 0 | int (bases); Bismark `--ignore_3prime_r1` 3' R1 ignore |
| `ignore_3prime_r2` | (empty) | int (bases) or empty; empty = auto (0 when Trim Galore handles the R2 end, else 2) |
| `relax_mismatches` | false | bool; relax Bismark alignment stringency (`--score_min L,0,-num_mismatches`); incompatible with `local_alignment` on `bismark` |
| `num_mismatches` | 0.6 | float; mismatch penalty for `relax_mismatches` (0.6 allows ~0.6 x read length) |
| `local_alignment` | false | bool; Bismark `--local` soft-clipping; disables combined-index alignment |
| `all_contexts` | false | bool; MethylDackel CHG/CHH contexts in addition to CpG (bwameth/bwamem3 non-TAPS routes) |
| `merge_context` | false | bool; MethylDackel `--mergeContext` |
| `min_depth` | 0 | int; MethylDackel `--minDepth` (0 = tool default) |
| `ignore_flags` | false | bool; MethylDackel `--ignoreFlags` |
| `methyl_kit` | false | bool; emit MethylDackel `*.methylKit` tables instead of bedGraph (`all_contexts` adds the CHG and CHH tables); warns that `run_methylation_summary`/`control_contigs` are ignored on non-TAPS bwa routes (upstream message) |

### Library presets, trimming, skipping and MultiQC

| key | default | allowed / units / notes |
|---|---|---|
| `skip_fastqc` | false | bool; skip raw and trimmed FastQC reports (also removes Trim Galore FastQC) |
| `skip_trimming` | false | bool; skip Trim Galore; standalone FastQC runs and raw/concatenated reads feed aligners |
| `skip_deduplication` | false | bool; skip deduplication and use a canonical staged alignment BAM downstream |
| `skip_multiqc` | false | bool; skip the MultiQC report |
| `cat_fastq` | true | bool; concatenate multi-pair samples (`<sample>_<unit>_R{1,2}.fastq.gz`) before QC/trimming; set false only when every sample has one pair |
| `single_end_mode` | false | bool; route samples by the active `metadata/samples.tsv` `endedness` column (SE/PE, schema-validated; `endedness_guard` fails closed on missing rows or read mismatches) |
| `rrbs` | false | bool; RRBS preset (trimming/alignment/deduplication behavior; compatible with TAPS and UMI) |
| `pbat` | false | bool; PBAT preset |
| `single_cell` | false | bool; single-cell preset (implies non-directional) |
| `zymo` | false | bool; Zymo preset (implies non-directional) |
| `accel` | false | bool; Accel preset |
| `em_seq` | false | bool; EM-seq preset (forces `maxins = 1000` where applicable) |
| `slamseq` | false | bool; removed upstream in 5.0.0; tombstone only — setting true fails in `config_guard` |
| `non_directional` | false | bool; align against all four strands; also passed to Trim Galore with `rrbs` |
| `clip_r1` | 0 | int (bases); Trim Galore `--clip_R1` 5' clip |
| `clip_r2` | 0 | int (bases); Trim Galore `--clip_R2` 5' clip |
| `three_prime_clip_r1` | 0 | int (bases); Trim Galore `--three_prime_clip_R1` 3' clip |
| `three_prime_clip_r2` | 0 | int (bases); Trim Galore `--three_prime_clip_R2` 3' clip |
| `nextseq_trim` | 0 | int (bases); Trim Galore `--nextseq` quality trim |
| `length_trim` | 0 | int (bp); Trim Galore `--length` minimum read length |
| `skip_trimming_presets` | false | bool; do not apply library-preset trimming flags |
| `multiqc_title` | (empty) | string; MultiQC report title; empty = default |

### Optional QC, targeted, controls and UMI branches

| key | default | allowed / units / notes |
|---|---|---|
| `run_qualimap` | false | bool; run QualiMap BamQC (`results/<aligner>/qualimap/bamqc/<sample>/`) |
| `run_preseq` | false | bool; run preseq `lc_extrap` complexity estimate |
| `run_targeted_sequencing` | false | bool; run targeted filtering (single BED or panel manifest), optional HsMetrics/summary |
| `bamqc_regions_file` | (empty) | path; GFF/BED regions for QualiMap `--gff`; requires `run_qualimap` |
| `target_regions_file` | (empty) | path; single-panel target BED; mutually exclusive with `target_panels_manifest` |
| `target_panels_manifest` | (empty) | path; TSV with `panel<TAB>bed` header (or `panel,bed`), unique panel names `[A-Za-z0-9_-]`, existing non-empty BEDs; mutually exclusive with `target_regions_file` |
| `collecthsmetrics` | false | bool; run Picard CollectHsMetrics (single panel or per manifest panel) |
| `run_riker` | false | bool; run riker alignment/insert-size/WGS/GC-bias (and hybcap when targets exist) metrics |
| `run_methurator` | false | bool; run methurator saturation estimate and plot |
| `methurator_minimum_coverage` | "1,10,15" | string; comma list of minimum coverage values (default `1,10,15`) |
| `methurator_t_max` | 10 | int; methurator maximum sequencing depth `t-max` |
| `methurator_compute_ci` | false | bool; compute bootstrap confidence intervals in methurator |
| `run_methylsieve` | false | bool; run methylsieve conversion/M-bias metrics (rastair/TAPS routes only) |
| `run_methylation_summary` | false | bool; run the general methylation summary (also implied by `control_contigs`/`control_fasta`) |
| `control_contigs` | (empty) | string; comma-separated control contig names present in the reference FASTA |
| `control_fasta` | (empty) | path; optional (optionally gzipped) control/spike-in FASTA aligned only on plain `bismark`/`bismark_hisat` routes (not `nomeseq`, not Bismark 5-Base/TAPS); incompatible aligner/mode combinations warn and ignore it like upstream (extension must be `.fa`, `.fasta`, `.fa.gz` or `.fasta.gz`; spaces in the path are allowed in this port); >10 MB warns and skips name/sequence validation |
| `control_reads` | 2000000 | whole-number int (reads); first N reads per sample aligned to the control FASTA (0 = all; default 2000000); non-default values without `control_fasta` warn and are ignored, non-integers fail |
| `with_umi` | false | bool; UMI-aware duplicate marking (fgumi on bwa routes, `deduplicate_bismark --barcode` on Bismark) |
| `umi_read_structure` | (empty) | string; inline UMI structures (one per FASTQ, two for PE, e.g. `8M+T 8M+T`); empty = UMI in last colon-separated read-name field |
| `umi_dedup_strategy` | "adjacency" | `adjacency` (default) or `identity`; passed to fgumi dedup |

## Supported branches and upstream coverage

All 5.0.0 features below are ported unless listed under "Not ported":

| branch | main keys | behavior |
|---|---|---|
| Default Bismark path | (defaults) | Trim Galore 2.7.0 (raw + trimmed FastQC), Bismark 3.6.0 combined CT+GA index/alignment, deduplication, extraction, HTML reports, MultiQC |
| Aligners | `aligner = bismark`, `bismark_hisat`, `bwameth`, `bwamem`, `bwamem3` | per-aligner alignment/dedup/downstream chain; `bwamem3` builds/uses a `--meth` index and deduplicates with dupblaster+mako or Picard |
| TAPS / 5-Base | `taps`, `illumina_5base`, `taps_caller`, `accept_rastair2_license`, `trim_OT`, `trim_OB`, `five_base_baseq` | rastair 0.8 (default) or rastair 2 on bwa routes; Bismark 5-Base/TAPS mode on `aligner = bismark` |
| Bisulfite call options | `cytosine_report`, `nomeseq`, `comprehensive`, `meth_cutoff`, `no_overlap`, `ignore_r1/r2`, `ignore_3prime_r1/r2` | full Bismark extractor options; split calls by default, merged with `comprehensive = true` |
| Presets / trimming / skip flags | `rrbs`, `pbat`, `single_cell`, `zymo`, `accel`, `em_seq`, `non_directional`, `clip_*`, `three_prime_clip_*`, `nextseq_trim`, `length_trim`, `skip_trimming_presets`, `skip_fastqc`, `skip_trimming`, `skip_deduplication`, `skip_multiqc` | upstream library presets and skip switches |
| Single-end mode | `single_end_mode` + active `[workflow] metadata_file` + schema + `endedness_guard` | per-sample PE/SE routing via `metadata/samples.tsv`; schema/read mismatches fail closed |
| Targeted sequencing | `run_targeted_sequencing`, `target_regions_file`, `target_panels_manifest`, `collecthsmetrics`, `bamqc_regions_file` | CpG-boundary widening/filtering, `*.targeted.*`, CollectHsMetrics, per-panel outputs/summaries |
| Optional QC | `run_qualimap`, `run_preseq`, `run_riker`, `run_methurator`, `run_methylsieve`, `run_methylation_summary` | QualiMap, preseq, riker metrics, methurator saturation, methylsieve conversion/M-bias, general methylation summary |
| Controls | `control_contigs`, `control_fasta`, `control_reads` | control-contig exclusion and spike-in control alignment/calls on plain Bismark routes |
| UMI | `with_umi`, `umi_read_structure`, `umi_dedup_strategy` | fgumi on bwa routes; `deduplicate_bismark --barcode` on Bismark routes |
| Extras | `unmapped`, `cat_fastq`, `multiqc_title` | unmapped FASTQ publication, multi-pair concatenation, MultiQC title |

**Not ported (deliberately excluded; not implied):**

| upstream feature | reason |
|---|---|
| Upstream `-profile test_taps` mouse dataset | ~19.5 MB reference fetched from nf-core test-datasets and not committed; the port ships a deterministic synthetic TAPS fixture (`test/fixtures/raw_taps`, generated by `test/fixtures/generate_taps.py`) and makes no upstream-mouse-data comparison |
| riker PDF/RNA/BigWig optional outputs | not requested by the upstream ext.args reproduced here; the ten upstream txt tables are declared and the hybcap txt tables are extra files in `results/riker/` |
| upstream methurator `errorStrategy = ignore` | the port fails loudly instead of silently ignoring a failed saturation estimate |
| Parabricks GPU path | commercial GPU accelerator with no conda pin; not applicable |

## Known limitations

- **Single-end support:** routed through the active, schema-validated
  metadata binding and tested end-to-end on Bismark; bwameth/bwamem support
  mixed PE/SE via shared downstream rules. End-to-end live cluster evidence
  for the SE path on the bench host predates `endedness_guard`; the branch is
  covered by executed rendered-shell/fixture tests in CI and awaits the next
  host live run after merge. rastair 0.8 warns and is not suited to
  single-end TAPS — use `taps_caller = "rastair2"`.
- **Web runner symlink boundary:** the workflow stages references and
  skipped-dedup BAMs as absolute symlinks so multi-GB inputs are not copied.
  These pass local CLI and Slurm output validation, but oxo-flow v0.36.1's
  Web runner rejects archive members and file serving for absolute/`..`
  symlink targets. A Web pull of a run that leaves such a symlink (including
  the default uncompressed reference) fails extraction. Use the CLI or Slurm
  runner (or a `.gz` reference plus no skip-dedup symlinks) for Web runs.
- **Combined index:** Bismark marks combined-index alignment experimental;
  it is not byte-identical to the per-strand path. Set `combined_index =
  "false"` for the per-strand behavior.
- **bwa-mem3 memory:** the default 72 GB bwa-mem3 index budget covers
  references up to ~1.3 Gb and fails fast above that with an actionable
  message; set `bwamem3_index_high_memory = true` for human/mouse references
  or supply a prebuilt index.
- **rastair 2 license:** free for non-commercial research use only;
  commercial use requires a license from Oxford University Innovation and
  the run fails fast unless `accept_rastair2_license = true`.
- **Linux lockfiles:** the committed exact-closure environments target Linux
  x86_64; on other platforms recreate environments from
  `envs/upstream/*.yaml`.
- **Fixture scope:** bundled/synthetic fixtures exercise code paths on tiny
  data; they do not represent real-genome runtime or memory. Excluded
  upstream features are listed above and in `metadata.json`.

## Test

```bash
bash test/run.sh
# optional: point at a specific engine binary
OXO=/path/to/oxo-flow bash test/run.sh
```

Run the suite from the repository root with `oxo-flow`, `bash` and `python3`
available. The suite is offline and **non-destructive**: existing
`results/`, `.oxo-flow/`, `logs/` and `refs/` are backed up to a sibling
backup directory and restored on exit (including on failure); if any restore
step fails the backup is kept and reported and the suite exits nonzero.
`test/preserve_outputs_test.sh` exercises nested/invalid paths, backup and
restore failure injection (including the real `test/run.sh`) and runs first;
`test/check_markdown_tables.py` guards README table syntax. CI installs the
pinned oxo-flow v0.36.1 release (versioned Linux x86_64 asset, SHA-256
verified) and runs `bash test/run.sh`.

What it covers:

- `oxo-flow validate`, `lint` and `dry-run` on the default fixture plan,
  `config_guard` fail-fast cases, branch plan flips (aligners, TAPS/5-Base,
  rastair 2 license gate, targeted/single-panel and multi-panel, QC,
  controls, UMI, skip flags and single-end routing), the exact conda-closure
  verification (`test/check_env_locks.py`) and env/CI pin checks.
- Executed boundary-stub branch tests with numeric assertions and
  failure/rerun injection, mutation checks, expanded-shell `bash -n`
  validation over branch variants, and behavioral regressions for output
  naming, scratch isolation, controls, panels and MultiQC configuration.
- Branch-coverage inventory drift checks: `test/check_branch_coverage.py`
  recomputes every rule's `when`/atoms/default classification and validates
  per-rule execution evidence against the committed
  `test/branch_coverage_inventory.json` using runtime markers emitted only
  by shells that actually executed.
- The full suite passes on the CI-pinned v0.36.1. On oxo-flow 0.38,
  plan-time evaluation of `optional = "any"` inputs can report in-plan
  alternatives as `[skip: optional inputs missing]`; the suite accepts that
  state only for declared optional rules (printing each occurrence) while
  negative gate assertions still reject it, and those rule shells are
  executed separately with deterministic stubs.

### Branch-coverage verification (2026-12-30 audit)

`test/audit_2026_12_30_branch_coverage.sh` is sourced by `test/run.sh` and
covers the gated/optional branches that were absent from the earlier tests:

- **Plan/gate matrices (dry-run):** `run_preseq=true` selects
  `preseq_lcextrap` (Bismark/HISAT2), `preseq_lcextrap_alt` (bwameth/bwamem)
  or `preseq_lcextrap_bwamem3` (bwamem3) and gates the other two off;
  `run_preseq=false` gates all three off. `skip_multiqc=true` gates all four
  aligner MultiQC rules off while keeping `multiqc_versions`;
  `skip_multiqc=false` schedules the aligner's MultiQC rule.
  `config_guard` preset incompatibilities are checked for both Bismark and
  bwamem3 routes.
- **Executed rendered shells with deterministic stubs:** preseq PE/SE and
  bwamem3 deduplicated/fallback paths (numeric `lc_extrap` parsing, stderr
  command logs, failure/empty-output injection, stale/rerun clearing); Trim
  Galore option assembly for `pbat`, `single_cell`, `accel`, `em_seq`,
  `zymo`, `rrbs`/`non_directional`, `skip_trimming_presets` and explicit
  clipping; Bismark aligner options; Bismark extractor
  `no_overlap`/`skip_trimming_presets`; MethylDackel
  `merge_context`/`ignore_flags`; dupblaster
  `dupblaster_sequencing_duplicates`; `bwameth_index` `use_mem2`;
  `samtools_index`, `samtools_index_alignment`,
  `samtools_index_deduplicated`, `samtools_index_deduplicated_bwamem`,
  `samtools_index_deduplicated_bwamem3`; `picard_addorreplacereadgroups`,
  `picard_createsequencedictionary`, `picard_collecthsmetrics`,
  `picard_collecthsmetrics_alt`, `picard_collecthsmetrics_bwamem3`;
  `rastair_mbias_bwameth`, `rastair_mbias_bwamem`, `rastair_call_bwameth`,
  `rastair_methylkit`; and `multiqc_versions`. The tests assert
  command/option assembly, numeric/content output, failure and stale/rerun
  behavior, and scratch cleanup. Picard heap assertions derive the expected
  `-Xmx` from the rendered `effective_memory_mb` value and exercise
  deterministic low/high effective-memory bounds, rather than assuming host
  RAM. Static guards and mutation checks verify the fail-closed stale
  clearing in the hardened shells.
- **Remaining gaps:** these are stub-executed branch tests, not live cluster
  runs; the stubs validate control flow, upstream command/options and
  parsing but not real tool runtime. Only the default paired-end Bismark
  path has a host live run (see the 2027-01-01 matrix below); no full-size
  reference or byte-identical upstream container comparison is claimed.

### Branch-coverage verification (2027-01-01 audit)

`test/audit_2027_01_01_branch_coverage.sh`, `test/check_branch_coverage.py`
and `test/branch_coverage_inventory.json` cover the branch-coverage phase-1
hardening:

- **Endedness root cause and fix.** On the base commit `metadata_file` was
  commented out, so `validate` warned `no metadata row defines a column
  'endedness' but 52 rules reference '{meta.endedness}'` (53 rule blocks
  referenced the placeholder on base, 54 with `endedness_guard`), and
  dry-run shells rendered `endedness=""`. The workflow now activates `metadata/samples.tsv` with a
  required `endedness` enum (`PE`, `SE`) and adds `endedness_guard` as the
  dependency root (`config_guard` depends on it). `validate` loads the
  three fixture rows without the endedness-column warning (validate rc=0;
  base emitted 0 `warning [` lines and head emits exactly 1:
  `warning [SCI-AGG-RACE]` on `endedness_guard`, because the guard fans out
  per sample without keyed outputs — it is shell-only and idempotent;
  `dry-run` emits 0 `warning [` lines). `lint` has 0 errors and on head
  emits 177 `warning [` lines (121 W023, 50 W033, 6 W035) versus 225 on base
  (52 W041 gone; W023 120→121 and W035 3→6, all new ones on `endedness_guard`:
  1 W023 command substitution and 3 W035 glob-without-inputs warnings).
  `dry-run` and expanded shells render `endedness="PE"` / `endedness="SE"`
  with no empty or unexpanded placeholder in either cohort; schema mutations
  produce `META-005` (bad enum) and `META-001` (missing required column);
  guard runtime branches fail closed on missing rows/reads, SE with R2
  (direct and unit), PE without R2, SE without `single_end_mode`, and
  partial multi-unit R1/R2 pairs (see [Single-end mode](#single-end-mode)
  for the SE-only planning-validation caveat and the checkpoint `--rerun`
  caveat). Sibling-prefix probes declare `S1` and
  `S1_extra` together and cover SE `S1` beside unit-named or direct
  `S1_extra` reads, PE `S1` missing R2 with only sibling R2 present,
  `S1_extra` owning its own direct/unit files, and direct/unit mate
  mismatches with accurate missing-unit messages; complete mixed direct+unit
  naming for one sample is rejected. Full-plan/output `cat_fastq` tests run
  dry-run/debug and execute the rendered `cat_fastq_r1` and `cat_fastq_r2`
  shells for SE and PE declared-sibling direct fixtures, sibling unit-named
  fixtures, and mixed direct+unit fixtures: they assert the engine creates
  no `cat_fastq` instance for a direct sibling in the tested two-sample
  `S1`/`S1_extra` fixtures (with nested declared direct siblings `S1`,
  `S1_extra`, `S1_extra_more` the engine does create `cat_fastq_r1_S1_extra`
  from the greedy pattern, but its shell output remains own-only), the
  created instance shell selects only the sample's own reads, outputs
  contain exactly those reads (sorted glob order for mixed direct+unit), and
  mutant runs (declared-sibling exclusion or direct-file inclusion removed)
  reproduce sibling leakage or dropped direct reads with the `mutant` label.
  Mutation self-tests (executed with the `mutant` evidence label) remove the
  SE/R2 check (direct and unit), the SE config gate, the sample-ownership
  filter, declared-sibling direct matching, direct single-pair matching, the
  no-R1 check, the R1->R2 pairing check (direct and partial multi-unit), the
  R2->R1 pairing check, the mixed direct/unit naming check, and the
  `config_guard` dependency; each mutant changes the observed behavior. A
  metadata schema sweep asserts every `{meta.*}` placeholder has a declared
  column.
- **Inventory and drift checker.** `test/branch_coverage_inventory.json`
  covers all 143 rules (142 tool-backed plus shell-only `endedness_guard`):
  the static `when`/atoms/optional-any and default truth table (13 run,
  128 `when_false`, 2 `input_groups` no match), the engine default plan
  listing on oxo-flow 0.38.1 (13 rules / 21 instances run, 103
  `skip_when_false`, 27 absent), and per-rule evidence compiled only from
  runtime markers written by shells that actually executed to their end (or
  explicit final exit). The marker records execution, not success:
  expected-failure/fail-closed probes also contribute evidence, while their
  tests assert the expected pass/fail outcome separately.
  `test/check_branch_coverage.py` recomputes the workflow model, plan and
  evidence, validates summary aggregates (rule/plan/executed counts and
  listings) against the recomputed model/plan/evidence, and checks that each
  recorded evidence instance belongs to the reported rule and matches that
  rule's declared shape and sample set: singleton rules emit only the rule
  name, `input_groups` rules emit `<rule>_<sample>`, and per-sample rules
  emit `<rule>_<group>_<sample>`, with group names from the workflow and
  sample names from the committed `known_sample_names` (the closed set of
  default sample groups, active metadata rows, and deterministic fixture
  variants). Cross-rule names, unknown names, and arbitrary suffixes after a
  real rule prefix (e.g. `bismark_align_cohort_FAKE` or
  `config_guard_FAKE`) are rejected even when the evidence log, inventory
  instance list and summary counts agree. This evidence validation is
  closed-set shape/sample-set validation, not plan/provenance
  authentication: a fabricated line with a real rule and known sample in a
  valid shape (e.g. `fastqc_se_cohort_S1` — `S1` is a known sample even
  though the SE fixture test uses `S3`) is accepted when the evidence log,
  inventory instance list and summary counts agree; the checker does not
  tie each instance to a specific test fixture plan. Evidence lines may
  carry a fifth label field: exact `production` is counted, `mutant` /
  `mutant:*` runs are recorded for audit but excluded from production
  evidence, and any other label (wrong case such as `MUTANT`, empty field,
  typo) is rejected as an error. 26 mutated inventory/evidence checks
  (when/atom, rule additions/removals, config outcomes, metadata rows, plan
  conflicts/listing, runtime evidence, live-observed list, inactive
  metadata, summary aggregate drift,
  wrong-rule/cross-prefix/unknown/fake-suffix/fake-singleton evidence
  instances, `known_sample_names` drift, a production label for an
  unexecuted rule, and invalid evidence labels) plus `mutant` and
  `mutant:<detail>` exclusion checks and a mutated default plan are rejected.
- **Truth table vs engine plans.** A static `when` evaluator is
  cross-checked against engine dry-run plans for 29 PE/SE variants (22 PE,
  7 SE; aligners, 5-Base/TAPS, comprehensive/nomeseq/cytosine, UMI, RRBS,
  targeted/panels, QC, controls, skipped trimming/FastQC,
  `skip_deduplication`), with a negative mutated plan rejected.
- **Executed gated branches.** The new audit adds executed engine-rendered
  shell tests for 32 rules / 37 instances: `endedness_guard`,
  `bismark_5base_se_error`, `control_contigs_check`, `umi_check`,
  `bwamem3_untar`, `fastqc_se`, `trimgalore_se`,
  `bismark_deduplicate_se`, `bismark_report_se`,
  `bismark_methylationextractor_se_comprehensive`,
  `samtools_sort_alignment`, the `samtools_index*` family
  (`samtools_index_alignment`, `samtools_index_deduplicated`,
  `samtools_index_deduplicated_bwamem`,
  `samtools_index_deduplicated_bwamem3`), the Picard MarkDuplicates family
  (`picard_markduplicates`, `picard_markduplicates_bwamem`,
  `picard_markduplicates_bwamem3`), `picard_bedtointervallist`,
  `qualimap_bamqc_alt`, `qualimap_bamqc_bwamem3`, `riker_multi_se`, and
  the fgumi UMI family (`fgumi_fastq_se`, `samtools_dict`,
  `fgumi_zipper`, `fgumi_sort_template`, `fgumi_sort_coordinate`,
  `fgumi_dedup`, `fgumi_runall`, plus bwamem3 sort/dedup variants). Tests
  use deterministic stubs/fixtures, numeric/content assertions, failure
  injection (strict `^error:` checks) and guard mutations; `bwamem3_untar`
  covers single-root archives (strip), flat zero-root and two-root archives
  (no strip), prefix, bad-format and missing-index failures. Combined with
  earlier audits, 137 rules / 160 instances have executed-shell evidence.

| evidence class | rules / instances | scope and limits |
|---|---|---|
| Default live host run `4957d7dc` | 12 / 19 | Default PE Bismark fixture run at base: 0 failures. `endedness_guard` is new in the default plan (2 PE instances on the host) and awaits the next host live run after merge. |
| Executed engine-rendered shells (CI/local) | 137 / 160 | Deterministic stubs/fixtures: validates control flow, command/option assembly, numeric/content outputs, failure/rerun handling and scratch cleanup; not real tool runtime. |
| No completed-shell evidence | 6 rules | `bedtools_intersect_rastair`, `bedtools_intersect_rastair2`, `bismark_coverage2cytosine_5base`, `bismark_deduplicate`, `bwamem3_align_unsorted`, `widen_targets_cpg`. Their gates/atoms/plan classification are checked by the inventory and truth table. `bismark_deduplicate` also has host default live evidence in `4957d7dc`; `bwamem3_align_unsorted` has failure-path stub execution only in `test/audit_fixes.sh` (`STUB_FAIL=1`, error/stale-output assertions) and no completed-shell evidence marker; the other four have neither live nor stub execution evidence. |
| Live full-size/reference or upstream byte-identical comparison | not claimed | Fixtures are tiny and deterministic; stub tests do not replace end-to-end cluster tool execution for gated/optional branches. |

## Fidelity

| Upstream process/rule | oxo-flow rule | Tool (version) | Notes |
|---|---|---|---|
| FASTQC | `fastqc` / `fastqc_se` | fastqc 0.12.1 | runs only with `skip_trimming` (upstream 5.0.0: Trim Galore owns FastQC otherwise); `--memory` derived from task resources (8G/2 CPUs → 4096 MB). The `_se` variant runs the single-end chain (reads named `{sample}.fastq.gz`, outputs `{sample}_fastqc.*`) when `single_end_mode` is on |
| TRIMGALORE | `trimgalore` / `trimgalore_se` (+ `_nofastqc` variants) | trim-galore 2.7.0 | identical 5.0.0 command incl. library-preset clipping and the `--cores` clamp; default `--fastqc_raw --fastqc --fastqc_args '-t cpus'`, raw `*_raw_fastqc.*` in `fastqc/`, trimmed FastQC in `trimgalore/fastqc/`, `.txt` + `.json` reports, `--rrbs --non_directional`. `skip_fastqc` selects the no-FastQC variants (complementary `when` gates; shared trimmed-read paths) |
| BISMARK_GENOMEPREPARATION | `bismark_genomepreparation` | bismark 3.6.0, gzip 1.13 | `--bowtie2` (or `--hisat2` for bismark_hisat), `--combined_genome` unless `combined_index = "false"` or `local_alignment`, `--parallel max(2, cpus/2)`; runs when no prebuilt index is supplied |
| GUNZIP | (merged into the index-preparation shells) | gzip 1.13 | a gzipped reference FASTA is decompressed before index building, as in the upstream fasta_index_methylseq subworkflow |
| UNTAR | `bismark_untar` | tar 1.34 | active only when a prebuilt `--bismark_index` archive is supplied; strips a single top-level directory, like upstream |
| BISMARK_ALIGN | `bismark_align` / `bismark_align_se` | bismark 3.6.0 | identical 5.0.0 flag order; one Bowtie 2 instance per strand with `-p cpus/2` (4 non-directional instances → `-p 3`; combined index → one instance `-p cpus`), `--combined_index` (+ `--combined_index_sequential` for non-directional; Bismark marks this experimental and not byte-identical to per-strand), `--hisat2 -p 12/3/6`, hisat2 splice sites via `known_splices` (materialized into the per-sample scratch dir). Without trimming, raw/concatenated reads are staged as the canonical trimmed names. The `_se` variant drops `--minins`/`--maxins` (upstream `!meta.single_end` gate) |
| BISMARK_ALIGN (5-Base/TAPS) | `bismark_align_5base` | bismark 3.6.0, bwa-mem3 0.18.0 | `--taps --bwamem3` or `--illumina_5base --bwamem3`, `--five_base_index <prefix>` from `refs/Bwamem3Index`, `--genome refs/FastaRef`, `--five_base_baseq` when set, `-p max(2, cpus)`; writes the normal downstream names (the upstream `_bismark_bwamem3_` infix is renamed, see deviations) |
| BISMARK_COVERAGE2CYTOSINE (5-Base/TAPS) | `bismark_coverage2cytosine_5base` | bismark 3.6.0 | `coverage2cytosine --genome refs/FastaRef` (no Bismark index in this mode); same CpG report + context summary outputs |
| BWAMEM3 downstream | `methyldackel_*_bwamem3`, `rastair_*_bwamem3`, `rastair2_*_bwamem3`, `samtools_*_bwamem3`, `qualimap_bamqc_bwamem3`, `preseq_lcextrap_bwamem3` | as their upstream tools | final BAM is the deduplicated `*.markdup.sorted.bam` or, with `skip_deduplication`/`rrbs`, `*.sorted.bam`; MethylDackel files use canonical `*.markdup.sorted_*` names in both modes (deviation) |
| BISMARK_DEDUPLICATE | `bismark_deduplicate` / `bismark_deduplicate_se` | bismark 3.6.0 | identical command plus `--parallel min(cpus, 8)` (5.0.0 BGZF decode/encode threads); `-s`/`-p`; skipped with `skip_deduplication`/`rrbs` like upstream (the alignment BAM is staged canonically instead; see deviation 9 and the `bismark_stage_skipdedup` rules) |
| SAMTOOLS_SORT | `samtools_sort` | samtools 1.25, htslib 1.25 | upstream prefix `${sample}.deduplicated.sorted`; takes the SE deduplicated BAM when the sample is single-end |
| SAMTOOLS_SORT_PRESEQ | `samtools_sort_preseq` | samtools 1.25, htslib 1.25 | sorts the raw pre-deduplication Bismark alignment BAM (upstream prefix `${sample}.preseq.sorted`) for preseq; skipped with `skip_deduplication` or `rrbs` without UMI, where preseq uses the final sorted alignment BAM |
| SAMTOOLS_INDEX | `samtools_index` | samtools 1.25 | identical command |
| BISMARK_METHYLATIONEXTRACTOR | `bismark_methylationextractor` / `_se` (+ `_comprehensive` variants) | bismark 3.6.0 | identical 5.0.0 command on the deduplicated BAM; no `--multicore`/`--buffer_size`; split `CpG_OT`/`CpG_OB`/... calls by default, merged `*_context_*` files with `comprehensive = true`; R2 ignore auto (0 when Trim Galore handles the end, else 2); `--CX` for `nomeseq`; single-end uses `-s` and drops the R2 flags |
| BISMARK_COVERAGE2CYTOSINE | `bismark_coverage2cytosine` / `_nomeseq` | bismark 3.6.0 | off by default; `cytosine_report` writes `{sample}.CpG_report.txt.gz` + `{sample}.cytosine_context_summary.txt` (Bismark 3.6.0 has no CpG `.cov.gz`); `nomeseq` writes the `NOMe.CpG`/`NOMe.GpC` report + cov files and the summary; takes the SE coverage file when the sample is single-end |
| BISMARK_REPORT | `bismark_report` / `bismark_report_se` | bismark 3.6.0 | bismark2report run with the four reports co-located, as in the upstream workdir; the `_se` variant feeds the `*_SE_report.txt` files |
| BISMARK_SUMMARY | `bismark_summary` | bismark 3.6.0 | bismark2summary with upstream BAM-name arguments; per-sample SE/PE detection via a `[ -f ]` probe on the SE alignment report |
| BWAMETH_INDEX | `bwameth_index` | bwameth 0.2.10 | `bwameth.py index`, or `index-mem2` with `use_mem2`; index dir `refs/BwamethIndex` |
| BWAMETH_ALIGN | `bwameth_align` | bwameth 0.2.10, samtools 1.25 | identical command with a per-sample temp `bwameth_ref/` directory of symlinks (5.0.0 fix: never writes into the shared index); one or two reads per sample (SE/PE from its metadata row); raw/concatenated fallbacks with `skip_trimming`; the upstream GPU path (`PARABRICKS_FQ2BAMMETH`) is not ported |
| BWA_INDEX | `bwa_index` | bwa 0.7.19 | `bwa index -p`; fixed 4 threads/24G/24h budget (upstream sizes memory dynamically) |
| BWA_MEM | `bwa_mem` | bwa 0.7.19, samtools 1.22.1 | upstream module env; upstream `sort_bam = true`: `bwa mem \| samtools sort`; index prefix found by globbing `*.amb`; raw/concatenated fallbacks with `skip_trimming` |
| BWAMEM3_INDEX | `bwamem3_index` / `bwamem3_index_high_memory` / `bwamem3_untar` | bwa-mem3 0.18.0 | `index --meth --meth-only --tmp-dir <mktemp dir> --max-memory <FASTA-derived budget> -t cpus -p bwamem3/<fasta>`; a prebuilt `bwamem3_index` may be a `.tar.gz`, a directory or an index prefix. The budget follows upstream (`280 MB * ceil(FASTA/10 Mb) * 2`, ~560 MB per 10 Mb); the default 72G rule covers refs up to ~1.3 Gb and fails fast above that, and `bwamem3_index_high_memory = true` selects the 192G human/mouse-scale rule (deviation 37) |
| BWAMEM3_MEM | `bwamem3_align_unsorted` / `bwamem3_align_sorted` | bwa-mem3 0.18.0, samtools 1.25 | `mem --meth` (bisulfite/EM-seq) or `mem --meth=taps` (TAPS/5-Base), `-K 150000000`, Illumina read group; unsorted + level-1 BAM for dupblaster, or `samtools sort --write-index` with Picard/no dedup |
| DUPBLASTER | `dupblaster` | dupblaster 0.3.1 | default bwa-mem3 dedup: `--single-end-strategy strand-aware/picard-exact`, sequencing-duplicate detection off unless `dupblaster_sequencing_duplicates`, level-1 compression, `--tmp-dir <mktemp dir>` |
| MAKO | `mako` | fg-mako 0.1.8 | coordinate sort + BAI of the dupblaster-marked BAM (`--write-index --max-memory 256M --tmp-dir <mktemp dir>`) |
| SAMTOOLS_INDEX_ALIGNMENTS | `samtools_index_alignment` | samtools 1.25 | index of the sorted alignment BAM (bwameth/bwamem) |
| SAMTOOLS_FLAGSTAT | `samtools_flagstat` | samtools 1.25 | identical command on the pre-deduplication sorted alignment BAM for bwameth/bwamem (or the final UMI-deduplicated BAM on the UMI route); 4 CPUs (5.0.0 resource change) |
| SAMTOOLS_STATS | `samtools_stats` | samtools 1.25 | identical command with `--reference <fasta>` as upstream, on the pre-deduplication sorted alignment BAM for bwameth/bwamem (or the final UMI-deduplicated BAM on the UMI route) |
| SAMTOOLS_IDXSTATS | `samtools_idxstats` | samtools 1.25 | bwamem (pre-dedup sorted alignment BAM) and UMI bwameth/bwamem (final fgumi-deduplicated BAM); `--threads cpus-1` as upstream; non-UMI bwameth has no idxstats upstream and none is planned |
| PICARD_MARKDUPLICATES | `picard_markduplicates` / `picard_markduplicates_bwamem` | picard 3.5.0 | identical args; metrics file is now `*.markdup.sorted.metrics.txt` (5.0.0 naming; was `*.MarkDuplicates.metrics.txt`); -Xmx = 0.8 x memory; per-sample `--TMP_DIR <mktemp dir>` |
| PICARD_ADDORREPLACEREADGROUPS | `picard_addorreplacereadgroups` | picard 3.5.0 | identical args; upstream does not publish this BAM — the port declares it so the DAG can consume it |
| SAMTOOLS_INDEX_DEDUPLICATED | `samtools_index_deduplicated` / `samtools_index_deduplicated_bwamem` | samtools 1.25 | index of the deduplicated BAM |
| METHYLDACKEL_EXTRACT | `methyldackel_extract` / `methyldackel_extract_allcontexts` / `methyldackel_extract_methylkit` / `methyldackel_extract_methylkit_allcontexts` / `methyldackel_extract_bwamem3` / `methyldackel_extract_allcontexts_bwamem3` / `methyldackel_extract_methylkit_bwamem3` / `methyldackel_extract_methylkit_allcontexts_bwamem3` | methyldackel 0.6.1 | same flags and order (CHG/CHH, mergeContext, ignoreFlags, methylKit, minDepth); `--methylKit` suppresses bedGraph output, so the bedGraph rules are gated on `!methyl_kit` and the methylKit rules on `methyl_kit`, each split into CpG and all-contexts (`_CpG`, `_CHG`, `_CHH`) gated rules; stale outputs in every context/format are cleared before each run |
| METHYLDACKEL_MBIAS | `methyldackel_mbias` | methyldackel 0.6.1 | identical command |
| RASTAIR_MBIAS | `rastair_mbias_bwameth` / `rastair_mbias_bwamem` / `rastair_mbias_bwamem3` | rastair 0.8.2 | active with taps/illumina_5base on bwameth/bwamem3 and always on bwamem; skipped when `trim_OT`/`trim_OB` are given |
| RASTAIR_MBIASPARSER | `rastair_mbiasparser` | rastair 0.8.2, r-base 4.4.0 | plot_mbias.R + parse_mbias.R |
| RASTAIR_CALL | `rastair_call_bwameth` / `rastair_call_bwamem` / `rastair_call_bwamem3` | rastair 0.8.2 | trims flow from the mbiasparser CSV, or from `trim_OT`/`trim_OB` (an unset one = `0,0,0,0`), exactly like upstream |
| RASTAIR2_MBIAS | `rastair2_mbias_bwameth` / `_bwamem` / `_bwamem3` | rastair 2.2.0 | `rastair per-read --count-clipped --region ... --guess-read-orientation`, then `rastair mbias --no-vbias --no-gc`; paired-end only; default region is the first 10 Mb of the longest contig; one chosen cutoffs file is published |
| RASTAIR2_CALL | `rastair2_call` | rastair 2.2.0 | `rastair call` with `--cpgs-only` unless `rastair2_all_sites`, `--no-ml` or `--ml <threshold>`, `--unpaired` for single-end, explicit/M-bias trims; VCF + CpG BED + tabix |
| BCFTOOLS_STATS | `bcftools_stats` | bcftools 1.25, htslib 1.25 | `bcftools stats` on the rastair 2 VCF |
| RASTAIR2_SUMMARY | `rastair2_summary` | gawk 5.3.1, gzip 1.15 | upstream `methylation_summary.sh -f rastair2 -n rastair2`; General Statistics, CpG distribution and per-contig MultiQC custom content |
| RASTAIR_METHYLKIT | `rastair_methylkit` | rastair 0.8.2 | `rastair_call_to_methylkit.sh \| gzip` |
| QUALIMAP_BAMQC | `qualimap_bamqc` / `qualimap_bamqc_alt` | qualimap 2.3 | `-p non-strand-specific`, `--gff` with `bamqc_regions_file`, per-sample `_JAVA_OPTIONS` tmpdir, `--java-mem-size` = 0.8 x effective memory (36G -> 29491M, same as before); `--collect-overlap-pairs` only for paired-end samples |
| PRESEQ_LCEXTRAP | `preseq_lcextrap` / `preseq_lcextrap_alt` / `preseq_lcextrap_bwamem3` | preseq 3.2.0 | `-verbose -bam`, `-pe` only for paired-end samples (Bismark/HISAT2, bwameth/bwamem, and bwamem3 with deduplicated-BAM fallback); the `*.command.log` is preseq's own stderr. Like upstream 5.0.0, the Bismark route runs preseq on the sorted pre-deduplication alignment BAM (`samtools_sort_preseq`), or on the final sorted alignment BAM when deduplication is skipped (`skip_deduplication` / `rrbs` without UMI) |
| PICARD_CREATESEQUENCEDICTIONARY | `picard_createsequencedictionary` | picard 3.4.0 | runs only when `collecthsmetrics` is requested, like upstream; targeted env |
| PICARD_BEDTOINTERVALLIST | `picard_bedtointervallist` | picard 3.4.0 | output named `target_regions.intervallist` (fixed name; see deviations); targeted env |
| WIDEN_TARGETS_CPG | `widen_targets_cpg` | bedtools 2.31.1, gawk 5.3.1 | vendored upstream `widen_targets_cpg.sh`: widens target edges that cut a CpG, reports skipped/clipped targets |
| FILTER_BEDGRAPH_TARGETS | `bedtools_intersect` (+ `_bwameth`, `_chg`, `_chh`, `_rastair`, `_rastair2`) | bedtools 2.31.1 | 5.0.0 header-preserving `bedtools intersect -wa -u`; rastair/rastair2 calls are padded to their CpG per strand and restored; outputs `*.targeted.bedGraph` / `*.targeted.bed` |
| FILTER_COV_TARGETS | `filter_cov_targets` | bedtools 2.31.1 | 5.0.0 Bismark coverage filter, output `*.targeted.cov` |
| PICARD_COLLECTHSMETRICS | `picard_collecthsmetrics` / `_alt` / `_bwamem3` / `_panels` | picard 3.4.0 | same intervals for bait and target; runs on the final BAM of every aligner, including TAPS/5-Base, like upstream 5.0.0; `_panels` loops over the multi-panel manifest and writes `<sample>.<panel>.CollectHsMetrics.coverage_metrics` |
| RIKER_MULTI | `riker_multi` / `riker_multi_se` | riker 0.5.0, bedtools 2.31.1 | `riker multi -i <final BAM> --reference <fasta> -o <sample> --threads cpus --tools alignment basic [isize] wgs gcbias [hybcap]`, `--wgs::include-unpaired-reads` for SE, `--hybcap::near-distance 500` with the targets as baits+targets (panel union for a multi-panel run); ten txt tables published, hybcap tables extra, PDF/RNA/BigWig out (deviation 29) |
| METHURATOR_GTESTIMATOR / PLOT | `methurator_gtestimator` / `methurator_plot` | methurator 2.2.0 | `gt-estimator <bam> --fasta <fasta> -@ cpus --outdir . [--compute_ci --rrbs --minimum-coverage --t-max]`, `mv methurator_summary.yml <sample>.yml`, then `plot --summary <sample>.yml`; plots published per sample (upstream's error-ignore policy is a deviation 31) |
| METHYLSIEVE (whole BAM) | `methylsieve_collate` + `methylsieve` | methylsieve 0.3.0, samtools 1.25 | `samtools collate --input-fmt-option 'filter=!(flag & 0xD00)'`, then `methylsieve --chemistry taps\|illumina-5base --sample <id> --mbias-mask --compression-level 1 --control-contig <contig>...`; masked BAM discarded; `*.tsv`/`*.pdf` published per sample |
| METHYLSIEVE_REGIONS + SELECT_REGION_PAIRS | `methylsieve_regions` | methylsieve 0.3.0, samtools 1.25 | one run per panel BED and control contig: `samtools view -F 0xD04 -M -L <bed>` names, `samtools view -P -L <bed> -F 0xD00 -N names` collated; zero templates warns and skips; no `--control-contig` for regions |
| METHYLSIEVE_SUMMARY | folded into `methylsieve` / `methylsieve_regions` | gawk 5.3.1, gzip 1.15 | vendored `methylsieve_summary.sh` (`-r region -k panel\|control`) writes the conversion table and CpG M-bias line graph per run |
| METHYLATION_SUMMARY | `methylation_summary` / `targeted_panels_methylation_summary` | gawk 5.3.1, gzip 1.15 | vendored `methylation_summary.sh` with `-f bedgraph\|rastair\|rastair2`, `-n bismark\|methyldackel\|rastair[2]`, `-c control_contigs`, `-l panel -H` for panels; outputs `*_generalstats/_beta_hist/_contigs/_controls_generalstats_mqc.tsv` |
| FASTQ_CONTROLS_BISMARK | `control_bismark_genomepreparation` + `control_bismark_calls` | bismark 3.6.0 | one control index, then per sample Bismark `--upto control_reads`, and the shared `BISMARK_METHYLATIONEXTRACTOR` module options (`--bedGraph --counts --gzip --report -s\|-p` plus `--comprehensive`, `--cutoff`, `--ignore`, `--ignore_3prime`, PE `--no_overlap`/`--include_overlap`, `--ignore_r2` and the 3' R2 ignore with the same auto defaults, and `--CX` for `meta.controls`), then `coverage2cytosine --CX`; `*.controls.CX_report.txt.gz` + `*.controls.cytosine_context_summary.txt` (and the published canonical `*.controls_splitting_report.txt`) + alignment report; the CX report and alignment report feed the summary; low-read warning |
| CONTROL CONTIG CHECK | `control_contigs_check` | coreutils 9.5 | fails before work when a name is absent from a generated FASTA index; upstream warns when no index exists |
| FGUMI_EXTRACT / FGUMI_FASTQ | `fgumi_extract` / `fgumi_fastq` / `fgumi_fastq_se` | fgumi 0.9.0, gzip 1.14 | read structures or read-name UMIs, UMI-stripped FASTQs fed to Trim Galore; `--annotate-read-names` for Bismark |
| FGUMI_ZIPPER / SORT / DEDUP | `fgumi_zipper` / `fgumi_sort_template` / `fgumi_dedup` / `fgumi_sort_coordinate` | fgumi 0.9.0 | zipper copies UMIs onto bwameth/bwamem alignments, template sort, `dedup --strategy --include-unmapped --include-non-pf-reads`, coordinate sort + index |
| FGUMI_RUNALL / DEDUP / SORT | `fgumi_runall` / `fgumi_dedup_bwamem3` / `fgumi_sort_bwamem3` / `_nodedup` | fgumi 0.9.0, bwa-mem3 0.18.0 | runall extract\|sort with bwa-mem3 `--meth`/`--meth=taps`, dedup unless `skip_deduplication`, coordinate sort + index |
| UMI_CHECK | `umi_check` | coreutils 9.5 | per-sample structure count/M-segment/RRBS-R2/read-name checks before trimming (upstream `checkUmiInput`/`checkUmiReadNames`) |
| BISMARK_DEDUPLICATE (UMI) | `bismark_deduplicate` / `_se` | bismark 3.6.0 | `--barcode --umi_mismatches 0\|1` with `with_umi` (`identity` vs `adjacency`) |
| MULTI-PANEL TARGETED | `widen_targets_cpg_panels` / `filter_bedgraph_panels` / `filter_cov_panels` / `picard_collecthsmetrics_panels` / `target_panels_multiqc_config` | bedtools 2.31.1, picard 3.4.0 | explicit `target_panels_manifest`; per-panel widened BEDs, filtered `*.targeted.*`, HsMetrics and generated MultiQC sections; declared directory/TSV aggregates (deviation 30) |
| UNMAPPED | `bismark_unmapped` / `bismark_unmapped_se` | coreutils 9.5 | publishes `*.fq.gz_unmapped_reads_1.fq.gz` / `_2` (SE `*_unmapped_reads.fq.gz`) in `results/bismark/alignments/unmapped/<sample>/` (deviation 34) |
| MULTIQC | `multiqc` / `multiqc_bwameth` / `multiqc_bwamem` / `multiqc_bwamem3` | multiqc 1.35 | one rule per aligner branch; feeds the 5.0.0 inputs: Trim Galore JSON reports, raw + trimmed FastQC zips (plus standalone zips with `skip_trimming`), bismark/samtools/picard/qualimap/preseq files, rastair 2 bcftools stats + summaries, the dupblaster/fgumi custom-content tables, methylsieve/general-summary/riker/methurator content, the Bismark alignment-mode table and the per-panel HsMetrics sections; the `multiqc_config_trimgalore_fastqc.yml` split gives separate "FastQC (raw)" and "FastQC (trimmed)" sections and its module order (including `riker` and `bcftools`) matches upstream 5.0.0 |
| SAMTOOLS_FAIDX | `samtools_faidx` | samtools 1.25, htslib 1.25, gzip 1.13 | stages the reference at `refs/FastaRef/reference.fa`; upstream gate (bwameth/bwamem/collecthsmetrics) reproduced |
| softwareVersionsToYAML + collectFile | `multiqc_versions` | — | upstream extracts versions at runtime; the port pins every supported 5.0.0 module version statically with the upstream snapshot keys/values, including `GUNZIP` (`gunzip: 1.13`), `CAT_FASTQ` (`cat: 9.5`), `SAMTOOLS_COLLATE` and `SELECT_REGION_PAIRS` (`samtools: 1.25`), the alias-specific local bedtools/bismark/samtools/untar/fgumi/methylsieve/summary keys, and `METHYLATION_SUMMARY` with gawk only (upstream emits no gzip entry); unsupported Parabricks keys are omitted (deviation 40) |
| CAT_FASTQ | `cat_fastq_r1` / `cat_fastq_r2` | coreutils 9.5 | ported via the engine's `input_groups` primitive: one instance per sample with >1 fastq pair, R1s and R2s concatenated into `results/fastq/<sample>_R{1,2}.fastq.gz`; single-pair samples pass through unchanged |

Additional notes: single-end samples are supported via the engine's
metadata binding (see Usage); `--save_*` / `publish_dir_mode` params are N/A
(oxo-flow publishes every declared output); per-process `withName:` resource
overrides are baked into `[rules.resources]` (upstream labels
process_single/low/medium/high + BISMARK_ALIGN 8d / 32G, DEDUPLICATE 2d /
8 threads, METHYLATIONEXTRACTOR 1d / process_medium).

## Documented deviations

Each item below is cosmetic, a mechanism swap, or an explicitly recorded
limitation — never a silent claim of parity.

1. **bismark_hisat output names** — hisat2-mode alignments are renamed from
   `_bismark_hisat2_` to canonical `_bismark_bt2_` names so the shared
   downstream chain works unchanged.
2. **`--known-splicesite-infile`** — upstream's process substitution `<(...)`
   is replaced by materializing the same splice-site list to a temp file.
3. **`--PROGRAM_RECORD_ID null`** — passed as a bare word (the upstream
   quotes are Groovy escaping).
4. **preseq `*.command.log`** — oxo-flow has no Nextflow `.command.err`, so
   the port's log is preseq's stderr (the informative part of upstream's
   log).
5. **Canonical staging names** — the Bismark index dir always contains the
   FASTA as `reference.fa`; bwameth/bwamem/targeted branches use
   `refs/FastaRef/reference.fa` + `refs/RefDict/reference.dict`; targeted
   intervals are `target_regions.intervallist`.
6. **Environments consolidated** — decompression tools are merged into the
   consuming tool environments, and rastair 0.8's upstream envs are merged
   into one (`rastair=0.8.2` + `r-base=4.4.0`); rastair 2 keeps its
   `htslib=1.24`/`rastair=2.2.0` pins plus `r-base=4.4.3`.
7. **TAPS on the bismark aligner** — runs Bismark's own 5-Base/TAPS mode
   (bwa-mem3 alignment, Bismark calls); rastair does not run on that branch.
8. **`bwa_index` resources** — fixed 4 threads / 24 GB / 24 h instead of
   upstream's `5.37 x fasta.size()` dynamic memory.
9. **`skip_deduplication`/`rrbs`** — downstream rules consume a canonical
   deduplicated-name symlink to the alignment BAM, so extraction, reports,
   MethylDackel, QualiMap, preseq, riker and methurator see the same
   pre-dedup bytes under the deduplicated name (upstream passes the
   alignment BAM directly). The rastair 0.8/2 mbias and call rules also
   accept the pre-dedup sorted alignment BAM under
   `results/<aligner>/alignments/<sample>.sorted.bam` as a fallback when the
   canonical deduplicated BAM is absent (matching upstream `isTaps()`, which
   consumes `ch_bam` whether or not duplicates were marked); the
   deduplicated BAM is preferred whenever present.
10. **MethylDackel `--methylKit`** — the tool emits only `*.methylKit` files
    with that flag, so upstream's single `METHYLDACKEL_EXTRACT` is split into
    gated bedGraph (on `!methyl_kit`) and methylKit (on `methyl_kit`) rules,
    each further split into CpG and all-contexts rules because oxo-flow
    declares every output. Output names and flag order follow upstream; the
    all-contexts methylKit tables are `_CpG`, `_CHG` and `_CHH`.
    With `--methylKit` the bedGraph outputs are not produced, so the
    `methylation_summary` rule and its MultiQC staging are skipped on the
    non-TAPS bwa routes (as upstream); the Bismark routes are unaffected.
    General `methylation_summary` is also skipped on the rastair 2 route and
    for Bismark NOMe, matching upstream `main.nf`; targeted panel summaries
    keep upstream's narrower gates.
11. **MultiQC per aligner** — one `multiqc` rule per aligner branch;
    conditional extras (QualiMap dirs, preseq logs, HsMetrics/Picard
    metrics) are staged in-shell when they exist. Summary directories
    (`methylation_summary`, `targeted/panels/methylation_summary`,
    `targeted/panel_summary`, `rastair2/summary`) are staged only when their
    effective upstream route is active, and staged summary tables are
    validated non-empty before multiqc runs, so stale directories from an
    earlier configuration are never picked up.
12. **CAT_FASTQ** — split into `cat_fastq_r1`/`cat_fastq_r2`; downstream
    rules fall back to the raw pair (or concatenated > raw with
    `skip_trimming`).
13. **Single-end via engine metadata** — upstream derives `single_end` per
    row from the absence of `fastq_2` in the samplesheet; the port looks up
    each sample's `endedness` from the active, schema-validated
    `metadata/samples.tsv` (`{meta.endedness}`), keeps the SE chain gated on
    `config.single_end_mode` (false by default), and adds `endedness_guard`
    to fail closed when the sheet is missing/invalid or disagrees with the
    reads: missing row, missing R1, PE without a matching R2 for every R1
    unit (or R2 unit without R1), SE with an R2 unit, SE without
    `single_end_mode = true`, partial multi-unit pairs (upstream 5.0.0
    likewise rejects mixed single-end/paired-end datatypes across runs of a
    sample), or mixed direct single-pair/unit naming for one sample (with a
    distinct missing-mate/mixed-naming error). The guard and
    `cat_fastq_r1`/`cat_fastq_r2` share the same ownership rules: a direct
    `<sample>_R{1,2}.fastq.gz` file belongs to the declared sample of that
    exact name, remaining files use the exact greedy group-key parser, and
    `cat_fastq` includes the sample's own direct file while excluding files
    owned by declared siblings, so prefix-sharing sample ids
    (`S1`/`S1_extra`) cannot contribute each other's reads and mixed
    direct/unit concatenation is deterministic in sorted glob order.
    **Compatibility note:** because the sheet is active by default with
    `coverage = "off"`, `validate`/`dry-run` accept a sample with no row, but
    `endedness_guard` fails that sample at run time (`endedness ''`); every
    sample in a run must have a row in `metadata/samples.tsv` (upstream also
    requires every sample to appear in the samplesheet).
14. **Cohort SE detection** — `bismark_summary` and `multiqc` probe for SE
    report names at run time and list both name sets.
15. **Methylation extractor memory** — one 72 GB rule covers both default
    and `nomeseq` extraction (upstream uses 36 GB normally and 72 GB for
    NOMe).
16. **`comprehensive` variants** — split (default) and merged call files are
    separate gated rules sharing one shell; `bin/bismark_move_calls.sh`
    writes a valid empty gzip placeholder only for contexts the extractor
    log reports empty, verifies every gzip with `gzip -t`, and treats a
    missing context with no such log line as fatal.
17. **FastQC without fastqc** — `skip_fastqc` and default paths are separate
    Trim Galore rules with complementary `when` gates sharing the trimmed
    read/report paths.
18. **`--unmapped` outputs** — Bismark's unmapped files are published under
    `results/bismark/alignments/unmapped/<sample>/` (PE:
    `<sample>_1_val_1.fq.gz_unmapped_reads_1.fq.gz` and `_2`; SE:
    `<sample>_trimmed.fq.gz_unmapped_reads.fq.gz`). Per-sample stale staging
    and output files are cleared first and incomplete pairs/move failures
    fail closed; zero unmapped reads leave an empty directory.
19. **rastair 0.8 single-end warning** — the rastair 0.8 call rules log
    upstream's warning on single-end samples and continue; use
    `taps_caller = "rastair2"` for single-end TAPS.
20. **`taps` does not change `aligner`** — upstream's dynamic
    `aligner = params.taps ? 'bwamem3' : 'bismark'` cannot be a literal
    oxo-flow default: `taps = true` alone keeps `bismark` (Bismark
    5-Base/TAPS mode); the rastair route requires
    `aligner = "bwamem3"` explicitly.
21. **5-Base/TAPS output names** — `*_bismark_bwamem3_*` alignments are
    renamed to canonical `*_bismark_bt2_*` names so the shared chain works
    unchanged.
22. **bwamem3 downstream names with skipped dedup** — MethylDackel files use
    canonical `<sample>.markdup.sorted_*` names via a staged symlink; the
    final BAM keeps upstream's `*.sorted.bam` name.
23. **rastair 2 files** — only the chosen longest-contig cutoffs file is
    published (upstream publishes all per-contig cutoffs); rastair 2
    summary tables are staged per sample under
    `results/rastair2/summary/<sample>/` and fed to MultiQC.
24. **dupblaster intermediate** — `results/bwamem3/deduplicated/dupblaster/<sample>.markdup.bam`
    is declared for the DAG (upstream publishes only metrics and mako's
    BAM); dupblaster `sequencing-units`/`spectrum`/PDF outputs are not
    declared.
25. **Targeted panel input and coverage naming** — multi-panel runs use the
    explicit `target_panels_manifest` TSV instead of a comma-separated
    `--target_regions_file` list (a comma list is rejected); per-panel files
    keep upstream `<source>.<panel>.targeted.*` names while single-panel
    `*.targeted.cov`/`*.targeted.bedGraph` use canonical sample names.
26. **rastair 2 M-bias report on macOS** — the rule prepends a GNU-compatible
    `zcat` shim (`gzip -cd`) to PATH for `QC_report.Rmd`; no change on Linux.
27. **Consolidated release environments** — riker, methylsieve, the region
    selector, summary helpers and fgumi are merged into four envs
    (`riker`, `methylsieve`, `fgumi`, `fgumi_runall`); tool versions are
    unchanged.
28. **Skipped-deduplication BAM names** — canonical deduplicated-name
    symlinks keep call, HTML and MultiQC names identical across dedup modes;
    the final BAM carries the canonical deduplicated name.
29. **riker outputs** — the ten upstream txt tables are declared; `--hybcap`
    also writes `*.hybcap-metrics.txt`/`*.hybcap-per-target.txt` into
    `results/riker/` (extra undeclared files MultiQC still reads; both
    optional because riker 0.5.0 writes no per-target table for BED3
    targets). PDF, RNA and BigWig outputs are not declared.
30. **Multi-panel layout** — per-panel files are published under
    `results/targeted/panels/{widened,bedgraph,coverage,enrichment_metrics,methylation_summary}/...`
    with an aggregate `panels.tsv`; extraction/HsMetrics loop over panels
    within one per-sample task. Per-panel MultiQC sections are generated from
    the manifest.
31. **methurator error policy** — upstream sets `errorStrategy = ignore`;
    the port's rules fail loudly (a missing summary is not silently
    accepted).
32. **Spike-in control semantics and implementation** —
    `control_bismark_genomepreparation` + `control_bismark_calls` consolidate
    upstream's control subworkflow so intermediate BAM/coverage stay out of
    the published tree; `control_bismark_calls` runs the shared
    `BISMARK_METHYLATIONEXTRACTOR` flags (`--comprehensive`, `--cutoff`,
    `--ignore`, `--ignore_3prime`, paired-end overlap and R2 ignore options,
    `--report`, `--CX`) and publishes the extractor splitting report under
    the canonical `{sample}.controls_splitting_report.txt` name (upstream
    `controls.*_splitting_report.txt`). Fail/warn semantics follow upstream
    5.0.0: the effective `control_fasta` gate is plain
    `bismark`/`bismark_hisat` without `nomeseq` and without Bismark
    5-Base/TAPS (`main.nf`); `control_fasta` on another aligner or with
    `nomeseq` warns and is ignored, and `nomeseq` warns once for
    `run_methylation_summary`/`control_contigs`/`control_fasta`;
    `control_reads` outside its default without `control_fasta` warns;
    `methyl_kit` warns that `run_methylation_summary`/`control_contigs` are
    ignored on non-TAPS bwa routes; only missing/malformed control FASTA
    files fail before work. `control_fasta_check` implements upstream
    `checkControlFasta` (no sequences, empty records, invalid or duplicate
    names fail with the upstream wording and order; a >10 MB FASTA warns and
    skips name/sequence validation; a `.gz` name is reported without `.gz`).
    Deliberate departure from upstream `nf-schema`: the port accepts spaces
    in the `control_fasta` path (its pattern `^\S+\.fa(sta)?(\.gz)?$`
    would reject them), while still requiring one of the four suffixes; and
    `control_reads` / `meth_cutoff` are validated as whole/32-bit integers in
    `config_guard` rather than by nf-schema coercion. `control_bismark_calls`
    emits upstream's `controlReadsWarning` four message variants (zero/few
    unique reads, sub-sampled by `control_reads` or not, read/read-pair
    unit). When a sample's control calls or alignment report are missing,
    `methylation_summary` prints upstream's "No spike-in control calls for
    sample ..." warning and summarises the sample without controls (upstream
    `log.warn` + continue); copy failures still fail closed. `control_contigs`
    is checked against the FASTA index whenever one is built (upstream
    otherwise warns).
33. **methylsieve file layout** — metrics are published under
    `results/methylsieve/<sample>/` and
    `results/methylsieve/regions/<sample>/`; the masked BAM is discarded;
    the conversion-matrix TSV/PDF is kept; `METHYLSIEVE_SUMMARY` is folded
    into the same rules.
34. **`--unmapped` file layout** — files are published in
    `results/bismark/alignments/unmapped/<sample>/` (same file names inside,
    per-sample directory) rather than flat in
    `results/<aligner>/alignments/unmapped/`.
35. **Per-sample scratch directories** — rules that need temporary space
    create a private `mktemp -d "${TMPDIR:-/tmp}/<rule>[.<sample>].XXXXXX"`
    directory and remove it with an `EXIT` trap; `--tmp-dir`/`--TMP_DIR`/
    `_JAVA_OPTIONS`/`-T` point there, and MethylDackel stages its BAM/BAI as
    symlinks inside that scratch. No scratch is written into the shared repo
    root.
36. **Declared symlink outputs and the Web boundary** — `samtools_faidx`
    declares `refs/FastaRef/reference.fa` (an absolute symlink to an
    uncompressed FASTA, or a decompressed regular file for `.gz`), and other
    index/skip-dedup rules publish canonical absolute symlinks similarly.
    These pass local CLI and Slurm output validation including
    `--verify-outputs`/`--rerun`. The v0.36.1 Web remote-pull/result archive
    rejects symlink members with absolute or `..` targets and Web file
    serving refuses terminal symlinks, so a Web pull of a run that leaves
    such a link fails extraction (including the default uncompressed fixture
    reference). Use CLI/Slurm for uncompressed references, or a `.gz`
    reference plus no skip-dedup symlinks, if Web archiving is needed.
37. **bwa-mem3 index memory** — upstream sizes memory dynamically at
    `280 MB * ceil(FASTA_size/10 Mb) * 2` (~560 MB per 10 Mb, ~168 GB for a
    3 Gb genome); static oxo-flow resources cannot follow input size. The
    port computes the required `--max-memory` from the staged FASTA and
    fails closed before invoking bwa-mem3 when it exceeds the task
    allocation. The default `bwamem3_index` rule keeps a 72 GB budget (up to
    ~1.3 Gb references); `bwamem3_index_high_memory = true` selects the
    192 GB rule (or supply a prebuilt `bwamem3_index`).
38. **Exact conda closure lockfiles** — direct upstream pin manifests live in
    `envs/upstream/*.yaml`; every rule uses `envs/<name>.lock.yml`, solved
    for linux-64 with conda-forge + bioconda (`nodefaults`) and pinned to
    `channel::name=version=build`. `envs/closure-manifest.json` records the
    exact package set and source SHA-256; `test/check_env_locks.py` requires
    each lockfile to match (no missing/extra package, every direct pin
    present) and its optional `--solve` re-solves and compares. The
    lockfiles target Linux x86_64; other platforms can recreate
    environments from `envs/upstream/*.yaml`.
39. **Preseq pre-deduplication BAM publication** — upstream
    `SAMTOOLS_SORT_PRESEQ` keeps its sorted pre-deduplication Bismark
    alignment BAM only in the Nextflow work directory (publishDir
    disabled); the port publishes it as
    `results/bismark/alignments/<sample>.preseq.sorted.bam` because every
    declared oxo-flow output is published. Preseq consumes it exactly as
    upstream does; with `skip_deduplication` or `rrbs` (without UMI) the
    rule is skipped and preseq uses the final sorted alignment BAM.
40. **Static software versions file uses upstream emitted keys** —
    upstream's `softwareVersionsToYAML` uses Nextflow `task.process` aliases
    (`BISMARK_GENOMEPREPARATION_BOWTIE`, `SAMTOOLS_INDEX_ALIGNMENTS`,
    `SAMTOOLS_SORT_PRESEQ`, `UNTAR_BISMARK`, `FGUMI_SORT_TEMPLATE`,
    `METHYLSIEVE_REGIONS`, `METHYLATION_SUMMARY_TARGETS`,
    `WIDEN_TARGETS_CPG`, `FILTER_BEDGRAPH_TARGETS`, `FILTER_COV_TARGETS`,
    `MERGE_TARGETS`, ...) and topic/old-style module versions (`GUNZIP`,
    `CAT_FASTQ`, `SAMTOOLS_COLLATE`, `SELECT_REGION_PAIRS`).
    `multiqc_versions` ships all supported upstream snapshot keys and values
    statically (including `bwa: 0.7.19-r1273` and `METHYLATION_SUMMARY` with
    gawk only; upstream emits no gzip entry there), plus consolidated keys
    for ported branch names; the unsupported Parabricks GPU keys
    (`PARABRICKS_FQ2BAM`, `PARABRICKS_FQ2BAMMETH`) are deliberately omitted.
    The file is still static (not runtime-probed), so it reports the pinned
    environment versions rather than probing binaries.
41. **Hardened rastair 0.8/2 and bcftools rules** — all rastair 0.8 rules
    (`rastair_mbias_bwameth`, `rastair_mbias_bwamem`,
    `rastair_mbias_bwamem3`, `rastair_mbiasparser`, `rastair_call_bwameth`,
    `rastair_call_bwamem`, `rastair_call_bwamem3`, `rastair_methylkit`), the
    three `rastair2_mbias_*` rules, `rastair2_call`, `rastair2_summary` and
    `bcftools_stats` run under `set -euo pipefail`; every one creates a
    private `mktemp -d "${TMPDIR:-/tmp}/<rule>.<sample>.XXXXXX"` scratch with
    an `EXIT` trap, clears its rule-scoped outputs before starting, writes
    tool output in scratch and moves it into the declared path fail-closed.
    `rastair2_summary` runs `bin/methylation_summary.sh` from that scratch
    directory with absolute input paths, publishes every non-empty
    `*_mqc.tsv` table, and fails closed on missing/empty input, a non-zero
    tool exit, an empty table, or no tables; this intentionally departs from
    upstream's `optional: true` behaviour when a sample has zero covered
    CpGs and writes no sample tables (upstream silently emits none). A
    failing tool, missing input BAM/table, empty output, missing PDF/HTML or
    zero-byte VCF/BED/stat table fails the rule. The rastair 0.8/2 mbias and
    call rules select the canonical deduplicated BAM when present and fall
    back to the pre-dedup sorted alignment BAM otherwise, failing when
    neither exists. Trims are read from `trim_OT`/`trim_OB` or the parser
    CSV exactly as before. `rastair2_call` still accepts an empty cutoffs
    file (no M-bias estimate); the rastair2 mbias rules still warn on zero
    CpG sites but fail when the M-bias HTML is missing or
    `select_mbias_cutoffs.sh`/the parser fails.

## Source

Ported from **[nf-core/methylseq](https://github.com/nf-core/methylseq)**,
version `5.0.0` (MIT) at commit
`46c8b0a474ec379d4bd6b20d7f496c7d32455cc5`. This port is maintained
independently; created 2026-08-15, and may lag behind upstream releases.
Full upstream attribution is in [NOTICE.md](NOTICE.md).

## License

Apache-2.0. Copyright (c) 2026 oxo-flow-community. Upstream
(nf-core/methylseq) is MIT — see [NOTICE.md](NOTICE.md) and
`LICENSE.upstream`.
