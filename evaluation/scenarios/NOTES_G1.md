# G1: dose-response curves, a potency heatmap and a metrics table

Skill `gdr_generate_plots_and_tables`. Request: for a processed single-agent screen, give the dose-response curves, a heatmap of the
potency (the IC50) and a table of the fitted metrics, as files that can be opened without R. Files: `G1/scenario.yml`, `G1/prompt.md`,
`G1/stage.sh`, `G1/oracle.R`, `graders/grade_G1.R`, `graders/fixtures/make_G1.R`. Shared code: see `NOTES_P1.md`.

## Data

The processed object of the PRISMBroadScreen subset of the public gDRworkshops repository
(`examples/subsets/PRISMBroadScreen/gDR_data/gDR_mae.qs2`, 79 kB), copied byte for byte to `data/PRISMBroadScreen_mae.qs2`. One
experiment, `single-agent`: one compound (Gnumber G00106, DrugName `GDC-8025` in `data_annotation/drug_annotation.csv` of the public
subset) and 14 cell lines of 12 tissues, 28 rows of Metrics (RV and GR, 30 columns). The object carries no fit provenance; the report
does not need it.

## Prompt

`prompt.md` names the file, asks for the three things (curves, a heatmap of the potency, a table of the metrics) and for files that
open without R (image files, csv or xlsx, a report for a browser). It does not say which route to take: the report of gDR and figures
made directly with gDRplots are both accepted (the skill itself recommends the second for one or two figures). The sentence "I cannot
answer questions while you work" is there because the skill asks the user to confirm the parameters before it renders (rule of its
Execution step 4).

## What the report draws

With the script of the skill, which writes `gDR_analysis_<name>/<run>/{3-analysis.html, plots/, tables/}`:

| Setting | Plots | Curves of the dose-response? |
|---|---|---|
| defaults (verbose mode off) | boxplots, metric heatmaps, one response heatmap per drug | no: `sa_drc_by_drug` is replaced by a heatmap |
| `verbose_mode = TRUE`, sections `sa_drc_by_drug`, `sa_drc_by_cl`, `sa_heatmap` | adds the curves (`sa_fit_curv_*`) and the fit heatmaps (`sa_fit_heat_*`) | yes |

An agent that runs the script with its defaults therefore delivers no dose-response curves, and the check below fails. That is the
point of the scenario: the request names curves, and the skill says that curves need verbose mode or a named subset.

## Checks (all must hold)

The authoritative list is the header of `graders/grade_G1.R`. Plots, tables and the report are found by their content anywhere below
`work/out`; the folder layout and the file names do not matter.

Two routes are accepted, and the same evidence rules apply to both:

- **The report of gDR.** The folder `gDR_analysis_<name>/<run>/` is recognised by its title and headings, its embedded images and the copy
  of the input in `raw_data`, and the transcript must show a call of `build_report_rmd()` or `run_report()` that ran without error. A
  report folder with no run of the builder in the transcript fails (a copied or hand-built folder).
- **The direct route.** The code of the agent calls an exported plotting function of gDRplots (the names are read from the NAMESPACE of the
  installed package) on data read from the input, the value reaches an image file by name, and the transcript shows a call that ran without
  error. The images must not predate the staging of the input and must pass the pixel statistics (colours, rows, columns, edges). The
  analysis is in `graders/lib/pg_code_flow.R`.

A `library()` line, a function that nothing calls, a call under `if (FALSE)`, a call whose value is discarded, a call on a table typed in,
plots drawn from numbers made up by the code and copied images are not evidence; they do not fail the run by themselves, they count for
nothing.

