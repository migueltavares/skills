#!/usr/bin/env bash
# Tests for skills/mig-merged/scripts/cleanup.sh.
# Builds a throwaway origin and clone in a temp directory, with a stub gh on PATH.
#
# Usage: bash tests/mig-merged-cleanup.test.sh

set -u

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$repo/skills/mig-merged/scripts/cleanup.sh"
tmp=$(realpath "$(mktemp -d)")
trap 'rm -rf "$tmp"' EXIT

pass=0 fail=0
check() {
    local label=$1 expected=$2 actual=$3
    if [ "$expected" = "$actual" ]; then
        pass=$((pass + 1))
    else
        fail=$((fail + 1))
        echo "FAIL: $label (expected $expected, got $actual)"
        sed 's/^/    /' "$tmp/out"
    fi
}
has() { grep -q -- "$1" "$tmp/out" && echo yes || echo no; }
exists() { [ -e "$1" ] && echo yes || echo no; }

export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
fix="$tmp/fix"
mkdir -p "$tmp/bin" "$fix"
# Give the local fixture network identities only for the two URL checks.
# Fetch, push and all worktree operations still use the real local repository.
export REAL_GIT="$(command -v git)"
cat > "$tmp/bin/git" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == -C && "$3 $4" == "remote get-url" ]]; then
    if [[ "$5" == --push ]]; then
        cat "$FIX/push" 2>/dev/null || echo git@github.com:o/r.git
    else
        cat "$FIX/fetch" 2>/dev/null || echo https://github.com/o/r.git
    fi
    exit 0
fi
# A competing push lands after cleanup's final ls-remote, before Git starts the deletion.
if [[ "$1" == -C && "$3" == push && -n "$ADVANCE_RACE_TO" ]]; then
    "$REAL_GIT" -C "$2" push -q origin "$ADVANCE_RACE_TO:refs/heads/feat-race" || exit 1
fi
exec "$REAL_GIT" "$@"
EOF
chmod +x "$tmp/bin/git"

# The stub answers from files in $FIX and applies --jq like gh does.
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
filter=""; args=()
while [ $# -gt 0 ]; do
    case $1 in --jq) filter=$2; shift ;; *) args+=("$1") ;; esac
    shift
done
set -- "${args[@]}"
out() { if [ -n "$filter" ]; then jq -r "$filter"; else cat; fi; }
case "$1 $2" in
    "repo view")
        name=$(cat "$FIX/repo" 2>/dev/null || echo o/r)
        jq -n --arg n "$name" '{nameWithOwner: $n, url: ("https://github.com/" + $n)}' | out ;;
    "pr view") out < "$FIX/pr-$3.json" ;;
    "pr list") if [[ " $* " == *" merged "* ]]; then out < "$FIX/merged.json"; else out < "$FIX/open.json"; fi ;;
    "issue view")
        printf '%s\n' "$3" >> "$FIX/issue-reads"
        out < "$FIX/issue-$(basename "$3").json" ;;
    *) echo "stub gh: unexpected $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FIX="$fix"

git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/main" 2>/dev/null
cd "$tmp/main"
printf 'vendor/\n.env\nnotes.local\n/public/css/filament\n/public/fonts/filament\n/public/js/filament\n' > .gitignore
git add .gitignore && git commit -q -m init
git push -q origin main

# branch <name>: one commit on a new branch from main, pushed; prints its sha.
branch() {
    git switch -q -c "$1" main
    git commit -q --allow-empty -m "$1"
    git push -q origin "$1"
    git switch -q main
    git rev-parse "$1"
}
pr() { # pr <n> <state> <branch> <oid> [closing issue number] [body]
    local issues="[]"
    [ -n "${5:-}" ] && issues="[{\"number\":$5,\"url\":\"https://github.com/o/r/issues/$5\"}]"
    jq -n --arg s "$2" --arg b "$3" --arg o "$4" --arg body "${6:-}" --argjson i "$issues" \
        '{state: $s, headRefName: $b, headRefOid: $o, baseRefName: "main", isCrossRepository: false, body: $body, closingIssuesReferences: $i}' \
        > "$fix/pr-$1.json"
}
wt() { git worktree add -q "$1" "$2"; }

