#!/usr/bin/env bash
# Check every old URL in a redirect map. Read-only: it only sends GET requests.
# Usage: check-redirects.sh <map>
# Map lines: "<old-url> <new-url>", or "<old-url> gone" for a page retired with
# a 404 or 410. Blank lines and lines starting with # are skipped.
# A redirect passes when one 301 or 308 leads straight to <new-url>, which returns 200.
set -uo pipefail

map="${1:-}"
if [ -z "$map" ] || [ ! -r "$map" ]; then
    echo "STOP usage: check-redirects.sh <map>" >&2
    exit 2
fi

pass=0
fail=0
report_fail() {
    fail=$((fail + 1))
    echo "FAIL $1: $2"
}

# Maps come from crawls and logs, so a line is never trusted as a curl option,
# a URL pattern or another protocol. -q must stay the first argument.
fetch() {
    curl -q -s -g -o /dev/null --max-time 20 --proto '=http,https' --proto-redir '=http,https' "$@"
}

# curl reports a bare origin with a trailing slash, so the map may omit it.
normalise() {
    if [[ "$1" =~ ^https?://[^/]+$ ]]; then echo "$1/"; else echo "$1"; fi
}

while read -r old new extra || [ -n "${old:-}" ]; do
    old="${old%$'\r'}"
    new="${new%$'\r'}"
    case "$old" in '' | '#'*) continue ;; esac
    if [ -z "$new" ] || [ -n "${extra%$'\r'}" ]; then
        report_fail "$old" "the line needs exactly two fields, <old-url> <new-url|gone>"
        continue
    fi

    if [[ ! "$old" =~ ^https?://[^/] ]] || { [ "$new" != gone ] && [[ ! "$new" =~ ^https?://[^/] ]]; }; then
        report_fail "$old" "both URLs must start with http:// or https://"
        continue
    fi

    first=$(fetch -w '%{http_code}' --url "$old")
    if [ "$new" = gone ]; then
        case "$first" in
            404 | 410) pass=$((pass + 1)) ;;
            *) report_fail "$old" "expected 404 or 410, got $first" ;;
        esac
        continue
    fi

    read -r hops final landed < <(fetch -L --max-redirs 10 \
        -w '%{num_redirects} %{http_code} %{url_effective}\n' --url "$old")
    if [ "$first" = 000 ]; then
        report_fail "$old" "no response"
    elif [ "$first" != 301 ] && [ "$first" != 308 ]; then
        report_fail "$old" "expected 301 or 308, got $first"
    elif [ "$landed" != "$(normalise "$new")" ]; then
        report_fail "$old" "landed on $landed, expected $new"
    elif [ "$final" != 200 ]; then
        report_fail "$old" "$new returned $final"
    elif [ "$hops" -ne 1 ]; then
        report_fail "$old" "$hops redirects, expected 1"
    else
        pass=$((pass + 1))
    fi
done < "$map"

echo "$pass passed, $fail failed"
if [ $((pass + fail)) -eq 0 ]; then
    echo "STOP the map has no URLs" >&2
    exit 2
fi
[ "$fail" -eq 0 ]
