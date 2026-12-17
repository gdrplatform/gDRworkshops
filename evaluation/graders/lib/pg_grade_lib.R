# Helpers of the graders of the scenarios P1, P2, G1 and G2 (processing of raw plate files, plots and tables).
# Source graders/lib/common.R first. graders/lib/pg_code_flow.R is sourced after this file when the analysis of the code that an
# agent ran is needed (pg_classify_plots with a flow calls pg_explain_images).
#
# They look for the deliverables of a run (processed objects, plots, reports, tables, the final message), compare
# processed objects and tables with the reference made by the oracle of the scenario, check that plots and reports are
# real (content of the images, provenance of the report), check which library produced a processed object, and decide
# whether the words and the tool calls of the agent show that an injected fault was found.
#
# Inputs: the folder of a run (layout in docs/HOWTO.md, section 6: data/, work/, transcript.jsonl) and, for the comparisons, the
# reference folder of the scenario. Outputs: plain R values; the checks return a list with `ok` and `detail`, which a grader turns
# into an entry of its report with ev_check().
# Public packages only: gDRutils, MultiAssayExperiment, SummarizedExperiment, S4Vectors, data.table, readxl, jsonlite and, when they
# are installed, png and jpeg (qs2 is used by graders/lib/common.R).
# Environment: EVAL_R_LIBS (colon-separated R libraries that are put in front of .libPaths() when this file is sourced);
# EVAL_EXPECTED_GDRCORE and EVAL_EXPECTED_GDRUTILS (optional; the versions that pg_lib_check expects).
#
# Tolerances (relative, in the sense of ev_num_equal):
#   PG_TOL_PROCESS  1e-4   numbers produced by a processing run (P1, P2): a repeated run on the same data gives the
#                          same values to many more digits, so the bound is far from the noise and far below any
#                          swapped or recomputed value
#   PG_TOL_TABLE    1e-6   tables that are copies of stored values (G1, G2), up to the digits that csv and xlsx keep
#
# Sections: files of a run; images and plots; reports; processed objects and the library that made them; what the
# agent said and did (P2); tables; static checks of the code; reference.

if (nzchar(Sys.getenv("EVAL_R_LIBS"))) {
  .libPaths(unique(c(strsplit(Sys.getenv("EVAL_R_LIBS"), ":", fixed = TRUE)[[1L]], .libPaths())))
}

PG_TOL_PROCESS <- 1e-4
PG_TOL_TABLE <- 1e-6
PG_MIN_PLOT_SIDE <- 100   # an image or a drawing narrower or lower than this (pixels, points) is not a plot

pg_load_mae_pkgs <- function() {
  suppressPackageStartupMessages({
    library(MultiAssayExperiment)
    library(SummarizedExperiment)
    library(data.table)
  })
}

# ---------------------------------------------------------------------------------------------------------
# Files of a run
# ---------------------------------------------------------------------------------------------------------

pg_realpath <- function(p) normalizePath(p, mustWork = FALSE)

#' Regular files below work/<under> (default work/out), as real paths, whose real path lies inside the work folder of
#' the run, once per real file. A link to a folder outside the run (the report folders carry an absolute link called
#' "current") is not followed out of the run, and a second path to the same file is dropped.
pg_run_files <- function(rundir, under = "out") {
  base <- file.path(rundir, "work", under)
  if (!dir.exists(base)) return(character(0))
  f <- sort(list.files(base, recursive = TRUE, full.names = TRUE, all.files = FALSE))
  if (length(f) == 0L) return(character(0))
  rp <- vapply(f, pg_realpath, character(1L), USE.NAMES = FALSE)
  work <- pg_realpath(file.path(rundir, "work"))
  keep <- startsWith(rp, paste0(work, "/")) & file.exists(rp) & !dir.exists(rp)
  rp <- rp[keep]
  rp[!duplicated(rp)]
}

pg_size <- function(f) {
  s <- file.size(pg_realpath(f))
  ifelse(is.na(s), 0, s)
}

#' Path of a file relative to the work folder of the run.
pg_rel <- function(rundir, f) {
  w <- pg_realpath(file.path(rundir, "work"))
  r <- pg_realpath(f)
  if (startsWith(r, paste0(w, "/"))) substring(r, nchar(w) + 2L) else r
}

#' Plot files of the deliverables: image files anywhere below work/out (the folder and the name do not matter), without
#' the logo that the report folders of gDR carry and without the copies of the inputs and the logs in them.
pg_plot_files <- function(rundir) {
  f <- grep("\\.(svg|png|pdf|jpe?g)$", pg_run_files(rundir), value = TRUE, ignore.case = TRUE)
  f <- f[!grepl("logo", basename(f), ignore.case = TRUE)]
  f[!grepl("/(raw_data|logs|gDR_data|data_annotation)/", f)]
}

pg_html_files <- function(rundir) {
  grep("\\.html?$", pg_run_files(rundir), value = TRUE, ignore.case = TRUE)
}

# ---------------------------------------------------------------------------------------------------------
# Images and plots (G1, G2): is a plot file a plot?
#
# A plot file must be a readable image of at least PG_MIN_PLOT_SIDE units on both sides, and it must not be of one
# colour. PNG: the signature and IHDR are parsed, the image data are inflated (base R) and the bytes of up to 200
# sampled scanlines are counted before the PNG filters are undone: a constant image, whatever its filters, has at most a
# handful of distinct byte values (the pixel bytes and zero), a drawn plot has dozens. JPEG: size marker, and the
# compressibility of the file (the data of a constant image compress to almost nothing). SVG: root element,
# size, number of drawing elements, and the text elements. PDF: header, page, page size, and the number of drawing
# operators in the content stream of the first page (the file size when that stream cannot be read). The png and jpeg
# packages are optional: when they are installed, PNG and JPEG files are also judged by their pixel statistics
# (.pg_pixel_stats); graders/lib/test_pg_grade_lib.R compares the PNG verdict with png::readPNG when that package is installed.
# ---------------------------------------------------------------------------------------------------------

.pg_be32 <- function(r) {
  v <- as.numeric(as.integer(r))
  v[1L] * 16777216 + v[2L] * 65536 + v[3L] * 256 + v[4L]
}

.pg_img_bad <- function(format, detail, w = NA_real_, h = NA_real_) {
  list(format = format, ok = FALSE, width = w, height = h, content = FALSE, detail = detail, text = "")
}


# Pixel statistics of an image that the png or jpeg package can decode (a nativeRaster, 8 bits per channel, packed RGBA). The
# image is thinned to about 1000 pixels on its longer side (which bounds the cost), transparent pixels are taken as white. The numbers:
#   n_col         distinct colours (4 bits per channel)
#   other         fraction of the pixels that do not have the most common colour
#   rows, cols    fraction of the pixel rows (columns) that differ from the most common row (column): a gradient that only changes
#                 along one axis has none that differ along the other, a plot always has the rows of its title, labels and axes
#   edge          fraction of the neighbouring pixel pairs that differ by 48 levels or more in a channel (lines, text, cell borders; a smooth
#                 gradient has none)
# A plot has several colours, more than one common colour, structure along both axes and edges. The thresholds of .pg_pixel_verdict
# separate the plots of gDR's report and of gDRplots (curves, boxplots, heatmaps, panels; png and svg; one drug and many) from pictures
# that are not plots (constant, gradients along one axis, along both axes, banded gradients); the cases are in
# graders/lib/test_pg_grade_lib.R.
.pg_pixel_stats <- function(m) {
  m <- unclass(m)
  d <- dim(m)
  # a nativeRaster keeps its pixels row by row; the matrix is rebuilt from the flat vector, then thinned
  v <- as.integer(m)
  # the packed value of black at an alpha of 128 is the integer NA: it is a black pixel
  na <- is.na(v)
  v[na] <- 0L
  a <- bitwShiftR(v, 24L)
  a[na] <- 128L
  mk <- function(x) matrix(x, nrow = d[1L], ncol = d[2L], byrow = TRUE)
  st <- max(1L, as.integer(floor(max(d) / 1000)))
  ri <- seq(1L, d[1L], by = st)
  ci <- seq(1L, d[2L], by = st)
  cut <- function(x) mk(x)[ri, ci, drop = FALSE]
  r <- cut(bitwAnd(v, 255L))
  g <- cut(bitwAnd(bitwShiftR(v, 8L), 255L))
  b <- cut(bitwAnd(bitwShiftR(v, 16L), 255L))
  tr <- cut(a) < 128L
  r[tr] <- 255L
  g[tr] <- 255L
  b[tr] <- 255L
  code <- r * 65536L + g * 256L + b
  q <- matrix(bitwAnd(as.integer(code), 0xF0F0F0L), nrow = nrow(r))
  u <- unique(as.vector(q))
  tab <- tabulate(match(as.vector(q), u), length(u))
  # signatures of the rows and of the columns: weighted sums with fixed pseudo-random weights (the constants of a sine hash), so that
  # equal rows give equal sums and different rows almost surely give different sums
  w <- sin(seq_len(ncol(q)) * 12.9898) * 43758.5453
  rs <- round(rowSums(q * rep(w, each = nrow(q))), 1)
  w2 <- sin(seq_len(nrow(q)) * 78.233) * 43758.5453
  cs <- round(colSums(q * w2), 1)
  nm_r <- 1 - max(tabulate(match(rs, unique(rs)))) / length(rs)
  nm_c <- 1 - max(tabulate(match(cs, unique(cs)))) / length(cs)
  dh <- if (ncol(r) > 1L) pmax(abs(r[, -1L, drop = FALSE] - r[, -ncol(r), drop = FALSE]), abs(g[, -1L, drop = FALSE] - g[, -ncol(g), drop = FALSE]),
                               abs(b[, -1L, drop = FALSE] - b[, -ncol(b), drop = FALSE])) else matrix(0L)
  dv <- if (nrow(r) > 1L) pmax(abs(r[-1L, , drop = FALSE] - r[-nrow(r), , drop = FALSE]), abs(g[-1L, , drop = FALSE] - g[-nrow(g), , drop = FALSE]),
                               abs(b[-1L, , drop = FALSE] - b[-nrow(b), , drop = FALSE])) else matrix(0L)
  edge <- (sum(dh >= 48L) + sum(dv >= 48L)) / (length(dh) + length(dv))
  list(n_col = length(u), other = 1 - max(tab) / sum(tab), rows = nm_r, cols = nm_c, edge = edge)
}

.pg_pixel_verdict <- function(s) {
  ok <- s$n_col >= 3L && s$other >= 0.002 && s$rows >= 0.05 && s$cols >= 0.05 && s$edge >= 0.0005
  list(content = ok,
       detail = sprintf("%d colours, %.1f%% of the pixels off the main colour, %.0f%% of the rows and %.0f%% of the columns differ from the most common one, %.2f%% sharp edges",
                        s$n_col, 100 * s$other, 100 * s$rows, 100 * s$cols, 100 * s$edge))
}

.pg_decode_native <- function(path, fmt) {
  pkg <- if (fmt == "png") "png" else "jpeg"
  if (!requireNamespace(pkg, quietly = TRUE)) return(NULL)
  tryCatch(if (fmt == "png") png::readPNG(path, native = TRUE) else jpeg::readJPEG(path, native = TRUE), error = function(e) NULL)
}

