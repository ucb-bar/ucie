#include "ucie_link.h"

#define MASK UCIE_LINK_MASK
#define GET UCIE_LINK_GET
#define PUT UCIE_LINK_PUT
#define MOST(field) GET(0xffffffffu, field) /* highest value of a field */

#define READ(link, reg) ucie_link_read(link, UCIEREG_##reg)
#define WRITE(link, reg, value) ucie_link_write(link, UCIEREG_##reg, value)
#define FIELD(link, reg, field) \
	GET(ucie_link_read(link, UCIEREG_##reg), reg##_##field)

#define SET(link, reg, field, value)                                \
	change(link, UCIEREG_##reg, UCIEREG_##reg##_##field##_MASK, \
	       PUT(reg##_##field, value))

#define COUNT(array) (sizeof(array) / sizeof((array)[0]))

static void change(const struct ucie_link *link, uint32_t reg, uint32_t mask,
		   uint32_t value)
{
	ucie_link_write(link, reg,
			(ucie_link_read(link, reg) & ~mask) | (value & mask));
}

struct deadline {
	uint64_t begin;
	uint32_t limit_us;
};

static struct deadline start_deadline(const struct ucie_link *link,
				      uint32_t limit_us)
{
	struct deadline deadline = { link->time_us(link->context), limit_us };

	return deadline;
}

static uint32_t time_left(const struct ucie_link *link,
			  const struct deadline *deadline)
{
	uint64_t spent = link->time_us(link->context) - deadline->begin;

	return spent < deadline->limit_us ? deadline->limit_us - spent : 0;
}

#define NOT_YET (-1)

/* Calls check until it returns a result */
static int wait_until(const struct ucie_link *link,
		      const struct deadline *deadline,
		      int (*check)(const struct ucie_link *link, void *arg),
		      void *arg)
{
	for (;;) {
		/* Time first, so a program that was held up looks once more */
		bool over = link->time_us(link->context) - deadline->begin >=
			    deadline->limit_us;
		int result = check(link, arg);

		if (result != NOT_YET)
			return result;
		if (over)
			return UCIE_LINK_TIMEOUT;
		if (link->idle)
			link->idle(link->context);
	}
}

struct bits {
	uint32_t reg, mask;
};

static int bits_clear(const struct ucie_link *link, void *arg)
{
	const struct bits *bits = arg;

	return ucie_link_read(link, bits->reg) & bits->mask ? NOT_YET :
							      UCIE_LINK_OK;
}

static int wait_clear(const struct ucie_link *link,
		      const struct deadline *deadline, uint32_t reg,
		      uint32_t mask)
{
	struct bits bits = { reg, mask };

	return wait_until(link, deadline, bits_clear, &bits);
}

#define START MASK(LINK_CTRL_START_LINK_TRAINING)
#define RETRAIN MASK(LINK_CTRL_RETRAIN_LINK)
#define TARGETS \
	(MASK(LINK_CTRL_TARGET_LINK_SPEED) | MASK(LINK_CTRL_TARGET_LINK_WIDTH))

/* Start and Retrain clear by themselves, and written back they ask again */
static void change_link_ctrl(const struct ucie_link *link, uint32_t mask,
			     uint32_t value)
{
	change(link, UCIEREG_LINK_CTRL, mask | START | RETRAIN, value);
}

static uint32_t state_now(const struct ucie_link *link)
{
	return FIELD(link, ERR_LOG0_M0, STATE_N);
}

bool ucie_link_is_up(const struct ucie_link *link)
{
	return FIELD(link, LINK_STATUS, STATUS);
}

/*
 * OK if the link is down and doesn't train. Between the training and the first
 * data Link Status shows neither of the two, so this looks at the state.
 */
static int at_rest(const struct ucie_link *link)
{
	uint32_t state;

	if (ucie_link_is_up(link))
		return UCIE_LINK_IS_UP;
	if (READ(link, LINK_CTRL) & START)
		return UCIE_LINK_BUSY;
	state = state_now(link);
	if (state != UCIEREG_STATE_RESET && state != UCIEREG_STATE_TRAINERROR)
		return UCIE_LINK_BUSY;
	return UCIE_LINK_OK;
}

unsigned ucie_link_speed_gts(uint32_t speed)
{
	static const unsigned char gts[] = { 4, 8, 12, 16, 24, 32, 48, 64 };

	return speed < COUNT(gts) ? gts[speed] : 0;
}

unsigned ucie_link_width_lanes(uint32_t width)
{
	return width <= UCIEREG_WIDTH_X256 ? 4u << width : 0;
}

/* Members are copied as 32-bit words, so any other type is refused */
#define SETTING(member, reg, field)                                   \
	_Generic(((struct ucie_link_config *)0)->member,              \
		uint32_t: offsetof(struct ucie_link_config, member)), \
		UCIEREG_##reg, UCIEREG_##reg##_##field##_MASK,        \
		UCIEREG_##reg##_##field##_SHIFT

/* Where each member goes. The last register of a member is the one read. */
static const struct setting {
	size_t member;
	uint32_t reg, mask, shift;
} settings[] = {
	{ SETTING(speed, LINK_CAP, MAX_LINK_SPEED) },
	{ SETTING(retries, RETRY_TRAINING, AMT) },
	{ SETTING(skip_repairclk, REPAIR_CLK_BYPASS, VALUE) },
	{ SETTING(has_tx_eq, PART_CAPABILITY, TXEQ_SUPPORT) },
	{ SETTING(tx_eq, PHY_CTRL, TX_EQ_EN) },
	{ SETTING(tx_swing, PART_CAPABILITY, TX_VSWING) },
	{ SETTING(tx_adjust, PART_CAPABILITY, TARR_SUPPORT) },
	{ SETTING(tx_adjust, PHY_CTRL, TARR_EN) },
	{ SETTING(free_running_clock, PHY_CTRL, RX_CLK_MODE_SEL) },
	{ SETTING(quadrature_clock, PART_CAPABILITY, RX_CLOCK_PHASE) },
	{ SETTING(quadrature_clock, PHY_CTRL, RX_CLK_PHASE_SEL) },
	{ SETTING(rx_term_at_rate, LINK_TERMINATION, RX_TERM_AT_RATE) },
	{ SETTING(tx_words_in_phy, PHY_WORDS, TX_WORDS_IN_PHY) },
	{ SETTING(rx_words_in_phy, PHY_WORDS, RX_WORDS_IN_PHY) },
	{ SETTING(vendor_id, VENDOR_ID, CHIP_VENDOR_ID) },
	{ SETTING(remote_rx_terminated, LINK_INTEGRATION,
		  REMOTE_RX_TERMINATED) },
	{ SETTING(remote_rx_term_at_rate, LINK_TERMINATION,
		  REMOTE_RX_TERM_AT_RATE) },
	{ SETTING(remote_postamble_words, LINK_INTEGRATION,
		  REMOTE_RX_POSTAMBLE_WORDS) },
	{ SETTING(park_clock_low, LINK_INTEGRATION, TX_CLK_PARK_LOW) },
};

static uint32_t module_width(const struct ucie_link *link)
{
	if (FIELD(link, LINK_CAP, MAX_LINK_WIDTH) == UCIEREG_MAX_WIDTH_X8)
		return UCIEREG_WIDTH_X8;
	return UCIEREG_WIDTH_X16;
}

void ucie_link_get_config(const struct ucie_link *link,
			  struct ucie_link_config *config)
{
	uint32_t mode = READ(link, TRAIN_MODE);

	for (size_t i = 0; i < COUNT(settings); i++) {
		const struct setting *setting = &settings[i];

		*(uint32_t *)((char *)config + setting->member) =
			(ucie_link_read(link, setting->reg) & setting->mask) >>
			setting->shift;
	}
	config->module_width = module_width(link);
	config->width = FIELD(link, LINK_CTRL, TARGET_LINK_WIDTH);
	if (GET(mode, TRAIN_MODE_SW_JOBS_EN))
		config->tuning = UCIE_LINK_TUNE_SOFTWARE;
	else if (GET(mode, TRAIN_MODE_HW_FULL_RATE))
		config->tuning = UCIE_LINK_TUNE_FULL_RATE;
	else
		config->tuning = UCIE_LINK_TUNE_NONE;
}

static uint32_t member(const struct ucie_link_config *config,
		       const struct setting *setting)
{
	return *(const uint32_t *)((const char *)config + setting->member);
}

static bool good_config(const struct ucie_link_config *config)
{
	for (size_t i = 0; i < COUNT(settings); i++)
		if (member(config, &settings[i]) &
		    ~(settings[i].mask >> settings[i].shift))
			return false;

	/* x4 can't be asked for, a link only shrinks to it */
	return ucie_link_speed_gts(config->speed) &&
	       config->width >= UCIEREG_WIDTH_X8 &&
	       config->width <= config->module_width &&
	       config->module_width <= UCIEREG_WIDTH_X16 &&
	       config->tx_words_in_phy &&
	       (config->has_tx_eq ||
		(!config->tx_eq && config->speed <= UCIEREG_SPEED_16));
}

/* Hardware ignores a speed or width that wasn't built */
static int set_link_cap(const struct ucie_link *link,
			const struct ucie_link_config *config)
{
	const uint32_t fields = MASK(LINK_CAP_MAX_LINK_SPEED) |
				MASK(LINK_CAP_MAX_LINK_WIDTH) |
				MASK(LINK_CAP_SPMW);
	bool is_x8 = config->module_width == UCIEREG_WIDTH_X8;
	uint32_t old = READ(link, LINK_CAP);

	/* Remote learns of a x8 module from SPMW only */
	uint32_t want =
		PUT(LINK_CAP_MAX_LINK_SPEED, config->speed) |
		PUT(LINK_CAP_MAX_LINK_WIDTH,
		    is_x8 ? UCIEREG_MAX_WIDTH_X8 : UCIEREG_MAX_WIDTH_X16) |
		PUT(LINK_CAP_SPMW, is_x8);

	WRITE(link, LINK_CAP, (old & ~fields) | want);
	if ((READ(link, LINK_CAP) & fields) == want)
		return UCIE_LINK_OK;
	WRITE(link, LINK_CAP, old);
	return UCIE_LINK_UNSUPPORTED;
}

int ucie_link_set_config(const struct ucie_link *link,
			 const struct ucie_link_config *config)
{
	bool terminated = config->rx_term_at_rate != 0;
	int result = at_rest(link);

	if (result)
		return result;
	if (!good_config(config))
		return UCIE_LINK_BAD_VALUE;
	result = set_link_cap(link, config);
	if (!result)
		result = ucie_link_set_target(link, config->speed,
					      config->width);
	if (result)
		return result;
	for (size_t i = 0; i < COUNT(settings); i++) {
		const struct setting *setting = &settings[i];

		change(link, setting->reg, setting->mask,
		       member(config, setting) << setting->shift);
	}
	SET(link, PART_CAPABILITY, TERMINATED_LINK, terminated);
	SET(link, PHY_CTRL, RX_TERM_CTRL, terminated);
	SET(link, PART_CAPABILITY, RX_CLOCK_MODE,
	    config->free_running_clock ? UCIEREG_CLOCK_FREE_ONLY :
					 UCIEREG_CLOCK_STROBE);
	SET(link, TRAIN_MODE, SW_JOBS_EN,
	    config->tuning == UCIE_LINK_TUNE_SOFTWARE);
	SET(link, TRAIN_MODE, HW_FULL_RATE,
	    config->tuning == UCIE_LINK_TUNE_FULL_RATE);
	return UCIE_LINK_OK;
}

int ucie_link_set_target(const struct ucie_link *link, uint32_t speed,
			 uint32_t width)
{
	if (!ucie_link_speed_gts(speed) ||
	    speed > FIELD(link, LINK_CAP, MAX_LINK_SPEED) ||
	    width < UCIEREG_WIDTH_X8 || width > module_width(link))
		return UCIE_LINK_BAD_VALUE;

	/* Request is in the same register and must not change */
	if (READ(link, LINK_CTRL) & (START | RETRAIN))
		return UCIE_LINK_BUSY;
	change_link_ctrl(link, TARGETS,
			 PUT(LINK_CTRL_TARGET_LINK_SPEED, speed) |
				 PUT(LINK_CTRL_TARGET_LINK_WIDTH, width));
	return UCIE_LINK_OK;
}

void ucie_link_hold(const struct ucie_link *link)
{
	WRITE(link, CONTROLLER_RST, 1);
}

int ucie_link_clear_registers(const struct ucie_link *link)
{
	int result = at_rest(link);

	if (result)
		return result;
	WRITE(link, LINK_RESET, 1);
	WRITE(link, LINK_RESET, 0);
	return UCIE_LINK_OK;
}

void ucie_link_release(struct ucie_link *link)
{
	link->faults_at_start = 0;

	/* Remote can start the training before we do */
	change_link_ctrl(link, 0, 0);
	change_link_ctrl(link, MASK(LINK_CTRL_RAW_FORMAT_ENABLE),
			 MASK(LINK_CTRL_RAW_FORMAT_ENABLE));
	WRITE(link, CONTROLLER_RST, 0);
}

static int ask_training(const struct ucie_link *link)
{
	/* Only a change from 0 to 1 asks */
	if (READ(link, LINK_CTRL) & START)
		return UCIE_LINK_BUSY;
	ucie_link_drop_results(link);
	change_link_ctrl(link, MASK(LINK_CTRL_RAW_FORMAT_ENABLE),
			 MASK(LINK_CTRL_RAW_FORMAT_ENABLE) | START);
	return UCIE_LINK_OK;
}

int ucie_link_start(const struct ucie_link *link)
{
	int result = at_rest(link);

	if (result == UCIE_LINK_IS_UP)
		return result;

	/* Remote's training takes us along, a start would end it */
	if (result == UCIE_LINK_BUSY)
		return UCIE_LINK_OK;
	ask_training(link);

	/* It is ignored if the remote's training began just before */
	return at_rest(link) ? UCIE_LINK_OK : UCIE_LINK_REFUSED;
}

int ucie_link_restart(const struct ucie_link *link)
{
	return ask_training(link);
}

static uint32_t clocks_to_us(uint32_t clocks)
{
	return (clocks + UCIEREG_BUILD_CLOCKS_PER_US - 1) /
	       UCIEREG_BUILD_CLOCKS_PER_US;
}

struct rest {
	bool rests;
	uint64_t since;
};

/* Training has ended with an error and no retry follows */
static bool training_failed(const struct ucie_link *link, struct rest *rest)
{
	bool rested = rest->rests;
	uint64_t now;
	uint32_t state, longest;

	rest->rests = false;
	if (READ(link, LINK_CTRL) & START)
		return false;
	state = state_now(link);
	if (state != UCIEREG_STATE_RESET && state != UCIEREG_STATE_TRAINERROR)
		return false;
	if (!READ(link, RETRY_TRAINING))
		return true;

	/* Start reads 0 in the retries too, but their pauses aren't longer */
	longest = clocks_to_us(FIELD(link, RESET_TIMING, MIN_CYCLES)) +
		  clocks_to_us(FIELD(link, HANDSHAKE_TIMING, TIMEOUT_CYCLES));
	now = link->time_us(link->context);
	if (!rested)
		rest->since = now;
	rest->rests = true;
	return now - rest->since > longest;
}

static int trained(const struct ucie_link *link, void *rest)
{
	/* While Start is 1 the link that is up can be the old one */
	bool asked = READ(link, LINK_CTRL) & START;
	uint32_t status = READ(link, LINK_STATUS);

	if (!asked && GET(status, LINK_STATUS_STATUS) &&
	    !GET(status, LINK_STATUS_TRAINING))
		return UCIE_LINK_OK;
	return training_failed(link, rest) ? UCIE_LINK_FAILED : NOT_YET;
}

static int wait_trained(struct ucie_link *link, const struct deadline *deadline)
{
	struct rest rest = { false, 0 };
	int result = wait_until(link, deadline, trained, &rest);

	/* Reset of the remote during bring up can leave a fault behind */
	if (result == UCIE_LINK_OK)
		link->faults_at_start = READ(link, SIDEBAND_FAULTS);
	return result;
}

int ucie_link_wait_up(struct ucie_link *link, uint32_t limit_us)
{
	struct deadline deadline = start_deadline(link, limit_us);

	return wait_trained(link, &deadline);
}

static int gone(const struct ucie_link *link, void *arg)
{
	(void)arg;

	/* PHY leaves ACTIVE a bit later, and takes no start before that */
	if (ucie_link_is_up(link) || state_now(link) == UCIEREG_STATE_ACTIVE)
		return NOT_YET;
	return UCIE_LINK_OK;
}

int ucie_link_wait_down(const struct ucie_link *link, uint32_t limit_us)
{
	struct deadline deadline = start_deadline(link, limit_us);

	return wait_until(link, &deadline, gone, NULL);
}

uint32_t ucie_link_training_limit(const struct ucie_link *link)
{
	uint32_t state = FIELD(link, TRAIN_TIMING, TIMEOUT_CYCLES);
	uint32_t reset = FIELD(link, RESET_TIMING, MIN_CYCLES);
	uint32_t link_error = FIELD(link, LINK_ERROR_TIMING, MIN_CYCLES);
	uint64_t limit;

	if (!state)
		state = UCIEREG_TIME_TIMEOUT;

	/* RESET and each state up to LINKINIT in full, for every try */
	limit = clocks_to_us(reset) +
		UCIEREG_STATE_LINKINIT * (uint64_t)clocks_to_us(state);
	limit = limit * (FIELD(link, RETRY_TRAINING, AMT) + 1) +
		clocks_to_us(link_error);
	return limit < UINT32_MAX ? (uint32_t)limit : UINT32_MAX;
}

void ucie_link_get_status(const struct ucie_link *link,
			  struct ucie_link_status *status)
{
	uint32_t word = READ(link, LINK_STATUS);

	status->up = GET(word, LINK_STATUS_STATUS);
	status->training = GET(word, LINK_STATUS_TRAINING);
	status->raw_format = GET(word, LINK_STATUS_RAW_FORMAT_ENABLED);
	status->speed = GET(word, LINK_STATUS_SPEED_ENABLED);
	status->width = GET(word, LINK_STATUS_WIDTH_ENABLED);
	status->exchanged = FIELD(link, HEADER_LOG2, HL2_PARAM_EXCH_SUCCESS);

	word = READ(link, ERR_LOG0_M0);
	status->state = GET(word, ERR_LOG0_M0_STATE_N);
	status->before[0] = GET(word, ERR_LOG0_M0_STATE_NM1);
	status->before[1] = GET(word, ERR_LOG0_M0_STATE_NM2);
	status->before[2] = FIELD(link, ERR_LOG1_M0, STATE_NM3);
	status->lane_reversal = GET(word, ERR_LOG0_M0_LANE_REVERSAL);
	status->width_degraded = GET(word, ERR_LOG0_M0_WIDTH_DEGRADE);
	status->rx_lanes = READ(link, LANE_MAP_LO_M0);

	word = READ(link, PHY_STATUS);
	status->rx_terminated = GET(word, PHY_STATUS_RX_TERM_STATUS);
	status->tx_eq = GET(word, PHY_STATUS_TX_EQ_STATUS);
	status->tx_adjust = GET(word, PHY_STATUS_TARR_STATUS);
	status->remote_free_running = GET(word, PHY_STATUS_CLOCK_MODE_STATUS);
	status->remote_quadrature = GET(word, PHY_STATUS_CLOCK_PHASE_STATUS);

	word = READ(link, PARAM_STATUS);
	status->remote_swing_valid = GET(word, PARAM_STATUS_VALID);
	status->remote_swing = GET(word, PARAM_STATUS_PARTNER_TX_VSWING);
}

static int wait_retrained(const struct ucie_link *link,
			  const struct deadline *deadline)
{
	int result = wait_clear(link, deadline, UCIEREG_LINK_CTRL, RETRAIN);

	if (!result)
		result = wait_clear(link, deadline, UCIEREG_LINK_STATUS,
				    MASK(LINK_STATUS_TRAINING));
	if (result)
		return result;
	return ucie_link_is_up(link) ? UCIE_LINK_OK : UCIE_LINK_DOWN;
}

static int retrain(const struct ucie_link *link,
		   const struct deadline *deadline)
{
	if (!ucie_link_is_up(link))
		return UCIE_LINK_DOWN;
	if (READ(link, LINK_CTRL) & RETRAIN)
		return UCIE_LINK_BUSY;
	ucie_link_drop_results(link);
	change_link_ctrl(link, 0, RETRAIN);
	return wait_retrained(link, deadline);
}

int ucie_link_retrain(const struct ucie_link *link, uint32_t limit_us)
{
	struct deadline deadline = start_deadline(link, limit_us);

	return retrain(link, &deadline);
}

void ucie_link_request(const struct ucie_link *link, enum ucie_link_request to)
{
	WRITE(link, PROTO_CTRL,
	      PUT(PROTO_CTRL_LINK_RESET, to == UCIE_LINK_TO_RESET) |
		      PUT(PROTO_CTRL_DISABLE, to == UCIE_LINK_TO_DISABLED) |
		      PUT(PROTO_CTRL_LINK_ERROR, to == UCIE_LINK_TO_ERROR));
}

/* State is ACTIVE as a link falls, and before a new one reads up */
static int up_or_gone(const struct ucie_link *link, void *arg)
{
	(void)arg;
	if (ucie_link_is_up(link))
		return UCIE_LINK_IS_UP;
	return state_now(link) == UCIEREG_STATE_ACTIVE ? NOT_YET : UCIE_LINK_OK;
}

int ucie_link_recover(struct ucie_link *link, struct ucie_link_errors *errors,
		      uint32_t limit_us)
{
	static const struct ucie_link_errors none;
	struct ucie_link_errors unused;
	struct deadline deadline = start_deadline(link, limit_us);
	int result;

	if (!errors)
		errors = &unused;
	*errors = none;
	result = wait_until(link, &deadline, up_or_gone, NULL);
	if (result)
		return result;

	/* We stay in LinkError while the remote's is logged */
	ucie_link_take_errors(link, errors);
	ucie_link_request(link, UCIE_LINK_TO_NONE);
	result = ucie_link_start(link);
	if (result && result != UCIE_LINK_IS_UP)
		return result;
	return wait_trained(link, &deadline);
}

void ucie_link_take_errors(const struct ucie_link *link,
			   struct ucie_link_errors *errors)
{
	/* Link Status first, so that a new error sets its bit again */
	uint32_t status = READ(link, LINK_STATUS) &
			  (MASK(LINK_STATUS_DETECTED_CORR_ERR) |
			   MASK(LINK_STATUS_DETECTED_UNCORR_NONFATAL) |
			   MASK(LINK_STATUS_DETECTED_UNCORR_FATAL));
	uint32_t log;

	WRITE(link, LINK_STATUS, status);
	errors->correctable = GET(status, LINK_STATUS_DETECTED_CORR_ERR);
	errors->nonfatal = GET(status, LINK_STATUS_DETECTED_UNCORR_NONFATAL);
	errors->fatal = GET(status, LINK_STATUS_DETECTED_UNCORR_FATAL);

	/* Header Log 2 is valid only until the status is cleared */
	errors->uncorr = FIELD(link, UNCORR_ERR_STATUS, VALUE);
	log = READ(link, HEADER_LOG2);
	errors->first = GET(log, HEADER_LOG2_HL2_FIRST_FATAL);
	errors->timeout_reason = GET(log, HEADER_LOG2_HL2_TIMEOUT_ENC);
	errors->timeout_state = GET(log, HEADER_LOG2_HL2_LSM_RESPONSE);
	errors->overflow_reason = GET(log, HEADER_LOG2_HL2_RX_OVERFLOW_ENC);
	WRITE(link, UNCORR_ERR_STATUS,
	      PUT(UNCORR_ERR_STATUS_VALUE, errors->uncorr));

	errors->corr = FIELD(link, CORR_ERR_STATUS, VALUE);
	WRITE(link, CORR_ERR_STATUS, PUT(CORR_ERR_STATUS_VALUE, errors->corr));
	errors->phy = FIELD(link, ERR_LOG1_M0, FLAGS);
	WRITE(link, ERR_LOG1_M0, PUT(ERR_LOG1_M0_FLAGS, errors->phy));

	log = READ(link, PL_ERROR_STATUS);
	errors->lost_word = GET(log, PL_ERROR_STATUS_RECEIVED);
	WRITE(link, PL_ERROR_STATUS, log);
	errors->sideband_faults = READ(link, SIDEBAND_FAULTS) &
				  ~link->faults_at_start;
}

int ucie_link_report_errors(const struct ucie_link *link, uint32_t uncorr,
			    uint32_t fatal, uint32_t corr)
{
	if (uncorr > MOST(UNCORR_ERR_MASK_VALUE) ||
	    fatal > MOST(UNCORR_ERR_SEVERITY_VALUE) ||
	    corr > MOST(CORR_ERR_MASK_VALUE))
		return UCIE_LINK_BAD_VALUE;
	WRITE(link, UNCORR_ERR_SEVERITY, PUT(UNCORR_ERR_SEVERITY_VALUE, fatal));
	WRITE(link, UNCORR_ERR_MASK, PUT(UNCORR_ERR_MASK_VALUE, ~uncorr));
	WRITE(link, CORR_ERR_MASK, PUT(CORR_ERR_MASK_VALUE, ~corr));
	return UCIE_LINK_OK;
}

int ucie_link_enable_interrupts(const struct ucie_link *link, uint32_t lines)
{
	bool event = lines >> UCIEREG_IRQ_LINK_EVENT & 1;
	bool link_error = lines >> UCIEREG_IRQ_LINK_ERROR & 1;
	bool training = lines >> UCIEREG_IRQ_TRAINING & 1;
	bool lost_word = lines >> UCIEREG_IRQ_PL_ERROR & 1;

	if (!UCIEREG_BUILD_INTERRUPTS && lines)
		return UCIE_LINK_UNSUPPORTED;
	SET(link, NOTIFICATION, LINK_STATUS_CHANGED_INT_EN, event);
	SET(link, NOTIFICATION, BW_CHANGED_INT_EN, event);
	SET(link, NOTIFICATION, CORR_INT_EN, link_error);
	SET(link, NOTIFICATION, NONFATAL_INT_EN, link_error);
	SET(link, NOTIFICATION, FATAL_INT_EN, link_error);
	SET(link, TRAIN_MODE, IRQ_EN, training);
	SET(link, PL_ERROR_MASK, RECEIVED_MASK, !lost_word);
	return UCIE_LINK_OK;
}

uint32_t ucie_link_take_events(const struct ucie_link *link)
{
	uint32_t events = READ(link, LINK_STATUS) &
			  (MASK(LINK_STATUS_CHANGED) |
			   MASK(LINK_STATUS_HW_AUTON_BW_CHANGED));

	/* Clear only what was read, or an event is lost */
	WRITE(link, LINK_STATUS, events);
	return events;
}

#define BUSY_FALLS_US 10 /* many times what it takes */

int ucie_link_test_lane(const struct ucie_link *link, uint32_t lane,
			bool inject, uint32_t limit_us)
{
	struct deadline deadline = start_deadline(link, limit_us),
			busy_deadline;
	uint32_t width = FIELD(link, LINK_STATUS, WIDTH_ENABLED);
	int result;

	if (lane >= UCIEREG_BUILD_LANES)
		return UCIE_LINK_BAD_VALUE;
	if (!ucie_link_is_up(link))
		return UCIE_LINK_DOWN;
	if (FIELD(link, RUNTIME_LINK_TEST_STATUS, BUSY))
		return UCIE_LINK_BUSY;

	/* In one write, or a retrain in between clears Start */
	WRITE(link, RUNTIME_LINK_TEST_CTRL,
	      PUT(RUNTIME_LINK_TEST_CTRL_APPLY_MODULE0_LANE_REPAIR, 1) |
		      PUT(RUNTIME_LINK_TEST_CTRL_INJECT_STUCK_AT, inject) |
		      PUT(RUNTIME_LINK_TEST_CTRL_MODULE0_LANE_REPAIR_ID, lane) |
		      PUT(RUNTIME_LINK_TEST_CTRL_START, 1));
	do {
		result = retrain(link, &deadline);
		if (result == UCIE_LINK_BUSY)
			result = wait_retrained(link, &deadline);
		if (result)
			break;

		/* Retrain that already ran hasn't seen the test */
		busy_deadline = start_deadline(link, BUSY_FALLS_US);
		result = wait_clear(link, &busy_deadline,
				    UCIEREG_RUNTIME_LINK_TEST_STATUS,
				    MASK(RUNTIME_LINK_TEST_STATUS_BUSY));
	} while (result && link->time_us(link->context) - deadline.begin <
				   deadline.limit_us);

	/* Or every later retrain has the fault again */
	WRITE(link, RUNTIME_LINK_TEST_CTRL, 0);
	if (!result && !inject &&
	    FIELD(link, LINK_STATUS, WIDTH_ENABLED) >= width)
		return UCIE_LINK_REFUSED;
	return result;
}

static int tracking(const struct ucie_link *link, void *arg)
{
	(void)arg;
	if (FIELD(link, RECAL_STATUS, RX_TRACKING))
		return UCIE_LINK_OK;
	return ucie_link_is_up(link) ? NOT_YET : UCIE_LINK_DOWN;
}

int ucie_link_recal_begin(const struct ucie_link *link, uint32_t limit_us)
{
	struct deadline deadline;
	int result;

	if (!ucie_link_is_up(link))
		return UCIE_LINK_DOWN;
	if (FIELD(link, RECAL_STATUS, RX_BUSY))
		return UCIE_LINK_BUSY;
	WRITE(link, RECAL_CTRL, MASK(RECAL_CTRL_RX_ENABLE));
	WRITE(link, RECAL_CTRL,
	      MASK(RECAL_CTRL_RX_ENABLE) | MASK(RECAL_CTRL_RX_START));
	deadline = start_deadline(link, limit_us);
	result = wait_until(link, &deadline, tracking, NULL);
	if (result == UCIE_LINK_TIMEOUT && !FIELD(link, RECAL_STATUS, RX_BUSY))
		return UCIE_LINK_REFUSED;
	return result;
}

int ucie_link_recal_adjust(const struct ucie_link *link, bool later,
			   uint32_t steps, uint32_t *answer, uint32_t limit_us)
{
	/* Top bit of the value is 1 for less clock delay */
	const uint32_t less_delay = (MOST(RECAL_CTRL_RX_ADJUST_VALUE) >> 1) + 1;
	uint32_t status = READ(link, RECAL_STATUS);
	struct deadline deadline;
	int result;

	if (steps >= less_delay)
		return UCIE_LINK_BAD_VALUE;
	if (!FIELD(link, PHY_STATUS, TARR_STATUS))
		return UCIE_LINK_UNSUPPORTED;
	if (!GET(status, RECAL_STATUS_RX_TRACKING) ||
	    state_now(link) != UCIEREG_STATE_ACTIVE)
		return UCIE_LINK_REFUSED;
	if (GET(status, RECAL_STATUS_RX_ADJUST_PENDING))
		return UCIE_LINK_BUSY;
	WRITE(link, RECAL_CTRL,
	      MASK(RECAL_CTRL_RX_ENABLE) | MASK(RECAL_CTRL_RX_ADJUST) |
		      PUT(RECAL_CTRL_RX_ADJUST_VALUE,
			  later ? steps : steps | less_delay));
	deadline = start_deadline(link, limit_us);
	result = wait_clear(link, &deadline, UCIEREG_RECAL_STATUS,
			    MASK(RECAL_STATUS_RX_ADJUST_PENDING));
	if (result)
		return result;
	status = READ(link, RECAL_STATUS);
	if (GET(status, RECAL_STATUS_RX_TIMED_OUT))
		return UCIE_LINK_TIMEOUT;

	/* After a retrain the answer is 0 or that of an earlier request */
	if (!GET(status, RECAL_STATUS_RX_ADJUST_STATUS) ||
	    state_now(link) != UCIEREG_STATE_ACTIVE)
		return UCIE_LINK_REFUSED;
	*answer = GET(status, RECAL_STATUS_RX_ADJUST_STATUS);
	return UCIE_LINK_OK;
}

int ucie_link_recal_end(const struct ucie_link *link, uint32_t limit_us)
{
	struct deadline deadline = start_deadline(link, limit_us);
	int result;

	WRITE(link, RECAL_CTRL,
	      MASK(RECAL_CTRL_RX_ENABLE) | MASK(RECAL_CTRL_RX_FINISH));
	result = wait_clear(link, &deadline, UCIEREG_RECAL_STATUS,
			    MASK(RECAL_STATUS_RX_BUSY));
	WRITE(link, RECAL_CTRL, 0);
	if (result)
		return result;
	return ucie_link_is_up(link) ? UCIE_LINK_OK : UCIE_LINK_DOWN;
}

/* Bits of the opcode: 0 write, 2 configuration space, 3 64 bits of data */
static bool good_access(const struct ucie_link_access *access)
{
	bool config = access->opcode & 4, wide = access->opcode & 8;
	uint32_t last = config ? 0 : UCIEREG_MAILBOX_LOCATOR_LAST;

	return !(access->opcode & ~0xdu) &&
	       access->byte_enables <=
		       (wide ? UCIEREG_MAILBOX_BE_64 : UCIEREG_MAILBOX_BE_32) &&
	       (access->locator <= last ||
		access->locator == UCIEREG_MAILBOX_LOCATOR_PROTOCOL) &&
	       access->offset < (config ? UCIEREG_MAILBOX_CFG_SIZE :
					  UCIEREG_MAILBOX_MEM_SIZE) &&
	       access->offset % (wide ? 8 : 4) == 0;
}

int ucie_link_mailbox(const struct ucie_link *link,
		      struct ucie_link_access *access, uint32_t limit_us)
{
	struct deadline deadline = start_deadline(link, limit_us);
	uint32_t address = access->locator << UCIEREG_MAILBOX_LOCATOR_SHIFT |
			   access->offset;
	int result;

	if (!good_access(access))
		return UCIE_LINK_BAD_VALUE;
	if (FIELD(link, MAILBOX_CTRL_STATUS, TRIGGER))
		return UCIE_LINK_BUSY;
	if (!ucie_link_is_up(link))
		return UCIE_LINK_DOWN;
	WRITE(link, MAILBOX_INDEX_LO,
	      PUT(MAILBOX_INDEX_LO_OPCODE, access->opcode) |
		      PUT(MAILBOX_INDEX_LO_BE, access->byte_enables) |
		      PUT(MAILBOX_INDEX_LO_ADDR_LO, address));
	WRITE(link, MAILBOX_INDEX_HI,
	      PUT(MAILBOX_INDEX_HI_ADDR_HI,
		  address >> UCIEREG_MAILBOX_INDEX_LO_ADDR_LO_WIDTH));
	WRITE(link, MAILBOX_DATA_LO, access->data[0]);
	WRITE(link, MAILBOX_DATA_HI, access->data[1]);
	WRITE(link, MAILBOX_CTRL_STATUS, MASK(MAILBOX_CTRL_STATUS_TRIGGER));
	result = wait_clear(link, &deadline, UCIEREG_MAILBOX_CTRL_STATUS,
			    MASK(MAILBOX_CTRL_STATUS_TRIGGER));
	if (result)
		return result;

	switch (FIELD(link, MAILBOX_CTRL_STATUS, STATUS)) {
	case UCIEREG_MAILBOX_STATUS_SUCCESS:
		access->data[0] = READ(link, MAILBOX_DATA_LO);
		access->data[1] = READ(link, MAILBOX_DATA_HI);
		return UCIE_LINK_OK;
	case UCIEREG_MAILBOX_STATUS_ABORT:
		return UCIE_LINK_ABORTED;
	default:
		return ucie_link_is_up(link) ? UCIE_LINK_UNSUPPORTED :
					       UCIE_LINK_DOWN;
	}
}

/* One register of the remote, in the DVSEC or behind a locator */
static int remote_word(const struct ucie_link *link, uint32_t opcode,
		       uint32_t locator, uint32_t offset, uint32_t *value,
		       const struct deadline *deadline)
{
	struct ucie_link_access access = {
		.opcode = opcode,
		.byte_enables = UCIEREG_MAILBOX_BE_32,
		.locator = locator,
		.offset = offset,
		.data = { *value },
	};
	int result =
		ucie_link_mailbox(link, &access, time_left(link, deadline));

	if (!result)
		*value = access.data[0];
	return result;
}

static int find_block(const struct ucie_link *link, enum ucie_link_block block,
		      uint32_t *locator, const struct deadline *deadline)
{
	const uint32_t distance = UCIEREG_LOCATOR1_LO - UCIEREG_LOCATOR0_LO;
	uint32_t word = 0, count;
	int result;

	result = remote_word(link, UCIEREG_MAILBOX_CFG_READ32, 0,
			     UCIEREG_DVSEC_HEADER2 - UCIEREG_BASE_DVSEC, &word,
			     deadline);
	if (result)
		return result;

	/* Code is two less than the number, and only four can be reached */
	count = GET(word, DVSEC_HEADER2_CAP_DESC_NUM_LOCATORS);
	count = count == UCIEREG_LOCATORS_1 ? 1 : count + 2;
	for (uint32_t i = 0; i < count && i <= UCIEREG_MAILBOX_LOCATOR_LAST;
	     i++) {
		result = remote_word(link, UCIEREG_MAILBOX_CFG_READ32, 0,
				     UCIEREG_LOCATOR0_LO - UCIEREG_BASE_DVSEC +
					     i * distance,
				     &word, deadline);
		if (result)
			return result;
		if (GET(word, LOCATOR0_LO_BLOCK_ID) == block) {
			*locator = i;
			return UCIE_LINK_OK;
		}
	}
	return UCIE_LINK_UNSUPPORTED;
}

int ucie_link_find_block(const struct ucie_link *link,
			 enum ucie_link_block block, uint32_t *locator,
			 uint32_t limit_us)
{
	struct deadline deadline = start_deadline(link, limit_us);

	return find_block(link, block, locator, &deadline);
}

/* Another vendor has other registers in its vendor blocks */
static int check_vendor(const struct ucie_link *link, uint32_t locator,
			const struct deadline *deadline)
{
	uint32_t own_id = FIELD(link, VENDOR_ID, CHIP_VENDOR_ID), header = 0;
	int result = remote_word(link, UCIEREG_MAILBOX_MEM_READ32, locator, 0,
				 &header, deadline);

	if (!result && GET(header, PHY_VENDOR_HEADER_VENDOR_ID) != own_id)
		return UCIE_LINK_UNSUPPORTED;
	return result;
}

static int remote_access(const struct ucie_link *link, bool write, uint32_t reg,
			 uint32_t *value, uint32_t limit_us)
{
	static const struct {
		uint32_t base;
		enum ucie_link_block block;
	} blocks[] = {
		{ UCIEREG_BASE_D2D_VENDOR, UCIE_LINK_BLOCK_ADAPTER_VENDOR },
		{ UCIEREG_BASE_PHY_VENDOR, UCIE_LINK_BLOCK_PHY_VENDOR },
		{ UCIEREG_BASE_D2D_PHY, UCIE_LINK_BLOCK_D2D_PHY },
	};
	struct deadline deadline = start_deadline(link, limit_us);
	uint32_t locator, i;
	int result;

	/* From the mailbox on, the DVSEC differs with the number of locators */
	if (reg < UCIEREG_BASE_DVSEC ||
	    (reg >= UCIEREG_MAILBOX_INDEX_LO && reg < UCIEREG_BASE_D2D_PHY))
		return UCIE_LINK_BAD_VALUE;
	if (reg < UCIEREG_BASE_D2D_PHY)
		return remote_word(link,
				   write ? UCIEREG_MAILBOX_CFG_WRITE32 :
					   UCIEREG_MAILBOX_CFG_READ32,
				   0, reg - UCIEREG_BASE_DVSEC, value,
				   &deadline);

	for (i = 0; reg < blocks[i].base; i++)
		;
	result = find_block(link, blocks[i].block, &locator, &deadline);
	if (!result && blocks[i].block != UCIE_LINK_BLOCK_D2D_PHY)
		result = check_vendor(link, locator, &deadline);
	if (result)
		return result;
	return remote_word(link,
			   write ? UCIEREG_MAILBOX_MEM_WRITE32 :
				   UCIEREG_MAILBOX_MEM_READ32,
			   locator, reg - blocks[i].base, value, &deadline);
}

int ucie_link_remote_read(const struct ucie_link *link, uint32_t reg,
			  uint32_t *value, uint32_t limit_us)
{
	return remote_access(link, false, reg, value, limit_us);
}

int ucie_link_remote_write(const struct ucie_link *link, uint32_t reg,
			   uint32_t value, uint32_t limit_us)
{
	return remote_access(link, true, reg, &value, limit_us);
}

int ucie_link_set_edges(const struct ucie_link *link, uint32_t left,
			uint32_t right)
{
	if (left > MOST(TRAIN_EDGES_LEFT) || right > MOST(TRAIN_EDGES_RIGHT))
		return UCIE_LINK_BAD_VALUE;
	WRITE(link, TRAIN_EDGES,
	      PUT(TRAIN_EDGES_LEFT, left) | PUT(TRAIN_EDGES_RIGHT, right));
	return UCIE_LINK_OK;
}

int ucie_link_get_remote_edges(const struct ucie_link *link, uint32_t *left,
			       uint32_t *right)
{
	uint32_t word = READ(link, PARTNER_EYE);

	if (!GET(word, PARTNER_EYE_VALID))
		return UCIE_LINK_EMPTY;
	*left = GET(word, PARTNER_EYE_LEFT);
	*right = GET(word, PARTNER_EYE_RIGHT);
	return UCIE_LINK_OK;
}

int ucie_link_take_result(const struct ucie_link *link,
			  struct ucie_link_test_result *result)
{
	uint32_t status = READ(link, TRAIN_STS), high, low;

	if (!GET(status, TRAIN_STS_SW_ACTIVE) ||
	    !GET(status, TRAIN_STS_FIFO_LEVEL))
		return UCIE_LINK_EMPTY;
	high = READ(link, TRAIN_RESULT_HI);
	low = READ(link, TRAIN_RESULT_LO);
	if (!GET(high, TRAIN_RESULT_HI_VALID) ||
	    GET(high, TRAIN_RESULT_HI_SEQ_HI) !=
		    GET(low, TRAIN_RESULT_LO_SEQ_LO))
		return UCIE_LINK_EMPTY;
	WRITE(link, TRAIN_CTRL, MASK(TRAIN_CTRL_FIFO_POP));
	result->of_remote = GET(high, TRAIN_RESULT_HI_IS_REMOTE);
	result->pass = GET(high, TRAIN_RESULT_HI_AGGREGATE_PASS);
	result->passed = GET(low, TRAIN_RESULT_LO_PASS_VEC);
	return UCIE_LINK_OK;
}

/*
 * Drops the results of an earlier training. Tests run only from VALVREF to
 * REPAIR. The state and the count are from one read, so no new result is lost.
 */
static bool drop_old(const struct ucie_link *link, uint32_t status)
{
	uint32_t state = GET(status, TRAIN_STS_SUBSTATE);
	uint32_t level = GET(status, TRAIN_STS_FIFO_LEVEL);

	if (!GET(status, TRAIN_STS_SW_ACTIVE) || !level ||
	    (state >= UCIEREG_STATE_MBTRAIN_VALVREF &&
	     state <= UCIEREG_STATE_MBTRAIN_REPAIR))
		return false;
	while (level--)
		WRITE(link, TRAIN_CTRL, MASK(TRAIN_CTRL_FIFO_POP));
	return true;
}

void ucie_link_drop_results(const struct ucie_link *link)
{
	drop_old(link, READ(link, TRAIN_STS));
}

/* Outermost steps that passed can be one off, so take the middle */
static unsigned middle_of_longest(uint64_t passed, unsigned count)
{
	unsigned best = 0, best_begin = 0, run = 0;

	for (unsigned i = 0; i < count; i++) {
		run = passed >> i & 1 ? run + 1 : 0;
		if (run > best) {
			best = run;
			best_begin = i + 1 - run;
		}
	}
	return best ? best_begin + (best - 1) / 2 : count / 2;
}

enum {
	WORK_NEW, /* nothing done in this state yet */
	WORK_TESTING, /* a test runs or its result waits */
	WORK_TESTED, /* the result is taken */
	WORK_LEAVING, /* the state can end */
	WORK_LEFT /* Finish is written */
};

static void test_step(const struct ucie_link *link,
		      struct ucie_link_tuner *tuner)
{
	WRITE(link, TRAIN_JOB,
	      PUT(TRAIN_JOB_TEST_KIND, UCIEREG_TEST_POINT) |
		      PUT(TRAIN_JOB_CLOCK_PHASE, UCIEREG_PHASE_CENTER) |
		      PUT(TRAIN_JOB_SUBSTATE, tuner->state) |
		      MASK(TRAIN_JOB_GO));
	tuner->work = WORK_TESTING;
}

/* Go is read first. Once it is 0 the job runs, which shows, or was refused. */
static bool job_lost(const struct ucie_link *link)
{
	uint32_t status;

	if (FIELD(link, TRAIN_JOB, GO))
		return false;
	status = READ(link, TRAIN_STS);
	return GET(status, TRAIN_STS_REFUSED) &&
	       GET(status, TRAIN_STS_WAITING_FOR_JOB) &&
	       !GET(status, TRAIN_STS_FIFO_LEVEL);
}

static void begin_state(const struct ucie_link *link,
			struct ucie_link_tuner *tuner)
{
	/* These need a test also if nothing moves */
	bool centers = tuner->state == UCIEREG_STATE_MBTRAIN_VALTRAINCENTER ||
		       tuner->state == UCIEREG_STATE_MBTRAIN_DATATRAINCENTER1 ||
		       tuner->state == UCIEREG_STATE_MBTRAIN_DATATRAINCENTER2;
	unsigned count = tuner->ops->steps(tuner->context, tuner->state);

	tuner->count = count < UCIE_LINK_TUNER_STEPS ? count :
						       UCIE_LINK_TUNER_STEPS;
	tuner->step = 0;
	tuner->passed = 0;
	tuner->again = false;
	tuner->chosen = !tuner->count;
	tuner->work = WORK_LEAVING;
	if (tuner->count)
		tuner->ops->apply(tuner->context, tuner->state, 0);
	if (tuner->count || centers)
		test_step(link, tuner);
}

static void next_step(const struct ucie_link *link,
		      struct ucie_link_tuner *tuner)
{
	/*
	 * Step that spoils Valid can make the next test fail too. So a
	 * failure right behind another one counts only if it repeats, and the
	 * chosen step always gets a second test.
	 */
	if (!tuner->good && !tuner->again &&
	    (tuner->spoiled || tuner->chosen)) {
		tuner->again = true;
		test_step(link, tuner);
		return;
	}
	tuner->again = false;
	tuner->spoiled = !tuner->good;
	if (tuner->chosen) {
		if (!tuner->good)
			tuner->failed |= 1u << tuner->state;
		tuner->work = WORK_LEAVING;
		return;
	}

	if (tuner->good)
		tuner->passed |= (uint64_t)1 << tuner->step;
	if (tuner->step + 1 < tuner->count) {
		tuner->step++;
	} else {
		if (!tuner->passed)
			tuner->failed |= 1u << tuner->state;
		tuner->step = middle_of_longest(tuner->passed, tuner->count);
		tuner->chosen = true;
	}
	tuner->ops->apply(tuner->context, tuner->state, tuner->step);
	test_step(link, tuner);
}

/* Our own tests, once nothing of the remote waits */
static void tune_own(const struct ucie_link *link,
		     struct ucie_link_tuner *tuner, uint32_t status)
{
	switch (tuner->work) {
	case WORK_NEW:
		begin_state(link, tuner);
		break;
	case WORK_TESTING:
		if (job_lost(link)) { /* it was for a state that is over */
			WRITE(link, TRAIN_CTRL, MASK(TRAIN_CTRL_CLEAR_FLAGS));
			tuner->work = WORK_NEW;
		}
		break;
	case WORK_TESTED:
		next_step(link, tuner);
		break;
	case WORK_LEAVING:
		/* Finish would also answer a sweep that began just now */
		if (READ(link, TRAIN_STS) != status)
			break;
		WRITE(link, TRAIN_CTRL, MASK(TRAIN_CTRL_FINISH));
		tuner->work = WORK_LEFT;
		break;
	default:

		/* Sweep may have taken Finish as its answer */
		if (tuner->sweeps)
			tuner->work = WORK_LEAVING;
		tuner->sweeps = 0;
		break;
	}
}

static void calibrate(const struct ucie_link *link,
		      struct ucie_link_tuner *tuner)
{
	/* Failed training can leave a request behind, for no state at all */
	if (tuner->ops->calibrate &&
	    (tuner->state == UCIEREG_STATE_MBINIT_CAL ||
	     tuner->state == UCIEREG_STATE_MBTRAIN_TXSELFCAL ||
	     tuner->state == UCIEREG_STATE_MBTRAIN_RXCLKCAL))
		tuner->ops->calibrate(tuner->context, tuner->state);
	WRITE(link, CAL_CTRL, MASK(CAL_CTRL_SW_DONE));
}

void ucie_link_tune(const struct ucie_link *link, struct ucie_link_tuner *tuner)
{
	static const struct ucie_link_test_result none;
	struct ucie_link_test_result result;

	/* Read before the state, which then can't be older than the request */
	bool pending = FIELD(link, CAL_STATUS, PENDING);
	uint32_t status = READ(link, TRAIN_STS);
	bool continues;

	if (GET(status, TRAIN_STS_SUBSTATE) != tuner->state) {
		tuner->state = GET(status, TRAIN_STS_SUBSTATE);
		tuner->work = WORK_NEW;
		tuner->sweeps = 0;
		tuner->last = none;
	}
	if (!GET(status, TRAIN_STS_SW_ACTIVE) || drop_old(link, status))
		return;

	if (pending) {
		calibrate(link, tuner);
	} else if (GET(status, TRAIN_STS_PHASE_REQ)) {
		if (tuner->ops->set_phase)
			tuner->ops->set_phase(tuner->context,
					      GET(status, TRAIN_STS_PHASE));
		WRITE(link, TRAIN_CTRL, MASK(TRAIN_CTRL_PHASE_DONE));
	} else if (ucie_link_take_result(link, &result) == UCIE_LINK_OK) {
		if (result.of_remote) {
			tuner->sweeps++;
			tuner->last = result;
		} else if (tuner->work == WORK_TESTING) {
			tuner->good = result.pass;
			tuner->work = WORK_TESTED;
		}
	} else if (GET(status, TRAIN_STS_SWEEP_WAITING)) {
		continues = tuner->ops->sweep &&
			    tuner->ops->sweep(tuner->context,
					      tuner->last.of_remote ?
						      &tuner->last :
						      NULL);
		WRITE(link, TRAIN_CTRL,
		      continues ? MASK(TRAIN_CTRL_REPEAT) :
				  MASK(TRAIN_CTRL_FINISH));
		tuner->sweeps = 0;
		tuner->last = none;
	} else if (!GET(status, TRAIN_STS_TX_HOLD) &&
		   !GET(status, TRAIN_STS_RX_HOLD) &&
		   GET(status, TRAIN_STS_WAITING_FOR_JOB)) {
		/* Nothing moves while a test of either die runs */
		tune_own(link, tuner, status);
	}
}
