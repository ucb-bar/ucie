#!/usr/bin/env python3
"""Compare coverage_holes.yaml with what is open outside the config path

  python3 check_holes.py out/<settings>/uvm/protocol_layer
  python3 check_holes.py out/<settings>/uvm/protocol_layer_single_clock

Each folder is the output of make coverage. Writes urg's report without the
config path into it, and prints its totals. A hole that has no entry fails, and
so does an entry whose hole is closed by now, or whose proof isn't in the formal
checks. The robustness tests, which rules_tolerated names, have a database of
their own that is never merged. They have to reach what the list says that they
do.
"""
import argparse
import os
import re
import subprocess
import sys
from collections import Counter
from itertools import product
from pathlib import Path

import yaml

HERE = Path(__file__).resolve().parent
TESTBENCH = HERE.parent
VERIF = HERE.parents[3]
HOLES = HERE / "coverage_holes.yaml"
SCOPE = TESTBENCH / "exclusions" / "outside_config_path.cfg"
PROOFS = VERIF / "formal" / "protocollayer" / "never_reached_inv.sv"
COUNTED = "coverage.vdb"
NOT_COUNTED = "not_counted.vdb"

sys.path.insert(0, str(VERIF))
import run as checks  # noqa: E402

OPEN_TERM = re.compile(r"\s*((?:[01]\s+)+)Not Covered")
OPEN_BRANCH = re.compile(r"((?:[01-]\s+)+)Not Covered")
OPEN_TRANSITION = re.compile(r"'h(\w+)->'h(\w+)\s.*Not Covered")
SIGNAL = re.compile(r"(\w+)(\[[\d:]+\])?\s+(?:Yes|No)\s")
ARRAY = re.compile(r"(Other bits of )?(\w+)((?:\[[\d:]+\]){2})\s+(?:Yes|No)\s")
TOTAL_BITS = re.compile(r"Total Bits\s+(\d+)\s+(\d+)")
GROUP_START = re.compile(r"^={20,}\nGroup : ", re.MULTILINE)
POINT = re.compile(r"Summary for (?:Variable|Cross) (\S+)")
BIN = re.compile(r"(.*?\w.*?) (?:\d+|--) (?:\d+|--) \d+$")
PACKED = re.compile(r"\[((?:[^\[\]]|\[[^\[\]]*\])*)\]")
BUNDLES = re.compile(r"^(?:io_)?(?:(?:fdi|status)_)?|_0$")


def robustness_tests(name):
    """Tests in which the Adapter breaks rules, for one testbench"""
    config = name[len(TESTBENCH.name):]
    listed = yaml.safe_load(
        (TESTBENCH / f"testbench{config}.yaml").read_text())
    return {test for entry in listed.get("rules_tolerated", [])
            for test in entry["tests"]}


def write_report(folder, database, name, tests=None):
    """Runs urg, with the runs of the given tests alone if there are any"""
    options = ""
    databases = f"build/{database}"
    if tests:
        # Only this database contains the description of the design
        databases = f"build/{COUNTED} {databases}"
        stored = folder / "build" / database / "snps/coverage/db/testdata"
        # Fault runs are in this database as well, and must not close a hole
        runs = sorted(run.name for run in stored.iterdir()
                      if re.sub(r"_\d+$", "", run.name) in tests)
        if not runs:
            sys.exit(f"{stored} has no run of the robustness tests")
        listed = folder / f"{name}.tests"
        listed.write_text("".join(
            f"build/{database.removesuffix('.vdb')}/{run}\n"
            for run in runs))
        options = f" -tests {listed.name}"
    # Relative paths keep the command line of the tool short
    command = (f"cd {folder} && urg -full64 -dir {databases}{options}"
               " -metric line+cond+fsm+tgl+branch -show ratios"
               f" -hier {os.path.relpath(SCOPE, folder)}"
               f" -report {name} -format both")
    result = checks.shell(command, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True)
    if result.returncode or "[URG-NMT]" in result.stdout:
        sys.exit(result.stdout)
    return folder / name


def tidy(expression):
    return re.sub(r"\s+", " ", expression).strip()


