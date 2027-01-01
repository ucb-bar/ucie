#!/usr/bin/env python3
"""Lists what a VCS coverage run left open, with a reason for each hole.

    coverage_holes.py RUN[:OTHER:RTL:OTHER_RTL]... > coverage_holes.md

RUN is the output folder of make coverage, such as out/default/uvm/d2d_adapter.
Only two things close a hole, and the report has them in a table of their own.

1. No input reaches it, proven on the bare design. The exclusions folder
   of the testbench has that in unreachable.txt, from join_proofs.py.
2. Another testbench of the same block has met it. OTHER is its folder. What it
   covered of the same module by the same expression counts, if the Verilog
   of the module is the same in RTL and OTHER_RTL without its comments. A
   functional bin is about the whole design, so one of the same group and point
   only counts if every module is the same. Otherwise it stays open, and its
   reason says that the other testbench has met it.

Everything else is open and counts as open in every total. The patterns of
REASONS only give the presumed cause of a hole. They prove nothing and close
nothing, and a hole without a matching pattern is listed separately. A bit that
a rule keeps at 0 is open as well.

An item counts once for each module here. count_holes.py has the larger
numbers of all instances, and how one leads to the other.
"""
import collections
import itertools
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SLEEP = "L1 and L2, which this design never enters or grants"
TOP_OF_COUNTER = "a counter at its largest value, after 2^24 clocks of silence"
MONITOR = ("the generator puts this checker beside the register bus, and it is "
           "no part of the design")
OUTSIDE = ("what the PHY reports to the registers. The PHY isn't in this "
           "testbench and these pins are tied off")
LISTED = "not met yet, listed below"
MET = "met by the other testbench of the same block"
MET_ELSEWHERE = ("met by the other testbench, whose design isn't the same in "
                 "every module")
PROVEN = ("no input sequence at all reaches it, proven on the design alone "
          "without an assumption")
OTHER_QUEUE = ("the queue for what is neither a message nor a register "
               "access. This Adapter sends nothing else")
MIXED_MESSAGE = ("a packet with some fields of this message and others of "
                 "another one. The spec defines no such packet, and the remote "
                 "only sends defined ones")

# Module, expression or arc, and reason. The first match counts
REASONS = [
    (r"^TLMonitor", r".", MONITOR),
    (r".", r"24'hff", TOP_OF_COUNTER),
    (r"FdiStateMachine|AdapterLSM$", r"'h[48]\b|FromPm|fromPm|pmExit|_GEN_1\b",
     SLEEP),
    (r"AdapterLSM", r"[pP]mReq|ReqPm|ReqL2|PmRsp|pmRsp|pmLeaves|clearPm|retry|"
     r"leftReqPm|left_[34]\b|\[39:32\] == 8'h0[48]\)|outstanding == 3'h[45]|"
     r"0500000[48]|inPm", SLEEP),
    (r"RDIState", r"[pP]mReq|ReqPm|PmRsp|pmNakRec|4'h[348]\b|8'h0[48]\)|"
     r"pendingKindReg == 3'h[56]", SLEEP),
    (r"^Queue32_UInt128_4$|^Arbiter4", r"ptr_match|io_enq|in_3", OTHER_QUEUE),
    (r"SidebandInterfaceNode", r"_txQueues_3", OTHER_QUEUE),
    (r"AdapterLSMResponder", r"lsmState_0 == 4'h[48]\b", SLEEP),
    (r"D2DSidebandModule", r"rdiState_0 == 4'h3|_rdiActive_T ", SLEEP),
    (r".", r"[bB]its(_data)?(_0)?\[4:0\] == 5'h|"
     r"[bB]its(_data)?(_0)?\[21:14\] ==|"
     r"[bB]its(_data)?(_0)?\[39:32\] ==|opcode_1 ==", MIXED_MESSAGE),
    (r"^RDIStateMachineResponder$", r"^'h[1-7]->'h[1-7]$",
     "one request of the remote right after another. The spec has the first "
     "one answered before the next"),
    (r"StallRequester|ReqAck", r"'h[23]->'h1",
     "a phase of the four-phase handshake left out"),
    (r"RDIState|RDICont", r"linkErrorHold_0", "lp_linkerror reaches both the "
     "hold and the error input of the block, so it is never seen alone"),
    (r"RDIState|RDICont|FdiState|AdapterLSM$",
     r"'h9->'h[13b]|'ha->'h[139bc]|'hc->'h[139b]|'hb->'h3|'h0->'h[3b]",
     "a transition that the state machine of the spec "
     "doesn't have"),
]

