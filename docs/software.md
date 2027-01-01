# Using the controller from software

This file describes:

- [Registers](#registers)
- [Bring-up](#bring-up)
- [Settings](#settings)
- [Settings for a remote](#settings-for-a-remote)
- [Speed and width](#speed-and-width)
- [Tuning](#tuning)
- [Status](#status)
- [Retrain, take down, recover](#retrain-take-down-recover)
- [Errors](#errors)
- [Polling and interrupts](#polling-and-interrupts)
- [Runtime link test](#runtime-link-test)
- [Runtime recalibration](#runtime-recalibration)
- [Registers of the remote](#registers-of-the-remote)
- [Debug](#debug)

The driver `software/ucie_link.c` implements every sequence below, and
`software/examples/iris_bring_up.c` trains the two links of an Iris chip with it. The examples
assume a `struct ucie_link` set up as in the [driver README](../software/README.md).

## Registers

Registers are named as in `software/ucie_regs.h`, without the prefix `UCIEREG_`. Offsets start at
the base address of the link.

| Offset | Block |
|---|---|
| 3C00h | Controls of the chip, not accessible to the remote |
| 4000h | UCIe Link DVSEC, with Link Control, Link Status and the mailbox |
| 5000h | D2D/PHY registers of the specification |
| 7000h | PHY vendor block, with tuning, timers and the properties of the PHY |
| 8000h | Adapter vendor block |

- **Clock:** all registers run on the 800 MHz control clock. An access hangs while it is stopped.
- **Status bits:** writing 1 clears a bit. Write back only the bits that were read, or a new event
  is lost.
- **Resets:** `LINK_RESET` clears the registers that are not sticky. In the header, an S after the
  access type marks a sticky field. A controller reset keeps all settings.

The driver has functions for sequences and macros for single registers:

```c
uint32_t status = ucie_link_read(link, UCIEREG_PHY_STATUS);
bool terminated = UCIE_LINK_GET(status, PHY_STATUS_RX_TERM_STATUS);
```

## Bring-up

Both dies run the same steps:

1. Start the clocks and set up the PHY, with the controller in reset. For the PHY of this
   repository, follow steps 2 to 5 and
   [12](phytest_bringup.md#step-12-hand-the-link-to-the-ucie-controller) of the
   [PhyTest bring-up guide](phytest_bringup.md).
2. Clear the values of an earlier use.
3. Write the settings.
4. Release the controller. It now joins a training that the remote starts.
5. Start the training, unless the remote already did.
6. Wait until the link is up.

```c
int bring_up(struct ucie_link *link)
{
	struct ucie_link_config config;
	int result;

	ucie_link_hold(link);
	/* An old link still reads up for a moment */
	result = ucie_link_wait_down(link, 1000);
	if (!result)
		result = ucie_link_clear_registers(link);
	if (result)
		return result;

	/* Members that aren't named keep the values of the build */
	ucie_link_get_config(link, &config);
	config.speed = UCIEREG_SPEED_16;
	config.tuning = UCIE_LINK_TUNE_SOFTWARE;
	config.remote_postamble_words = 4;
	result = ucie_link_set_config(link, &config);
	if (result)
		return result;

	ucie_link_release(link);
	result = ucie_link_start(link);
	if (result && result != UCIE_LINK_IS_UP)
		return result;
	return ucie_link_wait_up(link, ucie_link_training_limit(link));
}
```

Every wait calls `idle`, an optional function of the program, for example to run the tuner. With
several links, release and start all of them before the first wait, and serve them all in `idle`.

> [!NOTE]
> Everything before MBTRAIN runs at 4 GT/s without tuning. The delay of the transmit clock in the
> PHY sets the sampling point and has to be found once for each chip, see
> [step 11](phytest_bringup.md#step-11-the-gated-forwarded-clock).

The registers behind these steps:

- **`CONTROLLER_RST`** resets to 1. Set Raw Format Enable in `LINK_CTRL` before clearing it.
  Otherwise the dies have no common format, and `UNCORR_ERR_STATUS` shows an invalid parameter
  exchange.
- **Start** begins a training only when it changes from 0 to 1. On a link that is up, it takes the
  link down through LinkError and trains again. Write it only if Link Status is 0 and the state in
  `ERR_LOG0_M0` is RESET or TRAINERROR.
- **Target speed and width** share a register with Start. Write them first, and with byte writes the
  byte with Start last.
- **`LINK_RESET`** also clears the targets, `PHY_CTRL`, the interrupt enables and Raw Format Enable.
  Do not set it during a training.

A training stays in RESET for the first 4 ms.

### Failed trainings

| Cause | Symptom | Solution |
|---|---|---|
| The remote is missing | Start reads 0, the state is TRAINERROR and `ERR_LOG1_M0` has the state timeout, 8 ms after the start | `ucie_link_recover`, or `retries` |
| Both dies retry with a constant offset | Every try fails | See below |
| One die started much later | The first one times out | Start the late die once the pattern of the other one has ended |
| LINKINIT times out because the remote does not request Active | LinkError, even with retries left | A new start |

**Two dies with a constant offset:** a failed die spends 16 ms in LinkError and 4 ms in RESET, then
listens for 8 ms, so the dies can miss each other in every round. Two solutions:

- **Wait in software:** one die, always the same, waits 24 ms before each try, which is LinkError
  plus one timeout. A wait shorter than LinkError has no effect.
- **Retry in hardware:** both dies set `retries` to 2 or more and start again 4 ms after a failure.
  They then miss each other only if one begins in the last microsecond of the 8 ms of the other.
  With clocks from one source this can repeat in every round, unless one die sets `RESET_TIMING` to
  5 ms.

## Settings

`struct ucie_link_config` holds the settings. Write them while the link is down. They take effect
with the next training from RESET. `ucie_link_set_config` checks all values before it writes any.

| Member | Register | Notes |
|---|---|---|
| `speed`, `module_width` | `LINK_CAP` | Advertised to the remote. A value above the build is refused |
| `width` | `LINK_CTRL` | x4 cannot be requested |
| `tuning` | `TRAIN_MODE` | See [Tuning](#tuning) |
| `retries` | `RETRY_TRAINING` | 10 bits wide, ignores byte writes. See [Failed trainings](#failed-trainings) |
| `skip_repairclk` | `REPAIR_CLK_BYPASS` | Reports all clock Lanes as good, for a chip that sets the receive clock by hand instead of using the clock detector of the PHY. Keep it set until the link is up. See [section 8.5](phytest_bringup.md#85-clock-repair-mbinitrepairclk) |
| `has_tx_eq`, `tx_eq`, `tx_swing` | `PART_CAPABILITY`, `PHY_CTRL` | 24 and 32 GT/s need `has_tx_eq` |
| `tx_adjust` | `PART_CAPABILITY`, `PHY_CTRL` | Needed on both dies for [runtime recalibration](#runtime-recalibration) with adjustment |
| `free_running_clock`, `quadrature_clock` | `PART_CAPABILITY`, `PHY_CTRL` | Clock that this die requests from the remote for its Receiver |
| `rx_term_at_rate` | `LINK_TERMINATION` | 0 makes it an unterminated part |
| `tx_words_in_phy`, `rx_words_in_phy` | `PHY_WORDS` | See below |
| `vendor_id` | `VENDOR_ID` | Resets to the ID of the build, D2DEh of the UCIe Consortium if the chip maker has none |

`tx_words_in_phy` and `rx_words_in_phy` are the words that the PHY holds. Change them only if the
chip differs from the build:

- **Too few receive words:** good tests fail.
- **Too many receive words:** a test can pass although words are missing.
- **Too few transmit words:** the end of a pattern is cut off.

## Settings for a remote

The remote does not send these properties in any message. Take them from its data sheet.

| Member | Register | Meaning |
|---|---|---|
| `remote_rx_terminated`, `remote_rx_term_at_rate` | `LINK_INTEGRATION`, `LINK_TERMINATION` | Select the level of the idle Lanes of this die |
| `remote_postamble_words` | `LINK_INTEGRATION` | Clock after each burst, in words. 0 selects the 16 UI of the specification |
| `park_clock_low` | `LINK_INTEGRATION` | Always parks a stopped clock low, which deviates from the specification |

### A remote with the PHY of this repository

After a burst, the Receiver of this PHY needs 127 UI of clock plus its largest receive delay, more
than the 16 UI of the specification. With less, tests fail and words are lost.

| Largest delay in the remote | Least postamble | Recommended |
|---|---|---|
| 0 | 4 words of 32 UI | 5 |
| 64 UI | 6 | 7 |

With the recommended number the Receiver compares every word of a test and detects a missed start.
[Section 8.2](phytest_bringup.md#82-the-postamble-a-burst-needs) derives the values.

A die with this PHY needs the same from its remote, or sets `free_running_clock`.

## Speed and width

A link uses the lower speed of the two dies and a width that both have. A training with errors can
reduce both, which `LINK_STATUS` shows as a changed bandwidth.

`ucie_link_set_target` requests less than the settings allow. To change a link that is up:

1. Call `ucie_link_set_target` and then `ucie_link_restart` on one die. The link goes down through
   LinkError and loses its data.
2. Call `ucie_link_wait_down` and then `ucie_link_recover` on the remote.

**After a controller reset of one die** with the link up, the remote can still show the old link and
needs `ucie_link_restart`. It then stays in LinkError and RESET for 20 ms. The die that was reset
waits 16 ms between its release and its start, otherwise the two miss each other.

## Tuning

`TRAIN_MODE` selects how the PHY is tuned. The hardware reads it in RESET.

| `tuning` | Bits | Result |
|---|---|---|
| `UCIE_LINK_TUNE_NONE` | None | 4 GT/s with the reset settings of the PHY |
| `UCIE_LINK_TUNE_FULL_RATE` | `HW_FULL_RATE` | Target speed, with a PHY that was set up for all speeds before |
| `UCIE_LINK_TUNE_SOFTWARE` | `SW_JOBS_EN` | Software tests and adjusts the PHY in each state |

Software tuning needs a call of `ucie_link_tune` every 10 us, from the start until the link is up
and in each retrain. Call it from `idle`:

```c
extern const struct ucie_link_tuner_ops my_phy;
static struct ucie_link_tuner tuner = { .ops = &my_phy };

/* The idle function of a link whose context is the link itself */
void serve(void *link)
{
	ucie_link_tune(link, &tuner);
}
```

`struct ucie_link_tuner_ops` connects the tuner to the PHY. In each state it tests all steps,
selects the middle of the longest passing run and tests it again. `failed` has one bit for each
state in which no step passed or the last test failed. `ucie_link_get_remote_edges` returns the eye
of this die as measured by the remote.

### A tuner without the driver

The training waits in each state that can be tuned, until the state timeout of 8 ms. Software polls
and performs the first step that applies:

1. **`CAL_STATUS` is pending:** calibrate and write `CAL_CTRL`. Read the state after `CAL_STATUS`.
   In MBINIT.CAL, return the PHY to its settings for 4 GT/s, as a failed training leaves the step
   that it tried last.
2. **`TRAIN_STS` has a phase request:** move the clock and write Phase Done to `TRAIN_CTRL`.
3. **A sweep is waiting:** the remote sweeps over the clock of this die, and its result of each step
   is in the queue. Move the clock and write Repeat. After the last step write `TRAIN_EDGES`, then
   Finish.
4. **The state waits for a job:** set the PHY and write `TRAIN_JOB` with the state from `TRAIN_STS`.
   The result arrives in a queue of 8. Read `TRAIN_RESULT_LO` and `TRAIN_RESULT_HI`, then write FIFO
   Pop.
5. **All steps are tried:** set the best one and write Finish.

Rules for a tuner:

- **Queue:** empty it in RESET (`ucie_link_drop_results`). It can hold results of a failed training,
  also after a retry of the hardware.
- **Failures in a row:** with a clock that stops, a step that corrupts Valid can also fail the next
  test. Repeat a test that fails directly after another, and test the selected step again at the
  end.
- **Half width:** Aggregate Pass can stay 0 in a sweep of the remote. Use the bits of the active
  Lanes.
- **Hold:** change nothing in the PHY while Tx Hold or Rx Hold is 1.
- **Finish** also answers a waiting sweep, with old edges. Read `TRAIN_STS` again directly before
  it.
- **Required tests:** at least one in VALTRAINCENTER, DATATRAINCENTER1 and DATATRAINCENTER2.
- **Clock phase:** center the clock in VALTRAINCENTER at each rate, also after a speed degrade. The
  phase of another rate is not valid, and without a passing one, later tests at that rate say
  nothing about the Lanes.
- **Late jobs:** a job for a state that has ended is refused, as `TRAIN_STS` shows.

## Status

`ucie_link_get_status` collects these registers:

| Register | Content |
|---|---|
| `LINK_STATUS` | Up, training, speed, width and format. The last three are valid only while up. A retrain counts as up |
| `ERR_LOG0_M0`, `ERR_LOG1_M0` | The training state and the three before, `STATE_` in the header |
| `LANE_MAP_LO_M0` | One bit for each Lane that receives |
| `PHY_STATUS`, `PARAM_STATUS` | What the remote advertised |
| `HEADER_LOG2` | Parameter Exchange Successful, valid while up and not training |

## Retrain, take down, recover

| Goal | Call | Notes |
|---|---|---|
| Retrain a link that is up | `ucie_link_retrain` | Data waits. Both dies log a correctable error |
| Train again from RESET | `ucie_link_restart`, `ucie_link_recover` on the remote | Data is lost |
| Take the link down | `ucie_link_request` | LinkReset, Disabled or LinkError |

To take a link down and bring it up again:

1. Call `ucie_link_request`. The request holds as long as its bit in `PROTO_CTRL` is 1.
2. Call `ucie_link_wait_down` on both dies.
3. Call `ucie_link_request` with `UCIE_LINK_TO_NONE` on each die that made a request, or the
   training of the other die times out.
4. Call `ucie_link_start` on both dies. After LinkReset and Disabled, the training
   of one die does not start the other.

> [!IMPORTANT]
> With TileLink over the link, turn `UCIE_CREDIT_FLOW_ENABLE` of `ucie.h` off and on again on both
> dies after each LinkError and each controller reset, before new traffic and with no request open.
> Otherwise credits are lost. A request that was lost with the link stays open until the chip is
> reset, and its effect is unknown.

## Errors

| Register | Content |
|---|---|
| `LINK_STATUS` | One bit each for correctable, non-fatal and fatal |
| `UNCORR_ERR_STATUS`, `HEADER_LOG2` | Uncorrectable errors and their reason |
| `CORR_ERR_STATUS` | Correctable errors |
| `ERR_LOG1_M0` | Errors of the PHY |
| `PL_ERROR_STATUS` | A received word had an error. Raw Format cannot repeat it |
| `SIDEBAND_FAULTS` | Faults of the sideband, cleared only by a controller reset |

After reset all errors are masked, so they are logged but do not reach `LINK_STATUS`.
`ucie_link_report_errors` sets the masks and the severity.

`ucie_link_take_errors` reads and clears the logs in this order:

1. The three bits of `LINK_STATUS`, so that a new error sets its bit again.
2. `HEADER_LOG2`, which is valid only until its status is cleared.
3. The other logs.

Of `SIDEBAND_FAULTS` it reports only the bits that are new since the link came up, as a remote that
was reset during bring-up can leave one set. A parity error between Adapter and PHY counts as an
internal error and needs a controller reset.

## Polling and interrupts

The driver works with polling alone. Interrupts can replace part of it:

| Task | Polling | Interrupts |
|---|---|---|
| Bring-up and tuning | `ucie_link_wait_up`, which calls `idle` and so the tuner | Not sufficient. A finished test raises an interrupt, a calibration or a sweep does not |
| Link up or down, changed bandwidth | `ucie_link_is_up`, `ucie_link_get_status`, `ucie_link_take_events` | `IRQ_LINK_EVENT` |
| Errors | `ucie_link_take_errors` | `IRQ_LINK_ERROR`, `IRQ_PL_ERROR` |
| Retrain that the remote or an error starts | `ucie_link_tune` at least every 8 ms, then every 10 us | `IRQ_LINK_ERROR`, as each retrain logs a correctable error. Then poll until it ends |

### Polling

Functions without a time limit return at once and fit into a main loop:

```c
void poll_link(struct ucie_link *link)
{
	struct ucie_link_errors errors;

	ucie_link_tune(link, &tuner); /* only does something in a training */
	ucie_link_take_errors(link, &errors);
	if (errors.uncorr || errors.lost_word)
		report(link, &errors);
	if (ucie_link_take_events(link) && !ucie_link_is_up(link))
		link_went_down(link);
}
```

### Interrupts

A build with interrupts has four lines for each link, enabled by `ucie_link_enable_interrupts`. Each
is a level that stays high until its cause is cleared.

| Line | Cause | Cleared by |
|---|---|---|
| `IRQ_LINK_EVENT` | Link up or down, changed bandwidth | `ucie_link_take_events` |
| `IRQ_LINK_ERROR` | The three error bits of `LINK_STATUS` | `ucie_link_take_errors` |
| `IRQ_TRAINING` | A finished test | `ucie_link_tune` or `ucie_link_take_result` |
| `IRQ_PL_ERROR` | A received word with an error | `ucie_link_take_errors` |

The driver uses no lock. The handler therefore only records the line, and the main program serves it
between its other calls. `mask_line` and `unmask_line` stand for the interrupt controller of the
chip.

```c
static volatile bool line_waits[4];

/* Called with the line that rose */
void handle_interrupt(uint32_t line)
{
	mask_line(line);
	line_waits[line] = true;
}

/* Called in the main loop */
void serve_interrupts(struct ucie_link *link)
{
	struct ucie_link_errors errors;
	uint32_t line;

	for (line = 0; line < 4; line++) {
		if (!line_waits[line])
			continue;
		line_waits[line] = false;
		if (line == UCIEREG_IRQ_LINK_EVENT) {
			ucie_link_take_events(link);
			if (!ucie_link_is_up(link))
				link_went_down(link);
		} else {
			ucie_link_take_errors(link, &errors);
			if (errors.uncorr || errors.lost_word)
				report(link, &errors);
			/* A retrain runs, and idle serves the tuner */
			if (errors.corr & UCIEREG_CORR_RETRAIN)
				ucie_link_wait_up(link, 100000);
		}
		unmask_line(line);
	}
}
```

Enable the lines once the link is up, and unmask the errors, see [Errors](#errors):

```c
ucie_link_report_errors(link, 0x3f, 0x2f, UCIEREG_CORR_RETRAIN);
ucie_link_enable_interrupts(link, 1u << UCIEREG_IRQ_LINK_EVENT |
					  1u << UCIEREG_IRQ_LINK_ERROR |
					  1u << UCIEREG_IRQ_PL_ERROR);
```

- The main loop has to repeat within the 8 ms of a training state, or a retrain that needs the tuner
  times out.
- A line can have no cause left, if an earlier call cleared it.
- A handler may call the driver directly if the main program masks the interrupt around its own
  calls on that link.

## Runtime link test

`ucie_link_test_lane` marks a Lane as bad, which leaves half the width, or holds it constant to
check that the training detects the fault. Its steps:

1. Wait until Busy in `RUNTIME_LINK_TEST_STATUS` is 0.
2. Write the Lane, Apply Repair, Inject if wanted and Start to `RUNTIME_LINK_TEST_CTRL` in one
   write. A retrain between two partial writes clears Start without a test.
3. Retrain, and repeat this while Busy stays 1.
4. Write 0 to `RUNTIME_LINK_TEST_CTRL`, or the fault returns with the next test.

Only a training from RESET restores the full width.

## Runtime recalibration

The remote sends its Track pattern while the link stays up and carries data.

1. **Begin:** `ucie_link_recal_begin` waits until the pattern arrives. Then calibrate the Receiver.
2. **Adjust, optional:** `ucie_link_recal_adjust` requests the remote to move its Transmitter in
   steps of 1/64 UI. Both dies need `tx_adjust`. Repeat it after `ADJUST_STALL`. Any other answer
   ends the recalibration.
3. **End:** `ucie_link_recal_end` is needed after a stall, after a timeout, or if nothing was
   adjusted.

A retrain ends the recalibration. The driver then returns `UCIE_LINK_REFUSED`, as `RECAL_STATUS` can
still show an older answer.

## Registers of the remote

`ucie_link_remote_read` and `ucie_link_remote_write` access the registers of the remote through the
mailbox:

```c
uint32_t errors;
int result = ucie_link_remote_read(link, UCIEREG_UNCORR_ERR_STATUS, &errors, 60000);
```

Another controller can have its register blocks at other addresses. Each call finds the block by its
identifier in the DVSEC locators of the remote:

| Registers | Identifier | Works with |
|---|---|---|
| DVSEC at 4000h, up to the locators | None, fixed place | Every remote |
| D2D/PHY block at 5000h | 0h | Every remote |
| PHY vendor block at 7000h | 3h | A remote with this controller and the same `vendor_id` |
| Adapter vendor block at 8000h | 2h | A remote with this controller and the same `vendor_id` |

With another vendor ID the call returns `UCIE_LINK_UNSUPPORTED` and changes nothing.

> [!IMPORTANT]
> Set `vendor_id` to an ID of the chip maker. Another vendor can have the same default D2DEh, and the
> driver cannot tell the two controllers apart.

For the vendor registers of another controller, find the block and access it with the offsets from
its manual:

```c
struct ucie_link_access access = {
	.opcode = UCIEREG_MAILBOX_MEM_READ32,
	.byte_enables = UCIEREG_MAILBOX_BE_32,
	.offset = 0x10,
};
int result = ucie_link_find_block(link, UCIE_LINK_BLOCK_PHY_VENDOR,
				  &access.locator, 60000);

if (!result)
	result = ucie_link_mailbox(link, &access, 10000);
```

Result of an access in special cases:

| Case | Result |
|---|---|
| Link is down | Ends as unsupported |
| Retrain | Waits |
| No answer | Ends as unsupported after 8 ms. After too many in a row it ends as aborted, and the link goes down |
| Remote that always stalls | The mailbox stays busy until the link goes down |
| Controller reset | An open access has to be repeated |
| Refused access | `HEADER_LOG1_LO` and `HEADER_LOG1_HI` hold its header |
| Controls at 3C00h | Not accessible |
| Settings that only the software of the remote may write | Read only |

## Debug

The driver has no functions for these registers. Write them while the link is down.

### Limits of the training tests

`TS4_M0` sets the number of wrong UI up to which a Lane passes. `TS3_LO_M0` excludes Lanes from the
comparison. This example permits 12 wrong UI and excludes Lane 7:

```c
ucie_link_write(link, UCIEREG_TS4_M0,
		UCIE_LINK_PUT(TS4_M0_MAX_ERR_PER_LANE, 12));
ucie_link_write(link, UCIEREG_TS3_LO_M0, 1u << 7);
```

The limit for all Lanes together has no effect, as the tests compare each Lane. A test can also fail
with every compared word correct, if

- the start of the pattern was found late,
- more words that resemble the pattern arrived before it than the PHY can hold,
- more words are missing at the end than the PHY can hold, or
- any word is missing and the last received word was idle.

### Another pattern

`TS1_M0` and `TS2_M0` replace the pattern of each test while the override bit is set. Both dies need
the same values. The bit is sticky, so clear it before a normal training.

```c
uint32_t mode = ucie_link_read(link, UCIEREG_TRAIN_MODE);

ucie_link_write(link, UCIEREG_TS1_M0,
		UCIE_LINK_PUT(TS1_M0_DATA_PATTERN, UCIEREG_PATTERN_LFSR) |
			UCIE_LINK_PUT(TS1_M0_TRAINING_MODE, 1) | /* bursts */
			UCIE_LINK_PUT(TS1_M0_BURST_COUNT, 256));
ucie_link_write(link, UCIEREG_TS2_M0,
		UCIE_LINK_PUT(TS2_M0_IDLE_COUNT, 128) |
			UCIE_LINK_PUT(TS2_M0_ITERATIONS, 16));
ucie_link_write(link, UCIEREG_TRAIN_MODE,
		mode | UCIE_LINK_MASK(TRAIN_MODE_TS_OVERRIDE_EN));
```

| Value | Rule |
|---|---|
| Pattern | Only `PATTERN_LFSR` and `PATTERN_LANE_ID` are built |
| Burst count | A multiple of 8 UI, or of 16 UI for the Lane ID. The reset value 4 is neither, and such a test ends in the 8 ms timeout. Without bursts it is the length of the whole pattern |
| Idle count | A multiple of 8 UI. If a burst does not end with a word, the idle time has to fill at least that word. With other values and an error limit above 0, a test can pass with more wrong UI on Valid than the limit |
| Iterations | At least 1 |

Behavior of tests with bursts:

- **Bursts of up to 144 UI** need the full postamble of the Receiver, in both directions. With less,
  a gated clock can put two bursts into one word, of which the Receiver finds one, and a good test
  fails.
- **Bursts of 8 UI, or 8 more than whole words:** one wrong UI at the start can fail the test for
  any limit.
- **Limit above 0:** wrong UI at the start count less if Valid was wrong there too. A test can pass
  with twice the limit on Valid, or with four times the limit on one Lane with the Lane ID.
- **16 correct iterations in a row:** a test for these needs bursts of whole words.

### Stop in a training

`PAUSE_MBINIT` or `PAUSE_MBTRAIN` in `PHY_INIT` stops the training in that state, and writing 1 to
Resume continues it. Set the stop on both dies, or the first message of the remote ends it.

```c
ucie_link_write(link, UCIEREG_PHY_INIT,
		UCIE_LINK_PUT(PHY_INIT_INIT_CONTROL, UCIEREG_PAUSE_MBTRAIN));
```

### Half width on a x16 module

Force x8 in `PHY_CTRL` trains only the lower Lanes. It requires a link without Lane reversal.

### Timers

The timers count control clocks, `BUILD_CLOCKS_PER_US` in a microsecond, and reset to the times of
the specification. It permits timeouts up to 50 percent longer, but not shorter. A normal link needs
no change.

| Register | Reset | Range |
|---|---|---|
| `TRAIN_TIMING` | 8 ms | 8 to 12 ms, or 0 for no limit |
| `HANDSHAKE_TIMING` | 8 ms | 8 to 12 ms. With 0, LinkError may not end |
| `RESET_TIMING` | 4 ms | 4 to 8 ms. With more, the pattern of the remote ends before this die listens |
| `LINK_ERROR_TIMING` | 16 ms | 16 ms or more, and above the handshake time |
| `ADAPTER_TIMING` | 8 ms | 8 to 12 ms, or 0 for no limit. No mailbox access may be open |

```c
ucie_link_write(link, UCIEREG_RESET_TIMING, 5000 * UCIEREG_BUILD_CLOCKS_PER_US);
```

A simulation can shorten all timers by the same factor on both dies. The parameter `sim` shortens
only RESET and LinkError. Use it for a single die, as two dies hang with it if one starts again on a
link that is up.
