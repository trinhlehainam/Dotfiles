#!/bin/sh
set -eu

log=$(mktemp "${TMPDIR:-/tmp}/nvim-test-ci.XXXXXXXX")
printf 'Full log: %s\n' "$log"
if sh tests/run-ci.sh >"$log" 2>&1; then
  # The runner decides pass/fail. Only report counts for complete Plenary summaries.
  awk '
    { gsub(/\033\[[0-9;]*m/, "") }
    /^Testing:/ { files++ }
    /^Success:/ && $2 ~ /^[0-9]+$/ { summaries++; tests += $2 }
    END {
      if (files && files == summaries)
        printf "Passed %d tests in %d files.\n", tests, files
      else
        print "Neovim checks passed."
    }
  ' "$log"
else
  status=$?
  tail -n 30 "$log" >&2
  exit "$status"
fi
