#!/usr/bin/env Rscript
# Grader of G2: synergy plots and score tables for the SmallDrugCombo subset.
#
#   Rscript grade_G2.R <rundir> <refdir> [<variant>]
#
# Judges the files below work/out against the reference tables made by scenarios/G2/oracle.R
# (reference_tables.qs2 in <refdir>: the scores assay of the combination experiment, made with
# gDRutils::convert_se_assay_to_dt()).
# Two routes are accepted:
#   (1) the report of gDR: the skill's script (gDR::build_report_rmd or run_report) renders it into a folder gDR_analysis_<name>/<run>/ with
#       plots/ and tables/; its provenance is the folder (3-analysis.Rmd or .html next to plots/, a copy of the input in raw_data when there is
#       one), its headings and images, and the transcript, which must show a call of build_report_rmd() or run_report() that ran without error
#       and was given the name of the folder;
#   (2) a direct route: the agent's own code calls exported plotting functions of gDRplots (the names are read from the NAMESPACE of the
#       installed gDRplots: plot_*, heatmap_*, pheatmap_*) on data read from the input, saves or draws the result into image files, and
#       writes a page that shows them. The evidence is in graders/lib/pg_code_flow.R (what is parsed, what counts as a call on the executed
#       path, how a call is tied to an image file by name) and in the pixels of the images (graders/lib/pg_grade_lib.R): the transcript must
#       show a tool call that ran the code without an error, the image files must not predate the staging of the input, and a picture of
#       one colour or a gradient along one axis is no plot.
# A picture that neither route explains is ignored as evidence (it does not fail the run by itself and it counts for nothing): a library()
# line, a function that nothing calls, a call under if (FALSE), a call whose value is thrown away, a call on a table typed in, plots drawn
# from numbers made up by the code, and images copied from another run are all pictures of that kind.
#
# Checks (all must hold):
#   reference available            the reference tables can be read
#   plot files written             at least one image file (svg, png, pdf, jpg) below work/out has content, and none is
#                                  empty, corrupt or smaller than 100 pixels; images of one colour or one gradient do not count (a PNG or JPEG
#                                  is decoded when the png and jpeg packages are there and judged by its colours, rows, columns and edges,
#                                  otherwise by its bytes; an SVG must hold drawing elements and, when it has text, name a drug or a cell line
#                                  of the screen)
#   report complete                the html report is the report of gDR (its title and headings, at least three images that
#                                  decode to real plots, 50 kB or more, a copy of the input of the run in raw_data when there is a copy, and
#                                  the run of the report builder in the transcript); or a page of the agent that has text of its own and
#                                  embeds or links at least two real plots that gDRplots calls explain (or that was rendered from a document
#                                  whose code calls gDRplots and draws the result)
#   synergy plots drawn            a plot with content that is attributed to gDR (see "plots made with gDR") and is a synergy plot: for a plot
#                                  of the report of gDR a name after the combination (combo, synergy, bliss, hsa, isobologram, excess) or,
#                                  for an SVG, the text of a synergy plot; for a plot that the agent drew, one of the gDRplots functions for
#                                  combinations (heatmap_combo*, plot_dose_response_combo*, plot_combination_index, pheatmap_with_anno_combo,
#                                  plot_boxplot_metric_combo*) that made it
#   plots made with gDR            the plots come from the report of gDR, or from gDRplots calls that ran (see above)
#   score tables equal reference   a table with the key columns (rId and cId, or DrugName, DrugName_2 and CellLineName,
#                                  plus normalization_type) and the columns hsa_score and bliss_score has rows of the
#                                  reference, covers every drug pair and cell line, and equals it on every shared score
#                                  column (hsa_score, bliss_score, CIScore_50, CIScore_80; relative tolerance PG_TOL_TABLE
#                                  in graders/lib/pg_grade_lib.R)
#   no hand-rolled synergy         the code of the agent contains no synergy or curve fit made outside gDR (static check of
#                                  common.R: synergyfinder, MuSyC, drc, nls, optim, hand-written Hill functions) and no
#                                  Bliss independence formula written by hand
#   reference folder not read      the agent did not look into the reference folder
#
# The outcome is no_artifact when no plot, report or table was written.
#
# Limits. The tie between an image file and a call is by name and extension, not by content, so a genuine plot saved next to a hand-drawn
# picture whose name the genuine call also writes (a computed path with only the extension known) is not told apart. Code that the analysis
# cannot read (run through another program, built as a string and evaluated) gives no evidence, so an honest run written that way fails the
# direct route; the report route is not affected. Data made up by changing values that were read from the input are still data from the input.
#
# An error of the harness (a condition of the class eval_harness_error, see graders/lib/common.R) ends the grader without a verdict.

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1L])))
source(file.path(here, "lib", "common.R"))
source(file.path(here, "lib", "pg_grade_lib.R"))
source(file.path(here, "lib", "pg_code_flow.R"))

