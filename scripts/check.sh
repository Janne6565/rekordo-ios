#!/bin/sh
# Runs the build or tests quietly and prints only what matters.
log="${TMPDIR:-/tmp}/rekordo-build.log"
"$(dirname "$0")/build.sh" "$@" > "$log" 2>&1
grep -E "error:|recorded an issue|Test run with|\*\* [A-Z ]+\*\*" "$log" | sort -u | head -${LINES_MAX:-40}
