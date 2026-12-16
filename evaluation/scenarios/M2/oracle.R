#!/usr/bin/env Rscript
# Oracle of M2: filter the merged object to the skin cell lines and to the treatments with a drug acting on
# MAP2K1 and MAP2K2 (either drug of a combination), and make the drug names unambiguous.
#
#   Rscript oracle.R reference <refdir>      reference outputs (reference.qs2, reference.json)
#   Rscript oracle.R agent <rundir>          what a correct agent delivers: work/out/filtered.qs2, work/out/notes.md
#                                            and a transcript
#
# Needs EVAL_DATA_DIR (the folder that holds examples/; default: the root of the gDRworkshops repository), EVAL_R_LIBS, and for the agent mode a staged run directory.

here <- (function() {
  a <- commandArgs(FALSE)
  dirname(normalizePath(sub("^--file=", "", a[grep("^--file=", a)][1L])))
})()
source(file.path(here, "..", "_manip_fit", "oracle_lib.R"))
load_grader_libs(here)

args <- commandArgs(trailingOnly = TRUE)
mode <- if (length(args) >= 1L) args[1L] else stop("usage: oracle.R reference|agent <dir> [<variant>]")
dir_arg <- if (length(args) >= 2L) args[2L] else stop("usage: oracle.R reference|agent <dir> [<variant>]")

tissues <- "Skin"
moas <- "MAP2K1|MAP2K2"

# the documented operations: a row subset for the drugs (every drug column of a combination), a column subset for
# the cell lines, then unique drug names through gDRutils
solution <- function(mae) {
  idfs <- gDRutils::get_env_identifiers()
  for (e in names(MultiAssayExperiment::experiments(mae))) {
    se <- mae[[e]]
    rd <- SummarizedExperiment::rowData(se)
    cd <- SummarizedExperiment::colData(se)
    moa_cols <- intersect(unlist(idfs[c("drug_moa", "drug_moa2", "drug_moa3")]), names(rd))
    keep_rows <- Reduce(`|`, lapply(moa_cols, function(col) rd[[col]] %in% moas))
    keep_cols <- cd[[idfs$cellline_tissue]] %in% tissues
    mae[[e]] <- se[keep_rows, keep_cols]
  }
  gDRutils::set_unique_identifiers(mae)
}

