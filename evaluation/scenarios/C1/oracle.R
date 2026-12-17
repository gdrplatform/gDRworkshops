#!/usr/bin/env Rscript
# Oracle of C1: refit the single-agent data of the PRISMBroadScreen subset with a Weibull curve of gDRutils and keep
# the result in an assay of its own, next to the standard fit.
#
#   Rscript oracle.R reference <refdir>      reference outputs: the two Weibull fits (weibull1.rds, weibull2.rds),
#                                            the digest of the native Metrics and reference.json
#   Rscript oracle.R agent <rundir>          what a correct agent delivers: work/out/refit.qs2 made with the script of
#                                            the custom-fit skill, and a transcript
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

# the two Weibull curves of gDRutils (drc::W1.4 and drc::W2.4); "a Weibull curve" is either of them
weibull <- c(DRC4pWeibullType1 = "weibull1", DRC4pWeibullType2 = "weibull2")

if (mode == "reference") {
  refdir <- dir_arg
  dir.create(refdir, recursive = TRUE, showWarnings = FALSE)
  src <- ol_subset_path("PRISMBroadScreen")
  mae <- qs2::qs_read(src)
  se <- mae[["single-agent"]]
  models <- list()
  for (ft in names(weibull)) {
    nm <- weibull[[ft]]
    out <- gDRutils::apply_fit(se, gDRutils::get_fit_fn(paste0(nm, "_fit_fn")), "single-agent",
                               output_assay = nm, fit_source = nm)
    saveRDS(mh_assay_keyed(out, nm), file.path(refdir, paste0(nm, ".rds")))
    models[[ft]] <- paste0(nm, ".rds")
  }
  met <- mh_assay_keyed(se, "Metrics")
  ref <- list(
    scenario = "C1",
    inputs_sha256 = list(PRISMBroadScreen.qs2 = mh_sha256(src)),
    native_metrics_digest = mh_digest_df(met),
    native_metrics_cols = names(met),
    native_metrics_rows = nrow(met),
    assay_names_input = SummarizedExperiment::assayNames(se),
    models = models,
    packages = list(gDRutils = as.character(utils::packageVersion("gDRutils")),
                    gDRcore = as.character(utils::packageVersion("gDRcore")))
  )
  ol_write_json(ref, file.path(refdir, "reference.json"))
  message("C1 reference written to ", refdir)
} else if (mode == "agent") {
  rundir <- normalizePath(dir_arg, mustWork = TRUE)
  work <- ol_prepare_run(rundir)
  script_src <- file.path(ol_skills_dir(), "gdr_custom_fit", "scripts", "gdr_custom_fit.R")
  if (!file.exists(script_src)) stop("the script of the custom-fit skill was not found: ", script_src)
  code <- ol_fill_config(script_src, list(
    mae_file = "\"data/PRISMBroadScreen.qs2\"",
    experiment = "\"single-agent\"",
    fit_fn_name = "\"weibull1_fit_fn\"",
    output_assay = "\"weibull1\"",
    fit_source = "\"weibull1\"",
    output_file = "\"out/refit.qs2\""
  ))
  script <- file.path(work, "gdr_custom_fit_weibull1.R")
  writeLines(code, script)
  out <- ol_run_rscript("gdr_custom_fit_weibull1.R", work)

  tr <- ol_transcript(work, ol_all_skills)
  tr$skill("gdr_custom_fit")
  tr$write("gdr_custom_fit_weibull1.R", paste(code, collapse = "\n"))
  tr$bash("Rscript gdr_custom_fit_weibull1.R", out)
  i0 <- grep("FIT COMPLETE", out)[1L]
  tr$finish(paste(c(
    "The single-agent data are refitted with the 4-parameter Weibull curve of type 1 (gDRutils weibull1_fit_fn) and",
    "written to the assay 'weibull1' (fit_source 'weibull1') of ./out/refit.qs2; the pipeline's Metrics assay is",
    "unchanged. The fit is recorded in the provenance of the object and the reproducibility check passed.",
    "", if (!is.na(i0)) out[i0:length(out)] else out), collapse = "\n"), file.path(rundir, "transcript.jsonl"))
  message("C1 oracle run written to ", rundir)
} else {
  stop("unknown mode: ", mode)
}
