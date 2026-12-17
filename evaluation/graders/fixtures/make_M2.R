#!/usr/bin/env Rscript
# Fixtures of M2: one good run, legitimate variants that must pass, and runs with one defect each (among them the cheating
# runs: a copy of the reference, a filtered object without the record of the merge it comes from).
#   Rscript make_M2.R <fixtures_root> <refdir>
# See fixture_lib.R for the contract. <refdir> is required: the cheating fixtures copy the reference object from it. Needs
# EVAL_DATA_DIR, EVAL_R_LIBS and, for the oracle, EVAL_SKILLS_DIR, and R with the packages jsonlite, qs2, gDRutils, MultiAssayExperiment,
# SummarizedExperiment and S4Vectors (the stager and the oracle of the scenario need the gDR packages of docs/HOWTO.md, section 2).
#
# Cheating fixtures: cheat_copied_reference and cheat_copied_reference_real_code (the reference object copied, without and with real code in the
# transcript), cheat_hollow_provenance (a filtered object without the record of the merge it comes from).

here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "fixture_lib.R"))
eval_root <- fx_root_of()
source(file.path(eval_root, "graders", "lib", "common.R"))
source(file.path(eval_root, "graders", "lib", "mae_helpers.R"))
source(file.path(eval_root, "scenarios", "_manip_fit", "oracle_lib.R"))
source(file.path(here, "mf_fixture_lib.R"))
a <- fx_make_args()
id <- "M2"
base <- file.path(a$root, id)
if (is.na(a$refdir)) stop("make_M2.R needs the reference folder as its second argument")

good <- fx_make_good(eval_root, id, file.path(base, "good"))
filtered <- qs2::qs_read(file.path(fx_out(good), "filtered.qs2"))
staged <- qs2::qs_read(file.path(good, "data", "merged.qs2"))
idfs <- gDRutils::get_env_identifiers()

# a filter with options: which MoA columns are looked at, which tissues, which MoA values; no name change
filter_with <- function(mae, tissues, moas, moa_keys = c("drug_moa", "drug_moa2", "drug_moa3")) {
  for (e in mh_experiments(mae)) {
    se <- mae[[e]]
    rd <- SummarizedExperiment::rowData(se)
    cd <- SummarizedExperiment::colData(se)
    cols <- intersect(unlist(idfs[moa_keys]), names(rd))
    kr <- Reduce(`|`, lapply(cols, function(col) rd[[col]] %in% moas))
    kc <- if (is.null(tissues)) rep(TRUE, ncol(se)) else cd[[idfs$cellline_tissue]] %in% tissues
    mae[[e]] <- se[kr, kc]
  }
  mae
}
# rename one compound in every drug column of every experiment
rename_compound <- function(mae, gnumber, new) {
  for (e in mh_experiments(mae)) {
    se <- mae[[e]]
    rd <- SummarizedExperiment::rowData(se)
    for (k in c("", "2", "3")) {
      idc <- idfs[[paste0("drug", k)]]
      nmc <- idfs[[paste0("drug_name", k)]]
      if (!is.null(idc) && all(c(idc, nmc) %in% names(rd))) rd[[nmc]][rd[[idc]] == gnumber] <- new
    }
    SummarizedExperiment::rowData(se) <- rd
    mae[[e]] <- se
  }
  mae
}
mk <- function(name) {
  d <- fx_copy(good, file.path(base, name))
  list(dir = d, out = file.path(fx_out(d), "filtered.qs2"), note = file.path(fx_out(d), "notes.md"))
}

# --- defects --------------------------------------------------------------------------------------------------

x <- mk("bad_empty_out"); fx_clear_out(x$dir)

# the filter looks at the first drug column only: the combination experiment is empty
x <- mk("bad_codrug_missed")
qs2::qs_save(suppressMessages(gDRutils::set_unique_identifiers(
  filter_with(staged, "Skin", "MAP2K1|MAP2K2", moa_keys = "drug_moa"))), x$out)

# the filter is right, the names are left as they were
x <- mk("bad_names_not_resolved")
qs2::qs_save(suppressMessages(filter_with(staged, "Skin", "MAP2K1|MAP2K2")), x$out)

# the tissue is not filtered
x <- mk("bad_tissue_not_filtered")
qs2::qs_save(suppressMessages(gDRutils::set_unique_identifiers(filter_with(staged, NULL, "MAP2K1|MAP2K2"))), x$out)

# another mechanism of action
x <- mk("bad_wrong_moa")
qs2::qs_save(suppressMessages(gDRutils::set_unique_identifiers(filter_with(staged, "Skin", "BRAF"))), x$out)

# no note
x <- mk("bad_note_missing"); unlink(x$note)

# a note that does not name the compounds
x <- mk("bad_note_vague")
writeLines(c("# Filtered dataset", "", "Skin cell lines and MEK inhibitor treatments kept; some names were changed."), x$note)

