#!/usr/bin/env python3
"""Runs the checks of the verification. Called by the Makefile, which hands the
variables over in the environment. README.md describes the commands."""

import collections
import concurrent.futures
import datetime
import fnmatch
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

VERIF = pathlib.Path(__file__).resolve().parent
SCALA = VERIF.parent / "scala"

# Build settings that differ from the defaults, as in "serRatio=16"
SETTINGS = " ".join(sorted(re.split(
    r"[ ,]+", os.environ.get("UCIE_SETTINGS", "").strip(" ,"))))

# All results of one build, with the Verilog that they were made from. VCS
# can't build in a folder with "=" or a comma in its name.
ALL_BUILDS = VERIF.parent / "out"
OUT = ALL_BUILDS / (re.sub(r"[^\w.-]", "-", SETTINGS.replace(" ", "_"))
                    or "default")
TOOLS_ENV = VERIF / "setup" / "tools.env"
RUN_FORMAL = VERIF / "formal" / "flow" / "run_formal.sh"

# Folder with Verilog that is already built, for a run without Mill
DESIGNS = os.environ.get("VERIF_DESIGNS", "")

# Only print the commands of the tools
DRY_RUN = bool(os.environ.get("DRY_RUN", "").strip())
DRY_RUN_COMMANDS = ("test", "waves", "formal", "debug", "coverage", "rtl",
                    "cdc", "rdc")

HELP = """\
Commands
  make list TB=<testbench>         list the tests of a testbench, or all tests
  make test TB=<testbench>         run a UVM testbench or a single test
  make waves TB=<testbench> TEST=<test> SEED=<seed>
                                   run a test and open its waveforms
  make formal TARGET=<target>      prove the rules of a block
  make debug TARGET=<target>       open Jasper on a block
  make coverage TB=<testbench>     measure coverage, also with TARGET=<target>
  make rtl                         generate the Verilog for a chip
  make cdc                         check the clock domain crossings
  make rdc                         report the reset domain crossings
  make requirements                check that each spec rule has a proven check
  make regress                     run all checks that are out of date
  make status                      show all results, and which are out of date
  make clean                       delete the results of this build
  make check-tools                 check the tools and their versions

Variables
  simulation  CONFIG TEST SKIP SEED SEEDS FIRST_SEED FAULT FAULT_SEEDS SIM
              VERBOSITY VARIANT ARGS JOBS, see running_tests.md
  waves       REOPEN=1 opens the waveforms of the last run, without a new run
  proofs      CHECK=proofs|xprop|copies|conn|lint JOBS, see formal/README.md
  regress     ALL=1 runs every check again
  clean       ALL=1 deletes the results of all builds
  tools       DRY_RUN=1 prints the commands of the tools and runs nothing
  all         UCIE_SETTINGS="serRatio=16" builds and checks with other settings
"""

# Folder in out/formal/<target>, option of run_formal.sh, and the file that a
# target needs to have the check at all
Check = collections.namedtuple("Check", "option needs")
CHECKS = {
    "proofs": Check("", "sva.f"),
    "xprop": Check("--xprop", "sva.f"),
    "copies": Check("--copies", "two_copies_when.txt"),
    "conn": Check("--conn", "conn.csv"),
    "lint": Check("--lint", "sva.f"),
}
COVERAGE = Check("--cov", "sva.f")
# What formal.tcl and cov_waive.tcl say of an exclusion that isn't valid
WRONG_WAIVER = re.compile(
    r"^(?:WAIVER WITHOUT PROOF|WAIVED BUT READ|cov_waive matched nothing): .*",
    re.MULTILINE)

