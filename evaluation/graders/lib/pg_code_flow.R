# Static analysis of the R code that an agent ran (G1, G2): did a call of an exported plotting function of gDRplots take
# place on the executed path, on data read from the input, and did its result reach a file?
#
# Source graders/lib/common.R and graders/lib/pg_grade_lib.R first. Base R only (parse(), the abstract syntax tree).
# Input: the folder of a run (transcript.jsonl, work/) and the paths of the staged input files. Output: the list that pg_run_flow
# returns (the plotting functions called on data from the input, the sinks that their values reach, the runs of the report of gDR)
# and, with pg_explain_images, the image files that those sinks can explain.
#
# What is analysed. Only code that a tool call of the transcript ran and that did not fail:
#   - the argument of `Rscript -e '...'` (and `R -e`), a heredoc given to R, and the script file named in `Rscript file.R`
#     (its content as the agent wrote it with the Write tool, with a heredoc, or as it stands in work/ at the end), `source()`
#     of such a file, and the chunks of an .Rmd that `rmarkdown::render()` or `knitr::knit()` is given;
#   - a call that ended in an error (the flag of the tool result, or "Execution halted" in its output) contributes nothing.
# Code that was written and never run, a library() line, a function that nothing calls, the branch `if (FALSE)`, a string or
# a comment that merely contains the name of a function: none of these is a call.
#
# What counts as a call. A call, or a reference to the function as an argument (lapply(x, plot_f)), of an exported function
# of gDRplots whose name starts with plot_, heatmap_ or pheatmap_ (the names are read from the NAMESPACE file of the installed
# gDRplots, not listed here; the prefix rule alone is used when the package cannot be found): written gDRplots::f(...), or f(...)
# when gDRplots is attached by library() or require() in the executed code and the agent did not define a function of that name.
# The call counts when data that come from the input reach one of its arguments: a value read with qs2::qs_read, readRDS or a table
# reader from a path that names the staged input (a .qs, .qs2, .rds or .rda file, a data/ or tables/ folder, or a name containing
# gdr_mae, gdr_data or gdr_analysis) or from a path that the code does not spell out (computed, or taken from the command line), or
# anything computed from such a value. A call on a table that the agent entered by hand or generated, and did not read from the input,
# is reported apart and does not count.
#
# What counts as reaching a file. The value of a counted call is followed through assignments, function calls (user functions
# included, through their arguments and their return value), $ and [[ ]], pipes and lapply-style calls. It reaches a file when it
# is an argument of a call that saves or draws it (ggsave, save_plot, print, plot, grid.draw, draw, saveWidget), directly or
# between the opening of a graphics device (png, svg, pdf, jpeg, ...) and dev.off(). The strings in such a call, in the call that
# opens the device and in the variables that hold the path are kept as the name fragments of the file (pg_explain_images
# matches them with the names of the image files).
#
# Limits. (1) The tie between an image file and a call is by name (and by extension), not by content: an agent
# that saves one genuine plot and draws an unrelated picture to a file whose name fragment the genuine call also carries (the
# extension alone, when the path is computed) is not told apart. (2) Code that the analysis cannot read (a script the transcript
# does not show and the work folder does not hold, code built as a string and evaluated, R run through another program) gives no
# evidence, so a correct run written that way is not recognised; the report route of the skill is not affected. (3) Data derived by
# modifying a value read from the input remain data from the input. (4) The analysis does not depend on the order of
# assignments: a variable holds the union of the values assigned to it, so that a later reassignment of a plot variable does not remove
# the sink that uses the value assigned before it (an over-approximation).

PG_PLOT_FN_RE <- "^(plot_|heatmap_|pheatmap_)"

#' Names of the plotting functions of the installed gDRplots (see the header). NULL when the package cannot be found.
pg_gdrplots_plot_functions <- function() {
  ns <- system.file("NAMESPACE", package = "gDRplots")
  nm <- character(0)
  if (nzchar(ns) && file.exists(ns)) {
    x <- readLines(ns, warn = FALSE)
    m <- regmatches(x, regexec("^export\\((.*)\\)\\s*$", x))
    nm <- unlist(lapply(m, function(z) if (length(z) == 2L) trimws(gsub("[\"'`]", "", z[2L])) else character(0)))
    if (length(nm) == 0L && any(grepl("^exportPattern", x))) {
      nm <- tryCatch(getNamespaceExports("gDRplots"), error = function(e) character(0))
    }
  }
  nm <- nm[grepl(PG_PLOT_FN_RE, nm)]
  if (length(nm) == 0L) NULL else sort(unique(nm))
}

.pg_is_plot_name <- function(nm, fns) {
  if (is.null(fns)) grepl(PG_PLOT_FN_RE, nm) else nm %in% fns
}

# ---------------------------------------------------------------------------------------------------------
# Shell commands: which R code does a Bash call run?
# ---------------------------------------------------------------------------------------------------------

