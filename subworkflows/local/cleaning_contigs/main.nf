include { ABRICATE_RUN           } from "../../../modules/nf-core/abricate/run/main.nf"
include { ABRICATE_SUMMARY       } from '../../../modules/nf-core/abricate/summary/main'
include { dbStaged; dbMounted   } from "../db_inputs"
include { SEQKIT_FILTER          } from "../../../modules/local/seqkit_filter/main"
include { RENAME_CONTIGS         } from "../../../modules/local/rename_contigs/main"
include { MERGE_DETECTIONS       } from "../../../modules/local/merge_detections/main"
include { PHAROKKA               } from "../../../modules/local/pharokka/main"
include { VIRSORTER_DETECT       } from "../../../modules/local/virsorter_detect/main"
include { GENOMAD_ENDTOEND      } from "../../../modules/nf-core/genomad/endtoend/main"
include { CHECKV_VIRAL_SEQ       } from "../../../modules/local/checkv_viral_seq/main"
include { BACPHLIP_LIFE_STYLE    } from "../../../modules/local/bacphlip_life_style/main"
include { BBMAP_MAPPING_CONTIGS  } from "../../../modules/local/bbmap_mapping_contigs/main"

workflow CLEANING_CONTIGS_WF {

    take:
        repseq_fasta
        reads_ch

    main:

        // versions now flow via channel.topic('versions')
        ch_multiqc_files = Channel.empty()

//LONG-READ we shouldn't need to change this workflow since the output of SPADES
//should have the same structure regardless of SR/LR

        SEQKIT_FILTER( repseq_fasta )

        // A sample whose contigs are all shorter than the SEQKIT_FILTER cut-off leaves an
        // empty FASTA; CheckV aborts on empty input ("input FASTA file is empty") and that
        // single task failure used to terminate the whole cohort. Drop such samples here.
        filtered_contigs_ch = SEQKIT_FILTER.out.filtered_fasta
            .filter { meta, fasta ->
                if (fasta.size() > 0) return true
                log.warn "[everest] ${meta.id}: no contigs left after length filtering (SEQKIT_FILTER); skipping CheckV and downstream contig steps"
                return false
            }

        // Canonical IDs before detection, so VirSorter2 and geNomad both emit their
        // suffixes on the same names and the union becomes a one-column join.
        RENAME_CONTIGS( filtered_contigs_ch )
        renamed_contigs_ch = RENAME_CONTIGS.out.renamed_fasta

        // VirSorter2 detection. When enabled, CheckV runs on the viral contigs VirSorter2
        // keeps instead of on every length-filtered contig (as EVEREST_meta does).
        if (params.run_virsorter) {
            VIRSORTER_DETECT( renamed_contigs_ch, params.virsorter_db )
        }

        // geNomad runs alongside VirSorter2 on the same renamed contigs. Both emit
        // their suffixes on those canonical IDs (VirSorter2 ||full, geNomad
        // |provirus_x_y), so the union is a one-column join once the merge step
        // exists. Output is still published for comparison, not yet merged into
        // the CheckV input.
        if (params.run_genomad) {
            GENOMAD_ENDTOEND(
                renamed_contigs_ch,
                [ [ id: 'genomad_db' ], file(params.genomad_db, checkIfExists: true) ]
            )
        }

        // Union of the detectors, published for inspection. CheckV still reads
        // VirSorter2's output; it is rewired only once this table is verified.
        ch_merge = renamed_contigs_ch.join( RENAME_CONTIGS.out.contig_map )

        if (params.run_virsorter) {
            ch_merge = ch_merge.join( VIRSORTER_DETECT.out.score )
        }
        else {
            ch_merge = ch_merge.map { it + [ [] ] }
        }

        if (params.run_genomad) {
            ch_merge = ch_merge
                .join( GENOMAD_ENDTOEND.out.virus_summary )
                .join( GENOMAD_ENDTOEND.out.provirus )
                .join( GENOMAD_ENDTOEND.out.plasmid_summary )
        }
        else {
            ch_merge = ch_merge.map { it + [ [], [], [] ] }
        }

        MERGE_DETECTIONS( ch_merge )

        // CheckV reads the union of both detectors and performs the single
        // authoritative trim, proviruses included.
        ch_checkv_input = MERGE_DETECTIONS.out.union_fasta
            .filter { meta, fasta ->
                if (fasta.size() > 0) return true
                log.warn "[everest] ${meta.id}: no contigs called viral by any detector; skipping CheckV and downstream contig steps"
                return false
            }

        //NOTE: The output of nanopore analysis should be the the input for CHECKV
        CHECKV_VIRAL_SEQ( ch_checkv_input, dbStaged(params.checkv_db), dbMounted(params.checkv_db) )

        // CheckV can also run cleanly yet keep no sequences; BBMap (empty reference),
        // Bacphlip and the taxonomy steps would then fail on an empty FASTA.
        checkv_contigs_ch = CHECKV_VIRAL_SEQ.out.viral_contigs
            .filter { meta, fasta ->
                if (fasta.size() > 0) return true
                log.warn "[everest] ${meta.id}: CheckV kept no sequences; skipping downstream contig steps"
                return false
            }

        checkv_contigs_ch.dump(tag: "CHECKV_VIRAL_SEQ.out")

        bbmap_mapping_input_ch = checkv_contigs_ch.join(reads_ch)
        BBMAP_MAPPING_CONTIGS( bbmap_mapping_input_ch )


//--------------------------------
//--------------------------------
        //NOTE: This is only used for gathering the stats regarding the contigs.
            //We need to rethink whether this still makese sense, after the inclusion of
            // LR and DNA/RNA reads.
    // The BBMap stats files are consumed by the new summary post-processing steps.

//--------------------------------
//--------------------------------


        ABRICATE_RUN( checkv_contigs_ch, [] )

        ABRICATE_SUMMARY (
            ABRICATE_RUN.out.report.collect { entry -> entry[1] }.map{ reports -> [[ id: 'summary'], reports]}
        )
        // AMR/virulence summary — MultiQC has a first-party abricate module.
        ch_multiqc_files = ch_multiqc_files.mix(ABRICATE_SUMMARY.out.report.map { it[1] })

        BACPHLIP_LIFE_STYLE( checkv_contigs_ch )


    emit:
        fasta = checkv_contigs_ch
        contig_map = RENAME_CONTIGS.out.contig_map
        detections = MERGE_DETECTIONS.out.table
        checkv_quality = CHECKV_VIRAL_SEQ.out.quality_summary
        bbmap_rpkm = BBMAP_MAPPING_CONTIGS.out.rpkm
        bbmap_covstats = BBMAP_MAPPING_CONTIGS.out.covstats
        multiqc_files = ch_multiqc_files

}
