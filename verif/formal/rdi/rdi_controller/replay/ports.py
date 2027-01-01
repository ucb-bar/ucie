# ports.py <RdiControllerView.sv> reads the current ports of the design, so that
# the bench cannot get out of date. It writes these files.
#   ports.svh  a signal for each port, and the inputs taken from a trace
#   ports.txt  name and width of each input that a trace gives
#   ports.tcl  the same inputs for hold.tcl, which holds them
import re, sys
text = re.sub(r"//.*", "", open(sys.argv[1]).read())
header = re.search(r"\bmodule RdiControllerView\s*\((.*?)\);", text, re.S)
if not header: sys.exit(f"no module RdiControllerView in {sys.argv[1]}")
ports, direction, high = [], None, 0
for item in header.group(1).split(","):
    m = re.fullmatch(r"\s*(?:(input|output)\s+(?:\[(\d+):0\]\s*)?)?(\w+)\s*",
                     item)
    if not m or not (m.group(1) or direction):
        sys.exit(f"can't read the port: {item.strip()}")
    # Port without a direction inherits the direction and width of the
    # previous one
    if m.group(1): direction, high = m.group(1), int(m.group(2) or 0)
    ports.append((direction, high + 1, m.group(3)))
given = [(n, w) for d, w, n in ports if d == "input" and n not in
         ("clk", "por")]
if given[0][0] != "dom_rst": given.sort(key=lambda p: p[0] != "dom_rst")
# Bench derives dom_rst from the trace and its own reset
taken = ["rst_bit"] + [n for n, _ in given if n != "dom_rst"]
with open("ports.svh", "w") as f:
    for _, w, n in ports:
        if n not in ("clk", "por"):
            f.write(f"  logic {f'[{w - 1}:0] ' if w > 1 else ''}{n};\n")
    f.write(f"  localparam int WIDTH = {sum(w for _, w in given)};\n")
    f.write("  logic [WIDTH-1:0] v[0:255], now;\n  logic rst_bit;\n")
    f.write("  assign {" + ",\n    ".join(taken) + "} = now;\n")
open("ports.txt", "w").write("".join(f"{n} {w}\n" for n, w in given))
open("ports.tcl", "w").write(
    "set inputs {" + " ".join(n for n, _ in given) + "}\n")
