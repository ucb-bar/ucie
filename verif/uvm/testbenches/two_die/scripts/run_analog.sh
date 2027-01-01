#!/bin/bash
# The two dies with analog Lanes, in Xcelium with Spectre. One run takes most of
# a day, so it isn't a row of testbench.yaml.
#
#   run_analog.sh <folder with the Verilog of two_die> <folder for the run>
#                 [--rate GT/s] [--seed n] [--threads n] [--stop-us n]
#                 [+plusarg ...]
#
# Without plusargs the script runs the row at 32 GT/s of status.md. The
# simulation is saved after each training step. The log ends with the same
# lines as the log of any other row, and [test_verdict] shows the result.
set -euo pipefail
{
here=$(cd "$(dirname "$0")" && pwd)
design=$(cd "$1" && pwd); mkdir -p "$2"; out=$(cd "$2" && pwd); shift 2
rate=32 seed=1 threads=16 stop_us=1000 extra=()
while [ $# -gt 0 ]; do
  case $1 in
    --rate) rate=$2; shift 2 ;;
    --seed) seed=$2; shift 2 ;;
    --threads) threads=$2; shift 2 ;;
    --stop-us) stop_us=$2; shift 2 ;;
    +*) extra+=("$1"); shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
[ ${#extra[@]} -gt 0 ] || extra=(+PHASE_STEP=4 +QUICK_SWEEP +NUM_WORDS=64
  +TRAIN_LIMIT_US=200 +known_limit=clock_stops_for_phase_write)

# xrun uses the amsspice next to the first spectre on PATH, and several tools
# ship a spectre without a working amsspice
found=""
for spectre in $(type -aP spectre); do
  answer=$("$(dirname "$spectre")/amsspice" -V 2>&1 || true)
  if [[ $answer != *ERROR* ]]; then found=$(dirname "$spectre"); break; fi
done
[ -n "$found" ] || { echo "no working Spectre on PATH" >&2; exit 1; }
export PATH=$found:$PATH

python3 -B "$here/prepare.py" --design "$design" --build "$out" \
  --sim xcelium --config eye_phy > "$out/prepare.log"

# Analog solver uses the same supply and edge times as the design
cat > "$out/amscf.scs" << END
simulator lang=spectre
global 0 vdd!
amsd {
    ie vsup=0.75 tr=20p tf=20p rout=0
}
tran tran stop=${stop_us}u method=gear2only maxstep=10n annotate=status
END

export CHECKPOINT=saved
cd "$out"
common=(-64bit -xmlibdirpath "$out" -timescale 1ps/100fs -uvm
  -uvmhome CDNS-1.2 -dmsaoi
  -spectre_args "+preset=mx +mt=$threads -ahdllint=warn")
xrun -elaborate "${common[@]}" amscf.scs -f prepared.f -top tb \
  -l compile.log > /dev/null
# Failed design assertion ends the run in an error, but the log has the result
xrun -R -svseed "$seed" "${common[@]}" +UVM_TESTNAME=ucie_link_test \
  +RATE="$rate" +UVM_NO_RELNOTES "${extra[@]}" \
  -input "$here/checkpoint.tcl" -l run.log > /dev/null || true
grep "test_verdict" run.log
exit
}
