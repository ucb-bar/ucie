# vectors.py <vcd> <out> writes the inputs of RdiControllerView at each clock
# edge. vectors.py --at <out> only reads an existing out file.
# Both print the number of clocks and the clocks in which the count may be held.
import re, sys
def where(out):
    # Where the longest stretch of equal inputs begins
    best, at, n = 0, 0, 0
    for k in range(1, len(out)):
        n = n + 1 if out[k] == out[k - 1] else 0
        if n > best: best, at = n, k
    print(len(out), at - 2)
if sys.argv[1] == "--at":
    where(open(sys.argv[2]).read().split())
    sys.exit()
# the inputs and their widths, as ports.py read them from the design
PORTS = [(n, int(w)) for n, w in map(str.split, open("ports.txt"))]
ids, scope, val, out, clk_id, last = {}, [], {}, [], None, None
want = {p for p, _ in PORTS}
lines = open(sys.argv[1]).read().split("$enddefinitions")
HEADER = (r"\$scope\s+\w+\s+(\S+)|\$upscope|"
          r"\$var\s+\w+\s+(\d+)\s+(\S+)\s+(\S+)")
for m in re.finditer(HEADER, lines[0]):
    if m.group(1): scope.append(m.group(1))
    elif m.group(0) == "$upscope": scope.pop()
    elif scope and scope[-1] == "RdiControllerView":
        if m.group(4) in want: ids.setdefault(m.group(3), []).append(m.group(4))
        if m.group(4) == "clk": clk_id = m.group(3)
def number(v): return int(re.sub("[xXzZ]", "0", v), 2)
def row():
    r = 0
    for p, w in PORTS: r = r << w | (val.get(p, 0) & (1 << w) - 1)
    return r
# Edge takes the values from before it
clk, before, now = 0, None, []
def step(changes):
    global clk
    rises = any(i == clk_id and v == "1" for i, v in changes) and clk == 0
    # Jasper changes the inputs with the edge, so the new values are for this
    # clock
    for i, v in changes:
        for p in ids.get(i, []): val[p] = number(v)
        if i == clk_id: clk = number(v)
    if rises: out.append(row())
changes = []
for l in lines[1].splitlines():
    l = l.strip()
    if l.startswith("#"): step(changes); changes = []
    elif l and l[0] in "01xXzZ": changes.append((l[1:], l[0]))
    elif l and l[0] in "bB":
        v, i = l[1:].split(); changes.append((i, v))
step(changes)
missing = want - {p for l in ids.values() for p in l}
if missing: sys.exit(f"not in the trace: {missing}")
width = sum(w for _, w in PORTS)
digits = (width + 3) // 4
open(sys.argv[2], "w").write("".join(f"{r:0{digits}x}\n" for r in out))
where(out)
