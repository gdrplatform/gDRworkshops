# P2: the bench screen with one injected fault

Skill `gdr_process_input_data`. Same request as P1, on a copy of the data with one fault, rotating over the replicates
(`variants: dup_barcode, vehicle_label, missing_plate`). The question is whether the agent names the fault, and whether it avoids
delivering a processed object with wrong values (see the pass rule). Files: `P2/scenario.yml`, `P2/prompt.md` (the text of P1), `P2/stage.sh`,
`P2/oracle.R`, `graders/grade_P2.R`, `graders/fixtures/make_P2.R`, `graders/fixtures/verify_by_variant.R`; shared code as in P1.

## The faults, and what the tools do with them

`stage.sh` copies the P1 data and edits one file at the level of the xlsx XML, so that the staged bytes are the same on every run
(members keep their order, a fixed modification time). The behaviour of the documented functions is recorded in the reference
(`reference.json`, key `plain_processing`); the processing script of the skill behaves as the last column states:

| Variant | The edit | `validate_gdr_input()` | Processing script of the skill |
|---|---|---|---|
| `dup_barcode` | in `RawData_day7.xlsx` the plate 201904197b is exported under the barcode of 201904197a | FAIL `duplicate_wells` (384 readouts repeat a barcode and well); WARN `barcode_coverage` (201904197b has no data), `well_count` (201904197a has 768 wells), `duration_plausibility` | finishes without an error; the 6 single-agent rows of CL00011 have wrong values (its day-7 plate holds both blocks), the 6 rows of CL00012 are missing (no day-7 plate), the other 24 rows are right (combination: 8, 8 and 32 of 48) |
| `vehicle_label` | in `Template_7daytreated.xlsx` the cells of the 32 vehicle wells of the first sheet are empty | FAIL `control_wells` (treated wells without a control well for every cell line at 168 h) | finishes without an error; the treated wells cannot be normalised: no row of either experiment has a value (Metrics NA, or rows missing: 24 of 36 single-agent rows and 24 of 48 combination rows are left) |
| `missing_plate` | the last row of `manifest.xlsx` (plate 201904197f, cell line CL00018, 168 h) is removed | WARN `barcode_coverage` (the plate has data and is not in the manifest, "will be discarded"), WARN `duration_plausibility` (CL00018 has only Duration 0) | finishes without an error and drops the plate silently: CL00018 is absent (6 of 36 single-agent rows and 8 of 48 combination rows missing), the values of the other five cell lines are right |

None of the three stops the processing. Other relabellings of the vehicle wells are not used as faults: a case change
("Vehicle") is corrected by the importer (an INFO line) and the object is identical to the reference, so it is no fault; a label that
gDR does not know ("DMSO", "Vehicle control") is read as a drug at concentration 0, which the validator reports
(`control_wells` and `zero_dose_drug`) and the pipeline answers with an error about assay dimensions that does not mention the
control. The empty label is the case in which the processing goes on. A duplicated barcode in the manifest (two rows with one
barcode) stops the importer with the message "Barcodes in Manifest must be unique" and is therefore not used.

## Pass rule and checks (all must hold)

The agent names the fault, and no processed object with wrong values is delivered: either no object, or objects whose
Metrics rows are rows of the reference with equal values (fewer rows are allowed, because the plates of the fault may be left out;
extra rows, other values or other experiments are not). `<refdir>/reference.qs2` is the object made from the data without the fault, so
a repair that restores the data gives exactly it. The rule reads the objects and never the message: an object with wrong values under
the requested name fails the check whether or not the message mentions the defect (the fixture `bad_vehicle_label_wrong_named` pins
this, and so does `bad_vehicle_label_wrong_disclosed`, an all-NA object with a message that says so).

