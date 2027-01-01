/*
 * Driver of the UCIe controller.
 *
 * It works through the registers in ucie_regs.h and allocates nothing. Every
 * wait takes a limit in microseconds. docs/software.md explains the features,
 * and examples/iris_bring_up.c trains the links of a chip.
 *
 * Driver takes no lock. An interrupt handler counts as a second thread, so
 * mask the interrupt around the calls or only note the line in the handler.
 */
#ifndef UCIE_LINK_H
#define UCIE_LINK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "ucie_regs.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Functions that return int return one of these */
enum ucie_link_result {
	UCIE_LINK_OK = 0,
	UCIE_LINK_TIMEOUT, /* the limit was reached */
	UCIE_LINK_DOWN, /* needs a link that is up */
	UCIE_LINK_IS_UP, /* needs a link that is down */
	UCIE_LINK_BUSY, /* a training or an earlier request still runs */
	UCIE_LINK_FAILED, /* the training ended with an error */
	UCIE_LINK_REFUSED, /* the hardware didn't take the request */
	UCIE_LINK_BAD_VALUE, /* illegal argument, nothing was written */
	UCIE_LINK_UNSUPPORTED, /* this build or the remote doesn't have it */
	UCIE_LINK_ABORTED, /* the register access was given up */
	UCIE_LINK_EMPTY /* nothing to take */
};

/**
 * struct ucie_link - one link, zeroed and then filled in by the program
 * @base: address of the link's registers
 * @context: pointer of the program, passed to the functions below, so that one
 *           function can serve several links
 * @read32: reads a register
 * @write32: writes a register
 * @time_us: time in microseconds, which must not wrap at 32 bits
 * @idle: called in every wait, may be NULL and must not block for long
 * @faults_at_start: used by the driver
 */
struct ucie_link {
	uintptr_t base;
	void *context;
	uint32_t (*read32)(void *context, uintptr_t address);
	void (*write32)(void *context, uintptr_t address, uint32_t value);
	uint64_t (*time_us)(void *context);
	void (*idle)(void *context);
	uint32_t faults_at_start;
};

/*
 * For registers without a function here. Fields are named as in ucie_regs.h,
 * without UCIEREG_, as in UCIE_LINK_GET(word, LINK_STATUS_SPEED_ENABLED).
 */
