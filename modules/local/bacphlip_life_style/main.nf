process BACPHLIP_LIFE_STYLE {
    tag "$meta.id"
    label 'process_medium'

    conda { params.conda_bacphlip_env ?: "${projectDir}/envs/bacphlip.yml" }

    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
        'https://depot.galaxyproject.org/singularity/mulled-v2-e16bfb0f667f2f3c236b32087aaf8c76a0cd2864:c64689d7d5c51670ff5841ec4af982edbe7aa406-0':
        'biocontainers/mulled-v2-e16bfb0f667f2f3c236b32087aaf8c76a0cd2864:c64689d7d5c51670ff5841ec4af982edbe7aa406-0' }"


    input:
    tuple val(meta), path(viral_fasta)

    output:
    tuple val(meta), path("*.bacphlip")                   , emit: fasta_bacphlip
    tuple val("${task.process}"), val('bacphlip'), eval('echo 0.9.6'), emit: versions_bacphlip, topic: versions

    script:
    def prefix = task.ext.prefix ?: "${meta.id}"

    def args = task.ext.args ?: "-f "


    """
    n_seqs=\$(grep '^>' ${viral_fasta} | wc -l)
    echo "Input ${viral_fasta} contains \${n_seqs} sequence(s)"

    if [ "\${n_seqs}" -lt 2 ]; then
        echo "NOT multifasta" && bacphlip -i ${viral_fasta} ${args}
    else
        echo "YES multifasta" && bacphlip -i ${viral_fasta} ${args} --multi_fasta
    fi
    """


    stub:
    def prefix = task.ext.prefix ?: "${meta.id}"

    """
    touch ${viral_fasta}.bacphlip

    """

}