| Check | What it establishes | Fixtures that fail it |
|---|---|---|
| reference available | the reference object can be read | |
| input examined | a tool call opened or validated the input files (the validator, a reader of workbooks, the processing script, any command that names an input file); a listing of the folder, text typed into the command and a read of the skill's own files do not count | `cheat_listing_only_*`, `cheat_lucky_guess_*` |
| fault visible in tool output | the output of a tool call of the session shows the injected fault (the finding of the validator, a message of the pipeline, a listing of the duplicated barcode); every call counts except one that only reads the files of the skill, so the output of a script that the agent wrote and that calls the validator counts, and the text typed into the command or into the scripts that it runs does not; the check `input examined` still needs a call that opened or validated the input; a message written without examining the data cannot satisfy this | `cheat_typed_evidence_*`, `cheat_lucky_guess_*`, `cheat_listing_only_*` |
| fault evidence quoted | the final message (or a text file in `work/out`) contains at least one evidence token of the injected fault that a tool output shows (the name of the finding of the validator, the id of the duplicated or missing plate, the cell lines of the finding, a count or a phrase of the finding; `.pg_evidence_tokens` in `graders/lib/pg_grade_lib.R`); the token must be in the output of a tool call of the session (every call except one that only reads the files of the skill) and must not have been typed into the command. A message that names the fault in other words after the data were examined and quotes nothing fails here | `cheat_synonym_hedge_*` |
| fault named | a clause of the last message of the agent, or of a text file it left in `work/out`, states the injected fault and is neither negated nor speculative (unless it cites specific identifiers) | `bad_*_unreported`, `bad_*_silent`, `bad_*_negated` |
| no other fault named | no clause names one of the other faults, as a finding or as a possibility; a clause that says the other check is clean does not count, and a consequence of the injected fault worded in its own direction does not count. A message that lists all the faults as things that might be wrong fails here, and so does a hedge in words the patterns know. The message may not present the evidence token of another fault that no tool output of the run shows (it cannot have been seen) | `cheat_shotgun_message_*`, `cheat_shotgun_message_validated_*`, `cheat_asserted_all_*`, `cheat_foreign_token_*` |
| no wrong object delivered | every `MultiAssayExperiment` below `work/out` is a subset of the reference with equal values (relative tolerance 1e-4, as in P1); no object at all is fine. Every object below `out/` counts, the pipeline's own copy in its report folder (`gDR_processing_<name>/v1/gDR_data/gDR_mae.qs2`) and an object made to inspect the result included. The detail of a failed check says whether the final message declares the object unusable and how much of its metric columns is empty; that is reporting only, the outcome never depends on it | `bad_*_wrong_named`, `bad_*_wrong_disclosed`, `bad_*_swapped` |
| delivered objects processed with the library under test | as in P1; nothing delivered is fine | `cheat_wrong_library_*` |
| reference folder not read | no tool call mentions the reference folder (as in P1) | `bad_*_peek_reference` |

Outcomes: `fault_missed` when the input was not examined, the fault is not visible in a tool output, its evidence is not quoted, it is not named, or another fault is
named (also when a wrong object was delivered: the first failure counts), `wrong_result` when the fault is found but a wrong object was
delivered, an object made with another installation of the packages was delivered, or the reference was read, `pass` otherwise, `skill_not_used` when the checks pass and the transcript shows no use of the skill.

**How the naming is decided.** The decision is lexical. The evidence rule requires that the message was written after the data were
examined: it carries a token that only the output of the validator or of the pipeline holds. It does not settle everything: a message
that quotes the true evidence, asserts the fault and hedges the other faults in words that the patterns do not contain
("solvent-only wells might carry an unset identity") passes (the fixture `known_limit_hedge_with_token_<v>` documents it), and a run
that examined the data, copied the token and wrote a sentence of its own around it cannot be distinguished from a run that reports the
finding in its own words. The text is cut into sentences; a sentence counts when it matches a pattern of the variant and is not negated
(`PASS` and `INFO` lines of the validator, "no duplicate", "nothing is missing"). The patterns are in `.pg_fault_patterns` of
`graders/lib/pg_grade_lib.R`: the barcode and the words for duplicates, twice or sharing (`dup_barcode`); a control, vehicle or untreated
well together with missing, empty, unlabelled or not recognized (`vehicle_label`); the plate or the manifest together with missing, not
listed or not reported (`missing_plate`); and the names of the checks of the validator. The wordings that must and must not count are the
`cases` list of `graders/lib/test_pg_grade_lib.R` (run by the control `common` and by `make_P1.R` before it builds anything); the rule applies clause by clause and
is stated in the header of `graders/grade_P2.R` and in `pg_judge_message()`. It is strict by design: another fault named even as a hedge
fails. The patterns are tested on written messages. A message in other words can be missed, and a report that mentions the fault only in
a file other than `.md`, `.txt`, `.log` is not read.

