#!/usr/bin/env python3
"""Generate the synthetic TAPS fixture (not the upstream mouse test_taps data).

TAPS conversion model: on the forward strand every non-CpG C becomes T while
CpG C stays C. Both mates come from the same converted fragment: R1 is its
forward prefix, R2 the reverse complement of that prefix (so R2 carries the
complementary G->A conversion). A deterministic RNG and gzip mtime=0 keep the
committed FASTQs reproducible.

Run from anywhere: python3 test/fixtures/generate_taps.py
"""
import gzip
import io
import pathlib
import random

ROOT = pathlib.Path(__file__).resolve().parents[2]
GENOME = ROOT / "test/fixtures/refs/genome.fa"
OUT_DIR = ROOT / "test/fixtures/raw_taps"
READS = 300
READ_LEN = 110
FRAGMENT_MIN = 180
FRAGMENT_MAX = 220
SEED = 20261213
COMPLEMENT = str.maketrans("ACGTN", "TGCAN")


def reverse_complement(seq):
    return seq.translate(COMPLEMENT)[::-1]


def convert(seq):
    out = []
    for i, base in enumerate(seq):
        is_cpg_c = base == "C" and i + 1 < len(seq) and seq[i + 1] == "G"
        out.append("C" if is_cpg_c else ("T" if base == "C" else base))
    return "".join(out)


def main():
    genome = "".join(
        line.strip()
        for line in GENOME.read_text().splitlines()
        if not line.startswith(">")
    )
    rng = random.Random(SEED)
    reads = {1: [], 2: []}
    for index in range(READS):
        length = FRAGMENT_MIN + rng.randrange(FRAGMENT_MAX - FRAGMENT_MIN + 1)
        start = rng.randrange(0, len(genome) - length)
        fragment = convert(genome[start:start + length])
        reads[1].append(fragment[:READ_LEN])
        reads[2].append(reverse_complement(fragment)[:READ_LEN])
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for mate, mate_reads in reads.items():
        path = OUT_DIR / f"S1_R{mate}.fastq.gz"
        with path.open("wb") as raw:
            with gzip.GzipFile(fileobj=raw, mode="wb", mtime=0) as gz:
                with io.TextIOWrapper(gz, encoding="ascii", newline="\n") as out:
                    for index, read in enumerate(mate_reads):
                        out.write(f"@TAPS1_{index}/{mate}\n{read}\n+\n")
                        out.write("I" * len(read) + "\n")
        print(path)


if __name__ == "__main__":
    main()
