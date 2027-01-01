/*
 * Trains both links of an Iris chip at 16 GT/s.
 *
 * Call iris_bring_up() on one hart of each chip. The links of a pair train
 * together, so the other chip may start up to 30 seconds later. The registers
 * of the PHY come from ucie.h, which the Iris build generates.
 *
 * docs/phytest_bringup.md explains the setup of the PHY. SLOW_TAPS and the edge
 * of the clock gate are values of the simulation models. Steps 5 and 11 there
 * find those of a chip.
 */
#include <stdint.h>
#include <stdio.h>

#include <riscv-pk/encoding.h>

#include "mmio.h"
#include "ucie.h"
#include "ucie_link.h"

#define CORE_MHZ 500
#define TRAIN_LIMIT_US 30000000

#define PHY_LANES 20 /* data, Valid, Track and the two clocks */
#define CLOCK_STEPS 32
#define TAPS_PER_STEP 2
#define SLOW_TAPS 25 /* centers the clock at 4 GT/s */
#define POLLS 65536

/* UCB-"BAR" */
#define UCB_BAR_VENDOR_ID 0xba12

struct iris_link {
	const char *name;
	uintptr_t base;
	struct ucie_link link;
	struct ucie_link_tuner tuner;
};

static struct iris_link links[] = {
	{ .name = "ucie0", .base = 0x200000 },
	{ .name = "ucie1", .base = 0x220000 },
};

#define N_LINKS (sizeof(links) / sizeof(links[0]))

static uint32_t read32(void *context, uintptr_t address)
{
	(void)context;
	return reg_read32(address);
}

static void write32(void *context, uintptr_t address, uint32_t value)
{
	(void)context;
	reg_write32(address, value);
}

static uint64_t time_us(void *context)
{
	(void)context;
	return rdcycle() / CORE_MHZ;
}

/* After a switch to another PLL the clock waits until software sees it lock */
static void serve_clock(uintptr_t base)
{
	if (reg_read64(base + UCIE_CLK_CFG_BUSY) &&
	    reg_read64(base + UCIE_CLK_CFG_UNGATE_SRC) ==
		    UCIE_CLK_UNGATE_SRC_MMIO)
		pll_lock_ungate(base);
}

/* One hart trains both links, so each wait serves both */
static void idle(void *context)
{
	(void)context;
	for (size_t i = 0; i < N_LINKS; i++) {
		serve_clock(links[i].base);
		ucie_link_tune(&links[i].link, &links[i].tuner);
	}
}

/*
 * Forwarded clock is all that moves. Each speed needs its own delay, first
 * for Valid and then against the data.
 */
static unsigned steps(void *context, uint32_t state)
{
	(void)context;
	switch (state) {
	case UCIEREG_STATE_MBTRAIN_VALTRAINCENTER:
	case UCIEREG_STATE_MBTRAIN_DATATRAINCENTER1:
		return CLOCK_STEPS;
	default:
		return 0;
	}
}

static bool clock_settles(uintptr_t base)
{
	for (int i = 0; i < POLLS; i++)
		if (!reg_read64(base + UCIE_CLK_CFG_BUSY))
			return true;
	return false;
}

static void move_clock(const struct iris_link *iris, unsigned taps)
{
	reg_write64(iris->base + UCIE_CLK_PHASE_SEL, (1ull << taps) - 1);
	if (!clock_settles(iris->base))
		printf("%s: the clock's delay did not move\n", iris->name);
}

static void apply(void *context, uint32_t state, unsigned step)
{
	(void)state;
	move_clock(context, step * TAPS_PER_STEP);
}

/* Training that failed leaves the delay of its last step */
static void calibrate(void *context, uint32_t state)
{
	if (state == UCIEREG_STATE_MBINIT_CAL)
		move_clock(context, SLOW_TAPS);
}

static const struct ucie_link_tuner_ops phy = {
	.steps = steps,
	.apply = apply,
	.calibrate = calibrate,
};

/*
 * Codes of the drivers and terminations, measured against the external 50 ohm
 * resistor on the ZQ bump. Only ucie0 has the calibration, and both links use
 * its codes. It needs all Lanes idle and a chip clock of 500 MHz or less.
 */
struct zq_codes {
	bool valid;
	uint64_t termination, pull_up, pull_down;
};

static struct zq_codes calibrate_zq(void)
{
	struct zq_codes codes;
	uint64_t done, saturated;

	zq_calibrate(links[0].base, &done, &saturated, &codes.termination,
		     &codes.pull_up, &codes.pull_down);
	codes.valid = done && !zq_bad_steps(saturated, codes.termination,
					    codes.pull_up, codes.pull_down);
	if (!codes.valid)
		printf("No ZQ resistor found, all drivers at full strength\n");
	return codes;
}

/* PLL and divider of each speed, and 4 GT/s to begin with */
static int set_up_clocks(const struct iris_link *iris)
{
	static const struct {
		uint8_t main_clock, divider, plls;
	} rates[] = {
		[UCIEREG_SPEED_4] = { 0, 2, 2 },
		[UCIEREG_SPEED_8] = { 0, 1, 2 },
		[UCIEREG_SPEED_12] = { 1, 1, 3 },
		[UCIEREG_SPEED_16] = { 0, 0, 2 },
		[UCIEREG_SPEED_24] = { 1, 0, 3 },
		[UCIEREG_SPEED_32] = { 2, 0, 2 },
	};
	uintptr_t base = iris->base;

	reg_write64(base + UCIE_CLK_GATE_EDGE_SEL, 1);
	set_global_delay(base, SLOW_TAPS);
	set_main_clk_locked(base, 0, 2);
	for (uint32_t i = 0; i < sizeof(rates) / sizeof(rates[0]); i++)
		set_rate_cfg(base, i, rates[i].main_clock, rates[i].divider,
			     rates[i].plls);
	set_freq_sel_auto(base, 1);
	if (!clock_settles(base)) {
		printf("%s: the clocks did not start\n", iris->name);
		return UCIE_LINK_TIMEOUT;
	}
	set_ungate_src(base, UCIE_CLK_UNGATE_SRC_MMIO, 0);
	return UCIE_LINK_OK;
}

