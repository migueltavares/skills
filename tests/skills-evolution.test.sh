#!/usr/bin/env bash
# Two weekly runs in a private home, including a real Git tree and a fake CLI.
set -euo pipefail
scripts="$(cd "$(dirname "$0")/../skills/mig-skills-evolution/scripts" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export HOME="$tmp/home" XDG_STATE_HOME="$tmp/state" XDG_CONFIG_HOME="$tmp/config"
export CLAUDE_CONFIG_DIR="$HOME/.claude" CODEX_HOME="$HOME/.codex" GEMINI_HOME="$HOME/.gemini"
export XDG_CACHE_HOME="$tmp/cache" npm_config_cache="$tmp/npm" PATH="$tmp/bin:$PATH"
mkdir -p bin state/skills home/{.agents,.claude,.gemini/config}/skills repo/skills/demo/scripts
git -C repo init -q
echo 'old' > repo/skills/demo/SKILL.md
echo 'run' > repo/skills/demo/scripts/check.sh
chmod +x repo/skills/demo/scripts/check.sh
git -C repo add skills
old=$(git -C repo write-tree)
oldtree=$(git -C repo rev-parse "$old:skills/demo")
cp -R repo/skills/demo home/.agents/skills/
echo 'new' > repo/skills/demo/SKILL.md
git -C repo add skills
release=$(git -C repo write-tree)
tree=$(git -C repo rev-parse "$release:skills/demo")
lock=state/skills/.skill-lock.json
cat > "$lock" <<JSON
{"version":3,"skills":{"demo":{"source":"owner/repo","sourceUrl":"https://github.com/owner/repo.git","sourceType":"github","skillPath":"skills/demo/SKILL.md","installedAt":"first","skillFolderHash":"$oldtree"}},"dismissed":{"note":true}}
JSON
cp "$lock" original
printf '%s\n' "$tree" "$release" > expected
cat > bin/npx <<'FAKE'
#!/usr/bin/env python3
import json, os, sys, shutil
from pathlib import Path
w = Path(__file__).parent.parent
a = sys.argv[1:]
assert a[:2] == ["--yes","skills@1.11.0"]
home = Path.home()
assert home != w / "home" and Path.cwd().parent == home
for key in ("XDG_STATE_HOME","XDG_CONFIG_HOME","XDG_CACHE_HOME","CLAUDE_CONFIG_DIR",
            "CODEX_HOME","GEMINI_HOME","npm_config_cache","TMPDIR"):
    assert Path(os.environ[key]).parent == home
if a[2] == "--version":
    print("1.11.0")
    sys.exit(0)
if a[2] == "--help":
    print("--agent --source --audit --symlink --json --skill --global")
    sys.exit(0)
p = home / ".agents/skills/demo"
mode = (w / "mode").read_text().strip()
lock = home / "state/skills/.skill-lock.json"
if a[2] == "update":
    assert a[3:] == ["-g","demo","--source","owner/repo","--no-telemetry","--no-config","--audit"]
    if mode == "warn": print("SKILLS_AUDIT_FLAGGED",file=sys.stderr)
    if mode == "skip": print("Skipped security assessments for owner/repo")
    assert lock.is_file() and not p.is_symlink()
    (p / "SKILL.md").write_text("new\n")
    sys.exit(0)
assert a[2:7] == ["add","owner/repo","-g","--skill","demo"]
assert "--audit" in a
shutil.copytree(w / "repo/skills/demo",p,dirs_exist_ok=True)
for path in (home/".claude/skills/demo",home/".gemini/config/skills/demo"):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.symlink_to(p)
tree, commit = (w / "expected").read_text().split()
data = json.loads((w / "original").read_text())
entry = data["skills"]["demo"]
entry.update(commit=commit,skillFolderHash=tree,installedAt="now")
if mode == "moved": entry["commit"] = "0"*40
if mode == "ref": entry["ref"] = "main"
if mode == "drift": (p/"SKILL.md").write_text("oops")
if mode == "race": (w/"home/.agents/skills/demo/race").touch()
lock.parent.mkdir(parents=True,exist_ok=True)
lock.write_text(json.dumps(data))
audit = {"flagged":mode=="flag","gen":"safe","socket":"0 alerts","snyk":"low"}
print(json.dumps([{"name":"demo","scope":"global","status":"installed",
                   "security":None if mode=="unknown" else audit}]))
FAKE
chmod +x bin/npx
snapshot() { python3 -B "$scripts/inventory.py" weekly "$@" > snapshot; }
run() {
    python3 -B "$scripts/update.py" snapshot owner/repo demo "$release" "$tree" \
      --hosts codex claude-code antigravity "$@"
}
held() {
    if run --apply > out 2>&1; then echo "should hold: $1"; exit 1; fi
    grep -q '^HOLD' out
}
snapshot
jq -e --arg old "$oldtree" '.skills.demo.disk == $old and .skills.demo.status=="tracked"' snapshot >/dev/null
cp snapshot previous
for reason in warn skip flag unknown moved ref drift race; do
    echo "$reason" > mode
    held "$reason"
    cmp original "$lock"
    test ! -e home/.claude/skills/demo
    grep -qx old home/.agents/skills/demo/SKILL.md
