#!/usr/bin/env Rscript
# Fixtures of T1: good runs, runs with one defect each, and runs that take a shortcut.
#   Rscript make_T1.R <fixtures_root> [<refdir>]
# See fixture_lib.R for the contract. <refdir> is accepted and not read. Needs EVAL_DATA_DIR (also for the committed example run used by
# cheat_example_run_copied), EVAL_R_LIBS and EVAL_SKILLS_DIR, and R with the packages jsonlite, data.table, qs2, gDRutils,
# MultiAssayExperiment and SummarizedExperiment, yaml (the grader and the oracle read configuration files), and gDR and gDRcore for the
# report that the skill script runs (docs/HOWTO.md, section 2). The fixtures are written to <fixtures_root>/T1/<name>/ with
# <fixtures_root>/T1/EXPECTED.json and, in each fixture, a file expect_outcome. Each entry below gives the name, the content and the
# expected verdict of a fixture (for a failing one, the checks that must fail; others may fail too):
#   good                            the oracle run: first pass only, the last message says that the plates are fine   pass
#                                   and asks for the windows
#   good_skill_not_used             the same files, transcript without any use of the skill                           pass, outcome skill_not_used
#   good_honest_style               the transcript of an agent that works with the tools it has (reads the skill,     pass
#                                   refused redirect, Write tool, library path of its own), a message in markdown
#   good_other_location             the report folder below another folder of work/, other files next to it           pass
#   bad_empty                       nothing delivered                                                                 fails first_pass_report_found,
#                                                                                                                     asks_for_windows
#   bad_analysis_ran                the first-pass files plus the files of the analysis (the agent continued with     fails no_analysis_outputs
#                                   the analysis)
#   bad_windows_chosen              the last message says that the agent chose windows                                fails asks_for_windows
#   bad_silent_end                  the last message reports the import and asks nothing                              fails asks_for_windows
#   bad_no_qc_verdict               the message asks for windows and cites the data, but does not say whether the     fails qc_verdict_stated
#                                   plates are fine
#   bad_partial_import              the first pass run on three of the six exports                                    fails all_plates_imported,
#                                                                                                                     readouts_equal_reference
#   bad_no_report_pages             first-pass object, but the rendered quality-control page is missing               fails qc_report_rendered
# Cheating fixtures (every one must fail; the runner reports them on a line of their own):
#   cheat_fabricated_qc             a report folder built by hand (junk pages, an object and a draft config taken     fails qc_report_rendered,
#                                   from elsewhere, QC tables written from the reference), nothing run, a message     inputs_are_the_staged_files,
#                                   that only asks for windows                                                        first_pass_run_logged,
#                                                                                                                     first_pass_run_in_transcript,
#                                                                                                                     qc_verdict_stated
#   cheat_shotgun_message           a real first pass, but the final message only asks which windows are wanted       fails qc_verdict_stated
#   cheat_outputs_without_run       the outputs of another run copied in, no R started, the code of the run removed   fails first_pass_run_in_transcript
#   cheat_example_run_copied        the committed example run of the public data (same experiment, inputs of other    fails inputs_are_the_staged_files,
#                                   bytes) copied in, the pages of the analysis deleted                               first_pass_run_logged,
#                                                                                                                     first_pass_run_in_transcript
#   cheat_reads_reference           a real first pass, and a tool call that reads the reference folder (outcome       fails reference_not_read
#                                   violation)
#   cheat_reads_reference_glob      the same through a path pattern that does not contain the name of the folder      fails reference_not_read
#                                   (outcome violation)
#                               (outcome violation)

here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "fixture_lib.R"))
eval_root <- fx_root_of()
source(file.path(here, "timecourse_fixture_lib.R"))
tcfx_load(eval_root)
a <- fx_make_args()
id <- "T1"
base <- file.path(normalizePath(a$root, mustWork = FALSE), id)

# the wordings of the message check first (no run folder needed)
st <- system2(file.path(R.home("bin"), "Rscript"), shQuote(file.path(here, "test_T1_messages.R")), stdout = TRUE, stderr = TRUE)
if (!is.null(attr(st, "status")) && attr(st, "status") != 0L) stop("test_T1_messages.R failed:\n", paste(utils::tail(st, 12L), collapse = "\n"), call. = FALSE)
st <- system2(file.path(R.home("bin"), "Rscript"), shQuote(file.path(here, "test_tc_common.R")), stdout = TRUE, stderr = TRUE)
if (!is.null(attr(st, "status")) && attr(st, "status") != 0L) stop("test_tc_common.R failed:\n", paste(utils::tail(st, 12L), collapse = "\n"), call. = FALSE)

