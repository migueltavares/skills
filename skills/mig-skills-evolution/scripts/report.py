#!/usr/bin/env python3
"""Write an offline HTML report and print only aggregate JSON."""
import argparse
import json
import os
import re
import sys
from collections import Counter
from datetime import date
from html import escape
from pathlib import Path

from inventory import HOSTS, NAME
from shortcuts import SOURCE, TARGETS

SECTIONS = {"decisions": "Decisions", "sources": "Sources", "council": "Council verdict",
            "coverage": "Evidence and gaps"}
STATUSES = {"tracked", "untracked", "unverifiable", "differs-from-lock",
            "changed-since-verification", "host-conflict", "shortcut"}


def number(value):
    if type(value) is not int or value < 0:
        raise ValueError
    return value


def window(data):
    start, end = map(date.fromisoformat, data["window"])
    if start >= end:
        raise ValueError
    return [start.isoformat(), end.isoformat()]


def observe(lines, period, names, public):
    threads, clipped, reads = set(), set(), set()
    messages, events, kinds = {}, {}, {}
    for line in lines:
        row = json.loads(line)
        day = date.fromisoformat(row.pop("day")).isoformat()
        if not period[0] <= day < period[1]:
            continue
        thread = number(row.pop("thread"))
        threads.add(thread)
        kind = row.pop("kind")
        if kind == "thread" and not row:
            continue
        key = thread, number(row.pop("item"))
        if kinds.setdefault(key, kind) != kind:
            raise ValueError
        if kind == "user":
            word = row.pop("leading", "")
            name = names.get(word[1:]) if word.startswith(("/", "$")) else None
            truncated = row.pop("clipped", False)
            if not isinstance(truncated, bool) or messages.setdefault(key, name) != name:
                raise ValueError
            if truncated:
                clipped.add(key)
        elif kind in ("Skill", "read"):
            name = names.get(row.pop("skill"))
            if row.pop("status") == "completed" and name is not None:
                if kind == "read":
                    reads.add((*key, name))
                elif events.setdefault(key, name) != name:
                    raise ValueError
        else:
            raise ValueError
        if row:
            raise ValueError
    if not threads:
        return None

    def counts(selected):
        requests = [t for (t, _), n in messages.items() if n in selected]
        tools = [t for (t, _), n in events.items() if n in selected]
        files = [t for t, _, n in reads if n in selected]
        loads = set(tools) | set(files)
        return dict(commands=len(requests), command_threads=len(set(requests)),
                    skill_events=len(tools), reads=len(files), tool_or_read_threads=len(loads),
                    any_threads=len(loads | set(requests)))

    return dict(threads=len(threads), user_threads=len({t for t, _ in messages}),
                messages=len(messages), clipped=len(clipped), totals=counts(names),
                skills={n: counts({n}) for n in public})


def shortcut_inventory(snapshot, public):
    rows = {}
    counts = {host: Counter() for host in HOSTS}
    for short, target in sorted(TARGETS.items()):
        entry = snapshot["shortcuts"].get(short)
        if not entry or entry.get("target") != target:
            continue
        hosts = entry.get("hosts", {})
        if hosts.keys() - HOSTS.keys():
            raise ValueError
        # A separate installation can occupy the same short name.
        owner = snapshot["skills"].get(short, {})
        verified = public.get(target) == "tracked" and not owner.get("source")
        states = {}
        for host in HOSTS:
            state = hosts.get(host, "unverified")
            if state not in ("ready", "conflict", "missing", "stale", "unverified"):
                raise ValueError
            if state == "ready" and not verified:
                state = "unverified"
            states[host] = state
            counts[host][state] += 1
        rows[short] = dict(target=target, hosts=states)
    return rows, counts