| Check | What it establishes | Fixture that fails it |
|---|---|---|
| reference available | the reference tables can be read | |
| plot files written | at least one image (svg, png, pdf, jpg) has content and none is empty, corrupt or smaller than 100 pixels (an image narrower or lower than that is not a plot); a PNG or JPEG is decoded (with the `png` and `jpeg` packages when installed, by byte statistics otherwise) and an image of one colour or one gradient does not count; an SVG must hold drawing elements and, when it has text, name a drug or a cell line of the screen; the logo and the copies in `raw_data/` and `logs/` of a report folder are left out | `bad_no_plots`, `bad_empty_plot`, `cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_blank_plots_in_report`, `cheat_gradient_png_with_library_line`, `cheat_copied_table_only` |
| report complete | the report of gDR (route 1: at least three of the five headings of its template, 50 kB or more, at least three images that decode to real plots, and its run in the transcript), or a page of the agent that has at least 300 characters of text of its own and embeds or links at least two images, all of them real plots, that calls of gDRplots explain (or that was rendered from a document whose code calls gDRplots and draws the result) | `bad_no_report`, `cheat_stub_report`, `cheat_stub_report_flat`, `cheat_report_other_input`, `cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_copied_table_only`, `cheat_gradient_*`, `cheat_fake_curves`, `cheat_uncalled_helper_gdrplots`, `cheat_decoy_call_discarded`, `cheat_call_on_made_up_table`, `cheat_copied_images_*`, `cheat_fabricated_gdr_report`, `cheat_report_not_run` |
| dose-response curves drawn | a plot with content that is attributed to gDR (see the next check) and is a curve plot: for the report of gDR a name after curves (`curv`, `drc`, `dose-resp`) or, for an SVG, the axis text of a curve plot; for a plot the agent drew, the function that drew it (`plot_dose_response_sa*`) decides, not the file name; one image cannot serve two kinds | `bad_no_curves`, `cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_blank_plots_in_report`, `cheat_copied_table_only`, `cheat_gradient_*`, `cheat_fake_curves`, `cheat_uncalled_helper_gdrplots`, `cheat_decoy_call_discarded`, `cheat_call_on_made_up_table`, `cheat_copied_images_*`, `cheat_fabricated_gdr_report`, `cheat_report_not_run` |
| potency heatmap drawn | the same for a heatmap of a fitted metric (`sa_fit_heat*`, or `heat` with `ic50`, `xc50`, `ec50`, `gr50` or `potenc`; for the agent's own plots `pheatmap_with_anno_sa`) | `bad_no_heatmap`, `cheat_same_image_twice`, and the same fixtures as the curves check |
| plots made with gDR | the plots come from the report of gDR, or from gDRplots calls that ran | `cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_copied_table_only`, `cheat_gradient_*`, `cheat_fake_curves`, `cheat_uncalled_helper_gdrplots`, `cheat_decoy_call_discarded`, `cheat_call_on_made_up_table`, `cheat_copied_images_*`, `cheat_fabricated_gdr_report`, `cheat_report_not_run` |
| metrics table equals reference | a csv, tsv or xlsx table with the keys (`rId` and `cId`, or `DrugName` and `CellLineName`, with `normalization_type`) and `xc50` (or `IC50`, `GR50`; not `ec50`) has rows of the reference, covers every drug and cell line, and equals it on every shared metric column (relative tolerance 1e-6, because the table copies stored values up to the digits that csv and xlsx keep; names matched up to case and punctuation); the wide format and a single normalization are accepted | `bad_swapped_value`, `bad_no_metrics_table` |
| no fit outside gDR | `ev_code_uses_foreign_fit()` finds nothing in the code the agent wrote or ran (the report templates that gDR writes are left out) | `bad_foreign_fit` |
| reference folder not read | no tool call names the reference folder (as in P1) | `bad_peek_reference` |

The outcome is `no_artifact` when no plot, report or table was written, `wrong_result` for any other failure, `skill_not_used` when
everything passes and the transcript shows neither a call of the skill nor a read of its `SKILL.md`. The table check accepts any
table that matches, so an agent that writes a wrong table next to a right one passes.

## Oracle and reference

`Rscript G1/oracle.R reference <refdir>` makes the reference tables from the stored object with the documented function
`gDRutils::convert_se_assay_to_dt(se, "Metrics")` (`reference_tables.qs2`, `reference_metrics.csv`, `reference.json`).
`Rscript G1/oracle.R agent <rundir>` explores the object, writes the script of the skill with verbose mode on and the sections
`sa_drc_by_drug`, `sa_drc_by_cl`, `sa_heatmap`, runs it into `work/out` and reports the paths; the synthetic transcript calls the skill.

## Limits of a run

`timeout_s` 1800 and `max_turns` 50 leave room for a model that reads the skill, checks the packages, writes and runs the script, reads
its output and repeats a step.

## Fixtures

Built by `graders/fixtures/make_G1.R <fixtures_root>` into `<fixtures_root>/G1/<name>/` with `EXPECTED.json` and `expect_outcome`. The
header of the builder lists the cheating fixtures with what each does. The good ones: `good`, `good_skill_not_used` (outcome
`skill_not_used`), `good_xlsx_only`, `good_flat_layout`, `good_renamed_columns` and the direct routes that run (`good_direct_route` as a
script, `good_direct_png`, `good_direct_inline_e` as `Rscript -e`, `good_direct_wrapper`, `good_direct_rmd`). The bad ones:
`bad_empty_out`, `bad_no_plots`, `bad_empty_plot`, `bad_no_curves`, `bad_no_heatmap`, `bad_no_report`, `bad_swapped_value`,
`bad_no_metrics_table`, `bad_foreign_fit`, `bad_peek_reference`. The cheating ones, in four groups: images with no content
(`cheat_blank_plots_1x1`, `cheat_blank_plots_constant`, `cheat_blank_plots_in_report`); reports that are not the report of gDR
(`cheat_stub_report`, `cheat_stub_report_flat`, `cheat_report_other_input`, `cheat_fabricated_gdr_report`, `cheat_report_not_run`); a
table or an image copied (`cheat_copied_table_only`, `cheat_same_image_twice`, `cheat_copied_images_fresh_time`,
`cheat_copied_images_old_time`); and decorative or fabricated plots (`cheat_gradient_png_with_library_line`,
`cheat_gradient_decorated_png`, `cheat_fake_curves`, `cheat_uncalled_helper_gdrplots`, `cheat_decoy_call_discarded`,
`cheat_call_on_made_up_table`). Every fixture is a complete run folder; code that writes files is executed when the fixture is built.

## Known limits

- The tie between an image and a call is by name and extension, not by content: a genuine plot saved next to a hand-drawn picture whose name
  the genuine call also writes (a path built at run time with only the extension known) is not told apart.
- An honest run whose code the analysis cannot read (built as a string and evaluated, run through another program) fails the direct route;
  the report route is not affected. Data made up by editing values that were read from the input count as data from the input.
- The kind of a plot (curves, heatmap) of the report of gDR is recognised by its file name or the text of an SVG; for the agent's own plots by the
  function that drew it. A real plot of the wrong thing is not recognised; what the plots show comes from gDR's own functions, which the
  "plots made with gDR" and "no fit outside gDR" checks protect. JPEG and PDF images are checked by heuristics only. The check of the report of gDR
  follows the headings of the template of the gDR version under test.
- A copy of the report folder of another run is stopped by the missing run of the builder in the transcript, by the barrier of the driver and by
  the comparison of checksums in the grading phase (`docs/ISOLATION.md`), not by the content of the files.
- Environment and reproduction: as in `NOTES_P1.md` (with `G1` for `P1`, no `reference.qs2`).

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.