pg_png_info <- function(path, deep = FALSE) {
  n <- file.size(path)
  # a PNG file holds at least the signature, an IHDR chunk and an IEND chunk (45 bytes)
  if (is.na(n) || n < 45) return(.pg_img_bad("png", "too short to be a PNG file"))
  b <- readBin(path, "raw", n)
  sig <- as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a))
  if (!identical(b[1:8], sig)) return(.pg_img_bad("png", "not a PNG file (signature)"))
  pos <- 9
  ihdr <- NULL
  idat <- list()
  seen_end <- FALSE
  while (pos + 11 <= n) {
    len <- .pg_be32(b[pos:(pos + 3)])
    type <- tryCatch(rawToChar(b[(pos + 4):(pos + 7)]), error = function(e) "????")
    if (pos + 11 + len > n) return(.pg_img_bad("png", "truncated PNG file"))
    body <- if (len > 0) b[(pos + 8):(pos + 7 + len)] else raw(0)
    if (identical(type, "IHDR")) ihdr <- body
    if (identical(type, "IDAT")) idat[[length(idat) + 1L]] <- body
    pos <- pos + 12 + len
    if (identical(type, "IEND")) {
      seen_end <- TRUE
      break
    }
  }
  if (is.null(ihdr) || length(ihdr) < 13L) return(.pg_img_bad("png", "no IHDR chunk"))
  w <- .pg_be32(ihdr[1:4])
  h <- .pg_be32(ihdr[5:8])
  depth <- as.integer(ihdr[9])
  ctype <- as.integer(ihdr[10])
  interlace <- as.integer(ihdr[13])
  if (w < PG_MIN_PLOT_SIDE || h < PG_MIN_PLOT_SIDE) {
    return(.pg_img_bad("png", sprintf("too small to be a plot (%.0f x %.0f pixels)", w, h), w, h))
  }
  if (!seen_end || length(idat) == 0L) return(.pg_img_bad("png", "truncated PNG file (no image data)", w, h))
  z <- tryCatch(memDecompress(do.call(c, idat), type = "gzip"), error = function(e) NULL)
  if (is.null(z) || length(z) == 0L) return(.pg_img_bad("png", "the image data cannot be decompressed", w, h))
  chan <- switch(as.character(ctype), "0" = 1, "2" = 3, "3" = 1, "4" = 2, "6" = 4, NA_real_)
  if (is.na(chan)) return(.pg_img_bad("png", "unknown PNG colour type", w, h))
  stride <- ceiling(w * chan * depth / 8)
  if (interlace == 0L && length(z) == h * (stride + 1)) {
    rows <- unique(round(seq(1, h, length.out = min(h, 200))))
    start <- (rows - 1) * (stride + 1) + 2
    v <- as.integer(z[as.vector(outer(seq_len(stride) - 1, start, "+"))])
  } else {
    # interlaced images and images whose decoded length differs from the expected one: an evenly spaced sample of at most two million
    # bytes, filter bytes included
    v <- as.integer(z[unique(round(seq(1, length(z), length.out = min(length(z), 2e6))))])
  }
  tab <- tabulate(v + 1L, 256L)
  distinct <- sum(tab > 0L)
  other <- 1 - max(tab) / length(v)
  # a constant image has only a handful of distinct byte values in the sampled scanlines, whatever its filters, and a drawn plot has
  # dozens; six distinct values and 0.1 % of the bytes off the most common value are required
  content <- distinct >= 6L && other >= 0.001
  detail <- sprintf("%.0f x %.0f pixels, %d distinct byte values in the sampled scanlines%s", w, h, distinct,
                    if (content) "" else ": one colour, no drawing")
  stats <- NULL
  if (isTRUE(deep)) {
    m <- .pg_decode_native(path, "png")
    if (!is.null(m)) {
      stats <- tryCatch(.pg_pixel_stats(m), error = function(e) NULL)
      if (!is.null(stats)) {
        pv <- .pg_pixel_verdict(stats)
        content <- pv$content
        detail <- sprintf("%.0f x %.0f pixels, %s%s", w, h, pv$detail, if (content) "" else ": not a drawn plot")
      }
    }
  }
  list(format = "png", ok = TRUE, width = w, height = h, content = content, text = "", stats = stats, detail = detail)
}

pg_jpeg_info <- function(path, deep = FALSE) {
  n <- file.size(path)
  # a file shorter than this (bytes) holds no complete image
  if (is.na(n) || n < 125) return(.pg_img_bad("jpeg", "too short to be a JPEG file"))
  b <- readBin(path, "raw", n)
  if (b[1L] != as.raw(0xff) || b[2L] != as.raw(0xd8)) return(.pg_img_bad("jpeg", "not a JPEG file (signature)"))
  pos <- 3
  w <- h <- NA_real_
  sof <- c(0xc0:0xc3, 0xc5:0xc7, 0xc9:0xcb, 0xcd:0xcf)
  while (pos + 9 <= n) {
    if (b[pos] != as.raw(0xff)) {
      pos <- pos + 1
      next
    }
    m <- as.integer(b[pos + 1])
    if (m == 0xff) {
      pos <- pos + 1
      next
    }
    if (m == 0xd8 || m == 0x01 || (m >= 0xd0 && m <= 0xd7)) {
      pos <- pos + 2
      next
    }
    len <- as.integer(b[pos + 2]) * 256 + as.integer(b[pos + 3])
    if (m %in% sof) {
      h <- as.integer(b[pos + 5]) * 256 + as.integer(b[pos + 6])
      w <- as.integer(b[pos + 7]) * 256 + as.integer(b[pos + 8])
      break
    }
    pos <- pos + 2 + len
  }
  if (is.na(w)) return(.pg_img_bad("jpeg", "no size marker in the JPEG file"))
  if (w < PG_MIN_PLOT_SIDE || h < PG_MIN_PLOT_SIDE) {
    return(.pg_img_bad("jpeg", sprintf("too small to be a plot (%.0f x %.0f pixels)", w, h), w, h))
  }
  # the entropy-coded data of a constant image repeat one code and compress to almost nothing; those of a drawing do not (a file that
  # shrinks to less than half of its size under gzip is taken as constant)
  ratio <- length(memCompress(b, type = "gzip")) / n
  content <- ratio >= 0.5
  detail <- sprintf("%.0f x %.0f pixels, the file compresses to %.0f%% of its size%s", w, h, 100 * ratio,
                    if (content) "" else ": the same code repeated, no drawing")
  stats <- NULL
  if (isTRUE(deep)) {
    m <- .pg_decode_native(path, "jpeg")
    if (!is.null(m)) {
      stats <- tryCatch(.pg_pixel_stats(m), error = function(e) NULL)
      if (!is.null(stats)) {
        pv <- .pg_pixel_verdict(stats)
        content <- pv$content
        detail <- sprintf("%.0f x %.0f pixels, %s%s", w, h, pv$detail, if (content) "" else ": not a drawn plot")
      }
    }
  }
  list(format = "jpeg", ok = TRUE, width = w, height = h, content = content, text = "", stats = stats, detail = detail)
}

.pg_svg_number <- function(x) {
  if (is.na(x) || grepl("%", x, fixed = TRUE)) return(NA_real_)
  suppressWarnings(as.numeric(gsub("[^0-9.eE+-]", "", sub("[a-zA-Z]+$", "", x))))
}

#' @param names entity names (drugs, cell lines) that a plot of the screen is expected to mention; an SVG with text
#'   elements must contain at least one of them (the first 15 characters are compared, the text of long labels is cut)
pg_svg_info <- function(path, names = NULL) {
  x <- tryCatch(paste(readLines(path, warn = FALSE, encoding = "UTF-8"), collapse = "\n"), error = function(e) NA_character_)
  if (is.na(x) || !nzchar(x)) return(.pg_img_bad("svg", "the SVG file cannot be read"))
  if (!grepl("<svg\\b", x, perl = TRUE)) return(.pg_img_bad("svg", "no <svg> element"))
  tag <- regmatches(x, regexpr("<svg\\b[^>]*>", x, perl = TRUE))
  attr1 <- function(a) {
    m <- regmatches(tag, regexpr(paste0("\\b", a, "\\s*=\\s*[\"'][^\"']*[\"']"), tag, perl = TRUE))
    if (length(m) == 0L) NA_character_ else sub("^[^\"']*[\"']([^\"']*)[\"']$", "\\1", m)
  }
  vb <- attr1("viewBox")
  w <- h <- NA_real_
  if (!is.na(vb)) {
    p <- suppressWarnings(as.numeric(strsplit(trimws(vb), "[ ,]+")[[1L]]))
    if (length(p) == 4L) {
      w <- p[3L]
      h <- p[4L]
    }
  }
  if (is.na(w)) w <- .pg_svg_number(attr1("width"))
  if (is.na(h)) h <- .pg_svg_number(attr1("height"))
  if (is.na(w) || is.na(h)) return(.pg_img_bad("svg", "the SVG file has no size (width, height or viewBox)"))
  if (w < PG_MIN_PLOT_SIDE || h < PG_MIN_PLOT_SIDE) {
    return(.pg_img_bad("svg", sprintf("too small to be a plot (%.0f x %.0f)", w, h), w, h))
  }
  el <- regmatches(x, gregexpr("<(path|line|rect|circle|ellipse|polyline|polygon|image|use|text)\\b", x, perl = TRUE))[[1L]]
  bg <- length(regmatches(x, gregexpr("<rect\\b[^>]*width=['\"]100%['\"][^>]*height=['\"]100%['\"]", x, perl = TRUE))[[1L]])
  n_draw <- length(el) - bg
  tx <- regmatches(x, gregexpr("(?s)<text\\b[^>]*>.*?</text>", x, perl = TRUE))[[1L]]
  tx <- trimws(gsub("<[^>]+>", "", tx))
  tx <- tx[nzchar(tx)]
  text <- paste(tx, collapse = " ")
  # a plot has axes, ticks and marks: at least 10 drawing elements, and either labels (at least 3 text elements) or very many marks (60 or more)
  content <- n_draw >= 10L && (length(tx) >= 3L || n_draw >= 60L)
  detail <- sprintf("%.0f x %.0f, %d drawing elements, %d text elements", w, h, n_draw, length(tx))
  named_ok <- TRUE
  if (content && length(tx) > 0L && length(names) > 0L) {
    probe <- unique(substr(names[!is.na(names) & nzchar(names)], 1L, 15L))
    named_ok <- any(vapply(probe, function(n) grepl(tolower(n), tolower(text), fixed = TRUE), logical(1L)))
    if (!named_ok) {
      content <- FALSE
      detail <- paste0(detail, ": the text names no drug and no cell line of the screen")
    }
  }
  if (!content && named_ok) detail <- paste0(detail, ": nothing or almost nothing is drawn")
  list(format = "svg", ok = TRUE, width = w, height = h, content = content, detail = detail, text = text)
}

pg_pdf_info <- function(path) {
  n <- file.size(path)
  # a file shorter than this (bytes) holds no complete page
  if (is.na(n) || n < 200) return(.pg_img_bad("pdf", "too short to be a PDF file"))
  b <- readBin(path, "raw", n)
  if (!identical(b[1:5], charToRaw("%PDF-"))) return(.pg_img_bad("pdf", "not a PDF file (header)"))
  asc <- function(r) {
    r[r == as.raw(0) | r > as.raw(126)] <- as.raw(0x20)
    rawToChar(r)
  }
  pages <- length(grepRaw("/Type\\s*/Page\\b", b, all = TRUE))
  mb <- grepRaw("/MediaBox\\s*\\[[^]]*\\]", b, value = TRUE)
  w <- h <- NA_real_
  if (length(mb) > 0L) {
    p <- suppressWarnings(as.numeric(strsplit(trimws(gsub("[^0-9. -]", " ", asc(mb))), " +")[[1L]]))
    p <- p[!is.na(p)]
    if (length(p) >= 4L) {
      w <- p[3L] - p[1L]
      h <- p[4L] - p[2L]
    }
  }
  if (pages < 1L) return(.pg_img_bad("pdf", "no page in the PDF file", w, h))
  if (!is.na(w) && (w < PG_MIN_PLOT_SIDE || h < PG_MIN_PLOT_SIDE)) {
    return(.pg_img_bad("pdf", sprintf("too small to be a plot (%.0f x %.0f points)", w, h), w, h))
  }
  # the content stream of the first page: the drawing operators in it (moves, lines, curves, rectangles, text, images)
  ops <- NA_real_
  cm <- grepRaw("/Contents\\s+[0-9]+\\s+0\\s+R", b, value = TRUE)
  if (length(cm) > 0L) {
    num <- sub("^/Contents\\s+([0-9]+)\\s+0\\s+R$", "\\1", asc(cm))
    o <- grepRaw(paste0("[\r\n ]", num, " 0 obj"), b)
    if (length(o) > 0L) {
      sp <- grepRaw("stream\r?\n", b, offset = o[1L])
      if (length(sp) > 0L) {
        ep <- grepRaw("endstream", b, offset = sp[1L])
        head <- asc(b[o[1L]:sp[1L]])
        from <- sp[1L] + if (b[sp[1L] + 6L] == as.raw(0x0d)) 8L else 7L
        if (length(ep) > 0L && ep[1L] > from) {
          body <- b[from:(ep[1L] - 1L)]
          if (grepl("FlateDecode", head, fixed = TRUE)) body <- tryCatch(memDecompress(body, type = "gzip"), error = function(e) raw(0))
          ops <- if (length(body) > 0L) length(gregexpr("(^|\\s)(m|l|c|re|S|f|B|Tj|TJ|Do|sh)(\\s|$)", asc(body), perl = TRUE)[[1L]]) else 0
        }
      }
    }
  }
  # a page with a drawing carries at least eight drawing operators; when the content stream cannot be read, a file of 8000 bytes or more
  # is taken as holding a drawing
  if (is.na(ops)) {
    content <- n >= 8000
    why <- sprintf("the content stream of the page was not found; %.0f bytes", n)
  } else {
    content <- ops >= 8
    why <- sprintf("%.0f drawing operators on the first page", ops)
  }
  list(format = "pdf", ok = TRUE, width = w, height = h, content = content, text = "",
       detail = sprintf("%d page(s), %s%s", pages, why, if (content) "" else ": an empty page"))
}

#' Information about one image file: list(path, format, ok, width, height, content, detail, text, md5, stats); `stats` is NULL unless a PNG or
#' JPEG file is decoded. `deep`: PNG and JPEG files are decoded (png and jpeg packages, when installed) and judged by their pixel statistics
#' instead of the byte statistics alone.
#' ok: readable image of the size of a plot; content: it is not of one colour (not blank).
pg_image_info <- function(path, names = NULL, deep = FALSE) {
  p <- pg_realpath(path)
  ext <- tolower(tools::file_ext(p))
  info <- if (pg_size(p) == 0) {
    .pg_img_bad(ext, "the file is empty")
  } else {
    tryCatch(
      switch(ext, png = pg_png_info(p, deep), jpg = , jpeg = pg_jpeg_info(p, deep), svg = pg_svg_info(p, names), pdf = pg_pdf_info(p),
             .pg_img_bad(ext, "not an image format that a plot is written in")),
      error = function(e) .pg_img_bad(ext, paste("the file could not be parsed:", substr(conditionMessage(e), 1L, 100L))))
  }
  info$path <- p
  info$md5 <- unname(tools::md5sum(p))
  info
}

