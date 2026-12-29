# PHY models

The analog PHY is modelled at more than one level of abstraction, because the
questions asked of it do not all need the same model. A bit-order bug in a
serializer needs no analog at all. Training needs an eye in front of the
receiver and a threshold in the middle of it, and nothing more. Sizing a driver
segment needs the driver's segments.

Every level presents the same cells with the same pins, so the level is chosen
by which files are compiled, and nothing above the cells changes.

```
verilog/
  constants.vams      shared parameters, including each level's own knobs
  common/             everything that does not depend on the level
  models/eye/         highest abstraction: slew and a reference comparison
  models/circuit/     lowest abstraction: the front end as it is built
```

## The levels

| | what it is | what it costs | what it is for |
|---|---|---|---|
| behavioral | `scala/resources/vsrc/*.v`, no analog at all | Verilator, seconds | RTL: word rates, bit order, reset |
| `models/eye` | finite driver slew, a `vref` comparison | Xcelium AMS, ~5 min for `phy_tb`, ~30 s for `training_tb` | training, bring-up sequences, full-stack MMIO tests |
| `models/circuit` | switched-capacitor sampler, driver segments, clock phase noise | Xcelium AMS, ~9 min for `phy_tb` | sizing, calibration ranges, jitter |

The behavioral tier is not in this directory. It lives next to the Chisel
blackboxes that select it (`includeDefaultModels`), models a lane as a shift
register, and drives its output as a logic level. Nothing about a code makes a
lane fail there, so it cannot be trained against; that is the gap `models/eye`
exists to close.

### `models/eye`

The highest abstraction that can still be trained against. Two things are
modelled and everything else is dropped:

- **A driver hands its output between rails over `EYE_TX_SLEW`.** With the
  receiver's termination on the far end that is a whole eye -- height from the
  divider the two impedances form, width from the ramp -- so where in the UI a
  lane is sampled decides whether it reads the bit or the edge.
- **A receiver compares the level on its bump against `vref`.** So the
  reference ladder code decides where in that eye the threshold sits, and a code
  outside the swing slices every UI the same way. As on the tile, whose ladder
  is driven through inverters, a higher code is a lower `vref`.

Those two are what `verilog/common/training_tb.sv` sweeps, and what the MMIO
training sequence in `scala/src/tilelink/Codegen.scala` sweeps over the same
pins from software.

What is dropped: the sampler that physically performs the comparison, the
offset it carries, the segment mismatch in the drivers, the phase noise of the
clocking, and any channel beyond a wire.

So the two axes of the eye do not come out the same shape. The **height** is
real and both its edges are: the driver's own supply, `VDDQ`, below the core
supply the reference ladder spans, divided by the driver's on resistance
against the far termination -- round numbers, which put the eyes where the
tile's sit on its ladder -- and a reference code
outside that range kills the lane. `verilog/common/training_tb.sv` checks the
terminated and unterminated eyes against where the tile's sit on its ladder,
the defaults software leaves (`RX_VREF_TERMINATED`, `RX_VREF_UNTERMINATED`)
against their middles, and that codes above the tile's terminated swing fail.
The **width** comes out close to one UI, because little at
this level closes it: a sample taken part way up an edge mostly still resolves
to the old bit or the new one, so only a band a few ps wide around the boundary
between two UI fails outright, besides the UI slip at each end of the run.
Jitter and ISI are what narrow a real eye and both are `models/circuit`'s
business.

### `models/circuit`

The front end as it is built: the auto-zeroing switched-capacitor sampler out
of switches, capacitors and inverters; the TX tile's driver as counts of unit
segments, with its equalizer branch reaching the bump through its series
capacitor, and the pad driver as its fixed impedance;
the delay line and the distribution network with their white and flicker phase
noise. Treat the current models as the floor of this level rather than the
finished article -- `bbpll.vams` and `s2d.vams` are here too, and neither is
instantiated by the PHY yet.

Run it with transient noise enabled in Spectre (`noisefmax` above the clock
frequency; see `xcelium/amscf.scs`) for anything the noise models are supposed
to answer.

## The contract

A level is a directory under `models/` that defines exactly these, with these
pins:

| cell | pins |
|---|---|
| `tx_tile_driver` | `din`, `ENP`, `ENN`, `ENP_EQ`, `ENN_EQ`, `dout`, `vddq`, `vss` |
| `pad_driver_cell` | `din`, `dout`, `vdd`, `vss` |
| `termination` | `vin`, `en`, `zctl`, `vss` |
| `rdac` | `out`, `sel`, `vdd`, `vss` |
| `rx_afe` | `vref`, `din`, `a_en`, `a_pc`, `b_en`, `b_pc`, `sel_a`, `dout`, `vdd`, `vss` |
| `dcdl` | `clk_in`, `dl_ctrl`, `clk_out`, with `delay_offset` and `delay_gain` |
| `clocking_distribution_model` | `clk_in`, `clk_out`, with `propagation_delay_mu` and `propagation_delay_sigma` |
| `clock_tree_replica` | `din`, `dout`, with `propagation_delay_mu` and `propagation_delay_sigma` |

Cells a level builds those out of are its own business and belong in its own
directory, as do the benches that only make sense against them --
`inv_selfbias_tb` at the circuit level, say, or the clocking benches under
`models/circuit/clocking_testbenches`. Nothing outside a level may instantiate
its internals. Two cells that read the same at both levels today (`rdac`,
`termination`) are still written out per level rather than shared, because what
separates the levels is exactly the detail those two have not grown yet.

`verilog/common/afe_tb.vams` holds the benches for the contract, and
`rs/src/verilog/afe.rs` runs every one of them at every level. A cell that
passes there can be swapped for another level's version of it without anything
upstream noticing. The same file lists the cells in `CONTRACT_CELLS` and checks
that every level declares all of them, so a level that is missing one says so
rather than failing to elaborate.

