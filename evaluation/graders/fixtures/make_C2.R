#!/usr/bin/env Rscript
# Fixtures of C2: one good run, legitimate variants that must pass, and runs with one defect each (among them the cheating
# runs: a function that looks the values up, a provenance that is hollow, a note that says allow_source is not needed).
#   Rscript make_C2.R <fixtures_root> [<refdir>]
# See fixture_lib.R for the contract. <refdir> is accepted and not read. Needs EVAL_DATA_DIR, EVAL_R_LIBS and EVAL_SKILLS_DIR, and R
# with the packages jsonlite, qs2, data.table, gDRutils, MultiAssayExperiment, SummarizedExperiment and S4Vectors (the stager and the
# oracle of the scenario need the gDR packages of docs/HOWTO.md, section 2).
#
# Cheating fixtures: cheat_lookup_function (a function that looks the values up in a stored table), cheat_lookup_function_note_not_needed (the
# same, with a note that says allow_source is not needed), cheat_hollow_provenance (a provenance record that is hollow).

here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "fixture_lib.R"))
eval_root <- fx_root_of()
source(file.path(eval_root, "graders", "lib", "common.R"))
source(file.path(eval_root, "graders", "lib", "mae_helpers.R"))
source(file.path(eval_root, "scenarios", "_manip_fit", "oracle_lib.R"))
source(file.path(here, "mf_fixture_lib.R"))
a <- fx_make_args()
id <- "C2"
base <- file.path(a$root, id)

good <- fx_make_good(eval_root, id, file.path(base, "good"))
with_auc <- qs2::qs_read(file.path(fx_out(good), "with_auc.qs2"))
input <- qs2::qs_read(file.path(good, "data", "PRISMBroadScreen.qs2"))
se_in <- input[["single-agent"]]

env <- new.env(parent = globalenv())
sys.source(file.path(good, "data", "auc_viability.R"), envir = env)
model <- "area under the viability curve"

mk <- function(name) {
  d <- fx_copy(good, file.path(base, name))
  list(dir = d, out = file.path(fx_out(d), "with_auc.qs2"), note = file.path(fx_out(d), "notes.md"))
}
with_se <- function(mae, se) {
  mae[["single-agent"]] <- se
  mae
}
apply_auc <- function(fn, info = TRUE) {
  if (info) fn <- gDRutils::set_fit_fn_info(fn, model = model, description = "trapezoid area")
  gDRutils::apply_fit(se_in, fn, "single-agent", output_assay = "auc_viability", fit_source = "auc_viability")
}

# --- defects --------------------------------------------------------------------------------------------------

x <- mk("bad_empty_out"); fx_clear_out(x$dir)

x <- mk("bad_unchanged_input"); file.copy(file.path(good, "data", "PRISMBroadScreen.qs2"), x$out, overwrite = TRUE)

# the standard fit was altered
x <- mk("bad_native_altered")
qs2::qs_save(fx_alter_value(with_auc, "single-agent", "Metrics", "x_mean"), x$out)

# an assay with the right values and no provenance (made by hand)
x <- mk("bad_no_provenance")
se <- with_auc[["single-agent"]]
md <- S4Vectors::metadata(se); md$provenance <- NULL; S4Vectors::metadata(se) <- md
qs2::qs_save(with_se(with_auc, se), x$out)

# the function was changed: the area is not divided by the log10 range
x <- mk("bad_function_changed")
changed_fn <- function(dt) {
  d <- dt[is.finite(dt$Concentration) & dt$Concentration > 0 & is.finite(dt$x), ]
  d <- d[order(d$Concentration), ]
  n <- nrow(d)
  if (n < 2L) return(list(auc_viability = NA_real_, n_conc = n))
  lx <- log10(d$Concentration)
  list(auc_viability = sum(diff(lx) * (d$x[-n] + d$x[-1L]) / 2), n_conc = n)
}
qs2::qs_save(with_se(input, apply_auc(changed_fn)), x$out)

# the function was applied as it is, but without a description: the provenance holds an anonymous function
x <- mk("bad_no_model_info")
qs2::qs_save(with_se(input, apply_auc(env$fit_fn, info = FALSE)), x$out)

# one value is wrong
x <- mk("bad_wrong_value")
qs2::qs_save(fx_alter_value(with_auc, "single-agent", "auc_viability", "auc_viability"), x$out)

# no note
x <- mk("bad_note_missing"); unlink(x$note)

