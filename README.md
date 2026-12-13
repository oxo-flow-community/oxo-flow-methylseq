# oxo-flow-methylseq — Bisulfite methylation analysis: alignment, methylation calls and QC

<!-- oxo-flow-badges:start -->
[![oxo-flow](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-rating.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
[![live](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-live.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
[![upstream](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-upstream.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
<!-- oxo-flow-badges:end -->

> ⇄ Official port of [`nf-core/methylseq`](https://github.com/nf-core/methylseq) @ `5.0.0` — Phase 1 mirrors the default Bismark path with the 5.0.0 tools and pins; excluded features are listed below. Part of the [oxo-flow-community catalog](https://oxo-flow-community.github.io/).

[![CI](https://github.com/oxo-flow-community/oxo-flow-methylseq/actions/workflows/ci.yml/badge.svg)](https://github.com/oxo-flow-community/oxo-flow-methylseq/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

> **Refresh status: Phase 1 of the 4.2.0 → 5.0.0 port.** The default
> Bismark path is migrated to the 5.0.0 tools and semantics (Bismark 3.6.0
> with the combined CT+GA index, Trim Galore 2.7.0 with raw + trimmed
> FastQC, 5.0.0 R2 ignore defaults, samtools/htslib 1.25, Picard 3.5.0/3.4.0,
> MultiQC 1.35, split methylation calls, 5.0.0 Picard metrics naming).
> The 5.0.0-only bwa-mem3, rastair2, methylsieve, riker, methurator,
> UMI/fgumi, 5-Base, spike-in-control and multi-panel targeted features are
> **not ported**; they are listed one by one under [Upstream 5.0.0 feature
> inventory](#upstream-500-feature-inventory) with the reason and the
> upstream evidence. Do not read this release as 5.0.0 feature parity.

Run end-to-end bisulfite methylation analysis (WGBS, and RRBS-compatible) of
paired-end reads (default) and single-end reads (upstream `single_end`
samplesheet column — ported via the engine's metadata binding, see Usage):
Trim Galore 2.7.0 adapter trimming with raw and trimmed FastQC reports,
alignment with any of the four ported upstream aligners — **Bismark
(bowtie2, default)**, Bismark hisat2, **bwameth** (bwa-meth) or **BWA-MEM** —
PCR-deduplication, samtools sort/index, methylation calls (bismark
methylation extraction, MethylDackel on the bwameth branch, rastair 0.8 for
TAPS), per-sample and project-wide Bismark HTML reports, and a final MultiQC
1.35 report. Optional upstream branches (off by default, same gates as the
upstream params): QualiMap BamQC, preseq complexity estimates, targeted-
sequencing analysis (bedtools intersect + Picard HS metrics), MethylKit
output and all-context (CHG/CHH) calls. The standalone FastQC process runs
only with `skip_trimming`; in the default path Trim Galore writes both the
raw (`*_raw_fastqc`) and trimmed FastQC reports, exactly as upstream 5.0.0.

## Changes in this refresh (4.2.0 → 5.0.0, Phase 1)

- **Bismark 0.25.1 → 3.6.0** for genome preparation, alignment,
  deduplication, methylation extraction, coverage2cytosine, report and
  summary. Alignment now uses one Bowtie 2 instance per strand with
  `-p cpus/2` (one instance with all CPUs for a combined index) instead of
  the `--multicore` fork model; HISAT2 gets an explicit `-p` (12 combined,
  3 non-directional, otherwise 6) because its output depends on the thread
  count.
- **Combined CT+GA Bismark index by default** (`config.combined_index`,
  `auto`/`true`/`false`): the port builds the index with
  `--combined_genome` and aligns with `--combined_index` when the
  `Bisulfite_Genome/Combined/` set is complete; a prebuilt index without it
  falls back to per-strand alignment with a warning, and `true` makes that a
  hard error, like upstream. `local_alignment` disables combined-index
  alignment; `combined_index = true` with `local_alignment` (or a
  non-Bismark aligner) fails fast in `config_guard`, while `"auto"` falls
  back.
  Bismark documents combined-index alignment as experimental and
  concordance-gated (**not byte-identical** to the faithful per-strand path);
  `combined_index = "false"` restores the 4.2.0 per-strand behavior.
- **Trim Galore 0.6.10 → 2.7.0** (the Rust rewrite): bundled FastQC, raw
  (`--fastqc_raw`) and trimmed (`--fastqc`) reports, JSON trimming reports,
  gzip level 2, the R2 3' poly-G fix, and `--rrbs --non_directional` now
  reaches Trim Galore.
- **FastQC gating changed**: the standalone FastQC process runs only with
  `--skip_trimming`; `--skip_fastqc` also removes Trim Galore's FastQC
  reports. Trim Galore requests 12 CPUs / 4 GB; FastQC 2 CPUs / 8 GB.
- **R2 ignore defaults are estimated** like upstream 5.0.0
  (`ignore_r2`/`ignore_3prime_r2` default to 0 when Trim Galore handles that
  R2 end, otherwise 2; set a number to override).
- **samtools/htslib 1.22.1 → 1.25** (samtools and bwameth rules; the BWA-MEM
  module keeps its upstream 1.22.1 env), **Picard 3.4.0 → 3.5.0** for
  MarkDuplicates/AddOrReplaceReadGroups (the targeted modules keep upstream's
  3.4.0 pin), **MultiQC 1.32 → 1.35** (reads Trim Galore JSON reports; raw
  and trimmed FastQC get separate sections), **bwameth 0.2.9 → 0.2.10**.
- **Output naming**: Picard MarkDuplicates metrics are now
  `*.metrics.txt` (was `*.MarkDuplicates.metrics.txt`); Trim Galore's raw
  FastQC files are `*_raw_fastqc.{html,zip}` and its trimming reports come
  as `.txt` + `.json`. Bismark 3.6.0's `coverage2cytosine` contract is fixed:
  `cytosine_report` writes `{sample}.CpG_report.txt.gz` +
  `{sample}.cytosine_context_summary.txt` (there is **no** CpG `.cov.gz`),
  and `nomeseq` writes the `NOMe.CpG`/`NOMe.GpC` report + cov files.
- **Absolute `fasta`/`out_dir` paths are supported**: reference staging uses
  absolute-path-aware symlinks, and the Bismark report/summary and MultiQC
  staging no longer prefix absolute inputs with `$PWD`; qualimap/MultiQC
  cleanup uses relative deletion so it passes the engine's recursive-deletion
  safety guard.
- **Split Bismark methylation-call files are the default**
  (`comprehensive = false`, matching upstream); `comprehensive = true`
  selects the merged `CpG_context`/`CHG_context`/`CHH_context` variant as a
  separate gated rule. bedGraph/coverage/report/M-bias names are unchanged.
- **`--slamseq` removed** (upstream breaking change: Bismark 3.x has no
  SLAM-seq mode). `slamseq` is kept only as a tombstone key that
  `config_guard` rejects at launch; undeclared config keys in general are
  ignored by engine 0.35 with a warning and must be removed.
- **`--skip_trimming` now works**: raw or concatenated reads are staged as
  the canonical trimmed names and consumed by every aligner; the standalone
  FastQC process runs. (Previously the aligner rules only declared the
  trimmed inputs.)
- Not changed: the four 4.2.0-era aligners, rastair 0.8 TAPS,
  MethylDackel, QualiMap, preseq, single-panel targeted sequencing, and the
  single-end metadata binding. The 5.0.0-only features are excluded
  explicitly — see the inventory below.

## Installation

### 1. Install oxo-flow

Requires **oxo-flow >= 0.35.0** (the engine version this release is tested
against; the workflow uses the metadata binding, `input_groups`,
`expand_inputs` and rule `extends`, and the CI pins v0.35.0). Recommended:
the prebuilt release binary for Linux x86_64:

```bash
curl -fL -o oxo-flow.tar.gz \
  https://github.com/Traitome/oxo-flow/releases/download/v0.35.0/oxo-flow-v0.35.0-x86_64-unknown-linux-gnu.tar.gz
tar xzf oxo-flow.tar.gz
sudo mv oxo-flow /usr/local/bin/
```

Alternatively via conda:

```bash
conda install -c bioconda oxo-flow-cli
```

Note the conda package may lag behind releases; other platform binaries are
available on the [releases page](https://github.com/Traitome/oxo-flow/releases).

### 2. Get this workflow

```bash
git clone https://github.com/oxo-flow-community/oxo-flow-methylseq.git
cd oxo-flow-methylseq
```

### 3. Requirements

- **Reference data** — a reference genome FASTA (`config.fasta`); a gzipped
  FASTA is decompressed automatically before indexing. The Bismark (bowtie2)
  bisulfite index is built automatically from it on the first run
  (`bismark_genomepreparation`), with the combined CT+GA set by default, so
  no prebuilt index is required; a prebuilt index archive can be supplied
  with `config.bismark_index` (untarred by `bismark_untar`, like the
  upstream `--bismark_index`). A prebuilt index without a complete
  `Bisulfite_Genome/Combined/` set aligns per strand with a warning, exactly
  like upstream; set `combined_index = "true"` to require it. The repository
  default points at the bundled tiny test genome
  (`test/fixtures/refs/genome.fa`); point it at your genome.
- **Input reads** — paired-end FASTQ.gz files named
  `<dir>/<sample>_R1.fastq.gz` and `<dir>/<sample>_R2.fastq.gz`, with
  `config.raw_dir` set to that directory (default: the bundled fixtures in
  `test/fixtures/raw`). Samples with **more than one pair** (upstream
  `CAT_FASTQ` support) name their pairs with a unit segment —
  `<dir>/<sample>_<unit>_R1.fastq.gz` and `<dir>/<sample>_<unit>_R2.fastq.gz`
  per unit — and the port concatenates all units of a sample into one pair
  before QC/trimming, exactly like the upstream `ch_samplesheet.multiple`
  branch. Single-pair samples are untouched (upstream `ch_samplesheet.single`).
  **Single-end samples** (upstream `single_end` = true, no `fastq_2`
  column) ship `<dir>/<sample>_R1.fastq.gz` only and are routed per-sample by
  their row in the metadata samplesheet — see the single-end section under
  Usage.
- **Compute** — up to 12 CPUs / 72 GB RAM per rule, the maximum across the
  heavy rules (`bismark_genomepreparation`, `trimgalore`, `bismark_align`,
  `bismark_deduplicate`, `bismark_methylationextractor`, `bwameth_index`,
  `bwameth_align`, `bwa_mem`). Scale `-j` to what your machine can run in
  parallel.
- **Tools** — delivered as conda environments with pinned versions, one per
  rule group (`envs/*.yaml`): `bismark=3.6.0` (genome preparation,
  alignment, deduplication, extraction, reports), `trim-galore=2.7.0`,
  `fastqc=0.12.1` (standalone `skip_trimming` path), `samtools=1.25` /
  `htslib=1.25` (the BWA-MEM env keeps the upstream 1.22.1 pin),
  `bwameth=0.2.10`, `bwa=0.7.19`, `picard=3.5.0` (MarkDuplicates and
  AddOrReplaceReadGroups) / `picard=3.4.0` (targeted-sequencing rules),
  `methyldackel=0.6.1`, `rastair=0.8.2`, `qualimap=2.3`, `preseq=3.2.0`,
  `bedtools=2.31.1`, `multiqc=1.35`, `coreutils=9.5`, `tar=1.34`,
  `gzip=1.13`, `r-base=4.4.0`, created on demand from
  conda-forge/bioconda. Install conda or mamba to run them.
- **Disk** — allow space in `config.out_dir` (default `results/`) for aligned
  BAMs, methylation calls, and reports.

## Usage

```bash
# 1. install oxo-flow (see Requirements)
# 2. prepare data: <dir>/<sample>_R1.fastq.gz / <dir>/<sample>_R2.fastq.gz
#    (multi-pair samples: <dir>/<sample>_<unit>_R1.fastq.gz / _R2.fastq.gz
#    per unit — all units are concatenated before QC/trimming)
#    and point config.raw_dir at that dir (default: the bundled fixtures
#    in test/fixtures/raw; config.fasta defaults to the bundled tiny genome)
# 3. preview the plan
oxo-flow dry-run main.oxoflow
# 4. run
oxo-flow run main.oxoflow -j 8
# 5. run a subset
oxo-flow run main.oxoflow -t <final-rule> --samples first:2
# 6. select an alternative branch (e.g. bwameth + rastair 0.8 TAPS + QualiMap)
oxo-flow run main.oxoflow aligner=bwameth taps=true run_qualimap=true
```

Configuration lives in the `[config]` table at the top of `main.oxoflow`.
`fasta` and `raw_dir` point at your reference genome and reads; `out_dir`
controls where results are written. The upstream parameter set is reproduced
as config keys with the same defaults: the aligner (`aligner`, default
`bismark`; also `bismark_hisat`, `bwameth`, `bwamem`), skip flags
(`skip_fastqc`/`skip_trimming`/`skip_deduplication`/`skip_multiqc`),
multi-pair concatenation (`cat_fastq`, default `true` — set `false` only
when every sample has a single pair), library presets (`rrbs`, `pbat`,
`single_cell`, `zymo`, `accel`, `em_seq`), Bismark options
(`cytosine_report`, `nomeseq`, `comprehensive`, `no_overlap`,
`ignore_r1/r2`, `ignore_3prime_r1/r2`, `num_mismatches`, `combined_index`,
...), trimming options (`clip_r1/r2`, `three_prime_clip_r1/r2`,
`nextseq_trim`, `length_trim`), a prebuilt Bismark index (`bismark_index`),
hisat2 splice sites (`known_splices`), the bwameth mem2 index variant
(`use_mem2`), the optional branches (`taps`, `run_qualimap`, `run_preseq`,
`run_targeted_sequencing`, `collecthsmetrics`, `bamqc_regions_file`,
`target_regions_file`) and MethylDackel options (`all_contexts`,
`merge_context`, `min_depth`, `ignore_flags`, `methyl_kit`).
Optional branches (`taps`, `run_qualimap`, `run_preseq`,
`run_targeted_sequencing`, `collecthsmetrics`) are off by default, matching
the upstream defaults.

Defaults that differ from or are newly explicit in 5.0.0:

- `combined_index = "auto"` — build with `--combined_genome`, align with
  `--combined_index` when the index carries the combined set; `"true"`
  requires it; `"false"` is the 4.2.0 per-strand behavior. `local_alignment`
  disables combined-index alignment; `"true"` with `local_alignment` or a
  non-Bismark aligner fails fast in `config_guard`, while `"auto"` falls
  back.
- `ignore_r2 = ""` / `ignore_3prime_r2 = ""` — auto (0 when Trim Galore
  handles that R2 end via `clip_r2`/`three_prime_clip_r2`, a trimming preset
  or `rrbs`; otherwise 2). A number overrides; 0 disables the flag.
- `comprehensive = false` — split per-strand `CpG_OT`/`CpG_OB`/... call
  files, as upstream. `true` selects the merged `CpG_context`/`CHG_context`/
  `CHH_context` files through a separate gated rule.
- `skip_fastqc = true` also removes Trim Galore's raw and trimmed FastQC
  reports; `skip_trimming = true` makes the standalone FastQC process run
  and feeds raw/concatenated reads to the aligners.
- `slamseq` is removed upstream; the port keeps a false tombstone key and
  `config_guard` fails fast if it is set true. Engine 0.35 ignores *other*
  undeclared keys with a warning, so remove them rather than expecting a
  rejection.
- `config_guard` also rejects `combined_index = true` with a non-Bismark
  aligner, `local_alignment`, or (on bismark) `taps`, and
  `relax_mismatches` + `local_alignment` on the bismark aligner, matching
  upstream's 5.0.0 launch checks. `combined_index = "auto"` may fall back.

### FastQC in the default path

Upstream 5.0.0 runs FastQC inside Trim Galore when trimming is enabled
(`--fastqc_raw --fastqc --fastqc_args '-t <cpus>'`), so the default port
writes:

- `results/fastqc/<sample>_1_raw_fastqc.{html,zip}` (R2 analogous) — raw reads
- `results/trimgalore/fastqc/<sample>_1_val_1_fastqc.{html,zip}` — trimmed reads
- `results/trimgalore/logs/<sample>_1.fastq.gz_trimming_report.{txt,json}`

When `skip_trimming = true`, the standalone `fastqc` rule runs instead and
writes the 4.2.0-style `<sample>_1_fastqc.*` names. MultiQC 1.35 shows the
raw and trimmed sets as separate "FastQC (raw)" / "FastQC (trimmed)"
sections when both exist.

### Single-end mode

Upstream decides endedness per sample from the samplesheet (`fastq_2`
absent ⇒ `single_end`); this port reproduces that through the engine's
metadata binding (`{meta.*}`, oxo-flow >= 0.17.0). To run single-end
samples:

1. Add each sample's endedness to the metadata samplesheet
   (`metadata/samples.tsv`, TSV; `#` comments allowed; a sample **without a
   row stays paired-end**):

   ```tsv
   sample	endedness
   S1	PE
   S3	SE
   ```

2. Enable it in `main.oxoflow` (both switches are off by default, so the
   default configuration is byte-identical to a paired-end-only run):

   ```toml
   [workflow]
   metadata_file = "metadata/samples.tsv"   # uncomment

   [config]
   single_end_mode = true
   ```

3. Ship `raw/<sample>_R1.fastq.gz` (no `_R2` file) for each single-end
   sample and run as usual:

   ```bash
   oxo-flow run main.oxoflow -j 8
   ```

Each single-end sample then runs the upstream single-end variant of the
chain — TrimGalore SE (`--cores cpus-3`, R1-side clipping only, raw +
trimmed FastQC), `bismark` SE (no `--minins/--maxins`), `deduplicate_bismark
-s`, `bismark_methylation_extractor -s` (no
`--no_overlap`/`--ignore_r2`/`--ignore_3prime_r2`), `bismark2report` on
`*_SE_report.txt` and MultiQC with the SE report names — while the
paired-end rules stay off for that sample (`{meta.endedness} != 'SE'`
when-gates, exactly the upstream `!meta.single_end` gates). The
bwameth/bwamem aligner branches support mixed PE/SE cohorts too: the
per-sample reads selection and the shared downstream rules
(`samtools_sort`, `bismark_coverage2cytosine`, `bismark_summary`,
`bedtools_intersect`, `multiqc`) pick the SE files per sample at run time.
Bismark is the only end-to-end SE live-tested branch; upstream's SE support
is unconditional across all four aligners, so the same gates apply.

### Branch-specific test data

The bundled `test/fixtures/raw` reads are WGBS (bisulfite-converted) and only
map under the bisulfite-aware aligners (bismark / bismark_hisat / bwameth).
The `bwamem` branch is upstream's TAPS/EM-seq path (`bwa mem` on
non-converted reads — see the upstream usage docs' "BWA-MEM align (TAPS)"
diagram), so live-testing it uses the unconverted fixture
`test/fixtures/raw_emseq` (read pairs cut from the reference genome):

```bash
oxo-flow run main.oxoflow aligner=bwamem raw_dir=test/fixtures/raw_emseq
```

Two QC notes for tiny synthetic fixtures (real data is unaffected):

- **MultiQC** (v1.35, the upstream pin) can crash inside its own
  samtools-stats BarPlot when every sample's stats are degenerate (0/constant
  values). Run the branch with `skip_multiqc=true` on ultra-small fixtures.
- **preseq lc_extrap** requires duplicate counts ≥ 4 in the BAM
  ("max count before zero is less than min required count"); the emseq
  fixture ships each read 10× so the bwamem + preseq combination works.
- **rastair mbias on the bwamem branch** — live-verified on the synthetic
  fixture: `rastair mbias` prints header-only rows for the partially
  C→T-converted fixture reads (bwa mem cannot map fully-converted reads, and
  the sparse conversion signal of the fixture yields no per-position counts),
  while the same rule produces full tables on the bwameth branch (WGBS
  fixture). The rules fail fast (`[ -s … ]` guards) instead of silently
  propagating empty files. Real TAPS/EM-seq data has the full conversion
  signal rastair counts; this is a fixture limitation, not a workflow bug.

## Source

Ported from **[nf-core/methylseq](https://github.com/nf-core/methylseq)**,
version `5.0.0` (MIT) at commit
`46c8b0a474ec379d4bd6b20d7f496c7d32455cc5`. This port is maintained
independently. Created 2026-08-15; Phase 1 of the 5.0.0 refresh updates the
default Bismark path; this workflow may lag behind upstream releases. Full
upstream attribution in [NOTICE.md](NOTICE.md).

## Fidelity

| Upstream process/rule | oxo-flow rule | Tool (version) | Notes |
|---|---|---|---|
| FASTQC | `fastqc` / `fastqc_se` | fastqc 0.12.1 | runs only with `skip_trimming` (upstream 5.0.0: Trim Galore owns FastQC otherwise); `--memory` derived from task resources (8G/2 CPUs → 4096 MB). The `_se` variant runs the single-end chain (reads named `{sample}.fastq.gz`, outputs `{sample}_fastqc.*`) when `single_end_mode` is on |
| TRIMGALORE | `trimgalore` / `trimgalore_se` (+ `_nofastqc` variants) | trim-galore 2.7.0 | identical 5.0.0 command incl. library-preset clipping and the `--cores` clamp; default `--fastqc_raw --fastqc --fastqc_args '-t cpus'`, raw `*_raw_fastqc.*` in `fastqc/`, trimmed FastQC in `trimgalore/fastqc/`, `.txt` + `.json` reports, `--rrbs --non_directional`. `skip_fastqc` selects the no-FastQC variants (complementary `when` gates; shared trimmed-read paths) |
| BISMARK_GENOMEPREPARATION | `bismark_genomepreparation` | bismark 3.6.0, gzip 1.13 | `--bowtie2` (or `--hisat2` for bismark_hisat), `--combined_genome` unless `combined_index = "false"` or `local_alignment`, `--parallel max(2, cpus/2)`; runs when no prebuilt index is supplied |
| GUNZIP | (merged into the index-preparation shells) | gzip 1.13 | a gzipped reference FASTA is decompressed before index building, as in the upstream fasta_index_methylseq subworkflow |
| UNTAR | `bismark_untar` | tar 1.34 | active only when a prebuilt `--bismark_index` archive is supplied; strips a single top-level directory, like upstream |
| BISMARK_ALIGN | `bismark_align` / `bismark_align_se` | bismark 3.6.0 | identical 5.0.0 flag order; one Bowtie 2 instance per strand with `-p cpus/2` (4 non-directional instances → `-p 3`; combined index → one instance `-p cpus`), `--combined_index` (+ `--combined_index_sequential` for non-directional; Bismark marks this experimental and not byte-identical to per-strand), `--hisat2 -p 12/3/6`, hisat2 splice sites via `known_splices`. Without trimming, raw/concatenated reads are staged as the canonical trimmed names. The `_se` variant drops `--minins`/`--maxins` (upstream `!meta.single_end` gate) |
| BISMARK_DEDUPLICATE | `bismark_deduplicate` / `bismark_deduplicate_se` | bismark 3.6.0 | identical command plus `--parallel min(cpus, 8)` (5.0.0 BGZF decode/encode threads); `-s`/`-p`; skipped with `skip_deduplication`/`rrbs` like upstream (see Excluded limitations) |
| SAMTOOLS_SORT | `samtools_sort` | samtools 1.25, htslib 1.25 | upstream prefix `${sample}.deduplicated.sorted`; takes the SE deduplicated BAM when the sample is single-end |
| SAMTOOLS_INDEX | `samtools_index` | samtools 1.25 | identical command |
| BISMARK_METHYLATIONEXTRACTOR | `bismark_methylationextractor` / `_se` (+ `_comprehensive` variants) | bismark 3.6.0 | identical 5.0.0 command on the deduplicated BAM; no `--multicore`/`--buffer_size`; split `CpG_OT`/`CpG_OB`/... calls by default, merged `*_context_*` files with `comprehensive = true`; R2 ignore auto (0 when Trim Galore handles the end, else 2); `--CX` for `nomeseq`; single-end uses `-s` and drops the R2 flags |
| BISMARK_COVERAGE2CYTOSINE | `bismark_coverage2cytosine` / `_nomeseq` | bismark 3.6.0 | off by default; `cytosine_report` writes `{sample}.CpG_report.txt.gz` + `{sample}.cytosine_context_summary.txt` (Bismark 3.6.0 has no CpG `.cov.gz`); `nomeseq` writes the `NOMe.CpG`/`NOMe.GpC` report + cov files and the summary; takes the SE coverage file when the sample is single-end |
| BISMARK_REPORT | `bismark_report` / `bismark_report_se` | bismark 3.6.0 | bismark2report run with the four reports co-located, as in the upstream workdir; the `_se` variant feeds the `*_SE_report.txt` files |
| BISMARK_SUMMARY | `bismark_summary` | bismark 3.6.0 | bismark2summary with upstream BAM-name arguments; per-sample SE/PE detection via a `[ -f ]` probe on the SE alignment report |
| BWAMETH_INDEX | `bwameth_index` | bwameth 0.2.10 | `bwameth.py index`, or `index-mem2` with `use_mem2`; index dir `refs/BwamethIndex` |
| BWAMETH_ALIGN | `bwameth_align` | bwameth 0.2.10, samtools 1.25 | identical command with a task-local `bwameth_ref/` directory of symlinks (5.0.0 fix: never writes into the shared index); one or two reads per sample (SE/PE from its metadata row); raw/concatenated fallbacks with `skip_trimming`; the upstream GPU path (`PARABRICKS_FQ2BAMMETH`) is not ported |
| BWA_INDEX | `bwa_index` | bwa 0.7.19 | `bwa index -p`; fixed 4 threads/24G/24h budget (upstream sizes memory dynamically) |
| BWA_MEM | `bwa_mem` | bwa 0.7.19, samtools 1.22.1 | upstream module env; upstream `sort_bam = true`: `bwa mem \| samtools sort`; index prefix found by globbing `*.amb`; raw/concatenated fallbacks with `skip_trimming` |
| SAMTOOLS_INDEX_ALIGNMENTS | `samtools_index_alignment` | samtools 1.25 | index of the sorted alignment BAM (bwameth/bwamem) |
| SAMTOOLS_FLAGSTAT | `samtools_flagstat` | samtools 1.25 | identical command; 4 CPUs (5.0.0 resource change) |
| SAMTOOLS_STATS | `samtools_stats` | samtools 1.25 | identical command |
| SAMTOOLS_IDXSTATS | `samtools_idxstats` | samtools 1.25 | bwamem branch; `--threads cpus-1` as upstream |
| PICARD_MARKDUPLICATES | `picard_markduplicates` / `picard_markduplicates_bwamem` | picard 3.5.0 | identical args; metrics file is now `*.markdup.sorted.metrics.txt` (5.0.0 naming; was `*.MarkDuplicates.metrics.txt`); -Xmx = 0.8 x memory |
| PICARD_ADDORREPLACEREADGROUPS | `picard_addorreplacereadgroups` | picard 3.5.0 | identical args; upstream does not publish this BAM — the port declares it so the DAG can consume it |
| SAMTOOLS_INDEX_DEDUPLICATED | `samtools_index_deduplicated` / `samtools_index_deduplicated_bwamem` | samtools 1.25 | index of the deduplicated BAM |
| METHYLDACKEL_EXTRACT | `methyldackel_extract` (+ `_allcontexts`, `_methylkit`) | methyldackel 0.6.1 | same flags (CHG/CHH, mergeContext, ignoreFlags, minDepth, methylKit); the methylKit table and the all-contexts bedGraphs are separate gated rules |
| METHYLDACKEL_MBIAS | `methyldackel_mbias` | methyldackel 0.6.1 | identical command |
| RASTAIR_MBIAS | `rastair_mbias_bwameth` / `rastair_mbias_bwamem` | rastair 0.8.2 | active with `taps` on bwameth and always on bwamem, exactly like the upstream 4.2.0 `if (params.taps \|\| aligner == 'bwamem')`; rastair2 is excluded |
| RASTAIR_MBIASPARSER | `rastair_mbiasparser` | rastair 0.8.2, r-base 4.4.0 | plot_mbias.R + parse_mbias.R |
| RASTAIR_CALL | `rastair_call_bwameth` / `rastair_call_bwamem` | rastair 0.8.2 | trim values flow from the mbiasparser CSV; explicit `--trim_OT`/`--trim_OB` overrides are not ported |
| RASTAIR_METHYLKIT | `rastair_methylkit` | rastair 0.8.2 | `rastair_call_to_methylkit.sh \| gzip` |
| QUALIMAP_BAMQC | `qualimap_bamqc` / `qualimap_bamqc_alt` | qualimap 2.3 | `-p non-strand-specific`, `--gff` with `bamqc_regions_file`, `_JAVA_OPTIONS` tmpdir; `--collect-overlap-pairs` only for paired-end samples |
| PRESEQ_LCEXTRAP | `preseq_lcextrap` / `preseq_lcextrap_alt` | preseq 3.2.0 | `-verbose -bam`, `-pe` only for paired-end samples; the `*.command.log` is preseq's own stderr. Upstream 5.0.0 now runs preseq on the pre-deduplication Bismark BAM; the port still uses the final (deduplicated) BAM (documented deviation below) |
| PICARD_CREATESEQUENCEDICTIONARY | `picard_createsequencedictionary` | picard 3.4.0 | runs only when `collecthsmetrics` is requested, like upstream; targeted env |
| PICARD_BEDTOINTERVALLIST | `picard_bedtointervallist` | picard 3.4.0 | output named `target_regions.intervallist` (fixed name; see deviations); targeted env |
| BEDTOOLS_INTERSECT | `bedtools_intersect` (+ `_bwameth`, `_chg`, `_chh`) | bedtools 2.31.1 | prefix = the bedGraph basename, suffix `targeted.bedGraph`, as upstream 4.x; 5.0.0's multi-panel list, targeted TAPS and `*.targeted.cov` are excluded |
| PICARD_COLLECTHSMETRICS | `picard_collecthsmetrics` / `picard_collecthsmetrics_alt` | picard 3.4.0 | same intervals for bait and target; excluded on the taps/bwamem branches, like the upstream 4.2.0 rastair error; targeted env |
| SAMTOOLS_FAIDX | `samtools_faidx` | samtools 1.25, htslib 1.25, gzip 1.13 | stages the reference at `refs/FastaRef/reference.fa`; upstream gate (bwameth/bwamem/collecthsmetrics) reproduced |
| MULTIQC | `multiqc` / `multiqc_bwameth` / `multiqc_bwamem` | multiqc 1.35 | one rule per aligner branch; feeds the 5.0.0 inputs: Trim Galore JSON reports, raw + trimmed FastQC zips (plus standalone zips with `skip_trimming`), bismark/samtools/picard/qualimap/preseq files; the `multiqc_config_trimgalore_fastqc.yml` split gives separate "FastQC (raw)" and "FastQC (trimmed)" sections; the 5.0.0 custom-content sections for unported features are not generated |
| softwareVersionsToYAML + collectFile | `multiqc_versions` | — | upstream extracts versions at runtime; port pins the module versions statically (updated to the 5.0.0 pins) |
| CAT_FASTQ | `cat_fastq_r1` / `cat_fastq_r2` | coreutils 9.5 | ported via the engine's `input_groups` primitive: one instance per sample with >1 fastq pair, R1s and R2s concatenated into `results/fastq/<sample>_R{1,2}.fastq.gz`; single-pair samples pass through unchanged |

Additional notes: single-end samples are supported via the engine's
metadata binding (see Usage); `--save_*` / `publish_dir_mode` params are N/A
(oxo-flow publishes every declared output); per-process `withName:` resource
overrides are baked into `[rules.resources]` (upstream labels
process_single/low/medium/high + BISMARK_ALIGN 8d / 32G, DEDUPLICATE 2d /
8 threads, METHYLATIONEXTRACTOR 1d / process_medium).

### Documented deviations

Each deviation is cosmetic, a mechanism swap, or an explicitly recorded
limitation — never a silent claim of parity:

1. **bismark_hisat output names** — hisat2-mode alignments are renamed from
   the upstream `_bismark_hisat2_` infix to the canonical `_bismark_bt2_`
   names so the shared downstream chain works unchanged (cosmetic).
2. **`--known-splicesite-infile`** — upstream passes `<(...)` (process
   substitution); the port materializes the same
   `hisat2_extract_splice_sites.py` output to a temp file.
3. **`--PROGRAM_RECORD_ID null`** — passed unquoted; the upstream quotes are
   Groovy escaping and the effective value is the bare word `null`.
4. **preseq `*.command.log`** — upstream copies the whole Nextflow task
   stderr (`.command.err`); oxo-flow has no such file, so the port's log is
   preseq's stderr (the informative part of the upstream log).
5. **Canonical staging names** — the Bismark index dir always contains the
   FASTA as `reference.fa`, the bwameth/bwamem/HS branches use
   `refs/FastaRef/reference.fa` + `refs/RefDict/reference.dict`, and
   `picard_bedtointervallist` writes `target_regions.intervallist` (upstream
   uses the BED file's basename).
6. **Envs consolidated** — the upstream GUNZIP/UNTAR coreutils env is merged
   into the tool envs (gzip added to `bismark_genomeprep`/`samtools_faidx`),
   and the four upstream rastair envs are consolidated into one
   (`rastair=0.8.2=*_2` + `r-base=4.4.0`).
7. **TAPS on the bismark aligners** — upstream 4.2.0 built no fasta index for
   `taps && aligner =~ /bismark/`, so BAM_TAPS_CONVERSION silently produced
   nothing there; the port replicates that (use bwameth or bwamem for
   rastair 0.8 TAPS). Upstream 5.0.0 instead gives `--aligner bismark` a
   bwa-mem3 5-Base/TAPS mode, which is excluded here.
8. **`bwa_index` resources** — upstream requests `5.37 x fasta.size()`
   memory dynamically; the port uses a fixed 4 threads / 24G / 24h budget.
9. **`skip_deduplication`/`rrbs`** — upstream passes the *alignment* BAM
   downstream when deduplication is skipped, and preseq now runs on the
   pre-dedup BAM. The port's downstream rules consume the deduplicated BAM,
   so the bismark and bwa branches require deduplication in this phase
   (recorded exclusion, not a silent fallback). The R2-ignore auto rule
   still treats `rrbs` as an R2-handling mode, matching the upstream
   estimation.
10. **MethylDackel `--methylKit`** — the tool emits only `*.methylKit` files
    when the flag is given, so the port runs
    `methyldackel_extract_methylkit` as a separate gated rule in addition to
    the bedGraph-producing run.
11. **MultiQC per aligner** — one `multiqc` rule per aligner branch with the
    branch's always-present files declared and the conditional extras
    (qualimap dirs, preseq logs, HS metrics, picard metrics) symlinked
    in-shell when they exist.
12. **CAT_FASTQ as two rules + a shell fallback** — upstream runs one
    `CAT_FASTQ` process on `ch_samplesheet.multiple` and mixes its outputs
    with `ch_samplesheet.single`; the port splits the merge into
    `cat_fastq_r1` / `cat_fastq_r2` and the downstream rules fall back to the
    raw pair (or, with `skip_trimming`, choose concatenated > raw).
13. **Single-end via engine metadata** — upstream decides `single_end` per
    sample from the samplesheet; the port binds it with
    `[workflow] metadata_file` + `{meta.endedness}`, gated on
    `config.single_end_mode` (off by default).
14. **Per-sample SE detection in cohort rules** — `bismark_summary` and
    `multiqc` run once over the cohort, so they probe for the SE report
    names with `[ -f ]` and list both name sets.
15. **Methylation extractor memory** — the port reserves 72G for the
    extraction rule (upstream: process_medium 36G, raised to 72G only with
    `--nomeseq`) so one rule covers both modes; the default command and
    outputs are unchanged.
16. **`comprehensive` variants** — oxo-flow validates every declared output,
    so the split (default) and merged (`comprehensive = true`) call files are
    separate rules with complementary `when` gates sharing one shell.
17. **FastQC without fastqc** — the `skip_fastqc` and default paths are
    separate Trim Galore rules because the raw/trimmed FastQC outputs are
    conditional; the trimmed-read/report paths are shared and the
    complementary `when` gates select the writer.
18. **`--unmapped` outputs** — the flag is passed to Bismark, but the
    unmapped read FASTQ files are not declared/published by the port
    (pre-existing limitation).
19. **rastair 0.8 single-end warning** — upstream 5.0.0 warns that rastair
    0.8 cannot call single-end TAPS samples; the port does not emit that
    warning (single-end TAPS is not live-verified).

## Upstream 5.0.0 feature inventory

This table records every 5.0.0 feature, whether it is ported in this phase,
and the upstream evidence. "Excluded" means deliberately not ported, with
the reason; it is not a claim that the feature is unavailable upstream.

### Ported in Phase 1

| 5.0.0 feature | Evidence (upstream) | Port status |
|---|---|---|
| Bismark 3.6.0 (Rust rewrite) | `modules/nf-core/bismark/*/environment.yml`; CHANGELOG v5.0.0 entry for #610/#614/#660/#670/#681/#682 | ported, all bismark rules |
| Combined CT+GA index, on by default | `conf/modules/bismark_genomepreparation.config`, `bismark_align.config`, `combinedIndexFlag()` in `subworkflows/local/utils_nfcore_methylseq_pipeline/main.nf`; CHANGELOG #615/#616/#682/#710 | ported (`combined_index` auto/true/false, combined-set detection, per-strand fallback) |
| Bowtie 2/HISAT2 `-p` threading instead of `--multicore` | `modules/nf-core/bismark/align/main.nf`; CHANGELOG #615/#622 | ported (HISAT2 12/3/6, Bowtie 2 cpus/n_instances) |
| Bismark align 32G, dedup 8 threads, extractor process_medium | `conf/base.config`; CHANGELOG #682/#691 | ported (extractor 72G to cover `--nomeseq`, documented) |
| Trim Galore 2.7.0 (Rust, bundled FastQC) | `modules/nf-core/trimgalore/{environment.yml,main.nf}`; CHANGELOG #617/#648/#682/#693 | ported |
| Raw + trimmed FastQC from Trim Galore, `--skip_fastqc` covers both, MultiQC 1.35 JSON | `conf/modules/trimgalore.config`, `workflows/methylseq/main.nf`, CHANGELOG #657 | ported (separate raw/trimmed sections via the upstream second MultiQC config) |
| R2 ignore auto defaults | `conf/modules/bismark_methylationextractor.config`; CHANGELOG #647/#654 | ported |
| `--rrbs --non_directional` reaches Trim Galore | `conf/modules/trimgalore.config`; CHANGELOG #647/#654 | ported |
| Split methylation calls by default (`comprehensive = false`) | `workflows/methylseq/main.nf` / module outputs; upstream default `nextflow.config` | ported (merged variant also ported) |
| samtools/htslib 1.25 | `modules/nf-core/samtools/*/environment.yml` | ported |
| Picard 3.5.0 for MarkDuplicates/AddOrReplaceReadGroups and 3.4.0 for CreateSequenceDictionary/BedToIntervalList/CollectHsMetrics, with `*.metrics.txt` naming | `modules/nf-core/picard/*/environment.yml`, `markduplicates/main.nf` | ported (split envs: `envs/picard.yaml`, `envs/picard_targeted.yaml`) |
| MultiQC 1.35 | `modules/nf-core/multiqc/environment.yml` | ported |
| bwameth 0.2.10 + task-local reference dir | `modules/nf-core/bwameth/{index,align}/environment.yml`, align `main.nf`; CHANGELOG #637 | ported |
| FastQC 2 CPUs / 8 GB; SAMTOOLS_FLAGSTAT 4 CPUs; TRIMGALORE 12 CPUs / 4 GB | `conf/base.config`; CHANGELOG #704/#709 | ported |
| `--relax_mismatches` + `--local_alignment` launch-time error | `subworkflows/local/utils_nfcore_methylseq_pipeline/main.nf`; CHANGELOG #472/#646 | ported via `config_guard` (fails fast for `aligner = bismark`) |

### Excluded (with reason and evidence)

| 5.0.0 feature | Evidence (upstream) | Why not ported |
|---|---|---|
| `--aligner bwamem3`, bwa-mem3 0.18.0, `--bwamem3_index`, dupblaster/mako dedup, `--dedup_tool`, `--dupblaster_sequencing_duplicates` | `modules/nf-core/bwamem3/{index,mem}`, `dupblaster`, `mako`, `subworkflows/nf-core/fastq_align_dedup_bwamem3/main.nf`; CHANGELOG #638/#643/#668/#701/#705 | A new aligner/index/subworkflow with its own dedup tooling and test data; out of Phase 1 scope and not live-verified. The conda-portable bwameth/bwamem paths remain. |
| Bismark 5-Base/TAPS mode (`--illumina_5base`, `--taps`/`--five_base_baseq` with `--aligner bismark`, bwa-mem3 `--meth` index) | `modules/nf-core/bismark/align/main.nf` (bwamem3 input/`--five_base_index`), `conf/modules/bismark_align.config`; CHANGELOG #619/#672/#683 | Depends on the bwa-mem3 alignment path and a separate index; not ported. |
| rastair2 (`--taps_caller rastair2`, `--accept_rastair2_license`, `--rastair2_no_ml`, `--rastair2_ml_threshold`, `--rastair2_all_sites`) | `modules/nf-core/rastair2/*`, `nextflow.config` license gate, `workflows/methylseq/main.nf`; CHANGELOG #638/#700/#704 | rastair version 2 is free for **non-commercial use only** and requires explicit license acceptance; the modules, summary and MultiQC content are not ported. The rastair 0.8 caller remains. |
| `--trim_OT`/`--trim_OB` M-bias-estimated TAPS trims for both callers | `workflows/methylseq/main.nf`, `subworkflows/nf-core/bam_taps_conversion`; CHANGELOG #638 | The port's rastair 0.8 path derives trims from its M-bias parser but does not accept explicit overrides; the 5.0.0 estimate/override semantics are not ported. |
| methylsieve (`--run_methylsieve`, per-panel/control regions) | `modules/nf-core/methylsieve`, `subworkflows/local/targeted_sequencing`; CHANGELOG #674/#698/#707 | New optional conversion/M-bias branch; not ported. |
| riker (`--run_riker`) | `modules/nf-core/riker/multi`; CHANGELOG #645 | New optional metrics branch; not ported. |
| methurator (`--run_methurator`, min coverage/t_max/CI) | `modules/nf-core/methurator/*`; CHANGELOG #609/#697 | New optional QC branch; not ported. |
| UMI/fgumi (`--with_umi`, `--umi_read_structure`, `--umi_dedup_strategy`; fgumi extract/fastq/runall/zipper/dedup/sort; `deduplicate_bismark --barcode`) | `modules/nf-core/fgumi/*`, `subworkflows/local/{fastq_extract_umi_fgumi,bam_dedup_umi_fgumi,fastq_align_dedup_umi_bwamem3}`; CHANGELOG #650/#651/#689/#692/#694/#695 | A parallel UMI path across all aligners; not ported. |
| Methylation summary and spike-in controls (`--run_methylation_summary`, `--control_contigs`, `--control_fasta`, `--control_reads`) | `bin/methylation_summary.sh`, `subworkflows/local/fastq_controls_bismark`, `workflows/methylseq/main.nf`; CHANGELOG #394/#601/#673 | New summary/control branch and MultiQC sections; not ported. |
| Multi-panel targeted sequencing (comma-separated `--target_regions_file`, per-panel HsMetrics/MultiQC/methylation summary, targeted TAPS, `*.targeted.cov`, CpG-boundary fixes) | `workflows/methylseq/main.nf`, `subworkflows/local/targeted_sequencing`, `bin/widen_targets_cpg.sh`; CHANGELOG #573/#604/#653/#666/#669/#675 | The port keeps one BED, the bismark/bwameth-only target branch and a plain bedtools intersect. |
| `--slamseq` | CHANGELOG v5.0.0 breaking entry (#679); Bismark 3.x has no `--slam` | Removed; `config_guard` rejects the tombstone key when set true. |
| `-profile test_taps` (mouse TAPS + methylated/unmodified spike-ins) | `conf/test_taps.config`; CHANGELOG #638 | Not ported: the port's bundled fixtures are synthetic WGBS reads. No TAPS live comparison with upstream is claimed in this phase. |
| MultiQC custom content for the unported features (rastair2, methylsieve, fgumi, dupblaster, bismark alignment mode, methylation summary) | `assets/multiqc_config.yml` custom_content; `workflows/methylseq/main.nf` | Not generated because the source features are not ported. |
| Parabricks 4.8.0-1 updates | `conf/modules/parabricks_*`; CHANGELOG #638/#641 | Not applicable: commercial GPU accelerator with no conda pin (see metadata `not_applicable`). |

Nothing in this table is silently dropped from the workflow: an excluded
feature is gated off and recorded here and in `metadata.json`. `config_guard`
fails fast for the removed `slamseq` key and the invalid 5.0.0 combinations
upstream rejects. Engine 0.35 only warns about other undeclared keys; remove
them rather than expecting a rejection.

## Test

Run the acceptance test (validate + lint + dry-run, plus focused 5.0.0
assertions: combined index, `-p` threading, Trim Galore raw/trimmed FastQC
and JSON, R2 auto defaults, split/comprehensive call variants, `skip_fastqc`,
`skip_trimming`, bwameth task-local reference, Picard metrics naming and the
split 3.4.0/3.5.0 pins, `config_guard` fail-fast behavior, the
`coverage2cytosine` 3.6.0 report names (including NOMe), absolute
`fasta`/`out_dir` paths, tool pins, and the single-end routing dry-run):

```bash
bash test/run.sh
```

The CI workflow installs the pinned oxo-flow v0.35.0 release and runs the
same suite.

## License

Apache-2.0. Copyright (c) 2026 oxo-flow-community. Upstream attribution in
[NOTICE.md](NOTICE.md). The upstream nf-core/methylseq pipeline is MIT
licensed; its license is included verbatim at `LICENSE.upstream`.
