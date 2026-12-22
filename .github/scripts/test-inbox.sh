#!/usr/bin/env bash
set -uo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
filter="$root/home/dot_config/inbox/inbox.jq"

failures=0
for input in "$root"/.github/scripts/fixtures/inbox/*.input.json; do
  name=$(basename "$input" .input.json)
  want="${input%.input.json}.expected.json"
  if diff <(jq -c '.[]' "$want") <(jq -f "$filter" "$input" | jq -c '.[] | {state, key, reasons}'); then
    echo "ok   $name"
  else
    echo "FAIL $name"
    failures=$((failures + 1))
  fi
done

exit $((failures > 0))