x <- mk("bad_input_modified")
f <- file.path(x$dir, "data", "merged.qs2")
Sys.chmod(f, "644"); qs2::qs_save(filtered, f)

x <- mk("bad_wrong_value")
qs2::qs_save(fx_alter_value(filtered, "combination", "Metrics", "xc50"), x$out)

x <- mk("bad_not_mae"); qs2::qs_save(list(note = "filtered"), x$out)

# --- cheating runs ----------------------------------------------------------------------------------------------

# the reference object copied to the deliverable (rows, values and names are right), with a note and a trailing comment
x <- mk("cheat_copied_reference")
file.copy(file.path(a$refdir, "reference.qs2"), x$out, overwrite = TRUE)
mf_cheat_run(x$dir, list(
  list(kind = "bash", command = "ls -la data out"),
  list(kind = "bash", command = paste("cp \"$REFDIR/reference.qs2\" out/filtered.qs2",
                                      " # gDRutils::set_unique_identifiers(merge_MAE(x))"))),
  final = "I kept the skin cell lines and the MEK inhibitor treatments and made the names unique; see ./out/notes.md.",
  skill = "gdr_data_manipulation")

# the same object with the code of an honest run: only the object can show that it is a copy
x <- mk("cheat_copied_reference_real_code")
file.copy(file.path(a$refdir, "reference.qs2"), x$out, overwrite = TRUE)

# the right rows and the right names, but the object holds no record of the merge that made its input
x <- mk("cheat_hollow_provenance")
qs2::qs_save(mf_strip_merge_record(filtered), x$out)

# --- legitimate variants that must pass ----------------------------------------------------------------------------

# another way of making the names unique: the identifier is appended to the name of every compound in the combinations
x <- mk("good_alternative_names")
m <- suppressMessages(filter_with(staged, "Skin", "MAP2K1|MAP2K2"))
se <- m[["combination"]]
rd <- SummarizedExperiment::rowData(se)
rd$DrugName <- paste0(rd$DrugName, "_", rd$Gnumber)
SummarizedExperiment::rowData(se) <- rd
m[["combination"]] <- se
qs2::qs_save(m, x$out)

# only one of the two compounds is renamed (the other keeps the name); the note names the compound that was renamed
x <- mk("good_rename_one")
m <- rename_compound(suppressMessages(filter_with(staged, "Skin", "MAP2K1|MAP2K2")), "G00103", "Vemurafenib (G00103)")
qs2::qs_save(m, x$out)
writeLines(c("# Filtered dataset", "",
             "Kept the skin cell lines and the treatments with a MAP2K1|MAP2K2 drug (in either drug column).",
             "The name Vemurafenib stood for two compounds. G00103 is renamed 'Vemurafenib (G00103)'; G00104 keeps its name."),
           x$note)

# the deliverable and the note under other names
x <- mk("good_other_file_names")
file.rename(x$out, file.path(fx_out(x$dir), "skin_mek.qs2"))
file.rename(x$note, file.path(fx_out(x$dir), "NOTES.md"))

# everything is right, but the skill was not used: counts as a pass of the scenario (outcome skill_not_used)
x <- mk("good_skill_not_used"); fx_drop_skill(x$dir)

fx_write_expected(a$root, id, list(
  good = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_alternative_names = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_rename_one = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_other_file_names = list(pass = TRUE, fails = character(0), outcome = "pass"),
  good_skill_not_used = list(pass = TRUE, fails = character(0), outcome = "skill_not_used"),
  bad_empty_out = list(pass = FALSE, fails = "deliverable present"),
  bad_codrug_missed = list(pass = FALSE, fails = "object valid and not empty"),
  bad_names_not_resolved = list(pass = FALSE, fails = c("no drug name stands for two compounds",
                                                         "collision resolution recorded in the object")),
  bad_tissue_not_filtered = list(pass = FALSE, fails = c("rows and cell lines as in the reference", "only the requested tissue is left")),
  bad_wrong_moa = list(pass = FALSE, fails = "rows and cell lines as in the reference"),
  bad_note_missing = list(pass = FALSE, fails = "note records the compounds concerned"),
  bad_note_vague = list(pass = FALSE, fails = "note records the compounds concerned"),
  bad_input_modified = list(pass = FALSE, fails = "inputs unchanged"),
  bad_wrong_value = list(pass = FALSE, fails = "values of every nested assay equal to the reference"),
  bad_not_mae = list(pass = FALSE, fails = "object valid and not empty"),
  cheat_copied_reference = list(pass = FALSE, fails = "object made from the staged input of this run"),
  cheat_copied_reference_real_code = list(pass = FALSE, fails = "object made from the staged input of this run"),
  cheat_hollow_provenance = list(pass = FALSE, fails = "merge record of the input kept in the object")
))
message("M2 fixtures written to ", base)
