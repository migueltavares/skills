#!/usr/bin/env bash
# Tests for skills/mig-optimize-ci/scripts: ci-times.sh against a stub gh,
# junit-summary.py and coverage-diff.py against fixture reports.
#
# Usage: bash tests/optimize-ci-scripts.test.sh

set -u

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dir="$repo/skills/mig-optimize-ci/scripts"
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
# Require the exact attempt for every lookup, even for the historical sample.
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$FIX/calls"
case "$1 $2" in
    "run list") cat "$FIX/runs.json" ;;
    "run view") [ "$4" = "--attempt" ] && cat "$FIX/view-$3-$5.json" 2>/dev/null || exit 1 ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FIX="$fix"

ct() { bash "$dir/ci-times.sh" "$@" >"$tmp/out" 2>&1; echo $?; }
val() { jq -r "$1" "$tmp/out"; }

# ---------- ci-times.sh ----------
sha=0123456789abcdef0123456789abcdef01234567
view() {
    jq -n --argjson run "$1" --argjson attempt "$2" --arg start "$3" --arg tests "$4" \
        --arg lint "$5" --arg sha "$sha" '
        {databaseId: $run, attempt: $attempt, headSha: $sha, workflowDatabaseId: 55,
         event: "pull_request", headBranch: "feat/x", status: "completed", conclusion: "success",
         createdAt: "2026-12-01T10:00:00Z", startedAt: ("2026-12-01T" + $start[:2] + ":00:00Z"),
         jobs: [
             {databaseId: ($attempt * 10 + 1), name: "tests", status: "completed", conclusion: "success",
              startedAt: ("2026-12-01T" + $start), completedAt: ("2026-12-01T" + $tests)},
             {databaseId: ($attempt * 10 + 2), name: "lint", status: "completed", conclusion: "success",
              startedAt: ("2026-12-01T" + $start), completedAt: ("2026-12-01T" + $lint)},
             {name: "deploy", conclusion: "skipped"}
         ]}' > "$fix/view-$1-$2.json"
}
view 1 1 10:00:10Z 10:01:50Z 10:00:30Z
view 2 2 11:00:20Z 11:03:40Z 11:01:00Z
view 3 3 12:00:30.000Z 12:05:30.500Z 12:01:00Z
echo '[{"databaseId":1,"attempt":1},{"databaseId":2,"attempt":2},{"databaseId":3,"attempt":3}]' > "$fix/runs.json"

check "measures three runs" 0 "$(ct --workflow ci.yml --event pull_request --limit 3)"
check "history is diagnostic" history "$(val .status)"
check "run count" 3 "$(val .runs)"
check "rerun attempts counted" 2 "$(val .reruns)"
check "median wall time" true "$(val '.wall_s == 200')"
check "median lag since attempt start" true "$(val '.first_job_lag_s == 20')"
check "queue unknown" null "$(val .queue_s)"
check "slowest job first" tests "$(val '.jobs[0].name')"
check "job median" true "$(val '.jobs[0].median_s == 200')"
check "skipped job left out" 2 "$(val '.jobs | length')"
check "filters passed to gh" yes "$(has 'run list --workflow ci.yml --event pull_request --status success --limit 3' "$fix/calls")"

echo '[{"databaseId":1,"attempt":1},{"databaseId":2,"attempt":2}]' > "$fix/runs.json"
check "two runs" 0 "$(ct --branch feat/x)"
check "even median" true "$(val '.wall_s == 150')"
echo '[{"databaseId":3,"attempt":3}]' > "$fix/runs.json"
check "one run is one history item" 0 "$(ct --limit 3)"
check "latest attempt alone is one sample" 1 "$(val .attempts)"
check "original creation two hours earlier ignored" true "$(val '.first_job_lag_s == 30')"
echo '[]' > "$fix/runs.json"
check "no runs exits 1" 1 "$(ct)"
check "bad limit exits 5" 5 "$(ct --limit abc)"
check "unknown flag exits 5" 5 "$(ct --nope)"
echo '[{"databaseId":9,"attempt":1}]' > "$fix/runs.json"
check "gh view failure exits 5" 5 "$(ct)"

