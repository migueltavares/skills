#!/usr/bin/env bash
# Measures GitHub Actions run times for mig-optimize-ci: the median wall time,
# queue time and time per job over recent successful runs.
#
# Usage:
#   ci-times.sh [--workflow <ci.yml>] [--branch <name>] [--event <pull_request>]
#               [--limit <20>] [--repo <owner/repo>]
#
# Wall time runs from the first job's start to the last job's end, so queue
# time before the first job is reported apart. Skipped jobs are left out.
# "reruns" counts runs that passed only on a later attempt, a sign of flaky
# tests or steps.
#
# Prints one JSON object:
#   {"runs": 20, "reruns": 1, "wall_s": 412, "queue_s": 9,
#    "jobs": [{"name": "tests", "median_s": 380, "runs": 20}, ...]}
#
# Exit codes: 0 measured, 1 no successful run matches, 5 invalid arguments or
# a gh call failed.

set -uo pipefail

die() { echo "ERROR $*" >&2; exit 5; }
command -v gh >/dev/null || die "gh is not installed"
command -v jq >/dev/null || die "jq is not installed"

limit=20 filters=() repo_args=()
while [ $# -gt 0 ]; do
    case $1 in
        --workflow|--branch|--event|--limit|--repo)
            [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value"
            case $1 in
                --limit) limit=$2 ;;
                --repo) repo_args=(--repo "$2") ;;
                *) filters+=("$1" "$2") ;;
            esac
            shift ;;
        -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
        *) die "unknown argument: $1" ;;
    esac
    shift
done
[[ $limit =~ ^[1-9][0-9]*$ ]] || die "--limit must be a positive number"

runs=$(gh run list "${repo_args[@]}" "${filters[@]}" --status success \
    --limit "$limit" --json databaseId,createdAt,attempt) || die "gh run list failed"
[ "$(jq length <<<"$runs")" -gt 0 ] || { echo "ERROR no successful run matches" >&2; exit 1; }

all="[]"
for id in $(jq -r '.[].databaseId' <<<"$runs"); do
    jobs=$(gh run view "$id" "${repo_args[@]}" --json jobs) || die "gh run view $id failed"
    all=$(jq -c --argjson id "$id" --argjson j "$jobs" '. + [{id: $id, jobs: $j.jobs}]' <<<"$all") \
        || die "run $id returned invalid JSON"
done

jq -n --argjson runs "$runs" --argjson all "$all" '
    def median: sort | if length == 0 then null
        elif length % 2 == 1 then .[(length - 1) / 2]
        else (.[length / 2 - 1] + .[length / 2]) / 2 end | round;
    def t: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    ($runs | map({key: (.databaseId | tostring), value: .}) | from_entries) as $meta
    | [ $all[]
        | {created: ($meta[.id | tostring].createdAt | t),
           jobs: [ .jobs[]
                   | select(.conclusion != "skipped" and (.startedAt // "") != "" and (.completedAt // "") != "")
                   | {name, st: (.startedAt | t), en: (.completedAt | t)} ]}
        | select(.jobs | length > 0) ] as $r
    | {runs: ($r | length),
       reruns: ([ $runs[] | select((.attempt // 1) > 1) ] | length),
       wall_s: ([ $r[] | ([.jobs[].en] | max) - ([.jobs[].st] | min) ] | median),
       queue_s: ([ $r[] | ([.jobs[].st] | min) - .created ] | median),
       jobs: ([ $r[].jobs[] | {name, s: (.en - .st)} ]
              | group_by(.name)
              | map({name: .[0].name, median_s: (map(.s) | median), runs: length})
              | sort_by(-.median_s))}
' || die "could not compute times"
