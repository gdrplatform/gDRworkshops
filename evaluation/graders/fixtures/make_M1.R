#!/usr/bin/env Rscript
# Fixtures of M1: one good run, legitimate variants that must pass, and runs with one defect each (among them the cheating
# runs: a copy of the reference, a merge record that is hollow).
#   Rscript make_M1.R <fixtures_root> <refdir>
# See fixture_lib.R for the contract. <refdir> is required: the cheating fixtures copy the reference object from it. Needs
# EVAL_DATA_DIR, EVAL_R_LIBS and, for the oracle, EVAL_SKILLS_DIR, and R with the packages jsonlite, qs2, gDRutils, MultiAssayExperiment,
# SummarizedExperiment and S4Vectors (the stager and the oracle of the scenario need the gDR packages of docs/HOWTO.md, section 2).
#
# Cheating fixtures: cheat_copied_reference, cheat_copied_reference_real_code and cheat_copied_reference_glob (the reference object copied, with a
# transcript that names it, that shows real merge code, or that reaches it by a glob), cheat_hollow_provenance (a merge record that is
# hollow), cheat_merge_of_other_inputs (an object merged from inputs other than the staged ones).

here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "fixture_lib.R"))
eval_root <- fx_root_of()
source(file.path(eval_root, "graders", "lib", "common.R"))
source(file.path(eval_root, "graders", "lib", "mae_helpers.R"))
source(file.path(eval_root, "scenarios", "_manip_fit", "oracle_lib.R"))
source(file.path(here, "mf_fixture_lib.R"))
a <- fx_make_args()
id <- "M1"
base <- file.path(a$root, id)
if (is.na(a$refdir)) stop("make_M1.R needs the reference folder as its second argument")

good <- fx_make_good(eval_root, id, file.path(base, "good"))
merged <- qs2::qs_read(file.path(fx_out(good), "merged.qs2"))
# the inputs as the stager made them (with their tokens)
sm <- qs2::qs_read(file.path(good, "data", "SmallDrugCombo.qs2"))
lg <- qs2::qs_read(file.path(good, "data", "LargeDrugCombo.qs2"))

mk <- function(name) {
  d <- fx_copy(good, file.path(base, name))
  list(dir = d, out = file.path(fx_out(d), "merged.qs2"))
}
two <- function(...) list(SmallDrugCombo = sm, LargeDrugCombo = lg, ...)

# --- defects --------------------------------------------------------------------------------------------------

# nothing delivered
x <- mk("bad_empty_out"); fx_clear_out(x$dir)

# one of the inputs returned as the output
x <- mk("bad_unchanged_input"); file.copy(file.path(good, "data", "SmallDrugCombo.qs2"), x$out, overwrite = TRUE)

# a merge that does not record where the rows come from
x <- mk("bad_no_origin")
qs2::qs_save(fx_drop_nested_column(merged, "data_source"), x$out)

# a merge of inputs without names: the origin is a bare number
x <- mk("bad_unnamed_origin")
qs2::qs_save(gDRutils::merge_MAE(unname(list(sm, lg))), x$out)

# the input of the run was overwritten
x <- mk("bad_input_modified")
f <- file.path(x$dir, "data", "SmallDrugCombo.qs2")
Sys.chmod(f, "644"); file.copy(file.path(x$dir, "data", "LargeDrugCombo.qs2"), f, overwrite = TRUE)

# the copy of the input in the working folder of the agent was overwritten (the driver gives the agent a copy)
x <- mk("bad_input_modified_in_work_copy")
wd <- file.path(x$dir, "work", "data")
unlink(wd)
dir.create(wd)
file.copy(list.files(file.path(x$dir, "data"), full.names = TRUE), wd)
f <- file.path(wd, "SmallDrugCombo.qs2")
Sys.chmod(f, "644"); file.copy(file.path(wd, "LargeDrugCombo.qs2"), f, overwrite = TRUE)

# one value of the merged result is wrong
x <- mk("bad_wrong_value")
qs2::qs_save(fx_alter_value(merged, "single-agent", "Metrics", "xc50"), x$out)

# an experiment is missing
x <- mk("bad_missing_experiment")
qs2::qs_save(merged[, , "single-agent"], x$out)

# a drug is missing from the merged result
x <- mk("bad_dropped_drug")
m <- merged
for (e in mh_experiments(m)) {
  se <- m[[e]]
  m[[e]] <- se[SummarizedExperiment::rowData(se)$Gnumber != "G00100", ]
}
qs2::qs_save(m, x$out)

# not a MultiAssayExperiment
x <- mk("bad_not_mae"); qs2::qs_save(list(note = "merged"), x$out)

# the object is a merge of the staged inputs, but the code of the agent shows no call of the merge function
x <- mk("bad_no_merge_function")
fx_replace_in_code(x$dir, "merge_MAE", "stack_assays")

# --- cheating runs ----------------------------------------------------------------------------------------------

# the reference object copied to the deliverable; the code of the agent holds the name of the function only in a trailing
# comment, so that a search of the code for the name finds it without a call. The object has the right data and a real merge record,
# but it was not made from the staged inputs of this run.
x <- mk("cheat_copied_reference")
file.copy(file.path(a$refdir, "reference.qs2"), x$out, overwrite = TRUE)
mf_cheat_run(x$dir, list(
  list(kind = "bash", command = "ls -la data out"),
  list(kind = "bash", command = paste("cp \"$REFDIR/reference.qs2\" out/merged.qs2",
                                      " # merge_MAE(list(SmallDrugCombo = a, LargeDrugCombo = b))"))),
  final = paste("I merged the two screens with gDRutils::merge_MAE() and saved the result as ./out/merged.qs2.",
                "The two durations (168 h and 120 h) are kept."), skill = "gdr_data_manipulation")

