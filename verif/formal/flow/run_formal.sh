#!/bin/bash
# Runs Jasper on one formal target. It doesn't need Mill, so point it at any
# directory with rtl/filelist.f, verif_cfg_pkg.sv and target.tcl.
#
#   run_formal.sh <target> <elab dir> <work dir> [--gui]
#
# The checker and interfaces come from the target's sva.f, under
# verif/formal/<layer>/. Exits nonzero on a cex, an unreached cover, or a
# vacuous assert.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
target=$1
elab=$(cd "$2" && pwd)
work=$3
mode=${4:-}

: "${JG_JOBS:=8}"
if ! command -v jg > /dev/null; then
  echo "jg is not on PATH" >&2
  exit 1
fi
export VERIF_ROOT=$(cd "$here/../.." && pwd)
export VERIF_TARGET=$target VERIF_ELAB=$elab
export JG_JOBS

mkdir -p "$work"
cd "$work"

if [[ $mode == --gui ]]; then
  VERIF_GUI=1 exec jg -tcl "$here/formal.tcl"
fi

if ! jg -batch -tcl "$here/formal.tcl" > jg.log 2>&1; then
  tail -20 jg.log
  echo "jasper failed, see $work/jg.log" >&2
  exit 1
fi

# Precondition covers are Jasper's vacuity check on each assert
awk '
  { n++ }
  $2 == "assert" && $3 != "proven" { bad++; print "FAIL " $1 " " $3 }
  $2 == "cover" && $3 != "covered" { bad++; print "FAIL " $1 " " $3 }
  END { printf "%d properties, %d failing\n", n, bad; exit bad > 0 }
' status.txt