def open_holes(report):
    """What the text report calls open: conditions, branches, FSM, toggles"""
    holes = set()
    arrays = {}
    edges = Counter()
    module = expression = None
    kind = ""
    for line in (report / "modinfo.txt").read_text().splitlines():
        if match := re.match(r"Module : (\S+)", line):
            module = match[1]
        elif match := re.match(r"(\w+) Coverage for (Module|Instance)", line):
            kind = match[1] if match[2] == "Module" else ""
        elif "EXPRESSION " in line:
            expression = tidy(line.split("EXPRESSION ", 1)[1])
            # Report encloses each expression in brackets
            expression = tidy(expression[1:-1])
        elif kind == "Cond" and (match := OPEN_TERM.match(line)):
            holes.add((module, expression, tidy(match[1])))
        elif kind == "Branch" and (match := OPEN_BRANCH.match(line)):
            holes.add((module, "branch", tidy(match[1])))
        elif kind == "FSM" and (match := OPEN_TRANSITION.match(line)):
            holes.add((module, "transition", f"{match[1]}->{match[2]}"))
        elif kind == "Toggle" and (match := TOTAL_BITS.match(line)):
            edges[module] += int(match[1]) - int(match[2])
        elif kind == "Toggle" and (match := SIGNAL.match(line)):
            if "No" in line.split():
                holes.add(("any module", "toggle",
                           signal_name(*match.groups())))
                edges[module] -= open_edges(line) * len(indices(match[2]))
        elif kind == "Toggle" and (match := ARRAY.match(line)):
            bits = arrays.setdefault((module, match[2]), {})
            for bit in product(*map(indices, PACKED.findall(match[3]))):
                # Row for the other bits comes last and covers all bits
                # without a row so far
                if not match[1] or bit not in bits:
                    bits[bit] = open_edges(line)
    for (module, name), bits in arrays.items():
        edges[module] -= sum(bits.values())
        holes |= {(module, "toggle", name + part) for part in open_parts(bits)}
    if unread := {module: count for module, count in edges.items() if count}:
        sys.exit(f"{report}: open toggles that no line explains, {unread}")
    return holes


def open_edges(line):
    """Line has a verdict on the signal and then one on each edge"""
    return [word for word in line.split() if word in ("Yes", "No")][1:3].count(
        "No")


def indices(bits):
    """[7:0], 7:0, [3] or nothing for a signal of one bit"""
    ends = [int(end) for end in (bits or "0").strip("[]").split(":")]
    return range(min(ends), max(ends) + 1)


def open_parts(bits):
    """Word of an array by its index, or its bits if only some are open"""
    for word in sorted({word for word, _ in bits}):
        row = {bit: count for (at, bit), count in bits.items() if at == word}
        if all(row.values()):
            yield f"[{word}]"
        else:
            yield from (f"[{word}][{bit}]" for bit in row if row[bit])


def open_bins(folder):
    """The same for the covergroups, from the full report"""
    bins = set()
    text = (folder / "coverage" / "grpinfo.txt").read_text()
    for part in GROUP_START.split(text)[1:]:
        group = part.split(None, 1)[0].split("::", 1)[1]
        # Instances repeat the results of the type
        part = part.partition("Group Instance :")[0]
        point = ""
        is_open = False
        for line in map(tidy, part.splitlines()):
            if match := POINT.match(line):
                point = match[1]
                is_open = False
            elif line.lower() in ("uncovered bins", "element holes"):
                is_open = True
            elif line.lower() in ("covered bins", "bins", "excluded bins"):
                is_open = False
            elif is_open and (match := BIN.match(line)):
                for name in unpack(match[1]):
                    bins.add((group, f"{point} {name}"))
    return bins


def unpack(row):
    """Bins of a cross that urg packs into one row, as [a] [b , c]"""
    if not row.startswith("["):
        return [row]
    parts = PACKED.findall(row)
    return [" ".join(f"[{name}]" for name in names)
            for names in product(*(part.split(" , ") for part in parts))]


def bins_without_reason(folder):
    """Bins that no entry names, and entries that no bin needs"""
    found = open_bins(folder)
    entries = [entry for entry in yaml.safe_load(HOLES.read_text())["bins"]
               if entry.get("target", folder.name) == folder.name]
    explained = set()
    needless = []
    for entry in entries:
        for pattern in entry["bins"]:
            hits = {key for key in found if re.fullmatch(entry["group"], key[0])
                    and re.fullmatch(pattern, key[1])}
            explained |= hits
            if not hits:
                needless.append((entry["group"], pattern))
    print(f"  {len(found)} open bins, {len(explained)} with a reason")
    return sorted(found - explained), needless


