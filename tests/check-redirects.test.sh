#!/usr/bin/env bash
# Runs the redirect checker against a throwaway local server.
set -eu
repo="$(cd "$(dirname "$0")/.." && pwd)"
check="$repo/skills/mig-seo-audit/scripts/check-redirects.sh"
tmp=$(mktemp -d)
server=
trap '[ -z "$server" ] || kill "$server" 2>/dev/null || true; rm -rf "$tmp"' EXIT

cat > "$tmp/server.py" <<'PY'
import http.server, sys
ROUTES = {
    "/": (200, None), "/new": (200, None), "/other": (200, None),
    "/one-hop": (301, "/new"), "/permanent": (308, "/new"), "/home": (301, "/"),
    "/temporary": (302, "/new"), "/chain": (301, "/one-hop"),
    "/broken": (301, "/missing"), "/loop": (301, "/loop"), "/retired": (410, None),
    "/file": (301, "file:///etc/hostname"), "/list[1-2]": (301, "/new"),
}
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        code, target = ROUTES.get(self.path, (404, None))
        self.send_response(code)
        if target:
            self.send_header("Location", target)
        self.send_header("Content-Length", "0")
        self.end_headers()
    def log_message(self, *args):
        pass
server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
with open(sys.argv[1], "w") as port:
    port.write(str(server.server_port))
server.serve_forever()
PY
python3 "$tmp/server.py" "$tmp/port" &
server=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
base="http://127.0.0.1:$(cat "$tmp/port")"

count=0
# expect <exit code> <text the output must contain> <map text>
expect() {
    printf -- "$3" > "$tmp/map"
    code=0
    bash "$check" "$tmp/map" > "$tmp/log" 2>&1 || code=$?
    if [ "$code" != "$1" ] || ! grep -qF -- "$2" "$tmp/log"; then
        echo "FAIL expected exit $1 and '$2', got exit $code:"
        cat "$tmp/log"
        exit 1
    fi
    count=$((count + 1))
}

expect 0 '3 passed, 0 failed' "# comment\n\n$base/one-hop $base/new\n$base/permanent $base/new\n$base/retired gone\n"
expect 0 '1 passed, 0 failed' "$base/one-hop $base/new"
expect 0 '2 passed, 0 failed' "$base/one-hop $base/new\r\n$base/missing gone\r\n"
expect 0 '1 passed, 0 failed' "$base/home $base\n"
expect 1 'expected 301 or 308, got 302' "$base/temporary $base/new\n"
expect 1 '2 redirects, expected 1' "$base/chain $base/new\n"
expect 1 'landed on' "$base/one-hop $base/other\n"
expect 1 'returned 404' "$base/broken $base/missing\n"
expect 1 'expected 301 or 308, got 200' "$base/new $base/other\n"
expect 1 'expected 404 or 410, got 301' "$base/one-hop gone\n"
expect 1 'FAIL' "$base/loop $base/new\n"
expect 1 'no response' "http://127.0.0.1:1/x $base/new\n"
expect 1 'exactly two fields' "$base/one-hop\n"
expect 1 '1 passed, 1 failed' "$base/temporary $base/new\n$base/one-hop $base/new\n"
expect 1 'must start with http' "--output=$tmp/injected $base/new\n"
expect 1 'must start with http' "-K$tmp/config $base/new\n"
expect 1 'must start with http' "file:///etc/hostname gone\n"
expect 1 'must start with http' "$base/one-hop /new\n"
test ! -e "$tmp/injected"
expect 1 'landed on' "$base/file $base/new\n"
expect 0 '1 passed, 0 failed' "$base/list[1-2] $base/new\n"
expect 2 'STOP the map has no URLs' "# nothing\n"
if bash "$check" "$tmp/absent" > "$tmp/log" 2>&1; then echo 'missing map passed'; exit 1; fi
grep -q '^STOP usage' "$tmp/log"
echo "All $((count + 1)) redirect checks passed"
