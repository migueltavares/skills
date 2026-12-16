#!/usr/bin/env bash
# Keep the original entrypoint. The other CI report tools also use Python 3.
command -v python3 >/dev/null || { echo "ERROR python3 is not installed" >&2; exit 5; }
exec python3 "$(dirname "${BASH_SOURCE[0]}")/ci-times.py" "$@"