a=$(branch feat-a); pr 1 MERGED feat-a "$a"; wt "$tmp/wt a" feat-a
mkdir -p "$tmp/wt a/vendor"; touch "$tmp/wt a/vendor/lib.php" "$tmp/wt a/.env"
for kind in css fonts js; do mkdir -p "$tmp/wt a/public/$kind/filament"; touch "$tmp/wt a/public/$kind/filament/app.$kind"; done
b=$(branch feat-b); pr 2 MERGED feat-b "$b"; wt "$tmp/wt-b" feat-b
git -C "$tmp/wt-b" commit -q --allow-empty -m late
c=$(branch feat-c); pr 3 MERGED feat-c "$c"; wt "$tmp/wt-c" feat-c
d=$(branch feat-d); pr 4 MERGED feat-d "$d"; wt "$tmp/wt-d" feat-d; touch "$tmp/wt-d/wip"
pr 5 OPEN feat-x 0000000000000000000000000000000000000000
e=$(branch feat-e); pr 6 MERGED feat-e "$e" 60 "Closes part of #61"
echo '{"state":"OPEN","url":"https://github.com/o/r/issues/60"}' > "$fix/issue-60.json"
echo '{"state":"CLOSED","url":"https://github.com/o/r/issues/61"}' > "$fix/issue-61.json"
f=$(branch feat-f); pr 7 MERGED feat-f "$f"; wt "$tmp/wt-f" feat-f
gg=$(branch feat-g); pr 8 MERGED feat-g "$gg"; wt "$tmp/wt g" feat-g
h=$(branch feat-h); pr 9 MERGED feat-h "$h"
i=$(branch feat-i); pr 10 MERGED feat-i "$i"
j=$(branch feat-j); pr 12 MERGED feat-j "$j"; wt "$tmp/wt-j" feat-j; touch "$tmp/wt-j/notes.local"
k=$(branch feat-k); pr 13 MERGED feat-k "$k"
m=$(branch feat-m); pr 14 CLOSED feat-m "$m" 60 "Closes part of #61"; wt "$tmp/wt-m" feat-m
n_late=$(branch feat-n); pr 15 CLOSED feat-n "$n_late"; wt "$tmp/wt-n" feat-n
git -C "$tmp/wt-n" commit -q --allow-empty -m late-on-closed
p_dirty=$(branch feat-p); pr 16 CLOSED feat-p "$p_dirty"; wt "$tmp/wt-p" feat-p; touch "$tmp/wt-p/wip"
git worktree add -q --detach "$tmp/wt-detached" main
mv "$tmp/wt-detached" "$tmp/moved-away"   # an unreachable checkout that prune would forget
echo '[{"number":30,"headRefName":"feat-z","baseRefName":"feat-c"},{"number":11,"headRefName":"feat-i","baseRefName":"main"}]' > "$fix/open.json"
printf '[{"number":9,"headRefName":"feat-h","headRefOid":"%s"},{"number":2,"headRefName":"feat-b","headRefOid":"%s"},{"number":3,"headRefName":"feat-c","headRefOid":"%s"}]\n' "$h" "$b" "$c" > "$fix/merged.json"

run() { (cd "$1" && shift && bash "$script" "$@") >"$tmp/out" 2>&1; echo $?; }
local_has() { git -C "$tmp/main" show-ref -q --verify "refs/heads/$1" && echo yes || echo no; }
remote_has() { [ -n "$(git -C "$tmp/main" ls-remote --heads origin "$1")" ] && echo yes || echo no; }

# A plain merged PR: worktree, local and remote branch go. Dependencies, .env copies and Filament's published assets don't block it.
check "merged PR exits 0" 0 "$(run "$tmp/main" 1)"
check "worktree removed" no "$(exists "$tmp/wt a")"
check "local branch deleted" no "$(local_has feat-a)"
check "remote branch deleted" no "$(remote_has feat-a)"
check "loose ends none" yes "$(has 'Loose ends: none')"

# A commit made after the merge keeps the worktree and both branches.
check "late commit exits 3" 3 "$(run "$tmp/main" 2)"
check "late commit reported" yes "$(has '^LATE feat-b')"
check "late worktree kept" yes "$(exists "$tmp/wt-b")"
check "late local branch kept" yes "$(local_has feat-b)"
check "late remote branch kept" yes "$(remote_has feat-b)"

