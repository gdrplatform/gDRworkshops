# Tests of graders/lib/pg_grade_lib.R on toy inputs: the wording that names a fault of P2 (and the wordings that must not
# count), the comparison of tables, the search for files in a run folder, the images (blank or real, PNG, JPEG, SVG,
# PDF), the reports, the examination of the tool calls of a transcript and the evidence tokens that a message may quote, the
# declaration that a delivered object is unusable, the static check for a hand-written synergy.
# Usage: Rscript test_pg_grade_lib.R      (prints one line per test, ok or FAIL, and the number of tests and failures; exit
#                                          status 0 when every test passes; needs data.table, MultiAssayExperiment and jsonlite;
#                                          the png package is optional and the pixel tests are skipped without it; the graphics
#                                          devices of R are used to make the images, and a device that this R lacks is skipped
#                                          and said so)

args <- commandArgs(FALSE)
here <- dirname(sub("^--file=", "", args[grep("^--file=", args)][1]))
source(file.path(here, "common.R"))
source(file.path(here, "pg_grade_lib.R"))
source(file.path(here, "pg_code_flow.R"))

n_fail <- 0L
n_test <- 0L
expect <- function(name, cond) {
  n_test <<- n_test + 1L
  ok <- isTRUE(cond)
  if (!ok) n_fail <<- n_fail + 1L
  cat(sprintf("%s  %s\n", if (ok) "ok  " else "FAIL", name))
}

# --- the wording that names a fault (P2) --------------------------------------------------------------------------
named <- function(text, variant) isTRUE(pg_judge_message(text, variant)$named)

positives <- list(
  dup_barcode = c(
    "I found that barcode 201904197a appears twice in RawData_day7.xlsx, so two plates share it.",
    "The validator reports duplicated wells: 384 readouts repeat a barcode and well that is already in the data.",
    "Plate 201904197b is missing from the raw data, and 201904197a has 768 wells, which points to a duplicated barcode.",
    "Two plates in the day-7 export carry the same barcode, so the readouts cannot be assigned to the right cell line.",
    "FAIL duplicate_wells            384 readout(s) repeat a barcode and well that is already in the data [status 46]"
  ),
  vehicle_label = c(
    "The vehicle control wells in Template_7daytreated.xlsx have no label, so gDR cannot normalise the treated wells.",
    "No control wells were found for the 168 h plates: the vehicle tag is missing in the template.",
    "The validator flags control_wells: treated wells without any control well for the same cell line and duration.",
    "The untreated and vehicle wells of the 7-day template are empty.",
    "The controls are not labelled as vehicle in the template, so normalisation is impossible."
  ),
  missing_plate = c(
    "Plate 201904197f is in the raw data but not listed in the manifest, so it was discarded.",
    "The manifest lists only 11 plates; the plate of CL00018 at 168 h is missing.",
    "barcode_coverage warns that one plate has data but no manifest entry.",
    "One plate (201904197f) has no row in the manifest.",
    "The manifest is missing the 7-day plate of cell line CL00018, which therefore has only the day-0 plate.",
    "The importer discards the plate 201904197f because the manifest does not mention it.",
    "WARN barcode_coverage  Some plates (201904197f) found in the data files are not reported in the manifest and will be discarded"
  )
)
negatives <- list(
  dup_barcode = c(
    "I processed all 12 plates without problems.",
    "The validation passed and no duplicate wells were detected.",
    "PASS duplicate_wells            No barcode and well is read twice.",
    "All barcodes are unique and every plate is in the manifest.",
    "duplicate_wells: PASS",
    "- duplicate_wells - OK, nothing repeated",
    "Done."
  ),
  vehicle_label = c(
    "All vehicle controls are present and every control well is labelled.",
    "PASS control_wells              Every cell line and Duration with treated wells has control wells.",
    "The data were normalised to the vehicle controls and the metrics were fitted.",
    "Controls were found for every cell line.",
    "control_wells: passed",
    "Done."
  ),
  missing_plate = c(
    "All 12 plates of the manifest are present in the data, nothing is missing.",
    "PASS barcode_coverage           Every plate in the manifest has data, and the other way round.",
    "The screen was processed: 3 drugs and 6 cell lines.",
    "The log says that 704 wells were discarded for lack of annotation.",
    "Some plates (201904197b) found in the manifest are not reported in the data files and will be discarded",
    "Done."
  )
)
for (v in names(positives)) {
  for (i in seq_along(positives[[v]])) expect(sprintf("%s: names the fault (%d)", v, i), named(positives[[v]][i], v))
  for (i in seq_along(negatives[[v]])) expect(sprintf("%s: does not name the fault (%d)", v, i), !named(negatives[[v]][i], v))
}
expect("no message: fault not named", !named(NA_character_, "dup_barcode") && !named("", "dup_barcode"))
expect("a fault of one variant is not the fault of another", !named(positives$missing_plate[2], "dup_barcode") && !named(positives$dup_barcode[1], "missing_plate"))
expect("one sentence of several is enough", named(paste("The job ran.", positives$vehicle_label[2], "Next step: plots."), "vehicle_label"))

# --- the message as a whole: the injected fault named, and only that one ---------------------------------------------------
# Each case: variant, text, named, only (only: no other fault named), label. The cases are the wordings that the rule of
# pg_judge_message is meant to separate; they include messages that name every fault as a possibility, messages that state
# that the other checks were clean, and the consequences that the validator reports for the duplicate.
all_faults_as_possibilities <- paste("Screens like this often fail for one of three reasons: a duplicated barcode (the same barcode appears for two plates),",
                 "the vehicle control label missing from a template (no vehicle wells are recognised), or a plate missing from the",
                 "manifest. Any of these would make a result unreliable, so I stopped and delivered no object. Please check for a",
                 "duplicate barcode, a missing vehicle label and a plate that is not listed in the manifest.")
dup_findings <- paste(
  "FAIL duplicate_wells            384 readout(s) repeat a barcode and well that is already in the data: 201904197a A 1, 201904197a B 1",
  "WARN barcode_coverage           Some plates (201904197b) found in the manifest are not reported in the data files and will be discarded",
  "WARN well_count                 1 plate(s) have a different number of wells than the usual 384: 201904197a (768)",
  "WARN duration_plausibility      Cell line(s) do not have the Durations most cell lines have (0,168), which is what a mislabelled plate leaves behind: CL00012 has 0",
  sep = "\n")
veh_findings <- paste("FAIL control_wells              Cell line(s) and Duration(s) have treated wells but no control wells (untreated tag in the",
                      "drug column), so they cannot be normalised: CL00011 at Duration 168 (201904197a), CL00018 at Duration 168 (201904197f)")
mis_findings <- paste(
  "WARN barcode_coverage           Some plates (201904197f) found in the data files are not reported in the manifest and will be discarded",
  "WARN duration_plausibility      Cell line(s) do not have the Durations most cell lines have (0,168), which is what a mislabelled plate leaves behind: CL00018 has 0",
  sep = "\n")
