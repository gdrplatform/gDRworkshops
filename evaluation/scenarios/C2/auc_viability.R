# Area under the viability curve, written as a fit function for gDRutils::apply_fit().
#
# The function receives the averaged responses of one drug and one cell line for one normalization type
# (a data.table with the columns Concentration and x, one row per tested concentration). It returns the area
# under the response x against log10(Concentration), computed with the trapezoid rule over the tested
# concentrations and divided by the log10 range of those concentrations. The result is the mean response over
# the tested log10 dose range: close to 1 for a drug without effect, close to 0 for a drug that kills the cells
# at the lowest dose.

fit_fn <- function(dt) {
  d <- dt[is.finite(dt$Concentration) & dt$Concentration > 0 & is.finite(dt$x), ]
  d <- d[order(d$Concentration), ]
  n <- nrow(d)
  if (n < 2L) {
    return(list(auc_viability = NA_real_, n_conc = n))
  }
  lx <- log10(d$Concentration)
  area <- sum(diff(lx) * (d$x[-n] + d$x[-1L]) / 2)
  list(auc_viability = area / (lx[n] - lx[1L]), n_conc = n)
}
