process MERGE_DETECTIONS {
    tag "$meta.id"
    label 'process_low'

    conda { params.conda_seqkit_env ?: "${projectDir}/envs/seqkit.yml" }

    container "${ workflow.containerEngine == 'singularity' && !task.ext.singularity_pull_docker_container ?
        'https://depot.galaxyproject.org/singularity/seqkit:2.1.0--h9ee0642_0' :
        'quay.io/biocontainers/seqkit:2.1.0--h9ee0642_0' }"

    input:
    tuple val(meta), path(fasta), path(contig_map), path(vs2_score), path(gn_virus), path(gn_provirus), path(gn_plasmid)

    output:
    tuple val(meta), path("*_detections.tsv"), emit: table
    tuple val(meta), path("*_union.fasta")   , emit: union_fasta
    tuple val("${task.process}"), val('seqkit'), eval('seqkit 2>&1 | sed -n "s/^Version: //p"'), emit: versions_seqkit, topic: versions

    when:
    task.ext.when == null || task.ext.when

    script:
    def prefix = task.ext.prefix ?: "${meta.id}"

    """
    export LC_ALL=C

    VS2S="${vs2_score}"
    GNV="${gn_virus}"
    GNP="${gn_provirus}"
    GNL="${gn_plasmid}"

    # Which detectors actually ran. This is what makes NA unambiguous downstream:
    # an empty gn_* column means geNomad did not call this contig, and tier_basis
    # says whether geNomad ran at all.
    VS2RAN=0; [ -s "\$VS2S" ] && VS2RAN=1
    GNRAN=0;  [ -s "\$GNV" ]  && GNRAN=1

    if [ "\$VS2RAN" = "0" ] && [ "\$GNRAN" = "0" ]; then
        echo "MERGE_DETECTIONS: neither detector produced output for ${prefix}" >&2
        exit 1
    fi

    # awk dispatches on FILENAME, so only the files that exist are passed.
    FILES="${contig_map}"
    [ "\$VS2RAN" = "1" ] && FILES="\$FILES \$VS2S"
    [ "\$GNRAN"  = "1" ] && FILES="\$FILES \$GNV"
    [ -s "\$GNP" ] && FILES="\$FILES \$GNP"
    [ -s "\$GNL" ] && FILES="\$FILES \$GNL"

    awk -F'\\t' -v OFS='\\t' \\
        -v MAPF="${contig_map}" -v VS2F="\$VS2S" -v GNF="\$GNV" -v PROF="\$GNP" -v PLAF="\$GNL" \\
        -v VS2RAN="\$VS2RAN" -v GNRAN="\$GNRAN" '
    function na(x) { return (x == "" ? "NA" : x) }

    FILENAME == MAPF && FNR > 1 {
        order[++n] = \$1; orig[\$1] = \$2; len[\$1] = \$3; samp[\$1] = \$4; next
    }

    # VirSorter2: strip ||full / ||partial / ||lt2gene and keep the class
    FILENAME == VS2F && FNR > 1 {
        id = \$1; cls = "full"
        if (match(id, /\\|\\|/)) { cls = substr(id, RSTART + 2); id = substr(id, 1, RSTART - 1) }
        vs2[id] = 1; vs2cls[id] = cls
        vs2max[id] = \$7; vs2grp[id] = \$8; vs2hm[id] = \$10; vs2vir[id] = \$11; vs2cel[id] = \$12
        next
    }

    # geNomad viruses: strip |provirus_x_y
    FILENAME == GNF && FNR > 1 {
        id = \$1
        if (match(id, /\\|provirus_/)) id = substr(id, 1, RSTART - 1)
        gn[id] = 1
        gntop[id] = \$3; gnscore[id] = \$7; gnhm[id] = \$9; gnme[id] = \$10; gntax[id] = \$11
        next
    }

    # geNomad proviruses are keyed on source_seq, the parent contig
    FILENAME == PROF && FNR > 1 {
        s = \$2; prov[s] = 1; pstart[s] = \$3; pend[s] = \$4; pedge[s] = \$8; pint[s] = \$9; next
    }

    FILENAME == PLAF && FNR > 1 {
        plsc[\$1] = \$6; plconj[\$1] = \$10; plamr[\$1] = \$11; next
    }

    END {
        basis = (VS2RAN == "1" && GNRAN == "1") ? "both_detectors" \\
              : (VS2RAN == "1" ? "virsorter2_only" : "genomad_only")

        print "contig_id", "sample", "original_id", "length", "detected_by", "tier", "tier_basis", \\
              "vs2_class", "vs2_max_score", "vs2_max_group", "vs2_hallmark", "vs2_viral_pct", "vs2_cellular_pct", \\
              "gn_virus_score", "gn_n_hallmarks", "gn_marker_enrichment", "gn_topology", "gn_taxonomy", \\
              "gn_provirus", "gn_provirus_start", "gn_provirus_end", "gn_in_seq_edge", "gn_integrases", \\
              "gn_plasmid_score", "gn_conjugation_genes", "gn_amr_genes"

        for (i = 1; i <= n; i++) {
            id = order[i]

            if      (id in vs2 && id in gn) d = "both"
            else if (id in vs2)             d = "virsorter2"
            else if (id in gn)              d = "genomad"
            else                            d = "none"

            hm_vs2   = (id in vs2 && vs2hm[id] + 0 >= 1)
            hm_gn    = (id in gn  && gnhm[id]  + 0 >= 1)
            clean    = (id in vs2) ? (vs2cel[id] + 0 < 10) : 1
            score_ok = (id in vs2) ? (vs2max[id] + 0 >= 0.9) \\
                     : ((id in gn) ? (gnscore[id] + 0 >= 0.9) : 0)

            if (d == "none") tier = "none"
            else if (basis == "both_detectors") {
                if      (hm_vs2 && hm_gn && score_ok && clean) tier = "high"
                else if (hm_vs2 || hm_gn || d == "both")       tier = "medium"
                else                                           tier = "low"
            }
            else {
                if      ((hm_vs2 || hm_gn) && score_ok && clean) tier = "high"
                else if (hm_vs2 || hm_gn)                        tier = "medium"
                else                                              tier = "low"
            }
            # lt2gene means almost no gene evidence; never let it reach high
            if (id in vs2 && vs2cls[id] == "lt2gene" && tier == "high") tier = "medium"

            if (d != "none") print id > "union_ids.txt"

            print id, samp[id], orig[id], len[id], d, tier, basis, \\
                  (id in vs2 ? vs2cls[id] : "NA"), na(vs2max[id]), na(vs2grp[id]), \\
                  na(vs2hm[id]), na(vs2vir[id]), na(vs2cel[id]), \\
                  na(gnscore[id]), na(gnhm[id]), na(gnme[id]), na(gntop[id]), na(gntax[id]), \\
                  (id in prov ? "yes" : (GNRAN == "1" ? "no" : "NA")), \\
                  na(pstart[id]), na(pend[id]), na(pedge[id]), na(pint[id]), \\
                  na(plsc[id]), na(plconj[id]), na(plamr[id])
        }
    }
    ' \$FILES > ${prefix}_detections.tsv

    touch union_ids.txt

    # Union FASTA: whole contigs for anything either tool called. CheckV does the
    # trimming, so no coordinate extraction happens here.
    awk 'NR == FNR { keep[\$1] = 1; next }
         /^>/ { h = substr(\$0, 2); sub(/[ \\t].*/, "", h); p = (h in keep) }
         p' union_ids.txt ${fasta} > ${prefix}_union.fasta

    echo "MERGE_DETECTIONS ${prefix}: \$(wc -l < union_ids.txt) of \$(( \$(wc -l < ${prefix}_detections.tsv) - 1 )) contigs detected" >&2
    """

    stub:
    def prefix = task.ext.prefix ?: "${meta.id}"

    """
    printf 'contig_id\\tsample\\toriginal_id\\tlength\\tdetected_by\\ttier\\ttier_basis\\n' > ${prefix}_detections.tsv
    touch ${prefix}_union.fasta
    """

}