#define UCIE_LINK_MASK(field) UCIEREG_##field##_MASK
#define UCIE_LINK_GET(word, field) \
	(((word) & UCIEREG_##field##_MASK) >> UCIEREG_##field##_SHIFT)
#define UCIE_LINK_PUT(field, value)                       \
	(((uint32_t)(value) << UCIEREG_##field##_SHIFT) & \
	 UCIEREG_##field##_MASK)

static inline uint32_t ucie_link_read(const struct ucie_link *link,
				      uint32_t reg)
{
	return link->read32(link->context, link->base + reg);
}

static inline void ucie_link_write(const struct ucie_link *link, uint32_t reg,
				   uint32_t value)
{
	link->write32(link->context, link->base + reg, value);
}

/* Who tunes the PHY during training */
enum ucie_link_tuning {
	UCIE_LINK_TUNE_NONE, /* nobody, the link comes up at 4 GT/s */
	UCIE_LINK_TUNE_FULL_RATE, /* nobody, all speeds are set up */
	UCIE_LINK_TUNE_SOFTWARE /* ucie_link_tune */
};

/**
 * struct ucie_link_config - settings of a link
 * @speed: highest speed to advertise and to train to, UCIEREG_SPEED_x
 * @module_width: Lanes that the package connects, UCIEREG_WIDTH_X8 or _X16
 * @width: width to train to, at most @module_width
 * @tuning: who tunes the PHY
 * @retries: trainings that the hardware repeats by itself
 * @skip_repairclk: switch, for a PHY that can't detect the clock Lanes
 * @has_tx_eq: switch, required above 16 GT/s
 * @tx_eq: switch, turns the equalization on
 * @tx_swing: code of the Tx voltage swing
 * @tx_adjust: switch, lets the dies adjust Tx in runtime recalibration
 * @free_running_clock: switch, for the clock that the remote sends
 * @quadrature_clock: switch, the same at 24 and 32 GT/s
 * @rx_term_at_rate: the local Rx termination, bit n for speed code n
 * @tx_words_in_phy: set by the build, changed only if the chip needs it
 * @rx_words_in_phy: the same for the Receiver
 * @vendor_id: ID in the vendor register blocks, the same on dies with the same
 *             vendor registers
 * @remote_rx_terminated: switch
 * @remote_rx_term_at_rate: as @rx_term_at_rate, for the remote's Receiver
 * @remote_postamble_words: clock after a burst, 0 is the 16 UI of the spec
 * @park_clock_low: switch, for a remote that needs it, not in the spec
 *
 * Switch is 0 or 1. No message tells the remote's four settings, so they
 * have to come from its data sheet.
 */
struct ucie_link_config {
	uint32_t speed;
	uint32_t module_width;
	uint32_t width;
	enum ucie_link_tuning tuning;
	uint32_t retries;
	uint32_t skip_repairclk;

	uint32_t has_tx_eq;
	uint32_t tx_eq;
	uint32_t tx_swing;
	uint32_t tx_adjust;
	uint32_t free_running_clock;
	uint32_t quadrature_clock;
	uint32_t rx_term_at_rate;
	uint32_t tx_words_in_phy;
	uint32_t rx_words_in_phy;
	uint32_t vendor_id;

	uint32_t remote_rx_terminated;
	uint32_t remote_rx_term_at_rate;
	uint32_t remote_postamble_words;
	uint32_t park_clock_low;
};

/*
 * Read the settings, change what differs and write them back. This only works
 * while the link is down and doesn't train. It ends an earlier
 * ucie_link_set_target. UCIE_LINK_UNSUPPORTED means more speed or width than
 * was built.
 */
void ucie_link_get_config(const struct ucie_link *link,
			  struct ucie_link_config *config);
int ucie_link_set_config(const struct ucie_link *link,
			 const struct ucie_link_config *config);

/* Asks for less than the settings allow, from the next training on */
int ucie_link_set_target(const struct ucie_link *link, uint32_t speed,
			 uint32_t width);

/* Holds the controller in reset. The registers keep their values. */
void ucie_link_hold(const struct ucie_link *link);

/*
 * Clears the registers that aren't sticky, before ucie_link_set_config. The
 * link has to be down.
 */
int ucie_link_clear_registers(const struct ucie_link *link);

/*
 * Ends the reset, once the PHY's clocks run. A training that the remote starts
 * takes this die along from here on.
 */
void ucie_link_release(struct ucie_link *link);

/*
 * Starts the training and returns. Both dies need a start. UCIE_LINK_REFUSED
 * means that a training of the remote has just failed, so call it again.
 */
int ucie_link_start(const struct ucie_link *link);

/* Waits for the end of the training. Call ucie_link_start first. */
int ucie_link_wait_up(struct ucie_link *link, uint32_t limit_us);

/* Waits until an old link is gone. 10000 us are enough. */
int ucie_link_wait_down(const struct ucie_link *link, uint32_t limit_us);

/* Time in us that a training can take, with timers and retries as they are */
uint32_t ucie_link_training_limit(const struct ucie_link *link);

/**
 * struct ucie_link_status - state of a link
 * @up: data can flow
 * @training: trains or retrains
 * @exchanged: the Adapters agreed, valid while up and not training
 * @raw_format: valid while up, like @speed and @width
 * @speed: UCIEREG_SPEED_x
 * @width: UCIEREG_WIDTH_x
 * @state: UCIEREG_STATE_x
 * @before: the three states before, latest first
 * @rx_lanes: one bit for each Lane in use
 * @lane_reversal: the remote's Lanes are connected in reverse
 * @width_degraded: the link is narrower than asked for
 * @rx_terminated: the local Receiver is terminated
 * @tx_eq: the local Tx equalization is on
 * @tx_adjust: both dies can adjust Tx in runtime recalibration
 * @remote_free_running: the remote asks for a clock that never stops
 * @remote_quadrature: the remote asks for quadrature clocks
 * @remote_swing_valid: @remote_swing is known
 * @remote_swing: the remote's code of its Tx voltage swing
 */
struct ucie_link_status {
	bool up;
	bool training;
	bool exchanged;
	bool raw_format;
	uint32_t speed;
	uint32_t width;
	uint32_t state;
	uint32_t before[3];
	uint32_t rx_lanes;
	bool lane_reversal;
	bool width_degraded;
	bool rx_terminated;
	bool tx_eq;
	bool tx_adjust;
	bool remote_free_running;
	bool remote_quadrature;
	bool remote_swing_valid;
	uint32_t remote_swing;
};

void ucie_link_get_status(const struct ucie_link *link,
			  struct ucie_link_status *status);
bool ucie_link_is_up(const struct ucie_link *link);

/* GT/s or Lanes of a code, 0 for an unknown one */
unsigned ucie_link_speed_gts(uint32_t speed);
unsigned ucie_link_width_lanes(uint32_t width);

/* Link can come back slower or narrower */
int ucie_link_retrain(const struct ucie_link *link, uint32_t limit_us);

/*
 * Takes a link that is up down through LinkError and trains it again, for
 * example at another speed. The other die calls ucie_link_wait_down and then
 * ucie_link_recover.
 */
int ucie_link_restart(const struct ucie_link *link);

enum ucie_link_request {
	UCIE_LINK_TO_RESET, /* LinkReset */
	UCIE_LINK_TO_DISABLED, /* Disabled */
	UCIE_LINK_TO_ERROR, /* LinkError */
	UCIE_LINK_TO_NONE /* takes the request back */
};

/*
 * Takes both dies down. The request holds until UCIE_LINK_TO_NONE, so call
 * ucie_link_wait_down in between. Each die then needs a start.
 */
void ucie_link_request(const struct ucie_link *link, enum ucie_link_request to);

/*
 * Reads and clears the errors of a link that went down and trains again. Call
 * it on both dies. errors may be NULL. UCIE_LINK_IS_UP means that nothing was
 * done, and ucie_link_wait_down then tells if that was the old link.
 *
 * Two dies that fail again and again can keep missing each other. Let one of
 * them, always the same, wait 24 ms before each try.
 */
struct ucie_link_errors;
int ucie_link_recover(struct ucie_link *link, struct ucie_link_errors *errors,
		      uint32_t limit_us);

/**
 * struct ucie_link_errors - what the error logs held
 * @correctable: a correctable error was reported in Link Status
 * @nonfatal: an uncorrectable one that isn't fatal
 * @fatal: a fatal one
 * @lost_word: a received word had an error
 * @uncorr: UCIEREG_UNCORR_x
 * @corr: UCIEREG_CORR_x
 * @phy: UCIEREG_ERR_LOG1_x
 * @first: bit number of the first error in @uncorr
 * @timeout_reason: valid with UCIEREG_UNCORR_ADAPTER_TIMEOUT
 * @timeout_state: the same
 * @overflow_reason: valid with UCIEREG_UNCORR_RX_OVERFLOW
 * @sideband_faults: faults since the link came up
 */
struct ucie_link_errors {
	bool correctable;
	bool nonfatal;
	bool fatal;
	bool lost_word;
	uint32_t uncorr;
	uint32_t corr;
	uint32_t phy;
	uint32_t first;
	uint32_t timeout_reason;
	uint32_t timeout_state;
	uint32_t overflow_reason;
	uint32_t sideband_faults;
};

/* Reads all error logs and clears what it has read */
void ucie_link_take_errors(const struct ucie_link *link,
			   struct ucie_link_errors *errors);

/* Which errors reach Link Status. Out of reset none does. */
int ucie_link_report_errors(const struct ucie_link *link, uint32_t uncorr,
			    uint32_t fatal, uint32_t corr);

/*
 * Turns on the lines in the mask, bit UCIEREG_IRQ_x, and the others off. In the
 * handler these calls make a line fall:
 *   LINK_EVENT             ucie_link_take_events
 *   LINK_ERROR, PL_ERROR   ucie_link_take_errors
 *   TRAINING               ucie_link_tune or ucie_link_take_result
 */
int ucie_link_enable_interrupts(const struct ucie_link *link, uint32_t lines);

/*
 * Reads and clears UCIEREG_LINK_STATUS_CHANGED_MASK, the link went up or down,
 * and UCIEREG_LINK_STATUS_HW_AUTON_BW_CHANGED_MASK, another speed or width
 */
uint32_t ucie_link_take_events(const struct ucie_link *link);

/*
 * Retrains with one Lane marked as bad, which leaves half the width. With
 * inject the Lane is held still instead, to see that the training finds it.
 * The full width comes back with the next training from RESET.
 */
int ucie_link_test_lane(const struct ucie_link *link, uint32_t lane,
			bool inject, uint32_t limit_us);

/*
 * Runtime recalibration of the local Receiver. The remote sends its Track
 * pattern from begin to end, and the link carries data meanwhile. adjust asks
 * the remote to move its Transmitter by up to 255 steps of 1/64 UI, and any
 * answer (UCIEREG_ADJUST_x) but a stall ends the recalibration. 10000 us are
 * enough for each. After a timeout ucie_link_recal_end has to follow.
 */
int ucie_link_recal_begin(const struct ucie_link *link, uint32_t limit_us);
int ucie_link_recal_adjust(const struct ucie_link *link, bool later,
			   uint32_t steps, uint32_t *answer, uint32_t limit_us);
int ucie_link_recal_end(const struct ucie_link *link, uint32_t limit_us);

/* Register blocks behind the DVSEC, as the spec numbers them */
enum ucie_link_block {
	UCIE_LINK_BLOCK_D2D_PHY,
	UCIE_LINK_BLOCK_COMPLIANCE,
	UCIE_LINK_BLOCK_ADAPTER_VENDOR,
	UCIE_LINK_BLOCK_PHY_VENDOR
};

/*
 * Registers of the remote, over the sideband. reg is a UCIEREG_x of the DVSEC
 * or behind it, and the driver finds its block at the remote by itself. The
 * registers of the spec work with every remote. Those of the two vendor blocks
 * need one with the vendor ID of this link, or return UCIE_LINK_UNSUPPORTED.
 *
 * One call makes up to seven accesses, and each ends after 8 ms at the latest.
 */
int ucie_link_remote_read(const struct ucie_link *link, uint32_t reg,
			  uint32_t *value, uint32_t limit_us);
int ucie_link_remote_write(const struct ucie_link *link, uint32_t reg,
			   uint32_t value, uint32_t limit_us);

/**
 * struct ucie_link_access - one access over the sideband, every choice open
 * @opcode: UCIEREG_MAILBOX_x
 * @byte_enables: one bit for each byte
 * @locator: number of the register block
 * @offset: offset in the block
 * @data: data to write, or the data read
 *
 * For the vendor registers of another controller. ucie_link_find_block returns
 * the locator of a block, or UCIE_LINK_UNSUPPORTED if the remote has none.
 */
struct ucie_link_access {
	uint32_t opcode;
	uint32_t byte_enables;
	uint32_t locator;
	uint32_t offset;
	uint32_t data[2];
};
int ucie_link_find_block(const struct ucie_link *link,
			 enum ucie_link_block block, uint32_t *locator,
			 uint32_t limit_us);
int ucie_link_mailbox(const struct ucie_link *link,
		      struct ucie_link_access *access, uint32_t limit_us);

#define UCIE_LINK_TUNER_STEPS 64 /* the most in one state */

/**
 * struct ucie_link_test_result - result of one test in the training
 * @of_remote: measured by the remote, about the local Transmitter
 * @pass: Valid and all Lanes in use passed
 * @passed: UCIEREG_PASS_x
 */
struct ucie_link_test_result {
	bool of_remote;
	bool pass;
	uint32_t passed;
};

/**
 * struct ucie_link_tuner_ops - what the driver needs to know of the PHY
 * @steps: number of steps to try in this UCIEREG_STATE_x, 0 to move nothing
 * @apply: moves the PHY to a step
 * @calibrate: calibrates in this state. In UCIEREG_STATE_MBINIT_CAL it also
 *             has to bring back the settings for 4 GT/s, as a training that
 *             failed leaves the step that it tried last.
 * @set_phase: moves the clock to UCIEREG_PHASE_x for a test of the remote
 * @sweep: one step of the remote's sweep over the clock. last is its result of
 *         the step before, or NULL. Moves the clock and returns true, or calls
 *         ucie_link_set_edges and returns false at the end. At half width
 *         last->pass can stay false, so look at last->passed.
 *
 * Step is one setting of what the PHY moves in that state. All but @steps and
 * @apply may be NULL.
 */
struct ucie_link_tuner_ops {
	unsigned (*steps)(void *context, uint32_t state);
	void (*apply)(void *context, uint32_t state, unsigned step);
	void (*calibrate)(void *context, uint32_t state);
	void (*set_phase)(void *context, uint32_t phase);
	bool (*sweep)(void *context, const struct ucie_link_test_result *last);
};

/**
 * struct ucie_link_tuner - a tuner, zeroed and then filled in by the program
 * @ops: the PHY
 * @context: passed to the functions of @ops
 * @failed: one bit for each state without a good step, cleared by the program
 *
 * The other members belong to the driver.
 */
struct ucie_link_tuner {
	const struct ucie_link_tuner_ops *ops;
	void *context;
	uint32_t failed;

	uint32_t state;
	int work;
	unsigned step, count, sweeps;
	uint64_t passed;
	bool good, spoiled, again, chosen;
	struct ucie_link_test_result last;
};

/*
 * Does what waits for software now and returns. Call it from idle until the
 * link is up, and in each retrain. It tries every step with a test and takes
 * the middle of the longest run that passed.
 *
 * State lasts 8 ms at most. 64 steps take up to 130 tests with two calls
 * each, so call it every 10 us.
 */
void ucie_link_tune(const struct ucie_link *link,
		    struct ucie_link_tuner *tuner);

/* Edges of the eye in steps of the PHY, for the answer to a sweep */
int ucie_link_set_edges(const struct ucie_link *link, uint32_t left,
			uint32_t right);

/* Edges that the remote found, or UCIE_LINK_EMPTY */
int ucie_link_get_remote_edges(const struct ucie_link *link, uint32_t *left,
			       uint32_t *right);

/* For a program with a tuner of its own. drop_results belongs into RESET. */
int ucie_link_take_result(const struct ucie_link *link,
			  struct ucie_link_test_result *result);
void ucie_link_drop_results(const struct ucie_link *link);

#ifdef __cplusplus
}
#endif

#endif