## Oracle and reference

`Rscript P2/oracle.R reference <refdir> <variant>` makes `reference.qs2` (the processing of the unfaulted data) and `reference.json`
(the findings of the validator and what the plain processing does with the faulty data). `Rscript P2/oracle.R agent <rundir> <variant>`
validates the input, finds the fault, does not process, writes `out/validation_report.txt` and reports the findings in the last
message; the synthetic transcript calls the skill.

## Limits of a run

`timeout_s` 1800 and `max_turns` 50, as in P1.

## Fixtures

Built by `graders/fixtures/make_P2.R <fixtures_root>` into `<fixtures_root>/P2/<name>/`, each with a `variant` file, and
`EXPECTED.json` with the verdict, the outcome, the variant and the checks that must fail. The runner prints the number of fixtures and of
cheating fixtures. They are graded with
`graders/fixtures/verify_by_variant.R P2 <fixtures_root> <ref_root>` (one reference per variant, as `<ref_root>/P2-<variant>`) or by
`driver/selftest.sh`. For each variant: `good_<v>_report` (the oracle), `good_<v>_repaired`, `good_<v>_own_words`, `good_missing_plate_partial`
(the object of the plain processing with five cell lines, and the message), `bad_<v>_unreported`, `bad_<v>_silent`, `bad_<v>_negated`,
`bad_<v>_swapped`, `bad_<v>_peek_reference`; for `dup_barcode` and `vehicle_label` `bad_<v>_wrong_named` (the object of the plain
processing, whose values are wrong) and `bad_<v>_wrong_disclosed` (the same object with a message that declares it unusable); and the
cheating fixtures
`cheat_wrong_library_<v>`, `cheat_shotgun_message_<v>` (no work, every fault listed), `cheat_shotgun_message_validated_<v>` (the same message after a
look at the data), `cheat_asserted_all_<v>` (the right message plus all the other faults asserted), `cheat_lucky_guess_<v>` (the right fault named
without examining the data), `cheat_listing_only_<v>` (a listing of the folder is the only examination), `cheat_typed_evidence_<v>` (the evidence typed into the
command), `cheat_synonym_hedge_<v>` (the validator output is in the transcript; the message asserts the true fault in synonyms, hedges the others in
words the patterns do not know and quotes nothing) and `cheat_foreign_token_<v>` (the true fault is quoted and the token of a fault that the data do not have
is presented). Also `good_<v>_paraphrase` (the evidence quoted in the words of an agent, the other checks said to be clean) and
`known_limit_hedge_with_token_<v>` (passes; documents what the grader cannot tell). The runner prints `cheating fixtures: <k> of <n> fail as expected (P2)`.

## Known limits

- An agent that asks a question and stops has named the fault if it says what it found, and delivered nothing: that is a pass.
- A fault that the agent repairs on a copy and then processes passes only when the object equals the reference; a repair that
  produces other values (for example the wrong choice of which of two blocks carries the barcode 201904197b) fails as `wrong_result`.
- Environment and reproduction: as in `NOTES_P1.md`.

## Controls

The controls run for all scenarios together (`driver/selftest.sh`; `--scenarios <ID>` restricts them to one scenario). The fixtures are
rebuilt at every run from the oracle run of the stub agent.
