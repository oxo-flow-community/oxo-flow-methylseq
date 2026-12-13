#!/usr/bin/env python3
"""Check the expanded shells of the Phase 3 rules.

The acceptance suite runs `oxo-flow debug <variant>` for variant workflows
that switch each branch on, then calls this script with the debug files. A
rule counts as covered only when its shell has content; empty shells are
reported as missing (the old `bash -n` loop only saw the rules active under
the default config and silently skipped every Phase 3 rule).

Usage: check_expanded_shells.py <debug-file>...
"""
import subprocess
import sys
import tempfile
from pathlib import Path

PHASE3_RULES = {
    # changed alignment/fallback rules
    "bismark_align", "bismark_align_se", "bismark_align_5base",
    "bwameth_align", "bwa_mem",
    # staging and phase 3 branches
    "bismark_stage_skipdedup", "bismark_stage_skipdedup_se",
    "bwa_stage_skipdedup",
    "riker_multi", "riker_multi_se",
    "methurator_gtestimator", "methurator_plot",
    "control_contigs_check", "control_fasta_check",
    "control_bismark_genomepreparation", "control_bismark_calls",
    "methylation_summary",
    "methylsieve_collate", "methylsieve", "methylsieve_regions",
    "umi_check",
    "fgumi_extract", "fgumi_fastq", "fgumi_fastq_se", "samtools_dict",
    "fgumi_zipper", "fgumi_sort_template", "fgumi_dedup",
    "fgumi_sort_coordinate", "fgumi_runall", "fgumi_dedup_bwamem3",
    "fgumi_sort_bwamem3", "fgumi_sort_bwamem3_nodedup",
    "widen_targets_cpg_panels", "filter_bedgraph_panels",
    "filter_cov_panels", "picard_collecthsmetrics_panels",
    "target_panels_multiqc_config",
    "targeted_panels_methylation_summary",
    "targeted_methylation_summary_rastair2",
    "bismark_unmapped", "bismark_unmapped_se",
}


def normalize(name):
    """Map a debug instance name back to its workflow rule name.

    `oxo-flow debug` prints expanded instances as `<rule>_cohort_<sample>`;
    panel rules append the panel label as well. The variant workflows below
    activate each branch, so at least one instance of every Phase 3 rule
    must resolve here.
    """
    if name in PHASE3_RULES:
        return name
    matches = [rule for rule in PHASE3_RULES
               if name.startswith(rule + "_")]
    return max(matches, key=len) if matches else name


def parse_debug(path):
    """Return ({rule: shell}, {rule: empty}) for one debug file."""
    shells = {}
    current = None
    collecting = False
    lines = []
    for line in Path(path).read_text(errors="replace").splitlines():
        if line.startswith("── Rule: "):
            if current and collecting:
                shells[current] = "\n".join(lines).strip()
            current = line[len("── Rule: "):].rstrip(" ──")
            collecting = False
            lines = []
            continue
        if current is None:
            continue
        if "Shell (expanded):" in line:
            collecting = True
            rest = line.split("Shell (expanded):", 1)[1].strip()
            if rest:
                lines.append(rest)
            continue
        if collecting:
            if line.startswith("  Dependencies:") or line.startswith("  Outputs:"):
                shells[current] = "\n".join(lines).strip()
                collecting = False
                continue
            lines.append(line)
    if current and collecting:
        shells[current] = "\n".join(lines).strip()
    return shells


def main(argv):
    covered = {}
    empty = set()
    for path in argv:
        for name, shell in parse_debug(path).items():
            base = normalize(name)
            if base not in PHASE3_RULES:
                continue
            if shell:
                covered.setdefault(base, shell)
            else:
                empty.add(base)

    missing = sorted(PHASE3_RULES - set(covered))
    empty_only = sorted(set(empty) & set(missing))
    failed = []
    with tempfile.TemporaryDirectory() as tmp:
        for name in sorted(PHASE3_RULES & set(covered)):
            shell_file = Path(tmp) / f"{name}.sh"
            shell_file.write_text(covered[name])
            result = subprocess.run(["bash", "-n", str(shell_file)],
                                    capture_output=True, text=True)
            if result.returncode != 0:
                failed.append((name, result.stderr.strip()))
    if missing:
        print("rules with no non-empty expanded shell:", ", ".join(missing),
              file=sys.stderr)
        if empty_only:
            print("rules expanded to an empty shell:",
                  ", ".join(empty_only), file=sys.stderr)
    for name, error in failed:
        print(f"rule {name} expands to invalid bash:\n{error}", file=sys.stderr)
    if missing or failed:
        return 1
    print(f"expanded shells checked: {len(PHASE3_RULES)} Phase 3 rules")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
