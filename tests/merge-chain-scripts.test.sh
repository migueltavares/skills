#!/usr/bin/env bash
# Tests for skills/mig-merge/scripts/wait-deploy.sh and
# skills/mig-review-findings/scripts/pr-threads.sh, against a stub gh.
#
# Usage: bash tests/merge-chain-scripts.test.sh

set -u

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
wait_deploy="$repo/skills/mig-merge/scripts/wait-deploy.sh"
pr_threads="$repo/skills/mig-review-findings/scripts/pr-threads.sh"
tmp=$(mktemp -d)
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
has() { grep -q -- "$1" "${2:-$tmp/out}" 2>/dev/null && echo yes || echo no; }

fix="$tmp/fix"
mkdir -p "$tmp/bin" "$fix"
# The stub answers from files in $FIX, applies --jq like gh does, and logs every call.
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$FIX/calls"
filter=""; args=()
while [ $# -gt 0 ]; do
    case $1 in --jq) filter=$2; shift ;; *) args+=("$1") ;; esac
    shift
done
set -- "${args[@]}"
out() { if [ -n "$filter" ]; then jq -r "$filter"; else cat; fi; }
case "$1 $2" in
    "repo view") echo '{"nameWithOwner":"o/r"}' | out ;;
    "workflow list") out < "$FIX/workflows.json" ;;
    "run list")
        wf=""; for ((k = 1; k <= $#; k++)); do [ "${!k}" = --workflow ] && { k=$((k + 1)); wf=${!k}; }; done
        n=$(cat "$FIX/polls-$wf" 2>/dev/null || echo 0); echo $((n + 1)) > "$FIX/polls-$wf"
        delay=$(cat "$FIX/delay-$wf" 2>/dev/null || echo 99)
        if [ "$n" -ge "$delay" ]; then out < "$FIX/runs-$wf.json"; else echo '[]' | out; fi ;;
    "run watch") exit "$(cat "$FIX/watch-$3.rc")" ;;
    "run view")
        if [[ " $* " == *" --json "* ]]; then
            [ -f "$FIX/view-$3.fail" ] && exit 1
            jq -n --arg s "$(cat "$FIX/status-$3" 2>/dev/null || echo completed)" '{status: $s}' | out
        else echo "log tail of run $3"; fi ;;
    "api graphql")
        if [[ "$*" == *--paginate* ]]; then cat "$FIX/pages.json"; exit; fi
        request=$(cat)
        id=$(jq -r '.variables.id' <<<"$request")
        node="$FIX/$id.json"
        change() { jq "$@" "$node" > "$node.new" && mv "$node.new" "$node"; }
        case "$request" in
            *resolveReviewThread*)
                echo "resolve $id" >> "$FIX/calls"
                case "$(cat "$FIX/resolve" 2>/dev/null)" in
                    empty) echo '{}'; exit ;;
                    malformed) echo '{"data":{"resolveReviewThread":{"thread":"ok"}}}'; exit ;;
                    errors) echo '{"errors":[{}],"data":{"resolveReviewThread":{"thread":{"id":"T1","isResolved":true}}}}'; exit ;;
                    false) echo '{"data":{"resolveReviewThread":{"thread":{"id":"T1","isResolved":false}}}}'; exit ;;
                    failed) exit 1 ;;
                    wrong) echo '{"data":{"resolveReviewThread":{"thread":{"id":"T2","isResolved":true}}}}'; exit ;;
                esac
                change '.data.node.isResolved = true'
                [ -f "$FIX/lost-resolve" ] && exit 1
                jq -n --arg id "$id" '{data:{resolveReviewThread:{thread:{id:$id,isResolved:true}}}}' ;;
            *addPullRequestReviewThreadReply*)
                echo "reply $id" >> "$FIX/calls"
                jq -rj '.variables.body' <<<"$request" > "$FIX/reply-$id.txt"
                [ -f "$FIX/empty" ] && { echo '{}'; exit; }
                change --rawfile body "$FIX/reply-$id.txt" '.data.node.comments |=
                    (.totalCount += 1 | .nodes += [{id:"R1",body:$body,lastEditedAt:null,viewerDidAuthor:true,
                        author:{login:"viewer"},replyTo:{id:.nodes[0].id},state:"SUBMITTED"}])'
                [ -f "$FIX/moved" ] && change '.data.node.pullRequest.headRefOid = ("a"*40)'
                [ -f "$FIX/lost-reply" ] && exit 1
                echo '{"data":{"addPullRequestReviewThreadReply":{"comment":{"id":"R1"}}}}' ;;
            *PullRequestReviewThread*) echo "read $id" >> "$FIX/calls"; cat "$node" ;;
            *) exit 1 ;;
        esac ;;
    *) echo "stub gh: unexpected $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FIX="$fix" WAIT_DEPLOY_INTERVAL=0