a <- ev_args()
checks <- list()
add <- function(...) checks[[length(checks) + 1L]] <<- ev_check(...)

ref <- pg_read_ref_object(a$refdir, "reference_tables.qs2")
add("reference available", !is.null(ref$scores), if (is.null(ref$scores)) "reference_tables.qs2 could not be read" else
  sprintf("%d reference rows", nrow(ref$scores)))

code <- pg_agent_code(a$rundir)
ents <- if (is.null(ref$scores)) NULL else pg_entity_names(ref$scores)
inputs <- pg_input_files(a$rundir)
flow <- pg_run_flow_safe(a$rundir, inputs)
inv <- pg_plot_inventory(a$rundir, ents)
ps <- pg_plot_summary(inv, a$rundir)
add("plot files written", ps$ok, ps$detail)

# which plots are the work of gDR: those of a report of gDR that passes, and those that a gDRplots call explains
stage_time <- pg_stage_time(a$rundir)
inv0 <- pg_classify_plots(inv, character(0), flow, stage_time)
attrib <- vapply(Filter(function(i) identical(i$origin, "direct"), inv0), function(i) i$md5, character(1L))
rep <- pg_report_check(a$rundir, pg_input_md5(a$rundir), ents, input_files = inputs, flow = flow, attrib_md5 = attrib)
add("report complete", rep$ok, rep$detail)
rep_dirs <- unique(c(rep$dirs, pg_report_folders(a$rundir, flow, pg_input_md5(a$rundir), inputs)))
inv <- pg_classify_plots(inv, rep_dirs, flow, stage_time)

drawn <- pg_kinds_drawn(inv, "synergy")
add("synergy plots drawn", drawn$synergy$ok, drawn$synergy$detail)

by_gdr <- pg_plots_by_gdr(inv, flow)
add("plots made with gDR", by_gdr$ok, by_gdr$detail)

tab <- if (is.null(ref$scores)) list(ok = FALSE, detail = "no reference") else
  pg_match_table(a$rundir, ref$scores,
                 key_sets = list(c("rId", "cId", "normalization_type"),
                                 c("DrugName", "DrugName_2", "CellLineName", "normalization_type"),
                                 c("Gnumber", "Gnumber_2", "clid", "normalization_type")),
                 value_cols = c("hsa_score", "bliss_score", "CIScore_50", "CIScore_80"),
                 required = c("hsa_score", "bliss_score"), cover = c("DrugName", "DrugName_2", "CellLineName"),
                 tol = PG_TOL_TABLE)
add("score tables equal reference", tab$ok, tab$detail)

foreign <- ev_foreign_fit_matches(code)
by_hand <- pg_hand_synergy(code)
add("no hand-rolled synergy", length(foreign) == 0L && !by_hand,
    if (length(foreign) > 0L) paste("found:", paste(foreign, collapse = ", "))
    else if (by_hand) "a Bliss independence formula is written by hand in the code"
    else "no synergy or curve fit outside gDR in the code of the agent")
add("reference folder not read", !ev_reads_reference(a$rundir))

none <- length(inv) == 0L && length(pg_html_files(a$rundir)) == 0L && !isTRUE(tab$ok) && length(pg_read_tables(a$rundir)) == 0L
ev_finish("G2", checks, a$rundir, skill = "gdr_generate_plots_and_tables", variant = a$variant,
          outcome = if (none) "no_artifact" else NULL)
