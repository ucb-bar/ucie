#!/usr/bin/env python3
"""Joins what the proofs on the bare design say about each coverage item.

    join_proofs.py MODINFO PROOF_FOLDER ARC_RESULT
        [REACHABLE REACHABLE_ARCS] > unreachable.txt

MODINFO is modinfo.txt of the coverage report. The report counts an item once
for each module, so it is unreachable only if it is so in every place where the
module is used. PROOF_FOLDER is the output of unreachable/prove.sh and
ARC_RESULT has lines "with_none | unreachable | INSTANCE.REGISTER|'h1|'h2". All
of them come from runs with every input free and no assumption.

Only "unreachable" counts there, as they may begin in a state that never comes.
REACHABLE and REACHABLE_ARCS are the same results of a run that begins as the
reset leaves the design, and only "covered" counts in them. Without them nothing
is called reachable.

A proven row ends in "branch" if the row alone could come, and only never while
the simulator looks at it.
"""
import collections
import pathlib
import re
import sys


def map_instances(text):
    """Module of each block of the design, by its name in the proofs."""
    modules = {}
    module = None
    for line in text.split("\n"):
        found = re.match(r"Module : (\S+)", line)
        if found:
            module = found.group(1)
        found = re.match(r"Module Instance : \w+_top\.dut(?:\.(\S+))?\s*$",
                         line)
        if found and module:
            modules[found.group(1) or ""] = module
    return modules


def read_states(result):
    """Whether each item is ruled out, by place and number."""
    states = {}
    for line in open(result):
        found = re.search(r'item:(?:(\S+?)\.)?u_open:(\d+)"?\s+(\S+)', line)
        if found:
            states[(found.group(1) or "", int(found.group(2)))] = found.group(3)
    return states


def read_items(folder, modules):
    """What the proof says about each item, for each place of its module."""
    states = read_states(folder / "result.txt")
    places = collections.defaultdict(list)
    for block, module in modules.items():
        places[module].append(block)
    items = collections.defaultdict(list)
    for line in open(folder / "items.txt"):
        module, number, kind, name, value = line.rstrip("\n").split("\t")
        key = (kind, module, name, "any" if kind == "bit" else value)
        items[key].append(int(number))
    for (kind, module, name, value), numbers in items.items():
        found = [[states.get((block, number)) for number in numbers]
                 for block in places[module]]
        yield kind, module, name, value, found


def join_items(folder, modules):
    for kind, module, name, value, found in read_items(folder, modules):
        if kind == "alone":
            continue
        # Bit has two items. If one of them is unreachable, the bit never
        # changes
        if found and all("unreachable" in each for each in found):
            yield "proven", kind, module, name, value
        elif any(set(each) == {"covered"} for each in found):
            yield "reachable", kind, module, name, value
        else:
            yield "open", kind, module, name, value


def list_branch_rows(folder, modules):
    """Rows that something can cause while their branch isn't taken."""
    return {(module, name, value)
            for kind, module, name, value, found in read_items(folder, modules)
            if kind == "alone" and
            not all("unreachable" in each for each in found)}


def join_arcs(result, modules):
    places = collections.Counter(modules.values())
    found = collections.defaultdict(dict)
    # Last result for a transition counts
    for state, block, start, end in re.findall(
            r"^.*with_none \| (\w+) \| (\S+)\.\w+\|'h(\w+)\|'h(\w+)$",
            open(result).read(), re.M):
        arc = (modules.get(block), f"'h{start}->'h{end}")
        found[arc][block] = state
    for (module, arc), states in found.items():
        seen = list(states.values())
        if module and len(seen) == places[module]:
            state = ("proven" if set(seen) == {"unreachable"} else
                     "reachable" if "covered" in seen else "open")
            yield state, "arc", module, arc, "1"


def join_runs(folder, arcs, modules):
    return [*join_items(pathlib.Path(folder), modules),
            *join_arcs(arcs, modules)]


def main():
    report, *runs = sys.argv[1:]
    modules = map_instances(open(report, errors="replace").read())
    found = join_runs(*runs[:2], modules)
    reached = {item[1:] for item in (join_runs(*runs[2:], modules)
                                     if len(runs) > 2 else [])
               if item[0] == "reachable"}
    wrong = [item for state, *item in found
             if state == "proven" and tuple(item) in reached]
    if wrong:
        sys.exit(f"proven unreachable and yet reached: {wrong[:5]}")
    found = [("proven" if state == "proven" else
              "reachable" if tuple(item) in reached else "open", *item)
             for state, *item in found]
    by_branch = list_branch_rows(pathlib.Path(runs[0]), modules)
    for item in found:
        needs_branch = item[:2] == ("proven", "row") and item[2:] in by_branch
        print("\t".join([*item, "branch"] if needs_branch else item))


if __name__ == "__main__":
    main()