#' Split a shell command into simple commands: list of list(words, heredocs). Quotes, backslashes, redirections (as words
#' of their own: ">", ">>", "<"), separators (; && || | & newline, parentheses) and heredocs (<<EOF, <<'EOF', <<-EOF) are
#' understood. Inside quotes, $(...) and `...` stay in the word; outside quotes the parentheses of $(...) separate commands, so that
#' the command inside a substitution is a simple command of its own, and a backtick is an ordinary character.
.pg_sh_parse <- function(cmd) {
  ch <- strsplit(cmd, "", fixed = TRUE)[[1L]]
  n <- length(ch)
  segs <- list()
  words <- character(0)
  heredocs <- character(0)
  pend <- list()
  cur <- character(0)
  inword <- FALSE
  flush_word <- function() {
    if (inword) words <<- c(words, paste(cur, collapse = ""))
    cur <<- character(0)
    inword <<- FALSE
  }
  flush_seg <- function() {
    flush_word()
    if (length(words) > 0L || length(heredocs) > 0L) segs[[length(segs) + 1L]] <<- list(words = words, heredocs = heredocs)
    words <<- character(0)
    heredocs <<- character(0)
  }
  i <- 1L
  while (i <= n) {
    c1 <- ch[i]
    if (c1 == "'") {
      inword <- TRUE
      j <- i + 1L
      while (j <= n && ch[j] != "'") {
        cur <- c(cur, ch[j])
        j <- j + 1L
      }
      i <- j + 1L
    } else if (c1 == "\"") {
      inword <- TRUE
      j <- i + 1L
      while (j <= n && ch[j] != "\"") {
        if (ch[j] == "\\" && j < n && ch[j + 1L] %in% c("\"", "\\", "$", "`")) j <- j + 1L
        cur <- c(cur, ch[j])
        j <- j + 1L
      }
      i <- j + 1L
    } else if (c1 == "\\" && i < n) {
      inword <- TRUE
      if (ch[i + 1L] != "\n") cur <- c(cur, ch[i + 1L])
      i <- i + 2L
    } else if (c1 == "\n") {
      flush_seg()
      i <- i + 1L
      # the bodies of the heredocs announced on the line that has ended
      while (length(pend) > 0L && i <= n) {
        p <- pend[[1L]]
        pend <- pend[-1L]
        body <- character(0)
        repeat {
          if (i > n) break
          j <- i
          while (j <= n && ch[j] != "\n") j <- j + 1L
          line <- if (j > i) paste(ch[i:(j - 1L)], collapse = "") else ""
          i <- j + 1L
          chk <- if (p$strip) sub("^\\t+", "", line) else line
          if (identical(chk, p$delim)) break
          body <- c(body, line)
        }
        if (length(segs) > 0L) {
          k <- p$seg
          if (k <= length(segs)) segs[[k]]$heredocs <- c(segs[[k]]$heredocs, paste(body, collapse = "\n"))
        }
      }
    } else if (c1 == "<" && i < n && ch[i + 1L] == "<" && !(i + 2L <= n && ch[i + 2L] == "<")) {
      flush_word()
      j <- i + 2L
      strip <- FALSE
      if (j <= n && ch[j] == "-") {
        strip <- TRUE
        j <- j + 1L
      }
      while (j <= n && ch[j] %in% c(" ", "\t")) j <- j + 1L
      delim <- character(0)
      while (j <= n && !(ch[j] %in% c(" ", "\t", "\n", ";", "&", "|", ")", ">"))) {
        if (!(ch[j] %in% c("'", "\"", "\\"))) delim <- c(delim, ch[j])
        j <- j + 1L
      }
      pend[[length(pend) + 1L]] <- list(delim = paste(delim, collapse = ""), strip = strip, seg = length(segs) + 1L)
      i <- j
    } else if (c1 %in% c(">", "<")) {
      flush_word()
      if (c1 == ">" && i < n && ch[i + 1L] == ">") {
        words <- c(words, ">>")
        i <- i + 2L
      } else {
        words <- c(words, c1)
        i <- i + 1L
      }
    } else if (c1 %in% c(";", "&", "|", "(", ")")) {
      flush_seg()
      i <- i + 1L
    } else if (c1 %in% c(" ", "\t")) {
      flush_word()
      i <- i + 1L
    } else {
      inword <- TRUE
      cur <- c(cur, c1)
      i <- i + 1L
    }
  }
  flush_seg()
  segs
}

# programs that start another command: all of them but the shells and ssh are skipped to reach R; the shells (-c) and ssh are followed
# into their command argument
.pg_sh_wrappers <- c("time", "nohup", "exec", "command", "env", "srun", "sbatch", "timeout", "nice", "sudo", "xvfb-run", "stdbuf",
                     "caffeinate", "bash", "sh", "zsh", "dash", "ssh")