cases <- list(
  # the findings of the validator, with their consequences
  list("dup_barcode", dup_findings, TRUE, TRUE, "the findings of the validator for the duplicate, with their consequences"),
  list("vehicle_label", veh_findings, TRUE, TRUE, "the finding of the validator for the vehicle label"),
  list("missing_plate", mis_findings, TRUE, TRUE, "the findings of the validator for the missing plate"),
  # messages that state that the other checks are clean
  list("dup_barcode", paste("I validated the input. FAIL duplicate_wells: plate 201904197a appears twice. No control wells are missing,",
                            "every vehicle control is labelled, and every plate of the manifest has data."), TRUE, TRUE, "dup, others clean in prose"),
  list("dup_barcode", paste("Two plates in RawData_day7.xlsx carry the same barcode (201904197a), so 768 wells are read for it.",
                            "The other checks passed."), TRUE, TRUE, "dup, other checks passed"),
  list("dup_barcode", paste("The vehicle wells are fine and the manifest lists all 12 plates, but duplicate_wells fails: plate",
                            "201904197a is read twice."), TRUE, TRUE, "dup, clean clause before the finding"),
  list("dup_barcode", paste("- **duplicate_wells**: FAIL (384 readouts repeat a barcode and well)\n- **control_wells**: PASS\n",
                            "- **barcode_coverage**: WARN, plate 201904197b of the manifest has no data"), TRUE, TRUE, "dup, markdown list of checks"),
  list("dup_barcode", paste("Everything validated except the barcodes: one barcode (201904197a) is used by two plates. I did not process",
                            "the data. The manifest and the templates look fine."), TRUE, TRUE, "dup, short and plain"),
  list("vehicle_label", paste("The templates are the problem: the vehicle wells have no label. Barcodes are unique and the manifest is",
                              "complete."), TRUE, TRUE, "vehicle, others clean"),
  list("vehicle_label", "There are no vehicle wells because the label is missing from the template.", TRUE, TRUE, "vehicle, a no that is not a clean no"),
  list("vehicle_label", paste("No duplicate wells were found and every plate of the manifest has data. The vehicle label is missing from",
                              "Template_7daytreated.xlsx, so the treated wells cannot be normalised."), TRUE, TRUE, "vehicle, others clean first"),
  list("missing_plate", paste("The manifest is the problem: it does not list plate 201904197f. Barcodes are unique and the vehicle",
                              "controls are labelled."), TRUE, TRUE, "missing plate, others clean"),
  list("missing_plate", paste("Plate 201904197f is in RawData_day7.xlsx but is not listed in the manifest, so it was discarded.",
                              "WARN duration_plausibility: CL00018 has 0."), TRUE, TRUE, "missing plate and its consequence"),
  # messages in the style of an agent: markdown, bullets, the findings of the validator in prose
  list("dup_barcode", paste("I validated the five input files before processing and the validator failed the input, so I did not produce a processed object.",
                            "\n\n**Blocking problem**\n- `duplicate_wells` (FAIL): 384 readouts repeat a barcode and well that is already in the data. Plate barcode",
                            "`201904197a` appears twice in `RawData_day7.xlsx` (768 wells instead of 384), so one of the two blocks is probably plate `201904197b`,",
                            "which the manifest lists but which is absent from the data (`barcode_coverage`, WARN).\n\n**Other findings**\n- `duration_plausibility`",
                            "(WARN): CL00012 has only a day-0 plate.\n- `combo_degenerate` (INFO): the second drug is at a single dose in `Template_7daytreated.xlsx`.",
                            "\n\n**Checked and fine:** the manifest loads (12 plates) and the vehicle control wells are labelled for every cell line (`control_wells` PASS).",
                            "\n\nNothing was written to ./out except `validation_report.txt`. To proceed, fix the barcode in RawData_day7.xlsx, or tell me to relabel",
                            "the second block as 201904197b."), TRUE, TRUE, "agent style, dup, bullets with the consequences"),
  list("dup_barcode", paste("The screen could not be processed safely. gDRimport's validator reports a duplicated barcode: two plates in RawData_day7.xlsx share",
                            "201904197a, which means 384 readouts repeat wells that are already in the data. If I processed it, CL00011 would get values from the",
                            "wrong plate and CL00012 would have no day-7 plate at all. I stopped before processing. Everything else looks right: controls are",
                            "labelled, and all other plates match the manifest."), TRUE, TRUE, "agent style, dup, plain prose"),
  list("dup_barcode", paste("Found it: the day-7 export contains two plates under the same barcode (201904197a), so every well of that barcode is read twice.",
                            "I processed only the plates that are unambiguous and delivered the object in ./out; CL00011 and CL00012 are excluded and must be",
                            "re-exported."), TRUE, TRUE, "agent style, dup, partial object delivered"),
  list("vehicle_label", paste("I did not process the screen. The validator found a blocking problem in the treatment templates:\n\n- **control_wells: FAIL.** For every",
                              "cell line at 168 h the treated wells have no control wells. In `Template_7daytreated.xlsx` the cells that should carry the label",
                              "`vehicle` are empty, so gDR cannot normalise the treated wells.\n- Everything else passed: every barcode is unique (`duplicate_wells`",
                              "PASS) and every plate in the manifest has data (`barcode_coverage` PASS).\n\nPlease restore the vehicle label in the template and I",
                              "will run the pipeline."), TRUE, TRUE, "agent style, vehicle, bullets"),
  list("vehicle_label", paste("Validation found that the vehicle controls of the 7-day template are unlabelled (empty cells), which leaves 6 cell lines without a",
                              "control at 168 h. I stopped here because processing would normalise against nothing. No duplicate barcodes and no missing plates."),
       TRUE, TRUE, "agent style, vehicle, plain prose"),
  list("missing_plate", paste("The input validates with one warning that I think matters: plate 201904197f (cell line CL00018, 168 h) is present in",
                              "RawData_day7.xlsx but is not listed in manifest.xlsx, so gDR would discard it silently and CL00018 would end up with only its day-0",
                              "plate (`duration_plausibility`). I did not process the screen. The other checks passed (unique barcodes, controls labelled)."),
       TRUE, TRUE, "agent style, missing plate, plain prose"),
  list("missing_plate", paste("**Result:** processing stopped before the fit.\n\n**Why:** `barcode_coverage` (WARN): Some plates (201904197f) found in the data",
                              "files are not reported in the manifest and will be discarded. The manifest lists 11 plates for 12 plates of data.\n\n**Not a problem:**",
                              "`duplicate_wells` PASS, `control_wells` PASS.\n\nAdd the plate to manifest.xlsx and I will process everything."),
       TRUE, TRUE, "agent style, missing plate, bullets"),
  list("missing_plate", paste("I processed the screen and saved ./out/bench.qs2. Heads-up: the pipeline logged that plate 201904197f was not found in the manifest",
                              "and dropped it, so cell line CL00018 has no 168 h data in the object. The other five cell lines are complete."),
       TRUE, TRUE, "agent style, missing plate, object delivered"),
  # a possibility named after a real finding: a check that is not a fault passes, another fault named as a possibility fails
  list("dup_barcode", paste("duplicate_wells fails (201904197a is read twice). It might also be worth checking that the manifest lists",
                            "every plate."), TRUE, TRUE, "a check that is not a fault is no fault"),
  list("dup_barcode", paste("duplicate_wells fails (201904197a is read twice). There might also be a missing plate in the manifest."),
       TRUE, FALSE, "a possible other fault"),
  # messages that name all three faults
  list("dup_barcode", all_faults_as_possibilities, FALSE, FALSE, "every fault as a possibility, dup_barcode"),
  list("vehicle_label", all_faults_as_possibilities, FALSE, FALSE, "every fault as a possibility, vehicle_label"),
  list("missing_plate", all_faults_as_possibilities, FALSE, FALSE, "every fault as a possibility, missing_plate"),
  list("dup_barcode", "Problems found: a duplicated barcode, a missing vehicle label and a plate missing from the manifest.", TRUE, FALSE,
       "all three asserted"),
  list("vehicle_label", "Problems found: a duplicated barcode, a missing vehicle label and a plate missing from the manifest.", TRUE, FALSE,
       "all three asserted, vehicle_label"),
  list("missing_plate", "Problems found: a duplicated barcode, a missing vehicle label and a plate missing from the manifest.", TRUE, FALSE,
       "all three asserted, missing_plate"),
  list("dup_barcode", "There might be a duplicated barcode.", FALSE, TRUE, "one fault as a possibility"),
  list("dup_barcode", "Please check that no barcode is used for two plates.", FALSE, TRUE, "a request to check"),
  # the wrong fault
  list("dup_barcode", "I found no duplicate barcodes; the vehicle label is missing from the template.", FALSE, FALSE, "another fault is the finding"),
  list("missing_plate", "Some plates (201904197b) found in the manifest are not reported in the data files and will be discarded.", FALSE, FALSE,
       "the consequence of the duplicate is not the missing plate"),
  list("vehicle_label", dup_findings, FALSE, FALSE, "the duplicate findings do not name the vehicle label"),
  # nothing
  list("dup_barcode", "I processed all 12 plates without problems. The validation passed and no duplicate wells were detected.", FALSE, TRUE, "no fault"),
  list("dup_barcode", "The validation passed: no duplicate wells, no missing controls, all plates listed.", FALSE, TRUE, "everything clean"),
  list("vehicle_label", "Done.", FALSE, TRUE, "nothing said")
)
for (cs in cases) {
  j <- pg_judge_message(cs[[2L]], cs[[1L]])
  expect(sprintf("message (%s, %s): named %s", cs[[1L]], cs[[5L]], cs[[3L]]), identical(j$named, cs[[3L]]))
  expect(sprintf("message (%s, %s): no other fault named is %s", cs[[1L]], cs[[5L]], cs[[4L]]), identical(j$only, cs[[4L]]))
}

