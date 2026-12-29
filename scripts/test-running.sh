#!/bin/bash
# Starts Folio the way people do and checks that it opens statements and stays quick while prices move.
# Needs the app from "xcodebuild build-for-testing -derivedDataPath build". Uses made-up data.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/Build/Products/Debug/Folio.app"
statement="$PWD/$(find UITests -name revolut-stocks.csv | head -1)"
failed=0

# start <contents> [file]
start() {
  since=$(date "+%Y-%m-%d %H:%M:%S")
  open --env "FOLIO_TEST=$1" -a "$app" "${@:2}"
  sleep 6
  pid=$(pgrep -x Folio) || { echo "::error::Folio did not start"; exit 1; }
}

quit() {
  pkill -9 -x Folio || true
  sleep 2
}

entries() {
  sudo log show --start "$since" --style compact --predicate 'subsystem == "io.github.tadeassindelarcz-create.Folio"'
}

expect_import() {
  for _ in $(seq 10); do
    if [[ "$(entries)" == *"Import on screen"* ]]; then echo "$1: passed"; return; fi
    sleep 2
  done
  echo "::error::$1: the import did not appear"
  entries
  explain
  failed=1
}

processor_seconds() { ps -o time= -p "$pid" | awk -F: '{ for (i = 1; i <= NF; i++) sum = sum * 60 + $i; print sum }'; }

expect_light_work() {
  local before after share
  before=$(processor_seconds)
  sleep 10
  after=$(processor_seconds)
  share=$(awk -v a="$after" -v b="$before" 'BEGIN { printf "%d", (a - b) * 10 }')
  echo "$1: $share% of one processor core"
  if [ "$share" -gt 60 ]; then
    echo "::error::$1: too much work"
    explain
    failed=1
  fi
}

# What the app is busy with.
explain() {
  local report
  report=$(mktemp)
  sample "$pid" 4 -mayDie -file "$report" > /dev/null 2>&1 || true
  echo "::group::Call stacks"
  grep -E "\(in Folio" "$report" | sed 's/^[ +!:|]*//' | sort -rn | awk '!seen[$2 $3 $4]++' | cut -c1-220 | head -60 || true
  echo "--"
  head -700 "$report" | cut -c1-230
  echo "--"
  sed -n '/Sort by top of stack/,/Binary Images/p' "$report" | cut -c1-160 | head -50
  echo "::endgroup::"
  echo "::group::System messages"
  sudo log show --start "$since" --style compact --predicate 'process == "Folio" AND (messageType == error OR messageType == fault)' | cut -c1-300 | tail -40 || true
  echo "::endgroup::"
}

quit
start empty "$statement"
expect_import "Starting Folio with a statement"
quit

start empty
open -a "$app" "$statement"
expect_import "Opening a statement while Folio runs"
quit

start sample
expect_light_work "Sample portfolio with moving prices"
open -a "$app" "$statement"
expect_import "Opening a statement over the sample"
quit
exit $failed
