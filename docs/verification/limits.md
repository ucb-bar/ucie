# Limits of the checkers

What the testbenches in `verif/uvm/` do not check, or check only in part.
[spec_interpretations.md](spec_interpretations.md) lists the interpretations of the specification.

- [Time limits](#time-limits)
- [Known deviations of the design](#known-deviations-of-the-design)
- [Logical PHY](#logical-phy)
- [D2D Adapter and registers](#d2d-adapter-and-registers)
- [RDI controller](#rdi-controller)
- [Protocol Layer](#protocol-layer)
- [Two dies](#two-dies)
- [Coverage](#coverage)

## Time limits

The specification requires many reactions without a time. The checker then has its own limit, with
the reason in the comment above it:

```systemverilog
// The spec defines no time limit. The PHY can complete the request without
// any other component
localparam realtime LONGEST_LOCAL_ANSWER = 5us;
```

Three limits follow the pipeline of this design and change with it:

| Limit | File |
|---|---|
| Last {SBINIT Out of Reset} after the one of the remote was detected | `start_pattern_checker.svh` in `logical_phy` |
| Last word with a clock at the entry to PHYRETRAIN, after a free-running clock | `held_clock_checker.svh` in `logical_phy` |
| FDI leaves Active after RDI, 600 control clocks for the receive gate at `serRatio` 32 | `adapter_env_config.svh` in `d2d_adapter` |

## Known deviations of the design

[status.md](status.md#known-limitations) describes each deviation. The testbenches report these
separately from passes and failures:

| Deviation | Reported as | Shown by |
|---|---|---|
| Training starts on two start patterns with a cut pattern or packet between them | `defined_start_reqs` | `odd_pattern_test` |
| Requests and register accesses of the remote are lost between {SBINIT Out of Reset} and MBINIT. Write data can be taken for a message of SBINIT | `defined_reqs` | `remote_asks_early_test`, `early_done_data_test` |
| Test passes although the first words of its pattern were lost | Known limitation of the run | `few_words_ahead_test` |
| Late response to LinkReset or Disabled if the training takes more than 8 ms | `sideband_link_response_in_time` | `adapter_long_training_test` |
| PMNAK for an L1 or L2 request in the last clock of Retrain comes within 2 us, as in Active, and not at once | Known limitation of the run, `late_refusal_after_retrain` | `adapter_refusal_moment_test` |

Not tested, or the effect is not checked:

- Bursts that end within a word with an idle time too short to fill it.
- Lost words after a response to LinkReset or Disabled while FDI is in Reset or Retrain, and
  after a Retrain that the remote leaves without a new request for Active.
- The one clock in which a word stays on RDI in LinkError.

## Logical PHY

### Partly checked

| Case | How it is checked |
|---|---|
| Test above its threshold may pass if the missing UI can still be in the PHY, up to `PHY_WORDS` words | One word more has to fail, `too_many_words_test` |
| Test above a threshold other than 0 may pass, as the idle time after a pattern counts as 4 wrong UI for each 8 | The result with this count |
| Test above its threshold may pass if its start was missed and the pattern continues past its count | `pattern_ahead_test` and `few_words_ahead_test` with a free-running clock, otherwise not checked |
| Test within its threshold may fail if Valid is wrong in the first burst. One wrong UI is enough with `serRatio` 8 | Test above the threshold has to fail |
| Good test may fail if stored words of the previous pattern arrive first | `noisy_all_out_test`, without stored words |
| Result requested before the end of the pattern | Too many wrong UI have to fail |
| Lane IDs of the first test in REVERSALMB, if Valid was high in front of them | The second test and REPAIRMB |
| Last frame of a burst, if the PHY finds its end on the received Valid | Not checked, only counted as `message_not_checked` |
| Corrupted message in SBINIT before the first local message | From the detection on, the proof of `sb_init` |
| One invalid message for each corrupted one while the remote enters ACTIVE | `message_is_received` for all others |
| Message that a Domain Reset cuts off while the wire is busy | `forwarded_packet_arrives` in all other cases |
| {LinkMgmt.RDI.Req.Active} missing in LINKINIT, if requested in the last 1 us | `assert_rdi_ctrl_entry_req_prompt` in `rdi_controller` |
| Start request of a test that software aborts, which may still be sent | `tuner_sees_result` from the next step on |
| Request of the Adapter whose completion is lost | `assert_mailbox_request_ends_in_time` in `d2d_adapter` |
| Pass bit of each Lane in the test result for software, `passVec` | Proof of `trainer`, and `conn.csv` for the wires to the pins |

### Not tested

| Case | Covered by |
|---|---|
| Good pattern directly after the result of another test | Proof of `pattern_reader` |
| LinkReset or Disabled of the remote in the clock before RESET | `rdi_controller` |
| Exit of the Adapter to LinkReset or Disabled in the first clock of SBINIT | `assert_link_training_full_width_at_training_start` |
| Start while a link that is down trains | `assert_link_control_start_held_until_training`, `assert_adapter_regs_start_ignored_while_link_trains` |
| Management and priority packets with valid content | `unknown_opcode_test`, headers only |
| Reserved, priority and management opcodes from the Adapter | `assert_sideband_bus_opcode_supported` in the Adapter |

Not covered elsewhere:

- Both dies retry at exactly the same times. See [Failed trainings](../software.md#failed-trainings).
- Out-of-place {MBTRAIN.RXDESKEW EQ Preset req} and its response.
- {SBINIT done} messages with srcid 001b or 011b, which the design accepts.
- Undefined Clock Phase or Data Pattern of the remote.
- Link limited to 4 GT/s, initialization control 011b and 100b.
- Aggregate comparison and threshold bits 15 to 12 in local tests.
- Data of the remote directly at the start of Active.

## D2D Adapter and registers

### Partly checked

| Case | How it is checked |
|---|---|
| `pl_error` without a word in the clock in which the FDI receiver opens | The scoreboard at all other times |
| Last words before the remote's response to LinkReset or Disabled | The scoreboard until the response starts to cross the clocks |
| RDI changes state once between an error and `lp_linkerror` | Parameter exchange and state order |
| Request of the remote that is open when the link goes down | Not checked. It gets no response and may still take effect |
| Response that waited for the sideband as RDI left Active, one for each fall of RDI | `exit_priority_no_answer_without_link` for all others |
| Response in the clocks in which its timeout ends | Not checked. It may be used or discarded |
| Event and register write, or two writes, in the same clock | Not checked. Either order is permitted |
| Writes to `ADAPTER_TIMING` or the error threshold during traffic | The lower of both values until the write has ended |
| Number of timeouts in a row after a canceled access, a UR or a new link | Timeouts in a row without these |
| Fifth register request without a response | The first four |
| Response without a request, or an undefined opcode, in the log | The end of the link |
| Register request in the queue, or its mailbox trigger, while software resets the link | `mailbox_request_held_in_error` for all other requests. No injected fault tests this exception |
| Completion up to 4 clocks before a reset of the controller | Its own result or UR |
| Undefined packet while `lp_linkerror` is high | `assert_d2d_adapter_odd_linkerror`, `assert_d2d_adapter_undefined_linkerror` |
| Stall handshake in `adapter_broken_stall_test`, in the 8 ns after the test broke the handshake on purpose | Not checked. All rules apply again afterwards |
| Target speed or width with a reserved code | Only that it reads as written |
| Clock mode and phase of an earlier training on the PHY pins | The status bits |
| End of a mailbox access without a link or without a credit | Proof of `d2d_adapter` |
| Order of two errors in the same clock | At least one log has to name the error |
| Response to an Active request that was not sent yet | Not checked. A compliant remote sends none |
| Choice between the two error thresholds of the PHY | `logical_phy` |
| `pl_error` in Raw Format in the error log | Not checked. The number is reported |

### Not tested

- A remote that sends words of another size than `bytes` in Raw Format.
- A stop of `txDivClk` for more than 1000 control clocks during an exit.

To stress the Adapter, the PHY model starts a training too early in 40 percent of the visits to
LinkReset or Disabled, before RDI is in Reset. `EARLY_TRAINING_PERCENT` in `adapter_base_test.svh`
sets the share.

### Waits without an end

The design waits forever in these cases, and no checker reports it:

| Wait | Condition |
|---|---|
| Message, response or credit of the remote | `ADAPTER_TIMING` is 0, which switches the timeout off |
| End of the parameter exchange | The remote repeats {AdvCap.Adapter.Stall}, which restarts the timeout |
| FDI leaves Active | The PHY stops `txDivClk` for good, see [assumptions.md](../assumptions.md) |
| Register request or completion to the remote | The remote sends messages without a pause. One open request at a time can't cause this |

## RDI controller

| Case | How it is checked |
|---|---|
| Second {LinkMgmt.RDI.Req.Active} while one is open | Not checked. It may be accepted or discarded |
| LinkReset or Disabled without a response while the link is down | The same rule while the link is up |
| `rxHold` without `rxDrop` in the first clock of a LinkError during a stall | `rxDrop` one clock later |
| Words and `pl_error`, which are not part of the block | `logical_phy` and `d2d_adapter` |

## Protocol Layer

| Case | How it is checked |
|---|---|
| Level whose cause ends before the reaction | Not checked, only counted for each rule |
| Fall of `pl_wake_ack`, as `lp_wake_req` stays high | The order of the rising edges |
| Word in transmission at the end of a run | The number of matched words is reported |
| Register requests of the Protocol Layer | Not checked. The design has no port that starts one |
| Clearing of the stored protocol when `pl_inband_pres` falls | Proof of `protocol_layer` |
| Formats 2 to 6 | Proofs of the parts |

## Two dies

For all runs of `two_die`:

- **Same design on both dies:** a deviation that no checker knows can cancel itself out.
- **Ideal PHY:** it has no analog effects, so a pass says nothing about the margin of a real Link.
- **Shortened times:** LinkError lasts 10 us instead of 16 ms, and RESET 1 us instead of 4 ms.
  Some tests shorten the 8 ms of a training step. Software writes these values to the registers.
- **Credits of the TileLink engine:** software turns them off and on after each reset of both
  controllers. The rows `none_4g_credit_loss*` omit this step.
- **Rows `none_4g_credit_restart` and `none_4g_credit_restart_g`** end as failed, as no rule checks
  the restarted credits yet. All data they send arrives correctly.
- **Row `chisel_32g_skew`** checks the range of passing clock phases after the deskew only.
- **Clock model `main_clk_sel_core`** warns when the main clock changes from 16 to 8 GHz as the
  link leaves 32 GT/s. Whether the dividers of the real PHY then count correctly is not checked.

### Partly checked or not tested

| Case | How it is checked |
|---|---|
| Idle Count of 1 to 3 UI in random bursts of MBINIT.REPAIRMB, unless a burst has 256 UI | The rows `none_4g_run_idle_*` with fixed values. `+KNOWS_SHORT_IDLE=0` removes the restriction |
| End of the pattern in MBINIT.REPAIRVAL, if noise on the undriven Valid restarts the wait of the ideal PHY | Not checked. The run ends as "not judged" |
| {end req} of MBTRAIN.REPAIR after every width was ruled out | `logical_phy` and the formal proof. Here the remote enters TRAINERROR first |
| Degrade response during TRAINERROR | Not checked, only counted |
| Result of a test read before its trigger | Not checked. This is an error of software |
| Another voltage swing, clock phase or module number of the remote | Not checked |
| Priority packets, other sideband extensions and undefined message codes to the PHY | Not checked |

### Data that may be lost

All other data has to arrive. Retrain, LinkReset and Disabled first stop the data with a stall and
lose nothing.

| Event | Data | Reason |
|---|---|---|
| LinkError | Words in flight and in the receive queue of the chip | LinkError has no stall |
| Valid framing error | Words from the error to the Retrain | Reported with `pl_error` |
| Software resets a controller | Words in flight | Action of software |
| Extra clock cycle with a gated clock | Words after it, with `pl_error` | Limit of the PHY |
| Credits lost in the TileLink engine | Requests without a credit | Limit of the TileLink engine |

### Names of the known limitations

A row with `+known_limit=<name>` is reported in its own column and never as passed. It fails on any
other error, or if the limit no longer shows.

| Name | Description |
|---|---|
| `clock_stops_for_phase_write` | A free-running clock stops for up to 84 ns while the PHY moves its phase. 4.5.3.3.1 requires a running clock |
| `clock_cut_not_checked` | The clock ends directly after the last burst. No rule checks it |
| `clock_detector_accepts_missing_edges` | The clock detector of the PHY counts an iteration of MBINIT.REPAIRCLK although edges are missing |
| `clock_detector_misses_first_pattern` | The same detector misses the first iteration, so exactly 16 correct ones do not suffice |
| `one_burst_in_32_ui`, `whole_groups_only` | A test in Burst mode needs bursts that fill groups of 32 UI. Only software selects this mode |
| `reader_needs_whole_words` | A count of iterations in a row needs bursts of whole words |
| `short_idle_ends_iterations_in_a_row` | An Idle Count of 1 to 3 UI ends the count of 16 iterations if no burst has 256 UI |
| `request_taken_back` | Software clears a request before the PHY has taken it |
| `phy_rx_01_extra_clock_edges` | More than 16 clock edges precede a burst, and the PHY receives them as data |
| `phy_rx_01_postamble` | The remote stops its clock after 16 UI, and the PHY holds back the last word |
| `phy_rx_04_clock_delay` | With a gated clock the PHY loses the first UI at some phases, as its clock path is 89 ps longer than its data path. Fewer clock phases pass at 16 GT/s. At 24 and 32 GT/s the link trains at 16 GT/s |
| `phy_rx_07_track_level` | Track has the wrong level at the phase that software selects |
| `phy_outside_contract` | A PHY that adds UI while the clock runs |
| `tilelink_engine_loses_credits` | The TileLink engine loses credits when the link goes down |
| `link_reset_asked_after_disabled` | The Adapter passes on a LinkReset request of its Protocol Layer after it has answered Disable, until FDI shows Disabled. Both dies end in Disabled. Reported in every run that shows it, without `+known_limit` |
| `broken_on_purpose` | The run breaks a rule and has to end in the errors that it names |

## Coverage

- `make coverage` supports VCS only.
- Items that VCS does not measure never count as covered, such as conditions with more than 1024
  cases in the scramblers.
- Every exclusion names the proof that the item is unreachable.
- A register without a reset that loads only one value toggles at most once. These toggles stay
  open.
