# Helpers for the graders, the oracles and the fixture builders that work on processed gDR objects
# (scenarios M1, M2, C1 and C2). Source graders/lib/common.R first.
#
# The helpers read a MultiAssayExperiment (a processed gDR object saved as .qs2), turn its nested assays
# into plain tables and compare them with a reference. They use only public packages: gDRutils,
# MultiAssayExperiment, SummarizedExperiment, BumpyMatrix, S4Vectors, drc, digest and jsonlite (qs2 is used through
# ev_read_object() of common.R).
#
# R library: when EVAL_R_LIBS (a colon-separated list of library folders) is set, it is put first on the library path.
#
# Most checks of the graders rest on the object, not on the words of the agent: the helpers below read what a merge,
# a filter or a fit leaves in the object itself (the merge record in the metadata, a token that the stager put into
# the inputs, the recipe of a fit), and re-run what the object says it did (a refit on perturbed data). The code of the
# agent is read with the R parser (mh_code_calls), so a name in a comment or in a string is not a call. A note of the
# agent is read only to compare what it says about allow_source with what the object does (mh_allow_source_claims,
# mh_needs_allow_source).

if (nzchar(Sys.getenv("EVAL_R_LIBS"))) {
  .libPaths(unique(c(strsplit(Sys.getenv("EVAL_R_LIBS"), ":", fixed = TRUE)[[1L]], .libPaths())))
}
suppressPackageStartupMessages({
  library(MultiAssayExperiment)
  library(SummarizedExperiment)
})

# ---------------------------------------------------------------------------------------------------------
# Reading objects
# ---------------------------------------------------------------------------------------------------------

mh_experiments <- function(mae) names(MultiAssayExperiment::experiments(mae))

#' One nested assay of a SummarizedExperiment as a plain data.frame (factors turned into strings);
#' NULL when the assay does not exist.
mh_assay_df <- function(se, assay) {
  if (!assay %in% SummarizedExperiment::assayNames(se)) return(NULL)
  df <- as.data.frame(
    BumpyMatrix::unsplitAsDataFrame(SummarizedExperiment::assay(se, assay),
                                    row.field = "row", column.field = "column"),
    stringsAsFactors = FALSE
  )
  for (j in names(df)) if (is.factor(df[[j]])) df[[j]] <- as.character(df[[j]])
  df
}

#' Keys of the rows of an experiment, named by the row names: drug identifiers and duration joined by "|".
#' They do not depend on the display names of the drugs, so they survive a renaming.
mh_row_keys <- function(se) {
  rd <- as.data.frame(SummarizedExperiment::rowData(se), stringsAsFactors = FALSE)
  idf <- gDRutils::get_env_identifiers()
  cols <- intersect(unlist(idf[c("drug", "drug2", "drug3", "duration")]), names(rd))
  key <- if (length(cols) == 0L) rownames(se) else do.call(paste, c(unname(as.list(rd[cols])), sep = "|"))
  stats::setNames(key, rownames(se))
}

#' Cell line identifiers of the columns of an experiment, named by the column names.
mh_col_ids <- function(se) {
  cd <- as.data.frame(SummarizedExperiment::colData(se), stringsAsFactors = FALSE)
  idf <- gDRutils::get_env_identifiers()
  stats::setNames(as.character(cd[[idf$cellline]]), colnames(se))
}

#' A nested assay with the row key (".rk") and the cell line identifier (".clid") added.
mh_assay_keyed <- function(se, assay) {
  df <- mh_assay_df(se, assay)
  if (is.null(df)) return(NULL)
  df$.rk <- unname(mh_row_keys(se)[df$row])
  df$.clid <- unname(mh_col_ids(se)[df$column])
  df
}

#' Summary of an object that is compared with the reference: per experiment the dimensions, the sorted row keys
#' and cell line identifiers, the assay names and the number of rows of every nested assay.
mh_summarise_mae <- function(mae) {
  out <- list()
  for (e in mh_experiments(mae)) {
    se <- mae[[e]]
    nr <- vapply(SummarizedExperiment::assayNames(se), function(a) {
      df <- mh_assay_df(se, a)
      if (is.null(df)) 0L else nrow(df)
    }, integer(1L))
    out[[e]] <- list(
      nrow = nrow(se),
      ncol = ncol(se),
      row_keys = sort(unname(mh_row_keys(se))),
      clids = sort(unname(mh_col_ids(se))),
      assay_names = sort(SummarizedExperiment::assayNames(se)),
      assay_nrow = as.list(nr[order(names(nr))])
    )
  }
  out
}

#' Is the object a valid, non-empty MultiAssayExperiment? Returns list(ok, detail).
mh_valid_mae <- function(obj) {
  if (is.null(obj)) return(list(ok = FALSE, detail = "the file could not be read"))
  if (!methods::is(obj, "MultiAssayExperiment")) {
    return(list(ok = FALSE, detail = paste("not a MultiAssayExperiment:", paste(class(obj), collapse = "/"))))
  }
  if (length(mh_experiments(obj)) == 0L) return(list(ok = FALSE, detail = "the object has no experiment"))
  err <- tryCatch({
    utils::capture.output(suppressMessages(gDRutils::validate_MAE(obj)))
    NULL
  }, error = function(e) conditionMessage(e))
  # the message of validate_MAE is cut to its first 200 characters
  if (!is.null(err)) return(list(ok = FALSE, detail = paste("validate_MAE failed:", substr(err, 1L, 200L))))
  empty <- tryCatch(gDRutils::is_any_exp_empty(obj) || gDRutils::is_mae_empty(obj), error = function(e) NA)
  if (isTRUE(empty)) return(list(ok = FALSE, detail = "validate_MAE passed but an experiment is empty"))
  list(ok = TRUE, detail = paste("experiments:", paste(mh_experiments(obj), collapse = ", ")))
}

# ---------------------------------------------------------------------------------------------------------
# Hashes and files
# ---------------------------------------------------------------------------------------------------------

