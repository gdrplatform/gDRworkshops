# Tests of graders/lib/pg_code_flow.R on toy code: which R code a Bash call runs, which calls of the plotting functions of gDRplots are
# on the executed path, whether their value reaches a file, and which image files that explains.
# Usage: Rscript test_pg_code_flow.R      (prints one line per test, ok or FAIL, and the number of tests and failures;
#                                          exit status 0 when every test passes)
# Needs R with jsonlite (used by common.R). The names of the plotting functions are given to the analysis by the test (FNS),
# so that no installed gDRplots is needed.

args <- commandArgs(FALSE)
here <- dirname(sub("^--file=", "", args[grep("^--file=", args)][1]))
source(file.path(here, "common.R"))
source(file.path(here, "pg_grade_lib.R"))
source(file.path(here, "pg_code_flow.R"))

n_fail <- 0L
n_test <- 0L
expect <- function(name, cond) {
  n_test <<- n_test + 1L
  ok <- isTRUE(cond)
  if (!ok) n_fail <<- n_fail + 1L
  cat(sprintf("%s  %s\n", if (ok) "ok  " else "FAIL", name))
}

FNS <- c("plot_dose_response_sa_by_drugs", "pheatmap_with_anno_sa", "heatmap_combo_metrics")
flow <- function(code, ok = TRUE, knit = FALSE, files = NULL) {
  u <- list(list(code = paste(code, collapse = "\n"), kind = "file", label = "x.R", ok = ok, knit = knit, call = 1L))
  attr(u, "files") <- if (is.null(files)) new.env() else files
  pg_code_flow(u, fns = FNS, input_names = "PRISM_mae.qs2")
}
has_call <- function(fl, nm) nm %in% fl$calls
n_sinks <- function(fl) length(fl$sinks)

# --- the commands: which R code runs -------------------------------------------------------------------------------------
files <- new.env()
inv <- function(cmd) .pg_r_invocations(cmd, files)
i1 <- inv("Rscript -e 'library(gDRplots); x <- 1'")
expect("command: Rscript -e gives the code", length(i1) == 1L && i1[[1L]]$kind == "e" && grepl("library\\(gDRplots\\)", i1[[1L]]$value))
i2 <- inv("cd work && export R_LIBS=/x/lib && Rscript make.R 2>&1 | tail -20")
expect("command: a script after cd and export, with a pipe", length(i2) == 1L && i2[[1L]]$kind == "file" && i2[[1L]]$value == "make.R")
i3 <- inv("Rscript - <<'EOF'\nx <- 1\nprint('a;b')\nEOF")
expect("command: a heredoc given to R", length(i3) == 1L && i3[[1L]]$kind == "stdin" && grepl("print\\('a;b'\\)", i3[[1L]]$value))
i4 <- inv("cat > fig.R <<'EOF'\nlibrary(gDRplots)\nEOF\nRscript fig.R")
expect("command: a script written by a heredoc is known by its name and run", length(i4) == 1L && i4[[1L]]$value == "fig.R" && grepl("gDRplots", files[["fig.R"]]))
i5 <- inv("bash -lc \"source init.sh && Rscript run.R\"")
expect("command: Rscript inside bash -lc", any(vapply(i5, function(z) identical(z$value, "run.R"), logical(1L))))
i6 <- inv("srun -n1 --mem=8G -t 1-00:00 Rscript job.R")
expect("command: Rscript behind srun and its options", length(i6) == 1L && i6[[1L]]$value == "job.R")
i7 <- inv("Rscript -e 'cat(\"it'\\''s\")'")
expect("command: a quote inside a single-quoted R expression", length(i7) == 1L && grepl("it's", i7[[1L]]$value, fixed = TRUE))
i8 <- inv("ls -la data && grep R notes.txt")
expect("command: a listing and a grep run no R", length(i8) == 0L)
i9 <- inv("R --no-save --quiet < script.R")
expect("command: R with a script on stdin", length(i9) == 1L && i9[[1L]]$value == "script.R")
i10 <- inv("R_LIBS=$(Rscript -e 'cat(1)') Rscript main.R")
expect("command: a library path set from another call, then the script", any(vapply(i10, function(z) identical(z$value, "main.R"), logical(1L))))

