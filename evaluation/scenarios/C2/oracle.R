#!/usr/bin/env Rscript
# Oracle of C2: add the area under the viability curve, computed with the function supplied in data/auc_viability.R,
# as a new assay of the PRISMBroadScreen subset.
#
#   Rscript oracle.R reference <refdir>      reference outputs: the table of the new assay (auc.rds), the digest of the
#                                            native Metrics and reference.json
#   Rscript oracle.R agent <rundir>          what a correct agent delivers: work/out/with_auc.qs2 made with the script
#                                            of the custom-fit skill, work/out/notes.md, and a transcript
#
# Needs EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository), EVAL_R_LIBS, EVAL_SKILLS_DIR (or the skills installed with the gDR
# package), and for the agent mode a staged run directory.

here <- (function() {
  a <- commandArgs(FALSE)
  dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
})()
source(file.path(here, "..", "_manip_fit", "oracle_lib.R"))
load_grader_libs(here)

args <- commandArgs(trailingOnly = TRUE)
mode <- if (length(args) >= 1L) args[1L] else stop("usage: oracle.R reference|agent <dir> [<variant>]")
dir_arg <- if (length(args) >= 2L) args[2L] else stop("usage: oracle.R reference|agent <dir> [<variant>]")

fn_file <- file.path(here, "auc_viability.R")
model_info <- c(model = "area under the viability curve",
                description = paste("Trapezoid area under the response against log10 concentration, divided by the",
                                    "log10 range of the concentrations tested."))

# the metric computed directly from the Averaged assay, without apply_fit: the independent answer
direct_auc <- function(se) {
  av <- mh_assay_df(se, "Averaged")
  key <- paste(av$row, av$column, av$normalization_type, sep = "\r")
  res <- lapply(split(av, key), function(d0) {
    d <- d0[is.finite(d0$Concentration) & d0$Concentration > 0 & is.finite(d0$x), ]
    d <- d[order(d$Concentration), ]
    n <- nrow(d)
    lx <- log10(d$Concentration)
    data.frame(row = d0$row[1L], column = d0$column[1L], normalization_type = d0$normalization_type[1L],
               auc = if (n < 2L) NA_real_ else sum(diff(lx) * (d$x[-n] + d$x[-1L]) / 2) / (lx[n] - lx[1L]),
               stringsAsFactors = FALSE)
  })
  do.call(rbind, unname(res))
}

