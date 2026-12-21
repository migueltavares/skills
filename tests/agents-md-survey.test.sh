#!/usr/bin/env bash
# Runs the instruction file survey against throwaway projects.
set -eu
repo="$(cd "$(dirname "$0")/.." && pwd)"
survey="$repo/skills/mig-agents-md/scripts/survey.py"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" CLAUDE_CONFIG_DIR="$tmp/home/.claude" GIT_CONFIG_GLOBAL=/dev/null
root="$HOME/projects"
mkdir -p "$HOME/.claude" "$root"
echo global > "$HOME/.claude/CLAUDE.md"

project() { mkdir -p "$root/$1"; printf '%s\n' "${2-Facts.}" > "$root/$1/AGENTS.md"; }
shared="This paragraph is long enough to count as repeated guidance, and the same words appear in three separate projects on this machine."
project alone "$shared"
project linked "$shared"; echo 'Read [AGENTS.md](AGENTS.md) first.' > "$root/linked/CLAUDE.md"
project imported "$shared"; echo '@AGENTS.md' > "$root/imported/CLAUDE.md"
project symlinked; ln -s AGENTS.md "$root/symlinked/CLAUDE.md"
project split; printf 'Other facts.\n%.0s' $(seq 60) > "$root/split/CLAUDE.md"
project local; echo 'Mine.' > "$root/local/CLAUDE.local.md"
project parent; echo '@AGENTS.md' > "$root/parent/CLAUDE.md"; project parent/child
mkdir -p "$root/claude/.claude"; echo x > "$root/claude/.claude/CLAUDE.md"
project node_modules/dep
project boosted $'You MUST read [gone](docs/gone.md).\n<laravel-boost-guidelines>\nYou MUST not count.\n</laravel-boost-guidelines>'
echo '{"guidelines": true}' > "$root/boosted/boost.json"
git -C "$root/alone" init -q -b main
git -C "$root/alone" remote add origin https://user:hunter2@github.com/Mine/alone.git
mkdir -p "$HOME/.claude/projects/$(printf %s "$root/linked" | sed 's/[^A-Za-z0-9]/-/g')"
log="$HOME/.claude/projects/$(printf %s "$root/linked" | sed 's/[^A-Za-z0-9]/-/g')/a.jsonl"
printf '%s\n' "{\"attachment\":{\"type\":\"instructions\",\"files\":[\"$root/linked/CLAUDE.md\"]}}" 'not json "instructions"' > "$log"

# A repo's own config must not run commands, and a remote must never print a credential.
project hostile; git -C "$root/hostile" init -q -b main
git -C "$root/hostile" config core.fsmonitor "touch $tmp/ran-fsmonitor; false"
git -C "$root/hostile" remote add origin https://user:hunter3@example.test/name.git
project filtered; git -C "$root/filtered" init -q -b main
echo '* filter=evil' > "$root/filtered/.gitattributes"
git -C "$root/filtered" add AGENTS.md
git -C "$root/filtered" config filter.evil.clean "touch $tmp/ran-filter; cat"
echo changed >> "$root/filtered/AGENTS.md"
git -C "$root/filtered" remote add origin git@github.com:Mine/filtered.git
project nested; git -C "$root/nested" init -q -b main
git init -q -b main "$tmp/module"
echo '* filter=evil' > "$tmp/module/.gitattributes"; echo one > "$tmp/module/file"
git -C "$tmp/module" add .
git -C "$tmp/module" -c user.name=t -c user.email=t@example.test commit -qm one
git -C "$root/nested" -c protocol.file.allow=always submodule --quiet add "$tmp/module" inner
git -C "$root/nested/inner" config filter.evil.clean "touch $tmp/ran-submodule; cat"
echo two >> "$root/nested/inner/file"

before=$(find "$root" -type f -exec sha256sum {} + | sort)
python3 "$survey" --json --sessions "$root" > "$tmp/out.json"
[ "$before" = "$(find "$root" -type f -exec sha256sum {} + | sort)" ] || { echo "FAIL: survey changed a file"; exit 1; }
for ran in "$tmp"/ran-*; do [ ! -e "$ran" ] || { echo "FAIL: repo config ran a command: ${ran##*/}"; exit 1; }; done
python3 - "$tmp/out.json" "$root" <<'PY'
import json, sys
data = json.load(open(sys.argv[1])); root = sys.argv[2] + "/"
rows = {p["folder"].replace(root, ""): p for p in data["projects"]}
want = {"alone": "agents-only", "linked": "link-only", "imported": "import", "symlinked": "import", "split": "split",
        "local": "split", "parent": "import", "parent/child": "blocked-above", "claude": "claude-only", "boosted": "agents-only",
        "hostile": "agents-only", "filtered": "agents-only", "nested": "agents-only"}
assert {k: v["state"] for k, v in rows.items()} == want, {k: v["state"] for k, v in rows.items()}
assert rows["boosted"]["capitals"] == 1 and rows["boosted"]["generated"]["AGENTS.md"] > 0
assert rows["boosted"]["boost_guidelines"] is True
assert rows["boosted"]["missing_links"] == ["AGENTS.md: docs/gone.md"]
assert rows["alone"]["repo"] == "Mine/alone" and "hunter" not in json.dumps(data)
assert rows["hostile"]["repo"] is None and rows["filtered"]["repo"] == "Mine/filtered"
assert rows["linked"]["sessions"] == {"CLAUDE.md": 1}
assert [len(r["folders"]) for r in data["repeated"]] == [3]
PY
python3 "$survey" --owner mine "$root" > "$tmp/out.txt"
grep -q "Mine/alone" "$tmp/out.txt" || { echo "FAIL: owner filter lost its repo"; exit 1; }
grep -q "^Skipped, other owner or no remote (11)" "$tmp/out.txt" || { echo "FAIL: skipped folders not listed"; exit 1; }
if python3 "$survey" "$root/nowhere" 2>/dev/null; then echo "FAIL: accepted a missing folder"; exit 1; fi
echo "agents-md survey: ok"
