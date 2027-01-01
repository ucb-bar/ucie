# Formal targets

A target is one block with its proofs. This file describes:

- [Folders](#folders)
- [Example target](#example-target)
- [Run proofs](#run-proofs)
- [Checks](#checks)
- [Check the result](#check-the-result)
- [Debugging a counterexample](#debugging-a-counterexample)
- [A proof that does not finish](#a-proof-that-does-not-finish)
- [Add a rule](#add-a-rule)
- [Rules between two blocks](#rules-between-two-blocks)
- [Add a target](#add-a-target)
- [Change a block](#change-a-block)
- [Exclude a coverage item](#exclude-a-coverage-item)
- [Files of a target](#files-of-a-target)
- [Behavior of the flow](#behavior-of-the-flow)

Setup and the results tree are described in [verif/README.md](../README.md).

## Folders

```
targets.txt             // names of all targets
chisel/
  Targets.scala         // block, clocks and parameters of each target
  wrappers/             // top modules of the targets
formal/
  <layer>/<target>/     // rules and settings of one target. logphy has one more level,
                        // such as logphy/patterns/pattern_reader
  interfaces/           // rules between two blocks, one file for both sides
  common/               // rules shared by several targets, and the target mainband_resets
  flow/                 // scripts that run Jasper
```

A target name that ends in `_sep` is the same block with separate clocks for the two directions.

| File name | Contents |
|---|---|
| `*_fv.sv` | Rules of a target |
| `*_props.sv` | Rules between two blocks |
| `*_inv.sv` | Helper facts that are only needed for a proof |
| `*_model.sv` | Models of the environment |

| Rule name | Meaning |
|---|---|
| `assert_*` | Must be proven |
| `assume_*` | Assumption about the environment |
| `cover_*` | Must be reachable |

## Example target

`sideband/skid_buffer` is the smallest target and the example in the sections below. The skid buffer
stores one message while the receiver is not ready.

```
chisel/wrappers/SkidBufferView.scala    // connects the pins of the block
formal/sideband/skid_buffer/
  sva.f                                 // list of the checker files
  skid_buffer_fv.sv                     // rules
  prove.tcl                             // reset and time limit
```

One of its rules, messages leave in the order in which they were accepted:

```systemverilog
// Every message ahead of it has left
wire tracked_is_next = tracking_now && messages_ahead == '0;

assert_skid_buffer_messages_in_order: assert property (
    tracked_is_next && out_valid |-> out_bits == expected_bits
);
```

The rule follows a single message. `start_tracking` is an input of the checker without a driver, so
Jasper chooses in every cycle whether to follow the next message. The proof therefore covers every
message.

## Run proofs

> [!IMPORTANT]
> Run all commands from `verif/`.

| Variable | Values | Default |
|---|---|---|
| `TARGET` | One or more names of `targets.txt`, a pattern with `*`, or `all` | Required |
| `CHECK` | `proofs`, `xprop`, `copies`, `conn` or `lint` | `proofs` |
| `JOBS` | Number of parallel jobs per proof | 8 |

Proofs:

```
make formal TARGET=mbtrain                             # one target
make formal TARGET=mbtrain JOBS=16                     # more jobs, for a long proof
make formal TARGET="mbinit mbtrain"                    # two targets
make formal TARGET="mainband_tx_domain*"               # all targets that match a pattern
make formal TARGET=all                                 # all targets that are out of date
UCIE_SETTINGS="serRatio=16" make formal TARGET=mbtrain # other build setting
```

Other checks:

```
make formal TARGET=mbtrain CHECK=xprop
make formal TARGET=protocol_layer_sep CHECK=copies     # requires two_copies_when.txt
make formal TARGET=logical_phy CHECK=conn              # requires conn.csv
make formal TARGET=mbtrain CHECK=lint                  # report only
```

Debugging and coverage:

```
make debug TARGET=mbtrain                              # opens Jasper with the target
make coverage TARGET=skid_buffer                       # writes the report, prints its path
```

The coverage report is an HTML file and opens in any browser. Example with Firefox:

```
firefox ../out/default/formal/skid_buffer/coverage/coverage.html
```

Results are in `out/default/formal/<target>/`, or with `UCIE_SETTINGS` in the folder of the
settings. [verif/README.md](../README.md#pass-criteria) lists the pass criteria of each check.

## Checks

| `CHECK` | Question | Method |
|---|---|---|
| `proofs` | Does the block follow its rules for every input? | Jasper searches all input sequences, without a limit on their length |
| `xprop` | Can a register without a reset value affect control logic or an output? | Such registers start as X. The tool follows the X |
| `copies` | Same question as `xprop` | Two copies of the block start with different register values and receive the same inputs. If their outputs are always equal, nothing depends on the start value. Can finish where `xprop` does not |
| `conn` | Do the wires between blocks connect the right pins? | Each row of `conn.csv` is proven |
| `lint` | Does the RTL contain suspicious code? | Report for manual review |

`make coverage` shows which parts of the RTL the proofs check. An item, such as a branch or a bit of
a register, counts if inputs can reach it and a proven rule depends on it. `cov_holes.txt` lists the
open items. Code that no input can reach is left out of the numbers and listed in
`cov_deadcode.txt`.

## Check the result

Each run prints a summary:

```
skid_buffer   32 rules, 0 not proven
```

`out/default/formal/<target>/proofs/status.txt` lists one result per rule:

```
<embedded>::SkidBufferView.u_fv.assert_skid_buffer_messages_in_order assert proven
<embedded>::SkidBufferView.u_fv.assert_skid_buffer_messages_in_order:precondition1 cover covered
<embedded>::SkidBufferView.u_fv.cover_skid_buffer_stored_message_sent cover covered
```

| Result | Meaning | Pass |
|---|---|---|
| `proven` | The assert holds for all inputs, with no limit on time | Yes |
| `covered` | The tool found a trace that reaches the cover | Yes |
| `cex` | Counterexample, a trace that violates the assert | No |
| `unreachable` | No input reaches the cover | No |
| `undetermined` | Time limit reached without an answer | No |
| `skew_only` | Cover that needs a late synchronizer, listed in `skew_covers.txt` | Yes, in a coverage run |
| `elsewhere` | Rule that another target proves, named in the same line | Not counted |

Jasper adds `:precondition1` to each assert with an implication. In `a |-> b` it is the cover of
`a`. If it is `unreachable`, the assert is vacuous, as `a` never occurs and `b` is never checked.
Common causes are an assumption that is too strong and an error in `a`.

| Result | Next step |
|---|---|
| `cex` | [Debugging a counterexample](#debugging-a-counterexample) |
| `undetermined` | [A proof that does not finish](#a-proof-that-does-not-finish) |
| `unreachable` | Check the assumptions of the target, then the condition of the rule |

## Debugging a counterexample

In this example the skid buffer has an RTL error that overwrites the stored message.

```
skid_buffer   32 rules, 2 not proven  FAILED

FAILED  assert_skid_buffer_messages_in_order         cex
FAILED  assert_ready_valid_bits_stable_until_ready   cex
```

1. **Read the rule.** Search for its name in `formal/`. The comment above it states the
   requirement. If several rules fail, start with the shortest trace. `jg.log` gives the
   lengths:

   ```
   A counterexample (cex) with 4 cycles was found for the property
   "SkidBufferView.u_fv.assert_skid_buffer_messages_in_order" in 0.04 s.
   ```

2. **Open the trace.** `make debug` loads the target in Jasper without running the proofs:

   ```
   make debug TARGET=skid_buffer
   ```

   In the Jasper console:

   ```tcl
   set p <embedded>::SkidBufferView.u_fv.assert_skid_buffer_messages_in_order
   prove -property $p
   visualize -violation -property $p
   ```

3. **Follow the signals back** from the last cycle, starting with the signals of the rule.
   Here `out_bits` differs from `expected_bits`. `out_bits` comes from `dataReg`, which was
   written a second time while the first message was still stored.
4. **Compare the trace with the specification** and correct the side that differs:

   | Cause | Correction |
   |---|---|
   | The RTL violates the specification | Change the RTL, see [Change a block](#change-a-block) |
   | The rule is stricter than the specification | Change the rule and cite the passage in its comment |
   | The inputs cannot occur in the system | Add an assumption, see below |

5. **Rerun the target**, `make formal TARGET=skid_buffer`.

> [!WARNING]
> An assumption removes inputs from the proof. Add one only if the specification or a proven
> rule of the neighboring block guarantees it, and list it in `requirements/assumes.yaml`.

## A proof that does not finish

`undetermined` means that the time limit was reached. Try these steps in order:

1. **Rerun the target alone** with more jobs: `make formal TARGET=mbtrain JOBS=16`.
2. **Find the registers that the rule depends on** in `make debug`. Wide counters, memories
   and queues are the usual cause.
3. **Add a helper fact** that ties a register of the RTL to a register of the checker. Prove
   it first, then use it with `-with_proven`. Example from
   `rdi/rdi_fdi_handshakes/prove.tcl`, a timeout counter with 24 bits:

   ```tcl
   assert -name h_owed {@(posedge clk) disable iff (rst) reqT.waitingOnPeer |->
     reqT.timedOut_cycles == u_fv.u_reqt.g_timeout.owed}
   prove -property <embedded>::h_owed -time_limit 10m
   prove -property [get_property_list -include {type {assert cover}}] \
     -with_proven -time_limit 30m
   ```

   Jasper uses only proven facts here. A helper fact is never just assumed. Longer
   helpers are written in SystemVerilog, in an `*_inv.sv` file.
4. **Raise the time limit** in `prove.tcl`.

A cover that is far from reset can be `undetermined` as well. Split it into steps, each
searched from the end of the previous one with `prove -from`.
`regs/d2d_adapter_regs/prove_far.tcl` is an example.

## Add a rule

1. **Write the assert** in the `*_fv.sv` file of the target, with a comment that states the
   requirement:

   ```systemverilog
   // An empty buffer has no stall to pass on
   assert_skid_buffer_ready_when_empty: assert property (message_count == '0 |-> in_ready);
   ```

   - Write the rule from the specification, not from the RTL.
   - Use the pins of the block. Internal signals belong in helper facts.
   - The checker's own state, such as `message_count`, is counted from the pins.
   - Take values that depend on the build from `verif_cfg_pkg`, such as `DATA_W`.

2. **Add a cover** for each situation that the rule must include and that its precondition
   does not show:

   ```systemverilog
   cover_skid_buffer_buffer_drained: cover property (message_count != '0 ##1 message_count == '0);
   ```

3. **Run the target:** `make formal TARGET=skid_buffer`.
4. **Confirm that the rule detects an error.** Change the RTL temporarily, rerun, and check
   that the new rule is `cex`. For example, in `SkidBuffer.scala` move the write of `dataReg`
   out of `when(bypassReg)`, and `assert_skid_buffer_messages_in_order` fails. Undo the change.
5. **Add the rule to `requirements/`**, see
   [Add a requirement](../README.md#add-a-requirement).

## Rules between two blocks

A file in `interfaces/` contains the rules of one interface. A parameter selects whether the
rules are proven or assumed:

```systemverilog
if (SENDER_IS_DUT) begin : g_sender
  assert_ready_valid_valid_held_until_ready: assert property (
      p_valid_held_until_ready
  );
end else begin : g_consumer
  assume_ready_valid_valid_held_until_ready: assume property (
      p_valid_held_until_ready
  );
end
```

The target of the sender proves them:

```systemverilog
ready_valid_hold_props #(.SENDER_IS_DUT(1'b1), .WIDTH(DATA_W)) u_out_hold (
  .clk, .rst, .valid(out_valid), .ready(out_ready), .bits(out_bits));
```

The target of the receiver uses the same file with `SENDER_IS_DUT` 0 and assumes them. Each
assumption about a neighboring block is therefore a proven rule of that block.

Assumptions about the remote die, the PHY and software have no such proof.
`requirements/assumes.yaml` lists them with their source.

## Add a target

1. **Write the wrapper** in `chisel/wrappers/`. It is a `RawModule` that instantiates the
   block and connects its pins, with the clocks and resets as inputs:

   ```scala
   class SkidBufferView(dataWidth: Int) extends RawModule {
     override def desiredName = "SkidBufferView"
     val clk = IO(Input(Clock()))
     val rst = IO(Input(Bool()))
     val in_valid = IO(Input(Bool()))
     ...
     val buf = withClockAndReset(clk, rst.asAsyncReset) {
       Module(new SkidBuffer(dataWidth))
     }
     buf.io.in.valid := in_valid
     ...
   }
   ```

2. **Register the target** in `chisel/Targets.scala`, in the map `all` and as a function.
   `params` become constants in `verif_cfg_pkg`, so that the checker follows the build
   settings:

   ```scala
   "skid_buffer" -> skidBuffer,

   private def skidBuffer = {
     Target(
       gen = () => new wrappers.SkidBufferView(sb.sbNodeMsgWidth),
       top = "SkidBufferView",
       clocks = Seq("clk"),
       resets = Seq("rst"),
       params = Seq("DATA_W" -> sb.sbNodeMsgWidth)
     )
   }
   ```

3. **Add the name** to `targets.txt`.
4. **Write the checker** `formal/<layer>/<target>/<Block>_fv.sv` and bind it to the wrapper.
   The instance name is always `u_fv`:

   ```systemverilog
   module skid_buffer_fv
     import verif_cfg_pkg::*;
   (
     input logic clk,
     input logic rst,
     input logic in_valid,
     ...
   );
     default clocking cb @(posedge clk); endclocking
     default disable iff (rst);
     ...
   endmodule

   bind SkidBufferView skid_buffer_fv u_fv (.*);
   ```

5. **List the files** in `sva.f`, with paths relative to `formal/`:

   ```
   interfaces/ready_valid_hold_props.sv
   sideband/skid_buffer/skid_buffer_fv.sv
   ```

6. **Run and test the rules**, as in steps 3 to 5 of [Add a rule](#add-a-rule).
7. **Measure the coverage** with `make coverage TARGET=<name>`. Add rules for the open items in
   `cov_holes.txt`.

Without a `prove.tcl` the flow proves all rules in one step.
[Files of a target](#files-of-a-target) lists the optional files.

## Change a block

1. **Write the rule** for the new behavior and confirm that it fails on the old RTL.
2. **Change the RTL.**
3. **Run the target**, and every target that uses the same files in `interfaces/`.
   `make regress` finds these targets automatically.

## Exclude a coverage item

Close an open item in `cov_holes.txt` with a new rule. Exclude it only with a proof that no input
reaches it or that nothing reads it. Exclusions are in `cov_waivers.tcl` of the target.

No input reaches the item:

```tcl
cov_waive Unreachable toggle MainbandClockWaveform \
  {"dut\.(idleGroupsBefore_[1-4]\[8\]|_GEN_[123]2\[11\])"} \
  "Top bit of a count held at 128, can't be reached"
```

Nothing reads the signal. Jasper proves this in the same run:

```tcl
cov_waive_no_reader toggle SettledLevel {"dut\.stallBlock\.io_settled} \
  "A flag its parent never reads"
```

| Argument | Contents |
|---|---|
| `Unreachable` | Status that Jasper reported for the item. Only for `cov_waive` |
| `toggle` | Type of the item, one of `statement`, `branch`, `expression`, `toggle` and `fsm` |
| `MainbandClockWaveform` | Module, as a regular expression |
| `{...}` | Name or text of the item, as a regular expression |
| `"..."` | Reason |

The run fails if an exclusion matches no item, or if a signal of `cov_waive_no_reader` has a
reader. If a reason names a rule, that rule has to be proven in the last run of each target that
has it. The targets in `cov_needs.txt` therefore run first with `make formal`, and `make coverage`
names those without a result.

## Files of a target

Only `sva.f` is required.

| File | Contents |
|---|---|
| `sva.f` | List of the checker files |
| `prove.tcl` | Order of the proofs, helper facts first |
| `setup.tcl` | Clocks and resets that differ from the default. `free_reset` allows a reset at any time. `cov_time` sets the time limit for coverage |
| `blackbox.txt` | Modules left out because another target checks them |
| `elab_args.txt` | Limits for large memories and multipliers |
| `parts.txt` | Splits a long proof into parts, one name per line. Each part runs in a Jasper session of its own at the same time as the others, and `prove.tcl` finds its name in `$session`. A rule that another part proves is entered in `elsewhere`. The flow joins the results and fails if a rule is missing |

Coverage:

| File | Contents |
|---|---|
| `cov_waivers.tcl` | Excluded items, each with its reason |
| `cov_needs.txt` | Other targets that the exclusions use, one per line. `proofs` if a reason names a rule of that target, `rtl` if the target builds the parent of the block |
| `cov_exclude.txt` | Modules whose coverage is measured in another target |
| `cov_deadcode.txt` | Note on items that Jasper itself reports as dead code |
| `cov_tasks.txt` | Additional proof tasks that count for coverage |
| `cov_reach.tcl` | Narrower environment to reach deep items |
| `skew_covers.txt` | Covers that need a late synchronizer, which a coverage run leaves out |

Other checks:

| File | Check | Contents |
|---|---|---|
| `conn.csv` | `conn` | Wires to prove |
| `lint.tcl`, `lint_blackbox.txt` | `lint` | Additional setup, modules left out |
| `xprop.tcl` | `xprop` | Additional setup |
| `xprop_precond.txt`, `xprop_valid.txt` | `xprop` | Conditions under which an output counts |
| `xprop_proven.txt` | `xprop` | Outputs left out of the check, each with the assert that proves its value |
| `xprop_checks.tcl` | `xprop` | Additional checks |
| `xprop_elsewhere.txt` | `xprop` | Target whose `xprop` or `copies` check covers this one. Disables the check here, with the reason |
| `two_copies_when.txt` | `copies` | Conditions under which a register or output holds a value. Enables the check for the target |
| `two_copies_inputs.txt` | `copies` | Inputs that count only under a condition |
| `two_copies_apart.txt` | `copies` | Registers that may differ permanently |
| `two_copies_wires.txt` | `copies` | Wires that are equal whenever the registers are |
| `two_copies_given.txt` | `copies` | Facts for the first step, each with the rule that proves it |
| `sync3_glitch.txt` | All proofs | Synchronizers driven by logic instead of a register |
| `sync3_glitch_flits.txt` | All proofs | The same, for the build setting `formats` |

## Behavior of the flow

- **Strict assumptions:** some rules of `d2d_adapter` are proven only for the PHY of this
  repository, or for a remote that sends at most one packet with an unknown opcode.
  `d2d_adapter/strict.tcl` lists these assumptions. They are disabled, and only a step of
  `prove.tcl` with `strict` in its name enables them. [status.md](../../docs/verification/status.md) lists the
  results separately.
- **Targets of a build setting:** a target without RTL in the current build, such as the flit
  formats in a Raw build, is reported as skipped and passes.
- **Synchronizers:** each bit of a synchronizer can arrive one cycle late, in every target
  with more than one clock (`flow/sync3_skew_model.sv`). The rules hold for every order of
  arrival.
- **Large logic:** Jasper leaves out large memories, multipliers and `%` by a number that is
  not a power of two. The flow stops in this case. Raise the limit in `elab_args.txt` or
  name the module in `blackbox.txt`.
- **Contradictions:** the flow checks the assumptions for contradictions before the proofs.
- **Long timers:** the upper bits of the five 24 bit timers in `rdi_controller` need up to
  2^24 clocks and stay open in Jasper's coverage. `rdi/rdi_controller/replay/replay.sh`
  reaches them in VCS with the checker active. The rules that a request is served eventually
  are proven by Jasper only.
