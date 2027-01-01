#!/usr/bin/env python3
"""Adds up what is open in every instance of the design, group by group.

    count_holes.py LIST REPORT EXCLUDED_REPORT
        [OTHER_REPORT RTL OTHER_RTL]

A report has two numbers for the same thing. The total at its top counts an
item once for each instance. The list of its modules counts it once for each
module, and as met as soon as one instance has met it. The columns lead from
the second number to the first.

  A  items that no instance has met, once for each module. The list of modules
  B  the same items again in the other instances of the module
  C  items that this instance hasn't met, but another one of the module has

REPORT is modinfo.txt of a run and EXCLUDED_REPORT the same with exclusions.txt
applied, so the difference is what the proofs rule out. OTHER_REPORT is a second
testbench with the same block. An item counts as met there only in the same
instance, and only if the Verilog of the module is the same in RTL and OTHER_RTL
without its comments.

LIST gets every hole that isn't proven unreachable, with its instance, its
module, its group and the item itself.
"""
import collections
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import coverage_holes as holes  # noqa: E402

TITLES = {"Line": "Lines", "Branch": "Branches", "Cond": "Condition rows",
          "Toggle": "Toggle edges"}
RULED_OUT = "proven unreachable"
MET = "met in the same instance of the other testbench, on the same Verilog"
STAYS = "stays 0, checked by a rule, not excluded"
OPEN = "open"


def list_items(part, kind, state):
    """Each item in this state. Its place tells equal texts apart."""
    if kind == "Toggle":
        yield from holes.list_toggles(part, "Yes" if state else "No")
    elif kind == "Line":
        for item in holes.list_lines(part, "Covered" if state else
                                     "Not Covered"):
            yield item[:2]
    else:
        start = "\nBranches:" if kind == "Branch" else "\n LINE +"
        for place, block in enumerate(re.split(start, part)[1:]):
            text = re.search(r"EXPRESSION (.*?)(?=\n\s*-+\d|\n\n)", block, re.S)
            text = re.sub(r"\s+", " ", text.group(1)) if text else ""
            for row, seen in re.findall(
                    r"^[ \t]*(\S.*?)[ \t]+(Not Covered|Covered)\b",
                    block, re.M):
                if (seen == "Covered") == state:
                    yield place, text, re.sub(r"\s+", "", row)


def read_instances(path, kind):
    """Part of the report about each instance, with its module.

    A module with one instance has no part of its own for that one.
    """
    text = pathlib.Path(path).read_text(errors="replace")
    module, places, parts = None, collections.defaultdict(list), {}
    for line in text.split("\n"):
        found = re.match(r"Module( Instance)? : ([\w.$]+)", line)
        if found and found.group(1):
            places[module].append(strip_top(found.group(2)))
        elif found:
            module = found.group(2)
    of_module = {}
    for name, part in re.findall(
            rf"^{kind} Coverage for Module : (\S+)(.*?)^-{{79}}$", text,
            re.M | re.S):
        of_module[name.split("(")[0]] = part
    for name, part in re.findall(
            rf"^{kind} Coverage for Instance : (\S+)(.*?)^-{{79}}$", text,
            re.M | re.S):
        parts[strip_top(name.split("(")[0])] = part
    for module, blocks in places.items():
        for block in blocks:
            part = parts.get(block)
            if part is None and module in of_module and len(blocks) == 1:
                part = of_module[module]
            if part is not None:
                yield block, module, part


def strip_top(name):
    return name.split(".", 1)[1] if "." in name else ""


def is_reserved(module, item):
    signal, bit = item[:2]
    return (bit in holes.RESERVED_BITS and
            re.search(holes.OUTGOING[0], module) and
            re.search(holes.OUTGOING[1], signal))


def sort_holes(kind, report, excluded, other, same):
    """Every hole as (block, module, item), by group."""
    left = {(block, item) for block, _, part in read_instances(excluded, kind)
            for item in list_items(part, kind, False)}
    met = {(block, item) for block, _, part in read_instances(other, kind)
           for item in list_items(part, kind, True)} if other else set()
    groups = collections.defaultdict(list)
    for block, module, part in read_instances(report, kind):
        for item in list_items(part, kind, False):
            if (block, item) not in left:
                group = RULED_OUT
            elif module in same and (block, item) in met:
                group = MET
            elif kind == "Toggle" and is_reserved(module, item):
                group = STAYS
            else:
                group = OPEN
            groups[group].append((block, module, item))
    return groups


def list_met_somewhere(kind, report):
    """What at least one instance of the module has met."""
    return {(module, item) for _, module, part in read_instances(report, kind)
            for item in list_items(part, kind, True)}


def print_group(name, found, somewhere):
    each = {(module, item) for _, module, item in found}
    never = [hole for hole in found if hole[1:] not in somewhere]
    once = len(each - somewhere)
    print(f"| {name} | {once} | {len(never) - once} | "
          f"{len(found) - len(never)} | {len(found)} |")


def main():
    listed, report, excluded, *rest = sys.argv[1:]
    lines = []
    other, folders = (rest[0], rest[1:]) if rest else (None, None)
    same = holes.list_same(*folders) if folders else set()
    for kind, title in TITLES.items():
        groups = sort_holes(kind, report, excluded, other, same)
        somewhere = list_met_somewhere(kind, report)
        print(f"\n### {title}\n\n| Group | A | B | C | A + B + C |\n"
              "|---|---|---|---|---|")
        for group in (RULED_OUT, MET, STAYS, OPEN):
            print_group(group, groups[group], somewhere)
        print_group("not covered, as reported",
                    [hole for found in groups.values() for hole in found],
                    somewhere)
        lines += ["\t".join([title, group, *map(str, (block, module, *item))])
                  for group in (OPEN, STAYS, MET)
                  for block, module, item in groups[group]]
        print("\n| Instance | Module | Open |\n|---|---|---|")
        for (block, module), number in collections.Counter(
                hole[:2] for hole in groups[OPEN]).most_common():
            print(f"| {block or 'top of the testbench'} | {module} | "
                  f"{number} |")
    pathlib.Path(listed).write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