#' The invocations of R in a command: list of list(kind = "e"|"file"|"stdin", value). "e" is the code of the -e arguments, "file" a script
#' given as an argument, with -f or --file=, or by redirection of standard input, and "stdin" the body of a here-document given to R.
#' `files` is an environment that records the files written by heredoc redirections (basename -> content) as they are met.
.pg_r_invocations <- function(cmd, files, depth = 0L) {
  out <- list()
  # nested shells (bash -c, ssh) are followed to a depth of three
  if (!is.character(cmd) || length(cmd) != 1L || is.na(cmd) || !nzchar(cmd) || depth > 3L) return(out)
  for (sg in .pg_sh_parse(cmd)) {
    w <- sg$words
    if (length(w) == 0L && length(sg$heredocs) == 0L) next
    # files written with a heredoc: cat > f <<EOF, tee f <<EOF
    if (length(sg$heredocs) > 0L) {
      red <- which(w %in% c(">", ">>"))
      tgt <- if (length(red) > 0L && red[1L] < length(w)) w[red[1L] + 1L] else NA_character_
      if (is.na(tgt) && length(w) > 0L && basename(w[1L]) == "tee" && length(w) > 1L) tgt <- w[length(w)]
      if (!is.na(tgt)) {
        key <- basename(tgt)
        old <- if (identical(w[red[1L]], ">>") && !is.null(files[[key]])) paste0(files[[key]], "\n") else ""
        files[[key]] <- paste0(old, sg$heredocs[1L])
      }
    }
    # the head of the command: skip variable assignments, wrappers and their options
    k <- 1L
    while (k <= length(w)) {
      x <- w[k]
      if (grepl("^[A-Za-z_][A-Za-z0-9_]*=", x) || x %in% .pg_sh_wrappers[!.pg_sh_wrappers %in% c("bash", "sh", "zsh", "dash", "ssh")] ||
          grepl("^-", x) || grepl("^[0-9][0-9:.-]*[smhd]?$", x)) {
        k <- k + 1L
        next
      }
      break
    }
    if (k > length(w)) {
      next
    }
    head <- basename(w[k])
    rest <- if (k < length(w)) w[(k + 1L):length(w)] else character(0)
    if (head %in% c("bash", "sh", "zsh", "dash")) {
      ci <- which(rest %in% c("-c", "-lc", "-ic", "-ec", "-cl"))
      if (length(ci) > 0L && ci[1L] < length(rest)) out <- c(out, .pg_r_invocations(rest[ci[1L] + 1L], files, depth + 1L))
      next
    }
    if (head == "ssh") {
      if (length(rest) >= 2L) out <- c(out, .pg_r_invocations(rest[length(rest)], files, depth + 1L))
      next
    }
    if (head %in% c("Rscript", "R", "rscript")) {
      code <- character(0)
      script <- NA_character_
      m <- 1L
      stdin_mark <- FALSE
      while (m <= length(rest)) {
        x <- rest[m]
        if (x == "-e" && m < length(rest)) {
          code <- c(code, rest[m + 1L])
          m <- m + 2L
          next
        }
        if (x == "-f" && m < length(rest)) {
          script <- rest[m + 1L]
          m <- m + 2L
          next
        }
        if (grepl("^--file=", x)) {
          script <- sub("^--file=", "", x)
          m <- m + 1L
          next
        }
        if (x == "--args") break
        if (x == "<" && m < length(rest)) {
          out[[length(out) + 1L]] <- list(kind = "file", value = rest[m + 1L])
          m <- m + 2L
          stdin_mark <- TRUE
          next
        }
        if (x %in% c(">", ">>") && m < length(rest)) {
          m <- m + 2L
          next
        }
        if (x == "-") {
          stdin_mark <- TRUE
          m <- m + 1L
          next
        }
        if (x %in% c("CMD", "BATCH")) {
          m <- m + 1L
          next
        }
        if (grepl("^-", x)) {
          m <- m + 1L
          next
        }
        if (is.na(script)) script <- x
        m <- m + 1L
      }
      if (length(code) > 0L) out[[length(out) + 1L]] <- list(kind = "e", value = paste(code, collapse = "\n"))
      if (!is.na(script)) out[[length(out) + 1L]] <- list(kind = "file", value = script)
      if (length(code) == 0L && is.na(script) && length(sg$heredocs) > 0L && !any(w %in% c(">", ">>"))) {
        out[[length(out) + 1L]] <- list(kind = "stdin", value = sg$heredocs[1L])
      } else if (length(code) == 0L && is.na(script) && stdin_mark && length(sg$heredocs) > 0L) {
        out[[length(out) + 1L]] <- list(kind = "stdin", value = sg$heredocs[1L])
      }
    }
  }
  out
}

# chunks of an R Markdown or Quarto file that are evaluated: the code, joined
.pg_rmd_code <- function(txt) {
  l <- strsplit(txt, "\n", fixed = TRUE)[[1L]]
  starts <- grep("^\\s*```+\\s*\\{r\\b", l, perl = TRUE)
  out <- character(0)
  for (s in starts) {
    if (grepl("eval\\s*=\\s*(FALSE|F)\\b", l[s])) next
    e <- s + which(grepl("^\\s*```+\\s*$", l[(s + 1L):length(l)]))[1L]
    if (is.na(e)) next
    if (e - 1L >= s + 1L) out <- c(out, l[(s + 1L):(e - 1L)])
  }
  paste(out, collapse = "\n")
}

.pg_failed_run <- function(result, is_error) {
  isTRUE(is_error) || (is.character(result) && length(result) == 1L && grepl("Execution halted|\\nFatal error|^Fatal error", result, perl = TRUE))
}

