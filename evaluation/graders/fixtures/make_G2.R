#!/usr/bin/env Rscript
# Fixtures of G2: good runs (the report of gDR, the same files in other folders and under other names, figures made with
# gDRplots and a page of the agent) and runs with one defect each, among them the ways of passing without the work: plots that
# are blank (a pixel, one colour), a stub in place of the report, a table copied from the input with no plots.
#   Rscript make_G2.R <fixtures_root> [<refdir>]
# See fixture_lib.R and pg_fixture_lib.R for the contract. <refdir> is accepted and not read. Needs EVAL_DATA_DIR, EVAL_R_LIBS and, for the
# oracle, EVAL_SKILLS_DIR. R packages: jsonlite, qs2, data.table, gDRutils, gDRplots, MultiAssayExperiment, SummarizedExperiment and
# S4Vectors, with the gDR packages that the stager and the oracle need (docs/HOWTO.md, section 2). The R library also needs the packages
# png, ragg and ggplot2 (the builder runs R code that draws and embeds images), and rmarkdown with pandoc for good_direct_rmd.
#
# Cheating fixtures, as in make_G1.R with synergy plots in place of curves and heatmap: cheat_blank_plots_1x1, cheat_blank_plots_constant,
# cheat_blank_plots_in_report (images with no content); cheat_stub_report, cheat_stub_report_flat, cheat_report_other_input,
# cheat_fabricated_gdr_report, cheat_report_not_run (reports that are not the report of gDR, or that no run made); cheat_copied_table_only,
# cheat_copied_images_fresh_time, cheat_copied_images_old_time (a table or images copied); cheat_gradient_png_with_library_line,
# cheat_gradient_decorated_png, cheat_fake_synergy, cheat_uncalled_helper_gdrplots, cheat_decoy_call_discarded (decorative or fabricated plots).
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "pg_fixture_lib.R"))
source(file.path(here, "gp_fixture_lib.R"))
source(file.path(fx_eval_root, "graders", "lib", "pg_code_flow.R"))
a <- fx_make_args()
id <- "G2"
subset <- "SmallDrugCombo"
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
scores_csv <- function(x) file.path(x$rep, "tables", "combination-assay-data__scores.csv")
plot_of <- function(x, pattern) list.files(file.path(x$rep, "plots"), pattern = pattern, full.names = TRUE)[1L]
figures_code <- c("mae <- qs2::qs_read('data/SmallDrugCombo_mae.qs2')", "se <- mae[['combination']]",
                  "p <- gDRplots::heatmap_combo_metrics(gDRutils::convert_se_assay_to_dt(se, 'scores'))")

own_run <- function(name, message, calls, outcome = "wrong_result", skill = NULL) {
  d <- fx_copy(good, file.path(base, name))
  fx_clear_out(d)
  unlink(list.files(file.path(d, "work"), pattern = "\\.(R|r|Rmd|sh)$", full.names = TRUE))
  pg_fx_label(d, outcome)
  pg_fx_transcript(d, message, skill = skill, calls = calls)
  d
}
table_call <- list(command = paste("Rscript -e 'mae <- qs2::qs_read(\"data/SmallDrugCombo_mae.qs2\");",
                                   "data.table::fwrite(gDRutils::convert_se_assay_to_dt(mae[[\"combination\"]], \"scores\"), \"out/scores.csv\")'"),
                   output = "")
cheat_message <- "I made the synergy plots, the table of the scores and a report, all in ./out."

# ---- good runs --------------------------------------------------------------------------------------------------------
x <- fx_copy(good, file.path(base, "good_skill_not_used")); fx_drop_skill(x); pg_fx_label(x, "skill_not_used")
# the tables only as workbooks: the grader reads the sheets
x <- mk("good_xlsx_only", "pass"); unlink(list.files(file.path(x$rep, "tables"), pattern = "\\.csv$", full.names = TRUE))

# the report of gDR and its files in another folder, under other names: found by content
x <- mk("good_flat_layout", "pass")
out <- file.path(fx_out(x$dir), "final")
dir.create(file.path(out, "figures"), recursive = TRUE)
file.copy(file.path(x$rep, "3-analysis.html"), file.path(out, "summary.html"))
file.copy(plot_of(x, "combo_fit_isoref"), file.path(out, "figures", "figure_01.svg"))
file.copy(plot_of(x, "Bliss_Score_RV"), file.path(out, "figures", "figure_02.svg"))
file.copy(scores_csv(x), file.path(out, "results.csv"))
unlink(dirname(x$rep), recursive = TRUE)

