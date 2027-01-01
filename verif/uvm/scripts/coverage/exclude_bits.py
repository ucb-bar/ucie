#!/usr/bin/env python3
"""Writes the exclusions of the bits that a proof found constant.

    exclude_bits.py write PROVEN TEMPLATE MODINFO RTL [ATTEMPTS]
        > testbenches/TB/exclusions/toggles.el
    exclude_bits.py check PROVEN PROOF_FOLDER MODINFO EXCLUSIONS

PROVEN is the output of join_proofs.py. TEMPLATE is what urg writes with
"-dump full_exclusions tgl", as it knows the checksums and how each signal is
declared. RTL is the folder of the Verilog behind the template, and a generated
name with another definition there than in the proof is an error. A bit is
excluded in every instance of its module. The check reads EXCLUSIONS back and
compares each bit with the result of the proof itself, so nothing gets out of
the count that the proof doesn't name.

Before the first reset a bit may have a random value, and then it falls once.
VCS counts that as a fall that was met. ATTEMPTS is the attempts.log of a first
report with -excl_strict, which lists these bits. Only their rise is excluded.
"""
import collections
import itertools
import pathlib
import re
import sys

import generated_names
from join_proofs import map_instances, read_states

REASON = "Proven constant with every input and every start value free"
ONLY_RISE = REASON + ". It falls once from its random value before the reset"


def split_name(name):
    """Signal and where the bit is in it, one number for each dimension."""
    signal, places = re.fullmatch(r"([^\[]+)((?:\[\d+\])*)", name).groups()
    return signal, tuple(int(place) for place in re.findall(r"\d+", places))


def read_proven(path):
    """Numbers of the constant bits, by module and signal."""
    proven = collections.defaultdict(set)
    for line in open(path):
        state, kind, module, name, *_ = line.rstrip("\n").split("\t")
        if state == "proven" and kind == "bit":
            signal, bit = split_name(name)
            proven[module, signal].add(bit)
    return proven


def read_instances(path):
    """Module of each instance, by the path that urg gives it."""
    text = open(path, errors="replace").read()
    top = re.search(r"Module Instance : (\w+_top\.dut)", text).group(1)
    return {top + ("." + block if block else ""): module
            for block, module in map_instances(text).items()}


def join_ranges(bits):
    """Neighbors as one range, the highest first."""
    ranges = []
    for bit in sorted(bits, reverse=True):
        if ranges and ranges[-1][1] == bit + 1:
            ranges[-1][1] = bit
        else:
            ranges.append([bit, bit])
    return ranges


def name_parts(bits):
    """Bits as urg names them, nothing for a signal of one bit."""
    if () in bits:
        return [""]
    rows = collections.defaultdict(list)
    for *row, bit in bits:
        rows["".join(f"[{place}]" for place in row)].append(bit)
    return [f" {row}[{high}]" if high == low else f" {row}[{high}:{low}]"
            for row, places in rows.items()
            for high, low in join_ranges(places)]


def read_attempts(path):
    """Signals that only fell, with their instance."""
    attempts = set()
    instance = None
    for line in open(path):
        if line.startswith("INSTANCE:"):
            instance = line.split()[1]
        elif line.startswith("Toggle 1to0 "):
            attempts.add((instance, line.split()[2]))
        elif line.startswith("Toggle "):
            sys.exit(f"proven constant, but it rose: {instance} {line}")
    return attempts


def write(proven_path, template, modinfo, rtl, attempts=None):
    generated_names.check(proven_path, rtl)
    proven = read_proven(proven_path)
    instances = read_instances(modinfo)
    only_fell = read_attempts(attempts) if attempts else set()
    checksum = instance = None
    has_header = False
    written = set()
    for line in open(template):
        line = line.lstrip("/ ").rstrip("\n")
        if line.startswith("CHECKSUM:"):
            checksum = line
        elif line.startswith("INSTANCE:"):
            instance = line.split()[1]
            has_header = False
        found = re.fullmatch(r'Toggle (\S+) ("\w[^"]*")', line)
        if not found:
            continue
        signal, signature = found.groups()
        key = (instances.get(instance), signal)
        if key not in proven:
            continue
        if not has_header:
            print(f"{checksum}\nINSTANCE: {instance}")
            has_header = True
        for part in name_parts(proven[key]):
            half = (instance, signal) in only_fell
            print(f'ANNOTATION: "{ONLY_RISE if half else REASON}"\n'
                  f"Toggle {'0to1 ' if half else ''}{signal}{part} {signature}")
        written.add(key)
    missing = set(proven) - written
    if missing:
        sys.exit(f"not in the template: {sorted(missing)[:5]}")


def read_exclusions(path):
    """Each excluded bit with its instance."""
    excluded = set()
    instance = None
    for line in open(path):
        if line.startswith("INSTANCE:"):
            instance = line.split()[1]
        found = re.match(r'Toggle (?:0to1 )?(\S+)(?: ([\[\]\d:]+))? "', line)
        if not found:
            continue
        signal, places = found.groups()
        ranges = [range(int(low or high), int(high) + 1) for high, low in
                  re.findall(r"\[(\d+)(?::(\d+))?\]", places or "")]
        excluded |= {(instance, signal, bit)
                     for bit in itertools.product(*ranges)}
    return excluded


def check(proven_path, folder, modinfo, exclusions):
    instances = read_instances(modinfo)
    folder = pathlib.Path(folder)
    states = read_states(folder / "result.txt")
    numbers = collections.defaultdict(list)
    for line in open(folder / "items.txt"):
        module, number, kind, name, _ = line.rstrip("\n").split("\t")
        if kind == "bit":
            numbers[(module, *split_name(name))].append(int(number))
    excluded = read_exclusions(exclusions)
    unproven = []
    for instance, signal, bit in excluded:
        block = instance.partition(".dut")[2].lstrip(".")
        found = [states.get((block, number)) for number in
                 numbers[instances[instance], signal, bit]]
        if "unreachable" not in found:
            unproven.append((instance, signal, bit))
    asked = {(instance, signal, bit)
             for (module, signal), bits in read_proven(proven_path).items()
             for bit in bits
             for instance, of in instances.items() if of == module}
    bits = {(instances[instance], *rest) for instance, *rest in excluded}
    print(f"{len(bits)} bits in {len(excluded)} places excluded, "
          f"{len(unproven)} of them without a proof, "
          f"{len(asked - excluded)} proven ones left out")
    if unproven or asked != excluded:
        sys.exit(f"{unproven[:5]} {sorted(map(str, asked ^ excluded))[:5]}")


if __name__ == "__main__":
    {"write": write, "check": check}[sys.argv[1]](*sys.argv[2:])