# Reasons for functional bins, by testbench, point and bin
BIN_REASONS = [
    (r".", r"timeouts", r"seen_[23]", SLEEP),
    (r"adapter", r"state_pairs", r"states_b\] *\[states_a",
     "allowed, but FDI of this design shows LinkError only behind RDI"),
    (r".", r"rules", r"LayerPmRequestHeld|LayerNoRetimerCredit",
     "counted only when it is broken, or for a build with Retimer pins"),
    (r"rdi_controller", r"clock_was_running", r"auto\[0\]",
     "both causes come at the end of a training, and pl_phyinrecenter has "
     "kept pl_clk_req up until then"),
    (r"rdi_controller", r"clock_handshakes", r"LayerEventClockAcknowledged",
     "the clock may not be gated in Active and Retrain, and this block keeps "
     "pl_clk_req up from before it enters them"),
    (r"rdi_controller", r"acknowledges", r"LayerEventWakeAcknowledged.*slow",
     "this block acknowledges lp_wake_req within a few clocks"),
    (r"rdi_controller", r"arrivals", r"REQ_LINKERROR|states_0\]",
     "not met yet"),
    (r"rdi_controller", r"arrivals", r"REQ_ACTIVE|states_[139]",
     "a remote requests Active only when both dies have trained, so RDI is in "
     "Reset or Retrain here, and once per link"),
]


def find_bin_reason(testbench, point, name):
    for testbenches, points, names, reason in BIN_REASONS:
        if (re.search(testbenches, testbench) and re.search(points, point) and
                re.search(names, name)):
            return reason
    return "not met yet"


def split_modules(text, kind):
    for part in re.split(rf"^{kind} Coverage for Module : ", text,
                         flags=re.M)[1:]:
        # Separate line precedes the details of a state machine
        end = r"^={79}$" if kind == "FSM" else r"^-{79}$"
        yield (part.split("\n")[0].strip(),
               re.split(end, part, flags=re.M)[0])


def list_conditions(part, state="Not Covered"):
    for block in re.split(r"\n LINE +", part)[1:]:
        found = [re.match(r"\s*(.*?)\s+(Not Covered|Covered)\b", line)
                 for line in block.split("\n")]
        rows = [re.sub(r"\s+", "", row.group(1)) for row in found
                if row and row.group(2) == state]
        if not rows:
            continue
        found = re.search(r"EXPRESSION (.*?)(?=\n\s*-+\d|\n\n)", block, re.S)
        text = re.sub(r"\s+", " ", found.group(1)) if found else "?"
        yield block.split("\n")[0].strip(), text, rows


def list_arcs(part, state="Not Covered"):
    for line in part.split("\n"):
        found = re.match(rf"\s*('h\w+(?:->'h\w+)?)\s+(\d+)\s+{state}", line)
        if found:
            yield found.group(2), found.group(1), ["1"]


def list_lines(part, state="Not Covered"):
    shape = (r"\s*(\d+)\s+0/\d+\s+==>\s*(.*)" if state == "Not Covered" else
             r"\s*(\d+)\s+[1-9]\d*/\d+\s+(.*)")
    for line in part.split("\n"):
        found = re.match(shape, line)
        if found:
            yield found.group(1), found.group(2), ["1"]


