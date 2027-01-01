"""Describes the tests by the comments above their classes."""

import pathlib
import re
import textwrap

UVM = pathlib.Path(__file__).resolve().parents[1]
CLASS = re.compile(r"((?:^//.*\n)*)^(?:virtual )?class (\w+)", re.MULTILINE)
WIDTH = 100


def first_sentence(comment):
    text = " ".join(line.lstrip("/ ") for line in comment.splitlines())
    return re.split(r"(?<=[.])\s+(?=[A-Z])", text)[0].rstrip(".")


def descriptions():
    """First sentence of the comment above each class of a test."""
    return {name: first_sentence(comment)
            for path in sorted(UVM.glob("testbenches/*/tests/*.svh"))
            for comment, name in CLASS.findall(path.read_text())}


def used_classes(testbench):
    """Test classes, each with whether it also runs without a fault."""
    classes = {testbench.test_class(fault.test): False
               for fault in testbench.faults}
    classes.update({testbench.test_class(test): True
                    for test in testbench.tests})
    return classes


def undescribed(testbenches):
    found = descriptions()
    return sorted({test for testbench in testbenches
                   for test in used_classes(testbench) if not found.get(test)})


def show(testbenches):
    found = descriptions()
    for testbench in testbenches:
        print(f"\n{testbench.name}")
        for test, runs_alone in sorted(used_classes(testbench).items()):
            text = found.get(test, "") + ("" if runs_alone else
                                          " (only with an injected fault)")
            print(f"  {test}")
            print(textwrap.fill(text, WIDTH, initial_indent=" " * 6,
                                subsequent_indent=" " * 6))
