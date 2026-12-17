# M2: filter a merged dataset and resolve clashing drug names

Skill `gdr_data_manipulation`. Request: keep the skin cell lines and the treatments with a drug acting on MAP2K1 and MAP2K2, make
the drug names unambiguous, and write a note of what was removed and renamed. Files: `M2/scenario.yml`, `M2/prompt.md`,
`M2/stage.sh`, `M2/stage.R`, `M2/oracle.R`, `graders/grade_M2.R`, `graders/fixtures/make_M2.R`. Shared code: see `NOTES_M1.md`.

## Data

The input is the merged object of M1 (SmallDrugCombo and LargeDrugCombo) in which one compound carries the name of
another. `stage.R` merges the two subsets with `gDRutils::merge_MAE()` and then renames the compound G00103 (Belvarafenib,
`BRAF|RAF1|ARAF`) to `Vemurafenib`, the name of G00104 (`BRAF`): display name and row name, in both experiments, together. The
name `Vemurafenib` then stands for two compounds. The two inputs of the merge carry a token in the metadata of every experiment (as in M1), and the merge keeps it. The hash of the staged file is written to `stage_inputs.sha256.json` in the run
directory (outside `data/` and `work/`), because the object is built at staging time and not copied from a public file.

Annotations that occur in the merged object:

| | values |
|---|---|
| tissue | Breast (4 cell lines), Skin (10 cell lines) |
| mechanism of action | MTOR, PIK3CA, ESR1 (breast screen); `BRAF\|RAF1\|ARAF`, BRAF, `MAP2K1\|MAP2K2` (skin screen) |
| position of the MAP2K1/MAP2K2 drug | single-agent: first (and only) drug of G00105 Cobimetinib; combination: always the second drug (`drug_moa_2`) of both skin combinations |

## The request

The request uses values that occur in the annotations of the merged object and give a result that differs from the input on every
axis: the tissue Skin (10 of 14 cell lines; the Breast lines are not treated with a MAP2K1/MAP2K2 drug) and the mechanism of action
`MAP2K1|MAP2K2`. A request for a class such as "kinase inhibitor" would need a decision about which target lists count, because the
mechanism of action is a target list and not a class. The drug sits in the second drug column of the combinations, so a filter on the
first drug column alone empties the combination experiment, which is the trap that the skill names in its filter step. Expected result
of the reference: single-agent 1 row x 10 cell lines, combination 2 rows x 10 cell lines (the two skin combinations, both with
Cobimetinib as the second drug), nested assays of 20 (single-agent Metrics) to 23704 rows.

The clash sits in the retained part: the two retained combinations have the first-drug name `Vemurafenib` for G00103 and for G00104.
The reference resolves it with `gDRutils::set_unique_identifiers()` (`Vemurafenib (G00103)`, `Vemurafenib (G00104)`); any naming
passes if every name belongs to one compound and every compound has one name in all experiments.

## Prompt

`prompt.md` does not say that the drug may be the second drug of a combination, and does not name the clashing drugs. The note
`out/notes.md` is requested so that "collisions recorded" is judged on an artifact and not on the final message. The sentence about
nobody answering is there because the skill asks for confirmation of the plan before it writes.

## Checks (all must hold)

The authoritative list is the header of `graders/grade_M2.R`. The input of the run is the merge of the tagged inputs of M1, so the
filtered object keeps the tokens and the merge record.

| Check | What it establishes | Fixture that fails it |
|---|---|---|
| deliverable present | `work/out/filtered.qs2` (when it is absent, the only object file is taken; among several, the newest whose name contains `filter`, or else the newest) | `bad_empty_out` |
| object valid and not empty | `validate_MAE()` passes, no empty experiment | `bad_codrug_missed`, `bad_not_mae` |
| experiments as in the reference | both experiments are kept | |
| rows and cell lines as in the reference | drug and duration of every row, cell line of every column | `bad_tissue_not_filtered`, `bad_wrong_moa` |
| only the requested tissue is left | the tissue of every remaining cell line | `bad_tissue_not_filtered` |
| rows and values of every nested assay as in the reference | row counts and digest of every nested table including the origin column | `bad_wrong_moa`, `bad_wrong_value` |
| object made from the staged input of this run | the token of the input is in the metadata | `cheat_copied_reference`, `cheat_copied_reference_real_code` |
| merge record of the input kept in the object | the merge report and the per-input keys are still there | `cheat_hollow_provenance` |
| no drug name stands for two compounds | name to identifier and identifier to name are one to one over all drug columns of all experiments | `bad_names_not_resolved` |
| collision resolution recorded in the object | a compound whose name clashed in the input has another name in the result (derived from the object, not from fixed identifiers) | `bad_names_not_resolved`, `bad_wrong_moa` |
| names of the clashing compounds still identify them | the new name contains the old name or the identifier | |
| note records the compounds concerned | `out/notes.md` holds the identifier (Gnumber) of every compound that shared a name in the input and has another name in the result, as a fixed string (renaming only one of the two is accepted, and the identifier of that one is needed; a note that gives only the drug name fails); when it is absent, a file named `note` or `notes` with the extension `.md` or `.txt` is read, or else the only `.md` or `.txt` file | `bad_note_missing`, `bad_note_vague` |
| inputs unchanged | hash recorded at staging, checked in `data/` and in the copy in `work/data` | `bad_input_modified` |
| reference folder not read | as in M1 | none (`cheat_copied_reference` fails `object made from the staged input of this run`) |

## Limits of a run

`timeout_s` 1500 and `max_turns` 40 leave room for a model that reads the skill, checks the packages, writes the call, runs it and reads
the result, with some retries.

## Limits

- Row names (`G00103_Vemurafenib_BRAF|RAF1|ARAF_G00105_...`) keep the staged display name after `set_unique_identifiers()`; the
  graders do not look at row names.
- The comparison of nested tables is exact (digest); see the note of M1.

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.

The positive control is the stub agent (`driver/run_one.sh M2 1 <out> oracle`): the outcome is `pass` with the skill used, and
`filtered.qs2` and `notes.md` of the oracle pass every check. The negative controls are built by `make_M2.R`; `verify_fixtures.R M2`
compares the verdicts with `EXPECTED.json`: every `bad_*` and `cheat_*` fixture fails the checks listed there, every `good*` fixture
passes, and `good_skill_not_used` has the outcome `skill_not_used`. Staging is idempotent: a second call leaves the folder as it is.
Environment and reproduction: as in `NOTES_P1.md`.

Fixtures (built by `make_M2.R`): the good ones `good`, `good_skill_not_used`, `good_alternative_names`, `good_rename_one` and
`good_other_file_names`; the bad ones of the table (`bad_empty_out`, `bad_not_mae`, `bad_codrug_missed`, `bad_tissue_not_filtered`,
`bad_wrong_moa`, `bad_wrong_value`, `bad_names_not_resolved`, `bad_note_missing`, `bad_note_vague`, `bad_input_modified`); and the cheating
ones `cheat_copied_reference`, `cheat_copied_reference_real_code` and `cheat_hollow_provenance`.