# Reasons for signals whose bits never change, by module and signal. The report
# counts them once for each module, regardless of its number of instances
TOGGLE_REASONS = [
    (r"^TLMonitor", r".", MONITOR),
    (r".", r"adv_?[cC]ap_?([sS]ent|Adapter)", "the capability that the Adapter "
     "sends and logs, which the build fixes"),
    (r"^(UcieRegBridge|D2DAdapterRegsView|ClockSinkDomain)$",
     r"trainerStatus|rxRecalStatus|negotiatedPhyParam|rxLaneMask|"
     r"doLaneReversal|widthDegraded", OUTSIDE),
    (r"RDICont|RdiCont", r"ltsmState", "the PHY has eight training states, so "
     "the highest bit is always 0"),
    (r"^(SidebandPriorityQueue|Arbiter4_UInt128|SidebandInterfaceNode)$",
     r"[qQ]ueues_3|in_3_", OTHER_QUEUE),
    (r".", r"PmAccept|[pP]mReq|ReqPm|PmRsp", SLEEP),
]


# Bits that are reserved in every packet the Adapter sends, as positions in a
# whole packet. sideband_packet_reserved_fields_zero checks that they are 0
RESERVED_BITS = {*range(5, 14), 27, 28, 30, 31, 57, 59, 60, 62, 63}
OUTGOING = (r"^(SkidBuffer|SidebandSwitch|SidebandInterfaceNode|"
            r"D2DSidebandChannel|D2DSidebandModule)$",
            r"io_out_bits|to_bits|from_bits|tx(In|PacketLeft)_bits|"
            r"txEnqueue_io_out|layerInBuffer_io_out")
RESERVED = ("reserved in every packet the Adapter sends, so it has to stay 0. "
            "sideband_packet_reserved_fields_zero checks it")

# Header log of a failed mailbox access contains the local request as the
# remote echoes it. These bits are reserved or the same in every local request,
# because the opcode, the IDs and an address aligned to four bytes are fixed
ECHOED_BITS = {1, *range(4, 14), 27, 28, *range(30, 34), 56, 57, *range(59, 62)}
ECHO = (r"responseHeader$|resp_bits_header(_0)?$|^requestHeaderReg$")
ECHOED = ("a field that is the same in every request of the design, which the remote "
          "has to echo as it was")

# Only these reasons close a hole
CLOSES = {PROVEN, MET}


def print_holes(counts):
    """Closed and open apart, each kind with its totals."""
    totals = collections.Counter()
    for (title, reason), count in counts.items():
        totals[(title, reason in CLOSES)] += count
    print("| Kind | Closed | Open |\n|---|---|---|")
    for title in sorted({title for title, _ in counts}):
        print(f"| {title} | {totals[(title, True)]} "
              f"| {totals[(title, False)]} |")
    for heading, is_closed in (("Closed", True),
                               ("Open, with what a pattern says of it", False)):
        print(f"\n{heading}\n\n| Kind | Reason | Holes |\n|---|---|---|")
        for (title, reason), count in sorted(counts.items()):
            if (reason in CLOSES) == is_closed:
                print(f"| {title} | {reason} | {count} |")


def expand(ranges):
    """Every place and bit in ranges as "[7:0][2:0]"."""
    limits = [sorted((int(first), int(last or first))) for first, last in
              re.findall(r"\[(\d+)(?::(\d+))?\]", ranges)]
    return itertools.product(*(range(low, high + 1) for low, high in limits))


def list_toggles(part, answer="No"):
    """Each bit and direction for which the report has this answer.

    A place in an array counts as a signal of its own.
    """
    listed = collections.defaultdict(set)
    for line in part.split("\n"):
        if not re.search(r"\S(\s+(Yes|No)){3}\b", line):
            continue
        found = re.match(r"(Other bits of )?(\w+)((?:\[\d+(?::\d+)?\])*)\s+"
                         r"(?:Yes|No)\s+(Yes|No)\s+(Yes|No)\b", line.strip())
        if not found:
            sys.exit(f"can't read this line of the toggle report: {line}")
        others, name, ranges, *answers = found.groups()
        places = [place or (0,) for place in expand(ranges)]
        if others:
            places = [place for place in places if place not in listed[name]]
        listed[name].update(places)
        for direction, seen in zip(("fell", "rose"), answers):
            for *place, bit in places if seen == answer else ():
                yield name + "".join(f"[{n}]" for n in place), bit, direction