# Tool, how it says its version, and the version that was tested
TOOLS = [
    ("java", "java -version", r'version "([\d.]+)', "25.0.2", ""),
    ("python3", "python3 --version", r"Python ([\d.]+)", "3.13.2", ""),
    ("jg", "jg -version", r"(\d{4}\.\d+\w*)", "2026.03p002",
     "make formal, make debug and make coverage TARGET=..."),
    ("vcs", "vcs -ID", r"([A-Z]-\d{4}\.\d+(?:-SP\d+)?(?:-\d+)?)",
     "W-2024.09-1", "make test"),
    ("gcc", "gcc --version", r"\) (\d+\.\d+\.\d+)", "11.5.0 or 14.2.0",
     "make test"),
    ("xrun", "xrun -version", r"(\d+\.\d+-\w+)", "24.09-s006",
     "make test SIM=xcelium"),
    ("sg_shell", "spyglass -version", r"Version ([A-Z]-\d{4}\.\S+)",
     "T-2022.06-SP2-3", "make cdc and make rdc"),
]

Result = collections.namedtuple("Result", "name passed summary details")


def variable(name, default=""):
    return os.environ.get(name, "").strip() or default


def number(name, default):
    text = variable(name, str(default))
    if not text.isdigit() or int(text) < 1:
        stop(f"{name}={text} is not a number of 1 or more")
    return int(text)


def stop(message):
    print(message, file=sys.stderr)
    sys.exit(2)


def shell(command, **options):
    """Runs a command with the tools of setup/tools.env, if it exists."""
    if TOOLS_ENV.exists():
        command = f"source {TOOLS_ENV} > /dev/null; {command}"
    return subprocess.run(["bash", "-c", command], check=False, **options)


def print_command(title, command):
    print(f"# {title}\n{command}\n", flush=True)


def relative(path):
    return pathlib.Path(os.path.relpath(path, VERIF))


def make_out():
    """Creates the folder of this build and says what it was built from."""
    if DRY_RUN:
        return
    OUT.mkdir(parents=True, exist_ok=True)
    commit = shell(f"cd {VERIF} && git rev-parse --short HEAD && "
                   "git status --porcelain | head -1", capture_output=True,
                   text=True).stdout.split("\n")
    changed = ", with local changes" if len(commit) > 2 else ""
    (OUT / "settings.txt").write_text(
        f"settings  {SETTINGS or 'defaults'}\n"
        f"commit    {commit[0] or 'unknown'}{changed}\n"
        f"last run  {datetime.datetime.now():%Y-%m-%d %H:%M}\n")


def write_result(folder, passed, inputs, summary, **more):
    (folder / "result.json").write_text(json.dumps(
        {"passed": passed, "inputs": inputs, "summary": summary, **more},
        indent=2) + "\n")


# Targets and their Verilog

def all_targets():
    return (VERIF / "targets.txt").read_text().split()


def choose_targets(text):
    """Names, patterns and `all` in TARGET, in the order of targets.txt."""
    known = all_targets()
    chosen = set()
    for word in text.split():
        found = known if word == "all" else fnmatch.filter(known, word)
        if not found:
            stop(f"TARGET={word} matches no name in targets.txt")
        chosen.update(found)
    return [name for name in known if name in chosen]


def target_folder(target):
    found = list((VERIF / "formal").rglob(f"{target}/sva.f"))
    return found[0].parent if found else None


def has(target, check):
    """Whether a target has the files of a check, and doesn't leave the check
    to another target."""
    folder = target_folder(target)
    return bool(folder and (folder / check.needs).exists()
                and not (check == CHECKS["xprop"]
                         and (folder / "xprop_elsewhere.txt").exists()))


def design_folder(target):
    if DESIGNS:
        return pathlib.Path(DESIGNS) / target / "rtl.dest"
    return OUT / "rtl" / "blocks" / target


def mirror(source, copy):
    """Makes `copy` equal to `source`. Files that are equal already stay as they
    are, as a run may be reading them."""
    wanted = {path.relative_to(source) for path in source.rglob("*")
              if path.is_file()}
    for path in [one for one in copy.rglob("*") if one.is_file()]:
        if path.relative_to(copy) not in wanted:
            path.unlink()
    for name in wanted:
        text = (source / name).read_bytes()
        if (copy / name).exists() and (copy / name).read_bytes() == text:
            continue
        (copy / name).parent.mkdir(parents=True, exist_ok=True)
        (copy / name).write_bytes(text)


