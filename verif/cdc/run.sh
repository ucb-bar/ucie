#!/bin/bash
# Elaborates the controller as the chip builds it and runs SpyGlass on it and on
# the receive queue beside it.
#
#   run.sh cdc|rdc <out dir>
#
# cdc checks the clock domain crossings and exits nonzero if one has no
# synchronizer. rdc only reports the reset domain crossings, for a review.
# Reports go to <out dir>/consolidated_reports/<design>. With DRY_RUN set it
# only prints the commands.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
scala=$(cd "$here/../../scala" && pwd)
check=$1
work=$(realpath -m "$2")
elaborate="./mill verif.runMain edu.berkeley.cs.uciedigital.verif.CdcElab"

if [[ -n ${DRY_RUN:-} ]]; then
  echo "cd $scala && $elaborate $work/rtl"
  for design in "controller UcieController" "rx_queue UcieRxQueue"; do
    read -r name top <<< "$design"
    echo "cd $work && CDC_NAME=$name CDC_TOP=$top CDC_SGDC=$work/$name.sgdc" \
      "sg_shell -tcl $here/$check.tcl > $name.log 2>&1"
  done
  exit
fi
mkdir -p "$work"

if ! command -v sg_shell > /dev/null; then
  echo "sg_shell is not on PATH" >&2
  exit 1
fi

if ! (cd "$scala" && $elaborate "$work/rtl") > "$work/elab.log" 2>&1; then
  echo "The Verilog was not generated, see $work/elab.log" >&2
  exit 1
fi
# Simulation assertions aren't in the netlist
grep -v "/$\|^verification/" "$work/rtl/filelist.f" | sed "s|^|$work/rtl/|" \
  > "$work/files.f"

cd "$work"
# So that no report of an earlier run is taken for this one's
rm -rf controller_* rx_queue_* consolidated_reports
mkdir consolidated_reports

# Build with flit formats has crossings of its own
controller=("$here/controller.sgdc")
if [[ -f $work/rtl/FlitRx.sv ]]; then
  controller+=("$here/flits.sgdc")
fi

# <name> <top> <constraints>. The chip's receive queue lies outside of the
# controller.
check_design() {
  local name=$1 top=$2 reports struct
  cat "${@:3}" > "$name.sgdc"
  CDC_NAME=$name CDC_TOP=$top CDC_SGDC=$work/$name.sgdc \
    sg_shell -tcl "$here/$check.tcl" > "$name.log" 2>&1 || true
  reports=${name}_$check/consolidated_reports

  # SpyGlass ends well after a fatal message too, with nothing checked
  struct=$(find "$reports" -path "*${check}_verify_struct/moresimple.rpt" \
    2> /dev/null || true)
  if [[ -z $struct ]] ||
    grep -q "FATAL MESSAGES" "$reports"/*/moresimple.rpt; then
    echo "SpyGlass gave up, see $work/$name.log"
    return 1
  fi
  ln -s "../$reports" "consolidated_reports/$name"
  if [[ $check == cdc ]] && grep "Ac_unsync" "$struct"; then
    echo "$name: crossings without a synchronizer, see the lines above"
    return 1
  fi
}

failed=0
check_design controller UcieController "${controller[@]}" || failed=1
check_design rx_queue UcieRxQueue "$here/rx_queue.sgdc" || failed=1
exit $failed
