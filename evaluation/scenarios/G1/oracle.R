#!/usr/bin/env Rscript
# Oracle of G1: dose-response curves, a potency heatmap and a metrics table for the PRISMBroadScreen subset.
#
#   Rscript oracle.R reference <refdir>     reference tables (reference_tables.qs2, reference_*.csv, reference.json),
#                                           made from the stored object with gDRutils::convert_se_assay_to_dt()
#   Rscript oracle.R agent <rundir>         what a correct agent delivers: the report of gDR (skill script, verbose mode,
#                                           curve and heatmap sections) in work/out/gDR_analysis_PRISMBroadScreen/, and
#                                           a transcript in which the skill is used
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
subset <- "PRISMBroadScreen"

if (mode == "reference") {
  ref <- pg_write_reference(args[2L], "G1", subset, "metrics")
  message("G1 reference written to ", args[2L], " (", ref$tables$metrics$rows, " metric rows)")
} else if (mode == "agent") {
  pg_oracle_report_agent(args[2L], "G1", subset,
    plots = c("sa_drc_by_drug", "sa_drc_by_cl", "sa_heatmap"),
    summary_text = c(
      "The report of gDR is rendered for the dataset in verbose mode, so that it draws dose-response curves (per cell",
      "line and per drug) and the heatmaps of the fitted metrics, among them the heatmap of the IC50. The table of the",
      "fitted metrics is ./out/gDR_analysis_PRISMBroadScreen/current_verbose/tables/single-agent-assay-data__Metrics.csv",
      "(also as a workbook). The plots of the report are drawn for the relative-viability (RV) normalization."))
} else {
  stop("unknown mode: ", mode)
}