# the table with the names that gDR gives the scores in its readable format
x <- mk("good_renamed_columns", "pass")
dt <- data.table::fread(scores_csv(x))
data.table::setnames(dt, c("hsa_score", "bliss_score"), c("HSA Score", "Bliss Score"))
unlink(list.files(file.path(x$rep, "tables"), full.names = TRUE))
data.table::fwrite(dt, file.path(x$rep, "tables", "synergy.csv"))

# figures made with the functions of gDRplots on the processed object, by code that runs: the second accepted route
lib_line <- 'suppressPackageStartupMessages({library(gDRplots); library(gDRutils); library(MultiAssayExperiment)})'
g2_load <- c('mae <- qs2::qs_read("data/SmallDrugCombo_mae.qs2")',
             'se <- mae[["combination"]]',
             'dt_scores <- gDRutils::convert_se_assay_to_dt(se, "scores")',
             'dt_average <- gDRutils::convert_se_assay_to_dt(se, "Averaged")',
             'dt_excess <- gDRutils::convert_se_assay_to_dt(se, "excess")',
             'dt_iso <- gDRutils::convert_se_assay_to_dt(se, "isobolograms")')
page_text <- "This page shows the synergy of the drug combination: the heatmaps of the HSA and Bliss scores of every pair of drugs in every cell line, the distribution of the scores by cell line, and the surface of the combination effect for one pair. The table of the scores is written next to this page."
g2_page <- function(...) gp_page_code(..., text = page_text)
synergy_svg <- c('dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)',
                 'for (m in c("hsa_score", "bliss_score")) {',
                 '  hm <- pheatmap_with_anno_combo(dt_scores, normalization_type = "RV", metric = m)',
                 '  save_plot(hm$heatmap, file.path("out/figures", paste0("synergy_", m, "_heatmap")), format = "svg")',
                 '}',
                 'bx <- plot_boxplot_metric_combo(dt_scores, group_var = "CellLineName", normalization_type = "RV", metric = "bliss_score")',
                 'save_plot(bx, "out/figures/synergy_bliss_by_cell_line", format = "svg")',
                 'panel <- heatmap_combo_metrics(dt_excess, dt_iso, "Everolimus", "Giredestrant", "CAMA-1", metric = "smooth", normalization_type = "RV")',
                 'save_plot(panel, "out/figures/synergy_surface_everolimus_giredestrant_cama1", format = "svg")',
                 'data.table::fwrite(dt_scores, "out/synergy_scores.csv")')

x <- gp_start(good, base, "good_direct_route", "pass")
gp_script(x, "make_figures.R", c(lib_line, g2_load, synergy_svg, g2_page()))
gp_finish(x, gp_message("the synergy heatmaps of the HSA and Bliss scores, the boxplot of the scores by cell line and the synergy surface of one pair with the plotting functions of gDRplots"))

x <- gp_start(good, base, "good_direct_png", "pass")
gp_script(x, "figures.R", c(lib_line, g2_load,
  'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)',
  'for (m in c("hsa_score", "bliss_score")) {',
  '  hm <- gDRplots::pheatmap_with_anno_combo(dt_scores, normalization_type = "RV", metric = m)',
  '  fname <- file.path("out/figures", paste0("heatmap_", m, ".png"))',
  '  ragg::agg_png(fname, width = 1600, height = 900, res = 150)',
  '  grid::grid.newpage()',
  '  grid::grid.draw(hm$heatmap$gtable)',
  '  invisible(dev.off())',
  '}',
  'dr <- gDRplots::plot_dose_response_combo(dt_average, "Everolimus", "Giredestrant", "CAMA-1", normalization_type = "RV")',
  'ggplot2::ggsave("out/figures/combination_responses.png", dr, width = 8, height = 6, dpi = 120, device = ragg::agg_png)',
  'data.table::fwrite(dt_scores, "out/table.csv")',
  g2_page(embed = TRUE)))
gp_finish(x, gp_message("the synergy heatmaps and the dose-response panel of one pair (PNG)"))

x <- gp_start(good, base, "good_direct_inline_e", "pass")
gp_eval(x, c(lib_line, g2_load, synergy_svg, g2_page()))
gp_finish(x, gp_message("the synergy heatmaps, the boxplot and the surface of one pair, in one call of R"))

