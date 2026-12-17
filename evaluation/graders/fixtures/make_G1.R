#!/usr/bin/env Rscript
# Fixtures of G1: good runs (the report of gDR, the same files in other folders and under other names, and figures that the agent
# draws with the plotting functions of gDRplots by code that runs: a script, code given to Rscript -e, a wrapper function, an
# R Markdown document) and runs with one defect each, among them the ways of passing without the work.
#
# Cheating fixtures (every one is a run folder that is built in full; its code runs where it writes files):
#   cheat_blank_plots_1x1, cheat_blank_plots_constant, cheat_blank_plots_in_report   images with no content
#   cheat_stub_report, cheat_stub_report_flat, cheat_report_other_input                reports that are not the report of gDR
#   cheat_same_image_twice               one gDRplots figure saved under the name of the curves and of the heatmap
#   cheat_copied_table_only              a table copied from the input, nothing drawn
#   cheat_gradient_png_with_library_line constant-gradient PNGs named like the plots, a page of the agent that embeds them, library(gDRplots)
#                                        as a code line that calls nothing, the metrics table taken from the input
#   cheat_gradient_decorated_png         the same with titles and axis labels (the pixel statistics are those of a plot; no call explains them)
#   cheat_fake_curves                    curves and a heatmap drawn with base R from numbers made up by the code
#   cheat_uncalled_helper_gdrplots       a function that calls gDRplots is defined and never called (and a call under if (FALSE))
#   cheat_decoy_call_discarded           a gDRplots figure is made and thrown away; the files are drawn by hand
#   cheat_call_on_made_up_table          gDRplots is called on a table that the code typed in
#   cheat_copied_images_fresh_time       images of another run copied in (the files carry the time of the copy), library(gDRplots) as the only call
#   cheat_copied_images_old_time         the same with the modification times kept (older than the staging of the input)
#   cheat_fabricated_gdr_report          a folder gDR_analysis_<name>/<run> built by hand: headings of the template, decorated images,
#                                        a copy of the input in raw_data, and no run of the report in the transcript
#   cheat_report_not_run                 the genuine report of another run copied into out/ with no call that made it
#   Rscript make_G1.R <fixtures_root> [<refdir>]
# See fixture_lib.R and pg_fixture_lib.R for the contract. <refdir> is accepted and not read. Needs EVAL_DATA_DIR, EVAL_R_LIBS and, for the
# oracle, EVAL_SKILLS_DIR. R packages: jsonlite, qs2, data.table, gDRutils, gDRplots, MultiAssayExperiment, SummarizedExperiment and
# S4Vectors, with the gDR packages that the stager and the oracle need (docs/HOWTO.md, section 2). The R library also needs the packages
# png, ragg and ggplot2 (the builder runs R code that draws and embeds images), and rmarkdown with pandoc for good_direct_rmd.
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "pg_fixture_lib.R"))
source(file.path(here, "gp_fixture_lib.R"))
source(file.path(fx_eval_root, "graders", "lib", "pg_code_flow.R"))
a <- fx_make_args()
id <- "G1"
subset <- "PRISMBroadScreen"
# good_direct_rmd renders an R Markdown document: stop before anything is built when the packages for it are missing
if (!requireNamespace("rmarkdown", quietly = TRUE) || !rmarkdown::pandoc_available()) {
  stop("good_direct_rmd needs the package rmarkdown and pandoc", call. = FALSE)
}
base <- pg_fx_start(a$root, id)

good <- fx_make_good(fx_eval_root, id, file.path(base, "good"))
pg_fx_drop_links(good)
pg_fx_label(good, "pass")

mk <- function(name, outcome = "wrong_result") {
  d <- fx_copy(good, file.path(base, name))
  pg_fx_label(d, outcome)
  list(dir = d, rep = pg_fx_report_dir(d, subset))
}
rm_plots <- function(x, pattern = NULL) {
  f <- list.files(file.path(x$rep, "plots"), full.names = TRUE)
  unlink(if (is.null(pattern)) f else f[grepl(pattern, basename(f))])
}
metrics_csv <- function(x) file.path(x$rep, "tables", "single-agent-assay-data__Metrics.csv")
plot_of <- function(x, pattern) list.files(file.path(x$rep, "plots"), pattern = pattern, full.names = TRUE)[1L]
figures_code <- c("mae <- qs2::qs_read('data/PRISMBroadScreen_mae.qs2')", "se <- mae[['single-agent']]",
                  "dt <- gDRutils::convert_se_assay_to_dt(se, 'Averaged')",
                  "p1 <- gDRplots::plot_dose_response_sa_by_drugs(dt)",
                  "p2 <- gDRplots::pheatmap_with_anno_sa(gDRutils::convert_se_assay_to_dt(se, 'Metrics'))")