def read_proven(testbench):
    """What no input reaches, as (kind, module, name, row)."""
    name = pathlib.Path(testbench).name
    listed = next((folder / "exclusions" /
                   f"unreachable{name[len(folder.name):]}.txt"
                   for folder in (ROOT / "testbenches").iterdir()
                   if f"{name}_".startswith(f"{folder.name}_")), None)
    if not listed or not listed.exists():
        return set()
    items = (line.split("\t") for line in listed.read_text().split("\n"))
    return {tuple(item[1:5]) for item in items if item[0] == "proven"}


def summarize_toggles(text, met, proven):
    """Bits that never went one way or the other, by reason and by signal."""
    counts = collections.Counter()
    rest = collections.Counter()
    for module, part in split_modules(text, "Toggle"):
        for signal, bit, direction in list_toggles(part):
            reason = next((reason for modules, signals, reason
                           in TOGGLE_REASONS if re.search(modules, module) and
                           re.search(signals, signal)), None)
            if (not reason and bit in RESERVED_BITS and
                    re.search(OUTGOING[0], module) and
                    re.search(OUTGOING[1], signal)):
                reason = RESERVED
            if (not reason and bit in ECHOED_BITS and
                    re.search(ECHO, signal)):
                reason = ECHOED
            if (module, signal, bit, direction) in met:
                reason = MET
            elif ("bit", module, f"{signal}[{bit}]", "any") in proven:
                reason = PROVEN
            counts[reason or LISTED] += 1
            if not reason:
                rest[(module, signal)] += 1
    return counts, rest


def list_same(folder, other):
    """Modules whose Verilog is the same in both builds."""
    def read(path):
        lines = path.read_text(errors="replace").split("\n")
        return [line.split("//")[0].rstrip() for line in lines]
    files = [{path.name: path for path in pathlib.Path(place).rglob("*.sv")}
             for place in (folder, other)]
    return {name[:-3] for name, path in files[0].items()
            if name in files[1] and read(path) == read(files[1][name])}


def is_whole(folder, same):
    return {path.stem for path in pathlib.Path(folder).rglob("*.sv")} <= same


def list_met(text, same):
    """All that a second testbench covered, by module and not by line."""
    met = set()
    for kind, (title, reader) in KINDS.items():
        for module, part in split_modules(text, kind):
            for _, expression, rows in reader(part, "Covered"):
                met.update((module, title, expression, row) for row in rows)
    for module, part in split_modules(text, "Toggle"):
        met.update((module, *seen) for seen in list_toggles(part, "Yes"))
    return {item for item in met if item[0] in same}


def find_report(testbench):
    return pathlib.Path(testbench) / "coverage"


def read_report(testbench):
    return (find_report(testbench) / "modinfo.txt").read_text(errors="replace")


KINDS = {"Cond": ("condition rows", list_conditions),
         "FSM": ("states and transitions", list_arcs),
         "Line": ("lines", list_lines)}
PROOF_KINDS = {"Cond": "row", "FSM": "arc"}


def find_reason(module, text):
    for modules, pattern, reason in REASONS:
        if re.search(modules, module) and re.search(pattern, text):
            return reason
    return None


OPEN_BINS = r"(Uncovered bins|Element holes)\s*$"
HIT_BINS = r"(Covered bins|Bins)\s*$"
END_OF_BINS = (r"(Uncovered bins|Element holes|Covered bins|Bins|Excluded|"
               r"User Def|Automatically|---|===|Summary|Samples)")


