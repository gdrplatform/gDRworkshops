# Download the per-drug files of Klaeger et al. (PRIDE PXD005336) and turn them into a long table.
#
# Nothing from PRIDE is stored in this repository: the files are downloaded into raw_data/
# (git-ignored) when this script runs. By default it reads the 18 drugs of the subset; set the
# environment variable KINOBEADS_FULL=true for all 281 files (about 200 MB).

library(data.table)

full <- identical(Sys.getenv("KINOBEADS_FULL"), "true")
base_url <- "https://ftp.pride.ebi.ac.uk/pride/data/archive/2017/12/PXD005336"

subset_drugs <- c(
  "AZD-7762", "Crenolanib", "Cyc-116", "Danusertib", "Dasatinib", "Dovitinib", "Gilteritinib",
  "K-252a", "KW-2449", "Lestaurtinib", "Milciclib", "OTS-167", "PF-03814735", "PF-3758309",
  "RGB-286638", "Sunitinib", "TAK-901", "XL-228"
)

if (full) {
  listing <- jsonlite::fromJSON(
    "https://www.ebi.ac.uk/pride/ws/archive/v3/projects/PXD005336/files/all"
  )
  files <- grep("_supplement_final\\.csv$", listing$fileName, value = TRUE)
} else {
  files <- paste0(subset_drugs, "_supplement_final.csv")
}

# PRIDE answers with an error page or drops the connection from time to time, so a file counts
# as downloaded only when it starts with the header of the table; failed attempts are repeated
download_drug_file <- function(f, tries = 5L) {
  dest <- file.path("raw_data", f)
  for (i in seq_len(tries)) {
    if (!file.exists(dest)) {
      try(suppressWarnings(download.file(file.path(base_url, f), dest, mode = "wb", quiet = TRUE)),
          silent = TRUE)
    }
    if (file.exists(dest) && isTRUE(startsWith(readLines(dest, n = 1L, warn = FALSE), "Drug,"))) {
      return(invisible(TRUE))
    }
    unlink(dest)
    Sys.sleep(2 * i)
  }
  stop("Could not download ", f, " from PRIDE; run the script again.")
}

dir.create("raw_data", showWarnings = FALSE)
for (f in files) {
  download_drug_file(f)
}

read_drug <- function(f) {
  dt <- fread(file.path("raw_data", f), na.strings = c("NA", ""))
  intensity_cols <- grep("^Relative Intensity ", names(dt), value = TRUE)
  numeric_cols <- c(intensity_cols, "EC50", "Correction Factor", "Apparent Kd")
  for (col in numeric_cols) {
    set(dt, j = col, value = as.numeric(dt[[col]]))
  }
  long <- melt(dt, measure.vars = intensity_cols, variable.name = "dose", value.name = "x")
  long[, dose := sub("Relative Intensity ", "", dose, fixed = TRUE)]
  long
}

all_long <- rbindlist(lapply(files, read_drug), fill = TRUE)

# the lysate variants (BT-474, Caki-1 added) are separate experiments; keep the 4 cell line mix
all_long <- all_long[Lysate == "4 cell line mix"]

# the DMSO column is the reference, not a dose
long <- all_long[dose != "DMSO"]
long[, Concentration := as.numeric(sub(" nM", "", dose, fixed = TRUE)) / 1000]

# the files list every protein of the lysate; only the curves of proteins that bind are fitted
if (full) {
  long <- long[`Target Classification` %in% c("High confidence", "Low confidence")]
} else {
  long <- long[`Target Classification` == "High confidence"]
  targets <- long[Drug %in% subset_drugs, .N, by = `Gene Name`][order(-N, `Gene Name`)][1:57, `Gene Name`]
  long <- long[Drug %in% subset_drugs & `Gene Name` %in% targets]
}

dir.create("prepared", showWarnings = FALSE)
fwrite(
  long[, .(drug = Drug, target = `Gene Name`, Concentration, x, correction_factor = `Correction Factor`,
           normalization_type = "RB", published_ec50_nM = EC50, published_kd_app_nM = `Apparent Kd`,
           confidence = `Target Classification`)],
  "prepared/long_table.csv"
)
cat("wrote prepared/long_table.csv:", uniqueN(long[, .(Drug, `Gene Name`)]), "curves of",
    uniqueN(long$Drug), "drugs\n")