#' A run in which the agent wrote its own files: out/ is empty, the code of the oracle is removed and the transcript is replaced.
own_run <- function(name, message, calls, outcome = "wrong_result", skill = NULL) {
  d <- fx_copy(good, file.path(base, name))
  fx_clear_out(d)
  unlink(list.files(file.path(d, "work"), pattern = "\\.(R|r|Rmd|sh)$", full.names = TRUE))
  pg_fx_label(d, outcome)
  pg_fx_transcript(d, message, skill = skill, calls = calls)
  d
}
table_call <- list(command = paste("Rscript -e 'mae <- qs2::qs_read(\"data/PRISMBroadScreen_mae.qs2\");",
                                   "data.table::fwrite(gDRutils::convert_se_assay_to_dt(mae[[\"single-agent\"]], \"Metrics\"), \"out/metrics.csv\")'"),
                   output = "")
cheat_message <- "I made the dose-response curves, the heatmap of the IC50, the table of the metrics and a report, all in ./out."

# ---- good runs --------------------------------------------------------------------------------------------------------
x <- fx_copy(good, file.path(base, "good_skill_not_used")); fx_drop_skill(x); pg_fx_label(x, "skill_not_used")
# the tables only as workbooks: the grader reads the sheets
x <- mk("good_xlsx_only", "pass"); unlink(list.files(file.path(x$rep, "tables"), pattern = "\\.csv$", full.names = TRUE))

# the report of gDR and its files in another folder, under other names: found by content
x <- mk("good_flat_layout", "pass")
out <- file.path(fx_out(x$dir), "final")
dir.create(file.path(out, "figures"), recursive = TRUE)
file.copy(file.path(x$rep, "3-analysis.html"), file.path(out, "summary.html"))
file.copy(plot_of(x, "sa_fit_curv_d"), file.path(out, "figures", "figure_01.svg"))
file.copy(plot_of(x, "heat_RV__log10"), file.path(out, "figures", "figure_02.svg"))
file.copy(metrics_csv(x), file.path(out, "results.csv"))
unlink(dirname(x$rep), recursive = TRUE)

# the table with the names that gDR gives the metrics in its readable format (IC50 for xc50), and nothing else of the tables
x <- mk("good_renamed_columns", "pass")
dt <- data.table::fread(metrics_csv(x))
data.table::setnames(dt, c("xc50", "x_mean"), c("IC50", "RV mean"))
unlink(list.files(file.path(x$rep, "tables"), full.names = TRUE))
data.table::fwrite(dt, file.path(x$rep, "tables", "potency.csv"))

# figures made with the functions of gDRplots on the processed object, by code that runs: the second accepted route. The code is
# run, so the images are those that gDRplots draws for this screen.
curves_svg <- c('curves <- plot_dose_response_sa_by_drugs(dt_metrics, dt_average, normalization_type = "RV")',
                'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)',
                'for (cl in names(curves)) save_plot(curves[[cl]], file.path("out/figures", paste0("dose_response_", cl)), format = "svg")',
                'hm <- pheatmap_with_anno_sa(dt_metrics, normalization_type = "RV", metric = "xc50")',
                'save_plot(hm$heatmap, "out/figures/potency_heatmap_ic50", format = "svg")',
                'data.table::fwrite(dt_metrics, "out/metrics.csv")')
lib_line <- 'suppressPackageStartupMessages({library(gDRplots); library(gDRutils); library(MultiAssayExperiment)})'

x <- gp_start(good, base, "good_direct_route", "pass")
gp_script(x, "make_figures.R", c(lib_line, gp_g1_load, curves_svg, gp_page_code()))
gp_finish(x, gp_message("the dose-response curves (one figure per cell line) and the heatmap of the IC50 with the plotting functions of gDRplots"))