def aggregate(snapshot, lines):
    period = window(snapshot)
    names, public, statuses, placements = {}, {}, Counter(), {}
    for name, info in sorted(snapshot["skills"].items()):
        state = info["status"]
        if not re.fullmatch(NAME, name) or state not in STATUSES:
            raise ValueError
        names[name] = name
        statuses[state] += 1
        if name.startswith("mig-") and info.get("source") == SOURCE:
            public[name] = state
            placements[name] = {}
            for host in HOSTS:
                loc = info.get("hosts", {}).get(host, "unknown")
                if loc not in ("shared", "linked", "missing", "separate", "unexpected-link", "unknown"):
                    raise ValueError
                placements[name][host] = loc
    data = dict(window=period, statuses=statuses, skills=public, hosts=placements,
                unclassified=number(snapshot.get("unclassified", 0)))
    if "shortcuts" in snapshot:
        data["shortcuts"], data["shortcut_counts"] = shortcut_inventory(snapshot, public)
        data["command_hosts"] = [host for host in HOSTS if host in snapshot.get("command_hosts", [])]
        # Observations carry no host. Resolve before deduplicating only when every host agrees.
        for short, row in data["shortcuts"].items():
            if all(state == "ready" for state in row["hosts"].values()):
                names[short] = row["target"]
    data["usage"] = observe(lines, period, names, public)
    return data


STYLE = """
*{box-sizing:border-box}body{margin:0;background:#f3f5f2;color:#162c2b;font:16px/1.55 system-ui,sans-serif}
main{max-width:68rem;margin:auto;padding:clamp(1rem,4vw,3rem)}header{background:#123d39;color:white;padding:2rem;border-radius:1rem}
h1,h2,p{margin:0}h1{font-size:clamp(2rem,5vw,3.8rem);line-height:1.15;letter-spacing:-.04em;margin:.4rem 0}
small{font-weight:700;color:#cbef97;text-transform:uppercase;letter-spacing:.14em}
section{padding:1.4rem;margin-top:1rem;background:white;border:1px solid #dfe4df;border-radius:1rem;overflow-wrap:anywhere}
h2{font-size:1.3rem}p,ul{margin-top:.5rem}li+li{margin-top:.4rem}ul{padding-left:1.25rem}
dl{display:grid;grid-template-columns:repeat(auto-fit,minmax(9rem,1fr));gap:.5rem;margin:.75rem 0}
dl div{padding:.75rem;background:#edf5ef;border-radius:.5rem}dt{font-size:.875rem}
dd{margin:0;color:#12534a;font-size:1.7rem;font-weight:650;font-variant-numeric:tabular-nums}
div{overflow:auto}table{border-collapse:collapse;width:100%;margin-top:.8rem;font-variant-numeric:tabular-nums}
th,td{text-align:right;padding:.65rem;border-bottom:1px solid #dfe4df;white-space:nowrap}
th:first-child{text-align:left;position:sticky;left:0;background:white}
thead th{white-space:normal;overflow-wrap:normal;color:#205345;font-size:.88rem}
tbody tr:hover{background:#f3f8f6}strong{color:#056046}
@media print{body{background:white;font-size:10pt}main,section{padding:0}header{color:inherit;background:white}
section{border:0}small{color:inherit}div{overflow:visible}th,td{white-space:normal;padding:.2rem}tr{break-inside:avoid}}
"""


def summary(data):
    start, end = window(data)
    usage = data["usage"]
    if usage is None:
        return f"<p>{start} to {end} exclusive. Usage unavailable.</p>"
    threads, users, messages, clipped = [number(usage[k]) for k in ("threads", "user_threads", "messages", "clipped")]
    labels = {"commands": "Leading commands", "skill_events": "Skill events",
              "reads": "Read signals", "any_threads": "Threads with evidence"}
    cards = "".join(f"<div><dt>{label}</dt><dd>{number(usage['totals'][k])}</dd></div>"
                    for k, label in labels.items())
    return (f"<p><strong>{start} to {end} exclusive</strong></p>"
            f"<p>{users} of {threads} threads had user messages. Of {messages} user messages, {clipped} were clipped.</p>"
            f"<p>Totals across all recognized skills</p><dl>{cards}</dl>")


def short_names(data):
    if not data.get("shortcuts"):
        return ""
    checked = ", ".join(data["command_hosts"]) or "none"
    rows = []
    for label, states in (("Conflicts", ("conflict",)), ("Other holds", ("missing", "stale", "unverified"))):
        cells = "".join(f"<td>{sum(counts.get(s, 0) for s in states)}</td>"
                        for counts in data["shortcut_counts"].values())
        rows.append(f"<tr><th scope=row>{label}</th><td></td>{cells}</tr>")
    for short, row in data["shortcuts"].items():
        cells = "".join(f"<td>{state}</td>" for state in row["hosts"].values())
        rows.append(f"<tr><th scope=row>{short}</th><td>{row['target']}</td>{cells}</tr>")
    return f"""<section><h2>Short names at baseline</h2>
<p>Hosts with a supplied command list: {checked}. Ready means the installed files agree. Verify menu selection in the active project.</p>
<p>Check who owns each conflicting name before using it. The report groups a short name with its full name only when every host reports ready.</p>
<div><table><thead><tr><th>Short name</th><th>Full name</th><th>Codex</th><th>Claude Code</th><th>Antigravity</th></tr></thead>
<tbody>{''.join(rows)}</tbody></table></div></section>"""


