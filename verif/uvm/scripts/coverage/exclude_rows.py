#!/usr/bin/env python3
"""Writes the exclusions of the condition rows that a proof found unreachable.

    exclude_rows.py PROVEN TEMPLATE RTL [REASON [BEFORE]] > rows.el

PROVEN has to come from join_proofs.py in full. A row is excluded in every
instance of its module, and only join_proofs.py asks for a proof in every place.
So a file without any row that isn't proven is an error. TEMPLATE is what urg
writes with "-dump full_exclusions cond", as it knows the checksums. A proven
row that the template doesn't have is an error, so that none is lost without a
word. RTL is the folder of the Verilog behind the template. A generated name
that stands for other logic there than in the proof is an error as well.

REASON is for a proof that rests on an assumption, and names that. BEFORE is
the output of join_proofs.py for the proof without it, whose rows stay out.

Rows that rest on the branch around them have a reason of their own and a count
of their own on stderr. branch_proofs.py has to have sorted them before.
"""
import re
import sys

from generated_names import check, split_mark

REASON = "Proven unreachable with every input and every start value free"
WITH_BRANCH = {
    "": "", "branch": ", as is the branch around it",
    "inside": ". Impossible inside its branch, and the branch is reached"}
ENTRY = re.compile(r'Condition \d+ "\d+" "(.*) \d+ -?\d+" \(\d+ "(\S+)"\)')


def plain(expression):
    """Report numbers the terms of a long expression and drops its (."""
    expression = " ".join(expression.split())
    if expression.startswith("Number Term 1 "):
        expression = "(" + expression[len("Number Term 1 "):]
        number = 2
        while True:
            parts = re.split(rf"(?<=[&|^?:]) {number} ", expression, maxsplit=1)
            if len(parts) == 1:
                break
            expression = " ".join(parts)
            number += 1
    return re.sub(r"\s", "", expression)


def read_proven(listed):
    """Proven rows, and how each one rests on the branch around it."""
    rows = [line.rstrip("\n").split("\t") for line in open(listed)]
    rows = [split_mark(fields)[0] for fields in rows if fields[1:2] == ["row"]]
    if rows and all(fields[0] == "proven" for fields in rows):
        sys.exit(f"{listed} isn't the full output of join_proofs.py")
    return {(fields[2], plain(fields[3]), fields[4]): "".join(fields[5:])
            for fields in rows if fields[0] == "proven"}


def main():
    listed, template, rtl = sys.argv[1:4]
    reason = sys.argv[4] if len(sys.argv) > 4 else REASON
    before = read_proven(sys.argv[5]) if len(sys.argv) > 5 else {}
    check(listed, rtl)
    proven = {row: branch
              for row, branch in read_proven(listed).items()
              if row not in before}
    used = set()
    # Header of the dump explains its format and contains examples of it
    parts = re.split(r"^// (?=CHECKSUM)", open(template).read(), flags=re.M)
    for part in parts[1:]:
        lines = [line.removeprefix("// ") for line in part.splitlines()]
        module = re.search(r'ModuleName: (\w+)', part).group(1)
        instance = next(line for line in lines if line.startswith("INSTANCE"))
        entries = []
        for line in lines:
            found = ENTRY.fullmatch(line)
            if not found:
                continue
            row = (module, plain(found.group(1)), found.group(2))
            if row in proven:
                used.add(row)
                entries += [
                    f'ANNOTATION: "{reason}{WITH_BRANCH[proven[row]]}"', line]
        if entries:
            print("\n".join([lines[0], instance, *entries]) + "\n")
    lost = sorted(set(proven) - used)
    for row in lost:
        print("proven, and not in the coverage:", *row, file=sys.stderr)
    print(f"{len(used)} of {len(proven)} proven rows excluded, "
          f"{sum(proven[row] == 'branch' for row in used)} with an unreachable "
          f"branch, {sum(proven[row] == 'inside' for row in used)} impossible "
          "inside a branch that is reached", file=sys.stderr)
    sys.exit(bool(lost))


if __name__ == "__main__":
    main()