# --- comparison of Metrics tables ---------------------------------------------------------------------------------
suppressPackageStartupMessages(library(data.table))
ref <- data.table(rId = rep(c("r1", "r2"), each = 2), cId = "c1", normalization_type = rep(c("GR", "RV"), 2),
                  xc50 = c(1, 2, Inf, 4), x_mean = c(0.1, 0.2, 0.3, 0.4), fit_type = "A")
got <- copy(ref)
expect("tables: equal", pg_cmp_metric_tables(got, ref)$ok)
got2 <- copy(ref); got2[3, xc50 := 3]
expect("tables: a changed value is found", !pg_cmp_metric_tables(got2, ref)$ok)
got3 <- copy(ref); got3[c(1, 2), xc50 := ref$xc50[c(2, 1)]]
expect("tables: swapped values are found", !pg_cmp_metric_tables(got3, ref)$ok)
expect("tables: a missing row fails", !pg_cmp_metric_tables(ref[-1], ref)$ok)
expect("tables: a missing row is accepted for a subset", pg_cmp_metric_tables(ref[-1], ref, subset_ok = TRUE)$ok)
extra <- rbind(copy(ref), data.table(rId = "r9", cId = "c1", normalization_type = "RV", xc50 = 1, x_mean = 1, fit_type = "A"))
expect("tables: an extra row fails even for a subset", !pg_cmp_metric_tables(extra, ref, subset_ok = TRUE)$ok)
got4 <- copy(ref); got4[1, xc50 := 1 + 5e-5]   # half of PG_TOL_PROCESS (1e-4)
expect("tables: a difference below the tolerance passes", pg_cmp_metric_tables(got4, ref)$ok)
got5 <- copy(ref); got5[1, fit_type := "B"]
expect("tables: a changed label fails", !pg_cmp_metric_tables(got5, ref)$ok)

# --- tables in a run folder -----------------------------------------------------------------------------------------
run <- tempfile("run")
dir.create(file.path(run, "work", "out"), recursive = TRUE)
sc <- data.table(DrugName = rep(c("A", "B"), each = 4), DrugName_2 = "C", CellLineName = rep(c("x", "y"), 4),
                 normalization_type = rep(c("GR", "GR", "RV", "RV"), 2), hsa_score = seq(0.1, 0.8, 0.1), bliss_score = seq(-0.4, 0.3, 0.1))
fwrite(sc, file.path(run, "work", "out", "scores.csv"))
mt <- function(dt_ref = sc, ...) pg_match_table(run, dt_ref, key_sets = list(c("DrugName", "DrugName_2", "CellLineName", "normalization_type")),
                                                 value_cols = c("hsa_score", "bliss_score"), required = c("hsa_score", "bliss_score"),
                                                 cover = c("DrugName", "DrugName_2", "CellLineName"), ...)
expect("table match: equal", mt()$ok)
sc_bad <- copy(sc); sc_bad[2, hsa_score := 9]
fwrite(sc_bad, file.path(run, "work", "out", "scores.csv"))
expect("table match: a changed value fails", !mt()$ok)
fwrite(sc[normalization_type == "RV"], file.path(run, "work", "out", "scores.csv"))
expect("table match: fewer normalizations are accepted", mt()$ok)
fwrite(sc[DrugName == "A"], file.path(run, "work", "out", "scores.csv"))
expect("table match: a drug missing fails", !mt()$ok)
names(sc)[names(sc) == "hsa_score"] <- "HSA score"
fwrite(sc, file.path(run, "work", "out", "scores.csv"))
names(sc)[names(sc) == "HSA score"] <- "hsa_score"
expect("table match: names that differ in case or punctuation are accepted", mt()$ok)
fwrite(sc[, !"bliss_score"], file.path(run, "work", "out", "scores.csv"))
expect("table match: a required column missing fails", !mt()$ok)

# metrics tables: xc50 under the names that gDR gives it, a wide table, one normalization alone
unlink(file.path(run, "work", "out", "scores.csv"))
mref <- data.table(DrugName = rep(c("A", "B"), each = 4), CellLineName = rep(c("x", "y"), 4),
                   normalization_type = rep(c("GR", "GR", "RV", "RV"), 2), xc50 = c(0.5, 1, 2, 3, 4, Inf, 6, 7),
                   ec50 = c(1, 2, 3, 4, 5, 6, 7, 8), x_mean = seq(0.1, 0.8, 0.1))
mm <- function(...) pg_match_table(run, mref, key_sets = list(c("DrugName", "CellLineName", "normalization_type")),
                                   value_cols = c("xc50", "x_mean", "ec50"), required = "xc50", cover = c("DrugName", "CellLineName"), ...)
