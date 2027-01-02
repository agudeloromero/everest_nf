process CHECKV_VIRAL_SEQ {
    tag "$meta.id"
    label 'process_medium'

    conda { params.conda_checkv_env ?: "${projectDir}/envs/checkv.yml" }

    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
        'https://depot.galaxyproject.org/singularity/checkv:1.0.1--pyhdfd78af_0' :
        'quay.io/biocontainers/checkv:1.0.1--pyhdfd78af_0' }"

    input:
    tuple val(meta), path(fasta)
    path(checkv_db)
    val(checkv_db_mounted)   // set (and checkv_db empty) when --db_mounted_dir is used

    output:
    tuple val(meta), path("**/viruses.fna")                           , emit: fasta
    tuple val(meta), path("viruses_renamed.fasta")                    , emit: renamed_fasta
    tuple val(meta), path("viral_contigs.fasta")                      , emit: viral_contigs
    tuple val(meta), path("**/proviruses.fna")                        , emit: proviruses
    tuple val(meta), path("**/quality_summary.tsv")                   , emit: quality_summary
    tuple val(meta), path("**/completeness.tsv")                      , emit: completeness
    tuple val(meta), path("**/contamination.tsv")                     , emit: contamination
    tuple val(meta), path("**/complete_genomes.tsv")                  , emit: complete_genomes
    path("**/viruses*.fna")                                           , emit: fnas
    tuple val("${task.process}"), val('checkv'), eval('checkv -h 2>&1 | head -1 | sed "s/^CheckV v//; s/:.*//"'), emit: versions_checkv, topic: versions

    when:
    task.ext.when == null || task.ext.when

    script:
    def args   = task.ext.args   ?: ""
    def prefix = task.ext.prefix ?: "${meta.id}"
    def db     = checkv_db_mounted ?: checkv_db

    """
    checkv end_to_end \\
        -t ${task.cpus} \\
        $args \\
        -d ${db} \\
        ${fasta} \\
        ${prefix} \\
        2> ${prefix}_checkv_viral_seq.log || { rc=\$?; tail -20 ${prefix}_checkv_viral_seq.log >&2; exit \$rc; }

    sed 's/||.*//' ${prefix}/viruses.fna >  viruses_renamed.fasta

    cp viruses_renamed.fasta ${prefix}/viruses_renamed.fna

    # Free viruses plus the trimmed provirus regions. CheckV is the single
    # trimming authority, so this is the viral sequence set for everything
    # downstream; proviruses were previously written and discarded.
    cat ${prefix}/viruses.fna ${prefix}/proviruses.fna > viral_contigs.fasta
    """

    stub:
    def args   = task.ext.args   ?: ''
    def prefix = task.ext.prefix ?: "${meta.id}"

    """
    mkdir $prefix


    touch ${prefix}/viruses.fna
    touch ${prefix}/proviruses.fna
    touch ${prefix}/quality_summary.tsv
    touch ${prefix}/completeness.tsv
    touch ${prefix}/contamination.tsv
    touch ${prefix}/complete_genomes.tsv
    touch viruses_renamed.fasta
    touch viral_contigs.fasta
    touch ${prefix}_checkv_viral_seq.log
    """



}