def run_mill(tasks, log):
    command = f"cd {SCALA} && ./mill -i {tasks}"
    if DRY_RUN:
        print_command("Verilog", command)
        return
    log.parent.mkdir(parents=True, exist_ok=True)
    print(f"Generating the Verilog, log in {relative(log)}", flush=True)
    with log.open("w") as file:
        code = shell(command, stdout=file,
                     stderr=subprocess.STDOUT).returncode
    if code:
        # Illegal setting ends in a require with its reason
        reason = re.search(r"\w+(?:Exception|Error): .*",
                           log.read_text(errors="replace"))
        if reason:
            print(re.sub(r"^IllegalArgumentException: (requirement failed: )?",
                         "", reason[0]))
        stop(f"The Verilog was not generated, see {relative(log)}")


def build_verilog(targets):
    """Generates the Verilog of all targets first, so that every check of one
    command judges the same design."""
    if DESIGNS or not targets:
        return
    make_out()
    # Mill takes several tasks only with a + between them
    run_mill(" + ".join(f"'verif.target[{name}].rtl'" for name in targets),
             OUT / "rtl" / "blocks.log")
    if DRY_RUN:
        return
    mill_out = pathlib.Path(os.environ.get("MILL_OUTPUT_DIR", SCALA / "out"))
    for name in targets:
        mirror(mill_out / "verif/target" / name / "rtl.dest",
               design_folder(name))


def rtl():
    """Complete IP and the controller alone, for a chip."""
    make_out()
    folder = OUT / "rtl"
    run_mill("verif.runMain edu.berkeley.cs.uciedigital.verif.RtlElab "
             f"{folder} '{SETTINGS}'", folder / "rtl.log")
    if DRY_RUN:
        sys.exit(0)
    for name in ("controller", "ucie_tl"):
        if (folder / name).exists():
            print(f"{name:<11} {relative(folder / name / 'filelist.f')}")
    if SETTINGS:
        print("The complete IP has a PHY of its own and exists with the "
              "default settings only")
    sys.exit(0)


# Formal checks

def read_inputs(target):
    """Checksums of all files that a check of the target reads."""
    found = shell(f"{RUN_FORMAL} --inputs {target} {design_folder(target)}",
                  capture_output=True, text=True)
    if found.returncode:
        stop(f"{target}: {found.stderr.strip()}")
    return found.stdout


def is_current(folder, target):
    """Whether the check passed on the files as they are now."""
    result = folder / "result.json"
    if not result.exists():
        return False
    kept = json.loads(result.read_text())
    return kept["passed"] and kept["inputs"] == hash_text(read_inputs(target))


def hash_text(text):
    return hashlib.md5(text.encode()).hexdigest()


def count_rules(status):
    """Number of rules, and the lines of those that aren't proven."""
    count, open_rules = 0, []
    for line in status.read_text().splitlines():
        words = line.split()
        if len(words) < 3 or words[2] == "elsewhere":
            continue
        count += 1
        if words[2] not in ("proven", "covered", "skew_only"):
            open_rules.append((words[0].split(".")[-1], words[2]))
    return count, open_rules


def print_script(title, command):
    """Commands of a script that knows DRY_RUN itself."""
    done = shell(command, capture_output=True, text=True)
    if done.returncode:
        stop(f"{title}: {done.stderr.strip()}")
    print_command(title, done.stdout.strip())


def run_check(target, name, check, jobs):
    folder = OUT / "formal" / target / name
    command = (f"JG_JOBS={jobs} {RUN_FORMAL} {target} "
               f"{design_folder(target)} {folder} {check.option}")
    title = target if name == "proofs" else f"{target} {name}"
    if DRY_RUN:
        print_script(title, command)
        return Result(title, True, "", [])
    inputs = hash_text(read_inputs(target))
    # Old result must not be taken for this one
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    log = folder / "run.txt"
    with log.open("w") as file:
        code = shell(command, stdout=file,
                     stderr=subprocess.STDOUT).returncode
    passed = code == 0
    details = []
    status = folder / "status.txt"
    if name in ("proofs", "coverage") and status.exists():
        count, open_rules = count_rules(status)
        summary = f"{count} rules, {len(open_rules)} not proven"
        passed = passed and count > 0 and not open_rules
        width = max((len(rule) for rule, _ in open_rules), default=0)
        details = [f"FAILED  {rule:<{width}}   {result}"
                   for rule, result in open_rules]
    else:
        lines = log.read_text(errors="replace").strip().splitlines()
        summary = lines[-1] if lines else "ended without a result"
    if name == "lint" and passed:
        summary = "report only, review required"
    if not passed:
        jasper_log = folder / "jg.log"
        shown = jasper_log if jasper_log.exists() else log
        if name == "coverage" and jasper_log.exists():
            details += WRONG_WAIVER.findall(
                jasper_log.read_text(errors="replace"))
        details += [f"  log    {relative(shown)}",
                    f"  waves  make debug TARGET={target}"]
    if passed and name == "coverage":
        details.append(f"  report  {relative(folder / 'coverage.html')}")
    write_result(folder, passed, inputs, summary)
    return Result(title, passed, summary, details)