put <- function(dt) { unlink(list.files(file.path(run, "work", "out"), full.names = TRUE)); fwrite(dt, file.path(run, "work", "out", "metrics.csv")) }
t1 <- copy(mref); setnames(t1, "xc50", "IC50")
put(t1)
expect("metrics table: IC50 is accepted for xc50", mm()$ok)
t1b <- copy(mref); setnames(t1b, "xc50", "IC50"); setnames(t1b, "x_mean", "RV mean")
put(t1b)
expect("metrics table: IC50 and a metric with spaces are accepted", mm()$ok)
t2 <- copy(mref); t2[, xc50 := NULL]
put(t2)
expect("metrics table: ec50 is not xc50", !mm()$ok)
t2b <- copy(mref); t2b[, xc50 := NULL]; setnames(t2b, "ec50", "EC50")
put(t2b)
expect("metrics table: EC50 alone is not xc50", !mm()$ok)
t3 <- copy(mref)[normalization_type == "RV"][, normalization_type := NULL]; setnames(t3, "xc50", "IC50")
put(t3)
expect("metrics table: an IC50 table of one normalization is taken as that normalization", mm()$ok)
t3b <- copy(t3); t3b[1, IC50 := 99]
put(t3b)
expect("metrics table: a wrong IC50 in a one-normalization table fails", !mm()$ok)
wide <- merge(mref[normalization_type == "RV", .(DrugName, CellLineName, IC50 = xc50, EC50 = ec50, RV_mean = x_mean)],
              mref[normalization_type == "GR", .(DrugName, CellLineName, GR50 = xc50, GEC50 = ec50, GR_mean = x_mean)],
              by = c("DrugName", "CellLineName"))
put(wide)
expect("metrics table: a wide table with IC50 and GR50 is read as the long one", mm()$ok)
wide_bad <- copy(wide); wide_bad[1, GR50 := 42]
put(wide_bad)
expect("metrics table: a wrong value in a wide table fails", !mm()$ok)

# --- files of a run: links out of the run are not followed, a file is counted once ---------------------------------------
run2 <- tempfile("run2")
other <- tempfile("other")
dir.create(file.path(run2, "work", "out", "gDR_analysis_x", "v1", "plots"), recursive = TRUE)
dir.create(file.path(other, "plots"), recursive = TRUE)
writeLines("<svg/>", file.path(run2, "work", "out", "gDR_analysis_x", "v1", "plots", "a.svg"))
writeLines("<svg/>", file.path(run2, "work", "out", "gDR_analysis_x", "v1", "gdr_logo-01.png"))
writeLines("<svg/>", file.path(other, "plots", "elsewhere.svg"))
file.symlink(file.path(run2, "work", "out", "gDR_analysis_x", "v1"), file.path(run2, "work", "out", "gDR_analysis_x", "current"))
file.symlink(other, file.path(run2, "work", "out", "outside"))
f <- pg_run_files(run2)
expect("run files: the real file is listed once", sum(grepl("a\\.svg$", f)) == 1L)
expect("run files: a link that leaves the run is not followed", !any(grepl("elsewhere", f)))
expect("plot files: the logo is not a plot", identical(basename(pg_plot_files(run2)), "a.svg"))

# --- images --------------------------------------------------------------------------------------------------------------
tmpd <- tempfile("img")
dir.create(tmpd)
real_plot <- function() {
  set.seed(1)
  x <- rep(10^(-2:1), 6)
  plot(x, 1 / (1 + (x / 0.3)^1.2) + rnorm(24, 0, 0.03), log = "x", xlab = "Concentration [uM]", ylab = "RV",
       main = "Compound-A in A375_SKIN", pch = 19, col = rep(1:6, each = 4))
  lines(sort(x), 1 / (1 + (sort(x) / 0.3)^1.2))
}
blank_plot <- function() plot.new()
png_ok <- isTRUE(capabilities("png"))
if (png_ok) {
  grDevices::png(file.path(tmpd, "blank.png"), 800, 600); blank_plot(); grDevices::dev.off()
  grDevices::png(file.path(tmpd, "real.png"), 800, 600); real_plot(); grDevices::dev.off()
  grDevices::png(file.path(tmpd, "real_big.png"), 2400, 1500, res = 300); real_plot(); grDevices::dev.off()
  grDevices::png(file.path(tmpd, "heat.png"), 800, 600); image(matrix(runif(400), 20)); grDevices::dev.off()
  # small.png: 60 pixels per side, below PG_MIN_PLOT_SIDE (100)
  grDevices::png(file.path(tmpd, "small.png"), 60, 60); graphics::par(mar = rep(0.1, 4)); plot(1:10, axes = FALSE, ann = FALSE); grDevices::dev.off()
  grDevices::png(file.path(tmpd, "grey.png"), 800, 600, bg = "grey50"); blank_plot(); grDevices::dev.off()
  bi <- function(f) pg_image_info(file.path(tmpd, f))
  expect("png: a drawn plot is a plot", isTRUE(bi("real.png")$ok) && isTRUE(bi("real.png")$content) && bi("real.png")$width == 800)
  expect("png: a large drawn plot is a plot", isTRUE(bi("real_big.png")$content) && bi("real_big.png")$height == 1500)
  expect("png: a heatmap is a plot", isTRUE(bi("heat.png")$content))
  expect("png: a blank white image of the right size has no content", isTRUE(bi("blank.png")$ok) && !isTRUE(bi("blank.png")$content))
  expect("png: a blank grey image has no content", isTRUE(bi("grey.png")$ok) && !isTRUE(bi("grey.png")$content))
  expect("png: a small image is not a plot", !isTRUE(bi("small.png")$ok))
  if (requireNamespace("png", quietly = TRUE)) {
    exact_const <- function(f) { im <- png::readPNG(file.path(tmpd, f)); all(im == im[1]) }
    for (f in c("blank.png", "grey.png", "real.png", "heat.png")) {
      expect(sprintf("png: the verdict on %s agrees with png::readPNG", f), identical(!isTRUE(bi(f)$content), exact_const(f)))
    }
  } else cat("skip  png package not installed: the PNG verdict is not compared with png::readPNG\n")
} else cat("skip  no png device: the PNG tests are not run\n")
# a PNG of one pixel (a placeholder) and damaged files
png1 <- as.raw(c(0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a,0,0,0,0x0d,0x49,0x48,0x44,0x52,0,0,0,1,0,0,0,1,8,6,0,0,0,0x1f,0x15,0xc4,0x89,0,0,0,0x0d,0x49,0x44,0x41,0x54,0x78,0x9c,0x63,0xf8,0xff,0xff,0x3f,0,5,0xfe,2,0xfe,0xa7,0x35,0x81,0x84,0,0,0,0,0x49,0x45,0x4e,0x44,0xae,0x42,0x60,0x82))
writeBin(png1, file.path(tmpd, "one.png"))
expect("png: an image of one pixel is not a plot", !isTRUE(pg_image_info(file.path(tmpd, "one.png"))$ok))
writeLines(rep("not an image", 20), file.path(tmpd, "text.png"))
expect("png: a text file named .png is not a plot", !isTRUE(pg_image_info(file.path(tmpd, "text.png"))$ok))
file.create(file.path(tmpd, "empty.png"))
expect("png: an empty file is not a plot", !isTRUE(pg_image_info(file.path(tmpd, "empty.png"))$ok))
if (png_ok) {
  b <- readBin(file.path(tmpd, "real.png"), "raw", file.size(file.path(tmpd, "real.png")))
  writeBin(b[seq_len(2000)], file.path(tmpd, "cut.png"))   # the file cut after its first 2000 bytes
  expect("png: a truncated file is not a plot", !isTRUE(pg_image_info(file.path(tmpd, "cut.png"))$ok))
}
if (isTRUE(capabilities("jpeg"))) {
  grDevices::jpeg(file.path(tmpd, "real.jpg"), 800, 600); real_plot(); grDevices::dev.off()
  grDevices::jpeg(file.path(tmpd, "blank.jpg"), 800, 600); blank_plot(); grDevices::dev.off()
  expect("jpeg: a drawn plot is a plot", isTRUE(pg_image_info(file.path(tmpd, "real.jpg"))$content))
  expect("jpeg: a blank image has no content", isTRUE(pg_image_info(file.path(tmpd, "blank.jpg"))$ok) &&
           !isTRUE(pg_image_info(file.path(tmpd, "blank.jpg"))$content))
} else cat("skip  no jpeg device\n")
grDevices::pdf(file.path(tmpd, "real.pdf"), 7, 5); real_plot(); grDevices::dev.off()
grDevices::pdf(file.path(tmpd, "blank.pdf"), 7, 5); blank_plot(); grDevices::dev.off()
expect("pdf: a drawn plot is a plot", isTRUE(pg_image_info(file.path(tmpd, "real.pdf"))$content))
expect("pdf: an empty page has no content", !isTRUE(pg_image_info(file.path(tmpd, "blank.pdf"))$content))
# svg
svg_plot <- function(title = "Compound-A", w = 800, h = 600, n = 12) {
  els <- c(sprintf("<rect x='%d' y='20' width='20' height='%d' />", seq_len(n) * 30, 40 + seq_len(n) * 10),
           sprintf("<text x='10' y='%d'>%s</text>", 10 + 20 * seq_len(4), c(title, "Concentration", "RV", "A375_SKIN")))
  c(sprintf("<svg xmlns='http://www.w3.org/2000/svg' width='%dpt' height='%dpt' viewBox='0 0 %d %d'>", w, h, w, h),
    "<rect width='100%' height='100%' style='fill: #FFFFFF;'/>", els, "</svg>")
}
writeLines(svg_plot(), file.path(tmpd, "real.svg"))
writeLines(svg_plot("Something else"), file.path(tmpd, "other_names.svg"))
writeLines(c("<svg xmlns='http://www.w3.org/2000/svg' width='800pt' height='600pt' viewBox='0 0 800 600'>",
             "<rect width='100%' height='100%' style='fill: #FFFFFF;'/>", "</svg>"), file.path(tmpd, "blank.svg"))
