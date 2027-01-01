# Flit formats for Streaming

Besides Raw Format, the Adapter can carry Streaming in Formats 2 to 6 with CRC and Retry. The
default build has Raw Format alone. No format adds a cycle to the mainband.
[Assumptions](assumptions.md#receive) lists the requirements on the PHY.

- [Build](#build)
- [Choosing the format](#choosing-the-format)
- [Registers for Retry](#registers-for-retry)
- [CRC error injection](#crc-error-injection)
- [Parity between the flits](#parity-between-the-flits)
- [Requirements on the user of FDI](#requirements-on-the-user-of-fdi)
- [Verification](#verification)
- [Limits](#limits)
- [Not included](#not-included)

## Build

`formats` in `scala/src/uciedigital/config/UcieSettings.scala` selects the formats built besides
Raw Format:

| Value | In `UCIE_SETTINGS` | Formats |
|---|---|---|
| `Set.empty` | `formats=raw` | None, the default |
| `Set(3, 4)` | `formats=3+4` | The ones listed |
| `FlitFormatNumber.allFor(bytes)` | `formats=all` | 2 to 6 at `bytes=64`, 3 to 6 at 128 and 256, none at 512 |

Every format comes with Retry. `retryBufferRows` is the depth of its buffer in words, 64 by
default.

## Choosing the format

Software sets the offer of each die before the Link trains:

1. **Offer formats.** Link Capability shows the ones built. All are on after reset, and Link
   Control turns each one off.
2. **Set Raw Format Enable** in Link Control for a remote with Raw Format alone. It resets to 0 on
   a Root Port.
3. **Train the Link.** Raw Format is selected if both dies offer it, otherwise the first of 6, 4,
   3, 2 and 5 that both have.
4. **Read the result** in Link Status or Header Log 2.

Retry is on if both dies have it. The Link goes down and logs Invalid Parameter Exchange if

- the dies have no format in common, or
- the format runs without Retry above 8 GT/s on a Standard Package or 12 GT/s on an Advanced one.

## Registers for Retry

All three are sticky.

| Register | Meaning | Resets to |
|---|---|---|
| `RETRY_DRAIN` | Longest wait for the last Acks before LinkReset and Disabled | 128 us |
| `RETRY_IGNORE` | Time in which a second Nak for the same flit is ignored | 1000 ns |
| `FLIT68_FILL` | NOPs in a row before a 68B stream pauses | 8 |

`RETRY_IGNORE` has to cover the round trip through both Adapters and PHYs at the slowest rate and
width in use, measured with the PHY of the chip.

## CRC error injection

Fields of Error and Link Testing Control:

| Field | Effect |
|---|---|
| CRC Injection Enable | Inverts 1, 2 or 3 bits of a CRC, the first one in Formats 5 and 6 |
| CRC Injection Count | One flit, or one in every 8, 16 or 64 until the enable is 0 |
| CRC Injection Busy | Falls once the single flit has been sent |

- To repeat a single error, write 0 to the enable first.
- NOPs and replays count as flits.
- FDI still receives the correct data. If several replays of one flit in a row are damaged, the
  Link goes to Retrain.

## Parity between the flits

The transmitter inserts N times 64 bytes of parity after each N times 65536 bytes, and the
receiver checks them.

1. **Set N on both dies** in Number of 64 Byte Inserts. The specification recommends 4 in normal
   use. An insert has to fill a word of FDI, so N is 2 or 4 at `bytes=128` and 4 at 256.
2. **Enable it in Active**, for each direction separately. Set Runtime Link Testing Rx Enable on
   the receiving die, then Tx Enable on the sending one.
3. **Retrain the Link.** The dies agree on parity in the Retrain.
4. **Read `LINK_PARITY_STATUS`** for the directions in use. Parity Feature Nak Received means that
   the remote refused.
5. **Clear the enable bits after the Link has gone down.** Otherwise the Adapter also requests
   parity in a Retrain before the first Active. The specification is unclear on this case, and a
   remote that does not respond takes the Link to LinkError.

An error sets Correctable Error Status bit 4 and the bit of the Lane in the parity log. It causes
no replay.

## Requirements on the user of FDI

- Offer a flit without a gap, and keep an offer until it is taken.
- Set bits 7:6 of the first header byte to 01. With 00 the remote drops the flit as a NOP.
- Use a received flit only after its verdict, which is `pl_flit_cancel` on the next edge or the
  early pins on the same one.
- In LinkError, LinkReset and Disabled, drop what has no verdict. The next Link starts with a
  first beat, and a `pl_flit_cancel` on the edge after it belongs to the previous Link.

## Verification

Formal targets that have not passed. A build with a format prints them:

| Build | Targets |
|---|---|
| `formats=all` | `d2d_adapter`, `d2d_adapter_sep`, `d2d_adapter_regs` |
| `formats=all` at `serRatio` 8 and 16 | Also `adapter_flit_regs` |
| `serRatio` above 32, or `ncWidth` 8 or 16 | All, not verified |
| Single formats, as in `formats=3+4` | All, not verified |

- **Whole Adapter:** proven part by part, and no proof joins the parts. Some helper facts of
  `d2d_adapter` and `d2d_adapter_sep` only fit Raw Format.
- **Each flit once and in order:** no single rule. It follows from the rules for numbering, replay,
  CRC check and Acks, each for one Adapter with a compliant remote.
- **`d2d_adapter_regs`:** no failed rule, but not all covers are reached.
- **UVM:** not supported. `two_die` connects two complete controllers, but only in Raw Format.

## Limits

| Case | Effect |
|---|---|
| Remote without Retry, up to 8 GT/s or 12 GT/s on an Advanced Package | A Retrain may lose flits. FDI gets a cancel for a flit received in part, but a flit lost as a whole is not reported |
| Retrain while the Adapter waits for the last Acks before LinkReset or Disabled | Flits without an Ack are lost. The specification requires only a best effort |
| Words missing while the gate is open | No timer. Detected with the next flit or when the gate closes |
| Timeouts for sideband messages and training states set to 0 | A wait for lost words does not end either |
| Parity insert smaller than a word, at `bytes` of 128 and 256 | **Deviates from the specification.** The transmitter does not request parity, which only the receiver may refuse. `LINK_PARITY_STATUS` stays 0, and a request of the remote gets a Nak |
| Lane in the parity log | Correct for 8 and 16 Lanes. On x128 and x256 it is the byte |
| Time to a replay | Can be slightly shorter than 375 flit times, as a flit that takes longer than a Flit Time counts twice |

## Not included

- PCIe and CXL, with DLLPs, Flit Markers, {FinCap.Adapter}, Viral and `lp_corrupt_crc`.
- A second stack, Management Transport, the Test and Compliance registers, and Format 2 at `bytes`
  of 128 or 256. The remote is offered none of them.
- A Retrain for a damaged pause in Format 2, which the specification permits. Retry recovers the
  data after it.
- Counters of flits and replays.
- Flit formats on the TileLink side. Formats 3 to 6 leave 236 to 250 bytes in a flit and need a new
  packing, a send queue that holds a whole flit before its first beat, and a receive queue that can
  remove a flit with a bad verdict.
