# UCIe IP

An open-source UCIe 3.0 controller in Chisel, with its verification and models of an analog PHY.
The specification is available at [uciexpress.org](https://www.uciexpress.org/specifications).

The controller implements the Protocol Layer, the Die-to-Die Adapter and the Logical PHY:

- **Package:** Standard Package, 16 or 8 Lanes
- **Data rate:** 4 to 32 GT/s
- **Protocol:** Streaming, all formats. Raw Format by default, Formats 2 to 6 with CRC and
  Retry as a build setting
- **Control:** Link training and status by software through registers

## Quick start

Requires Java 17 or newer, Python 3 with PyYAML, and Make. The first `make rtl` takes a few
minutes, as it downloads the build tool Mill and compiles the Chisel code.

1. **Clone** the repository with its submodule:

   ```bash
   git clone --recurse-submodules https://github.com/ucb-bar/ucie.git
   cd ucie/verif
   ```

2. **Generate the Verilog:**

   ```bash
   make rtl
   ```

   Each output folder contains a `filelist.f`:

   ```
   out/default/rtl/
     ucie_tl/          // complete IP: PHY, controller and registers on TileLink
     controller/       // controller only, for another PHY
   ```

3. **Run a first check.** Requires JasperGold for the proof, and VCS or Xcelium for the test:

   ```bash
   make check-tools                          # lists the tools found
   make formal TARGET=skid_buffer            # proof of a small block
   make test TB=tb_selftest CONFIG=rdi       # UVM test, add SIM=xcelium for Xcelium
   ```

## Documentation

| Document | Contents |
|---|---|
| [Features](docs/features.md) | Supported and unsupported features of the specification |
| [Architecture](docs/architecture.md) | Layers, clocks, resets and data paths |
| [Configuration](docs/configuration.md) | Build settings and presets |
| [Assumptions](docs/assumptions.md) | Requirements on the PHY, the chip and the software |
| [Flit formats](docs/flit_formats.md) | Build, use and limits of Formats 2 to 6 |
| [Software](docs/software.md) | Link bring-up and use of the features |
| [PHY tester bring-up](docs/phytest_bringup.md) | Registers and sequences of the PHY tester |

Verification:

| Document | Contents |
|---|---|
| [Overview](verif/README.md) | Setup, commands, results and requirements |
| [Status](docs/verification/status.md) | Proofs, coverage, verified configurations and known limitations |
| [Interpretations](docs/verification/spec_interpretations.md) | Choices where the specification is ambiguous |
| [Formal proofs](verif/formal/README.md) | Running, debugging and adding proofs |
| [UVM testbenches](verif/uvm/README.md) | Overview of the testbenches |
| [Running tests](docs/verification/running_tests.md) | Commands, logs, waveforms and coverage |
| [Adding tests](docs/verification/adding_tests.md) | Tests, rules, injected faults, coverage points and testbenches |
| [Limits of the checkers](docs/verification/limits.md) | What the testbenches do not check |
| [Reusing the agents](docs/verification/reuse.md) | UVM agents in the testbench of another design |

## Repository

| Folder | Contents | Guide |
|---|---|---|
| `scala/src/uciedigital` | Controller, with the build settings in `config/` | [Architecture](docs/architecture.md) |
| `scala/src/tilelink` | Top level `UcieTL` and its TileLink interface | [Configuration](docs/configuration.md) |
| `scala/src/phy` | Wrapper of the analog PHY | [Architecture](docs/architecture.md) |
| `scala/src/phytest` | PHY tester | [PHY tester bring-up](docs/phytest_bringup.md) |
| `scala/test` | Tests of the PHY, the PHY tester and the TileLink interface | [Tests](scala/test/README.md) |
| `verif/` | Verification of the controller with formal proofs, UVM testbenches, and clock and reset crossing checks | [Verification](verif/README.md) |
| `software/` | C driver and register header | [Driver](software/README.md) |
| `verilog/`, `rs/` | Models of the analog PHY, and the Rust code that runs their tests | [Analog models](verilog/README.md) |

## Contributing

Bug fixes, tests and documentation updates are always welcome. Discuss larger features before
implementing them:

- Open an issue.
- Email rahulkumar@berkeley.edu and rohankumar@berkeley.edu.

Submit changes as a pull request against `main`, with one topic per pull request. Split a
large change into a stack of smaller pull requests that each compile.

**Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a pull request.**

## License

This repository is licensed under the [BSD 3-Clause license](LICENSE).

Unless you explicitly state otherwise, any contribution intentionally submitted
for inclusion in the work by you shall be licensed under the BSD 3-Clause
license, without any additional terms or conditions.
