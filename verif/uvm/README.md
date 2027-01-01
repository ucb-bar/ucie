# UVM testbenches

The testbenches use UVM 1.2 and run in VCS and Xcelium. Setup and results are described in
[verif/README.md](../README.md). This file describes:

- [Testbench hierarchy](#testbench-hierarchy)
- [Testbenches](#testbenches)
- [Folders](#folders)
- [Test list](#test-list)
- [Running tests](#running-tests)
- [Coverage](#coverage)
- [Self-test](#self-test)
- [Further documents](#further-documents)

## Testbench hierarchy

Instances in the simulation. The files are listed in [Folders](#folders).

```
tb.sv
  RTL                     // generated from Chisel
  interfaces              // connect the pins of the RTL to the agents
  test
    env
      agents              // one per interface
      checkers            // compare the traffic with the specification
      scoreboards         // compare data sent with data received
      coverage            // records which situations occurred
```

All models and checkers are written from the specification, not from the RTL.

Shared agents in `agents/`:

| Agent | Interface | Plays |
|---|---|---|
| `fdi` | FDI | Protocol Layer or Adapter |
| `rdi` | RDI | Adapter or PHY |
| `sideband` | Sideband, as serial wires or as whole packets | Remote die |
| `register_bus` | Register access | Software |

The agents of FDI, RDI and the sideband can also be passive and only check the traffic.
The other folders in `agents/` serve one testbench, such as `mainband` and `remote` for
`logical_phy`. `two_die` has its own agents in its folder.

## Testbenches

These testbenches check the RTL:

| `TB` | Design | Checks |
|---|---|---|
| `logical_phy` | Logical PHY | Training, retraining, recalibration, repair and all exits, against a model of the remote |
| `d2d_adapter` | D2D Adapter | Capability exchange, state changes, messages, register accesses, error logs |
| `rdi_controller` | RDI state machine | State changes against an Adapter and a remote |
| `protocol_layer` | Protocol Layer | Data, stalls and state changes |
| `two_die` | Two complete controllers | Bring-up by software through the registers, data transfer, link down |

`CONFIG` selects the build of the design. All builds share one environment and run the tests that
apply to them.

| `TB` | `CONFIG` | Build |
|---|---|---|
| `d2d_adapter` | Default | With registers, separate clocks |
| | `no_regs` | Without registers, error signals checked at the pins |
| | `single_clock` | Without registers, one clock |
| `protocol_layer` | Default | Separate clocks |
| | `single_clock` | One clock |
| `two_die` | Default | Ideal PHY model |
| | `chisel_phy` | PHY of this repository |

`CONFIG` is independent of the build settings, such as `serRatio`. See
[Build another configuration](../README.md#build-another-configuration).

The PHY can stop its clocks between bursts or keep them running. Mainband tests run in both modes,
and `logical_phy` also combines different modes on the two sides. See [Builds, settings and clock
modes](../../docs/verification/running_tests.md#builds-settings-and-clock-modes).

`make list TB=<testbench>` describes each test. `tb_selftest` contains no RTL, see
[Self-test](#self-test).

## Folders

```
agents/                 // agents and models of the interfaces
testbenches/
  <testbench>/
    testbench.yaml      // design, tests and injected faults, one file per CONFIG
    tb.sv               // instance of the design and its interfaces
    env/                // checkers, models, functional coverage
    sequences/          // stimulus shared by several tests
    tests/              // one file per test
    exclusions/         // coverage exclusions, each with its proof
scripts/                // Python scripts of the flow, called by run.py
  simulate.py           // builds and runs the tests, evaluates the results
  test_list.py          // prints the tests with their descriptions
  fault_wrapper.py      // writes the wrapper for faults around the RTL
  crossing_skew.py      // writes synchronizer models with a random delay
  coverage/             // reports of open items, proofs and exclusions
```

> [!NOTE]
> `d2d_adapter`, `protocol_layer` and `tb_selftest` have a file such as `tb_no_regs.sv` for each
> configuration with different pins.

## Test list

`testbench.yaml` controls what a testbench runs. Example from `rdi_controller`, shortened:

```yaml
design: rdi_controller

tests:
  - rdi_controller_test
  - rdi_reset_test
  - rdi_silent_remote_test

faults:
  rdi_silent_remote_test:
    - name: hides_timeout_report
      caught_by: timeout_report_given

rules_not_triggered:
  - reason: the error pins aren't part of this block, checked in d2d_adapter
    rules:
      - rdi_layer_clock_before_error_report
```

| Field | Content |
|---|---|
| `design` | Target in `targets.txt` that generates the Verilog, or `two_die` for two complete controllers |
| `settings_of` | Replaces `design` in a testbench without RTL. Target whose build settings the testbench takes |
| `tests` | Tests to run |
| `faults` | Injected faults, below the test that runs them. `caught_by` names the rule that must report the fault |
| `rules_not_triggered` | Rules that never trigger in this testbench, with the reason |

`make test` generates the Verilog, compiles the testbench once, and runs all tests and faults of the
list. [adding_tests.md](../../docs/verification/adding_tests.md#fields-of-testbenchyaml) describes
all fields.

### Fault detection

An injected fault violates a rule on purpose, to show that the rule reports an error. Each rule has
at least one fault that it must detect, see [Add an injected
fault](../../docs/verification/adding_tests.md#add-an-injected-fault).

### Rules that never trigger

The agents are shared, so a testbench also contains rules for pins or messages that its design does
not have. [rules_not_triggered](../../docs/verification/adding_tests.md#rules_not_triggered) lists
them, each with a reason. The run fails if any other rule is never checked.

## Running tests

> [!IMPORTANT]
> Run all commands from `verif/`.

```
make test TB=rdi_controller                                 # all tests and faults
make test TB=d2d_adapter CONFIG=single_clock                # other build of the design
make test TB=rdi_controller TEST=rdi_reset_test SEED=7      # one test, one seed
make waves TB=rdi_controller TEST=rdi_reset_test SEED=7     # same with waveforms
```

[running_tests.md](../../docs/verification/running_tests.md) describes all variables, the selection
of tests, seeds and faults, the logs, the waveforms and the steps after a failure.

## Coverage

```
make coverage TB=rdi_controller     # run all tests, write the reports, print their paths
```

[running_tests.md](../../docs/verification/running_tests.md#coverage) describes the reports, the
number of seeds and the exclusions.

## Self-test

`tb_selftest` contains no RTL. It tests the agents and checkers that the other testbenches use
on the RTL.

**Purpose:** a checker that never reports an error lets a design error pass, and a wrong checker or
agent reports errors on a correct design.

**Method:** a second agent replaces the RTL. Both run random sequences and respond to each other,
and the checkers check the traffic.

```
other testbenches     agent  <-- interface -->  RTL
tb_selftest           agent  <-- interface -->  agent
```

Example with `CONFIG=rdi`:

| Run | Stimulus | Pass criteria |
|---|---|---|
| Normal | The Adapter agent requests Active, the PHY agent answers | No checker reports an error |
| Injected fault | The Adapter agent drives the undefined code `0010` | `rdi_layer_request_defined` reports an error |

| `CONFIG` | Connected parts | Tested code |
|---|---|---|
| `fdi` | Protocol Layer agent and Adapter agent | FDI agent and its checkers |
| `rdi` | Adapter agent and PHY agent | RDI agent and its checkers |
| `sideband` | Two sideband agents, one per die | Sideband agent and its checkers |
| `d2d_adapter` | Agents of the `d2d_adapter` testbench and a model of the Adapter | Checkers and tests of `d2d_adapter` |

Without `CONFIG`, all four run.

[running_tests.md](../../docs/verification/running_tests.md#self-test) lists the commands and the
causes of a failure.

**Limits:**

- A pass says nothing about the RTL and does not count for its coverage.
- A rule of the specification that is misread in both agents is not detected.
- The mainband models of `logical_phy` are not included. Their checkers are tested by
  injected faults in `logical_phy`.

## Further documents

| File | Contents |
|---|---|
| [running_tests.md](../../docs/verification/running_tests.md) | Running tests, reading the logs, debugging a failure, coverage |
| [adding_tests.md](../../docs/verification/adding_tests.md) | Adding a test, a rule, an injected fault, a coverage point or a testbench, and all fields of `testbench.yaml` |
| [limits.md](../../docs/verification/limits.md) | What the checkers do not check or check only in part, and their time limits |
| [reuse.md](../../docs/verification/reuse.md) | Use of the agents in another testbench |