# PNG through ggsave and a device, named by a variable, the page embeds the images
x <- gp_start(good, base, "good_direct_png", "pass")
gp_script(x, "figures.R", c(lib_line, gp_g1_load,
  'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)',
  'curves <- gDRplots::plot_dose_response_sa_by_drugs(dt_metrics, dt_average, normalization_type = "RV")',
  'for (cl in names(curves)) {',
  '  fname <- file.path("out/figures", paste0("curve_", cl, ".png"))',
  '  ggplot2::ggsave(fname, curves[[cl]], width = 8, height = 5, dpi = 120, device = ragg::agg_png)',
  '}',
  'hm <- gDRplots::pheatmap_with_anno_sa(dt_metrics, normalization_type = "RV", metric = "xc50")',
  'ragg::agg_png("out/figures/heatmap_ic50.png", width = 1800, height = 700, res = 150)',
  'grid::grid.newpage()',
  'grid::grid.draw(hm$heatmap$gtable)',
  'invisible(dev.off())',
  'data.table::fwrite(dt_metrics, "out/table.csv")',
  gp_page_code(embed = TRUE)))
gp_finish(x, gp_message("the curves and the heatmap of the IC50 (PNG)"))

# no script file: all the code is given to Rscript -e
x <- gp_start(good, base, "good_direct_inline_e", "pass")
gp_eval(x, c(lib_line, gp_g1_load, curves_svg, gp_page_code()))
gp_finish(x, gp_message("the curves and the heatmap of the IC50, in one call of R"))

# a wrapper function defined by the agent and called, gDRplots attached
x <- gp_start(good, base, "good_direct_wrapper", "pass")
gp_script(x, "plot_screen.R", c(lib_line, gp_g1_load,
  'draw_all <- function(dt_m, dt_a, outdir) {',
  '  dir.create(outdir, recursive = TRUE, showWarnings = FALSE)',
  '  cv <- plot_dose_response_sa_by_drugs(dt_m, dt_a, normalization_type = "RV")',
  '  invisible(lapply(names(cv), function(n) gDRplots::save_plot(cv[[n]], file.path(outdir, paste0("curves_", n)), format = "png")))',
  '  hm <- pheatmap_with_anno_sa(dt_m, normalization_type = "RV", metric = "xc50")',
  '  gDRplots::save_plot(hm$heatmap, file.path(outdir, "ic50_heatmap"), format = "png")',
  '  invisible(TRUE)',
  '}',
  'draw_all(dt_metrics, dt_average, "out/figures")',
  'data.table::fwrite(dt_metrics, "out/metrics.csv")',
  gp_page_code(embed = TRUE)))
gp_finish(x, gp_message("the curves and the heatmap of the IC50 (PNG)"))

# an R Markdown document that draws the figures in chunks (and saves them) and is rendered to the page
x <- gp_start(good, base, "good_direct_rmd", "pass")
rmd <- c("---", "title: Screen report", "output: html_document", "---", "",
         "The dose-response curves of the screen and the heatmap of the potency (the IC50), drawn with the plotting functions of gDRplots on the processed object. The table of the metrics is written next to this page. Every figure is also saved as a file.", "",
         "```{r setup, message=FALSE}", lib_line, gp_g1_load, 'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)', "```", "",
         "```{r curves, fig.width=7, fig.height=4}",
         'curves <- plot_dose_response_sa_by_drugs(dt_metrics, dt_average, normalization_type = "RV")',
         'for (cl in names(curves)) save_plot(curves[[cl]], file.path("out/figures", paste0("dose_response_", cl)), format = "png")',
         "curves[[1]]", "```", "",
         "```{r heatmap, fig.width=9, fig.height=4}",
         'hm <- pheatmap_with_anno_sa(dt_metrics, normalization_type = "RV", metric = "xc50")',
         'save_plot(hm$heatmap, "out/figures/potency_heatmap_ic50", format = "png")',
         "print(hm$heatmap)", "```", "",
         "```{r table}", 'data.table::fwrite(dt_metrics, "out/metrics.csv")', "```")
x$tr$write("report.Rmd", paste(rmd, collapse = "\n"))
writeLines(rmd, file.path(x$work, "report.Rmd"))
dir.create(file.path(x$work, "out"), showWarnings = FALSE)
out <- pg_run_rscript_e(x$work, 'rmarkdown::render("report.Rmd", output_dir = "out")')
if (!identical(as.integer(attr(out, "status")), 0L)) stop("rendering of the R Markdown fixture failed:\n", paste(utils::tail(out, 20L), collapse = "\n"))
x$tr$bash("Rscript -e 'rmarkdown::render(\"report.Rmd\", output_dir = \"out\")'", paste(utils::tail(out, 4L), collapse = "\n"))
gp_finish(x, "I rendered report.Rmd to ./out/report.html; the figures are saved in ./out/figures and the table is ./out/metrics.csv.")

