# Contributing

**Read before opening a pull request.** This file describes:

- [Before a pull request](#before-a-pull-request)
- [Documentation](#documentation)
- [Code style](#code-style)
- [Pull request description](#pull-request-description)

## Before a pull request

1. **Format and compile**, from `scala/`:

   ```bash
   ./mill mill.scalalib.scalafmt/reformatAll      # format the Scala code
   ./mill test.compile                            # compile the sources and all tests
   ```

2. **Run the checks** of the changed parts:

   | Changed | Checks | Commands |
   |---|---|---|
   | PHY, PHY tester or TileLink interface | Tests of these parts | [scala/test/README.md](scala/test/README.md) |
   | Controller, registers or `verif/` | Verification suite, including the check of the requirements | [verif/README.md](verif/README.md) |
   | Analog models | Their simulations | [verilog/README.md](verilog/README.md) |
   | Documentation only | None | |

   Compare failures with a run of `main`.

3. **Cover the change:**
   - Add a test or a rule that fails without the change.
   - Prove for each new coverage exclusion that the item is unreachable or unread.

4. **Update the documentation**, see [below](#documentation).

> [!NOTE]
> The GitHub runners check formatting, compilation, Verilog generation, the register header, the C
> driver, the Rust code and the links between documents. Most tests and the verification suite
> require licensed tools and run on a local server. Without access to the tools, state in the
> pull request which checks were not run.

## Documentation

Update every document that the change makes wrong:

1. **The document of the changed part.** Registers, settings and interfaces are described in
   `docs/`, commands and tests in the README of their folder or in `docs/verification/`.
2. **Documents that link to it or repeat its content.** The search lists them:

   ```bash
   git grep -n "software.md" -- "*.md"      # documents that link to docs/software.md
   git grep -n "sbCredits" -- "*.md"        # documents that mention a renamed setting
   ```

Links between documents:

- Documents are in `docs/`, those on verification in `docs/verification/`. Every other folder has at
  most a README. Add a new document to the list in the main README.
- Link to files in `docs/` from any document.
- To refer to another folder, link to its README, not to other files in it.
- Describe each fact in one document and link to it instead of repeating it.

## Code style

| Code | Style guide |
|---|---|
| RTL | [Chisel style guide](https://www.chisel-lang.org/docs/developers/style) |
| SystemVerilog | [lowRISC Verilog style guide](https://github.com/lowRISC/style-guides/blob/master/VerilogCodingStyle.md) |
| UVM and assertions | [lowRISC DV style guide](https://github.com/lowRISC/style-guides/blob/master/DVCodingStyle.md) |
| C | [Linux kernel coding style](https://docs.kernel.org/process/coding-style.html), with the settings in `software/.clang-format` |

Two exceptions apply. Ports keep the names of the specification or the RTL. Assertions are written
without the `ASSERT` macros, with names that start with `assert_`, `assume_` or `cover_`.

## Pull request description

1. **Summary:** what changed and why. For protocol behavior, name the section of the UCIe
   specification. For a bug, describe the failure and its cause. Name changed ports, registers
   and build settings. List known limitations, such as open points, new assumptions and new coverage
   exclusions.
2. **Testing:** the checks that were run, their results, the tool versions and any build settings
   other than the defaults. Name the checks that were not run and tests that already fail on `main`.

Leave out a section that does not apply.

Contributions are licensed as described in [License](README.md#license).
