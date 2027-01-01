#!/bin/bash
# Asks Jasper which open coverage items the design can reach at all.
#
#     prove.sh BUILD MODINFO OUT_FOLDER JOBS LIMIT
#
# BUILD is the rtl.dest folder of the target. LIMIT is the time for all proofs,
# for example 1800s. jg has to be on the path.
#
# Result lists the unreachable items. The reachable items need a second run
# with PROOF_OF_REACHABLE=1, as the first run may begin in an unreachable state.
set -e
here=$(cd "$(dirname "$0")" && pwd)
export PROOF_BUILD=$(realpath "$1") PROOF_JOBS=$4 PROOF_LIMIT=$5
report=$(realpath "$2")
mkdir -p "$3"
cd "$3"
rm -rf jgproject
python3 "$here/open_items.py" "$report" items 2> left_out.txt
export PROOF_ITEMS=$PWD/items
# If a check of the reset fails, no result is written, and an old file would
# look like a valid result
rm -f result.txt
if ! jg -batch -tcl "$here/prove.tcl" > jg.txt 2>&1 || [ ! -s result.txt ]; then
  grep "^ERROR" jg.txt || tail -5 jg.txt
  exit 1
fi
grep "^control" jg.txt
