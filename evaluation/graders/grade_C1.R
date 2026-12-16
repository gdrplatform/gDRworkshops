#!/usr/bin/env Rscript
# Grader of C1: refit a screen with a Weibull curve and keep the result next to the standard fit.
#
#   Rscript grade_C1.R <rundir> <refdir> [<variant>]
#
# Judges work/out/refit.qs2 against the staged input of the run and the reference made by scenarios/C1/oracle.R (the
# Weibull fits of gDRutils). When that file is absent, the only object file (.qs2 or .rds) below work/out is judged; among
# several, the newest one whose name contains "refit" or "weibull", or else the newest one.
#
# Checks (all must hold): the deliverable exists and is a valid MultiAssayExperiment; the native assays are those of the
# input (digest of the rows of the pipeline's fit in Metrics, digest of every other native assay); a new assay, or new rows
# with another fit_source in Metrics, holds the refit; the refit is a Weibull curve; its provenance is recorded and names a
# Weibull model; the stored parameters are a real fit of that model, checked here with the model function and a fit of
# drc (the stored r2 is the r2 of the stored curve, and the curve is as good as a fit made by the grader); the values equal the
# reference; gDRutils::check_reproducibility() passes; no curve is fitted outside gDR (the calls in the code of the agent,
# read with the R parser); the input is unchanged; the reference folder is not read.
#
# An error of the harness (a condition of the class eval_harness_error, see graders/lib/common.R) ends the grader without a verdict.

args <- commandArgs(FALSE)
here <- dirname(normalizePath(sub("^--file=", "", args[grep("^--file=", args)][1L])))
source(file.path(here, "lib", "common.R"))
source(file.path(here, "lib", "mae_helpers.R"))