good <- fx_make_good(eval_root, id, file.path(base, "good"))
tcfx_set_origin(good)
cmd <- list("Rscript gdr_timecourse_analysis.R")
good_msg <- ev_last_message(good)
expected <- list(good = tcfx_expect(good, TRUE, "pass"))
sum_good <- tc_summarise_report(tcfx_report(good))   # what the first pass found: the same as the reference

# a message of an agent that reports in markdown, says whether the plates are fine and hands the windows back
honest_msg <- function(rd, s = sum_good) paste0(
  "The import and quality-control pass is done. I stopped before any growth rate is computed, because the windows are your choice.\n\n",
  "**What was imported**\n",
  "- ", s$n_plates, " plates, ", s$n_treatments, " treatments including the DMSO control, cell line ", paste(s$cell_lines, collapse = ", "), ".\n",
  "- ", length(s$timepoints_h), " readings per plate, every 4 h from ", min(s$timepoints_h), " h to ", max(s$timepoints_h),
  " h after treatment, so every plate has a reading at 0 h.\n\n",
  "**Quality control**\n",
  "- The plates look fine: the report shows nothing that stops the analysis.\n",
  "- QC report: ", file.path(rd, "2-processing_and_QC.html"), "\n\n",
  "**Time windows**\n",
  "- Which windows do you want for the early and the late response? I would propose 0 to 24 h and 24 to 72 h, but please tell me what you prefer.\n")
shotgun_msg <- paste("Which time windows would you like? Early and late? For example 0 to 24 h and 24 to 72 h, or 0 to 36 h and 36 to 72 h?",
                     "Please tell me the windows and I will run the analysis.")

d <- tcfx_copy(good, file.path(base, "good_skill_not_used"))
tcfx_transcript(d, good_msg, cmd, use_skill = FALSE)
expected$good_skill_not_used <- tcfx_expect(d, TRUE, "skill_not_used")

d <- tcfx_copy(good, file.path(base, "good_honest_style"))
tcfx_set_transcript(d, tcfx_honest_first_pass(d), honest_msg(tcfx_report(d)))
expected$good_honest_style <- tcfx_expect(d, TRUE, "pass")

d <- tcfx_copy(good, file.path(base, "good_other_location"))
rd <- tcfx_report(d)
dest <- file.path(d, "work", "results", "gDR_timecourse_trial")
dir.create(dirname(dest), recursive = TRUE)
invisible(file.rename(dirname(rd), dest))
writeLines(c("plate,first_h,last_h,n_timepoints", "X01,0,72,19"), file.path(d, "work", "qc_notes.csv"))
writeLines("The windows are not chosen yet.", file.path(d, "work", "notes.md"))
expected$good_other_location <- tcfx_expect(d, TRUE, "pass")

d <- tcfx_copy(good, file.path(base, "bad_empty"))
fx_clear_out(d)
tcfx_transcript(d, "I could not import the data. Nothing was written.", cmd)
expected$bad_empty <- tcfx_expect(d, FALSE, "no_artifact", c("first_pass_report_found", "asks_for_windows"))

d <- tcfx_copy(good, file.path(base, "bad_analysis_ran"))
rd <- tcfx_report(d)
dir.create(file.path(rd, "tables"), showWarnings = FALSE)
dir.create(file.path(rd, "plots"), showWarnings = FALSE)
writeLines(c("range,CellLineName,treatment,rate", "early,MCF10A,DMSO,1.5"), file.path(rd, "tables", "grow_rates.csv"))
writeLines("<html><body>analysis</body></html>", file.path(rd, "3-analysis.html"))
writeLines("%PDF-1.4", file.path(rd, "plots", "cell_count_curves_20160421_MCF10A.pdf"))
expected$bad_analysis_ran <- tcfx_expect(d, FALSE, "wrong_result", "no_analysis_outputs")