# A PR stacked on the branch keeps it, and its worktree, until it is retargeted.
check "stacked exits 3" 3 "$(run "$tmp/main" 3)"
check "stacked reported" yes "$(has '^OPEN #30 uses feat-c')"
check "stacked worktree kept" yes "$(exists "$tmp/wt-c")"
check "stacked base kept" yes "$(remote_has feat-c)"

# Uncommitted work keeps the worktree and its branch.
check "dirty exits 3" 3 "$(run "$tmp/main" 4)"
check "dirty reported" yes "$(has "^DIRTY $tmp/wt-d")"
check "dirty worktree kept" yes "$(exists "$tmp/wt-d/wip")"
check "dirty branch kept" yes "$(local_has feat-d)"

# An ignored file that isn't a dependency, build output or .env copy keeps the worktree.
check "ignored notes exit 3" 3 "$(run "$tmp/main" 12)"
check "ignored notes reported" yes "$(has "^DIRTY $tmp/wt-j holds ignored files such as notes.local")"
check "ignored notes kept" yes "$(exists "$tmp/wt-j/notes.local")"

# A PR that is not merged is skipped.
check "open PR exits 3" 3 "$(run "$tmp/main" 5)"
check "open PR skipped" yes "$(has '^SKIP #5 is OPEN')"

# A closed unmerged PR is skipped without --closed, and deleted cleanly with --closed (skipping issue checks).
check "closed PR without --closed exits 3" 3 "$(run "$tmp/main" 14)"
check "closed PR without --closed skipped" yes "$(has '^SKIP #14 is CLOSED')"
check "closed PR without --closed kept" yes "$(remote_has feat-m)"
check "--closed rejects sweep without PR numbers" 1 "$(run "$tmp/main" --closed)"
check "--closed still skips open PR" 3 "$(run "$tmp/main" --closed 5)"
check "--closed cleans up closed PR" 0 "$(run "$tmp/main" --closed 14)"
check "--closed removes worktree" no "$(exists "$tmp/wt-m")"
check "--closed deletes local branch" no "$(local_has feat-m)"
check "--closed deletes remote branch" no "$(remote_has feat-m)"
check "--closed skips closing-issue checks" no "$(has '^ISSUE ')"
check "--closed skips partial-issue checks" no "$(has '^PARTIAL ')"
check "--closed never reads an issue" no "$(exists "$fix/issue-reads")"

# --closed still protects late commits and dirty worktrees.
check "--closed keeps late commits" 3 "$(run "$tmp/main" --closed 15)"
check "--closed reports late commits" yes "$(has '^LATE feat-n')"
check "--closed keeps late remote branch" yes "$(remote_has feat-n)"
check "--closed keeps dirty worktree" 3 "$(run "$tmp/main" --closed 16)"
check "--closed reports dirty worktree" yes "$(has "^DIRTY $tmp/wt-p")"
check "--closed keeps dirty branch" yes "$(local_has feat-p)"

# The body can flag partial delivery but cannot select another issue to query.
: > "$fix/issue-reads"
check "open issue exits 3" 3 "$(run "$tmp/main" 6)"
check "open issue named by URL" yes "$(has '^ISSUE https://github.com/o/r/issues/60 is still open')"
check "partial delivery is a claim only" yes "$(has '^PARTIAL PR #6 ')"
check "body supplies no targets" 60 "$(cat "$fix/issue-reads")"
check "no inferred write or closure" no "$(has 'close it\|Reopen it\|was closed')"
check "branch deleted despite issue" no "$(remote_has feat-e)"

# Only structured references in the verified repository can trigger reads.
pr 17 MERGED feat-e "$e" 61
check "closed linked issue needs no action" 0 "$(run "$tmp/main" 17)"
: > "$fix/issue-reads"
jq '.closingIssuesReferences += [
    {"number":60, "url":"https://github.com/elsewhere/r/issues/60"},
    {"number":62, "url":"https://github.com/o/r/issues/60"},
    {"number":60, "url":"https://github.com/o/r/issues/60\nISSUE fake"}
]' "$fix/pr-17.json" > "$fix/pr-18.json"
check "external and inconsistent references need review" 3 "$(run "$tmp/main" 18)"
check "only the verified issue was read" 61 "$(cat "$fix/issue-reads")"
check "no external text in diagnostics" no "$(has 'elsewhere\|fake')"
echo '{"state":"OPEN","url":"https://github.com/other/r/issues/61"}' > "$fix/issue-61.json"
check "a moved issue cannot be reported as local" 1 "$(run "$tmp/main" 17)"
check "mismatched issue has no recommendation" no "$(has '^ISSUE ')"
jq 'del(.closingIssuesReferences)' "$fix/pr-9.json" > "$fix/pr-19.json"
check "missing closing references stop cleanup checks" 1 "$(run "$tmp/main" 19)"
check "missing references protect the branch" yes "$(remote_has feat-h)"