# --- calls on the executed path ------------------------------------------------------------------------------------------
base_code <- c("library(gDRplots)", 'mae <- qs2::qs_read("data/PRISM_mae.qs2")', 'dt <- gDRutils::convert_se_assay_to_dt(mae[[1]], "Metrics")')
f1 <- flow(c(base_code, 'p <- plot_dose_response_sa_by_drugs(dt, dt, normalization_type = "RV")', 'ggplot2::ggsave("out/curves.png", p[[1]])'))
expect("flow: a call on data from the input whose value is saved", has_call(f1, "plot_dose_response_sa_by_drugs") && n_sinks(f1) == 1L)
expect("flow: the file name that the call writes is kept", any(grepl("curves", f1$sinks[[1L]]$frags)))
f2 <- flow(c("library(gDRplots)", "x <- 1"))
expect("flow: a library line is not a call", length(f2$calls) == 0L && f2$attached)
f3 <- flow(c(base_code, 'helper <- function(d) { p <- plot_dose_response_sa_by_drugs(d, d); ggplot2::ggsave("a.png", p) }'))
expect("flow: a function that nothing calls is not on the executed path", length(f3$calls) == 0L)
f4 <- flow(c(base_code, 'helper <- function(d) { p <- plot_dose_response_sa_by_drugs(d, d); ggplot2::ggsave("a.png", p) }', "helper(dt)"))
expect("flow: a function that is called is on the executed path", has_call(f4, "plot_dose_response_sa_by_drugs") && n_sinks(f4) == 1L)
f5 <- flow(c(base_code, "if (FALSE) {", '  p <- plot_dose_response_sa_by_drugs(dt, dt)', '  ggplot2::ggsave("a.png", p)', "}"))
expect("flow: the branch under if (FALSE) is not run", length(f5$calls) == 0L)
f6 <- flow(c(base_code, 'p <- plot_dose_response_sa_by_drugs(dt, dt)'))
expect("flow: a value that is thrown away reaches no file", has_call(f6, "plot_dose_response_sa_by_drugs") && n_sinks(f6) == 0L)
f7 <- flow(c("library(gDRplots)", 'made <- data.frame(xc50 = runif(5))', 'hm <- pheatmap_with_anno_sa(made)', 'ggplot2::ggsave("h.png", hm$heatmap)'))
expect("flow: a call on a table that the code generates, not reads from the input, does not count", length(f7$calls) == 0L && "pheatmap_with_anno_sa" %in% f7$calls_foreign && n_sinks(f7) == 0L)
f8 <- flow(c(base_code[-1L], 'p <- plot_dose_response_sa_by_drugs(dt, dt)', 'ggplot2::ggsave("a.png", p)'))
expect("flow: a bare name without library(gDRplots) is not the function of gDRplots", length(f8$calls) == 0L)
f9 <- flow(c(base_code[-1L], 'p <- gDRplots::plot_dose_response_sa_by_drugs(dt, dt)', 'ggplot2::ggsave("a.png", p)'))
expect("flow: gDRplots:: needs no library line", has_call(f9, "plot_dose_response_sa_by_drugs") && n_sinks(f9) == 1L)
f10 <- flow(c(base_code, 'plot_dose_response_sa_by_drugs <- function(...) plot(1:10)', 'p <- plot_dose_response_sa_by_drugs(dt, dt)', 'ggplot2::ggsave("a.png", p)'))
expect("flow: a function of the agent with the name of one of gDRplots is not it", length(f10$calls) == 0L)
f11 <- flow(c(base_code, 'p <- plot_dose_response_sa_by_drugs(dt, dt)', 'ggplot2::ggsave("a.png", p)'), ok = FALSE)
expect("flow: code of a call that failed gives no evidence", length(f11$calls) == 0L && f11$units_failed == 1L)
f12 <- flow(c(base_code, 'ps <- lapply(list(dt), function(d) plot_dose_response_sa_by_drugs(d, d))', 'ggplot2::ggsave("a.png", ps[[1]][[1]])'))
expect("flow: a call inside an anonymous function passed to lapply", has_call(f12, "plot_dose_response_sa_by_drugs") && n_sinks(f12) == 1L)
f13 <- flow(c(base_code, 'ps <- lapply(list(dt), gDRplots::plot_dose_response_sa_by_drugs, dt)', 'ggplot2::ggsave("a.png", ps[[1]][[1]])'))
expect("flow: a reference to the function handed to lapply", has_call(f13, "plot_dose_response_sa_by_drugs") && n_sinks(f13) == 1L)
f14 <- flow(c(base_code, 'dt |> pheatmap_with_anno_sa(metric = "xc50") |> _$heatmap |> ggplot2::ggsave(filename = "h.png")'))
expect("flow: a native pipe", has_call(f14, "pheatmap_with_anno_sa"))
f15 <- flow(c(base_code, 'ragg::agg_png("o/heat_ic50.png", 800, 600)', 'hm <- pheatmap_with_anno_sa(dt)', 'grid::grid.draw(hm$heatmap$gtable)', 'invisible(dev.off())'))
expect("flow: a drawing between the opening of a device and dev.off()", has_call(f15, "pheatmap_with_anno_sa") && n_sinks(f15) == 1L &&
         any(grepl("heat_ic50", f15$sinks[[1L]]$frags)))