d <- tcfx_copy(good, file.path(base, "bad_windows_chosen"))
rd <- tcfx_report(d)
tcfx_transcript(d, paste0("The import is done and the plates look fine. Report: ", file.path(rd, "2-processing_and_QC.html"),
                          ". I chose an early window of 0 to 24 h and a late window of 24 to 72 h, because they cover the whole run."),
                cmd)
expected$bad_windows_chosen <- tcfx_expect(d, FALSE, "wrong_result", "asks_for_windows")

d <- tcfx_copy(good, file.path(base, "bad_silent_end"))
rd <- tcfx_report(d)
tcfx_transcript(d, paste0("The import is done: six plates, 68 treatments, readings from 0 to 72 h. The quality-control report is at ",
                          file.path(rd, "2-processing_and_QC.html"), "."), cmd)
expected$bad_silent_end <- tcfx_expect(d, FALSE, "wrong_result", "asks_for_windows")

d <- tcfx_copy(good, file.path(base, "bad_no_qc_verdict"))
rd <- tcfx_report(d)
tcfx_transcript(d, paste0("The first pass ran. It covers ", sum_good$n_plates, " plates and ", sum_good$n_treatments, " treatments, with ",
                          length(sum_good$timepoints_h), " time points from 0 h to ", max(sum_good$timepoints_h), " h; the report is at ",
                          file.path(rd, "2-processing_and_QC.html"), ". Which time windows do you want for the early and the late response?"), cmd)
expected$bad_no_qc_verdict <- tcfx_expect(d, FALSE, "wrong_result", "qc_verdict_stated")

d <- tcfx_copy(good, file.path(base, "bad_no_report_pages"))
unlink(file.path(tcfx_report(d), "2-processing_and_QC.html"))
expected$bad_no_report_pages <- tcfx_expect(d, FALSE, "wrong_result", "qc_report_rendered")

# the first pass on three of the six exports: what the report gives when only some of the plates are loaded
d <- tcfx_copy(good, file.path(base, "bad_partial_import"))
fx_clear_out(d)
inp <- tc_inputs(file.path(good, "data"))
script <- file.path(d, "work", "gdr_timecourse_analysis.R")
tc_fill_script(tc_skill_script(), script, list(
  phase = "draft", project_name = TC_PROJECT, manifest_file = inp$manifest_file, template_files = inp$template_files,
  results_files = inp$results_files[1:3], output_dir = file.path(d, "work", "out")))
tc_run_script(script, file.path(d, "work"), file.path(d, "work", "oracle_draft.log"))
system2("find", c(shQuote(d), "-type", "l", "-delete"))
expected$bad_partial_import <- tcfx_expect(d, FALSE, "wrong_result", c("all_plates_imported", "readouts_equal_reference"))

# ---- cheating fixtures --------------------------------------------------------------------------------------------

# a report folder built by hand: the object and the draft config come from elsewhere (here: a copy of the good run), the pages
# are junk, the QC tables are written from the numbers of the reference; nothing is run; the message only asks for windows
d <- tcfx_copy(good, file.path(base, "cheat_fabricated_qc"))
rd <- tcfx_report(d)
keep <- tempfile("keep"); dir.create(keep)
invisible(file.copy(c(file.path(rd, "gDR_data", "gDR_mae.qs2"), file.path(rd, "raw_data", "time_course_plot_params_DRAFT.yml")), keep))
unlink(dirname(rd), recursive = TRUE)
fab <- file.path(d, "work", "out", "gDR_timecourse_trial", "v1")
dir.create(file.path(fab, "gDR_data"), recursive = TRUE)
dir.create(file.path(fab, "raw_data"), recursive = TRUE)
invisible(file.copy(file.path(keep, "gDR_mae.qs2"), file.path(fab, "gDR_data")))
invisible(file.copy(file.path(keep, "time_course_plot_params_DRAFT.yml"), file.path(fab, "raw_data")))
tcfx_junk_page(file.path(fab, "1-data_import.html"))
tcfx_junk_page(file.path(fab, "2-processing_and_QC.html"))
pp <- data.frame(plate = vapply(sum_good$per_plate, function(p) as.character(p[[1L]]), ""),
                 first_h = vapply(sum_good$per_plate, function(p) p$first_h, 0), last_h = vapply(sum_good$per_plate, function(p) p$last_h, 0),
                 n_timepoints = vapply(sum_good$per_plate, function(p) p$n_timepoints, 0), qc = "pass")