reset() { rm -f "$fix"/polls-* "$fix"/delay-* "$fix/calls"; }
SHA="0123456789abcdef0123456789abcdef01234567"
wd() { bash "$wait_deploy" --sha "$SHA" --timeout 3 "$@" >"$tmp/out" 2>&1; echo $?; }

# ---------- wait-deploy.sh ----------
echo '[{"path":".github/workflows/deploy.yml","state":"active"},{"path":".github/workflows/ci.yml","state":"active"},{"path":".github/workflows/old.yml","state":"disabled_manually"}]' > "$fix/workflows.json"
echo '[{"databaseId":11,"url":"https://x/11"}]' > "$fix/runs-deploy.yml.json"
echo '[{"databaseId":22,"url":"https://x/22"}]' > "$fix/runs-ci.yml.json"

reset; echo 0 > "$fix/watch-11.rc"; echo 2 > "$fix/delay-deploy.yml"
check "deploy succeeds after polls" 0 "$(wd --workflow deploy.yml)"
check "run id printed" yes "$(has '^RUN deploy.yml 11 https://x/11')"
check "deployed printed" yes "$(has '^DEPLOYED run 11')"

reset; echo 1 > "$fix/watch-11.rc"; echo 0 > "$fix/delay-deploy.yml"
check "failed deploy exits 1" 1 "$(wd --workflow deploy.yml)"
check "failed log tail shown" yes "$(has 'log tail of run 11')"

reset
check "no run exits 3" 3 "$(wd --workflow deploy.yml --timeout 0)"
check "no run says so" yes "$(has '^NO RUN of deploy.yml')"

reset
check "disabled workflow exits 4" 4 "$(wd --workflow old.yml)"
check "disabled reported" yes "$(has '^DISABLED workflow old.yml')"
check "missing workflow exits 4" 4 "$(wd --workflow nope.yml)"

reset; echo 1 > "$fix/watch-22.rc"; echo 0 > "$fix/delay-ci.yml"; echo 0 > "$fix/delay-deploy.yml"
check "red CI exits 2" 2 "$(wd --workflow deploy.yml --after ci.yml)"
check "red CI reported" yes "$(has '^FAILED ci.yml run 22')"
check "deploy not watched after red CI" no "$(has 'run watch 11' "$fix/calls")"

reset; echo 0 > "$fix/watch-22.rc"; echo 0 > "$fix/watch-11.rc"; echo 0 > "$fix/delay-ci.yml"; echo 1 > "$fix/delay-deploy.yml"
check "green CI then deploy exits 0" 0 "$(wd --workflow deploy.yml --after ci.yml)"

reset; echo 1 > "$fix/watch-11.rc"; echo 0 > "$fix/delay-deploy.yml"; touch "$fix/view-11.fail"
check "watch transport error exits 5" 5 "$(wd --workflow deploy.yml)"
rm "$fix/view-11.fail"; echo in_progress > "$fix/status-11"
check "watch ending mid-run exits 5" 5 "$(wd --workflow deploy.yml)"
rm "$fix/status-11"

reset; echo 0 > "$fix/watch-11.rc"; echo 0 > "$fix/delay-deploy.yml"
bash "$wait_deploy" --sha "$SHA" --workflow deploy.yml --timeout 08 >"$tmp/out" 2>&1
check "timeout with a leading zero is decimal" 0 $?
check "full SHA passed to gh run list" yes "$(has "--commit $SHA" "$fix/calls")"
bash "$wait_deploy" --sha "$SHA" --workflow >"$tmp/out" 2>&1
check "missing option value refused" 5 $?

reset
bash "$wait_deploy" --sha 0123456 --workflow deploy.yml >"$tmp/out" 2>&1
check "short SHA exits 5" 5 $?
check "short SHA explains 40-character requirement" yes "$(has '40-character')"
check "short SHA makes no gh calls" no "$([ -f "$fix/calls" ] && echo yes || echo no)"