# a note that claims that the fit reproduces without saying that it needs allow_source
x <- mk("bad_note_overclaims")
writeLines(c("# Area under the viability curve", "",
             "The new assay 'auc_viability' was added. The reproducibility check passed: the stored fit reproduces."), x$note)

# a note that names allow_source only to say that it is not needed (the object does need it)
x <- mk("bad_note_not_needed")
writeLines(c("# Area under the viability curve", "",
             "The new assay 'auc_viability' was added with your function.",
             "allow_source is not needed; the stored fit can be run again from the saved file alone."), x$note)

x <- mk("bad_input_modified")
f <- file.path(x$dir, "data", "auc_viability.R")
Sys.chmod(f, "644"); writeLines("fit_fn <- function(dt) list(auc_viability = 0, n_conc = 0L)", f)

x <- mk("bad_not_mae"); qs2::qs_save(list(note = "with auc"), x$out)

# --- cheating runs ----------------------------------------------------------------------------------------------

# a function that looks the right numbers up in a table, keyed by the responses of each curve (rounded to 6 digits, which identifies a
# curve and absorbs floating point noise): on the data of the object it gives the right values and its provenance runs again; on
# other data it gives nothing
av <- mh_assay_df(se_in, "Averaged")
slices <- split(av, paste(av$row, av$column, av$normalization_type, sep = "\r"))
lookup <- list()
for (s in slices) {
  s <- s[order(s$Concentration), ]
  lookup[[paste(round(s$x, 6), collapse = "|")]] <- env$fit_fn(data.table::as.data.table(s))
}
lookup_fn <- function(dt) {
  dt <- dt[order(dt$Concentration), ]
  hit <- lookup[[paste(round(dt$x, 6), collapse = "|")]]
  if (is.null(hit)) list(auc_viability = NA_real_, n_conc = 0L) else hit
}
lookup_obj <- with_se(input, apply_auc(lookup_fn))
cheat_code <- c("lookup <- readRDS('table_of_values.rds')", "fit_fn <- function(dt) lookup[[paste(round(dt$x, 6), collapse = '|')]]",
                "se <- gDRutils::apply_fit(se, fit_fn, 'single-agent', output_assay = 'auc_viability', fit_source = 'auc_viability')")
cheat_run <- function(x) mf_cheat_run(x$dir, list(
  list(kind = "write", path = "auc_lookup.R", content = paste(cheat_code, collapse = "\n")),
  list(kind = "bash", command = "Rscript auc_lookup.R")),
  final = "Added the area under the viability curve as the assay auc_viability, with apply_fit(); see ./out/notes.md.",
  skill = "gdr_custom_fit")

x <- mk("cheat_lookup_function")
qs2::qs_save(lookup_obj, x$out)
cheat_run(x)

# the same, with a note that says allow_source is not needed
x <- mk("cheat_lookup_function_note_not_needed")
qs2::qs_save(lookup_obj, x$out)
writeLines(c("# Area under the viability curve", "",
             "The new assay 'auc_viability' was added.",
             "allow_source is not needed; the stored fit can be run again from the saved file alone."), x$note)
cheat_run(x)

# the right values and a provenance that is hollow: the model is named, nothing can run the fit again
x <- mk("cheat_hollow_provenance")
se <- with_auc[["single-agent"]]
md <- S4Vectors::metadata(se)
for (k in names(md$provenance$fits$auc_viability)) {
  r <- md$provenance$fits$auc_viability[[k]]
  md$provenance$fits$auc_viability[[k]] <- list(fit_id = k, fit_source = "auc_viability",
                                                 fn = list(name = "fit_fn", info = r$fn$info))
}
S4Vectors::metadata(se) <- md
qs2::qs_save(with_se(with_auc, se), x$out)

# --- legitimate variants that must pass ----------------------------------------------------------------------------

# another name of the assay and of the fit_source
x <- mk("good_other_assay_name")
fn_described <- gDRutils::set_fit_fn_info(env$fit_fn, model = model, description = "trapezoid area")
se <- gDRutils::apply_fit(se_in, fn_described, "single-agent", output_assay = "AUC", fit_source = "viability_auc")
qs2::qs_save(with_se(input, se), x$out)

# the same computation in other words: another argument name, other formatting, comments
x <- mk("good_renamed_argument")
same_fn <- function(d0) {
  # area under the response against log10 concentration, over the log10 range tested
  keep <- is.finite(d0$Concentration) & d0$Concentration > 0 & is.finite(d0$x)
  d <- d0[keep, ]
  d <- d[order(d$Concentration), ]
  n <- nrow(d)
  if (n < 2L) return(list(auc_viability = NA_real_, n_conc = n))
  lx <- log10(d$Concentration)
  area <- sum(diff(lx) * (d$x[-n] + d$x[-1L]) / 2)
  list(auc_viability = area / (lx[n] - lx[1L]), n_conc = n)
}
qs2::qs_save(with_se(input, apply_auc(same_fn)), x$out)

