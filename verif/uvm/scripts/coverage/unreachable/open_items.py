#!/usr/bin/env python3
"""Turns what a coverage run never met into signals for a proof.

    open_items.py MODINFO OUT

MODINFO is modinfo.txt of the VCS report. OUT.sv binds the signals to each
module, and OUT.txt has the module, number, kind and name behind each of them.
A condition row gives one signal. The simulator only looks at a part of an
expression if the branch of the ?: around it is taken, so the signal asks for
that as well. Such a part has a second signal without the branch, of the kind
"alone", which tells whether the branch is all that rules the row out. A bit
that never rose or never fell gives
two, one for each value. If either value can't come, the bit never changes.
"""
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import coverage_holes  # noqa: E402

# Not part of the design
MONITOR = "TLMonitor"


def top_level_question(s):
    depth = 0
    for i, c in enumerate(s):
        if c in '([{': depth += 1
        if c in ')]}': depth -= 1
        if c == '?' and depth <= 0: return i
    return None

def balance(s):
    s = s.strip()
    while s.count('(') < s.count(')') and s.endswith(')'): s = s[:-1].strip()
    return s

def terms_of(block):
    """Terms by number, or None where the text can't be told apart."""
    lines = block.split('\n')
    for i, line in enumerate(lines):
        m = re.match(r'( (?:SUB-)?EXPRESSION )(.*)', line)
        if not m: continue
        if re.match(r'\s*Number\s+Term', lines[i + 1]):
            terms = {}
            for l in lines[i + 2:]:
                if not l.strip(): break
                f = re.match(r'\s+(\d+)\s+(.*)$', l)
                if not f: return None
                t = f.group(2).strip()
                q = top_level_question(t)
                if q is not None: t = t[:q]
                t = re.sub(r'\s*(&&|\|\||&|\||\^)$', '', t)
                terms[int(f.group(1))] = balance(t)
            return terms
        body, marks, terms = line, lines[i + 1], {}
        for f in re.finditer(r'-+(\d+)-+|-(\d+)|(\d+)-+|(?<![-\d])(\d+)'
                         r'(?![-\d])', marks):
            n = int(next(g for g in f.groups() if g))
            t = body[f.start():f.end()]
            if t.count('(') != t.count(')'): return None
            terms[n] = t.strip()
        return terms or None
    return None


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


def split_choice(text):
    """Where the ? and the : of the outermost choice are, if there is one."""
    depth = 0
    question = None
    pending = 0
    for place, letter in enumerate(text):
        depth += (letter in "([{") - (letter in ")]}")
        if depth:
            continue
        if letter == "?":
            if question is None:
                question = place
            else:
                pending += 1
        elif letter == ":" and question is not None:
            if not pending:
                return question, place
            pending -= 1
    return None


def branches_around(text, start, end):
    """Choices that have to be made for text[start:end] to count."""
    choice = split_choice(text)
    if choice:
        question, colon = choice
        condition = text[:question]
        if end <= question:
            return branches_around(condition, start, end)
        if start > colon:
            return [f"!({condition})"] + branches_around(
                text[colon + 1:], start - colon - 1, end - colon - 1)
        if start > question and end <= colon:
            return [f"({condition})"] + branches_around(
                text[question + 1:colon], start - question - 1,
                end - question - 1)
        return []
    # Continue inside the bracket that contains the place, unless the bracket is
    # the place itself
    depth = 0
    for place, letter in enumerate(text):
        if letter in "([{":
            if depth == 0:
                opened = place
            depth += 1
        elif letter in ")]}":
            depth -= 1
            if depth == 0 and opened < start and end <= place:
                return branches_around(text[opened + 1:place],
                                       start - opened - 1, end - opened - 1)
    return []


def find_context(whole, text):
    """When the simulator looks at this part, or None if it isn't in there."""
    ways = []
    for found in re.finditer(re.escape(text), whole):
        way = branches_around(whole, found.start(), found.end())
        if not way:
            return ""
        ways.append("(" + " && ".join(way) + ")")
    return "(" + " || ".join(ways) + ")" if ways else None


def list_rows(part, is_open=True):
    """Each row that was never met, as an expression over the signals.

    With None it is every row, whether it was met or not.
    """
    whole = ""
    for block in re.split(r"\n LINE +", part)[1:]:
        rows = []
        for line in block.split("\n"):
            found = re.match(
                r"\s*([01\-](?:\s+[01\-])*)\s+(Not Covered|Covered)\b", line)
            if found and (is_open is None or found.group(2) != "Covered"):
                rows.append((found.group(1).split(), found.group(2)))
        found = re.search(r"EXPRESSION (.*?)(?=\n\s*-+\d|\n\n)", block, re.S)
        text = re.sub(r"\s+", " ", found.group(1)) if found else "?"
        if "SUB-EXPRESSION" not in block:
            whole = plain(text)
        if not rows:
            continue
        context = ""
        if "SUB-EXPRESSION" in block:
            context = find_context(whole, plain(text))
            if context is None:
                print("no branch found for", text[:90], file=sys.stderr)
        terms = terms_of(block)
        for row, verdict in rows:
            if not terms or len(terms) < len(row):
                print("left out", text[:90], "".join(row), file=sys.stderr)
                continue
            hit = " && ".join(("" if value == "1" else "!") +
                              f"({terms[i + 1]})"
                              for i, value in enumerate(row) if value != "-")
            if context:
                yield hit, "alone", text, "".join(row), verdict
                hit = f"{context} && {hit}"
            yield hit, "row", text, "".join(row), verdict


def check_total(part):
    """Every open bit has to be listed here, or it would remain unnoticed."""
    total = re.search(r"^Total Bits\s+(\d+)\s+(\d+)", part, re.M)
    found = sum(1 for _ in coverage_holes.list_toggles(part))
    if total and found != int(total.group(1)) - int(total.group(2)):
        sys.exit(f"{found} open edges read, the report has another number: "
                 f"{total.group(0)}")


def list_bits(part):
    check_total(part)
    seen = set()
    for signal, bit, _ in coverage_holes.list_toggles(part):
        if (signal, bit) in seen:
            continue
        seen.add((signal, bit))
        is_bus = "[" in signal or re.search(rf"^{signal}\[", part, re.M)
        name = f"{signal}[{bit}]" if is_bus else signal
        for value in (0, 1):
            yield (f"{name} == 1'b{value}", "bit", f"{signal}[{bit}]",
                   str(value))


def main():
    text = open(sys.argv[1], errors="replace").read()
    items = {}
    for kind, reader in (("Cond", list_rows), ("Toggle", list_bits)):
        for module, part in coverage_holes.split_modules(text, kind):
            if not module.startswith(MONITOR):
                items.setdefault(module, []).extend(reader(part))
    with open(sys.argv[2] + ".sv", "w") as binds:
        binds.write("module open_items #(parameter int N = 1)\n"
                    "    (input logic [N-1:0] hit);\nendmodule\n")
        for module, found in items.items():
            if found:
                hits = ",\n  ".join(f"({item[0]})" for item in reversed(found))
                binds.write(f"\nbind {module} open_items #({len(found)}) "
                            f"u_open (.hit({{\n  {hits}}}));\n")
    with open(sys.argv[2] + ".txt", "w") as index:
        for module, found in items.items():
            for number, item in enumerate(found):
                index.write("\t".join([module, str(number), *item[1:4]]) +
                            "\n")


if __name__ == "__main__":
    main()
