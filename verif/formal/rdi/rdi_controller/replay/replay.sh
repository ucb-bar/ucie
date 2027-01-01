#!/bin/bash
# Runs each of rdi_controller's five timers to its end in VCS, about 2^24
# clocks, which Jasper cannot reach. The checker is active during the run.
#
#   replay.sh [-t] <elab dir> <work dir>
#
#   -t  let Jasper find the traces anew, for RTL whose ports or timers changed.
#       Else the .hex files here are used, and ports.txt has to agree with the
#       design. To keep new traces, copy <work dir>/*.hex and ports.txt here.
#
# <elab dir> has rtl/filelist.f and verif_cfg_pkg.sv, as for run_formal.sh.
# vcs and urg have to be on PATH, and jg for -t. It needs five cores for some
# minutes. The work dir must be new. It receives a log for each timer, urgReport
# and command.txt.
# Exits nonzero if a timer does not reach its end or a rule fails.
set -euo pipefail

traces=0
if [[ ${1:-} == -t ]]; then traces=1; shift; fi
if (($# != 2)); then
  sed -n '2,/^set/{/^set/d;s/^# \{0,1\}//;p}' "$0"
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
formal=$(cd "$here/../../.." && pwd)
elab=$(cd "$1" && pwd)
mkdir -p "$2"
work=$(cd "$2" && pwd)
if [[ -n $(ls -A "$work") ]]; then
  echo "$work is not empty, give a new work dir" >&2
  exit 2
fi
echo "replay.sh $*" > "$work/command.txt"
cd "$work"
cp "$here"/{tb.sv,vectors.py,comb.py,ports.py} .
python3 ports.py "$elab/rtl/RdiControllerView.sv"
timers=(stall clock linkerror request drain)

if ((traces)); then
  mkdir jasper
  cp -r "$formal" formal
  target=formal/rdi/rdi_controller
  sed -n '/^set wait_assumes/,/^}/p' "$formal/rdi/rdi_controller/prove.tcl" |
    cat - ports.tcl "$here/hold.tcl" > $target/prove.tcl
  # Simulation adds no synchronizer skew, so the traces must not either
  VERIF_NO_SKEW=1 formal/flow/run_formal.sh rdi_controller "$elab" "$work/jasper" \
    > jasper.log 2>&1 || true
  for n in "${timers[@]}"; do
    vcd=$(find jasper -name "hold_$n.vcd" | head -n 1)
    [[ -n $vcd ]] || { echo "no trace for $n, see jasper.log" >&2; exit 1; }
    python3 vectors.py "$vcd" $n.hex > $n.at
  done
else
  if ! diff "$here/ports.txt" ports.txt; then
    echo "the design's ports aren't those of the .hex files, run with -t" >&2
    exit 1
  fi
  cp "$here"/*.hex .
  for n in "${timers[@]}"; do python3 vectors.py --at $n.hex > $n.at; done
fi

# Simulator evaluates a wire set by a function that reads other nets only
# once, so the copies of these files get an always_comb for it
sed "s|^|$elab/rtl/|" "$elab/rtl/filelist.f" > rtl.f
while read -r f; do
  case $f in
    *rdi_controller_fv.sv | *rdi_controller_waits_fv.sv | *rdi_phy_props.sv)
      cp "$formal/$f" .
      python3 comb.py "$(basename "$f")"
      basename "$f" >> sva.f ;;
    *) echo "$formal/$f" >> sva.f ;;
  esac
done < <(grep -v '^ *\(//\|#\|$\)' "$formal/rdi/rdi_controller/sva.f")
echo "+tree tb.view.dut" > cover.cfg
measure=line+cond+tgl+branch
# Port left unconnected is an error, not a warning
vcs -full64 -sverilog -timescale=1ns/1ps -assert svaext -assert enable_diag \
  -error=TFIPC +incdir+"$work" \
  -cm $measure -cm_hier cover.cfg -cm_dir simv.vdb \
  "$elab/verif_cfg_pkg.sv" -f sva.f -f rtl.f tb.sv -top tb -o simv \
  -l build.log > /dev/null 2>&1 || { tail -n 20 build.log >&2; exit 1; }

for n in "${timers[@]}"; do
  read -r length hold < $n.at
  ./simv +NAME=$n +LENGTH="$length" +HOLD="$hold" -cm $measure -cm_name $n \
    -cm_dir simv.vdb -assert nopostproc > $n.log 2>&1 &
done
wait
urg -dir simv.vdb -format both -report urgReport > urg.log 2>&1

result=0
for n in "${timers[@]}"; do
  if grep -q "^TOP at clock .* count ffffff" $n.log &&
    grep -q "^END at clock" $n.log && ! grep -qi "failed at\|fatal" $n.log
  then echo "pass $n $(grep '^TOP' $n.log)"
  else echo "FAIL $n, see $n.log"; result=1
  fi
done
exit $result
