process RENAME_CONTIGS {
    tag "$meta.id"
    label 'process_low'

    conda { params.conda_seqkit_env ?: "${projectDir}/envs/seqkit.yml" }

    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
        'https://depot.galaxyproject.org/singularity/seqkit:2.1.0--h9ee0642_0' :
        'quay.io/biocontainers/seqkit:2.1.0--h9ee0642_0' }"

    input:
    tuple val(meta), path(fasta)

    output:
    tuple val(meta), path("*_renamed.fasta"),  emit: renamed_fasta
    tuple val(meta), path("*_contig_map.tsv"), emit: contig_map
    tuple val("${task.process}"), val('seqkit'), eval('seqkit 2>&1 | sed -n "s/^Version: //p"'), emit: versions_seqkit, topic: versions

    when:
    task.ext.when == null || task.ext.when

    script:
    def prefix  = task.ext.prefix ?: "${meta.id}"
    def cprefix = params.contig_prefix ? "${params.contig_prefix}_" : ''

    """
    export LC_ALL=C

    # 1. original id (first whitespace-delimited token of the header) and sequence length
    awk '
        /^>/ { if (n) print name "\\t" len
               name = substr(\$0, 2); sub(/[ \\t].*/, "", name)
               len = 0; n = 1; next }
             { len += length(\$0) }
        END  { if (n) print name "\\t" len }
    ' ${fasta} > lengths.tsv

    # 2. Deterministic order: length descending, then original id ascending.
    #    The tiebreak is load-bearing -- without it, equal-length contigs inherit the
    #    input FASTA's order, which is not stable across runs (MMseqs2 linclust emits
    #    rep_seq rows in varying order), and the serials would differ between runs.
    #    LC_ALL=C makes the name tiebreak byte-ordered and locale-independent.
    sort -t\$'\\t' -k2,2nr -k1,1 lengths.tsv > lengths_sorted.tsv

    # 3. Guard the padding width. Exceeding it would not error -- it would silently
    #    misorder every lexically sorted join downstream (ctg1000000 before ctg999999).
    n_contigs=\$(wc -l < lengths_sorted.tsv)
    if [ "\$n_contigs" -gt 999999 ]; then
        echo "RENAME_CONTIGS: \$n_contigs contigs exceeds the 6-digit serial padding" >&2
        exit 1
    fi

    # 4. Mapping table. This is the provenance record: MIUViG keeps provenance in
    #    structured fields rather than in the sequence name, and this is that field.
    awk -F'\\t' -v OFS='\\t' -v cp='${cprefix}' -v smp='${prefix}' '
        BEGIN { fmt = "%s%s_ctg%06d\\t%s\\t%s\\t%s\\n"
                print "new_id", "original_id", "length", "sample" }
              { printf fmt, cp, smp, NR, \$1, \$2, smp }
    ' lengths_sorted.tsv > ${prefix}_contig_map.tsv

    # 5. Rewrite headers, then sort by new id. Zero padding makes lexical name order
    #    identical to serial order, so the output FASTA is byte-stable across runs even
    #    when the input arrives in a different order.
    awk -F'\\t' '
        NR == FNR { if (FNR > 1) m[\$2] = \$1; next }
        /^>/      { h = substr(\$0, 2); sub(/[ \\t].*/, "", h)
                    if (!(h in m)) {
                        print "RENAME_CONTIGS: no mapping for sequence " h > "/dev/stderr"
                        exit 1
                    }
                    print ">" m[h]; next }
                  { print }
    ' ${prefix}_contig_map.tsv ${fasta} > renamed_unsorted.fasta

    seqkit sort -n renamed_unsorted.fasta -o ${prefix}_renamed.fasta
    rm renamed_unsorted.fasta

    # 6. Nothing gained, nothing lost
    before=\$(grep -c '^>' ${fasta} || true)
    after=\$(grep -c '^>' ${prefix}_renamed.fasta || true)
    if [ "\$before" != "\$after" ]; then
        echo "RENAME_CONTIGS: contig count changed (\$before -> \$after)" >&2
        exit 1
    fi
    """

    stub:
    def prefix = task.ext.prefix ?: "${meta.id}"

    """
    touch ${prefix}_renamed.fasta
    printf 'new_id\\toriginal_id\\tlength\\tsample\\n' > ${prefix}_contig_map.tsv
    """

}