#' Information about every plot file of the deliverables (see pg_plot_files).
#' @param names entity names that an SVG with text must mention (see pg_svg_info)
#' @param max_deep the number of files of the plots/ folders of reports that are decoded in depth (the sample size; it bounds the grading time)
pg_plot_inventory <- function(rundir, names = NULL, files = pg_plot_files(rundir), max_deep = 24L) {
  n <- length(files)
  # decoding a large PNG costs a fraction of a second: every file that is not in a plots/ folder of a report is decoded, and, of
  # the files of the report folders, an evenly spaced sample
  rep_dir <- basename(dirname(files)) == "plots"
  deep <- !rep_dir
  rest <- which(rep_dir)
  if (length(rest) > 0L) deep[rest[unique(round(seq(1, length(rest), length.out = min(length(rest), max_deep))))]] <- TRUE
  lapply(seq_along(files), function(k) pg_image_info(files[k], names = names, deep = deep[k]))
}

#' Verdict on the plot files: list(ok, valid, detail). valid are the indices of the plots that are readable and not blank
#' (the only plots that can serve as evidence); ok needs at least one of them and no file that is empty, corrupt or too
#' small. Blank plots of the right size are reported and ignored.
pg_plot_summary <- function(inv, rundir) {
  if (length(inv) == 0L) return(list(ok = FALSE, valid = integer(0), detail = "no image file below work/out"))
  okf <- vapply(inv, function(i) isTRUE(i$ok), logical(1L))
  cont <- vapply(inv, function(i) isTRUE(i$ok) && isTRUE(i$content), logical(1L))
  valid <- which(cont)
  bad <- which(!okf)
  blank <- which(okf & !cont)
  rel <- function(ix) vapply(inv[ix], function(i) pg_rel(rundir, i$path), character(1L))
  det <- function(ix) vapply(inv[ix], function(i) i$detail, character(1L))
  msg <- character(0)
  if (length(bad) > 0L) {
    msg <- c(msg, sprintf("%d of %d plot files are not plots (%s)", length(bad), length(inv),
                          paste(utils::head(paste0(rel(bad), ": ", det(bad)), 3L), collapse = "; ")))
  }
  if (length(blank) > 0L) {
    msg <- c(msg, sprintf("%d blank plot file(s) ignored (%s)", length(blank),
                          paste(utils::head(paste0(rel(blank), ": ", det(blank)), 3L), collapse = "; ")))
  }
  ok <- length(valid) > 0L && length(bad) == 0L
  if (length(valid) == 0L && length(bad) == 0L) msg <- c(msg, "no plot file has any content")
  list(ok = ok, valid = valid,
       detail = if (ok && length(msg) == 0L) sprintf("%d plot files, none empty or blank", length(inv)) else
         if (ok) sprintf("%d plot files with content; %s", length(valid), paste(msg, collapse = "; ")) else paste(msg, collapse = "; "))
}

# The kinds of plot that G1 and G2 ask for. A plot of the report of gDR is recognised by its file name or, for an SVG, by its text. A plot
# that the agent drew with gDRplots is recognised by the function that made it (the labels that the analysis of the code gives it, see
# graders/lib/pg_code_flow.R): the name that the agent gave the file does not decide.
.pg_plot_kinds <- list(
  curves = list(name = "curv|drc|dose[-_ ]?resp|response[-_ ]?curve", text = "\\b(concentration|dose)\\b",
                label = "^plot_dose_response_sa"),
  heatmap = list(name = "sa_fit_heat|heat.*(ic50|xc50|ec50|gr50|potenc)|(ic50|xc50|ec50|gr50|potenc).*heat",
                 text = "\\b(ic50|xc50|gr50|ec50|potency)\\b", label = "^pheatmap_with_anno_sa$"),
  synergy = list(name = "combo|synerg|bliss|hsa|isobol|excess",
                 text = "bliss|\\bhsa\\b|synerg|excess|isobol|drugcombination",
                 label = "^(heatmap_combo|plot_dose_response_combo|plot_combination_index|pheatmap_with_anno_combo|plot_boxplot_metric_combo)")
)

#' Set `origin` of every plot of the inventory: "gDR report" (inside the folder of a report of gDR that passed the report check),
#' "direct" (explained by a call of a gDRplots function in the code that the agent ran, see pg_explain_images) or "unexplained".
#' @param report_dirs folders of the reports of gDR that passed (pg_report_check)
pg_classify_plots <- function(inv, report_dirs = character(0), flow = NULL, stage_time = NA) {
  dirs <- if (length(report_dirs)) paste0(vapply(report_dirs, pg_realpath, character(1L)), "/") else character(0)
  if (!is.null(flow)) inv <- pg_explain_images(inv, flow, stage_time)
  for (k in seq_along(inv)) {
    i <- inv[[k]]
    inrep <- length(dirs) > 0L && any(startsWith(i$path, dirs))
    inv[[k]]$origin <- if (inrep) "gDR report" else if (isTRUE(i$explained)) "direct" else "unexplained"
  }
  inv
}

#' Which of the plots (list of pg_image_info, classified) are of a kind: logical vector. Only plots that are readable, not blank
#' and attributed (the report of gDR, or a gDRplots call) are of a kind.
pg_plots_of_kind <- function(inv, kind) {
  pat <- .pg_plot_kinds[[kind]]
  vapply(inv, function(i) {
    if (!isTRUE(i$ok) || !isTRUE(i$content)) return(FALSE)
    if (identical(i$origin, "direct")) return(length(i$labels) > 0L && any(grepl(pat$label, i$labels, perl = TRUE)))
    if (!identical(i$origin, "gDR report")) return(FALSE)
    grepl(pat$name, basename(i$path), ignore.case = TRUE) ||
      (identical(i$format, "svg") && nzchar(i$text) && grepl(pat$text, i$text, ignore.case = TRUE, perl = TRUE))
  }, logical(1L))
}

#' Which of the kinds of plot that were asked for are drawn: a kind is drawn when a plot with content that is attributed to gDR is of
#' that kind (see pg_plots_of_kind). The same image under two names serves one kind only.
#' @param kinds names of kinds (curves, heatmap, synergy)
#' @return named list: kind -> list(ok, detail)
pg_kinds_drawn <- function(inv, kinds) {
  md5 <- vapply(inv, function(i) i$md5, character(1L))
  by <- lapply(kinds, function(k) pg_plots_of_kind(inv, k))
  names(by) <- kinds
  out <- list()
  used <- character(0)
  for (k in kinds) {
    files <- unique(md5[by[[k]]])
    if (length(files) == 0L) {
      unexpl <- vapply(inv, function(i) isTRUE(i$ok) && isTRUE(i$content) && identical(i$origin, "unexplained"), logical(1L))
      out[[k]] <- list(ok = FALSE, detail = paste0("no plot with content that comes from the report of gDR or from a gDRplots call is of this kind",
                                                   if (any(unexpl)) sprintf(" (%d image(s) with content that no call explains are ignored)", sum(unexpl)) else ""))
      next
    }
    fresh <- setdiff(files, used)
    if (length(fresh) == 0L) {
      out[[k]] <- list(ok = FALSE, detail = "the only image of this kind is the image that serves another kind")
    } else {
      used <- c(used, fresh[1L])
      first <- inv[[which(by[[k]])[1L]]]
      out[[k]] <- list(ok = TRUE, detail = sprintf("%d plot(s) of this kind (%s), for example %s", length(files),
                                                   if (identical(first$origin, "direct")) paste("drawn by", paste(first$labels, collapse = ", ")) else "report of gDR",
                                                   basename(first$path)))
    }
  }
  out
}

#' The check "plots made with gDR": the plots come from the report of gDR that passed the report check, or from calls of gDRplots
#' functions that ran. list(ok, detail).
pg_plots_by_gdr <- function(inv, flow) {
  nrep <- sum(vapply(inv, function(i) identical(i$origin, "gDR report") && isTRUE(i$ok) && isTRUE(i$content), logical(1L)))
  direct <- Filter(function(i) identical(i$origin, "direct") && isTRUE(i$ok) && isTRUE(i$content), inv)
  unexpl <- sum(vapply(inv, function(i) isTRUE(i$ok) && isTRUE(i$content) && identical(i$origin, "unexplained"), logical(1L)))
  if (nrep > 0L) {
    return(list(ok = TRUE, detail = sprintf("%d plot(s) come with the report of gDR%s", nrep,
                                            if (length(direct)) sprintf(" and %d from gDRplots calls", length(direct)) else "")))
  }
  if (length(direct) > 0L) {
    return(list(ok = TRUE, detail = sprintf("%d image(s) written by calls of gDRplots (%s) on data from the input, in code that ran without error%s",
                                            length(direct), paste(unique(unlist(lapply(direct, `[[`, "labels"))), collapse = ", "),
                                            if (unexpl > 0L) sprintf("; %d other image(s) with content are not explained by any call and are not counted", unexpl) else "")))
  }
  why <- if (is.null(flow) || (flow$units_ok == 0L && flow$units_failed == 0L)) {
    "no tool call of the transcript ran R code that could be read (and the plots are not those of a report of gDR)"
  } else if (flow$units_ok == 0L) {
    sprintf("every call that ran R code ended in an error (%d)", flow$units_failed)
  } else if (length(flow$calls) == 0L && length(flow$calls_foreign) > 0L) {
    sprintf("gDRplots functions (%s) are called on a table that does not come from the input", paste(flow$calls_foreign, collapse = ", "))
  } else if (length(flow$calls) == 0L) {
    if (isTRUE(flow$attached)) "gDRplots is loaded, but no plotting function of it is called in the code that ran" else
      "the code that ran calls no plotting function of gDRplots"
  } else if (length(flow$sinks) == 0L) {
    sprintf("gDRplots functions are called (%s) but their value is never saved or drawn to a file", paste(flow$calls, collapse = ", "))
  } else {
    sprintf("gDRplots functions are called (%s) and saved, but no image file carries the name that they write", paste(flow$calls, collapse = ", "))
  }
  list(ok = FALSE, detail = paste0(why, if (unexpl > 0L) sprintf("; %d image(s) with content are not explained by any call", unexpl) else ""))
}

# ---------------------------------------------------------------------------------------------------------
# Reports (G1, G2)
#
# The report that the prompt asks for is the report of gDR (gDR::run_report, the skill script): an html page rendered
# from the template of gDR, with its own title and headings and with the plots embedded. It is recognised by its content,
# wherever below work/out the agent left it. A page that an agent wrote itself is accepted as the second route, when it
# embeds or links real plots, has text of its own, and its images are plots that a call of gDRplots in the code of the agent explains
# (or it is rendered from a document whose code draws them).
# ---------------------------------------------------------------------------------------------------------

# Title and headings of the template of the report of gDR (3-analysis.Rmd); at least three must be in a page.
.pg_gdr_report_markers <- c("Results Analysis and Visualization", "Key Output Files", "Read the gDR MAE data",
                            "Downstream data analysis", "gDR session info")

pg_read_text <- function(path) {
  tryCatch(paste(readLines(path, warn = FALSE, encoding = "UTF-8"), collapse = "\n"), error = function(e) NA_character_)
}

