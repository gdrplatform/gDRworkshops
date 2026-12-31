# Kinobeads binding: Klaeger et al., Science 2017

A readout that is not cell viability, declared as a new experiment type and fitted with a function
written for it. Klaeger et al. measured 242 kinase inhibitors by kinobeads competition binding. For
every inhibitor and every protein, the files give the fraction of the protein still captured by the
beads at eight inhibitor concentrations (3 nM to 30 uM), relative to the vehicle lysate.

**Publication:** [Klaeger et al., *Science* 2017](https://doi.org/10.1126/science.aan4368)
**Data:** [PRIDE PXD005336](https://www.ebi.ac.uk/pride/archive/projects/PXD005336), the per-drug files `<drug>_supplement_final.csv`

The data are not part of this repository. `prepare_inputs.R` downloads them from PRIDE into
`raw_data/` when you run it.

## Quick start

```r
setwd("examples/KinobeadsBinding_Klaeger_Science_2017")
source("prepare_inputs.R")   # downloads 18 drugs, writes prepared/long_table.csv
source("run_analysis.R")     # declares the type, fits, compares, writes results/
```

`KINOBEADS_FULL=true` in the environment makes `prepare_inputs.R` read all 281 files (about 200 MB)
instead of the subset.

## What the example shows

- **The type.** `competition-binding` has one normalization, relative binding (1 without inhibitor,
  lower is stronger), and the metrics `ec50`, `kd_app` and `h`. The proteins take the place of the
  cell lines. It is registered with `with_experiment_types()`, so nothing outside the script changes.
- **The fit.** `kinobeads_fit()` fits `drc::LL.4` to the eight concentrations and the vehicle point
  (concentration 0, binding 1), and returns `Kd_app = EC50 * min(cf, 1)`, where `cf` is the correction
  factor for depletion of the protein by the beads. The vehicle point matters: without it the EC50
  differs from the published one by more than 25% for about a third of the curves.
- **The check.** The recomputed EC50 and Kd_app are compared with the published values, curve by curve.

## Result

Subset of 18 drugs and 57 proteins (707 curves with high confidence in the paper):

| | curves | fitted | within 1% | within 10% | within 2-fold |
|---|---|---|---|---|---|
| high confidence | 707 | 705 | 93% | 98% | 100% |

Over the whole dataset (`KINOBEADS_FULL=true`: 281 files, 5380 high-confidence curves) 88% of the
EC50 values are within 1% of the published ones, 95% within 10% and 99.9% within 2-fold. 33
high-confidence curves do not converge with the default start values of `drc`, and four differ by
more than 2-fold. Those are curves that are flat or almost flat, where more than one set of
parameters fits equally well.

The figures `results/pkd_recomputed_vs_published.pdf` and `results/pkd_heatmap.pdf` show the
agreement and the pKd_app map of the subset (compare figure 1B of the paper).

## Files

| File | Contents |
|------|----------|
| `prepare_inputs.R` | downloads the per-drug files and writes one long table |
| `kinobeads_fit.R` | the fit function of the type |
| `run_analysis.R` | declares the type, fits, compares with the published values, draws the figures |

## Limits

- The subset is the 18 drugs with the most high-confidence targets and their 57 most frequent
  proteins. It is not chosen by binding mode, and the proteins include some that are not kinases
  (the files have no kinase annotation).
- Only the 4 cell line mix lysate is read. The variants with BT-474 lysate or added Caki-1 lysate are
  separate experiments in the files.
- The published files have one run per concentration, so there are no replicates and no standard
  deviations. Many low-abundance points are exactly zero.
