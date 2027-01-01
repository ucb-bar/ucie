#!/usr/bin/env python3
"""Writes the transitions that a proof rules out as an exclusion file for urg.

    exclude_proven_transitions.py DUMP PROVEN > exclusions.el

DUMP is fullexclude.fsm of `urg -dump full_exclusions fsm` for the testbench.
PROVEN has a line for each transition, as
"dut.block.register|'h1|'h2|REASON". REASON stands with the transition in the
file. It names the proof and says what else
the exclusion rests on, such as a feature that the design leaves out.
"""
import re
import sys

ARC = re.compile(r"^(\S+)\|'h(\w+)\|'h(\w+)\|(.+)$", re.M)
TRANSITION = re.compile(r"Transition 'h(\w+)->'h(\w+) ")


def main():
    dump, listed = sys.argv[1:]
    proven = {arc[:3]: arc[3] for arc in ARC.findall(open(listed).read())}
    used = set()
    # Header of the dump explains its format and contains examples of it
    parts = re.split(r"^// (?=CHECKSUM)", open(dump).read(), flags=re.M)
    for part in parts[1:]:
        lines = [line.removeprefix("// ") for line in part.splitlines()]
        checksum = lines[0]
        instance = next(line for line in lines if line.startswith("INSTANCE"))
        # Proof has the block itself as its top, and the testbench has a
        # wrapper around the block
        block = instance.split("_top.dut.")[1]
        entries = []
        for line in lines:
            if line.startswith("Fsm "):
                fsm = line
                path = f"{block}.{line.split()[1]}"
            found = TRANSITION.match(line)
            if not found or (path, *found.groups()) not in proven:
                continue
            arc = (path, *found.groups())
            used.add(arc)
            if fsm not in entries:
                entries.append(fsm)
            entries += [f'ANNOTATION: "{proven[arc]}"', line]
        if entries:
            print("\n".join([checksum, instance, *entries]) + "\n")
    for path, start, end in sorted(proven.keys() - used):
        print(f"{path} {start}->{end} is proven, and not in the coverage",
              file=sys.stderr)


if __name__ == "__main__":
    main()