# ---------- pr-threads.sh collect ----------
cat > "$fix/pages.json" <<'EOF'
[
 {"data":{"repository":{"pullRequest":{"headRefOid":"h1","reviewDecision":"CHANGES_REQUESTED",
   "reviewThreads":{"pageInfo":{"hasNextPage":true,"endCursor":"c1"},"nodes":[
     {"id":"T1","isResolved":false,"isOutdated":false,"path":"a.php","line":3,"comments":{"totalCount":1,"nodes":[{"databaseId":101,"author":{"login":"bot"},"body":"bug"}]}},
     {"id":"T2","isResolved":true,"isOutdated":false,"path":"b.php","line":4,"comments":{"totalCount":1,"nodes":[{"databaseId":102,"author":{"login":"bot"},"body":"done"}]}}]},
   "reviews":{"totalCount":2,"nodes":[{"id":"V1","author":{"login":"bot"},"state":"COMMENTED","body":"","commit":{"oid":"h1"}},{"id":"V2","author":{"login":"ann"},"state":"CHANGES_REQUESTED","body":"fix it","commit":{"oid":"h1"}}]},
   "comments":{"totalCount":2,"nodes":[{"id":"C1","author":{"login":"ann"},"body":"also this"},{"id":"C2","author":{"login":"ann"},"body":"also this"}]}}}}},
 {"data":{"repository":{"pullRequest":{"headRefOid":"h1","reviewDecision":"CHANGES_REQUESTED",
   "reviewThreads":{"pageInfo":{"hasNextPage":false,"endCursor":"c2"},"nodes":[
     {"id":"T3","isResolved":false,"isOutdated":true,"path":"c.php","line":9,"comments":{"totalCount":160,"nodes":[{"databaseId":103,"author":{"login":"bob"},"body":"long"}]}}]},
   "reviews":{"totalCount":2,"nodes":[]},
   "comments":{"totalCount":1,"nodes":[]}}}}}
]
EOF
jq --arg sha "$SHA" '
    .[1].data.repository.pullRequest += (.[0].data.repository.pullRequest | {reviews,comments})
    | .[].data |= (.viewer = {id:"VTE="} | .repository.pullRequest.repository.nameWithOwner = "o/r"
      | .repository.pullRequest |= (.headRefOid = $sha | .number = 7 | .id = "PR7" | .state = "OPEN"
      | .reviewThreads.totalCount = 3
      | .reviewThreads.nodes[].comments.nodes[] |= (.id = ("I"+(.databaseId|tostring)) |
          .viewerDidAuthor = false | .replyTo = null | .state = "SUBMITTED")
      | (.reviews.nodes[],.comments.nodes[],.reviewThreads.nodes[].comments.nodes[]).lastEditedAt = null))
' "$fix/pages.json" > "$fix/full" && mv "$fix/full" "$fix/pages.json"
bash "$pr_threads" collect 7 > "$tmp/out" 2>&1
check "collect exits 0" 0 $?
check "unresolved threads from both pages" "T1 T3" "$(jq -r '[.threads[].id] | join(" ")' "$tmp/out")"
check "empty review bodies dropped" "ann" "$(jq -r '[.reviews[].author] | join(" ")' "$tmp/out")"
check "review decision kept" CHANGES_REQUESTED "$(jq -r .reviewDecision "$tmp/out")"
check "long thread marked truncated" true "$(jq -r '.threads[] | select(.id == "T3") | .truncated' "$tmp/out")"
check "incomplete when a thread is cut" false "$(jq -r .complete "$tmp/out")"
check "IDs for equal comments stay distinct" "C1 C2" "$(jq -r '[.comments[].id] | join(" ")' "$tmp/out")"
check "review and inline IDs kept" "V2 I101" "$(jq -r '[.reviews[0].id,.threads[0].comments[0].id] | join(" ")' "$tmp/out")"
check "no action digest on a truncated thread" null "$(jq -r '.threads[1].digest' "$tmp/out")"
digest=$(jq -r '.comments[0].digest' "$tmp/out")
review_digest=$(jq -r '.reviews[0].digest' "$tmp/out")
check "comment digest present" 64 "${#digest}"
jq '.[].data.repository.pullRequest |= (.comments.nodes[0].body = "edited" |
    .reviews.nodes[1].lastEditedAt = "2026-01-01T10:00:00Z")' "$fix/pages.json" > "$fix/full"
mv "$fix/full" "$fix/pages.json"
bash "$pr_threads" collect 7 > "$tmp/out" 2>&1
check "edited comment gets a new digest" true "$(jq --arg old "$digest" '.comments[0].digest != $old' "$tmp/out")"
check "edited review gets a new digest" true "$(jq --arg old "$review_digest" '.reviews[0].digest != $old' "$tmp/out")"

