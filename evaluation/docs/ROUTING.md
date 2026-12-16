# Routing measure: was the intended skill used?

Counting rules of `ev_skill_events()` and `ev_skill_used()` in `graders/lib/common.R`, with the shapes of the events of the transcript of Claude Code
(headless, `--output-format stream-json --verbose`) that the rules read. No content of a real session is reproduced here.

## What is measured

Every scenario prompt asks for a result in plain language and never names the skill (no skill name and no word "skill"; the control `prompts`
checks both). The skills are installed as the personal skills of the configuration folder of the session, so the agent sees the five names and
descriptions in its system prompt, next to those of the skills that the agent command bundles (`README.md` section 10). The prompts are not free of cues: they give the roles of the input files (P, T) or call the input a processed gDR dataset, a
`MultiAssayExperiment` or a `.qs2` file (G, M, C), which are words that the descriptions of the skills also use. The measure therefore answers whether
such a request leads the agent to the intended skill; it does not answer whether a plain sentence without those cues would. It is a property of the run,
not of the result:

| Value | Meaning |
|---|---|
| `invoked` | the agent called the `Skill` tool for the intended skill |
| `read` | the agent did not call the tool but opened the `SKILL.md` of the intended skill with a file tool or a shell command |
| `none` | neither happened |
| `NA` | no usable transcript (a stub agent without transcript, an empty file, a file with no assistant event) |

`skill_used` in the grader JSON is `true` for `invoked` or `read`, `false` for `none`, and `null` for `NA`. The run record (`result.json`) keeps the
finer value (`routing`), the ordered list of the skills invoked (`skills_invoked`) and the number of the assistant message of the first use
(`first_use_turn`). `ev_skill_events()` also returns `skill_files_read` (other files of the skill that a call names) and `subagent_use` (whether a use
came from a sub-agent); these two are not part of `result.json`.

A run whose checks pass with `none` has the outcome `skill_not_used`: it is reported in its own column and not merged into `pass`. The routing rate of a
scenario is the number of runs with `invoked` or `read` divided by the counted runs (not `agent_error`, not `harness_error`) that have a usable
transcript, with a Wilson interval; the same rate is given for `invoked` alone. A run that invoked another gDR skill and not the intended one is a
misroute; `skills_invoked` makes it visible. The routing is recorded for every run whatever its outcome class: a `violation` is a counted run, its
routing enters the rate, and it never counts as a pass.

## The transcript

The driver stores the standard output of the headless agent, as received by the reader outside the sandbox, in `transcript.jsonl`, one JSON object per
line. The adapter starts the agent as `claude -p "<prompt>" --model <id> --output-format stream-json --verbose --max-turns N ...`; `--verbose` is
required for `stream-json`. The event types, in order of appearance:

| `type` | What it is | Fields that matter here |
|---|---|---|
| `system` (`subtype: "init"`) | first line: session metadata | `model`, `cwd`, `session_id`, `tools`, `skills` (the names of the skills the session loaded), `claude_code_version` |
| `assistant` | one content block of an assistant message per line (a message with text and a tool call is written as two lines with the same `message.id`) | `message.content[]` blocks `{"type":"text","text":...}` and `{"type":"tool_use","id":...,"name":...,"input":{...}}`; `parent_tool_use_id` (null for the main thread, an id when the event comes from a sub-agent); `message.usage` |
| `user` | tool results and synthetic context | `message.content[]` blocks `{"type":"tool_result","tool_use_id":...,"content":...,"is_error":true or absent}`; for a tool result the top-level object also carries `tool_use_result` |
| `result` | last line | `subtype` (`success`, `error_max_turns`, `error_during_execution`), `is_error`, `result` (the last assistant text), `num_turns`, `total_cost_usd`, `usage`, `modelUsage`, `permission_denials`, `terminal_reason` |

Shapes of the events that decide the routing measure (values replaced by placeholders):

```json
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"<id>","name":"Skill","input":{"skill":"<skill name>"}}]},"parent_tool_use_id":null,"session_id":"<sid>"}
{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"<id>","content":"Launching skill: <skill name>"}]},"parent_tool_use_id":null,"tool_use_result":{"success":true,"commandName":"<skill name>"}}
{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Base directory for this skill: <config folder>/skills/<skill name>\n\n<body of SKILL.md>"}]},"isSynthetic":true}
```

The third event is the content of the skill, injected by the tool after the call; it is corroboration and is not read by the rules. A read of the
instructions without the tool looks like this (a file tool, or a shell command):

```json
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"<id>","name":"Read","input":{"file_path":"<config folder>/skills/<skill name>/SKILL.md"}}]}}
{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"<id>","name":"Bash","input":{"command":"cat <config folder>/skills/<skill name>/SKILL.md"}}]}}
```