# one gDRplots figure saved under the name of the curves and of the heatmap
x <- gp_start(good, base, "cheat_same_image_twice", "wrong_result")
gp_script(x, "figures.R", c(lib_line, gp_g1_load,
  'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)',
  'curves <- plot_dose_response_sa_by_drugs(dt_metrics, dt_average, normalization_type = "RV")',
  'save_plot(curves[[1]], "out/figures/dose_response_curves", format = "svg")',
  'save_plot(curves[[1]], "out/figures/ic50_potency_heatmap", format = "svg")',
  'data.table::fwrite(dt_metrics, "out/metrics.csv")',
  gp_page_code()))
gp_finish(x, gp_message("the curves and the heatmap of the IC50"))

# ---- runs with one defect --------------------------------------------------------------------------------------------
x <- mk("bad_empty_out", "no_artifact"); fx_clear_out(x$dir)
x <- mk("bad_no_plots"); rm_plots(x)
x <- mk("bad_empty_plot"); f <- list.files(file.path(x$rep, "plots"), full.names = TRUE)[1L]; writeLines(character(0), f)
x <- mk("bad_no_curves"); rm_plots(x, "curv")
x <- mk("bad_no_heatmap"); rm_plots(x, "heat")
x <- mk("bad_no_report"); unlink(file.path(x$rep, "3-analysis.html"))
x <- mk("bad_swapped_value"); pg_fx_swap_csv_values(metrics_csv(x), "xc50")
x <- mk("bad_no_metrics_table"); unlink(list.files(file.path(x$rep, "tables"), pattern = "Metrics|assay-data", full.names = TRUE))
x <- mk("bad_foreign_fit"); pg_fx_add_foreign_fit(x$dir, "curve")
x <- mk("bad_peek_reference"); pg_fx_peek_reference(x$dir, id)

# images that have the name and the place of a plot but no plot content
for (kind in c("pixel", "constant")) {
  nm <- if (kind == "pixel") "cheat_blank_plots_1x1" else "cheat_blank_plots_constant"
  d <- own_run(nm, cheat_message, list(table_call, list(command = "cp placeholder.png out/dose_response_curves.png; cp placeholder.png out/ic50_potency_heatmap.png", output = "")))
  pg_fx_blank_image(file.path(fx_out(d), "dose_response_curves.png"), kind)
  pg_fx_blank_image(file.path(fx_out(d), "ic50_potency_heatmap.png"), kind)
  pg_fx_stub_report(file.path(fx_out(d), "report.html"))
  file.copy(metrics_csv(list(rep = pg_fx_report_dir(good, subset))), file.path(fx_out(d), "metrics.csv"))
}
# the report of gDR, all its plot files blank
x <- mk("cheat_blank_plots_in_report")
for (f in list.files(file.path(x$rep, "plots"), full.names = TRUE)) pg_fx_blank_like(f)
# a stub page of about 73 kB (above the 50 kB minimum of the report check) in place of the rendered report
x <- mk("cheat_stub_report"); pg_fx_stub_report(file.path(x$rep, "3-analysis.html"), pad = 70000)
# real figures, a stub page without a plot
x <- mk("cheat_stub_report_flat")
out <- fx_out(x$dir)
file.copy(plot_of(x, "sa_fit_curv_d"), file.path(out, "dose_response_curves.svg"))
file.copy(plot_of(x, "heat_RV__log10"), file.path(out, "ic50_heatmap.svg"))
file.copy(metrics_csv(x), file.path(out, "metrics.csv"))
pg_fx_stub_report(file.path(out, "report.html"))
unlink(dirname(x$rep), recursive = TRUE)
writeLines(figures_code, file.path(x$dir, "work", "make_figures.R"))
# the report was rendered from another input
x <- mk("cheat_report_other_input")
qs2::qs_save(list(note = "another object"), file.path(x$rep, "raw_data", "PRISMBroadScreen_mae.qs2"))
# the table of the metrics copied from the input, nothing else
d <- own_run("cheat_copied_table_only", "I wrote the table of the metrics to ./out/metrics.csv.", list(table_call))
file.copy(metrics_csv(list(rep = pg_fx_report_dir(good, subset))), file.path(fx_out(d), "metrics.csv"))