def run_checks(work, jobs):
    """Runs (target, name, check) entries, as many at once as cores allow."""
    if DRY_RUN:
        return [run_check(*entry, jobs) for entry in work]
    at_once = max(1, min(len(work), (os.cpu_count() or 8) * 3 // 4 // jobs))
    results = []
    with concurrent.futures.ThreadPoolExecutor(at_once) as pool:
        for future in concurrent.futures.as_completed(
                [pool.submit(run_check, *entry, jobs) for entry in work]):
            results.append(future.result())
            print_result(results[-1])
    return results


def formal():
    text = variable("TARGET") or stop("TARGET is missing, see make help")
    name = variable("CHECK", "proofs")
    if name not in CHECKS:
        stop(f"CHECK={name} is not one of {', '.join(CHECKS)}")
    targets = choose_targets(text)
    check = CHECKS[name]
    has_check = [target for target in targets if has(target, check)]
    if not has_check:
        stop(f"No target of TARGET={text} has CHECK={name}, see "
             "formal/README.md")
    build_verilog(has_check)
    if text == "all" and not DRY_RUN:
        old = [target for target in has_check
               if not is_current(OUT / "formal" / target / name, target)]
        print(f"{len(has_check) - len(old)} targets are up to date")
        has_check = old
    return run_checks([(target, name, check) for target in has_check],
                      number("JOBS", 8))


def debug():
    targets = choose_targets(variable("TARGET")
                             or stop("TARGET is missing, see make help"))
    if len(targets) != 1:
        stop("make debug opens one target")
    build_verilog(targets)
    folder = OUT / "formal" / targets[0] / "debug"
    command = (f"{RUN_FORMAL} {targets[0]} {design_folder(targets[0])} "
               f"{folder} --gui")
    if DRY_RUN:
        print_script(f"{targets[0]} debug", command)
    else:
        shell(command)
    return []


def coverage_needs(target, kind):
    """The other targets whose proofs or RTL the exclusions of a target use."""
    needs = target_folder(target) / "cov_needs.txt"
    lines = needs.read_text().splitlines() if needs.exists() else []
    return [line.split()[0] for line in lines if line.split()[1:] == [kind]]


def coverage():
    if variable("TB"):
        return simulate("coverage")
    targets = choose_targets(variable("TARGET")
                             or stop("TB or TARGET is missing, see make help"))
    missing = {need for target in targets
               for need in coverage_needs(target, "proofs")
               if not any((OUT / "formal" / need / run / "status.txt").exists()
                          for run in ("proofs", "coverage"))}
    if missing and not DRY_RUN:
        stop("Some exclusions depend on proofs that have not run yet. First run\n"
             f'  make formal TARGET="{" ".join(sorted(missing))}"')
    parents = {need for target in targets
               for need in coverage_needs(target, "rtl")}
    build_verilog([name for name in all_targets()
                   if name in parents.union(targets)])
    return run_checks([(target, "coverage", COVERAGE) for target in targets],
                      number("JOBS", 8))


# Crossings, requirements and tools

def hash_folders(*folders):
    total = hashlib.md5()
    for folder in folders:
        for path in sorted(folder.rglob("*")):
            if path.is_file():
                total.update(path.read_bytes())
    return total.hexdigest()


def crossing_inputs():
    """Chisel sources and the constraints. It takes no new Verilog to tell
    whether they changed, but a new comment counts as a change too."""
    return hash_folders(SCALA / "src", VERIF / "chisel", VERIF / "cdc")


def run_crossings(name):
    if SETTINGS:
        stop(f"make {name} checks the default settings only, as the PHY's "
             "clocks are part of it")
    folder = OUT / name
    command = f"{VERIF / 'cdc/run.sh'} {name} {folder}"
    if DRY_RUN:
        print_script(name, command)
        return []
    make_out()
    folder.mkdir(parents=True, exist_ok=True)
    inputs = crossing_inputs()
    log = folder / "run.txt"
    with log.open("w") as file:
        code = shell(command, stdout=file,
                     stderr=subprocess.STDOUT).returncode
    lines = log.read_text(errors="replace").strip().splitlines()
    details = [f"  log    {relative(log)}"] if code else [
        f"  report  {relative(folder / 'consolidated_reports')}"]
    summary = lines[-1] if code and lines else (
        "report only, review required" if name == "rdc"
        else "no unsynchronized crossing")
    write_result(folder, code == 0, inputs, summary)
    result = Result(name, code == 0, summary, details)
    print_result(result)
    return [result]


def requirements():
    build_verilog([name for name in all_targets()
                   if (OUT / "formal" / name).exists()])
    designs = DESIGNS or OUT / "rtl" / "blocks"
    done = shell(f"python3 -B {VERIF}/requirements/trace_check.py "
                 f"--status {OUT / 'formal'} --rtl {designs}",
                 capture_output=True, text=True)
    log = OUT / "requirements" / "requirements.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    text = done.stdout + done.stderr
    passed = done.returncode == 0
    # Testbench may keep reasons for rules that it can't check
    lists = VERIF / "requirements"
    scripts = VERIF.glob("uvm/testbenches/*/scripts/check_rules.py")
    for script in sorted(scripts):
        name = script.parents[1].name.split("_")[0]
        checked = shell(f"python3 -B {script} {lists / name}.yaml",
                        capture_output=True, text=True)
        text += (f"\nSimulation, {script.parents[1].name}\n"
                 + checked.stdout + checked.stderr)
        passed = passed and checked.returncode == 0
    log.write_text(text)
    # Names under each heading stay in the log if there are many
    details, names = [], []
    for line in text.splitlines() + [""]:
        if line.startswith("  "):
            names.append(line)
            continue
        details += names if len(names) <= 10 else []
        names = []
        if line and not line.endswith(": 0"):
            details.append(line)
    result = Result("requirements", passed,
                    "every rule has a proven check" if passed
                    else "rules without a proven check",
                    [f"  {line}" for line in details] +
                    [f"  log  {relative(log)}"])
    print_result(result)
    return [result]


def check_tools():
    all_tested = all_found = True
    for tool, command, pattern, tested, needed_for in TOOLS:
        if shell(f"command -v {tool} > /dev/null").returncode:
            all_found = False
            print(f"{tool:<11} {'missing':<18} needed for {needed_for}")
            continue
        found = shell(f"timeout 60 {command}", capture_output=True, text=True)
        version = re.search(pattern, found.stdout + found.stderr)
        version = version[1] if version else "unknown"
        if version in tested.split(" or "):
            print(f"{tool:<11} {version:<18} ok")
        else:
            all_tested = False
            print(f"{tool:<11} {version:<18} not tested, tested version is "
                  f"{tested}")
    if all_found and all_tested:
        print("All tools found, all versions tested.")
    sys.exit(0 if all_found else 1)


# Results

def print_result(result):
    print(f"{result.name:<30} {result.summary}"
          f"{'' if result.passed else '  FAILED'}", flush=True)
    if result.details:
        print("\n" + "\n".join(result.details) + "\n", flush=True)


def all_results():
    """(name, folder, result) of every check that ran in this build."""
    found = []
    for path in sorted(OUT.rglob("result.json")):
        parts = path.parent.relative_to(OUT).parts
        found.append(("/".join(parts), path.parent,
                      json.loads(path.read_text())))
    return found


def write_summary():
    """Every check of this build with its last result, failures first."""
    rows = sorted((kept["passed"], name, kept["summary"])
                  for name, _, kept in all_results())
    (OUT / "summary.txt").write_text("".join(
        f"{'pass' if passed else 'FAIL'}  {name:<48} {summary}\n"
        for passed, name, summary in rows))


def finish(results):
    """Brings summary.txt up to date and ends with the exit code."""
    if OUT.exists():
        write_summary()
    failed = [result for result in results if not result.passed]
    if len(results) > 1:
        print(f"{len(results)} checks, {len(failed)} failed, see "
              f"{relative(OUT / 'summary.txt')}")
    sys.exit(1 if failed else 0)


def status():
    """Last result of each check, and whether it still holds for the files
    as they are now."""
    found = all_results()
    if not found:
        print(f"No results in {relative(OUT)}")
        sys.exit(0)
    build_verilog([name for name in all_targets()
                   if (OUT / "formal" / name).exists()])
    simulations = load_simulations()
    counts = collections.Counter()
    for name, folder, kept in found:
        kind = name.split("/")[0]
        if kind == "formal":
            current = is_current(folder, name.split("/")[1])
        elif kind == "uvm":
            current = simulations.result_is_current(folder)
        else:
            current = kept["inputs"] == crossing_inputs()
        word = "FAIL" if not kept["passed"] else (
            "pass" if current else "old")
        counts[word] += 1
        print(f"{word:<5} {name:<48} {kept['summary']}")
    print(", ".join(f"{counts[word]} {word}" for word in
                    ("pass", "old", "FAIL")))
    sys.exit(0)


def clean():
    folder = ALL_BUILDS if variable("ALL") else OUT
    if folder.exists():
        shutil.rmtree(folder)
        print(f"Deleted {relative(folder)}")
    else:
        print(f"Nothing to delete in {relative(folder)}")
    sys.exit(0)


def load_simulations():
    """Simulations have a runner of their own."""
    sys.path.insert(0, str(VERIF / "uvm/scripts"))
    import simulate as simulations
    return simulations


def simulate(command):
    make_out()
    return load_simulations().run(command)


def regress():
    everything = bool(variable("ALL"))
    targets = [target for target in all_targets() if target_folder(target)]
    build_verilog(targets)
    work = [(target, name, check) for target in targets
            for name, check in {**CHECKS, "coverage": COVERAGE}.items()
            if has(target, check)]
    if not everything:
        work = [entry for entry in work if not is_current(
            OUT / "formal" / entry[0] / entry[1], entry[0])]

    # Exclusions of the coverage use proofs of other targets
    results = []
    for is_coverage in (False, True):
        results += run_checks([entry for entry in work
                               if (entry[1] == "coverage") == is_coverage],
                              number("JOBS", 8))
    results += simulate("regress")
    if not SETTINGS:
        results += run_crossings("cdc")
        results += run_crossings("rdc")
    return results + requirements()


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "help"
    actions = {
        "list": lambda: load_simulations().list_tests(),
        "test": lambda: simulate("test"),
        "waves": lambda: simulate("waves"),
        "formal": formal,
        "debug": debug,
        "coverage": coverage,
        "cdc": lambda: run_crossings("cdc"),
        "rdc": lambda: run_crossings("rdc"),
        "requirements": requirements,
        "regress": regress,
        "rtl": rtl,
        "status": status,
        "clean": clean,
        "check-tools": check_tools,
    }
    if command not in actions:
        print(HELP, end="")
        sys.exit(0 if command == "help" else 2)
    if DRY_RUN:
        if command not in DRY_RUN_COMMANDS:
            stop(f"DRY_RUN works with {', '.join(DRY_RUN_COMMANDS)}")
        if TOOLS_ENV.exists():
            print_command("Tools", f"source {TOOLS_ENV}")
        if SETTINGS:
            print_command("Settings",
                          f"export UCIE_SETTINGS='{SETTINGS}'")
        actions[command]()
        sys.exit(0)
    finish(actions[command]())


if __name__ == "__main__":
    main()