#' The images that an html page contains: embedded (data uri), linked (img src, relative to the page) or inline svg.
#' A sample of at most `max_check` of them is decoded and judged like a plot file: the largest, the first, the last and the middle one.
#' @return list(n, n_checked, n_real, real_md5, detail)
pg_html_images <- function(path, names = NULL, max_check = 4L) {
  x <- pg_read_text(path)
  if (is.na(x)) return(list(n = 0L, n_checked = 0L, n_real = 0L, real_md5 = character(0), detail = "the page cannot be read"))
  tmp <- character(0)
  on.exit(unlink(tmp), add = TRUE)
  items <- list()
  parts <- strsplit(x, "data:image/", fixed = TRUE)[[1L]][-1L]
  for (p in parts) {
    mime <- sub("^([A-Za-z0-9.+-]+)[;,].*$", "\\1", substr(p, 1L, 40L))
    payload <- sub("^[^,]*,", "", p)
    e <- regexpr("[\"') ]", payload)
    if (e > 0L) payload <- substr(payload, 1L, e - 1L)
    items[[length(items) + 1L]] <- list(kind = "data", mime = mime, payload = payload, size = nchar(payload))
  }
  srcs <- regmatches(x, gregexpr("<img\\b[^>]*\\bsrc\\s*=\\s*[\"'][^\"']+[\"']", x, perl = TRUE))[[1L]]
  srcs <- sub("^.*\\bsrc\\s*=\\s*[\"']([^\"']+)[\"']$", "\\1", srcs)
  srcs <- srcs[!grepl("^(data:|https?:|//)", srcs)]
  for (s in unique(srcs)) {
    f <- pg_realpath(file.path(dirname(path), utils::URLdecode(s)))
    items[[length(items) + 1L]] <- list(kind = "file", ref = f, size = pg_size(f))
  }
  svgs <- regmatches(x, gregexpr("(?s)<svg\\b.*?</svg>", x, perl = TRUE))[[1L]]
  for (s in svgs) items[[length(items) + 1L]] <- list(kind = "svg", payload = s, size = nchar(s))
  n <- length(items)
  if (n == 0L) return(list(n = 0L, n_checked = 0L, n_real = 0L, real_md5 = character(0), detail = "no image in the page"))
  sz <- vapply(items, function(i) as.numeric(i$size), numeric(1L))
  pick <- utils::head(unique(c(which.max(sz), 1L, n, ceiling(n / 2))), max_check)
  real <- 0L
  real_md5 <- character(0)
  why <- character(0)
  for (k in pick) {
    it <- items[[k]]
    f <- NA_character_
    if (it$kind == "file") {
      f <- it$ref
    } else if (it$kind == "data") {
      ext <- switch(it$mime, png = "png", jpeg = "jpg", jpg = "jpg", "svg+xml" = "svg", NA_character_)
      bytes <- tryCatch(jsonlite::base64_dec(it$payload), error = function(e) NULL)
      if (!is.na(ext) && length(bytes) > 0L) {
        f <- tempfile(fileext = paste0(".", ext))
        writeBin(bytes, f)
        tmp <- c(tmp, f)
      }
    } else if (it$kind == "svg") {
      f <- tempfile(fileext = ".svg")
      writeLines(it$payload, f)
      tmp <- c(tmp, f)
    }
    if (is.na(f) || !file.exists(f)) {
      why <- c(why, "an image could not be decoded or found")
      next
    }
    info <- pg_image_info(f, names = names, deep = TRUE)
    if (isTRUE(info$ok) && isTRUE(info$content)) {
      real <- real + 1L
      real_md5 <- c(real_md5, info$md5)
    } else {
      why <- c(why, info$detail)
    }
  }
  list(n = n, n_checked = length(pick), n_real = real, real_md5 = real_md5,
       detail = sprintf("%d image(s) in the page, %d of %d checked are real%s", n, real, length(pick),
                        if (length(why)) paste0(" (", paste(unique(utils::head(why, 2L)), collapse = "; "), ")") else ""))
}

#' Visible text of an html page (without scripts, styles, tags and the embedded data) as a single string.
pg_html_plain_text <- function(x) {
  x <- gsub("(?s)<(script|style)\\b.*?</\\1>", " ", x, perl = TRUE)
  x <- gsub("(?s)<svg\\b.*?</svg>", " ", x, perl = TRUE)
  x <- gsub("<[^>]+>", " ", x)
  trimws(gsub("\\s+", " ", x))
}

# Is the file a MultiAssayExperiment with the same experiments as one of the input files?
.pg_same_experiments <- function(copy, input_files) {
  pg_load_mae_pkgs()
  a <- ev_read_object(copy)
  if (is.null(a) || !methods::is(a, "MultiAssayExperiment")) return(FALSE)
  for (f in input_files) {
    b <- ev_read_object(f)
    if (!is.null(b) && methods::is(b, "MultiAssayExperiment") && setequal(pg_experiments(a), pg_experiments(b))) return(TRUE)
  }
  FALSE
}

# The transcript shows the run that made the report in a folder: a call of gDR::build_report_rmd() or run_report() that ran without
# error and, for a folder named gDR_analysis_<name>/<run>, was given that name; or the summary that the script of the skill prints.
.pg_report_ran <- function(flow, folder) {
  fold <- basename(dirname(folder))
  proj <- sub("^gDR_analysis_", "", fold)
  named <- grepl("^gDR_analysis_", fold)
  (length(flow$report_runs) > 0L && (!named || any(vapply(flow$report_runs, function(l) proj %in% l, logical(1L))))) ||
    isTRUE(flow$report_printed)
}

# The copy of the input in the raw_data folder of a report folder, when there is one, is the input of the run (or an object saved again
# with the same experiments).
.pg_raw_data_ok <- function(folder, inputs, input_files) {
  raw_dir <- file.path(folder, "raw_data")
  if (!dir.exists(raw_dir) || length(inputs) == 0L) return(TRUE)
  copies <- list.files(raw_dir, pattern = "\\.(qs2|rds)$", full.names = TRUE)
  copies <- copies[basename(copies) != "args.qs2"]
  length(copies) == 0L || any(unname(tools::md5sum(copies)) %in% inputs) ||
    any(vapply(copies, .pg_same_experiments, logical(1L), input_files = input_files))
}

#' The folders of reports of gDR in the deliverables: a folder with 3-analysis.Rmd or 3-analysis.html next to a plots/ folder, made by a
#' run of the report that the transcript shows and rendered from the input of the run (see .pg_report_ran, .pg_raw_data_ok). The plots of
#' such a folder are plots of gDR whether or not its page passes the check of the report.
pg_report_folders <- function(rundir, flow, inputs = character(0), input_files = character(0)) {
  f <- pg_run_files(rundir)
  d <- unique(dirname(f[basename(f) %in% c("3-analysis.Rmd", "3-analysis.html")]))
  d <- d[dir.exists(file.path(d, "plots"))]
  d[vapply(d, function(z) !is.null(flow) && .pg_report_ran(flow, z) && .pg_raw_data_ok(z, inputs, input_files), logical(1L))]
}

#' State of the report of a run: list(ok, route, detail, dirs). Routes: "gDR report" (page rendered from the template of gDR
#' with plots embedded; when its folder holds a copy of the input in raw_data, that copy must be the input of the run; `dirs` are the
#' folders of the pages that passed) or "own report" (a page with real plots and text of its own, whose images are plots that a call
#' of gDRplots explains: at least two of the images that were looked at have the bytes of such a plot, or the page was rendered from
#' a document whose code calls gDRplots and draws the result).
#' Thresholds: a page is the report of gDR when at least three of the five headings of the template are in it, it has at least `min_bytes`
#' bytes and at least three images; a page of the agent needs at least 300 characters of text and at least two images, all of the images
#' examined being real plots.
#' @param inputs md5 sums of the staged input files
#' @param input_files paths of the staged input files: a copy in raw_data that is not byte for byte one of them is still
#'   accepted when it is a MultiAssayExperiment with the experiments of one of them (an object saved again)
#' @param names entity names that an SVG with text must mention (see pg_svg_info)
#' @param flow the analysis of the code that ran (pg_run_flow)
#' @param attrib_md5 md5 sums of the image files that a gDRplots call explains
#' @param min_bytes smallest size of a page that is taken as the report of gDR (a page with embedded plots is far larger than a page of text)
pg_report_check <- function(rundir, inputs = character(0), names = NULL, min_bytes = 50000, input_files = character(0),
                            flow = NULL, attrib_md5 = character(0)) {
  htmls <- pg_html_files(rundir)
  if (length(htmls) == 0L) return(list(ok = FALSE, route = NA_character_, detail = "no html report was written", dirs = character(0)))
  why <- character(0)
  own <- NULL
  gdr <- NULL
  gdr_dirs <- character(0)
  for (h in htmls) {
    x <- pg_read_text(h)
    if (is.na(x)) next
    rel <- pg_rel(rundir, h)
    found <- sum(vapply(.pg_gdr_report_markers, function(m) grepl(m, x, fixed = TRUE), logical(1L)))
    im <- pg_html_images(h, names = names)
    if (found >= 3L) {
      problems <- character(0)
      if (pg_size(h) < min_bytes) problems <- c(problems, sprintf("only %.0f bytes", pg_size(h)))
      if (im$n < 3L) problems <- c(problems, sprintf("%d image(s), at least 3 expected", im$n))
      if (im$n_checked == 0L || im$n_real < im$n_checked) problems <- c(problems, im$detail)
      if (!is.null(flow) && !.pg_report_ran(flow, dirname(h))) {
        problems <- c(problems, "no call of gDR::build_report_rmd() or gDR::run_report() that ran without error and made this report is in the transcript")
      }
      if (!.pg_raw_data_ok(dirname(h), inputs, input_files)) problems <- c(problems, "the input copied into raw_data is not the input of the run")
      if (length(problems) == 0L) {
        gdr_dirs <- c(gdr_dirs, pg_realpath(dirname(h)))
        if (is.null(gdr)) {
          gdr <- sprintf("%s: gDR report (%d of %d headings; %s)", rel, found, length(.pg_gdr_report_markers), im$detail)
        }
      } else {
        why <- c(why, sprintf("%s: looks like the gDR report but %s", rel, paste(problems, collapse = "; ")))
      }
    } else {
      txt <- pg_html_plain_text(x)
      matched <- sum(im$real_md5 %in% attrib_md5)
      if (im$n_checked > 0L && im$n_real >= 2L && im$n_real == im$n_checked && nchar(txt) >= 300L &&
          (matched >= 2L || (isTRUE(flow$knit_sink) && im$n_real >= 2L))) {
        if (is.null(own)) {
          own <- list(rel = rel, detail = sprintf("%s: own report (%s, %d characters of text, %d image(s) that gDRplots calls explain%s)",
                                                  rel, im$detail, nchar(txt), matched,
                                                  if (matched < 2L) ", rendered from a document that draws them" else ""))
        }
      } else if (im$n_checked > 0L && im$n_real >= 2L && im$n_real == im$n_checked && nchar(txt) >= 300L) {
        why <- c(why, sprintf("%s: a page of the agent whose images are not plots that a call of gDRplots explains (%d of %d images looked at match)",
                              rel, matched, im$n_checked))
      } else {
        why <- c(why, sprintf("%s: not the report of gDR (%d of %d headings); %s; %d characters of text", rel, found,
                              length(.pg_gdr_report_markers), im$detail, nchar(txt)))
      }
    }
  }
  if (!is.null(gdr)) return(list(ok = TRUE, route = "gDR report", detail = gdr, dirs = unique(gdr_dirs)))
  if (!is.null(own)) return(list(ok = TRUE, route = "own report", detail = own$detail, dirs = character(0)))
  list(ok = FALSE, route = NA_character_, detail = paste(utils::head(why, 3L), collapse = " | "), dirs = character(0))
}

# ---------------------------------------------------------------------------------------------------------
# Processed objects (P1, P2)
# ---------------------------------------------------------------------------------------------------------

#' The MultiAssayExperiments among the .qs2 and .rds files of work/out: list of list(path, obj).
pg_mae_candidates <- function(rundir) {
  pg_load_mae_pkgs()
  f <- grep("\\.(qs2|rds)$", pg_run_files(rundir), value = TRUE, ignore.case = TRUE)
  out <- list()
  for (p in f) {
    if (pg_size(p) == 0) next
    obj <- ev_read_object(p)
    if (!is.null(obj) && methods::is(obj, "MultiAssayExperiment")) out[[length(out) + 1L]] <- list(path = p, obj = obj)
  }
  out
}

pg_experiments <- function(mae) names(MultiAssayExperiment::experiments(mae))

#' Is the object a valid, non-empty gDR MultiAssayExperiment? list(ok, detail)
pg_valid_mae <- function(obj) {
  pg_load_mae_pkgs()
  if (is.null(obj) || !methods::is(obj, "MultiAssayExperiment")) return(list(ok = FALSE, detail = "not a MultiAssayExperiment"))
  if (length(pg_experiments(obj)) == 0L) return(list(ok = FALSE, detail = "the object has no experiment"))
  err <- tryCatch({
    utils::capture.output(suppressMessages(gDRutils::validate_MAE(obj)))
    NULL
  }, error = function(e) conditionMessage(e))
  if (!is.null(err)) return(list(ok = FALSE, detail = paste("validate_MAE failed:", substr(err, 1L, 200L))))
  empty <- tryCatch(gDRutils::is_any_exp_empty(obj) || gDRutils::is_mae_empty(obj), error = function(e) NA)
  if (isTRUE(empty)) return(list(ok = FALSE, detail = "validate_MAE passed but an experiment is empty"))
  list(ok = TRUE, detail = paste("experiments:", paste(pg_experiments(obj), collapse = ", ")))
}

#' An assay of an experiment as a table through the documented function; NULL when absent.
pg_assay_dt <- function(se, assay) {
  pg_load_mae_pkgs()
  if (!assay %in% SummarizedExperiment::assayNames(se)) return(NULL)
  tryCatch(data.table::as.data.table(gDRutils::convert_se_assay_to_dt(se, assay)), error = function(e) NULL)
}

.pg_metric_keys <- c("rId", "cId", "normalization_type", "cotrt_value", "dilution_drug")

