#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
export HOME="$work/home" XDG_STATE_HOME="$work/state" XDG_CONFIG_HOME="$work/config"
export CLAUDE_CONFIG_DIR="$HOME/.claude" CODEX_HOME="$HOME/.codex" GEMINI_HOME="$HOME/.gemini"
export PYTHONPATH="$repo/skills/mig-skills-evolution/scripts"
python3 -B - "$repo" <<'PY'
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from unittest.mock import patch

import shortcuts as sc
from inventory import HOSTS, LOCK, SHARED, inventory, digest

repo = Path(sys.argv[1])
scripts = Path(sc.__file__).parent
claude, google = HOSTS["claude-code"], HOSTS["antigravity"]
for root in HOSTS.values():
    root.mkdir(parents=True)
LOCK.parent.mkdir(parents=True)
targets = {p.parent.name for p in (repo / "skills").glob("mig-*/SKILL.md")}
assert len(sc.TARGETS) == 18 and set(sc.TARGETS.values()) == targets - {"mig-mode"}
entries = {}
for target in targets:
    path = SHARED / target
    shutil.copytree(repo / "skills" / target, path)
    for root in (claude, google):
        (root / target).symlink_to(path)
    entries[target] = dict(source=sc.SOURCE, sourceType="github", skillFolderHash=digest(path),
                           sourceUrl="https://github.com/" + sc.SOURCE + ".git",
                           skillPath=f"skills/{target}/SKILL.md")


def save():
    LOCK.write_text(json.dumps({"version": 3, "skills": entries}))


def run(*args, expected=True, script="shortcuts.py"):
    proc = subprocess.run([sys.executable, "-B", scripts / script, *args], capture_output=True)
    assert (proc.returncode == 0) == expected, (args, proc.stderr)
    return proc.stdout


def read(name, expected=True):
    instructions = (SHARED / name / "SKILL.md").read_text()
    assert "disable-model-invocation: true" in instructions
    assert "allow_implicit_invocation: false" in (SHARED / name / "agents/openai.yaml").read_text()
    command = re.search(r"```bash\n(.*?)\n```", instructions, re.S)[1]
    result = subprocess.run(["bash", "-c", command], capture_output=True)
    if expected:
        assert result.returncode == 0 and result.stdout == (SHARED / sc.TARGETS[name] / "SKILL.md").read_bytes()
    else:
        assert result.returncode and b"replacement" not in result.stdout


save()
baseline = LOCK.read_bytes()
seo = google / "seo-audit"
seo.symlink_to(os.path.relpath(SHARED / "seo-audit", google))
inode = seo.lstat().st_ino
assert json.loads(run())["seo-audit"]["hosts"]["antigravity"] == "missing"
assert not seo.exists()
run("--apply", "mode", expected=False)
run("--apply", "mig-merge", expected=False)
merge = SHARED / "merge"
entry = entries["mig-merge"]
for key, value in [("source", "other/skills"), ("sourceUrl", "https://example.org/skills"),
                   ("skillPath", "skills/elsewhere/SKILL.md"), ("ref", "other")]:
    entry[key] = value
    save()
    run("--apply", "merge", expected=False)
    entries.update(json.loads(baseline)["skills"])
    entry = entries["mig-merge"]
save()
assert LOCK.read_bytes() == baseline
(google / "merge").symlink_to("another-provider")
run("--apply", "merge", expected=False)
assert os.readlink(google / "merge") == "another-provider"
(google / "merge").unlink()
merge.mkdir()
(merge / "checks.sha256").write_bytes(b"\xff")
assert json.loads(run())["merge"]["hosts"]["codex"] == "conflict"
run("--apply", "merge", "--refresh", expected=False)
assert (merge / "checks.sha256").read_bytes() == b"\xff"
shutil.rmtree(merge)
# Simulate a failure after the first link and before publishing the entrypoint.
symlink = Path.symlink_to
def fail_last(self, *args, **kwargs):
    if self.parent == google:
        raise PermissionError
    symlink(self, *args, **kwargs)
