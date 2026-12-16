#!/usr/bin/env bash
# Use the host's discovery directory, even when individual skills are symlinks.
set -eu
root=${1:?usage: preflight.sh SKILLS_DIR [fallback] [review] [actions] [manual] [relay]}
shift
fail() { printf 'STOP %s\n' "$*" >&2; exit 1; }
file() { [ -f "$root/$1" ] && [ -r "$root/$1" ] && [ -s "$root/$1" ] || fail "missing or unreadable $1"; }
script() { file "$1"; bash -n "$root/$1" || fail "invalid $1"; }
tool() { command -v "$1" >/dev/null || fail "missing $1"; }

for cmd in git gh jq realpath; do tool "$cmd"; done
[ "$BASH_VERSINFO" -ge 4 ] || fail 'cleanup requires Bash 4 or later'
file mig-merged/SKILL.md
script mig-merged/scripts/cleanup.sh
for need in "$@"; do
    case "$need" in
        fallback)
            file mig-review-findings/SKILL.md
            script mig-review-findings/scripts/pr-threads.sh
            if grep -Fq 'pr-threads.py' "$root/mig-review-findings/scripts/pr-threads.sh"; then
                tool python3
                file mig-review-findings/scripts/pr-threads.py
            fi ;;
        review) file mig-review-findings/SKILL.md ;;
        actions) script mig-merge/scripts/wait-deploy.sh ;;
        manual) file mig-my-turn/SKILL.md ;;
        relay) file mig-relay/SKILL.md ;;
        *) fail "unknown preflight option $need" ;;
    esac
done
echo 'Merge helpers available'