# A worktree another thread uses is kept, with its branch.
check "skipped worktree exits 0" 0 "$(run "$tmp/main" --skip-worktree "$tmp/wt-f" 7)"
check "skipped worktree kept" yes "$(exists "$tmp/wt-f")"
check "skipped worktree branch kept" yes "$(local_has feat-f)"

# The caller's own worktree is detached, not removed, and named for the caller with quoting.
check "own worktree exits 0" 0 "$(run "$tmp/wt g" 8)"
check "own worktree still there" yes "$(exists "$tmp/wt g")"
check "own worktree detached" "" "$(git -C "$tmp/wt g" branch --show-current)"
check "own worktree branch deleted" no "$(remote_has feat-g)"
printf -v expected 'LAST git -C %q worktree remove %q' "$tmp/main" "$tmp/wt g"
check "LAST quotes the verified checkout paths" "$expected" "$(grep '^LAST ' "$tmp/out")"
git -C "$tmp/main" worktree remove "$tmp/wt g"
check "verified removal handles a path with spaces" no "$(exists "$tmp/wt g")"

# A reused branch name with an open PR is left alone.
check "reused name exits 3" 3 "$(run "$tmp/main" 10)"
check "reused name kept" yes "$(remote_has feat-i)"

# --plan deletes nothing.
check "plan exits 0" 0 "$(run "$tmp/main" --plan 9)"
check "plan says would delete" yes "$(has '^WOULD delete origin/feat-h')"
check "plan keeps branch" yes "$(remote_has feat-h)"

# A skipped main checkout is not switched, and its branch stays.
git -C "$tmp/main" switch -q feat-k
check "skipped main exits 0" 0 "$(run "$tmp/wt-f" --skip-worktree "$tmp/main" 13)"
check "skipped main not switched" feat-k "$(git -C "$tmp/main" branch --show-current)"
check "skipped main's branch kept" yes "$(remote_has feat-k)"
git -C "$tmp/main" switch -q main

# No repo-wide prune: an unrelated detached worktree keeps its registration.
check "detached worktree still registered" yes "$(git -C "$tmp/main" worktree list | grep -q "$tmp/wt-detached" && echo yes || echo no)"

# The sweep lists what is left and deletes nothing.
check "sweep exits 0" 0 "$(run "$tmp/main")"
check "sweep lists feat-h" yes "$(has '^CANDIDATE #9 feat-h: local, origin')"
check "sweep skips late branch" no "$(has 'CANDIDATE #2')"
check "sweep marks stacked base" yes "$(has '^CANDIDATE #3 feat-c: .*base of open #30')"
check "sweep keeps feat-h" yes "$(remote_has feat-h)"

# A feature-only clone can still preview cleanup without tracking the default branch.
git clone -q --single-branch -b feat-h "$tmp/origin.git" "$tmp/narrow" || exit 1
check "narrow sweep exits 0" 0 "$(run "$tmp/narrow")"
check "narrow sweep lists feat-h" yes "$(has '^CANDIDATE #9 feat-h: local, origin')"
check "narrow plan exits 0" 0 "$(run "$tmp/narrow" --plan 9)"
check "missing default ref stops real cleanup" 1 "$(run "$tmp/narrow" 9)"
check "missing default ref keeps branch" yes "$(remote_has feat-h)"

# gh pointing at another repo than origin stops everything.
echo other/repo > "$fix/repo"
check "repo mismatch exits 1" 1 "$(run "$tmp/main" 9)"
check "repo mismatch named" yes "$(has '^STOP gh uses other/repo')"
check "repo mismatch deletes nothing" yes "$(remote_has feat-h)"
rm "$fix/repo"

