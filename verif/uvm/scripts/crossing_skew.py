"""Writes a model of a late edge for every synchronizer of a built design.

The flow of the formal checks finds the synchronizers, so both use the same
ones. There the first flop is free, and here it keeps its old value for one
edge now and then, after its input has changed.
"""

import pathlib
import re
import sys

VERIF = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(VERIF / "formal/flow"))
import sync3_skew  # noqa: E402

MODEL = """
// Part of the testbench, though it sits inside the design
//VCS coverage off
// pragma coverage off
module {name} (
  input logic clock, input logic reset, input logic data, input logic first
);
  timeunit 1ns;
  timeprecision 1ps;
  logic one_ago;
  logic two_ago;
  // Next flop looks at the next edge only, so the old value is back in time
  always @(posedge clock{reset_edge})
    if (reset) begin
      one_ago <= 1'b{start};
      two_ago <= 1'b{start};
    end else begin
      if (first !== one_ago && first !== two_ago)
        $error("{module}.{flop} is neither on time nor one edge late");
      one_ago <= data;
      two_ago <= one_ago;
      if (data !== one_ago && crossing_skew_pkg::is_late()) begin
        automatic logic old = one_ago;
        crossing_skew_pkg::late_edges++;
        #1ps if (!reset) {module}.{flop} = old;
      end
    end
endmodule
// pragma coverage on
//VCS coverage on
bind {module} {name} u_{name} (
  .clock ({clock}), .reset ({reset}), .data ({data}), .first ({flop}));
"""
IS_CROSSING = "1'b0"
CROSSES_NOTHING = "local"


def read_settled(path):
    """What the text of the design alone doesn't tell about three flops.

    A line has a module, a pattern for the first flop, and 1'b0 where a flop
    below drives it or local where nothing crosses.
    """
    lines = [line.split() for line in path.read_text().splitlines()
             if line.strip() and not line.startswith("#")]
    return {(module, flop): kind for module, flop, kind in lines}


def write_models(rtl, settled_file, target):
    """One model for each synchronizer that the finder names in the design."""
    settled = read_settled(settled_file) if settled_file else {}
    used = set()
    parts = ["// Written by crossing_skew.py\n"]
    for path in sorted(pathlib.Path(rtl).glob("*.sv")):
        text = path.read_text()
        module = re.search(r"^module (\w+)", text, re.MULTILINE)
        if not module:
            continue
        for chain in sync3_skew.chains(text):
            flop, data, clock, reset, is_async, start, kind = chain
            for key, meaning in settled.items():
                if key[0] == module[1] and re.fullmatch(key[1], flop):
                    kind = meaning
                    used.add(key)
            if kind == CROSSES_NOTHING:
                continue
            if kind not in ("sync", IS_CROSSING):
                raise SystemExit(f"{module[1]}.{flop} takes {data}, which is "
                                 f"no flop. Name it in crossings.txt")
            parts.append(MODEL.format(
                name=f"{module[1]}_{flop}_skew", module=module[1], flop=flop,
                data=data, clock=clock, reset=reset, start=int(start),
                reset_edge=" or posedge reset" if is_async else ""))
    if set(settled) - used:
        raise SystemExit(f"{settled_file} has a line that fits nothing, "
                         f"{sorted(set(settled) - used)}")
    if len(parts) == 1:
        raise SystemExit(f"no synchronizer in {rtl}")
    target.write_text("".join(parts))
    return len(parts) - 1
