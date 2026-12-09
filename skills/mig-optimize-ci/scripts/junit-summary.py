#!/usr/bin/env python3
"""Summarize a JUnit XML report for mig-optimize-ci.

Usage:
  junit-summary.py <report.xml> [--top 20]

Prints one JSON object with the test count, the summed test time, and the
slowest tests and files:
  {"tests": 812, "time_s": 241.3,
   "slowest_tests": [{"test": "...", "file": "...", "time_s": 4.1}, ...],
   "slowest_files": [{"file": "...", "tests": 30, "time_s": 19.8}, ...]}

Test cases nest at any depth (PHPUnit nests suites inside suites). A case's
file comes from its "file" attribute, then its "classname".

Exit codes: 0 summarized, 2 unreadable report or invalid arguments.
"""
import json
import sys
import xml.etree.ElementTree as ET


def main(argv):
    args = argv[1:]
    top = 20
    if "--top" in args:
        i = args.index("--top")
        try:
            top = int(args[i + 1])
        except (IndexError, ValueError):
            return fail("--top needs a number")
        del args[i : i + 2]
    if len(args) != 1:
        return fail("usage: junit-summary.py <report.xml> [--top 20]")
    try:
        root = ET.parse(args[0]).getroot()
    except (OSError, ET.ParseError) as err:
        return fail(f"cannot read {args[0]}: {err}")

    tests, files = [], {}
    for case in root.iter("testcase"):
        try:
            secs = float(case.get("time") or 0)
        except ValueError:
            secs = 0.0
        where = case.get("file") or case.get("classname") or "unknown"
        name = case.get("name") or "?"
        cls = case.get("class") or case.get("classname") or ""
        tests.append({"test": f"{cls}::{name}" if cls else name, "file": where, "time_s": round(secs, 3)})
        entry = files.setdefault(where, {"file": where, "tests": 0, "time_s": 0.0})
        entry["tests"] += 1
        entry["time_s"] += secs

    for entry in files.values():
        entry["time_s"] = round(entry["time_s"], 3)
    print(json.dumps({
        "tests": len(tests),
        "time_s": round(sum(t["time_s"] for t in tests), 3),
        "slowest_tests": sorted(tests, key=lambda t: -t["time_s"])[:top],
        "slowest_files": sorted(files.values(), key=lambda f: -f["time_s"])[:top],
    }, indent=2))
    return 0


def fail(message):
    print(f"ERROR {message}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