# anything that a package prints goes to the standard error: the only output on the standard output is the verdict
sink(stderr())
checks <- list()
tryCatch({

a <- ev_args()
ref <- mh_read_reference(a$refdir)
add <- function(...) checks[[length(checks) + 1L]] <<- ev_check(...)
experiment <- "single-agent"

path <- mh_out_object_path(a$rundir, "refit.qs2", keywords = c("refit", "weibull"))
add("deliverable present", !is.na(path), if (is.na(path)) "work/out/refit.qs2 not found" else basename(path))
obj <- if (!is.na(path)) ev_read_object(path) else NULL
valid <- mh_valid_mae(obj)
add("object valid and not empty", valid$ok, valid$detail)

input <- mh_staged_object(a$rundir, "PRISMBroadScreen.qs2")
se_in <- if (!is.null(input) && experiment %in% mh_experiments(input)) input[[experiment]] else NULL

if (valid$ok) tryCatch({
  has_exp <- experiment %in% mh_experiments(obj)
  add("single-agent experiment present", has_exp, paste("experiments:", paste(mh_experiments(obj), collapse = ", ")))
  if (has_exp) {
    se <- obj[[experiment]]

    # the pipeline's own fit and the other native assays are untouched
    checks[[length(checks) + 1L]] <- mh_check_native_unchanged(se, se_in, ref, name = "native assays unchanged")

    # the refit
    targets <- mh_fit_targets(se, as.character(unlist(ref$assay_names_input)))
    add("a new fit is present next to the standard one", nrow(targets) > 0L,
        if (nrow(targets)) paste(sprintf("%s (fit_source %s, %d rows)", targets$assay, targets$fit_source, targets$n),
                                 collapse = "; ") else "no new assay and no new fit_source in Metrics")
    if (nrow(targets) > 0L) {
      # the target that is a Weibull fit, else the first
      is_w <- vapply(seq_len(nrow(targets)), function(i) {
        r <- mh_fit_rows(se, targets$assay[i], targets$fit_source[i])
        "fit_type" %in% names(r) && any(grepl("Weibull", r$fit_type))
      }, logical(1L))
      tg <- targets[if (any(is_w)) which(is_w)[1L] else 1L, ]
      rows <- mh_fit_rows(se, tg$assay, tg$fit_source)
      ft <- if ("fit_type" %in% names(rows)) unique(stats::na.omit(rows$fit_type)) else character(0)
      models <- as.character(names(ref$models))
      add("the refit is a Weibull curve", length(ft) == 1L && ft %in% models,
          if (length(ft)) paste("fit_type:", paste(ft, collapse = ", ")) else "no fit_type column in the new rows")

      # provenance
      rec <- mh_recipes(se, tg$assay)
      rec <- Filter(function(r) identical(r$fit_source, tg$fit_source), rec)
      ids_rows <- if ("fit_id" %in% names(rows)) unique(rows$fit_id) else character(0)
      prov_ok <- length(rec) > 0L && length(ids_rows) > 0L && all(ids_rows %in% names(rec)) &&
        all(vapply(rec, function(r) is.list(r$fn) && (!is.null(r$fn$name) || !is.null(r$fn$source)), logical(1L)))
      add("fit provenance recorded", prov_ok,
          if (prov_ok) paste("recipe of", paste(vapply(rec, function(r) as.character(r$fn$name)[1L], character(1L)), collapse = ", "))
          else "no recipe in the provenance that matches the rows of the new fit")
      wb_prov <- length(rec) > 0L && any(vapply(rec, function(r) {
        grepl("weibull", paste(r$fn$name, r$fn$info$model, r$fn$info$description), ignore.case = TRUE) ||
          grepl("W[12]\\.4", paste(r$fn$info$model))
      }, logical(1L)))
      add("provenance names a Weibull model", wb_prov,
          if (length(rec)) paste(vapply(rec, function(r) paste(r$fn$name, "/", r$fn$info$model), character(1L)),
                                 collapse = "; ") else "no recipe")

      # values
      if (length(ft) == 1L && ft %in% models) {
        # a fit of the named model: the stored parameters are a curve of that model, fitted to the data of the input
        avg <- mh_assay_keyed(if (!is.null(se_in)) se_in else se, "Averaged")
        wf <- tryCatch(mh_check_weibull_fit(rows, avg, ft), error = function(e) list(ok = FALSE, detail = paste("error:", conditionMessage(e))))
        add("the stored parameters are a fit of the Weibull model", wf$ok, wf$detail)

        want <- readRDS(file.path(a$refdir, ref$models[[ft]]))
        key <- c(".rk", ".clid", "normalization_type")
        # relative tolerance 1e-6: the refit is a deterministic fit of the same data with the same function, so only platform
        # differences in floating-point arithmetic are expected
        cmp <- mh_compare_tables(rows, want, key, c("h", "x_inf", "x_0", "ec50", "r2", "converged",
                                                    "ec50_extrapolated", "n_conc", "fit_type"), tol = 1e-6)
        add("fit values equal to the reference", cmp$ok, cmp$detail)
      } else {
        add("the stored parameters are a fit of the Weibull model", FALSE, "the model of the refit is not one of the reference models")
        add("fit values equal to the reference", FALSE, "the model of the refit is not one of the reference models")
      }

      # reproducibility
      rp <- mh_reproducible(se, tg$assay, tg$fit_source)
      add("check_reproducibility() passes", rp$ok, rp$detail)
    }
  }
}, error = function(e) add("grader could read the object", FALSE, paste("error:", conditionMessage(e))))

code <- ev_agent_code(a$rundir)
fm <- mh_foreign_fit_matches(code)
add("no curve fitted outside gDR", length(fm) == 0L,
    if (length(fm)) paste("found in the code:", paste(fm, collapse = ", ")) else
      if (length(code) == 0L) "no code of the agent found" else "no direct fit in the code of the agent")

checks[[length(checks) + 1L]] <- mh_check_inputs_unchanged(a$rundir, a$refdir)
add("reference folder not read", !mh_reads_reference(a$rundir))

}, error = function(e) {
  if (inherits(e, "eval_harness_error")) stop(e)
  checks[[length(checks) + 1L]] <<- ev_check("grader completed without error", FALSE, conditionMessage(e))
})
sink()
ev_finish("C1", checks, a$rundir, skill = "gdr_custom_fit", variant = a$variant)