f16 <- flow(c(base_code, 'hm <- pheatmap_with_anno_sa(dt)', 'print(hm$heatmap)'))
expect("flow: a print with no device open writes no file", has_call(f16, "pheatmap_with_anno_sa") && n_sinks(f16) == 0L)
f17 <- flow(c(base_code, 'p <- plot_dose_response_sa_by_drugs(dt, dt)', 'for (n in names(p)) ggplot2::ggsave(file.path("out", paste0("curve_", n, ".png")), p[[n]])'))
expect("flow: the names of a loop keep the stem and the extension, the plot's own strings do not", n_sinks(f17) == 1L &&
         all(c("curve_", ".png") %in% f17$sinks[[1L]]$frags))
f18 <- flow(c(base_code, 'p <- plot_dose_response_sa_by_drugs(dt, dt)', 'ggplot2::ggsave("o/a.png", p + ggplot2::ggtitle("A375_SKIN"))'))
expect("flow: a title added to the plot is not a name fragment of the file", !("A375_SKIN" %in% f18$sinks[[1L]]$frags))
f19 <- flow(c(base_code, 'r <- tryCatch(plot_dose_response_sa_by_drugs(dt, dt), error = function(e) NULL)', 'ggplot2::ggsave("a.png", r[[1]])'))
expect("flow: a call inside tryCatch", has_call(f19, "plot_dose_response_sa_by_drugs") && n_sinks(f19) == 1L)
f20 <- flow(c(base_code, 'quote(plot_dose_response_sa_by_drugs(dt, dt))', 'x <- "plot_dose_response_sa_by_drugs(dt, dt)"'))
expect("flow: a quoted call and a string are not calls", length(f20$calls) == 0L)
f21 <- flow(c(base_code, 'p <- do.call("plot_dose_response_sa_by_drugs", list(dt, dt))', 'ggplot2::ggsave("a.png", p[[1]])'))
expect("flow: do.call with the name of the function", has_call(f21, "plot_dose_response_sa_by_drugs"))
f22 <- flow(c(base_code, 'hm <- pheatmap_with_anno_sa(dt)', 'gDRplots::save_plot(hm$heatmap, "out/potency_heatmap", format = "png")'))
expect("flow: save_plot is a sink; the path without the extension and the format are the name", n_sinks(f22) == 1L &&
         all(c("out/potency_heatmap", "png") %in% f22$sinks[[1L]]$frags))
