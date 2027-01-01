"""Writes a module with the ports of the design around it, for the faults that a
run puts on them. Without a fault each pin passes through.

An output is connected to the design unless the file of the faults drives it.
There the pin of the design is named real_<port>. The ports of one kind for each
Lane come as one array named <port>_lanes. An input goes through given_<port> if
the file declares that."""

import collections
import re

PORT = re.compile(r"(input|output)?\s*(\[\d+:0\])?\s*(\w+)")
LANE_PORT = re.compile(r"(\w+)_(\d+)")

Port = collections.namedtuple("Port", "direction width name")


def read_ports(source, module):
    text = re.search(rf"^module {module}\((.*?)^\);", source.read_text(),
                     re.DOTALL | re.MULTILINE)[1]
    ports = []
    direction, width = "input", ""
    for line in text.splitlines():
        line = line.split("//")[0].strip().rstrip(",")
        if not line:
            continue
        found = PORT.fullmatch(line)
        if found[1]:
            direction, width = found[1], found[2] or ""
        elif found[2]:
            width = found[2]
        ports.append(Port(direction, width, found[3]))
    return ports


def is_driven(name, faults):
    return re.search(rf"^\s*(assign )?{name}\s*=", faults, re.MULTILINE)


def find_lanes(ports, faults):
    """Array and the place in it for each port that belongs to one."""
    lanes = {}
    for port in ports:
        found = LANE_PORT.fullmatch(port.name)
        if port.direction == "output" and found and \
                re.search(rf"\b{found[1]}_lanes\b", faults):
            lanes[port.name] = (f"{found[1]}_lanes", int(found[2]))
    return lanes


def connect_outputs(ports, lanes, faults):
    lines = []
    sizes = collections.Counter(array for array, _ in lanes.values())
    for port in ports:
        if port.direction != "output":
            continue
        lines.append(f"  wire {port.width} real_{port.name};")
        if port.name in lanes:
            array, place = lanes[port.name]
            if place == 0:
                shape = f"[{sizes[array] - 1}:0]{port.width}"
                lines.append(f"  wire {shape} real_{array};")
                lines.append(f"  logic {shape} {array};")
            lines.append(f"  assign real_{array}[{place}] = real_{port.name};")
            lines.append(f"  assign {port.name} = {array}[{place}];")
        elif not is_driven(port.name, faults):
            lines.append(f"  assign {port.name} = real_{port.name};")
    return lines


def write(rtl, settings, faults_file, out):
    """settings is the entry fault_wrapper of a testbench.yaml."""
    module = settings["module"]
    ports = read_ports(rtl / f"{module}.sv", module)
    faults = faults_file.read_text()
    lines = [f"`define {name}"
             for name, needed in settings.get("defines", {}).items()
             if (rtl / f"{needed}.sv").exists()]
    lines.append(f"module Faulty{module} (")
    lines.append(",\n".join(f"  {port.direction} logic {port.width} {port.name}"
                            for port in ports))
    lines += [");", "  timeunit 1ns;", "  timeprecision 100fs;"]
    lines += connect_outputs(ports, find_lanes(ports, faults), faults)
    unwatched = settings.get("unwatched", "")
    watched = [port.name for port in ports if port.direction == "output"
               and not (unwatched and unwatched in port.name)]
    lines.append("  wire differs = {" + ",\n    ".join(watched) + "} !== {" +
                 ",\n    ".join(f"real_{name}" for name in watched) + "};")
    lines.append(f'  `include "{faults_file.name}"')
    connections = []
    for port in ports:
        source = port.name
        if port.direction == "output":
            source = f"real_{port.name}"
        elif re.search(rf"\bgiven_{port.name}\b", faults):
            source = f"given_{port.name}"
        connections.append(f"    .{port.name} ({source})")
    lines += [f"  {module} real_design (", ",\n".join(connections), "  );",
              "endmodule"]
    out.write_text("\n".join(lines) + "\n")