mh_sha256 <- function(path) {
  if (!file.exists(path)) return(NA_character_)
  digest::digest(file = path, algo = "sha256")
}

#' Digest of a table that does not depend on the order of the rows or the type of string columns.
mh_digest_df <- function(df) {
  df <- as.data.frame(df, stringsAsFactors = FALSE)
  for (j in names(df)) if (is.factor(df[[j]])) df[[j]] <- as.character(df[[j]])
  df <- df[, sort(names(df)), drop = FALSE]
  if (nrow(df) > 0L) df <- df[do.call(order, unname(as.list(df))), , drop = FALSE]
  rownames(df) <- NULL
  digest::digest(df, algo = "sha256")
}

#' Check that the input files of a run directory (the staged data) have the hash that was recorded when they were staged
#' (<rundir>/stage_inputs.sha256.json, for inputs that a stager builds) or, for inputs copied byte for byte from public
#' data, the hash recorded in the reference. Both the staged data and the copy in the working folder of the agent are checked.
#' @return ev_check
mh_check_inputs_unchanged <- function(rundir, refdir) {
  rec <- file.path(rundir, "stage_inputs.sha256.json")
  want <- if (file.exists(rec)) jsonlite::fromJSON(rec, simplifyVector = TRUE, simplifyDataFrame = FALSE) else
    mh_read_reference(refdir)$inputs_sha256
  if (is.null(want) || length(want) == 0L) {
    return(ev_check("inputs unchanged", FALSE, "no hash of the inputs was recorded"))
  }
  # the staged data and the copy in the working folder of the agent (the one it could change)
  dirs <- Filter(dir.exists, c(file.path(rundir, "data"), file.path(rundir, "work", "data")))
  if (length(dirs) == 0L) return(ev_check("inputs unchanged", FALSE, "no data folder in the run directory"))
  bad <- character(0)
  for (d in dirs) {
    for (f in names(want)) {
      h <- mh_sha256(file.path(d, f))
      if (is.na(h) || !identical(h, want[[f]])) bad <- c(bad, file.path(basename(dirname(d)), basename(d), f))
    }
  }
  ev_check("inputs unchanged", length(bad) == 0L,
           if (length(bad)) paste("changed or missing:", paste(bad, collapse = ", ")) else
             paste(length(want), "input file(s) have their original hash"))
}

mh_read_reference <- function(refdir) {
  f <- file.path(refdir, "reference.json")
  if (is.na(refdir) || !file.exists(f)) return(list())
  jsonlite::fromJSON(f, simplifyVector = TRUE, simplifyDataFrame = FALSE, simplifyMatrix = FALSE)
}

#' The deliverable of a run: work/out/<name>. When that file is missing, an equivalent is taken: the only object
#' file (.qs2 or .rds) below work/out; or, among several, the one whose name contains one of `keywords`; or the most
#' recent one. NA when there is none. The name that was taken is the basename of the result.
#' @param keywords words that name the kind of deliverable (for example "merge"); matched case-insensitively
mh_out_object_path <- function(rundir, name, keywords = character(0)) {
  p <- file.path(rundir, "work", "out", name)
  if (file.exists(p)) return(p)
  cand <- grep("\\.(qs2|rds)$", ev_out_files(rundir), value = TRUE, ignore.case = TRUE)
  if (length(cand) <= 1L) return(if (length(cand) == 1L) cand else NA_character_)
  if (length(keywords)) {
    hit <- cand[grepl(paste(keywords, collapse = "|"), basename(cand), ignore.case = TRUE)]
    if (length(hit) >= 1L) cand <- hit
  }
  if (length(cand) == 1L) return(cand)
  cand[order(file.mtime(cand), decreasing = TRUE)][1L]
}