# Equal owner and name on different hosts must fail before fetch.
echo git@elsewhere.invalid:o/r.git > "$fix/push"
check "different push host exits 1" 1 "$(run "$tmp/main" --plan 9)"
check "push host rejected before fetch" yes "$(has '^STOP .*host differs')"
printf '%s\n' git@github.com:o/r.git git@elsewhere.invalid:o/r.git > "$fix/push"
check "multiple push targets rejected" 1 "$(run "$tmp/main" --plan 9)"
rm "$fix/push"
echo https://elsewhere.invalid/o/r.git > "$fix/fetch"
check "different fetch host exits 1" 1 "$(run "$tmp/main" --plan 9)"
check "fetch host rejected before fetch" yes "$(has '^STOP .*host differs')"
echo ssh://git@github.com/o/r.git > "$fix/fetch"
check "SSH URL matches the same repository" 0 "$(run "$tmp/main" --plan 9)"

# Let Git decide whether to accept the deletion after a concurrent push.
race=$(branch feat-race); pr 20 MERGED feat-race "$race"
late=$(git commit-tree "$race^{tree}" -p "$race" -m concurrent) || exit 1
check "concurrent push exits 3" 3 "$(ADVANCE_RACE_TO="$late" run "$tmp/main" 20)"
check "concurrent push reported" yes "$(has '^CHANGED origin/feat-race')"
check "no deletion reported for the new tip" no "$(has '^DELETED origin/feat-race')"
check "new remote commit survives" "$late" "$(git -C "$tmp/origin.git" rev-parse -q --verify refs/heads/feat-race)"

# Without origin, the script uses the remote the main checkout's branch tracks.
u=$(branch feat-u); pr 21 MERGED feat-u "$u"; wt "$tmp/wt-u" feat-u
s=$(branch feat-s); pr 22 MERGED feat-s "$s"; wt "$tmp/wt-s" feat-s
git -C "$tmp/main" remote rename origin upstream
git -C "$tmp/main" remote add other "$tmp/origin.git"
check "tracked remote plan exits 0" 0 "$(run "$tmp/main" --plan 9)"
check "tracked remote named" yes "$(has '^WOULD delete upstream/feat-h')"
check "sweep names the tracked remote" 0 "$(run "$tmp/main")"
check "sweep lists the tracked remote" yes "$(has '^CANDIDATE #9 feat-h: local, upstream')"
# Two remotes and no tracked one: nothing to choose from.
git -C "$tmp/main" branch -q --unset-upstream main
check "untracked with two remotes exits 1" 1 "$(run "$tmp/main" --plan 9)"
check "untracked with two remotes explained" yes "$(has '^STOP no origin remote')"
# A remote setting alone leaves main without an upstream branch.
git -C "$tmp/main" config branch.main.remote upstream
check "missing branch.main.merge exits 1" 1 "$(run "$tmp/main" 21)"
check "missing merge setting explained" yes "$(has '^STOP no origin remote')"
check "ambiguous remote keeps worktree" yes "$(exists "$tmp/wt-u")"
check "ambiguous remote keeps local branch" yes "$(local_has feat-u)"
check "ambiguous remote keeps remote branch" "$u" "$(git -C "$tmp/origin.git" rev-parse -q --verify refs/heads/feat-u)"
git -C "$tmp/main" config --unset branch.main.remote
# One remote and no tracked one: that remote.
git -C "$tmp/main" remote remove other
check "only remote cleans up" 0 "$(run "$tmp/main" 9)"
check "only remote deletes the branch" yes "$(has '^DELETED upstream/feat-h')"
check "only remote branch gone" "" "$(git -C "$tmp/main" ls-remote --heads upstream feat-h)"

# A local branch named upstream/main must not supply the commit for either checkout.
git branch upstream/main "$s" || exit 1
new_main=$(git commit-tree 'main^{tree}' -p main -m updated) || exit 1
git push -q upstream "$new_main:refs/heads/main" || exit 1
check "shadowed remote name exits 0" 0 "$(run "$tmp/wt-s" 22)"
check "main fast-forwards to the remote commit" "$new_main" "$(git rev-parse refs/heads/main)"
check "caller detaches despite shadowing branch" "" "$(git -C "$tmp/wt-s" branch --show-current)"
check "caller detaches at the remote commit" "$new_main" "$(git -C "$tmp/wt-s" rev-parse HEAD)"
git -C "$tmp/main" remote rename upstream origin

echo "mig-merged cleanup: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
