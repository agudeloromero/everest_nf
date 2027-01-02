process BBMAP_MAPPING_CONTIGS {
    tag "$meta.id"
    label 'process_medium'

    conda { params.conda_bbmap_env ?: "${projectDir}/envs/BBMAP.yml" }

    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
         'https://depot.galaxyproject.org/singularity/bbmap:38.96--h5c4e2a8_0':
         'quay.io/biocontainers/bbmap:38.96--h5c4e2a8_0' }"



    input:
    tuple val(meta), path(renamed_fasta), path(reads)

    output:
    tuple val(meta), path(renamed_fasta), path("*_contig.sam")               , emit: sam
    tuple val(meta), path("*_contig_rpkm.txt")                               , emit: rpkm
    tuple val(meta), path("*_contig_covstats.txt")                           , emit: covstats
    tuple val("${task.process}"), val('bbmap.sh'), eval('bbversion.sh | grep -v "Duplicate cpuset"'), emit: versions_bbmap, topic: versions

    script:
    def prefix = task.ext.prefix ?: "${meta.id}"
    // bbmap.sh is short-read only and fails on long reads (0% mapped -> error state);
    // use BBMap's long-read mapper mapPacBio.sh for long reads (same rpkm/covstats outputs).
    def aligner = meta.is_long_read ? 'mapPacBio.sh' : 'bbmap.sh'
    // qin=33: BBMap auto-detects the quality offset from the first reads; long reads whose
    // early qualities are all high (e.g. '@' = Q31) get misread as phred+64 and the job aborts
    // on the first low-quality base. All inputs here are phred+33 (Trimmomatic -phred33, ONT/PacBio).
    def args = task.ext.args ?: ( meta.is_long_read
                ? "nodisk ambiguous=random threads=${task.cpus} maxlen=6000 qin=33"
                : "nodisk slow=t ambiguous=random threads=${task.cpus} qin=33" )

    def input = meta.single_end ?
                "in=${reads[0]}"
                : "in1=${reads[0]} in2=${reads[1]}"

    """
    # Remove any outputs left by a previous in-place attempt so the `2>` redirect does
    # not hit the wrapper's noclobber (set -C) on a Nomad in-place restart.
    rm -f ${prefix}_contig.sam ${prefix}_contig_rpkm.txt ${prefix}_contig_covstats.txt ${prefix}.bbmap_mapping_contigs.out

    ${aligner} ${args} \\
        -Xmx${task.memory.toMega()}m \\
        ref=${renamed_fasta} \\
        ${input} \\
        out=${prefix}_contig.sam \\
        rpkm=${prefix}_contig_rpkm.txt \\
        covstats=${prefix}_contig_covstats.txt \\
    2> ${prefix}.bbmap_mapping_contigs.out || { rc=\$?; tail -20 ${prefix}.bbmap_mapping_contigs.out >&2; exit \$rc; }
    """


    stub:
    def prefix = task.ext.prefix ?: "${meta.id}"

    """
    touch ${prefix}_contig.sam
    touch ${prefix}_contig_rpkm.txt
    touch ${prefix}_contig_covstats.txt

    touch ${prefix}.bbmap_mapping_contigs.out
    """

}
