# Controller Design Assumptions

What the controller needs beyond the rules of the UCIe 3.0 specification. The proofs take each
point as given, and `verif/requirements/assumes.yaml` names the assumptions in the checkers.

- [Clocks](#clocks)
- [PHY](#phy)
- [RDI and FDI](#rdi-and-fdi)
- [Remote die](#remote-die)
- [Software](#software)
- [Synthesis and timing](#synthesis-and-timing)

## Clocks

| Assumption | Reason | If it isn't met |
|---|---|---|
| Control clock runs at 800 MHz | Bit clock of the sideband, and base of all times | A slower clock makes every time longer. Timers in registers can be adapted. The 1 µs before a PMNAK is constant, so below 724 MHz the answer exceeds the permitted 2 µs |
| `txDivClk` and `rxDivClk` run at the data rate divided by the serializer ratio | The PHY divides them | Other rates work as long as timing is closed for them |
| Word clocks are unrelated to the control clock | Default with separate clocks | No effect. Each crossing has a synchronizer, a Gray coded queue or a handshake |
| A gated clock stops only after whole groups of 8 UI | 5.11 | The Receiver loses its position in a word |

With a single clock, FDI, RDI and the sideband run on the control clock, which limits the word rate.

## PHY

"This PHY" is the one in `scala/src/phy`.

### Transmit

| Need | Reason | This PHY |
|---|---|---|
| Takes a word on every edge of `txDivClk` | The controller always sends one, also the pattern of a stopped clock | Yes |
| Sends a word at most `txWordsInPhy` edges after taking it. Build setting and register `PHY_WORDS` | The drivers are disabled then | 3.5 or 4.5 edges, depending on the clock edge that it uses. Set to 5 |
| `txDivClk` runs from MBTRAIN to LINKINIT, with an edge at least every 7 control clocks | Training requests cross to this clock | Yes |
| `txDivClk` runs in Active, in LinkError and during a stall, and always comes back in Retrain | 10.1.3. FDI leaves Active only once `pl_trdy` is low on this clock | Yes. Stops in Retrain while the rate or the phase changes |
| Clock Lane keeps its position relative to Data and Valid when the phase changes | Clock pattern and first Valid word leave in the same cycle, and a later shift can't be corrected | With a gated clock only if software selects the clock gate edge for each phase, see [step 11](phytest_bringup.md#step-11-the-gated-forwarded-clock) |
| Phase between clock and Data is the same after each power-up and rate change | A stored phase has to stay valid | No. The dividers of the main clock have no reset, so with a gated clock software repeats the sweep |
| Mainband path is slower than the sideband path by less than one sideband message, 80 ns. Includes a queue between the controller and the PHY | The remote acts on a complete message, and what it announces has to be on the wires by then | 6.9 ns at 4 GT/s in the behavioral model |

### Receive

| Need | Reason | This PHY |
|---|---|---|
| With a gated clock, delivers the last word of a burst before the remote's clock stops, 16 UI after the burst (32 at quarter rate) | 4.1.3. No later clock edge could deliver it | No. Needs 127 UI, and up to 64 more if `rxUiDelay` delays the Lane. A remote with a shorter postamble has to run its clock continuously. Build setting and register `rxWordsInPhy` give the words that may be missing |
| With a gated clock, samples the first UI of a burst with the first clock edge | 5.4 and 5.5. Words are counted from the first UI | No at 24 and 32 GT/s, which need a continuous clock. The behavioral model loses the first 2 or 3 UI |
| Fills a word with low UI, in whole groups of 8 | A partial group would shift the next words | Yes |
| `rxDivClk` runs whenever the remote's clock runs, with an edge at least every 7 control clocks, and at most 11, 6 or 4 edges in one control clock with `serRatio` 8, 16 or 32 | A stopped clock is recognized by missing edges | Yes |
| Rising edges of `rxDivClk` are at least as far apart as the period for which timing is closed | The verdict of a test is formed within one period | Yes, 32 UI |
| Receiver is ready 80 ns after its enable | Enabled before the message that allows the remote to start | Yes |
| Forwarded clock arrives at most 160 ns (`serRatio` 8) or 80 ns (16 and 32) after the sideband message that announces it | A detection starts after waiting three messages for a running clock | Yes |
| Sideband clock has no pause of 8 UI or more within a word, and at least 24 UI low between words | The gap marks the start of a word | Yes |
| Bit *i* of all Data Lanes, Valid and Track in one cycle is the same UI | The start of a burst is found on Valid and applied to all Lanes | Yes |

With flit formats and separate clocks, a flit may have gaps of any length. If the receive gate
closes within a flit, the rest has to arrive within the timeout for sideband messages. Otherwise
the Link goes to Retrain, or to LinkError without Retry. Two more needs apply:

| Need | Reason | This PHY |
|---|---|---|
| `rxDivClk` is at most 4 edges ahead of `txDivClk`, with at most 8 edges in one control clock | Received Acks and Naks wait for `txDivClk` in a queue of 16 entries. A lost one is an Uncorrectable Internal Error | Yes, with one reference clock on both dies |
| Within a flit, `rxDivClk` has an edge at least every 16, 6 or 2 control clocks with `serRatio` 32, 16 or 8 | The rest of the flit can count as lost, which leads to Retrain, or to LinkError without Retry. `serRatio` 8 at 4 GT/s limits the control clock to 1 GHz | Yes |

### Clocks and rates

| Need | Reason | This PHY |
|---|---|---|
| `freqAck` rises after each `freqReq` once `pllLock` is valid for the new rate, also without a lock, and falls after the request | Without a lock, training falls back to a lower rate | Yes |
| Receive clock changes to the local clock and back only on request, and the acknowledge tells which one is active. A running clock has its first edge within 8 control clocks after it, or 3 with `serRatio` 8 | Words received during the change are ignored | Yes |
| After a reset of the controller, neither acknowledge rises for an earlier request | It would answer a new request | Yes |
| `pllLock`, `freqAck` and `rxClkFromTxQAck` are synchronous to the control clock | The controller doesn't synchronize them | Yes, in `TileLink.scala` |
| PHY detects the REPAIRCLK pattern, with results aligned to its words | The clock Lanes don't reach the controller | Yes. A register bypasses it |
| A new clock phase doesn't stop a clock that has to run | 4.5.3.3.1 | No. The clock gate closes for up to 84 ns |

## RDI and FDI

Only relevant if the Adapter is connected to other blocks. The Physical Layer and the Protocol Layer
of this repository are proven to meet these needs.

| RDI | If it isn't met |
|---|---|
| `pl_phyinrecenter` stays high until `pl_inband_pres` has risen, and both are low once RDI leaves LinkReset, Disabled or LinkError | The Adapter takes the Link for lost, or the previous training for a new one |
| `pl_wake_ack` follows `lp_wake_req` within 3 clocks | Messages of the Adapter are delayed |
| All sideband credits return in Reset, and no request of the previous Link follows once a new training shows | An old request is applied to the new Link |
| `pl_trdy` is low from the fall of `pl_stallreq` if RDI then leaves Active for a state other than LinkError | Words can be lost |
| `pl_valid` is high only in Active | The word is lost |
| In LinkError, a request for Active counts only once the minimum time is over | RDI can leave LinkError for a withdrawn request |
| Separate clocks: after a stall, `pl_trdy` rises without waiting for `lp_irdy` if RDI stays in Active. 10.1.4 permits a PHY to wait | FDI stays stalled, without a timeout |
| Separate clocks: `txDivClk` runs while `lp_wake_req` and `pl_wake_ack` are high, as 10.1.3.1 requires of `lclk`. A stop for a new rate or clock phase ends | FDI stays in Active until the clock runs again, without a timeout |
| `ncWidth` 8 or 16: a Retrain that returns to Active lasts at least 64 / `ncWidth` + 3 clocks, which is 11 at 8 bits and 7 at 16 | An answer from before the Retrain counts for the next entry to Active, so FDI can reach Active without a new one |
| Flit formats: a Retrain that returns to Active lasts at least 6 clocks | The first words are lost. In Formats 5 and 6 a wrong flit can reach FDI |

| FDI | If it isn't met |
|---|---|
| `lp_clk_ack` follows `pl_clk_req` within 2 clocks | Messages to the Protocol Layer are delayed |
| In LinkError, the Protocol Layer stops offering words and answers `pl_stallreq` before the minimum time of 16 ms is over (10.3.3.7) | FDI stays in LinkError until a reset |
| In LinkError, the Protocol Layer holds its request for Active until `pl_state_sts` changes | FDI stays in LinkError |
| Separate clocks: `rxDivClk` has at most 8 edges in one control clock | A `pl_error` can be missed, and the proof of the Protocol Layer covers no more |
| Separate clocks: between a reset and the first Active, `rxDivClk` has more edges than its reset synchronizer has stages | An error of the first word is lost |
| Separate clocks: Reset lasts one round trip between the clocks, unless FDI left Active during a stall or through LinkError | The Protocol Layer has not finished the words of the previous Link |

With separate clocks, `pl_trdy` can be high for one clock without `lp_irdy` after a stall, as each
side counts in its own clock.

## Remote die

A remote that violates the specification takes the Link to TRAINERROR or LinkError. The
specification leaves one case open. After a Retrain the remote has to request Active again once the
local FDI has been in Active, even if its own FDI has not.

## Software

[software.md](software.md) describes the bring-up. The controller relies on these rules:

- Write the capabilities and `PHY_WORDS` before the first training.
- Read Start UCIe Link Training as 0 before setting it.
- Keep `RESET_TIMING` at 4 ms or more, `LINK_ERROR_TIMING` above 8 ms, and the training timeouts
  above 0.
- Reset the TileLink side of both dies after a LinkError or a reset of one die, as lost requests
  keep their tags.
- Write `VENDOR_ID` if the build doesn't have the vendor ID of the chip.

A receive queue outside the controller takes no words while `rxDrop` is high, and restarts with
`rxClear`. `UcieRxQueue.scala` does this for `UcieTL`.

## Synthesis and timing

- **Clear and preset pins:** static timing analysis has to include their arcs. A register of the
  control clock clears the training blocks and the sideband receiver, and the cleared value is read
  one clock later.
- **Crossings:** each needs a maximum delay, so that the bits of a Gray coded pointer, or the data
  next to a handshake, don't arrive one word apart. `set_clock_groups -asynchronous` removes this
  check. For the receive queue the maximum is one period of the faster clock.
- **Synchronizers:** place their registers together, without logic between them.
