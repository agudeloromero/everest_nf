include { NANOQ             } from "../../../modules/nf-core/nanoq/main"
include { FLYE              } from "../../../modules/nf-core/flye/main"
include { MMSEQ2_ELINCLUST  } from "../../../modules/local/mmseq2_elinclust"

workflow DENOVO_LONGREAD_WF {
    take:
        ch_longreads

    main:

        // Quality/length filtering of host-removed long reads. Kept as FASTQ rather than
        // FASTA: Flye reads either, but base qualities are needed if medaka polishing is
        // ever added after Flye.
        NANOQ( ch_longreads, 'fastq' )

        NANOQ.out.reads.dump(tag: 'NANOQ.out.reads')

        // metaFlye. The mode is a separate input channel because the nf-core module
        // validates it against a whitelist; --meta lives in ext.args.
        FLYE( NANOQ.out.reads, params.flye_mode )

        FLYE.out.fasta.dump(tag: 'FLYE.out.fasta')

        // Dereplicate, mirroring the short-read path. metaFlye emits strain variants in
        // metagenome mode, and keeping this symmetric means both modalities reach
        // CLEANING_CONTIGS in the same state. MMseqs2 reads Flye's gzipped output directly.
        MMSEQ2_ELINCLUST( FLYE.out.fasta )

    emit:
        repseq_fasta  = MMSEQ2_ELINCLUST.out.rep_seq
        assembly_info = FLYE.out.txt

}
