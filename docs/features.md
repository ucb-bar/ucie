# Features

Features of UCIe 3.0 and their state in the controller:

- [Protocol Layer and formats](#protocol-layer-and-formats)
- [D2D Adapter](#d2d-adapter)
- [Logical PHY, mainband](#logical-phy-mainband)
- [Training](#training)
- [Sideband](#sideband)
- [Registers and system](#registers-and-system)

**Required** applies to a Standard Package die with a Streaming protocol. **Built** means that the
feature is in the RTL. If it is off by default, a register or a build setting enables it.

[status.md](verification/status.md) shows the verification results and the known deviations.

## Protocol Layer and formats

| Feature | Spec | Required | State |
|---|---|---|---|
| Streaming in Raw Format | 2.4.1, 3.3.1 | one format | Built |
| Streaming in 68B and 256B Flit Formats | 2.4.2 to 2.4.4, 3.3.2 to 3.3.4 | no | Built with the setting `formats`, off by default |
| CRC and Retry | 3.7, 3.8 | above 8 GT/s with a Flit Format | Built with the formats |
| PCIe and CXL protocols | 2.1 to 2.3 | no | Not built |
| Two stacks on one Link | 3.1 | no | Not built, not offered |
| Management Transport Protocol | 2.5, 8.1, 8.2 | no | Not built, not offered |
| Power states L1 and L2 | 3.6, 4.5.3.9, 10.1.7, 10.2.9 | no for Streaming | Not built. Each request gets PMNAK in time |

## D2D Adapter

| Feature | Spec | Required | State |
|---|---|---|---|
| Parameter exchange and Link bring up | 3.2.1, 10.2.8 | yes | Built |
| Link states with Retrain, LinkReset, Disabled, LinkError | 3.5, 10.3.3 | yes | Built |
| Runtime testing with parity | 3.9 | no | Built with the formats. Refused in Raw Format |
| Retimer as the remote | 1.3, 4.1.2.1 | no | Refused. The Link does not come up |
| Clock gating on FDI and RDI | 10.1.3, 10.2.3 | yes | Built |
| One or three clocks on FDI and RDI | 10.1.2, 10.2.2 | one | Both built. Separate clocks are an addition to the specification |

## Logical PHY, mainband

| Feature | Spec | Required | State |
|---|---|---|---|
| x16 Standard Package module | 4.1.1, 5.7.3 | one width | Built |
| x8 Standard Package module | 4.1.1 | no | Can be built, not the default |
| Advanced Package x64 and x32, Lane repair | 4.3.1 to 4.3.6 | no | Not built |
| UCIe-3D | 6 | no | Not built |
| More than one module in a Link | 4.7 | no | Not built |
| Width degrade to x8 and x4 | 4.3.7, 4.5.3.4.13 | yes | Built |
| Lane reversal | 4.2 | yes | Built |
| 4 to 32 GT/s | 5.1.1 | up to what is offered | Built. The PHY sets the rate that a chip reaches |
| 48 and 64 GT/s | 4.5.3.4, 5.4.2 | no | Not built. Needs the I/Q correction, the Tx EQ choice, a free-running quarter rate clock and a faster clock |
| Scrambling | 4.4.1 | yes | Built |
| Clock gating, with a tunable postamble | 4.1.3, 5.11 | yes | Built. The PHY of this repository needs a longer postamble than the 16 UI of the specification |
| Free-running clock | 4.1.4 | yes | Built |
| Terminated and unterminated Links | 5.4.3, 5.11 | by rate | Built. Idle data Lanes toggle instead of going to Hi-Z |
| Tightly Coupled Mode | 5.8 | no | Not built |

## Training

| Feature | Spec | Required | State |
|---|---|---|---|
| RESET to ACTIVE, PHYRETRAIN, TRAINERROR | 4.5.3 | yes | Built |
| REPAIRCLK | 4.5.3.3 | yes | Built. A register skips the check of the clock, for a PHY whose detector misses the pattern |
| Point tests and eye width sweeps from either side | 4.5.1 | yes | Built |
| Continuous and Burst mode, thresholds, masks | 4.5.1.1, 9.5.3 | yes | Built. A Burst Count that ends inside a word needs an Idle Count that fills the word |
| Runtime Recalibration | 4.6 | no | Built, off by default |
| Runtime Tx adjustment (TARR) | 4.6 | no | Built, off by default |

## Sideband

| Feature | Spec | Required | State |
|---|---|---|---|
| Packets, parity, credits, timeouts | 7.1 | yes | Built |
| Register access to the remote through the mailbox | 9.5.3 | yes | Built |
| Register access from the Protocol Layer over FDI | 7.1.4, 10.2 | no | Not connected |
| Performant Mode, no gap between packets | 4.1.5.1 | no | Not offered |
| Priority packets | 4.1.5.2 | no, needs Performant Mode | Not offered |
| Sideband only Link | 1.2.3, 5.7.4 | no | Not built |

## Registers and system

| Feature | Spec | Required | State |
|---|---|---|---|
| Link DVSEC, D2D and PHY block | 9.5.1, 9.5.3 | yes | Built |
| Test and Compliance registers | 9.5.4 | no | Not built |
| Vendor blocks with spec times as registers | 9.5.5 | no | Built |
| Interrupts to the host | 9.5.1, 9.7 | no for Streaming | Built, four lines for each Link. Off by default in `UcieTL` |
| Test architecture (UDA), firmware download | 8.3, 8.4 | no | Not built. Requests for it get UR |
| Open Drain pin | 5.14 | no | Not built |
| Early Discovery Table | 9.8 | software | Not part of the controller |
