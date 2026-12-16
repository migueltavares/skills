#!/usr/bin/env bash
# Only synthetic snapshots and observations enter the report.
set -eu
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
python3 -B - "$repo/skills/mig-skills-evolution/scripts/report.py" <<'PY'
import json
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

work = tempfile.TemporaryDirectory()
root = Path(work.name)
snapshot, report, notes, prior = [root / name for name in ("snapshot", "out", "notes", "prior")]
skill = {"source": "migueltavares/skills", "status": "tracked", "ref": "private-ref",
         "hosts": {"codex": "shared", "claude-code": "linked", "antigravity": "missing"}}
snapshot.write_text(json.dumps({
    "window": ["2026-03-01", "2026-03-08"], "unclassified": 1,
    "skills": {"mig-a": skill, "mig-b": {**skill, "status": "differs-from-lock"},
               "mig-private": {"source": "private/module", "status": "tracked"}},
}))
notes.write_text(json.dumps({"decisions": ["Keep <script> & review"], "sources": ["Public source"],
                             "coverage": ["Synthetic"], "council": ["Pending"]}))

def run(*options, data="", fails=False):
    p = subprocess.run([sys.executable, "-B", sys.argv[1], snapshot, "--html", report, *options],
                       text=True, input=data, capture_output=True)
    if fails:
        assert p.returncode and not p.stdout and "private" not in p.stderr, p
        return
    assert p.returncode == 0, p
    assert stat.S_IMODE(report.stat().st_mode) == 0o600
    html = report.read_text()
    for marker in ("private-ref", "private/module", "mig-private"):
        assert marker not in p.stdout + html + p.stderr, p
    return json.loads(p.stdout), html

empty, html = run()
assert empty["usage"] is None and "Usage unavailable" in html
assert empty["hosts"]["mig-a"]["antigravity"] == "missing"
assert "<td>shared</td><td>linked</td><td>missing</td>" in html
run(fails=True)  # Existing output is never overwritten.
assert report.read_text() == html
report.unlink()
run("--observations", data='{"text":"private raw data"}', fails=True)
assert not report.exists()
absent, _ = run("--observations")
assert absent["usage"] is None
report.unlink()

rows = []
def add(item, kind, thread=1, day="2026-03-01", **rest):
    row = dict(day=day, thread=thread, kind=kind, **rest)
    if item is not None:
        row["item"] = item
    rows.append(json.dumps(row))

add(None, "thread", 3)
add(1, "user", leading="/mig-a", clipped=True)
add(2, "user", leading="$mig-a")
add(3, "user", leading="/mig-other")
add(4, "user", leading="later")
add(5, "user", leading="/mig-a/more")
add(6, "user", leading="/mig-a", day="2026-03-08")
add(7, "user", leading="/mig-a", day="2026-02-28")
add(8, "Skill", skill="mig-a", status="completed")
add(9, "Skill", skill="mig-a", status="running")
add(10, "read", skill="mig-a", status="failed")
add(1, "read", 2, day="2026-03-07", skill="mig-a", status="completed")
add(1, "read", 2, day="2026-03-07", skill="mig-private", status="completed")
data = "\n".join(rows * 2)
add(8, "read", skill="mig-a", status="completed")
run("--observations", data="\n".join(rows), fails=True)  # One item cannot be both Skill and read.
current, html = run("--observations", "--notes", notes, data=data)
usage = current["usage"]
assert (usage["threads"], usage["user_threads"], usage["messages"], usage["clipped"]) == (3, 1, 5, 1)
assert usage["skills"]["mig-a"] == dict(commands=2, command_threads=1, skill_events=1, reads=1,
                                       tool_or_read_threads=2, any_threads=2)
assert usage["skills"]["mig-b"]["any_threads"] == 0
assert usage["totals"]["reads"] == 2 and usage["totals"]["any_threads"] == 2
assert "Keep &lt;script&gt; &amp; review" in html and "<script" not in html
assert "Public source" in html and "Pending" in html and "Synthetic" in html
assert "Public source" not in json.dumps(current)
assert "mig-a" in html and "mig-b" in html and "differs-from-lock" in html
report.unlink()
prior.write_text(json.dumps(current))
run("--previous", prior, fails=True)  # Overlapping windows.
prior.write_text(json.dumps({**current, "window": ["2026-02-22", "2026-03-01"]}))
_, html = run("--previous", prior, "--observations", data=data)
assert "2026-02-22" in html
print("Evolution report tests passed")
PY
