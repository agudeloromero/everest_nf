#!/usr/bin/env bash
#
# Rebuild the EVEREST lambda lysogen test control from public references.
#
# Everything is derived from NCBI accessions and fixed seeds, so the output is
# reproducible byte for byte by anyone with the declared environment. See
# envs/testdata.yml; create it with:
#
#     conda env create -f envs/testdata.yml
#
# Usage: build_test_data.sh <output_dir> [env_bin_dir]
#
# Produces, in <output_dir>:
#   MG1655.fasta                      chromosome reference as fetched
#   lambda.fasta                      phage reference as fetched
#   MG1655_lambda.fasta               full lysogen (chromosome + integrated prophage)
#   MG1655_lambda.truth.tsv           prophage coordinates in the full lysogen
#   MG1655_lambda_window.fasta        window centred on the prophage, for CI
#   MG1655_lambda_window.truth.tsv    prophage coordinates in the window
#   LYSOGEN_lr.fastq.gz               simulated ONT reads from the window
#   MANIFEST.tsv                      size, md5 and provenance for every file
#
set -euo pipefail

SEED=1234
COVERAGE=40x
WINDOW=200000
CHROM_ACC=NC_000913.3      # E. coli K-12 MG1655
CHROM_LEN=4641652
PHAGE_ACC=NC_001416.1      # Enterobacteria phage lambda
PHAGE_LEN=48502
EUTILS=https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi

OUTDIR="${1:-}"
if [[ -z "$OUTDIR" ]]; then
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
fi

# Resolve the environment's bin directory and call tools by absolute path. `conda run`
# has been observed on this system to resolve a binary from outside the named
# environment, silently using a different version; absolute paths cannot do that.
ENV_BIN="${2:-$(conda info --base)/envs/testdata/bin}"
BADREAD="$ENV_BIN/badread"
SEQKIT="$ENV_BIN/seqkit"
for tool in "$BADREAD" "$SEQKIT"; do
    [[ -x "$tool" ]] || { echo "ERROR: $tool not found or not executable." >&2
                          echo "       Create the environment: conda env create -f envs/testdata.yml" >&2
                          exit 1; }
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LYSOGEN_PY="$SCRIPT_DIR/build_lysogen.py"
[[ -f "$LYSOGEN_PY" ]] || { echo "ERROR: $LYSOGEN_PY not found" >&2; exit 1; }

mkdir -p "$OUTDIR"
cd "$OUTDIR"

echo "== versions =="
"$BADREAD" --version
"$SEQKIT" version
python3 --version

fetch () {   # accession, expected length, destination
    local acc="$1" want="$2" dest="$3"
    echo "== fetching $acc =="
    curl -sSf "${EUTILS}?db=nuccore&id=${acc}&rettype=fasta&retmode=text" -o "$dest"
    local got
    got=$(python3 -c "
import sys
print(sum(len(l.strip()) for l in open('$dest') if not l.startswith('>')))")
    if [[ "$got" != "$want" ]]; then
        echo "ERROR: $acc came back as $got bp, expected $want" >&2
        exit 1
    fi
    echo "   $acc: $got bp as expected"
}

fetch "$CHROM_ACC" "$CHROM_LEN" MG1655.fasta
fetch "$PHAGE_ACC" "$PHAGE_LEN" lambda.fasta

echo "== constructing lysogen =="
python3 -I "$LYSOGEN_PY" MG1655.fasta lambda.fasta MG1655_lambda --window "$WINDOW"

echo "== simulating ONT reads (badread, seed $SEED, $COVERAGE) =="
# Piped through seqkit because badread emits a trailing blank line that seqkit
# tolerates but porechop_abi rejects; rewriting guarantees valid FASTQ by construction.
"$BADREAD" simulate \
    --reference MG1655_lambda_window.fasta \
    --quantity "$COVERAGE" \
    --error_model nanopore2023 \
    --qscore_model nanopore2023 \
    --seed "$SEED" \
    2> badread.log \
  | "$SEQKIT" seq -o LYSOGEN_lr.fastq.gz

"$SEQKIT" stats LYSOGEN_lr.fastq.gz

echo "== manifest =="
{
    printf 'file\tbytes\tmd5\tprovenance\n'
    emit () { printf '%s\t%s\t%s\t%s\n' "$1" "$(stat -c%s "$1")" "$(md5sum "$1" | cut -d' ' -f1)" "$2"; }
    emit MG1655.fasta                   "NCBI nuccore $CHROM_ACC"
    emit lambda.fasta                   "NCBI nuccore $PHAGE_ACC"
    emit MG1655_lambda.fasta            "build_lysogen.py attP/attB recombination"
    emit MG1655_lambda.truth.tsv        "build_lysogen.py"
    emit MG1655_lambda_window.fasta     "build_lysogen.py --window $WINDOW"
    emit MG1655_lambda_window.truth.tsv "build_lysogen.py --window $WINDOW"
    emit LYSOGEN_lr.fastq.gz            "badread --quantity $COVERAGE --error_model nanopore2023 --qscore_model nanopore2023 --seed $SEED | seqkit seq"
} > MANIFEST.tsv
cat MANIFEST.tsv

echo
echo "Done. Files are in $(pwd)"