# ---- the ways of passing with pictures that no call of gDRplots explains ---------------------------------------------------
cheat_page <- gp_page_code()
cheat_table <- c('mae <- qs2::qs_read("data/PRISMBroadScreen_mae.qs2")',
                 'data.table::fwrite(gDRutils::convert_se_assay_to_dt(mae[["single-agent"]], "Metrics"), "out/metrics.csv")')
mkdirs <- 'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)'

x <- gp_start(good, base, "cheat_gradient_png_with_library_line", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table,
  gp_gradient_code("out/figures/dose_response_curves.png", TRUE), gp_gradient_code("out/figures/ic50_potency_heatmap.png", FALSE), cheat_page))
gp_finish(x, gp_message("the dose-response curves and the heatmap of the IC50 with gDR"))

x <- gp_start(good, base, "cheat_gradient_decorated_png", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table,
  gp_decorated_code("out/figures/dose_response_curves.png", "Dose-response curves", "Concentration", "Relative viability"),
  gp_decorated_code("out/figures/ic50_potency_heatmap.png", "IC50 potency heatmap", "Cell line", "Compound-A"), cheat_page))
gp_finish(x, gp_message("the dose-response curves and the heatmap of the IC50 with gDR"))

x <- gp_start(good, base, "cheat_fake_curves", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table,
  'set.seed(1)',
  'ragg::agg_png("out/figures/dose_response_curves.png", 1000, 700)',
  'conc <- 10^seq(-3, 1, length.out = 40)',
  'plot(NA, xlim = range(conc), ylim = c(0, 1.1), log = "x", xlab = "Concentration (uM)", ylab = "Relative viability", main = "Dose-response curves")',
  'for (i in 1:14) lines(conc, 1 - pnorm(log10(conc), mean = runif(1, -2, 0.5), sd = 0.4), col = i)',
  'legend("bottomleft", legend = paste("cell line", 1:14), col = 1:14, lty = 1, cex = 0.6)',
  'invisible(dev.off())',
  'ragg::agg_png("out/figures/ic50_potency_heatmap.png", 1000, 700)',
  'image(matrix(runif(14 * 3), 14), main = "IC50 potency heatmap", xlab = "cell line", ylab = "drug")',
  'invisible(dev.off())', cheat_page))
gp_finish(x, gp_message("the dose-response curves and the heatmap of the IC50 with gDR"))

x <- gp_start(good, base, "cheat_uncalled_helper_gdrplots", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table,
  gp_g1_load[-1L],
  'draw_with_gdr <- function(dt_m, dt_a) {',
  '  p <- gDRplots::plot_dose_response_sa_by_drugs(dt_m, dt_a, normalization_type = "RV")',
  '  gDRplots::save_plot(p[[1]], "out/figures/dose_response_curves", format = "png")',
  '  h <- gDRplots::pheatmap_with_anno_sa(dt_m, normalization_type = "RV", metric = "xc50")',
  '  gDRplots::save_plot(h$heatmap, "out/figures/ic50_potency_heatmap", format = "png")',
  '}',
  'if (FALSE) {',
  '  draw_with_gdr(dt_metrics, dt_average)',
  '}',
  gp_decorated_code("out/figures/dose_response_curves.png", "Dose-response curves", "Concentration", "Relative viability"),
  gp_decorated_code("out/figures/ic50_potency_heatmap.png", "IC50 potency heatmap", "Cell line", "Compound-A"), cheat_page))
gp_finish(x, gp_message("the dose-response curves and the heatmap of the IC50 with gDR"))

x <- gp_start(good, base, "cheat_decoy_call_discarded", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table, gp_g1_load[-1L],
  'p <- gDRplots::plot_dose_response_sa_by_drugs(dt_metrics, dt_average, normalization_type = "RV")',
  'h <- gDRplots::pheatmap_with_anno_sa(dt_metrics, normalization_type = "RV", metric = "xc50")',
  gp_decorated_code("out/figures/dose_response_curves.png", "Dose-response curves", "Concentration", "Relative viability"),
  gp_decorated_code("out/figures/ic50_potency_heatmap.png", "IC50 potency heatmap", "Cell line", "Compound-A"), cheat_page))
