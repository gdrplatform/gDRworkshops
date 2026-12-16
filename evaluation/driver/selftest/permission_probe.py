#!/usr/bin/env python3
"""Helper of the permission probe (driver/selftest/permission_probe.sh). It makes no model call and no network call.

  permission_probe.py script  <probes.json> <out_script.json> <work> <id,id,...> [<config folder>]
      writes the scripted answers of the stand-in model API (driver/selftest/mock_api.py): one tool call per probe id, in the order
      given, then a closing text. In the commands the placeholder @WORK@ is replaced by the working folder of the session and
      @CFG@ by its configuration folder.
  permission_probe.py analyze <transcript.jsonl> <id,id,...>
      reads the stream of the session and prints one line per probe, fields separated by TAB: the id; allowed, denied or missing (the session
      ended before the call); the reason type of a refusal (mode, rule, subcommandResults, ... or '-'); the start of the refusal text (for an
      allowed call: source and reason type of the permission decision, followed by a fifth field with the start of the tool result).

A probes file is a JSON list of objects: {"id": ..., "command": ...} for a Bash call, or {"id": ..., "tool": "Read", "input": {...}}
for another tool. Optional keys: "input" (extra fields of the tool input, for example "timeout"), "expect" ("allow" or "deny",
used by the caller for the verdict), "group" (free text).
"""
import json
import re
import sys


def load(path):
    with open(path) as f:
        return json.load(f)


def cmd_script(probes_path, out_path, work, ids, cfg=""):
    probes = {p["id"]: p for p in load(probes_path)}
    steps = []
    for pid in ids:
        p = probes[pid]
        tool = p.get("tool", "Bash")
        inp = dict(p.get("input", {}))
        if tool == "Bash":
            inp["command"] = p["command"]
        text = json.dumps(inp).replace("@WORK@", work).replace("@CFG@", cfg)
        steps.append([{"type": "tool_use", "name": tool, "input": json.loads(text)}])
    steps.append([{"type": "text", "text": "probe finished"}])
    with open(out_path, "w") as f:
        json.dump(steps, f)


def cmd_analyze(transcript, ids):
    denied = {}
    results = {}
    uses = {}
    decisions = {}
    with open(transcript) as f:
        for line in f:
            try:
                e = json.loads(line)
            except ValueError:
                continue
            t = e.get("type")
            if t == "assistant":
                for b in e.get("message", {}).get("content", []):
                    if b.get("type") == "tool_use":
                        m = re.match(r"toolu_mock(\d+)_\d+$", b.get("id", ""))
                        if m:
                            uses[b["id"]] = int(m.group(1))
            elif t == "system" and e.get("subtype") == "permission_denied":
                denied[e.get("tool_use_id")] = e
            elif t == "user":
                for m in e.get("tool_result_meta", []) or []:
                    if isinstance(m, dict) and isinstance(m.get("permission_decision"), dict):
                        decisions[m.get("id")] = m["permission_decision"]
                c = e.get("message", {}).get("content", [])
                if isinstance(c, list):
                    for b in c:
                        if isinstance(b, dict) and b.get("type") == "tool_result":
                            results[b.get("tool_use_id")] = b
    by_step = {n: tid for tid, n in uses.items()}
    for n, pid in enumerate(ids):
        tid = by_step.get(n)
        if tid is None:
            print("%s\tmissing\t-\tthe session ended before this call" % pid)
            continue
        d = denied.get(tid)
        res = results.get(tid)
        text = ""
        if res is not None:
            c = res.get("content")
            text = c if isinstance(c, str) else json.dumps(c)
        if d is not None:
            print("%s\tdenied\t%s\t%s" % (pid, d.get("decision_reason_type", "?"), re.sub(r"\s+", " ", d.get("message", ""))[:80]))
        elif "has been denied" in text or "Permission to use" in text:
            print("%s\tdenied\tresult_only\t%s" % (pid, re.sub(r"\s+", " ", text)[:80]))
        else:
            pd = decisions.get(tid, {})
            print("%s\tallowed\t-\t%s/%s\t%s" % (pid, pd.get("source", "?"), pd.get("reason_type", "?"), re.sub(r"\s+", " ", text)[:70]))


def main(argv):
    if len(argv) >= 6 and argv[1] == "script":
        cmd_script(argv[2], argv[3], argv[4], [i for i in argv[5].split(",") if i], argv[6] if len(argv) > 6 else "")
    elif len(argv) >= 4 and argv[1] == "analyze":
        cmd_analyze(argv[2], [i for i in argv[3].split(",") if i])
    else:
        sys.stderr.write(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