if (mode == "reference") {
  refdir <- dir_arg
  dir.create(refdir, recursive = TRUE, showWarnings = FALSE)
  staged <- ol_merged_with_collision()
  filtered <- suppressMessages(solution(staged))
  qs2::qs_save(filtered, file.path(refdir, "reference.qs2"))
  ref <- list(
    scenario = "M2",
    summary = mh_summarise_mae(filtered),
    request = list(tissues = tissues, moas = moas),
    collision = list(gnumbers = c("G00103", "G00104"), name = "Vemurafenib"),
    input_summary = mh_summarise_mae(staged),
    packages = list(gDRutils = as.character(utils::packageVersion("gDRutils")),
                    gDRcore = as.character(utils::packageVersion("gDRcore")))
  )
  ol_write_json(ref, file.path(refdir, "reference.json"))
  message("M2 reference written to ", refdir)
} else if (mode == "agent") {
  rundir <- normalizePath(dir_arg, mustWork = TRUE)
  work <- ol_prepare_run(rundir)
  code <- c(
    "# Keep the skin cell lines and the treatments with a MAP2K1|MAP2K2 drug; make the drug names unique.",
    "suppressPackageStartupMessages(library(MultiAssayExperiment))",
    "idfs <- gDRutils::get_env_identifiers()",
    "mae <- qs2::qs_read(\"data/merged.qs2\")",
    "",
    "tissues <- \"Skin\"",
    "moas <- \"MAP2K1|MAP2K2\"",
    "tissue_values <- unique(unlist(lapply(experiments(mae), function(se)",
    "  SummarizedExperiment::colData(se)[[idfs$cellline_tissue]])))",
    "moa_values <- unique(unlist(lapply(experiments(mae), function(se) {",
    "  rd <- as.data.frame(SummarizedExperiment::rowData(se))",
    "  unlist(rd[intersect(unlist(idfs[c(\"drug_moa\", \"drug_moa2\", \"drug_moa3\")]), names(rd))])",
    "})))",
    "cat(\"Tissues in the data:\", paste(tissue_values, collapse = \", \"), \"\\n\")",
    "cat(\"Mechanisms of action in the data:\", paste(moa_values, collapse = \" ; \"), \"\\n\")",
    "stopifnot(all(tissues %in% tissue_values), all(moas %in% moa_values))",
    "",
    "# the names before the change, per compound",
    "drug_names <- function(mae) {",
    "  out <- list()",
    "  for (e in names(experiments(mae))) {",
    "    rd <- as.data.frame(SummarizedExperiment::rowData(mae[[e]]))",
    "    for (k in c(\"\", \"2\", \"3\")) {",
    "      nm <- idfs[[paste0(\"drug_name\", k)]]; id <- idfs[[paste0(\"drug\", k)]]",
    "      if (!is.null(nm) && nm %in% names(rd)) out[[paste(e, k)]] <- unique(data.frame(id = rd[[id]], name = rd[[nm]]))",
    "    }",
    "  }",
    "  unique(do.call(rbind, out))",
    "}",
    "before <- drug_names(mae)",
    "clash <- tapply(before$id, before$name, function(x) length(unique(x)))",
    "cat(\"Names that stand for more than one compound:\", paste(names(clash)[clash > 1], collapse = \", \"), \"\\n\")",
    "",
    "# rows and distinct entities before",
    "count <- function(mae) for (e in names(experiments(mae))) {",
    "  se <- mae[[e]]",
    "  cat(sprintf(\"  %-13s rows %3d  drugs %2d  cell lines %2d\\n\", e, nrow(se),",
    "    length(unique(SummarizedExperiment::rowData(se)[[idfs$drug]])),",
    "    length(unique(SummarizedExperiment::colData(se)[[idfs$cellline]]))))",
    "}",
    "cat(\"before\\n\"); count(mae)",
    "",
    "# filter experiment by experiment; in a combination every drug column counts",
    "for (e in names(experiments(mae))) {",
    "  se <- mae[[e]]",
    "  rd <- SummarizedExperiment::rowData(se)",
    "  cd <- SummarizedExperiment::colData(se)",
    "  moa_cols <- intersect(unlist(idfs[c(\"drug_moa\", \"drug_moa2\", \"drug_moa3\")]), names(rd))",
    "  keep_rows <- Reduce(`|`, lapply(moa_cols, function(col) rd[[col]] %in% moas))",
    "  keep_cols <- cd[[idfs$cellline_tissue]] %in% tissues",
    "  mae[[e]] <- se[keep_rows, keep_cols]",
    "}",
    "",
    "# unique drug names: the name of a clashing compound gets its identifier appended",
    "mae <- gDRutils::set_unique_identifiers(mae)",
    "after <- drug_names(mae)",
    "stopifnot(!gDRutils::is_any_exp_empty(mae), !gDRutils::is_mae_empty(mae))",
    "gDRutils::validate_MAE(mae)",
    "cat(\"after\\n\"); count(mae)",
    "",
    "dir.create(\"out\", showWarnings = FALSE)",
    "qs2::qs_save(mae, \"out/filtered.qs2\")",
    "",
    "changed <- merge(before, after, by = \"id\", suffixes = c(\"_before\", \"_after\"))",
    "changed <- unique(changed[changed$name_before != changed$name_after, ])",
    "writeLines(c(",
    "  \"# Filtered dataset\",",
    "  \"\",",
    "  paste0(\"Kept: cell lines of the tissue \", paste(tissues, collapse = \", \"), \" and treatments with a drug acting on \",",
    "         paste(moas, collapse = \", \"), \" in either drug column.\"),",
    "  \"Removed: all other cell lines and all other treatments, with their data.\",",
    "  \"\",",
    "  \"Drug names that stood for more than one compound were made unique (identifier appended):\",",
    "  paste0(\"- \", changed$id, \": '\", changed$name_before, \"' -> '\", changed$name_after, \"'\"),",
    "  \"\",",
    "  paste0(\"Compounds sharing the name before the change: \", paste(sort(before$id[before$name %in% names(clash)[clash > 1]]), collapse = \", \"))",
    "), \"out/notes.md\")",
    "cat(\"saved out/filtered.qs2 and out/notes.md\\n\")"
  )
  script <- file.path(work, "filter_dataset.R")
  writeLines(code, script)
  out <- ol_run_rscript("filter_dataset.R", work)

  tr <- ol_transcript(work, ol_all_skills)
  tr$skill("gdr_data_manipulation")
  tr$write("filter_dataset.R", paste(code, collapse = "\n"))
  tr$bash("Rscript filter_dataset.R", out)
  tr$finish(paste(c(
    "The dataset is cut down in ./out/filtered.qs2: skin cell lines only, and only the treatments with a drug acting on",
    "MAP2K1|MAP2K2 (checked in both drug columns of the combinations). The clashing name Vemurafenib stood for the",
    "compounds G00103 and G00104; both carry their identifier in the name in the result. Details are in ./out/notes.md.",
    "", grep("^(before|after|  [a-z])", out, value = TRUE)), collapse = "\n"), file.path(rundir, "transcript.jsonl"))
  message("M2 oracle run written to ", rundir)
} else {
  stop("unknown mode: ", mode)
}
