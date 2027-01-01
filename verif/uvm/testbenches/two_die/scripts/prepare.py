"""Writes the list of files that the compiler gets for two_die.

Usage: prepare.py --design folder --build folder --sim vcs|xcelium
                  [--config chisel_phy|eye_phy] [--coverage]

The runner calls it ahead of each build. The testbench is compiled from a copy
in which every check counts. Without a configuration the PHY of each die makes
way for an ideal one, which takes its ports from the generated PHY. eye_phy has
the analog Lanes, for run_analog.sh."""

import argparse
import hashlib
import pathlib
import re
import sys

import count_checks

FOLDER = pathlib.Path(__file__).resolve().parent.parent
UVM = FOLDER.parent.parent
ANALOG = UVM.parent.parent / "verilog"
MODELS = UVM.parent.parent / "scala" / "resources" / "vsrc"

# PHY models and the word width of the testbench support only these values
LANES = 16
UI_IN_WORD = 32

# Design registers start at random values from the seed of the run, as on a
# chip. Coverage starts before the first reset ends, and would count every state
# that a random start value matches
RANDOM_REGISTERS = "RANDOMIZE_REG_INIT"
RANDOM_START = ("RANDOMIZE_MEM_INIT", "RANDOMIZE_GARBAGE_ASSIGN",
                "RANDOMIZE_INVALID_ASSIGN")

SIMULATOR = {
    # Generated files wait for 0.002 units ahead of their random start
    # values. The time unit rounds this to 0, and VCS warns about it
    "vcs": ["+define+VCS", "+define+RANDOMIZE_DELAY=0", "+warn=noSV-OHCM"],

    # Models are Verilog files that contain SystemVerilog. An interface that
    # is bound into the design refers to the design's ports on purpose
    "xcelium": ["-sv_ms", "-sysv_ext +.v", "-nowarn FMDEF",
                "-allowredefinition", "-access +r", "-nowarn CUVIHR"],
}


def stop(message):
    print(f"two_die: {message}")
    sys.exit(1)


def check_settings(design):
    """Testbench has no other widths, so a build with them has to stop."""
    text = (design / "verif_cfg_pkg.sv").read_text()
    lanes = int(re.search(r"\bN_LANES\s*=\s*(\d+)", text)[1])
    ports = (design / "rtl" / "UcieController.sv").read_text()
    width = 1 + int(re.search(
        r"(?:input|output)\s+\[(\d+):0\]\s*"
        r"io_chipFacingIo_mainbandTx_bits_data\b", ports)[1])
    if lanes != LANES or width != LANES * UI_IN_WORD:
        stop(f"needs {LANES} Lanes and serRatio={UI_IN_WORD}, the design has "
             f"{lanes} Lanes and serRatio={width // lanes}. It can't run with "
             "these UCIE_SETTINGS")


def design_files(design, has_ideal_phy, out):
    rtl = design / "rtl"
    names = (rtl / "filelist.f").read_text().split()
    # Assertions are added below, and an ideal PHY replaces this one
    left_out = ("verification/", "Phy.sv") if has_ideal_phy else "verification/"
    files = [rtl / name for name in names if not name.startswith(left_out)]
    # Design's assertions are bound in from separate files. They report an
    # error without ending the run, so that the training report is still printed
    checks = rtl / "verification"
    files += sorted(checks.glob("*_Verification.sv"))
    files += sorted((checks / "assert").glob("*_Verification_Assert.sv"))
    files.append(checks / "assert" / "layers-ucie_die-Verification-Assert.sv")
    lines = [f"+incdir+{checks}", f"+incdir+{checks / 'assert'}",
             "+define+STOP_COND=0", *map(str, files)]
    if has_ideal_phy:
        text = (rtl / "Phy.sv").read_text()
        ports = text[re.search(r"^module Phy\(\n", text, re.M).end():]
        (out / "ideal_phy_ports.svh").write_text(
            ports[:re.search(r"^\);", ports, re.M).start()])
        # Clock tile and the sideband are those of the design in every build
        (out / "phy_core.sv").write_text(
            re.sub(r"^module Phy\(", "module phy_core(", text, flags=re.M))
    return lines


