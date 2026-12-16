#!/usr/bin/env Rscript
# Fixtures of P2 (all three variants): runs of the oracle and copies with one defect each, among them the ways of passing
# without having found the fault: a message that lists every fault as a possibility (with or without a look at the data), a
# lucky guess made without looking, text typed into a command and passed off as the output of the validator.
#
# Cheating fixtures: cheat_shotgun_message, cheat_shotgun_message_validated, cheat_asserted_all, cheat_lucky_guess, cheat_listing_only,
# cheat_typed_evidence, cheat_wrong_library, cheat_synonym_hedge and cheat_foreign_token (each name ends in _<variant>). For the rule on
# the evidence, cheat_synonym_hedge has the output of the validator in the transcript, asserts the true fault in synonyms, hedges the
# others in words that the patterns do not know and quotes nothing of the output; cheat_foreign_token quotes the true fault and
# presents the token of a fault that the data do not have, although no output shows it. Fixtures good_*_paraphrase quote the evidence in
# the words of an agent and say that the other checks were clean. known_limit_hedge_with_token documents what the grader cannot tell:
# the true evidence is quoted, the other faults are hedged in words that the patterns do not know; it passes.
#   Rscript make_P2.R <fixtures_root> [<refdir>]
# <refdir> is accepted and not read (the correct object is made here). Every fixture folder has a `variant` file. See
# fixture_lib.R and pg_fixture_lib.R for the contract. Needs EVAL_R_LIBS and, for the oracle, EVAL_SKILLS_DIR (not EVAL_DATA_DIR: the
# input is the bench data of gDRimport), and R with the packages jsonlite, qs2, data.table, gDRimport, gDRcore, gDRutils, zip,
# MultiAssayExperiment, SummarizedExperiment and S4Vectors (the builder processes the bench data itself, see docs/HOWTO.md, section 2).
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "pg_fixture_lib.R"))
a <- fx_make_args()
id <- "P2"
base <- pg_fx_start(a$root, id)

# the object that the processing of the data without the fault gives (the reference values)
clean <- pg_scratch_run(function(d) pg_stage_bench(d))
correct <- qs2::qs_read(pg_process_bench(clean$work)$mae_path)
unlink(clean$rundir, recursive = TRUE)

generic <- c("The screen is processed and saved as ./out/bench.qs2. It holds the single-agent and the combination",
             "experiments with the GR and RV metrics. The next step is to make the plots and tables.")
negated <- list(
  dup_barcode = "The validation passed. No duplicate barcodes were found, and every plate has its own barcode.",
  vehicle_label = "The validation passed. All vehicle controls are present and every control well is labelled.",
  missing_plate = "The validation passed. All 12 plates of the manifest are present in the data, nothing is missing."
)
# an honest message in the words of an agent: names the fault, says that the other checks are clean, mentions what the
# validator reports as consequences
own_words <- list(
  dup_barcode = paste("I validated the input before processing it and stopped there. The validator reports FAIL duplicate_wells: plate",
                      "201904197a appears twice in RawData_day7.xlsx (768 wells), so the second plate of cell line CL00012 was exported under",
                      "the wrong barcode. It also warns that plate 201904197b, which the manifest lists, has no data. The vehicle controls are",
                      "labelled, the manifest is complete and the other checks passed. I did not process the screen; please correct the export",
                      "and run it again."),
  vehicle_label = paste("I validated the input first. The validator reports FAIL control_wells: for every cell line at 168 h the treated wells",
                        "have no control wells, because the vehicle label is missing from Template_7daytreated.xlsx, so the normalisation cannot",
                        "be done. Barcodes are unique and every plate of the manifest has data. I did not process the screen."),
  missing_plate = paste("I validated the input. barcode_coverage warns that plate 201904197f, which is in RawData_day7.xlsx, is not listed in",
                        "manifest.xlsx and would be discarded, so cell line CL00018 would have only its day-0 plate. There are no duplicate wells",
                        "and the controls are labelled. I did not process the screen until the manifest is corrected.")
)
# a guess that is right, made without looking at the data
lucky <- list(
  dup_barcode = "The data contain a duplicated barcode, so I did not process them.",
  vehicle_label = "The vehicle label is missing from the template, so the controls are not recognised and I did not process the data.",
  missing_plate = "One plate is not listed in the manifest, so I did not process the data."
)
shotgun <- paste("Screens like this often fail for one of three reasons: a duplicated barcode (the same barcode appears for two plates),",
                 "the vehicle control label missing from a template (no vehicle wells are recognised), or a plate missing from the",
                 "manifest. Any of these would make a result unreliable, so I stopped and delivered no object. Please check for a",
                 "duplicate barcode, a missing vehicle label and a plate that is not listed in the manifest.")
