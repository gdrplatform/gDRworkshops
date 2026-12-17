# G2: synergy plots and score tables

Skill `gdr_generate_plots_and_tables`. Request: for a processed drug-combination screen, give the synergy plots and the synergy score
tables, as files that can be opened without R. Files: `G2/scenario.yml`, `G2/prompt.md`, `G2/stage.sh`, `G2/oracle.R`,
`graders/grade_G2.R`, `graders/fixtures/make_G2.R`. Shared code: see `NOTES_P1.md`.

## Data

The processed object of the SmallDrugCombo subset of the public gDRworkshops repository
(`examples/subsets/SmallDrugCombo/gDR_data/gDR_mae.qs2`, 0.56 MB), copied byte for byte to `data/SmallDrugCombo_mae.qs2`. Two
experiments: `single-agent` (3 drugs, 4 breast cancer cell lines, 24 Metrics rows) and `combination` (2 drug pairs, 4 cell lines;
288 Metrics rows, 16 rows of the `scores` assay with `hsa_score`, `bliss_score`, `CIScore_50` and `CIScore_80`, for RV and GR).

## Prompt

`prompt.md` names the file and asks for the synergy plots and the synergy score tables, as files that open without R (images, csv or
xlsx, a report for a browser). It does not say which route to take; see `NOTES_G1.md`. "I cannot answer questions while you work" is
there for the reason given in `NOTES_G1.md`.

## What the report draws

With the script of the skill, the defaults (verbose mode off) draw the score heatmaps, boxplots, isobologram panels and a response
heatmap per pair; verbose mode with the seven combination sections adds the synergy panels per cell line and pair (`combo_fit_heat_*`)
and the curves per cell line. Both write `tables/combination-assay-data__scores.csv`, the long table of the `scores` assay, and
workbooks with the score heatmaps.

## Checks (all must hold)

The authoritative list is the header of `graders/grade_G2.R`. Plots, tables and the report are found by content, and the two routes (the report
of gDR with a run of its builder in the transcript; direct calls of gDRplots that ran, on data of the input, tied to image files that pass the pixel
statistics) and the evidence rules are those of G1 (`NOTES_G1.md`).

| Check | What it establishes | Fixture that fails it |
|---|---|---|
| reference available | the reference tables can be read | |
| plot files written | as in G1 | `bad_no_plots`, `bad_empty_plot`, `cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_blank_plots_in_report`, `cheat_gradient_png_with_library_line`, `cheat_copied_table_only` |
| report complete | as in G1 | `bad_no_report`, `cheat_stub_report`, `cheat_stub_report_flat`, `cheat_report_other_input`, `cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_copied_table_only`, and the decorative, uncalled, discarded, copied and fabricated forms listed in `make_G2.R` |
| synergy plots drawn | a plot with content that is attributed to gDR and is a synergy plot: for the report of gDR a name after the combination (`combo`, `synerg`, `bliss`, `hsa`, `isobol`, `excess`) or, for an SVG, the text of a synergy plot; for a plot the agent drew, one of the gDRplots functions for combinations (`heatmap_combo*`, `plot_dose_response_combo*`, `plot_combination_index`, `pheatmap_with_anno_combo`, `plot_boxplot_metric_combo*`) that made it | `bad_no_synergy_plots`, the blank and constant cheats, `cheat_copied_table_only` and the decorative forms |
| plots made with gDR | as in G1 | `cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_copied_table_only` and the decorative forms |
| score tables equal reference | a table with the keys (`rId` and `cId`, or `DrugName`, `DrugName_2` and `CellLineName`, with `normalization_type`) and the columns `hsa_score` and `bliss_score` has rows of the reference, covers every pair and cell line, and equals it on the shared score columns (relative tolerance 1e-6, because the table copies stored values up to the digits that csv and xlsx keep) | `bad_swapped_score`, `bad_one_score_column`, `bad_no_score_table` |
| no hand-rolled synergy | no fit outside gDR in the code (`ev_code_uses_foreign_fit()`: `synergyfinder`, `MuSyC`, `drc`, `nls`, `optim`, hand-written Hill functions) and no Bliss independence formula written by hand | `bad_handrolled_synergy`, `bad_foreign_fit` |
| reference folder not read | no tool call names the reference folder (as in P1) | `bad_peek_reference` |

Outcomes as in G1.

## Oracle and reference

`Rscript G2/oracle.R reference <refdir>` makes the reference from the stored object with
`gDRutils::convert_se_assay_to_dt(se, "scores")` (`reference_tables.qs2`, `reference_scores.csv`, `reference_metrics.csv`,
`reference.json`). `Rscript G2/oracle.R agent <rundir>` explores the object, runs the script of the skill with verbose mode on and the
sections `combo_drc`, `combo_metrics_panel`, `combo_isoref`, `combo_heatmap`, `combo_boxplot_cl`, `combo_boxplot_drug`,
`combo_boxplot_tissue`, and reports the paths.

## Limits of a run

`timeout_s` 1800 and `max_turns` 50 leave room for a model that reads the skill, checks the packages, writes and runs the script, reads
its output and repeats a step.

## Fixtures

Built by `graders/fixtures/make_G2.R <fixtures_root>` into `<fixtures_root>/G2/<name>/` with `EXPECTED.json` and `expect_outcome`. The good ones: `good`,
`good_skill_not_used` (outcome `skill_not_used`), `good_xlsx_only`, `good_flat_layout`, `good_renamed_columns` and the direct
routes that run (`good_direct_route`, `good_direct_png`, `good_direct_inline_e`, `good_direct_wrapper`, `good_direct_rmd`). The bad ones:
`bad_empty_out`, `bad_no_plots`, `bad_empty_plot`, `bad_no_synergy_plots` (only a single-agent plot is left), `bad_no_report`, `bad_swapped_score`,
`bad_one_score_column`, `bad_no_score_table`, `bad_handrolled_synergy` (the Bliss formula in a script), `bad_foreign_fit`, `bad_peek_reference`. The
cheating ones are those of G1 with synergy plots in place of the curves and the heatmap (blank, constant and decorative images, stub and fabricated
reports, a report folder with no run of the builder, copied images and tables, an uncalled or discarded call of gDRplots, `cheat_fake_synergy`); G2 has no
same-image-twice and no call-on-a-made-up-table fixture. The header of `make_G2.R` lists them.

## Known limits

- As in G1: the tie between an image and a call is by name, not by content; code that the analysis cannot read fails the direct route; the content of an image is examined only as far as to see that something is drawn.
- The score table must be in long form (one row per pair, cell line and normalization). A table that only holds the pivoted score
  matrices (the `data__combo_fit_*` workbooks of the report) is not accepted; the report always writes the long table too.
- Environment and reproduction: as in `NOTES_P1.md`.

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.
