#!/usr/bin/env python3
"""Writes a top with two copies of a target's view that share its inputs.

  two_copies.py VIEW.sv INPUTS.txt OUT.sv

An input that INPUTS.txt lists gets a pin for each copy, as the block may not
rely on it at all times. Each line has a pattern for inputs and the condition,
on copy a, under which both copies see the same value. \\1 in it is the
pattern's group. The file may be missing.

OUT.sv.ports lists the view's ports for two_copies.tcl, each with its
direction and width.
"""

import os
import re
import sys


def ports_of(text):
    """Module's name, and (direction, width, name) of each port."""
    header = re.search(r'^module (\w+)\((.*?)\n\);', text, re.S | re.M)
    body = re.sub(r'//[^\n]*', '', header.group(2))
    ports, direction, width = [], None, ''
    for item in body.split(','):
        words = item.split()
        if words[0] in ('input', 'output'):
            direction, width = words.pop(0), ''
        if words[0].startswith('['):
            width = words.pop(0)
        ports.append((direction, width, words[-1]))
    return header.group(1), ports


def conditions(path, ports):
    """When both copies see the same value, for each input listed in path."""
    inputs = [port for direction, _, port in ports if direction == 'input']
    conditions_by_port = {}
    if not os.path.exists(path):
        return conditions_by_port
    for line in open(path):
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        pattern, condition = line.split(None, 1)
        found = [match for match in (re.fullmatch(pattern, port) for port in inputs) if match]
        if not found:
            sys.exit(f'{path}: no input is named {pattern}')
        for match in found:
            conditions_by_port.setdefault(match.group(0), match.expand(condition))
    return conditions_by_port


def main():
    view_file, listed_file, out_path = sys.argv[1:]
    name, ports = ports_of(open(view_file).read())
    conditions_by_port = conditions(listed_file, ports)
    is_split_by_port = [direction == 'output' or port in conditions_by_port for direction, _, port in ports]
    lines = []
    for (direction, width, port), is_split in zip(ports, is_split_by_port):
        copies = ['a_', 'b_'] if is_split else ['']
        lines += [f'  {direction} {width} {c}{port}' for c in copies]
    # First step of a trace, set up by two_copies.tcl
    out = ['module TwoCopies(', '  input first,', ',\n'.join(lines), ');']
    for copy in 'ab':
        pins = [f'    .{port}({copy + "_" if is_split else ""}{port})'
                for (_, _, port), is_split in zip(ports, is_split_by_port)]
        out += [f'  {name} {copy} (', ',\n'.join(pins), '  );']
    out.append('endmodule')
    with open(out_path, 'w') as output_file:
        output_file.write('\n'.join(out) + '\n')
    with open(out_path + '.ports', 'w') as output_file:
        for direction, width, port in ports:
            output_file.write(f'{direction} {width or "-"} {port} {conditions_by_port.get(port, "")}\n')


if __name__ == '__main__':
    main()
