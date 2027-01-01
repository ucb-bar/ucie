# Verification of the UCIe controller

**Scope:** the digital UCIe controller in `scala/src/uciedigital`, with the Protocol Layer, the D2D
Adapter, the Logical PHY, the sideband and the registers. It also covers the
signal translation between controller and PHY and the clock and reset crossings of `UcieController`
in `scala/src/tilelink`.

**Source of the rules:** the UCIe 3.0 specification and the interface rules between the
blocks.

**Not covered:**

- The PHY in `scala/src/phy`. The `two_die` testbench uses its models as environment only.
- The PHY tester in `scala/src/phytest`. Tests in `scala/test`.
- The TileLink data path in `scala/src/tilelink`. Tests in `scala/test`.

[status.md](../docs/verification/status.md) lists what is proven, the coverage and the known
limitations. This file describes:

- [Folders](#folders)
- [Set up](#set-up)
- [Quick start](#quick-start)
- [Run](#run)
- [Pass criteria](#pass-criteria)
- [Results](#results)
- [Debugging a failure](#debugging-a-failure)
- [Build another configuration](#build-another-configuration)
- [Requirements](#requirements)
- [Further documents](#further-documents)

## Folders

| Folder | Contents |
|---|---|
| `formal/` | Proofs of each block and the interface rules between blocks |
| `uvm/` | UVM testbenches, tests and shared agents |
| `cdc/` | Clock and reset domain crossing checks |
| `requirements/` | Rules of the specification and the proofs that check them |
| `chisel/` | Chisel wrappers that generate the Verilog of each target |
| `setup/` | Template for the tool and license paths |
| `../out/` | Generated Verilog and results, ignored by Git |

## Set up

> [!IMPORTANT]
> Run all commands from `verif/`.

The tools can be provided in one of two ways:

1. **PATH:** Put the tools on the PATH and set the license variables.
2. **`tools.env`:** Copy `setup/tools.env.example` to `setup/tools.env` and fill in the tool and
   license paths. All commands read this file if it exists, and Git ignores it.

Check the tools:

```
make check-tools
```

Pass:

```
java        25.0.2             ok
python3     3.13.2             ok
jg          2026.03p002        ok
vcs         W-2024.09-1        ok
xrun        24.09-s006         ok
sg_shell    T-2022.06-SP2-3    ok
All tools found, all versions tested.
```

Fail, with the reason and the commands affected:

```
jg          2025.12            not tested, tested version is 2026.03p002
vcs         W-2024.09-1        ok
sg_shell    missing            needed for `make cdc` and `make rdc`
```

Only the tools of the checks being run are required.

| Tool | Command | Tested version | Required for |
|---|---|---|---|
| Java | `java` | 25.0.2 | Verilog generation |
| Python | `python3` | 3.13.2 | Run scripts and result summaries, with the package PyYAML |
| JasperGold | `jg` | 2026.03p002 | Proofs and their coverage |
| VCS | `vcs`, `urg` | W-2024.09-1 | UVM and its coverage |
| GCC | `gcc` | 11.5.0, 14.2.0 | C code that VCS builds |
| Xcelium | `xrun`, `imc` | 24.09-s006 | UVM, alternative to VCS |
| SpyGlass | `sg_shell` | T-2022.06-SP2-3 | Clock and reset crossings |

> [!WARNING]
> Only these versions are tested, and others may not work. Proof run times and the random stimulus
> of a seed can differ between versions.
>
> VCS uses the first `gcc` on the `PATH`.

## Quick start

```
make formal TARGET=skid_buffer        # smallest proof, about 10 seconds
make test TB=tb_selftest CONFIG=rdi   # testbench code without RTL, about 1 minute to build
```

## Run

| Command | Description | Example |
|---|---|---|
| `make help` | Lists all commands and variables | |
| `make check-tools` | Checks the tools and their versions | |
| `make list` | Lists the tests of a testbench with a description, or all tests | `make list TB=rdi_controller` |
| `make test` | Runs a UVM testbench or a single test | `make test TB=rdi_controller` |
| `make waves` | Runs one test with waveforms and opens Verdi (VCS) or SimVision (Xcelium) | `make waves TB=rdi_controller TEST=rdi_reset_test SEED=7` |
| `make formal` | Proves the rules of a block, or runs another check of [Pass criteria](#pass-criteria) | `make formal TARGET=mbtrain` |
| `make debug` | Opens Jasper on a block | `make debug TARGET=mbtrain` |
| `make coverage` | Measures coverage and writes the tool's report | `make coverage TB=rdi_controller`, `make coverage TARGET=skid_buffer` |
| `make rtl` | Generates the Verilog of the complete IP and of the controller | |
| `make cdc` | Checks the clock domain crossings | |
| `make rdc` | Writes a report on the reset domain crossings, manual review required | |
| `make requirements` | Checks that each rule of the specification has a proven check or a reason. Needs the results of `make formal TARGET=all` | |
| `make regress` | Runs all checks that are out of date, or all checks with `ALL=1` | `make regress ALL=1` |
| `make status` | Lists the last result of each check and marks results that are out of date | |
| `make clean` | Deletes the results of one build, or of all builds with `ALL=1` | `make clean ALL=1` |

| Variable | Values |
|---|---|
| `TB` | A testbench of [uvm/README.md](uvm/README.md) |
| `TARGET` | A name of `targets.txt` |
| `JOBS` | Number of parallel jobs. Default: 12 simulations, 8 jobs per proof |
| `DRY_RUN` | 1 prints the tool commands instead of running them, see below |

All other variables, with examples:

- Selection of tests, seeds, faults, simulator and log level:
  [running_tests.md](../docs/verification/running_tests.md)
- Selection of targets and checks: [formal/README.md](formal/README.md#run-proofs)

`DRY_RUN=1` prints the tool commands as a shell script:

```sh
make formal TARGET=mbtrain DRY_RUN=1
```

- Supported by `test`, `waves`, `formal`, `debug`, `coverage`, `rtl`, `cdc` and `rdc`.
- The script needs the files of a normal run, such as the generated Verilog. Run the command once
  without `DRY_RUN` first.
- Runs that depend on an earlier result are not printed, such as the control run of a detected
  fault.

Without `ALL=1`, `make regress` runs

- checks that have not passed yet,
- checks whose RTL, checkers, testbench or settings changed since they passed, and
- `cdc` and `rdc`, every time, with the default settings only.

Run times, measured on a server with 256 cores, 4 to 14 jobs per proof:

| Run | Time |
|---|---|
| Small proof, `skid_buffer` | 6 s |
| Medium proof, `mbinit` | 18 min |
| Large proof, `mbtrain` | 79 min |
| Long proof, `rdi_controller` | 3 h |
| Adapter and sideband channel proofs | Over 12 h each, not finished |
| `make cdc` | 21 min |
| `make rdc` | 65 min, writes 4.6 GB |
| `make regress ALL=1` | Several days, estimated from the single runs |

## Pass criteria

The commands are shown without their `TARGET` or `TB`.

| Check | Command | Tool | Pass criteria |
|---|---|---|---|
| Proofs | `make formal` | JasperGold | Every assert has an unbounded proof. Every cover is reached and no assert is vacuous. The assumptions have no contradiction |
| X-propagation | `make formal CHECK=xprop` | JasperGold | No X from an uninitialized register reaches control logic or an output |
| Two copies | `make formal CHECK=copies` | JasperGold | Two instances with different initial register values have equal outputs. Used where `xprop` stays `undetermined` |
| Connectivity | `make formal CHECK=conn` | JasperGold | Every connection in `conn.csv` is proven |
| Lint | `make formal CHECK=lint` | JasperGold | None, report only. Manual review required |
| Simulation | `make test` | VCS, Xcelium | No `UVM_ERROR` or `UVM_FATAL` in any seed. Every injected fault is detected by its rule in at least one run |
| Coverage | `make coverage` | JasperGold, VCS | Every uncovered item is excluded with a documented reason. Unread signals are verified by the tool |
| Clock crossings | `make cdc` | SpyGlass | No unsynchronized crossing. Other messages require manual review |
| Reset crossings | `make rdc` | SpyGlass | None, report only. Review the pairs in groups with the same cause |

Each formal check and result is explained in [formal/README.md](formal/README.md#checks),
simulation and coverage in [running_tests.md](../docs/verification/running_tests.md).

## Results

All commands write to `out/` at the top of the repository. Each build has one folder with its
Verilog and results.

```
out/                                // generated, ignored by Git
  default/                          // build with the settings of UcieSettings.scala
    settings.txt                    // build settings, commit and date
    summary.txt                     // pass or fail of every run, failures first
    rtl/
      ucie_tl/                      // Verilog of the complete IP, written by make rtl
      controller/                   // Verilog of the controller, written by make rtl
      blocks/
        mbtrain/                    // Verilog that the proofs of this target read
    formal/
      mbtrain/
        proofs/
          status.txt                // result of each rule
          jg.log                    // full Jasper log with counterexamples
        coverage/
          coverage.html             // coverage report of Jasper
        xprop/                      // reports of CHECK=xprop
        copies/                     // status and log of CHECK=copies
        conn/                       // status and log of CHECK=conn
        lint/
          lint.html                 // lint report
    uvm/
      rdi_controller/
        compile.log                 // build log of the testbench
        logs/
          rdi_reset_test_7.log      // full log of the test with seed 7
        waves/
          rdi_reset_test_7.fsdb     // waveforms, written by make waves, .shm with Xcelium
        coverage/
          dashboard.html            // coverage report of the simulator
        coverage_excluded/          // same without the items in exclusions/
    cdc/
      consolidated_reports/         // SpyGlass reports on clock crossings
    rdc/
      consolidated_reports/         // SpyGlass reports on reset crossings, review manually.
                                    // The database beside them takes about 5 GB
  serRatio-16/                      // same folders for UCIE_SETTINGS="serRatio=16"
```

Each result stores a checksum of its inputs. `make status` marks it as `old` if the RTL, the
checkers or the testbench changed after the run. A command returns exit code 0 only if all its runs
passed.

### UVM testbench

`make test` prints one line for each testbench at the end of the run.

Pass:

```
rdi_controller   48 tests, 960 runs, 960 passed, 89 of 89 injected faults detected
```

Fail, grouped by cause:

```
rdi_controller   48 tests, 960 runs, 958 passed, 2 failed, 89 of 89 injected faults detected

FAILED  request_outcome_own_request_offered_soon, 2 runs, first at 41.2 us
  expected LinkReset offered within 4 clocks, actual nothing
  log    ../out/default/uvm/rdi_controller/logs/rdi_late_exit_test_7.log
  waves  make waves TB=rdi_controller TEST=rdi_late_exit_test SEED=7
```

### Proof

`make formal` prints one line for each target when its proof ends.

Pass:

```
skid_buffer   32 rules, 0 not proven
```

Fail:

```
skid_buffer   32 rules, 2 not proven  FAILED

FAILED  assert_skid_buffer_messages_in_order         cex
FAILED  assert_ready_valid_bits_stable_until_ready   cex
  log    ../out/default/formal/skid_buffer/proofs/jg.log
  waves  make debug TARGET=skid_buffer
```

### Coverage

`make coverage` runs the tests or the proofs, writes the reports of the tool and prints their paths:

```
  report  ../out/default/uvm/rdi_controller/coverage/dashboard.html
  report  ../out/default/uvm/rdi_controller/coverage_excluded/dashboard.html
```

## Debugging a failure

| Failure | Cause | Next step |
|---|---|---|
| UVM test fails | RTL, stimulus or rule is wrong | [Debug the run](../docs/verification/running_tests.md#debugging-a-failure): first error in the log, its rule in the code, then the waveforms |
| `cex` in `status.txt` | Counterexample, a trace that violates the rule | [Debug the trace](formal/README.md#debugging-a-counterexample) in Jasper, back from its last cycle |
| `undetermined` in `status.txt` | Time limit reached without a proof or a counterexample | Rerun the target alone with more `JOBS`, then see [A proof that does not finish](formal/README.md#a-proof-that-does-not-finish) |
| `unreachable` for a cover | The precondition of a rule cannot occur | Check for an assumption that is too strong or an incorrect rule |
| Coverage hole | No check covers the item | Add a test or a rule. Exclude only with a proof that it is unreachable |
| Build stops | Illegal setting or compile error | See the last lines of `compile.log` or of the build output |

## Build another configuration

The RTL and its verification are generated from one set of build settings in
`scala/src/uciedigital/config/UcieSettings.scala`. A change there needs no edits to Verilog,
checkers or testbenches.

```
UcieSettings.scala
  -> Chisel generates the Verilog with the new value
  -> the same build generates verif_cfg_pkg.sv, which passes the value to the checkers
  -> affected results become out of date
  -> make regress reruns the affected checks
```

Example, serializer ratio of 16:

1. Change `serRatio: Int = 32` to `16` in `UcieSettings.scala`.
2. Run `make regress`.

[configuration.md](../docs/configuration.md) lists all settings and their dependencies, and
[status.md](../docs/verification/status.md#verified-configurations) the verified configurations.

**Manual override:** `UCIE_SETTINGS` overrides the file for a single command. The results get their
own folder, such as `out/serRatio-16/` or `out/bytes-128_serRatio-64/`.

```
UCIE_SETTINGS="serRatio=16" make formal TARGET=mainband_rx_aligner
UCIE_SETTINGS="serRatio=64 bytes=128" make regress
```

> [!NOTE]
> - An unknown setting or an illegal value stops the build with an error message.
> - A checker or testbench that does not support a setting stops with an error and never passes.
> - Verification uses the default values. `UCIE_SETTINGS="preset=ownPhy"` selects a preset of the
>   same file, here the values for the PHY in `scala/src/phy`.
> - `separateDivClocks` selects the clocking of the generated controller. Verification always covers
>   both options. Blocks that differ have two targets, such as `protocol_layer` and
>   `protocol_layer_sep`.
> - `make cdc` and `make rdc` check the controller as the chip builds it, with the preset of
>   `UcieTLParams.settings`, and ignore `UCIE_SETTINGS`. A chip build with flit formats adds
>   the constraints in `cdc/flits.sgdc`.
> - The UVM testbenches use the same settings as the RTL, including `serRatio`, `lanes`, `bytes` and
>   `ncWidth`. Only `two_die` with the PHY model always has a `serRatio` of 32, as that PHY supports
>   no other.

## Requirements

`requirements/` contains one file per area, such as `sideband.yaml`. Each entry gives the
section and page of the UCIe specification, the requirement and the checks that prove it.

```yaml
- id: HS-02
  ref: {sec: [10.1.3.1, 10.2.3.1], page: [526, 547]}
  owner: [rdi_fdi_handshakes]
  text: >
    The request stays up until it is acknowledged, and a new request waits
    until the last acknowledge has dropped.
  props:
    - assert_req_ack_req_held_until_ack
    - assert_req_ack_req_rises_after_ack_falls
```

`assumes.yaml` lists the assumptions of the proofs. Each one names the rule that proves it
in the neighboring block, or is marked as an assumption on the remote die, the PHY or
software.

`trace_check.py` checks that each entry is backed by a proof. It runs no proofs and only reads the
`status.txt` of every target in `out/default/formal`. A target without a result is reported as a
gap, unless the build does not contain it. UVM results do not count.

1. Run the check with one of these commands:

   ```
   make requirements
   python3 requirements/trace_check.py    # same check without Make
   ```

   Example output:

   ```
   requirements not proven: 1
     CMP-05: assert_burst_errors_exact is in no target
   ```

2. If results are missing or out of date, run `make formal TARGET=all`, which runs only the proofs
   that are out of date, and repeat step 1.

`make requirements` passes if every rule in scope has a proven check, every assumption is accounted
for, and no result is older than its RTL.

### Add a requirement

1. Add an entry to the file of its area, with section, page and text.
2. Name the target that owns it and the rules that prove it.
3. Use `scope: na` with a reason for a rule of the specification that does not apply.

## Further documents

| File | Contents |
|---|---|
| [status.md](../docs/verification/status.md) | Proofs, coverage, verified configurations and known limitations |
| [spec_interpretations.md](../docs/verification/spec_interpretations.md) | Interpretations where the specification is ambiguous |
| [formal/README.md](formal/README.md) | Running, debugging and adding proofs |
| [uvm/README.md](uvm/README.md) | Overview of the testbenches |
| [running_tests.md](../docs/verification/running_tests.md) | Running tests, reading the logs, debugging a failure |
| [adding_tests.md](../docs/verification/adding_tests.md) | Adding a test, a rule, an injected fault, a coverage point or a testbench |
| [limits.md](../docs/verification/limits.md) | What the testbenches do not check |
| [reuse.md](../docs/verification/reuse.md) | Use of the agents in another testbench |