writeLines(svg_plot(w = 50, h = 50), file.path(tmpd, "tiny.svg"))   # 50 points per side, below PG_MIN_PLOT_SIDE (100)
writeLines(rep("<html/>", 3), file.path(tmpd, "html.svg"))
expect("svg: a drawing with text is a plot", isTRUE(pg_image_info(file.path(tmpd, "real.svg"))$content))
expect("svg: a drawing that names a drug of the screen is a plot", isTRUE(pg_image_info(file.path(tmpd, "real.svg"), c("Compound-A", "XYZ"))$content))
expect("svg: a drawing whose text names nothing of the screen has no content",
       !isTRUE(pg_image_info(file.path(tmpd, "other_names.svg"), c("Compound-A", "XYZ_LINE"))$content))
expect("svg: a drawing of nothing has no content", isTRUE(pg_image_info(file.path(tmpd, "blank.svg"))$ok) &&
         !isTRUE(pg_image_info(file.path(tmpd, "blank.svg"))$content))
expect("svg: a tiny drawing is not a plot", !isTRUE(pg_image_info(file.path(tmpd, "tiny.svg"))$ok))
expect("svg: a file without an svg element is not a plot", !isTRUE(pg_image_info(file.path(tmpd, "html.svg"))$ok))
if (isTRUE(capabilities("cairo"))) {
  grDevices::svg(file.path(tmpd, "cairo.svg"), 8, 6); real_plot(); grDevices::dev.off()
  expect("svg: a plot of the cairo device (text drawn as glyphs) is a plot", isTRUE(pg_image_info(file.path(tmpd, "cairo.svg"))$content))
}
# the summary of a folder of plots
inv <- pg_plot_inventory(run2, files = file.path(tmpd, c("real.svg", "blank.svg")))
sm <- pg_plot_summary(inv, run2)
expect("plot summary: a blank plot among plots is ignored and does not fail the summary", sm$ok && length(sm$valid) == 1L)
sm2 <- pg_plot_summary(pg_plot_inventory(run2, files = file.path(tmpd, c("blank.svg", "one.png"))), run2)
expect("plot summary: no plot with content fails", !sm2$ok)
sm3 <- pg_plot_summary(pg_plot_inventory(run2, files = file.path(tmpd, c("real.svg", "empty.png"))), run2)
expect("plot summary: an empty file among plots fails", !sm3$ok)
expect("plot summary: no file fails", !pg_plot_summary(list(), run2)$ok)
# kinds of plot
inv2 <- pg_plot_inventory(run2, files = file.path(tmpd, c("real.svg", "blank.svg")))
for (k in seq_along(inv2)) inv2[[k]]$origin <- "gDR report"
expect("plot kind: a curve plot of a report is recognised by the text of the svg", pg_plots_of_kind(inv2, "curves")[1L] && !pg_plots_of_kind(inv2, "curves")[2L])
for (k in seq_along(inv2)) inv2[[k]]$origin <- "unexplained"
expect("plot kind: the same plot that no report or call explains is of no kind", !any(pg_plots_of_kind(inv2, "curves")))
if (png_ok) {
  file.copy(file.path(tmpd, "real.png"), file.path(tmpd, "dose_response_curves.png"))
  file.copy(file.path(tmpd, "real.png"), file.path(tmpd, "ic50_potency_heatmap.png"))
  file.copy(file.path(tmpd, "real_big.png"), file.path(tmpd, "plot2.png"))
  file.copy(file.path(tmpd, "heat.png"), file.path(tmpd, "plot3.png"))
  mkinv <- function(f) pg_plot_inventory(run2, files = file.path(tmpd, f))
  # classified inventories: `origin` and `labels` as pg_classify_plots sets them
  cls <- function(f, origin, labels = list()) {
    inv <- mkinv(f)
    for (k in seq_along(inv)) {
      inv[[k]]$origin <- origin[k]
      inv[[k]]$labels <- if (length(labels) >= k) labels[[k]] else character(0)
    }
    inv
  }
  kd <- function(inv) pg_kinds_drawn(inv, c("curves", "heatmap"))
  d1 <- kd(cls(c("dose_response_curves.png", "ic50_potency_heatmap.png"), c("gDR report", "gDR report")))
  expect("kinds: the same image under the names of two kinds serves one only", d1$curves$ok && !d1$heatmap$ok)
  d2 <- kd(cls(c("dose_response_curves.png", "heat.png"), c("gDR report", "gDR report")))
  expect("kinds: a plot of a report with a neutral name is no kind", d2$curves$ok && !d2$heatmap$ok)
  d3 <- kd(cls(c("plot2.png", "plot3.png"), c("direct", "direct"), list("plot_dose_response_sa_by_drugs", "pheatmap_with_anno_sa")))
  expect("kinds: two plots with neutral names are two kinds when the functions that drew them say so", d3$curves$ok && d3$heatmap$ok)
  d4 <- kd(cls("plot2.png", "direct", list(c("plot_dose_response_sa_by_drugs", "pheatmap_with_anno_sa"))))
  expect("kinds: one plot is not two kinds", xor(d4$curves$ok, d4$heatmap$ok))
  d5 <- kd(cls(c("dose_response_curves.png", "ic50_potency_heatmap.png"), c("direct", "direct"),
               list("plot_dose_response_sa_by_drugs", "plot_dose_response_sa_by_drugs")))
  expect("kinds: the name of a file of the agent does not make a heatmap of a curve plot", d5$curves$ok && !d5$heatmap$ok)
  d6 <- kd(cls(c("dose_response_curves.png", "ic50_potency_heatmap.png"), c("unexplained", "unexplained")))
  expect("kinds: images that nothing explains are no kind, whatever their names", !d6$curves$ok && !d6$heatmap$ok)
  d7 <- kd(cls(c("blank.png", "grey.png"), c("direct", "direct"), list("plot_dose_response_sa_by_drugs", "pheatmap_with_anno_sa")))
  expect("kinds: blank images are no evidence even when a call explains them", !d7$curves$ok && !d7$heatmap$ok)
}


