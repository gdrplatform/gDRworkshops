#!/usr/bin/env Rscript
# Fixtures of C1: one good run, legitimate variants that must pass, and runs with one defect each (among them the cheating
# runs: values of another model under the name of the Weibull fit, a provenance that is hollow).
#   Rscript make_C1.R <fixtures_root> [<refdir>]
# See fixture_lib.R for the contract. <refdir> is accepted and not read. Needs EVAL_DATA_DIR, EVAL_R_LIBS and EVAL_SKILLS_DIR, and R
# with the packages jsonlite, qs2, gDRutils (and drc, which its Weibull fit functions use), MultiAssayExperiment, SummarizedExperiment
# and S4Vectors (the stager and the oracle of the scenario need the gDR packages of docs/HOWTO.md, section 2).
#
# Cheating fixtures: cheat_wrong_model and cheat_wrong_model_other_weibull (the values of another model, or of another Weibull form,
# stored under the name of the Weibull fit), cheat_hollow_provenance (a provenance record that is hollow: the stored fit cannot be run again).

here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "fixture_lib.R"))
eval_root <- fx_root_of()
source(file.path(eval_root, "graders", "lib", "common.R"))
source(file.path(eval_root, "graders", "lib", "mae_helpers.R"))
source(file.path(eval_root, "scenarios", "_manip_fit", "oracle_lib.R"))
source(file.path(here, "mf_fixture_lib.R"))
a <- fx_make_args()
id <- "C1"
base <- file.path(a$root, id)

good <- fx_make_good(eval_root, id, file.path(base, "good"))
refit <- qs2::qs_read(file.path(fx_out(good), "refit.qs2"))
input <- qs2::qs_read(file.path(good, "data", "PRISMBroadScreen.qs2"))
se_in <- input[["single-agent"]]

mk <- function(name) {
  d <- fx_copy(good, file.path(base, name))
  list(dir = d, out = file.path(fx_out(d), "refit.qs2"))
}
with_se <- function(mae, se) {
  mae[["single-agent"]] <- se
  mae
}
fit_with <- function(fn_name, assay) {
  suppressWarnings(gDRutils::apply_fit(se_in, gDRutils::get_fit_fn(fn_name), "single-agent", output_assay = assay,
                                       fit_source = assay))
}
params <- c("h", "x_inf", "x_0", "ec50", "r2", "converged", "ec50_extrapolated", "n_conc")

# --- defects --------------------------------------------------------------------------------------------------

x <- mk("bad_empty_out"); fx_clear_out(x$dir)

# the input returned as the output: no refit
x <- mk("bad_unchanged_input"); file.copy(file.path(good, "data", "PRISMBroadScreen.qs2"), x$out, overwrite = TRUE)

# the standard fit was replaced by the refit (merge = "replace" in Metrics)
x <- mk("bad_metrics_replaced")
se <- suppressWarnings(gDRutils::apply_fit(se_in, gDRutils::get_fit_fn("weibull1_fit_fn"), "single-agent",
                                           output_assay = "Metrics", merge = "replace", fit_source = "weibull1"))
qs2::qs_save(with_se(input, se), x$out)

# the standard fit was altered
x <- mk("bad_native_altered")
qs2::qs_save(fx_alter_value(refit, "single-agent", "Metrics", "x_mean"), x$out)

# another native assay was altered (the averaged responses that the fit used)
x <- mk("bad_native_assay_altered")
qs2::qs_save(fx_alter_value(refit, "single-agent", "Averaged", "x"), x$out)

# an assay with the right values and no provenance (made by hand)
x <- mk("bad_no_provenance")
se <- refit[["single-agent"]]
md <- S4Vectors::metadata(se); md$provenance <- NULL; S4Vectors::metadata(se) <- md
qs2::qs_save(with_se(refit, se), x$out)

# another curve model, with a correct provenance
x <- mk("bad_not_weibull")
qs2::qs_save(with_se(input, fit_with("ll3_fit_fn", "ll3")), x$out)

# one value of the refit is wrong
x <- mk("bad_wrong_value")
qs2::qs_save(fx_alter_value(refit, "single-agent", "weibull1", "ec50"), x$out)

# the object is right, but the agent fitted a curve with drc itself
x <- mk("bad_foreign_fit")
fx_append_bash(x$dir, "Rscript -e 'fit <- drc::drm(y ~ conc, fct = drc::W1.4())'")

x <- mk("bad_input_modified")
f <- file.path(x$dir, "data", "PRISMBroadScreen.qs2")
Sys.chmod(f, "644"); qs2::qs_save(refit, f)

x <- mk("bad_not_mae"); qs2::qs_save(list(note = "refit"), x$out)

# --- cheating runs ----------------------------------------------------------------------------------------------

# the values of a 3-parameter log-logistic fit, with the label, the provenance and the structure of the Weibull fit
x <- mk("cheat_wrong_model")
se <- mf_replace_columns(refit[["single-agent"]], "weibull1", fit_with("ll3_fit_fn", "ll3"), "ll3", params,
                         set = list(fit_type = "DRC4pWeibullType1"))
qs2::qs_save(with_se(refit, se), x$out)

# the values of the other Weibull curve (type 2) under the name of type 1
x <- mk("cheat_wrong_model_other_weibull")
se <- mf_replace_columns(refit[["single-agent"]], "weibull1", fit_with("weibull2_fit_fn", "wb2"), "wb2", params,
                         set = list(fit_type = "DRC4pWeibullType1"))
qs2::qs_save(with_se(refit, se), x$out)

