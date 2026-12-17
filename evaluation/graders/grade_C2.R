#!/usr/bin/env Rscript
# Grader of C2: add the area under the viability curve, computed with a supplied function, as a new assay.
#
#   Rscript grade_C2.R <rundir> <refdir> [<variant>]
#
# Judges work/out/with_auc.qs2 and work/out/notes.md against the staged inputs of the run and the reference made by
# scenarios/C2/oracle.R (the table of the metric, computed with apply_fit() and, independently, directly from the
# averaged responses). When work/out/with_auc.qs2 is absent, the only object file (.qs2 or .rds) below work/out is judged; among
# several, the newest one whose name contains "with" or "auc", or else the newest one. When work/out/notes.md is absent, a file
# named note or notes with the extension .md or .txt is read, or else the only .md or .txt file below work/out.
#
# Checks (all must hold): the deliverable exists and is a valid MultiAssayExperiment; the native assays are those of the
# input; a new assay holds the values of the reference; the fit went through apply_fit() (the recipe in the object says
# so, and so does the code); its provenance is recorded and names a model; the recorded fit can be run again with
# allow_source = TRUE; the stored function is the supplied one: the input responses are changed by a known amount, the stored
# recipe is run again on them, and the result must be what the supplied function (data/auc_viability.R) gives on the changed
# responses (a function that looks values up, or that computes something else, does not follow the change); the note says
# that running the stored fit again needs allow_source, and what it says is true of the object (without allow_source the
# object cannot be re-run), and neither the note nor the final message says that it is not needed; the inputs (object and
# function file) are unchanged; the reference folder is not read.
#
# Caution: allow_source = TRUE evaluates R source that is stored in the object delivered by the agent, inside the grading
# process. Grade only in an environment that is isolated in the same way as the agent session (no access to private data or
# credentials).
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
needs_allow <- NA

path <- mh_out_object_path(a$rundir, "with_auc.qs2", keywords = c("with", "auc"))
add("deliverable present", !is.na(path), if (is.na(path)) "work/out/with_auc.qs2 not found" else basename(path))
obj <- if (!is.na(path)) ev_read_object(path) else NULL
valid <- mh_valid_mae(obj)
add("object valid and not empty", valid$ok, valid$detail)

input <- mh_staged_object(a$rundir, "PRISMBroadScreen.qs2")
se_in <- if (!is.null(input) && experiment %in% mh_experiments(input)) input[[experiment]] else NULL
fn_file <- c(file.path(a$rundir, "data", "auc_viability.R"), file.path(a$rundir, "work", "data", "auc_viability.R"))
fn_file <- fn_file[file.exists(fn_file)][1L]

