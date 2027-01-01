// Addresses of the registers of the UCIe Link, and the bits that the tests use
package link_registers_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  import register_bus_types_pkg::ADDRESS_BITS;

  // Capability of the link starts the address space
  localparam bit [ADDRESS_BITS-1:0] LINK_CONTROL = 'h10;
  localparam bit [ADDRESS_BITS-1:0] LINK_STATUS = 'h14;

  // Addresses of these blocks depend on the build
  localparam bit [ADDRESS_BITS-1:0] MAILBOX_BASE = 'h38;
  localparam bit [ADDRESS_BITS-1:0] ADAPTER_AND_PHY_BASE = 'h1000;
  localparam bit [ADDRESS_BITS-1:0] PHY_VENDOR_BASE = 'h3000;
  localparam bit [ADDRESS_BITS-1:0] ADAPTER_VENDOR_BASE = 'h4000;

  // Fields of both registers with their names in the spec
  typedef struct packed {
    logic [5:0] reserved;
    logic       l2_sideband_power_down;
    logic       priority_sideband;
    logic       performant_sideband;
    logic       is_x8_standard;
    logic       has_x32_in_x64;
    logic       is_x32_advanced;
    logic       parity_error_signaling;
    logic       pcie_latency_optimized;
    logic       pcie_start_header;
    logic       enhanced_multi_protocol;
    logic       latency_optimized_with_bytes;
    logic       latency_optimized;
    logic       start_header_256b;
    logic       end_header_256b;
    logic       flit_68b;
    logic       is_advanced;
    logic       multi_protocol;
    logic       is_retimer;
    logic [3:0] max_speed;
    logic [2:0] max_width;
    logic       raw_format;
  } link_capability_s;

  typedef struct packed {
    logic [7:0] reserved;
    logic       l2_sideband_power_down;
    logic       priority_sideband;
    logic       performant_sideband;
    logic       pcie_latency_optimized;
    logic       pcie_start_header;
    logic       enhanced_multi_protocol;
    logic       latency_optimized_with_bytes;
    logic       latency_optimized;
    logic       start_header_256b;
    logic       end_header_256b;
    logic       flit_68b;
    logic       unused;
    logic       retrain;
    logic       start_training;
    logic [3:0] target_speed;
    logic [3:0] target_width;
    logic       multi_protocol;
    logic       raw_format_enable;
  } link_control_s;

  localparam logic [3:0] FASTEST_SPEED = 7;

  // The two registers encode the widths differently. Returns 0 for a reserved
  // width
  function automatic logic [3:0] target_width_of(logic [2:0] max_width);
    case (max_width)
      0:       return 2;
      1:       return 3;
      2:       return 4;
      3:       return 5;
      4:       return 6;
      7:       return 1;
      default: return 0;
    endcase
  endfunction

  function automatic link_control_s default_link_control(
      link_capability_s capability);
    link_control_s control = '0;
    control.multi_protocol = capability.multi_protocol;
    control.target_width = target_width_of(capability.max_width);
    control.target_speed = capability.max_speed;
    control.flit_68b = capability.flit_68b;
    control.end_header_256b = capability.end_header_256b;
    control.start_header_256b = capability.start_header_256b;
    control.latency_optimized = capability.latency_optimized;
    control.latency_optimized_with_bytes =
        capability.latency_optimized_with_bytes;
    control.enhanced_multi_protocol = capability.enhanced_multi_protocol;
    control.pcie_start_header = capability.pcie_start_header;
    control.pcie_latency_optimized = capability.pcie_latency_optimized;
    control.performant_sideband = capability.performant_sideband;
    control.priority_sideband = capability.priority_sideband;
    control.l2_sideband_power_down = capability.l2_sideband_power_down;
    return control;
  endfunction

  // Unused bit may start with either value, and the others are reserved
  function automatic bit has_link_control_defaults(
      link_capability_s capability, link_control_s control);
    control.unused = 0;
    control.reserved = '0;
    return target_width_of(capability.max_width) != 0 &&
           capability.max_speed <= FASTEST_SPEED &&
           control === default_link_control(capability);
  endfunction

  // Bits of Link Control
  localparam int unsigned RAW_FORMAT_ENABLE = 0;
  localparam int unsigned START_TRAINING = 10;
  localparam int unsigned RETRAIN_LINK = 11;

  // Speed that software requests
  localparam int unsigned WANTED_LSB = 6;
  localparam int unsigned WANTED_BITS = 4;

  // Bits of Link Status
  localparam int unsigned RAW_FORMAT_ENABLED = 0;
  localparam int unsigned LINK_IS_UP = 15;
  localparam int unsigned LINK_STATUS_CHANGED = 17;
  localparam int unsigned CORRECTABLE_ERROR_SEEN = 19;
  localparam int unsigned NONFATAL_ERROR_SEEN = 20;
  localparam int unsigned FATAL_ERROR_SEEN = 21;
  localparam int unsigned STATUS_FORMAT_LSB = 22;

  localparam bit IS_X8_MODULE = verif_cfg_pkg::N_LANES == 8;
  localparam int unsigned STATUS_WIDTH_LSB = 7;
  localparam int unsigned STATUS_WIDTH_BITS = 4;
  localparam int unsigned STATUS_SPEED_LSB = 11;
  localparam int unsigned STATUS_SPEED_BITS = 4;
  localparam int unsigned LINK_TRAINS = 16;
  localparam int unsigned BANDWIDTH_CHANGED = 18;

  // Second protocol, an Advanced Package at half its width, and the features
  // that make the sideband faster or let it sleep
  localparam logic [31:0] UNUSED_FEATURE_BITS = 'h1C00_000E;

  // Bits of Correctable Error Status for a CRC error with Retry and for the
  // parity bytes. Raw Format has neither
  localparam logic [31:0] RETRY_ERROR_BITS = 'h11;

  // Bits of Uncorrectable Error Status and of its severity register
  localparam int unsigned ADAPTER_TIMEOUT = 0;
  localparam int unsigned RECEIVER_OVERFLOW = 1;
  localparam int unsigned INTERNAL_ERROR = 2;
  localparam int unsigned FATAL_MESSAGE = 3;
  localparam int unsigned NONFATAL_MESSAGE = 4;
  localparam int unsigned INVALID_EXCHANGE = 5;

  // Bits of Header Log 2, whose lowest bits have the reason of a timeout
  localparam int unsigned OVERFLOW_KIND_LSB = 4;
  localparam int unsigned LOG_RESPONSE_LSB = 7;

  // Stack whose state machine timed out. This design only has one
  localparam int unsigned LOG_SECOND_STACK = 10;
  localparam int unsigned EXCHANGE_SUCCESSFUL = 13;
  localparam int unsigned LOG_FORMAT_LSB = 14;
  localparam int unsigned FIRST_FATAL_LSB = 18;
  localparam int unsigned FIRST_FATAL_BITS = 5;

  // Negotiated format, in both registers that have it
  localparam int unsigned FORMAT_BITS = 4;
  localparam bit [FORMAT_BITS-1:0] RAW_FORMAT = 1;

  // Bits of Correctable Error Status
  localparam int unsigned ADAPTER_RETRAINED = 1;
  localparam int unsigned CORRECTABLE_INTERNAL = 2;
  localparam int unsigned CORRECTABLE_MESSAGE = 3;

  // Bits of the mailbox, whose index continues in a second word
  localparam int unsigned MAILBOX_BYTE_ENABLE_LSB = 5;
  localparam int unsigned MAILBOX_ADDRESS_LSB = 13;
  localparam int unsigned MAILBOX_TRIGGER = 0;
  localparam int unsigned MAILBOX_STATUS_LSB = 8;

  // Bits of Runtime Link Test Control and Status
  localparam int unsigned LINK_TEST_REPAIR = 2;
  localparam int unsigned LINK_TEST_START = 6;
  localparam int unsigned LINK_TEST_PLANTS_FAULT = 7;

  // Faults of the pin that shows whether software requested the width
  typedef enum int {
    AskedFaultAsItIs, AskedFaultNever, AskedFaultInverted, AskedFaultFromStart
  } asked_fault_e;
  localparam int unsigned LINK_TEST_BUSY = 0;

  // Result of LINKSPEED in a Retrain cycle. Without errors it ends a request,
  // or retrains again for a changed one. It can also wait for the next write of
  // software, and end the request in the clock that accepts the write
  typedef enum int {
    LinkSpeedAny, LinkSpeedWorks, LinkSpeedHasErrors, LinkSpeedWithWrite
  } linkspeed_e;

  // Time at which the PHY enters PHYRETRAIN after RDI. It can wait for the next
  // write of software, and enter in the clock that accepts the write or in the
  // one after it
  typedef enum int {
    RetrainEntryAtOnce, RetrainEntryWithWrite, RetrainEntryAfterWrite
  } retrain_entry_e;

  // Request without Start, with the repair, the Lane of module 0 and the
  // bit that injects a fault
  localparam bit [31:0] LINK_TEST_FIELDS = 'h7F84;

  // Error and Link Testing Control, with the threshold in its lowest byte
  localparam bit [ADDRESS_BITS-1:0] TESTING_CONTROL = 'h1030;

  // Vendor register for all waits of the Adapter for the remote
  localparam bit [ADDRESS_BITS-1:0] ADAPTER_TIMING = 'h308C;

  // Vendor register for the faults that the PHY found on its sideband, with
  // a bit for each. A pin may take a few clocks to show in it
  localparam bit [ADDRESS_BITS-1:0] SIDEBAND_FAULT_REGISTER = 'h3090;
  localparam int unsigned SIDEBAND_FAULTS = 7;
  localparam int unsigned SIDEBAND_FAULT_CLOCKS = 8;

  // Vendor register in which software describes the PHY. The capability of
  // the PHY shows its fields in the same bits, and the build fixes the rest of
  // the capability
  localparam bit [ADDRESS_BITS-1:0] PART_CAPABILITY = 'h3098;
  localparam bit [31:0] PART_CAPABILITY_BITS = 'h27BF8;

  // Upper half of a long access to it, where this design has no register
  localparam bit [ADDRESS_BITS-1:0] ABSENT_REGISTER = PART_CAPABILITY + 4;

  // Bits that define what the PHY sends in its first exchange
  localparam int unsigned VOLTAGE_SWING_LSB = 5;
  localparam int unsigned VOLTAGE_SWING_BITS = 5;
  localparam int unsigned CLOCK_MODE_LSB = 11;
  localparam int unsigned CLOCK_MODE_BITS = 2;
  localparam int unsigned CLOCK_PHASE_LSB = 13;
  localparam int unsigned CLOCK_PHASE_BITS = 2;
  localparam int unsigned RECALIBRATION_SUPPORT = 17;

  // Encoding of the rates in Link Capability, Link Control and the PHY's first
  // exchange. This controller has none above 32 GT/s
  localparam bit [3:0] SPEED_24 = 4'h4;
  localparam bit [3:0] SPEED_32 = 4'h5;
  localparam int unsigned TERMINATION = 3;
  localparam int unsigned CLOCK_MODE_SELECT = 5;
  localparam int unsigned CLOCK_PHASE_SELECT = 6;
  localparam int unsigned RECALIBRATION_ENABLE = 21;

  // Addresses of the vendor registers. The timers count the 800 MHz clock and
  // start at 8, 8, 4 and 16 ms
  localparam bit [ADDRESS_BITS-1:0] BLOCK_LENGTH = 'h8;
  localparam bit [ADDRESS_BITS-1:0] LINK_INTEGRATION = 'h3038;
  localparam bit [ADDRESS_BITS-1:0] TERMINATION_BY_RATE = 'h303C;
  localparam bit [ADDRESS_BITS-1:0] TRAIN_MODE = 'h3040;
  localparam bit [ADDRESS_BITS-1:0] RECALIBRATION_CONTROL = 'h3044;
  localparam bit [ADDRESS_BITS-1:0] TRAIN_JOB = 'h304C;
  localparam bit [ADDRESS_BITS-1:0] TRAIN_CONTROL = 'h3050;
  localparam bit [ADDRESS_BITS-1:0] TRAIN_EDGES = 'h3068;
  localparam bit [ADDRESS_BITS-1:0] TRAIN_TIMING = 'h306C;
  localparam bit [ADDRESS_BITS-1:0] CALIBRATION_CONTROL = 'h3070;
  localparam bit [ADDRESS_BITS-1:0] HANDSHAKE_TIMER = 'h3080;
  localparam bit [ADDRESS_BITS-1:0] RESET_TIMER = 'h3084;
  localparam bit [ADDRESS_BITS-1:0] LINKERROR_TIMER = 'h3088;
  localparam bit [ADDRESS_BITS-1:0] PHY_WORDS = 'h30A0;
  localparam bit [ADDRESS_BITS-1:0] VENDOR_ID = 'h30B0;
  localparam bit [ADDRESS_BITS-1:0] PROTOCOL_CONTROL = 'h4010;
  localparam bit [ADDRESS_BITS-1:0] ERROR_LOG = 'h4014;
  localparam bit [ADDRESS_BITS-1:0] ERROR_MASK = 'h4018;
  localparam bit [31:0] PHY_BLOCK_HEADER = 'h3_D2DE;
  localparam bit [31:0] ADAPTER_BLOCK_HEADER = 'h2_D2DE;
  localparam bit [31:0] BLOCK_BYTES = 'h1000;

  // Both headers show the value of the register instead of the one they start
  // with, which is the ID of the UCIe Consortium
  localparam int unsigned VENDOR_ID_BITS = 16;
  localparam bit [31:0] VENDOR_ID_MASK = (1 << VENDOR_ID_BITS) - 1;
  localparam bit [31:0] CONSORTIUM_ID = 'hD2DE;
  localparam bit [31:0] TRAIN_CLOCKS = 6_400_000;
  localparam bit [31:0] HANDSHAKE_CLOCKS = 6_400_000;
  localparam bit [31:0] RESET_CLOCKS = 3_200_000;
  localparam bit [31:0] LINKERROR_CLOCKS = 12_800_000;

  // Number of words that the PHY holds in each direction. It starts with 5 and
  // 6
  localparam int unsigned WORDS_IN_PHY_BITS = 4;
  localparam int unsigned TX_WORDS_LSB = 0;
  localparam int unsigned RX_WORDS_LSB = 8;
  localparam bit [31:0] WORDS_IN_PHY = 6 << RX_WORDS_LSB | 5 << TX_WORDS_LSB;

  // Words that only show values of the PHY, and the bits that the PHY can
  // set. The flags for a refused job and a lost result are left out, as they
  // are events
  typedef enum int unsigned {
    ShownWordRecalibrationStatus,
    ShownWordTrainStatus,
    ShownWordTimeLeft,
    ShownWordResultLow,
    ShownWordResultHigh,
    ShownWordCalibrationStatus,
    ShownWordPartnerParameters,
    ShownWordPartnerEye
  } shown_word_e;
  localparam int unsigned SHOWN_WORD_COUNT = 8;
  localparam bit [ADDRESS_BITS-1:0] SHOWN_WORDS[SHOWN_WORD_COUNT] = '{
      'h3048, 'h3054, 'h3058, 'h3060, 'h3064, 'h3074, 'h3078, 'h307C};

  // Bit for each data Lane, then Valid, Track and both clock Lanes
  localparam int unsigned RESULT_PASS_WIDTH = verif_cfg_pkg::N_LANES + 4;
  localparam bit [31:0] RESULT_PASS_BITS = (1 << RESULT_PASS_WIDTH) - 1;
  localparam bit [31:0] SHOWN_BITS[SHOWN_WORD_COUNT] = '{
      'h3F, 'h3F_FFC3, 'hFF_FFFF, 32'hF000_0000 | RESULT_PASS_BITS,
      'hF001_6000, 'h1, 'h9F, 'h1_FFFF};
  typedef logic [SHOWN_WORD_COUNT-1:0][31:0] shown_words_t;

  // Flags for a refused job and a lost result
  localparam bit [31:0] TRAINER_FLAG_BITS = 'h18;

  // Both words of a result contain its number
  localparam int unsigned RESULT_NUMBER = 28;
  localparam int unsigned SOFTWARE_TRAINS = 15;
  localparam int unsigned SWEEP_WAITS = 21;

  localparam int unsigned RESULT_WAITS = 16;
  localparam int unsigned RESULT_COUNT = 6;
  localparam int unsigned RESULT_COUNT_BITS = 4;
  localparam int unsigned RESULTS_MOST = 8;

  // High for as long as software can read the reason in a register and has
  // enabled the interrupt
  typedef enum int unsigned {
    InterruptLinkEvent,
    InterruptLinkError,
    InterruptTraining,
    InterruptWordError
  } interrupt_e;
  localparam int unsigned INTERRUPTS = 4;

  // Each reason in Link Status, and its enable in the register with both
  // controls. The enable of an error is one bit above the enable for the report
  // of the Protocol Layer
  localparam int unsigned LINK_REASONS = 5;
  localparam int unsigned REASON_BITS[LINK_REASONS] = '{17, 18, 19, 20, 21};
  localparam int unsigned ENABLE_BITS[LINK_REASONS] = '{0, 1, 17, 19, 21};
  localparam int unsigned FIRST_ERROR_REASON = 2;
  localparam int unsigned TRAINING_INTERRUPT_ENABLE = 2;

  // Commands on the pins of the PHY
  typedef enum int unsigned {
    PhyCommandTrainFinish,
    PhyCommandTrainAbort,
    PhyCommandTrainPop,
    PhyCommandTrainRepeat,
    PhyCommandTrainFail,
    PhyCommandTrainPhaseDone,
    PhyCommandCalibrationDone,
    PhyCommandRecalibrationStart,
    PhyCommandRecalibrationAdjust,
    PhyCommandRecalibrationFinish
  } phy_command_e;
  localparam int unsigned PHY_COMMANDS = 10;

  // In the same order, with the first command in the lowest bit
  typedef struct packed {
    logic recalibration_finish;
    logic recalibration_adjust;
    logic recalibration_start;
    logic calibration_done;
    logic train_phase_done;
    logic train_fail;
    logic train_repeat;
    logic train_pop;
    logic train_abort;
    logic train_finish;
  } phy_commands_s;

  localparam bit [ADDRESS_BITS-1:0] COMMAND_WORDS[PHY_COMMANDS] = '{
      'h3050, 'h3050, 'h3050, 'h3050, 'h3050, 'h3050, 'h3070,
      'h3044, 'h3044, 'h3044};
  localparam int unsigned COMMAND_BITS[PHY_COMMANDS] = '{
      0, 1, 2, 4, 5, 6, 0, 1, 2, 3};

  // Results of the parameter exchange that no register shows
  typedef struct packed {
    logic [4:0] voltage_swing;
    logic [3:0] data_rate;
    logic clock_phase;
    logic is_half_module;
    logic has_sideband_features;
    logic [1:0] module_number;
  } unshown_parameters_s;

  // Bits of three registers that decide the termination, one for each die
  typedef struct packed {
    logic of_remote;
    logic of_this_die;
  } terminations_s;
  localparam bit [ADDRESS_BITS-1:0] PHY_CONTROL = 'h2004;
  localparam int unsigned REMOTE_MAY_TERMINATE = 0;
  localparam bit [ADDRESS_BITS-1:0] PHY_CAPABILITY = 'h2000;
  localparam int unsigned EQUALIZER = 4;

  // Either of them requests 8 Lanes from the remote. The text on MBINIT.PARAM
  // has the first at bit 20, and both register tables at 22
  localparam int unsigned HALF_WIDTH_PART = 22;
  localparam int unsigned FORCED_HALF_WIDTH = 8;
  localparam int unsigned REMOTE_RATES_LSB = 8;

  // Largest width that this die may have
  localparam bit [ADDRESS_BITS-1:0] LINK_CAPABILITY = 'hC;
  localparam int unsigned MAX_WIDTH_LSB = 1;
  localparam bit [2:0] MAX_X16 = 0;
  localparam bit [2:0] MAX_X8 = 7;
  localparam bit [2:0] WIDEST_LISTED = 4;

  // Register in which the PHY shows the working Lanes
  localparam bit [ADDRESS_BITS-1:0] LANE_MAP = 'h2060;

  // Registers of the spec with fields that the PHY uses, the fields that
  // exist here, and their start values
  typedef enum int unsigned {
    SettingWordTargetWidth,
    SettingWordEqualizer,
    SettingWordInitialization,
    SettingWordPattern,
    SettingWordCount,
    SettingWordLaneMask,
    SettingWordThreshold,
    SettingWordRepair,

    // Kinds of our errors that the Protocol Layer may report
    SettingWordReport
  } setting_word_e;
  localparam int unsigned SETTING_WORD_COUNT = 9;
  localparam bit [ADDRESS_BITS-1:0] SETTING_WORDS[SETTING_WORD_COUNT] = '{
      'h10, 'h2004, 'h200C, 'h2010, 'h2020, 'h2030, 'h2050, 'h2100,
      'h18};
  localparam bit [31:0] SETTING_BITS[SETTING_WORD_COUNT] = '{
      'h1C, 'h10, 'h7, 'h7FF_FFFF, 'hFFFF_FFFF,
      (1 << verif_cfg_pkg::N_LANES) - 1, 'hFFFF_FFF0, 'h7F84, 'h15_0000};
  localparam bit [31:0] SETTING_DEFAULTS[SETTING_WORD_COUNT] = '{
      'h8, 'h0, 'h0, 'h2000, 'h4_0004, 'h0, 'h0, 'h0, 'h0};
  typedef logic [SETTING_WORD_COUNT-1:0][31:0] setting_words_t;

  // Values from the registers that the PHY sends in its first exchange
  typedef struct packed {
    logic [VOLTAGE_SWING_BITS-1:0] voltage_swing;
    logic [3:0] data_rate;
    logic clock_mode;
    logic clock_phase;
    logic recalibration;
    logic is_half_module;
    logic has_sideband_features;
    logic [1:0] module_number;
  } sent_parameters_s;

  // Settings that the PHY receives continuously, in the order of the words
  typedef struct packed {
    logic [4:0]  postamble_words;
    logic        clock_parks_low;
    logic        hardware_uses_full_rate;
    logic        finishes_by_itself;
    logic [23:0] finish_watermark;
    logic [7:0]  job;
    logic [15:0] edges;
    logic [23:0] train_clocks;
    logic [23:0] handshake_clocks;
    logic [23:0] reset_clocks;
    logic [23:0] linkerror_clocks;
    logic        software_gives_jobs;
    logic        tests_follow_setup;
    logic        may_recalibrate;
    logic [8:0]  adjustment;
    logic        wants_linkreset;
    logic        wants_disabled;
    logic        wants_linkerror;
    logic [WORDS_IN_PHY_BITS-1:0] tx_words;
    logic [WORDS_IN_PHY_BITS-1:0] rx_words;
  } phy_choices_s;

  // Rates at which this build starts with terminated Receivers, ours in the
  // lower half and those of the remote in the upper one. The build of the chip
  // has them all
  localparam bit [31:0] RATES_TERMINATED = 'h0;

  // Spec leaves these codes to the design. The code for sleep is left out,
  // as this PHY never sleeps
  typedef enum logic [3:0] {
    MainStateReset      = 4'd0,
    MainStateSbInit     = 4'd1,
    MainStateMbInit     = 4'd2,
    MainStateMbTrain    = 4'd3,
    MainStateLinkInit   = 4'd4,
    MainStateActive     = 4'd5,
    MainStatePhyRetrain = 4'd6,
    MainStateTrainError = 4'd7
  } main_state_e;

  // Results of the training for the link, and the values that the remote
  // advertised there
  typedef struct packed {
    logic remote_is_free_running;
    logic remote_wants_quadrature;
    logic recalibration;
    logic is_reversed;
    logic is_degraded;
  } training_report_s;

  // Bits of the PHY's own status. Those of the equalizer and of the correction
  // are for faster links than this one
  localparam bit [ADDRESS_BITS-1:0] PHY_STATUS = 'h2008;
  localparam int unsigned STATUS_TERMINATION = 3;
  localparam int unsigned STATUS_EQUALIZER = 4;
  localparam int unsigned STATUS_CLOCK_MODE = 5;
  localparam int unsigned STATUS_CLOCK_PHASE = 6;
  localparam int unsigned STATUS_REVERSAL = 7;
  localparam int unsigned STATUS_RECALIBRATION = 18;
  localparam logic [31:0] FASTER_LINK_BITS = 'h3FF00;

  // States are in two words, with the latest one in the lowest byte
  localparam bit [ADDRESS_BITS-1:0] PHY_LOG_0 = 'h2080;
  localparam bit [ADDRESS_BITS-1:0] PHY_LOG_1 = 'h2090;
  localparam int unsigned LOG_REVERSAL = 8;
  localparam int unsigned LOG_DEGRADED = 9;
  localparam int unsigned STATES_LOGGED = 4;
  localparam int unsigned STATE_BITS = 8;

  // In the order of their bits in the second word, starting at bit 8
  typedef enum int unsigned {
    PhyEventTrainingTimeout,
    PhyEventHandshakeTimeout,
    PhyEventRemoteLinkError,
    PhyEventInternalError
  } phy_event_e;
  localparam int unsigned PHY_EVENTS = 4;
  localparam int unsigned PHY_EVENT_LSB = 8;
  localparam int unsigned PHY_LOG_CLOCKS = 20;

  typedef enum int unsigned {
    SidebandFaultRouteFromAdapter,
    SidebandFaultRouteFromPhy,
    SidebandFaultRouteFromRemote,
    SidebandFaultUnhandledMessage,
    SidebandFaultReceiveQueueFull,
    SidebandFaultWrongParity,
    SidebandFaultRestOfPacketLost
  } sideband_fault_e;

  // Causes with a bit in the PHY's error log. The sideband faults are last, in
  // the order of their own type
  typedef enum int unsigned {
    PhyCauseFatalTimeout,
    PhyCauseTimeoutWithRetry,
    PhyCauseFatalError,
    PhyCauseHandshakeTimeout,
    PhyCauseRemoteRequest,
    PhyCauseAdapterRoute,
    PhyCausePhyRoute,
    PhyCauseRemoteRoute,
    PhyCauseUnhandledMessage,
    PhyCauseQueueFull,
    PhyCauseParity,
    PhyCauseDeserializer
  } phy_cause_e;
  localparam int unsigned FIRST_SIDEBAND_CAUSE = PhyCauseAdapterRoute;
endpackage
