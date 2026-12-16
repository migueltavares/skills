#!/usr/bin/env python3
"""Rehearse one approved global skill in isolation. Promote only the reviewed Git tree."""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from contextlib import contextmanager
from pathlib import Path

sys.dont_write_bytecode = True
from inventory import CLI, HOSTS, LOCK, NAME, SHARED, SOURCE, digest, host_roots, inventory, lockfile, placement


def require(ok, reason):
    if not ok:
        raise SystemExit("HOLD " + reason)


def verify_entry(entry, args):
    source = "https://github.com/" + args.source
    require(entry["source"] == args.source and entry["sourceType"] == "github"
            and entry["sourceUrl"] in (source, source + ".git")
            and not any(entry.get(k) for k in ("ref", "installMode", "skillName", "sourceBaseUrl")),
            "unsupported source, ref, rename or copy mode")
    require(re.fullmatch(r"(?:[\w.-]+/)*SKILL\.md", entry["skillPath"])
            and ".." not in entry["skillPath"], "unexpected source path")


def check_baseline(args):
    snapshot = json.loads(args.baseline.read_bytes())
    now = inventory()
    require(now["lock"] == snapshot["lock"] and snapshot["cli"] == CLI, "lock or CLI changed")
    old = snapshot["skills"].get(args.name)
    row = now["skills"].get(args.name)
    require(row == old and (row is None or row["status"] == "tracked"),
            "local change, host conflict, untracked or unverifiable skill")
    for p in (LOCK, *HOSTS.values()):
        require(p.is_absolute() and p.resolve() == p, "ambiguous lock or host directory")
    for host, root in HOSTS.items():
        state = placement(root / args.name, SHARED / args.name)
        require(state in ("missing", "shared", "linked") and
                (host in args.hosts or state == "missing"), "unexpected or unapproved host")
    require(LOCK.is_file() and SHARED.is_dir() and "codex" in args.hosts,
            "requires an existing canonical global installation")
    if row:
        verify_entry(lockfile()[0]["skills"][args.name], args)
    return now


def rehearse(args, root):
    # No inherited config, user cache, project, lock or live symlinks.
    env = {"PATH": os.environ["PATH"], "HOME": str(root), "GIT_TERMINAL_PROMPT": "0"}
    for var, rel in {"XDG_STATE_HOME": "state", "XDG_CONFIG_HOME": "config",
                     "XDG_CACHE_HOME": "cache", "npm_config_cache": "npm",
                     "CLAUDE_CONFIG_DIR": ".claude", "CODEX_HOME": ".codex",
                     "GEMINI_HOME": ".gemini", "TMPDIR": "tmp"}.items():
        (root / rel).mkdir()
        env[var] = str(root / rel)
    cwd = root / "work"
    cwd.mkdir()

    def cli(*command):
        if command[0] in ("add", "update"):
            command += ("--no-telemetry", "--no-config", "--audit")
        result = subprocess.run(["npx", "--yes", "skills@" + CLI, *command], cwd=cwd,
                                env=env, stdin=subprocess.DEVNULL, capture_output=True,
                                text=True, timeout=180, check=True)
        require(not re.search(r"SKILLS_AUDIT_|Security audits on skills.sh flag|Skipped security assessments",
                              result.stdout + result.stderr, re.IGNORECASE), "CLI audit warning")
        return result.stdout

    require(cli("--version").strip() == CLI, "unexpected CLI version")
    help_text = cli("--help")
    require(all(flag in help_text for flag in ("--source", "--global", "--skill", "--agent",
                                               "--symlink", "--json", "--audit")), "CLI lacks flags")
    name = args.name
    stage = root / ".agents/skills" / name
    mirror = root / "state/skills/.skill-lock.json"
    old = lockfile()[0]["skills"].get(name)
    if old:
        shutil.copytree(SHARED / name, stage, symlinks=True)
        require(digest(stage) == old["skillFolderHash"], "copied tree differs")
        mirror.parent.mkdir(parents=True)
        mirror.write_text(json.dumps({"version": 3, "skills": {name: old}}))
        cli("update", "-g", name, "--source", args.source)
        require(digest(stage) == args.tree, "update fetched a different tree")

    # Named add supplies structured audit results and tests missing host links.
    # Preserve default branch tracking and reject a moved release.
    results = json.loads(cli("add", args.source, "-g", "--skill", name, "-a", *args.hosts,
                             "--symlink", "--json", "--yes"))
    require(len(results) == 1 and results[0]["name"] == name
            and results[0]["status"] == "installed" and results[0]["scope"] == "global"
            and results[0].get("ref") is None, "unexpected install result")
    audit = results[0].get("security") or {}
    require(audit, "security audit unavailable")
    require(audit.get("flagged") is False and not audit.get("findings"), "flagged security audit")
    require(audit.get("socket") == "0 alerts"
            and all(audit.get(k) in ("safe", "low") for k in ("gen", "snyk")),
            "provider results incomplete or unsafe")
    entry = json.loads(mirror.read_bytes())["skills"][name]
    verify_entry(entry, args)
    require(not old or entry["skillPath"] == old["skillPath"], "source path changed")
    require(entry["commit"] == args.release and entry["skillFolderHash"] == args.tree
            and digest(stage) == args.tree and (stage / "SKILL.md").is_file(), "release mismatch")
    for host in args.hosts:
        path = host_roots(root, env)[host] / name
        require(placement(path, stage) in ("linked", "shared"), "missing staged host link")
    return stage, entry