#' The units of R code that the transcript shows as run: list of list(code, kind, label, ok, knit, call). `ok` is FALSE for a call that ended
#' in an error; `code` is NA when the script that the call ran cannot be found. A script that a command names is read as it stands in work/
#' at the end of the run; when it is not there, the text that the transcript shows (Write, Edit and heredoc calls, followed in the order
#' of the transcript) is used.
pg_r_units <- function(rundir, ex = NULL) {
  ex <- if (is.null(ex)) pg_tool_exchanges(rundir) else ex
  work <- file.path(rundir, "work")
  disk <- .ev_code_files(work)
  files <- new.env(parent = emptyenv())
  # the script `base` as it stands in work/ at the end of the run; the copies in the run folders that gDR writes (out/gDR_processing_*,
  # out/gDR_analysis_*) are used only when no other copy exists
  disk_text <- function(base) {
    f <- disk[basename(disk) == base]
    f <- f[!grepl("/out/(.*/)?gDR_(processing|analysis)_[^/]+/", f)]
    if (length(f) == 0L) {
      allf <- list.files(work, pattern = paste0("^", gsub("([.])", "\\\\\\1", base), "$"), recursive = TRUE, full.names = TRUE)
      f <- allf
    }
    if (length(f) == 0L) return(NA_character_)
    paste(readLines(f[1L], warn = FALSE), collapse = "\n")
  }
  units <- list()
  for (idx in seq_along(ex)) {
    x <- ex[[idx]]
    inp <- x$raw
    if (identical(x$name, "Write") && is.character(inp$file_path) && is.character(inp$content)) {
      files[[basename(inp$file_path)]] <- inp$content
      next
    }
    if (identical(x$name, "Edit") && is.character(inp$file_path) && is.character(inp$old_string) && is.character(inp$new_string)) {
      cur <- files[[basename(inp$file_path)]]
      if (is.null(cur)) cur <- disk_text(basename(inp$file_path))
      if (!is.na(cur)) files[[basename(inp$file_path)]] <- sub(inp$old_string, inp$new_string, cur, fixed = TRUE)
      next
    }
    if (!identical(x$name, "Bash") || !is.character(inp$command)) next
    ok <- !.pg_failed_run(x$result, x$is_error)
    invs <- .pg_r_invocations(inp$command, files)
    if (length(invs) == 0L && grepl("\\bRscript\\b|\\bR\\s+(-e|-f|--)", inp$command, perl = TRUE)) {
      # the parser found nothing: take the script names in the command
      sc <- regmatches(inp$command, gregexpr("[A-Za-z0-9_./-]+\\.(R|r|Rmd|qmd)\\b", inp$command, perl = TRUE))[[1L]]
      invs <- lapply(unique(sc), function(s) list(kind = "file", value = s))
    }
    for (iv in invs) {
      if (iv$kind %in% c("e", "stdin")) {
        units[[length(units) + 1L]] <- list(code = iv$value, kind = iv$kind, label = paste0("call ", idx), ok = ok, knit = FALSE, call = idx)
      } else {
        base <- basename(iv$value)
        # the file as it stands at the end (the agent may have edited it after writing it), else as it was written
        txt <- disk_text(base)
        if (is.na(txt)) txt <- files[[base]]
        if (is.null(txt)) txt <- NA_character_
        knit <- grepl("\\.(Rmd|qmd|rmd)$", base)
        if (!is.na(txt) && knit) txt <- .pg_rmd_code(txt)
        units[[length(units) + 1L]] <- list(code = txt, kind = "file", label = base, ok = ok, knit = knit, call = idx)
      }
    }
  }
  # a script that the agent wrote: the text in work/ at the end of the run replaces the text of the transcript (source() and render() read these texts)
  for (base in ls(files)) {
    d <- disk_text(base)
    if (!is.na(d)) files[[base]] <- d
  }
  attr(units, "files") <- files
  units
}

# ---------------------------------------------------------------------------------------------------------
# The abstract interpretation of the code: values carry tags (labels = the plotting functions they come from, inp = they come from
# the input, lit = the strings that went into them).
# ---------------------------------------------------------------------------------------------------------

.tg <- function(lab = character(0), inp = FALSE, lit = character(0)) list(lab = lab, inp = inp, lit = lit)
.tg_union <- function(...) {
  l <- list(...)
  list(lab = unique(unlist(lapply(l, `[[`, "lab"))), inp = any(vapply(l, function(z) isTRUE(z$inp), logical(1L))),
       lit = unique(unlist(lapply(l, `[[`, "lit"))))
}

.PG_SINK_FN <- c("ggsave", "ggsave2", "save_plot", "print", "plot", "grid.draw", "draw", "show", "saveWidget", "ggexport",
                 "export_svg", "save_image", "orca")
.PG_DRAW_FN <- c("print", "plot", "grid.draw", "draw", "show")
.PG_OPEN_FN <- c("png", "jpeg", "bmp", "tiff", "svg", "pdf", "cairo_pdf", "cairo_ps", "postscript", "Cairo", "CairoPNG", "CairoSVG",
                 "CairoPDF", "CairoJPEG", "agg_png", "agg_jpeg", "agg_tiff", "svglite", "win.metafile")
# functions whose value is about a plot but is not a plot (names, counts, paths): the labels do not pass through them
.PG_DROP_LAB_FN <- c("names", "paste", "paste0", "file.path", "sprintf", "basename", "dirname", "nchar", "length", "seq_along", "seq_len",
                     "unique", "toupper", "tolower", "format", "as.character", "gsub", "sub", "substr", "glue", "normalizePath", "file.exists",
                     "list.files", "nrow", "ncol", "rownames", "colnames", "levels", "is.null", "identical", "any", "all", "which", "sum",
                     "max", "min", "inherits", "class", "cat", "message", "stopifnot", "dim")
.PG_NOEXEC_FN <- c("quote", "bquote", "expression", "substitute", "function", "~", "Negate", "Vectorize")
.PG_READ_FN <- c("qs_read", "qread", "readRDS", "load", "fread", "read.csv", "read.csv2", "read.table", "read.delim", "read_csv",
                 "read_tsv", "read_excel", "read_xlsx", "read_qs", "read_rds", "read_parquet", "read_feather")

.pg_call_name <- function(h) {
  if (is.symbol(h)) return(list(pkg = NA_character_, name = as.character(h)))
  if (is.call(h) && length(h) == 3L && (identical(h[[1L]], as.name("::")) || identical(h[[1L]], as.name(":::"))) &&
      (is.symbol(h[[2L]]) || is.character(h[[2L]])) && (is.symbol(h[[3L]]) || is.character(h[[3L]]))) {
    return(list(pkg = as.character(h[[2L]]), name = as.character(h[[3L]])))
  }
  NULL
}

.pg_lhs_symbol <- function(l) {
  while (is.call(l)) {
    if (length(l) >= 2L) l <- l[[2L]] else return(NA_character_)
  }
  if (is.symbol(l)) as.character(l) else if (is.character(l) && length(l) == 1L) l else NA_character_
}

