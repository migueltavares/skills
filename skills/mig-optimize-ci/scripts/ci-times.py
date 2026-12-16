"""Measure GitHub Actions history or one set of comparable workflow attempts.

History lists recent successful runs for diagnosis. For a measurement supply
a full --commit, numeric --workflow, --event, each --expect-job and at least
three --sample entries. Supply cache states verified in the attempt logs.

Exit 0 for a report, 1 for inconclusive data, 5 for usage or history lookup errors.
"""
import argparse
import json
import re
import subprocess
import sys
from collections import defaultdict
from datetime import datetime
from statistics import median


class Parser(argparse.ArgumentParser):
    def error(self, message):
        self.exit(5, f"ERROR {message}\n")


def arguments():
    parser = Parser(description=__doc__, prog="ci-times.sh", allow_abbrev=False)
    parser.add_argument("--repo")
    parser.add_argument("--workflow", help="file or ID for history, ID for samples")
    parser.add_argument("--event")
    parser.add_argument("--branch")
    parser.add_argument("--limit", type=int, help="history only, default 20")
    parser.add_argument("--commit")
    parser.add_argument("--expect-job", action="append", default=[], metavar="NAME")
    parser.add_argument("--sample", action="append", default=[], metavar="ID:ATTEMPT:warm|cold|off")
    args = parser.parse_args()
    args.history = not (args.commit is not None or args.expect_job or args.sample)
    if args.limit is not None and (not args.history or args.limit < 1):
        parser.error("--limit expects a positive number in history mode")
    return args


def gh(args, *command):
    repo = ["--repo", args.repo] if args.repo else []
    result = subprocess.run(["gh", "run", *command, *repo], stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, check=True)
    return json.loads(result.stdout)


def requests(args):
    if args.history:
        filters = []
        for field in ("workflow", "branch", "event"):
            if getattr(args, field):
                filters.extend(["--" + field, getattr(args, field)])
        runs = gh(args, "list", *filters, "--status", "success", "--limit", str(args.limit or 20),
                  "--json", "databaseId,attempt")
        if not runs:
            raise ValueError("no successful run matches")
        return [(run["databaseId"], run["attempt"], None) for run in runs]

    if not (re.fullmatch("[0-9a-f]{40}", args.commit or "") and
            re.fullmatch("[1-9][0-9]*", args.workflow or "") and args.event):
        raise ValueError("need a full commit SHA, workflow ID and event")
    if not args.expect_job or len(set(args.expect_job)) != len(args.expect_job):
        raise ValueError("expected jobs must be present and distinct")
    samples = []
    for sample in args.sample:
        match = re.fullmatch("([1-9][0-9]*):([1-9][0-9]*):(warm|cold|off)", sample)
        if not match:
            raise ValueError("need a run ID, attempt and verified cache state per sample")
        samples.append((int(match[1]), int(match[2]), match[3]))
    if len(samples) < 3:
        raise ValueError("need at least three attempts")
    if len({cache for _, _, cache in samples}) != 1:
        raise ValueError("measure each cache state separately")
    return samples


def timestamp(value):
    if isinstance(value, str) and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z", value):
        try:
            dt = datetime.fromisoformat(value[:-1] + "+00:00")
            if dt.year >= 1970:
                return dt
        except ValueError:
            pass
    return None


def seconds(end, start):
    return (end - start).total_seconds()


def measure(args, run_id, attempt, cache, job_ids):
    fields = "databaseId,attempt,headSha,workflowDatabaseId,event,headBranch,status,conclusion,startedAt,jobs"
    run = gh(args, "view", str(run_id), "--attempt", str(attempt), "--json", fields)
    if (run["databaseId"], run["attempt"], run["status"], run["conclusion"]) != (
            run_id, attempt, "completed", "success"):
        raise ValueError("attempt identity or result differs")
    if not args.history and (run["headSha"], str(run["workflowDatabaseId"]), run["event"]) != (
            args.commit, args.workflow, args.event):
        raise ValueError("commit, workflow or event differs")
    if args.branch and run["headBranch"] != args.branch:
        raise ValueError("branch differs")

    durations = {}
    starts, ends = [], []
    for job in run["jobs"]:
        if job["conclusion"] == "skipped":
            continue
        name, job_id = job["name"], job["databaseId"]
        if not isinstance(name, str) or not name or type(job_id) is not int or job_id < 1:
            raise ValueError("invalid job ID or name")
        if job_id in job_ids or name in durations:
            raise ValueError("missing or duplicate job ID or name")
        job_ids.add(job_id)
        if job["status"] != "completed" or job["conclusion"] != "success":
            raise ValueError("job did not succeed")
        start, end = timestamp(job["startedAt"]), timestamp(job["completedAt"])
        if not start or not end or end < start:
            raise ValueError("invalid job times")
        durations[name] = seconds(end, start)
        starts.append(start)
        ends.append(end)
    if not durations or (not args.history and set(durations) != set(args.expect_job)):
        raise ValueError("completed jobs differ from expected work")
    first = min(starts)
    wall = seconds(max(ends), first)
    if wall <= 0:
        raise ValueError("no measurable job time")
    # createdAt belongs to the original run, even hours later on a rerun.
    started = timestamp(run.get("startedAt"))
    return {"id": run_id, "attempt": attempt, "cache": cache, "head_sha": run["headSha"],
            "workflow_id": run["workflowDatabaseId"], "event": run["event"], "jobs": durations,
            "wall_s": wall, "first_job_lag_s": seconds(first, started) if started and started <= first else None}


def report(args):
    samples, seen, job_ids = [], set(), set()
    for run_id, attempt, cache in requests(args):
        if any(type(n) is not int or n < 1 for n in (run_id, attempt)):
            raise ValueError("invalid run ID or attempt")
        if (run_id, attempt) in seen:
            raise ValueError("duplicate attempt")
        seen.add((run_id, attempt))
        samples.append(measure(args, run_id, attempt, cache, job_ids))

    jobs = defaultdict(list)
    for sample in samples:
        for name, duration in sample["jobs"].items():
            jobs[name].append(duration)
    times = [{"name": name, "median_s": median(values), "range_s": [min(values), max(values)],
              "attempts": len(values), "runs": len({s["id"] for s in samples if name in s["jobs"]})}
             for name, values in jobs.items()]
    walls = [sample["wall_s"] for sample in samples]
    lags = [sample["first_job_lag_s"] for sample in samples]
    return {"status": "history" if args.history else "measured",
            "cache": samples[0]["cache"],
            "runs": len({sample["id"] for sample in samples}), "attempts": len(samples),
            "reruns": sum(sample["attempt"] > 1 for sample in samples),
            "wall_s": median(walls), "wall_range_s": [min(walls), max(walls)],
            "queue_s": None, "first_job_lag_s": median(lags) if None not in lags else None,
            "jobs": sorted(times, key=lambda job: -job["median_s"]), "samples": samples}


def main():
    args = arguments()
    try:
        result = report(args)
    except OSError:
        print("ERROR cannot run gh", file=sys.stderr)
        return 5
    except subprocess.CalledProcessError:
        if args.history:
            print("ERROR gh history lookup failed", file=sys.stderr)
            return 5
        result = {"status": "inconclusive", "reason": "gh could not read a requested attempt"}
    except (KeyError, TypeError, json.JSONDecodeError):
        result = {"status": "inconclusive", "reason": "incomplete workflow data"}
    except ValueError as err:
        result = {"status": "inconclusive", "reason": str(err)}
    print(json.dumps(result, indent=2))
    return int(result["status"] == "inconclusive")


if __name__ == "__main__":
    sys.exit(main())
