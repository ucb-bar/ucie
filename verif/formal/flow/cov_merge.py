#!/usr/bin/env python3
"""Merges coverage holes across targets.

A target that checks one side of a module leaves the rest of it unchecked in
its own run. Such a hole is closed when some run reaches the item and some run
checks it, in targets built from the same module text. A run can check an item
it never reaches, so the two are kept apart, and a module used twice in a run
counts only if every copy does. Items match on module, the hash of the
module's file, source location and description, so a module whose text
differs between targets never closes a hole in the other.

Usage: cov_merge.py RUN_DIR...
Each RUN_DIR is a coverage run's work dir, with cov_holes.txt and
cov_checked.txt. A run from before cov_checked.txt existed only brings its
holes. A reach run has cov_reached.txt alone. Its environment is narrower, so
what it reaches is real, and what it misses means nothing. Prints the holes no
run closes, by target, with their status there.
"""

import hashlib
import sys
from pathlib import Path

_hashes = {}


def file_hash(path):
    if path not in _hashes:
        try:
            _hashes[path] = hashlib.md5(Path(path).read_bytes()).hexdigest()
        except OSError:
            _hashes[path] = None
    return _hashes[path]


def key(kind, module, where, description):
    path, location = where.rsplit(":", 1)
    return (kind, module, file_hash(path), location, description)


def fields(line):
    return [field.strip() for field in line.rstrip("\n").split(" | ")]


def main(runs):
    reached = set()
    checked = set()
    holes = {}
    for run_dir in map(Path, runs):
        run_name = run_dir.parent.name if run_dir.name == "cov" else run_dir.name
        reached_file = run_dir / "cov_reached.txt"
        if reached_file.exists():
            reached_rows = [fields(line) for line in reached_file.read_text().splitlines()]
            missed_keys = {key(*row[1:5]) for row in reached_rows if row[0] != "covered"}
            reached |= {key(*row[1:5]) for row in reached_rows} - missed_keys
            continue
        checked_file = run_dir / "cov_checked.txt"
        if not checked_file.exists():
            print(f"{run_name} has no cov_checked.txt, so it closes nothing")
        checked_lines = checked_file.read_text().splitlines() if checked_file.exists() else []
        checked_here = {key(*fields(line)[:4]) for line in checked_lines}
        hole_rows = [fields(line)
                 for line in (run_dir / "cov_holes.txt").read_text().splitlines()]
        hole_rows = [(key(row[2], row[3], row[4], row[5]), row) for row in hole_rows]
        holes[run_name] = hole_rows
        covered = {item_key for item_key, row in hole_rows if row[0] == "Covered"}
        reached |= (checked_here | covered) - {item_key for item_key, row in hole_rows if row[0] != "Covered"}
        checked |= checked_here - {item_key for item_key, row in hole_rows if row[1] != "Checked"}

    open_total = 0
    for run_name in sorted(holes):
        open_rows = [row for item_key, row in holes[run_name]
                 if item_key not in reached or item_key not in checked]
        closed = len(holes[run_name]) - len(open_rows)
        open_total += len(open_rows)
        print(f"{run_name}: {len(holes[run_name])} holes, {closed} closed elsewhere, "
              f"{len(open_rows)} open")
        for row in open_rows:
            print("  " + " | ".join(row[:4] + row[5:6]))
    print(f"{open_total} open in all")


if __name__ == "__main__":
    main(sys.argv[1:])