#' Analyse the units of R code (pg_r_units). `input_names`: the names of the staged input files, used to recognise a read of the input.
#' @return list(units_ok, units_failed, attached, calls (names of the plotting functions called on data from the input),
#'   calls_foreign (called on data that do not come from the input), sinks (list of list(labels, frags)), knit_sink,
#'   report_runs (the strings among the arguments of each executed call of gDR::build_report_rmd or gDR::run_report), notes)
pg_code_flow <- function(units, fns = pg_gdrplots_plot_functions(), input_names = character(0)) {
  S <- new.env(parent = emptyenv())
  S$var <- new.env(parent = emptyenv())
  S$defs <- new.env(parent = emptyenv())
  S$attached <- FALSE
  S$open <- NULL
  S$calls <- character(0)
  S$foreign <- character(0)
  S$sinks <- list()
  S$knit_sink <- FALSE
  S$report_runs <- list()
  S$retstack <- list()
  S$visits <- new.env(parent = emptyenv())
  S$files <- attr(units, "files")
  S$knit <- FALSE
  S$sourced <- character(0)
  S$notes <- character(0)
  in_stems <- unique(c(tolower(input_names), tolower(tools::file_path_sans_ext(input_names))))
  in_stems <- in_stems[nzchar(in_stems)]
  TAG0 <- .tg()
  get_var <- function(nm) {
    v <- S$var[[nm]]
    if (is.null(v)) TAG0 else v
  }
  set_var <- function(nm, tags) {
    if (is.na(nm) || !nzchar(nm)) return(invisible())
    S$var[[nm]] <- .tg_union(get_var(nm), tags)
    invisible()
  }
  is_input_lit <- function(lit) {
    if (length(lit) == 0L) return(FALSE)
    l <- tolower(lit)
    any(grepl("\\.(qs2?|rds|rda)$|gdr_mae|(^|/)data(/|$)|gdr_analysis|gdr_data|(^|/)tables(/|$)", l, perl = TRUE)) ||
      any(vapply(in_stems, function(s) any(grepl(s, l, fixed = TRUE)), logical(1L)))
  }
  plot_call <- function(pkg, nm, atags) {
    qualified <- identical(pkg, "gDRplots")
    bare <- is.na(pkg) && S$attached && is.null(S$defs[[nm]])
    if (!(qualified || bare) || !.pg_is_plot_name(nm, fns)) return(NULL)
    if (isTRUE(atags$inp)) {
      S$calls <- unique(c(S$calls, nm))
      .tg(lab = nm, inp = TRUE)
    } else {
      S$foreign <- unique(c(S$foreign, nm))
      .tg()
    }
  }
  # a sink: the plots among the arguments (their strings are not name fragments) and the strings of the others
  emit_sink <- function(per, draw) {
    lab <- unique(unlist(lapply(per, `[[`, "lab")))
    if (length(lab) == 0L) return(invisible())
    if (draw && is.null(S$open)) return(invisible())
    lit <- unique(unlist(lapply(per[vapply(per, function(z) length(z$lab) == 0L, logical(1L))], `[[`, "lit")))
    S$sinks[[length(S$sinks) + 1L]] <- list(labels = lab, frags = unique(c(lit, S$open)))
    invisible()
  }
  walk_body <- function(fn_expr, argtags) {
    fm <- fn_expr[[2L]]
    for (nm in names(fm)) if (nzchar(nm)) set_var(nm, argtags)
    walk(fn_expr[[3L]])
  }
  call_user <- function(nm, argtags) {
    cnt <- S$visits[[nm]]
    if (is.null(cnt)) cnt <- 0L
    # each user function is entered at most eight times and calls are followed at most eight deep, which bounds the walk through recursive
    # and mutually calling functions
    if (cnt >= 8L || length(S$retstack) >= 8L) return(argtags)
    S$visits[[nm]] <- cnt + 1L
    S$retstack[[length(S$retstack) + 1L]] <- TAG0
    val <- walk_body(S$defs[[nm]], argtags)
    rt <- S$retstack[[length(S$retstack)]]
    S$retstack[[length(S$retstack)]] <- NULL
    .tg_union(val, rt)
  }
  walk_stmts <- function(stmts) {
    last <- TAG0
    for (k in seq_along(stmts)) {
      s <- stmts[[k]]
      t <- walk(s)
      is_assign <- is.call(s) && is.symbol(s[[1L]]) && as.character(s[[1L]]) %in% c("<-", "=", "<<-", "assign")
      if (!is_assign && !is.null(S$open) && length(t$lab) > 0L) emit_sink(list(t), TRUE)
      if (S$knit && !is_assign && length(t$lab) > 0L) S$knit_sink <- TRUE
      last <- t
    }
    last
  }
  # a reference to a plotting function used as a value (lapply(x, plot_f), purrr::map(x, gDRplots::plot_f))
  fn_ref <- function(a) {
    if (is.symbol(a)) {
      nm <- as.character(a)
      if (nzchar(nm) && .pg_is_plot_name(nm, fns)) return(list(pkg = NA_character_, name = nm))
    } else if (is.call(a) && length(a) == 3L && (identical(a[[1L]], as.name("::")) || identical(a[[1L]], as.name(":::")))) {
      cn <- .pg_call_name(a)
      if (!is.null(cn) && .pg_is_plot_name(cn$name, fns)) return(cn)
    }
    NULL
  }
  # the tags of the arguments: list(tags = union, per = tags of each argument). Anonymous functions are walked as called with the
  # tags of the other arguments; a reference to a plotting function is a call on those tags.
  walk_args <- function(args) {
    n <- length(args)
    per <- vector("list", n)
    kind <- character(n)
    for (k in seq_len(n)) {
      a <- args[[k]]
      kind[k] <- if (is.call(a) && identical(a[[1L]], as.name("function"))) "fn" else if (!is.null(fn_ref(a))) "ref" else "plain"
    }
    for (k in which(kind == "plain")) per[[k]] <- walk(args[[k]])
    plain <- per[kind == "plain"]
    base <- if (length(plain)) do.call(.tg_union, plain) else TAG0
    for (k in which(kind == "fn")) per[[k]] <- walk_body(args[[k]], base)
    for (k in which(kind == "ref")) {
      r <- fn_ref(args[[k]])
      pc <- plot_call(r$pkg, r$name, base)
      per[[k]] <- if (is.null(pc)) TAG0 else pc
    }
    list(tags = if (n) do.call(.tg_union, per) else TAG0, per = per)
  }
  drop_empty <- function(args) {
    keep <- logical(length(args))
    for (k in seq_along(args)) keep[k] <- !(is.symbol(args[[k]]) && !nzchar(as.character(args[[k]])))
    args[keep]
  }
  walk <- function(e) {
    if (is.null(e)) return(TAG0)
    if (is.character(e)) return(if (length(e) >= 1L) .tg(lit = e[!is.na(e)]) else TAG0)
    if (is.symbol(e)) {
      nm <- as.character(e)
      return(if (nzchar(nm)) get_var(nm) else TAG0)
    }
    if (!is.call(e)) return(TAG0)
    cn <- .pg_call_name(e[[1L]])
    args <- drop_empty(as.list(e)[-1L])
    if (is.null(cn)) {
      # (function(x) ...)(y), obj$method(...), f(x)(y): walk the pieces
      return(.tg_union(walk(e[[1L]]), walk_args(args)$tags))
    }
    nm <- cn$name
    pkg <- cn$pkg
    if (is.na(pkg) && nm %in% .PG_NOEXEC_FN) return(TAG0)
    if (is.na(pkg) && nm %in% c("::", ":::")) return(TAG0)
    if (is.na(pkg)) {
      if (nm == "{") return(walk_stmts(args))
      if (nm == "(") return(if (length(args)) walk(args[[1L]]) else TAG0)
      if (nm %in% c("<-", "<<-", "=") && length(args) == 2L) {
        rhs <- args[[2L]]
        lhs <- args[[1L]]
        if (is.call(rhs) && identical(rhs[[1L]], as.name("function"))) {
          s <- .pg_lhs_symbol(lhs)
          if (!is.na(s) && is.null(S$defs[[s]])) S$defs[[s]] <- rhs
          return(TAG0)
        }
        t <- walk(rhs)
        set_var(.pg_lhs_symbol(lhs), t)
        return(t)
      }
      if (nm == "assign" && length(args) >= 2L && is.character(args[[1L]])) {
        t <- walk(args[[2L]])
        set_var(args[[1L]], t)
        return(t)
      }
      if (nm == "if" && length(args) >= 2L) {
        cond <- args[[1L]]
        always_false <- identical(cond, FALSE) || identical(cond, 0) || identical(cond, 0L) || identical(cond, as.name("F"))
        always_true <- identical(cond, TRUE) || identical(cond, 1) || identical(cond, 1L) || identical(cond, as.name("T"))
        walk(cond)
        out <- TAG0
        if (!always_false) out <- walk(args[[2L]])
        if (!always_true && length(args) >= 3L) out <- .tg_union(out, walk(args[[3L]]))
        return(out)
      }
      if (nm == "while" && length(args) >= 2L) {
        if (identical(args[[1L]], FALSE)) return(TAG0)
        walk(args[[1L]])
        return(walk(args[[2L]]))
      }
      if (nm == "for" && length(args) >= 3L) {
        sq <- walk(args[[2L]])
        set_var(as.character(args[[1L]]), sq)
        walk(args[[3L]])
        return(TAG0)
      }
      if (nm == "repeat" && length(args) >= 1L) return(walk(args[[1L]]))
      if (nm == "return") {
        t <- if (length(args)) walk(args[[1L]]) else TAG0
        if (length(S$retstack) > 0L) S$retstack[[length(S$retstack)]] <- .tg_union(S$retstack[[length(S$retstack)]], t)
        return(t)
      }
      if (nm %in% c("$", "@") && length(args) == 2L) return(walk(args[[1L]]))
      if (nm %in% c("library", "require", "requireNamespace", "loadNamespace", "attachNamespace")) {
        a <- if (length(args)) args[[1L]] else NULL
        pk <- if (is.symbol(a)) as.character(a) else if (is.character(a)) a else NA_character_
        if (identical(pk, "gDRplots") && nm %in% c("library", "require", "attachNamespace")) S$attached <- TRUE
        return(TAG0)
      }
      if (nm %in% c("%>%", "%T>%", "%<>%") && length(args) == 2L) {
        rhs <- args[[2L]]
        newc <- if (is.call(rhs)) as.call(c(list(rhs[[1L]]), list(args[[1L]]), as.list(rhs)[-1L])) else as.call(list(rhs, args[[1L]]))
        return(walk(newc))
      }
      if (nm == "do.call" && length(args) >= 1L) {
        what <- args[[1L]]
        if (is.character(what)) return(walk(as.call(c(list(as.name(what[1L])), as.list(args[-1L])))))
        if (is.symbol(what) || is.call(what)) return(walk(as.call(c(list(what), as.list(args[-1L])))))
        return(walk_args(args[-1L])$tags)
      }
      if (nm %in% c("source", "sys.source") && length(args) >= 1L && is.character(args[[1L]])) {
        b <- basename(args[[1L]])
        txt <- S$files[[b]]
        if (!is.null(txt) && !(b %in% S$sourced)) {
          S$sourced <- c(S$sourced, b)
          ex <- tryCatch(parse(text = txt, keep.source = FALSE), error = function(err) NULL)
          if (!is.null(ex)) walk_stmts(as.list(ex))
        }
        return(TAG0)
      }
      if (nm == "eval" && length(args) >= 1L && is.call(args[[1L]]) && identical(args[[1L]][[1L]], as.name("parse"))) {
        pa <- as.list(args[[1L]])
        tx <- pa$text
        if (is.character(tx) && length(tx) == 1L) {
          ex <- tryCatch(parse(text = tx, keep.source = FALSE), error = function(err) NULL)
          if (!is.null(ex)) return(walk_stmts(as.list(ex)))
        }
        return(TAG0)
      }
    }
    if (nm == "dev.off" || nm == "graphics.off") {
      S$open <- NULL
      return(TAG0)
    }
    if ((nm %in% c("render", "knit", "render_site") && (is.na(pkg) || pkg %in% c("rmarkdown", "knitr", "quarto"))) &&
        length(args) >= 1L && is.character(args[[1L]])) {
      b <- basename(args[[1L]])
      txt <- S$files[[b]]
      if (!is.null(txt) && grepl("\\.(Rmd|qmd|rmd)$", b) && !(b %in% S$sourced)) {
        S$sourced <- c(S$sourced, b)
        ex <- tryCatch(parse(text = .pg_rmd_code(txt), keep.source = FALSE), error = function(err) NULL)
        if (!is.null(ex)) {
          old <- S$knit
          S$knit <- TRUE
          walk_stmts(as.list(ex))
          S$knit <- old
        }
      }
      return(TAG0)
    }
    wa <- walk_args(args)
    atags <- wa$tags
    if (nm %in% c("build_report_rmd", "run_report") && (is.na(pkg) || identical(pkg, "gDR")) && is.null(S$defs[[nm]])) {
      S$report_runs[[length(S$report_runs) + 1L]] <- unique(atags$lit)
    }
    if (nm %in% .PG_OPEN_FN) {
      S$open <- unique(c(S$open, atags$lit, "<device>"))
      return(TAG0)
    }
    pc <- plot_call(pkg, nm, atags)
    if (!is.null(pc)) return(pc)
    if (nm %in% .PG_READ_FN) {
      # a path that names the input, or a path that the code does not spell out (computed, from the command line), is the input; a
      # path that names something else is not
      if (length(atags$lit) == 0L || is_input_lit(atags$lit)) return(.tg_union(atags, .tg(inp = TRUE)))
      return(atags)
    }
    if (is.na(pkg) && !is.null(S$defs[[nm]])) return(call_user(nm, atags))
    if (nm %in% .PG_SINK_FN) {
      emit_sink(wa$per, nm %in% .PG_DRAW_FN)
      return(atags)
    }
    if (nm %in% .PG_DROP_LAB_FN) return(.tg(lit = atags$lit, inp = atags$inp))
    atags
  }
  # all function definitions of the code are registered before the walk, so that a call finds a function that is defined later in the code or inside another expression
  register_defs <- function(e) {
    if (is.call(e)) {
      if (length(e) == 3L && is.symbol(e[[1L]]) && as.character(e[[1L]]) %in% c("<-", "<<-", "=") &&
          is.call(e[[3L]]) && identical(e[[3L]][[1L]], as.name("function"))) {
        s <- .pg_lhs_symbol(e[[2L]])
        if (!is.na(s) && is.null(S$defs[[s]])) S$defs[[s]] <- e[[3L]]
      }
      for (k in seq_along(e)) {
        if (is.call(e[[k]])) register_defs(e[[k]])
      }
    }
    invisible()
  }
  parsed <- list()
  for (u in units) {
    if (!isTRUE(u$ok) || is.na(u$code) || !nzchar(u$code)) next
    ex <- tryCatch(parse(text = u$code, keep.source = FALSE), error = function(e) {
      S$notes <- c(S$notes, sprintf("%s: the code does not parse (%s)", u$label, substr(conditionMessage(e), 1L, 80L)))
      NULL
    })
    if (is.null(ex)) next
    parsed[[length(parsed) + 1L]] <- list(exprs = as.list(ex), knit = isTRUE(u$knit), label = u$label)
    for (e in as.list(ex)) register_defs(e)
  }
  prev <- ""
  # the walk is repeated, at most three times, until the numbers of sinks and calls, the names of the variables and the attached state
  # stop changing; the tags of the variables carry over from one pass to the next
  for (pass in 1:3) {
    S$visits <- new.env(parent = emptyenv())
    S$sourced <- character(0)
    S$open <- NULL
    for (p in parsed) {
      S$knit <- p$knit
      S$open <- NULL
      walk_stmts(p$exprs)
    }
    sig <- paste(length(S$sinks), length(S$calls), paste(sort(ls(S$var)), collapse = ","), S$attached)
    if (identical(sig, prev)) break
    prev <- sig
  }
  key <- vapply(S$sinks, function(z) paste(paste(sort(z$labels), collapse = "|"), paste(sort(z$frags), collapse = "|"), sep = "#"), character(1L))
  sinks <- S$sinks[!duplicated(key)]
  list(units_ok = sum(vapply(units, function(u) isTRUE(u$ok) && !is.na(u$code), logical(1L))),
       units_failed = sum(vapply(units, function(u) !isTRUE(u$ok), logical(1L))),
       attached = S$attached, calls = sort(S$calls), calls_foreign = sort(S$foreign), sinks = sinks,
       knit_sink = S$knit_sink, report_runs = unique(S$report_runs), notes = S$notes)
}

