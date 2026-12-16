#!/usr/bin/env python3
"""List lines that lose all coverage between two reports, for mig-optimize-ci.

Usage:
  coverage-diff.py <before.xml> <after.xml>

Reads Clover (PHPUnit, Jest) or Cobertura (pytest-cov, coverage.py) XML.
Run both reports in the same checkout, so file paths match: "before" with
the full suite, "after" with the deletion candidates removed.

Prints each file with the line ranges that were covered before and are not
covered after, such as "app/Billing/Invoice.php: 41-44, 58". Prints nothing
when no line lost coverage.

Exit codes: 0 no line lost coverage, 1 some lines lost coverage,
2 unreadable report or invalid arguments.
"""
import sys
import xml.etree.ElementTree as ET


def covered_lines(path):
    """Return {file: set(line numbers with at least one hit)}."""
    root = ET.parse(path).getroot()
    lines = {}
    if root.tag != "coverage":
        raise ValueError("expected Clover or Cobertura coverage")
    if root.find(".//project") is not None:
        # Clover: <file name="..."><line num="3" type="stmt" count="1"/></file>
        for node in root.iter("file"):
            name = node.get("path") or node.get("name")
            hits = lines.setdefault(name, set())
            for line in node.iter("line"):
                if line.get("type", "stmt") in ("stmt", "cond") and int(line.get("count", "0")) > 0:
                    hits.add(int(line.get("num")))
    else:
        # Cobertura: <class filename="..."><lines><line number="3" hits="1"/></lines></class>
        for node in root.iter("class"):
            hits = lines.setdefault(node.get("filename"), set())
            for line in node.iter("line"):
                if int(line.get("hits", "0")) > 0:
                    hits.add(int(line.get("number")))
    if not lines or not all(lines):
        raise ValueError("missing coverage files or file names")
    return lines


def ranges(numbers):
    out, start, prev = [], None, None
    for n in sorted(numbers):
        if start is None:
            start = prev = n
        elif n == prev + 1:
            prev = n
        else:
            out.append(f"{start}-{prev}" if start != prev else str(start))
            start = prev = n
    if start is not None:
        out.append(f"{start}-{prev}" if start != prev else str(start))
    return ", ".join(out)


def main(argv):
    if len(argv) != 3:
        print("ERROR usage: coverage-diff.py <before.xml> <after.xml>", file=sys.stderr)
        return 2
    try:
        before, after = covered_lines(argv[1]), covered_lines(argv[2])
        if not any(before.values()):
            raise ValueError("no covered lines in baseline")
    except (OSError, ET.ParseError, TypeError, ValueError) as err:
        print(f"ERROR cannot read coverage: {err}", file=sys.stderr)
        return 2

    lost = 0
    for name in sorted(before):
        gone = before[name] - after.get(name, set())
        if gone:
            lost += len(gone)
            print(f"{name}: {ranges(gone)}")
    return 1 if lost else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