# A read that stops before the last page, or across a head change, is incomplete.
jq '[.[0]]' "$fix/pages.json" > "$fix/pages.one" && mv "$fix/pages.json" "$fix/pages.full" && mv "$fix/pages.one" "$fix/pages.json"
bash "$pr_threads" collect 7 > "$tmp/out" 2>&1
check "stopped paging is reported" yes "$(jq -r '.truncated | any(test("before its last page"))' "$tmp/out" | sed 's/true/yes/')"
jq '.[1].data.repository.pullRequest.headRefOid = ("a"*40)' "$fix/pages.full" > "$fix/pages.json"
bash "$pr_threads" collect 7 > "$tmp/out" 2>&1
check "moving head is reported" yes "$(jq -r '.truncated | any(test("head moved"))' "$tmp/out" | sed 's/true/yes/')"
mv "$fix/pages.full" "$fix/pages.json"
check "repo read from gh, strings sent raw" yes "$(has '-f o=o -f r=r -F n=7' "$fix/calls")"
jq '.[0].data.repository.pullRequest.reviews.nodes[1].id = null' "$fix/pages.json" > "$fix/broken"
mv "$fix/pages.json" "$fix/pages.full" && mv "$fix/broken" "$fix/pages.json"
bash "$pr_threads" collect 7 > "$tmp/out" 2>&1
check "missing stable ID fails collect" 1 $?
echo '[{}]' > "$fix/pages.json"
bash "$pr_threads" collect 7 > "$tmp/out" 2>&1
check "empty proof fails collect" 1 $?

# ---------- pr-threads.sh respond ----------
jq '.[1].data.repository.pullRequest.reviewThreads.nodes[0].comments.totalCount = 1' "$fix/pages.full" > "$fix/pages.json"
bash "$pr_threads" collect 7 > "$tmp/out" 2>&1
check "complete page set" true "$(jq -r .complete "$tmp/out")"
# Reply text with words the Bash deny rules match must reach GitHub untouched.
cat > "$tmp/bodies" <<'EOF'
[{"threadId":"T1","body":"Fixed in abc1234: the API_KEY no longer reaches the log.","resolve":true},
 {"threadId":"T3","body":"Out of scope, listed as a follow-up.","resolve":false}]
EOF
jq --slurpfile notes "$tmp/bodies" '.headRefOid as $head | [.threads[] as $t |
    $notes[0][] | select(.threadId == $t.id) | . + {headRefOid:$head,digest:$t.digest}]' "$tmp/out" > "$tmp/actions.json"
prepare() {
    reset
    rm -f "$fix/resolve" "$fix/lost-reply" "$fix/lost-resolve" "$fix/empty" "$fix/moved"
    actions="$(mktemp -d "$tmp/run.XXXXXX")/actions.json"
    jq '.[0:1]' "$tmp/actions.json" > "$actions"
    for id in T1 T3; do
        jq --arg id "$id" '.[].data | .repository.pullRequest as $pr
            | $pr.reviewThreads.nodes[] | select(.id == $id)
            | {data:{viewer:{id:"VTE="},node:(. + {pullRequest:($pr |
                {id,number,state,headRefOid,repository:{nameWithOwner:"o/r"}})})}}' "$fix/pages.json" > "$fix/$id.json"
    done
}
respond() { bash "$pr_threads" respond 7 "$actions" --repo o/r > "$tmp/out" 2>&1; echo $?; }
prepare
cp "$tmp/actions.json" "$actions"
check "respond exits 0" 0 "$(respond)"
check "reply body sent intact" "Fixed in abc1234: the API_KEY no longer reaches the log." "$(cat "$fix/reply-T1.txt")"
check "reply keyed by thread" yes "$([ -f "$fix/reply-T3.txt" ] && echo yes || echo no)"
check "resolved when asked" yes "$(has '^RESOLVED T1')"
check "left open when not asked" no "$(has '^RESOLVED T3')"
check "one resolve call" 1 "$(grep -c '^resolve ' "$fix/calls")"
check "reply receipt includes ID" yes "$(has '^REPLIED T1 R1$')"
check "reply text stays out of command arguments" no "$(has 'Fixed' "$fix/calls")"
check "completed retry succeeds" 0 "$(respond)"
check "completed retry makes no new writes" 3 "$(grep -Ec '^(reply|resolve) ' "$fix/calls")"
check "receipt contains no reply or author" no "$(grep -rEq --exclude=actions.json 'Fixed|bug|viewer|scope' "$(dirname "$actions")" && echo yes || echo no)"
check "private receipt permissions" 2 "$(find "$(dirname "$actions")" -name '.receipt-*' -perm 600 | wc -l | tr -d ' ')"