@contextmanager
def locked():
    # The CLI can replace a stale mutex. Never remove another writer's lock.
    mutex = Path(str(LOCK) + ".lock")
    with mutex.open("x") as handle:
        def owned():
            return mutex.exists() and os.path.samestat(mutex.stat(), os.fstat(handle.fileno()))
        try:
            yield owned
        finally:
            if owned():
                mutex.unlink()


def promote(args, stage, entry):
    # Prepare the backup and replacement outside the CLI's short write lock.
    require(os.access(LOCK, os.W_OK) and LOCK.stat().st_mode & 0o222, "read-only lock")
    check_baseline(args)
    name = args.name
    live = SHARED / name
    backup = Path(tempfile.mkdtemp(prefix=".skills-backup-", dir=SHARED.parent))
    saved = backup / "previous"
    saved_lock = backup / "lock"
    shutil.copyfile(LOCK, saved_lock)
    data = json.loads(saved_lock.read_bytes())
    old = data["skills"].get(name)
    if old:
        entry["installedAt"] = old["installedAt"]
    data["skills"][name] = entry
    prepared = backup / "ready"
    shutil.copytree(stage, prepared, symlinks=True)
    require(digest(prepared) == args.tree, "prepared tree differs")
    created = []
    print("Private recovery directory", backup.name, flush=True)
    with tempfile.TemporaryDirectory(dir=LOCK.parent) as temp:
        new_lock = Path(temp) / "new"
        new_lock.write_text(json.dumps(data, sort_keys=True, indent=2) + "\n")
        check_baseline(args)
        with locked() as owned:
            require(LOCK.read_bytes() == saved_lock.read_bytes(), "lock changed")
            require((old and digest(live) == old["skillFolderHash"]) or
                    (not old and not os.path.lexists(live)), "destination changed")
            try:
                if old and old["skillFolderHash"] != args.tree:
                    live.rename(saved)
                if not live.exists():
                    prepared.rename(live)
                for host in args.hosts:
                    path = HOSTS[host] / name
                    if placement(path, live) == "missing":
                        path.parent.mkdir(parents=True, exist_ok=True)
                        path.symlink_to(os.path.relpath(live, path.parent))
                        created.append(path)
                require(digest(live) == args.tree and all(
                    placement(HOSTS[h] / name, live) in ("shared", "linked") for h in args.hosts
                ), "post-install verification failed")
                require(owned() and LOCK.read_bytes() == saved_lock.read_bytes(), "lock changed")
                new_lock.replace(LOCK)
            except BaseException:
                # A signal can arrive after rename succeeds, before Python returns.
                # Once the new lock is in place the new files belong to it.
                if not new_lock.exists():
                    raise
                for path in reversed(created):
                    if placement(path, live) == "linked":
                        path.unlink()
                if not prepared.exists() and digest(live) == args.tree:
                    live.rename(prepared)
                if saved.exists() and not live.exists():
                    saved.rename(live)
                raise
        require(lockfile()[0]["skills"][name] == entry and digest(live) == args.tree,
                "post-write drift, inspect backup")


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("source")
    parser.add_argument("name")
    parser.add_argument("release", help="full default branch commit")
    parser.add_argument("tree", help="Git tree ID for the reviewed skill at that commit")
    parser.add_argument("--hosts", nargs="+", required=True, choices=HOSTS)
    parser.add_argument("--apply", action="store_true", help="promote after explicit approval")
    args = parser.parse_args()
    require(re.fullmatch(NAME, args.name) and re.fullmatch(SOURCE, args.source)
            and all(re.fullmatch("[0-9a-f]{40}", s) for s in (args.release, args.tree)),
            "invalid name, source or object ID")
    os.umask(0o077)
    before = check_baseline(args)
    with tempfile.TemporaryDirectory() as tmp:
        try:
            stage, entry = rehearse(args, Path(tmp))
        finally:
            require(inventory() == before, "live state changed during rehearsal")
        if args.apply:
            row = before["skills"].get(args.name)
            if row and row["disk"] == args.tree and all(
                row["hosts"][host] in ("shared", "linked") for host in args.hosts
            ):
                print("Already current", args.name, args.tree)
                return
            promote(args, stage, entry)
    print("Applied" if args.apply else "Rehearsed", args.name, args.tree)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as error:
        sys.exit("HOLD incomplete rehearsal or write. Check recovery state. " + type(error).__name__)