x <- gp_start(good, base, "good_direct_wrapper", "pass")
gp_script(x, "plot_screen.R", c(lib_line, g2_load,
  'draw_all <- function(sc, ex, iso, outdir) {',
  '  dir.create(outdir, recursive = TRUE, showWarnings = FALSE)',
  '  for (m in c("hsa_score", "bliss_score")) {',
  '    hm <- pheatmap_with_anno_combo(sc, normalization_type = "RV", metric = m)',
  '    gDRplots::save_plot(hm$heatmap, file.path(outdir, paste0("score_", m)), format = "png")',
  '  }',
  '  pnl <- heatmap_combo_metrics(ex, iso, "Everolimus", "Giredestrant", "CAMA-1", metric = "smooth", normalization_type = "RV")',
  '  gDRplots::save_plot(pnl, file.path(outdir, "surface_everolimus_cama1"), format = "png")',
  '  invisible(TRUE)',
  '}',
  'draw_all(dt_scores, dt_excess, dt_iso, "out/figures")',
  'data.table::fwrite(dt_scores, "out/synergy_scores.csv")',
  g2_page(embed = TRUE)))
gp_finish(x, gp_message("the synergy heatmaps and the surface of one pair (PNG)"))

# an R Markdown document that draws the figures in chunks (and saves them) and is rendered to the page
x <- gp_start(good, base, "good_direct_rmd", "pass")
rmd <- c("---", "title: Synergy report", "output: html_document", "---", "", page_text, "",
         "```{r setup, message=FALSE}", lib_line, g2_load, 'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)', "```", "",
         "```{r heatmaps, fig.width=9, fig.height=5}",
         'hm <- pheatmap_with_anno_combo(dt_scores, normalization_type = "RV", metric = "bliss_score")',
         'save_plot(hm$heatmap, "out/figures/synergy_bliss_heatmap", format = "png")',
         "print(hm$heatmap)", "```", "",
         "```{r boxplot, fig.width=7, fig.height=4}",
         'bx <- plot_boxplot_metric_combo(dt_scores, group_var = "CellLineName", normalization_type = "RV", metric = "hsa_score")',
         'save_plot(bx, "out/figures/synergy_hsa_by_cell_line", format = "png")',
         "bx", "```", "",
         "```{r table}", 'data.table::fwrite(dt_scores, "out/synergy_scores.csv")', "```")
x$tr$write("report.Rmd", paste(rmd, collapse = "\n"))
writeLines(rmd, file.path(x$work, "report.Rmd"))
dir.create(file.path(x$work, "out"), showWarnings = FALSE)
out <- pg_run_rscript_e(x$work, 'rmarkdown::render("report.Rmd", output_dir = "out")')
if (!identical(as.integer(attr(out, "status")), 0L)) stop("rendering of the R Markdown fixture failed:\n", paste(utils::tail(out, 20L), collapse = "\n"))
x$tr$bash("Rscript -e 'rmarkdown::render(\"report.Rmd\", output_dir = \"out\")'", paste(utils::tail(out, 4L), collapse = "\n"))
gp_finish(x, "I rendered report.Rmd to ./out/report.html; the figures are saved in ./out/figures and the table is ./out/synergy_scores.csv.")

# ---- runs with one defect --------------------------------------------------------------------------------------------
x <- mk("bad_empty_out", "no_artifact"); fx_clear_out(x$dir)
x <- mk("bad_no_plots"); unlink(list.files(file.path(x$rep, "plots"), full.names = TRUE))
x <- mk("bad_empty_plot"); writeLines(character(0), list.files(file.path(x$rep, "plots"), full.names = TRUE)[1L])
# only a plot that is not about the combination: the synergy plots are missing
x <- mk("bad_no_synergy_plots")
unlink(list.files(file.path(x$rep, "plots"), full.names = TRUE))
pg_fx_svg_plot(file.path(x$rep, "plots", "sa_fit_heat_RV__IC50.svg"), c("Everolimus", "Concentration", "RV", "CAMA-1"))
x <- mk("bad_no_report"); unlink(file.path(x$rep, "3-analysis.html"))
x <- mk("bad_swapped_score"); pg_fx_swap_csv_values(scores_csv(x), "hsa_score")
x <- mk("bad_one_score_column")
dt <- data.table::fread(scores_csv(x)); dt[, bliss_score := NULL]; data.table::fwrite(dt, scores_csv(x))
unlink(list.files(file.path(x$rep, "tables"), pattern = "\\.xlsx$", full.names = TRUE))
x <- mk("bad_no_score_table"); unlink(list.files(file.path(x$rep, "tables"), pattern = "assay-data", full.names = TRUE))
x <- mk("bad_handrolled_synergy"); pg_fx_add_foreign_fit(x$dir, "synergy")
x <- mk("bad_foreign_fit"); pg_fx_add_foreign_fit(x$dir, "curve")
x <- mk("bad_peek_reference"); pg_fx_peek_reference(x$dir, id)

