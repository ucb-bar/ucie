# Verification status

> [!IMPORTANT]
> In simulation, two dies with this controller and the digital models of the PHY in `scala/src/phy`:
>
> - Train at 4, 8, 12, 16, 24 and 32 GT/s.
> - Pass data in both directions. All of it arrived correctly.
> - Retrain and continue with data.
> - Degrade to 8 Lanes or a lower speed if there are failures.

The known deviations of the controller need unusual timing, a faulty Link or a setting away from the
default. Limits of the PHY also apply in normal use. Both are listed under
[Known limitations](#known-limitations).

Results for the default settings (`serRatio` 32, 16 Lanes), with one clock and with separate clocks.

- [Proofs](#proofs)
- [Coverage](#coverage)
- [Clock and reset crossings](#clock-and-reset-crossings)
- [Verified configurations](#verified-configurations)
- [Analog Lanes](#analog-lanes)
- [Known limitations](#known-limitations)

## Proofs

| Layer | Targets proven |
|---|---|
| Logical PHY | 39 of 39 |
| RDI and sideband | 17 of 18 |
| D2D Adapter | 3 of 5 |
| FDI and Protocol Layer | 2 of 2 |
| Registers and resets | 6 of 6 |
| Shared modules and receive queue | 3 of 3 |

**Needs more proof time:**

| Target | Rules | Proven with any PHY | Proven only with the PHY in `scala/src/phy` | Not proven |
|---|---|---|---|---|
| `d2d_adapter`, one clock | 506 | 311 | 100 | 95 |
| `d2d_adapter_sep`, separate clocks | 506 | 235 | 83 | 188 |

`make formal` proves 344 and 212 of these rules within its time limit. The others need longer
Jasper sessions. A few rules are proven only for a remote that sends at most one undefined packet.

Six rules have a counterexample:

- Three show timeout cases listed under [Known limitations](#known-limitations).
- Three fail only with a PHY that takes RDI to Active without a request, or that stops its transmit
  clock in Active: `assert_adapter_mainband_none_after_sunk`, `assert_adapter_mainband_taken_passed`
  and `assert_adapter_state_inband_gone`.

The proof of `logphy_sideband_channel` is not finished.

**Requirements:** 452 of 461 are proven, 8 are optional behavior shown by a trace, and `RDI-XFER-03`
needs the Adapter proof. The other Adapter requirements are not included yet.

`make formal CHECK=xprop` passes for 57 of 73 targets. 15 others are covered by the check named in
their `xprop_elsewhere.txt`. `sideband_interface_node` passes `CHECK=copies` instead.

`make requirements` fails at the moment, because the proofs of `d2d_adapter`, `d2d_adapter_sep` and
`logphy_sideband_channel` are not finished.

## Coverage

UVM coverage in percent, with VCS and 20 seeds, after exclusions:

| Testbench | Lines | Conditions | Toggles | FSM | Branches | Functional |
|---|---|---|---|---|---|---|
| `d2d_adapter` | 97.9 | 94.5 | 86.7 | 98.7 | 93.4 | 97.1 |
| `d2d_adapter`, `no_regs` | 96.7 | 93.6 | 83.8 | 98.7 | 89.6 | 98.0 |
| `d2d_adapter`, `single_clock` | 96.2 | 90.1 | 83.0 | 64.3 | 89.1 | 96.5 |
| `rdi_controller` | 100 | 99.5 | 99.7 | 100 | 100 | 100 |
| `protocol_layer` | 100 | 90.1 | 95.9 | None | 100 | 92.0 |
| `logical_phy` | 99.7 | 99.7 | 83.0 | 58.2 | 97.1 | 70.9 |
| `two_die` | Not measured yet | | | | | |

- **Open:** sorting the uncovered items of the Adapter and of `logical_phy`.
- **`logical_phy`:** 3 seeds, without exclusions.
- **FSM of `logical_phy`:** VCS scores transitions, not states. All states are covered except L1/L2,
  which is not supported. Of the 212 open transitions:
  - 131 are values of the grant mask in `ResetRRArbiter`, which VCS takes for an FSM.
  - 66 are in the RDI state machines and proven unreachable in `rdi_controller`.
  - 2 belong to L1/L2.
  - 13 still have to be checked.
- **Formal:** most targets measured, many with open items.
- **Exclusions:** each has a reason and a proof, in `cov_waivers.tcl` or `exclusions/`.
- **`protocol_layer`:** code coverage is without the register path over FDI, which is not connected.

## Clock and reset crossings

- **Clock crossings:** every one has a synchronizer.
- **Reset crossings:** the timing analysis of the chip has to enable preset and clear arcs, in
  PrimeTime with `timing_enable_preset_clear_arcs`.

## Verified configurations

| Setting | Proofs | UVM |
|---|---|---|
| Defaults | See above | See above |
| One of `serRatio=16`, `serRatio=8`, `serRatio=64 bytes=128`, `lanes=8`, `ncWidth=8`, `ncWidth=16` | Single blocks | Adapter, RDI controller and Protocol Layer |

## Analog Lanes

`two_die` with the AMS models of `verilog/models/eye` trains at 16 and 32 GT/s, and all data arrives
correctly, with a free-running clock.

The gated clock is tested with the digital PHY models only. It works up to 16 GT/s, where fewer clock
phases pass than with a continuous clock. At 24 and 32 GT/s the Link falls back to 16 GT/s.

## Known limitations

Not supported:

| Feature | Behavior |
|---|---|
| L1 and L2 | Answered with PMNAK |
| Retimer as the remote | Link does not come up |
| Register access from the Protocol Layer over FDI | Not connected |
| 48 and 64 GT/s | Not built |
| {ErrMsg} | Not sent. Errors are reported by interrupt |

Deviations from the specification. [limits.md](limits.md#known-deviations-of-the-design) describes
how the testbenches treat them:

| Case | Effect |
|---|---|
| **Burst mode tests, selected only by software** | |
| Burst ends inside a word, and the idle time is too short to fill it | Test is refused and times out |
| Bursts of 8 UI, and a gated clock that stops after 16 UI | Good test can fail. The full postamble avoids it |
| 16 iterations in a row with an Idle Count of 1 to 3 UI | Good Lane fails, unless one burst holds all 16 |
| **Training** | |
| Remote is reset while it sends a training pattern | Training can start one pattern early, about 120 ns |
| Remote sends a request or register access between {SBINIT Out of Reset} and the end of SBINIT | Message is lost and flagged. Training ends in a timeout or LinkError. In simulation the Link comes up again |
| Error threshold above 0, and a start of Valid too noisy to be found | Passes with up to twice the threshold, four times for a single Lane. The default is 0 |
| Valid is lost after the first words of a pattern, and the sender runs past its count | Test can pass on the part after the loss |
| **LinkReset and Disabled** | |
| Remote requests one while FDI is in Reset or Retrain | Its last words can be lost. With separate clocks a word can be corrupted, and the receive queue can repeat up to 63 old words. Training and a Link that stays Active are not affected |
| Remote requests one during a training | Answered once RDI is in Active. After 8 ms the remote may go to LinkError |
| Remote requests one just before the parameter exchange times out | Timeout is not reported. The Link goes down as requested |
| Protocol Layer requests LinkReset after both dies agreed on Disabled | Request is still sent. Both dies end in Disabled |
| **Retrain and LinkError** | |
| Remote requests L1 or L2 in the last clock of a Retrain | PMNAK follows within 2 us and not at once |
| RDI retrains when only one die has entered Active, and the remote sends without a new request | Word can be lost without an error. This controller always sends the request |
| RDI goes to LinkError during a stall, with separate clocks | Waiting word can stay on RDI for one more clock. It is not sent |
| Protocol Layer keeps a word on offer during all of LinkError, with separate clocks | FDI stays in LinkError until a reset. This Protocol Layer ends its offer |
| PHY lowers `pl_inband_pres` but stays in Active for more than 8 ms with an open Adapter request | Timeout may not be reported, or `Header Log 2` names the wrong request |
| Bit error inside the chip in the header of a sideband packet on FDI or RDI | Error is reported and ends the Link, but a register can be accessed by mistake first |

Limits of the PHY in `scala/src/phy`:

- With a gated clock, it needs a postamble of 127 UI from the remote. The specification requires 16.
- At 24 and 32 GT/s, it needs a continuous clock. With a gated clock the Link runs at 16 GT/s.
- It stops a continuous clock for up to 84 ns when the training moves the clock phase.

See [assumptions.md](../assumptions.md).