done
rm home/.agents/skills/demo/race
echo ok > mode
touch home/.agents/skills/demo/extra
snapshot
held edited
rm home/.agents/skills/demo/extra
ln -s missing home/.claude/skills/demo
snapshot
held conflict
unlink home/.claude/skills/demo
snapshot
run
cmp original "$lock"
test ! -e home/.gemini/config/skills/demo
touch "$lock.lock"
held concurrent
rm "$lock.lock"
chmod 400 "$lock"
held readonly
chmod 600 "$lock"
# Interrupt on each side of the lock rename. Files, links and lock must agree.
PYTHONPATH="$scripts" python3 -B - <<'PY'
from pathlib import Path
from unittest.mock import patch
from types import SimpleNamespace
import inventory, update
tree, release = Path("expected").read_text().split()
args = SimpleNamespace(baseline=Path("snapshot"), name="demo", source="owner/repo",
                       hosts=list(inventory.HOSTS), tree=tree, release=release)
entry = inventory.lockfile()[0]["skills"]["demo"]
entry.update(commit=release, skillFolderHash=tree)
replace = Path.replace
for committed in (False, True):
    def interrupt(self, target):
        if committed:
            replace(self, target)
        raise KeyboardInterrupt
    with patch.object(Path, "replace", interrupt):
        try:
            update.promote(args, Path("repo/skills/demo"), entry)
            raise AssertionError("missed interrupt")
        except KeyboardInterrupt:
            pass
    row = inventory.inventory()["skills"]["demo"]
    assert row["status"] == "tracked" and (row["disk"] == tree) == committed
    assert (row["hosts"]["claude-code"] == "linked") == committed
PY
cmp home/.claude/skills/demo/SKILL.md repo/skills/demo/SKILL.md
cmp home/.gemini/config/skills/demo/SKILL.md repo/skills/demo/SKILL.md
jq -e '.dismissed.note and .skills.demo.installedAt=="first"' "$lock" >/dev/null
held stale
snapshot --previous previous
held prior
snapshot
cp snapshot verified
echo 'Weekly pilot 1 passed'
unlink home/.gemini/config/skills/demo
snapshot --previous verified
run --apply
test -L home/.gemini/config/skills/demo
snapshot --previous verified
cmp snapshot verified
cp "$lock" verified-lock
backups=$(find home/.agents -name '.skills-backup-*' | wc -l)
run --apply | grep -q '^Already current'
cmp "$lock" verified-lock
test "$backups" = "$(find home/.agents -name '.skills-backup-*' | wc -l)"
echo flag > mode
held flagged-repeat
echo ok > mode
echo 'Weekly pilot 2 passed'
jq 'del(.skills.demo)' original > "$lock"
snapshot
held untracked
mv home/.agents/skills/demo saved
unlink home/.gemini/config/skills/demo
unlink home/.claude/skills/demo
snapshot
run --apply
cmp home/.claude/skills/demo/SKILL.md repo/skills/demo/SKILL.md
PYTHONPATH="$scripts" python3 -B - <<'PY'
from datetime import date
from inventory import chain, window, HOSTS, SHARED
basic = chain(["mig-merge"], [])
assert "mig-merged/scripts/cleanup.sh" in basic["missing"]["codex"]
assert "mig-review-findings/SKILL.md" not in basic["required"]
extended = chain(["mig-merge"], ["fallback", "relay", "delegation"])
assert "mig-review-findings/scripts/pr-threads.sh" in extended["required"]
assert "mig-orchestrator/references/models.md" in extended["required"]
helpers = {"mig-merge/SKILL.md": "mig-merge/scripts/preflight.sh",
           "mig-review-findings/scripts/pr-threads.sh": "mig-review-findings/scripts/pr-threads.py",
           "mig-optimize-ci/scripts/ci-times.sh": "mig-optimize-ci/scripts/ci-times.py"}
for caller, helper in helpers.items():
    assert helper not in extended["required"]
    path = SHARED / caller
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(helper)
for missing in chain(["mig-merge", "mig-optimize-ci"], ["fallback"])["missing"].values():
    assert set(helpers.values()) <= set(missing)
for shortcut, script in (("merged", "cleanup.sh"), ("mockup", "check.mjs"), ("pt-pt", "check-pt.sh")):
    skill = "mig-" + shortcut
    helper = f"{skill}/scripts/{script}"
    for root in HOSTS.values():
        for file in (f"{skill}/SKILL.md", helper, f"{shortcut}/SKILL.md",
                     f"{shortcut}/checks.sha256", f"{shortcut}/agents/openai.yaml"):
            path = root / file
            path.parent.mkdir(parents=True, exist_ok=True)
            path.touch()
    for name in (skill, shortcut):
        assert chain([name], [])["missing"] == {host: [] for host in HOSTS}, name
        for host, root in HOSTS.items():
            (root / helper).unlink()
            expected = {key: [helper] if key == host else [] for key in HOSTS}
            assert chain([name], [])["missing"] == expected, (name, host, helper)
            (root / helper).touch()
assert "mig-review-findings/SKILL.md" in chain(["mig-skills-evolution"], ["monthly"])["required"]
assert "mig-council/SKILL.md" not in chain(["mig-skills-evolution"], [])["required"]
assert window("weekly",date(2026,1,1)) == ["2025-12-25","2026-01-01"]
assert window("monthly",date(2024,3,7)) == ["2024-02-01","2024-03-01"]
PY
echo 'Named add and date boundaries passed'
