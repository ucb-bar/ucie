# PHY, PhyTest and TileLink tests

Simulations of the parts outside the UCIe controller. The controller is verified in `verif/`.

| Folder | Tests |
|---|---|
| `src/phy` | PHY wrapper, serializers and clocking macros |
| `src/phytest` | PhyTest, the built-in tester for the PHY |
| `src/tilelink` | Top level `UcieTL`, register map, DMA, links between two dies |
| `resources` | SystemVerilog models and test modules for single tests |

## Tools

| Tool | Required for |
|---|---|
| Java 17 or newer | All tests |
| Verilator | Most tests of `src/phy` and `src/phytest`, part of `src/tilelink` |
| VCS | The tests of `TileLinkSpec` that end in "using VCS", and all tests of `UcieDmaSpec`, `UcieLinkModelSpec`, `UcieTLNoPhySpec` and `UcieTLProtocolSpec` |
| Xcelium, with `xrun` on the `PATH` | Tests with "Xcelium" in their name |
| Xcelium with Spectre AMS, and `XCELIUM_HOME` set | Tests with "PHY analog models" in their name |

> [!NOTE]
> Without a required simulator, its tests fail. They are not skipped.

## Run tests

> [!IMPORTANT]
> Run all commands from `scala/`.

```bash
# classes that need no simulator, as run by CI
./mill test.testOnly edu.berkeley.cs.uciedigital.phy.PhySpec \
  edu.berkeley.cs.uciedigital.phytest.PhyTestSpec \
  edu.berkeley.cs.uciedigital.tilelink.CodegenSpec

# one test class
./mill test.testOnly edu.berkeley.cs.uciedigital.phytest.PhyTestLoopbackSpec

# all PhyTest classes
./mill test.testOnly "edu.berkeley.cs.uciedigital.phytest.*"

# tests of a class whose name contains the text after -z
./mill test.testOnly edu.berkeley.cs.uciedigital.tilelink.TileLinkSpec -- -z "using Verilator"

# VCS instead of Verilator, for tests that support both
UCIE_SIM_BACKEND=vcs ./mill test.testOnly "edu.berkeley.cs.uciedigital.phytest.*"

# all tests, requires all of the simulators
./mill test
```

`./mill test` takes long, as each test builds its own simulation. CI compiles all tests but runs only those without a simulator.

Failed tests are listed at the end of the output. Each test writes its Verilog, logs and waveforms to its own folder in `build/`.

## Add a test

1. **Create a class** in the folder of the block, named `<Block>Spec.scala`.
2. **Name each test** after the behavior it checks, for example "should carry the manual pattern
   from the TX lane to the RX lane". Add the simulator if the test requires a specific one.
3. **Check the result** with an assertion. A test that only runs without checking a value does
   not count.
4. **Confirm that the test fails** without the change.