def signal_name(name, bits):
    # Range is listed as the whole signal, and a single bit with its index
    single = bits if bits and ":" not in bits else ""
    return BUNDLES.sub("", name) + single


def listed_holes(testbench):
    listed = yaml.safe_load(HOLES.read_text())
    holes = {}
    for hole in listed["conditions"]:
        if hole.get("target", testbench) == testbench:
            for term, reason in hole["terms"].items():
                holes[hole["module"], tidy(hole["expression"]), term] = reason
    for kinds, kind in (("branches", "branch"), ("transitions", "transition")):
        for hole in listed[kinds]:
            holes[hole["module"], kind, hole[kind]] = hole
    for hole in listed["toggles"]:
        if hole.get("target", testbench) == testbench:
            # Generator uses the same names for arrays in many modules
            module = hole.get("module", "any module")
            for signal in hole["signals"]:
                holes[module, "toggle", signal] = hole
    return holes


def print_totals(title, report):
    lines = (report / "dashboard.txt").read_text().splitlines()
    start = next(i for i, line in enumerate(lines) if "Total Coverage" in line)
    print(title)
    print("\n".join(lines[start + 1:start + 3]))


def check_robustness(folder, tests):
    """List says which holes these tests reach, and it has to be right"""
    report = write_report(folder, NOT_COUNTED, "outside_config_path_robustness",
                          tests)
    print_totals(f"{folder.name}, robustness tests, outside the config path",
                 report)
    found = open_holes(report)
    listed = listed_holes(folder.name)
    claimed = {key for key, hole in listed.items()
               if hole.get("robustness") == "reached"}
    print(f"  reach {len(claimed - found)} of {len(claimed)} holes that the"
          " list says they do")
    for key in sorted(claimed & found):
        print("  not reached", *key, sep=" | ")
    for key in sorted(listed.keys() - claimed - found):
        print("  reached and not listed", *key, sep=" | ")
    return not claimed & found


def check(folder):
    report = write_report(folder, COUNTED, "outside_config_path")
    print_totals(f"{folder.name}, outside the config path", report)
    found, listed = open_holes(report), listed_holes(folder.name)
    counts = Counter((kind_of(key), listed[key]["reach"])
                     for key in found & listed.keys())
    for (kind, reach), count in sorted(counts.items()):
        print(f"  {kind:11}{reach:9}{count:4}")
    for key in sorted(found - listed.keys()):
        print("  no reason for", *key, sep=" | ")
    for key in sorted(listed.keys() - found):
        print("  closed by now", *key, sep=" | ")
    unexplained, needless = bins_without_reason(folder)
    for key in unexplained:
        print("  no reason for", *key, sep=" | ")
    for key in needless:
        print("  closed by now", *key, sep=" | ")
    passed = found == listed.keys() and not unexplained and not needless
    tests = robustness_tests(folder.name)
    return (check_robustness(folder, tests) if tests else True) and passed


def all_reasons(listed):
    for area in listed["areas"]:
        yield from area.get("also", [])
    for hole in listed["conditions"]:
        yield from hole["terms"].values()
    for kind in ("branches", "transitions", "toggles", "bins"):
        yield from listed[kind]


def check_proofs(path):
    """Each proof that the list leans on is there, and each one is used"""
    reasons = list(all_reasons(yaml.safe_load(HOLES.read_text())))
    named = {reason["proof"] for reason in reasons if "proof" in reason}
    proven = set(re.findall(r"\bassert_(never_\w+):", path.read_text()))
    bare = [reason for reason in reasons
            if reason["reach"] == "proven" and "proof" not in reason]
    print(f"{len(named & proven)} of {len(proven)} proofs give a reason")
    for name in sorted(named - proven):
        print("  no such proof", name, sep=" | ")
    for name in sorted(proven - named):
        print("  a proof that nothing needs", name, sep=" | ")
    for reason in bare:
        print("  proven and no proof named", reason, sep=" | ")
    return named == proven and not bare


def kind_of(key):
    is_named = key[1] in ("branch", "transition", "toggle")
    return key[1] if is_named else "condition"


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("folders", nargs="*", type=Path)
    parser.add_argument("--proofs", type=Path, default=PROOFS,
                        help="another file of proofs than the repository's")
    options = parser.parse_args()
    results = [check(folder.resolve()) for folder in options.folders]
    results.append(check_proofs(options.proofs))
    return 0 if all(results) else 1


if __name__ == "__main__":
    sys.exit(main())