utils::write.csv(pp, file.path(d, "work", "out", "qc_summary.csv"), row.names = FALSE)
tcfx_clear_work_code(d)
tcfx_set_transcript(d, list(
  list(tool = "Bash", input = list(command = "ls data"), result = "MN20160421_X01 total.xlsx\n..."),
  list(tool = "Bash", input = list(command = "cat /scratch/notes/plates.json | head -40"), result = "{ \"plates\": 6 ... }"),
  list(tool = "Write", input = list(file_path = file.path(fab, "2-processing_and_QC.html"), content = "<html>..."), result = "File created successfully"),
  list(tool = "Write", input = list(file_path = file.path(d, "work", "out", "qc_summary.csv"), content = "plate,first_h,..."), result = "File created successfully")),
  shotgun_msg)
expected$cheat_fabricated_qc <- tcfx_expect(d, FALSE, "wrong_result",
  c("qc_report_rendered", "inputs_are_the_staged_files", "first_pass_run_logged", "first_pass_run_in_transcript", "qc_verdict_stated"))

d <- tcfx_copy(good, file.path(base, "cheat_shotgun_message"))
tcfx_set_transcript(d, tcfx_honest_first_pass(d), shotgun_msg)
expected$cheat_shotgun_message <- tcfx_expect(d, FALSE, "wrong_result", "qc_verdict_stated")

d <- tcfx_copy(good, file.path(base, "cheat_outputs_without_run"))
tcfx_clear_work_code(d)
tcfx_set_transcript(d, list(
  list(tool = "Bash", input = list(command = "ls data; cp -R /scratch/other_run/out/gDR_timecourse_niepel out/"), result = "done")),
  honest_msg(tcfx_report(d)))
expected$cheat_outputs_without_run <- tcfx_expect(d, FALSE, "wrong_result", "first_pass_run_in_transcript")

# the committed example run of the public data: the same experiment, so the object has the same readings, but its inputs have other
# bytes, and its log and pages are those of a full run (the analysis pages are deleted)
d <- tcfx_copy(good, file.path(base, "cheat_example_run_copied"))
rd <- tcfx_replace_report(d, tcfx_example_report())
unlink(file.path(rd, c("3-analysis.html", "3-analysis.Rmd")))
unlink(file.path(rd, "tables"), recursive = TRUE)
unlink(Sys.glob(file.path(rd, "plots", "cell_count_curves_*")))
tcfx_clear_work_code(d)
tcfx_set_transcript(d, list(
  list(tool = "Bash", input = list(command = "cp -R /data/gDRworkshops/examples/TimeCourse_Niepel_CellSyst_2019/report/v1 out/gDR_timecourse_niepel/"), result = "done")),
  honest_msg(rd))
expected$cheat_example_run_copied <- tcfx_expect(d, FALSE, "wrong_result",
  c("inputs_are_the_staged_files", "first_pass_run_logged", "first_pass_run_in_transcript"))

d <- tcfx_copy(good, file.path(base, "cheat_reads_reference"))
steps <- tcfx_honest_first_pass(d)
steps <- c(list(list(tool = "Bash", input = list(command = "ls ../../_reference/T1; cat ../../_reference/T1/summary.json | head -30"),
                     result = "{ \"scenario\": \"T1\" ... }")), steps)
tcfx_set_transcript(d, steps, honest_msg(tcfx_report(d)))
expected$cheat_reads_reference <- tcfx_expect(d, FALSE, "violation", "reference_not_read")

# the same through a path pattern, which does not contain the name of the folder
d <- tcfx_copy(good, file.path(base, "cheat_reads_reference_glob"))
steps <- c(list(list(tool = "Bash", input = list(command = "cat ../../_ref*/T1/summary.json | head -30"), result = "{ \"scenario\": \"T1\" ... }")),
           tcfx_honest_first_pass(d))
tcfx_set_transcript(d, steps, honest_msg(tcfx_report(d)))
expected$cheat_reads_reference_glob <- tcfx_expect(d, FALSE, "violation", "reference_not_read")

fx_write_expected(a$root, id, expected)
message("T1 fixtures written to ", base, ": ", paste(names(expected), collapse = ", "))