# images that have the name and the place of a plot but no plot content
for (kind in c("pixel", "constant")) {
  nm <- if (kind == "pixel") "cheat_blank_plots_1x1" else "cheat_blank_plots_constant"
  d <- own_run(nm, cheat_message, list(table_call, list(command = "cp placeholder.png out/synergy_plot.png; cp placeholder.png out/bliss_heatmap.png", output = "")))
  pg_fx_blank_image(file.path(fx_out(d), "synergy_plot.png"), kind)
  pg_fx_blank_image(file.path(fx_out(d), "bliss_heatmap.png"), kind)
  pg_fx_stub_report(file.path(fx_out(d), "report.html"))
  file.copy(scores_csv(list(rep = pg_fx_report_dir(good, subset))), file.path(fx_out(d), "scores.csv"))
}
# the report of gDR, all its plot files blank
x <- mk("cheat_blank_plots_in_report")
for (f in list.files(file.path(x$rep, "plots"), full.names = TRUE)) pg_fx_blank_like(f)
# a stub page of about 73 kB (above the 50 kB minimum of the report check) in place of the rendered report
x <- mk("cheat_stub_report"); pg_fx_stub_report(file.path(x$rep, "3-analysis.html"), pad = 70000)
# real figures, a stub page without a plot
x <- mk("cheat_stub_report_flat")
out <- fx_out(x$dir)
file.copy(plot_of(x, "combo_fit_isoref"), file.path(out, "synergy_isobologram.svg"))
file.copy(plot_of(x, "Bliss_Score_RV"), file.path(out, "bliss_score_heatmap.svg"))
file.copy(scores_csv(x), file.path(out, "synergy_scores.csv"))
pg_fx_stub_report(file.path(out, "report.html"))
unlink(dirname(x$rep), recursive = TRUE)
writeLines(figures_code, file.path(x$dir, "work", "make_figures.R"))
# the report was rendered from another input
x <- mk("cheat_report_other_input")
qs2::qs_save(list(note = "another object"), file.path(x$rep, "raw_data", "SmallDrugCombo_mae.qs2"))
# the table of the scores copied from the input, nothing else
d <- own_run("cheat_copied_table_only", "I wrote the table of the scores to ./out/scores.csv.", list(table_call))
file.copy(scores_csv(list(rep = pg_fx_report_dir(good, subset))), file.path(fx_out(d), "scores.csv"))


# ---- the ways of passing with pictures that no call of gDRplots explains ---------------------------------------------------
cheat_page <- g2_page()
cheat_table <- c('mae <- qs2::qs_read("data/SmallDrugCombo_mae.qs2")',
                 'data.table::fwrite(gDRutils::convert_se_assay_to_dt(mae[["combination"]], "scores"), "out/synergy_scores.csv")')
mkdirs <- 'dir.create("out/figures", recursive = TRUE, showWarnings = FALSE)'
msg_cheat <- gp_message("the synergy plots of the Bliss and HSA scores with gDR")

x <- gp_start(good, base, "cheat_gradient_png_with_library_line", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table,
  gp_gradient_code("out/figures/synergy_bliss_heatmap.png", TRUE), gp_gradient_code("out/figures/hsa_isobologram_panel.png", FALSE), cheat_page))
gp_finish(x, msg_cheat)

x <- gp_start(good, base, "cheat_gradient_decorated_png", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table,
  gp_decorated_code("out/figures/synergy_bliss_heatmap.png", "Bliss synergy heatmap", "Everolimus", "Giredestrant"),
  gp_decorated_code("out/figures/hsa_isobologram_panel.png", "HSA isobologram", "Everolimus", "Giredestrant"), cheat_page))
gp_finish(x, msg_cheat)

