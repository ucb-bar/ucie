# Running tests

How to run tests and what to do with the result. Paths are relative to `verif/uvm/`, except in
commands and results.

- [Run a testbench](#run-a-testbench)
- [Run selected tests](#run-selected-tests)
- [Run injected faults](#run-injected-faults)
- [Self-test](#self-test)
- [Check the result](#check-the-result)
- [Debugging a failure](#debugging-a-failure)
- [Reading a log](#reading-a-log)
- [Waveforms](#waveforms)
- [Coverage](#coverage)
- [Builds, settings and clock modes](#builds-settings-and-clock-modes)
- [Variables](#variables)

> [!IMPORTANT]
> Run all commands from `verif/`. The tools have to be set up first, see
> [verif/README.md](../../verif/README.md#set-up).

## Run a testbench

```
make test TB=rdi_controller                               # all tests and faults
make test TB=rdi_controller SEEDS=50 FAULT_SEEDS=5        # more seeds
make test TB=rdi_controller SIM=xcelium JOBS=24           # Xcelium, 24 parallel simulations
```

[verif/uvm/README.md](../../verif/uvm/README.md#testbenches) lists the testbenches, and
[Variables](#variables) all variables. `make test` performs these steps:

1. Generates the Verilog of the design from Chisel and compiles the testbench.
2. Runs every test of `testbench.yaml` with seeds 1 to 20.
3. Runs every injected fault with seeds 1 and 2, and each detected fault again without the
   fault.
4. Checks that every rule was checked at least once, except those in
   [rules_not_triggered](adding_tests.md#rules_not_triggered).
5. Writes `out/default/summary.txt`. The exit code is 0 only if everything passed.

## Run selected tests

`make list` prints the tests with a description.

```
make list TB=rdi_controller
make test TB=rdi_controller TEST=rdi_reset_test SEED=7                    # seed 7 only
make test TB=rdi_controller TEST=rdi_reset_test SEEDS=50                  # seeds 1 to 50
make test TB=rdi_controller TEST="rdi_reset_test rdi_late_exit_test"      # two tests
make test TB=rdi_controller TEST="rdi_*exit*"                             # pattern
make test TB=rdi_controller SKIP="rdi_full_timeout_test rdi_reset_test"   # except two
make test TB=rdi_controller SKIP="rdi_full_*"                             # except a pattern
```

> [!NOTE]
> A run with `TEST` or `SKIP` is partial. It leaves out step 4, the summary marks the run, and
> `make regress` still runs the complete testbench.

## Run injected faults

An injected fault violates a rule on purpose, to show that the checker reports it. A complete run
contains all faults. `TEST` alone runs a test without its faults, and `FAULT` runs the faults that
`testbench.yaml` lists below this test:

```
# one fault, one seed
make test TB=rdi_controller TEST=rdi_late_exit_test FAULT=outcome_error_ignores_late_exit SEED=1

# all 6 faults of the test with 5 seeds each, 30 runs
make test TB=rdi_controller TEST=rdi_lost_training_test FAULT=all FAULT_SEEDS=5
```

| Selection | Tests | Faults |
|---|---|---|
| Neither `TEST` nor `FAULT` | All | All |
| `TEST=<name>` | This test | None |
| `TEST=<name> FAULT=<fault>` | None | This fault |
| `TEST=<name> FAULT=all` | None | All faults of this test |

## Self-test

`tb_selftest` runs the agents and checkers without RTL, see [verif/uvm/README.md](../../verif/uvm/README.md#self-test).
Run it after every change in `agents/`:

```
make test TB=tb_selftest                  # fdi, rdi, sideband and d2d_adapter
make test TB=tb_selftest CONFIG=rdi       # one of them
```

A failure is always an error of the testbench code:

| Result | Cause |
|---|---|
| A rule reports an error in a run without a fault | The rule is stricter than the specification, or an agent violates the specification |
| An injected fault is not detected | The rule is weaker than the specification, or the fault does not violate it |

## Check the result

`make test` prints the summary at the end of the run and stores it in
`out/default/summary.txt`. With `UCIE_SETTINGS`, the folder has the name of the settings
instead of `default`.

**Pass**, 48 tests with 20 seeds each:

```
rdi_controller   48 tests, 960 runs, 960 passed, 89 of 89 injected faults detected
```

**Fail**, grouped by the rule that reported the error:

```
rdi_controller   48 tests, 960 runs, 958 passed, 2 failed, 89 of 89 injected faults detected

FAILED  request_outcome_own_request_offered_soon, 2 runs, first at 41.2 us
  expected LinkReset offered within 4 clocks, actual nothing
  log    ../out/default/uvm/rdi_controller/logs/rdi_late_exit_test_7.log
  waves  make waves TB=rdi_controller TEST=rdi_late_exit_test SEED=7
```

If the summary names a rule, continue with [Debugging a failure](#debugging-a-failure). Other
reasons for a failure:

| Reason | Cause | Action |
|---|---|---|
| Ended without a UVM summary | The simulator stopped before the end of the test | Read the last lines of the log |
| Simulator warning or error | Message of the simulator, not of UVM | Search the log for `Error-` or `Warning-`, with Xcelium for `*E` or `*W` |
| Timed out | The run took more than 4 hours | Read the last event in the log |
| Fault not detected | The rule in `caught_by` did not report the fault | See [Add an injected fault](adding_tests.md#list-and-run-the-fault) |
| Fault not injected | The state required for the fault occurred in none of up to 64 seeds | Use another test |
| Fails without the fault | The repeated run without the fault reports an error | Debug it as a normal failure |
| Rule never checked | No test creates the case that the rule is about | [Add a test](adding_tests.md#add-a-test) or an entry in [rules_not_triggered](adding_tests.md#rules_not_triggered) |
| Rule checked against its reason | A rule of `rules_not_triggered` was checked | Remove the entry |
| Situation not reached | A test did not create [its situation](adding_tests.md#tests-for-a-specific-situation) in any seed | Increase `SEEDS` or change the test |

## Debugging a failure

In this example a run fails with `rdi_layer_request_defined`. `<log>`, `<test>` and `<seed>` are in
the summary.

1. **Find the first error.** Later errors are often consequences of it:

   ```
   grep -m1 -B4 UVM_ERROR <log>
   ```

   ```
   UVM_INFO @ 456.000 ns: env.m_upper_agent.monitor [event] LayerEventRequestChanged
            status StatusActive to StatusActive, request RequestActive to undefined 0b0010
   UVM_ERROR @ 456.000 ns: env.m_watcher_agent.monitor.state_checker [rdi_layer_request_defined]
            expected a defined request, actual 0b0010
   ```

   The request changed from Active to `0010` at 456 ns.

2. **Find the rule.** In the code, the name is written in camel case without `rdi_`:

   ```
   grep -rn "AGENT_CHECK_RULE(LayerRequestDefined" uvm/
   ```

   ```systemverilog
   // agents/layer/layer_state_checker.svh
   `AGENT_CHECK_RULE(LayerRequestDefined, is_defined_request(now.lp_state_req),
               ("expected a defined request, actual 0b%04b", now.lp_state_req))
   ```

3. **Open the waveforms** and go to the time of the error, here 456 ns:

   ```
   make waves TB=<testbench> TEST=<test> SEED=<seed>
   ```

4. **Determine which side drives the signal.** On RDI, `lp_*` is driven by the Adapter and
   `pl_*` by the PHY. In `rdi_controller`, the Adapter is an agent, so a wrong `lp_state_req`
   is an error of the testbench. In `d2d_adapter`, the Adapter is the RTL.

5. **Compare the behavior with the specification** and correct the side that differs:

   | Differs from the specification | Correct |
   |---|---|
   | RTL | Chisel source |
   | Agent or sequence | Stimulus |
   | Rule | Checker, then run its [injected fault](adding_tests.md#add-an-injected-fault) again |

6. **Run the failed seed, then the complete testbench:**

   ```
   make test TB=<testbench> TEST=<test> SEED=<seed>
   make test TB=<testbench>
   ```

> [!NOTE]
> A seed repeats a run only with the same simulator and the same testbench code. After a change
> of the testbench, run all seeds.

## Reading a log

Each run writes one log to `out/default/uvm/<testbench>/logs/`. With `CONFIG`, the folder is
`<testbench>_<config>`.

| Run | File |
|---|---|
| Test | `<test>_<seed>.log` |
| Injected fault | `error_<fault>_<seed>.log` |
| Same seed without the fault | `error_<fault>_<seed>_control.log` |

In testbenches with two [clock modes](#builds-settings-and-clock-modes), the mode is part of
the file name.

### Messages

The first line of a log is the command of the simulator. The messages of the testbench have
these IDs:

| ID | Content | Printed from |
|---|---|---|
| `situation` | Situation that a test targets, with its count at the end of the log | `UVM_LOW` |
| `fault` | Injected fault | `UVM_LOW` |
| `expected_error` | Report of an injected fault by its rule | `UVM_LOW` |
| `rule_count` | Number of checks and violations of a rule, at the end of the log | `UVM_LOW` |
| `item` | Action started by a driver | `UVM_HIGH` |
| `event` | Change at the pins seen by a monitor | `UVM_HIGH` |
| Name of a rule | Violation of this rule, as `UVM_ERROR` | Always |

Example with `UVM_HIGH`. The path of the source file and `uvm_test_top` are left out:

```
UVM_INFO @ 12.000 ns: env.m_upper_agent.driver [item] LayerOperationHoldClock 24 clocks
UVM_INFO @ 12.000 ns: env.m_upper_agent.monitor [event] LayerEventResetEnded
         status StatusReset to StatusReset, request RequestNop to RequestNop
```

End of a passing log:

```
[rule_count] rdi_layer_request_defined evaluated 26 violated 0
...
UVM_ERROR :    0
UVM_FATAL :    0
```

A rule with `evaluated 0` was not checked in this run. This is only a failure if it applies to
all runs of the testbench.

### Log of an injected fault

A `uvm_report_catcher` turns the report of the expected rule into `UVM_INFO` with the ID
`expected_error`. A passing run therefore ends with `UVM_ERROR : 0` with and without a fault:

```
UVM_INFO @ 455.000 ns: env.m_upper_agent.driver [fault] LayerErrorUndefinedRequest
UVM_INFO @ 456.000 ns: env.m_watcher_agent.monitor.state_checker [expected_error]
         rdi_layer_request_defined: expected a defined request, actual 0b0010
```

The run ends after this report. A `UVM_FATAL` of the expected rule counts as well. A rule outside
`caught_by` and `may_also_break` still reports a `UVM_ERROR`.

### Log levels

| `VERBOSITY` | Content | Default for |
|---|---|---|
| `UVM_LOW` | Settings, situations, faults and rule counts | A complete testbench, `make regress` |
| `UVM_HIGH` | Also `item` and `event` | A single test |
| `UVM_DEBUG` | Also the data of each transfer | |

A failed run of a complete testbench is repeated automatically with `UVM_HIGH`.

`UVM_DEBUG` for one agent only:

```
make test TB=tb_selftest CONFIG=rdi TEST=rdi_selftest_random_test SEED=1 \
  ARGS="+uvm_set_verbosity=uvm_test_top.env.m_upper_agent.monitor,_ALL_,UVM_DEBUG,time,0"
```

### Training in two_die

The log of `two_die` also shows how software centers the clock. Example at 32 GT/s, shortened:

```
die_a  VALTRAINCENTER    passing 18 to 32, chose 25 taps
die_a  DATATRAINCENTER1  passing 18 to 30, chose 24 taps
die_a  DATATRAINCENTER1  Lanes centered alone at 24 to 25 taps
```

> [!NOTE]
> The digital PHY model sets the width of this window. The lines show that software finds its
> center. Measuring an eye requires the analog models.

## Waveforms

```
make waves TB=rdi_controller TEST=rdi_reset_test SEED=7                # VCS
make waves TB=rdi_controller TEST=rdi_reset_test SEED=7 SIM=xcelium    # Xcelium

# opens the same waveforms again, without a new run
make waves TB=rdi_controller TEST=rdi_reset_test SEED=7 REOPEN=1

# with an injected fault
make waves TB=rdi_controller TEST=rdi_late_exit_test FAULT=outcome_error_ignores_late_exit SEED=1
```

`make waves` runs the test again, records all signals and opens the viewer. Other runs record no
waveforms. The files are in `out/default/uvm/<testbench>/waves/`, as `.fsdb` with VCS and `.shm`
with Xcelium. A complete `make test` of the testbench deletes them.

`REOPEN=1` opens the file of the last `make waves` with the same variables, without a compile or a
run. It prints a warning if the design or the testbench has changed since.

The interfaces are instances in `tb.sv`, for example `rdi` in `rdi_controller`. The RTL is the
instance `dut`.

## Coverage

```
make coverage TB=rdi_controller SEEDS=50     # run all tests, merge, write the reports
```

Coverage is measured with VCS. Faults are only injected if `FAULT_SEEDS` is given, and their
runs do not count. The result of `make test` stays as it is.

The command writes these reports to `out/default/uvm/<testbench>/` and prints the paths of the first
two:

| Report | Content |
|---|---|
| `coverage/dashboard.html` | All items |
| `coverage_excluded/dashboard.html` | Without the items in `exclusions/exclusions.el`, if the testbench has this file |
| `outside_config_path/dashboard.html` | Only `protocol_layer`, without the register path over FDI, which is not connected |

The reports are HTML files and open in any browser. Example with Firefox:

```
firefox ../out/default/uvm/rdi_controller/coverage/dashboard.html
```

Pages of the VCS report:

| Page | Content |
|---|---|
| `dashboard` | Totals |
| `hierarchy` | Code coverage of each instance. `dut` contains the RTL. An instance links to its open lines, conditions, branches, states and signals |
| `groups` | Functional coverage. A covergroup links to its bins and their counts |

`testbenches/protocol_layer/scripts/coverage_holes.yaml` lists each open item of `protocol_layer`
with its reason. The command compares the list with the report, writes `check_holes.log`, and fails
if an open item has no reason.

For an item that is not covered:

1. **Run more seeds**, for example `SEEDS=100`.
2. **[Add a test](adding_tests.md#add-a-test)** that creates the case.
3. **[Add an exclusion](adding_tests.md#add-an-exclusion)** if the item is proven unreachable
   or unread.

## Builds, settings and clock modes

```
make test TB=d2d_adapter CONFIG=single_clock              # other structure of the design
UCIE_SETTINGS="serRatio=16" make test TB=rdi_controller   # other parameter
make test TB=rdi_controller VARIANT=design_neighbors      # other settings of the testbench
```

| | Changes | Values |
|---|---|---|
| `CONFIG` | Structure of the design, with or without registers and with one clock or separate clocks | [verif/uvm/README.md](../../verif/uvm/README.md#testbenches) |
| `UCIE_SETTINGS` | Parameters of the generated Verilog, such as `serRatio` | [Build another configuration](../../verif/README.md#build-another-configuration) |
| `VARIANT` | Settings of the testbench. The Verilog stays the same | `variants` in `testbench.yaml` |

`d2d_adapter` and `protocol_layer` with separate clocks run their tests in two clock modes, with the
forwarded clock gated between bursts and free running. 20 seeds are therefore 40 runs, except for
the tests in [`one_clock_mode`](adding_tests.md#seeds-variants-and-clock-modes). `logical_phy` has a
third mode, `mixed`, in which only one of the two dies requests a free-running clock.

`ARGS` passes plusargs to the testbench, for example `ARGS="+transmit_clock=runs"`:

| `TB` | Plusarg | Values |
|---|---|---|
| `logical_phy` | `+PHY_WORDS` | Words that the PHY can store on receive. Default 6, of which each seed uses 0 to 6 |
| | `+PHY_WORDS_SENT` | Words that the PHY can store on transmit. Default 5 |
| `protocol_layer` | `+transmit_clock` | `runs` never stops. `pauses` stops where a PHY may stop it, in Reset, Retrain, LinkReset and Disabled. `stops` also stops in LinkError, which no PHY does. `real` selects `runs` or `pauses` and is used by `make coverage`. Without the plusarg the seed selects `runs`, `pauses` or `stops` |

`VARIANT=design_neighbors` of `rdi_controller` drives the inputs only as the Adapter and the PHY
of this repository do, such as an Adapter that never requests L1 or L2.

### Lanes of two_die

| Command | Lanes |
|---|---|
| `make test TB=two_die` | Ideal PHY model |
| `make test TB=two_die CONFIG=chisel_phy` | PHY of this repository, behavioral |
| `uvm/testbenches/two_die/scripts/run_analog.sh <Verilog> <run folder>` | PHY of this repository, analog. One run takes most of a day |

`two_die` supports `serRatio` 32 only.

`run_analog.sh` requires Xcelium with Spectre and the Verilog that `make test TB=two_die` generates.
Example from `verif/`:

```
uvm/testbenches/two_die/scripts/run_analog.sh ../out/default/rtl/blocks/two_die ../out/analog --rate 32
```

## Variables

| Variable | Values | Default |
|---|---|---|
| `TB` | A testbench of [verif/uvm/README.md](../../verif/uvm/README.md#testbenches), or `tb_selftest` | Required |
| `CONFIG` | Build of the design | Most complete build |
| `TEST` | One or more tests of `make list`, or a pattern with `*` | All tests |
| `SKIP` | Tests to leave out, together with their faults. Same format as `TEST` | None |
| `SEED` | Seed of a single run | |
| `SEEDS` | Number of seeds per test. Tests with a list of seeds in `testbench.yaml` keep it | 20 |
| `FIRST_SEED` | First seed of `SEEDS` and `FAULT_SEEDS` | 1 |
| `FAULT` | One or more faults of `testbench.yaml`, or `all` faults of the selected test | With `TEST` none, otherwise all |
| `FAULT_SEEDS` | Number of seeds per fault in which it has to act, `0` runs no faults. Faults with a list of seeds keep it | 2, for `make coverage` 0 |
| `SIM` | `vcs` or `xcelium` | `vcs` |
| `VERBOSITY` | `UVM_LOW`, `UVM_HIGH` or `UVM_DEBUG`, see [Log levels](#log-levels) | `UVM_HIGH` for a single test, otherwise `UVM_LOW` |
| `REOPEN` | `REOPEN=1` lets `make waves` open existing waveforms, see [Waveforms](#waveforms) | |
| `VARIANT` | A variant of `testbench.yaml`, the same tests with other settings and without faults | None |
| `ARGS` | Additional simulator options | |
| `JOBS` | Number of parallel simulations | 12 |