# One workflow run, three attempts. No list lookup can supply the older attempts.
: > "$fix/calls"
for i in 1 2 3; do
    jq '.databaseId = 42' "$fix/view-$i-$i.json" > "$fix/view-42-$i.json"
done
cp "$fix/view-42-3.json" "$fix/original.json"
request=(--workflow 55 --event pull_request --commit "$sha" --expect-job tests --expect-job lint)
samples=(--sample 42:1:warm --sample 42:2:warm --sample 42:3:warm)
measure() { ct "${request[@]}" "${samples[@]}"; }
check "one run, three measured attempts" 0 "$(measure)"
check "explicit mode" measured "$(val .status)"
check "one distinct run" 1 "$(val .runs)"
check "three attempts" 3 "$(val .attempts)"
check "cache and revision recorded per attempt" true "$(val ".cache == \"warm\" and all(.samples[]; .cache == \"warm\" and .head_sha == \"$sha\")")"
check "attempts selected" true "$(val '[.samples[].attempt] == [1,2,3]')"
check "median and range" true "$(val '.wall_s == 200 and .wall_range_s == [100,300.5]')"
check "job range and count" true "$(val '.jobs[1].range_s == [20,40] and .jobs[1].attempts == 3')"
check "job run count" 1 "$(val '.jobs[1].runs')"
check "no history lookup" no "$(has 'run list' "$fix/calls")"
check "attempt start requested" yes "$(has 'run view 42 --attempt 3 --json .*startedAt' "$fix/calls")"
check "too few samples" 1 "$(ct "${request[@]}" --sample 42:3:warm)"
check "mixed caches" 1 "$(ct "${request[@]}" --sample 42:1:cold --sample 42:2:warm --sample 42:3:warm)"
check "matching cold attempts" 0 "$(ct "${request[@]}" --sample 42:1:cold --sample 42:2:cold --sample 42:3:cold)"
check "unverified cache" 1 "$(ct "${request[@]}" --sample 42:1:unknown --sample 42:2:warm --sample 42:3:warm)"
check "duplicate attempts" 1 "$(ct "${request[@]}" "${samples[@]}" --sample 42:2:warm)"
check "missing expected work" 1 "$(ct --workflow 55 --event pull_request --commit "$sha" "${samples[@]}")"
check "missing revision" 1 "$(ct --workflow 55 --event pull_request --expect-job tests "${samples[@]}")"
check "missing attempt" 1 "$(ct "${request[@]}" "${samples[@]}" --sample 42:4:warm)"
check "missing attempt has no median" true "$(val '.status == "inconclusive" and (has("wall_s") | not)')"

change_last() { jq "$1" "$fix/original.json" > "$fix/view-42-3.json"; }
for change in 'del(.startedAt)' '.startedAt="0001-01-01T00:00:00Z"' '.startedAt="2026-12-01T12:01:00Z"'; do
    change_last "$change"
    check "wall still available without valid attempt start" 0 "$(measure)"
    check "lag unknown for $change" true "$(val '.first_job_lag_s == null and .samples[2].first_job_lag_s == null')"
done
for change in '.headSha="other"' '.databaseId=43' '.attempt=1' '.event="push"' '.workflowDatabaseId=56' \
        '.conclusion="failure"' '.status="in_progress"' 'del(.jobs[1])' '.jobs[0].conclusion="skipped"' \
        '.jobs[0].conclusion="failure"' '.jobs[1].name="other"' '.jobs[0].databaseId=11' \
        '.jobs[1].name="tests"' '.jobs[1].completedAt="2026-12-01T12:00:00Z"' \
        'del(.jobs[0].completedAt)' '.jobs=[]' '{}'; do
    change_last "$change"
    check "reject $change" 1 "$(measure)"
    check "no partial median for $change" true "$(val '.status == "inconclusive" and (has("wall_s") | not)')"
done

# ---------- junit-summary.py ----------
cat > "$tmp/junit.xml" <<'EOF'
<testsuites>
  <testsuite name="all">
    <testsuite name="Feature">
      <testcase name="test_login" class="LoginTest" file="tests/Feature/LoginTest.php" time="2.5"/>
      <testcase name="test_logout" class="LoginTest" file="tests/Feature/LoginTest.php" time="0.5"/>
    </testsuite>
    <testcase name="test_sum" classname="tests.unit.test_math" time="0.1"/>
  </testsuite>