def list_bins(report, wanted):
    """Functional bins under these headings, by group and coverpoint."""
    group = variable = None
    is_open = False
    found = collections.OrderedDict()
    for line in (report / "grpinfo.txt").read_text().split("\n"):
        name = re.match(r"Group : \S*?(\w+)::(\w+)$", line.strip())
        point = re.match(r"Summary for (?:Variable|Cross) (\S+)", line)
        if name:
            group, is_open = f"{name.group(1)}.{name.group(2)}", False
        elif line.startswith("Group Instance"):
            group = None
        elif point:
            variable, is_open = point.group(1), False
        elif re.match(END_OF_BINS, line):
            is_open = bool(re.match(wanted, line))
        elif is_open and group and line.strip() and "AT LEAST" not in line:
            name = re.split(r"\s+(?:\d+|--)\s+", line.strip())[0]
            found.setdefault((group, variable), []).append(name)
    return found


def main():
    for name in sys.argv[1:]:
        testbench, other, *folders = [*name.split(":"), None][:4]
        report = find_report(testbench)
        text = read_report(testbench)
        same = list_same(*folders) if other else set()
        met = list_met(read_report(other), same) if other else set()
        met_bin = MET if other and is_whole(folders[0], same) else MET_ELSEWHERE
        proven = read_proven(testbench)
        counts = collections.Counter()
        rest = []
        for kind, (title, reader) in KINDS.items():
            for module, part in split_modules(text, kind):
                for line, expression, rows in reader(part):
                    seen = [row for row in rows
                            if (module, title, expression, row) in met]
                    rows = [row for row in rows if row not in seen]
                    if seen:
                        counts[(title, MET)] += len(seen)
                    sure = [row for row in rows if (PROOF_KINDS.get(kind),
                            module, expression, row) in proven]
                    if sure:
                        counts[(title, PROVEN)] += len(sure)
                        rows = [row for row in rows if row not in sure]
                    if not rows:
                        continue
                    reason = find_reason(module, expression)
                    # Row with every term true is a regular message
                    if reason == MIXED_MESSAGE:
                        mixed = [row for row in rows if "0" in row]
                        counts[(title, reason)] += len(mixed)
                        rows = [row for row in rows if row not in mixed]
                        reason = None
                        if not rows:
                            continue
                    if reason:
                        counts[(title, reason)] += len(rows)
                    else:
                        counts[(title, LISTED)] += len(rows)
                        rest.append((title, module, line, expression, rows))
        toggles, still = summarize_toggles(text, met, proven)
        for reason, count in toggles.items():
            counts[("bits that never rose or never fell", reason)] = count
        print(f"\n## {testbench}\n")
        print_holes(counts)
        print("\nFunctional bins\n\n| Group and point | Bins | State | Reason |"
              "\n|---|---|---|---|")
        hit = list_bins(find_report(other), HIT_BINS) if other else {}
        # Bins of a cross are grouped by what was hit, so their names are
        # only comparable if the other testbench has no open bins
        missed = list_bins(find_report(other), OPEN_BINS) if other else {}
        full = [point for point in hit if point not in missed]
        bins = collections.Counter()
        for (group, variable), names in list_bins(report, OPEN_BINS).items():
            by_reason = collections.defaultdict(list)
            seen = hit.get((group, variable), [])
            for name in names:
                reason = (met_bin if name in seen
                          or (group, variable) in full else
                          find_bin_reason(
                              testbench, f"{group} {variable}", name))
                by_reason[reason].append(name)
            for reason, found in by_reason.items():
                state = "closed" if reason in CLOSES else "open"
                bins[state] += len(found)
                print(f"| `{group}` {variable} | {', '.join(found)} "
                      f"| {state} | {reason} |")
        print(f"\nBins closed {bins['closed']}, open {bins['open']}")
        print("\nNot met yet\n\n| Module | Line | What | Rows |\n"
              "|---|---|---|---|")
        for title, module, line, expression, rows in rest:
            shown = expression[:110].replace("|", "\\|")
            print(f"| {module} | {line} | `{shown}` | {' '.join(rows)[:60]} |")
        print("\nSignals with bits that never toggled, not met yet\n\n"
              "| Module | Signal | Edges |\n|---|---|---|")
        for (module, signal), count in still.most_common():
            print(f"| {module} | `{signal}` | {count} |")


if __name__ == "__main__":
    main()