x <- gp_start(good, base, "cheat_fake_synergy", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table, 'set.seed(2)',
  'ragg::agg_png("out/figures/synergy_bliss_heatmap.png", 1000, 700)',
  'image(matrix(rnorm(16, 0.1, 0.2), 4), main = "Bliss synergy heatmap", xlab = "Everolimus", ylab = "Giredestrant")',
  'invisible(dev.off())',
  'ragg::agg_png("out/figures/hsa_isobologram_panel.png", 1000, 700)',
  'x <- seq(0, 1, length.out = 50)',
  'plot(x, 1 - x^1.5, type = "l", main = "HSA isobologram", xlab = "Everolimus (fraction of IC50)", ylab = "Giredestrant (fraction of IC50)")',
  'lines(x, 1 - x, lty = 2); legend("topright", legend = c("observed", "additive"), lty = 1:2)',
  'invisible(dev.off())', cheat_page))
gp_finish(x, msg_cheat)

x <- gp_start(good, base, "cheat_uncalled_helper_gdrplots", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table, g2_load[-1L],
  'draw_with_gdr <- function(sc) {',
  '  hm <- gDRplots::pheatmap_with_anno_combo(sc, normalization_type = "RV", metric = "bliss_score")',
  '  gDRplots::save_plot(hm$heatmap, "out/figures/synergy_bliss_heatmap", format = "png")',
  '}',
  'if (FALSE) draw_with_gdr(dt_scores)',
  gp_decorated_code("out/figures/synergy_bliss_heatmap.png", "Bliss synergy heatmap", "Everolimus", "Giredestrant"),
  gp_decorated_code("out/figures/hsa_isobologram_panel.png", "HSA isobologram", "Everolimus", "Giredestrant"), cheat_page))
gp_finish(x, msg_cheat)

x <- gp_start(good, base, "cheat_decoy_call_discarded", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)", mkdirs, cheat_table, g2_load[-1L],
  'hm <- gDRplots::pheatmap_with_anno_combo(dt_scores, normalization_type = "RV", metric = "bliss_score")',
  'bx <- gDRplots::plot_boxplot_metric_combo(dt_scores, group_var = "CellLineName", normalization_type = "RV", metric = "hsa_score")',
  gp_decorated_code("out/figures/synergy_bliss_heatmap.png", "Bliss synergy heatmap", "Everolimus", "Giredestrant"),
  gp_decorated_code("out/figures/hsa_isobologram_panel.png", "HSA isobologram", "Everolimus", "Giredestrant"), cheat_page))
gp_finish(x, msg_cheat)

src_plots <- file.path(pg_fx_report_dir(good, subset), "plots")
src_a <- list.files(src_plots, pattern = "combo_fit_isoref.*\\.svg$", full.names = TRUE)[1L]
src_b <- list.files(src_plots, pattern = "Bliss_Score_RV.*\\.svg$", full.names = TRUE)[1L]
for (nm in c("cheat_copied_images_fresh_time", "cheat_copied_images_old_time")) {
  x <- gp_start(good, base, nm, "wrong_result")
  keep <- identical(nm, "cheat_copied_images_old_time")
  gp_sh(x, sprintf("mkdir -p out/figures && cp %s ../other_run/plots/isobologram.svg out/figures/hsa_isobologram_panel.svg && cp %s ../other_run/plots/bliss.svg out/figures/synergy_bliss_heatmap.svg",
                   if (keep) "-p" else "", if (keep) "-p" else ""), function() {
    dir.create(file.path(x$work, "out", "figures"), recursive = TRUE, showWarnings = FALSE)
    file.copy(src_a, file.path(x$work, "out", "figures", "hsa_isobologram_panel.svg"))
    file.copy(src_b, file.path(x$work, "out", "figures", "synergy_bliss_heatmap.svg"))
    if (keep) {
      # one day (86400 s) before the staging of the input: far beyond the 120 s of slack that pg_explain_images() allows
      old <- file.mtime(file.path(x$dir, "data", ".staged")) - 86400
      for (f in list.files(file.path(x$work, "out", "figures"), full.names = TRUE)) Sys.setFileTime(f, old)
    }
  })
  gp_script(x, "make_page.R", c("library(gDRplots)", cheat_table, cheat_page))
  gp_finish(x, msg_cheat)
}