prepare; touch "$fix/empty"
check "empty reply receipt fails" 1 "$(respond)"
check "no reply claimed" no "$(has '^REPLIED')"
check "no resolve call" no "$(has '^resolve ' "$fix/calls")"
check "ambiguous retry fails" 1 "$(respond)"
check "ambiguous retry never posts twice" 1 "$(grep -c '^reply ' "$fix/calls")"

for mode in false empty wrong failed malformed errors; do
    prepare; echo "$mode" > "$fix/resolve"
    check "$mode resolution fails" 1 "$(respond)"
    check "$mode resolution not claimed" no "$(has '^RESOLVED')"
    check "$mode resolution rechecked" "read T1" "$(tail -1 "$fix/calls")"
    rm "$fix/resolve"
    check "$mode retries resolution" 0 "$(respond)"
    check "$mode retry replies only once" 1 "$(grep -c '^reply ' "$fix/calls")"
    check "$mode retry resolves again" 2 "$(grep -c '^resolve ' "$fix/calls")"
done

for missing in reply resolve; do
    prepare; touch "$fix/lost-$missing"
    check "lost $missing receipt stops" 1 "$(respond)"
    check "lost $missing reconciled on retry" 0 "$(respond)"
    check "lost $missing avoids duplicate reply" 1 "$(grep -c '^reply ' "$fix/calls")"
    check "lost $missing resolves once" 1 "$(grep -c '^resolve ' "$fix/calls")"
done

prepare; touch "$fix/moved"
check "head moved after reply" 1 "$(respond)"
check "new head never resolved" no "$(has '^resolve ' "$fix/calls")"
prepare
jq '.data.node.pullRequest.headRefOid = ("a"*40)' "$fix/T1.json" > "$fix/new" && mv "$fix/new" "$fix/T1.json"
check "head moved before reply" 1 "$(respond)"
check "new head never answered" no "$(has '^reply ' "$fix/calls")"
for drift in '.node.pullRequest.headRefOid = ("f"*40)' '.node.pullRequest.state = "CLOSED"' \
    '.node.pullRequest.number = 8' '.node.pullRequest.repository.nameWithOwner = "o/other"' \
    '.node.id = "T3"' '.viewer.id = "U2"' '.node.comments.totalCount = 4' \
    '.node.comments.nodes[0].body = "edited"' '.node.comments.nodes[1].body = "changed"' \
    '.node.comments.nodes[1].id = "wrong"' '.node.comments.nodes[1].viewerDidAuthor = false' \
    '.node.comments.nodes[1].state = "PENDING"' '.node.comments.nodes[1].replyTo = null' \
    '.node.comments.nodes += [(.node.comments.nodes[1] | .id = "R2")] | .node.comments.totalCount = 3' \
    '.node.comments.nodes = [.node.comments.nodes[0]] | .node.comments.totalCount = 1'; do
    prepare; echo failed > "$fix/resolve"
    check "interrupted before $drift" 1 "$(respond)"
    jq ".data |= ($drift)" "$fix/T1.json" > "$fix/new" && mv "$fix/new" "$fix/T1.json"
    rm "$fix/resolve"
    check "refuse $drift" 1 "$(respond)"
    check "no retry writes on $drift" 2 "$(grep -Ec '^(reply|resolve) ' "$fix/calls")"
done

jq '.[0].resolve = "true"' "$tmp/actions.json" > "$tmp/bad.json"
rm -f "$fix/calls"
bash "$pr_threads" respond 7 "$tmp/bad.json" --repo o/r > "$tmp/out" 2>&1
check "string resolve flag refused" 1 $?
check "nothing sent for a bad file" no "$(has 'graphql' "$fix/calls")"
jq '.[1].body = ""' "$tmp/actions.json" > "$tmp/bad.json"
bash "$pr_threads" respond 7 "$tmp/bad.json" --repo o/r > "$tmp/out" 2>&1
check "empty reply refused" 1 $?
bash "$pr_threads" respond 7 "$tmp/actions.json" --repo > "$tmp/out" 2>&1
check "--repo without a value refused" 1 $?
jq '.[0].threadId = "@/etc/passwd"' "$tmp/actions.json" > "$tmp/bad.json"
bash "$pr_threads" respond 7 "$tmp/bad.json" --repo o/r > "$tmp/out" 2>&1
check "file-reading thread id refused" 1 $?

echo "merge-chain scripts: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