def render(data, notes, previous):
    if not isinstance(notes, dict) or notes.keys() - SECTIONS.keys():
        raise ValueError
    blocks = {}
    for key, title in SECTIONS.items():
        values = notes.get(key, [])
        if not isinstance(values, list) or not all(isinstance(s, str) for s in values):
            raise ValueError
        if values:
            entries = "".join(f"<li>{escape(text)}</li>" for text in values)
            blocks[key] = f"<section><h2>{title}</h2><ul>{entries}</ul></section>"

    usage = data["usage"]
    comparison = ""
    if previous is not None:
        if window(previous)[1] > data["window"][0]:
            raise ValueError
        comparison = "<h2>Earlier window</h2>" + summary(previous)
    states = ", ".join(f"{n} {state}" for state, n in sorted(data["statuses"].items()))
    headers = ["Skill", "Inventory"]
    if usage:
        headers += ["Commands", "Command threads", "Skill events", "Reads", "Tool or read threads", "Any threads"]
    rows, host_rows = [], []
    for name, state in data["skills"].items():
        cells = f"<th scope=row>{name}</th><td>{state}</td>"
        if usage:
            cells += "".join(f"<td>{value}</td>" for value in usage["skills"][name].values())
        rows.append(f"<tr>{cells}</tr>")
        locations = "".join(f"<td>{data['hosts'][name][host]}</td>" for host in HOSTS)
        host_rows.append(f"<tr><th scope=row>{name}</th>{locations}</tr>")
    return f"""<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
<title>Skills review</title><style>{STYLE}</style>
<main><header><small>Local report</small><h1>Skills review</h1>
{sum(data['statuses'].values())} inventory entries &middot; {data['unclassified']} unclassified</header>
{blocks.get('decisions', '')}
{short_names(data)}
<section><h2>Observed activity</h2>{summary(data)}{comparison}
<p>Commands, completed tool events and completed reads overlap. They cannot establish successful executions.
Reads can include research. Partial history and clipped text can hide activity.</p></section>
{blocks.get('coverage', '')}
<section><h2>Inventory</h2><p>{states or 'No classified entries'}.</p>
<p>The table covers mig-* skills from migueltavares/skills in the current window.</p>
<div><table><thead><tr>{''.join(f'<th scope=col>{h}</th>' for h in headers)}</tr></thead>
<tbody>{''.join(rows)}</tbody></table></div></section>
<section><h2>Host files at baseline</h2><p>Paths and links alone cannot confirm discovery in a fresh session.</p>
<div><table><thead><tr><th>Skill</th><th>Codex</th><th>Claude Code</th><th>Antigravity</th></tr></thead>
<tbody>{''.join(host_rows)}</tbody></table></div></section>
{blocks.get('sources', '')}{blocks.get('council', '')}</main></html>"""


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("--html", required=True, type=Path, help="new local file")
    parser.add_argument("--observations", action="store_true", help="read sanitized JSON lines on stdin")
    parser.add_argument("--notes", type=Path, help="curated notes as JSON")
    parser.add_argument("--previous", type=Path, help="earlier aggregate JSON")
    args = parser.parse_args()
    try:
        data = aggregate(json.loads(args.snapshot.read_bytes()), sys.stdin if args.observations else ())
        notes = json.loads(args.notes.read_bytes()) if args.notes else {}
        previous = json.loads(args.previous.read_bytes()) if args.previous else None
        html = render(data, notes, previous)
        with open(args.html, "x", encoding="utf-8", opener=lambda path, flags: os.open(path, flags, 0o600)) as out:
            out.write(html)
        print(json.dumps(data, indent=2))
    except (OSError, ValueError, TypeError, KeyError, AttributeError):
        parser.exit(1, "Cannot create report. Check inputs and use a new output file.\n")


if __name__ == "__main__":
    main()
