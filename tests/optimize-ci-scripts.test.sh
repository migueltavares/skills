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
# The stub answers "run list" from runs.json and "run view <id>" from jobs-<id>.json.
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$FIX/calls"
case "$1 $2" in
    "run list") cat "$FIX/runs.json" ;;
    "run view") [ -f "$FIX/jobs-$3.json" ] && cat "$FIX/jobs-$3.json" || exit 1 ;;
    *) echo "stub gh: unexpected $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" FIX="$fix"

job() { printf '{"name":"%s","conclusion":"%s","startedAt":"%s","completedAt":"%s"}' "$@"; }
ct() { bash "$dir/ci-times.sh" "$@" >"$tmp/out" 2>&1; echo $?; }
val() { jq -r "$1" "$tmp/out"; }

# ---------- ci-times.sh ----------
# Run 1: queued 10s, tests 100s, lint 20s in parallel, a skipped deploy job.
# Run 2: queued 20s, tests 200s, lint 40s, second attempt.
# Run 3: queued 30s, tests 300s, lint 30s, with fractional seconds.
cat > "$fix/runs.json" <<'EOF'
[{"databaseId":1,"createdAt":"2026-12-01T10:00:00Z","attempt":1},
 {"databaseId":2,"createdAt":"2026-12-02T10:00:00Z","attempt":2},
 {"databaseId":3,"createdAt":"2026-12-03T10:00:00Z","attempt":1}]
EOF
echo "{\"jobs\":[$(job tests success 2026-12-01T10:00:10Z 2026-12-01T10:01:50Z),$(job lint success 2026-12-01T10:00:10Z 2026-12-01T10:00:30Z),$(job deploy skipped 2026-12-01T10:02:00Z 2026-12-01T10:02:00Z)]}" > "$fix/jobs-1.json"
echo "{\"jobs\":[$(job tests success 2026-12-02T10:00:20Z 2026-12-02T10:03:40Z),$(job lint success 2026-12-02T10:00:20Z 2026-12-02T10:01:00Z)]}" > "$fix/jobs-2.json"
echo "{\"jobs\":[$(job tests success 2026-12-03T10:00:30.000Z 2026-12-03T10:05:30.500Z),$(job lint success 2026-12-03T10:00:30Z 2026-12-03T10:01:00Z)]}" > "$fix/jobs-3.json"

check "measures three runs" 0 "$(ct --workflow ci.yml --event pull_request --limit 3)"
check "run count" 3 "$(val .runs)"
check "reruns counted" 1 "$(val .reruns)"
check "median wall time" 200 "$(val .wall_s)"
check "median queue time" 20 "$(val .queue_s)"
check "slowest job first" tests "$(val '.jobs[0].name')"
check "job median" 200 "$(val '.jobs[0].median_s')"
check "skipped job left out" 2 "$(val '.jobs | length')"
check "filters passed to gh" yes "$(has 'run list --workflow ci.yml --event pull_request --status success --limit 3' "$fix/calls")"

# Even count: median is the mean of the two middle values.
echo '[{"databaseId":1,"createdAt":"2026-12-01T10:00:00Z","attempt":1},{"databaseId":2,"createdAt":"2026-12-02T10:00:00Z","attempt":2}]' > "$fix/runs.json"
check "two runs" 0 "$(ct --branch feat/x)"
check "even median" 150 "$(val .wall_s)"

echo '[]' > "$fix/runs.json"
check "no runs exits 1" 1 "$(ct)"
check "bad limit exits 5" 5 "$(ct --limit abc)"
check "unknown flag exits 5" 5 "$(ct --nope)"
echo '[{"databaseId":9,"createdAt":"2026-12-01T10:00:00Z","attempt":1}]' > "$fix/runs.json"
check "gh view failure exits 5" 5 "$(ct)"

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

echo "optimize-ci scripts: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
