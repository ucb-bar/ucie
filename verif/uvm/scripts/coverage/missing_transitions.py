#!/usr/bin/env python3
"""FSM transitions that the last VCS coverage report misses. RUN is the
output folder of make coverage.

    missing_transitions.py RUN
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
RULER = "\n" + "-" * 79 + "\n"
COVERED = re.compile(r"^(\S+)\s+\d+\s+(Not Covered|Covered)", re.MULTILINE)


def main():
    report = pathlib.Path(sys.argv[1]) / "coverage"
    text = (report / "modinfo.txt").read_text(errors="replace")
    modules = re.split(r"^FSM Coverage for Module : ", text, flags=re.M)[1:]
    for part in modules:
        module = part.split("\n")[0].strip()
        part = part.split(RULER + "Branch")[0]
        for fsm in re.split(r"^Summary for FSM :: ", part, flags=re.M)[1:]:
            print_fsm(module, fsm)


def print_fsm(module, fsm):
    items = COVERED.findall(fsm)
    moves = [name for name, _ in items if "->" in name]
    missing = [name for name, state in items if state != "Covered"]
    states = [name for name in missing if "->" not in name]
    missing_moves = [name for name in missing if "->" in name]
    print(f"{module} {fsm.split()[0]}: "
          f"{len(moves) - len(missing_moves)} of {len(moves)} transitions, "
          f"states missing: {' '.join(states) or 'none'}")
    for name in missing_moves:
        print("   ", name.replace("'h", ""))


if __name__ == "__main__":
    main()
