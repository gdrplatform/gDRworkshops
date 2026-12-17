#!/usr/bin/env Rscript
# Stage the bench input of P1 and P2 into a folder: the test data of gDRimport (five files) and, for a variant of P2,
# one injected fault.
#
#   Rscript stage_bench.R <datadir> [<variant>]
#
# Needs the packages gDRimport and zip (EVAL_R_LIBS is put first on the library path).
args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 1L) stop("usage: stage_bench.R <datadir> [<variant>]")
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
source(file.path(here, "pg_lib.R"))
variant <- if (length(args) >= 2L && !args[2L] %in% c("", "-", "NA")) args[2L] else NA_character_
pg_stage_bench(args[1L], variant)
cat("staged", length(list.files(args[1L])), "files", if (!is.na(variant)) paste0("(variant ", variant, ")"), "\n")
