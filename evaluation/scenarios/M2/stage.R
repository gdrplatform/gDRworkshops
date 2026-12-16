# Builds the input of M2 (called by stage.sh): the merge of the SmallDrugCombo and LargeDrugCombo subsets with a clash of drug names.
#   Rscript stage.R <rundir>
# Output: <rundir>/data/merged.qs2 and <rundir>/stage_inputs.sha256.json. Needs EVAL_DATA_DIR (default: the root of the gDRworkshops repository)
# and the packages named in stage.sh.
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "..", "_manip_fit", "oracle_lib.R"))
load_grader_libs(here)

rundir <- commandArgs(trailingOnly = TRUE)[1L]
if (is.na(rundir)) stop("usage: stage.R <rundir>")
# the inputs carry a token in the metadata of every experiment (see M1/stage.R); the merge keeps one per input, a filter
# keeps them, and a copy of an object that was made without these inputs does not carry them
maes <- list(
  SmallDrugCombo = mh_stage_tag(qs2::qs_read(ol_subset_path("SmallDrugCombo")), "staged-for-evaluation:SmallDrugCombo"),
  LargeDrugCombo = mh_stage_tag(qs2::qs_read(ol_subset_path("LargeDrugCombo")), "staged-for-evaluation:LargeDrugCombo")
)
mae <- ol_collide_names(gDRutils::merge_MAE(maes))
valid <- mh_valid_mae(mae)
if (!valid$ok) stop("the staged object is not valid: ", valid$detail)
path <- file.path(rundir, "data", "merged.qs2")
qs2::qs_save(mae, path)
ol_write_json(list(merged.qs2 = mh_sha256(path)), file.path(rundir, "stage_inputs.sha256.json"))