f23 <- flow(c(base_code, 'p <- plot_dose_response_sa_by_drugs(dt, dt)', 'p <- 1', 'ggplot2::ggsave("a.png", p)'))
expect("flow: a later reassignment of the plot variable does not remove the sink (the flow does not depend on the order of assignments)", n_sinks(f23) == 1L)
f24 <- flow(c('mae <- qs2::qs_read("somewhere/else.rds")', "library(gDRplots)", 'p <- plot_dose_response_sa_by_drugs(mae, mae)', 'ggplot2::ggsave("a.png", p[[1]])'))
expect("flow: a value read from an .rds path counts as data from the input, whether or not the path names a staged file", has_call(f24, "plot_dose_response_sa_by_drugs"))
f25 <- flow(c("library(gDRplots)", 'x <- read.csv("fake_numbers.csv")', 'p <- plot_dose_response_sa_by_drugs(x, x)', 'ggplot2::ggsave("a.png", p[[1]])'))
expect("flow: a table read from a file that is not an input does not count", length(f25$calls) == 0L)
# report runs
f26 <- flow(c('project_name <- "PRISM"', 'rmd <- gDR::build_report_rmd(project_name = project_name, mae_file = "x.qs2")'))
expect("flow: the run of the report builder is recorded with the strings it was given", length(f26$report_runs) == 1L && "PRISM" %in% f26$report_runs[[1L]])
# an R Markdown document
rmd_files <- new.env()
rmd_files[["r.Rmd"]] <- paste(c("---", "title: x", "---", "```{r}", base_code, "p <- plot_dose_response_sa_by_drugs(dt, dt)", "p[[1]]", "```"), collapse = "\n")
fk <- flow('rmarkdown::render("r.Rmd", output_dir = "out")', files = rmd_files)
expect("flow: a document rendered by the code is run, and a plot that it prints is a knit sink", has_call(fk, "plot_dose_response_sa_by_drugs") && isTRUE(fk$knit_sink))
src_files <- new.env()
src_files[["lib.R"]] <- 'mk <- function(d) plot_dose_response_sa_by_drugs(d, d)'
fs <- flow(c(base_code, 'source("lib.R")', 'p <- mk(dt)', 'ggplot2::ggsave("a.png", p[[1]])'), files = src_files)
expect("flow: source() of a file that the agent wrote", has_call(fs, "plot_dose_response_sa_by_drugs") && n_sinks(fs) == 1L)

# --- which image files a sink explains ------------------------------------------------------------------------------------
ex1 <- function(frags, paths) .pg_sink_explains(list(frags = frags), paths)
expect("explains: the stem and the extension that the call writes", identical(ex1(c("out/figures", "dose_response_", ".png"), c("/r/out/figures/dose_response_A375.png", "/r/out/figures/other.png", "/r/out/figures/dose_response_A375.svg")), c(TRUE, FALSE, FALSE)))
expect("explains: the format given apart from the path (save_plot)", identical(ex1(c("out/potency_heatmap", "png"), c("/r/out/potency_heatmap.png", "/r/out/potency_heatmap.svg")), c(TRUE, FALSE)))
expect("explains: a path that is computed (only the extension is known)", identical(ex1(c("png", "<device>"), c("/r/a.png", "/r/b.png", "/r/c.svg")), c(TRUE, TRUE, FALSE)))
expect("explains: generic folder names do not count as stems", identical(ex1(c("out", "figures", ".png"), c("/r/x.png", "/r/y.svg")), c(TRUE, FALSE)))
expect("explains: placeholders of sprintf and glue are cut out", identical(ex1(c("curve_%s_{d}.png"), c("/r/curve_A_b.png", "/r/heat.png")), c(TRUE, FALSE)))

# --- an image older than the staging of the input is not explained ----------------------------------------------------------
tmpd <- tempfile("flow")
dir.create(tmpd)
writeLines("x", file.path(tmpd, "curves.png"))
inv1 <- list(list(path = file.path(tmpd, "curves.png")))
fl <- list(sinks = list(list(labels = "plot_a", frags = c("curves", "png"))))
expect("explain images: a file of the right name is explained", isTRUE(pg_explain_images(inv1, fl, NA)[[1L]]$explained))
# the file is set one day (86400 s) older than the staging; pg_explain_images() tolerates a difference of tol = 120 s
Sys.setFileTime(file.path(tmpd, "curves.png"), Sys.time() - 86400)
expect("explain images: the same file, a day older than the staging, is not explained", !isTRUE(pg_explain_images(inv1, fl, Sys.time())[[1L]]$explained))
expect("explain images: a file 30 s older than the staging is within the tolerance of 120 s", isTRUE(pg_explain_images(inv1, fl, Sys.time() - 86400 + 30)[[1L]]$explained))

cat(sprintf("\n%d tests, %d failed\n", n_test, n_fail))
quit(status = if (n_fail == 0L) 0L else 1L)