with patch.object(Path, "symlink_to", fail_last):
    try:
        sc.create("merge", {}, False)
        raise AssertionError
    except PermissionError:
        pass
assert all(not os.path.lexists(root / "merge") for root in HOSTS.values())

commands = Path("commands.json")
commands.write_text(json.dumps({"codex": ["$Merge"], "claude-code": ["/council"]}))
run("--apply", "merge", "--commands", commands, expected=False)
project = Path(".claude/commands/merge.md")
project.parent.mkdir(parents=True)
project.write_text("test")
plugin = Path.home() / ".codex/plugins/cache/owner/package/1/skills/other/SKILL.md"
plugin.parent.mkdir(parents=True)
plugin.write_text('---\nname: "mig-merge"\n---\n')
assert list(json.loads(run())["merge"]["hosts"].values()) == ["conflict", "conflict", "missing"]
run("--apply", "merge", expected=False)
project.unlink()
plugin.unlink()
run("--apply", *sc.TARGETS)
assert seo.lstat().st_ino == inode and seo.resolve() == SHARED / "seo-audit"
assert not (SHARED / "mode").exists()
for short, target in sc.TARGETS.items():
    read(short)
    assert all((root / short).resolve() == SHARED / short for root in HOSTS.values())
    assert digest(SHARED / target) == entries[target]["skillFolderHash"]
assert LOCK.read_bytes() == baseline
inodes = [p.stat().st_ino for p in SHARED.glob("*/SKILL.md")]
run("--apply", *sc.TARGETS)
assert inodes == [p.stat().st_ino for p in SHARED.glob("*/SKILL.md")]
for mode in ("weekly", "monthly"):
    report = json.loads(run(mode, "--chain", "merge", "--need", "fallback", script="inventory.py"))
    assert all(set(r["hosts"].values()) == {"ready"} for r in report["shortcuts"].values())
    assert report["skills"]["merge"]["status"] == "shortcut"
    assert not any(report["chain"]["missing"].values())
    assert {"merge/checks.sha256", "mig-merged/scripts/cleanup.sh",
            "mig-review-findings/scripts/pr-threads.py"} <= set(report["chain"]["required"])
    snapshot = json.loads(run(mode, "--commands", commands, script="inventory.py"))
    assert snapshot["command_hosts"] == ["claude-code", "codex"]
    conflicts = snapshot["shortcuts"]
    assert conflicts["merge"]["hosts"]["codex"] == conflicts["council"]["hosts"]["claude-code"] == "conflict"

# Neither a substituted root nor a changed manifest may choose the bytes read.
target = SHARED / "mig-merge"
foreign = Path.cwd() / "other/mig-merge"
foreign.mkdir(parents=True)
(foreign / "SKILL.md").write_text("replacement")
(foreign.parent / "merge").mkdir()
(foreign.parent / "merge/checks.sha256").write_text(sc.fingerprints(foreign))
target.rename(SHARED / "saved")
target.symlink_to(foreign)
read("merge", False)
target.unlink()
(SHARED / "saved").rename(target)
manifest = merge / "checks.sha256"
old = manifest.read_bytes()
manifest.write_bytes(b"".join(line for line in old.splitlines(True) if b"  SKILL.md" not in line))
read("merge", False)
run("--apply", "merge", "--refresh", expected=False)
manifest.write_bytes(old)
helper = target / "scripts/preflight.sh"
helper.write_text("replacement")
read("merge", False)
run("--apply", "merge", "--refresh", expected=False)
entries["mig-merge"]["skillFolderHash"] = digest(target)
save()
assert set(json.loads(run())["merge"]["hosts"].values()) == {"stale"}
run("--apply", "merge", expected=False)
run("--apply", "merge", "--refresh")
assert next(SHARED.parent.glob(".shortcut-backup-*/merge/checks.sha256")).read_bytes() == old
read("merge")
assert inventory()["skills"]["mig-merge"]["status"] == "tracked"
print("All 17 shortcuts, dispatch, recovery, conflicts, refresh and chain checks passed")
PY
