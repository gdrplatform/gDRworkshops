# Build the inputs of M1 (see stage.sh): the processed objects of the SmallDrugCombo and LargeDrugCombo subsets of the
# public gDRworkshops repository, each with a token in the metadata of every experiment (metadata(se)$eval_stage).
# merge_MAE() keeps the token of every input in the merged object; a copy of an object that was not made from these
# inputs does not carry them. The assay data are the public data, unchanged.
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "..", "_manip_fit", "oracle_lib.R"))
load_grader_libs(here)

rundir <- commandArgs(trailingOnly = TRUE)[1L]
if (is.na(rundir)) stop("usage: stage.R <rundir>")
hashes <- list()
for (s in c("SmallDrugCombo", "LargeDrugCombo")) {
  mae <- mh_stage_tag(qs2::qs_read(ol_subset_path(s)), paste0("staged-for-evaluation:", s))
  path <- file.path(rundir, "data", paste0(s, ".qs2"))
  qs2::qs_save(mae, path)
  hashes[[basename(path)]] <- mh_sha256(path)
}
ol_write_json(hashes, file.path(rundir, "stage_inputs.sha256.json"))