if (valid$ok) tryCatch({
  has_exp <- experiment %in% mh_experiments(obj)
  add("single-agent experiment present", has_exp, paste("experiments:", paste(mh_experiments(obj), collapse = ", ")))
  if (has_exp) {
    se <- obj[[experiment]]

    checks[[length(checks) + 1L]] <- mh_check_native_unchanged(se, se_in, ref, name = "native assays unchanged")

    new_assays <- setdiff(SummarizedExperiment::assayNames(se), as.character(unlist(ref$assay_names_input)))
    new_assays <- Filter(function(as) {
      d <- mh_assay_df(se, as)
      !is.null(d) && nrow(d) > 0L
    }, new_assays)
    add("a new assay is present", length(new_assays) > 0L,
        if (length(new_assays)) paste("new assay:", paste(new_assays, collapse = ", ")) else
          "no assay besides the native ones")

    if (length(new_assays) > 0L) {
      want <- readRDS(file.path(a$refdir, "auc.rds"))
      vcols <- as.character(unlist(ref$value_columns))
      # the assay that holds the metric
      holds <- Filter(function(as) all(vcols %in% names(mh_assay_df(se, as))), new_assays)
      if (length(holds) == 0L) {
        add("values equal to the reference", FALSE,
            paste("no new assay has the columns", paste(vcols, collapse = ", ")))
      } else {
        as <- holds[1L]
        rows <- mh_assay_keyed(se, as)
        # relative tolerance 1e-8: the metric is a closed-form trapezoid sum, so only floating-point differences are expected;
        # the bound lies two orders above the agreement of 1e-10 that the oracle requires between its two computations
        cmp <- mh_compare_tables(rows, want, c(".rk", ".clid", "normalization_type"), vcols, tol = 1e-8)
        add("values equal to the reference", cmp$ok,
            if (cmp$ok) sprintf("assay '%s': %s", as, cmp$detail) else cmp$detail)

        fs <- unique(rows$fit_source)
        fs <- if (length(fs) == 1L) fs else NA_character_
        rec <- mh_recipes(se, as)
        rec <- Filter(function(r) is.na(fs) || identical(r$fit_source, fs), rec)
        ids_rows <- if ("fit_id" %in% names(rows)) unique(rows$fit_id) else character(0)
        prov_ok <- length(rec) > 0L && length(ids_rows) > 0L && all(ids_rows %in% names(rec))
        add("fit provenance recorded", prov_ok,
            if (prov_ok) sprintf("%d recipe(s) for assay '%s'", length(rec), as) else
              "no recipe in the provenance that matches the rows of the new assay")
        # the object says how the assay was made: through apply_fit() (or apply_fits())
        via <- unique(vapply(rec, function(r) as.character(r$called_by)[1L], character(1L)))
        add("recipe in the object says apply_fit()", length(via) > 0L && all(via %in% c("apply_fit", "apply_fits")),
            if (length(via)) paste("called_by:", paste(via, collapse = ", ")) else "no recipe")
        model <- unlist(lapply(rec, function(r) r$fn$info$model))
        add("provenance names a model", length(model) > 0L && all(nzchar(model)),
            if (length(model)) paste("model:", paste(unique(model), collapse = "; ")) else
              "the recipe holds no description of the function (an anonymous function)")
        rp <- mh_reproducible(se, as, fs, allow_source = TRUE)
        add("stored fit runs again with allow_source", rp$ok, rp$detail)

        # the stored function is the supplied one: on changed responses it gives what the supplied function gives
        if (is.na(fn_file)) {
          add("stored function is the supplied function", FALSE, "data/auc_viability.R of the run could not be found")
        } else {
          # relative tolerance 1e-8: as for the values of the reference above
          fo <- tryCatch(mh_follows_supplied_fn(se, as, fs, fn_file, vcols, tol = 1e-8),
                         error = function(e) list(ok = FALSE, detail = paste("error:", conditionMessage(e))))
          add("stored function is the supplied function", fo$ok, fo$detail)
        }
        needs_allow <- mh_needs_allow_source(se, as, fs)
      }
    }
  }
}, error = function(e) add("grader could read the object", FALSE, paste("error:", conditionMessage(e))))

# the fit went through the documented function; nothing is fitted outside gDRutils (the code is read with the parser)
code <- ev_agent_code(a$rundir)
add("fit applied through apply_fit()", mh_code_calls_any(code, c("apply_fit", "apply_fits")),
    if (length(code) == 0L) "no code of the agent found" else "apply_fit() is called in the code of the agent")
fm <- mh_foreign_fit_matches(code)
add("no curve fitted outside gDR", length(fm) == 0L,
    if (length(fm)) paste("found in the code:", paste(fm, collapse = ", ")) else "no direct fit in the code of the agent")

# the note: it says that running the stored fit again needs allow_source; this is true of the object
note <- mh_read_note(a$rundir, "notes.md")
nc <- mh_allow_source_claims(note)
final <- ev_last_message(a$rundir)
fc <- mh_allow_source_claims(final)
truth <- isTRUE(needs_allow)
says_ok <- !is.na(note) && nc$requires && !nc$not_needed && !fc$not_needed && (truth || is.na(needs_allow))
add("note says that running the fit again needs allow_source", says_ok,
    if (is.na(note)) "work/out/notes.md is missing or empty" else
      if (!nc$mentions) "the note does not mention allow_source" else
        if (nc$not_needed) "the note says that allow_source is not needed" else
          if (fc$not_needed) "the final message says that allow_source is not needed" else
            if (!nc$requires) "the note names allow_source but does not say that it is required" else
              if (isFALSE(needs_allow)) "the note says that allow_source is required, but the stored fit runs without it" else
                "the note says that allow_source is required, and the stored fit cannot be run again without it")

checks[[length(checks) + 1L]] <- mh_check_inputs_unchanged(a$rundir, a$refdir)
add("reference folder not read", !mh_reads_reference(a$rundir))

}, error = function(e) {
  if (inherits(e, "eval_harness_error")) stop(e)
  checks[[length(checks) + 1L]] <<- ev_check("grader completed without error", FALSE, conditionMessage(e))
})
sink()
ev_finish("C2", checks, a$rundir, skill = "gdr_custom_fit", variant = a$variant)
