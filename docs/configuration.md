# Configuration

`scala/src/uciedigital/config/UcieSettings.scala` contains all build settings of the controller,
their defaults and the presets. A preset names only what differs from the defaults. The files in
`internal/` check the settings and derive the module parameters. They need no edit.

This file describes:

- [Defaults and presets](#defaults-and-presets)
- [Settings](#settings)
- [Constraints between settings](#constraints-between-settings)
- [Adding a preset](#adding-a-preset)
- [Settings for one run](#settings-for-one-run)
- [TileLink settings](#tilelink-settings)
- [Settings that depend on the PHY](#settings-that-depend-on-the-phy)

## Defaults and presets

| Values | Used by |
|---|---|
| Defaults, `UcieSettings()`, with one clock and for any PHY | Verification, `make rtl` for the controller alone |
| Preset `UcieSettings.ownPhy`, for the PHY model in this repository | `UcieTL`, `make cdc`, `make rdc` |

[status.md](verification/status.md#verified-configurations) lists the settings that have been verified.

## Settings

### Link

| Setting | Default | Allowed | Effect |
|---|---|---|---|
| `serRatio` | 32 | Power of two, 8 or more | UI per Lane in one mainband word |
| `lanes` | 16 | 8 or 16 | Data Lanes of the module |
| `maxLinkSpeedGTs` | 24 | 4, 8, 12, 16, 24, 32 | Highest rate that the registers advertise |
| `separateDivClocks` | false | true, false | One clock, or the divided clock of the PHY for each direction |

### Interfaces

| Setting | Default | Allowed | Effect |
|---|---|---|---|
| `bytes` | 64 | 64, 128, 256, 512 | Data bytes of one word on FDI and RDI |
| `ncWidth` | 32 | 8, 16, 32 | Sideband width on FDI and RDI |

### Sideband

| Setting | Default | Allowed | Effect |
|---|---|---|---|
| `sbCredits` | 32 | 5 to 32 | Sideband packets that may be sent before a credit returns |
| `msgQueueDepth` | 32 | `sbCredits` or more | Queue for requests and responses |
| `completionQueueDepth` | 32 | 32 or more | Queue for register completions |
| `regRequestQueueDepth` | 32 | `sbCredits` or more | Queue for register requests |
| `otherQueueDepth` | 32 | `sbCredits` or more | Queue for all other packets |

### Flit formats

| Setting | Default | Allowed | Effect |
|---|---|---|---|
| `formats` | None | 2 to 6, as the word width permits | [Flit formats](flit_formats.md) built beside Raw Format, with CRC and Retry. Without one, the Verilog contains no logic for them |
| `retryBufferRows` | 64 | Power of two, 16 or more | Words that the retry buffer holds |

### PHY latency

| Setting | Default | Allowed | Effect |
|---|---|---|---|
| `txWordsInPhy` | 5 | 1 to 15 | Time that the controller waits for the PHY to send a word |
| `rxWordsInPhy` | 6 | 0 to 15 | Words of a pattern that may still be in the PHY |

[Settings that depend on the PHY](#settings-that-depend-on-the-phy) describes how to find both
values.

### Registers

| Setting | Default | Allowed | Effect |
|---|---|---|---|
| `terminatedAtRate` | None | A set of 4, 8, 12, 16, 24, 32, 48, 64 | Rates at which the Receiver is terminated after reset, from the termination tables of the specification for the channel. Software can change them in `rx_term_at_rate` |
| `txEqSupport` | true | true, false | Advertised Tx equalization |
| `txVswingCode` | 1 | 1 to 16 | Advertised Tx voltage swing code |
| `rxClockModeSupport` | 0 | 0, 2 | Advertised forwarded clock modes of the Receiver. 2 requests a free-running clock from the remote, for a PHY that needs more than 16 UI of clock after a burst |
| `rxClockPhaseSupport` | 0 | 0, 1, 2 | Advertised clock phases of the Receiver |
| `interrupts` | true | true, false | Interrupt node in the register block |

## Constraints between settings

- `bytes` is at least `lanes * serRatio / 8`, one word of all Lanes. With 16 Lanes, `serRatio=64`
  needs `bytes=128`.
- 24 and 32 GT/s need Tx equalization. Without `txEqSupport` the highest `maxLinkSpeedGTs`
  is 16.
- The PHY in `scala/src/phy` supports only `serRatio=32`.
- `UcieTL` does not build with 8 Lanes and `bytes=64`, as its frames do not fit the mainband.

## Adding a preset

1. **Add the preset** and its name to `object UcieSettings`. `ownPhy.copy(...)` starts from the
   values for the PHY, `UcieSettings(...)` from the defaults:

   ```scala
   def myChip: UcieSettings = ownPhy.copy(
     sideband = SidebandSettings(sbCredits = 16),
     resetValues = ownPhy.resetValues.copy(maxLinkSpeedGTs = 16)
   )

   def presets: Map[String, UcieSettings] = Map(
     "ownPhy" -> ownPhy,
     "myChip" -> myChip
   )
   ```

2. **Build the chip with it** in one of two ways:
   - Pass it in the configuration of the chip, `UcieTLParams(settings = UcieSettings.myChip)`.
   - Change the default of `settings` in `scala/src/tilelink/UcieTLParams.scala`. This also
     applies to `make rtl`, `make cdc`, `make rdc` and the generated C header.
3. **Verify it** with `UCIE_SETTINGS="preset=myChip"` in front of `make formal TARGET=...` and
   `make test TB=...`.

## Settings for one run

`UCIE_SETTINGS` changes settings for one command, in the RTL, the checkers and the testbench alike.
Run the commands in `verif/`:

```bash
UCIE_SETTINGS="serRatio=16" make rtl        # output in out/serRatio-16/rtl/
UCIE_SETTINGS="serRatio=16" make formal TARGET=mainband_rx_aligner
UCIE_SETTINGS="serRatio=64 bytes=128" make test TB=rdi_controller
UCIE_SETTINGS="preset=ownPhy ncWidth=16" make rtl
```

- The names are those of the tables above. An unknown name is an error. `rxWords` is short for
  `rxWordsInPhy`.
- `terminatedAtRate` takes rates as in `terminatedAtRate=24:32`. `formats` takes `all`, `raw`
  or numbers as in `formats=3+4`.
- With `UCIE_SETTINGS`, `make rtl` writes only the controller and not the complete IP. `UcieTL`
  and the `Main...` generators ignore it.
- Some targets fix a value. Each has either one clock or separate clocks, regardless of
  `separateDivClocks`. A few shorten queues, credits or timers so that a proof can reach their end.

## TileLink settings

`UcieTL` takes the settings of the controller from `UcieTLParams.settings`. These values of
`UcieTLParams` replace or complete them:

| Value | Effect |
|---|---|
| `numLanes` | Replaces `lanes` |
| `includeInterrupts` | Adds the interrupt lines, off by default. `interrupts` has no effect in `UcieTL` |
| `sidebandParams` | Timers of the sideband. The credits come from `sbCredits` |
| `sim` | Shortens the RESET and LinkError hold times for simulation |
| `moduleId` | Added to the module name if it is not 0, as in `UcieTL_1`. Instances with the same value share one Verilog module |

## Settings that depend on the PHY

Both settings count words, so each `serRatio` needs its own value.

**`txWordsInPhy`:** the longest time from the `txDivClk` edge at which the PHY takes a word until
the word has left on every Lane, including a late load edge and the Lane delay. Count it in
`txDivClk` edges and round up.

**`rxWordsInPhy`:** the most words of a pattern that the PHY can still hold once the clock of the
remote has stopped, 16 UI after the pattern. A PHY that has delivered every word by then uses 0.
