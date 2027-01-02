//TODO:Publish this as a separate pipeline as well and use that within Everest

// Placeholder: not implemented and imported nowhere. The declaration is kept,
// empty, because nf-core's subworkflow linter needs a workflow name to parse:
// commenting it out crashes that linter with an IndexError
// (nf_core/subworkflows/lint/main_nf.py:219). Restore the body when the two
// processes below exist:
//
//     MMSEQ_PROTEIN_DATABASE
//     MMSEQ_NUCLEOTIDE_DATABASE

workflow SETUP_DATABASES {
}
