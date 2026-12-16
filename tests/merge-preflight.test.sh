#!/usr/bin/env bash
set -eu
repo="$(cd "$(dirname "$0")/.." && pwd)"
check="$repo/skills/mig-merge/scripts/preflight.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
export PATH="$tmp:$PATH"
printf '#!/bin/sh\ntouch "%s/remote"\n' "$tmp" > gh
chmod +x gh
blocked() {
    if bash "$check" "$tmp" "$@" >log 2>&1; then echo "unexpected pass: $*"; exit 1; fi
    grep -q '^STOP' log
}
blocked
mkdir -p mig-merged/scripts
echo installed >mig-merged/SKILL.md
blocked
ln -s "$repo/skills/mig-merged/scripts/cleanup.sh" mig-merged/scripts/cleanup.sh
bash "$check" "$tmp"
for mode in review fallback actions manual relay unknown; do blocked "$mode"; done
mkdir -p mig-review-findings/scripts
echo installed >mig-review-findings/SKILL.md
bash "$check" "$tmp" review
blocked fallback
echo 'python3 pr-threads.py' >mig-review-findings/scripts/pr-threads.sh
blocked fallback
echo 'pass' >mig-review-findings/scripts/pr-threads.py
bash "$check" "$tmp" fallback
bash "$check" "$repo/skills" fallback actions manual relay review
test ! -e remote
echo 'Merge preflight passed without invoking gh'
