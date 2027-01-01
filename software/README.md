# Software for the UCIe controller

This folder contains a C driver that needs no operating system and no libraries. This file
describes:

- [Files](#files)
- [Features](#features)
- [Adding the driver to a program](#adding-the-driver-to-a-program)
- [Polling and interrupts](#polling-and-interrupts)
- [Example for an Iris chip](#example-for-an-iris-chip)
- [Generating the register header](#generating-the-register-header)
- [Changing the driver](#changing-the-driver)

## Files

```
software/
  ucie_link.h               // functions and types of the driver, with a description of each
  ucie_link.c               // the driver
  ucie_regs.h               // all registers and fields, generated from the Chisel code
  examples/
    iris_bring_up.c         // complete bring-up of both links of an Iris chip
  .clang-format             // settings of the code formatter
```

[docs/software.md](../docs/software.md) describes each feature with its sequence and registers.

## Features

| Task | Functions |
|---|---|
| Settings for speed, width, tuning and the properties of both PHYs | `ucie_link_get_config`, `ucie_link_set_config`, `ucie_link_set_target` |
| Bring-up | `ucie_link_hold`, `ucie_link_release`, `ucie_link_start`, `ucie_link_wait_up` |
| Tuning of the PHY during training | `ucie_link_tune` |
| Status | `ucie_link_get_status`, `ucie_link_is_up` |
| Retrain, take down, recover | `ucie_link_retrain`, `ucie_link_request`, `ucie_link_recover` |
| Errors and interrupts | `ucie_link_take_errors`, `ucie_link_take_events`, `ucie_link_enable_interrupts` |
| Runtime recalibration and link test | `ucie_link_recal_begin`, `ucie_link_test_lane` |
| Registers of the remote die, also with another controller | `ucie_link_remote_read`, `ucie_link_remote_write`, `ucie_link_find_block` |

Functions that can fail return `UCIE_LINK_OK` or the reason. Each wait has a limit in microseconds.

## Adding the driver to a program

1. **Compile** `ucie_link.c` with `software/` in the include path. The code is C11 and also
   builds with `-std=gnu99`, as used by Chipyard and Iris:

   ```sh
   riscv64-unknown-elf-gcc -O2 -Isoftware -c software/ucie_link.c -o ucie_link.o
   ```

2. **Connect the driver to the chip.** One `struct ucie_link` for each link holds the address
   of its registers and the functions that access them:

   ```c
   #include "ucie_link.h"

   static uint32_t read32(void *context, uintptr_t address)
   {
   	return *(volatile uint32_t *)address;
   }

   static void write32(void *context, uintptr_t address, uint32_t value)
   {
   	*(volatile uint32_t *)address = value;
   }

   static struct ucie_link link = {
   	.base = 0x200000,
   	.read32 = read32,
   	.write32 = write32,
   	.time_us = timer_microseconds, /* a function of the chip */
   };
   ```

   | Member | Contents |
   |---|---|
   | `base` | Address of the registers of the link. The region must be uncached |
   | `read32`, `write32` | Access to one 32-bit register |
   | `time_us` | Time in microseconds, 64 bits wide so that it does not wrap |
   | `idle` | Optional. Called during every wait, for example to run the tuner |
   | `context` | Optional pointer of the program. The driver passes it as the first argument to the functions above, so that one function can serve several links |

3. **Supply the PHY functions** in `struct ucie_link_tuner_ops`, if software tunes the PHY. See
   [Tuning](../docs/software.md#tuning).
4. **Bring up the link** on both dies with the sequence in [Bring-up](../docs/software.md#bring-up).

## Polling and interrupts

| | Use | How |
|---|---|---|
| Polling | Any time, required for bring-up with software tuning | Functions that wait read the status registers and call `idle` in between |
| Interrupts | After bring-up, for link events, errors and lost words | `ucie_link_enable_interrupts` turns the lines on |

[Polling and interrupts](../docs/software.md#polling-and-interrupts) shows a main loop and an
interrupt handler.

> [!WARNING]
> The driver has no locks. Only one thread may use a link at a time, and an interrupt handler counts
> as one. Mask the interrupt around the calls of the main program, or let the handler only record
> the line, as in the example.

## Example for an Iris chip

`examples/iris_bring_up.c` calibrates and sets up the PHY, starts the clocks and trains both links
at 16 GT/s with software tuning. It needs `ucie.h` and `mmio.h` of the Iris software. Call it once
on each chip:

```c
int iris_bring_up(void); /* returns the number of links that are not up */
```

The [PhyTest bring-up guide](../docs/phytest_bringup.md) explains the registers of the PHY:

| Function | Task | Guide |
|---|---|---|
| `calibrate_zq` | Finds the codes of drivers and terminations | [Section 6.10](../docs/phytest_bringup.md#610-zq-calibration) |
| `set_up_clocks` | Starts the PLL and fills the table of data rates | [Step 2](../docs/phytest_bringup.md#step-2-clocks-for-the-ucie-domains), [step 5](../docs/phytest_bringup.md#step-5-line-rate-and-sampling-phase) |
| `set_up_phy` | Turns on the Lanes and connects them to the controller | [Step 12](../docs/phytest_bringup.md#step-12-hand-the-link-to-the-ucie-controller) |
| `serve_clock` | Releases the clock after a change of the data rate | [Section 1.7](../docs/phytest_bringup.md#17-pll-lock-decided-by-software) |
| `steps`, `apply`, `calibrate` | Move the clock during training | [Step 12](../docs/phytest_bringup.md#step-12-hand-the-link-to-the-ucie-controller) |

> [!IMPORTANT]
> `SLOW_TAPS` and the edge of the clock gate are values of the simulation models. Find those of
> the chip with [step 11](../docs/phytest_bringup.md#step-11-the-gated-forwarded-clock).

For a chip with another PHY, replace these functions. If only the remote has another PHY, remove
the line that sets `UCIE_TX_CLK_DIRECT` and set `remote_postamble_words` to its need.

## Generating the register header

Generate `ucie_regs.h` again after a change of the register map, the number of Lanes or the
interrupts:

```sh
cd scala
./mill runMain edu.berkeley.cs.uciedigital.regs.GenUcieRegHeader \
  ../software/ucie_regs.h lanes=16 interrupts=true
```

| Argument | Values | Default |
|---|---|---|
| Path | Output file, relative to `scala/` | Required |
| `lanes` | 16 or 8 | 16 |
| `interrupts` | `true` or `false` | `false` |

## Changing the driver

The code follows the
[Linux kernel coding style](https://docs.kernel.org/process/coding-style.html). Format it before
each commit:

```sh
cd software
clang-format -i ucie_link.h ucie_link.c examples/*.c                  # format
clang-format --dry-run -Werror ucie_link.h ucie_link.c examples/*.c   # check only
```

A new function requires a comment in `ucie_link.h` and an entry in
[docs/software.md](../docs/software.md).
