#!/usr/bin/env bash
# Reads and answers a PR's review threads for mig-review-findings and the
# mig-merge gate.
#
# Usage:
#   pr-threads.sh collect <pr> [--repo <owner/repo>]
#       Prints one JSON object: headRefOid, reviewDecision, the unresolved
#       threads (every page), review bodies that say something, PR comments,
#       and "complete": false with the reasons when anything was cut short.
#   pr-threads.sh respond <pr> <actions.json> [--repo <owner/repo>]
#       Replies to threads and resolves them. The file holds
#       [{"threadId":"...","headRefOid":"...","digest":"...","body":"...","resolve":true}].
#       Write it with a file tool: reply text never passes through the shell.
#       Use a private directory per PR. Retry there with the same actions.
#       The helper saves IDs and hashes beside the file to reconcile partial replies.
#
# Exit codes: 0 done, 1 a gh call failed or the input was wrong.

set -uo pipefail

die() { echo "ERROR $*" >&2; exit 1; }
command -v gh >/dev/null || die "gh is not installed"
command -v python3 >/dev/null || die "python3 is not installed"

cmd=${1:-}; pr=${2:-}
if [[ -z "$cmd" || -z "$pr" ]]; then sed -n '2,15p' "$0"; exit 1; fi
shift 2
file=""
repo=""
while [ $# -gt 0 ]; do
    case $1 in
        --repo) [ -n "${2:-}" ] || die "--repo needs <owner/repo>"; repo=$2; shift ;;
        *) [ -z "$file" ] || die "unexpected argument"; file=$1 ;;
    esac
    shift
done
pr=${pr#\#}
[[ "$pr" =~ ^[1-9][0-9]*$ ]] || die "PR number expected, got $pr"
if [ -z "$repo" ]; then
    repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner) || die "cannot tell the repo; pass --repo"
fi
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "expected owner/repo"
case $cmd in
    collect) [ -z "$file" ] || die "collect takes no actions file" ;;
    respond) [ -f "$file" ] || die "respond needs an actions file" ;;
    *) die "unknown command: $cmd" ;;
esac
umask 077
exec python3 -I "$(dirname "${BASH_SOURCE[0]}")/pr-threads.py" "$cmd" "$repo" "$pr" "$file"
