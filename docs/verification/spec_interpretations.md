# Interpretations of the specification

How the design, proofs and testbenches read the UCIe 3.0 specification where it is ambiguous. A
block of another vendor may read it differently and fail a check. Each table is sorted by section
of the specification. [limits.md](limits.md) lists what the testbenches do not check.

- [D2D Adapter](#d2d-adapter)
- [Link training](#link-training)
- [Data to Clock tests](#data-to-clock-tests)
- [Runtime recalibration](#runtime-recalibration)
- [Forwarded clock and idle Lanes](#forwarded-clock-and-idle-lanes)
- [Sideband](#sideband)
- [Registers and mailbox](#registers-and-mailbox)
- [RDI and FDI](#rdi-and-fdi)
- [LinkReset, Disabled, Retrain and LinkError](#linkreset-disabled-retrain-and-linkerror)

## D2D Adapter

| Section | Interpretation |
|---|---|
| 3.2.1.2 | {AdvCap.Adapter} that ends in Reset before `pl_inband_pres` is high belongs to the previous link |
| 3.2.1.2 | The timer of the parameter exchange runs while RDI is in Active. Each {AdvCap.Adapter.Stall} restarts it |
| 3.2.1.2 | An exchange without a common format, or with a remote that reports a Retimer, ends in LinkError |
| 3.5 | An entry of RDI to LinkReset or Disabled appears on FDI, even if RDI has already left the state |
| 3.5 | With LinkReset and Disabled open at the same time, FDI goes to Disabled |

## Link training

| Section | Interpretation |
|---|---|
| 4.5 | Two start patterns are consecutive if nothing is between them, regardless of the time |
| 4.5 | One write of Start requests one training. If it is still set at the entry to SBINIT, it causes no second one |
| 4.5 | The 8 ms limits of LINKINIT and of the open Active request end at almost the same time. If both expired, RDI may enter LinkError although a retry is left |
| 4.5.3 | A response that arrives while the PHY still sends the request may count. The PHY may then log the real one instead, but not both |
| 4.5.3.1 | The minimum time in RESET begins with RESET or when RDI leaves LinkError, whichever is later |
| 4.5.3.1 | A packet may end in TRAINERROR or at the entry to RESET. None may begin in RESET |
| 4.5.3.1, 4.5.3.2 | The PHY may drop {Nop.Crd} from RESET or SBINIT like a vendor-defined message, because the credit counters start again |
| 4.5.3.1, 4.5.3.2 | The last phase of a message on RDI decides in which state it was handed over. A message from RESET must not appear in the next link |
| 4.5.3.2 | The 32 UI low after the second start pattern are part of the detection. A round that starts within them counts as started before it |
| 4.5.3.2 | {SBINIT Out of Reset} repeats until a complete one with a defined code, a valid route and good parity arrives. One that arrives before the first local message counts |
| 4.5.3.2 | A second {SBINIT done req} after the response gets no response. The PHY may log it once |
| 4.5.3.2 | A valid message that is not expected in SBINIT gets no response and may be logged once |
| 4.5.3.2 | LinkReset and Disabled do not interrupt SBINIT. The TRAINERROR handshake follows it. LinkError ends SBINIT |
| 4.5.3.2, 4.5.3.8 | A remote that leaves SBINIT for TRAINERROR may drop or send its queued messages. Both get the response to {SBINIT done req} |
| 4.5.3.3.6, 4.5.3.4.13 | Lane code 001b on an x8 module means all Lanes, so the Receiver takes the width of its own Transmitter |
| 4.5.3.4.12 | A {MBTRAIN.LINKSPEED done req} that crosses an {MBTRAIN.LINKSPEED error req} is abandoned in both directions |
| 4.5.3.4.12 | A request to leave LINKSPEED for REPAIR or a lower speed is only valid after an {MBTRAIN.LINKSPEED error req} of either die. Otherwise the PHY may log it once |
| 4.5.3.4.12, 4.5.3.7 | Busy of the Runtime Link Test ends in LINKSPEED or when the Retrain that uses the Start ends in ACTIVE, RESET or TRAINERROR. A training that fails before that Retrain leaves it set |
| 4.5.3.4.13 | A repair that finds no width leaves the reported width unchanged until RESET. The next training starts without it |
| 4.5.3.8 | TRAINERROR ends as soon as possible. A message that ends less than 10 ns before RESET may be lost in the Receiver |
| 4.5.3.8 | A pattern in progress at TRAINERROR may end early |
| 9.5.3.25 | A Data to Clock test that the remote starts during a pause by software is served. Whether it also ends the pause is not checked |
| 9.5.3.25 | The end request of the remote for the paused state ends the pause |
| 9.5.3.25 | A write of Resume outside a pause has no effect |

## Data to Clock tests

| Section | Interpretation |
|---|---|
| 4.4 | Aggregate comparison counts a UI once if an unmasked Lane or Valid is wrong. The remote may count Valid or not |
| 4.4 | The Lane mask applies to every comparison, including the Lane ID tests of MBINIT, but not to the clock, Track and Valid |
| 4.5.1.1 | The Transmitter rounds a Continuous Burst Count up to a complete pattern. The Receiver ignores the incomplete one |
| 4.5.1.1 | A Continuous Burst Count below one pattern selects the default length |
| 4.5.1.1 | An undefined Clock Phase or Data Pattern selects the eye center and the LFSR pattern |
| 4.5.1.1 | A test of a known length fails for any threshold if UI are missing at its start, or if the clock ends early |
| 4.5.1.1 | A pattern of 8 UI with wrong UI near its frame may fail within its threshold, but never pass above it |
| 4.5.3.3.3 | The remote may send TCKN in either phase in REPAIRCLK. In all other patterns it is the inverse of TCKP |
| 4.5.3.3.5 | {MBINIT.REVERSALMB} reports the Lanes in the wrong order as all failed |
| 7.1.2.3 | The edges in {Rx Init D to C sweep done with results} are those at the first bit of the message |

## Runtime recalibration

| Section | Interpretation |
|---|---|
| 4.6 | An adjustment request outside ACTIVE is answered with "drift not compensated", not with Stall |
| 4.6 | Track keeps the pattern while the local LTSM is in ACTIVE, also if the remote is in PHYRETRAIN |
| 4.6 | A recalibration that a Retrain interrupts before an edge was seen does not decide the next idle level of Track |
| 4.6, steps 2, 6 | {RECAL.track pattern init req} and {RECAL.track pattern done req} get a response in every state, within 8 ms |
| 4.6, step 5 | A {RECAL.track tx adjust req} needs a response only while the local LTSM is in ACTIVE |
| 4.6, step 5 | A response that was queued when {RECAL.track pattern done req} arrived may still be sent. The remote ignores it |

## Forwarded clock and idle Lanes

| Section | Interpretation |
|---|---|
| 5.11 | The clock stops only in complete groups of 8 UI. If the Idle Count is not a multiple of 8, it runs through the idle time |
| 5.11 | On a terminated Link, idle data Lanes may toggle instead of going to Hi-Z. A Lane that goes to Hi-Z holds its last bit for the postamble and is driven again 8 UI before data |

## Sideband

| Section | Interpretation |
|---|---|
| 7.1 | The 8 ms limit starts with the first phase of a request on RDI. The wait for a credit before that has the same limit |
| 7.1 | The 8 ms limit also applies to local requests for L1 and L2 |
| 7.1.1 | The low bits of the destination are reserved in a register request and are ignored |
| 7.1.2 | A receiver ignores reserved bits. An undefined value in a defined field makes the whole message invalid. It gets no response, is logged once and ends the link |
| 7.1.2.1 | A request of the Adapter with a DMS opcode is always for the local die and gets an Unsupported Request completion with the request header as data |
| 7.1.2.1 | A request of the remote with a DMS opcode goes to the Adapter unchanged. Its length is known, so this is not an error |
| 7.1.2.1 | A byte with byte enable 0 reads as any value. A 64-bit access with a register in one half only may be refused or completed |
| 7.1.2.1 | A write changes enabled bytes only, also within a field. Commands and bits that are cleared by 1 act in an enabled byte |
| 7.1.2.2 | A width code that the link does not support ends the training |
| 7.1.2.3 | {MBTRAIN.LINKSPEED exit to phy retrain} and {MBTRAIN.RXDESKEW EQ Preset} share one encoding. It decodes as the first |
| 7.1.3 | A register request of the previous link is not answered on the next one, which starts as `pl_phyinrecenter` rises |
| 7.1.3 | From the start of a training on, the remote may access registers and gets a completion within 8 ms, with RDI in Reset, LinkReset or Disabled |
| 7.1.3 | More requests than credits set the overflow bit and end the link |
| 7.1.3.1 | In the Adapter, the opcode received in a header with a control parity error decides how many words follow. These are two for an opcode with data or an undefined one, and none for the others. A gap always ends the packet |
| 7.1.3.1 | A packet with a parity error causes one report and returns one credit |
| 7.1.3.1 | A damaged packet or a request on `pl_cfg` ends in LinkError. The Protocol Layer reports a damaged header within two control clocks |
| 7.1.3.2 | In the PHY, a header with a control parity error or an undefined opcode leaves the length of the packet unknown. Packets for the Adapter may then be lost until the next RESET, and the link must end |
| 7.1.3.2 | A packet that a power loss cuts off is logged once if any bit differs from the start pattern, or if its header was complete |
| 7.1.3.2 | In TRAINERROR a packet with an invalid route does not need to cause LinkError, because the link has ended |
| 7.1.3.3 | A request counts as answered once the response has crossed the link |
| 7.1.3.3 | A second request of the remote while one is open breaks the specification. The Adapter may respond once or twice |
| 7.1.3.3 | While {LinkMgmt.RDI.Req.Active} is open, no request for LinkReset or Disabled may be sent. If the remote never responds, the link ends in LinkError |

## Registers and mailbox

| Section | Interpretation |
|---|---|
| None | A reset of the link by software may include the registers. The reset of the controller keeps them and ends an open mailbox access with UR |
| 7.1 | A completion with Stall restarts the time of a mailbox access |
| 9.5.1.4 | A write of an unsupported maximum speed or width leaves the field unchanged |
| 9.5.1.4, 3.2.1.2 | The half width of the Standard Package is bit 22 of the capability register. The text of the parameter exchange names bit 20 |
| 9.5.1.6 | HW Autonomous BW Changed is set if a Retrain ends with a lower speed or other Lanes than before, unless software requested the repair |
| 9.5.1.6, Table 9-10 bit 18 | A width change after a Lane failure in the local LINKSPEED test of the same training counts as made by the hardware, also if software named a Lane for the same Retrain. Without such a failure, a repair from PHYRETRAIN counts as requested by software |
| 9.5.1.15 | No mailbox request leaves once `lp_linkerror` is high. The access completes with UR |
| 9.5.1.16 | A mailbox access that the end of the link interrupts completes with UR and does not count as a timeout |
| 9.5.1.16 | A completion counts if it arrives completely in Active or Active.PMNAK, also after `lp_linkerror` |
| 9.5.3.4 | If software changes the severity of an error in the clock of the error, either severity may apply |
| 9.5.3.8 | Parameter Exchange Successful rises after both messages of the link have passed. It stays 0 if FDI leaves for Disabled before that |
| 9.5.3.35 | The error log names a timeout only if the state lasted for its full time limit |

## RDI and FDI

| Section | Interpretation |
|---|---|
| 10.1.1 | A Domain Reset may cut off a message. A message that ends before the reset takes effect must be complete, with correct parity |
| 10.1.3, 10.2.3, 10.3.2 | The bubble of one clock is at least one clock from the request to the response. An output is checked against the inputs of the same clock or the one before |
| 10.1.3.2 | An edge of `pl_clk_req` or `pl_stallreq` without a response of the Adapter for 8 ms ends the link in LinkError and is logged once |
| 10.1.3.2 | The PHY sends nothing on RDI while the Adapter owes `lp_clk_ack`. This time does not count in any limit |
| 10.1.3.2 | Every training raises `pl_clk_req` in Reset, LinkReset and Disabled, also one that ends at once. With a change to LinkError the request may follow the change, and its acknowledge comes before the next change of state |
| 10.1.4 | `lp_irdy` may be high after a stall without valid data. No byte is transferred |
| 10.1.6 | `pl_inband_pres` rises only as `pl_phyinrecenter` falls. A PHY that shows it earlier is not tested |
| Tables 10-1, 10-3 | A word on RDI is valid in Active and Active.PMNAK only. On FDI it follows the receiver handshake |
| Tables 10-1, 10-3 | `pl_error` without a word appears on FDI in the clock in which it appears on RDI |
| Table 10-3 | Raw Format leaves the reaction to `pl_error` to the protocol. The Protocol Layer drops the word and reports it |
| 10.2.3.1 | The Protocol Layer keeps `lp_wake_req` high once it is up. The Adapter then never stops its clocks |
| 10.2.7 | `pl_rx_active_req` and `lp_rx_active_sts` are low at each entry to LinkReset or Disabled |
| 10.2.8 | After the local response FDI may pass through Active once, if both messages for Active left before it |
| 10.3.2 | FDI may end its stall once RDI has continued or left the state. The fall of `pl_stallreq` counts |
| 10.3.3 | In Reset `lp_irdy` is low. In LinkError, and on FDI in LinkReset and Disabled, data ends except for a stall handshake. In Retrain, a word that was not taken may stay |
| 10.3.3 | A request of the Adapter to leave Active may appear one clock after the new state of RDI |
| 10.3.3.3 | A request of the remote for L1 or L2 gets PMNAK 1 us to 2 us after its arrival, counted in Active. In Retrain it gets PMNAK at once, behind at most two sideband packets that were queued before |

## LinkReset, Disabled, Retrain and LinkError

| Section | Interpretation |
|---|---|
| 10.3.3 | Words after LinkReset, Disabled or LinkError may be lost, but never arrive in the next link |
| 10.3.3.1 | A PHY may pass through Active on the way to LinkReset or Disabled. FDI does not show this Active |
| 10.3.3.1 | A request for LinkReset or Disabled that stands during a training applies once RDI is in Active. It takes RDI out of Reset only if it belongs to the current training |
| 10.3.3.1 | A request of the remote for LinkReset or Disabled replaces the open Active request, which then needs no response. RDI may pass through Active once, and continues to Retrain only with a cause |
| 10.3.3.4 | After a Retrain, the Adapter requests the lowest state that FDI was in since its last Active |
| 10.3.3.4 | If RDI ends its stall before it changes to Retrain, no word is offered in between |
| 10.3.3.4 | A Retrain may end in LinkError. A response that arrives in Retrain does not take FDI to Active |
| 10.3.3.7 | LinkError overrides every open request. No part of a request remains for the next link |
| 10.3.3.7 | An error of the Adapter while RDI is in LinkError is logged and does not raise `lp_linkerror` again |
| 10.3.3.7 | A {LinkMgmt.RDI.Req.LinkError} of the PHY only follows a LinkError and does not cause one |
| 10.3.3.8 | Once both sides have agreed on LinkReset or Disabled, FDI enters the state and the Adapter requests it on RDI, also if FDI has gone to Retrain in between |
| 10.3.3.8 | A word that arrives after the response of the remote may be lost. Every word before it arrives |
| 10.3.3.8 | The remote may request LinkReset or Disabled during a training. The response follows in Active. A training that fails does not end the request, and FDI enters the state before the next link |
