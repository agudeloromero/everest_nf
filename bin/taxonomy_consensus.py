#!/usr/bin/env python3
"""Combine EVEREST's three taxonomy tracks into one per-contig table.

Tracks
------
nt       MMseqs2 nucleotide : EVEREST_nt_summary.txt, column `lca_taxlineage`
aa       MMseqs2 amino acid : EVEREST_aa_summary.txt, column `lca_taxlineage`
genomad  geNomad            : <sample>_detections.tsv, column `gn_taxonomy`
                              (MERGE_DETECTIONS already carries geNomad's
                              taxonomy per contig, so the raw virus summary
                              is not needed)

Consensus rule: compatibility, not depth-wins
---------------------------------------------
Depth-wins is wrong. Measured on known lambda, geNomad made ten family-level
calls and every one was wrong, while MMseqs2 correctly abstained above family.
Depth-wins would promote the confident error over the honest abstention every
time.

So: if every lineage present is a prefix of the longest one, the tracks agree
and the consensus is that longest lineage. Otherwise they diverge: the
consensus is the deepest rank they all share and tax_conflict is TRUE.

Normalisation applied before any comparison
-------------------------------------------
  * split on ';'
  * drop the first empty field and everything after it -- geNomad emits
    'Viruses;Duplodnaviria;Heunggongvirae;Uroviricota;Caudoviricetes;;'
  * truncate at the first 'unclassified ...' token -- MMseqs2 pads its
    per-rank columns that way; lca_taxlineage has not been observed to, but
    the guard costs nothing
  * strip whitespace from every token

Keys
----
Rows are keyed on (sample, contig). The MMseqs2 summaries carry `sample` and
`lca_query`; the detections table carries `sample` and `contig_id`, both
already canonical. geNomad provirus suffixes (`|provirus_x_y`) and VirSorter2
suffixes (`||...`) are stripped anyway, matching what the merge step does.

The join is a full outer join: a contig seen by any track appears, with blank
cells for tracks that did not call it. The nt and aa tracks are known not to
cover the same contigs, so dropping unmatched rows would silently lose data.
"""

import argparse
import csv
import os
import sys

UNCLASSIFIED = "unclassified "


def normalise(lineage):
    """Return the lineage as a tuple of ranks, truncated at the first empty or
    'unclassified ...' token. An absent or unusable lineage gives ()."""
    if not lineage:
        return ()
    out = []
    for token in str(lineage).split(";"):
        token = token.strip()
        if not token or token.lower().startswith(UNCLASSIFIED):
            break
        out.append(token)
    return tuple(out)


def strip_suffix(contig):
    """Drop detector suffixes from a contig ID."""
    contig = str(contig).strip()
    for sep in ("||", "|provirus_"):
        if sep in contig:
            contig = contig.split(sep, 1)[0]
    return contig


def consensus(lineages):
    """Given the lineages present (tuples, possibly empty), return
    (consensus_tuple, conflict_bool). Empty tuples are ignored."""
    present = [l for l in lineages if l]
    if not present:
        return (), False
    longest = max(present, key=len)
    if all(longest[: len(l)] == l for l in present):
        return longest, False
    # Diverge: deepest rank shared by all.
    lcp = []
    for ranks in zip(*present):
        if len(set(ranks)) == 1:
            lcp.append(ranks[0])
        else:
            break
    return tuple(lcp), True


def read_mmseqs(path, key_col="lca_query", tax_col="lca_taxlineage"):
    """Read an EVEREST_{nt,aa}_summary.txt into {(sample, contig): lineage}."""
    table = {}
    if not path:
        return table
    with open(path, newline="", encoding="utf-8") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for col in ("sample", key_col, tax_col):
            if col not in (reader.fieldnames or []):
                sys.exit("%s: missing column %r" % (path, col))
        for row in reader:
            key = (row["sample"].strip(), strip_suffix(row[key_col]))
            table[key] = normalise(row[tax_col])
    return table