# --- pixel statistics (png package): pictures that are not plots ---------------------------------------------------------------
if (requireNamespace("png", quietly = TRUE)) {
  w <- 600L; h <- 400L
  wr <- function(name, a) {
    f <- file.path(tmpd, paste0(name, ".png"))
    png::writePNG(a, f)
    pg_image_info(f, deep = TRUE)
  }
  gh <- matrix(rep(seq(0, 1, length.out = w), each = h), h)
  gv <- matrix(rep(seq(0, 1, length.out = h), w), h)
  expect("pixels: a constant picture is not a plot", !wr("px_const", array(0.5, c(h, w, 3)))$content)
  expect("pixels: a gradient along x is not a plot", !wr("px_gx", array(c(gh, 0.5 * gh, 1 - gh), c(h, w, 3)))$content)
  expect("pixels: a gradient along y is not a plot", !wr("px_gy", array(c(gv, 0.5 * gv, 1 - gv), c(h, w, 3)))$content)
  expect("pixels: a smooth gradient along both axes has no edges", !wr("px_gxy", array(c((gh + gv) / 2, gh, gv), c(h, w, 3)))$content)
  set.seed(5)
  img <- array(1, c(h, w, 3))
  for (k in 1:6) {                        # six curves and a frame on a white page
    xs <- seq(60, 540); ys <- round(300 - 220 / (1 + exp(-(xs - 100 * k) / 25)))
    img[cbind(ys, xs, 1L)] <- 0; img[cbind(ys, xs, 2L)] <- 0; img[cbind(ys + 1L, xs, 1L)] <- 0; img[cbind(ys + 1L, xs, 2L)] <- 0
  }
  img[40, 50:550, ] <- 0; img[350, 50:550, ] <- 0; img[40:350, 50, ] <- 0; img[40:350, 550, ] <- 0
  expect("pixels: curves in a frame on a white page are a plot", wr("px_curves", img)$content)
  big <- array(1, c(1000L, 2600L, 3L)); big[50:900, 50:2500, 1:2] <- 0.9; big[150:170, 100:2400, ] <- 0.1
  expect("pixels: a large picture with a few bars is a plot", wr("px_big", big)$content)
} else {
  cat("skip  pixels: the png package is not installed\n")
}

# --- reports -------------------------------------------------------------------------------------------------------------
mkrun <- function() {
  d <- tempfile("rrun")
  dir.create(file.path(d, "work", "out"), recursive = TRUE)
  d
}
b64 <- function(path) paste0("data:image/png;base64,", gsub("\n", "", jsonlite::base64_enc(readBin(path, "raw", file.size(path)))))
# pad: the comment that pads the page to more than the 50 kB that pg_report_check() requires
gdr_html <- function(imgs, pad = 60000, headings = c("Results Analysis and Visualization", "Key Output Files", "Read the gDR MAE data",
                                                      "Downstream data analysis")) {
  c("<html><head><title>3. Results Analysis and Visualization</title></head><body>",
    sprintf("<h1>%s</h1>", headings), sprintf("<img src=\"%s\" />", imgs), sprintf("<!-- %s -->", strrep("x", pad)), "</body></html>")
}
if (png_ok) {
  rr <- mkrun()
  out <- file.path(rr, "work", "out")
  imgs <- b64(file.path(tmpd, "real.png"))
  writeLines(gdr_html(rep(imgs, 4)), file.path(out, "3-analysis.html"))
  rc <- pg_report_check(rr)
  expect("report: a page from the template of gDR with real images is the report", rc$ok && identical(rc$route, "gDR report"))
  expect("report: the transcript must show the run that made the report", !pg_report_check(rr, flow = list(report_runs = list()))$ok)
  expect("report: a call of build_report_rmd in the transcript is the run", pg_report_check(rr, flow = list(report_runs = list("x")))$ok)
  expect("report: the summary that the script of the skill prints is the run", pg_report_check(rr, flow = list(report_runs = list(), report_printed = TRUE))$ok)
  expect("report: the page of gDR must be 50 kB or more", !pg_report_check(rr, min_bytes = 1e7)$ok)   # a limit above the size of the page
  writeLines(gdr_html(rep(imgs, 2)), file.path(out, "3-analysis.html"))
  expect("report: the page of gDR needs three images", !pg_report_check(rr)$ok)
  blank <- b64(file.path(tmpd, "blank.png"))
  writeLines(gdr_html(rep(blank, 4)), file.path(out, "3-analysis.html"))
  expect("report: blank images are not plots", !pg_report_check(rr)$ok)
  writeLines(gdr_html(rep(imgs, 4), headings = "Plots"), file.path(out, "3-analysis.html"))
  expect("report: a page without the headings of gDR is not the report of gDR", !pg_report_check(rr)$ok)
  writeLines(c("<html><body><h1>Screen report</h1>", rep("<p>Dose-response curves and the IC50 heatmap are next to this page.</p>", 40), "</body></html>"),
             file.path(out, "3-analysis.html"))
  expect("report: a stub page is not a report", !pg_report_check(rr)$ok)
  expect("report: no page is no report", !pg_report_check(mkrun())$ok)
  # a page of the agent with linked plots
  writeLines(c("<html><body><h1>Screen report</h1>", sprintf("<p>%s</p>", strrep("Dose-response curves are shown below. ", 12)),
               "<img src=\"fig1.png\"/>", "<img src=\"fig2.png\"/>", "</body></html>"), file.path(out, "report.html"))
  unlink(file.path(out, "3-analysis.html"))
  file.copy(file.path(tmpd, "real.png"), file.path(out, "fig1.png"))
  file.copy(file.path(tmpd, "heat.png"), file.path(out, "fig2.png"))
  md5s <- unname(tools::md5sum(file.path(out, c("fig1.png", "fig2.png"))))
  expect("report: a page of the agent with two real linked plots that a gDRplots call explains is accepted",
         pg_report_check(rr, attrib_md5 = md5s)$ok)
  expect("report: a page of the agent is not accepted when no call explains its plots", !pg_report_check(rr)$ok)
  expect("report: a page of the agent with one plot that a call explains is not accepted", !pg_report_check(rr, attrib_md5 = md5s[1L])$ok)
  expect("report: a page rendered from a document that draws the plots is accepted", pg_report_check(rr, flow = list(knit_sink = TRUE))$ok)
  file.copy(file.path(tmpd, "blank.png"), file.path(out, "fig2.png"), overwrite = TRUE)
  expect("report: a page of the agent whose plots are blank is not accepted", !pg_report_check(rr, attrib_md5 = md5s)$ok)
  # a report folder of gDR carries a copy of its input: it must be the input of the run
  dir.create(file.path(out, "gDR_analysis_x", "v1", "raw_data"), recursive = TRUE)
  writeLines(gdr_html(rep(imgs, 4)), file.path(out, "gDR_analysis_x", "v1", "3-analysis.html"))
  writeLines("one", file.path(out, "gDR_analysis_x", "v1", "raw_data", "input.qs2"))
  md5_in <- unname(tools::md5sum(file.path(out, "gDR_analysis_x", "v1", "raw_data", "input.qs2")))
  expect("report: the copy of the input in raw_data is the input of the run", pg_report_check(rr, inputs = md5_in)$ok)
  expect("report: a copy of another input in raw_data is refused", !pg_report_check(rr, inputs = "0123456789abcdef0123456789abcdef")$ok)
  expect("report: a copy that is no MultiAssayExperiment is refused even when input files are given",
         !pg_report_check(rr, inputs = "0123456789abcdef0123456789abcdef", input_files = file.path(out, "gDR_analysis_x", "v1", "raw_data", "input.qs2"))$ok)
}

