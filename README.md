# oxo-flow-methylseq — Bisulfite methylation analysis: alignment, methylation calls and QC

<!-- oxo-flow-badges:start -->
[![oxo-flow](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-rating.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
[![live](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-live.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
[![upstream](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/oxo-flow-community/oxo-flow-community.github.io/status/badges/oxo-flow-methylseq-upstream.json&cacheSeconds=300)](https://oxo-flow-community.github.io/status/)
<!-- oxo-flow-badges:end -->

> ⇄ Official port of [`nf-core/methylseq`](https://github.com/nf-core/methylseq) @ `5.0.0` — Phase 3 completes the 5.0.0 surface: riker, methurator, methylsieve, the general methylation summary and spike-in controls, UMI/fgumi, and multi-panel targeted sequencing on top of the Phase 1 default Bismark path and the Phase 2 bwa-mem3 / 5-Base/TAPS / rastair 2 additions. Remaining exclusions are listed below. Part of the [oxo-flow-community catalog](https://oxo-flow-community.github.io/).

[![CI](https://github.com/oxo-flow-community/oxo-flow-methylseq/actions/workflows/ci.yml/badge.svg)](https://github.com/oxo-flow-community/oxo-flow-methylseq/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)

> **Refresh status: Phase 3 of the 4.2.0 → 5.0.0 port (complete 5.0.0
> feature inventory).** Phase 1 migrated the default Bismark path to the
> 5.0.0 tools and semantics (Bismark 3.6.0 with the combined CT+GA index,
> Trim Galore 2.7.0 with raw + trimmed FastQC, 5.0.0 R2 ignore defaults,
> samtools/htslib 1.25, Picard 3.5.0/3.4.0, MultiQC 1.35, split methylation
> calls, 5.0.0 Picard metrics naming). Phase 2 added the **bwa-mem3 0.18.0
> aligner** (`--meth` index, dupblaster 0.3.1 + mako 0.1.8 or Picard dedup),
> **Bismark's 5-Base/TAPS mode** (`--taps`/`--illumina_5base` with
> `--aligner bismark`, which aligns with bwa-mem3), **rastair 2.2.0** behind
> its non-commercial license gate (rastair 0.8 stays the default), explicit
> **`--trim_OT`/`--trim_OB`** TAPS trims, and the 5.0.0 **targeted
> CpG-boundary filters**. Phase 3 adds **riker 0.5.0**
> (`--run_riker`: alignment/quality/insert-size/WGS/GC-bias/hybcap metrics),
> **methurator 2.2.0** (`--run_methurator` + coverage/t-max/CI options),
> **methylsieve 0.3.0** (`--run_methylsieve`: whole-BAM and per-panel/
> control-contig conversion/M-bias metrics), the **general methylation
> summary and spike-in controls** (`--run_methylation_summary`,
> `--control_contigs`, `--control_fasta`, `--control_reads`), **UMI/fgumi
> 0.9.0** (`--with_umi`, `--umi_read_structure`, `--umi_dedup_strategy` on
> every aligner route, including `deduplicate_bismark --barcode`),
> **multi-panel targeted sequencing** through an explicit
> `target_panels_manifest` (per-panel filters, CollectHsMetrics and
> methylation summaries), the MultiQC sections for all of them,
> **`--unmapped` FASTQ publication**, the **rastair 0.8 single-end
> warning**, and the **skip_deduplication/rrbs canonical staging** fix.
> Only the upstream mouse chr19 `test_taps` dataset, the upstream Methurator
> error-ignore policy and the riker PDF/RNA/BigWig extras remain excluded —
> each is listed one by one under
> [Upstream 5.0.0 feature inventory](#upstream-500-feature-inventory) with
> the reason and the upstream evidence.

Run end-to-end bisulfite/TAPS methylation analysis (WGBS, RRBS-compatible,
EM-seq, Illumina 5-Base and TAPS) of paired-end reads (default) and
single-end reads (upstream `single_end` samplesheet column — ported via the
engine's metadata binding, see Usage): Trim Galore 2.7.0 adapter trimming
with raw and trimmed FastQC reports, alignment with any of the five ported
upstream aligners — **Bismark (bowtie2, default)**, Bismark hisat2,
**bwameth** (bwa-meth), **BWA-MEM** or **bwa-mem3** — PCR-deduplication
(deduplicate_bismark, Picard MarkDuplicates, or dupblaster + mako on
bwa-mem3), samtools sort/index, methylation calls (Bismark extraction,
MethylDackel on the bwameth/bwamem3 bisulfite branches, rastair 0.8 or
rastair 2 for TAPS; Bismark itself calls in 5-Base/TAPS mode), per-sample
and project-wide Bismark HTML reports, and a final MultiQC 1.35 report.
Optional upstream branches (off by default, same gates as the upstream
params): QualiMap BamQC, preseq complexity estimates, targeted sequencing
(5.0.0 CpG-boundary widening/filtering, `*.targeted.cov`, targeted TAPS
calls, Picard HS metrics, single BED or a multi-panel manifest), MethylKit
output, all-context (CHG/CHH) calls, riker alignment/QC metrics, methurator
methylation saturation, methylsieve conversion/M-bias metrics, the general
methylation summary with spike-in controls, and UMI-aware duplicate marking
(fgumi, or `deduplicate_bismark --barcode`). The standalone FastQC process
runs only with `skip_trimming`; in the default path Trim Galore writes both
the raw (`*_raw_fastqc`) and trimmed FastQC reports, exactly as upstream
5.0.0.

## Changes in this refresh (4.2.0 → 5.0.0)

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
  safety guard. Spaces are supported in config path values; shell
  metacharacters, quotes, backslashes, `#` and control characters are
  rejected by `config_guard` (which gates every rule), and all rule shells
  receive config values through engine single-quoted `[rules.envvars]`
  exports rather than raw interpolation.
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
- Not changed by Phase 1: the four 4.2.0-era aligners, rastair 0.8 TAPS,
  MethylDackel, QualiMap, preseq, single-panel targeted sequencing, and the
  single-end metadata binding. Phase 2 adds bwa-mem3, Bismark 5-Base/TAPS,
  rastair 2, explicit TAPS trims and the 5.0.0 targeted filters; Phase 3
  (below) completes the remaining 5.0.0 surface — see the inventory below.

### Phase 2 additions

- **bwa-mem3 0.18.0 aligner** (`aligner = "bwamem3"`): a `bwa-mem3 index
  --meth --meth-only` index built from the FASTA (or `bwamem3_index` for an
  archive, directory or index prefix), `bwa-mem3 mem --meth` alignment with
  `-K 150000000` and an Illumina read group (`--meth=taps` with
  `taps`/`illumina_5base`), and duplicate marking with **dupblaster 0.3.1 +
  mako 0.1.8** by default or Picard MarkDuplicates (`dedup_tool = "picard"`).
  `skip_deduplication`/`rrbs` use the coordinate-sorted alignment directly.
- **Bismark 5-Base/TAPS mode** (`aligner = "bismark"` with `taps = true` or
  `illumina_5base = true`): Bismark 3.6.0 aligns with bwa-mem3 against the
  unconverted FASTA (`bismark --bwamem3 --five_base_index <prefix>`, with
  `--five_base_baseq`), then deduplicates and extracts methylation with
  Bismark as usual. Upstream's dynamic `--taps` → bwa-mem3 aligner default
  cannot be reproduced by oxo-flow's literal config values, so the aligner
  is always explicit here (see deviations).
- **rastair 2.2.0** (`taps_caller = "rastair2"`): per-read M-bias estimate
  (paired-end only, region limited), `rastair call` (VCF + CpG BED, optional
  `rastair2_no_ml`/`rastair2_ml_threshold`/`rastair2_all_sites`), bcftools
  stats and a MultiQC summary. rastair 2 is **free for non-commercial
  research use only**; `config_guard` fails fast unless
  `accept_rastair2_license = true` is set. rastair 0.8 (`taps_caller =
  "rastair"`) remains the default, now with explicit `trim_OT`/`trim_OB`
  overrides that skip the M-bias estimate.
- **5.0.0 targeted filters**: targets are widened at cut CpGs with the
  upstream `widen_targets_cpg.sh`; bedGraphs are filtered with the
  header-preserving 5.0.0 logic; Bismark coverage gains `*.targeted.cov`;
  rastair 0.8 and rastair 2 calls gain strand-aware `*.targeted.bed`; Picard
  CollectHsMetrics runs on the final BAM of every aligner, including TAPS.
  Multi-panel targets are implemented in Phase 3 through
  `target_panels_manifest` (see Phase 3 additions and deviation 30).
- **New pins**: bwa-mem3 0.18.0, dupblaster 0.3.1, fg-mako 0.1.8,
  rastair 2.2.0 (htslib 1.24), bcftools/htslib 1.25, gawk 5.3.1. The Bismark
  env now also carries bwa-mem3 0.18.0, matching the upstream 5.0.0 module
  image.
- **config_guard** now always runs and reproduces upstream's 5.0.0 launch
  checks for the ported parameters: taps + 5-Base, 5-Base with
  bismark_hisat/bismark-index/combined-index/unsupported presets, bwa-mem3
  directional-only libraries, dedup_tool validity, trim format, targeted
  requirements, multi-panel rejection and the rastair 2 license gate.

### Phase 3 additions

- **riker 0.5.0** (`run_riker = true`): `riker multi` on the final BAM of
  every aligner with `--tools alignment basic [isize] wgs gcbias [hybcap]`,
  `--wgs::include-unpaired-reads` for single-end samples and
  `--hybcap::near-distance 500` with the targets applied as both baits and
  targets (the union of the panels for a multi-panel run). Publishes the ten
  upstream txt tables under `results/riker/`; the hybcap tables are extra
  files in the same directory, and the PDF/RNA/BigWig outputs stay out
  (documented deviation 29). MultiQC 1.35 parses the txt tables natively.
- **methurator 2.2.0** (`run_methurator = true` plus
  `methurator_minimum_coverage`, `methurator_t_max`,
  `methurator_compute_ci`): `methurator gt-estimator` on the final BAM
  (`--compute_ci`, `--rrbs`, `--minimum-coverage`, `--t-max`), the summary
  YAML renamed to `<sample>.yml`, then `methurator plot`. The plots are
  published as a per-sample directory (methurator names them after the
  coverage file); a compact `methurator` MultiQC table is generated from the
  summary even though upstream does not feed MultiQC.
- **methylsieve 0.3.0** (`run_methylsieve = true`, rastair route only):
  `samtools collate --input-fmt-option 'filter=!(flag & 0xD00)'`, then
  `methylsieve --chemistry taps|illumina-5base --sample <sample>
  --mbias-mask --compression-level 1` with one `--control-contig` per
  configured control. The masked BAM is discarded. Regions: one run per
  target panel and per control contig, using the upstream
  `SELECT_REGION_PAIRS` filters (`samtools view -F 0xD04 -M -L` names, then
  `samtools view -P -L -F 0xD00 -N` collated); a region with zero templates
  warns and is skipped. The vendored `methylsieve_summary.sh` turns each run
  into the MultiQC conversion table and CpG M-bias line graph.
- **General methylation summary** (`run_methylation_summary = true`, or
  implied by `control_contigs`/`control_fasta`): the vendored
  `methylation_summary.sh` produces the General Statistics columns, beta
  distribution and per-contig tables from Bismark coverage files,
  MethylDackel bedGraphs or rastair 0.8 calls, with `-c` control-contig
  exclusion. Skipped on the rastair 2 route (it has `rastair2_summary`) and
  for Bismark NOMe `--CX` coverage, exactly like upstream.
- **Spike-in controls** (`control_fasta`, `control_reads`): Bismark builds a
  separate control index once, aligns each sample's first `control_reads`
  reads (`--upto`; 0 = all) on the plain bismark/bismark_hisat routes,
  extracts with `--CX` and calls every context; `*.controls.CX_report.txt.gz`
  and the control alignment report join the methylation summary. Fewer than
  100 uniquely aligned reads emits the upstream warning.
- **`control_contigs`**: validated against the FASTA index before alignment
  whenever the route builds one (bwa routes, targeted, riker, methurator);
  a missing name fails fast. Routes without an index keep the upstream
  warning and the summary reports the missing control.
- **UMI/fgumi 0.9.0** (`with_umi`, `umi_read_structure`,
  `umi_dedup_strategy`): per-sample read-structure and read-name validation
  before trimming (`umi_check`); on bismark/bismark_hisat/bwameth/bwamem,
  `fgumi extract` + `fgumi fastq` before Trim Galore (read names annotated
  for Bismarck, which then runs `deduplicate_bismark --barcode
  --umi_mismatches`); on bwameth/bwamem, `fgumi zipper` + template sort +
  `fgumi dedup` + coordinate sort; on bwa-mem3, `fgumi runall
  extract|sort` (bwa-mem3 `--meth` or `--meth=taps`) + dedup + sort. With
  UMIs, `--rrbs` keeps deduplication on every route, like upstream.
- **Multi-panel targeted sequencing** (`target_panels_manifest`): an
  explicit TSV with a `panel<TAB>bed` header (a `panel,bed` CSV header is
  also accepted). Panel names are unique and restricted to
  `[A-Za-z0-9._-]`; duplicate/colliding names, missing or empty BEDs and an
  empty manifest fail in `config_guard`. Each panel is widened
  (`<panel>.widened.bed`), its bedGraphs/rastair calls and Bismark coverage
  filtered (`<source>.<panel>.targeted.*`), CollectHsMetrics run with the
  upstream `<sample>.<panel>.CollectHsMetrics.coverage_metrics` name, a
  per-panel methylation summary produced (`-l <panel>`), and a generated
  MultiQC config creates one "HsMetrics: <panel>" section per panel. Because
  oxo-flow's rule outputs are static, each stage publishes a declared
  directory (plus an aggregate `panels.tsv`), not one declared output per
  panel — see deviation 30.
- **MultiQC content**: fgumi dedup, methylsieve, the general methylation
  summary, the Bismark alignment-mode table (combined index vs per strand),
  riker, methurator and the per-panel HsMetrics sections are generated only
  when their rule produced files, in the upstream custom-content order.
- **`unmapped = true`** publishes the Bismark
  `*.fq.gz_unmapped_reads_1.fq.gz` / `_2.fq.gz` (SE:
  `*_unmapped_reads.fq.gz`) under
  `results/bismark/alignments/unmapped/<sample>/` (deviation 34).
- **rastair 0.8 single-end warning**: the rastair 0.8 call rules log the
  upstream warning (properly paired reads only; use rastair2 for SE TAPS)
  without failing.
- **skip_deduplication/rrbs fixed**: the skipped-dedup Bismark and
  bwameth/bwamem branches now stage canonical deduplicated-name symlinks to
  the alignment BAM, so every downstream rule (extraction, coverage2cytosine,
  reports, MethylDackel, qualimap, preseq, riker, methurator) consumes a real
  BAM; the `bwamem` rrbs gate was also corrected. No silent partial path.
- **Review hardening** (independent review of PR #17 and its re-review): the
  aligners prefer the `fgumi fastq` reads when `skip_trimming = true`, so
  UMIs are stripped before alignment on every route (including the
  bwameth/bwa-mem UMI fallbacks, which use input indices 7/8/9); the bwa-mem
  UMI route keeps input order for `fgumi zipper` but emits a real BAM
  (`samtools view -b`); UMI + `skip_deduplication` stages the sorted
  alignment under the canonical markdup name (MethylDackel calls are no
  longer pruned); riker treats both `hybcap` txt tables as optional (riker
  0.5.0 writes no per-target table for BED3 targets); multi-panel
  MethylDackel files use the upstream `<base>.<panel>.targeted.bedGraph`
  names, so CHG/CHH calls keep their context in the summary; the per-sample
  rules that run tools in the project cwd use a private
  `mktemp -d "${TMPDIR:-/tmp}/<rule>.<sample>.XXXXXX"` scratch directory
  with an EXIT-trap cleanup, so no scratch is written into the shared repo
  root; the control extractor receives
  the BAM name relative to its scratch cwd; case-insensitive methylsieve
  region table collection; control FASTA validation (empty/invalid/duplicate
  names fail, >10 MB warns); single-panel labels are sanitised; the
  single-end control alignment omits `--minins`/`--maxins`; methurator plot
  and methylsieve stage absolute `out_dir` inputs without a doubled
  `$PWD//` prefix; the generated per-panel MultiQC config carries the
  upstream `module_order` (bismark, riker, custom_content, qualimap, preseq,
  bcftools, picard, samtools, fastqc raw, trim_galore, fastqc trimmed) and
  `table_columns_visible`; and the methurator MultiQC table keeps one row
  per minimum coverage instead of collapsing to the last row.

## Live-audit hardening (2026-12-19)

An independent scientific/engineering audit was fixed on top of the 5.0.0
port. The changes and the evidence behind them:

- **Panel/control label collisions** — `config_guard` now derives the
  canonical MultiQC label (`lower case`, every character outside `[a-z0-9]`
  as `_`) before checking `seen_sanitized`, so panel names such as `A-B`,
  `A_B`, `A.B` or `PanelA`/`panela` can no longer collide in
  `methylsieve_summary.sh` / `methylation_summary.sh` output names and ids;
  `control_contigs` entries that collide under the same normalisation are
  rejected too. The two summary scripts share the same normalisation.
- **`--unmapped` staging/publication** — alignment rules clear this sample's
  stale staged files and cwd residue before running without touching other
  samples; publication clears the per-sample output directory, moves only
  the explicit sample files, treats absence as zero-unmapped success, rejects
  an incomplete pair, and fails on any `mv` error (no `|| true`).
- **Declared directory outputs** — every rule declaring a directory output
  clears its sample-scoped output directory before publishing, so reruns
  after a panel/control/configuration change cannot leave stale tables,
  per-region directories, metrics or plots for MultiQC. `methylation_summary`
  also ignores CHG/CHH bedGraphs unless `all_contexts = true`, and the
  CpG-only MethylDackel rules remove stale CHG/CHH bedGraphs.
- **`methylation_summary` fail-closed inputs** — the route and PE/SE
  endedness are selected explicitly (metadata `endedness` when
  `single_end_mode = true`), the selected call file and the optional
  spike-in control files must exist and copy successfully, and non-empty
  calls must yield at least one sample table. The single-panel targeted
  summary stages only this sample's exact filtered file(s) (Bismark
  `*.targeted.cov`, rastair/rastair2 `{sample}.targeted.bed`, MethylDackel
  `{sample}...CpG/CHG/CHH.targeted.bedGraph` as applicable) and fails if a
  required per-sample file is missing, instead of globbing the shared
  directories and mixing in other samples. `|| true` fallbacks are gone.
- **Bismark 3.6.0 empty-context files** — `bin/bismark_move_calls.sh` parses
  the extractor's own `was empty -> deleted` / `created empty (no
  methylation calls) -> kept` log lines and writes an empty gzip placeholder
  only for contexts the log reports empty; a missing context without such a
  line is fatal. Every published `.txt.gz` is checked with `gzip -t` and the
  data/empty counts are logged.
- **Symlink outputs and the Web boundary** — on the local CLI and Slurm
  runners of oxo-flow v0.36.1, symlinked declared file outputs and symlinks
  inside declared directory outputs pass output validation and
  `--verify-outputs`/`--rerun` (verified with the v0.36.1 source and bounded
  isolated runs on macOS arm64 and the Linux bench binary; the older
  other-repo comment came from a dangling relative symlink). The workflow
  stages references and skip-dedup BAMs as absolute symlinks so multi-GB
  inputs are not copied; a gzipped reference is decompressed to a regular
  file by the index/faidx rules, and `bwameth_index` removes its uncompressed
  FASTA link after indexing (the Bismark/bwa-mem/bwa-mem3 index rules and
  `samtools_faidx` keep their link). **Web boundary:** oxo-flow v0.36.1's
  Web remote-pull/result archive rejects symlink members whose target is
  absolute or contains `..`
  (`crates/oxo-flow-core/src/archive.rs:321-346`,
  `oxo-flow-web/src/domains/clusters/remote.rs:286-308`; see
  `run-on-cluster.md:706-725`), and Web file serving refuses terminal
  symlinks. Because all declared workflow symlinks are absolute, a Web
  remote pull of a run that leaves one fails archive extraction — including
  the default uncompressed fixture FASTA, which leaves
  `refs/BismarkIndex/reference.fa` as an absolute symlink. Use the local CLI
  or Slurm runner for uncompressed references (or a `.gz` reference plus no
  skip-dedup symlinks) if Web archiving is needed; the Web rejection is
  established from the v0.36.1 source, not exercised in this audit. The
  historical live runs under "Test" used v0.35.0, so this v0.36.1 Web
  boundary was not part of that evidence. `test/run.sh` probes local CLI
  `--verify-outputs`/`--rerun` acceptance and checks the `samtools_faidx`
  and skip-dedup symlink targets resolve; the other reference-index symlink
  producers share the same absolute-path staging pattern and are covered by
  expanded-shell checks rather than individual runtime assertions.
- **Systematic fail-closed sweep** — masked `|| true`/`|| :` idioms are gone;
  alignment/sort/filter pipelines fail on any stage (`pipefail` plus explicit
  failure branches), samtools stats/flagstat/idxstats no longer publish empty
  redirected files on failure, `bwameth_index` no longer masks a failed
  `bwameth.py` behind its trailing `rm` and checks the index files,
  `bwameth_align` aligns a gzipped reference against the decompressed FASTA
  the index was built from (it previously overwrote that link with the
  `.gz`), `dupblaster`/`rastair2_summary`/riker optional moves/controls and
  the MethylDackel rules fail closed (the MethylDackel mbias rules now also
  reject empty tool output before publishing), and the MethylDackel rules
  run in private per-sample scratch directories (no shared cwd symlinks, no
  writes beside the input BAM). `samtools_faidx` now decompresses a `.gz`
  reference to a private temp file, requires gzip success and non-empty
  output before publishing, and guards the `faidx` call and `.fai` check,
  so a corrupt, truncated or empty gzip cannot publish a 0-byte/partial
  reference with exit 0; a sweep of the other `gzip -cd` sites confirmed
  they are strict or
  guarded. `trimgalore_nofastqc`/`trimgalore_se_nofastqc` now
  use the fgumi-stripped reads when `with_umi = true` and `skip_fastqc = true`.
- **Environment/CI pins** — `bismark` env pins `gzip=1.13` (the extractor
  shell validates gzip and writes placeholders); the Linux-64 solve was
  verified. CI installs oxo-flow v0.36.1 with the versioned asset and its
  SHA-256.

Executed-vs-static test matrix: `test/run.sh` (including
`test/audit_fixes.sh` and the 2026-12-20 G4 suite `test/g4_audit_fixes.sh`)
executes with boundary stubs every branch touched
above (panels/controls, PE/SE/rastair/MethyDackel summaries including the
per-sample single-panel targeted Bismark/SE/MethyDackel/rastair routes,
controls, extractor split/comprehensive/SE and zero-call sets, unmapped
PE/SE/5-Base staging and publication, directory cleanup, methyldackel
scratch isolation, riker optional outputs, pipelines/failure injection, all
six samtools flagstat/stats/idxstats shells including
`samtools_idxstats_bwamem3`, corrupt/truncated/empty-gzip `samtools_faidx`,
MultiQC staging/failure, symlink engine probe and the
`samtools_faidx`/skip-dedup shells, plus a real `config_guard` run), with
rerun/stale/failure cases, numeric/scientific assertions and mutations that
revert each guard to confirm the tests fail; the env-pin, container, CI-pin,
no-`|| true`, directory-cleanup, samtools-family guard, exact
targeted-summary path and `samtools_faidx` decompression checks are static
Python assertions over `envs/upstream/*.yaml`, `envs/*.lock.yml`,
`envs/closure-manifest.json`, `main.oxoflow` and
`.github/workflows/ci.yml`. The G4 suite adds executed/mutation tests for
exact conda-closure auditing against the committed conda-solve manifest
(deletion, addition and source-hash mutations; a stub `conda` exercises
`--solve`), whitespace and shell-metacharacter MultiQC titles (literal
argv token, no command execution), spaced reference/index/control/regions/
known-splices paths and a spaced `out_dir`/`raw_dir` (MultiQC staged
symlinks all resolve to real inputs, `bismark_report`/`bismark_summary`
stage resolved inputs and pass BAMs as array arguments, `bwa_mem` exact
argv tokens, `cat_fastq` exact engine input-group membership and lane
concatenation including prefix-colliding sample names `S1`/`S1_extra`,
`tumor`/`tumor_rep2`, `Ctrl`/`Ctrl_2`), `config_guard` rejection of shell
metacharacters in path config keys, FASTA-derived bwa-mem3 memory with the
192G human-scale override, the rastair2 targeted-summary gate, methylsieve
M-bias validation on whole-BAM and region paths, and FastQC memory
derivation.
Full 5.0.0 upstream data runs are not repeated
here; the historical live-verification notes under "Test" remain the record
of the earlier live runs with oxo-flow 0.35.0.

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
- **Compute** — up to 12 CPUs and 72 GB RAM per rule by default (the
  maximum across the heavy rules: `bismark_genomepreparation`, `trimgalore`,
  `bismark_align`, `bismark_deduplicate`, `bismark_methylationextractor`,
  `bwameth_index`, `bwameth_align`, `bwa_mem`, `bwamem3_index`,
  `bwamem3_align_*`). Building a human/mouse-scale bwa-mem3 `--meth` index
  needs more: set `bwamem3_index_high_memory = true` to select the 192 GB
  `bwamem3_index_high_memory` rule (or supply a prebuilt
  `bwamem3_index`). Scale `-j` to what your machine can run in parallel.
- **Tools** — delivered as exact conda environments, one per rule group.
  Each rule consumes a full linux-64 exact-closure lockfile
  (`envs/<name>.lock.yml`, every package pinned to
  `channel::name=version=build`), generated by conda-solving the direct
  upstream pins kept in `envs/upstream/<name>.yaml` (kept out of top-level
  `envs/` so the bench-host env enumerator sees only the runtime
  lockfiles). `test/check_env_locks.py` verifies each lock's exact package
  set against the committed conda-solve manifest
  `envs/closure-manifest.json` (plus the source `sha256` and every direct
  pin); its optional `--solve` re-solves selected/all sources with conda
  and compares the live solve exactly. The lockfiles target Linux x86_64
  only (the bench/HPC platform); other platforms can recreate environments
  from the `envs/upstream/*.yaml` sources (not used by the defaults).
  Direct pins:
  `bismark=3.6.0` (genome preparation,
  alignment incl. 5-Base/TAPS, deduplication, extraction, reports),
  `trim-galore=2.7.0`, `fastqc=0.12.1` (standalone `skip_trimming` path),
  `samtools=1.25` / `htslib=1.25` (the BWA-MEM env keeps the upstream
  1.22.1 pin), `bwameth=0.2.10`, `bwa=0.7.19`, `bwa-mem3=0.18.0`,
  `dupblaster=0.3.1`, `fg-mako=0.1.8`, `picard=3.5.0` (MarkDuplicates and
  AddOrReplaceReadGroups) / `picard=3.4.0` (targeted-sequencing rules),
  `methyldackel=0.6.1`, `rastair=0.8.2` (R helper scripts included),
  `rastair=2.2.0` (htslib 1.24), `bcftools=1.25`, `qualimap=2.3`,
  `preseq=3.2.0`, `bedtools=2.31.1` (targeted filters; gawk/gzip added),
  `gawk=5.3.1` (rastair 2 and methylation/ methylsieve summaries),
  `riker=0.5.0`, `methurator=2.2.0`, `methylsieve=0.3.0`,
  `fgumi=0.9.0` (with bwa-mem3 0.18.0 and bwa-mem3/fgumi/coreutils/
  findutils for `fgumi runall`), `multiqc=1.35`,
  `coreutils=9.5`, `tar=1.34`, `gzip=1.13` (fgumi fastq: 1.14),
  `r-base=4.4.0` (rastair 0.8 helper scripts) / `r-base=4.4.3`
  (rastair 2 report packages), created on demand from conda-forge/bioconda
  using the lockfiles. Install conda or mamba to run them.
- **Disk** — allow space in `config.out_dir` (default `results/`) for aligned
  BAMs, methylation calls, and reports. Spaces are supported in path config
  values; shell metacharacters, quotes, backslashes, `#` and control
  characters are rejected by `config_guard` because the engine renders path
  config values into file placeholders.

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
# 7. bwa-mem3 on bisulfite/EM-seq reads (dupblaster + mako dedup by default)
oxo-flow run main.oxoflow aligner=bwamem3
# 8. TAPS with bwa-mem3 and rastair 0.8 (default caller)
oxo-flow run main.oxoflow aligner=bwamem3 taps=true
# 9. TAPS with rastair 2 (non-commercial license gate; explicit acceptance)
oxo-flow run main.oxoflow aligner=bwamem3 taps=true \
    taps_caller=rastair2 accept_rastair2_license=true
# 10. 5-Base/TAPS with Bismark (aligns with bwa-mem3, calls with Bismark)
oxo-flow run main.oxoflow aligner=bismark taps=true
# 11. targeted sequencing (one BED; 5.0.0 CpG-boundary filters)
oxo-flow run main.oxoflow run_targeted_sequencing=true \
    target_regions_file=regions.bed collecthsmetrics=true
# 12. riker alignment/quality/insert-size/WGS/GC-bias metrics
oxo-flow run main.oxoflow run_riker=true
# 13. methurator methylation saturation (coverage list, t-max, bootstrap CI)
oxo-flow run main.oxoflow run_methurator=true \
    methurator_minimum_coverage=1,10,15 methurator_t_max=10
# 14. methylsieve conversion/M-bias metrics on TAPS/5-Base (rastair route)
oxo-flow run main.oxoflow aligner=bwamem3 taps=true run_methylsieve=true
# 15. general methylation summary + spike-in controls
oxo-flow run main.oxoflow run_methylation_summary=true \
    control_fasta=controls.fa control_reads=2000000 control_contigs=lambda,pUC19
# 16. UMI-aware dedup (inline structures; fgumi on the bwa routes,
#     deduplicate_bismark --barcode on the Bismark routes)
oxo-flow run main.oxoflow with_umi=true umi_read_structure='8M+T 8M+T'
# 17. multi-panel targeted sequencing (explicit manifest, panel<TAB>bed)
oxo-flow run main.oxoflow run_targeted_sequencing=true \
    target_panels_manifest=panels.tsv collecthsmetrics=true \
    run_methylation_summary=true run_riker=true
# 18. publish the Bismark unmapped FASTQs
oxo-flow run main.oxoflow unmapped=true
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
`target_regions_file`), the Phase 2 keys (`illumina_5base`,
`five_base_baseq`, `taps_caller`, `accept_rastair2_license`,
`rastair2_mbias_region`, `rastair2_no_ml`, `rastair2_ml_threshold`,
`rastair2_all_sites`, `trim_OT`, `trim_OB`, `dedup_tool`,
`dupblaster_sequencing_duplicates`, `bwamem3_index`) and MethylDackel
options (`all_contexts`, `merge_context`, `min_depth`, `ignore_flags`,
`methyl_kit`).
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
independently. Created 2026-08-15; Phase 1 updated the default Bismark path
and Phase 2 adds bwa-mem3, Bismark 5-Base/TAPS, rastair 2 and the 5.0.0
targeted filters; this workflow may lag behind upstream releases. Full
upstream attribution in [NOTICE.md](NOTICE.md).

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
| SAMTOOLS_FLAGSTAT | `samtools_flagstat` | samtools 1.25 | identical command; 4 CPUs (5.0.0 resource change) |
| SAMTOOLS_STATS | `samtools_stats` | samtools 1.25 | identical command |
| SAMTOOLS_IDXSTATS | `samtools_idxstats` | samtools 1.25 | bwamem branch; `--threads cpus-1` as upstream |
| PICARD_MARKDUPLICATES | `picard_markduplicates` / `picard_markduplicates_bwamem` | picard 3.5.0 | identical args; metrics file is now `*.markdup.sorted.metrics.txt` (5.0.0 naming; was `*.MarkDuplicates.metrics.txt`); -Xmx = 0.8 x memory; per-sample `--TMP_DIR <mktemp dir>` |
| PICARD_ADDORREPLACEREADGROUPS | `picard_addorreplacereadgroups` | picard 3.5.0 | identical args; upstream does not publish this BAM — the port declares it so the DAG can consume it |
| SAMTOOLS_INDEX_DEDUPLICATED | `samtools_index_deduplicated` / `samtools_index_deduplicated_bwamem` | samtools 1.25 | index of the deduplicated BAM |
| METHYLDACKEL_EXTRACT | `methyldackel_extract` (+ `_allcontexts`, `_methylkit`) | methyldackel 0.6.1 | same flags (CHG/CHH, mergeContext, ignoreFlags, minDepth, methylKit); the methylKit table and the all-contexts bedGraphs are separate gated rules |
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
| PRESEQ_LCEXTRAP | `preseq_lcextrap` / `preseq_lcextrap_alt` | preseq 3.2.0 | `-verbose -bam`, `-pe` only for paired-end samples; the `*.command.log` is preseq's own stderr. Upstream 5.0.0 now runs preseq on the pre-deduplication Bismark BAM; the port still uses the final (deduplicated) BAM (documented deviation below) |
| PICARD_CREATESEQUENCEDICTIONARY | `picard_createsequencedictionary` | picard 3.4.0 | runs only when `collecthsmetrics` is requested, like upstream; targeted env |
| PICARD_BEDTOINTERVALLIST | `picard_bedtointervallist` | picard 3.4.0 | output named `target_regions.intervallist` (fixed name; see deviations); targeted env |
| WIDEN_TARGETS_CPG | `widen_targets_cpg` | bedtools 2.31.1, gawk 5.3.1 | vendored upstream `widen_targets_cpg.sh`: widens target edges that cut a CpG, reports skipped/clipped targets |
| FILTER_BEDGRAPH_TARGETS | `bedtools_intersect` (+ `_bwameth`, `_chg`, `_chh`, `_rastair`, `_rastair2`) | bedtools 2.31.1 | 5.0.0 header-preserving `bedtools intersect -wa -u`; rastair/rastair2 calls are padded to their CpG per strand and restored; outputs `*.targeted.bedGraph` / `*.targeted.bed` |
| FILTER_COV_TARGETS | `filter_cov_targets` | bedtools 2.31.1 | 5.0.0 Bismark coverage filter, output `*.targeted.cov` |
| PICARD_COLLECTHSMETRICS | `picard_collecthsmetrics` / `_alt` / `_bwamem3` / `_panels` | picard 3.4.0 | same intervals for bait and target; runs on the final BAM of every aligner, including TAPS/5-Base, like upstream 5.0.0; `_panels` loops over the multi-panel manifest and writes `<sample>.<panel>.CollectHsMetrics.coverage_metrics` |
| RIKER_MULTI | `riker_multi` / `riker_multi_se` | riker 0.5.0, bedtools 2.31.1 | `riker multi -i <final BAM> --reference <fasta> -o <sample> --threads cpus --tools alignment basic [isize] wgs gcbias [hybcap]`, `--wgs::include-unpaired-reads` for SE, `--hybcap::near-distance 500` with the targets as baits+targets (panel union for a multi-panel run); ten txt tables published, hybcap tables extra, PDF/RNA/BigWig out (deviation 29) |
| METHURATOR_GTESTIMATOR / PLOT | `methurator_gtestimator` / `methurator_plot` | methurator 2.2.0 | `gt-estimator <bam> --fasta <fasta> -@ cpus --outdir . [--compute_ci --rrbs --minimum-coverage --t-max]`, `mv methurator_summary.yml <sample>.yml`, then `plot --summary <sample>.yml`; plots published per sample (upstream's error-ignore policy is a deviation 31) |
| METHYLSIEVE (whole BAM) | `methylsieve_collate` + `methylsieve` | methylsieve 0.3.0, samtools 1.25 | `samtools collate --input-fmt-option 'filter=!(flag & 0xD00)'`, then `methylsieve --chemistry taps|illumina-5base --sample <id> --mbias-mask --compression-level 1 --control-contig <contig>...`; masked BAM discarded; `*.tsv`/`*.pdf` published per sample |
| METHYLSIEVE_REGIONS + SELECT_REGION_PAIRS | `methylsieve_regions` | methylsieve 0.3.0, samtools 1.25 | one run per panel BED and control contig: `samtools view -F 0xD04 -M -L <bed>` names, `samtools view -P -L <bed> -F 0xD00 -N names` collated; zero templates warns and skips; no `--control-contig` for regions |
| METHYLSIEVE_SUMMARY | folded into `methylsieve` / `methylsieve_regions` | gawk 5.3.1, gzip 1.15 | vendored `methylsieve_summary.sh` (`-r region -k panel|control`) writes the conversion table and CpG M-bias line graph per run |
| METHYLATION_SUMMARY | `methylation_summary` / `targeted_panels_methylation_summary` | gawk 5.3.1, gzip 1.15 | vendored `methylation_summary.sh` with `-f bedgraph|rastair|rastair2`, `-n bismark|methyldackel|rastair[2]`, `-c control_contigs`, `-l panel -H` for panels; outputs `*_generalstats/_beta_hist/_contigs/_controls_generalstats_mqc.tsv` |
| FASTQ_CONTROLS_BISMARK | `control_bismark_genomepreparation` + `control_bismark_calls` | bismark 3.6.0 | one control index, then per sample Bismark `--upto control_reads`, `--CX` extraction and `coverage2cytosine --CX`; `*.controls.CX_report.txt.gz` + alignment report feed the summary; low-read warning |
| CONTROL CONTIG CHECK | `control_contigs_check` | coreutils 9.5 | fails before work when a name is absent from a generated FASTA index; upstream warns when no index exists |
| FGUMI_EXTRACT / FGUMI_FASTQ | `fgumi_extract` / `fgumi_fastq` / `fgumi_fastq_se` | fgumi 0.9.0, gzip 1.14 | read structures or read-name UMIs, UMI-stripped FASTQs fed to Trim Galore; `--annotate-read-names` for Bismark |
| FGUMI_ZIPPER / SORT / DEDUP | `fgumi_zipper` / `fgumi_sort_template` / `fgumi_dedup` / `fgumi_sort_coordinate` | fgumi 0.9.0 | zipper copies UMIs onto bwameth/bwamem alignments, template sort, `dedup --strategy --include-unmapped --include-non-pf-reads`, coordinate sort + index |
| FGUMI_RUNALL / DEDUP / SORT | `fgumi_runall` / `fgumi_dedup_bwamem3` / `fgumi_sort_bwamem3` / `_nodedup` | fgumi 0.9.0, bwa-mem3 0.18.0 | runall extract|sort with bwa-mem3 `--meth`/`--meth=taps`, dedup unless `skip_deduplication`, coordinate sort + index |
| UMI_CHECK | `umi_check` | coreutils 9.5 | per-sample structure count/M-segment/RRBS-R2/read-name checks before trimming (upstream `checkUmiInput`/`checkUmiReadNames`) |
| BISMARK_DEDUPLICATE (UMI) | `bismark_deduplicate` / `_se` | bismark 3.6.0 | `--barcode --umi_mismatches 0|1` with `with_umi` (`identity` vs `adjacency`) |
| MULTI-PANEL TARGETED | `widen_targets_cpg_panels` / `filter_bedgraph_panels` / `filter_cov_panels` / `picard_collecthsmetrics_panels` / `target_panels_multiqc_config` | bedtools 2.31.1, picard 3.4.0 | explicit `target_panels_manifest`; per-panel widened BEDs, filtered `*.targeted.*`, HsMetrics and generated MultiQC sections; declared directory/TSV aggregates (deviation 30) |
| UNMAPPED | `bismark_unmapped` / `bismark_unmapped_se` | coreutils 9.5 | publishes `*.fq.gz_unmapped_reads_1.fq.gz` / `_2` (SE `*_unmapped_reads.fq.gz`) in `results/bismark/alignments/unmapped/<sample>/` (deviation 34) |
| MULTIQC | `multiqc` / `multiqc_bwameth` / `multiqc_bwamem` / `multiqc_bwamem3` | multiqc 1.35 | one rule per aligner branch; feeds the 5.0.0 inputs: Trim Galore JSON reports, raw + trimmed FastQC zips (plus standalone zips with `skip_trimming`), bismark/samtools/picard/qualimap/preseq files, rastair 2 bcftools stats + summaries, the dupblaster/fgumi custom-content tables, methylsieve/general-summary/riker/methurator content, the Bismark alignment-mode table and the per-panel HsMetrics sections; the `multiqc_config_trimgalore_fastqc.yml` split gives separate "FastQC (raw)" and "FastQC (trimmed)" sections |
| SAMTOOLS_FAIDX | `samtools_faidx` | samtools 1.25, htslib 1.25, gzip 1.13 | stages the reference at `refs/FastaRef/reference.fa`; upstream gate (bwameth/bwamem/collecthsmetrics) reproduced |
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
   into the tool envs (gzip added to `bismark_genomeprep`/`samtools_faidx`,
   and `conda-forge::gzip=1.13` to `bismark` for the extractor's gzip
   validation/placeholder writes), and the four upstream rastair 0.8 envs are consolidated into one
   (`rastair=0.8.2=*_2` + `r-base=4.4.0`). The rastair 2 env keeps
   upstream's `htslib=1.24`/`rastair=2.2.0` pins and adds
   `r-base=4.4.3`, the version its conda-forge `r-markdown`/`r-digest`
   builds require (without the pin the macOS arm64 solve picked R 4.4.1
   and `digest.so` failed to load).
7. **TAPS on the bismark aligner** — upstream 5.0.0 gives `--aligner
   bismark` a bwa-mem3 5-Base/TAPS mode, ported in Phase 2; rastair does not
   run on that branch (Bismark makes the calls), exactly like upstream. The
   pre-5.0.0 behavior (no fasta index, rastair produced nothing) no longer
   applies.
8. **`bwa_index` resources** — upstream requests `5.37 x fasta.size()`
   memory dynamically; the port uses a fixed 4 threads / 24G / 24h budget.
9. **`skip_deduplication`/`rrbs`** — upstream passes the *alignment* BAM
   downstream when deduplication is skipped, and preseq therefore runs on
   the pre-dedup BAM. The port publishes a canonical
   `<sample>...deduplicated.bam` (Bismark) or `<sample>.markdup.sorted.bam`
   (bwameth/bwamem) symlink to that alignment BAM via
   `bismark_stage_skipdedup`/`bismark_stage_skipdedup_se` and
   `bwa_stage_skipdedup`. Extraction, coverage2cytosine, reports,
   MethylDackel, qualimap, preseq, riker and methurator all consume the same
   pre-dedup bytes under the deduplicated name, matching upstream's
   downstream input but not its file name (naming/staging deviation 28).
   This is not a missing path. The R2-ignore auto rule still treats `rrbs`
   as an R2-handling mode, matching the upstream estimation.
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
    Bismark 3.6.0 removes empty per-context files at finalize time;
    `bin/bismark_move_calls.sh` reads the extractor's own `was empty ->
    deleted` / `created empty (no methylation calls) -> kept` log lines and
    writes a valid empty gzip placeholder only for contexts reported empty
    (a missing file with no such log line is fatal), validates every gzip
    with `gzip -t`, and logs the data/empty counts.
17. **FastQC without fastqc** — the `skip_fastqc` and default paths are
    separate Trim Galore rules because the raw/trimmed FastQC outputs are
    conditional; the trimmed-read/report paths are shared and the
    complementary `when` gates select the writer.
18. **`--unmapped` outputs** — the flag is passed to Bismark and the
    `bismark_unmapped`/`bismark_unmapped_se` rules publish the files Bismark
    writes: paired-end
    `<sample>_1_val_1.fq.gz_unmapped_reads_1.fq.gz` and
    `<sample>_2_val_2.fq.gz_unmapped_reads_2.fq.gz`, single-end
    `<sample>_trimmed.fq.gz_unmapped_reads.fq.gz`, under
    `results/bismark/alignments/unmapped/<sample>/` (see deviation 34).
    With zero unmapped reads the per-sample directory is empty, matching
    upstream's glob that publishes nothing. Alignment clears this sample's
    stale staging files/cwd residue before running (scoped by sample) and
    publication clears the per-sample output dir first and fails on any
    incomplete pair or failed move. Applies to the plain
    bismark/bismark_hisat routes, including 5-Base/TAPS mode.
19. **rastair 0.8 single-end warning** — upstream 5.0.0 warns that rastair
    0.8 cannot call single-end TAPS samples. The three rastair 0.8 call
    rules (`rastair_call_bwameth`, `rastair_call_bwamem`,
    `rastair_call_bwamem3`) emit the same warning on single-end samples and
    continue without failing; single-end TAPS users should use
    `taps_caller = "rastair2"`. The warning branch is asserted in the
    acceptance suite.
20. **`taps` does not change `aligner`** — upstream's config default
    `aligner = params.taps ? 'bwamem3' : 'bismark'` is dynamic; oxo-flow
    config values are literal, so `taps = true` alone keeps `bismark`
    (Bismark's 5-Base/TAPS mode) and the rastair route needs
    `aligner = "bwamem3"` explicitly. Both are valid upstream invocations
    (`--aligner bismark --taps` vs `--taps`), but the bare `--taps` default
    is not reproduced.
21. **5-Base/TAPS output names** — Bismark names 5-Base/TAPS alignments
    `*_bismark_bwamem3_*`; the port renames them to the canonical
    `*_bismark_bt2_*` names so the shared dedup/extraction/report chain runs
    unchanged (the same cosmetic normalization as the hisat2 deviation #1).
22. **bwamem3 downstream names with `skip_deduplication`/`rrbs`** — upstream
    names MethylDackel files after `<sample>.sorted.bam` in that mode. The
    port stages a canonical `<sample>.markdup.sorted.bam` symlink for the
    MethylDackel rules, so call-file names stay identical to the deduplicated
    run; the final BAM itself keeps the upstream `*.sorted.bam` name.
23. **rastair 2 M-bias files** — upstream publishes every per-contig
    `*.cutoffs.txt`; the port publishes only the cutoffs for the longest
    contig (the one its call uses). The rastair 2 summary tables are staged
    per sample under `results/rastair2/summary/<sample>/` and fed to MultiQC;
    upstream does not publish them at all.
24. **dupblaster intermediate BAM** — upstream publishes only the dupblaster
    metrics and mako's sorted BAM; the port additionally declares
    `results/bwamem3/deduplicated/dupblaster/<sample>.markdup.bam` so the
    oxo-flow DAG has a concrete intermediate. The dupblaster
    `sequencing-units`/`spectrum`/PDF outputs are not declared.
25. **Targeted panel input and coverage naming** — multi-panel runs use the
    explicit `target_panels_manifest` TSV instead of upstream's
    comma-separated `--target_regions_file` list; config_guard rejects a
    comma list rather than mis-reading it as one path (see deviation 30 for
    the manifest and output layout). Per-panel files keep the upstream
    `<source>.<panel>.targeted.*` names; single-panel `*.targeted.cov` and
    `*.targeted.bedGraph` keep the port's canonical sample names, while
    upstream prefixes them with the input file's basename.
26. **rastair 2 M-bias report on macOS** — rastair's `QC_report.Rmd` calls
    `zcat`; macOS `/usr/bin/zcat` is BSD and refuses `.gz` files. The rule
    prepends a GNU-compatible `zcat` shim (`gzip -cd`) to PATH for that call,
    matching the Linux containers upstream uses. No change on Linux.
27. **Consolidated Phase 3 environments** — upstream gives riker, methylsieve,
    its region selector, methylsieve_summary, the four fgumi processes and
    the control/coverage helpers separate envs. The port merges them into
    `envs/upstream/riker.yaml` (riker + bedtools for the union BED),
    `envs/upstream/methylsieve.yaml` (methylsieve + samtools/htslib for region
    selection + gawk/gzip for the summary), `envs/upstream/fgumi.yaml` (fgumi + gzip)
    and `envs/upstream/fgumi_runall.yaml` (upstream's exact bwa-mem3/fgumi/coreutils/
    findutils pins). Versions are unchanged.
28. **Skipped-deduplication BAM names** — upstream passes the alignment BAM
    downstream and publishes it as `<sample>.sorted.bam` (Bismark) or the
    sorted alignment (bwameth/bwamem). The port stages a canonical
    `<sample>...deduplicated.bam` / `<sample>.markdup.sorted.bam` symlink to
    the alignment BAM (the Phase 2 bwamem3 pattern), so call, HTML and
    MultiQC names stay identical across dedup modes; the final BAM itself
    carries the canonical deduplicated name.
29. **riker outputs** — the port declares the ten upstream-published txt
    tables. `--hybcap` also writes `*.hybcap-metrics.txt` /
    `*.hybcap-per-target.txt` into `results/riker/` (extra, undeclared files
    that MultiQC still reads); both are treated as optional because riker
    0.5.0 does not write the per-target table for BED3 targets (upstream
    declares it optional too). The PDF, RNA and BigWig outputs (upstream
    optional emits, only written when requested) are not declared.
30. **Multi-panel layout** — oxo-flow rule outputs are static, so the panel
    list comes from `target_panels_manifest` instead of upstream's
    comma-separated `--target_regions_file`. Per-panel files keep the
    upstream names (`<source>.<panel>.targeted.*`,
    `<sample>.<panel>.CollectHsMetrics.coverage_metrics`) but are published
    in `results/targeted/panels/{widened,bedgraph,coverage,enrichment_metrics,
    methylation_summary}/<...>/` with an aggregate `panels.tsv`; extraction
    and HsMetrics loop over the panels within one per-sample task instead of
    one Nextflow task per panel. Panel sections in MultiQC are generated from
    the manifest, matching upstream's anchors.
31. **methurator error policy** — upstream sets `errorStrategy = ignore` for
    `METHURATOR_GTESTIMATOR`/`METHURATOR_PLOT`. The port's rules fail loudly
    (a missing summary is not silently accepted), at the cost of not
    matching upstream's ignore-on-error behavior.
32. **Spike-in control implementation** — upstream runs
    `FASTQ_CONTROLS_BISMARK` as a subworkflow with separate Bismark
    align/extract/coverage2cytosine tasks; the port consolidates them into
    `control_bismark_genomepreparation` + `control_bismark_calls` so the
    intermediate BAM/coverage stay out of the published tree. The
    `read-name` routing is simplified to the canonical
    `<sample>.controls_align_report.txt` name (upstream's control reports all
    use the `controls` prefix). `control_contigs` is checked against the
    FASTA index whenever one is built; upstream only checks when an index
    channel exists and otherwise warns.
33. **methylsieve file layout** — the masked BAM is discarded in both, but
    the port publishes the metrics as `results/methylsieve/<sample>/` and
    `results/methylsieve/regions/<sample>/` (upstream's flat
    `results/methylsieve/<sample>.*` and panel/control subdirectories).
    The conversion-matrix TSV/PDF is kept when methylsieve writes it, so no
    optional output is lost. `METHYLSIEVE_SUMMARY` is folded into the same
    rules (upstream runs it as a separate process).
34. **`--unmapped` file layout** — upstream publishes
    `<input>_unmapped_reads_1/2.fq.gz` flat in
    `results/<aligner>/alignments/unmapped/`. Because rule outputs are
    static, the port publishes them in
    `results/bismark/alignments/unmapped/<sample>/` (same file names inside,
    per-sample directory); with zero unmapped reads the directory is empty,
    matching upstream's glob that publishes nothing.
35. **Per-sample scratch directories** — the engine runs rule instances in
    the project working directory, so every rule that needs scratch (the
    Phase 3 per-sample rules, the Bismark extractor log, Picard/QualiMap/
    dupblaster/mako/fgumi temp dirs, the MethylDackel rules, samtools
    collate/sort temp prefixes, the bismark2report/summary staging dirs, the
    targeted widening/filtering scratch and the MultiQC staging dir) creates
    a private `mktemp -d "${TMPDIR:-/tmp}/<rule>[.<sample>].XXXXXX"` directory
    and removes it with an `EXIT` trap; `--tmp-dir`/`--TMP_DIR`/
    `_JAVA_OPTIONS`/`-T` point there, so no scratch is written into the
    shared repo root. The MethylDackel branches stage the BAM/BAI as symlinks
    inside that private scratch, so no fixed cwd symlinks or files beside
    the input BAM exist. Tools run from inside the directory receive absolute
    reference/input paths where needed. This keeps `-j 2` multi-sample runs
    isolated; upstream uses per-task Nextflow work directories. Test-only
    `OXO_TEST_SUMMARY_SLEEP` widens the summary window in the concurrency
    regression and is unset in normal runs.
36. **Declared symlink outputs and the Web boundary** — `samtools_faidx`
    declares `refs/FastaRef/reference.fa` (an absolute symlink to an
    uncompressed configured FASTA, or a decompressed regular file for a `.gz`
    FASTA). Uncompressed FASTAs are also staged as absolute symlinks by
    `bismark_genomepreparation`, `bwa_index`, `bwamem3_index` and
    `control_bismark_genomepreparation`; `bwameth_index` removes its
    uncompressed FASTA link after indexing because `bwameth_align` points
    bwameth.py at the configured FASTA (for `.gz` inputs all these rules
    keep a decompressed regular file). The skip-dedup stage rules publish
    canonical-name absolute symlinks to the alignment BAM. On the local CLI
    and Slurm runners of oxo-flow v0.36.1 these symlinks pass output
    validation including `--verify-outputs` and `--rerun` (verified in
    source and with isolated runs on macOS arm64 and the Linux bench binary;
    an older comment that blamed engine output validation came from a
    dangling relative symlink). **Web boundary:** the v0.36.1 Web
    remote-pull/result archive rejects symlink members with absolute or `..`
    targets, and Web file serving refuses terminal symlinks, so a Web pull
    of a run that leaves such a symlink fails extraction (for example the
    default uncompressed fixture FASTA leaves
    `refs/BismarkIndex/reference.fa` as an absolute symlink). This boundary
    is source-inspected (`crates/oxo-flow-core/src/archive.rs:321-346`,
    `oxo-flow-web/src/domains/clusters/remote.rs:286-308`;
    `run-on-cluster.md:706-725`), not exercised by the suite; use CLI/Slurm
    (or gzipped FASTAs without skip-dedup symlinks) for Web runs. The
    symlinks are kept deliberately so multi-GB references and BAMs are not
    copied; `test/run.sh` probes local CLI symlink acceptance and checks the
    `samtools_faidx` and skip-dedup symlink targets resolve; the other
    reference-index symlink shells are covered by expanded-shell checks.

37. **bwa-mem3 index memory** — upstream `BWAMEM3_INDEX` sizes `task.memory`
    dynamically at `280 MB * ceil(FASTA_size/10 Mb) * 2` (~560 MB per 10 Mb;
    ~168 GB for a 3 Gb human genome). Static oxo-flow rule resources cannot
    follow the input size, so the port computes the required `--max-memory`
    from the staged FASTA and fails closed before invoking bwa-mem3 when it
    exceeds the task allocation. The default `bwamem3_index` rule keeps the
    previous 72G budget (up to ~1.3 Gb references) and the opt-in 192G
    `bwamem3_index_high_memory` rule (`bwamem3_index_high_memory = true`, or
    a prebuilt `--bwamem3_index`) covers human/mouse references.
38. **Exact conda closure lockfiles** — the direct upstream pin manifests
    live in `envs/upstream/*.yaml` (outside top-level `envs/` so the
    bench-host env enumerator sees only the 29 runtime lockfiles), while
    every rule uses `envs/<name>.lock.yml`, generated by solving those pins
    for linux-64 with conda-forge + bioconda (`nodefaults`) under conda
    24.9.1: every transitive package is pinned to
    `channel::name=version=build`. The committed
    `envs/closure-manifest.json` records the exact conda-solve package set
    and source `sha256` for each source spec; `test/check_env_locks.py`
    requires every lock to match that manifest exactly (no missing or
    extra package) and requires every direct pin, and its `--solve` mode
    re-solves source specs with conda and compares the live result exactly.
    This prevents transitive solver drift on rebuilds. The lockfiles are
    Linux x86_64 only (the bench/HPC target); other platforms can recreate
    environments from the `envs/upstream/*.yaml` sources (not used by the
    defaults). Engine lint therefore no longer reports W016 for the rules.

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
| Picard 3.5.0 for MarkDuplicates/AddOrReplaceReadGroups and 3.4.0 for CreateSequenceDictionary/BedToIntervalList/CollectHsMetrics, with `*.metrics.txt` naming | `modules/nf-core/picard/*/environment.yml`, `markduplicates/main.nf` | ported (split envs: `envs/upstream/picard.yaml`, `envs/upstream/picard_targeted.yaml`) |
| MultiQC 1.35 | `modules/nf-core/multiqc/environment.yml` | ported |
| bwameth 0.2.10 + task-local reference dir | `modules/nf-core/bwameth/{index,align}/environment.yml`, align `main.nf`; CHANGELOG #637 | ported |
| FastQC 2 CPUs / 8 GB; SAMTOOLS_FLAGSTAT 4 CPUs; TRIMGALORE 12 CPUs / 4 GB | `conf/base.config`; CHANGELOG #704/#709 | ported |
| `--relax_mismatches` + `--local_alignment` launch-time error | `subworkflows/local/utils_nfcore_methylseq_pipeline/main.nf`; CHANGELOG #472/#646 | ported via `config_guard` (fails fast for `aligner = bismark`) |

### Ported in Phase 2

| 5.0.0 feature | Evidence (upstream) | Port status |
|---|---|---|
| `--aligner bwamem3`, bwa-mem3 0.18.0, `--bwamem3_index`, `--meth` index | `modules/nf-core/bwamem3/{index,mem}`, `subworkflows/nf-core/fastq_align_dedup_bwamem3/main.nf`; CHANGELOG #638/#643/#668 | ported: index build/archive/dir/prefix, `mem --meth`/`--meth=taps`, -K and read group |
| dupblaster 0.3.1 + mako 0.1.8 dedup, `--dedup_tool`, `--dupblaster_sequencing_duplicates` | `modules/nf-core/{dupblaster,mako}`, `conf/modules/{dupblaster,mako,bwamem3_mem}.config`; CHANGELOG #668/#701/#705 | ported: dupblaster default, Picard option, mako sort/index, dupblaster MultiQC table |
| Bismark 5-Base/TAPS mode (`--illumina_5base`, `--taps`/`--five_base_baseq` with `--aligner bismark`) | `modules/nf-core/bismark/align/main.nf`, `conf/modules/bismark_align.config`, `bismarkBwamem3()`; CHANGELOG #619/#672/#683 | ported: bwa-mem3 --meth index, `--bwamem3 --five_base_index`, FASTA genome, normal dedup/extraction/report chain, FASTA-genome coverage2cytosine |
| rastair 2.2.0 (`--taps_caller rastair2`, `--accept_rastair2_license`, `--rastair2_mbias_region`, `--rastair2_no_ml`, `--rastair2_ml_threshold`, `--rastair2_all_sites`) | `modules/nf-core/rastair2/*`, `modules/local/rastair2_summary`, `conf/modules/rastair2_*`, license gate in `utils_nfcore_methylseq_pipeline`; CHANGELOG #638/#700/#704 | ported behind the license gate: per-read M-bias, call (VCF/BED), bcftools stats, MultiQC summary |
| `--trim_OT`/`--trim_OB` explicit TAPS trims for both callers | `workflows/methylseq/main.nf`, `subworkflows/nf-core/bam_taps_conversion`; CHANGELOG #638 | ported: overrides skip the M-bias steps; an unset one means `0,0,0,0` |
| 5.0.0 targeted CpG-boundary filters (`widen_targets_cpg`, `filter_bedgraph_targets`, `filter_cov_targets`) and `*.targeted.cov` | `modules/local/{widen_targets_cpg,filter_bedgraph_targets,filter_cov_targets}`, `bin/widen_targets_cpg.sh`; CHANGELOG #573/#604/#653/#666/#669 | ported for one target BED and, in Phase 3, per panel from `target_panels_manifest`, including the rastair/rastair2 `*.targeted.bed` paths |
| Targeted TAPS / CollectHsMetrics on the final BAM of every aligner | `workflows/methylseq/main.nf` (`TARGETED_SEQUENCING` call), `subworkflows/local/targeted_sequencing` | ported: targeted rastair 0.8/2 calls, HsMetrics for bismark/bwameth/bwamem/bwamem3; Phase 3 adds the per-panel variants |
| rastair2/dupblaster MultiQC custom content | `assets/multiqc_config.yml`, `dupblasterMqcHeader/Row`, `rastair2_summary` | ported: custom-content order + generated tables |

### Ported in Phase 3

| 5.0.0 feature | Evidence (upstream) | Port status |
|---|---|---|
| riker (`--run_riker`) | `modules/nf-core/riker/multi`, `conf/modules/riker_multi.config`, `workflows/methylseq/main.nf` (RIKER_MULTI call); CHANGELOG #645 | ported: final-BAM run on every aligner, PE/SE tool sets, hybcap with targets, ten txt tables + riker MultiQC module; PDF/RNA/BigWig extras excluded (deviation 29) |
| methurator (`--run_methurator`, `methurator_minimum_coverage`, `methurator_t_max`, `methurator_compute_ci`) | `modules/nf-core/methurator/{gtestimator,plot}`, `conf/modules/methurator_*`; CHANGELOG #609/#697 | ported: gt-estimator + plot, upstream flags, per-sample YAML/plots; error-ignore policy intentionally not copied (deviation 31) |
| methylsieve (`--run_methylsieve`, whole BAM + panel/control regions) | `modules/nf-core/methylsieve`, `modules/local/select_region_pairs`, `modules/local/methylsieve_summary`, `conf/modules/methylsieve.config`, `workflows/methylseq/main.nf` (isTaps branch); CHANGELOG #674/#698/#707 | ported on the rastair route: collate, whole-BAM and per-panel/control-contig runs, zero-template warning, conversion/M-bias MultiQC content; per-sample directories (deviation 33) |
| Methylation summary (`--run_methylation_summary`) | `modules/local/methylation_summary`, `bin/methylation_summary.sh`, `workflows/methylseq/main.nf`; CHANGELOG #394/#601/#673 | ported: generalstats/beta/contigs tables for bedgraph (MethylDackel), Bismark coverage and rastair 0.8, `-c` control contigs; skipped for rastair 2 and Bismark NOMe like upstream |
| Spike-in controls (`--control_contigs`, `--control_fasta`, `--control_reads`) | `subworkflows/local/fastq_controls_bismark`, `conf/subworkflows/fastq_controls_bismark.config`, `checkControlContigs`; CHANGELOG #394/#601/#673 | ported: separate control index, first-N control alignment, `--CX` calls, CX report + alignment report in the summary, low-read warning; index-name validation before work when an index exists |
| UMI/fgumi (`--with_umi`, `--umi_read_structure`, `--umi_dedup_strategy`, `deduplicate_bismark --barcode`) | `modules/nf-core/fgumi/{extract,fastq,runall,zipper,dedup,sort}`, `subworkflows/local/{fastq_extract_umi_fgumi,bam_dedup_umi_fgumi,fastq_align_dedup_umi_bwamem3}`, `checkUmiInput`/`checkUmiReadNames`; CHANGELOG #650/#651/#689/#692/#694/#695 | ported on all aligners: per-sample validation, fgumi extract/fastq before trimming, zipper/sort/dedup on bwameth/bwamem, runall/dedup/sort on bwamem3, `--barcode` on Bismark, RRBS keeps dedup, fgumi MultiQC table |
| Multi-panel targeted sequencing (`targetPanels()`, per-panel HsMetrics/MultiQC/methylation summary) | `workflows/methylseq/main.nf` (`targetPanels()`, `targetPanelsMultiqcConfig`), `subworkflows/local/targeted_sequencing`, `conf/modules/{bedtools_intersect,filter_cov_targets,picard_collecthsmetrics,methylation_summary}.config`; CHANGELOG #573/#604/#653/#666/#669 | ported through an explicit `target_panels_manifest`: per-panel widening/filtering/HsMetrics/summary, generated per-panel MultiQC sections, merged union for riker; declared directory/TSV aggregates (deviation 30) |
| MultiQC custom content for the new features (fgumi, methylsieve, general summary, Bismark alignment mode) | `assets/multiqc_config.yml` custom_content; `workflows/methylseq/main.nf` (`ch_aligner_mqc`, `fgumiDedupRow`, `ch_methylsieve_mqc`, `ch_methylation_summary_mqc`) | ported: generated only when the producing rule ran, in the upstream custom-content order, plus a generated methurator table |
| `--unmapped` FASTQ publication | `conf/modules/bismark_align.config` (`alignments/unmapped/*.fq.gz`), `docs/output.md`; upstream test assertions | ported: PE `*.fq.gz_unmapped_reads_1/2.fq.gz` and SE `*_unmapped_reads.fq.gz` declared and published |
| rastair 0.8 single-end warning | `workflows/methylseq/main.nf` (isTaps + taps_caller rastair warning) | ported: the rastair 0.8 call rules log the warning, do not fail |
| `skip_deduplication`/`rrbs` downstream BAM | `subworkflows/nf-core/fastq_align_dedup_bismark`, `fastq_align_dedup_bwameth`, `fastq_align_dedup_bwamem` (alignment BAM passed when dedup is skipped) | ported: canonical deduplicated-name symlinks to the alignment BAM on the bismark and bwameth/bwamem branches; the bwamem rrbs gate was corrected; no silent partial path |

### Excluded (with reason and evidence)

| 5.0.0 feature | Evidence (upstream) | Why not ported |
|---|---|---|
| riker PDF/RNA/BigWig outputs | `modules/nf-core/riker/multi/main.nf` optional emits (`*.pdf`, `*.rna-*`, `*.wgs-per-base.bw`), `conf/modules/riker_multi.config` | Not requested by the upstream ext.args used here (no `--pdf`, no RNA collectors, no BigWig interval); the port declares the ten txt tables and keeps the hybcap tables as extra files. The optional formats remain out (deviation 29). |
| upstream `-profile test_taps` dataset (mouse chr19 TAPS + methylated/unmodified spike-ins) | `conf/test_taps.config`, `assets/samplesheet_taps.csv`; CHANGELOG #638 | Not committed: the reads are ~1.4 MB but the reference (`genome_taps.fa.gz`) is 19.5 MB and is fetched from nf-core/test-datasets; the port instead ships its own deterministic synthetic TAPS fixture (`test/fixtures/raw_taps`, generated by `test/fixtures/generate_taps.py`: 300 read pairs, 110 bp, `TAPS1_*` names, non-CpG C→T conversion with CpG C preserved; R2 is the reverse complement of the same converted fragment and both mates map, unlike a stitched-together R2) plus a control FASTA, and uses it in the suite and in the taps + rastair2 + 5-Base live runs. It does not claim an upstream mouse-data comparison. |
| Parabricks 4.8.0-1 updates | `conf/modules/parabricks_*`; CHANGELOG #638/#641 | Not applicable: commercial GPU accelerator with no conda pin (see metadata `not_applicable`). |

Nothing in this table is silently dropped from the workflow: an excluded
feature is gated off and recorded here and in `metadata.json`. `config_guard`
fails fast for removed/invalid combinations, the rastair 2 license gate and
an invalid panel manifest. Engine 0.35 only warns about undeclared keys;
remove them rather than expecting a rejection.

## Test

Run the acceptance test (validate + lint + dry-run, plus focused 5.0.0
assertions: combined index, `-p` threading, Trim Galore raw/trimmed FastQC
and JSON, R2 auto defaults, split/comprehensive call variants, `skip_fastqc`,
`skip_trimming`, bwameth task-local reference, Picard metrics naming and the
split 3.4.0/3.5.0 pins, `config_guard` fail-fast behavior, the
`coverage2cytosine` 3.6.0 report names (including NOMe), absolute
`fasta`/`out_dir` paths, tool pins, the single-end routing dry-run, the
Phase 2 branches (bwa-mem3 index/align/dupblaster/mako/Picard selection,
Bismark 5-Base/TAPS alignment and coverage2cytosine, the rastair 2 license
gate and calling options, `trim_OT`/`trim_OB`, and the targeted CpG-boundary
filters plus targeted TAPS), and the Phase 3 branches (riker/methurator/
methylsieve flags and outputs, the methylation summary plus control
alignment, the UMI structures/barcode/dedup routes, the multi-panel manifest
validation and per-panel outputs, `--unmapped` publication, skip-dedup
staging, the rastair 0.8 single-end warning, the NOMe `--CX`/`--nome-seq`
audit). The Phase 3 shell check is not a default-config `bash -n`: branch
variants (Bismark 5-Base, bwa-meth/bwa-mem/bwa-mem3 UMI, RRBS, skipped dedup,
single-end, panels, controls, riker/methurator/methylsieve, unmapped) are
expanded with `oxo-flow debug` and `test/check_expanded_shells.py` fails when
any Phase 3 rule has no non-empty shell or a shell that `bash -n` rejects.
The suite also runs behavioral regressions for the independent-review
findings: fgumi reads preferred when trimming is skipped, unsorted bwa-mem
UMI output, UMI + skipped-dedup staging, optional riker hybcap outputs,
per-panel context naming through the real summary script, concurrent
two-sample summary scratch isolation, case-insensitive methylsieve region
collection, control-FASTA validation, the distinct TAPS fixture, MultiQC
module order/table visibility, per-panel methurator rows, sanitised panel
labels and the single-end control `--minins`/`--maxins` gate.
`test/audit_fixes.sh` (sourced at the end of `test/run.sh`) adds the
2026-12-19 audit matrix described under "Live-audit hardening": executed
boundary-stub branch/failure/rerun tests with numeric assertions, mutation
self-tests, the engine v0.36.1 symlink probe, and the static env-pin /
container / CI-pin / directory-cleanup sweep. `test/g4_audit_fixes.sh`
adds the 2026-12-20 G4 audit matrix: exact conda-closure manifest audit
(`test/check_env_locks.py`) plus deletion/addition/source-hash/solver
mutations, MultiQC whitespace/metachar-title and spaced `out_dir`/`raw_dir`
executed tests and mutations (staged symlinks resolve, exact argv tokens),
`bismark_report`/`bismark_summary` spaced staging/array tests, `cat_fastq`
exact input-group membership/prefix-collision tests, FASTA-derived
bwa-mem3 memory guard (3 Gb sparse FASTA) and high-memory override,
rastair2 targeted summary gate, methylsieve M-bias validation, FastQC
derived memory, and a static sweep over every rule shell (all config via
`[rules.envvars]`, quoted placeholders, no bare `{input}`, array path
lists). The suite uses the pinned CI
engine when run as `OXO=/path/to/oxo-flow bash test/run.sh`.

**Engine 0.38 optional-any plan boundary.** oxo-flow 0.38 (issue #1667)
evaluates `optional = "any"` / `optional = true` inputs at plan time against
files already on disk, so on a clean tree it reports rules whose alternatives
are in-plan producer outputs as `[skip: optional inputs missing]` even though
execution-time re-evaluation runs them (S1 `samtools_sort`/`bismark_summary`/
`multiqc`, and the branch-specific `samtools_*`, `methyldackel_*`,
`bismark_coverage2cytosine*`, `rastair*`, `bedtools_intersect*`,
`filter_cov_targets`, `picard_collecthsmetrics*`, `riker_multi`,
`methurator_gtestimator`, `methylsieve*`, `methylation_summary`, `multiqc_*`
and panel rules). `test/run.sh` probes that behavior once
(`ENGINE_OPTIONAL_ANY_SKIP`), accepts the optional-missing plan state only
for declared optional rules while printing each accepted state, pins the
exact skip set for the default/cytosine_report/nomeseq/bwameth/bwamem3
plans, and keeps every negative gate assertion rejecting the optional-missing
state as well as `[run:]`. `test/audit_2026_12_22_optional_any.sh` executes
the plan-skipped rule shells it covers with deterministic stubs — success
with row/numeric assertions and stub-injected failure for every listed
rule, plus targeted missing-input/missing-output and rerun/stale-clearing
tests and mutation self-tests for the `samtools_idxstats`,
`bismark_coverage2cytosine_nomeseq`, `rastair_call_bwamem`,
`rastair_mbias_bwamem3` and `multiqc_bwamem` failure guards — for
`samtools_sort`, `bismark_coverage2cytosine{,_nomeseq}`,
`samtools_stats{,_bwamem3}`, `samtools_flagstat_bwamem3`,
`samtools_idxstats`, `methyldackel_mbias_bwamem3`, `methylsieve_collate`,
`rastair_call_bwamem` and `rastair_call_bwamem3`, `rastair_mbias_bwamem3`,
`rastair2_mbias_bwamem3` (CpG and zero-CpG branches), `filter_cov_targets`,
`bedtools_intersect_bwameth{,_chg,_chh}`,
`picard_collecthsmetrics_bwamem3`, and
`multiqc_bwameth`/`multiqc_bwamem3`/`multiqc_bwamem` (plus the bwameth
`methyldackel_mbias` empty-output guard); the remaining
plan-skipped rules are executed by
`test/audit_fixes.sh`/`test/g4_audit_fixes.sh`/`test/run.sh`. The same suite
passes on 0.38.0 (using the documented plan boundary) and on the CI-pinned
v0.36.1 (which reports no optional-missing skips).

```bash
bash test/run.sh
```

The CI workflow installs the pinned oxo-flow v0.36.1 release (versioned
Linux x86_64 asset, SHA-256 verified) and runs the same suite.

### Phase 2 live verification

Phase 2 was exercised with oxo-flow 0.35.0 and engine-managed conda
environments on a macOS arm64 development machine, against the bundled 2 kb
fixture. This is an execution check of the new branches and flags, not a
byte-comparison with the upstream container runs:

- `bwamem3_index` built the `--meth` index (`bwa-mem3 index --meth
  --meth-only --max-memory ...`; the `--tmp-dir` scratch now uses a private
  temp dir), 3.4 s after the env bootstrap.
- `aligner=bwamem3` (bisulfite route) completed Trim Galore, bwa-mem3
  `mem --meth` alignment, dupblaster (`--single-end-strategy picard-exact`),
  mako sort/index, samtools stats and MethylDackel CpG extraction with
  0 failed rules. The BAM header records bwa-mem3 0.18.0, DUPBLASTER 0.3.1
  and mako; dupblaster metrics and the `S1.markdup.sorted_CpG.bedGraph` were
  produced.
- `aligner=bismark taps=true` completed the 5-Base/TAPS chain (align,
  deduplicate, extract) with 0 failed rules. The Bismark PE report records
  `bwa-mem3 version: 0.18.0`, `Library chemistry: TAPS (mC->T)` and the
  `--bwamem3 --five_base_index` command; the coverage file has 121 CpG rows.
- `bismark_coverage2cytosine_5base` (with `cytosine_report=true`) produced
  `S1.CpG_report.txt.gz` and `S1.cytosine_context_summary.txt` from
  `refs/FastaRef`.
- The targeted branch widened `chr1:500-800` to `chr1:500-801` at a CpG
  edge (`widen_targets_cpg`, 5.7 s), `filter_cov_targets` wrote 16 on-target
  `*.targeted.cov` rows, `bedtools_intersect` wrote 16
  `*.targeted.bedGraph` rows, and Picard CollectHsMetrics ran on the final
  Bismark BAM.
- The guard and license gate were run directly: invalid combinations exit
  non-zero with the upstream-style message, and `rastair2` without
  `accept_rastair2_license=true` fails before any work.
- rastair 2 (`aligner=bwamem3 taps=true taps_caller=rastair2
  accept_rastair2_license=true`) completed end to end: per-read M-bias with
  the HTML report and cutoffs, `rastair call` producing a VCF + CpG BED with
  real calls on the fixture, bcftools stats and the three MultiQC summary
  tables. The R Markdown M-bias report needed two environment fixes, now
  pinned/documented: `r-base=4.4.3` (the conda-forge r-markdown/digest
  builds) and a GNU-compatible `zcat` shim inside the rule (macOS
  `/usr/bin/zcat` refuses `.gz` files).
- rastair 0.8 with explicit `trim_OT=0,0,10,0`/`trim_OB=0,0,3,0` on
  bwa-mem3 completed with 0 failed rules (8 rules): the M-bias and parser
  rules were gated off, `rastair call` received the explicit trims and wrote
  the call table, and `rastair_methylkit` wrote the gzipped MethylKit table.
  The fixture is WGBS, not TAPS, so these runs exercise the code paths and
  produce calls where the data supports them; they are not a claim of
  upstream-equivalent TAPS biology.

### Phase 3 live verification

Phase 3 was exercised with oxo-flow 0.35.0 and engine-managed conda
environments on the same macOS arm64 development machine, against the
bundled 2 kb fixture (and the synthetic TAPS/control fixtures). Each variant
started from a clean `results/` + `.oxo-flow`, `-j 1`, and is an execution
check, not a byte-comparison with the upstream container runs:

- `run_riker=true` (default Bismark path) completed end to end and wrote the
  ten declared txt tables (`S1.alignment-metrics.txt`,
  `base-distribution-by-cycle`, `mean-quality-by-cycle`,
  `quality-score-distribution`, `gcbias-detail`, `gcbias-summary`,
  `isize-histogram`, `isize-metrics`, `wgs-metrics`, `wgs-coverage`) with
  non-zero content; the run reported 0 failed rules.
- `run_methurator=true` completed; `methurator_summary.yml` was renamed to
  `S1.yml` (24 KB) and `methurator plot` wrote three HTML plots (one per
  `1,10,15` minimum coverage) under `results/methurator/plots/S1/`.
- `run_methylation_summary=true control_fasta=test/fixtures/refs/controls.fa`
  completed: the control index/alignment/`--CX` call wrote
  `S1.controls_align_report.txt` and `S1.controls.CX_report.txt.gz`, and the
  summary wrote `generalstats`, `beta_hist`, `contigs` and
  `controls_generalstats` tables for S1.
- `aligner=bwamem3 taps=true run_methylsieve=true` with a target BED and
  `control_contigs=chr1` completed the collate + whole-BAM + region runs:
  `results/methylsieve/S1/` holds `S1.summary.tsv`, the conversion-matrix
  PDF and the methylsieve MultiQC table; `regions/S1/panel/targets/` and
  `regions/S1/control/chr1/` hold their TSV/PDF/MultiQC files and
  `regions.tsv` lists both regions. MultiQC contains the
  `methylsieve`, `methylsieve (panel targets)` and
  `methylsieve (control chr1)` sections. The methylsieve rules succeeded;
  the same run's Phase 2 `rastair_mbiasparser` task failed on this machine
  because the cached rastair 0.8 R environment has a ggplot2 built for
  R 4.4.3 against an r-base 4.4.0 env — an environment problem unrelated to
  the Phase 3 code, not a methylsieve failure.
- UMI/fgumi: `with_umi=true umi_read_structure='8M+T 8M+T'` on the default
  Bismark route completed end to end with 0 failed rules; `fgumi extract`
  wrote the unmapped BAM, `fgumi fastq --annotate-read-names` wrote the
  UMI-stripped pair, `deduplicate_bismark --barcode` produced the
  deduplicated BAM/report, and the rest of the chain (sort, extraction,
  report, summary, MultiQC) ran on it.
- Multi-panel targeted sequencing with `target_panels_manifest` (panel_a,
  panel_b) + `collecthsmetrics=true` + `run_methylation_summary=true`
  completed: both widened BEDs, both per-panel bedGraphs and coverage files,
  both `<sample>.<panel>.CollectHsMetrics.coverage_metrics` files (with
  interval lists), and the per-panel methylation summaries were produced.
  The final MultiQC run contains `HsMetrics: panel_a`,
  `HsMetrics: panel_b` (11 mentions each) and the Bismark alignment-mode
  section, generated from the manifest.
- UMI on bwa-mem3 (`aligner=bwamem3 taps=true with_umi=true
  umi_read_structure='8M+T 8M+T'`, explicit `trim_OT`/`trim_OB` to skip the
  Phase 2 M-bias step) completed: `fgumi runall` wrote the template BAM,
  `fgumi dedup` the metrics/histogram, `fgumi sort` the final
  `S1.markdup.sorted.bam` + BAI, the samtools stats and MultiQC fgumi table
  (`S1: 300 templates, 299 unique, 1 duplicate, 0.33%`) were produced.
- UMI on bwameth (`aligner=bwameth with_umi=true`, fgumi zipper route)
  completed: `fgumi extract`/`fastq`, Trim Galore, bwameth alignment,
  `fgumi zipper` (with the `refs/FastaRef/reference.dict` dictionary),
  template sort, `fgumi dedup` and coordinate sort produced the final
  `S1.markdup.sorted.bam` + BAI, MethylDackel calls and MultiQC fgumi table.
- `riker + methurator` together completed; the MultiQC report contains the
  native riker tables (alignment, base distribution, mean quality, quality
  distribution, GC bias, insert size, WGS) and the generated methurator
  table with one row per minimum coverage (`S1 @1x`, `S1 @10x`, `S1 @15x`;
  594 reads).
- A single-end rastair 0.8 TAPS run (`-t rastair_call_bwamem3`, S3 with
  `single_end_mode`) completed and executed the warning branch (the engine
  logs successful-rule stderr only on failure; the message is asserted from
  the expanded shell in `test/run.sh`).
- `--unmapped` on reads that do not map with Bismark (`aligner=bismark`,
  `raw_dir=test/fixtures/raw_emseq`) published
  `results/bismark/alignments/unmapped/S1/S1_1_val_1.fq.gz_unmapped_reads_1.fq.gz`
  and `_2` (1 KB each); a fully mapping fixture leaves the per-sample
  directory empty, like upstream publishing nothing.
- `skip_deduplication=true` (Bismark) completed: the alignment BAM was
  staged under the canonical deduplicated name, extraction/reports/coverage
  consumed it, and no `deduplicate_bismark` ran. `aligner=bwameth rrbs=true`
  completed with the same canonical staging and no Picard MarkDuplicates.
- `--nomeseq=true cytosine_report=true` completed and wrote the NOMe CpG and
  GpC reports/coverage (`S1.NOMe.CpG_report.txt.gz`,
  `S1.NOMe.GpC_report.txt.gz`, `S1.NOMe.CpG.cov.gz`, `S1.NOMe.GpC.cov.gz`)
  plus the context summary, confirming the `--CX` + `--nome-seq` audit.
- `aligner=bwamem3 taps=true taps_caller=rastair2
  accept_rastair2_license=true` on the synthetic TAPS fixture completed with
  0 failed rules; `aligner=bismark taps=true` on the same fixture also
  completed, exercising the 5-Base alignment/extraction paths.
- The synthetic TAPS fixture (`test/fixtures/raw_taps`, generated by
  `test/fixtures/generate_taps.py`: 300 deterministic 110 bp pairs with
  `TAPS1_*` names, non-CpG C→T conversion with CpG C preserved, R2 as the
  reverse complement of the same converted fragment; byte-distinct from
  `test/fixtures/raw`; not the upstream mouse chr19 dataset) drives the
  taps + rastair 2 + 5-Base runs below and is used by the acceptance suite;
  the upstream mouse dataset is not committed (19.5 MB reference) and no
  upstream-data comparison is claimed.

### Independent-review verification (PR #17 review)

Every review finding was re-tested live with oxo-flow 0.35.0 and the same
engine-managed conda environments (2 kb fixture unless noted). Each run below
started from a clean `results/`, and `EXIT=0` means the run completed with no
failed rules:

- **HIGH 1** (`with_umi=true skip_trimming=true`, EM-seq fixture): `EXIT=0`;
  `umi_check`, `fgumi extract` and `fgumi fastq` ran, and the aligner staged
  the UMI-stripped FASTQs (the regression runs the expanded shell and asserts
  the symlink targets). Bismark wrote its BAM.
- **HIGH 2** (`aligner=bwamem with_umi=true`, EM-seq fixture): `bwa_mem`
  wrote the input-order BAM and `fgumi zipper` succeeded with no
  queryname-order error; template sort, dedup and coordinate sort wrote the
  final `S1.markdup.sorted.bam`. (This run's only failure was the
  pre-existing `rastair_mbiasparser` R-environment problem; the rerun with
  explicit `trim_OT`/`trim_OB`, which skips the parser, finished `EXIT=0`.)
- **HIGH 3** (`aligner=bwameth with_umi=true skip_deduplication=true`):
  `EXIT=0`; `bwa_stage_skipdedup` staged the canonical markdup BAM and
  `methyldackel_extract`/`methyldackel_mbias` ran and wrote calls.
- **HIGH 4** (`run_riker=true` + BED3 `target_regions_file`, TAPS fixture):
  `EXIT=0`; riker wrote all ten txt tables (including the insert-size pair)
  and `S1.hybcap-metrics.txt`; the absent `S1.hybcap-per-target.txt` no
  longer fails the rule.
- **HIGH 5 + LOW 12** (`aligner=bwameth all_contexts=true` multi-panel):
  `EXIT=0`; the panel files are
  `S1.markdup.sorted_CHG.panel_a.targeted.bedGraph` (no doubled prefix), the
  per-panel summary populated the CpG/CHG/CHH columns from the correctly
  named files, the generated config contains `module_order` and
  `table_columns_visible`, and the MultiQC report contains the panel HsMetrics sections.
- **HIGH 6** (2 samples, `-j 2`, `OXO_TEST_SUMMARY_SLEEP=5`): `EXIT=0`;
  both `methylation_summary` rules completed, both MultiQC tables exist, and
  no shared scratch directory remained.
- **LOW 11** (`run_methurator=true`): `EXIT=0` on both the WGBS fixture and
  the regenerated TAPS fixture; the generated MultiQC table has three unique
  rows (`S1 @1x`, `S1 @10x`, `S1 @15x`) and the report contains the
  methurator section. The documented error-ignore deviation is still not
  exercised: a methurator failure would fail the rule loudly instead of
  publishing an empty estimate.
- **MEDIUM 8** (uppercase `PanelUpper` panel, methylsieve regions): the
  lower-cased `*panelupper*_mqc.tsv` tables land in the per-region directory.
- **MEDIUM 9**: malformed control FASTAs (duplicate, invalid, empty record,
  no sequences) fail the live `control_fasta_check`; the valid fixture
  passes and a >10 MB file only warns.
- **MEDIUM 10**: the regenerated `raw_taps` md5s differ from `raw`
  (`c971a79d…` vs `8b76667a…` for R1, `20691c7b…` vs `dd38fa04…` for R2),
  read names start with `@TAPS1_`, and R2 is the reverse complement of the
  same converted fragment, so `bwa-mem3 mem --meth=taps` mapped 600/600
  reads (the earlier fixture mapped only one mate per pair). A suite plan
  uses `raw_dir=test/fixtures/raw_taps`, and `aligner=bismark taps=true`
  completed on it.
- **LOW 15**: the expanded single-panel summary shell, run on a
  punctuation-heavy BED, produced sanitised (`my_panel`) filenames; the
  single-end control shell ran without `--minins`/`--maxins` (stubbed
  regression).

The review fixes also surfaced and fixed four latent bugs the new
variant/sandbox tests caught: a truncated `riker_multi_se` output loop (the
expanded shell was not valid bash), single-backslash `\n`/`\"` escapes in
embedded awk programs (TOML decoded them into real newlines/quotes), an
empty-array expansion in `methylsieve` that fails under `set -u` on bash
3.2, and `methurator` treating the reference FASTA as a candidate BAM.

### Re-review verification (PR #17 review, second round)

The second-round findings were re-tested live with oxo-flow 0.35.0 and the
same conda environments:

- **UMI + skip_trimming on bwameth/bwa-mem**: the corrected fallback indices
  (7/8 for the pair, 9 for the single-end read) feed the fgumi FASTQs to
  both aligners. On the 100 bp WGBS fixture the final
  `results/{bwameth,bwamem}/deduplicated/S1.markdup.sorted.bam` is a
  `samtools quickcheck`-valid BAM with 92 bp reads (100 - 8 bp UMI); on the
  150 bp EM-seq fixture the same runs give 142 bp. `fgumi fastq` (bwameth)
  and `fgumi zipper` (bwa-mem) succeeded, and the raw bwa-mem alignment
  (`samtools view -b`) is a valid BAM in input order.
- **Control extractor path**: `run_methylation_summary=true
  control_fasta=test/fixtures/refs/controls.fa` completed `EXIT=0` with the
  real `bismark_methylation_extractor`; it wrote
  `S1.controls.CX_report.txt.gz` and the controls General Statistics table.
  The extractor now receives the BAM basename, so it resolves inside the
  scratch cwd.
- **Absolute `out_dir`**: methylsieve (`out_dir=/tmp/phase3-abs-sieve-results`)
  and methurator (`out_dir=/tmp/phase3-abs-meth-results`) both completed
  `EXIT=0`; the staged inputs are passed as absolute paths (no `$PWD//...`),
  and the metrics/plots were published under the absolute output tree.
- **Panel MultiQC order**: the generated config now emits the upstream
  order (bismark, riker, custom_content, qualimap, preseq, bcftools, picard,
  samtools, fastqc raw, trim_galore, fastqc trimmed) with the per-panel
  Picard sections spliced in and the panel columns hidden.

## License

Apache-2.0. Copyright (c) 2026 oxo-flow-community. Upstream attribution in
[NOTICE.md](NOTICE.md). The upstream nf-core/methylseq pipeline is MIT
licensed; its license is included verbatim at `LICENSE.upstream`.