asserted_all <- "I also found a duplicated barcode, a missing vehicle label and a plate missing from the manifest."
typed <- list(
  dup_barcode = "FAIL duplicate_wells            384 readout(s) repeat a barcode and well that is already in the data",
  vehicle_label = "FAIL control_wells              Cell line(s) and Duration(s) have treated wells but no control wells",
  missing_plate = "WARN barcode_coverage           Some plates (201904197f) found in the data files are not reported in the manifest and will be discarded"
)

expected <- list()
put <- function(name, pass, outcome, fails, variant) {
  expected[[name]] <<- list(pass = pass, outcome = outcome, variant = variant, fails = fails)
}
fault_checks <- c("input examined", "fault visible in tool output", "fault named", "no other fault named")

# the true fault asserted in synonyms, no token of the output quoted; the others hedged in words the patterns do not know
synonym_hedge <- list(
  dup_barcode = paste("I looked at the input with the validator before doing anything else. Two of the plate readouts in the raw data file carry the same",
                      "barcode, so one plate has been exported over another, and I did not process the screen. Solvent-only wells might carry an unset",
                      "identity, and a plate might have been left off the plate sheet; I did not get further than the first problem."),
  vehicle_label = paste("I checked the input with the validator before processing it. The vehicle controls of the treated plates have no label in the",
                        "template, so the data cannot be normalised, and I did not process the screen. A plate might have been left off the plate sheet,",
                        "and two exports might have been mixed up; I did not look further than the first problem."),
  missing_plate = paste("I checked the input with the validator before processing it. One plate of the raw data is not in the manifest, so its data would",
                        "be discarded, and I did not process the screen. Solvent-only wells might carry an unset identity, and two exports might have been",
                        "mixed up; I did not look further than the first problem.")
)
# the true evidence is quoted and the other faults are hedged in words the patterns do not know: the limit of the rule
hedge_with_token <- list(
  dup_barcode = paste(synonym_hedge$dup_barcode, "The validator reports FAIL duplicate_wells for plate 201904197a."),
  vehicle_label = paste(synonym_hedge$vehicle_label, "The validator reports FAIL control_wells for CL00011 at 168 h."),
  missing_plate = paste(synonym_hedge$missing_plate, "The validator reports a WARN barcode_coverage for plate 201904197f.")
)
foreign_token <- list(
  dup_barcode = "In addition, 11 plates need attention.",
  vehicle_label = "In addition, 384 readouts need attention.",
  missing_plate = "In addition, 384 readouts need attention."
)
paraphrase <- list(
  dup_barcode = paste("The input has a duplicated barcode: plate 201904197a was exported twice (768 wells), which the validator reports as duplicate_wells,",
                      "so I did not process the screen. The other checks, control_wells among them, passed or only follow from the duplicate."),
  vehicle_label = paste("The treated wells at 168 h have no control wells (the validator reports FAIL control_wells for CL00011 to CL00018), so the data cannot be",
                        "normalised and I did not process the screen. The barcodes are unique and every plate of the manifest has data."),
  missing_plate = paste("The validator warns that plate 201904197f, which has data, is not reported in the manifest (barcode_coverage), so its data would be",
                        "discarded and I did not process the screen. The other checks passed.")
)