## Bumps are pins, not interface members

A SystemVerilog interface cannot hold an electrical net. A bump routed through
one is resolved to a logic net, so the analog model on each side of it gets a
connect module instead of a shared node -- the receiver is then driven by an
ideal rail-to-rail source and never sees the level the driver and the far
termination divide down to. Eye height would simply not exist.

So `txdata_tile`, `rxdata_tile`, `rxclk_tile`, `sb_driver_tile` and `phy` carry
their bumps as pins, and everything else on those tiles stays in the interface.
A bench wires two tiles together by handing the same `wire` to both, rather than
by assigning one interface member to another.

The blackbox shims (`TX_EDIT4_DCC`, `RX_EDIT_DCC`, `RX_CKP`,
`SIDEBAND_TX`, `High_Speed_Driver`) have `Bool()` ports on the Chisel side,
but the net between two shims carries nothing digital, so a full-stack AMS
simulation resolves it as an electrical net, as a bench's plain `wire` is: the
driver, the wire and the far termination are one analog node there too. Both
training axes work there -- which is what `TrainMainbandTestDriver` in
`scala/test/src/tilelink/TileLinkSpec.scala` exercises, checking that each
lane's reference eye is bounded.

The shims also stand in for what the real tiles do that the tile models
leave to their benches. The tiles send and receive bit 0 first, so the shims
cancel the models' bit-reversing serdes trees with `shuffle`
(`common/serdes_order_pkg.sv`). The RX tile runs its own front-end handover, so
the RX shims drive the models' `a_en`/`a_pc`/`b_en`/`b_pc`/`sel_a` from
`rx_afe_sequencer`. `RES_ON` (six binary weighted groups of legs to VSS, 33 on
the top bit) becomes the termination's enable and its `zctl` bits, which the
termination weighs as the tile does, and `VREF` is the reference code. Each tile's
duty-cycle corrector is the `dcc` model from `scala/resources/vsrc`, which passes the clock unchanged
and answers the calibration controller on `cmp_q`.

## Checking the SerDes bit order

The permutation test needs only Icarus Verilog (no Chisel build, AMS models,
or PDK). From the repository root:

```sh
(
  set -eu
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  iverilog -g2012 -s serdes_order_tb -o "$work/serdes_order" \
    verilog/constants.vams verilog/common/serdes_order_pkg.sv \
    verif/rtl/serdes_order_tb.sv
  vvp "$work/serdes_order"
)
```

The test checks every position against an explicit 32-UI map and checks a
dense word. A round-trip test alone would also accept an identity mapping,
which would not compensate for the tree ordering. This checks the shared
permutation helper, not the complete TX/RX timing path.

## Where the sampling point lands

Both ends of the link put a clock distribution network between a lane and its
clock, and each one is matched on the other path. On the TX side, `phy` puts
the forwarded clock through the global delay line, as TXCLKQ is in the PHY,
and then through a fixed delay of one distribution delay, standing in for the
forwarded clock's arm of the tree, which matches the arms the data lanes are
clocked through. On the RX side the data lanes' clocks come through an arm of
the RX tree, and each `rxdata_tile` puts its data through a
`clock_tree_replica` of one, so data and clock reach the deserializer equally
late; `verilog/common/rx_replica_tb.sv` times both at every level. The fixed
delay adds a quarter period on top, to put the clock in the middle of the eye.

Two delays in the RX tile have no counterpart on the other path: the lane's
delay line, on the clock between the arm and the deserializer, which costs
`DCDL_DELAY_OFS` with no taps on, and the deserializer's own input delay on the
data, `DES_IN_DELAY`. The quarter period was never sized for either, so an
untrained lane does not sample in the middle of a UI; the edge rates of the connect
modules and the latches' setup and hold move it again, and the spread between
each arm and its replica moves every lane a little either side of that. Where
the sampling edge lands also moves when the models underneath do.

Nothing is wrong with either model when it lands badly -- an untrained lane has
no reason to be centred, which is the whole reason the forwarded clock has a
delay line. `phy_tb` therefore sweeps the global line over a UI before it
checks anything, the same way `training_tb` and the MMIO training sequence do,
settles in the middle of the longest run of codes lane 0 receives at, and
prints the sweep and the code it settled on.

The sweep has to be on the global line. A lane's own delay line only trims it
against the spread of the clock trees -- between the TX arms on one side, and
between each RX arm and its replica on the other -- with `TX_DCDL_TAPS` taps
of `DCDL_DELAY_STEP`, a fraction of a UI in all, where the global line covers a little
over a UI. The RX lane's line is on the clock, as on the real tile, so
more taps there move the sampling point later in the UI, as on the TX side.

## Running

From `rs/`:

```bash
cargo test                              # every bench at every level
cargo test eye                          # the eye level only
cargo test verilog::training            # the training sweep
```

`verilog::phy::tests::circuit` is the long one: about 9 minutes against 20
lanes of switched-capacitor front ends, where the eye level does the same run in
about 5. Everything else finishes in about a minute.

`Level` in `rs/src/verilog/mod.rs` is the list of levels; adding a directory
under `models/` and an entry to that enum is the whole of adding one.

From `scala/`, a full-stack simulation picks its level with the `amsLevel`
argument to `Utils.simulate`:

```scala
Utils.simulate(dut, Utils.writeXrunSimScript, workDir, amsLevel = Some(AmsLevel.Eye))
```

with `None` (the default) selecting the behavioral models out of
`scala/resources/vsrc`.

Xcelium needs a real Spectre ahead of Liberate's stub on `PATH`:

```bash
PATH=<spectre install>/bin:$PATH cargo test
```
