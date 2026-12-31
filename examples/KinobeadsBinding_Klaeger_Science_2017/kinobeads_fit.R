# Fit function of the competition-binding type.
# It gets one slice of the Averaged assay: the concentration in uM in Concentration, the relative
# binding in x and the correction factor of the protein in correction_factor. The vehicle (DMSO) is
# the reference of the normalization, so it enters the fit as the point (0, 1), as in the published fits.
kinobeads_fit <- function(dt) {
  conc <- c(0, dt$Concentration)
  x <- c(1, dt$x)
  fit <- tryCatch(
    suppressWarnings(drc::drm(x ~ conc, fct = drc::LL.4(names = c("h", "x_inf", "x_0", "ec50")),
                              control = drc::drmc(noMessage = TRUE, errorm = FALSE))),
    error = function(e) NULL
  )
  failed <- list(ec50 = NA_real_, kd_app = NA_real_, h = NA_real_, x_inf = NA_real_, x_0 = NA_real_)
  if (is.null(fit) || !inherits(fit, "drc")) {
    return(failed)
  }
  p <- stats::coef(fit)
  ec50 <- unname(p["ec50:(Intercept)"])
  # published: Kd_app = EC50 * min(cf, 1), cf being the depletion correction of the protein
  list(ec50 = ec50, kd_app = ec50 * min(dt$correction_factor[[1]], 1), h = unname(p["h:(Intercept)"]),
       x_inf = unname(p["x_inf:(Intercept)"]), x_0 = unname(p["x_0:(Intercept)"]))
}
