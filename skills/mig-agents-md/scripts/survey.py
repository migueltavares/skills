#!/usr/bin/env python3
"""Survey agent instruction files. Read-only: prints a report and changes nothing.

Usage: survey.py [--owner NAME]... [--depth N] [--sessions] [--json] FOLDER...
"""
import argparse
import collections
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import urlsplit

SKIP = {"node_modules", "vendor", ".git", ".cache", "dist", "build", "worktrees"}
CLAUDE = ("CLAUDE.md", ".claude/CLAUDE.md", "CLAUDE.local.md")
IMPORT = re.compile(r"(?m)^\s*@(?:\./|\.\./)?AGENTS\.md\s*$")
BOOST = re.compile(r"<laravel-boost-guidelines>.*?</laravel-boost-guidelines>", re.S)
CAPS = re.compile(r"\b(?:IMPORTANT|MUST|CRITICAL|ALWAYS|NEVER)\b")
LINK = re.compile(r"\]\(([^)\s#]+)(?:#[^)]*)?\)")


def git(folder, *args):
    safe = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "safe.bareRepository=explicit"]
    run = subprocess.run(["git", "--no-optional-locks", *safe, "-C", str(folder), *args], capture_output=True, text=True)
    return run.stdout.strip() if run.returncode == 0 else None


def uncommitted(folder):
    """Count changes, or None when the repo's own config names a program that `git status` would run."""
    config = git(folder, "config", "--show-scope", "--name-only", "--get-regexp", r"^(filter\..*|core\.fsmonitor)$") or ""
    if any(line.split("\t")[0] in ("local", "worktree") for line in config.splitlines()):
        return None
    status = git(folder, "status", "--porcelain")
    return None if status is None else len(status.splitlines())


def repo_name(url):
    """Return owner/name from a remote URL. The host and any credential never leave this function."""
    path = urlsplit(url).path if "://" in url else url.partition(":")[2]
    parts = path.strip("/").removesuffix(".git").split("/")
    return "/".join(parts) if len(parts) == 2 and all(re.fullmatch(r"[\w.-]+", part) for part in parts) else None


def read(path):
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None


def claude_files(folder):
    """CLAUDE files that count for this folder, nearest first. The user's own global file never does."""
    home = Path.home()
    found = []
    for level in (folder, *folder.parents):
        for name in CLAUDE:
            path = level / name
            if path.is_file() and not (level == home and name == ".claude/CLAUDE.md"):
                found.append(path)
    return found


def state(folder, agents):
    files = claude_files(folder)
    own = [f for f in files if f.parent == folder or f.parent == folder / ".claude"]
    if agents is None:
        return "claude-only", files
    if not files:
        return "agents-only", files
    target = (folder / "AGENTS.md").resolve()
    for file in files:
        if file.resolve() == target:
            return "import", files
    for file in own:
        if IMPORT.search(read(file) or ""):
            return "import", files
    if not own:
        return "blocked-above", files
    text = "".join(read(f) or "" for f in own)
    return ("link-only" if "AGENTS.md" in text and len(text) < 450 else "split"), files


def survey(folder):
    agents = read(folder / "AGENTS.md") if (folder / "AGENTS.md").is_file() else None
    kind, files = state(folder, agents)
    own = [f for f in files if f.parent in (folder, folder / ".claude")]
    texts = {"AGENTS.md": agents} if agents is not None else {}
    texts.update({str(f.relative_to(folder)): read(f) or "" for f in own})
    handwritten = {name: BOOST.sub("", text) for name, text in texts.items()}
    top = git(folder, "rev-parse", "--show-toplevel")
    missing = sorted({
        f"{name}: {link}" for name, text in handwritten.items() for link in LINK.findall(text)
        if "://" not in link and not link.startswith(("mailto:", "/", "~")) and not (folder / link).exists()
    })
    boost = None
    if (folder / "boost.json").is_file():
        try:
            boost = bool(json.loads(read(folder / "boost.json")).get("guidelines", False))
        except (ValueError, AttributeError):
            boost = "unreadable"
    return {
        "folder": str(folder),
        "repo": repo_name(git(folder, "remote", "get-url", "origin") or "") if top else None,
        "git": bool(top),
        "branch": git(folder, "branch", "--show-current") if top else None,
        "dirty": uncommitted(folder) if top else None,
        "tracked": (git(folder, "ls-files", "AGENTS.md", *CLAUDE) or "").splitlines() if top else [],
        "state": kind,
        "above": [str(f) for f in files if f not in own],
        "chars": {name: len(text) for name, text in texts.items()},
        "generated": {name: len(text) - len(handwritten[name]) for name, text in texts.items() if text != handwritten[name]},
        "boost_guidelines": boost,
        "capitals": sum(len(CAPS.findall(text)) for text in handwritten.values()),
        "missing_links": missing,
        "_paragraphs": {
            re.sub(r"\s+", " ", line.strip(" -*\t")) for text in handwritten.values()
            for line in text.splitlines() if len(line.strip()) >= 120
        },
    }


