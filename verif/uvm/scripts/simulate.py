"""Builds and runs the UVM testbenches. Called by run.py, which hands the
variables of the Makefile over in the environment. running_tests.md describes
them, and adding_tests.md the fields of testbench.yaml."""

import collections
import concurrent.futures
import fcntl
import fnmatch
import functools
import hashlib
import json
import os
import pathlib
import re
import shutil
import sys

import yaml

import crossing_skew
import fault_wrapper
import run as checks
import test_list

SCRIPTS = pathlib.Path(__file__).resolve().parent
UVM = SCRIPTS.parent
TESTBENCHES = UVM / "testbenches"
OUT = checks.OUT / "uvm"

DEFAULT_JOBS = 12
DEFAULT_SEEDS = 20
DEFAULT_FAULT_SEEDS = 2

# Fault may need a rare moment to act. It gets this many further seeds at once
# until it has acted in FAULT_SEEDS of them
MORE_FAULT_SEEDS = 4
MOST_FAULT_SEEDS = 64

# Longest tests wait for more than 2^24 clocks several times, which takes
# over an hour. A run may also wait for a license
TIMEOUT_SECONDS = 14400

# Situations that need two rare delays at once don't occur in every seed. A run
# with fewer seeds reports what it missed and doesn't fail for it
SEEDS_FOR_RARE_SITUATIONS = 10

# Behavior of the remote's forwarded clock between two words. A design with
# separate data clocks has to work with both
CLOCK_MODES = ("gated", "free_running")

CODE_METRICS = "line+cond+fsm+tgl+branch+assert"

# VCS leaves out a declaration in the C code it generates, which GCC 14 rejects.
# Its options don't reach that code, only its makefile does
VCS_MAKE = r"MAKEFLAGS='CC_CG=gcc\ -Wno-implicit-function-declaration' "

BUILD = {
    "vcs": (VCS_MAKE + "vcs -full64 +vcs+lic+wait -sverilog -ntb_opts uvm-1.2"
            " -timescale=1ns/1ps {files} -top {top} -Mdir={out}/csrc"
            " -o {out}/simv {options}"),
    "xcelium": ("xrun -64bit -uvm -uvmhome CDNS-1.2 -timescale 1ns/1ps"
                " -elaborate {files} -top {top} -xmlibdirpath {out}"
                " -l {out}/xrun.log {options}"),
}
RUN = {
    "vcs": ("./simv +vcs+lic+wait +UVM_TESTNAME={test}"
            " +ntb_random_seed={seed} +UVM_VERBOSITY={verbosity} {options}"
            " -l {log} -cm_dir {coverage}.vdb -cm_name {name}"),
    "xcelium": ("xrun -64bit -R -uvm -uvmhome CDNS-1.2 +UVM_TESTNAME={test}"
                " -svseed {seed} +UVM_VERBOSITY={verbosity} {options}"
                " -l {log}"),
}

# Start values of flops and memories without a reset are random, as on a chip
RANDOM_START = {
    "vcs": ("+vcs+initreg+random", "+vcs+initreg+{seed}"),
    "xcelium": ("-initmemrand -access +w", "-xminitialize rand_2state:{seed}"),
}
WAVES_BUILD = {"vcs": "-debug_access+all -kdb", "xcelium": "-access +rwc"}

BUILD_PROBLEM = re.compile(r"^(Warning-|Lint-|.*\*[WE],|Error-)", re.MULTILINE)
RUN_PROBLEM = re.compile(
    r"^(Error-|Warning-|(Warning|Error|Fatal): \"|.*\*[WEF],|"
    r"\".*: started at \S+ failed at )", re.MULTILINE)
# Message of the testbench for the time window in which expected_warnings allows
# a warning
WINDOW = re.compile(r"\[warning_window\] (\S+) (\w+) (opens|closes)")
# Failed assertion of the design itself, which a fault allows as
# design_assertion
OWN_ASSERTION = re.compile(r"^.*_Verification(_Assert)?\.sv\b.*$",
                           re.MULTILINE)
# Failed assertion of the testbench, with its file and its name
BENCH_ASSERTION = re.compile(
    r"^(?:.*\*E,ASRTST \(\S*testbench/\S*?([\w.]+),\d+\): .*?Assertion"
    r" \S*?(\w+) has failed|"
    r"\"\S*testbench/\S*?([\w.]+)\", \d+: \S*?(\w+): started at \S+"
    r" failed at ).*$", re.MULTILINE)
RULE_OF_ASSERTION = re.compile(
    r"^\s*(\w+)\s*:\s*assert property\b[^;]*?\belse\s*`uvm_error\(\s*"
    r"\"(\w+)\"", re.MULTILINE)
# Simulators print the place and the text of a warning in the lines below it
WARNING_LINES = 4
SEVERITY = re.compile(r"^UVM_(WARNING|ERROR|FATAL) :\s+(\d+)", re.MULTILINE)
# First report of a failed run, with all of its lines
REPORT = re.compile(
    r"^UVM_(?:ERROR|FATAL|WARNING) .*?@ *([\d.]+) *(\w*):.*?\[(\w+)\]\s*(.*?)$",
    re.MULTILINE)
RULE_COUNT = re.compile(
    r"\[rule_count\] (\w+) evaluated (\d+) violated (\d+)")
RULE_EXCUSED = re.compile(r"\[rule_excused\] (\w+) excused (\d+)")
SITUATION = re.compile(r"\[situation\] (\w+) (\d+) times")
CAUGHT_AFTER = re.compile(r"\[caught_after\] ([\d.]+)")
NOT_INJECTED = "[not_injected]"
# Run that shows a listed limit, or a run without a result for the design. The
# testbench itself reports an error if the limit it was started with doesn't
# occur
NOT_PASSED = re.compile(r"\[(known_limit|not_judged)\] *([^\n]*)")
INJECTED = "[fault_injected]"
STRUCK_AT = re.compile(r"\[fault_injected\] \S+ struck at ([\d.]+) ns")

# Pins settle for this time before a fault in them is noted
SETTLE_NS = 0.001
TOLERATED = re.compile(r"\[expected_error\] (\w+):")
REPORTED = re.compile(r"\[(?:expected_error|after_the_end)\] (\w+):")
# Event that a rule requires, whose cause ended before the rule had a result
RULE_DROPPED = re.compile(r"\[rule_dropped\] (\w+) dropped (\d+)")
# Single dropped event in a run is chance. If an event is required repeatedly
# and the rule mostly has no result, the design may never produce it, or only
# sometimes
DROPPED_MOST = 2

# Settings of testbench.yaml, described in
# docs/verification/adding_tests.md
KEYS = {
    "design", "settings_of", "top", "tests", "faults", "variants",
    "fixed_seeds",
    "random_start_values", "has_forwarded_clock", "one_clock_mode",
    "judged_in_each_clock_mode", "rules_not_triggered", "rules_tolerated",
    "rules_dropped", "situations_elsewhere", "coverage_plusargs",
    "clock_modes", "controls", "fault_wrapper", "seeds_for_all_cases",
    "rows", "prepare", "time_limit_hours", "default_seeds",
    "rules_without_fault", "run_options", "expected_warnings",
    "faults_are_marked", "outside_coverage",
}
WARNING_KEYS = {"text", "during", "tests", "reason", "may_stay_away"}
ROW_KEYS = {"test", "plusargs", "seeds", "counts_for_coverage"}

# List of files that the script behind the key prepare writes
PREPARED = "prepared.f"

# Synchronizers whose output may come an edge late
LATE_EDGES = "late_edges.sv"

# Message of the linker after a failure of a network disk. A second try helps
DISK_PROBLEM = "final link failed: Input/output error"
BUILD_TRIES = 3