</testsuites>
EOF
js() { python3 "$dir/junit-summary.py" "$@" >"$tmp/out" 2>&1; echo $?; }
check "junit summary" 0 "$(js "$tmp/junit.xml" --top 1)"
check "nested cases counted" 3 "$(val .tests)"
check "total time" 3.1 "$(val .time_s)"
check "slowest test" "LoginTest::test_login" "$(val '.slowest_tests[0].test')"
check "top limits tests" 1 "$(val '.slowest_tests | length')"
check "slowest file" "tests/Feature/LoginTest.php" "$(val '.slowest_files[0].file')"
check "file time" true "$(val '.slowest_files[0].time_s == 3')"
check "missing report exits 2" 2 "$(js "$tmp/none.xml")"

# ---------- coverage-diff.py ----------
cat > "$tmp/clover-before.xml" <<'EOF'
<coverage generated="1"><project timestamp="1">
  <file name="/w/app/Invoice.php">
    <line num="10" type="method" count="3"/>
    <line num="11" type="stmt" count="3"/>
    <line num="12" type="stmt" count="1"/>
    <line num="13" type="stmt" count="1"/>
    <line num="20" type="stmt" count="1"/>
  </file>
  <file name="/w/app/User.php"><line num="5" type="stmt" count="2"/></file>
</project></coverage>
EOF
sed -e 's/num="12" type="stmt" count="1"/num="12" type="stmt" count="0"/' \
    -e 's/num="13" type="stmt" count="1"/num="13" type="stmt" count="0"/' \
    -e 's/num="20" type="stmt" count="1"/num="20" type="stmt" count="0"/' \
    "$tmp/clover-before.xml" > "$tmp/clover-lost.xml"
cd_() { python3 "$dir/coverage-diff.py" "$@" >"$tmp/out" 2>&1; echo $?; }
check "clover same coverage exits 0" 0 "$(cd_ "$tmp/clover-before.xml" "$tmp/clover-before.xml")"
check "clover same coverage prints nothing" 0 "$(wc -c < "$tmp/out" | tr -d ' ')"
check "clover lost lines exits 1" 1 "$(cd_ "$tmp/clover-before.xml" "$tmp/clover-lost.xml")"
check "clover ranges" yes "$(has '^/w/app/Invoice.php: 12-13, 20$')"
check "untouched file not listed" no "$(has 'User.php')"

cat > "$tmp/cob-before.xml" <<'EOF'
<coverage line-rate="1"><packages><package name="app"><classes>
  <class name="calc" filename="app/calc.py"><lines>
    <line number="1" hits="1"/><line number="2" hits="4"/><line number="3" hits="1"/>
  </lines></class>
</classes></package></packages></coverage>
EOF
sed 's/number="3" hits="1"/number="3" hits="0"/' "$tmp/cob-before.xml" > "$tmp/cob-lost.xml"
check "cobertura lost line exits 1" 1 "$(cd_ "$tmp/cob-before.xml" "$tmp/cob-lost.xml")"
check "cobertura line" yes "$(has '^app/calc.py: 3$')"
check "cobertura gained coverage exits 0" 0 "$(cd_ "$tmp/cob-lost.xml" "$tmp/cob-before.xml")"
check "bad arguments exit 2" 2 "$(cd_ "$tmp/cob-before.xml")"
echo 'not xml' > "$tmp/bad.xml"
check "unreadable report exits 2" 2 "$(cd_ "$tmp/bad.xml" "$tmp/cob-before.xml")"
echo '<coverage/>' > "$tmp/empty.xml"
check "empty reports are inconclusive" 2 "$(cd_ "$tmp/empty.xml" "$tmp/empty.xml")"
check "unsupported XML rejected" 2 "$(cd_ "$tmp/junit.xml" "$tmp/cob-before.xml")"
sed 's/hits="[0-9]"/hits="0"/g' "$tmp/cob-before.xml" > "$tmp/no-hits.xml"
check "no covered baseline lines" 2 "$(cd_ "$tmp/no-hits.xml" "$tmp/cob-before.xml")"
check "all coverage lost" 1 "$(cd_ "$tmp/cob-before.xml" "$tmp/no-hits.xml")"

echo "optimize-ci scripts: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
