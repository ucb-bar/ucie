# Architecture

The controller has the three layers of the specification, connected by FDI and RDI. This file
describes:

- [Layers](#layers)
- [Mainband datapath](#mainband-datapath)
- [Training](#training)
- [Sideband](#sideband)
- [Clocks and resets](#clocks-and-resets)
- [Timeouts](#timeouts)

The figures show the default build in Raw Format. [Flit formats](flit_formats.md) describes the
blocks that the setting `formats` adds.

## Layers

![Layers and interfaces](figures/ucie_controller.svg)

| Layer | Folder in `scala/src/uciedigital` | Function |
|---|---|---|
| Protocol Layer | `protocollayer` | Transfers words between the chip and FDI |
| Die-to-Die Adapter | `d2dadapter`, `fdi`, `sideband` | Parameter exchange, state of FDI, register requests of the remote |
| Logical PHY | `logphy`, `rdi`, `sideband` | Link training, state of RDI, scrambling, Lane repair and width |
| Registers | `regs`, `top` | One register map for the bus of the chip and for the remote |

`UcieDigitalTop` connects the layers. `UcieTL` in `scala/src/tilelink` adds the PHY, the queues for
the words and the TileLink interface. The next figures show the modules of each layer.

### Protocol Layer

![Modules of the Protocol Layer](figures/protocol_layer.svg)

### Die-to-Die Adapter

![Modules of the Die-to-Die Adapter](figures/d2d_adapter.svg)

### Logical PHY

![Modules of the Logical PHY](figures/logical_phy.svg)

## Mainband datapath

![Mainband, both directions](figures/mainband.svg)

**Transmit**

1. The Protocol Layer offers a word on FDI.
2. The Adapter passes it to RDI in the same cycle, without a register.
3. The Logical PHY distributes the bytes to the Lanes, scrambles them and adds Valid. A word that
   takes several cycles on the Lanes is accepted with its last part. `lp_data` holds until
   `pl_trdy`.

**Receive**

1. The PHY delivers raw words that may start at any group of 8 UI.
2. The aligner finds the start in the first burst in Active and shifts all words to match.
3. The word reaches the chip in the cycle of its last UI. It needs no later clock edge, as the
   remote may stop its clock 16 UI after a burst.

Received words cannot be stalled, so the chip needs a queue for them.

Raw Format has neither CRC nor Retry. The only mainband error that it detects is an invalid Valid
frame, which leads to a Retrain.

## Training

![States of link training](figures/training.svg)

`LinkTrainingSM` starts a training on Start by software, on a request of the Adapter or on the
pattern of the remote.

- **Steps:** each has a requester for the local requests and patterns, and a responder for those of
  the remote. Both leave the step together.
- **Tests:** `PatternWriter` sends the patterns. `PatternReader` compares the received ones and
  gives a result for each Lane. The modules in `linktraining/d2c` run the tests between the dies.
- **Tuning:** `Trainer` connects the training to the tuner of the PHY, in software or hardware. Each
  die selects its tuner in RESET.
- **Failures:** after a failed test in LINKSPEED the training repairs the width, selects a lower
  speed or ends in TRAINERROR.

After the training RDI enters Active, the Adapters exchange their parameters over the sideband, and
FDI enters Active. Both entries are a handshake between the dies.

## Sideband

![Sideband, from register to pin](figures/sideband.svg)

The sideband runs at 800 MT/s and carries training messages, link management messages and register
accesses.

- **Priority:** messages, completions, register requests, then all others. A register access never
  delays a message.
- **Credits:** each side holds credits for the requests that it may send.
- **Errors:** a packet with a parity error takes the Link to LinkError.
- **Registers of the remote:** software accesses them through the mailbox of the register block.

## Clocks and resets

![Clocks, crossings and resets](figures/clocks.svg)

| Clock | Runs | Used by |
|---|---|---|
| Control clock, 800 MHz | Always | States, registers, sideband |
| `txDivClk` | While the PHY sends, one edge for each word | Transmitted words |
| `rxDivClk` | While the clock of the remote runs | Received words |
| Sideband receive clock | With each packet of the remote | Sideband receiver |

Clock crossings:

- With `separateDivClocks` off, the first three are one clock without crossings between them.
- `rxDivClk` can stop after any word, so the logic that opens and closes the receive path does not
  depend on its edges.
- Levels cross through three flops. Wider values cross only while they are stable.

Resets:

- **Word clocks:** `MainbandResets` generates their resets, which take effect without a clock and
  end with an edge of their own clock.
- **Controller:** its reset also takes effect without a clock. The chip has to release it
  synchronously to the control clock.
- **Registers:** they have separate resets and keep the values of software through a reset of the
  controller.

## Timeouts

The timeouts of the specification are registers that count control clocks and reset to the exact
value. Waits that depend on a word clock scale with the serializer ratio. No logic relies on a fixed
number of cycles in the PHY. [Assumptions](assumptions.md) lists what a PHY has to provide.