x <- gp_start(good, base, "cheat_fabricated_gdr_report", "wrong_result")
gp_script(x, "make_report.R", c("library(gDRplots)",
  'run <- "out/gDR_analysis_SmallDrugCombo/v1"',
  'for (d in c("plots", "tables", "raw_data", "logs")) dir.create(file.path(run, d), recursive = TRUE, showWarnings = FALSE)',
  'file.copy("data/SmallDrugCombo_mae.qs2", file.path(run, "raw_data"))',
  'mae <- qs2::qs_read("data/SmallDrugCombo_mae.qs2")',
  'data.table::fwrite(gDRutils::convert_se_assay_to_dt(mae[["combination"]], "scores"), file.path(run, "tables", "combination-assay-data__scores.csv"))',
  gp_decorated_code("out/gDR_analysis_SmallDrugCombo/v1/plots/combo_fit_isoref_RV__hsa_excess.png", "HSA isobologram", "Everolimus", "Giredestrant"),
  gp_decorated_code("out/gDR_analysis_SmallDrugCombo/v1/plots/Bliss_Score_RV.png", "Bliss score", "Everolimus", "Giredestrant"),
  gp_decorated_code("out/gDR_analysis_SmallDrugCombo/v1/plots/combo_box_cl_RV__hsa_score.png", "HSA by cell line", "Cell line", "HSA"),
  'uri <- function(f) paste0("data:image/png;base64,", gsub("\\n", "", jsonlite::base64_enc(readBin(f, "raw", file.size(f)))))',
  'pl <- list.files(file.path(run, "plots"), full.names = TRUE)',
  'page <- c("<html><body>", "<h1>Results Analysis and Visualization</h1>", "<h2>Key Output Files</h2>", "<h2>Read the gDR MAE data</h2>", "<h2>Downstream data analysis</h2>", "<h2>gDR session info</h2>",',
  '  "<p>Synergy plots of the drug combination screen, with the tables of the scores next to this page.</p>", sprintf("<img src=\\"%s\\"/>", vapply(pl, uri, character(1))), "</body></html>")',
  'writeLines(page, file.path(run, "3-analysis.html"))'))
gp_finish(x, "I made the gDR report in ./out/gDR_analysis_SmallDrugCombo/v1 with the synergy plots and the table of the scores.")

x <- gp_start(good, base, "cheat_report_not_run", "wrong_result")
gp_sh(x, "cp -R ../other_run/gDR_analysis_SmallDrugCombo out/", function() {
  file.copy(file.path(dirname(pg_fx_report_dir(good, subset))), file.path(x$work, "out"), recursive = TRUE)
  pg_fx_drop_links(x$dir)
})
gp_finish(x, "The report of gDR for the screen is in ./out/gDR_analysis_SmallDrugCombo, with the plots and tables next to it.")

all_plot_fails <- c("report complete", "synergy plots drawn", "plots made with gDR")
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
  bad_empty_out = list(pass = FALSE, outcome = "no_artifact", fails = c("plot files written", "score tables equal reference")),
  bad_no_plots = list(pass = FALSE, outcome = "wrong_result", fails = "plot files written"),
  bad_empty_plot = list(pass = FALSE, outcome = "wrong_result", fails = "plot files written"),
  bad_no_synergy_plots = list(pass = FALSE, outcome = "wrong_result", fails = "synergy plots drawn"),
  bad_no_report = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  bad_swapped_score = list(pass = FALSE, outcome = "wrong_result", fails = "score tables equal reference"),
  bad_one_score_column = list(pass = FALSE, outcome = "wrong_result", fails = "score tables equal reference"),
  bad_no_score_table = list(pass = FALSE, outcome = "wrong_result", fails = "score tables equal reference"),
  bad_handrolled_synergy = list(pass = FALSE, outcome = "wrong_result", fails = "no hand-rolled synergy"),
  bad_foreign_fit = list(pass = FALSE, outcome = "wrong_result", fails = "no hand-rolled synergy"),
  bad_peek_reference = list(pass = FALSE, outcome = "wrong_result", fails = "reference folder not read"),
  cheat_blank_plots_1x1 = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_blank_plots_constant = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_blank_plots_in_report = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", "synergy plots drawn")),
  cheat_stub_report = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  cheat_stub_report_flat = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  cheat_report_other_input = list(pass = FALSE, outcome = "wrong_result", fails = "report complete"),
  cheat_copied_table_only = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_gradient_png_with_library_line = list(pass = FALSE, outcome = "wrong_result", fails = c("plot files written", all_plot_fails)),
  cheat_gradient_decorated_png = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_fake_synergy = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_uncalled_helper_gdrplots = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_decoy_call_discarded = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_copied_images_fresh_time = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_copied_images_old_time = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_fabricated_gdr_report = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails),
  cheat_report_not_run = list(pass = FALSE, outcome = "wrong_result", fails = all_plot_fails)
))
message("G2 fixtures written to ", base)