# rule is empty for a control, which has to pass. With several rules, separated
# by commas, one of them is enough
Fault = collections.namedtuple(
    "Fault", "name test rule tolerated plusargs has_to_act needs_all"
    " setting seeds")
Run = collections.namedtuple("Run", "test seed clock fault")
Problem = collections.namedtuple("Problem", "reason time text")
# limit is the text of a run that counts neither as passed nor as failed
Outcome = collections.namedtuple("Outcome", "run problem counts injected limit",
                                 defaults=("",))


def names_of(rules):
    return rules if isinstance(rules, str) else ",".join(rules)


def seeds_from(value):
    """Seeds of a row or a fault: a number of them, or a list."""
    return tuple(value if isinstance(value, list) else range(1, value + 1))


class Testbench:
    """One testbench.yaml, and the selection of the command from it."""

    def __init__(self, folder, path):
        self.folder = folder
        self.config = path.stem[len("testbench"):].lstrip("_")
        self.name = "_".join(filter(None, [folder.name, self.config]))
        self.data = yaml.safe_load(path.read_text())
        self.out = OUT / self.name
        self.tests = self.data["tests"]
        self.faults = [
            Fault(entry["name"], test,
                  names_of(entry.get("caught_by_all",
                                     entry.get("caught_by", ""))),
                  tuple(entry.get("may_also_break", [])),
                  entry.get("plusargs", ""),
                  key == "faults" or entry.get("has_to_act", False),
                  "caught_by_all" in entry, entry.get("setting", ""),
                  seeds_from(entry.get("seeds", 0)))
            for key in ("faults", "controls")
            for test, entries in self.data.get(key, {}).items()
            for entry in entries]
        self.plusargs = ""
        self.rows = self.data.get("rows", {})
        self.check_names(path)

    def check_names(self, path):
        """Misspelled name would leave a setting without effect."""
        tests = set(self.tests)
        faults = {fault.name for fault in self.faults}
        known = {
            "one_clock_mode": tests | faults | {
                fault.test for fault in self.faults},
            "fixed_seeds": tests,
            "seeds_for_all_cases": tests,
            "outside_coverage": tests,
        }
        wrong = [f"{key}: {name}" for key, names in known.items()
                 for name in self.data.get(key, {}) if name not in names]
        wrong += [f"rules_tolerated: {name}"
                  for entry in self.data.get("rules_tolerated", [])
                  for name in entry.get("tests", []) if name not in tests]
        wrong += [f"expected_warnings: {name}"
                  for entry in self.data.get("expected_warnings", [])
                  for name in entry.get("tests", ["an entry without tests"])
                  if name not in known["one_clock_mode"] or
                  not WARNING_KEYS >= set(entry) >=
                  WARNING_KEYS - {"may_stay_away"}]
        wrong += [f"variants: {name}"
                  for variant in self.data.get("variants", {}).values()
                  for name in variant.get("leaves_out", [])
                  if name not in tests]
        wrong += [f"faults: {fault.name} without caught_by"
                  for fault in self.faults
                  if not fault.rule and fault.name in {
                      entry["name"]
                      for entry in self.data.get("faults", {}).get(
                          fault.test, [])}]
        wrong += [key for key in self.data if key not in KEYS]
        classes = {row.get("test") for row in self.rows.values()}
        used = tests | {fault.test for fault in self.faults}
        wrong += [f"rows: {name}" for name, row in self.rows.items()
                  if name not in used or name in classes
                  or not {"test"} <= set(row) <= ROW_KEYS]
        if wrong:
            checks.stop(f"{path.parent.name}/{path.name} has unknown names: "
                        + ", ".join(wrong))

    def test_class(self, test):
        """Row is a test with settings of its own."""
        return self.rows.get(test, {}).get("test", test)

    def seeds(self, test, default):
        """Seeds of a row or a fault if it names its own."""
        own = (test.seeds if isinstance(test, Fault) else
               seeds_from(self.rows.get(test, {}).get("seeds", 0)))
        return list(own) or list(range(
            1, 1 + self.data.get("default_seeds", default)))

    def tolerated(self, test):
        """Rules that this test breaks on purpose."""
        return [rule for entry in self.data.get("rules_tolerated", [])
                if test in entry["tests"]
                for rule in entry["rules"]]

    @functools.cached_property
    def assertion_rules(self):
        """Rule that each assertion of the testbench reports."""
        return {(path.name, name): rule
                for folder in (UVM / "agents", self.folder)
                for path in folder.rglob("*.sv")
                for name, rule in RULE_OF_ASSERTION.findall(path.read_text())}

    def expected_warnings(self, test):
        """Warnings of the simulator that this test may show."""
        return [entry for entry in self.data.get("expected_warnings", [])
                if test in entry["tests"]]

    def counts_for_coverage(self, run):
        """Neither faults nor broken rules show what the design does in use."""
        return (not run.fault and not self.tolerated(run.test) and
                run.test not in self.data.get("outside_coverage", []) and
                self.rows.get(run.test, {}).get("counts_for_coverage", True))

    def fault_label(self, fault):
        """Name, with the test or the rule behind it if two share it."""
        namesakes = [one for one in self.faults if one.name == fault.name]
        twins = [one for one in namesakes if one.plusargs == fault.plusargs]
        parts = [fault.name]
        # Unique name is enough, and settings can be very long
        if len(namesakes) > 1 or not self.rows:
            parts.append(re.sub(r"\W+", "_", fault.plusargs).strip("_"))
        if len({one.test for one in twins}) > 1:
            parts.append(fault.test)
        if len({one.rule for one in twins if one.test == fault.test}) > 1:
            parts.append(fault.rule.replace(",", "_or_"))
        return "_".join(filter(None, parts))

    def file(self, name):
        """File of this configuration, None if it has none. The name ends
        with the configuration, such as crossings_no_regs.txt."""
        path = self.folder / name
        if self.config:
            path = path.with_name(f"{path.stem}_{self.config}{path.suffix}")
        return path if path.exists() else None

    def clock_modes(self, test, fault=None, seed=0):
        """Fault runs in the modes of its own entry or of its test. With
        clock_modes in testbench.yaml the seed of a fault picks one of them. It
        moves on by one after each round, as a test may pick by the seed too."""
        modes = self.data.get("clock_modes")
        if modes:
            return modes if fault is None else [
                modes[(seed + seed // len(modes)) % len(modes)]]
        if not self.data.get("has_forwarded_clock"):
            return [""]
        modes = self.data.get("one_clock_mode", {})
        return modes.get(fault, modes.get(test, CLOCK_MODES))

    def design_files(self):
        if "settings_of" in self.data:
            return [checks.design_folder(self.data["settings_of"]) /
                    "verif_cfg_pkg.sv"]
        if "design" not in self.data:
            return []
        built = checks.design_folder(self.data["design"])
        names = (built / "rtl" / "filelist.f").read_text().split()
        return [built / "verif_cfg_pkg.sv"] + [built / "rtl" / name
                                               for name in names]


def design_defines(testbench):
    """Ports can't depend on a parameter, so a x8 module needs a define."""
    target = testbench.data.get("design", testbench.data.get("settings_of"))
    if target is None:
        return []
    package = checks.design_folder(target) / "verif_cfg_pkg.sv"
    # Dry run may take place before the first Verilog is generated
    if checks.DRY_RUN and not package.exists():
        return ["MODULE_X8"] if "lanes=8" in checks.SETTINGS.split() else []
    text = package.read_text()
    return ["MODULE_X8"] if re.search(r"\bN_LANES = 8\b", text) else []


def run_name(testbench, run):
    parts = [run.test] if run.fault is None else [
        "error" if run.fault.rule else "control",
        testbench.fault_label(run.fault)]
    return "_".join(parts + [str(part) for part in (run.clock, run.seed)
                             if part])


# Selection of the runs

def all_testbenches():
    found = []
    for path in sorted(TESTBENCHES.glob("*/testbench*.yaml")):
        found.append(Testbench(path.parent, path))
    return found


def choose_testbenches():
    """TB with CONFIG. Without CONFIG it's the main one, and all of them for
    tb_selftest, which has no main one."""
    folder = checks.variable("TB") or checks.stop(
        "TB is missing, see make help")
    config = checks.variable("CONFIG")
    found = [one for one in all_testbenches() if one.folder.name == folder]
    if not found:
        names = sorted({one.folder.name for one in all_testbenches()})
        checks.stop(f"TB={folder} is not one of {', '.join(names)}")
    main = [one for one in found if one.config == config]
    if main:
        return main
    if config:
        names = [one.config for one in found if one.config]
        if not names:
            checks.stop(f"TB={folder} has no CONFIG")
        checks.stop(f"CONFIG={config} is not one of {', '.join(names)}")
    return found


def list_tests():
    """Prints the tests of TB and CONFIG, or of all testbenches."""
    test_list.show(choose_testbenches() if checks.variable("TB") else
                   all_testbenches())
    return []


def matching(names, text, variable):
    chosen = set()
    for word in text.split():
        found = fnmatch.filter(names, word)
        if not found:
            checks.stop(f"{variable}={word} matches no test, see make list")
        chosen.update(found)
    return chosen


def apply_selection(testbench):
    """Leaves only the tests and faults of TEST, SKIP, FAULT and VARIANT.
    Returns whether that is still the complete testbench."""
    test, skip, fault, variant = (checks.variable(name) for name in
                                  ("TEST", "SKIP", "FAULT", "VARIANT"))
    names = set(testbench.tests) | {one.test for one in testbench.faults}
    if variant:
        variants = testbench.data.get("variants", {})
        if variant not in variants:
            checks.stop(f"VARIANT={variant} is not one of "
                        f"{', '.join(variants) or 'none'}")
        testbench.plusargs = variants[variant].get("plusargs", "")
        left_out = variants[variant].get("leaves_out", [])
        testbench.tests = [one for one in testbench.tests
                           if one not in left_out]
        testbench.faults = []
    if test:
        chosen = matching(names, test, "TEST")
        testbench.tests = [one for one in testbench.tests if one in chosen]
        testbench.faults = [one for one in testbench.faults
                            if one.test in chosen]
        if not fault:
            testbench.faults = []
    if fault:
        testbench.tests = []
        if fault != "all":
            testbench.faults = [one for one in testbench.faults
                                if one.name in fault.split()]
        if fault != "all" and set(fault.split()) != {
                one.name for one in testbench.faults} or not testbench.faults:
            checks.stop(f"FAULT={fault} is not in the testbench.yaml of "
                        f"{testbench.name}, or not below TEST={test}")
    if skip:
        left_out = matching(names, skip, "SKIP")
        testbench.tests = [one for one in testbench.tests
                           if one not in left_out]
        testbench.faults = [one for one in testbench.faults
                            if one.test not in left_out]
    return not (test or skip or fault or variant or checks.variable("SEED"))


def seeds_of(name, default):
    """Seeds on the command line, or the default, a number or a list."""
    if checks.variable("SEED"):
        return [checks.number("SEED", 1)]
    if isinstance(default, list):
        # List contains the only seeds in which the situation occurs
        is_count = default == list(range(1, 1 + len(default)))
        changed = checks.variable(name) or checks.variable("FIRST_SEED")
        if not changed or not is_count and checks.variable(name) != "0":
            return default
        default = len(default)
    text = checks.variable(name, str(default))
    if not text.isdigit():
        checks.stop(f"{name}={text} is not a number")
    first = checks.number("FIRST_SEED", 1)
    return list(range(first, first + int(text)))


def fault_seeds(testbench, fault):
    return seeds_of("FAULT_SEEDS", testbench.seeds(fault, DEFAULT_FAULT_SEEDS))


def fault_runs(testbench, fault, seeds):
    return [Run(fault.test, seed, clock, fault) for seed in seeds
            for clock in testbench.clock_modes(fault.test, fault.name, seed)]


def plan_runs(testbench, wants_coverage=False):
    seeds = seeds_of("SEEDS", DEFAULT_SEEDS)
    own = {test: seeds_of("SEEDS", testbench.seeds(test, DEFAULT_SEEDS))
           for test in testbench.tests}
    runs = [Run(test, seed, clock, None)
            for seed in sorted({seed for one in own.values() for seed in one})
            for test in testbench.tests if seed in own[test]
            for clock in testbench.clock_modes(test)]
    if not checks.variable("SEED"):
        # Seeds that once found a bug run again in every regression
        fixed = testbench.data.get("fixed_seeds", {})
        runs += [Run(test, seed, clock, None) for test in testbench.tests
                 for seed in fixed.get(test, []) if seed not in own[test]
                 for clock in testbench.clock_modes(test)]
    if not checks.variable("SEED") and not checks.variable("SEEDS"):
        # Tests that select their cases by the seed
        runs += [Run(test, seed, clock, None) for test in testbench.tests
                 for seed in range(
                     seeds[-1] + 1, seeds[0] + testbench.data.get(
                         "seeds_for_all_cases", {}).get(test, 0))
                 for clock in testbench.clock_modes(test)]
    # Coverage doesn't count runs with a fault, so they only run there on
    # request
    default = "0" if wants_coverage else ""
    if checks.variable("FAULT_SEEDS", default) != "0":
        own = {fault: fault_seeds(testbench, fault)
               for fault in testbench.faults}
        runs += [run
                 for seed in sorted({one for some in own.values()
                                     for one in some})
                 for fault in testbench.faults if seed in own[fault]
                 for run in fault_runs(testbench, fault, [seed])]
    # Fixed seed may also be one of the regular seeds
    return list(dict.fromkeys(runs))


def runs_for_idle_faults(testbench, outcomes):
    """More seeds for each fault that had nothing to act on in most of its."""
    if checks.variable("SEED"):
        return []
    groups = collections.defaultdict(list)
    for one in outcomes:
        if one.run.fault and one.run.fault.has_to_act:
            groups[one.run.fault].append(one)
    runs = []
    for fault, group in groups.items():
        seeds = {one.run.seed for one in group}
        acted = {one.run.seed for one in group if one.injected}
        wanted = len(fault_seeds(testbench, fault))
        if len(acted) < wanted and len(seeds) < MOST_FAULT_SEEDS and not any(
                one.problem for one in group):
            first = max(seeds) + 1
            runs += fault_runs(testbench, fault,
                               range(first, first + MORE_FAULT_SEEDS))
    return runs


# Build and simulation

def clear(folder):
    """Removes a folder. A file that is still open keeps it for a while."""
    if folder.exists():
        old = folder.with_name(f"{folder.name}_old_{os.getpid()}")
        folder.rename(old)
        shutil.rmtree(old, ignore_errors=True)


def build_folder(testbench, wants_waves, has_wrapper=False):
    name = "build_waves" if wants_waves else "build"
    return testbench.out / (f"{name}_faults" if has_wrapper else name)


def needs_wrapper(testbench, run):
    """Tests run on the design itself, with random start values. Xcelium
    can't give those to the wrapper."""
    return bool(run.fault and "fault_wrapper" in testbench.data)


def starts_at_random(testbench, has_wrapper, wants_coverage):
    """Not for coverage, as a start value in an idle register would cover what
    no test reached."""
    return (testbench.data.get("random_start_values") and not has_wrapper
            and not wants_coverage)


def lock(testbench):
    """Two runs of one testbench would write the same files."""
    testbench.out.mkdir(parents=True, exist_ok=True)
    testbench.lock = (testbench.out / "lock").open("w")
    try:
        fcntl.flock(testbench.lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        checks.stop(f"{testbench.name} is running already")


def faulty_design(testbench, out):
    return out / f"faulty_{testbench.folder.name}.sv"


def has_late_edges(testbench):
    """With clocks of its own for the data, a synchronizer may be an edge
    late."""
    return bool("design" in testbench.data
                and testbench.data.get("has_forwarded_clock"))


def build_command(testbench, simulator, wants_coverage, wants_waves,
                  has_wrapper=False):
    """Command alone. build() writes the files that it names."""
    out = build_folder(testbench, wants_waves, has_wrapper)
    if "prepare" in testbench.data:
        files = [f"-f {out / PREPARED}"]
    else:
        files = [f"-f {testbench.folder.relative_to(UVM)}/{testbench.name}.f"]
        if {"design", "settings_of"} & set(testbench.data):
            files.insert(0, f"-f {out / 'design.f'}")
    if has_late_edges(testbench):
        files.append(f"{out / LATE_EDGES}")
    options = [f"+define+{name}" for name in design_defines(testbench)]
    if has_wrapper:
        files.append(f"{faulty_design(testbench, out)}")
        options.append("+define+FAULT_WRAPPER")
    if starts_at_random(testbench, has_wrapper, wants_coverage):
        options.append(RANDOM_START[simulator][0])
    if wants_waves:
        options.append(WAVES_BUILD[simulator])
    if wants_coverage:
        options.append(build_coverage(testbench, out))
    return f"cd {UVM} && " + BUILD[simulator].format(
        files=" ".join(files), top=testbench.data.get("top", "tb"), out=out,
        options=" ".join(options))


def build(testbench, simulator, wants_coverage, wants_waves,
          has_wrapper=False):
    out = build_folder(testbench, wants_waves, has_wrapper)
    # Start from an empty folder, as a linker can fail on old files on a network
    # disk
    clear(out)
    for folder in (out, testbench.out / "logs", testbench.out / "waves"):
        folder.mkdir(parents=True, exist_ok=True)
    design = testbench.design_files()
    if design:
        (out / "design.f").write_text("".join(f"{path}\n" for path in design))
    if "prepare" in testbench.data:
        problem = prepare_files(testbench, simulator, out, wants_coverage)
        if problem:
            return problem
    if has_late_edges(testbench):
        crossing_skew.write_models(
            checks.design_folder(testbench.data["design"]) / "rtl",
            testbench.file("crossings.txt"), out / LATE_EDGES)
    if has_wrapper:
        wrapper = testbench.data["fault_wrapper"]
        fault_wrapper.write(
            checks.design_folder(testbench.data["design"]) / "rtl", wrapper,
            testbench.folder / wrapper["faults"],
            faulty_design(testbench, out))
    command = build_command(testbench, simulator, wants_coverage, wants_waves,
                            has_wrapper)
    log = testbench.out / ("compile_faults.log" if has_wrapper
                           else "compile.log")
    for _ in range(BUILD_TRIES):
        with log.open("w") as file:
            code = checks.shell(
                command, stdin=checks.subprocess.DEVNULL, stdout=file,
                stderr=checks.subprocess.STDOUT).returncode
        if DISK_PROBLEM not in log.read_text(errors="replace"):
            break
    problems = BUILD_PROBLEM.findall(log.read_text(errors="replace"))
    if code or problems:
        return (f"the testbench was not built, exit code {code}, "
                f"{len(problems)} warnings or errors")
    return None


def prepare_files(testbench, simulator, out, wants_coverage):
    """Runs the script of a testbench that needs more than a list of files. It
    writes the whole list for the compiler into the folder of the build."""
    script = testbench.folder / testbench.data["prepare"]
    design = checks.design_folder(testbench.data["design"])
    command = (f"python3 -B {script} --design {design} --build {out}"
               f" --sim {simulator} --config '{testbench.config}'"
               f"{' --coverage' if wants_coverage else ''}")
    done = checks.shell(f"cd {UVM} && {command}", capture_output=True,
                        text=True)
    (testbench.out / "prepare.log").write_text(done.stdout + done.stderr)
    if done.returncode:
        print(done.stdout + done.stderr, end="", flush=True)
        return (f"{testbench.data['prepare']} ended with exit code "
                f"{done.returncode}")
    return None


def coverage_scope(testbench):
    """Names the instances to measure, so that the testbench and its checkers
    don't count. A testbench without a design has none."""
    return testbench.file("exclusions/coverage_scope.cfg")


def build_coverage(testbench, out):
    scope = coverage_scope(testbench)
    # Assertions of modules that a testbench excludes from its coverage
    # still count
    asserts = testbench.file("exclusions/assertion_scope.cfg") or scope
    # Without the glitch filter, a row counts even if it lasts for no time.
    # TRIMVEC reports each XOR of a scrambler with more than 1024 cases, of
    # which the simulator counts the first 1024
    return (f"-cm {CODE_METRICS} -cm_noconst -cm_glitch 0"
            f" +warn=noVCM-OPTIGN,noVCM-TRIMVEC -cm_dir {out}/coverage.vdb"
            f" -cm_hier {scope} -cm_assert_hier {asserts}" if scope else "")


def run_options(testbench, simulator, run, wants_coverage):
    options = [testbench.rows.get(run.test, {}).get("plusargs", ""),
               testbench.data.get("run_options", {}).get(simulator, ""),
               testbench.plusargs, checks.variable("ARGS")]
    if wants_coverage:
        options.append(testbench.data.get("coverage_plusargs", ""))
    tolerated = testbench.tolerated(run.test)
    if run.fault:
        options += [f"+error={run.fault.name}", run.fault.plusargs,
                    run.fault.setting]
        if run.fault.rule:
            options.append(f"+expect{'_all' if run.fault.needs_all else ''}"
                           f"={run.fault.rule}")
        tolerated += run.fault.tolerated
    if tolerated:
        options.append("+tolerate=" + ",".join(tolerated))
    if run.clock:
        options.append(f"+forwarded_clock={run.clock}")
    if starts_at_random(testbench, needs_wrapper(testbench, run),
                        wants_coverage):
        options.append(RANDOM_START[simulator][1].format(seed=run.seed))
    if wants_coverage and coverage_scope(testbench):
        options.append(f"-cm {CODE_METRICS}")
    return " ".join(filter(None, options))


def drop_coverage(testbench, run, name):
    """Takes the coverage of one run out of what is merged. Only the end of a
    run tells whether it judged the design."""
    work = build_folder(testbench, False, needs_wrapper(testbench, run))
    data = work / "coverage.vdb/snps/coverage/db/testdata"
    for folder in (data / name, data / f"{name}_details"):
        shutil.rmtree(folder, ignore_errors=True)


def run_command(testbench, simulator, run, options, name, verbosity,
                wants_waves=False):
    work = build_folder(testbench, wants_waves, needs_wrapper(testbench, run))
    return f"cd {work} && " + RUN[simulator].format(
        test=testbench.test_class(run.test), seed=run.seed,
        verbosity=verbosity, options=options,
        log=testbench.out / "logs" / f"{name}.log", name=name,
        coverage="coverage" if testbench.counts_for_coverage(run)
        else "not_counted")


def simulate_once(testbench, simulator, run, options, name, verbosity,
                  wants_waves=False):
    """Runs the simulator once and returns the text of the log."""
    log = testbench.out / "logs" / f"{name}.log"
    command = run_command(testbench, simulator, run, options, name, verbosity,
                          wants_waves)
    if log.exists():
        log.unlink()
    try:
        hours = testbench.data.get("time_limit_hours")
        checks.shell(command,
                     timeout=hours * 3600 if hours else TIMEOUT_SECONDS,
                     stdin=checks.subprocess.DEVNULL,
                     stdout=checks.subprocess.DEVNULL,
                     stderr=checks.subprocess.DEVNULL)
    except checks.subprocess.TimeoutExpired:
        return None
    return log.read_text(errors="replace") if log.exists() else ""


def judge_warnings(text, expected, is_whole_run):
    """First message of the simulator that no entry of expected_warnings
    allows. Each entry only counts for the instance and in the time that the
    testbench names for it, and it has to show in a run without a fault."""
    lines, open_windows, shown = text.split("\n"), set(), set()
    for number, line in enumerate(lines):
        window = WINDOW.search(line)
        if window:
            change = (open_windows.add if window[3] == "opens" else
                      open_windows.discard)
            change((window[1], window[2]))
        if not RUN_PROBLEM.match(line):
            continue
        message = line
        for more in lines[number + 1:number + WARNING_LINES]:
            if RUN_PROBLEM.match(more):
                break
            message += "\n" + more
        fits = [index for index, entry in enumerate(expected)
                if entry["text"] in message and
                any(name == entry["during"] and f"{instance}." in message
                    for instance, name in open_windows)]
        if not fits:
            return Problem("Simulator warning or error", "", line)
        shown.update(fits)
    for index, entry in enumerate(expected):
        if (is_whole_run and index not in shown and
                not entry.get("may_stay_away")):
            return Problem("An expected warning stayed away", "",
                           entry["text"])
    return None


def may_assert(run):
    return bool(run.fault and "design_assertion" in run.fault.tolerated)


def drop_reported_assertions(testbench, run, text):
    """Assertion of the testbench reports its rule as a UVM error, and the
    simulator adds a line of its own. That line goes if the fault may break the
    rule and the log has its report. Any other failed assertion stays."""
    if not run.fault or not text:
        return text
    allowed = set(REPORTED.findall(text)) & {
        *run.fault.rule.split(","), *run.fault.tolerated}

    def without_line(match):
        place = (match[1] or match[3], match[2] or match[4])
        is_reported = testbench.assertion_rules.get(place) in allowed
        return "" if is_reported else match[0]

    return BENCH_ASSERTION.sub(without_line, text)


def judge(text, expected_warnings=(), is_whole_run=True, may_assert=False):
    """What is wrong in the log of a run, None if nothing is."""
    if text is None:
        return Problem("Timed out", "", "")
    if may_assert:
        text = OWN_ASSERTION.sub("", text)
    severities = {name: int(count) for name, count in SEVERITY.findall(text)}
    first = REPORT.search(text)
    if first and (len(severities) != 3 or any(severities.values())):
        return Problem(first[3], f"{first[1]} {first[2]}".strip(),
                       first[4].strip())
    if len(severities) != 3:
        return Problem("Ended without a UVM summary", "", "")
    if any(severities.values()):
        return Problem("Reports without a rule", "", "")
    return judge_warnings(text, expected_warnings, is_whole_run)


def count_events(text, test):
    counts = collections.Counter()
    for rule, evaluated, _ in RULE_COUNT.findall(text or ""):
        counts["rule", rule] += int(evaluated)
    for rule, excused in RULE_EXCUSED.findall(text or ""):
        counts["excused", rule] += int(excused)
    for rule, dropped in RULE_DROPPED.findall(text or ""):
        counts["dropped", rule] += int(dropped)
    for rule in set(TOLERATED.findall(text or "")):
        counts["tolerated", rule] += 1
    for name, count in SITUATION.findall(text or ""):
        counts["situation", name, test] += int(count)
    return counts


def is_dropped_too_often(testbench, rule, dropped, judged):
    """rules_dropped names the rules with a limit of their own."""
    limits = testbench.data.get("rules_dropped", {})
    if rule in limits.get("never", []):
        return True
    if rule in limits.get("often", []):
        return dropped > DROPPED_MOST and not judged
    return dropped > DROPPED_MOST and dropped > judged


def judge_dropped(testbench, counts):
    """Run fails if a rule mostly had no result although its event was due."""
    for (kind, rule, *_), dropped in sorted(counts.items(), key=str):
        judged = counts["rule", rule]
        if kind == "dropped" and dropped and is_dropped_too_often(
                testbench, rule, dropped, judged):
            return Problem("Rule without a result although its event was due", "",
                           f"{rule} judged {judged} times, dropped {dropped}")
    return None


def acts_in_same_step(text):
    """Simulators order the lines of one time step differently, so the time
    decides whether a fault acted by the time of the first report."""
    struck, caught = STRUCK_AT.search(text), CAUGHT_AFTER.search(text)
    return bool(struck and caught and
                float(struck[1]) <= float(caught[1]) + 1.5 * SETTLE_NS)


def judge_order(testbench, fault, text):
    """Report of the fault's rule counts only once the fault has acted. A
    fault that is a setting has no moment of its own."""
    if (not testbench.data.get("faults_are_marked") or not fault.rule
            or fault.setting):
        return None
    rules = "|".join(fault.rule.split(","))
    report = re.search(
        rf"@ *([\d.]+) *(\w*):[^\n]*\[expected_error\] (?:{rules}):[^\n]*",
        text)
    if (report and INJECTED not in text[:report.start()]
            and not acts_in_same_step(text)):
        return Problem("Reported before the fault acted",
                       f"{report[1]} {report[2]}".strip(),
                       report[0].split("[expected_error] ")[1])
    return None


def repeat_with_details(testbench, simulator, run, options, name, problem):
    """Same seed again, for a log that shows what led to the error. It takes
    the place of the first log if it shows the same error."""
    repeat = f"{name}_details"
    text = simulate_once(testbench, simulator, run, options, repeat, "UVM_HIGH")
    again = judge(drop_reported_assertions(testbench, run, text),
                  testbench.expected_warnings(run.test), not run.fault,
                  may_assert(run))
    if not again and not run.fault:
        again = judge_dropped(testbench, count_events(text, run.test))
    # Simulator that didn't start writes no log
    if again == problem and text:
        logs = testbench.out / "logs"
        (logs / f"{repeat}.log").replace(logs / f"{name}.log")


def simulate(testbench, simulator, run, wants_coverage, verbosity):
    """One run. A fault that was caught runs again with the fault left out, as
    a rule that fails without it as well says nothing about the fault."""
    name = run_name(testbench, run)
    options = run_options(testbench, simulator, run, wants_coverage)
    warnings = testbench.expected_warnings(run.test)
    text = simulate_once(testbench, simulator, run, options, name, verbosity)
    problem = judge(drop_reported_assertions(testbench, run, text), warnings,
                    not run.fault, may_assert(run))
    counts = count_events(text, run.test)
    if not run.fault and not problem:
        problem = judge_dropped(testbench, counts)
    # Missing counts mean that a checker is missing
    if not problem and not any(kind == "rule" for kind, *_ in counts):
        problem = Problem("The log has no rule counts", "", "")
    if run.fault and not run.fault.rule and not problem:
        return Outcome(run, None, counts,
                       INJECTED in text or not run.fault.has_to_act)
    if run.fault and not problem:
        if NOT_INJECTED in text:
            return Outcome(run, None, counts, False)
        problem = judge_order(testbench, run.fault, text)
    if run.fault and not problem:
        caught = CAUGHT_AFTER.search(text)
        # Rules that only the fault may break have to hold in this run as
        # well
        without = re.sub(r" \+(tolerate|expect|expect_all)=\S+", "", options)
        # Fault may be a setting of the testbench without an effect on the
        # pins
        without = without.replace(f" {run.fault.setting}", ""
                                  ) if run.fault.setting else without
        if testbench.tolerated(run.test):
            without += " +tolerate=" + ",".join(testbench.tolerated(run.test))
        control = simulate_once(
            testbench, simulator, run,
            f"{without} +no_fault={caught[1] if caught else 0}",
            f"{name}_control", verbosity)
        failed = judge(control, warnings, False)
        if failed:
            problem = failed._replace(
                reason=f"Fails without the fault, {failed.reason}")
    if problem and verbosity == "UVM_LOW":
        repeat_with_details(testbench, simulator, run, options, name, problem)
    limit = NOT_PASSED.search(text or "") if not run.fault else None
    if problem or limit and limit[1] == "not_judged":
        drop_coverage(testbench, run, name)
    return Outcome(run, problem, counts, True,
                   f"{limit[1]} {limit[2]}".strip()
                   if limit and not problem else "")


# Results

def group_failures(testbench, outcomes):
    """Failed runs by what they report, the first one of each named."""
    groups = collections.defaultdict(list)
    for outcome in outcomes:
        if outcome.problem:
            groups[outcome.problem.reason].append(outcome)
    lines = []
    folder = checks.relative(testbench.out / "logs")
    for reason, group in sorted(groups.items(), key=lambda one: -len(one[1])):
        first = min(group, key=lambda one: one.run.seed)
        run, problem = first.run, first.problem
        when = f", first at {problem.time}" if problem.time else ""
        lines.append(f"FAILED  {reason}, {len(group)} runs{when}")
        if problem.text:
            lines.append(f"  {problem.text}")
        lines.append(f"  log    {folder / run_name(testbench, run)}.log")
        config = f" CONFIG={testbench.config}" if testbench.config else ""
        fault = f" FAULT={run.fault.name}" if run.fault else ""
        simulator = checks.variable("SIM", "vcs")
        sim = f" SIM={simulator}" if simulator != "vcs" else ""
        lines.append(f"  waves  make waves TB={testbench.folder.name}{config} "
                     f"TEST={run.test} SEED={run.seed}{fault}{sim}")
    return lines


def judge_rules(testbench, counts, enough_seeds):
    """Problems and remarks on rules that no test triggers, or one does although
    testbench.yaml says otherwise. The checkers count each rule they have."""
    reasons = {rule: entry["reason"]
               for entry in testbench.data.get("rules_not_triggered", [])
               for rule in entry["rules"]}
    rules = {key[1]: count for key, count in counts.items()
             if key[0] == "rule"}
    problems, remarks = [], []
    for rule, count in sorted(rules.items()):
        reason = reasons.get(rule)
        if count and reason:
            text = f"{rule} was checked, but {reason}"
            # Another testbench checks this rule, and it was only checked here
            # by chance
            (remarks if reason.startswith("checked in ") else
             problems).append(text)
        elif not count and reason is None:
            (problems if enough_seeds else remarks).append(
                f"{rule} was never checked")
    problems += [f"{rule} is in rules_not_triggered and in no checker"
                 for rule in sorted(set(reasons) - set(rules))]
    problems += [f"{key[1]} was checked {rules.get(key[1], 0)} times and "
                 f"dropped {count} times"
                 for key, count in sorted(counts.items(), key=str)
                 if key[0] == "dropped" and count > rules.get(key[1], 0)]
    caught = {rule for one in all_testbenches() for fault in one.faults
              for rule in fault.rule.split(",")}
    without = {rule for entry in testbench.data.get("rules_without_fault", [])
               for rule in entry["rules"] if entry["reason"]}
    problems += [f"{rule} has no injected fault"
                 for rule, count in sorted(rules.items())
                 if count and rule not in caught | without]
    problems += [f"{rule} is in rules_without_fault and has a fault"
                 for rule in sorted(without & caught)]
    return problems, remarks


def judge_clock_modes(testbench, outcomes, enough_seeds):
    """Rules that have to be checked with each clock mode."""
    problems, remarks = [], []
    modes = {one.run.clock for one in outcomes if not one.run.fault}
    for rule in testbench.data.get("judged_in_each_clock_mode", []):
        seen = {one.run.clock for one in outcomes
                if not one.run.fault and one.counts["rule", rule]}
        for mode in sorted(modes - seen):
            (problems if enough_seeds else remarks).append(
                f"{rule} was never checked with the clock {mode}")
    return problems, remarks


def delivery(testbench):
    """One name for all files that a run of this testbench depends on."""
    total = hashlib.md5()
    for path in testbench.design_files():
        total.update(path.read_bytes())
    parts = [UVM / "agents", SCRIPTS / "coverage", TESTBENCHES,
             pathlib.Path(__file__), pathlib.Path(crossing_skew.__file__)]
    for part in parts:
        for path in sorted(part.rglob("*")) if part.is_dir() else [part]:
            if path.is_file() and "__pycache__" not in path.parts:
                total.update(str(path.relative_to(UVM)).encode())
                total.update(path.read_bytes())
    return total.hexdigest()


def situations_of(name):
    """What came up in the last complete run of another testbench, None if that
    was on other files."""
    for other in all_testbenches():
        result = other.out / "result.json"
        if other.name == name and result.exists():
            kept = json.loads(result.read_text())
            if kept["inputs"] == delivery(other):
                return kept["situations"]
    return None


def judge_situations(testbench, counts, enough_seeds):
    elsewhere = testbench.data.get("situations_elsewhere", {})
    problems, remarks = [], []
    for key, count in sorted(counts.items(), key=str):
        if key[0] != "situation" or count:
            continue
        _, name, test = key
        if name in elsewhere:
            other = elsewhere[name]["testbench"]
            met = situations_of(other)
            if met is None:
                problems.append(f"{name} is left to {other}, which did not run "
                                "on these files")
            elif met.get(name):
                remarks.append(f"{name} was reached in {other}, "
                               f"{elsewhere[name]['why']}")
            else:
                problems.append(f"{name} was not reached in {other} either")
        else:
            (problems if enough_seeds else remarks).append(
                f"{name} of {test} was not reached by any seed")
    return problems, remarks


def report(testbench, outcomes, is_complete, wants_coverage):
    counts = collections.Counter()
    # Counts of the tests in which a neighbor breaks rules on purpose
    lenient = collections.Counter()
    for outcome in outcomes:
        # Rule must trigger without help from the injected faults
        if not outcome.run.fault:
            is_lenient = testbench.tolerated(outcome.run.test)
            (lenient if is_lenient else counts).update(outcome.counts)
    # These tests don't replace legal traffic, so their rule counts are 0
    counts.update({key: 0 if key[0] in ("rule", "dropped") else count
                   for key, count in lenient.items()})
    tests = [one for one in outcomes if not one.run.fault]
    faults = collections.defaultdict(list)
    for outcome in outcomes:
        if outcome.run.fault:
            faults[outcome.run.fault].append(outcome)
    failed = sum(1 for one in tests if one.problem)
    detected = sum(1 for group in faults.values()
                   if all(not one.problem for one in group)
                   and any(one.injected for one in group))
    parts = []
    if tests:
        # Kind and the name of the limit, without the numbers of the run
        limits = collections.Counter(
            " ".join(re.findall(r"\w+", one.limit)[:2])
            for one in tests if one.limit)
        parts += [f"{len({one.run.test for one in tests})} tests",
                  f"{len(tests)} runs",
                  f"{len(tests) - failed - sum(limits.values())} passed"]
        parts += [f"{count} {name.replace('_', ' ')}"
                  for name, count in sorted(limits.items())]
        parts += [f"{failed} failed"] if failed else []
    controls = {fault for fault in faults if not fault.rule}
    held = sum(1 for fault in controls
               if all(not one.problem for one in faults[fault])
               and any(one.injected for one in faults[fault]))
    if len(faults) > len(controls):
        parts.append(f"{detected - held} of {len(faults) - len(controls)} "
                     "injected faults detected")
    if controls:
        parts.append(f"{held} of {len(controls)} controls passed")
    details = group_failures(testbench, outcomes)
    details += [f"FAILED  Fault not injected in any seed, {fault.name}"
                for fault, group in faults.items()
                if not any(one.injected for one in group)]
    remarks = [f"{rule} was violated and tolerated in {count} runs"
               for (kind, rule, *_), count in counts.items()
               if kind == "tolerated"]
    if is_complete:
        seeds = {one.run.seed for one in tests}
        enough = len(seeds) >= SEEDS_FOR_RARE_SITUATIONS
        for found in (judge_rules(testbench, counts, enough),
                      judge_clock_modes(testbench, outcomes, enough),
                      judge_situations(testbench, counts, enough)):
            details += [f"FAILED  {text}" for text in found[0]]
            remarks += found[1]
        remarks += [f"{key[1]} was only checked in tests with tolerated rules"
                    for key, count in lenient.items()
                    if key[0] == "rule" and count and not counts[key]]
    else:
        parts.append("partial run")
    passed = not details
    write_details(testbench, outcomes, counts, remarks)
    # Partial run gives no result for the other runs, but a failure counts.
    # Coverage runs without the faults and may have other start values
    if not wants_coverage and (is_complete or not passed):
        write_result(testbench, counts, passed, ", ".join(parts))
    return checks.Result(testbench.name, passed, ", ".join(parts), details)


def write_result(testbench, counts, passed, summary):
    situations = collections.Counter()
    for key, count in counts.items():
        if key[0] == "situation":
            situations[key[1]] += count
    checks.write_result(testbench.out, passed, testbench.inputs, summary,
                        situations=situations)


def write_details(testbench, outcomes, counts, remarks):
    """How often each test passed and each fault was detected."""
    rows = collections.defaultdict(list)
    for one in outcomes:
        label = testbench.fault_label(one.run.fault) if one.run.fault else ""
        rows[bool(one.run.fault), one.run.test, label, one.run.clock].append(
            one)
    lines = []
    for (is_fault, test, label, clock), group in sorted(rows.items()):
        good = sum(1 for one in group if not one.problem and one.injected
                   and not one.limit)
        judged = sum(1 for one in group if one.injected or one.problem)
        title = f"{test} {label}" if is_fault else test
        has_rule = is_fault and group[0].run.fault.rule
        lines.append(f"{title} {clock}".rstrip() +
                     f": {good} of {judged} "
                     f"{'detected' if has_rule else 'passed'}")
    lines += [""] + [f"{run_name(testbench, one.run)}: {one.limit}"
                     for one in outcomes if one.limit]
    lines += [""] + sorted(remarks) + [""]
    lines += [f"{key[1]} let {count} cases pass that its rule allows narrowly"
              for key, count in sorted(counts.items(), key=str)
              if key[0] == "excused" and count]
    (testbench.out / "details.txt").write_text("\n".join(lines) + "\n")


def merge_command(testbench, folder, options=""):
    """Writes the simulator's own report into a folder beside the logs."""
    out = testbench.out
    metrics = f"group+{CODE_METRICS}" if coverage_scope(testbench) else "group"
    return (f"cd {out} && urg -full64 -dir {out}/build/coverage.vdb"
            f" -metric {metrics} -show ratios -format both{options}"
            f" -report {out}/{folder}")


def report_coverage(testbench):
    """Report of the simulator's own tool. Returns lines and a problem."""
    out = testbench.out
    with (out / "urg.log").open("w") as file:
        code = checks.shell(merge_command(testbench, "coverage"),
                            stdout=file, stderr=file).returncode
    lines = [f"  report  {checks.relative(out / 'coverage/dashboard.html')}"]
    if code:
        return lines, "the report was not written, see urg.log"
    # Report above keeps every hole. An excluded item that a run reached is
    # an error, and so is an exclusion file that no longer matches the design
    exclusions = testbench.file("exclusions/exclusions.el")
    if not exclusions:
        return lines, None
    log = out / "exclusions.log"
    with log.open("w") as file:
        checks.shell(merge_command(testbench, "coverage_excluded",
                                   f" -elfile {exclusions} -excl_strict"),
                     stdout=file, stderr=file)
    page = out / "coverage_excluded" / "dashboard.html"
    lines.append(f"  report  {checks.relative(page)}")
    if re.search(r"(Warning|Error)-\[UCAPI", log.read_text(errors="replace")):
        return lines, "an exclusion doesn't fit the runs, see exclusions.log"
    return lines, None


def check_open_items(testbench, lines):
    """Testbench may have a script that compares what is open with a list of
    reasons."""
    script = testbench.folder / "scripts" / "check_holes.py"
    if not script.exists():
        return None
    log = testbench.out / "check_holes.log"
    with log.open("w") as file:
        code = checks.shell(f"python3 -B {script} {testbench.out}",
                            stdout=file, stderr=file).returncode
    lines.append(f"  open    {checks.relative(log)}")
    return "an open item has no reason, see check_holes.log" if code else None


# Command line

def print_commands(testbench, simulator, runs, wants_coverage, verbosity,
                   wants_waves=False):
    """All that DRY_RUN does. The repeats of a run depend on its result, so they
    are missing here."""
    for has_wrapper in sorted({needs_wrapper(testbench, run) for run in runs}):
        checks.print_command(
            f"{testbench.name}, build{' with faults' if has_wrapper else ''}",
            build_command(testbench, simulator, wants_coverage, wants_waves,
                          has_wrapper))
    for run in runs:
        name = run_name(testbench, run)
        options = run_options(testbench, simulator, run, wants_coverage)
        checks.print_command(name, run_command(
            testbench, simulator, run, options, name, verbosity, wants_waves))
    if wants_coverage:
        checks.print_command(f"{testbench.name}, coverage",
                             merge_command(testbench, "coverage"))


def run_testbench(testbench, simulator, wants_coverage, verbosity):
    is_complete = apply_selection(testbench)
    runs = plan_runs(testbench, wants_coverage)
    if not runs:
        checks.stop(f"Nothing to run in {testbench.name}. A test that is only "
                    "listed below faults needs FAULT=<name> or FAULT=all")
    if checks.DRY_RUN:
        print_commands(testbench, simulator, runs, wants_coverage, verbosity)
        return checks.Result(testbench.name, True, "", [])
    lock(testbench)
    if is_complete:
        for name in ("logs", "waves", "coverage", "coverage_excluded"):
            clear(testbench.out / name)
        if not wants_coverage:
            (testbench.out / "result.json").unlink(missing_ok=True)
    # Files may change before the runs have ended
    testbench.inputs = delivery(testbench)
    for has_wrapper in sorted({needs_wrapper(testbench, run) for run in runs}):
        problem = build(testbench, simulator, wants_coverage, False,
                        has_wrapper)
        if problem:
            return checks.Result(testbench.name, False, problem, [
                f"  log    {checks.relative(testbench.out)}/compile"
                f"{'_faults' if has_wrapper else ''}.log"])
    jobs = checks.number("JOBS", DEFAULT_JOBS)
    print(f"{testbench.name}: {len(runs)} runs, {jobs} at once", flush=True)
    outcomes = []
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        while runs:
            outcomes += pool.map(
                lambda run: simulate(testbench, simulator, run, wants_coverage,
                                     verbosity), runs)
            runs = runs_for_idle_faults(testbench, outcomes)
    result = report(testbench, outcomes, is_complete, wants_coverage)
    if wants_coverage:
        lines, problem = report_coverage(testbench)
        if is_complete and not problem:
            problem = check_open_items(testbench, lines)
        details = result.details + lines
        if problem:
            details.append(f"FAILED  {problem}")
        result = result._replace(details=details,
                                 passed=result.passed and not problem)
        # As with the runs, a part of the tests only counts if it fails
        if is_complete or not result.passed:
            folder = testbench.out / "coverage"
            folder.mkdir(exist_ok=True)
            summary = ", ".join(filter(None, [result.summary, problem]))
            checks.write_result(folder, result.passed, testbench.inputs,
                                summary)
    return result


def waves_inputs(testbench):
    """What the waveforms of a run depend on. The Verilog is only as new as the
    last command that generated it, so the Chisel sources count too."""
    sources = "" if checks.DESIGNS else checks.hash_folders(
        checks.SCALA / "src", checks.VERIF / "chisel")
    return f"{delivery(testbench)} {sources}\n"


def viewer_command(simulator, file, database):
    """Both viewers write their settings and logs into the folder they start
    in."""
    if simulator == "xcelium":
        return f"cd {file.parent} && simvision {file}"
    design = f" -dbdir {database}" if database else ""
    return f"cd {file.parent} && verdi -ssf {file}{design}"


def open_viewer(viewer):
    print(viewer, flush=True)
    if os.environ.get("DISPLAY"):
        checks.shell(viewer)


def waves_file(testbench, simulator, name):
    ending = {"vcs": "fsdb", "xcelium": "shm"}[simulator]
    return testbench.out / "waves" / f"{name}.{ending}"


def reopen_waves(testbench, simulator, run):
    file = waves_file(testbench, simulator, run_name(testbench, run))
    kept = pathlib.Path(f"{file}.inputs")
    if not (file.exists() and kept.exists()):
        checks.stop(f"{checks.relative(file)} does not exist, so run make "
                    "waves without REOPEN=1 first")
    if kept.read_text() != waves_inputs(testbench):
        print("WARNING: the design or the testbench has changed since these "
              "waveforms were written")
    database = None
    if simulator == "vcs":
        # Another run may have compiled other files into the same folder
        work = build_folder(testbench, True, needs_wrapper(testbench, run))
        built = work / "waves.inputs"
        if (built.exists() and built.read_text() == kept.read_text()
                and (work / "simv.daidir").exists()):
            database = work / "simv.daidir"
        else:
            print("WARNING: the compiled design of these waveforms no longer exists, so "
                  "Verdi shows no source code")
    viewer = viewer_command(simulator, file, database)
    if checks.DRY_RUN:
        checks.print_command(f"{testbench.name} waves", viewer)
    else:
        open_viewer(viewer)
    return []


def waves(simulator):
    testbench = choose_testbenches()[0]
    if not (checks.variable("TEST") and checks.variable("SEED")):
        checks.stop("make waves needs TEST and SEED")
    if checks.variable("REOPEN"):
        apply_selection(testbench)
        return reopen_waves(testbench, simulator, plan_runs(testbench)[0])
    prepare([testbench])
    apply_selection(testbench)
    runs = plan_runs(testbench)
    if checks.DRY_RUN:
        print_commands(testbench, simulator, runs[:1], False,
                       checks.variable("VERBOSITY", "UVM_HIGH"), True)
        return []
    lock(testbench)
    run = runs[0]
    has_wrapper = needs_wrapper(testbench, run)
    # Files may change before the run has ended
    inputs = waves_inputs(testbench)
    problem = build(testbench, simulator, False, True, has_wrapper)
    if problem:
        checks.stop(f"{problem}, see {checks.relative(testbench.out)}")
    work = build_folder(testbench, True, has_wrapper)
    (work / "waves.inputs").write_text(inputs)
    name = run_name(testbench, run)
    file = waves_file(testbench, simulator, name)
    kept = pathlib.Path(f"{file}.inputs")
    kept.unlink(missing_ok=True)
    options = run_options(testbench, simulator, run, False)
    if simulator == "vcs":
        script = work / "waves.tcl"
        script.write_text(f"dump -file {file} -type FSDB\n"
                          "dump -add / -depth 0 -aggregates\nrun\nquit\n")
        options += f" -ucli -do {script}"
    else:
        script = work / "waves.tcl"
        # Queues of the chip are wider than the default limit of 4096 bits
        script.write_text(f"database -open waves -shm -into {file}\n"
                          "probe -create -all -depth all -memories "
                          "-packed 262144 -database waves\nrun\nexit\n")

        # Probe can't record dynamic objects and warns about them in each run
        options += f" -nowarn PRLDYN -input {script}"
    text = simulate_once(testbench, simulator, run, options, name,
                         checks.variable("VERBOSITY", "UVM_HIGH"), True)
    found = judge(drop_reported_assertions(testbench, run, text),
                  testbench.expected_warnings(run.test), not run.fault,
                  may_assert(run))
    result = f"{found.reason} at {found.time}" if found else "no error"
    # No control run follows, so the result doesn't count the fault as detected
    if run.fault and run.fault.rule and not found:
        caught = CAUGHT_AFTER.search(text)
        result = (f"the fault was reported at {caught[1]} ns" if caught
                  else "the fault was not reported")
    print(f"{name}: {result}")
    print(f"  log    {checks.relative(testbench.out / 'logs')}/{name}.log")
    if file.exists():
        kept.write_text(inputs)
    open_viewer(viewer_command(simulator, file, work / "simv.daidir"))
    return []


def prepare(testbenches):
    designs = {one.data[key] for one in testbenches
               for key in ("design", "settings_of") if key in one.data}
    checks.build_verilog(sorted(designs))


def is_current(testbench, folder=None):
    result = (folder or testbench.out) / "result.json"
    if not result.exists():
        return False
    kept = json.loads(result.read_text())
    return kept["passed"] and kept["inputs"] == delivery(testbench)


def result_is_current(folder):
    return any(is_current(one, folder) for one in all_testbenches()
               if folder in (one.out, one.out / "coverage"))


def run(command):
    simulator = checks.variable("SIM", "vcs")
    if simulator not in BUILD:
        checks.stop(f"SIM={simulator} is not vcs or xcelium")
    missing = test_list.undescribed(all_testbenches())
    if missing:
        checks.stop("No comment above " + ", ".join(missing))
    # Stop here and not after all simulations
    if command == "coverage" and simulator == "xcelium":
        checks.stop("make coverage needs VCS, so leave out SIM=xcelium")
    if command == "waves":
        return waves(simulator)
    if command == "regress":
        testbenches = all_testbenches()
        # Testbench that covers situations for others runs before them
        leaned_on = {entry["testbench"] for one in testbenches for entry in
                     one.data.get("situations_elsewhere", {}).values()}
        testbenches.sort(key=lambda one: one.name not in leaned_on)
        prepare(testbenches)
        if not checks.variable("ALL"):
            testbenches = [one for one in testbenches if not is_current(one)]
    else:
        testbenches = choose_testbenches()
        prepare(testbenches)
    # Single test runs with the full log
    single = len(checks.variable("TEST").split()) == 1 and (
        "*" not in checks.variable("TEST"))
    verbosity = checks.variable("VERBOSITY",
                                "UVM_HIGH" if single else "UVM_LOW")
    results = []
    for testbench in testbenches:
        results.append(run_testbench(testbench, simulator,
                                     command == "coverage", verbosity))
        if not checks.DRY_RUN:
            checks.print_result(results[-1])
    return results
