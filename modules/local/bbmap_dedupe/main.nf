process BBMAP_DEDUPE {
    tag "$meta.id"
    label 'process_high_memory'
    label 'error_retry'

    conda { params.conda_bbmap_env ?: "${projectDir}/envs/BBMAP.yml" }

    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
            'https://depot.galaxyproject.org/singularity/bbmap:38.96--h5c4e2a8_0':
            'quay.io/biocontainers/bbmap:38.96--h5c4e2a8_0' }"


    input:
    tuple val(meta), path(reads)

    output:
    tuple val(meta), path("*_dedup.fastq.gz")                   , emit: deduped_fastqgz
    tuple val(meta), path("*_cat_dedup.fastq.gz")               , emit: cat_deduped_fastqgz, optional: true
    tuple val(meta), path("*bbmap_dedupe.out")                  , emit: log
    tuple val("${task.process}"), val('dedupe.sh'), eval('bbversion.sh | grep -v "Duplicate cpuset"'), emit: versions_dedupe, topic: versions

    script:
    def prefix = task.ext.prefix ?: "${meta.id}"
    def args = task.ext.args ?: "  ac=f s=5 e=5 minidentity=95 "

    def input = meta.single_end ?
                "in=${reads[0]}"
                : "in1=${reads[0]} in2=${reads[1]}"

    def output = meta.single_end ?
                "${prefix}_unmapped_dedup.fastq.gz"
                : "${prefix}_unmapped_cat_dedup.fastq.gz"

    def sort_pairs = meta.single_end ? "" : "interleaved=t"

    """
    dedupe.sh \\
        -Xmx${task.memory.toMega()}m \\
        ${args} \\
        ${input} \\
        out=dedup_unsorted.fastq.gz  \\
    2> ${prefix}.bbmap_dedupe.out || { rc=\$?; tail -20 ${prefix}.bbmap_dedupe.out >&2; exit \$rc; }

    sortbyname.sh \\
        -Xmx${task.memory.toMega()}m \\
        name=f sequence=t ${sort_pairs} \\
        in=dedup_unsorted.fastq.gz \\
        out=${output} \\
    2>> ${prefix}.bbmap_dedupe.out || { rc=\$?; tail -20 ${prefix}.bbmap_dedupe.out >&2; exit \$rc; }

    rm dedup_unsorted.fastq.gz
    """


    stub:
    def prefix = task.ext.prefix ?: "${meta.id}"

    def output = meta.single_end ?
                "${prefix}_unmapped_dedup.fastq.gz"
                : "${prefix}_unmapped_cat_dedup.fastq.gz"

    """
    touch ${output}
    touch ${prefix}.bbmap_dedupe.out

    """

}