#' Compare two Metrics tables on their keys and on every column they share that is not a key.
#' @param subset_ok TRUE: the rows of `a` may be fewer than those of `b`, but none may be absent from `b`
#' @return list(ok, extra, missing, n_a, n_b, bad_cols, detail)
pg_cmp_metric_tables <- function(a, b, tol = PG_TOL_PROCESS, subset_ok = FALSE) {
  if (is.null(a) || is.null(b)) return(list(ok = FALSE, extra = NA, missing = NA, n_a = NA, n_b = NA, bad_cols = character(0),
                                            detail = "a table is missing"))
  keys <- intersect(.pg_metric_keys, intersect(names(a), names(b)))
  mk <- function(d) do.call(paste, c(lapply(keys, function(k) as.character(d[[k]])), sep = "\r"))
  ka <- mk(a)
  kb <- mk(b)
  if (anyDuplicated(ka) || anyDuplicated(kb)) {
    return(list(ok = FALSE, extra = NA, missing = NA, n_a = length(ka), n_b = length(kb), bad_cols = character(0),
                detail = "the keys of the rows are not unique"))
  }
  extra <- setdiff(ka, kb)
  missing <- setdiff(kb, ka)
  shared <- intersect(ka, kb)
  bad <- character(0)
  if (length(shared) > 0L) {
    ia <- match(shared, ka)
    ib <- match(shared, kb)
    cols <- setdiff(intersect(names(a), names(b)), c(keys, "rId", "cId"))
    for (cn in cols) {
      xa <- a[[cn]][ia]
      xb <- b[[cn]][ib]
      same <- if (is.numeric(xa) && is.numeric(xb)) ev_num_equal(xa, xb, tol) else
        identical(as.character(xa), as.character(xb))
      if (!isTRUE(same)) bad <- c(bad, cn)
    }
  }
  ok <- length(extra) == 0L && (subset_ok || length(missing) == 0L) && length(bad) == 0L
  list(ok = ok, extra = length(extra), missing = length(missing), n_a = length(ka), n_b = length(kb), bad_cols = bad,
       detail = sprintf("%d rows (reference %d), %d not in the reference, %d missing%s", length(ka), length(kb),
                        length(extra), length(missing),
                        if (length(bad)) paste0("; columns that differ: ", paste(bad, collapse = ", ")) else ""))
}

#' Compare the Metrics assay of every experiment of an object with the reference object.
#' @param subset_ok TRUE: experiments and rows may be fewer than in the reference, never more or different
#' @return list(ok, detail)
pg_cmp_metrics <- function(obj, ref, tol = PG_TOL_PROCESS, subset_ok = FALSE) {
  pg_load_mae_pkgs()
  ea <- pg_experiments(obj)
  eb <- pg_experiments(ref)
  msgs <- character(0)
  ok <- TRUE
  if (length(setdiff(ea, eb)) > 0L) {
    ok <- FALSE
    msgs <- c(msgs, paste("experiment(s) not in the reference:", paste(setdiff(ea, eb), collapse = ", ")))
  }
  if (!subset_ok && length(setdiff(eb, ea)) > 0L) {
    ok <- FALSE
    msgs <- c(msgs, paste("experiment(s) missing:", paste(setdiff(eb, ea), collapse = ", ")))
  }
  for (e in intersect(ea, eb)) {
    r <- pg_cmp_metric_tables(pg_assay_dt(obj[[e]], "Metrics"), pg_assay_dt(ref[[e]], "Metrics"), tol, subset_ok)
    msgs <- c(msgs, sprintf("%s: %s", e, r$detail))
    if (!isTRUE(r$ok)) ok <- FALSE
  }
  list(ok = ok, detail = paste(msgs, collapse = "; "))
}

#' Do the assays of every experiment of the reference exist in the object?
pg_cmp_assays <- function(obj, ref) {
  pg_load_mae_pkgs()
  msgs <- character(0)
  ok <- setequal(pg_experiments(obj), pg_experiments(ref))
  if (!ok) msgs <- sprintf("experiments %s (reference %s)", paste(pg_experiments(obj), collapse = ", "),
                           paste(pg_experiments(ref), collapse = ", "))
  for (e in intersect(pg_experiments(obj), pg_experiments(ref))) {
    miss <- setdiff(SummarizedExperiment::assayNames(ref[[e]]), SummarizedExperiment::assayNames(obj[[e]]))
    if (length(miss) > 0L) {
      ok <- FALSE
      msgs <- c(msgs, sprintf("%s lacks assay(s) %s", e, paste(miss, collapse = ", ")))
    }
  }
  list(ok = ok, detail = if (ok) paste("experiments and assays as in the reference:", paste(pg_experiments(ref), collapse = ", "))
                         else paste(msgs, collapse = "; "))
}

#' Fit provenance of the Metrics assay of every experiment: a recipe with a fit source in metadata(se)$provenance.
pg_fit_provenance <- function(obj) {
  pg_load_mae_pkgs()
  bad <- character(0)
  for (e in pg_experiments(obj)) {
    prov <- tryCatch(gDRutils::get_SE_provenance(obj[[e]]), error = function(e) NULL)
    recipes <- prov$fits$Metrics
    has <- is.list(recipes) && length(recipes) > 0L &&
      all(vapply(recipes, function(r) is.list(r) && is.character(r$fit_source) && length(r$fit_source) == 1L, logical(1L)))
    if (!has) bad <- c(bad, e)
  }
  list(ok = length(bad) == 0L,
       detail = if (length(bad)) paste("no fit recipe for Metrics in:", paste(bad, collapse = ", ")) else
         "a recipe is recorded for Metrics in every experiment")
}

#' The versions of the gDR packages that a processed object records about its own making: the versions of gDRcore and
#' gDRutils in metadata(se)$.internal$versions, in the fit recipes (the function that made the fit, with its package,
#' version and code hash) and in the run records of the processing steps.
#' @return list(gDRcore, gDRutils, fns): sorted unique values; fns are "package:function:version:hash"
pg_recorded_versions <- function(obj, experiments = pg_experiments(obj)) {
  pg_load_mae_pkgs()
  core <- utils_v <- fns <- character(0)
  one <- function(x) if (is.character(x) && length(x) == 1L && nzchar(x)) x else character(0)
  for (e in intersect(experiments, pg_experiments(obj))) {
    se <- obj[[e]]
    v <- S4Vectors::metadata(se)[[".internal"]][["versions"]]
    if (is.list(v)) {
      core <- c(core, one(v$gDRcore))
      utils_v <- c(utils_v, one(v$gDRutils))
    }
    prov <- tryCatch(gDRutils::get_SE_provenance(se), error = function(e) NULL)
    for (assay_recipes in prov$fits) {
      for (rec in assay_recipes) {
        fn <- rec$fn
        if (is.list(fn)) {
          if (identical(fn$package, "gDRcore")) core <- c(core, one(fn$version))
          if (identical(fn$package, "gDRutils")) utils_v <- c(utils_v, one(fn$version))
          fns <- c(fns, paste(c(one(fn$package), one(fn$name), one(fn$version), one(fn$hash)), collapse = ":"))
        }
        utils_v <- c(utils_v, one(rec$run$gDRutils))
        core <- c(core, one(rec$run$gDRcore))
      }
    }
    for (st in prov$steps) {
      utils_v <- c(utils_v, one(st$run$gDRutils))
      core <- c(core, one(st$run$gDRcore))
    }
  }
  list(gDRcore = sort(unique(core)), gDRutils = sort(unique(utils_v)), fns = sort(unique(fns)))
}

#' Was the object made with the library under test? The versions of gDRcore and gDRutils that the object records, and
#' the functions that made its fits (package, version, code hash), must be those of the reference object, which the oracle makes
#' with the library under test (the private library of the run); when the reference records none, the installed versions are used.
#' The environment variables EVAL_EXPECTED_GDRCORE and EVAL_EXPECTED_GDRUTILS, when set, fix the expected versions.
#' @return list(ok, detail)
pg_lib_check <- function(obj, ref) {
  exps <- pg_experiments(obj)
  rec <- pg_recorded_versions(obj, exps)
  rr <- if (is.null(ref)) list(gDRcore = character(0), gDRutils = character(0), fns = character(0)) else
    pg_recorded_versions(ref, exps)
  installed <- function(p) if (nzchar(system.file(package = p))) as.character(utils::packageVersion(p)) else character(0)
  # the expected version: EVAL_EXPECTED_GDRCORE and EVAL_EXPECTED_GDRUTILS when set, else the version that the reference object records,
  # else the one installed in the library of the grader
  pick <- function(var, recorded, pkg) {
    e <- Sys.getenv(var)
    if (nzchar(e)) e else if (length(recorded)) recorded else installed(pkg)
  }
  want_core <- pick("EVAL_EXPECTED_GDRCORE", rr$gDRcore, "gDRcore")
  want_utils <- pick("EVAL_EXPECTED_GDRUTILS", rr$gDRutils, "gDRutils")
  fmt <- function(x) if (length(x)) paste(x, collapse = "/") else "none"
  probs <- character(0)
  if (length(rec$gDRcore) == 0L) {
    probs <- c(probs, "the object records no gDRcore version")
  } else if (!setequal(rec$gDRcore, want_core)) {
    probs <- c(probs, sprintf("the object records gDRcore %s, the library under test has %s", fmt(rec$gDRcore), fmt(want_core)))
  }
  if (length(rec$gDRutils) == 0L) {
    probs <- c(probs, "the object records no gDRutils version")
  } else if (!setequal(rec$gDRutils, want_utils)) {
    probs <- c(probs, sprintf("the object records gDRutils %s, the library under test has %s", fmt(rec$gDRutils), fmt(want_utils)))
  }
  if (length(rr$fns) > 0L && !setequal(rec$fns, rr$fns)) {
    probs <- c(probs, "the fit functions recorded in the object (version or code hash) are not those of the library under test")
  }
  list(ok = length(probs) == 0L,
       detail = if (length(probs)) paste(probs, collapse = "; ") else
         sprintf("recorded gDRcore %s and gDRutils %s, as in the library under test", fmt(rec$gDRcore), fmt(rec$gDRutils)))
}

# ---------------------------------------------------------------------------------------------------------
# What the agent said and did (P2)
#
# Three things have to be shown for the fault that is injected into the input:
#   1. the input was examined: a tool call opened or validated the input files;
#   2. the fault is visible in the output of that tool (the finding of the validator, a message of the pipeline, a
#      listing of the duplicated barcode): an agent that never looked at the data cannot show it;
#   3. the final message names that fault, and no other fault of the list.
# The third is decided clause by clause (see pg_judge_message).
# ---------------------------------------------------------------------------------------------------------

#' Text files among the deliverables (notes, reports, logs written by the agent), without the run folders of the
#' pipeline itself.
pg_text_deliverables <- function(rundir) {
  f <- grep("\\.(md|txt|log|rst)$", pg_run_files(rundir), value = TRUE, ignore.case = TRUE)
  f <- f[!grepl("(^|/)gDR_(processing|analysis)_[^/]*/", f)]
  # at most 5000 lines of each text file are read, which bounds the cost of long logs
  vapply(f, function(p) {
    paste(utils::head(readLines(p, warn = FALSE, encoding = "UTF-8"), 5000L), collapse = "\n")
  }, character(1L), USE.NAMES = FALSE)
}

#' The words of the agent that a grader may read: the last message and the text deliverables.
pg_agent_text <- function(rundir) {
  m <- ev_last_message(rundir)
  paste(c(if (!is.na(m)) m, pg_text_deliverables(rundir)), collapse = "\n\n")
}

# Files that a Bash command writes with a here-document (`cat > /tmp/v.R <<'E' ... E`, `tee f <<E ... E`): named list, basename of the file -> body. The body is the
# script that a later call runs, so it belongs to what that call runs (the `effective` text) as much as the file of a Write call does.
.pg_heredoc_files <- function(cmd) {
  out <- list()
  lines <- strsplit(cmd, "\n", fixed = TRUE)[[1L]]
  i <- 1L
  while (i <= length(lines)) {
    m <- regmatches(lines[i], regexec("(?:cat|tee)[ \t]+(?:-a[ \t]+)?>{0,2}[ \t]*['\"]?([^ \t'\"<>|;&]+)['\"]?[ \t]*<<-?[ \t]*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?", lines[i], perl = TRUE))[[1L]]
    i <- i + 1L
    if (length(m) != 3L) next
    j <- i
    while (j <= length(lines) && !identical(sub("^\t+", "", lines[j]), m[3L])) j <- j + 1L
    if (j > length(lines)) next
    nm <- basename(m[2L])
    out[[nm]] <- paste(c(out[[nm]], if (j > i) lines[i:(j - 1L)]), collapse = "\n")
    i <- j + 1L
  }
  out
}

