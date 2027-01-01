# comb.py <file>... changes copies of the checkers for a simulator. A simulator
# evaluates a wire that is set by a function reading other nets only once, so
# each such wire becomes an always_comb. A name used before its declaration is
# declared first. Three rules are eventualities with constructs that VCS doesn't
# support and that no finite run can judge. Jasper proves them.
import re, sys
ONLY_FORMAL = (r"^ *(assert_rdi_phy_(?:retrain|disabled|linkreset)"
               r"_req_served_eventually):\s*assert property\s*\(\s*\w+\s*\);\n")
for f in sys.argv[1:]:
    s = open(f).read()
    left_out = re.findall(ONLY_FORMAL, s, re.M)
    s = re.sub(ONLY_FORMAL, "", s, flags=re.M)
    fs = set(re.findall(r"function automatic \w+(?: *\[[^\]]*\])* (\w+)", s))
    combs = 0
    def fix(m):
        global combs
        width, name, expr = m.group(2) or "", m.group(3), m.group(4)
        if not any(re.search(rf"\b{x}\(", expr) for x in fs): return m.group(0)
        combs += 1
        kind = "" if m.group(1) == "assign" else f"logic {width}{name};\n  "
        return f"{kind}always_comb {name} = {expr};"
    s = re.sub(r"\b(wire|assign) (\[[^\]]*\] )?(\w+) =\s*([^;]*);", fix, s)
    ports = s.index("\n);\n", s.index("\nmodule ")) + 4
    first = []
    for m in list(re.finditer(r"^  (wire|logic) (\w[^;=\[]*)( =|;)", s, re.M)):
        for name in re.split(r",\s*", m.group(2)):
            before = re.sub(r"//.*", "", s[ports:m.start()])
            if re.search(rf"\b{name}\b", before): first.append(name)
    for name in first:
        s = re.sub(rf"^  wire {name} =", f"  assign {name} =", s, flags=re.M)
        s = re.sub(rf"^(  logic [^;\[]*), {name}\b", r"\1", s, flags=re.M)
        s = re.sub(rf"^  logic {name}, ", "  logic ", s, flags=re.M)
        s = re.sub(rf"^  logic {name};\n", "", s, flags=re.M)
    if first: s = s[:ports] + f"  logic {', '.join(first)};\n" + s[ports:]
    open(f, "w").write(s)
    print(f"{f}: {combs} always_comb, declared first: {' '.join(first) or '-'},"
          f" left out: {' '.join(left_out) or '-'}")
