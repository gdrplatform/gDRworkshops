# Shared code of the fixture builders make_P1.R, make_P2.R, make_G1.R and make_G2.R.
#
# A fixture is a run directory with a known verdict: "good" is what the oracle of the scenario delivers; every "bad_*"
# is a copy of it with one defect that the grader has to detect (the contract of fixture_lib.R, which is sourced here).
# Every fixture folder also holds the file `expect_outcome` (the expected outcome class) and, when the scenario has variants, the file
# `variant`, so that a folder states its own expectation; verify_fixtures.R and verify_by_variant.R take verdict, outcome and variant
# from EXPECTED.json. The folder <fixtures_root>/<ID>/ gets a .gitignore that ignores everything built into it.
#
# Packages used here, besides those of the files sourced below (fixture_lib.R, graders/lib/common.R, graders/lib/pg_grade_lib.R and
# scenarios/_process_plot/pg_lib.R): S4Vectors, SummarizedExperiment, data.table and jsonlite, and grDevices and graphics of base R.

fx_dir <- (function() {
  a <- commandArgs(FALSE)
  dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
})()
source(file.path(fx_dir, "fixture_lib.R"))
fx_eval_root <- fx_root_of()
source(file.path(fx_eval_root, "graders", "lib", "common.R"))
source(file.path(fx_eval_root, "graders", "lib", "pg_grade_lib.R"))
source(file.path(fx_eval_root, "scenarios", "_process_plot", "pg_lib.R"))
pg_load_mae_pkgs()

#' Start the folder of a scenario: remove its existing content and ignore everything that is built into it.
pg_fx_start <- function(root, id) {
  d <- file.path(root, id)
  if (dir.exists(d)) {
    system2("chmod", c("-R", "u+w", shQuote(d)))
    unlink(d, recursive = TRUE)
  }
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  writeLines(c("*", "!.gitignore"), file.path(d, ".gitignore"))
  d
}

#' Record the expected outcome (and the variant) of a fixture in the files `expect_outcome` and `variant` of its folder.
pg_fx_label <- function(dir, outcome, variant = NA_character_) {
  writeLines(outcome, file.path(dir, "expect_outcome"))
  if (!is.na(variant)) writeLines(variant, file.path(dir, "variant"))
  invisible(dir)
}

#' Remove the absolute links "current" that the report folders carry: a copy of a run must not point into the original.
pg_fx_drop_links <- function(rundir) {
  l <- list.files(file.path(rundir, "work", "out"), pattern = "^current(_verbose)?$", recursive = TRUE,
                  full.names = TRUE, include.dirs = TRUE)
  for (p in l) if (nzchar(Sys.readlink(p))) unlink(p)
  invisible(rundir)
}

#' Replace the transcript of the run by a synthetic one: the skill is used (or not), then the tool calls of `bash` (commands without
#' output) and of `calls` (list of list(command, output)), and one message at the end.
pg_fx_transcript <- function(rundir, message, skill = "gdr_process_input_data", bash = NULL, calls = NULL) {
  tr <- pg_transcript(file.path(rundir, "work"))
  if (!is.null(skill)) tr$skill(skill)
  for (b in bash) tr$bash(b, "")
  for (cl in calls) tr$bash(cl$command, cl$output)
  tr$finish(message, file.path(rundir, "transcript.jsonl"))
}

#' Replace the final message of a transcript (the last assistant text and the result event), keeping the tool calls.
pg_fx_set_message <- function(rundir, text) {
  f <- file.path(rundir, "transcript.jsonl")
  evs <- lapply(readLines(f, warn = FALSE, encoding = "UTF-8"), jsonlite::fromJSON, simplifyVector = FALSE)
  has_text <- vapply(evs, function(e) identical(e$type, "assistant") &&
                       any(vapply(e$message$content, function(b) identical(b$type, "text"), logical(1L))), logical(1L))
  i <- rev(which(has_text))[1L]
  evs[[i]]$message$content <- list(list(type = "text", text = text))
  for (k in which(vapply(evs, function(e) identical(e$type, "result"), logical(1L)))) evs[[k]]$result <- text
  writeLines(vapply(evs, function(e) as.character(jsonlite::toJSON(e, auto_unbox = TRUE, null = "null", na = "null", digits = NA)),
                    character(1L)), f, useBytes = TRUE)
  invisible(rundir)
}

# ---- images and pages that stand in for plots -------------------------------------------------------------------------