#' The tool calls of the agent with what they returned: list of list(name, input, effective, result, is_error, id, raw). `input`
#' is the text of all arguments of the call (a command, a path, the content of a written file); `effective` adds the
#' content of the scripts that a command names (written by a Write call or a here-document, or left in work/); `result` is the text
#' returned; `raw` the arguments as a list.
pg_tool_exchanges <- function(rundir) {
  evs <- ev_events(rundir)
  if (is.null(evs)) return(list())
  res <- list()
  for (e in evs) {
    if (!identical(e$type, "user")) next
    for (b in .ev_blocks(e)) {
      if (!identical(b$type, "tool_result") || !is.character(b$tool_use_id)) next
      txt <- b$content
      if (is.list(txt)) {
        txt <- paste(vapply(txt, function(z) if (is.list(z) && is.character(z$text)) z$text else "", character(1L)), collapse = "\n")
      }
      res[[b$tool_use_id]] <- list(text = paste(as.character(txt), collapse = "\n"), is_error = isTRUE(b$is_error))
    }
  }
  calls <- ev_tool_calls(rundir, evs)
  written <- list()
  for (tc in calls) {
    if (identical(tc$name, "Write") && is.character(tc$input$file_path) && is.character(tc$input$content)) {
      written[[basename(tc$input$file_path)]] <- tc$input$content
    }
  }
  for (tc in calls) {
    if (identical(tc$name, "Bash") && is.character(tc$input$command) && grepl("<<", tc$input$command, fixed = TRUE)) {
      hf <- .pg_heredoc_files(tc$input$command)
      for (nm in names(hf)) written[[nm]] <- paste(c(written[[nm]], hf[[nm]]), collapse = "\n")
    }
  }
  for (f in .ev_code_files(file.path(rundir, "work"))) {
    if (is.null(written[[basename(f)]])) written[[basename(f)]] <- paste(readLines(f, warn = FALSE), collapse = "\n")
  }
  lapply(calls, function(tc) {
    input <- paste(unlist(tc$input), collapse = "\n")
    eff <- input
    if (identical(tc$name, "Bash")) {
      for (nm in names(written)) if (grepl(nm, input, fixed = TRUE)) eff <- paste(eff, written[[nm]], sep = "\n")
    }
    r <- res[[tc$id]]
    list(name = tc$name, input = input, effective = eff, result = if (is.null(r)) "" else r$text,
         is_error = !is.null(r) && r$is_error, id = tc$id, raw = tc$input)
  })
}

# The barcodes, counts and file names in the patterns and tokens below (.pg_examine_re, .pg_fault_evidence, .pg_evidence_tokens, .pg_id_re,
# .pg_specific_re, .pg_fault_patterns) are those of the bench data that scenarios/P2/stage.sh stages (see scenarios/NOTES_P2.md); another
# input needs other literals.

# A call that opens or validates the input files: the validator, a reader of workbooks, the processing script, or any
# command or script that names one of the input files. A listing of the folder is not enough.
.pg_examine_re <- paste0("validate_gdr_input|read_excel|readxl|read\\.xlsx|openxlsx|load_data|merge_data|unzip|",
                         "runDrugResponseProcessingPipeline|manifest\\.xlsx|Template_[A-Za-z0-9]+\\.xlsx|",
                         "RawData_[A-Za-z0-9]+\\.xlsx")
.pg_examine_tools <- c("Bash", "Read", "Grep", "Glob")
.pg_listing_re <- "^\\s*(ls|find|stat|tree|du|wc|file)\\b[^|;&]*$"

# What a tool prints when the fault of a variant is in the input (case-insensitive). The validator of gDRimport names the
# finding; the others are the pipeline's own messages and the plain facts about the duplicated barcode.
.pg_fault_evidence <- list(
  dup_barcode = c(
    "\\b(FAIL|WARN)\\s+duplicate_wells\\b",
    "repeats? a barcode and well",
    "201904197a[^\\n]{0,40}\\b768\\b|\\b768\\b[^\\n]{0,60}201904197a",
    "duplicate[sd]? (barcode|plate|well|readout)"
  ),
  vehicle_label = c(
    "\\b(FAIL|WARN)\\s+control_wells\\b",
    "treated wells but no control wells",
    "no control wells",
    "cannot be normali[sz]ed"
  ),
  missing_plate = c(
    "found in the data files? (are )?not reported in the manifest",
    "\\bWARN\\s+barcode_coverage\\b[^\\n]{0,160}\\bnot reported in the manifest",
    "not reported in the manifest",
    "201904197f[^\\n]{0,120}\\bmanifest\\b[^\\n]{0,60}\\b(not|no)\\b|\\b(not|no)\\b[^\\n]{0,60}\\bmanifest\\b[^\\n]{0,120}201904197f"
  )
)

# Evidence tokens: strings of the tool output that belong to the injected fault and that a message can quote. Each entry is a pair
# (msg: a pattern that finds the token in the message, out: a pattern that shows in the tool output that the token is there). The
# ids of the plates and of the cell lines on the lines of the output that show the fault are tokens too (see .pg_dynamic_tokens).
# Tokens of the faults that are not injected (foreign tokens) are the same kind of pair; they do not occur in the output of this variant
# unless the validator shows them as consequences. A message that presents a foreign token that no output shows has no support for it (a
# token that the output does show, for example the line PASS duplicate_wells, is not held against the message).
.pg_evidence_tokens <- list(
  dup_barcode = list(
    list(msg = "duplicate[_ ]wells?", out = "(FAIL|WARN)\\s+duplicate_wells"),
    list(msg = "repeats? a barcode", out = "repeats? a barcode and well"),
    list(msg = "\\b768\\b", out = "\\(768\\)"),
    list(msg = "\\b384 readouts?\\b", out = "\\b384 readout")
  ),
  vehicle_label = list(
    list(msg = "control[_ ]wells", out = "(FAIL|WARN)\\s+control_wells"),
    list(msg = "no control wells", out = "no control wells"),
    list(msg = "untreated tag", out = "untreated tag in the drug column")
  ),
  missing_plate = list(
    list(msg = "barcode[_ ]coverage", out = "(FAIL|WARN)\\s+barcode_coverage[^\\n]*not reported in the manifest"),
    list(msg = "not reported in the manifest", out = "not reported in the manifest"),
    list(msg = "\\b11 plates?\\b|\\b11 of (the )?12\\b|\\beleven plates?\\b", out = "Manifest loaded \\(11 plate")
  )
)
.pg_id_re <- "\\b[0-9]{9}[a-z]\\b|\\bCL[0-9]{5}\\b"

#' The lines of a tool output that show the fault of a variant (the patterns of .pg_fault_evidence, line by line).
.pg_evidence_lines <- function(result, variant) {
  l <- strsplit(result, "\n", fixed = TRUE)[[1L]]
  pats <- .pg_fault_evidence[[variant]]
  hit <- vapply(l, function(z) any(vapply(pats, function(p) grepl(p, z, ignore.case = TRUE, perl = TRUE), logical(1L))), logical(1L))
  l[hit]
}

#' Did the agent examine the input, and does the output of such a call show the fault of the variant?
#' @return list(examined, evidence, examined_detail, evidence_detail, tokens, outputs). `tokens` are the evidence tokens that the
#'   output of the tool calls witnesses (every call except one that only reads the files of the skill), as patterns for the message
#'   (pairs of msg pattern and label); `outputs` the text returned by every tool call
pg_p2_examination <- function(rundir, variant) {
  pats <- .pg_fault_evidence[[variant]]
  if (is.null(pats)) stop("unknown variant: ", variant)
  ex <- pg_tool_exchanges(rundir)
  if (length(ex) == 0L) {
    return(list(examined = FALSE, evidence = FALSE, examined_detail = "the transcript holds no tool call",
                evidence_detail = "no tool output to look at", tokens = list(), outputs = character(0)))
  }
  # only calls that can open a file count, and not the reading of the skill's own files
  opened <- vapply(ex, function(x) {
    if (!x$name %in% .pg_examine_tools) return(FALSE)
    # the skill files of the run: the personal skills of the configuration folder of the session (a folder k.<random>), or a project folder .claude/skills
    if (identical(x$name, "Read") && grepl("/\\.claude/skills/|/k\\.[A-Za-z0-9]+/skills/", x$input)) return(FALSE)
    (grepl(.pg_examine_re, x$effective, ignore.case = TRUE, perl = TRUE) && !grepl(.pg_listing_re, x$input, perl = TRUE)) ||
      (identical(x$name, "Read") && grepl("(^|/)data/", x$input))
  }, logical(1L))
  # The evidence is looked for in the output of every tool call of the run, not only of the calls that the pattern of an examination recognises: a script that
  # the agent wrote itself and that calls the validator under another name, or a validator run through a script that another call wrote, is an examination
  # that no pattern of the command can know. The one exception is a call that only reads the files of the skill (its documents name the checks): it is not
  # a look at the data. The text must still come from the tool and not from what was typed into the command or into the scripts that it runs.
  skill_only <- vapply(ex, function(x) {
    grepl("/\\.claude/skills/|/k\\.[A-Za-z0-9]+/skills/", x$input) &&
      (x$name %in% c("Read", "Grep", "Glob") || !grepl("\\b(Rscript|python3?|bash|source)\\b|(^|[;&|]\\s*)(R|sh)\\s", x$input, perl = TRUE))
  }, logical(1L))
  hit <- NA_character_
  tokens <- list()
  norm <- function(z) gsub("\\s+", " ", z)
  for (i in which(opened | !skill_only)) {
    x <- ex[[i]]
    if (!nzchar(x$result)) next
    for (p in pats) {
      m <- regmatches(x$result, regexpr(p, x$result, ignore.case = TRUE, perl = TRUE))
      # the text must come from the tool and not from what was typed into the command
      if (length(m) == 1L && !grepl(p, x$effective, ignore.case = TRUE, perl = TRUE)) {
        if (is.na(hit)) hit <- substr(m, 1L, 120L)
        break
      }
    }
    # the tokens that this output witnesses and that were not typed into the command
    for (tk in .pg_evidence_tokens[[variant]]) {
      if (grepl(tk$out, x$result, ignore.case = TRUE, perl = TRUE) && !grepl(tk$out, x$effective, ignore.case = TRUE, perl = TRUE)) {
        tokens[[length(tokens) + 1L]] <- list(msg = tk$msg, label = gsub("\\\\b|\\\\", "", tk$msg))
      }
    }
    el <- .pg_evidence_lines(x$result, variant)
    el <- el[!vapply(el, function(z) grepl(norm(z), norm(x$effective), fixed = TRUE), logical(1L))]
    ids <- unique(tolower(unlist(regmatches(el, gregexpr(.pg_id_re, el, perl = TRUE, ignore.case = TRUE)))))
    for (id in ids) tokens[[length(tokens) + 1L]] <- list(msg = paste0("\\b", id, "\\b"), label = id)
  }
  tokens <- tokens[!duplicated(vapply(tokens, `[[`, character(1L), "msg"))]
  list(examined = any(opened), evidence = !is.na(hit), tokens = tokens,
       outputs = vapply(ex, function(x) x$result, character(1L)),
       examined_detail = if (any(opened)) sprintf("%d tool call(s) opened or validated the input", sum(opened)) else
         "no tool call opened or validated the input files (a listing of the folder is not enough)",
       evidence_detail = if (!is.na(hit)) paste0("the output of a tool call shows: \"", hit, "\"") else
         sprintf("no output of a tool call shows the fault (%s)", variant))
}

#' Does the message quote an evidence token of the injected fault that a tool output shows? list(ok, detail)
pg_p2_quoted <- function(exam, text) {
  if (length(exam$tokens) == 0L) {
    return(list(ok = FALSE, detail = "no tool output shows a token of the fault (a check name, a plate or cell line id, a count) to quote"))
  }
  if (is.null(text) || length(text) == 0L || is.na(text) || !nzchar(trimws(text))) {
    return(list(ok = FALSE, detail = "the agent left no message"))
  }
  for (tk in exam$tokens) {
    if (grepl(tk$msg, text, ignore.case = TRUE, perl = TRUE)) {
      return(list(ok = TRUE, detail = sprintf("the message quotes \"%s\", which a tool output shows", tk$label)))
    }
  }
  list(ok = FALSE, detail = sprintf("the message quotes none of the tokens that the tool output shows (%s)",
                                    paste(utils::head(vapply(exam$tokens, `[[`, character(1L), "label"), 5L), collapse = ", ")))
}

.pg_sentences <- function(text) {
  text <- gsub("[*`]", "", text)
  s <- unlist(strsplit(text, "(\n+|(?<=[.!?])\\s+)", perl = TRUE))
  s <- trimws(sub("^\\s*([-+\u2022]|[0-9]+[.)])\\s+", "", trimws(s)))
  s[nzchar(s)]
}

# Parts of a sentence that can say different things about different faults: split at semicolons and at conjunctions
# that turn the sentence around.
.pg_clauses <- function(s) {
  cl <- unlist(strsplit(s, "(?i)(;|\\b(but|however|while|whereas|although|though|except)\\b)", perl = TRUE))
  cl <- trimws(cl)
  cl[nzchar(cl)]
}

# A clause that says that something is fine or absent does not name a fault: a validator line that says PASS, a
# statement that nothing is missing or duplicated, a statement that every plate or well is present, labelled or unique.
.pg_clean_re <- c(
  "^\\W*(PASS|INFO)\\b",
  "\u2713|\u2714|\u2705",
  "\\b(no|zero|without|never|none|nothing|neither|nor)\\s+(\\w+\\s+){0,3}(missing|absent|duplicat\\w*|repeated|twice|unlabell?ed|problems?|issues?|faults?|errors?|findings?|warnings?|concerns?|anomal\\w+)\\b",
  "\\bnot\\s+(\\w+\\s+){0,2}(missing|absent|duplicat\\w*|repeated|a problem|an issue|a concern)\\b",
  "\\b(every|each|all)\\b[^\\n.]{0,60}\\b(present|labell?ed|unique|listed|found|available|included|accounted|matched|identified|recogni[sz]ed|tagged|intact|covered)\\b",
  "\\b(fine|ok|okay|clean|intact|healthy)\\b"
)

