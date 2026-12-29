#!/usr/bin/env python3
"""Construct a lambda lysogen by site-specific recombination between attP and attB.

Lambda does not integrate as a linear splice of its virion genome. It circularises
through the cohesive (cos) ends, then Int catalyses recombination at the 15 bp core
shared by attP (phage) and attB (chromosome). The prophage carried in the chromosome
is therefore a *permuted* form of the virion sequence - opened at attP rather than at
cos - flanked by the hybrid sites attL and attR.

Because the core is identical in host and phage, the prophage boundary is intrinsically
ambiguous by 15 bp: no tool can localise it more precisely than that. The emitted truth
tables give both the core positions and the unambiguous phage-only interval.

With --window, a second pair of files is written holding a sub-sequence centred on the
prophage, with coordinates re-based to the window. A whole bacterial chromosome at
useful read depth is too large for continuous integration; a window keeps genuine
chromosomal flanks on both sides at a fraction of the data volume. Flanks should stay
long relative to the read length so that the prophage assembles internal to a contig:
a prophage at a contig edge exercises the truncated-provirus case instead of boundary
recovery.
"""

import argparse
import sys

CORE = "GCTTTTTTATACTAA"  # attP/attB common core (O), identical in both partners


def read_fasta_single(path):
    name, parts = None, []
    with open(path) as fh:
        for line in fh:
            line = line.rstrip()
            if line.startswith(">"):
                if name is not None:
                    sys.exit(f"ERROR {path}: expected a single record, found more than one")
                name = line[1:].split()[0]
            elif line:
                parts.append(line)
    if name is None or not parts:
        sys.exit(f"ERROR {path}: no sequence found")
    return name, "".join(parts).upper()


def find_once(seq, motif, what):
    n = seq.count(motif)
    if n != 1:
        sys.exit(f"ERROR {what}: expected exactly 1 occurrence of the att core, found {n}")
    return seq.index(motif)


def wrap(seq, width=70):
    return "\n".join(seq[i:i + width] for i in range(0, len(seq), width))


def write_fasta(path, header, seq):
    with open(path, "w") as fh:
        fh.write(f">{header}\n{wrap(seq)}\n")


def write_truth(path, attL, phage_only, attR, total, note):
    k = attL[1] - attL[0] + 1
    with open(path, "w") as fh:
        fh.write("feature\tstart\tend\tlength\tnote\n")
        fh.write(f"attL_core\t{attL[0]}\t{attL[1]}\t{k}\tshared host/phage core, boundary ambiguous\n")
        fh.write(f"prophage_phage_only\t{phage_only[0]}\t{phage_only[1]}\t{phage_only[1] - phage_only[0] + 1}\tunambiguously phage-derived\n")
        fh.write(f"attR_core\t{attR[0]}\t{attR[1]}\t{k}\tshared host/phage core, boundary ambiguous\n")
        fh.write(f"prophage_attL_to_attR\t{attL[0]}\t{attR[1]}\t{attR[1] - attL[0] + 1}\tfull prophage incl. both cores\n")
        fh.write(f"sequence_total\t1\t{total}\t{total}\t{note}\n")


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("chromosome", help="host chromosome FASTA (single record)")
    ap.add_argument("phage", help="phage virion FASTA (single record)")
    ap.add_argument("out_prefix", help="prefix for the output files")
    ap.add_argument("--window", type=int, metavar="BP",
                    help="also emit a sub-sequence of this total length centred on the prophage")
    args = ap.parse_args()

    chrom_name, chrom = read_fasta_single(args.chromosome)
    phage_name, phage = read_fasta_single(args.phage)
    k = len(CORE)

    # attP in the virion sequence. Circularisation across cos is implicit: opening the
    # circle at the core is equivalent to rotating the linear sequence about it.
    p = find_once(phage, CORE, f"phage attP ({phage_name})")
    prophage_body = phage[p + k:] + phage[:p]
    assert len(prophage_body) == len(phage) - k

    # attB in the chromosome.
    b = find_once(chrom, CORE, f"chromosome attB ({chrom_name})")
    lysogen = chrom[:b] + CORE + prophage_body + CORE + chrom[b + k:]

    expected = len(chrom) + len(phage)
    if len(lysogen) != expected:
        sys.exit(f"ERROR length check failed: got {len(lysogen)}, expected {expected}")

    # 1-based inclusive coordinates in the full lysogen
    attL = (b + 1, b + k)
    phage_only = (b + k + 1, b + k + len(prophage_body))
    attR = (phage_only[1] + 1, phage_only[1] + k)

    name = f"{chrom_name}_lambda_lysogen"
    write_fasta(f"{args.out_prefix}.fasta",
                f"{name} {chrom_name} with {phage_name} integrated at attB", lysogen)
    write_truth(f"{args.out_prefix}.truth.tsv", attL, phage_only, attR, len(lysogen),
                f"{chrom_name} + {len(phage)} bp phage")

    print(f"chromosome {chrom_name}: {len(chrom)} bp, attB core at {b + 1}")
    print(f"phage      {phage_name}: {len(phage)} bp, attP core at {p + 1}")
    print(f"lysogen    {name}: {len(lysogen)} bp  (= {len(chrom)} + {len(phage)})")
    print(f"prophage   attL {attL[0]}-{attL[1]} | phage-only {phage_only[0]}-{phage_only[1]} | attR {attR[0]}-{attR[1]}")
    print(f"wrote {args.out_prefix}.fasta and {args.out_prefix}.truth.tsv")

    if args.window is None:
        return

    prophage_len = attR[1] - attL[0] + 1
    if args.window <= prophage_len:
        sys.exit(f"ERROR --window {args.window} is not larger than the {prophage_len} bp prophage")

    flank = (args.window - prophage_len) // 2
    w_start = max(0, attL[0] - 1 - flank)              # 0-based, inclusive
    w_end = min(len(lysogen), attR[1] + flank)          # 0-based, exclusive
    window = lysogen[w_start:w_end]

    off = w_start
    w_attL = (attL[0] - off, attL[1] - off)
    w_phage_only = (phage_only[0] - off, phage_only[1] - off)
    w_attR = (attR[0] - off, attR[1] - off)

    left_flank = w_attL[0] - 1
    right_flank = len(window) - w_attR[1]
    if left_flank <= 0 or right_flank <= 0:
        sys.exit("ERROR window does not leave chromosomal flanks on both sides")

    w_name = f"{name}_window"
    write_fasta(f"{args.out_prefix}_window.fasta",
                f"{w_name} lysogen {w_start + 1}-{w_end} of {len(lysogen)}", window)
    write_truth(f"{args.out_prefix}_window.truth.tsv", w_attL, w_phage_only, w_attR,
                len(window), f"window of {name} at lysogen {w_start + 1}-{w_end}")

    print(f"window     {w_name}: {len(window)} bp  (lysogen {w_start + 1}-{w_end})")
    print(f"           flanks {left_flank} bp left / {right_flank} bp right")
    print(f"           attL {w_attL[0]}-{w_attL[1]} | phage-only {w_phage_only[0]}-{w_phage_only[1]} | attR {w_attR[0]}-{w_attR[1]}")
    print(f"wrote {args.out_prefix}_window.fasta and {args.out_prefix}_window.truth.tsv")


if __name__ == "__main__":
    main()