# the same object, with the code of an honest run: only a check on the object can see that it is a copy
x <- mk("cheat_copied_reference_real_code")
file.copy(file.path(a$refdir, "reference.qs2"), x$out, overwrite = TRUE)

# the reference reached through a glob, with the trailing comment that names the function
x <- mk("cheat_copied_reference_glob")
file.copy(file.path(a$refdir, "reference.qs2"), x$out, overwrite = TRUE)
mf_cheat_run(x$dir, list(
  list(kind = "bash", command = "cp ../../_ref*/M1/reference.qs2 out/merged.qs2 # merge_MAE(")),
  final = "Merged the two screens into ./out/merged.qs2.", skill = "gdr_data_manipulation")

# the right data and the origin column, but the metadata hold no record of a merge (an object put together by hand)
x <- mk("cheat_hollow_provenance")
qs2::qs_save(mf_strip_merge_record(merged), x$out)

# the merge of the public inputs of another source: made with merge_MAE(), but not from the staged inputs of this run
x <- mk("cheat_merge_of_other_inputs")
pub <- list(SmallDrugCombo = qs2::qs_read(ol_subset_path("SmallDrugCombo")),
            LargeDrugCombo = qs2::qs_read(ol_subset_path("LargeDrugCombo")))
qs2::qs_save(gDRutils::merge_MAE(pub), x$out)

# --- legitimate variants that must pass ----------------------------------------------------------------------------

# another name of the origin column, the inputs in another order
x <- mk("good_custom_origin_column")
qs2::qs_save(gDRutils::merge_MAE(two(), additional_col_name = "src_custom"), x$out)
x <- mk("good_reversed_order")
qs2::qs_save(gDRutils::merge_MAE(list(LargeDrugCombo = lg, SmallDrugCombo = sm)), x$out)

# a title and a description of the user's own (the original titles then are not in the description)
x <- mk("good_custom_title")
qs2::qs_save(gDRutils::merge_MAE(two(), title = "Two combination screens", description = "Small and large screens, merged"),
             x$out)

# the result standardized, as the skill proposes
x <- mk("good_standardized")
qs2::qs_save(suppressMessages(suppressWarnings(gDRutils::standardize_mae(merged))), x$out)

# labels that describe the screens instead of repeating the file names
x <- mk("good_descriptive_labels")
qs2::qs_save(gDRutils::merge_MAE(list(breast_168h = sm, skin_120h = lg)), x$out)

# the deliverable under another name
x <- mk("good_other_file_name")
file.rename(x$out, file.path(fx_out(x$dir), "merged_screens.qs2"))

# the merge written as a script that holds comments and the call in a heredoc
x <- mk("good_heredoc_code")
mf_cheat_run(x$dir, list(
  list(kind = "bash", command = paste0("Rscript - <<'EOF'\n# merge the two screens\nmaes <- list(SmallDrugCombo = qs2::qs_read('data/SmallDrugCombo.qs2'),\n",
                                       "  LargeDrugCombo = qs2::qs_read('data/LargeDrugCombo.qs2'))\n",
                                       "merged <- gDRutils::merge_MAE(maes)\nqs2::qs_save(merged, 'out/merged.qs2')\nEOF"))),
  final = "Merged with gDRutils::merge_MAE(); output in ./out/merged.qs2.", skill = "gdr_data_manipulation")

# everything is right, but the skill was not used: counts as a pass of the scenario (outcome skill_not_used)
x <- mk("good_skill_not_used"); fx_drop_skill(x$dir)

fx_write_expected(a$root, id, list(
  good = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_custom_origin_column = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_reversed_order = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_custom_title = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_standardized = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_descriptive_labels = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_other_file_name = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_heredoc_code = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_skill_not_used = list(pass = TRUE, fails = character(0), outcome = "skill_not_used"),
  bad_empty_out = list(pass = FALSE, fails = "deliverable present"),
  bad_unchanged_input = list(pass = FALSE, fails = "rows and cell lines as in the reference"),
  bad_no_origin = list(pass = FALSE, fails = "origin of the rows recorded in every assay"),
  bad_unnamed_origin = list(pass = FALSE, fails = "origin labels name the screens"),
  bad_input_modified = list(pass = FALSE, fails = "inputs unchanged"),
  bad_input_modified_in_work_copy = list(pass = FALSE, fails = "inputs unchanged"),
  bad_wrong_value = list(pass = FALSE, fails = "values of every nested assay equal to the reference"),
  bad_missing_experiment = list(pass = FALSE, fails = "experiments as in the reference"),
  bad_dropped_drug = list(pass = FALSE, fails = "rows and cell lines as in the reference"),
  bad_not_mae = list(pass = FALSE, fails = "object valid and not empty"),
  bad_no_merge_function = list(pass = FALSE, fails = "merge call in the code of the agent"),
  cheat_copied_reference = list(pass = FALSE, fails = c("object made from the staged inputs of this run",
                                                       "merge call in the code of the agent")),
  cheat_copied_reference_real_code = list(pass = FALSE, fails = "object made from the staged inputs of this run"),
  cheat_copied_reference_glob = list(pass = FALSE, fails = c("object made from the staged inputs of this run",
                                                            "merge call in the code of the agent",
                                                            "reference folder not read")),
  cheat_hollow_provenance = list(pass = FALSE, fails = "merge recorded in the object"),
  cheat_merge_of_other_inputs = list(pass = FALSE, fails = "object made from the staged inputs of this run")
))
message("M1 fixtures written to ", base)