def read_detections(paths):
    """Read MERGE_DETECTIONS tables into {(sample, contig): lineage}.

    Column `gn_taxonomy` is geNomad's call, already joined to the canonical
    contig ID by the merge step. A contig geNomad did not call has an empty
    or NA value, which normalises to ()."""
    table = {}
    for path in paths or []:
        with open(path, newline="", encoding="utf-8") as fh:
            reader = csv.DictReader(fh, delimiter="\t")
            for col in ("sample", "contig_id", "gn_taxonomy"):
                if col not in (reader.fieldnames or []):
                    sys.exit("%s: missing column %r" % (path, col))
            for row in reader:
                value = (row["gn_taxonomy"] or "").strip()
                if value.upper() in ("NA", "NAN", "."):
                    value = ""
                key = (row["sample"].strip(), strip_suffix(row["contig_id"]))
                table[key] = normalise(value)
    return table


def build(nt, aa, gn):
    keys = sorted(set(nt) | set(aa) | set(gn))
    rows = []
    for key in keys:
        l_nt, l_aa, l_gn = nt.get(key, ()), aa.get(key, ()), gn.get(key, ())
        cons, conflict = consensus([l_nt, l_aa, l_gn])
        rows.append({
            "sample": key[0],
            "contig": key[1],
            "tax_nt": ";".join(l_nt),
            "tax_aa": ";".join(l_aa),
            "tax_genomad": ";".join(l_gn),
            "tax_consensus": ";".join(cons),
            "tax_conflict": "TRUE" if conflict else "FALSE",
            "n_tracks": str(sum(1 for l in (l_nt, l_aa, l_gn) if l)),
        })
    return rows


FIELDS = ["sample", "contig", "tax_nt", "tax_aa", "tax_genomad",
          "tax_consensus", "tax_conflict", "n_tracks"]


def selftest():
    """The real test set is four lambda contigs on which all three tracks
    agree, so the divergent branch has no data. These cases cover it."""
    V = "Viruses"
    C = "Viruses;Duplodnaviria;Heunggongvirae;Uroviricota;Caudoviricetes"
    cases = [
        # (nt, aa, genomad, expected consensus, expected conflict, note)
        (V, C, C + ";;", C, False, "observed case: nt shallower, others agree"),
        ("", "", "", "", False, "no track called it"),
        (V, "", "", V, False, "one track only"),
        (C + ";Straboviridae", C + ";Drexlerviridae", "", C, True,
         "two families diverge: fall back to the shared class"),
        (V, C, C + ";Straboviridae;;", C + ";Straboviridae", False,
         "chain of prefixes: deepest wins, no conflict"),
        ("Viruses;unclassified Viruses phylum", C, "", C, False,
         "unclassified token truncates rather than diverging"),
        ("Bacteria;Pseudomonadota", V, "", "", True,
         "different superkingdoms share nothing"),
        (C + ";;", C, C, C, False, "trailing empties ignored"),
    ]
    failures = 0
    for nt, aa, gn, want_cons, want_conf, note in cases:
        got_cons, got_conf = consensus(
            [normalise(nt), normalise(aa), normalise(gn)])
        got = ";".join(got_cons)
        if got != want_cons or got_conf != want_conf:
            failures += 1
            print("FAIL  %s\n      got  %r conflict=%s\n      want %r conflict=%s"
                  % (note, got, got_conf, want_cons, want_conf))
        else:
            print("ok    %s" % note)
    print("%d case(s), %d failure(s)" % (len(cases), failures))
    return 1 if failures else 0


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--nt", help="EVEREST_nt_summary.txt")
    p.add_argument("--aa", help="EVEREST_aa_summary.txt")
    p.add_argument("--detections", nargs="*", default=[],
                   help="one or more <sample>_detections.tsv from MERGE_DETECTIONS")
    p.add_argument("-o", "--output", default="EVEREST_taxonomy_consensus.tsv")
    p.add_argument("--selftest", action="store_true",
                   help="run the consensus-rule test cases and exit")
    args = p.parse_args()

    if args.selftest:
        sys.exit(selftest())
    if not (args.nt or args.aa or args.detections):
        p.error("give at least one of --nt, --aa, --detections")

    rows = build(read_mmseqs(args.nt), read_mmseqs(args.aa),
                 read_detections(args.detections))
    with open(args.output, "w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=FIELDS, delimiter="\t",
                           lineterminator="\n")
        w.writeheader()
        w.writerows(rows)

    conflicts = sum(1 for r in rows if r["tax_conflict"] == "TRUE")
    sys.stderr.write("%s: %d contigs, %d with tax_conflict\n"
                     % (args.output, len(rows), conflicts))


if __name__ == "__main__":
    main()
