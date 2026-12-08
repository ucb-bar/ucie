#!/bin/bash
# Elaborates LogicalPhy with separate divided clocks and runs SpyGlass CDC.
# Reports go to scala/out/cdc/logphy_cdc/consolidated_reports.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
scala=$(cd "$here/../../scala" && pwd)
work=$scala/out/cdc
export CDC_SGDC=$here/cdc.sgdc

if ! command -v sg_shell > /dev/null; then
  echo "sg_shell is not on PATH" >&2
  exit 1
fi

mkdir -p "$work"
(cd "$scala" && ./mill runMain \
  edu.berkeley.cs.uciedigital.elaboration.MainLogicalPhySeparateDivClocks) \
  > "$work/elab.log" 2>&1
rm -rf "$work/rtl"
mv "$scala/generatedVerilog/logphy/separateDivClocks" "$work/rtl"
rmdir "$scala/generatedVerilog/logphy" "$scala/generatedVerilog" 2>/dev/null || true
sed "s|^|$work/rtl/|" "$work/rtl/filelist.f" | grep -v "/$" > "$work/files.f"

cd "$work"
sg_shell -tcl "$here/run.tcl" > sg.log 2>&1
echo "Reports in $work/logphy_cdc/consolidated_reports"