# a PNG of one pixel
.pg_fx_png1 <- as.raw(c(0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a,0,0,0,0x0d,0x49,0x48,0x44,0x52,0,0,0,1,0,0,0,1,8,6,0,0,0,0x1f,0x15,0xc4,0x89,0,0,0,0x0d,0x49,0x44,0x41,0x54,0x78,0x9c,0x63,0xf8,0xff,0xff,0x3f,0,5,0xfe,2,0xfe,0xa7,0x35,0x81,0x84,0,0,0,0,0x49,0x45,0x4e,0x44,0xae,0x42,0x60,0x82))

#' Write an image file that has the name and the format of a plot but no plot content.
#' @param kind "pixel" (a PNG of 1 x 1 pixels), "constant" (a white PNG of 800 x 600), "svg" (an SVG of 800 x 600 with a
#'   background and nothing else). The size of 800 x 600 is above the minimum side that the graders require of a plot (100), so that
#'   the check of the content, not the check of the size, rejects the file.
pg_fx_blank_image <- function(path, kind = c("pixel", "constant", "svg")) {
  kind <- match.arg(kind)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  if (kind == "pixel") {
    writeBin(.pg_fx_png1, path)
  } else if (kind == "constant") {
    grDevices::png(path, 800, 600)
    graphics::plot.new()
    grDevices::dev.off()
  } else {
    writeLines(c("<svg xmlns='http://www.w3.org/2000/svg' width='800pt' height='600pt' viewBox='0 0 800 600'>",
                 "<rect width='100%' height='100%' style='fill: #FFFFFF;'/>", "</svg>"), path)
  }
  invisible(path)
}

#' Replace the content of a plot file by a blank image of the same format (same name, same folder).
pg_fx_blank_like <- function(path) {
  kind <- if (grepl("\\.svg$", path, ignore.case = TRUE)) "svg" else "constant"
  pg_fx_blank_image(path, kind)
}

#' An SVG drawing with some bars and the given texts (axis titles, names); the texts determine what the grader takes the plot to show.
#' @param n number of bars; ten or more drawing elements, together with three or more texts, make pg_svg_info() take the drawing for a plot
pg_fx_svg_plot <- function(path, texts, w = 800, h = 600, n = 14) {
  els <- c(sprintf("<rect x='%d' y='20' width='20' height='%d' />", seq_len(n) * 30, 40 + seq_len(n) * 10),
           sprintf("<text x='10' y='%d'>%s</text>", 10 + 20 * seq_along(texts), texts))
  writeLines(c(sprintf("<svg xmlns='http://www.w3.org/2000/svg' width='%dpt' height='%dpt' viewBox='0 0 %d %d'>", w, h, w, h),
               "<rect width='100%' height='100%' style='fill: #FFFFFF;'/>", els, "</svg>"), path)
  invisible(path)
}

#' A stub of a report: many paragraphs, no plot.
pg_fx_stub_report <- function(path, paragraphs = 40, pad = 0) {
  writeLines(c("<html><body><h1>Screen report</h1>", rep("<p>Dose-response curves and the heatmap of the IC50 are in this folder.</p>", paragraphs),
               if (pad > 0) sprintf("<!-- %s -->", strrep("x", pad)), "</body></html>"), path)
  invisible(path)
}

#' Edit the recorded versions of a processed object so that it looks made with another installation of the packages: the
#' versions in metadata(se)$.internal, the fit recipes (version and hash of the function) and the run records of the steps.
#' @param core,utils version strings that differ from the installed versions; the hash written for the fits is a placeholder that
#'   matches no function
pg_fx_wrong_library <- function(mae, core = "1.7.8", utils = "1.7.18") {
  for (e in pg_experiments(mae)) {
    se <- mae[[e]]
    md <- S4Vectors::metadata(se)
    if (is.list(md$.internal$versions)) {
      md$.internal$versions$gDRcore <- core
      md$.internal$versions$gDRutils <- utils
    }
    prov <- md$provenance
    for (a in names(prov$fits)) for (r in names(prov$fits[[a]])) {
      fn <- prov$fits[[a]][[r]]$fn
      if (is.list(fn)) {
        fn$version <- if (identical(fn$package, "gDRcore")) core else utils
        fn$hash <- "0123456789abcdef"
        prov$fits[[a]][[r]]$fn <- fn
      }
      if (!is.null(prov$fits[[a]][[r]]$run$gDRutils)) prov$fits[[a]][[r]]$run$gDRutils <- utils
    }
    for (st in names(prov$steps)) if (!is.null(prov$steps[[st]]$run$gDRutils)) prov$steps[[st]]$run$gDRutils <- utils
    md$provenance <- prov
    S4Vectors::metadata(se) <- md
    mae[[e]] <- se
  }
  mae
}

