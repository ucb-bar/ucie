#!/usr/bin/env python3
"""Sorts the condition rows that a proof rules out only inside their branch.

    branch_proofs.py write MODINFO UNREACHABLE OUT
    branch_proofs.py apply MODINFO UNREACHABLE OUT RESULT > NEW

A part of an expression is only judged while the branch of the ?: around it is
taken. For some rows the proof needs that branch, and join_proofs.py marks them
with "branch". Their proof is about the row and the branch together, so the item
can't be reached either way. It says little if nothing ever takes the branch, so
this script tells the two kinds apart.

The first form writes OUT.sv and OUT.txt for unreachable/prove.tcl with one
question for each branch, and OUT.rows with the branch of each row. The second
one reads result.txt of that run. A row keeps "branch" if its branch is
unreachable. It gets "inside" if the branch is reached, by a trace of the proof
or by the runs, which show that with another row of the same expression. With
neither the row becomes "open". The branches come from the conditions around the
expression as VCS reports them.
"""
import collections
import contextlib
import io
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE / "unreachable")]
import coverage_holes  # noqa: E402
import join_proofs  # noqa: E402
import open_items  # noqa: E402


def write(report, listed, out):
    wanted = set()
    for line in open(listed):
        state, kind, *row = line.rstrip("\n").split("\t")
        if (state, kind) == ("proven", "row") and row[-1] == "branch":
            wanted.add(tuple(row[:3]))
    text = open(report, errors="replace").read()
    branches = collections.OrderedDict()
    of_row = collections.defaultdict(list)
    for module, part in coverage_holes.split_modules(text, "Cond"):
        alone = {}
        with contextlib.redirect_stderr(io.StringIO()):
            rows = list(open_items.list_rows(part))
        for hit, kind, expression, values, _ in rows:
            if kind == "alone":
                alone[expression, values] = hit
            elif (module, expression, values) in wanted:
                end = " && " + alone[expression, values]
                if not hit.endswith(end):
                    sys.exit(f"no branch found for {expression}")
                found = branches.setdefault(module, [])
                branch = hit[:-len(end)]
                if branch not in found:
                    found.append(branch)
                number = found.index(branch)
                of_row[module, expression, values].append((number, branch))
    if set(of_row) != wanted:
        sys.exit(f"rows not found: {wanted - set(of_row)}")
    with open(f"{out}.sv", "w") as binds, open(f"{out}.txt", "w") as index:
        binds.write("module open_items #(parameter int N = 1)\n"
                    "    (input logic [N-1:0] hit);\nendmodule\n")
        for module, found in branches.items():
            hits = ",\n  ".join(f"({branch})" for branch in reversed(found))
            binds.write(f"\nbind {module} open_items #({len(found)}) "
                        f"u_open (.hit({{\n  {hits}}}));\n")
            for number, branch in enumerate(found):
                index.write(f"{module}\t{number}\t{branch}\n")
    with open(f"{out}.rows", "w") as rows:
        for row, found in of_row.items():
            for number, branch in found:
                rows.write("\t".join([*row, str(number), branch]) + "\n")


def apply(report, listed, out, result):
    blocks = collections.defaultdict(list)
    for block, module in join_proofs.map_instances(
            open(report, errors="replace").read()).items():
        blocks[module].append(block)
    seen = {(module, expression)
            for module, part in coverage_holes.split_modules(
                open(report, errors="replace").read(), "Cond")
            for _, expression, rows in coverage_holes.list_conditions(
                part, "Covered") if rows}
    states = {}
    for line in open(result):
        found = re.search(r'item:(?:(\S+?)\.)?u_open:(\d+)"?\s+(\S+)', line)
        states[found.group(1) or "", int(found.group(2))] = found.group(3)
    found = collections.defaultdict(list)
    for line in open(f"{out}.rows"):
        *row, number, _ = line.rstrip("\n").split("\t")
        found[tuple(row)] += [states[block, int(number)]
                              for block in blocks[row[0]]]
    for line in open(listed):
        fields = line.rstrip("\n").split("\t")
        if fields[-1] == "branch":
            row = found[tuple(fields[2:5])]
            if "covered" in row or tuple(fields[2:4]) in seen:
                fields[-1] = "inside"
            elif set(row) != {"unreachable"}:
                fields = ["open", *fields[1:-1], "state of its branch unknown"]
        print("\t".join(fields))


if __name__ == "__main__":
    {"write": write, "apply": apply}[sys.argv[1]](*sys.argv[2:])