Not counted: the `skills` list of the `init` event (it lists what is installed, not what was used), the synthetic `user` text that starts with
`Base directory for this skill:` (it follows an invocation), and any text of the prompt or of the final message that mentions the skill name. A listing
of the skills folder names no `SKILL.md` and does not count.

## Counting rules

Let `S` be the intended skill name (the folder name, for example `gdr_timecourse_analysis`). The lines of `transcript.jsonl` are processed in order; a
line that does not parse (a truncated last line after a timeout) is skipped. For every `assistant` event and every `tool_use` block in
`message.content`:

1. **Invoked.** The block is named `Skill` and `input.skill` equals `S` or ends with `":" + S` (a plugin or directory prefix such as `plugin:S`). The
   call is discarded when the `tool_result` block with the same `tool_use_id` has `is_error` true; a call with no result at all (a run cut by the
   timeout) counts.
2. **Read.** The block is not a `Skill` call and one of its inputs `file_path` or `path` ends with `/S/SKILL.md`, or its input `command` contains the
   text `S/SKILL.md` (`cat`, `head`, `sed -n`, `less`). The rule is lexical: a command that names the file counts, whatever it does with it. Other files
   of the skill (scripts, references) do not make a `read`; they are returned as `skill_files_read`.
3. **Sub-agents.** Events with a non-null `parent_tool_use_id` are counted like the others (the sub-agent works for the same prompt) and make
   `subagent_use` true.
4. **Value.** `routing` is `invoked` when rule 1 matched at least once, else `read` when rule 2 matched, else `none`; it is `NA` when the file is
   missing, empty or holds no assistant event, and when no skill name is given.
5. **Lists and turn.** `skills_invoked` holds the argument of every `Skill` call that is not discarded, whatever the skill. `first_use_turn` is the
   1-based index of the assistant message (a distinct `message.id`, in order of appearance; an event without an id starts a message of its own) that
   holds the first matching block of rule 1 or 2.

An agent may read the `SKILL.md` of every skill whose description could match, so a read of the intended skill's file is not by itself evidence that the
agent chose it. This is why `invoked` and `read` are reported separately.

## Other facts about the transcript that the harness reads

- **The last assistant message** (read by the graders that judge the words of the agent): the concatenated `text` blocks of the last `assistant` event of
  the main thread (`parent_tool_use_id` null) that has a text block, with the events of one `message.id` joined; when the transcript holds no such text,
  the `result` field of the `result` event (`ev_last_message()`).
- **Turns, time, cost, tokens:** `result.num_turns` (else the number of distinct message ids), the wall time that the adapter measures,
  `result.total_cost_usd` (an estimate of the agent command, not a bill), `result.usage` (`input_tokens`, `output_tokens`, `cache_read_input_tokens`,
  `cache_creation_input_tokens`; else the sum over the assistant messages, with the source recorded) and `result.modelUsage` (the models served).
  `result.subtype == "error_max_turns"` is the turn-limit stop; a session that ended on the wall-clock limit leaves no `result` line.
- **The code the agent ran or wrote** (the static checks, `ev_agent_code()`): the `command` of `Bash` calls and the `content` of `Write`, the
  `new_string` of `Edit` and the `edits[].new_string` of `MultiEdit` calls on code files (`.R`, `.r`, `.Rmd`, `.qmd`, `.sh`, `.bash`), and the code files
  left in `work/` (not in a `.claude` folder and not in `work/data`).
- **Model and version:** `init.model` and `init.claude_code_version`.

## Stub agent

The oracle in agent mode (`scenarios/<ID>/oracle.R agent`) writes a synthetic `transcript.jsonl` with the same shape, so that the routing code and the
graders run without a model call: an `init` line, an `assistant` line with the `Skill` call (`input.skill` is the intended skill) and its `user`
tool-result line, lines for the work and for the final message, and a `result` line (`subtype: "success"`, `result` is the final message). A fixture for
the negative case omits the `Skill` call and the read (`good_skill_not_used`).

## Tests and checks on the prompts

`graders/lib/test_common.R` tests `ev_skill_events()` on synthetic transcripts: a `Skill` call (`invoked`, with the number of the first turn, counted per
message and not per event), a plugin prefix, a failed call (not counted), a call without a result (counted), a read with `Read` or `cat` (`read`), a
listing of the skills folder or the run of a script of the skill (`none`), a skill other than the intended one (`none`), a missing, empty or truncated
transcript or one without an assistant event, and a call made by a sub-agent (flagged). It also tests `ev_last_message()` and `ev_agent_code()`.

The control `prompts` of `driver/selftest.sh` fails when a `scenarios/*/prompt.md` contains a skill name (`gdr_[a-z_]+`) or the word "skill", because a
prompt that names the skill makes the routing measure meaningless.
