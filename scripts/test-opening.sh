#!/bin/bash
# Opens a statement with Folio the way the Finder does, once to start the app and once while it runs.
# Needs the app from "xcodebuild build-for-testing -derivedDataPath build". Uses made-up data.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/Build/Products/Debug/Folio.app"
statement="$PWD/$(find UITests -name revolut-stocks.csv | head -1)"

entries() {
  sudo log show --start "$start" --style compact --predicate 'subsystem == "io.github.tadeassindelarcz-create.Folio"'
}

expect_import() {
  for _ in $(seq 15); do
    sleep 2
    if [[ "$(entries)" == *"Import on screen"* ]]; then echo "$1: passed"; return; fi
  done
  echo "::error::$1: the import did not appear"
  entries
  failed=1
}

quit() {
  pkill -x Folio || true
  sleep 2
}

failed=0
quit
start=$(date "+%Y-%m-%d %H:%M:%S")
open --env FOLIO_TEST=empty -a "$app" "$statement"
expect_import "Starting Folio with a statement"
quit

start=$(date "+%Y-%m-%d %H:%M:%S")
open --env FOLIO_TEST=empty -a "$app"
sleep 5
open -a "$app" "$statement"
expect_import "Opening a statement while Folio runs"
quit
exit $failed
