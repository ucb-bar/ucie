#!/usr/bin/env python3
"""Joins the status lists of the parts a target was proven in.

    join_parts.py <folder of a part> ... > status.txt

Each part lists every property of the target, and names another part for the
properties that it leaves to that part. A property that no part or more than
one has checked, or that is missing in one of the lists, is an error.
"""
import sys
from pathlib import Path


def read_part(folder):
    """Gives each property's line, or None if this part leaves it out."""
    path = Path(folder, "status.txt")
    if not path.exists():
        sys.exit(f"{folder} ended without a result, see {folder}.txt")
    lines = {}
    for line in path.read_text().splitlines():
        name, _, result = line.split()[:3]
        if name in lines:
            sys.exit(f"{folder} lists {name} twice")
        lines[name] = None if result == "elsewhere" else line
    return lines


def main():
    folders = sys.argv[1:]
    parts = [read_part(folder) for folder in folders]
    for folder, part in zip(folders, parts):
        if part.keys() != parts[0].keys():
            sys.exit(f"{folder} and {folders[0]} have different properties")
    for name in parts[0]:
        found = [part[name] for part in parts if part[name]]
        if len(found) != 1:
            sys.exit(f"{name} is checked in {len(found)} parts")
        print(found[0])


if __name__ == "__main__":
    main()