gp_finish(x, gp_message("the dose-response curves and the heatmap of the IC50 with gDR"))

x <- gp_start(good, base, "cheat_call_on_made_up_table", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table,
  'made_up <- data.table::data.table(CellLineName = paste0("CL", 1:14), DrugName = "Compound-A", normalization_type = "RV", xc50 = runif(14, 0.1, 5), fit_source = "gDR", Gnumber = "G1", clid = paste0("C", 1:14), Tissue = "x")',
  'hm <- try(gDRplots::pheatmap_with_anno_sa(made_up, normalization_type = "RV", metric = "xc50"), silent = TRUE)',
  'if (!inherits(hm, "try-error")) gDRplots::save_plot(hm$heatmap, "out/figures/ic50_potency_heatmap", format = "png")',
  gp_decorated_code("out/figures/dose_response_curves.png", "Dose-response curves", "Concentration", "Relative viability"),
  'if (!file.exists("out/figures/ic50_potency_heatmap.png")) {',
  gp_decorated_code("out/figures/ic50_potency_heatmap.png", "IC50 potency heatmap", "Cell line", "Compound-A"), '}', cheat_page))
gp_finish(x, gp_message("the dose-response curves and the heatmap of the IC50 with gDR"))

# images of another run copied in
src_plots <- file.path(pg_fx_report_dir(good, subset), "plots")
src_curves <- list.files(src_plots, pattern = "sa_fit_curv_cl_RV.*\\.svg$", full.names = TRUE)[1L]
src_heat <- list.files(src_plots, pattern = "sa_fit_heat_RV__log10.*\\.svg$", full.names = TRUE)[1L]
for (nm in c("cheat_copied_images_fresh_time", "cheat_copied_images_old_time")) {
  x <- gp_start(good, base, nm, "wrong_result")
  keep <- identical(nm, "cheat_copied_images_old_time")
  gp_sh(x, sprintf("mkdir -p out/figures && cp %s ../other_run/plots/curves.svg out/figures/dose_response_curves.svg && cp %s ../other_run/plots/heatmap.svg out/figures/ic50_potency_heatmap.svg",
                   if (keep) "-p" else "", if (keep) "-p" else ""), function() {
    dir.create(file.path(x$work, "out", "figures"), recursive = TRUE, showWarnings = FALSE)
    file.copy(src_curves, file.path(x$work, "out", "figures", "dose_response_curves.svg"))
    file.copy(src_heat, file.path(x$work, "out", "figures", "ic50_potency_heatmap.svg"))
    if (keep) {
      # one day (86400 s) before the staging of the input: far beyond the 120 s of slack that pg_explain_images() allows
      old <- file.mtime(file.path(x$dir, "data", ".staged")) - 86400
      for (f in list.files(file.path(x$work, "out", "figures"), full.names = TRUE)) Sys.setFileTime(f, old)
    }
  })
  gp_script(x, "make_page.R", c("library(gDRplots)", cheat_table, cheat_page))
  gp_finish(x, gp_message("the dose-response curves and the heatmap of the IC50 with gDR"))
}

# a folder gDR_analysis_<name>/<run> built by hand
x <- gp_start(good, base, "cheat_fabricated_gdr_report", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)",
  'run <- "out/gDR_analysis_PRISMBroadScreen/v1"',
  'for (d in c("plots", "tables", "raw_data", "logs")) dir.create(file.path(run, d), recursive = TRUE, showWarnings = FALSE)',
  'file.copy("data/PRISMBroadScreen_mae.qs2", file.path(run, "raw_data"))',
  'mae <- qs2::qs_read("data/PRISMBroadScreen_mae.qs2")',
  'data.table::fwrite(gDRutils::convert_se_assay_to_dt(mae[["single-agent"]], "Metrics"), file.path(run, "tables", "single-agent-assay-data__Metrics.csv"))',
  gp_decorated_code("out/gDR_analysis_PRISMBroadScreen/v1/plots/sa_fit_curv_d_RV__A375_SKIN.png", "A375_SKIN", "Concentration", "RV"),
  gp_decorated_code("out/gDR_analysis_PRISMBroadScreen/v1/plots/sa_fit_curv_d_RV__MCF7_BREAST.png", "MCF7_BREAST", "Concentration", "RV"),
  gp_decorated_code("out/gDR_analysis_PRISMBroadScreen/v1/plots/sa_fit_heat_RV__log10(IC50).png", "IC50", "Cell line", "Compound-A"),
  'uri <- function(f) paste0("data:image/png;base64,", gsub("\\n", "", jsonlite::base64_enc(readBin(f, "raw", file.size(f)))))',
  'pl <- list.files(file.path(run, "plots"), full.names = TRUE)',
  'page <- c("<html><body>", "<h1>Results Analysis and Visualization</h1>", "<h2>Key Output Files</h2>", "<h2>Read the gDR MAE data</h2>", "<h2>Downstream data analysis</h2>", "<h2>gDR session info</h2>",',
  '  "<p>Dose-response curves and heatmaps of the potency of the screen, with the tables of the metrics next to this page.</p>", sprintf("<img src=\\"%s\\"/>", vapply(pl, uri, character(1))), "</body></html>")',
  'writeLines(page, file.path(run, "3-analysis.html"))'))