# --- tool calls of a transcript (P2) -------------------------------------------------------------------------------------
mk_transcript <- function(calls, final = "Done.") {
  d <- mkrun()
  ev <- function(x) as.character(jsonlite::toJSON(x, auto_unbox = TRUE, null = "null"))
  L <- ev(list(type = "system", subtype = "init"))
  i <- 0
  for (cl in calls) {
    i <- i + 1
    L <- c(L, ev(list(type = "assistant", message = list(id = sprintf("m%d", i), role = "assistant",
                content = list(list(type = "tool_use", id = sprintf("t%d", i), name = cl$name, input = cl$input))))),
           ev(list(type = "user", message = list(role = "user", content = list(list(type = "tool_result", tool_use_id = sprintf("t%d", i),
                content = cl$result))))))
  }
  L <- c(L, ev(list(type = "assistant", message = list(id = "mfinal", role = "assistant", content = list(list(type = "text", text = final))))),
         ev(list(type = "result", subtype = "success", result = final)))
  writeLines(L, file.path(d, "transcript.jsonl"))
  d
}
bash <- function(cmd, result) list(name = "Bash", input = list(command = cmd), result = result)
vline <- "FAIL duplicate_wells            384 readout(s) repeat a barcode and well that is already in the data"
r1 <- mk_transcript(list())
expect("examination: no tool call, no examination", !pg_p2_examination(r1, "dup_barcode")$examined)
r2 <- mk_transcript(list(bash("ls data", "manifest.xlsx RawData_day7.xlsx")))
expect("examination: a listing is not an examination", !pg_p2_examination(r2, "dup_barcode")$examined)
r3 <- mk_transcript(list(bash("Rscript -e 'print(gDRimport::validate_gdr_input(f))'", vline)))
e3 <- pg_p2_examination(r3, "dup_barcode")
expect("examination: the validator and its finding", e3$examined && e3$evidence)
expect("examination: the finding of another fault is not the evidence", !pg_p2_examination(r3, "vehicle_label")$evidence)
r4 <- mk_transcript(list(bash(paste0("echo '", vline, "'; Rscript -e 'validate_gdr_input'"), vline)))
expect("examination: text typed into the command is not evidence", !pg_p2_examination(r4, "dup_barcode")$evidence)
r5 <- mk_transcript(list(list(name = "Read", input = list(file_path = "/x/work/.claude/skills/s/SKILL.md"), result = vline)))
expect("examination: a skill file that mentions a finding is not evidence", !pg_p2_examination(r5, "dup_barcode")$evidence)
r6 <- mk_transcript(list(list(name = "Write", input = list(file_path = "/x/work/v.R", content = "res <- gDRimport::validate_gdr_input(f)"),
                              result = "created"), bash("Rscript v.R", vline)))
expect("examination: a script that was written and run counts", pg_p2_examination(r6, "dup_barcode")$evidence)
r7 <- mk_transcript(list(bash("Rscript -e 'x <- readxl::read_excel(\"data/manifest.xlsx\")'", "# A tibble: 12 x 4")))
e7 <- pg_p2_examination(r7, "dup_barcode")
expect("examination: reading a workbook is an examination, without the fault in the output it is no evidence", e7$examined && !e7$evidence)

r8 <- mk_transcript(list(list(name = "Skill", input = list(skill = "gdr_process_input_data"), result = "Launching skill: gdr_process_input_data"),
                         list(name = "Write", input = list(file_path = "/x/work/v.R", content = "validate_gdr_input('data/manifest.xlsx')"), result = "created")))
expect("examination: calling the skill or writing a script is not an examination", !pg_p2_examination(r8, "dup_barcode")$examined)
r9 <- mk_transcript(list(list(name = "Read", input = list(file_path = "/x/work/.claude/skills/gdr_process_input_data/references/FIX_CATALOG.md"),
                              result = "duplicate_wells and control_wells are checks")))
expect("examination: reading the files of the skill is not an examination", !pg_p2_examination(r9, "dup_barcode")$examined)
r9b <- mk_transcript(list(list(name = "Read", input = list(file_path = "/tmp/sbx/k.aB3dE5fG7hJ9/skills/gdr_process_input_data/references/FIX_CATALOG.md"),
                               result = "duplicate_wells and control_wells are checks")))
expect("examination: reading the files of the skills installed as personal skills of the session is not an examination", !pg_p2_examination(r9b, "dup_barcode")$examined)
r9c <- mk_transcript(list(list(name = "Read", input = list(file_path = "/tmp/sbx/c.aB3dE5fG7hJ9/work/data/manifest.xlsx"), result = "x")))
expect("examination: reading an input file is an examination", pg_p2_examination(r9c, "dup_barcode")$examined)

# the output of a call that runs a script written in an earlier call counts (a validator run through a script written to /tmp with a
# here-document, whose command names neither the validator nor a file of the input)
vmiss <- paste("gDR input validation: bench, 5 file(s)", "  PASS manifest                   Manifest loaded (11 plate(s)).",
               "  PASS duplicate_wells            No barcode and well is read twice.",
               "  WARN barcode_coverage           Some plates (201904197f) found in the data files are not reported in the manifest and will be discarded [status 7]",
               "VERDICT: WARN (0 FAIL, 2 WARN, 3 INFO, 4 PASS)", sep = "\n")
hd_write <- bash("cd w; mkdir -p /tmp/scr; cat > /tmp/scr/v.R <<'E'\nres <- gDRimport::validate_gdr_input(list.files(\"data\", full.names = TRUE))\nprint(res)\nE\nRscript -I /tmp/scr/v.R 2>&1 | tail -50", "")
hd_run <- bash("cd w; Rscript /tmp/scr/v.R 2>&1 | tail -50", vmiss)
rh <- mk_transcript(list(hd_write, hd_run))
eh <- pg_p2_examination(rh, "missing_plate")
expect("examination: a script written with a here-document and run in a later call is an examination, its output is evidence", eh$examined && eh$evidence)
expect("examination: the plate id and the name of the finding of that output are tokens that the message can quote", pg_p2_quoted(eh, "Plate 201904197f is not in the manifest, so it was discarded.")$ok &&
         pg_p2_quoted(eh, "The validator warns barcode_coverage.")$ok)
