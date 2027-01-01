# Adding tests

How to extend the testbenches. [running_tests.md](running_tests.md) describes the commands and logs.

- [Add a test](#add-a-test)
- [Add a rule](#add-a-rule)
- [Add an injected fault](#add-an-injected-fault)
- [Add a coverage point](#add-a-coverage-point)
- [Add an exclusion](#add-an-exclusion)
- [Add a testbench](#add-a-testbench)
- [Differences between simulators](#differences-between-simulators)
- [Fields of testbench.yaml](#fields-of-testbenchyaml)

> [!IMPORTANT]
> Run all commands from `verif/`. File paths are relative to `verif/uvm/`.

## Add a test

Example: `rdi_short_linkerror_test` in `rdi_controller`. It sets the minimum time in LinkError so
short that RDI can leave LinkError before the training has reached TRAINERROR.

1. **Select the testbench.** Use the smallest one that contains the behavior, see
   [Testbenches](../../verif/uvm/README.md#testbenches). Use `two_die` only if both dies are needed.

2. **Create the class**, here in
   `testbenches/rdi_controller/tests/rdi_short_linkerror_test.svh`. It extends the base test of
   the testbench and overrides only what differs:

   ```systemverilog
   // Software lets RDI leave LinkError after a time that may be shorter than the
   // entry into TRAINERROR. The Adapter requests Active at once, and the old link
   // must not come up again
   class rdi_short_linkerror_test extends rdi_controller_test;
     `uvm_component_utils(rdi_short_linkerror_test)

     function new(string name, uvm_component parent);
       super.new(name, parent);
     endfunction

     protected virtual function void choose_timers();
       super.choose_timers();
       adapter_cfg.linkerror_residency = $urandom_range(HANDSHAKE_TIMEOUT, 1);
     endfunction
   endclass
   ```

   > [!IMPORTANT]
   > The comment is required. `make list` prints its first sentence as the description.

3. **Include the file** in `testbenches/rdi_controller/tests/rdi_controller_test_pkg.sv`,
   after the base test:

   ```systemverilog
   `include "rdi_controller_test.svh"
   `include "rdi_short_linkerror_test.svh"
   ```

4. **List the test** in `testbenches/rdi_controller/testbench.yaml`:

   ```yaml
   tests:
     - rdi_controller_test
     - rdi_short_linkerror_test
   ```

5. **Run one seed** and check in the log or the waveforms that the case occurs. Then run all seeds
   and the complete testbench:

   ```
   make test TB=rdi_controller TEST=rdi_short_linkerror_test SEED=1
   make waves TB=rdi_controller TEST=rdi_short_linkerror_test SEED=1
   make test TB=rdi_controller TEST=rdi_short_linkerror_test
   make test TB=rdi_controller
   ```

The test passes if no seed reports a `UVM_ERROR` or `UVM_FATAL`. For a failure, see
[Debugging a failure](running_tests.md#debugging-a-failure).

### What a test can change

| Change | Method to override | Example |
|---|---|---|
| Setting of the random traffic | The method of the base test that selects it | `choose_timers` above |
| Delays and behavior of an agent | `build_phase` | PMNAK for 1000 to 1500 clock cycles |
| Sequences and their order | `run_stimulus` | Active, then a Retrain |

The last two examples in code:

```systemverilog
virtual function void build_phase(uvm_phase phase);
  super.build_phase(phase);
  adapter_cfg.refusal_delay.set_range(1000, 1500);
endfunction

virtual task run_stimulus();
  fork
    remote.start(env.m_remote_agent.sequencer);
  join_none
  ask_adapter_for(RequestActive);
  env.m_rdi_agent.link.wait_for_status(StatusActive);
  ask_adapter_for(RequestRetrain);
  env.m_rdi_agent.link.wait_for_status(StatusRetrain);
  #DRAIN_TIME;
endtask
```

### Tests for a specific situation

Some errors need a rare case, such as a request in the middle of a state change. A test can miss it
in some seeds and pass without having tested it. `situation_log` counts how often the case occurred.
The stimulus of the test has to create it.

| Call | Purpose |
|---|---|
| `situation_log::expect_one("<name>")` | Declares that the situation must occur |
| `situation_log::note("<name>")` | Counts one occurrence |

Example: `rdi_active_in_refusal_test` checks that RDI stays in PMNAK if the remote requests Active
there. If RDI has already left PMNAK when the request is sent, it is not counted:

```systemverilog
virtual task run_stimulus();
  situation_log::expect_one("active_requested_in_pmnak");     // must occur
  ...
  env.m_rdi_agent.link.wait_for_status(StatusActivePmnak);    // stimulus
  ask_from_refusal();
  ...
endtask

local task ask_from_refusal();
  ...
  request.message = SidebandMsgLinkMgmtRdiReqActive;          // stimulus
  request.start(env.m_remote_agent.sequencer);
  if (env.m_rdi_agent.link.status == StatusActivePmnak)
    situation_log::note("active_requested_in_pmnak");         // it occurred
endtask
```

Each log ends with the count, as `[situation] active_requested_in_pmnak <n> times`. A single seed
may have 0. A complete run of the testbench adds up all seeds and fails if the total is 0.

## Add a rule

Example: `rdi_layer_request_defined`, which reports a reserved encoding on `lp_state_req`.

1. **Select the checker:**

   | Rule applies to | Checker |
   |---|---|
   | RDI and FDI | `agents/layer/layer_*_checker.svh` |
   | One of the two interfaces | `agents/rdi/`, `agents/fdi/` |
   | Sideband packets and serial link | `agents/sideband/` |
   | One design only | `testbenches/<testbench>/env/` |

2. **Add the name** to the list of rules of this checker, here
   `agents/layer/layer_rule_types.svh`:

   ```systemverilog
   typedef enum int {
     // States and requests
     LayerRequestDefined,
     LayerResetRequestFromNop,
     ...
   ```

3. **Add the check**, here to `agents/layer/layer_state_checker.svh`:

   ```systemverilog
   local function void check_request(layer_pins_s past, layer_pins_s now);
     bit is_changed = now.lp_state_req != past.lp_state_req;
     if (is_changed)
       `AGENT_CHECK_RULE(LayerRequestDefined, is_defined_request(now.lp_state_req),
                   ("expected a defined request, actual 0b%04b", now.lp_state_req))
   ```

   `AGENT_CHECK_RULE` takes the name, the condition that must hold, and the message. It counts
   each check and reports a `UVM_ERROR` if the condition is false. With the `if`, only the cases
   that the rule is about are counted.

   Logs and `testbench.yaml` use the name in snake case. The checkers in `agents/layer` add the
   prefix of the interface, so this rule appears as `rdi_layer_request_defined` and
   `fdi_layer_request_defined`.

4. **Add an [injected fault](#add-an-injected-fault)** that violates the rule. A complete run
   fails if a rule is checked but no testbench has a fault for it:

   ```
   rdi_layer_request_defined has no injected fault
   ```

5. **Run every testbench that uses the checker.** For a checker in `agents/`, start with the
   [self-test](running_tests.md#self-test). RDI and FDI share the rule of this example, so it needs
   `tb_selftest` with `CONFIG=rdi` and `CONFIG=fdi`, then `rdi_controller`, `protocol_layer`,
   `d2d_adapter` and `logical_phy`.

6. **Resolve rules that were never checked.** The summary names them. Add a test that creates
   the case, or list the rule in [rules_not_triggered](#rules_not_triggered) if the testbench
   cannot create it.

If the specification requires a reaction without a time limit, the rule needs its own limit. State
the reason in the comment above the constant. List cases that the rule does not judge in
[limits.md](limits.md).

## Add an injected fault

An injected fault violates a rule on purpose, to show that the checker reports it. Every new rule
needs one. Add the fault in the first of these places that can produce the violation, then
[list and run it](#list-and-run-the-fault):

| Place | Violation by | Example |
|---|---|---|
| [Driver of an agent](#in-the-driver-of-an-agent) | The side that the agent plays | `layer_error_undefined_request` |
| [tb.sv](#in-tbsv) | The RTL, at a pin or an internal signal | `stalls_in_link_error`, `offer_always` |
| [Wrapper](#in-a-wrapper-around-the-rtl) | The RTL, with many faults on the same pins | `status_width_dead` |
| [Input of a checker](#at-the-input-of-a-checker) | The RTL, if the other places cannot produce it | `outcome_error_hides_next_retrain_requested` |

### In the driver of an agent

Example: `layer_error_undefined_request`, which violates `rdi_layer_request_defined`.

1. Add the name to `agents/layer/layer_error_types.svh`:

   ```systemverilog
   typedef enum int {
     LayerErrorNone,

     // Upper Layer
     LayerErrorUndefinedRequest,
     ...
   ```

2. Change the pins in `agents/layer/layer_upper_driver.svh`. `return 0` means that the fault is
   not possible in this clock cycle, and the driver tries again later:

   ```systemverilog
   LayerErrorUndefinedRequest: begin
     if (!is_active(status) || now.lp_state_req != RequestActive) return 0;
     pins.lp_state_req = 4'b0010;
   end
   ```

### In tb.sv

`is_injected`, defined in the same file, returns 1 if the run was started with this fault.
Examples from `testbenches/rdi_controller/tb.sv`:

- **At a pin**, between the RTL and the agent:

  ```systemverilog
  initial stalls_in_error = is_injected("stalls_in_link_error");
  assign rdi.pl_stallreq = design_stall_request || is_stalling;
  ```

- **At an internal signal** of the RTL:

  ```systemverilog
  if (is_injected("offer_always")) force dut.dut.isOnOffer = 1;
  ```

  `force` also accepts an expression of other signals, which replaces the logic that drives
  the signal.

### In a wrapper around the RTL

`scripts/fault_wrapper.py` writes a module with the ports of the RTL around it. The faults are
in a file that is included in this module, for example
`testbenches/logical_phy/env/logical_phy_faults.svh`:

```systemverilog
assign io_status_linkWidth =
    is_on("status_width_dead") ? '0 : real_io_status_linkWidth;
```

- `real_<port>` is the output of the RTL. An output that the file does not assign is connected
  directly.
- `is_on` returns 1 if the run was started with this fault.
- An input goes through `given_<port>` if the file declares it.
- `note_strike()` reports the moment at which the fault acts. A run without this report is
  reported as "not injected".

The wrapper is only part of the build for the faults. Tests and coverage run on the RTL alone.
It is enabled in `testbench.yaml` with [`fault_wrapper`](#faults).

### At the input of a checker

A class extends the checker and changes what the checker receives. Example:
`outcome_error_hides_next_retrain_requested` hides the messages of a Retrain, as if RDI had
changed its state without a handshake.

1. Add the name to the list of faults in
   `testbenches/rdi_controller/env/faulty_outcome_checker.svh`:

   ```systemverilog
   class faulty_outcome_checker extends request_outcome_checker;
     typedef enum int {
       OutcomeErrorNone,
       ...
       OutcomeErrorHidesNextRetrainRequested,
       ...
   ```

2. Change the observation in the same class:

   ```systemverilog
   local function bit hides_from_remote(sideband_packet packet);
     ...
     if (hides_retrain)
       return packet.message inside {SidebandMsgLinkMgmtRdiReqRetrain,
                                     SidebandMsgLinkMgmtRdiRspRetrain};
   ```

   Increment `moments` when the fault has changed something. A run in which it stays 0 is
   reported as "not injected".

3. For a new class, replace the checker in `build_phase` of the base test:

   ```systemverilog
   if ($test$plusargs("error=") && !leaves_fault_out)
     request_outcome_checker::type_id::set_type_override(
         faulty_outcome_checker::get_type());
   ```

Such a fault tests the checker but not the monitor in front of it.

### List and run the fault

1. **List the fault** in `testbench.yaml`, below a test that creates the required state. Here
   `testbenches/tb_selftest/testbench_rdi.yaml`:

   ```yaml
   faults:
     rdi_selftest_error_test:
       - name: layer_error_undefined_request
         caught_by: rdi_layer_request_defined
   ```

2. **Run it:**

   ```
   make test TB=tb_selftest CONFIG=rdi TEST=rdi_selftest_error_test \
     FAULT=layer_error_undefined_request
   ```

3. **Check the log.** The fault is followed by the report of the rule:

   ```
   UVM_INFO @ 455.000 ns: env.m_upper_agent.driver [fault] LayerErrorUndefinedRequest
   UVM_INFO @ 456.000 ns: env.m_watcher_agent.monitor.state_checker [expected_error]
            rdi_layer_request_defined: expected a defined request, actual 0b0010
   ```

The seed selects the time of the fault and the traffic around it. After each detected fault, the
same seed runs again without the fault. Possible results:

| Result | Condition | Action |
|---|---|---|
| Detected | The rule in `caught_by` reports the fault, and the run without the fault passes | None |
| Not detected | The rule reports nothing | Correct the rule or the fault |
| Other rule | A rule outside `may_also_break` reports an error | Correct it, or add it to `may_also_break` if the fault violates both |
| Not injected | The required state did not occur in this seed. Further seeds run, up to 64, until the fault has acted in `FAULT_SEEDS` of them. Fails if it never acts | Use another test |
| Fails without the fault | The run without the fault reports an error | Debug it as a normal failure |

## Add a coverage point

Example: `testbenches/rdi_controller/env/rdi_exchange_coverage.svh`, which records each request of
the remote in each state of RDI.

1. **Add the covergroup** to a coverage class in `env/`. Take the bins from the specification,
   not from the RTL. `option.comment` names the requirement in
   `verif/requirements/`:

   ```systemverilog
   covergroup arrivals with function sample(
       sideband_msg_e asked, logic [3:0] shown);
     option.per_instance = 1;
     option.comment = "RDI-MSG-02, requests of the remote in every state";
     request: coverpoint asked {
       bins requests[] = {SidebandMsgLinkMgmtRdiReqActive,
                          SidebandMsgLinkMgmtRdiReqRetrain};
     }
     status: coverpoint shown {
       bins states[] = {StatusReset, StatusActive, StatusRetrain};
     }
     request_by_status: cross request, status;
   endgroup
   ```

2. **Create it** in the constructor of the class with `arrivals = new();`.
3. **Sample it** where the case occurs, here when a request of the remote arrives:

   ```systemverilog
   local function void note_request(sideband_packet packet);
     ...
     arrivals.sample(packet.message, status);
   ```

4. **Run** `make coverage TB=rdi_controller` and check the bins in the report, see
   [Coverage](running_tests.md#coverage).
5. **Resolve bins that are not reached.** Add a test. Remove a bin only if the specification
   rules the case out.

## Add an exclusion

An exclusion removes an item from the code coverage. Two reasons are allowed:

| Reason | Required proof |
|---|---|
| Unreachable, no input leads to the item | Formal proof on the same RTL |
| Unread, no logic uses the value | Check by the tool |

1. **Try to reach the item** with more seeds and a new test.
2. **Prove it** with the scripts in `scripts/coverage/`. The header of each script
   describes its arguments:

   | Script | Purpose |
   |---|---|
   | `unreachable/prove.sh` | Asks Jasper which open items of a report can be reached |
   | `join_proofs.py` | Combines the results of the proofs |
   | `generated_names.py` | Adds a hash of the logic behind each generated name, such as `_GEN_40`. The scripts below stop if that logic has changed since the proof |
   | `exclude_rows.py` | Writes the entries for conditions |
   | `exclude_proven_transitions.py` | Writes the entries for state machines |
   | `exclude_bits.py` | Writes the entries for toggles |

3. **Store the entries** in `testbenches/<testbench>/exclusions/`.
4. **Run** `make coverage TB=<testbench>`. It fails if an excluded item is reached.

The folder `exclusions/` contains these files. With `CONFIG`, a file such as
`exclusions_single_clock.el` replaces the one without the name of the configuration:

| File | Content |
|---|---|
| `exclusions.el` | Excluded items |
| `unreachable.txt` | Result of the proof for each open item, written by `join_proofs.py` |
| `coverage_scope.cfg` | Modules and instances whose code coverage is measured |
| `assertion_scope.cfg` | The same for assertions, if it differs |

### Format of an entry

The files use the format of VCS (`.el`) and apply to the VCS report only. Every entry has an
`INSTANCE`, the module instance that contains the item, and an `ANNOTATION`, the reason. The
remaining lines depend on the kind of coverage:

| Coverage | Lines | Excludes |
|---|---|---|
| State machine | `Fsm`, `Transition` | A change from one state to another |
| Toggle | `Toggle` | Bits of a signal that never change |

Lines, conditions and branches have their own keywords. Examples from `rdi_controller`:

```
INSTANCE: tb.dut.dut.stallRequester
Fsm currentState "1210070041"
ANNOTATION: "Proven unreachable from any input. The spec says nothing of this register"
Transition 'h2->'h1 "2->1"

ANNOTATION: "Proven constant with every input and every start value free"
Toggle sbLaneIo_tx_bits_data [127:59] "net sbLaneIo_tx_bits_data[127:0]"
```

`currentState` is the state register, followed by a checksum of the simulator. The numbers of the
states follow their order in the Chisel source, here `StallHandshake.scala`. The entry excludes the
change from `sSTALLED` (2) back to `sWAIT_ACK_ASSERT` (1).

> [!WARNING]
> The checksum covers the state register only. An entry can still match after a change of the
> RTL, so the proof has to be repeated for each new version.

Exclusions of the proofs are stored separately, in `cov_waivers.tcl` of each target, see
[verif/formal/README.md](../../verif/formal/README.md#files-of-a-target).

## Add a testbench

Example: `rdi_controller`, which checks the RDI state machine between an Adapter agent and a
sideband agent that plays the remote.

1. Create the folder:

   ```
   testbenches/rdi_controller/
     testbench.yaml
     tb.sv
     env/rdi_controller_env.svh
     tests/rdi_controller_test_pkg.sv
     tests/rdi_controller_test.svh        // base test
   ```

2. Select the design in `testbench.yaml`. The name is a target of `verif/targets.txt`, whose
   wrapper in `verif/chisel/wrappers` generates the Verilog. For a new design, add the target
   first, see [verif/formal/README.md](../../verif/formal/README.md#add-a-target):

   ```yaml
   design: rdi_controller
   tests:
     - rdi_controller_test
   ```

3. Connect the design to one interface per agent in `tb.sv`. Take widths and ratios from
   `verif_cfg_pkg`, which is generated with the Verilog, so that the testbench follows the
   build settings:

   ```systemverilog
   import verif_cfg_pkg::*;

   rdi_if rdi (.clock (clock), .reset (reset), ...);

   RdiControllerView dut (
     .clk (clock),
     .rdi_lpStateReq (rdi.lp_state_req),
     .rdi_plStateSts (rdi.pl_state_sts),
     ...
   ```

4. Create the agents and checkers in `env/` and connect them:

   ```systemverilog
   m_rdi_agent    = rdi_agent::type_id::create("m_rdi_agent", this);
   m_remote_agent = sideband_agent::type_id::create("m_remote_agent", this);
   ...
   m_rdi_agent.event_port.connect(message_checker.event_imp);
   m_remote_agent.packet_port.connect(message_checker.left_imp);
   ```

5. Write the base test, which extends `agent_base_test`. `run_stimulus` drives random legal
   traffic on all interfaces:

   ```systemverilog
   class rdi_controller_test extends agent_base_test;
     virtual task run_stimulus();
       ...
       adapter.start(env.m_rdi_agent.sequencer);
   ```

6. Run it with `make test TB=rdi_controller`. The summary lists each rule that was never
   checked. Add a [test](#add-a-test) for it, or an entry in
   [rules_not_triggered](#rules_not_triggered).
7. Add the [rules](#add-a-rule) and [coverage points](#add-a-coverage-point) of the design.
8. Add the testbench to the table in [verif/uvm/README.md](../../verif/uvm/README.md#testbenches).

## Differences between simulators

- Xcelium 24.09 returns the same value for two `$urandom` calls in adjacent nonblocking
  assignments to plain signals. Draw one value and split it.
- VCS W-2024.09-1 does not compile a method call on the result of a function call in an argument
  list. Store the result in a variable first.

## Fields of testbench.yaml

Each testbench has one `testbench.yaml`. A testbench with several builds has one file per
`CONFIG`, such as `testbench_single_clock.yaml`. The fields without "Required" are optional.

### design and tests

```yaml
design: rdi_controller          # target in targets.txt or two_die, generates the Verilog

tests:                          # names of the test classes, each runs with SEEDS seeds
  - rdi_controller_test
  - rdi_short_linkerror_test
```

| Field | Description |
|---|---|
| `design` | Required, except with `settings_of`. Target of `targets.txt`, or `two_die` |
| `tests` | Required. Test classes or [rows](#rows) to run |
| `settings_of` | For a testbench without `design`, such as `tb_selftest`. Target whose build settings the testbench takes |
| `top` | Module of the testbench, if it is not `tb`. Each build with its own pins has one, such as `tb_single_clock` |
| `prepare` | Script that runs before the build. It gets `--design`, `--build`, `--sim`, `--config` and, for `make coverage`, `--coverage`. It writes only to the folder of `--build`, where `prepared.f` is the complete file list for the compiler. An exit code other than 0 stops the run. The output is in `prepare.log` |
| `run_options` | Options for one simulator, such as `xcelium: "-nowarn TRNEGDEL"` |

### faults

```yaml
faults:
  rdi_lost_training_test:                                    # test that runs the faults
    - name: skips_training_state                             # fault 1
      caught_by: training_order_states_follow_each_other
    - name: opens_dead_link                                  # fault 2
      caught_by: training_order_link_init_needs_open_rdi
      may_also_break:
        - training_order_link_error_stops_training
        - training_order_states_follow_each_other
  rdi_silent_remote_test:
    - name: times_from_giving
      caught_by: timeout_report_has_cause
      plusargs: +never_stalls
```

Each run contains one fault. With the default of 2 seeds, the first test above starts four runs.
The test has to create the state that its faults need.

| Field | Description |
|---|---|
| `name` | Required. Name of the fault, passed to the simulator as `+error` |
| `caught_by` | Required, or `caught_by_all`. Rule that must report the fault, otherwise the run fails. With a list, one of the rules is enough |
| `caught_by_all` | List of rules that must all report the fault |
| `may_also_break` | Rules that the fault violates as well. An error of any other rule fails the run. `design_assertion` stands for the assertions of the design |
| `plusargs` | Additional simulator options for this fault |
| `setting` | For a fault that is a setting of the testbench, such as `"+IDEAL_PATIENCE=40"`. The run without the fault leaves it out and must pass |
| `seeds` | Number or list of seeds, see [Rows](#rows) |

Two fields of the testbench apply to all faults:

| Field | Description |
|---|---|
| `faults_are_marked: true` | Fails a fault whose rule reports before its `[fault_injected]` line. Faults with a `setting` are exempt |
| `rules_without_fault` | List of rules that no fault can violate, with a `reason`. A complete run fails if a rule in this list has a fault, or if a checked rule has no fault and is not in it |

`fault_wrapper` builds the [wrapper around the RTL](#in-a-wrapper-around-the-rtl):

```yaml
fault_wrapper:
  module: LogicalPhy                    # module of the design
  faults: env/logical_phy_faults.svh    # included in the wrapper
  unwatched: sidebandLink               # optional
  defines:                              # optional
    SEPARATE_READER_CLOCK: PatternReaderCrossDevice
```

- `unwatched`: leaves outputs with this text in their name out of `differs`. `differs` is 1 while
  an output of the wrapper is not equal to the output of the RTL. Most faults use it to report
  that they act.
- `defines`: macro for the wrapper that is defined only if the generated Verilog has the module
  named after it.

### controls

```yaml
controls:
  link_up_test:
    - name: sideband_delay_only
```

A control changes the pins in a way that the specification permits, such as a delay, and must
pass. It shows that faults with the same mechanism are detected because of their violation.
Fields: `name`, `plusargs`, `may_also_break`, and `has_to_act: true` if a run in which the control
did not act does not count.

### rules_not_triggered

```yaml
rules_not_triggered:
  - reason: the error pins aren't part of this block, checked in d2d_adapter
    rules:
      - rdi_layer_clock_before_error_report
      - rdi_receive_error_only_in_active
```

The agents are shared, so a testbench also contains rules for pins or messages that its design
does not have. The rules in this list stay enabled, and a violation is still an error.

`make test` adds up how often each rule was checked in all tests without injected faults, and
compares the result with the list:

| Count | In the list | Result |
|---|---|---|
| Above 0 | No | Pass |
| 0 | Yes | Pass, the summary shows the reason |
| 0 | No | Fail, no test triggers the rule |
| Above 0 | Yes | Fail, the entry is out of date and has to be removed |

> [!NOTE]
> A wrong reason is not detected while the count is 0, so each new entry requires a review.

### Seeds, variants and clock modes

```yaml
fixed_seeds:
  adapter_lost_request_test: [15, 20]
seeds_for_all_cases:
  broken_header_test: 45

variants:
  design_neighbors:                                         # VARIANT=design_neighbors
    plusargs: +adapter_never_sleeps +keeps_reset_up          # simulator options
    leaves_out:                                              # tests that do not apply
      - rdi_held_stall_test

has_forwarded_clock: true
one_clock_mode:
  adapter_opening_error_test: [free_running]
```

| Field | Description |
|---|---|
| `fixed_seeds` | Seeds that found an error before. They run in every regression, even if `SEEDS` does not include them |
| `seeds_for_all_cases` | For a test that selects its case by the seed, the number of consecutive seeds that reach all cases. Ignored if `SEED` or `SEEDS` is given |
| `random_start_values: true` | Registers and memories start with random values, which finds registers that are used before they are written. `make coverage` ignores it, so that a start value does not count as reached |
| `variants` | The same tests with other settings, without injected faults |
| `has_forwarded_clock: true` | Every seed runs twice, with the forwarded clock gated and free running |
| `clock_modes` | Replaces `has_forwarded_clock` for other modes, as in `[gated, free_running, mixed]`. Each test runs in all of them, each seed of a fault in one of them |
| `one_clock_mode` | Tests that apply to only one mode |
| `judged_in_each_clock_mode` | Rules that must be checked in every mode |

### Rows

A row is a test class with its settings, for a testbench that runs one class with many settings:

```yaml
default_seeds: 1                  # seeds of a row or fault without `seeds`
time_limit_hours: 16              # of one simulation, 4 by default

tests:
  - link_4g
  - link_32g_gated
rows:
  link_4g:
    test: ucie_link_test          # test class
  link_32g_gated:
    test: ucie_link_test
    plusargs: "+RATE=32 +CLK_MODE=gated"
    seeds: 3                      # a number of seeds, or a list such as [2, 5]
    counts_for_coverage: false    # true by default
```

- A row is used like a test in `TEST`, `SKIP`, `tests` and `faults`. Its name must not be the test
  class of another row. `make list` prints the test classes and not the rows.
- A list in `seeds` is for a situation that only occurs in these seeds. `SEED` replaces both forms,
  `SEEDS` and `FAULT_SEEDS` only a number.

### Exceptions

Runs without a normal verdict. A test prints one of these lines, and the run gets its own column in
the summary instead of counting as passed. An error is still a failure:

| Line in the log | Meaning |
|---|---|
| `[known_limit] <name of the limit>` | The run shows a known limitation. The testbench must report an error if a limit named by a row does not occur, so that the row fails once the design is corrected |
| `[not_judged] <reason>` | The run has no result. It does not count for coverage |

Fields for expected deviations:

| Field | Description |
|---|---|
| `outside_coverage` | Tests with a stimulus that the design never meets in use. They run and judge as usual, but nothing that they reach counts as covered |
| `rules_tolerated` | Rules that a test violates on purpose, because an agent plays a side that does not follow the specification. Runs of these tests do not count for coverage. A rule that only these tests check still needs an entry in `rules_not_triggered`. `details.txt` lists how many runs violated each rule |
| `rules_dropped` | Limits for rules that are dropped because the simulation or the Link ends before their time limit. By default a run fails if a rule is dropped more than twice and more often than it is checked. For rules under `never`, one dropped check is a failure. For rules under `often`, only a rule that was never checked is a failure |
| `situations_elsewhere` | Situations that another testbench covers. That testbench must have run and created the situation, otherwise the run fails |
| `expected_warnings` | Warnings of the simulator that a test may show |
| `coverage_plusargs` | Additional simulator options for `make coverage`, such as `+transmit_clock=real` |

```yaml
rules_tolerated:
  - reason: the Adapter model breaks these rules in the tests of an Adapter that misbehaves
    tests:
      - protocol_refusal_test
    rules:
      - fdi_layer_pmnak_requested

rules_dropped:
  never:
    - protocol_request_retrain_ends_with_nop
  often:
    - protocol_word_down_transfers_eventually

situations_elsewhere:
  left_old_disabled_before_answer:
    testbench: d2d_adapter_no_regs
    why: this Adapter keeps RDI in Reset until FDI has left

expected_warnings:
  - text: "global_delayline_gate: rst while the gate is open"
    during: chip_reset
    reason: the test resets the whole chip while its clocks run
    tests: [none_state_log, ucie_state_log_test]
    may_stay_away: false          # default
```

A warning is expected only with this text, in these tests, and between the two lines
`[warning_window] <instance> <during> opens` and `closes` that the testbench prints for the same
instance. Any other warning is a failure. An expected warning that does not occur is a failure as
well, unless `may_stay_away` is set or the run has an injected fault. `tests` names rows. Faults
that run on a test class need the name of the class.