def discover(roots, depth):
    found = set()
    for root in roots:
        for here, folders, files in os.walk(root):
            path = Path(here)
            level = len(path.relative_to(root).parts)
            folders[:] = [] if level >= depth else sorted(
                f for f in folders if f not in SKIP and not (f.startswith(".") and f != ".claude"))
            if path.name == ".claude":
                folders[:] = []
                if "CLAUDE.md" in files:
                    found.add(path.parent)
            elif {"AGENTS.md", "CLAUDE.md", "CLAUDE.local.md"} & set(files):
                found.add(path)
    return sorted(found)


def sessions(rows):
    """Count which instruction files recorded Claude Code sessions loaded at startup. Reads paths only."""
    base = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "projects"
    for row in rows:
        folder = row["folder"]
        logs = base / re.sub(r"[^A-Za-z0-9]", "-", folder)
        counts = collections.Counter()
        for log in logs.glob("*.jsonl") if logs.is_dir() else []:
            with log.open(encoding="utf-8", errors="replace") as lines:
                for line in lines:
                    if '"instructions"' not in line:
                        continue
                    try:
                        note = json.loads(line).get("attachment") or {}
                    except (ValueError, AttributeError):
                        continue
                    if not isinstance(note, dict) or note.get("type") != "instructions":
                        continue
                    text = json.dumps(note)
                    names = [n for n in ("AGENTS.md", *CLAUDE) if f"{folder}/{n}" in text]
                    if names:
                        counts["+".join(names)] += 1
        row["sessions"] = dict(counts)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("folders", nargs="+", type=Path)
    parser.add_argument("--owner", action="append", default=[], help="keep only repos of this GitHub owner")
    parser.add_argument("--depth", type=int, default=3)
    parser.add_argument("--sessions", action="store_true", help="count what past Claude Code sessions loaded")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    roots = [f.expanduser().resolve() for f in args.folders]
    for root in roots:
        if not root.is_dir():
            parser.error(f"not a folder: {root}")
    rows = [survey(f) for f in discover(roots, args.depth)]
    skipped = []
    if args.owner:
        owners = {o.lower() for o in args.owner}
        skipped = [r["folder"] for r in rows if (r["repo"] or "/").split("/")[0].lower() not in owners]
        rows = [r for r in rows if r["folder"] not in skipped]
    places = collections.defaultdict(set)
    for row in rows:
        for paragraph in row.pop("_paragraphs"):
            places[paragraph].add(row["folder"])
    repeated = [{"text": text, "folders": sorted(where)}
                for text, where in sorted(places.items(), key=lambda i: (-len(i[1]), i[0])) if len(where) >= 3]
    if args.sessions:
        sessions(rows)
    if args.json:
        json.dump({"projects": rows, "repeated": repeated, "skipped": skipped}, sys.stdout, indent=2)
        print()
        return
    for row in rows:
        size = ", ".join(f"{name} {count}" for name, count in row["chars"].items())
        print(f"{row['state']:<14}{row['folder']}  [{row['repo'] or ('no remote' if row['git'] else 'no git')}]  {size}")
        if row["above"]:
            print(f"    above: {', '.join(row['above'])}")
        if row["generated"] or row["boost_guidelines"]:
            print(f"    generated: {row['generated'] or 'none'}, boost guidelines {row['boost_guidelines']}")
        if row["git"] and (row["dirty"] != 0 or row["branch"] != "main"):
            changes = "changes not checked, own filter or monitor" if row["dirty"] is None else f"{row['dirty']} uncommitted"
            print(f"    git: branch {row['branch'] or 'detached'}, {changes}")
        if row["capitals"]:
            print(f"    capitals: {row['capitals']}")
        for link in row["missing_links"]:
            print(f"    missing: {link}")
        if row.get("sessions"):
            print(f"    sessions: {row['sessions']}")
    if repeated:
        print("\nRepeated in 3 or more folders:")
        for item in repeated:
            print(f"  {len(item['folders'])}x  {item['text'][:150]}")
    if skipped:
        print(f"\nSkipped, other owner or no remote ({len(skipped)}):")
        for folder in skipped:
            print(f"  {folder}")


if __name__ == "__main__":
    main()
