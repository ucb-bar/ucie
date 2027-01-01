#!/usr/bin/env python3
"""Closes a target's undecided lint checks with the runs of its blocks.

Superlint on a large target runs out of time on checks that the same module
decides alone. Lint reads the RTL with free inputs, so an overflow proven on
the module alone holds in every parent, and code reached there is not dead
code in the module. The coverage run of a parent shows whether the parent ever
reaches that code.

An overflow check needs the module's whole file to be the same, as a counter's
limit can sit on another line. A dead code check needs the same module,
statement and condition, as builds differ in timer lengths and tied ports. The
widths of its literals don't count, as they follow the timers. One line can
hold several checks, one per arm, and closes only when a run decides all of
them. A large run can leave the condition out, and such a check needs the same
file and line.

Code that no input reaches in the module is dead in every parent too, so it is
listed as unreachable for review. Code that a run of the module reaches and
only this target can't is blocked by the wiring of a parent and not dead.

Usage: lint_merge.py TARGET_RUN_DIR BLOCK_RUN_DIR...
Each is a lint run's work dir with lint_items.txt. Prints the target's
checks that are failing, or that no run decides, by module.
"""

import collections
import re
import sys
from pathlib import Path

DECIDED = ("proven", "covered", "waived")
UNDECIDED = ("undetermined", "unprocessed", "bounded_proven")
DEAD_CODE = "BLK_NO_RCHB"
NO_CONDITION = "N_A"


def items(run_dir):
    for line in (Path(run_dir) / "lint_items.txt").read_text().splitlines():
        status, tag, module, module_hash, location, text, expression = line.split("\t")
        # Path to the instance differs between targets
        expression = re.sub(r"\b(?:\w+\.)+", "", expression)
        if tag == DEAD_CODE:
            place = (re.sub(r"\b\d+'(?=[bdh])", "'", text),)
        else:
            place = (module_hash, location)
        yield status, (tag, module, place, expression), (module_hash, location)


def main(target, block_runs):
    decided, dead, reached = set(), set(), set()
    for block_run in block_runs:
        # Each check by its key, and dead code also by its location
        statuses_by_key = collections.defaultdict(set)
        for status, check_key, hash_and_location in items(block_run):
            statuses_by_key[check_key].add(status)
            if check_key[0] == DEAD_CODE:
                statuses_by_key[(check_key[0], check_key[1], hash_and_location, NO_CONDITION)].add(status)
        decided |= {check_key for check_key, statuses in statuses_by_key.items() if statuses <= set(DECIDED)}
        dead |= {check_key for check_key, statuses in statuses_by_key.items() if statuses == {"unreachable"}}
        reached |= {check_key for check_key, statuses in statuses_by_key.items()
                    if check_key[0] == DEAD_CODE and statuses == {"covered"}}
    counts = collections.Counter()
    open_checks = []
    for status, check_key, hash_and_location in items(target):
        location = hash_and_location[1]
        keys = {check_key}
        if check_key[0] == DEAD_CODE and check_key[3] == NO_CONDITION:
            keys.add((check_key[0], check_key[1], hash_and_location, NO_CONDITION))
        if status in UNDECIDED and keys & dead and not keys & decided:
            status = "unreachable"
        if status in DECIDED:
            counts["decided here"] += 1
        elif status in UNDECIDED and keys & decided:
            counts["decided in a block's run"] += 1
        elif status == "unreachable" and keys & reached:
            counts["reached in another run"] += 1
        else:
            counts[f"{status}, open"] += 1
            open_checks.append((check_key[1], int(location) if location.isdigit() else 0, status, check_key[0],
                         check_key[3]))
    for label, count in sorted(counts.items()):
        print(f"{count} {label}")
    for module, location, status, tag, expression in sorted(open_checks):
        print(f"  {module}:{location} {status} {tag} {expression[:80]}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
