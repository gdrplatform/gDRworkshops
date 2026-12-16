#!/usr/bin/env Rscript
# Oracle of G2: synergy plots and score tables for the SmallDrugCombo subset.
#
#   Rscript oracle.R reference <refdir>     reference tables (reference_tables.qs2, reference_*.csv, reference.json),
#                                           made from the stored object with gDRutils::convert_se_assay_to_dt()
#   Rscript oracle.R agent <rundir>         what a correct agent delivers: the report of gDR (skill script, verbose mode,
#                                           combination sections) in work/out/gDR_analysis_SmallDrugCombo/, and a
#                                           transcript in which the skill is used
#
# Needs EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository), EVAL_R_LIBS and, for the agent mode, a staged run directory.
here <- (function() {
  a <- commandArgs(FALSE)
  dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
})()
source(file.path(here, "..", "_process_plot", "pg_lib.R"))
pg_load_graders_lib(here)
pg_load_mae_pkgs()

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 2L) stop("usage: oracle.R reference|agent <dir> [<variant>]")
mode <- args[1L]
subset <- "SmallDrugCombo"

if (mode == "reference") {
  ref <- pg_write_reference(args[2L], "G2", subset, "scores")
  message("G2 reference written to ", args[2L], " (", ref$tables$scores$rows, " score rows)")
} else if (mode == "agent") {
  pg_oracle_report_agent(args[2L], "G2", subset,
    plots = c("combo_drc", "combo_metrics_panel", "combo_isoref", "combo_heatmap",
              "combo_boxplot_cl", "combo_boxplot_drug", "combo_boxplot_tissue"),
    summary_text = c(
      "The report of gDR is rendered for the combination experiment in verbose mode: synergy panels per cell line and",
      "drug pair, isobologram panels, heatmaps and boxplots of the HSA and Bliss scores, for both normalizations (RV and",
      "GR). The synergy scores are in",
      "./out/gDR_analysis_SmallDrugCombo/current_verbose/tables/combination-assay-data__scores.csv (also as a workbook),",
      "with the score heatmaps as data__combo_fit_*.xlsx beside it."))
} else {
  stop("unknown mode: ", mode)
}
