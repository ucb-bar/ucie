#!/usr/bin/env python3
"""Binds sync3_skew_model to every synchronizer in an elaborated target.

A synchronizer is three flops on one clock in a row whose first flop takes an
input port, a constant or a flop on another clock, the way Sync3 and
rocket-chip's reset synchronizers appear in the output of firtool. Each gets a
model on its first flop, which formal.tcl then frees with stopat.

  sync3_skew.py <rtl dir> <bind file> [glitch file]

Three flops in a row that take anything else are an error, as a synchronizer
without a model is always on time and hides bugs. The glitch file lists the
exceptions. A line names a module, a regexp for the first flop and one of
  - a signal that is high if an edge can capture the logic in front of the flop
    during a change
  - 1'b0, if a flop in a submodule drives it
  - local, for a delay line that crosses no clocks.
A line that matches none is an error too.

Prints one line per synchronizer, so the log shows what was matched.
"""
import pathlib
import re
import sys

ALWAYS = re.compile(
    r'^\s*always(?:_ff)? @\(posedge (\w+)(?: or posedge (\w+))?\)')
ASSIGN = re.compile(r'^\s*(\w+)(?:\[[^\]]*\])* <= (.+?);?\s*$')
IF_RST = re.compile(r'^\s*if \((\w+)\)')
PORT = re.compile(r'^\s*(?:input\s+)?(?:\[[^\]]*\]\s*)*(\w+)\s*[,)]?\s*$')
WIRE = re.compile(r'^\s*wire\s+(?:\[[^\]]*\]\s*)*(\w+)\s*=\s*([^;]+);', re.M)
NAME = re.compile(r"(?<![\w'])[A-Za-z_]\w*")
SIGNAL = re.compile(r'^(\w+)(?:\[\d+\])?$')
CONST = re.compile(r"^\d+'[hbd]\w+$")


def inputs(text):
    """Input ports of the module."""
    head = text.split(');', 1)[0]
    names = set()
    is_input = False
    for line in head.splitlines():
        if re.match(r'^\s*input\b', line):
            is_input = True
        elif re.match(r'^\s*(output|inout)\b', line):
            is_input = False
        match = PORT.match(line)
        if is_input and match:
            names.add(match.group(1))
    return names


def registers(text):
    """Each flop's data, clock, reset, reset style and reset value."""
    flops = {}
    # The first assignment is the reset value, as firtool puts reset first
    first = {}
    clock = reset = None
    is_async = False
    want_rst = False
    # firtool wraps a long right-hand side to the next line
    for line in re.sub(r'<=\s*\n\s*', '<= ', text).splitlines():
        match = ALWAYS.match(line)
        if match:
            clock, reset, is_async = match.group(1), match.group(2), match.group(2) is not None
            want_rst = not is_async
            continue
        if want_rst:
            match = IF_RST.match(line)
            if match:
                reset, want_rst = match.group(1), False
                continue
        match = ASSIGN.match(line)
        if match and clock:
            first.setdefault(match.group(1), match.group(2).strip())
            # The last assignment is the data path, after the reset branch
            flops[match.group(1)] = (match.group(2).strip(), clock, reset, is_async)
    return {flop: flop_info + (first[flop],) for flop, flop_info in flops.items()}


def chains(text):
    """Every three flops in a row, and the kind of driver of the first one.

    That is 'sync' for a clean crossing, 'delay' for a flop on the same clock
    and 'logic' for a driver that the glitch file has to describe.
    """
    ports = inputs(text)
    flops = registers(text)
    wires = dict(WIRE.findall(text))

    def source(data, clock):
        seen = set()
        while True:
            match = SIGNAL.match(data)
            if CONST.match(data) or match and match.group(1) in ports:
                return 'sync'
            if match and match.group(1) in flops:
                return 'delay' if flops[match.group(1)][1] == clock else 'sync'
            # Wire that only renames a signal
            if not match or match.group(1) not in wires or data in seen:
                break
            seen.add(data)
            data = wires[match.group(1)].strip()
        # Logic from flops of the same clock is an ordinary delay line
        pending_nets, visited_nets = set(NAME.findall(data)), set()
        while pending_nets:
            net = pending_nets.pop()
            visited_nets.add(net)
            if net in wires:
                pending_nets |= set(NAME.findall(wires[net])) - visited_nets
            elif net not in flops or flops[net][1] != clock:
                return 'logic'
        return 'delay'

    found = []
    for flop, (data, clock, reset, is_async, reset_value) in flops.items():
        second_flops = [flop_name for flop_name, flop_info in flops.items() if flop_info[0] == flop and flop_info[1] == clock]
        third_flops = [flop_name for flop_name, flop_info in flops.items() if second_flops and flop_info[0] == second_flops[0] and flop_info[1] == clock]
        if second_flops and third_flops:
            kind = source(data, clock)
            if kind != 'delay':
                found.append((flop, data, clock, reset, is_async, reset_value == "1'h1", kind))
    return found


def main():
    rtl_dir, bind_file = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    bind_lines = ['// Generated by sync3_skew.py. Do not edit.']
    glitch = []
    if len(sys.argv) > 3:
        for line in pathlib.Path(sys.argv[3]).read_text().splitlines():
            if line.strip() and not line.startswith('#'):
                glitch.append(line.split())
    used_rules = set()
    for path in sorted(rtl_dir.glob('*.sv')):
        text = path.read_text()
        match = re.search(r'^module (\w+)', text, re.M)
        if not match:
            continue
        for flop, data, clock, reset, is_async, reset_value, kind in chains(text):
            glitch_signal = None
            for rule_index, (module_name, flop_pattern, signal) in enumerate(glitch):
                if module_name == match.group(1) and re.fullmatch(flop_pattern, flop):
                    glitch_signal = signal
                    used_rules.add(rule_index)
            if glitch_signal == 'local':
                continue
            if kind == 'logic' and not glitch_signal:
                sys.exit(f'{match.group(1)}.{flop} takes {data}, which is not a flop. '
                         'Name it in sync3_glitch.txt.')
            if not reset:
                sys.exit(f'{match.group(1)}.{flop} is a synchronizer with no reset')
            print(f'{match.group(1)}.{flop} <= {data}, reset {int(reset_value)}')
            glitch_port = glitch_signal or "1'b0"
            bind_lines.append(
                f'bind {match.group(1)} sync3_skew_model '
                f'#(.ASYNC({int(is_async)}), .INIT({int(reset_value)})) '
                f'u_skew_{flop} (.clk({clock}), .rst({reset}), '
                f'.glitch({glitch_port}), .d({data}), .q({flop}));')
    for rule_index, (module_name, flop_pattern, signal) in enumerate(glitch):
        if rule_index not in used_rules:
            sys.exit(f'{sys.argv[3]} matches no synchronizer: {module_name} {flop_pattern}')
    bind_file.write_text('\n'.join(bind_lines) + '\n')


if __name__ == '__main__':
    main()