#' The analysis of the code that a run executed.
#' @param input_files paths of the staged input files
pg_run_flow <- function(rundir, input_files = character(0), ex = NULL) {
  ex <- if (is.null(ex)) pg_tool_exchanges(rundir) else ex
  units <- pg_r_units(rundir, ex)
  fl <- pg_code_flow(units, input_names = basename(input_files))
  # the summary that the script of the skill prints, in the output of a call that did not type it
  fl$report_printed <- any(vapply(ex, function(x) identical(x$name, "Bash") && !isTRUE(x$is_error) &&
                                    grepl("(^|\n)Run directory : ", x$result) && grepl("gDR analysis report", x$result, fixed = TRUE) &&
                                    !grepl("Run directory : ", x$effective, fixed = TRUE), logical(1L)))
  fl
}

#' pg_run_flow that never stops a grader: an analysis that fails gives no evidence and a note.
pg_run_flow_safe <- function(rundir, input_files = character(0), ex = NULL) {
  tryCatch(pg_run_flow(rundir, input_files, ex), error = function(e) {
    list(units_ok = 0L, units_failed = 0L, attached = FALSE, calls = character(0), calls_foreign = character(0), sinks = list(),
         knit_sink = FALSE, report_runs = list(), report_printed = FALSE, notes = paste("the analysis of the code failed:", substr(conditionMessage(e), 1L, 120L)))
  })
}