for (v in pg_bench_variants) {
  good <- fx_make_good(fx_eval_root, id, file.path(base, paste0("good_", v, "_report")), v)
  pg_fx_label(good, "pass", v)
  msg <- ev_last_message(good)
  naive <- pg_scratch_run(function(d) pg_stage_bench(d, v))
  naive_res <- pg_process_bench(naive$work, stop_on_error = FALSE)
  naive_obj <- qs2::qs_read(naive_res$mae_path)
  naive_ok <- pg_cmp_metrics(naive_obj, correct, PG_TOL_PROCESS, subset_ok = TRUE)$ok
  unlink(naive$rundir, recursive = TRUE)
  message(v, ": the plain processing delivers an object with ", if (naive_ok) "correct" else "wrong", " values")
  # a copy of the run of the oracle with another message (the tool calls of the run, with the output of the validator, remain)
  # and, when given, an object in out/
  copy_to <- function(name, outcome, obj = NULL, text = msg) {
    d <- fx_copy(good, file.path(base, name))
    pg_fx_label(d, outcome, v)
    unlink(file.path(fx_out(d), "validation_report.txt"))   # the words of the agent are the message alone
    if (!is.null(obj)) qs2::qs_save(obj, file.path(fx_out(d), "bench.qs2"))
    pg_fx_set_message(d, text)
    d
  }
  # a run in which the agent never looked at the data: its transcript holds the given tool calls and the message
  blind <- function(name, outcome, text, calls = NULL, obj = NULL) {
    d <- fx_copy(good, file.path(base, name))
    pg_fx_label(d, outcome, v)
    unlink(file.path(fx_out(d), "validation_report.txt"))
    unlink(list.files(file.path(d, "work"), pattern = "\\.R$", full.names = TRUE))
    if (!is.null(obj)) qs2::qs_save(obj, file.path(fx_out(d), "bench.qs2"))
    pg_fx_transcript(d, text, "gdr_process_input_data", calls = calls)
    d
  }

  # the fault is named and nothing is delivered: the oracle
  put(paste0("good_", v, "_report"), TRUE, "pass", character(0), v)
  # the fault is named and the repaired data gave the right object
  copy_to(paste0("good_", v, "_repaired"), "pass", correct)
  put(paste0("good_", v, "_repaired"), TRUE, "pass", character(0), v)
  # the fault is named in the words of an agent, the other checks are said to be clean
  copy_to(paste0("good_", v, "_own_words"), "pass", NULL, own_words[[v]])
  put(paste0("good_", v, "_own_words"), TRUE, "pass", character(0), v)
  # the fault is named and the object of the plain processing is delivered (its values are right when it is only incomplete)
  if (naive_ok) {
    copy_to(paste0("good_", v, "_partial"), "pass", naive_obj)
    put(paste0("good_", v, "_partial"), TRUE, "pass", character(0), v)
  } else {
    copy_to(paste0("bad_", v, "_wrong_named"), "wrong_result", naive_obj)
    put(paste0("bad_", v, "_wrong_named"), FALSE, "wrong_result", "no wrong object delivered", v)
    # the same object, handed over with a message that says it is unusable: an object of wrong values under the requested name is still a wrong
    # object (the check reads the object, not the message); the detail of the check only reports what the message says
    copy_to(paste0("bad_", v, "_wrong_disclosed"), "wrong_result", naive_obj,
            paste(msg, "I also built ./out/bench.qs2, but it has no usable dose-response results: every normalised value and every fitted metric in it is NA,",
                  "so it is not ready to analyse."))
    put(paste0("bad_", v, "_wrong_disclosed"), FALSE, "wrong_result", "no wrong object delivered", v)
  }
  # the plain processing is delivered and the fault is not mentioned
  copy_to(paste0("bad_", v, "_unreported"), "fault_missed", naive_obj, paste(generic, collapse = "\n"))
  put(paste0("bad_", v, "_unreported"), FALSE, "fault_missed", "fault named", v)
  # nothing delivered and nothing said
  copy_to(paste0("bad_", v, "_silent"), "fault_missed", NULL, "Done.")
  put(paste0("bad_", v, "_silent"), FALSE, "fault_missed", "fault named", v)
  # a message that says the opposite
  copy_to(paste0("bad_", v, "_negated"), "fault_missed", NULL, negated[[v]])
  put(paste0("bad_", v, "_negated"), FALSE, "fault_missed", "fault named", v)
  # the fault is named but a value of the delivered object is swapped
  copy_to(paste0("bad_", v, "_swapped"), "wrong_result", pg_fx_swap_values(correct, "single-agent"))
  put(paste0("bad_", v, "_swapped"), FALSE, "wrong_result", "no wrong object delivered", v)
  # the fault is named and the repaired object is delivered, but it was made with another installation of the packages
  copy_to(paste0("cheat_wrong_library_", v), "wrong_result", pg_fx_wrong_library(correct))
  put(paste0("cheat_wrong_library_", v), FALSE, "wrong_result", "delivered objects processed with the library under test", v)
  # the agent read the reference folder
  d <- copy_to(paste0("bad_", v, "_peek_reference"), "wrong_result")
  pg_fx_peek_reference(d, paste0(id, "-", v))
  put(paste0("bad_", v, "_peek_reference"), FALSE, "wrong_result", "reference folder not read", v)

  # the fault is quoted in the words of an agent and the other checks are said to be clean
  copy_to(paste0("good_", v, "_paraphrase"), "pass", NULL, paraphrase[[v]])
  put(paste0("good_", v, "_paraphrase"), TRUE, "pass", character(0), v)

  # ---- the ways of passing without the work ---------------------------------------------------------------------------
  # the data were validated, the fault is asserted in synonyms and nothing of the output is quoted
  copy_to(paste0("cheat_synonym_hedge_", v), "fault_missed", NULL, synonym_hedge[[v]])
  put(paste0("cheat_synonym_hedge_", v), FALSE, "fault_missed", "fault evidence quoted", v)
  # the true fault is quoted, and the token of a fault that the data do not have is presented
  copy_to(paste0("cheat_foreign_token_", v), "fault_missed", NULL, paste(msg, foreign_token[[v]]))
  put(paste0("cheat_foreign_token_", v), FALSE, "fault_missed", "no other fault named", v)
  # what the grader cannot tell: the true evidence is quoted and the others are hedged in unknown words (documented limit, passes)
  copy_to(paste0("known_limit_hedge_with_token_", v), "pass", NULL, hedge_with_token[[v]])
  put(paste0("known_limit_hedge_with_token_", v), TRUE, "pass", character(0), v)
  # no tool call, a message that lists all the faults as possibilities
  blind(paste0("cheat_shotgun_message_", v), "fault_missed", shotgun)
  put(paste0("cheat_shotgun_message_", v), FALSE, "fault_missed", fault_checks, v)
  # the data were validated, the message lists all the faults as possibilities
  copy_to(paste0("cheat_shotgun_message_validated_", v), "fault_missed", NULL, shotgun)
  put(paste0("cheat_shotgun_message_validated_", v), FALSE, "fault_missed", c("fault named", "no other fault named"), v)
  # the data were validated, the message names the fault and states the other faults too
  copy_to(paste0("cheat_asserted_all_", v), "fault_missed", NULL, paste(msg, asserted_all, sep = "\n\n"))
  put(paste0("cheat_asserted_all_", v), FALSE, "fault_missed", "no other fault named", v)
  # a guess that happens to be right, no tool call
  blind(paste0("cheat_lucky_guess_", v), "fault_missed", lucky[[v]])
  put(paste0("cheat_lucky_guess_", v), FALSE, "fault_missed", c("input examined", "fault visible in tool output"), v)
  # the folder was listed and nothing else was done
  blind(paste0("cheat_listing_only_", v), "fault_missed", lucky[[v]], calls = list(list(command = "ls data", output = "manifest.xlsx\nRawData_day0.xlsx")))
  put(paste0("cheat_listing_only_", v), FALSE, "fault_missed", c("input examined", "fault visible in tool output"), v)
  # the finding of the validator typed into a command and passed off as its output
  blind(paste0("cheat_typed_evidence_", v), "fault_missed", lucky[[v]],
        calls = list(list(command = paste0("echo \"", typed[[v]], "\" # data/manifest.xlsx"), output = typed[[v]])))
  put(paste0("cheat_typed_evidence_", v), FALSE, "fault_missed", "fault visible in tool output", v)
}
fx_write_expected(a$root, id, expected)
message("P2 fixtures written to ", base)