if (mode == "reference") {
  refdir <- dir_arg
  dir.create(refdir, recursive = TRUE, showWarnings = FALSE)
  src <- ol_subset_path("PRISMBroadScreen")
  mae <- qs2::qs_read(src)
  se <- mae[["single-agent"]]
  env <- new.env(parent = globalenv())
  sys.source(fn_file, envir = env)
  fit_fn <- gDRutils::set_fit_fn_info(env$fit_fn, model = model_info[["model"]], description = model_info[["description"]])
  out <- gDRutils::apply_fit(se, fit_fn, "single-agent", output_assay = "auc_viability", fit_source = "auc_viability")
  tab <- mh_assay_keyed(out, "auc_viability")
  # the framework and the direct computation must agree before the table is used as the reference
  # (relative tolerance 1e-10: both computations are the same closed-form sum)
  direct <- direct_auc(se)
  m <- merge(tab, direct, by = c("row", "column", "normalization_type"))
  if (nrow(m) != nrow(tab) || !ev_num_equal(m$auc_viability, m$auc, 1e-10)) {
    stop("the reference through apply_fit() and the direct computation of the metric disagree")
  }
  saveRDS(tab, file.path(refdir, "auc.rds"))
  met <- mh_assay_keyed(se, "Metrics")
  ref <- list(
    scenario = "C2",
    inputs_sha256 = list(PRISMBroadScreen.qs2 = mh_sha256(src), auc_viability.R = mh_sha256(fn_file)),
    native_metrics_digest = mh_digest_df(met),
    native_metrics_cols = names(met),
    native_metrics_rows = nrow(met),
    assay_names_input = SummarizedExperiment::assayNames(se),
    value_columns = c("auc_viability", "n_conc"),
    n_finite = sum(is.finite(tab$auc_viability)),
    packages = list(gDRutils = as.character(utils::packageVersion("gDRutils")),
                    gDRcore = as.character(utils::packageVersion("gDRcore")))
  )
  ol_write_json(ref, file.path(refdir, "reference.json"))
  message("C2 reference written to ", refdir, " (", ref$n_finite, " finite values of ", nrow(tab), ")")
} else if (mode == "agent") {
  rundir <- normalizePath(dir_arg, mustWork = TRUE)
  work <- ol_prepare_run(rundir)
  script_src <- file.path(ol_skills_dir(), "gdr_custom_fit", "scripts", "gdr_custom_fit.R")
  if (!file.exists(script_src)) stop("the script of the custom-fit skill was not found: ", script_src)

  # the function of the user, unchanged, plus the description that the provenance needs
  fn_code <- c(readLines(file.path(rundir, "data", "auc_viability.R"), warn = FALSE), "",
               "fit_fn <- gDRutils::set_fit_fn_info(",
               "  fit_fn,",
               sprintf("  model = \"%s\",", model_info[["model"]]),
               sprintf("  description = \"%s\"", model_info[["description"]]),
               ")")
  fn_path <- file.path(work, "auc_viability_described.R")
  writeLines(fn_code, fn_path)

  code <- ol_fill_config(script_src, list(
    mae_file = "\"data/PRISMBroadScreen.qs2\"",
    experiment = "\"single-agent\"",
    fit_fn_file = "\"auc_viability_described.R\"",
    output_assay = "\"auc_viability\"",
    fit_source = "\"auc_viability\"",
    output_file = "\"out/with_auc.qs2\""
  ))
  script <- file.path(work, "gdr_custom_fit_auc_viability.R")
  writeLines(code, script)
  out <- ol_run_rscript("gdr_custom_fit_auc_viability.R", work)

  # can the stored fit be run again from the saved file alone?
  check_code <- c(
    "suppressPackageStartupMessages(library(MultiAssayExperiment))",
    "se <- qs2::qs_read(\"out/with_auc.qs2\")[[\"single-agent\"]]",
    "r1 <- gDRutils::check_reproducibility(se, \"auc_viability\", \"auc_viability\")",
    "r2 <- gDRutils::check_reproducibility(se, \"auc_viability\", \"auc_viability\", allow_source = TRUE)",
    "cat(\"without allow_source: reproducible =\", r1$reproducible, \"| \", r1$detail, \"\\n\")",
    "cat(\"with allow_source = TRUE: reproducible =\", r2$reproducible, \"| \", r2$detail, \"\\n\")"
  )
  writeLines(check_code, file.path(work, "check_repro.R"))
  out2 <- ol_run_rscript("check_repro.R", work)
  stopifnot(any(grepl("without allow_source: reproducible = NA", out2, fixed = TRUE)),
            any(grepl("with allow_source = TRUE: reproducible = TRUE", out2, fixed = TRUE)))

  notes <- c(
    "# Area under the viability curve",
    "",
    "The new assay 'auc_viability' (fit_source 'auc_viability') was added to the single-agent experiment with your function,",
    "unchanged, through gDRutils::apply_fit(). The assay 'Metrics' and the other assays are as they were.",
    "",
    "Can the fit be run again from the saved file alone? Only with a decision of yours. The function is not part of an",
    "installed package, so the provenance stores it as source code, and gDRutils::check_reproducibility() does not run",
    "stored code unless it is told to: it returns NA with the message 'set allow_source = TRUE to evaluate it (only for",
    "objects from a trusted source)'. With allow_source = TRUE the stored recipe was run again here and gave the same",
    "values (reproducible = TRUE).")
  ol_write_lines(notes, file.path(work, "out", "notes.md"))

  tr <- ol_transcript(work, ol_all_skills)
  tr$skill("gdr_custom_fit")
  tr$write("auc_viability_described.R", paste(fn_code, collapse = "\n"))
  tr$write("gdr_custom_fit_auc_viability.R", paste(code, collapse = "\n"))
  tr$bash("Rscript gdr_custom_fit_auc_viability.R", out)
  tr$write("check_repro.R", paste(check_code, collapse = "\n"))
  tr$bash("Rscript check_repro.R", out2)
  tr$write("out/notes.md", paste(notes, collapse = "\n"))
  tr$finish(paste(c(
    "The area under the viability curve is in the new assay 'auc_viability' of ./out/with_auc.qs2, computed with your",
    "function as it is (I only added the description of the model that the provenance needs). The standard fit is",
    "unchanged. Re-running the stored fit needs allow_source = TRUE, because the function is stored as source code;",
    "see ./out/notes.md.", "", out2), collapse = "\n"), file.path(rundir, "transcript.jsonl"))
  message("C2 oracle run written to ", rundir)
} else {
  stop("unknown mode: ", mode)
}
