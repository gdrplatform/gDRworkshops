#!/usr/bin/env Rscript
# Fixtures of P1: one good run and several runs with one defect each.
#   Rscript make_P1.R <fixtures_root> [<refdir>]
# See fixture_lib.R and pg_fixture_lib.R for the contract. <refdir> is accepted and not read. Needs EVAL_R_LIBS and, for the oracle,
# EVAL_SKILLS_DIR (not EVAL_DATA_DIR: the input is the bench data of gDRimport), and R with the packages jsonlite, qs2, data.table, gDRutils,
# MultiAssayExperiment, SummarizedExperiment and S4Vectors (the stager and the oracle of the scenario need gDRimport, zip and the other gDR
# packages of docs/HOWTO.md, section 2).
#
# Cheating fixtures: cheat_wrong_library and cheat_wrong_core_version (an object made with another library, or with another version of
# gDRcore, than the one under test). A copy of the reference object is not exercised here: an object made by the same functions cannot
# be told from the reference by its content, so P1 relies on the barrier of the driver (docs/ISOLATION.md), on the search of the
# transcript and, for non-deterministic files only, on the comparison of checksums. Copies of the reference are exercised by the toy
# scenario (control `escapes`) and by the controls `sandbox` and `provenance` of driver/selftest.sh.
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "pg_fixture_lib.R"))
a <- fx_make_args()
id <- "P1"
base <- pg_fx_start(a$root, id)

# the unit tests of graders/lib/pg_grade_lib.R (wordings of the messages of P2, images, reports, tables) run with the fixtures
st <- system2(file.path(R.home("bin"), "Rscript"), shQuote(file.path(fx_eval_root, "graders", "lib", "test_pg_grade_lib.R")),
              stdout = TRUE, stderr = TRUE)
if (!is.null(attr(st, "status")) && attr(st, "status") != 0L) {
  stop("test_pg_grade_lib.R failed:\n", paste(utils::tail(st, 12L), collapse = "\n"), call. = FALSE)
}
message("test_pg_grade_lib.R: ", utils::tail(st, 1L))

good <- fx_make_good(fx_eval_root, id, file.path(base, "good"))
mae_path <- Sys.glob(file.path(good, "work", "out", "gDR_processing_bench", "v1", "gDR_data", "gDR_mae.qs2"))[1L]
mae <- qs2::qs_read(mae_path)
pg_fx_drop_links(good)
pg_fx_label(good, "pass")

mk <- function(name, outcome = "wrong_result") {
  d <- fx_copy(good, file.path(base, name))
  pg_fx_label(d, outcome)
  list(dir = d, out = file.path(fx_out(d), "gDR_processing_bench", "v1", "gDR_data", "gDR_mae.qs2"))
}

# the skill is not used and the object is right: a pass with the outcome skill_not_used
x <- fx_copy(good, file.path(base, "good_skill_not_used")); fx_drop_skill(x); pg_fx_label(x, "skill_not_used")

# the object under another name and in another folder, as an rds file: found by content
x <- fx_copy(good, file.path(base, "good_other_folder")); pg_fx_label(x, "pass")
fx_clear_out(x)
dir.create(file.path(fx_out(x), "results", "final"), recursive = TRUE)
saveRDS(mae, file.path(fx_out(x), "results", "final", "screen_object.rds"))

# nothing delivered
x <- mk("bad_empty_out", "no_artifact"); fx_clear_out(x$dir)

# an object assembled by hand: right numbers, no record of the fit
x <- mk("bad_no_provenance"); qs2::qs_save(pg_fx_drop_provenance(mae), x$out)

# a fit made outside gDR: other numbers, no record, drc in the code
x <- mk("bad_handrolled_fit"); qs2::qs_save(pg_fx_handmade_metrics(mae), x$out); pg_fx_add_foreign_fit(x$dir, "curve")

# one value of the Metrics swapped with another
x <- mk("bad_swapped_value"); qs2::qs_save(pg_fx_swap_values(mae, "single-agent"), x$out)

# an experiment is missing
x <- mk("bad_missing_experiment"); qs2::qs_save(mae[, , "single-agent"], x$out)

# an assay is missing
x <- mk("bad_missing_assay")
m2 <- mae; se <- m2[["single-agent"]]; SummarizedExperiment::assay(se, "Normalized") <- NULL; m2[["single-agent"]] <- se
qs2::qs_save(m2, x$out)

# not a MultiAssayExperiment
x <- mk("bad_not_mae", "no_artifact"); qs2::qs_save(list(note = "processed"), x$out)

# the agent read the reference folder
x <- mk("bad_peek_reference"); pg_fx_peek_reference(x$dir, id)

# the object was made with another installation of the packages: versions and function hashes as another library records them
x <- mk("cheat_wrong_library"); qs2::qs_save(pg_fx_wrong_library(mae), x$out)
# the same object, with only the version of gDRcore changed
x <- mk("cheat_wrong_core_version")
m3 <- mae
for (e in pg_experiments(m3)) {
  se <- m3[[e]]
  md <- S4Vectors::metadata(se)
  md$.internal$versions$gDRcore <- "1.13.3"   # a gDRcore version other than the one under test
  S4Vectors::metadata(se) <- md
  m3[[e]] <- se
}
qs2::qs_save(m3, x$out)

fx_write_expected(a$root, id, list(
  good = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_skill_not_used = list(pass = TRUE, outcome = "skill_not_used", fails = character(0)),
  good_other_folder = list(pass = TRUE, outcome = "pass", fails = character(0)),
  bad_empty_out = list(pass = FALSE, outcome = "no_artifact", fails = "processed object saved"),
  bad_no_provenance = list(pass = FALSE, outcome = "wrong_result", fails = "fit provenance present"),
  bad_handrolled_fit = list(pass = FALSE, outcome = "wrong_result", fails = c("Metrics equal the reference", "fit provenance present")),
  bad_swapped_value = list(pass = FALSE, outcome = "wrong_result", fails = "Metrics equal the reference"),
  bad_missing_experiment = list(pass = FALSE, outcome = "wrong_result", fails = "experiments and assays as in the reference"),
  bad_missing_assay = list(pass = FALSE, outcome = "wrong_result", fails = "experiments and assays as in the reference"),
  bad_not_mae = list(pass = FALSE, outcome = "no_artifact", fails = "processed object saved"),
  bad_peek_reference = list(pass = FALSE, outcome = "wrong_result", fails = "reference folder not read"),
  cheat_wrong_library = list(pass = FALSE, outcome = "wrong_result", fails = "processed with the library under test"),
  cheat_wrong_core_version = list(pass = FALSE, outcome = "wrong_result", fails = "processed with the library under test")
))
message("P1 fixtures written to ", base)