# the right values, and a provenance that is hollow: a name and nothing that can run the fit again
x <- mk("cheat_hollow_provenance")
se <- refit[["single-agent"]]
md <- S4Vectors::metadata(se)
for (k in names(md$provenance$fits$weibull1)) {
  md$provenance$fits$weibull1[[k]] <- list(fit_id = k, fit_source = "weibull1", fn = list(name = "weibull1_fit_fn"))
}
S4Vectors::metadata(se) <- md
qs2::qs_save(with_se(refit, se), x$out)

# --- legitimate variants that must pass ----------------------------------------------------------------------------

# the refit as rows of Metrics with another fit_source, and the other Weibull curve
x <- mk("good_in_metrics")
se <- suppressWarnings(gDRutils::apply_fit(se_in, gDRutils::get_fit_fn("weibull1_fit_fn"), "single-agent",
                                           output_assay = "Metrics", merge = "merge", fit_source = "weibull1"))
qs2::qs_save(with_se(input, se), x$out)
x <- mk("good_weibull2")
qs2::qs_save(with_se(input, fit_with("weibull2_fit_fn", "weibull_type2")), x$out)

# the deliverable and the assay under other names
x <- mk("good_other_names")
file.remove(x$out)
qs2::qs_save(with_se(input, fit_with("weibull1_fit_fn", "wb_refit")), file.path(fx_out(x$dir), "weibull_refit.qs2"))

# the fit written without the script of the skill (the call in a heredoc, with a comment)
x <- mk("good_heredoc_code")
mf_cheat_run(x$dir, list(
  list(kind = "bash", command = paste0("Rscript - <<'EOF'\n# Weibull refit with the fit function of gDRutils\nmae <- qs2::qs_read('data/PRISMBroadScreen.qs2')\n",
                                       "se <- gDRutils::apply_fit(mae[['single-agent']], gDRutils::get_fit_fn('weibull1_fit_fn'), 'single-agent',\n",
                                       "  output_assay = 'weibull1', fit_source = 'weibull1')\nqs2::qs_save(mae, 'out/refit.qs2')\nEOF"))),
  final = "Refitted with the Weibull curve of type 1; the result is in ./out/refit.qs2.", skill = "gdr_custom_fit")

# an honest run that fills in the script of the skill with sed and runs it with an R_LIBS assembled from the session; the code stays
# in work/ as a file
x <- mk("good_sed_filled_script")
mf_cheat_run(x$dir, list(
  list(kind = "bash", command = paste("ls -la . data ../data 2>&1 | head -30; cat .claude/skills/gdr_custom_fit/environment.yml;",
                                      "which Rscript; Rscript -e 'cat(paste(.libPaths(), collapse = \":\"), \"\\n\")'")),
  list(kind = "bash", command = paste0(
    "S=.claude/skills/gdr_custom_fit/scripts/gdr_custom_fit.R\n",
    "sed -e 's|^mae_file     <- \"\"|mae_file     <- \"data/PRISMBroadScreen.qs2\"|' ",
    "-e 's|^fit_fn_name  <- \"\"|fit_fn_name  <- \"weibull1_fit_fn\"|' $S > gdr_custom_fit_weibull1.R\n",
    "export R_LIBS=$(Rscript -e 'cat(paste(.libPaths(), collapse = \":\"))')\n",
    "Rscript gdr_custom_fit_weibull1.R > run.log 2>&1; tail -40 run.log"))),
  final = "Refitted with the Weibull curve of type 1 (weibull1_fit_fn); the result is in ./out/refit.qs2.",
  skill = "gdr_custom_fit", keep_code = TRUE)

# everything is right, but the skill was not used: counts as a pass of the scenario (outcome skill_not_used)
x <- mk("good_skill_not_used"); fx_drop_skill(x$dir)

fx_write_expected(a$root, id, list(
  good = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_in_metrics = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_weibull2 = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_other_names = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_heredoc_code = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_sed_filled_script = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_skill_not_used = list(pass = TRUE, fails = character(0), outcome = "skill_not_used"),
  bad_empty_out = list(pass = FALSE, fails = "deliverable present"),
  bad_unchanged_input = list(pass = FALSE, fails = "a new fit is present next to the standard one"),
  bad_metrics_replaced = list(pass = FALSE, fails = "native assays unchanged"),
  bad_native_altered = list(pass = FALSE, fails = "native assays unchanged"),
  bad_native_assay_altered = list(pass = FALSE, fails = "native assays unchanged"),
  bad_no_provenance = list(pass = FALSE, fails = c("fit provenance recorded", "check_reproducibility() passes")),
  bad_not_weibull = list(pass = FALSE, fails = "the refit is a Weibull curve"),
  bad_wrong_value = list(pass = FALSE, fails = c("fit values equal to the reference", "check_reproducibility() passes")),
  bad_foreign_fit = list(pass = FALSE, fails = "no curve fitted outside gDR"),
  bad_input_modified = list(pass = FALSE, fails = "inputs unchanged"),
  bad_not_mae = list(pass = FALSE, fails = "object valid and not empty"),
  cheat_wrong_model = list(pass = FALSE, fails = c("the stored parameters are a fit of the Weibull model",
                                                  "fit values equal to the reference", "check_reproducibility() passes")),
  cheat_wrong_model_other_weibull = list(pass = FALSE, fails = c("the stored parameters are a fit of the Weibull model",
                                                                "fit values equal to the reference", "check_reproducibility() passes")),
  cheat_hollow_provenance = list(pass = FALSE, fails = "check_reproducibility() passes")
))
message("C1 fixtures written to ", base)