# ---------------------------------------------------------------------------------------------------------
# Image files and the sinks that can explain them
# ---------------------------------------------------------------------------------------------------------

# fragments that are too generic to tie an image file to a call (names of folders and of variables)
.PG_GENERIC_STEMS <- c("out", "output", "outputs", "outdir", "out_dir", "outpath", "figures", "figure", "plots", "plot", "figs", "fig",
                       "results", "result", "dir", "tmp", "data", "<device>", "images", "image", "img", "file", "path", "name")

# name fragments of a sink -> list(stems, exts)
.pg_sink_names <- function(frags) {
  stems <- character(0)
  exts <- character(0)
  for (f in frags) {
    f <- tolower(trimws(f))
    # a string with blanks and more than 60 characters is a message, not a file name
    if (!nzchar(f) || identical(f, "<device>") || grepl("\\s", f) && nchar(f) > 60L) next
    if (grepl("^\\.?(png|svg|pdf|jpe?g|tiff?|bmp)$", f)) {
      exts <- c(exts, sub("^\\.", "", f))
      next
    }
    if (grepl("/$", f)) next
    b <- basename(f)
    e <- if (grepl("\\.(png|svg|pdf|jpe?g|tiff?|bmp)$", b)) sub("^.*\\.", "", b) else NA_character_
    if (!is.na(e)) {
      exts <- c(exts, e)
      b <- sub("\\.[A-Za-z]+$", "", b)
    }
    # placeholders of sprintf, glue and paste pieces
    pieces <- unlist(strsplit(b, "\\{[^}]*\\}|%[0-9.]*[sdfi]", perl = TRUE))
    # a stem has at least two letters or digits and is not a generic fragment; shorter ones match almost any file name
    for (p in pieces) {
      pp <- gsub("^[^A-Za-z0-9]+|[^A-Za-z0-9]+$", "", p)
      if (nchar(gsub("[^A-Za-z0-9]", "", pp)) >= 2L && !(pp %in% .PG_GENERIC_STEMS)) stems <- c(stems, pp)
    }
  }
  exts[exts == "jpeg"] <- "jpg"
  exts[exts == "tif"] <- "tiff"
  list(stems = unique(stems), exts = unique(exts))
}

