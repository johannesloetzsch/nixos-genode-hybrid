#!/usr/bin/env bash
set -euo pipefail

# wait_for <file> <pattern> <timeout_s> [poll_s]
wait_for() {
  local file="$1" pattern="$2" timeout="$3" poll="${4:-1}"
  local start=$(date +%s)
  while [ $(( $(date +%s) - start )) -lt "$timeout" ]; do
    if grep -aqE "$pattern" "$file" 2>/dev/null; then
      echo "MATCH:$pattern"
      return 0
    fi
    sleep "$poll"
  done
  echo "TIMEOUT:$pattern after ${timeout}s" >&2
  echo "--- serial tail ---" >&2
  tail -n 40 "$file" >&2 || true
  return 1
}

# fail_if <file> <pattern> <label>
fail_if() {
  local file="$1" pattern="$2" label="$3"
  if grep -aqE "$pattern" "$file" 2>/dev/null; then
    echo "FAIL:$label matched $pattern" >&2
    tail -n 40 "$file" >&2 || true
    return 1
  fi
  return 0
}
