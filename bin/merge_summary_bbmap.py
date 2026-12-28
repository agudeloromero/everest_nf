#!/usr/bin/env python3

import pandas as pd
import glob
import os
import argparse

# Set up command-line argument parsing
parser = argparse.ArgumentParser(description="Merge bbmap_stats with nt and aa summary files by shared base name.")
parser.add_argument("path1", help="Path to folder containing *_bbmap_stats.txt files")
parser.add_argument("path2", help="Path to folder containing *_summary_nt.txt and *_summary_aa.txt files")
parser.add_argument("path3", nargs="?", default=None,
                    help="Optional path to folder containing *_detections.tsv files")
args = parser.parse_args()

path1 = args.path1
path2 = args.path2
path3 = args.path3

# Minimal column set so an all-empty (no-taxonomy) sample still yields a file
# downstream (update_taxonomic_rank_manual.py) can parse.
MINIMAL_SUMMARY_COLS = [
    'lca_query', 'lca_taxname', 'lca_taxonomic_rank',
    'lca_kingdom', 'lca_phylum', 'lca_class', 'lca_order',
    'lca_family', 'lca_genus', 'lca_species',
]

# Get all relevant files
bbmap_files = glob.glob(os.path.join(path1, "*_bbmap_stats.txt"))
nt_files = glob.glob(os.path.join(path2, "*_summary_nt.txt"))
aa_files = glob.glob(os.path.join(path2, "*_summary_aa.txt"))

# Map base names to file paths
bbmap_dict = {os.path.basename(f).replace("_bbmap_stats.txt", ""): f for f in bbmap_files}
nt_dict = {os.path.basename(f).replace("_summary_nt.txt", ""): f for f in nt_files}
aa_dict = {os.path.basename(f).replace("_summary_aa.txt", ""): f for f in aa_files}

# Detector provenance is optional: when path3 is absent the output is unchanged.
if path3:
    det_files = glob.glob(os.path.join(path3, "*_detections.tsv"))
    det_dict = {os.path.basename(f).replace("_detections.tsv", ""): f for f in det_files}
else:
    det_dict = None


BBMAP_COLS = ['Name', 'Length', 'Bases', 'Coverage', 'Reads', 'RPKM', 'GC']

# Carried from MERGE_DETECTIONS. Blank for a contig no detector reported, and blank
# throughout for a sample with no detections file, so the schema does not vary with
# which detectors were configured.
DET_COLS = ['detected_by', 'tier']


def read_bbmap(base, bbmap_dict):
    """Coverage stats for a sample. Samples supplied as contigs have no reads to map, so
    they have no stats file: return an empty frame so they are kept (coverage left blank)."""
    if base in bbmap_dict:
        return pd.read_csv(bbmap_dict[base], sep='\t')
    return pd.DataFrame(columns=BBMAP_COLS)


def read_detections(base, det_dict):
    """Detector provenance for a sample, keyed on the canonical contig ID. Returns an
    empty frame when the sample has no detections file or the file is unreadable, so a
    missing detector never removes columns from the summary."""
    if base in det_dict:
        try:
            return pd.read_csv(det_dict[base], sep='\t', usecols=['contig_id'] + DET_COLS)
        except (pd.errors.EmptyDataError, ValueError) as e:
            print(f"Warning: could not read detections for {base}: {e}")
    return pd.DataFrame(columns=['contig_id'] + DET_COLS)


def add_detections(merged, base, det_dict):
    """Left-join detector provenance and move those columns next to lca_query, where a
    reader looks first. Every summary row is kept whether or not a detector matched."""
    df_det = read_detections(base, det_dict)
    merged = pd.merge(merged, df_det, left_on='lca_query', right_on='contig_id', how='left')
    merged = merged.drop(columns=['contig_id'])
    cols = list(merged.columns)
    if 'lca_query' in cols:
        for col in reversed(DET_COLS):
            cols.insert(cols.index('lca_query') + 1, cols.pop(cols.index(col)))
        merged = merged[cols]
    return merged


def header_cols(path):
    """Return a TSV's column names, or None if the file is empty/unreadable."""
    try:
        return list(pd.read_csv(path, sep='\t', nrows=0).columns)
    except Exception:
        return None


def read_summary(path, fallback_cols):
    """Read a summary TSV. If it is empty (e.g. a sample with no taxonomy hits),
    return a 0-row frame with the sibling mode's columns (NT and AA share the same
    schema) so the merge still produces a valid, parseable output file instead of
    crashing the whole pipeline on a missing output."""
    try:
        return pd.read_csv(path, sep='\t')
    except pd.errors.EmptyDataError:
        cols = list(fallback_cols) if fallback_cols else list(MINIMAL_SUMMARY_COLS)
        if 'lca_query' not in cols:
            cols = ['lca_query'] + cols
        return pd.DataFrame(columns=cols)


# Sibling header columns, used as a fallback schema when one mode is empty
nt_cols = {b: header_cols(p) for b, p in nt_dict.items()}
aa_cols = {b: header_cols(p) for b, p in aa_dict.items()}

# Merge nt files
for base in set(nt_dict.keys()):
    try:
        df_bbmap = read_bbmap(base, bbmap_dict)
        df_nt = read_summary(nt_dict[base], aa_cols.get(base))
        merged_nt = pd.merge(df_nt, df_bbmap, left_on='lca_query', right_on='Name', how='left')
        if det_dict is not None:
            merged_nt = add_detections(merged_nt, base, det_dict)
        output_nt = os.path.join(path2, f"{base}_nt_summary_mmseqs2_stats.txt")
        merged_nt.to_csv(output_nt, sep='\t', index=False)
        print(f"Merged and saved NT: {output_nt} ({len(merged_nt)} rows)")
    except Exception as e:
        print(f"Error merging NT for {base}: {e}")

# Merge aa files (symmetric; borrows the NT schema when the AA summary is empty)
for base in set(aa_dict.keys()):
    try:
        df_bbmap = read_bbmap(base, bbmap_dict)
        df_aa = read_summary(aa_dict[base], nt_cols.get(base))
        merged_aa = pd.merge(df_aa, df_bbmap, left_on='lca_query', right_on='Name', how='left')
        if det_dict is not None:
            merged_aa = add_detections(merged_aa, base, det_dict)
        output_aa = os.path.join(path2, f"{base}_aa_summary_mmseqs2_stats.txt")
        merged_aa.to_csv(output_aa, sep='\t', index=False)
        print(f"Merged and saved AA: {output_aa} ({len(merged_aa)} rows)")
    except Exception as e:
        print(f"Error merging AA for {base}: {e}")