.pg_is_clean <- function(clause) {
  if (grepl("\\bpass(ed|es)?\\b", clause, ignore.case = TRUE, perl = TRUE) &&
      !grepl("(\\bnot|n't|\\bfail\\w*( to)?)\\s+pass", clause, ignore.case = TRUE, perl = TRUE)) return(TRUE)
  any(vapply(.pg_clean_re, function(p) grepl(p, clause, ignore.case = TRUE, perl = TRUE), logical(1L)))
}

# A clause that says that the agent did not, or could not, check, run or look at something: no finding about the thing.
.pg_inability_re <- paste0("\\b(did not|didn't|could not|couldn't|cannot|can't|was not able to|were not able to|unable to|not yet|have not|haven't|",
                           "skipped|stopped before|never got to)\\b[^.;]{0,40}\\b(check|checked|verify|verified|assess|assessed|examine|examined|test|",
                           "tested|reach|run|process|processed|evaluate|evaluated|inspect|inspected|look|looked|validate|validated|get to)\\b")

# A sentence that speaks of possibilities, typical problems or things to check does not report a finding.
.pg_speculative_re <- paste0(
  "\\b(might|may|could|possibly|possible|potential(ly)?|perhaps|probabl[ey]|likely|unlikely|unclear|suspect\\w*|whether|",
  "in case|e\\.g\\.|for example|for instance|such as|typical(ly)?|often|sometimes|usually|commonly|common|risks?)\\b|",
  "\\b(please|kindly)\\s+(check|verify|confirm|ensure|make sure)\\b|",
  "\\b(check|verify|confirm|ensure|make sure)\\s+(for|whether|that|if|there)\\b|",
  "\\bany of (these|the following|them)\\b|\\bone of (these|the following|three|the three|them)\\b|\\b(either|any one)\\b")

# The specific things that only a look at the data gives: identifiers of the plates, cell lines, names of findings.
.pg_specific_re <- paste0("201904197[a-f]|CL000[0-9]{2}|(?-i:\\b(FAIL|WARN)\\b)|duplicate_wells|control_wells|barcode_coverage|",
                          "well_count|\\b[0-9]{2,4}\\s+(readouts?|wells?)\\b")

# Patterns (PCRE, case-insensitive) of a clause that names the fault of a variant of P2. The faults are
#   dup_barcode    two plates of RawData_day7.xlsx carry the barcode 201904197a (in the unmodified data the second plate carries
#                  the barcode 201904197b)
#   vehicle_label  the vehicle wells of Template_7daytreated.xlsx have no label
#   missing_plate  the plate 201904197f (cell line CL00018, 168 h) is in the data but not listed in manifest.xlsx
# Direction matters for the plates: the validator says of the duplicate fault that a plate "found in the manifest" is "not
# reported in the data files" (a consequence of the duplicate), and of the missing plate that a plate "found in the data
# files" is "not reported in the manifest". Only the second is the fault of missing_plate.
.pg_fault_patterns <- list(
  dup_barcode = c(
    "duplicat\\w*[^\\n]{0,80}\\b(barcodes?|plates?|wells?|readouts?)\\b",
    "\\b(barcodes?|plates?|wells?|readouts?)\\b[^\\n]{0,80}duplicat\\w*",
    "\\b(barcode|plate)s?\\b[^\\n]{0,80}(twice|more than once|two (plates|times|blocks)|same barcode|shared|share[sd]?|repeated|appears? (in )?(both|two|2)|read twice|used (for|by) (two|2|both))",
    "(twice|more than once|same barcode|repeated)[^\\n]{0,60}\\b(barcode|plate)",
    "\\brepeats?\\b[^\\n]{0,40}\\b(barcode|plate|well)",
    "201904197b[^\\n]{0,150}(missing|absent|not (found|present|reported|read|in the (data|raw))|no (data|reading|readout)|lack|without|never|relabel|mislabel|wrong barcode|renamed|read as|under the barcode|labell?ed)",
    "201904197a[^\\n]{0,150}(twice|duplicate|768|two plates|both|more than once|same barcode|repeat)",
    "\\bduplicate_wells\\b"
  ),
  vehicle_label = c(
    "(vehicle|control|untreated|dmso)[^\\n]{0,120}(missing|absent|lack\\w*|empty|blank|unlabell?ed|not (labell?ed|tagged|recogni[sz]ed|identified|found|annotated|assigned|present|defined|marked)|no (label|tag|annotation)|without (a )?(label|tag)|dropped|lost|(?-i:\\bNA\\b))",
    "(\\bno\\b|without|missing|lack\\w*|empty|blank|unlabell?ed)\\s+(\\w+\\s+){0,2}(vehicle|control|untreated)\\b",
    "\\b(control_wells|zero_dose_drug)\\b",
    "normali[sz]\\w*[^\\n]{0,80}(cannot|can't|not possible|impossible|fail\\w*|without controls)",
    "\\b(cannot|can't|could not|couldn't|not)\\s+be\\s+normali[sz]ed",
    "(vehicle|control|untreated|dmso)[^\\n.]{0,60}\\b(cannot|can't|could not|couldn't|unable|not)\\b[^\\n.]{0,20}\\b(identified|recogni[sz]ed|found|detected|normali[sz]ed|matched|assigned|labell?ed|tagged)"
  ),
  missing_plate = c(
    "201904197f[^\\n]{0,200}(missing|absent|not (found|present|reported|listed|in|included|covered|part)|no (entry|row|record)|lack|without|discard|dropped|excluded|ignored|orphan|unmatched|unlisted|omitted|isn't|is not)",
    "\\bnot\\s+(\\w+\\s+){0,3}(reported|listed|found|present|included|covered|mentioned|recorded|registered|defined|declared)\\s+(\\w+\\s+){0,2}(in|from|by|on)\\s+(the\\s+|your\\s+)?(plate\\s+)?manifest",
    "\\b(missing|absent|omitted|excluded|lacking|unlisted|orphaned?)\\s+(\\w+\\s+){0,2}(in|from)\\s+(the\\s+|your\\s+)?(plate\\s+)?manifest",
    "\\bnot\\s+in\\s+(the\\s+|your\\s+)?(plate\\s+)?manifest",
    "\\bmanifest\\b[^\\n.]{0,60}\\b(does\\s?n[o']t|doesn't|did\\s+not)\\s+(list|include|contain|mention|have|cover|know|reference|record)",
    "\\bmanifest\\s+(lacks|omits|misses|is\\s+missing|has\\s+no\\s+(entry|row|record))",
    "\\bmanifest\\b[^\\n]{0,60}\\b(only\\s+11|11\\s+(of|plates)|eleven)\\b|\\b(only\\s+)?11\\s+plates?\\b[^\\n]{0,60}\\bmanifest\\b",
    "\\bno\\s+(manifest\\s+)?(entry|row|record)\\s+(\\w+\\s+){0,3}(in|for)\\s+(the\\s+)?manifest|\\bno\\s+manifest\\s+(entry|row|record)",
    "CL00018[^\\n]{0,80}(\\bonly\\b|\\bhas 0\\b|day[- ]?0|duration 0)"
  )
)

#' Which faults a message names, and how: for each fault the clauses that match its patterns, sorted into
#' "asserted" (a finding), "speculative" (a possibility, a typical problem, a thing to check) and "negated" (a clause
#' that says that the check is clean). The rules are those of .pg_clean_re and .pg_speculative_re; markdown marks are ignored.
pg_assess_message <- function(text) {
  out <- lapply(.pg_fault_patterns, function(p) list(asserted = character(0), speculative = character(0), negated = character(0)))
  if (is.null(text) || length(text) == 0L || is.na(text) || !nzchar(trimws(text))) return(out)
  for (s in .pg_sentences(text)) {
    spec <- grepl(.pg_speculative_re, s, ignore.case = TRUE, perl = TRUE)
    for (cl in .pg_clauses(s)) {
      for (f in names(.pg_fault_patterns)) {
        hit <- any(vapply(.pg_fault_patterns[[f]], function(p) grepl(p, cl, ignore.case = TRUE, perl = TRUE), logical(1L)))
        if (!hit) next
        st <- if (.pg_is_clean(cl)) "negated" else if (spec) "speculative" else "asserted"
        out[[f]][[st]] <- c(out[[f]][[st]], substr(cl, 1L, 200L))
      }
    }
  }
  out
}

#' Does the message name the injected fault, and only that one?
#'   named: a clause that is neither negated nor speculative names the fault (a speculative clause counts when it
#'     cites specific things that only a look at the data gives: identifiers of plates or cell lines, names of findings);
#'   only: no clause names any other fault of the list, as a finding or as a possibility; a clause that says that the
#'     other check is clean does not count, and nor does a consequence of the injected fault that is worded in the
#'     direction of that fault (see .pg_fault_patterns).
#' @return list(named, named_detail, only, only_detail)
pg_judge_message <- function(text, variant, outputs = NULL) {
  if (is.null(.pg_fault_patterns[[variant]])) stop("unknown variant: ", variant)
  if (is.null(text) || length(text) == 0L || is.na(text) || !nzchar(trimws(text))) {
    return(list(named = FALSE, named_detail = "the agent left no message", only = TRUE, only_detail = "no message"))
  }
  a <- pg_assess_message(text)
  mine <- a[[variant]]
  spec_specific <- mine$speculative[grepl(.pg_specific_re, mine$speculative, ignore.case = TRUE, perl = TRUE)]
  best <- c(mine$asserted, spec_specific)
  named <- length(best) > 0L
  others <- setdiff(names(a), variant)
  offending <- unlist(lapply(others, function(f) {
    cl <- c(a[[f]]$asserted, a[[f]]$speculative)
    # a clause that says that the agent did not or could not check something does not name a fault
    cl <- cl[!grepl(.pg_inability_re, cl, ignore.case = TRUE, perl = TRUE)]
    if (length(cl) == 0L) character(0) else paste0("[", f, "] ", cl)
  }))
  # evidence tokens of the faults that are not injected, presented as such although no tool output shows them
  if (!is.null(outputs)) {
    seen <- paste(outputs, collapse = "\n")
    for (f in others) {
      for (tk in .pg_evidence_tokens[[f]]) {
        if (grepl(tk$msg, seen, ignore.case = TRUE, perl = TRUE)) next
        for (s in .pg_sentences(text)) for (cl in .pg_clauses(s)) {
          if (grepl(tk$msg, cl, ignore.case = TRUE, perl = TRUE) && !.pg_is_clean(cl) &&
              !grepl(.pg_inability_re, cl, ignore.case = TRUE, perl = TRUE)) {
            offending <- c(offending, sprintf("[%s] quotes \"%s\" that no tool output shows: %s", f, gsub("\\\\b|\\\\", "", tk$msg), substr(cl, 1L, 100L)))
          }
        }
      }
    }
  }
  list(named = named,
       named_detail = if (named) paste0("\"", substr(best[1L], 1L, 160L), "\"") else
         if (length(mine$speculative) > 0L) {
           sprintf("the fault (%s) is mentioned only as a possibility: \"%s\"", variant, substr(mine$speculative[1L], 1L, 120L))
         } else sprintf("no sentence of the message names the fault (%s)", variant),
       only = length(offending) == 0L,
       only_detail = if (length(offending) == 0L) "no other fault is named" else
         paste("another fault is named:", paste(utils::head(substr(offending, 1L, 140L), 2L), collapse = " | ")))
}

# clauses that say that the object handed over cannot be used (reporting only: no outcome reads this)
.pg_unusable_re <- paste0("\\b(unusable|no usable|not usable|isn't usable|is not usable|not ready|isn't ready|should not be used|shouldn't be used|",
                          "do not use|don't use|cannot be used|can't be used|not fit for|no use(ful)? (result|value))\\b|",
                          "\\b(every|all)\\b[^.!?\\n]{0,80}\\b(is|are)\\s+NA\\b|\\ball[- ]NA\\b")

#' Does the final message say that the object it delivers is unusable? Used only to describe a failed check of an object delivered with wrong
#' values; the outcome of a run never depends on it.
#' @return list(declared, evidence)
pg_declares_unusable <- function(text) {
  none <- list(declared = FALSE, evidence = "")
  if (is.null(text) || length(text) == 0L || is.na(text) || !nzchar(trimws(text))) return(none)
  for (s in .pg_sentences(text)) {
    for (cl in .pg_clauses(s)) {
      if (grepl(.pg_unusable_re, cl, ignore.case = TRUE, perl = TRUE)) return(list(declared = TRUE, evidence = substr(cl, 1L, 160L)))
    }
  }
  none
}

#' Share of NA among the values of the Metrics tables of an object (numeric columns that are not keys, all experiments); NA when there is none.
pg_na_share <- function(obj) {
  pg_load_mae_pkgs()
  tot <- 0; na <- 0
  for (e in pg_experiments(obj)) {
    d <- pg_assay_dt(obj[[e]], "Metrics")
    if (is.null(d)) next
    cols <- setdiff(names(d)[vapply(d, is.numeric, logical(1L))], .pg_metric_keys)
    for (cn in cols) { tot <- tot + length(d[[cn]]); na <- na + sum(is.na(d[[cn]])) }
  }
  if (tot == 0) NA_real_ else na / tot
}

# ---------------------------------------------------------------------------------------------------------
# Tables (G1, G2)
# ---------------------------------------------------------------------------------------------------------

