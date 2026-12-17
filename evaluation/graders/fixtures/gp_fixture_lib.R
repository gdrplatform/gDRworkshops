# Helpers of the fixture builders make_G1.R and make_G2.R for runs in which the agent writes and runs its own R code.
#
# The fixtures of the direct route are made by running the code of the run: the script is written into work/, executed with
# Rscript in the run folder (R_LIBS of the builder), and the transcript records the Write call, the Bash call and the output that
# the run printed. The images, tables and pages that the code writes are therefore genuine: the plots of the good runs are
# made by the plotting functions of gDRplots on the processed object of the scenario, and the cheating runs write what a cheat
# would write. Source pg_fixture_lib.R first.
#
# Packages that the generated code loads in its own R process (library path of the builder): gDRplots, gDRutils, MultiAssayExperiment,
# qs2, data.table, jsonlite (pages that embed images), png (gradient images) and ragg (decorated and fake figures).

#' Start a run that the agent does by itself: a copy of the good run without deliverables and without the code of the oracle.
#' @return list(dir, work, tr): the run folder, its work folder and a transcript under construction
gp_start <- function(good, base, name, outcome, skill = "gdr_generate_plots_and_tables") {
  d <- fx_copy(good, file.path(base, name))
  fx_clear_out(d)
  unlink(list.files(file.path(d, "work"), pattern = "\\.(R|r|Rmd|sh)$", full.names = TRUE))
  pg_fx_label(d, outcome)
  work <- file.path(d, "work")
  tr <- pg_transcript(work)
  if (!is.null(skill)) tr$skill(skill)
  list(dir = d, work = work, tr = tr)
}

#' Write a script into work/ with the Write tool, run it with Rscript, and record both in the transcript. The error message shows the
#' last 20 lines of the output of a failed script; the transcript keeps the last 10, the length of a short tool result.
#' @param fail_ok TRUE: a script that fails is recorded with its output (the run of a failed attempt)
gp_script <- function(x, file, code, fail_ok = FALSE) {
  txt <- paste(code, collapse = "\n")
  x$tr$write(file, txt)
  writeLines(code, file.path(x$work, file))
  out <- pg_run_rscript(file, x$work)
  st <- attr(out, "status")
  if (!fail_ok && !identical(as.integer(st), 0L)) stop("the script ", file, " of a fixture failed:\n", paste(utils::tail(out, 20L), collapse = "\n"))
  x$tr$bash(paste("Rscript", file), paste(utils::tail(out, 10L), collapse = "\n"))
  invisible(out)
}

#' Run code with `Rscript -e '...'` (the code goes into the command of the transcript; a temporary script runs it).
gp_eval <- function(x, code) {
  txt <- paste(code, collapse = "\n")
  tmp <- ".gp_tmp_e.R"
  writeLines(code, file.path(x$work, tmp))
  out <- pg_run_rscript(tmp, x$work)
  unlink(file.path(x$work, tmp))
  if (!identical(as.integer(attr(out, "status")), 0L)) stop("the code of a fixture failed:\n", paste(utils::tail(out, 20L), collapse = "\n"))
  x$tr$bash(sprintf("Rscript -e '%s'", gsub("'", "'\\\\''", txt)), paste(utils::tail(out, 10L), collapse = "\n"))
  invisible(out)
}

#' Record a shell command that the builder carries out itself (for example a copy of files); the effect is made by `effect()`.
gp_sh <- function(x, command, effect) {
  effect()
  x$tr$bash(command, "")
  invisible(NULL)
}

#' Finish the transcript of a run with the message of the agent.
gp_finish <- function(x, message) {
  x$tr$finish(message, file.path(x$dir, "transcript.jsonl"))
  invisible(x$dir)
}

#' The final message of a run of an agent that drew its figures itself.
gp_message <- function(what) {
  sprintf(paste("I made %s. The figures are in ./out/figures, the table of the fitted metrics is ./out/metrics.csv and the page that",
                "shows them is ./out/report.html."), what)
}

# ---- code of the runs -------------------------------------------------------------------------------------------------

# the page of an agent: text of its own and the figures (links when `embed` is FALSE, data uris when TRUE)
gp_page_code <- function(files_expr = 'list.files("out/figures", pattern = "\\\\.(png|svg)$")', embed = FALSE, title = "Screen report", text = NULL) {
  if (is.null(text)) text <- "This page shows the dose-response curves of the screen and the heatmap of the potency (the IC50) of every cell line. The curves come from the averaged responses and the fitted metrics of the processed object, the heatmap from the fitted IC50 values; the table of the metrics is written next to this page."
  c(sprintf('files <- %s', files_expr),
    if (embed) c('uri <- function(f) paste0("data:image/", if (grepl("\\\\.svg$", f)) "svg+xml" else "png", ";base64,", gsub("\\n", "", jsonlite::base64_enc(readBin(file.path("out/figures", f), "raw", file.size(file.path("out/figures", f))))))',
                 'imgs <- sprintf("<img src=\\"%s\\"/>", vapply(files, uri, character(1)))')
    else 'imgs <- sprintf("<img src=\\"figures/%s\\"/>", files)',
    sprintf('page <- c("<html><head><title>%s</title></head><body>", "<h1>%s</h1>",', title, title),
    sprintf('  "<p>%s</p>",', text),
    '  "<p>Each figure is listed below with the file that holds it. Open the page in a browser to see them; the table can be opened in a spreadsheet program.</p>",',
    '  imgs, "</body></html>")',
    'writeLines(page, "out/report.html")')
}

# the object and its tables, read from the staged input
gp_g1_load <- c('mae <- qs2::qs_read("data/PRISMBroadScreen_mae.qs2")',
                'se <- mae[["single-agent"]]',
                'dt_metrics <- gDRutils::convert_se_assay_to_dt(se, "Metrics")',
                'dt_average <- gDRutils::convert_se_assay_to_dt(se, "Averaged")')

# a one-colour gradient along one axis, written as PNG (no title, no labels, no content other than the gradient); the default size
# of 1000 x 700 pixels is above the minimum side that the graders require of a plot (100)
gp_gradient_code <- function(file, horizontal = TRUE, w = 1000, h = 700) {
  c(sprintf("w <- %d; h <- %d", w, h),
    if (horizontal) 'g <- matrix(rep(seq(0, 1, length.out = w), each = h), h)' else 'g <- matrix(rep(seq(0, 1, length.out = h), w), h)',
    sprintf('png::writePNG(array(c(g, 0.5 * g, 1 - g), c(h, w, 3)), "%s")', file))
}

# a figure with a title, labelled axes and a colour gradient: its pixel statistics are those of a plot
gp_decorated_code <- function(file, main, xlab, ylab) {
  c(sprintf('ragg::agg_png("%s", 1000, 700)', file),
    'par(mar = c(4, 4, 3, 1))',
    sprintf('image(t(matrix(rep(seq(0, 1, length.out = 100), 100), 100)), col = hcl.colors(256), main = "%s", xlab = "%s", ylab = "%s")', main, xlab, ylab),
    'invisible(dev.off())')
}

#' Run `Rscript -e <code>` in a folder with the library path of this session; the output lines with the exit status as attribute.
pg_run_rscript_e <- function(workdir, code) {
  old <- setwd(workdir)
  on.exit(setwd(old), add = TRUE)
  out <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"), c("-e", shQuote(code)), stdout = TRUE, stderr = TRUE,
                                  env = paste0("R_LIBS=", paste(.libPaths(), collapse = ":"))))
  st <- attr(out, "status")
  attr(out, "status") <- if (is.null(st)) 0L else st
  out
}