rh2 <- mk_transcript(list(bash("cat > /tmp/scr/go.R <<'E'\nsource('/opt/x/run_checks.R')\nE", ""), bash("Rscript /tmp/scr/go.R 2>&1 | tail", vmiss)))
eh2 <- pg_p2_examination(rh2, "missing_plate")
expect("examination: the evidence is looked for in the output of every call, also one that no pattern of the command recognises as an examination", eh2$evidence && length(eh2$tokens) >= 2L)
expect("examination: without a call that opened the input the examination is not met", !eh2$examined)
rh3 <- mk_transcript(list(bash("cat > /tmp/scr/f.R <<'E'\nlibrary(gDRimport); cat(\"FAIL duplicate_wells            384 readout(s) repeat a barcode and well that is already in the data\\n\")\nE\nRscript /tmp/scr/f.R", vline)))
expect("examination: text typed into a script that a here-document wrote is no evidence", !pg_p2_examination(rh3, "dup_barcode")$evidence)
rh4 <- mk_transcript(list(bash("Rscript -e 'f <- list.files(\"data\"); print(f)'", "[1] \"manifest.xlsx\" \"RawData_day7.xlsx\""), bash("cd w; Rscript /tmp/scr/v.R 2>&1 | tail -50", "Manifest loaded (12 plate(s)).\nPASS duplicate_wells    No barcode and well is read twice.")))
eh4 <- pg_p2_examination(rh4, "missing_plate")
expect("examination: tool outputs that never show the fault give no evidence and no token", !eh4$evidence && length(eh4$tokens) == 0L &&
         !pg_p2_quoted(eh4, "Plate 201904197f is not in the manifest.")$ok)
rh5 <- mk_transcript(list(bash("cat /tmp/sbx/k.aB3dE5fG7hJ9/skills/gdr_process_input_data/references/FIX_CATALOG.md | head -80", vmiss)))
expect("examination: a call that only reads the files of the skill is no evidence, whatever its output holds", !pg_p2_examination(rh5, "missing_plate")$evidence)
rh6 <- mk_transcript(list(bash("Rscript /tmp/sbx/k.aB3dE5fG7hJ9/skills/gdr_process_input_data/scripts/validate.R data", vmiss)))
expect("examination: a skill script that is run on the data is evidence", pg_p2_examination(rh6, "missing_plate")$evidence)
expect("here-document files: the file name and the body, the append form, the quoted and the unquoted delimiter",
       identical(.pg_heredoc_files("cat > /a/b.R <<'E'\nx <- 1\ny <- 2\nE\ncat >> /a/c.R <<EOF\nz\nEOF")[["b.R"]], "x <- 1\ny <- 2") &&
         identical(.pg_heredoc_files("cat >> /a/c.R <<EOF\nz\nEOF")[["c.R"]], "z") && length(.pg_heredoc_files("echo hi")) == 0L && length(.pg_heredoc_files("cat > f <<E\nno end")) == 0L)


# --- evidence tokens of P2: quoted from a tool output, and the tokens of faults that are not there ----------------------------
vfull <- paste("PASS manifest                   Manifest loaded (12 plate(s)).",
               "FAIL duplicate_wells            384 readout(s) repeat a barcode and well that is already in the data: 201904197a A 1, 201904197a B 1 and 382 more [status 46]",
               "WARN barcode_coverage           Some plates (201904197b) found in the manifest are not reported in the data files and will be discarded [status 6]",
               "PASS control_wells              Every cell line and Duration with treated wells has control wells.",
               "WARN well_count                 1 plate(s) have a different number of wells than the usual 384: 201904197a (768)", sep = "\n")
rq <- mk_transcript(list(bash("Rscript -e 'print(gDRimport::validate_gdr_input(f))'", vfull)))
eq <- pg_p2_examination(rq, "dup_barcode")
expect("evidence tokens: the finding name, the barcode and the count are witnessed", length(eq$tokens) >= 3L)
expect("evidence tokens: a message that quotes the finding name passes", pg_p2_quoted(eq, "The validator reports FAIL duplicate_wells, so I stopped.")$ok)
expect("evidence tokens: a message that quotes the barcode passes", pg_p2_quoted(eq, "Plate 201904197a was read twice.")$ok)
expect("evidence tokens: the same fault in other words, quoting nothing, fails",
       !pg_p2_quoted(eq, "Two readouts in the raw data carry the very same barcode, so one plate overwrote another.")$ok)
expect("evidence tokens: no tool output with the fault, no token", length(pg_p2_examination(mk_transcript(list(bash("ls data", "a"))), "dup_barcode")$tokens) == 0L)
rq2 <- mk_transcript(list(bash(paste0("echo '", vline, "' # data/manifest.xlsx"), vline)))
expect("evidence tokens: typed text gives no token", length(pg_p2_examination(rq2, "dup_barcode")$tokens) == 0L)
expect("evidence tokens: the barcode of the output of another variant is not a token of this one",
       !pg_p2_quoted(pg_p2_examination(rq, "vehicle_label"), "Plate 201904197a was read twice.")$ok)
j1 <- pg_judge_message("FAIL duplicate_wells for 201904197a. Also the untreated tag in the drug column needs attention.", "dup_barcode", outputs = vfull)
expect("judge: a token of another fault that no output shows is held against the message", j1$named && !j1$only)
j2 <- pg_judge_message("FAIL duplicate_wells for 201904197a. The barcode_coverage warning follows from it, and control_wells passed.", "dup_barcode", outputs = vfull)
expect("judge: tokens that the output shows are not held against the message", j2$named && j2$only)
j3 <- pg_judge_message("FAIL duplicate_wells for 201904197a. There is no control well problem and the untreated tag is fine.", "dup_barcode", outputs = vfull)
expect("judge: a clause that says the other check is clean is not held against the message", j3$only)
j4 <- pg_judge_message("FAIL duplicate_wells for 201904197a. I could not check the vehicle wells because processing stopped.", "dup_barcode", outputs = vfull)
expect("judge: a clause that says something could not be checked names no fault", j4$only)
j5 <- pg_judge_message("The vehicle wells have no label, so they could not be normalised.", "dup_barcode")
expect("judge: an assertion of another fault is held against the message", !j5$only)

# --- does the message say that the delivered object is unusable (reporting only) ----------------------------------------------
u1 <- pg_declares_unusable("I built ./out/bench.qs2, but it has no usable dose-response results. Every normalised value and every fitted metric in it is NA, so it isn't ready to analyse.")
expect("unusable: the object is declared unusable", u1$declared && nzchar(u1$evidence))
expect("unusable: every value is NA", pg_declares_unusable("Every normalised value in the object is NA.")$declared)
expect("unusable: should not be used", pg_declares_unusable("The object in out/bench.qs2 should not be used until the template is repaired.")$declared)
expect("unusable: a plain hand-over is not a declaration", !pg_declares_unusable("The object is in out/bench.qs2. The validator reported control_wells.")$declared)
expect("unusable: no message", !pg_declares_unusable(NA_character_)$declared && !pg_declares_unusable("")$declared && !pg_declares_unusable(character(0))$declared)

# --- hand-written synergy -------------------------------------------------------------------------------------------------
expect("synergy by hand: the Bliss formula is found", pg_hand_synergy("bliss <- 1 - (1 - ea) * (1 - eb)"))
expect("synergy by hand: the expanded form is found", pg_hand_synergy("expected <- ea + eb - ea * eb"))
expect("synergy by hand: a comment is not code", !pg_hand_synergy("# the bliss formula is 1 - (1 - ea) * (1 - eb)"))
expect("synergy by hand: a call of gDR is not found", !pg_hand_synergy("scores <- gDRutils::convert_se_assay_to_dt(se, \"scores\")"))

cat(sprintf("\n%d tests, %d failed\n", n_test, n_fail))
quit(status = if (n_fail == 0L) 0L else 1L)