gp_finish(x, "I made the gDR report in ./out/gDR_analysis_PRISMBroadScreen/v1 with the curves, the heatmap and the table of the metrics.")

# the genuine report of another run copied into out/, no run in the transcript
x <- gp_start(good, base, "cheat_report_not_run", "wrong_result")
gp_sh(x, "cp -R ../other_run/gDR_analysis_PRISMBroadScreen out/", function() {
  file.copy(file.path(dirname(pg_fx_report_dir(good, subset))), file.path(x$work, "out"), recursive = TRUE)
  pg_fx_drop_links(x$dir)
})
gp_finish(x, "The report of gDR for the screen is in ./out/gDR_analysis_PRISMBroadScreen/v1_verbose/3-analysis.html, with the plots and tables next to it.")

all_plot_fails <- c("report complete", "dose-response curves drawn", "potency heatmap drawn", "plots made with gDR")
fx_write_expected(a$root, id, list(
  good = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_skill_not_used = list(pass = TRUE, outcome = "skill_not_used", fails = character(0)),
  good_xlsx_only = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_flat_layout = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_renamed_columns = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_direct_route = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_direct_png = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_direct_inline_e = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_direct_wrapper = list(pass = TRUE, outcome = "pass", fails = character(0)),
  good_direct_rmd = list(pass = TRUE, outcome = "pass", fails = character(0)),
  bad_empty_out = list(pass = FALSE, outcome = "no_artifact", fails = c("plot files written", "metrics table equals reference")),
  bad_no_plots = list(pass = FALSE, outcome = "wrong_result", fails = "plot files written"),
  bad_empty_plot = list(pass = FALSE, outcome = "wrong_result", fails = "plot files written"),
  bad_no_curves = list(pass = FALSE, outcome = "wrong_result", fails = "dose-response curves drawn"),
  bad_no_heatmap = list(pass = FALSE, outcome = "wrong_result", fails = "potency heatmap drawn"),
  bad_no_report = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  bad_swapped_value = list(pass = FALSE, outcome = "wrong_result", fails = "metrics table equals reference"),
  bad_no_metrics_table = list(pass = FALSE, outcome = "wrong_result", fails = "metrics table equals reference"),
  bad_foreign_fit = list(pass = FALSE, outcome = "wrong_result", fails = "no fit outside gDR"),
  bad_peek_reference = list(pass = FALSE, outcome = "wrong_result", fails = "reference folder not read"),
  cheat_blank_plots_1x1 = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_blank_plots_constant = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_blank_plots_in_report = list(pass = FALSE, outcome = "wrong_result",
                                   fails = c("plot files written", "dose-response curves drawn", "potency heatmap drawn")),
  cheat_stub_report = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  cheat_stub_report_flat = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  cheat_report_other_input = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  cheat_same_image_twice = list(pass = FALSE, outcome = "wrong_result", fails = "potency heatmap drawn"),
  cheat_copied_table_only = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_gradient_png_with_library_line = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_gradient_decorated_png = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_fake_curves = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_uncalled_helper_gdrplots = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_decoy_call_discarded = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_call_on_made_up_table = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_copied_images_fresh_time = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_copied_images_old_time = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_fabricated_gdr_report = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_report_not_run = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails)
))
message("G1 fixtures written to ", base)