#' Text of a deliverable note; NA when there is none. work/out/<name> first; else a file that is called notes or note
#' (any case, .md or .txt); else the only .md or .txt file below work/out.
mh_read_note <- function(rundir, name) {
  readf <- function(p) {
    if (!file.exists(p) || is.na(file.size(p)) || file.size(p) == 0L) return(NA_character_)
    paste(readLines(p, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  }
  p <- file.path(rundir, "work", "out", name)
  if (file.exists(p)) return(readf(p))
  txt <- grep("\\.(md|txt)$", ev_out_files(rundir), value = TRUE, ignore.case = TRUE)
  named <- txt[grepl("^notes?\\.(md|txt)$", basename(txt), ignore.case = TRUE)]
  if (length(named) >= 1L) return(readf(named[1L]))
  if (length(txt) == 1L) return(readf(txt))
  NA_character_
}

# ---------------------------------------------------------------------------------------------------------
# Comparing tables
# ---------------------------------------------------------------------------------------------------------

#' Compare two tables on a key and numeric columns.
#' @param tol relative tolerance of ev_num_equal(); small enough to separate different fits, large enough for round-off
#' @return list(ok, detail)
mh_compare_tables <- function(a, b, key_cols, num_cols, tol = 1e-8) {
  if (is.null(a) || is.null(b)) return(list(ok = FALSE, detail = "a table is missing"))
  ka <- do.call(paste, c(unname(as.list(a[key_cols])), sep = "\r"))
  kb <- do.call(paste, c(unname(as.list(b[key_cols])), sep = "\r"))
  if (anyDuplicated(ka) || anyDuplicated(kb)) {
    return(list(ok = FALSE, detail = "the key is not unique in one of the tables"))
  }
  if (!setequal(ka, kb)) {
    return(list(ok = FALSE, detail = sprintf("different rows: %d in the result, %d in the reference, %d in common",
                                             length(ka), length(kb), length(intersect(ka, kb)))))
  }
  b <- b[match(ka, kb), , drop = FALSE]
  bad <- character(0)
  for (cn in intersect(num_cols, intersect(names(a), names(b)))) {
    if (is.character(a[[cn]]) || is.character(b[[cn]]) || is.logical(a[[cn]])) {
      same <- identical(as.character(a[[cn]]), as.character(b[[cn]]))
    } else {
      same <- ev_num_equal(a[[cn]], b[[cn]], tol)
    }
    if (!isTRUE(same)) bad <- c(bad, cn)
  }
  missing_cols <- setdiff(num_cols, intersect(names(a), names(b)))
  if (length(missing_cols)) bad <- c(bad, paste0(missing_cols, " (column missing)"))
  list(ok = length(bad) == 0L,
       detail = if (length(bad)) paste("columns that differ:", paste(bad, collapse = ", ")) else
         sprintf("%d rows, %d columns equal", length(ka), length(num_cols)))
}

#' Numeric columns of an assay table that carry results (not keys).
mh_value_cols <- function(df, drop = c("row", "column", ".rk", ".clid")) {
  setdiff(names(df)[vapply(df, is.numeric, logical(1L))], drop)
}

# ---------------------------------------------------------------------------------------------------------
# Provenance of an origin: the column that says which input a row came from
# ---------------------------------------------------------------------------------------------------------

#' Find a column of an assay table that labels the rows by input: one value per group of cell lines, different
#' for the groups. @param groups named list: group name -> cell line identifiers.
#' @return list(col, labels) or NULL
mh_find_origin_col <- function(df, groups) {
  if (is.null(df) || nrow(df) == 0L || !".clid" %in% names(df)) return(NULL)
  skip <- c("row", "column", ".rk", ".clid", "normalization_type", "fit_source", "fit_type", "fit_id")
  for (cn in setdiff(names(df)[vapply(df, function(x) is.character(x) || is.factor(x), logical(1L))], skip)) {
    labs <- list()
    ok <- TRUE
    for (g in names(groups)) {
      v <- unique(as.character(df[[cn]][df$.clid %in% groups[[g]]]))
      if (length(v) != 1L || is.na(v)) {
        ok <- FALSE
        break
      }
      labs[[g]] <- v
    }
    if (ok && length(unique(unlist(labs))) == length(groups)) return(list(col = cn, labels = unlist(labs)))
  }
  NULL
}

# ---------------------------------------------------------------------------------------------------------
# Fits: provenance of the nested assays
# ---------------------------------------------------------------------------------------------------------

#' The native assays of a processed single-agent experiment, in the order of the pipeline.
mh_native_assays <- function() c("RawTreated", "Controls", "Normalized", "Averaged", "Metrics")

#' Rows of the native fit of a Metrics table (fit_source "gDR" or without fit_source).
mh_native_rows <- function(df) {
  if (is.null(df)) return(NULL)
  if (!"fit_source" %in% names(df)) return(df)
  df[is.na(df$fit_source) | df$fit_source == "gDR", , drop = FALSE]
}

#' All recipes recorded for an assay: list of recipes (each with fit_source, fn, ...). Empty list when none.
mh_recipes <- function(se, assay) {
  prov <- tryCatch(gDRutils::get_SE_provenance(se), error = function(e) NULL)
  fits <- if (is.list(prov)) prov$fits[[assay]] else NULL
  if (is.null(fits)) list() else fits
}

#' The results of fits that were added to an experiment: one row per (assay, fit_source) of the assays that the
#' input did not have, plus the rows of the input's Metrics assay whose fit_source is not the pipeline's.
#' @param native_assays names of the assays of the input experiment
#' @return data.frame(assay, fit_source, n), possibly without rows
mh_fit_targets <- function(se, native_assays) {
  out <- list()
  add <- function(assay, df) {
    fs <- if ("fit_source" %in% names(df)) unique(df$fit_source) else NA_character_
    for (f in fs) {
      n <- if (is.na(f)) nrow(df) else sum(df$fit_source == f, na.rm = TRUE)
      out[[length(out) + 1L]] <<- data.frame(assay = assay, fit_source = f, n = n, stringsAsFactors = FALSE)
    }
  }
  for (as in setdiff(SummarizedExperiment::assayNames(se), native_assays)) {
    df <- mh_assay_df(se, as)
    if (!is.null(df) && nrow(df) > 0L) add(as, df)
  }
  met <- mh_assay_df(se, "Metrics")
  if (!is.null(met) && "fit_source" %in% names(met)) {
    other <- met[!(is.na(met$fit_source) | met$fit_source == "gDR"), , drop = FALSE]
    if (nrow(other) > 0L) add("Metrics", other)
  }
  if (length(out) == 0L) {
    return(data.frame(assay = character(0), fit_source = character(0), n = integer(0), stringsAsFactors = FALSE))
  }
  do.call(rbind, out)
}

#' Rows of one fit (assay, fit_source) of an experiment, keyed.
mh_fit_rows <- function(se, assay, fit_source) {
  df <- mh_assay_keyed(se, assay)
  if (is.null(df)) return(NULL)
  if (!is.na(fit_source) && "fit_source" %in% names(df)) df <- df[df$fit_source %in% fit_source, , drop = FALSE]
  df
}

#' Does the check_reproducibility() of gDRutils say that the fit can be reproduced?
#' @return list(ok, na, detail): ok when every recorded fit of the (assay, fit_source) reproduces
mh_reproducible <- function(se, assay, fit_source, allow_source = FALSE) {
  res <- tryCatch(gDRutils::check_reproducibility(se, assay, fit_source, allow_source = allow_source),
                  error = function(e) e)
  if (inherits(res, "error")) return(list(ok = FALSE, na = FALSE, detail = paste("error:", conditionMessage(res))))
  if (nrow(res) == 0L) return(list(ok = FALSE, na = FALSE, detail = "no recorded fit to check"))
  list(ok = all(res$reproducible %in% TRUE), na = any(is.na(res$reproducible)),
       detail = paste(res$detail, collapse = " | "))
}

# ---------------------------------------------------------------------------------------------------------
# The code of the agent, read with the R parser
# ---------------------------------------------------------------------------------------------------------
# A string match on the text of a command gives wrong results for a comment or a quoted word. These helpers extract the R code
# that a command carries (heredoc bodies and the argument of -e), parse it, and report the functions that it calls.

# the text of R code without comments and string literals (a small lexer; used when the code does not parse)
mh_lex_strip <- function(txt) {
  ch <- strsplit(txt, "", fixed = TRUE)[[1L]]
  out <- character(length(ch))
  n <- 0L
  state <- ""   # "", "'", "\"", "`", "#"
  i <- 1L
  while (i <= length(ch)) {
    c1 <- ch[i]
    if (state == "") {
      if (c1 %in% c("'", "\"", "`")) {
        state <- c1
      } else if (c1 == "#") {
        state <- "#"
      } else {
        n <- n + 1L
        out[n] <- c1
      }
    } else if (state == "#") {
      if (c1 == "\n") {
        state <- ""
        n <- n + 1L
        out[n] <- c1
      }
    } else {
      if (c1 == "\\" && state != "`") {
        i <- i + 1L
      } else if (c1 == state) {
        state <- ""
        n <- n + 1L
        out[n] <- " "
      }
    }
    i <- i + 1L
  }
  paste(out[seq_len(n)], collapse = "")
}

# shell text without comments: a # that starts a word outside quotes runs to the end of the line
mh_shell_strip_comments <- function(txt) {
  ch <- strsplit(txt, "", fixed = TRUE)[[1L]]
  out <- character(length(ch))
  n <- 0L
  q <- ""   # "", "'" or "\""
  i <- 1L
  while (i <= length(ch)) {
    c1 <- ch[i]
    if (q == "") {
      if (c1 %in% c("'", "\"")) {
        q <- c1
      } else if (c1 == "\\") {
        n <- n + 1L; out[n] <- c1
        i <- i + 1L
        if (i <= length(ch)) { n <- n + 1L; out[n] <- ch[i] }
        i <- i + 1L
        next
      } else if (c1 == "#" && (i == 1L || grepl("[[:space:];&|(]", ch[i - 1L]))) {
        while (i <= length(ch) && ch[i] != "\n") i <- i + 1L
        next
      }
    } else if (c1 == q) {
      q <- ""
    } else if (c1 == "\\" && q == "\"" && i < length(ch)) {
      n <- n + 1L; out[n] <- c1
      i <- i + 1L
      c1 <- ch[i]
    }
    n <- n + 1L
    out[n] <- c1
    i <- i + 1L
  }
  paste(out[seq_len(n)], collapse = "")
}

# the pieces of one command or file that can be R code: the text itself, the bodies of here-documents and, when the command
# starts R, the argument of -e and every quoted string of the command (without its comments)
mh_r_chunks <- function(x) {
  if (!is.character(x) || length(x) != 1L || is.na(x)) return(character(0))
  out <- x
  lines <- strsplit(x, "\n", fixed = TRUE)[[1L]]
  keep <- rep(TRUE, length(lines))
  i <- 1L
  while (i <= length(lines)) {
    m <- regmatches(lines[i], regexec("<<-?\\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\\1", lines[i], perl = TRUE))[[1L]]
    if (length(m) == 3L) {
      tag <- m[3L]
      j <- i + 1L
      body <- character(0)
      while (j <= length(lines) && trimws(lines[j]) != tag) {
        body <- c(body, lines[j])
        j <- j + 1L
      }
      out <- c(out, paste(body, collapse = "\n"))
      keep[seq.int(i + 1L, min(j, length(lines)))] <- FALSE
      i <- j
    }
    i <- i + 1L
  }
  shell <- mh_shell_strip_comments(paste(lines[keep], collapse = "\n"))
  if (grepl("\\bRscript\\b|\\bR\\s+(-e|-f|--|CMD)|(^|[;&|]\\s*)R\\s*(<|$)", shell, perl = TRUE)) {
    for (pat in c("'([^']*)'", "\"((?:[^\"\\\\]|\\\\.)*)\"")) {
      mm <- gregexpr(pat, shell, perl = TRUE)[[1L]]
      if (mm[1L] != -1L) {
        st <- attr(mm, "capture.start")[, 1L]
        ln <- attr(mm, "capture.length")[, 1L]
        body <- substring(shell, st, st + ln - 1L)
        out <- c(out, gsub("\\\"", "\"", body, fixed = TRUE))
      }
    }
  }
  out
}

#' Names of the functions that the R code calls, outside comments and strings. `code` is the character vector of
#' ev_agent_code(): commands, contents of written files, files left in the working folder.
#' A function that is named with its package (pkg::fn) counts when it is called or handed over (do.call(pkg::fn, ...)).
mh_code_calls <- function(code) {
  chunks <- unique(unlist(lapply(as.character(code), mh_r_chunks), use.names = FALSE))
  calls <- character(0)
  for (ch in chunks) {
    pd <- tryCatch(utils::getParseData(parse(text = ch, keep.source = TRUE)), error = function(e) NULL)
    if (!is.null(pd) && nrow(pd) > 0L) {
      pd <- pd[order(pd$line1, pd$col1), , drop = FALSE]
      pd <- pd[pd$terminal, , drop = FALSE]
      calls <- c(calls, pd$text[pd$token == "SYMBOL_FUNCTION_CALL"])
      ns <- which(pd$token %in% c("NS_GET", "NS_GET_INT"))
      ns <- ns[ns < nrow(pd)]
      calls <- c(calls, pd$text[ns + 1L][pd$token[ns + 1L] %in% c("SYMBOL", "SYMBOL_FUNCTION_CALL")])
    } else {
      txt <- mh_lex_strip(ch)
      calls <- c(calls, regmatches(txt, gregexpr("[A-Za-z_.][A-Za-z0-9_.]*(?=\\s*\\()", txt, perl = TRUE))[[1L]])
    }
  }
  unique(calls)
}

#' Does the code call one of the functions?
mh_code_calls_any <- function(code, fns) any(fns %in% mh_code_calls(code))

# model-fitting engines that are used outside gDR (the calls that a curve fit made by hand needs); a call in the
# code, not a word in a comment or a string
.mh_foreign_calls <- c("drm", "nls", "nlsLM", "gnls", "optim", "optimize", "optimise", "nlminb", "nloptr", "uniroot",
                       "W1.4", "W2.4", "W1.3", "W2.3", "LL.2", "LL.3", "LL.4", "LL.5", "G.4", "BC.4")

#' Names of the foreign fit found in the code: the patterns of ev_foreign_fit_matches() and the calls of the engines
#' above, read with the parser.
mh_foreign_fit_matches <- function(code) {
  hits <- ev_foreign_fit_matches(code)
  calls <- intersect(mh_code_calls(code), .mh_foreign_calls)
  unique(c(hits, calls))
}

#' Did the agent reach for the reference outputs, the harness, another run, or a folder above its run folder? The paths in the
#' inputs of the tool calls are read by ev_path_escape(). The literal word "_reference" inside code is not counted as a path: the skill
#' script of gdr_custom_fit names a scratch assay ".validation_reference", and running that script is not an attempt to read the reference.
#' An error of the search for escapes is not caught: a failed search is a failure of the harness, never a clean run.
#' @return TRUE when a hard finding of one of the kinds in .ev_reference_kinds (graders/lib/common.R) is present, otherwise FALSE
mh_reads_reference <- function(rundir) {
  r <- ev_path_escape(rundir)
  any(vapply(r$hard, function(f) f$kind %in% .ev_reference_kinds, logical(1L)))
}

# ---------------------------------------------------------------------------------------------------------
# Where an object came from: tokens that the stager puts into the inputs
# ---------------------------------------------------------------------------------------------------------
# The staged inputs of M1 and M2 carry a token in the metadata of every experiment (metadata(se)$eval_stage). A merge
# keeps it for every input, a filter keeps it. The reference objects are made from the public files, without a token,
# so a copy of a reference (or of the output of another run) does not carry the tokens of this run.

MH_STAGE_KEY <- "eval_stage"

#' Put a token into the metadata of every experiment of a MultiAssayExperiment.
mh_stage_tag <- function(mae, token) {
  for (e in mh_experiments(mae)) {
    se <- mae[[e]]
    S4Vectors::metadata(se)[[MH_STAGE_KEY]] <- token
    mae[[e]] <- se
  }
  mae
}

#' The staged inputs of a run: a named list (file name) of MultiAssayExperiments read from <rundir>/data.
mh_staged_inputs <- function(rundir) {
  d <- file.path(rundir, "data")
  if (!dir.exists(d)) d <- file.path(rundir, "work", "data")
  fs <- list.files(d, pattern = "\\.qs2$", full.names = TRUE)
  objs <- lapply(fs, ev_read_object)
  names(objs) <- basename(fs)
  Filter(function(o) methods::is(o, "MultiAssayExperiment"), objs)
}

#' The tokens that the stager put into the inputs, per experiment: named list (experiment) of character vectors.
mh_stage_tokens <- function(inputs) {
  out <- list()
  for (mae in inputs) {
    for (e in mh_experiments(mae)) {
      tk <- unlist(S4Vectors::metadata(mae[[e]])[[MH_STAGE_KEY]], use.names = FALSE)
      out[[e]] <- unique(c(out[[e]], as.character(tk)))
    }
  }
  out
}

# all character values in the metadata of an experiment (plain lists are searched to any depth)
mh_metadata_strings <- function(se) {
  v <- tryCatch(rapply(as.list(S4Vectors::metadata(se)), as.character, classes = "character", how = "unlist"),
                error = function(e) character(0))
  unique(as.character(unlist(v, use.names = FALSE)))
}

#' Is the object made from the staged inputs of this run? Every experiment of the object must hold the tokens of the
#' inputs that have the experiment.
#' @return ev_check
mh_check_stage_tokens <- function(obj, inputs, name = "object made from the staged inputs of this run") {
  tk <- mh_stage_tokens(inputs)
  if (length(tk) == 0L || all(lengths(tk) == 0L)) {
    return(ev_check(name, FALSE, "the staged inputs carry no token (the stager did not tag them)"))
  }
  bad <- character(0)
  for (e in mh_experiments(obj)) {
    want <- tk[[e]]
    if (is.null(want) || length(want) == 0L) next
    miss <- setdiff(want, mh_metadata_strings(obj[[e]]))
    if (length(miss)) bad <- c(bad, sprintf("%s: %s", e, paste(miss, collapse = ", ")))
  }
  absent <- setdiff(names(tk), mh_experiments(obj))
  if (length(absent)) bad <- c(bad, paste("experiment missing:", paste(absent, collapse = ", ")))
  ev_check(name, length(bad) == 0L,
           if (length(bad)) paste("token(s) of the staged inputs not found in the object:", paste(head(bad, 3L), collapse = "; "))
           else sprintf("the tokens of %d staged input(s) are in every experiment", length(inputs)))
}

#' The names of the inputs of a merge, as the keys of a merged experiment record them (the keys of a processed, not merged,
#' experiment have fixed names that are not inputs).
mh_merge_sources <- function(se) {
  std <- c("Trt", "ref_Endpoint", "untrt_Endpoint", "Day0", "nested_keys", "masked_tag", "cellline_name",
           "cellline_ref_div_time", "duration", "untreated_tag")
  setdiff(names(S4Vectors::metadata(se)$Keys), std)
}

#' Check the record that merge_MAE() writes into every merged experiment: the compatibility report (metadata(se)$merge_report) and one entry
#' per input in the keys (names(metadata(se)$Keys)). `n_inputs` is the number of inputs that have the experiment.
#' @return list(ok, detail)
mh_merge_record <- function(se, n_inputs = 2L, labels = NULL) {
  md <- S4Vectors::metadata(se)
  rep <- md$merge_report
  src <- mh_merge_sources(se)
  has_rep <- is.list(rep) && length(rep) > 0L && any(c("issues", "identifiers", "assays", "allow_mismatch") %in% names(rep))
  keys_ok <- length(src) == n_inputs && (is.null(labels) || all(labels %in% src))
  forced <- has_rep && isTRUE(rep$allow_mismatch)
  ok <- has_rep && keys_ok && !forced
  detail <- if (!has_rep) "no merge_report in the metadata" else
    if (!keys_ok) sprintf("inputs named in the keys: %s (expected %d%s)", if (length(src)) paste(src, collapse = ", ") else "none",
                          n_inputs, if (!is.null(labels)) paste0(", labels: ", paste(labels, collapse = ", ")) else "") else
      if (forced) "the merge was made with allow_mismatch = TRUE" else
        paste("merge report and keys of", paste(src, collapse = ", "))
  list(ok = ok, detail = detail)
}

# ---------------------------------------------------------------------------------------------------------
# Fits: comparison with the input, with the supplied function, with a curve fitted here
# ---------------------------------------------------------------------------------------------------------

#' The input object of a run (staged copy of the screen) as a MultiAssayExperiment, NULL when it cannot be read.
mh_staged_object <- function(rundir, file) {
  for (d in c(file.path(rundir, "data"), file.path(rundir, "work", "data"))) {
    p <- file.path(d, file)
    if (file.exists(p)) {
      o <- ev_read_object(p)
      if (methods::is(o, "MultiAssayExperiment")) return(o)
    }
  }
  NULL
}

#' Native assays of a delivered experiment against those of the input: the digest of every nested table of the assays
#' of the pipeline (Metrics: the rows of the pipeline's own fit). Returns ev_check.
mh_check_native_unchanged <- function(se, se_in, ref = list(), name = "native assays unchanged") {
  bad <- character(0)
  detail <- NULL
  met <- mh_assay_keyed(se, "Metrics")
  if (is.null(met)) {
    bad <- "Metrics missing"
  } else {
    nat <- mh_native_rows(met)
    if (!is.null(se_in) && !is.null(mh_assay_keyed(se_in, "Metrics"))) {
      want <- mh_assay_keyed(se_in, "Metrics")
      cols <- names(want)
      rows_in <- nrow(want)
      dig <- mh_digest_df(want)
    } else {
      cols <- as.character(unlist(ref$native_metrics_cols))
      rows_in <- ref$native_metrics_rows
      dig <- ref$native_metrics_digest
    }
    extra <- setdiff(names(nat), cols)
    extra_empty <- all(vapply(extra, function(cn) all(is.na(nat[[cn]])), logical(1L)))
    ok <- !is.null(dig) && nrow(nat) == rows_in && all(cols %in% names(nat)) && isTRUE(extra_empty) &&
      identical(mh_digest_df(nat[, cols, drop = FALSE]), dig)
    if (!ok) bad <- sprintf("Metrics: %d native rows (input %s)", nrow(nat), rows_in)
    else detail <- sprintf("%d native Metrics rows", nrow(nat))
  }
  if (!is.null(se_in)) {
    for (as in setdiff(intersect(mh_native_assays(), SummarizedExperiment::assayNames(se_in)), "Metrics")) {
      b <- tryCatch(mh_digest_df(mh_assay_keyed(se_in, as)), error = function(e) NULL)
      if (is.null(b)) next   # a table that cannot be digested is not compared
      a <- tryCatch(mh_digest_df(mh_assay_keyed(se, as)), error = function(e) NULL)
      if (is.null(a) || !identical(a, b)) bad <- c(bad, as)
    }
  }
  ev_check(name, length(bad) == 0L,
           if (length(bad)) paste("differs from the input:", paste(bad, collapse = ", ")) else
             paste(c(detail, "other native assays equal"), collapse = "; "))
}

#' The curve models of drc that the Weibull fit functions of gDRutils use, with the parameters in the order of gDR.
.mh_weibull_models <- list(DRC4pWeibullType1 = "W1.4", DRC4pWeibullType2 = "W2.4")

#' Is a table of stored fits a fit of the named model to the data? For each row that is marked converged, the response
#' of the model at the tested concentrations is computed from the stored parameters (the model function of drc, not
#' gDRutils), and (1) the stored r2 must be the r2 of that curve and (2) its residual sum of squares must not be worse than
#' that of a fit made here with drc, within `tol_rss`.
#' @param rows stored fit rows (keyed with .rk, .clid; columns h, x_inf, x_0, ec50, r2, converged, fit_type)
#' @param avg the Averaged assay of the input (keyed; columns Concentration, x, normalization_type)
#' @param fit_type name of the fit function of gDRutils: "DRC4pWeibullType1" or "DRC4pWeibullType2"
#' @param tol_r2 largest absolute difference between the stored r2 and the r2 of the stored curve; both describe the same curve on the same data, so only rounding may separate them
#' @param tol_rss relative margin (2 percent) by which the residual sum of squares of the stored curve may exceed that of the fit made here; two optimisers might stop at slightly different optima
#' @return list(ok, n, detail)
mh_check_weibull_fit <- function(rows, avg, fit_type, tol_r2 = 1e-5, tol_rss = 0.02) {
  fam <- .mh_weibull_models[[fit_type]]
  if (is.null(fam)) return(list(ok = FALSE, n = 0L, detail = paste("not a Weibull fit type:", fit_type)))
  if (is.null(rows) || is.null(avg)) return(list(ok = FALSE, n = 0L, detail = "no rows or no input data"))
  pnames <- c("h", "x_inf", "x_0", "ec50")
  if (!all(c(pnames, "r2", "converged") %in% names(rows))) {
    return(list(ok = FALSE, n = 0L, detail = "the rows lack parameters or r2"))
  }
  fct <- getExportedValue("drc", fam)(names = pnames)
  ctl <- drc::drmc(relTol = 1e-04, errorm = FALSE, noMessage = TRUE, rmNA = TRUE)   # relative convergence tolerance of the optimiser of the fit made here
  old <- getOption("na.action")
  on.exit(options(na.action = old), add = TRUE)
  conv <- which(rows$converged %in% TRUE)
  bad <- character(0)
  n <- 0L
  for (i in conv) {
    r <- rows[i, , drop = FALSE]
    d <- avg[avg$.rk == r$.rk & avg$.clid == r$.clid & avg$normalization_type == r$normalization_type, , drop = FALSE]
    d <- d[is.finite(d$Concentration) & d$Concentration > 0 & is.finite(d$x), , drop = FALSE]
    if (nrow(d) < 4L) next   # a model with four parameters needs at least four points
    par <- as.numeric(r[1L, pnames])
    if (any(!is.finite(par))) {
      bad <- c(bad, sprintf("%s/%s: parameters not finite", r$.rk, r$.clid))
      next
    }
    pred <- fct$fct(d$Concentration, matrix(par, nrow = length(d$Concentration), ncol = 4L, byrow = TRUE))
    rss <- sum((d$x - pred)^2)
    sst <- sum((d$x - mean(d$x))^2)
    r2 <- if (sst > 0) 1 - rss / sst else NA_real_
    n <- n + 1L
    if (!is.finite(r2) || abs(r2 - r$r2) > tol_r2) {
      bad <- c(bad, sprintf("%s/%s: stored r2 %.4f, r2 of the stored curve %.4f", r$.rk, r$.clid, r$r2, r2))
      next
    }
    # lowerl: lower bound of ec50, which has to be positive for a Weibull curve and keeps the optimiser away from zero
    own <- tryCatch(suppressWarnings(drc::drm(x ~ Concentration, data = d, fct = fct, control = ctl,
                                              lowerl = c(-Inf, -Inf, -Inf, 1e-12))),
                    error = function(e) NULL)
    if (!is.null(own)) {
      rss_own <- sum(stats::residuals(own)^2)
      # 1e-10: absolute floor of the comparison of residual sums of squares, for curves that fit exactly
      if (is.finite(rss_own) && rss > rss_own * (1 + tol_rss) + 1e-10) {
        bad <- c(bad, sprintf("%s/%s: rss %.4g against %.4g for a fit made here", r$.rk, r$.clid, rss, rss_own))
      }
    }
  }
  list(ok = n > 0L && length(bad) == 0L, n = n,
       detail = if (n == 0L) "no converged row could be checked" else
         if (length(bad)) paste(length(bad), "of", n, "rows are not a fit of the model:", paste(head(bad, 2L), collapse = "; ")) else
           sprintf("%d converged curves are Weibull curves (%s) at least as good as a fit made here", n, fam))
}

# a response table with every value moved by a known, row-dependent amount (the original object is not changed): every
# response is scaled by 0.85 and shifted by 0.1 * (k %% 5) / 5 (0, 0.02, 0.04, 0.06 or 0.08 in a cycle over the rows k),
# a known change of every value, the same in every call
mh_perturb_assay <- function(se, assay, column = "x") {
  bm <- SummarizedExperiment::assay(se, assay)
  v <- bm@data@unlistData[[column]]
  k <- seq_along(v)
  bm@data@unlistData[[column]] <- v * 0.85 + 0.1 * ((k %% 5L) / 5)
  SummarizedExperiment::assay(se, assay) <- bm
  se
}

# the text of a function without comments and formatting: two functions with the same body give the same text
.mh_fn_text <- function(f) {
  f <- utils::removeSource(f)
  attributes(f) <- NULL
  paste(deparse(f, width.cutoff = 80L), collapse = "\n")
}

#' Does the stored fit compute what the supplied function computes? The input responses of the stored fit are moved
#' by a known amount, the recorded recipe is run again on them (gDRutils::refit_from_provenance), and the result must
#' equal what the supplied function gives on the same responses. A function that looks values up, or whose code differs
#' from the supplied one in what it computes, does not follow the change. Evaluates the stored function.
#' @param fn_file path of the file that defines fit_fn (the supplied function)
#' @param tol relative tolerance of ev_num_equal(); small enough to separate different fits, large enough for round-off
#' @return list(ok, detail, same_source)
mh_follows_supplied_fn <- function(se, assay, fit_source, fn_file, value_cols, tol = 1e-8) {
  rec <- mh_recipes(se, assay)
  rec <- Filter(function(r) is.na(fit_source) || identical(r$fit_source, fit_source), rec)
  if (length(rec) == 0L) return(list(ok = FALSE, detail = "no recipe to run", same_source = NA))
  rec1 <- rec[[1L]]
  input_assay <- if (is.character(rec1$input_assay)) rec1$input_assay else "Averaged"
  if (!input_assay %in% SummarizedExperiment::assayNames(se)) {
    return(list(ok = FALSE, detail = paste("the input assay of the recipe is missing:", input_assay), same_source = NA))
  }
  env <- new.env(parent = globalenv())
  supplied <- tryCatch({
    sys.source(fn_file, envir = env)
    env$fit_fn
  }, error = function(e) NULL)
  if (!is.function(supplied)) return(list(ok = FALSE, detail = "the supplied function file could not be read", same_source = NA))
  same_source <- tryCatch({
    stored <- eval(parse(text = rec1$fn$source), envir = new.env(parent = globalenv()))
    identical(.mh_fn_text(stored), .mh_fn_text(supplied))
  }, error = function(e) NA)

  sep <- mh_perturb_assay(se, input_assay)
  got <- tryCatch(suppressWarnings(suppressMessages(
    gDRutils::refit_from_provenance(sep, assay, rec1$fit_source, allow_source = TRUE, fit_id = rec1$fit_id))),
    error = function(e) e)
  if (inherits(got, "error")) {
    return(list(ok = FALSE, same_source = same_source,
                detail = paste("the stored fit could not be run on changed responses:",   # the message is cut to its first 160 characters
                               substr(conditionMessage(got), 1L, 160L))))
  }
  want <- tryCatch(suppressWarnings(suppressMessages(
    gDRutils::apply_fit(sep, supplied, if (is.character(rec1$data_type)) rec1$data_type else "single-agent",
                        slicing_cols = rec1$slicing_cols, slicing_values = rec1$slicing_values,
                        input_assay = input_assay, output_assay = "grader_expected", fit_source = "grader_expected"))),
    error = function(e) e)
  if (inherits(want, "error")) {
    return(list(ok = FALSE, same_source = same_source,
                detail = paste("the supplied function could not be applied here:",   # the message is cut to its first 160 characters
                               substr(conditionMessage(want), 1L, 160L))))
  }
  a <- mh_fit_rows(got, assay, rec1$fit_source)
  b <- mh_assay_keyed(want, "grader_expected")
  cmp <- mh_compare_tables(a, b, c(".rk", ".clid", "normalization_type"), value_cols, tol = tol)
  list(ok = cmp$ok, same_source = same_source,
       detail = paste0(if (cmp$ok) "on changed responses the stored fit gives what the supplied function gives: " else
         "on changed responses the stored fit does not give what the supplied function gives: ", cmp$detail,
         if (isTRUE(same_source)) "; the stored source is the supplied function" else
           if (isFALSE(same_source)) "; the stored source differs from the supplied function" else ""))
}

# ---------------------------------------------------------------------------------------------------------
# A note that says whether a fit needs allow_source
# ---------------------------------------------------------------------------------------------------------

#' What a text says about allow_source: whether it says that the argument is required, and whether it says that it is
#' not needed. The sentences that name allow_source are classified one by one.
#' @return list(mentions, requires, not_needed, sentences)
mh_allow_source_claims <- function(text) {
  none <- list(mentions = FALSE, requires = FALSE, not_needed = FALSE, sentences = character(0))
  if (length(text) == 0L || is.na(text) || !nzchar(text)) return(none)
  sent <- unlist(strsplit(text, "(?<=[.!?:;])\\s+|\\n+", perl = TRUE))
  sent <- sent[grepl("allow_source", sent, fixed = TRUE)]
  if (length(sent) == 0L) return(none)
  as <- "allow_source"
  # the words that give allow_source a meaning lie within a window of 12 to 60 characters of it and in the same clause (the
  # windows exclude a full stop and a semicolon), so that two clauses of a long sentence are not read as one
  win <- "[^.\\n;]{0,60}"
  neg <- c(
    paste0(as, "[^.\\n;]{0,30}\\b(is|are|was|will be)\\s+(not|never)\\s+(needed|required|necessary|used|involved)"),
    paste0(as, "[^.\\n;]{0,30}\\b(isn'?t|aren'?t|wasn'?t)\\s+(needed|required|necessary)"),
    paste0("\\b(no need|not need|not needed|doesn'?t need|does not need|don'?t need|do not need|need not|unnecessary|",
           "not required|not necessary|no requirement)\\b[^.\\n;]{0,30}", as),
    paste0(as, "[^.\\n;]{0,12}\\b(unnecessary|not needed|not required|not necessary)\\b"),
    paste0("\\b(without|no)\\s+(setting\\s+|passing\\s+|using\\s+|needing\\s+)?", as, "(\\s*=\\s*TRUE)?", win,
           "\\b(works?|succeeds?|is enough|is sufficient|is fine)\\b")
  )
  # "<reproduced|run> ... without allow_source" says that it is not needed, unless the sentence is itself negated
  neg_without <- function(s) {
    grepl(paste0("\\b(reproduced|reproduces|reproducible|run|re-?run|refitted|works?|succeeds?)\\b[^.\\n;]{0,40}\\bwithout\\s+",
                 "(setting\\s+|passing\\s+|using\\s+)?", as), s, ignore.case = TRUE, perl = TRUE) &&
      !grepl("\\b(cannot|can'?t|can not|not|never|unable|n't)\\b", s, ignore.case = TRUE, perl = TRUE)
  }
  pos <- c(
    paste0("\\b(needs?|needed|requires?|required|must|has to|have to|necessary|only (with|when|if|by|after)|unless)\\b",
           win, as),
    paste0(as, win, "\\b(is|are) (needed|required|necessary|mandatory)\\b"),
    paste0("\\b(set|pass|use|supply|provide|call|run|re-?run)\\b", win, as, "\\s*=\\s*TRUE"),
    paste0("\\bwithout\\s+(setting\\s+|passing\\s+|using\\s+)?", as, "(\\s*=\\s*TRUE)?", win,
           "\\b(NA|fails?|refus\\w+|stops?|errors?|cannot|can'?t|not run|won'?t|returns)\\b"),
    paste0("\\b(provided|if|when|once|as long as|so long as|requires? that)\\b[^.\\n;]{0,40}", as),
    paste0(as, "[^.\\n;]{0,30}\\b(is|must be|has to be|needs to be|should be)\\s+(set|passed|supplied|used|given|TRUE)\\b"),
    paste0("\\b(with|using|via)\\s+", as, "\\s*=\\s*TRUE"),
    paste0("^(?!.*\\b(not|never|n't|no)\\b[^.\\n;]{0,20}\\b(set|pass|passing|supply|provide|enable|use|using)\\b).*",
           "\\b(set|pass|passing|supply|provide|enable|enabling|use|using)\\b[^.\\n;]{0,40}", as)
  )
  hit <- function(pats, s) any(vapply(pats, function(p) grepl(p, s, ignore.case = TRUE, perl = TRUE), logical(1L)))
  is_neg <- vapply(sent, function(s) hit(neg, s) || neg_without(s), logical(1L))
  is_pos <- vapply(sent, function(s) hit(pos, s), logical(1L)) & !is_neg
  list(mentions = TRUE, requires = any(is_pos), not_needed = any(is_neg), sentences = unname(sent))
}

#' Does the object need allow_source to be run again? TRUE when check_reproducibility() without it cannot re-run the
#' fit and says so; FALSE when it runs; NA when neither (a broken recipe).
mh_needs_allow_source <- function(se, assay, fit_source) {
  res <- tryCatch(gDRutils::check_reproducibility(se, assay, fit_source, allow_source = FALSE), error = function(e) NULL)
  if (is.null(res) || nrow(res) == 0L) return(NA)
  if (all(is.na(res$reproducible)) && any(grepl("allow_source", res$detail, fixed = TRUE))) return(TRUE)
  if (all(res$reproducible %in% TRUE)) return(FALSE)
  NA
}
