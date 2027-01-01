#!/usr/bin/env python3
"""Tells which condition rows hold as a clock edge samples them.

    watch_rows.py write MODINFO RTL_FOLDER OUT
    watch_rows.py read OUT LOG...

A simulator counts a row that lasts no time at all, and no flop ever sees that.
The first form writes OUT.sv with a watcher for all rows
of the VCS report MODINFO in each module, and OUT.txt with their names. The
second one puts the runs together and prints every row that no clock edge saw,
and whether VCS had counted it.

VCS counts the expressions of a watcher as conditions of the module it is bound
to. So MODINFO comes from a run without one, and a run with one measures no
coverage.
"""
import collections
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import coverage_holes  # noqa: E402
import open_items  # noqa: E402

WATCHER = """// Which rows ever hold as the clock samples them
module row_watcher #(parameter int N = 1, parameter string NAME = "") (
    input logic clock, input logic [N-1:0] hit);
  logic [N-1:0] held = 0;
  logic [N-1:0] now;
  clocking sampled @(posedge clock); input hit; endclocking
  always @(sampled) begin
    now = sampled.hit;
    for (int i = 0; i < N; i++) if (now[i] === 1) held[i] = 1;
  end
  final $display("ROWS_HELD %s %b", NAME, held);
endmodule
"""


def find_clock(folder, module):
    """The one clock of a module, or None if it has several or none."""
    source = folder / f"{module}.sv"
    if not source.exists():
        return None
    ports = source.read_text(errors="replace").split(");", 1)[0]
    clocks = {name for name in re.findall(r"\b(\w+)\s*(?=,|\n|$)", ports)
              if re.fullmatch(r"clk|clock|\w+_clock|\w+_clk", name)}
    return clocks.pop() if len(clocks) == 1 else None


def write(report, folder, out):
    text = pathlib.Path(report).read_text(errors="replace")
    with open(f"{out}.sv", "w") as binds, open(f"{out}.txt", "w") as index:
        binds.write(WATCHER)
        for module, part in coverage_holes.split_modules(text, "Cond"):
            if module.startswith(open_items.MONITOR):
                continue
            rows = [row for row in open_items.list_rows(part, is_open=None)
                    if row[1] == "row"]
            clock = find_clock(pathlib.Path(folder), module)
            if not rows:
                continue
            if clock is None:
                print(f"{module} has no single clock, {len(rows)} rows aren't "
                      "watched")
                continue
            hits = ",\n  ".join(f"({row[0]})" for row in reversed(rows))
            binds.write(f'\nbind {module} row_watcher #({len(rows)}, '
                        f'"{module}") u_rows (\n    .clock({clock}), '
                        f".hit({{\n  {hits}}}));\n")
            for number, row in enumerate(rows):
                index.write(f"{module}\t{number}\t{row[4]}\t{row[3]}\t"
                            f"{row[2]}\n")


def read(out, logs):
    held = collections.defaultdict(set)
    runs = 0
    for log in logs:
        found = re.findall(r"^ROWS_HELD (\S+) ([01]+)$",
                           pathlib.Path(log).read_text(errors="replace"), re.M)
        runs += bool(found)
        for module, bits in found:
            held[module] |= {number for number, bit in
                             enumerate(reversed(bits)) if bit == "1"}
    rows = [line.split("\t") for line in
            pathlib.Path(f"{out}.txt").read_text().splitlines()]
    seen = 0
    for module, number, verdict, values, text in rows:
        if int(number) in held[module]:
            seen += 1
        else:
            print(f"{module}\t{verdict}\t{values}\t{text}")
    if not runs:
        sys.exit("no log has a result, was the watcher bound at all?")
    print(f"{seen} of {len(rows)} rows held at a clock edge in {runs} runs, "
          f"{len(logs) - runs} logs have no result")
    return runs != len(logs)


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "write":
        write(*sys.argv[2:])
    elif len(sys.argv) > 3 and sys.argv[1] == "read":
        sys.exit(read(sys.argv[2], sys.argv[3:]))
    else:
        sys.exit(__doc__)