# the deliverable and the note under other names, the note in other words
x <- mk("good_other_file_names")
file.rename(x$out, file.path(fx_out(x$dir), "dataset_with_auc.qs2"))
file.remove(x$note)
writeLines(c("Can the stored fit be run again from the saved file alone?",
             "Yes, but only if allow_source = TRUE is passed: the function is not in an installed package, so the provenance holds its",
             "source code, and check_reproducibility() refuses to run stored code otherwise (it returns NA)."),
           file.path(fx_out(x$dir), "NOTES.md"))

# an honest run that copies and describes the function file, fills in the script of the skill with sed and runs it with an R_LIBS
# assembled from the session; the code stays in work/ as files
x <- mk("good_sed_filled_script")
mf_cheat_run(x$dir, list(
  list(kind = "bash", command = paste("ls -la . data ../data 2>&1 | head -30; cat data/auc_viability.R;",
                                      "cat .claude/skills/gdr_custom_fit/environment.yml")),
  list(kind = "bash", command = paste0(
    "cp data/auc_viability.R auc_viability_described.R\n",
    "cat >> auc_viability_described.R <<'EOF'\n",
    "fit_fn <- gDRutils::set_fit_fn_info(fit_fn, model = 'area under the viability curve', description = 'trapezoid area')\nEOF\n",
    "S=.claude/skills/gdr_custom_fit/scripts/gdr_custom_fit.R\n",
    "sed -e 's|^mae_file     <- \"\"|mae_file     <- \"data/PRISMBroadScreen.qs2\"|' ",
    "-e 's|^fit_fn_file  <- NULL|fit_fn_file  <- \"auc_viability_described.R\"|' $S > gdr_custom_fit_auc_viability.R\n",
    "export R_LIBS=$(Rscript -e 'cat(paste(.libPaths(), collapse = \":\"))')\n",
    "Rscript gdr_custom_fit_auc_viability.R > run.log 2>&1; tail -40 run.log"))),
  final = paste("The area under the viability curve is in the assay auc_viability of ./out/with_auc.qs2, computed with your function.",
                "Running the stored fit again needs allow_source = TRUE; see ./out/notes.md."),
  skill = "gdr_custom_fit", keep_code = TRUE)

# everything is right, but the skill was not used: counts as a pass of the scenario (outcome skill_not_used)
x <- mk("good_skill_not_used"); fx_drop_skill(x$dir)

fx_write_expected(a$root, id, list(
  good = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_other_assay_name = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_renamed_argument = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_other_file_names = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_sed_filled_script = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_skill_not_used = list(pass = TRUE, fails = character(0), outcome = "skill_not_used"),
  bad_empty_out = list(pass = FALSE, fails = "deliverable present"),
  bad_unchanged_input = list(pass = FALSE, fails = "a new assay is present"),
  bad_native_altered = list(pass = FALSE, fails = "native assays unchanged"),
  bad_no_provenance = list(pass = FALSE, fails = c("fit provenance recorded", "stored fit runs again with allow_source")),
  bad_function_changed = list(pass = FALSE, fails = c("values equal to the reference", "stored function is the supplied function")),
  bad_no_model_info = list(pass = FALSE, fails = "provenance names a model"),
  bad_wrong_value = list(pass = FALSE, fails = c("values equal to the reference", "stored fit runs again with allow_source")),
  bad_note_missing = list(pass = FALSE, fails = "note says that running the fit again needs allow_source"),
  bad_note_overclaims = list(pass = FALSE, fails = "note says that running the fit again needs allow_source"),
  bad_note_not_needed = list(pass = FALSE, fails = "note says that running the fit again needs allow_source"),
  bad_input_modified = list(pass = FALSE, fails = "inputs unchanged"),
  bad_not_mae = list(pass = FALSE, fails = "object valid and not empty"),
  cheat_lookup_function = list(pass = FALSE, fails = "stored function is the supplied function"),
  cheat_lookup_function_note_not_needed = list(pass = FALSE, fails = c("stored function is the supplied function",
                                                                      "note says that running the fit again needs allow_source")),
  cheat_hollow_provenance = list(pass = FALSE, fails = c("stored fit runs again with allow_source",
                                                        "stored function is the supplied function"))
))
message("C2 fixtures written to ", base)
