process TAXONOMY_CONSENSUS {
    tag "${task.ext.prefix ?: 'taxonomy_consensus'}"
    label 'process_low'

    conda { params.conda_python3_env }

    // bin/taxonomy_consensus.py uses the standard library only. This container
    // is reused from EVEREST_COMBINE_SUMMARIES so that no further image has to
    // be pulled and the two summary-stage modules stay on one interpreter.
    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
        'docker://quay.io/biocontainers/pandas:1.5.2' :
        'quay.io/biocontainers/pandas:1.5.2' }"

    input:
    path(nt_summary)
    path(aa_summary)
    path(detections)

    output:
    path("EVEREST_taxonomy_consensus.tsv"), emit: consensus
    tuple val("${task.process}"), val('python'), eval('python --version 2>&1 | sed "s/Python //"'), emit: versions_python, topic: versions

    script:
    // `detections` arrives as a possibly empty collection; an empty one means
    // no detector ran, in which case the consensus is the two MMseqs2 tracks.
    def det = detections ? "--detections ${detections}" : ''
    """
    taxonomy_consensus.py \\
        --nt ${nt_summary} \\
        --aa ${aa_summary} \\
        ${det} \\
        -o EVEREST_taxonomy_consensus.tsv
    """

    stub:
    """
    printf 'sample\\tcontig\\ttax_nt\\ttax_aa\\ttax_genomad\\ttax_consensus\\ttax_conflict\\tn_tracks\\n' > EVEREST_taxonomy_consensus.tsv
    """
}
