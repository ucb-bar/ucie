#!/usr/bin/env python3
"""Checks that every rule on the Protocol Layer has a check or a reason.

  python3 check_rules.py <requirements>/protocol.yaml

The checks are in env/protocol_rule_table.svh, the reasons in
rules_without_check.yaml. A rule whose checks no test triggers, by both
testbench files, is named and not counted as judged.
"""

import argparse
import collections
import pathlib
import re
import sys

import yaml

TESTBENCH = pathlib.Path(__file__).resolve().parents[1]
TABLE = TESTBENCH / "env" / "protocol_rule_table.svh"
REASONS = TESTBENCH / "rules_without_check.yaml"
CLASSES = ("can't trigger", "binds others", "nothing to break")

RULE = re.compile(r"\b(?:PROT|FDI)_[A-Z]+_\d+\b")
# One or more checks, and the rules that they cover
TABLE_ROW = re.compile(r'((?:"\w+"\s*,\s*)*"\w+")\s*:\s*return\s+([^;]*);')
WORD_LAYOUT = re.compile(r"WORD_LAYOUT\s*=\s*([^;]*);")


def read_rules(path):
    """Returns all IDs of the list, and those that apply to this block."""
    rules = yaml.safe_load(path.read_text())
    return ({rule["id"] for rule in rules},
            {rule["id"] for rule in rules if rule["scope"] == "in"})


def rules_with_check():
    """Returns the checks of each rule."""
    text = TABLE.read_text()
    text = text[text.index("class protocol_rule_table"):]
    layout = WORD_LAYOUT.search(text)[1]
    checks = collections.defaultdict(set)
    for names, rules in TABLE_ROW.findall(text):
        for rule in RULE.findall(rules.replace("WORD_LAYOUT", layout)):
            checks[rule.replace("_", "-")].update(re.findall(r"\w+", names))
    named = {rule.replace("_", "-") for rule in RULE.findall(text)}
    if named != set(checks):
        sys.exit(f"{TABLE.name}: no check read for {named - set(checks)}")
    return checks


def checks_not_triggered():
    """Returns the checks that neither testbench triggers."""
    lists = [{rule for entry in yaml.safe_load(path.read_text()).get(
        "rules_not_triggered", []) for rule in entry["rules"]}
             for path in sorted(TESTBENCH.glob("testbench*.yaml"))]
    return set.intersection(*lists)


def rules_with_reason():
    """Returns the rules of each class, and those that a build violates."""
    listed = yaml.safe_load(REASONS.read_text())
    if tuple(listed) != CLASSES:
        sys.exit(f"expected the classes {CLASSES}, actual {tuple(listed)}")
    classes = {name: [rule for entry in listed[name] for rule in entry["rules"]]
               for name in CLASSES}
    departures = collections.defaultdict(list)
    for entries in listed.values():
        for entry in entries:
            if "departs" in entry:
                departures[entry["departs"]] += entry["rules"]
    return classes, departures


def main():
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("requirements", type=pathlib.Path,
                        help="the list of the requirements, protocol.yaml")
    known, binding = read_rules(parser.parse_args().requirements)
    checks = rules_with_check()
    checked = set(checks)
    silent = checks_not_triggered()
    untriggered = {rule for rule in checked if checks[rule] <= silent}
    classes, departures = rules_with_reason()
    reasons = [rule for rules in classes.values() for rule in rules]
    excused = set(reasons)
    problems = {
        "neither checked nor listed with a reason": known - checked - excused,
        "checked and still listed with a reason": checked & excused,
        "listed with two reasons":
            {rule for rule, times in collections.Counter(reasons).items()
             if times > 1},
        "in the testbench and not in the requirements":
            (checked | excused) - known,
        "binding by the requirements, and left to others here":
            binding & set(classes["binds others"])}
    for problem, rules in problems.items():
        for rule in sorted(rules):
            print(f"{rule} is {problem}")
    print(f"{len(known)} rules, {len((checked - untriggered) & known)} judged "
          "here")
    for rule in sorted(untriggered):
        print(f"  {rule} has a check that no test triggers, "
              f"{', '.join(sorted(checks[rule]))}")
    for name, rules in classes.items():
        print(f"  {len(rules)} {name}")
    for build, rules in departures.items():
        print(f"{build} departs from {len(rules)} of them on purpose")
    return 1 if any(problems.values()) else 0


if __name__ == "__main__":
    sys.exit(main())