/* Hands the Lanes to the controller, which is still in reset */
static void set_up_phy(uintptr_t base, const struct zq_codes *codes)
{
	uintptr_t tile;
	uint64_t delay;

	reg_write64(base + UCIE_RST, 0);

	/*
	 * Dividers power up in one of four states. In one of them a stopped
	 * clock misses the start of every burst, so let it run throughout. The
	 * spec wants it to stop. For a chip with another PHY, remove this and
	 * find the clock's delay with step 11 of the guide.
	 */
	reg_write64(base + UCIE_TX_CLK_DIRECT, 1);
	set_clk_en(base, 0);
	set_rx_clk_en(base, 0);
	reset_dividers(base);
	for (int lane = 0; lane < PHY_LANES; lane++) {
		tile = base + UCIE_TXCTL + lane * UCIE_TXCTL_WIDTH +
		       UCIE_TXCTL_TILE_OFS;
		delay = reg_read64(tile) & UCIE_TX_CTL_DELAY_MASK;
		reg_write64(tile, delay | (UCIE_ENABLE_TX_CTL &
					   ~UCIE_TX_CTL_DELAY_MASK));
		set_rx_termination(base, lane, UCIE_RX_TERMINATION);
	}
	reg_write64(base + UCIE_RX_TERM_FROM_RATE_TABLE, 0);
	if (codes->valid)
		zq_apply(base, codes->termination, codes->pull_up,
			 codes->pull_down);
	reg_write64(base + UCIE_TX_CLK_POSTAMBLE, 0x30);
	reg_write64(base + UCIE_CONTROLLER_SEL, UCIE_CONTROLLER_SEL_UCIE);
	reset_datapath(base);
	set_clk_en(base, 1);
	set_rx_clk_en(base, 1);
	reg_write64(base + UCIE_CLK_PHASE_FROM_TABLE, 0);
	reg_write64(base + UCIE_CLK_PHASE_AUTO_APPLY, 1);
}

static int set_up_link(struct iris_link *iris, const struct zq_codes *codes)
{
	struct ucie_link_config config;
	int result;

	iris->link = (struct ucie_link){
		.base = iris->base,
		.read32 = read32,
		.write32 = write32,
		.time_us = time_us,
		.idle = idle,
	};
	iris->tuner = (struct ucie_link_tuner){ .ops = &phy, .context = iris };

	ucie_link_hold(&iris->link);
	set_up_phy(iris->base, codes);

	ucie_link_get_config(&iris->link, &config);
	config.speed = UCIEREG_SPEED_16;
	config.tuning = UCIE_LINK_TUNE_SOFTWARE;
	config.retries = 1023; /* the other chip can start later */
	config.skip_repairclk = 1;
	config.vendor_id = UCB_BAR_VENDOR_ID;
	result = ucie_link_set_config(&iris->link, &config);
	if (result)
		return result;
	return ucie_link_report_errors(&iris->link,
				       UCIEREG_UNCORR_ERR_MASK_VALUE_RESET,
				       UCIEREG_UNCORR_ERR_SEVERITY_VALUE_RESET,
				       UCIEREG_CORR_ERR_MASK_VALUE_RESET);
}

static void print_link(const struct iris_link *iris, int result)
{
	struct ucie_link_status status;
	struct ucie_link_errors errors;

	ucie_link_get_status(&iris->link, &status);
	if (result == UCIE_LINK_OK) {
		printf("%s: up at %u GT/s with %u Lanes, clock at %d taps\n",
		       iris->name, ucie_link_speed_gts(status.speed),
		       ucie_link_width_lanes(status.width),
		       __builtin_popcountll(
			       reg_read64(iris->base + UCIE_CLK_PHASE_SEL)));
		return;
	}
	ucie_link_take_errors(&iris->link, &errors);
	printf("%s: not up, result %d, state %u after %u, errors %x %x %x\n",
	       iris->name, result, (unsigned)status.state,
	       (unsigned)status.before[0], (unsigned)errors.uncorr,
	       (unsigned)errors.corr, (unsigned)errors.phy);
}

/* Returns the number of links that are not up */
int iris_bring_up(void)
{
	struct zq_codes codes = calibrate_zq();
	int result[N_LINKS];
	int failed = 0;

	for (size_t i = 0; i < N_LINKS; i++) {
		result[i] = set_up_clocks(&links[i]);
		if (!result[i])
			result[i] = set_up_link(&links[i], &codes);
		if (result[i]) {
			printf("%s: setup failed, result %d\n", links[i].name,
			       result[i]);
			return N_LINKS;
		}
	}

	/* Start both before waiting, as the other chip may wait for either */
	for (size_t i = 0; i < N_LINKS; i++)
		ucie_link_release(&links[i].link);
	for (size_t i = 0; i < N_LINKS; i++)
		while (ucie_link_start(&links[i].link) == UCIE_LINK_REFUSED)
			idle(NULL);
	for (size_t i = 0; i < N_LINKS; i++) {
		result[i] = ucie_link_wait_up(&links[i].link, TRAIN_LIMIT_US);
		print_link(&links[i], result[i]);
		failed += result[i] != UCIE_LINK_OK;
	}
	return failed;
}