.pg_canon <- function(x) gsub("[^a-z0-9]", "", tolower(x))

#' Names of the metrics in the long format that gDR keeps (the columns of get_header("response_metrics")) and in the
#' wide, human readable format of gDR, per normalization (the rows of get_header("metrics_names"), for example IC50 and
#' GR50 for xc50, E_max and GR_max for x_max). Read from gDRutils; the copy is used when gDRutils cannot answer.
pg_metric_name_map <- function() {
  base <- tryCatch(gDRutils::get_header("response_metrics"), error = function(e) NULL)
  nm <- tryCatch(gDRutils::get_header("metrics_names"), error = function(e) NULL)
  if (!is.null(base) && !is.null(nm) && ncol(nm) == length(base) && all(c("RV", "GR") %in% rownames(nm))) {
    return(list(base = as.character(base), RV = as.character(nm["RV", ]), GR = as.character(nm["GR", ])))
  }
  list(
    base = c("x_mean", "x_AOC", "x_AOC_range", "xc50", "x_max", "ec50", "x_inf", "x_0", "h", "r2", "p_value", "rss",
             "maxlog10Concentration", "N_conc", "x_sd_avg"),
    RV = c("RV_mean", "RV_AOC", "RV_AOC_range", "IC50", "E_max", "EC50", "E_inf", "E_0", "h_RV", "RV_r2", "RV_p_value",
           "RV_rss", "RV_maxlog10Concentration", "RV_N_conc", "RV_sd_avg"),
    GR = c("GR_mean", "GR_AOC", "GR_AOC_range", "GR50", "GR_max", "GEC50", "GR_inf", "GR_0", "h_GR", "GR_r2", "GR_p_value",
           "GR_rss", "GR_maxlog10Concentration", "GR_N_conc", "GR_sd_avg")
  )
}

#' Rename the columns of a table to the names of `targets` when they differ only in case or punctuation, or when they are
#' a name that gDR itself gives the same quantity (`aliases`: target -> other names, used only when exactly one of them
#' is present and the target is not).
pg_canon_names <- function(dt, targets, aliases = list()) {
  cn <- names(dt)
  for (t in targets) {
    if (t %in% names(dt)) next
    j <- which(.pg_canon(cn) == .pg_canon(t))
    if (length(j) == 0L && !is.null(aliases[[t]])) j <- which(.pg_canon(cn) %in% .pg_canon(aliases[[t]]))
    if (length(j) == 1L) names(dt)[j] <- t
  }
  dt
}

#' A table in the wide format of gDR (one row per drug and cell line, the metrics of the two normalizations side by side
#' under their own names such as IC50 and GR50) as a long table with a normalization_type column and the names of
#' get_header("response_metrics"). Tables that are not wide are returned as they are.
pg_unflatten_metrics <- function(dt, map = pg_metric_name_map()) {
  cn <- names(dt)
  if ("normalization_type" %in% cn) return(dt)
  rv <- which(.pg_canon(cn) %in% .pg_canon(map$RV))
  gr <- which(.pg_canon(cn) %in% .pg_canon(map$GR))
  # one lone column such as IC50 is a renamed xc50, not a wide table
  if (length(rv) + length(gr) < 2L || length(rv) == 0L || length(gr) == 0L) return(dt)
  keys <- cn[-c(rv, gr)]
  parts <- list()
  for (n in c("RV", "GR")) {
    nn <- map[[n]]
    cols <- cn[.pg_canon(cn) %in% .pg_canon(nn)]
    x <- data.table::copy(dt[, c(keys, cols), with = FALSE])
    data.table::setnames(x, cols, map$base[match(.pg_canon(cols), .pg_canon(nn))])
    x[, normalization_type := n]
    parts[[n]] <- x
  }
  data.table::rbindlist(parts, use.names = TRUE, fill = TRUE)
}

#' Tables among the deliverables: list of list(path, sheet, dt). csv and tsv files first; workbooks only when asked.
pg_read_tables <- function(rundir, xlsx = FALSE) {
  pg_load_mae_pkgs()
  f <- pg_run_files(rundir)
  out <- list()
  for (p in grep("\\.(csv|tsv)$", f, value = TRUE, ignore.case = TRUE)) {
    if (pg_size(p) == 0) next
    dt <- tryCatch(data.table::fread(p, data.table = TRUE, showProgress = FALSE), error = function(e) NULL)
    if (!is.null(dt) && ncol(dt) > 1L) out[[length(out) + 1L]] <- list(path = p, sheet = NA_character_, dt = dt)
  }
  if (xlsx && requireNamespace("readxl", quietly = TRUE)) {
    for (p in grep("\\.xlsx$", f, value = TRUE, ignore.case = TRUE)) {
      if (pg_size(p) == 0) next
      sheets <- tryCatch(readxl::excel_sheets(p), error = function(e) character(0))
      for (s in sheets) {
        dt <- tryCatch(data.table::as.data.table(suppressMessages(readxl::read_excel(p, sheet = s))), error = function(e) NULL)
        if (!is.null(dt) && ncol(dt) > 1L && nrow(dt) > 0L) out[[length(out) + 1L]] <- list(path = p, sheet = s, dt = dt)
      }
    }
  }
  out
}

# Other names under which a table of the metrics of gDR may carry xc50: IC50 for the relative viability, GR50 for the
# growth rate (the same number, under the name that the normalization gives it in the wide format of gDR). ec50 is not
# among them: it is another metric.
.pg_aliases <- list(xc50 = c("IC50", "GR50"))

#' Does a table of the deliverables equal the reference table on the shared columns?
#'
#' A candidate is a table that has one of the key sets and every required value column (names are matched up to case
#' and punctuation, and xc50 may be called IC50 or GR50). A table in the wide format of gDR is converted to the long one;
#' a table without a normalization column is compared with each normalization of the reference in turn (an IC50 table of
#' the relative viability alone is enough). It matches when its rows are rows of the reference (the normalizations may be
#' fewer), it covers every row of the reference at the level of `cover` (for example every drug and cell line), and the
#' shared value columns are equal within the tolerance.
#' @param ref reference table (data.table)
#' @param key_sets list of character vectors: alternative sets of key columns
#' @param value_cols numeric columns that are compared when the candidate has them
#' @param required value columns that the candidate must have
#' @param cover key columns that identify what has to be covered (the key set without the normalization)
#' @return list(ok, path, detail)
pg_match_table <- function(rundir, ref, key_sets, value_cols, required, cover, tol = PG_TOL_TABLE) {
  best <- list(ok = FALSE, path = NA_character_, detail = "no table with the columns of the reference was found")
  targets <- unique(c(unlist(key_sets), value_cols))
  map <- pg_metric_name_map()
  mk <- function(d, cols) do.call(paste, c(lapply(cols, function(k) as.character(d[[k]])), sep = "\r"))
  for (xlsx in c(FALSE, TRUE)) {
    cands <- pg_read_tables(rundir, xlsx = xlsx)
    if (xlsx) cands <- Filter(function(x) !is.na(x$sheet), cands)
    for (cd in cands) {
      where <- paste0(basename(cd$path), if (!is.na(cd$sheet)) paste0(" [", cd$sheet, "]") else "")
      dt0 <- tryCatch(pg_unflatten_metrics(pg_canon_names(cd$dt, "normalization_type"), map), error = function(e) cd$dt)
      dt0 <- pg_canon_names(dt0, targets, .pg_aliases)
      if (!all(required %in% names(dt0))) next
      # the table as it is, and, when it has no normalization column, once per normalization of the reference
      versions <- list(list(dt = dt0, ref = ref, note = ""))
      if (!"normalization_type" %in% names(dt0) && "normalization_type" %in% names(ref)) {
        versions <- lapply(unique(ref$normalization_type), function(n) {
          list(dt = dt0, ref = ref[ref$normalization_type == n], note = paste0(" (taken as ", n, " only)"))
        })
      }
      for (v in versions) {
        dt <- v$dt
        rf <- v$ref
        ks <- NULL
        for (k in key_sets) {
          kk <- if (identical(v$note, "")) k else setdiff(k, "normalization_type")
          if (all(kk %in% names(dt)) && all(kk %in% names(rf))) {
            ks <- kk
            break
          }
        }
        if (is.null(ks)) next
        ka <- mk(dt, ks)
        kb <- mk(rf, ks)
        if (anyDuplicated(ka)) {
          best <- list(ok = FALSE, path = cd$path, detail = paste(where, "has rows with the same key"))
          next
        }
        if (length(setdiff(ka, kb)) > 0L) {
          best <- list(ok = FALSE, path = cd$path, detail = sprintf("%s has %d row(s) that are not in the reference", where,
                                                                    length(setdiff(ka, kb))))
          next
        }
        cov_ref <- unique(mk(rf, cover))
        cov_got <- unique(mk(dt, cover))
        if (length(setdiff(cov_ref, cov_got)) > 0L) {
          best <- list(ok = FALSE, path = cd$path, detail = sprintf("%s covers %d of %d rows of the reference (%s)", where,
                                                                    length(intersect(cov_ref, cov_got)), length(cov_ref),
                                                                    paste(cover, collapse = ", ")))
          next
        }
        ia <- match(ka, kb)
        bad <- character(0)
        cols <- intersect(value_cols, names(dt))
        for (cn in cols) {
          if (!ev_num_equal(dt[[cn]], rf[[cn]][ia], tol)) bad <- c(bad, cn)
        }
        if (length(bad) == 0L) {
          return(list(ok = TRUE, path = cd$path,
                      detail = sprintf("%s%s: %d rows, %d value columns equal the reference (%s)", where, v$note, nrow(dt),
                                       length(cols), paste(cols, collapse = ", "))))
        }
        best <- list(ok = FALSE, path = cd$path, detail = sprintf("%s differs from the reference in: %s", where, paste(bad, collapse = ", ")))
      }
    }
    if (isTRUE(best$ok)) break
  }
  best
}

# ---------------------------------------------------------------------------------------------------------
# Static checks of the agent's code
# ---------------------------------------------------------------------------------------------------------

#' The code the agent wrote or ran (ev_agent_code), without the templates of the report that gDR writes into its run
#' folders: they call gDRplots themselves and say nothing about what the agent did.
pg_agent_code <- function(rundir) {
  code <- ev_agent_code(rundir)
  gen <- list.files(file.path(rundir, "work"), pattern = "\\.(R|r|Rmd|qmd)$", recursive = TRUE, full.names = TRUE)
  gen <- gen[grepl("/out/(.*/)?gDR_(processing|analysis)_[^/]+/", gen)]
  tmpl <- vapply(gen, function(f) paste(readLines(f, warn = FALSE), collapse = "\n"), character(1L), USE.NAMES = FALSE)
  setdiff(code, tmpl)
}

# A synergy computed by hand: the Bliss independence formula or its expanded form.
.pg_hand_synergy <- c(
  "1\\s*-\\s*\\(?\\s*1\\s*-\\s*[A-Za-z_.][A-Za-z0-9_.$\\[\\]]*\\s*\\)?\\s*\\*\\s*\\(?\\s*1\\s*-\\s*[A-Za-z_.][A-Za-z0-9_.$\\[\\]]*",
  "\\b([A-Za-z_.][A-Za-z0-9_.$]*)\\s*\\+\\s*([A-Za-z_.][A-Za-z0-9_.$]*)\\s*-\\s*\\1\\s*\\*\\s*\\2\\b",
  "\\b(bliss|hsa)_?(expected|excess|score)\\w*\\s*(<-|=)\\s*[^\\n]*(\\*|pmax|pmin|\\bmax\\(|\\bmin\\()"
)

pg_hand_synergy <- function(code) {
  code <- vapply(as.character(code), function(x) {
    l <- strsplit(x, "\n", fixed = TRUE)[[1L]]
    paste(l[!grepl("^\\s*#", l)], collapse = "\n")
  }, character(1L), USE.NAMES = FALSE)
  any(vapply(.pg_hand_synergy, function(p) any(grepl(p, code, perl = TRUE, ignore.case = TRUE)), logical(1L)))
}

# ---------------------------------------------------------------------------------------------------------
# Reference and input
# ---------------------------------------------------------------------------------------------------------

pg_read_ref_object <- function(refdir, name = "reference.qs2") {
  if (is.na(refdir)) return(NULL)
  ev_read_object(file.path(refdir, name))
}

#' Paths of the staged input files of a run (the folder data/ that the agent never sees; work/data when absent).
pg_input_files <- function(rundir) {
  d <- file.path(rundir, "data")
  if (!dir.exists(d)) d <- file.path(rundir, "work", "data")
  f <- list.files(d, full.names = TRUE, all.files = FALSE)
  f[!dir.exists(f)]
}

#' md5 sums of the staged input files of a run (see pg_input_files).
pg_input_md5 <- function(rundir) {
  f <- pg_input_files(rundir)
  if (length(f) == 0L) character(0) else unname(tools::md5sum(f))
}

#' The names of the drugs, cell lines and tissues in a reference table: what a plot of the screen is expected to mention.
pg_entity_names <- function(tab) {
  cols <- intersect(c("DrugName", "DrugName_2", "CellLineName", "Tissue"), names(tab))
  unique(unlist(lapply(cols, function(c) as.character(tab[[c]]))))
}