def analog_files(copy):
    """Lanes in Verilog-AMS, and the models of the other cells."""
    lines = [f"+incdir+{ANALOG}"]
    for line in (FOLDER / "phy_models_analog.f").read_text().split():
        folder, _, name = line.partition(":")
        lines.append({"simulator": f"${{XCELIUM_HOME}}/{name}",
                      "analog": str(ANALOG / name),
                      "model": str(MODELS / name)}[folder])
    return lines + [str(copy / "env" / "analog_bumps.vams")]


def design_id(design):
    total = hashlib.sha1()
    for path in sorted((design / "rtl").glob("*.*v")):
        total.update(path.read_bytes())
    return total.hexdigest()[:10]


def testbench_files(design, copy):
    lines = []
    here = f"testbenches/{FOLDER.name}/"
    for line in (FOLDER / "two_die.f").read_text().split():
        prefix = "+incdir+" if line.startswith("+incdir+") else ""
        path = line[len(prefix):]
        if path.startswith(here):
            path = copy / path[len(here):]
        elif "/" not in path:
            path = design / path
        lines.append(f"{prefix}{path}")
    return lines


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--design", type=pathlib.Path, required=True)
    parser.add_argument("--build", type=pathlib.Path, required=True)
    parser.add_argument("--sim", choices=SIMULATOR, required=True)
    parser.add_argument("--config", default="",
                        choices=("", "chisel_phy", "eye_phy"))
    parser.add_argument("--coverage", action="store_true")
    options = parser.parse_args()
    design, out = options.design.resolve(), options.build.resolve()
    check_settings(design)
    has_ideal_phy = not options.config
    is_analog = options.config == "eye_phy"

    copy = out / "testbench"
    places, lost = count_checks.instrument(FOLDER, copy, design_id(design))
    print(f"{len(places)} places count", *lost, sep="\n")

    # File without a time unit inherits the unit of the file ahead of it. An
    # injected fault can also break assertions of the design. Their own messages
    # are switched off in a run that tolerates them
    (out / "first.sv").write_text(
        "`timescale 1ps/100fs\n"
        "`define ASSERT_VERBOSE_COND"
        " (!$test$plusargs(\"tolerate=design_assertion\"))\n")
    defines = list(RANDOM_START)
    if not options.coverage:
        defines.append(RANDOM_REGISTERS)
    # Receiver that samples on an edge returns a random bit, as a sweep
    # crosses the edges on purpose
    defines.append("ANALOG_BUMPS" if is_analog else "RX_APERTURE_RANDOM")
    if has_ideal_phy:
        defines.append("IDEAL_PHY")
    lines = SIMULATOR[options.sim] + [f"+define+{name}" for name in defines]
    lines += [str(out / "first.sv"), str(copy / "check_counts.sv")]
    if is_analog:
        lines += analog_files(copy)
    else:
        models = (FOLDER / "phy_models.f").read_text().split()
        lines += [str(MODELS / name) for name in models]
        lines.append(str(copy / "env" / "valid_edge_watch.sv"))
    if has_ideal_phy:
        lines += [f"+incdir+{out}", str(out / "phy_core.sv")]
        lines += [str(copy / "ideal_phy" / f"{name}.sv") for name in
                  ("ideal_phy_pkg", "ideal_sender", "ideal_receiver",
                   "last_word_watch", "ideal_phy")]
    lines += design_files(design, has_ideal_phy, out)
    lines.append(str(MODELS / "zq_cal_ctrl.v"))
    lines += testbench_files(design, copy)
    (out / "prepared.f").write_text("\n".join(lines) + "\n")


main()
