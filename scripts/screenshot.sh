#!/usr/bin/env bash
# Captures Plooperator's main window, and only that window, from the Debug build in
# build/, so a UI change can be checked without someone looking at the screen.
#
# Started with -PlooperatorWindowID YES, the app prints its window number and quits
# a few seconds later on its own; screencapture -l then grabs just that window,
# materials and shadow included. Extra arguments go to the app, so the DEBUG
# snapshot options choose the page, the selected button and the appearance:
#
#   scripts/screenshot.sh out.png -PlooperatorSnapshotPage layer:2 -PlooperatorSnapshotButton 0,3
#   scripts/screenshot.sh out.png -PlooperatorSnapshotPage macros -PlooperatorSnapshotAppearance light
#
# Requirements: a Debug build at build/ (see AGENTS.md, "Build and test") and
# Screen Recording permission for the terminal that runs this script.
#
# Usage: scripts/screenshot.sh OUT.png [app arguments...]
set -euo pipefail

usage() { awk 'NR==1 && /^#!/ {next} /^#/ {sub(/^# ?/,""); print; next} {exit}' "$0"; }

if [[ $# -lt 1 || $1 == -h || $1 == --help ]]; then
  usage
  [[ $# -ge 1 ]] && exit 0
  exit 2
fi

out=$1
shift
root=$(cd "$(dirname "$0")/.." && pwd)
app="$root/build/Build/Products/Debug/Plooperator.app/Contents/MacOS/Plooperator"
if [[ ! -x $app ]]; then
  echo "!! no Debug build at $app; build it first (see AGENTS.md)" >&2
  exit 1
fi

log=$(mktemp)
trap 'rm -f "$log"' EXIT

echo "==> launching the Debug build"
"$app" -PlooperatorWindowID YES -ApplePersistenceIgnoreState YES "$@" >"$log" 2>/dev/null &
pid=$!

# The app prints its window number after -PlooperatorSnapshotDelay seconds
# (default 3); allow that plus 10 s for launching and loading the trackball.
delay=3
args=("$@")
for ((i = 0; i + 1 < ${#args[@]}; i++)); do
  if [[ ${args[i]} == -PlooperatorSnapshotDelay && ${args[i + 1]} =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    delay=${args[i + 1]%%.*}
  fi
done
wait_seconds=$((delay + 10))

id=""
for _ in $(seq 1 $((wait_seconds * 4))); do
  id=$(awk '/^window:/ {print $2; exit}' "$log")
  [[ -n $id ]] && break
  sleep 0.25
done
if [[ -z $id ]]; then
  echo "!! the app printed no window number within $wait_seconds s" >&2
  kill "$pid" 2>/dev/null || true
  exit 1
fi

screencapture -x -o -l"$id" "$out"
echo "==> captured $out (window $id)"
wait "$pid" 2>/dev/null || true
