# Kinobeads competition binding (Klaeger et al., Science 2017) as a new experiment type in gDR.
#
# Run prepare_inputs.R first. The script declares the type, fits every curve with kinobeads_fit() and
# compares the recomputed EC50 and Kd_app with the published values.

library(data.table)
library(gDRutils)
library(ggplot2)

source("kinobeads_fit.R")

dt <- fread("prepared/long_table.csv")
published <- unique(dt[, .(drug, target, published_ec50_nM, published_kd_app_nM, confidence)])
fit_input <- dt[, .(drug, target, Concentration, x, correction_factor, normalization_type)]

se <- convert_dt_to_se(fit_input, "drug", "target", "Averaged")

with_experiment_types({
  register_fit_profile(
    "competition-binding",
    slicing_cols = "normalization_type", slicing_values = "RB", input_assay = "Averaged"
  )
  register_experiment_type(
    name = "competition-binding", key = "cb",
    nested_roles = "concentration",
    assays = list(averaged = "Averaged", metrics = "Metrics"),
    fit_profiles = "competition-binding",
    required_metadata = character(0),
    normalizations = list(
      list(id = "RB", label = "Relative binding (fraction of vehicle)",
           description = "Protein captured by the beads relative to the vehicle lysate: 1 without inhibitor",
           direction = "lower_is_stronger", unit = "dimensionless")
    ),
    metrics = list(
      list(name = "ec50", label = "EC50", better = "lower"),
      list(name = "kd_app", label = "Apparent Kd", better = "lower"),
      list(name = "h", label = "Hill coefficient")
    ),
    description = "Compounds x proteins, relative binding over a dilution series"
  )
  se_fit <- apply_fit(se, kinobeads_fit, "competition-binding",
                      output_assay = "Metrics", fit_source = "drc")
  validate_SE(se_fit, data_type = "competition-binding")
  fits <- convert_se_assay_to_dt(se_fit, "Metrics")
})

setnames(fits, c("rId", "cId"), c("drug", "target"))
cmp <- merge(fits[, .(drug, target, ec50_nM = ec50 * 1000, kd_app_nM = kd_app * 1000)],
             published, by = c("drug", "target"))
cmp[, ratio_ec50 := ec50_nM / published_ec50_nM]

within <- function(ratio, fold) mean(abs(log10(ratio)) < log10(fold), na.rm = TRUE)
agreement <- cmp[, .(curves = .N, fitted = sum(is.finite(ratio_ec50)),
                     within_1pct = within(ratio_ec50, 1.01), within_10pct = within(ratio_ec50, 1.1),
                     within_2fold = within(ratio_ec50, 2)), by = confidence]
print(agreement)

dir.create("results", showWarnings = FALSE)
fwrite(cmp, "results/recomputed_vs_published.csv")
fwrite(agreement, "results/agreement.csv")

# Kd_app as pKd (-log10 of the molar Kd), the scale of the heatmap of figure 1B of the paper
cmp[, `:=`(pkd_recomputed = 9 - log10(kd_app_nM), pkd_published = 9 - log10(published_kd_app_nM))]

scatter <- ggplot(cmp, aes(pkd_published, pkd_recomputed)) +
  geom_abline(colour = "grey60") +
  geom_point(alpha = 0.6) +
  coord_equal() +
  labs(x = "published pKd_app", y = "recomputed pKd_app") +
  theme_bw()
ggsave("results/pkd_recomputed_vs_published.pdf", scatter, width = 5, height = 5)

heat <- melt(cmp[, .(drug, target, recomputed = pkd_recomputed, published = pkd_published)],
             id.vars = c("drug", "target"), variable.name = "source", value.name = "pkd")
heatmap <- ggplot(heat, aes(target, drug, fill = pkd)) +
  geom_tile() +
  facet_wrap(~source, ncol = 1) +
  scale_fill_viridis_c(na.value = "grey90") +
  labs(x = NULL, y = NULL, fill = "pKd_app") +
  theme_bw() +
  theme(axis.text.x = element_text(angle = 90, hjust = 1, vjust = 0.5, size = 6))
ggsave("results/pkd_heatmap.pdf", heatmap, width = 12, height = 8)
