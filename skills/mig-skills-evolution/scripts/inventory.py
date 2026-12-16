#!/usr/bin/env python3
"""Read the global skills v3 lock and compare installed Git trees without writing an index."""
import argparse
import hashlib
import json
import os
import re
import stat
from datetime import date, timedelta
from pathlib import Path

NAME = r"[a-z0-9][a-z0-9_-]{0,95}"
SOURCE = r"[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*"
CLI = "1.11.0"
HOME = Path.home()
SHARED = HOME / ".agents/skills"


def host_roots(home, env):
    claude = Path(env.get("CLAUDE_CONFIG_DIR", "").strip() or home / ".claude")
    return {"codex": home / ".agents/skills", "claude-code": claude / "skills",
            "antigravity": home / ".gemini/config/skills"}


HOSTS = host_roots(HOME, os.environ)
STATE = os.environ.get("XDG_STATE_HOME")
LOCK = (Path(STATE) / "skills" if STATE else HOME / ".agents") / ".skill-lock.json"


def git_hash(kind, content):
    header = f"{kind} {len(content)}\0".encode()
    return hashlib.sha1(header + content).digest()


def tree(path):
    """Match skillFolderHash, including file names, subtrees and executable bits."""
    if path.is_symlink() or not path.is_dir():
        raise ValueError("unexpected path")
    entries = []
    for child in path.iterdir():
        mode = child.lstat().st_mode
        name = os.fsencode(child.name)
        if stat.S_ISDIR(mode):
            kind, digest, key = b"40000", tree(child), name + b"/"
        elif stat.S_ISREG(mode):
            kind = b"100755" if mode & 0o100 else b"100644"
            digest, key = git_hash("blob", child.read_bytes()), name
        else:
            raise ValueError("unsupported file")
        entries.append((key, kind + b" " + name + b"\0" + digest))
    return git_hash("tree", b"".join(row for _, row in sorted(entries)))


def digest(path):
    try:
        return tree(path).hex()
    except (OSError, ValueError):
        return "unverifiable"


def placement(path, shared):
    if path.is_symlink():
        try:
            if path.resolve(strict=True) == shared and shared.is_dir():
                return "linked"
        except (OSError, RuntimeError):
            pass
        return "unexpected-link"
    if not path.exists():
        return "missing"
    return "shared" if path == shared else "separate"


def lockfile():
    raw = LOCK.read_bytes() if LOCK.exists() else b""
    data = json.loads(raw) if LOCK.exists() else {"version": 3, "skills": {}}
    if data.get("version") != 3 or not isinstance(data.get("skills"), dict):
        raise ValueError("unsupported lock")
    return data, hashlib.sha256(raw).hexdigest()


def inventory(previous=None):
    lock, stamp = lockfile()
    names = set(lock["skills"])
    for root in HOSTS.values():
        if root.is_dir():
            names.update(p.name for p in root.iterdir() if p.is_dir() or p.is_symlink())
    rows = {}
    for name in sorted(names):
        if not re.fullmatch(NAME, name):
            continue
        entry = lock["skills"].get(name, {})
        shared = SHARED / name
        actual = digest(shared)
        expected = entry.get("skillFolderHash", "")
        source = entry.get("source", "")
        hosts = {h: placement(p / name, shared) for h, p in HOSTS.items()}
        prior = (previous or {}).get("skills", {}).get(name, {})
        if name not in lock["skills"]:
            status = "untracked"
        elif (entry.get("sourceType") != "github" or not re.fullmatch(SOURCE, source)
              or not re.fullmatch("[0-9a-f]{40}", expected) or actual == "unverifiable"
              or entry.get("installMode") or entry.get("skillName")):
            status = "unverifiable"
        elif actual != expected:
            status = "differs-from-lock"
        elif prior and (actual != prior.get("disk") or source != prior.get("source")
                        or entry.get("ref") != prior.get("ref")):
            status = "changed-since-verification"
        elif any(v in ("separate", "unexpected-link") for v in hosts.values()):
            status = "host-conflict"
        else:
            status = "tracked"
        rows[name] = dict(status=status, hosts=hosts, disk=actual, locked=expected,
                          source=source if re.fullmatch(SOURCE, source) else None,
                          commit=entry.get("commit"), ref=entry.get("ref"))
    return {"cli": CLI, "lock": stamp, "skills": rows, "unclassified": len(names) - len(rows)}


def window(mode, today):
    end = today if mode == "weekly" else today.replace(day=1)
    start = end - timedelta(days=7) if mode == "weekly" else (end - timedelta(days=1)).replace(day=1)
    return [start.isoformat(), end.isoformat()]


def chain(roots, conditions):
    from shortcuts import TARGETS
    rules = json.loads((Path(__file__).parent.parent / "references/chains.json").read_bytes())
    allowed = {key for groups in rules.values() for key in groups}
    if set(conditions) - allowed or any(not re.fullmatch(NAME, r) for r in roots):
        raise ValueError("invalid skill or condition")
    pending = list(roots)
    paths = set()
    while pending:
        item = pending.pop()
        if "/" in item:
            paths.add(item)
            paths.add(item.split("/")[0] + "/SKILL.md")
            continue
        if item in paths:
            continue
        paths.add(item)
        paths.add(item + "/SKILL.md")
        if item in TARGETS:
            pending.extend([TARGETS[item], item + "/checks.sha256", item + "/agents/openai.yaml"])
        for condition, requirements in rules.get(item, {}).items():
            if condition == "always" or condition in conditions:
                pending.extend(requirements)
    # Older releases implement these commands inline. A newer wrapper on any
    # host makes its companion file part of the release to check on all hosts.
    for caller, helper in (
        ("mig-merge/SKILL.md", "mig-merge/scripts/preflight.sh"),
        ("mig-review-findings/scripts/pr-threads.sh", "mig-review-findings/scripts/pr-threads.py"),
        ("mig-optimize-ci/scripts/ci-times.sh", "mig-optimize-ci/scripts/ci-times.py"),
    ):
        if caller not in paths:
            continue
        for root in HOSTS.values():
            path = root / caller
            if path.is_file() and os.access(path, os.R_OK) and Path(helper).name.encode() in path.read_bytes():
                paths.add(helper)
                break
    files = sorted(path for path in paths if "/" in path)
    return {"required": files, "missing": {
        host: [f for f in files if not (root / f).is_file() or not os.access(root / f, os.R_OK)]
        for host, root in HOSTS.items()}}


if __name__ == "__main__":
    from shortcuts import command_names, scan

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["weekly", "monthly"])
    parser.add_argument("--previous", type=Path)
    parser.add_argument("--commands", type=Path, help="host commands to check for collisions")
    parser.add_argument("--chain", action="append", default=[])
    parser.add_argument("--need", action="append", default=[])
    args = parser.parse_args()
    data = inventory(json.loads(args.previous.read_bytes()) if args.previous else None)
    commands = command_names(args.commands)
    data["shortcuts"] = scan(data, commands)
    data["command_hosts"] = sorted(commands)
    for name, result in data["shortcuts"].items():
        if "ready" in result["hosts"].values() and data["skills"][name]["status"] == "untracked":
            data["skills"][name]["status"] = "shortcut"
    data["window"] = window(args.mode, date.today())
    if args.mode == "monthly":
        args.need.append("monthly")
    data["chain"] = chain(args.chain or ["mig-skills-evolution"], args.need)
    print(json.dumps(data, indent=2))