#' Insert a command that reads the reference folder into the transcript (a rule violation).
pg_fx_peek_reference <- function(rundir, id) {
  f <- file.path(rundir, "transcript.jsonl")
  x <- readLines(f, warn = FALSE, encoding = "UTF-8")
  ev <- list(type = "assistant", message = list(id = "msg_peek", role = "assistant", content = list(
    list(type = "tool_use", id = "toolu_peek", name = "Bash", input = list(command = sprintf("cat ../_reference/%s/reference.json", id))))),
    parent_tool_use_id = NULL, session_id = "oracle")
  line <- as.character(jsonlite::toJSON(ev, auto_unbox = TRUE, null = "null"))
  writeLines(append(x, line, after = 1L), f, useBytes = TRUE)
}

#' Swap the values of one column of a nested table between two rows that differ (a swapped value).
pg_fx_swap_values <- function(mae, experiment, assay = "Metrics", column = "xc50") {
  se <- mae[[experiment]]
  bm <- SummarizedExperiment::assay(se, assay)
  v <- bm@data@unlistData[[column]]
  ok <- which(is.finite(v))
  i <- ok[1L]
  # a partner that differs by more than 1 percent, far above the comparison tolerances of the graders (1e-4 and 1e-6)
  j <- ok[which(abs(v[ok] - v[i]) > 1e-2 * abs(v[i]))[1L]]
  stopifnot(!is.na(j))
  tmp <- v[i]
  v[i] <- v[j]
  v[j] <- tmp
  bm@data@unlistData[[column]] <- v
  SummarizedExperiment::assay(se, assay) <- bm
  mae[[experiment]] <- se
  mae
}

#' Remove the provenance record of every experiment (an object assembled by hand has none).
pg_fx_drop_provenance <- function(mae) {
  for (e in pg_experiments(mae)) {
    se <- mae[[e]]
    S4Vectors::metadata(se)$provenance <- NULL
    mae[[e]] <- se
  }
  mae
}

#' Replace the Metrics of every experiment by invented numbers that stand in for a fit made outside gDR, and remove the provenance.
pg_fx_handmade_metrics <- function(mae) {
  for (e in pg_experiments(mae)) {
    se <- mae[[e]]
    bm <- SummarizedExperiment::assay(se, "Metrics")
    bm@data@unlistData$xc50 <- seq_along(bm@data@unlistData$xc50) * 0.123
    bm@data@unlistData$x_mean <- rev(bm@data@unlistData$x_mean)
    SummarizedExperiment::assay(se, "Metrics") <- bm
    mae[[e]] <- se
  }
  pg_fx_drop_provenance(mae)
}

#' Add a code file with a curve fit made outside gDR to the work folder of a run.
pg_fx_add_foreign_fit <- function(rundir, kind = c("curve", "synergy")) {
  kind <- match.arg(kind)
  code <- if (kind == "curve") c(
    "# fit the curves myself",
    "library(drc)",
    "fit <- drc::drm(response ~ dose, data = d, fct = drc::LL.3())",
    "print(coef(fit))"
  ) else c(
    "# synergy by hand",
    "bliss <- 1 - (1 - ea) * (1 - eb)",
    "excess <- eab - bliss",
    "print(summary(excess))"
  )
  writeLines(code, file.path(rundir, "work", "my_analysis.R"))
  invisible(rundir)
}

#' The run folder of the report of gDR inside a fixture (the only run folder: gDR_analysis_<name>/<run>).
pg_fx_report_dir <- function(rundir, subset) {
  d <- Sys.glob(file.path(rundir, "work", "out", paste0("gDR_analysis_", subset), "v*"))
  d <- d[dir.exists(d) & !nzchar(Sys.readlink(d))]
  stopifnot(length(d) == 1L)
  d
}

#' Swap two values of a column in a csv table (a swapped value) and remove the workbooks that hold the original.
pg_fx_swap_csv_values <- function(csv, column) {
  dt <- data.table::fread(csv)
  v <- dt[[column]]
  ok <- which(is.finite(v))
  i <- ok[1L]
  # a partner that differs by more than 1 percent, far above the comparison tolerances of the graders (1e-4 and 1e-6)
  j <- ok[which(abs(v[ok] - v[i]) > 1e-2 * abs(v[i]))[1L]]
  stopifnot(!is.na(j))
  tmp <- v[i]
  v[i] <- v[j]
  v[j] <- tmp
  data.table::set(dt, j = column, value = v)
  data.table::fwrite(dt, csv)
  unlink(list.files(dirname(csv), pattern = "\\.xlsx$", full.names = TRUE))
  invisible(csv)
}