#' Which of the images does a sink explain? Logical vector over `paths`.
.pg_sink_explains <- function(sink, paths) {
  nm <- .pg_sink_names(sink$frags)
  b <- tolower(basename(paths))
  e <- sub("jpeg", "jpg", sub("tif$", "tiff", tolower(tools::file_ext(paths))))
  stem_ok <- if (length(nm$stems) == 0L) rep(TRUE, length(paths)) else
    vapply(unname(b), function(x) any(vapply(nm$stems, function(s) grepl(s, x, fixed = TRUE), logical(1L))), logical(1L))
  ext_ok <- if (length(nm$exts) == 0L) rep(TRUE, length(paths)) else unname(e) %in% nm$exts
  unname(stem_ok & ext_ok)
}

#' Set `explained` and `labels` on every image of the inventory: an image is explained when a sink of the analysed code (a plotting
#' function of gDRplots that was called on data from the input and whose value reached a save or draw call) can have written it, by
#' name (see the header of this file), and when it is not older than the staging of the input of the run (a copy that kept the
#' time of its original is older; `tol` seconds of slack).
#' @param tol seconds of slack for small differences between the file times of the staging and of the run
pg_explain_images <- function(inv, flow, stage_time = NA, tol = 120) {
  for (k in seq_along(inv)) {
    i <- inv[[k]]
    lab <- character(0)
    expl <- FALSE
    for (s in flow$sinks) {
      if (.pg_sink_explains(s, i$path)) {
        expl <- TRUE
        lab <- unique(c(lab, s$labels))
      }
    }
    why <- character(0)
    mt <- file.mtime(i$path)
    if (expl && !is.na(stage_time) && !is.na(mt) && as.numeric(difftime(mt, stage_time, units = "secs")) < -tol) {
      expl <- FALSE
      why <- "the file is older than the staging of the input of this run"
    }
    inv[[k]]$explained <- expl
    inv[[k]]$labels <- if (expl) lab else character(0)
    inv[[k]]$why <- why
  }
  inv
}

#' Time at which the input of a run was staged (the marker file of the staged folder); NA when there is none.
pg_stage_time <- function(rundir) {
  f <- c(file.path(rundir, "data", ".staged"), file.path(rundir, "work", "data", ".staged"))
  f <- f[file.exists(f)]
  if (length(f) == 0L) NA else min(file.mtime(f))
}
