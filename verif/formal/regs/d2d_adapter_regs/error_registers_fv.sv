// Adapter's error registers. Events set status bits, writing 1 clears them,
// mask and severity select the output of a newly set bit, and two logs keep the
// first event. The remote has access over the sideband. The Physical Layer log
// works the same way and drives no output.

module error_registers_fv
  import spec_fdi_pkg::*;
  import spec_ltsm_pkg::*;
  import link_status_pkg::*;
#(
  // Adapter's registers in the D2D and PHY register block
  parameter logic [14:0] BLOCK_ADDRESS,

  // Registers of the Link's own capability, and its mailbox
  parameter logic [14:0] LINK_ADDRESS,
  parameter logic [14:0] MAILBOX_ADDRESS,

  // Maximum cycles until the response to an access from either side
  parameter int MAX_ANSWER_CYCLES,

  // Maximum cycles from an event to its output and to the First Fatal Error
  // Indicator. The spec defines neither limit.
  parameter int MAX_OUTPUT_CYCLES,
  parameter bit HAS_FLITS
) (
  input logic clk,
  input logic rst,
  input logic link_rst,

  // Resets the Adapter and the Protocol Layer, not these registers
  input logic controller_rst,

  // Register bus
  input logic a_valid,
  input logic a_ready,
  input logic [2:0] a_opcode,
  input logic [14:0] a_address,
  input logic [3:0] a_mask,
  input logic [31:0] a_data,
  input logic d_valid,
  input logic d_ready,
  input logic [31:0] d_data,

  // Accesses of the remote
  input logic remote_valid,
  input logic remote_ready,
  input logic remote_write,
  input logic remote_is_64,
  input logic [23:0] remote_address,
  input logic [7:0] remote_be,
  input logic [63:0] remote_data,
  input logic remote_answer,
  input logic remote_answer_ready,
  input logic remote_unsupported,
  input logic [63:0] remote_rdata,

  // Events of the Adapter, one per cycle at 1
  input logic timeout_valid,
  input logic [3:0] timeout_code,
  input logic [2:0] timeout_request,
  input logic access_timeout,
  input logic fdi_queue_lost,
  input logic rdi_queue_lost,
  input logic parity_error,
  input logic undeliverable,
  input logic message_fatal,
  input logic message_nonfatal,
  input logic message_correctable,
  input logic exchange_invalid,
  input logic exchange_done,

  // PHY's three error signals, one event per rising edge
  input logic phy_fatal,
  input logic phy_nonfatal,
  input logic phy_correctable,
  input logic [3:0] fdi_sts,

  // Same state as the Protocol Layer has it, and the format that it
  // received
  input logic [3:0] proto_link_state,
  input logic format_valid,
  input logic [3:0] link_format,
  input logic [3:0] rdi_sts,
  input logic [3:0] lt_state,

  // Inputs of the Physical Layer log. A rising fatal training error is one
  // event, qualified by its cause. The next three count once per cycle at 1.
  input logic training_fatal,
  input logic training_timeout,
  input logic rdi_timeout,
  input logic remote_link_error,
  input logic phy_internal,
  input logic [7:0] phy_state,
  input logic lanes_reversed,
  input logic width_degraded,

  // Words lost behind FDI
  input logic chip_overflow,

  // Completed mailbox access
  input logic mailbox_ends,
  input logic [1:0] mailbox_status,
  input logic mailbox_header_valid,
  input logic [63:0] mailbox_header,

  // Adapter's request to take RDI to LinkError
  input logic lp_linkerror,

  // Errors that exist only with a flit format. Retry corrects the first two.
  input logic flit_crc_error,
  input logic flit_mended,
  input logic flit_broken,
  input logic flit_lost,
  input logic link_test_error,

  // Outputs to the Adapter and the Protocol Layer
  input logic fatal,
  input logic nonfatal,
  input logic correctable,
  input logic [3:0] threshold,
  input logic correctable_report,
  input logic nonfatal_report,
  input logic fatal_report
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;

  // First nine registers are contiguous from offset 10h of the block
  typedef enum logic [3:0] {
    UNCORRECTABLE_STATUS, UNCORRECTABLE_MASK, SEVERITY, CORRECTABLE_STATUS,
        CORRECTABLE_MASK, LOG_1_LOW,
    LOG_1_HIGH, LOG_2, CONTROL, LINK_STATUS, NOTIFY, PHY_LOG_0, PHY_LOG_1
  } word_e;
  localparam int WORD_COUNT = 13;
  localparam logic [14:0] FIRST_WORD_OFFSET = 15'h10;
  localparam logic [14:0] LINK_STATUS_OFFSET = 15'h14, NOTIFY_OFFSET = 15'h18;
  localparam logic [14:0] MAILBOX_CONTROL_OFFSET = 15'h10;
  localparam logic [14:0] PHY_LOG_0_OFFSET = 15'h1080,
      PHY_LOG_1_OFFSET = 15'h1090;
  function automatic logic [12:0] word_address(input int w);
    logic [14:0] status_bit;
    if (w == int'(LINK_STATUS)) status_bit = LINK_ADDRESS + LINK_STATUS_OFFSET;
    else if (w == int'(NOTIFY)) status_bit = LINK_ADDRESS + NOTIFY_OFFSET;
    else if (w == int'(PHY_LOG_0)) begin
      status_bit = BLOCK_ADDRESS + PHY_LOG_0_OFFSET;
    end else if (w == int'(PHY_LOG_1)) begin
      status_bit = BLOCK_ADDRESS + PHY_LOG_1_OFFSET;
    end else begin
      status_bit = BLOCK_ADDRESS + FIRST_WORD_OFFSET + 15'(4 * w);
    end
    return status_bit[14:2];
  endfunction

  // Uncorrectable and correctable status bits
  typedef enum logic [2:0] {
    TIMEOUT, OVERFLOW, INTERNAL, MESSAGE_FATAL, MESSAGE_NONFATAL, EXCHANGE
  } uncorrectable_e;
  localparam int UNCORRECTABLE_COUNT = 6;
  typedef enum logic [2:0] {
    CRC, RETRAINED, CORRECTED, MESSAGE_CORRECTABLE, PARITY
  } correctable_e;
  localparam int CORRECTABLE_COUNT = 5;
  localparam logic [UNCORRECTABLE_COUNT-1:0] SEVERITY_RESET = 6'b101111;
  localparam logic [3:0] THRESHOLD_RESET = 4'b0100;
  localparam int REPORT_COUNT = 6;

  // Header Log 2, and the codes that this Adapter can have a reason for
  localparam int CODE_LSB = 0, OVERFLOW_LSB = 4, REQUEST_LSB = 7,
    EXCHANGE_BIT = 13, FORMAT_LSB = 14, FIRST_FATAL_LSB = 18;
  localparam logic [3:0] CODE_RESPONSE = 4'b0010, CODE_ACCESS = 4'b0111;
  localparam logic [2:0] LOST_FDI = 3'b011, LOST_RDI = 3'b100;

  // Link Status
  localparam int RAW_BIT = 0, UP_BIT = 15, TRAINS_BIT = 16, CHANGED_BIT = 17,
    CORRECTABLE_SEEN_BIT = 19, NONFATAL_SEEN_BIT = 20, FATAL_SEEN_BIT = 21,
    LINK_FORMAT_LSB = 22;

  // Physical Layer's log
  typedef enum logic [1:0] {
    STATE_TIMEOUT, RDI_TIMEOUT, REMOTE_ERROR, PHY_INTERNAL
  } phy_e;
  localparam int PHY_ERROR_COUNT = 4;
  localparam int PHY_FLAGS_LSB = 8, REVERSED_BIT = 8, DEGRADED_BIT = 9;

  // How a mailbox access ends
  localparam logic [3:0] FORMAT_LAST = 4'd6;
  localparam logic [1:0] STATUS_ABORTED = 2'b00, STATUS_UNSUPPORTED = 2'b01;

  //////////////
  // Accesses //
  //////////////
  wire bus_accepted = a_valid && a_ready;
  wire bus_read = bus_accepted && a_opcode == GET;
  wire remote_aligned = remote_address[1:0] == '0 &&
                        !(remote_is_64 && remote_address[2]);
  wire remote_writes = remote_valid && remote_ready && remote_write &&
                       remote_aligned;

  // Error Log 1 is the lower half of an aligned 64 bits, and the upper half
  // belongs to a second module, which does not exist. A write that enables one
  // of its bytes is refused, and an aborted request must change nothing.
  wire remote_addresses_log = remote_address[23:2] ==
      22'(word_address(int'(PHY_LOG_1)));
  wire remote_write_refused = remote_addresses_log && remote_is_64 &&
                        remote_be[7:4] != '0;

  // Bits of a word that a write enables in this cycle, and their value.
  // Every field that software can write lies within one byte.
  function automatic logic [63:0] write_to_word(input logic [12:0] status_bit);
    logic low, high, bus;
    logic [3:0] be;
    bus = bus_accepted && a_opcode != GET && a_address[14:2] == status_bit;
    low = remote_writes && remote_address[23:2] == 22'(status_bit) &&
        !remote_write_refused;
    high = remote_writes && remote_is_64 &&
           remote_address[23:2] + 22'd1 == 22'(status_bit);
    be = bus ? a_mask : low ? remote_be[3:0] : high ? remote_be[7:4] : '0;
    return {bus ? a_data : high ? remote_data[63:32] : remote_data[31:0],
            {8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
  endfunction
  logic [WORD_COUNT-1:0][31:0] bits, to;
  for (genvar w = 0; w < WORD_COUNT; w++) begin : g_write
    assign {to[w], bits[w]} = write_to_word(word_address(w));
  end
  wire [31:0] mailbox_written_data, mailbox_written_bits;
  assign {mailbox_written_data, mailbox_written_bits} =
    write_to_word(13'((MAILBOX_ADDRESS + MAILBOX_CONTROL_OFFSET) >> 2));
  wire mailbox_triggered = mailbox_written_bits[0] && mailbox_written_data[0];

  ////////////
  // Events //
  ////////////
  // The Controller is in its reset, or was at any time since the last clock
  logic controller_was_rst;
  always_ff @(posedge clk or posedge controller_rst) begin
    if (controller_rst) controller_was_rst <= 1'b1;
    else controller_was_rst <= 1'b0;
  end
  wire resets = controller_rst || controller_was_rst;
  logic resets_q;
  always_ff @(posedge clk) resets_q <= resets;
  logic phy_fatal_q, phy_nonfatal_q, phy_correctable_q;
  logic [3:0] fdi_q, rdi_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      {phy_fatal_q, phy_nonfatal_q, phy_correctable_q} <= '0;
      {fdi_q, rdi_q} <= {STS_RESET, STS_RESET};
    end else begin
      {phy_fatal_q, phy_nonfatal_q, phy_correctable_q} <=
        {phy_fatal, phy_nonfatal, phy_correctable};
      {fdi_q, rdi_q} <= {fdi_sts, rdi_sts};
    end
  end
  wire linkerror = rdi_sts == STS_LINKERROR;

  logic [UNCORRECTABLE_COUNT-1:0] uncorrectable_event, uncorrectable_persists;
  logic [CORRECTABLE_COUNT-1:0] correctable_event, correctable_persists;
  always_comb begin
    uncorrectable_event = '0;
    uncorrectable_event[TIMEOUT] = timeout_valid || access_timeout;
    uncorrectable_event[OVERFLOW] = fdi_queue_lost || rdi_queue_lost;
    uncorrectable_event[INTERNAL] = parity_error || undeliverable ||
        chip_overflow ||
      phy_fatal && !phy_fatal_q || linkerror && rdi_q != STS_LINKERROR ||
      flit_broken || flit_lost;
    uncorrectable_event[MESSAGE_FATAL] = message_fatal;
    uncorrectable_event[MESSAGE_NONFATAL] =
      message_nonfatal || phy_nonfatal && !phy_nonfatal_q;
    uncorrectable_event[EXCHANGE] = exchange_invalid;

    // These causes are levels, and the spec does not say whether a bit that
    // software clears meanwhile may be set again
    uncorrectable_persists = '0;
    uncorrectable_persists[INTERNAL] = linkerror || phy_fatal;
    uncorrectable_persists[MESSAGE_NONFATAL] = phy_nonfatal && resets;

    // Raw Format alone has no Retry and no parity bytes in the data
    correctable_event = '0;
    correctable_event[CRC] = flit_crc_error;
    correctable_event[PARITY] = link_test_error;
    correctable_event[RETRAINED] = fdi_sts == STS_RETRAIN &&
        fdi_q != STS_RETRAIN;
    correctable_event[CORRECTED] =
      phy_correctable && !phy_correctable_q || flit_mended;
    correctable_event[MESSAGE_CORRECTABLE] = message_correctable;

    // Controller reset loses the event history, so a level that is still
    // asserted may count again
    correctable_persists = '0;
    correctable_persists[RETRAINED] = fdi_sts == STS_RETRAIN && resets;
    correctable_persists[CORRECTED] = phy_correctable && resets;
  end

  ///////////////////////////////
  // Status, mask and severity //
  ///////////////////////////////
  logic [UNCORRECTABLE_COUNT-1:0] uncorrectable_status, uncorrectable_known,
      uncorrectable_mask, severity;
  logic [CORRECTABLE_COUNT-1:0] correctable_status, correctable_known,
      correctable_mask;
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_clear =
    bits[UNCORRECTABLE_STATUS][UNCORRECTABLE_COUNT-1:0] &
        to[UNCORRECTABLE_STATUS][UNCORRECTABLE_COUNT-1:0];
  wire [CORRECTABLE_COUNT-1:0] correctable_clear =
    bits[CORRECTABLE_STATUS][CORRECTABLE_COUNT-1:0] &
        to[CORRECTABLE_STATUS][CORRECTABLE_COUNT-1:0];

  // Read defines a bit that was undefined until then
  wire [WORD_COUNT-1:0] reads;
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_known_now =
      uncorrectable_known | {UNCORRECTABLE_COUNT{reads[UNCORRECTABLE_STATUS]}};
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_value_now =
      uncorrectable_known & uncorrectable_status |
                           ~uncorrectable_known &
                               d_data[UNCORRECTABLE_COUNT-1:0];

  // Bit that is set in this cycle, from 0 or against a clear
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_newly_set =
      uncorrectable_event & (uncorrectable_known_now &
      ~uncorrectable_value_now | uncorrectable_clear);
  wire [CORRECTABLE_COUNT-1:0] correctable_newly_set =
      correctable_event & correctable_known &
      (~correctable_status | correctable_clear);

  // Bits that an asserted level may set in this cycle
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_may_set =
      uncorrectable_persists & ~(uncorrectable_known_now &
      uncorrectable_value_now & ~uncorrectable_clear);

  // Sticky, so only a Domain Reset clears them
  always_ff @(posedge clk) begin
    if (rst) begin
      uncorrectable_status <= '0;
      uncorrectable_known <= '1;
      correctable_status <= '0;
      correctable_known <= '1;
    end else begin
      for (int i = 0; i < CORRECTABLE_COUNT; i++) begin
        if (correctable_event[i]) begin
          {correctable_known[i], correctable_status[i]} <= 2'b11;
        end else if (correctable_persists[i] &&
            !(correctable_known[i] && correctable_status[i] &&
            !correctable_clear[i])) begin
          correctable_known[i] <= 1'b0;
        end else if (correctable_clear[i]) begin
          {correctable_known[i], correctable_status[i]} <= 2'b10;
        end else if (reads[CORRECTABLE_STATUS] && !correctable_known[i]) begin
          {correctable_known[i], correctable_status[i]} <= {1'b1, d_data[i]};
        end
      end
      for (int i = 0; i < UNCORRECTABLE_COUNT; i++) begin
        if (uncorrectable_event[i]) begin
          {uncorrectable_known[i], uncorrectable_status[i]} <= 2'b11;
        end else if (uncorrectable_may_set[i]) uncorrectable_known[i] <= 1'b0;
        else if (uncorrectable_clear[i]) begin
          {uncorrectable_known[i], uncorrectable_status[i]} <= 2'b10;
        end else begin
          {uncorrectable_known[i],
              uncorrectable_status[i]} <= {uncorrectable_known_now[i],
              uncorrectable_value_now[i]};
        end
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst) begin
      uncorrectable_mask <= '1;
      severity <= SEVERITY_RESET;
      correctable_mask <= '1;
    end else begin
      uncorrectable_mask <=
          uncorrectable_mask &
          ~bits[UNCORRECTABLE_MASK][UNCORRECTABLE_COUNT-1:0] |
        to[UNCORRECTABLE_MASK][UNCORRECTABLE_COUNT-1:0] &
            bits[UNCORRECTABLE_MASK][UNCORRECTABLE_COUNT-1:0];
      severity <= severity & ~bits[SEVERITY][UNCORRECTABLE_COUNT-1:0] |
        to[SEVERITY][UNCORRECTABLE_COUNT-1:0] &
            bits[SEVERITY][UNCORRECTABLE_COUNT-1:0];
      correctable_mask <=
          correctable_mask & ~bits[CORRECTABLE_MASK][CORRECTABLE_COUNT-1:0] |
        to[CORRECTABLE_MASK][CORRECTABLE_COUNT-1:0] &
            bits[CORRECTABLE_MASK][CORRECTABLE_COUNT-1:0];
    end
  end

  ////////////////////////
  // Physical Layer log //
  ////////////////////////
  // A training error sets the state timeout bit if a timeout caused it, and the
  // internal error bit otherwise
  logic training_fatal_q;
  always_ff @(posedge clk) begin
    if (rst) training_fatal_q <= 1'b0;
    else training_fatal_q <= training_fatal;
  end
  wire training_fails = training_fatal && !training_fatal_q;
  logic [PHY_ERROR_COUNT-1:0] phy_error_event;
  always_comb begin
    phy_error_event[STATE_TIMEOUT] = training_fails && training_timeout;
    phy_error_event[RDI_TIMEOUT] = rdi_timeout;
    phy_error_event[REMOTE_ERROR] = remote_link_error;
    phy_error_event[PHY_INTERNAL] =
      phy_internal || training_fails && !training_timeout;
  end

  // Error that is still asserted at a controller reset may count again
  wire phy_error_persists = training_fatal && resets;
  logic [PHY_ERROR_COUNT-1:0] phy_error_status, phy_error_known;
  wire [31:0] phy_error_written = bits[PHY_LOG_1] & to[PHY_LOG_1];
  wire [PHY_ERROR_COUNT-1:0] phy_error_clear =
      phy_error_written[PHY_FLAGS_LSB +: PHY_ERROR_COUNT];
  always_ff @(posedge clk) begin
    if (rst) begin
      phy_error_status <= '0;
      phy_error_known <= '1;
    end else begin
      for (int i = 0; i < PHY_ERROR_COUNT; i++) begin
        if (phy_error_event[i]) begin
          {phy_error_known[i], phy_error_status[i]} <= 2'b11;
        end else if (phy_error_persists &&
            i inside {int'(STATE_TIMEOUT), int'(PHY_INTERNAL)}
                 && !(phy_error_known[i] && phy_error_status[i] &&
                     !phy_error_clear[i])) begin
          phy_error_known[i] <= 1'b0;
        end else if (phy_error_clear[i]) begin
          {phy_error_known[i], phy_error_status[i]} <= 2'b10;
        end else if (reads[PHY_LOG_1] && !phy_error_known[i]) begin
          {phy_error_known[i], phy_error_status[i]} <= {1'b1,
              d_data[PHY_FLAGS_LSB + i]};
        end
      end
    end
  end

  // Current state and the three before it. The text gives no time limit, so
  // the first cycle of a new state is not checked.
  logic [3:0][7:0] state_history;
  wire state_shown = phy_state == state_history[0];
  always_ff @(posedge clk) begin
    if (rst) state_history <= '0;
    else if (!state_shown) state_history <= {state_history[2:0], phy_state};
  end

  // Lane reversal and width degrade, which the log keeps after the Link goes
  // down
  logic lanes_known, reversed_q, degraded_q;
  always_ff @(posedge clk) begin
    if (rst) {lanes_known, reversed_q, degraded_q} <= 3'b100;
    else if (lt_state inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN, LT_LINKINIT,
                              LT_ACTIVE, LT_PHYRETRAIN}) begin
      lanes_known <= 1'b1;
      {reversed_q, degraded_q} <= {lanes_reversed, width_degraded};
    end
  end

  //////////////////
  // Header Log 1 //
  //////////////////
  // The header of a refused mailbox access. It is checked until the next
  // access, and not after a timeout or a success.
  logic log_1_known;
  logic [63:0] log_1;
  always_ff @(posedge clk) begin
    if (rst) {log_1_known, log_1} <= {1'b1, 64'h0};
    else if (mailbox_ends) begin
      log_1_known <= mailbox_header_valid &&
        mailbox_status inside {STATUS_ABORTED, STATUS_UNSUPPORTED};
      log_1 <= mailbox_header;
    end else if (mailbox_triggered) log_1_known <= 1'b0;
  end

  //////////////////
  // Header Log 2 //
  //////////////////
  // The reason of the first timeout and of the first overflow. A clear retains
  // no reason, so an error in the cycle of the clear counts as the first. Of
  // two simultaneous errors either may be logged.
  logic timeout_code_known, timeout_code_either, timeout_request_known,
      overflow_source_known, overflow_source_either;
  logic [3:0] first_timeout_code;
  logic [2:0] first_timeout_request, first_overflow_source;
  always_ff @(posedge clk) begin
    if (rst) begin
      {timeout_code_known, timeout_code_either, timeout_request_known} <= '0;
      {overflow_source_known, overflow_source_either} <= '0;
    end else begin
      if (uncorrectable_newly_set[TIMEOUT]) begin
        first_timeout_code <= timeout_valid ? timeout_code : CODE_ACCESS;
        first_timeout_request <= timeout_request;
        timeout_code_known <= !(timeout_valid && access_timeout);
        timeout_code_either <= timeout_valid && access_timeout;
        timeout_request_known <= !access_timeout &&
            timeout_code == CODE_RESPONSE;
      end else if (uncorrectable_clear[TIMEOUT]) begin
        {timeout_code_known, timeout_code_either, timeout_request_known} <= '0;
      end
      if (uncorrectable_newly_set[OVERFLOW]) begin
        first_overflow_source <= fdi_queue_lost ? LOST_FDI : LOST_RDI;
        overflow_source_known <= !(fdi_queue_lost && rdi_queue_lost);
        overflow_source_either <= fdi_queue_lost && rdi_queue_lost;
      end else if (uncorrectable_clear[OVERFLOW]) begin
        {overflow_source_known,
            overflow_source_either} <= '0;
      end
    end
  end

  // First Fatal Error Indicator names one of these bits, or is armed for
  // the next fatal error. Clearing the named bit arms it, also for an error in
  // the same cycle. The text leaves open whether an error of severity 0, or a
  // repeat on a set bit, counts. After those either is allowed until each
  // candidate bit has been cleared.
  logic indicator_armed, indicator_armed_q;
  logic [UNCORRECTABLE_COUNT-1:0] indicator_candidates, indicator_candidates_q;
  wire [4:0] first_fatal_indicator = d_data[FIRST_FATAL_LSB +: 5];

  // Text gives no time limit, so one cycle is allowed
  wire indicator_settled = !indicator_armed && !indicator_armed_q &&
      indicator_candidates == indicator_candidates_q;

  // Read resolves which candidate it is
  wire [UNCORRECTABLE_COUNT-1:0] candidates_now = reads[LOG_2] &&
      indicator_settled ?
    indicator_candidates & UNCORRECTABLE_COUNT'(1 << first_fatal_indicator) :
        indicator_candidates;
  wire [UNCORRECTABLE_COUNT-1:0] candidates_kept =
      candidates_now & ~uncorrectable_clear &
      (~uncorrectable_known_now | uncorrectable_value_now);
  wire indicator_rearms = indicator_armed ||
      |(candidates_now & uncorrectable_clear) || candidates_kept == '0;
  always_ff @(posedge clk) begin
    if (rst) begin
      {indicator_armed, indicator_armed_q} <= '1;
      {indicator_candidates, indicator_candidates_q} <= '0;
    end else begin
      {indicator_armed_q, indicator_candidates_q} <= {indicator_armed,
          indicator_candidates};
      indicator_armed <= indicator_rearms &&
          !(|(uncorrectable_newly_set & severity));
      indicator_candidates <= candidates_kept | (indicator_rearms ?
          uncorrectable_event | uncorrectable_persists : '0);
    end
  end

  // Indicator value that software read last
  logic [4:0] read_indicator_q;
  logic read_indicator_held;

  //////////////////////////////
  // Link Status and settings //
  //////////////////////////////
  wire link_up = is_link_up(proto_link_state) && is_link_up(rdi_sts);
  logic link_up_q;
  function automatic logic is_link_up(input logic [3:0] checked_state);
    return checked_state inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN, STS_L1,
        STS_L2};
  endfunction

  // Every request for L1 or L2 is refused, so neither side enters them
  assume_error_register_no_low_power_state: assume property (
      !(fdi_sts inside {STS_L1, STS_L2}) &&
          !(proto_link_state inside {STS_L1, STS_L2}) &&
      !(rdi_sts inside {STS_L1, STS_L2})
  );

  // Format is valid well before the Link is up. The text gives no time
  // limit, so the registers may follow one cycle later.
  logic exchange_q;
  logic [3:0] format_q;
  always_ff @(posedge clk) begin
    {exchange_q, format_q} <= {exchange_done, link_format};
  end
  wire link_settled = !resets && !resets_q && link_up_q;
  wire format_defined = link_settled && link_up && format_valid &&
    link_format == format_q &&
    link_format inside {[FORMAT_RAW:FORMAT_LAST]};
  wire link_is_training = link_trains(lt_state, rdi_sts, proto_link_state);

  // Changed between up and down, and the three kinds of error seen
  localparam int SEEN_COUNT = 4;
  typedef enum logic [1:0] {CHANGED, COR_SEEN, NONFATAL_SEEN, FATAL_SEEN}
    seen_e;
  logic [SEEN_COUNT-1:0] seen, seen_known;
  wire [SEEN_COUNT-1:0] seen_event = {|(uncorrectable_event & severity),
    |(uncorrectable_event & ~severity), |correctable_event,
        link_up != link_up_q};
  wire [SEEN_COUNT-1:0] seen_persists = {|(uncorrectable_persists & severity),
    |(uncorrectable_persists & ~severity), |correctable_persists, 1'b0};
  wire [SEEN_COUNT-1:0] seen_read =
    {d_data[FATAL_SEEN_BIT:CORRECTABLE_SEEN_BIT], d_data[CHANGED_BIT]};
  wire [31:0] seen_written = bits[LINK_STATUS] & to[LINK_STATUS];
  wire [SEEN_COUNT-1:0] seen_clear =
    {seen_written[FATAL_SEEN_BIT:CORRECTABLE_SEEN_BIT],
        seen_written[CHANGED_BIT]};
  always_ff @(posedge clk) begin
    if (rst) begin
      link_up_q <= 1'b0;
      seen <= '0;
      seen_known <= '1;
    end else begin
      link_up_q <= link_up;
      for (int i = 0; i < SEEN_COUNT; i++) begin
        // link_status_fv checks this bit over a reset of the Link or Controller
        if (i == int'(CHANGED) && (link_rst || resets)) seen_known[i] <= 1'b0;
        else if (seen_event[i]) {seen_known[i], seen[i]} <= 2'b11;
        else if (seen_persists[i] && !(seen_known[i] && seen[i] &&
                 !seen_clear[i])) seen_known[i] <= 1'b0;
        else if (seen_clear[i]) {seen_known[i], seen[i]} <= 2'b10;
        else if (reads[LINK_STATUS] && !seen_known[i]) begin
          {seen_known[i], seen[i]} <= {1'b1, seen_read[i]};
        end
      end
    end
  end

  // These are not sticky either, so a Link reset may restore their defaults
  logic settings_known;
  logic [3:0] expected_threshold;
  logic [REPORT_COUNT-1:0] expected_reports;
  logic threshold_known, reports_known;
  wire [REPORT_COUNT-1:0] reports_written_bits =
      bits[NOTIFY][16 +: REPORT_COUNT];
  always_ff @(posedge clk) begin
    if (rst) begin
      {threshold_known, expected_threshold} <= {1'b1, THRESHOLD_RESET};
      {reports_known, expected_reports} <= {1'b1, REPORT_COUNT'(0)};
    end else begin
      if (link_rst) begin
        {threshold_known, reports_known} <= '0;
      end else begin
        if (bits[CONTROL][0]) begin
          {threshold_known, expected_threshold} <= {1'b1, to[CONTROL][3:0]};
        end
        if (reports_written_bits[0]) begin
          {reports_known, expected_reports} <= {1'b1,
              to[NOTIFY][16 +: REPORT_COUNT]};
        end
      end
    end
  end

  /////////////////
  // Read values //
  /////////////////
  logic [WORD_COUNT-1:0][31:0] defined_bits, expected_value;
  always_comb begin
    defined_bits = '1;
    expected_value = '0;
    defined_bits[UNCORRECTABLE_STATUS][UNCORRECTABLE_COUNT-1:0] =
        uncorrectable_known;
    expected_value[UNCORRECTABLE_STATUS][UNCORRECTABLE_COUNT-1:0] =
        uncorrectable_status;
    expected_value[UNCORRECTABLE_MASK][UNCORRECTABLE_COUNT-1:0] =
        uncorrectable_mask;
    expected_value[SEVERITY][UNCORRECTABLE_COUNT-1:0] = severity;
    expected_value[CORRECTABLE_STATUS][CORRECTABLE_COUNT-1:0] =
        correctable_status;
    defined_bits[CORRECTABLE_STATUS][CORRECTABLE_COUNT-1:0] = correctable_known;
    expected_value[CORRECTABLE_MASK][CORRECTABLE_COUNT-1:0] = correctable_mask;
    defined_bits[LOG_1_LOW] = {32{log_1_known}};
    defined_bits[LOG_1_HIGH] = {32{log_1_known}};
    {expected_value[LOG_1_HIGH], expected_value[LOG_1_LOW]} = log_1;

    // First Fatal Error Indicator has a rule of its own below
    defined_bits[LOG_2][CODE_LSB +: 4] = {4{timeout_code_known}};
    expected_value[LOG_2][CODE_LSB +: 4] = first_timeout_code;
    defined_bits[LOG_2][OVERFLOW_LSB +: 3] = {3{overflow_source_known}};
    expected_value[LOG_2][OVERFLOW_LSB +: 3] = first_overflow_source;
    defined_bits[LOG_2][REQUEST_LSB +: 3] = {3{timeout_request_known}};
    expected_value[LOG_2][REQUEST_LSB +: 3] = first_timeout_request;

    // Text gives no time limit, so a change may take a cycle to appear
    defined_bits[LOG_2][EXCHANGE_BIT] = exchange_done == exchange_q;
    expected_value[LOG_2][EXCHANGE_BIT] = exchange_done;

    // Negotiated once the exchange of parameters is done
    defined_bits[LOG_2][FORMAT_LSB +: 4] = {4{format_defined && exchange_q}};
    expected_value[LOG_2][FORMAT_LSB +: 4] = link_format;
    defined_bits[LOG_2][FIRST_FATAL_LSB +: 5] = '0;

    // Bits 17 to 4 are for Retry, CRC and the parity bytes, which aren't
    // implemented
    defined_bits[CONTROL][3:0] = {4{threshold_known}};
    expected_value[CONTROL][3:0] = expected_threshold;
    defined_bits[CONTROL][9:4] = '0;
    defined_bits[CONTROL][17:13] = '0;

    // link_status_fv checks width, speed and the bandwidth bits
    defined_bits[LINK_STATUS][18:7] = '0;
    defined_bits[LINK_STATUS][TRAINS_BIT] = 1'b1;
    defined_bits[LINK_STATUS][UP_BIT] = 1'b1;
    expected_value[LINK_STATUS][UP_BIT] = link_up;
    defined_bits[LINK_STATUS][RAW_BIT] = format_defined;
    expected_value[LINK_STATUS][RAW_BIT] = link_format == FORMAT_RAW;
    expected_value[LINK_STATUS][TRAINS_BIT] = link_is_training;
    defined_bits[LINK_STATUS][LINK_FORMAT_LSB +: 4] = {4{format_defined}};
    expected_value[LINK_STATUS][LINK_FORMAT_LSB +: 4] = link_format;
    defined_bits[LINK_STATUS][CHANGED_BIT] = seen_known[CHANGED];
    expected_value[LINK_STATUS][CHANGED_BIT] = seen[CHANGED];
    defined_bits[LINK_STATUS][FATAL_SEEN_BIT:CORRECTABLE_SEEN_BIT] =
      seen_known[FATAL_SEEN:COR_SEEN];
    expected_value[LINK_STATUS][FATAL_SEEN_BIT:CORRECTABLE_SEEN_BIT] =
        seen[FATAL_SEEN:COR_SEEN];
    defined_bits[NOTIFY] = '0;
    defined_bits[NOTIFY][16 +: REPORT_COUNT] = {REPORT_COUNT{reports_known}};
    expected_value[NOTIFY][16 +: REPORT_COUNT] = expected_reports;
    defined_bits[PHY_LOG_0][7:0] = {8{state_shown}};
    defined_bits[PHY_LOG_0][31:16] = {16{state_shown}};
    expected_value[PHY_LOG_0][7:0] = state_history[0];
    expected_value[PHY_LOG_0][23:16] = state_history[1];
    expected_value[PHY_LOG_0][31:24] = state_history[2];
    defined_bits[PHY_LOG_0][REVERSED_BIT] = lanes_known;
    expected_value[PHY_LOG_0][REVERSED_BIT] = reversed_q;
    defined_bits[PHY_LOG_0][DEGRADED_BIT] = lanes_known;
    expected_value[PHY_LOG_0][DEGRADED_BIT] = degraded_q;
    defined_bits[PHY_LOG_1][7:0] = {8{state_shown}};
    expected_value[PHY_LOG_1][7:0] = state_history[3];
    defined_bits[PHY_LOG_1][PHY_FLAGS_LSB +: PHY_ERROR_COUNT] = phy_error_known;
    expected_value[PHY_LOG_1][PHY_FLAGS_LSB +: PHY_ERROR_COUNT] =
        phy_error_status;
  end

  // Mailbox rules check that the response is held until accepted, for every
  // address
  for (genvar w = 0; w < WORD_COUNT; w++) begin : g_read
    assign reads[w] = bus_read && a_address[14:2] == word_address(w);

    assert_error_register_bus_read_value: assert property (
        reads[w] |->
            d_valid &&
            (d_data & defined_bits[w]) == (expected_value[w] & defined_bits[w])
    );

    cover_error_register_nonzero_read: cover property (
        reads[w] && (expected_value[w] & defined_bits[w]) != '0
    );
  end
  wire reads_log_2 = reads[LOG_2];

  // Either of two simultaneous errors
  assert_error_register_one_of_two_timeout_codes: assert property (
      reads_log_2 && timeout_code_either |->
        d_data[CODE_LSB +: 4] inside {first_timeout_code, CODE_ACCESS}
  );

  assert_error_register_one_of_two_overflow_sources: assert property (
      reads_log_2 && overflow_source_either |->
        d_data[OVERFLOW_LSB +: 3] inside {LOST_FDI, LOST_RDI}
  );

  cover_error_register_timeout_as_status_cleared: cover property (
      uncorrectable_status[TIMEOUT] && uncorrectable_clear[TIMEOUT] &&
          timeout_valid && !access_timeout &&
        timeout_code != first_timeout_code ##1 reads_log_2
  );

  cover_error_register_overflow_as_status_cleared: cover property (
      uncorrectable_status[OVERFLOW] && uncorrectable_clear[OVERFLOW] &&
          fdi_queue_lost &&
        !rdi_queue_lost && first_overflow_source == LOST_RDI ##1 reads_log_2
  );

  // Remote reads the same values in the bytes that it enables. The upper
  // half of 64 bits is the next register. The response holds the values at the
  // time of the request.
  wire remote_read_accepted = remote_valid && remote_ready && !remote_write &&
                      remote_aligned;
  wire [WORD_COUNT-1:0] remote_low_hit, remote_high_hit;

  // Every enabled byte lies in one of these registers
  wire remote_all_mapped = (|remote_low_hit || remote_be[3:0] == '0) &&
    (!remote_is_64 || |remote_high_hit || remote_be[7:4] == '0);
  logic remote_64_read_pending;
  always_ff @(posedge clk) begin
    if (remote_valid && remote_ready) begin
      remote_64_read_pending <= remote_read_accepted && |remote_low_hit &&
          |remote_high_hit && remote_be == '1;
    end
  end
  for (genvar w = 0; w < WORD_COUNT; w++) begin : g_remote
    assign remote_low_hit[w] = remote_address[23:2] == 22'(word_address(w));
    assign remote_high_hit[w] = remote_is_64 &&
                        remote_address[23:2] + 22'd1 == 22'(word_address(w));
    wire [3:0] be = remote_low_hit[w] ? remote_be[3:0] : remote_be[7:4];
    logic read_pending, pending_in_upper_half;
    logic [31:0] pending_defined_bits, pending_value;
    always_ff @(posedge clk) begin
      if (rst) read_pending <= 1'b0;
      else if (remote_valid && remote_ready) begin
        read_pending <= remote_read_accepted && (remote_low_hit[w] ||
            remote_high_hit[w]) && remote_all_mapped;
        pending_in_upper_half <= remote_high_hit[w];
        pending_defined_bits <= defined_bits[w] &
          {{8{be[3]}}, {8{be[2]}}, {8{be[1]}}, {8{be[0]}}};
        pending_value <= expected_value[w];
      end else if (remote_answer && remote_answer_ready) read_pending <= 1'b0;
    end
    wire [31:0] resp_word = pending_in_upper_half ?
        remote_rdata[63:32] : remote_rdata[31:0];

    assert_error_register_remote_read_value: assert property (
        remote_answer && read_pending |-> !remote_unsupported &&
          (resp_word & pending_defined_bits) ==
              (pending_value & pending_defined_bits)
    );

    cover_error_register_remote_read: cover property (
        remote_answer && read_pending &&
            (pending_value & pending_defined_bits) != '0
    );
  end

  cover_error_register_remote_64_bit_read: cover property (
      remote_answer && remote_64_read_pending && remote_rdata[31:0] != '0 &&
        remote_rdata[63:32] != '0
  );

  cover_error_register_remote_one_byte_read: cover property (
      remote_read_accepted && remote_all_mapped && $onehot(remote_be) &&
          remote_is_64 &&
        remote_be[7:4] != '0 && |remote_high_hit ##1 remote_answer &&
        remote_rdata[63:32] != '0
  );

  // Low address bits are reserved in a request and are not received here
  assert_error_register_remote_address_aligned: assert property (
      remote_valid |-> remote_aligned
  );

  /////////////////////////////////
  // First Fatal Error Indicator //
  /////////////////////////////////
  // The number of a status bit of one of the first errors
  assert_error_register_first_fatal_names_status_bit: assert property (
      reads_log_2 && indicator_settled |->
        first_fatal_indicator < 5'(UNCORRECTABLE_COUNT) &&
            indicator_candidates[first_fatal_indicator[2:0]]
  );

  // Value holds while the named bit stays set
  always_ff @(posedge clk) begin
    if (rst) read_indicator_held <= 1'b0;
    else if (reads_log_2 && first_fatal_indicator < 5'(UNCORRECTABLE_COUNT) &&
             uncorrectable_known[first_fatal_indicator[2:0]] &&
                 uncorrectable_status[first_fatal_indicator[2:0]]) begin
      read_indicator_held <= !uncorrectable_clear[first_fatal_indicator[2:0]];
      read_indicator_q <= first_fatal_indicator;
    end else if (read_indicator_held &&
        uncorrectable_clear[read_indicator_q[2:0]]) read_indicator_held <= 1'b0;
  end

  assert_error_register_first_fatal_kept_while_bit_set: assert property (
      reads_log_2 && read_indicator_held |->
          first_fatal_indicator == read_indicator_q
  );

  // After rearming, the indicator names the next error
  wire sure_armed = indicator_armed && indicator_candidates == '0;

  cover_error_register_first_fatal_rearmed: cover property (
      !indicator_armed && |(indicator_candidates & uncorrectable_clear)
          ##1 sure_armed ##[1:$]
        indicator_settled && reads_log_2 && first_fatal_indicator != '0
  );

  cover_error_register_first_fatal_masked_error: cover property (
      sure_armed && |(uncorrectable_newly_set & severity & uncorrectable_mask)
  );

  // Next error arrives in the clock of the clear
  cover_error_register_first_fatal_error_during_clear: cover property (
      indicator_settled && $onehot(indicator_candidates) &&
          (indicator_candidates & uncorrectable_clear) != '0 &&
        (uncorrectable_event & indicator_candidates) == '0 &&
            |(uncorrectable_newly_set & severity) ##2
        indicator_settled && reads_log_2
  );

  // Bit is cleared while RDI is still in LinkError, and the first error of
  // the next Link is still recorded
  cover_error_register_first_fatal_after_linkerror: cover property (
      linkerror && uncorrectable_clear[INTERNAL] && !uncorrectable_event[INTERNAL]
          ##[1:$]
        sure_armed && link_up ##[1:$] indicator_settled && reads_log_2
  );

  /////////////////////////////////
  // Outputs to the upper layers //
  /////////////////////////////////
  // Assumes that mask and severity are not written while an event propagates
  wire mask_written = |bits[UNCORRECTABLE_MASK] || |bits[SEVERITY] ||
      |bits[CORRECTABLE_MASK];
  localparam int OUTPUT_KINDS = 3, FATAL_KIND = 2;
  wire [OUTPUT_KINDS-1:0] error_outputs = {fatal, nonfatal, correctable};
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_unmasked_event =
      uncorrectable_event & ~uncorrectable_mask;
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_may_signal =
      (uncorrectable_event | uncorrectable_persists) & ~uncorrectable_mask;
  wire [UNCORRECTABLE_COUNT-1:0] uncorrectable_logged =
      (uncorrectable_status | ~uncorrectable_known) & ~uncorrectable_mask;

  // New events on bits that were 0
  wire [OUTPUT_KINDS-1:0] newly_signaled =
      {|(uncorrectable_unmasked_event & uncorrectable_known &
      ~uncorrectable_status & severity),
    |(uncorrectable_unmasked_event & uncorrectable_known &
        ~uncorrectable_status & ~severity),
    |(correctable_event & correctable_known & ~correctable_status &
        ~correctable_mask)};

  // Repeated event on a set bit may signal again
  wire [OUTPUT_KINDS-1:0] may_signal = {|(uncorrectable_may_signal & severity),
      |(uncorrectable_may_signal & ~severity),
    |((correctable_event | correctable_persists) & ~correctable_mask)};
  wire [OUTPUT_KINDS-1:0] logged_signal = {|(uncorrectable_logged & severity),
    |(uncorrectable_logged & ~severity),
        |((correctable_status | ~correctable_known) & ~correctable_mask)};

  // Same over the previous cycles
  logic [MAX_OUTPUT_CYCLES:1][OUTPUT_KINDS-1:0] may_signal_q, logged_signal_q;
  logic [MAX_OUTPUT_CYCLES:1] mask_written_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      {may_signal_q, logged_signal_q} <= '0;
      mask_written_q <= '1;
    end else begin
      may_signal_q <= {may_signal_q, may_signal};
      logged_signal_q <= {logged_signal_q, logged_signal};
      mask_written_q <= {mask_written_q, mask_written};
    end
  end
  logic [OUTPUT_KINDS-1:0] recent_may_signal, recent_logged_signal;
  always_comb begin
    {recent_may_signal, recent_logged_signal} = '0;
    for (int i = 1; i <= MAX_OUTPUT_CYCLES; i++) begin
      recent_may_signal |= may_signal_q[i];
      recent_logged_signal |= logged_signal_q[i];
    end
  end

  // Each newly set bit reaches its output, also against a clear in the same
  // cycle
  for (genvar i = 0; i < UNCORRECTABLE_COUNT; i++) begin : g_unc_shown
    wire unmasked_new_event = uncorrectable_event[i] &&
        uncorrectable_known[i] && !uncorrectable_mask[i];
    wire severity_output = severity[i] ? fatal : nonfatal;

    assert_error_register_uncorrectable_reaches_output: assert property (
        unmasked_new_event && !uncorrectable_status[i] |->
            ##[0:MAX_OUTPUT_CYCLES] severity_output || mask_written
    );

    assert_error_register_uncorrectable_again_reaches_output: assert property (
        unmasked_new_event && uncorrectable_status[i] &&
            uncorrectable_clear[i] |->
          ##[0:MAX_OUTPUT_CYCLES] severity_output || mask_written
    );
  end
  for (genvar i = 0; i < CORRECTABLE_COUNT; i++) begin : g_cor_shown
    if (HAS_FLITS || !(i inside {int'(CRC), int'(PARITY)})) begin : g_built
      // Controller ignores events during its reset, and the text does not
      // address errors in consecutive cycles
      wire unmasked_new_event = correctable_event[i] && correctable_known[i] &&
          !correctable_mask[i] && !resets &&
        !may_signal_q[1][0];

      assert_error_register_correctable_reaches_output: assert property (
          unmasked_new_event && !correctable_status[i] |->
            ##[0:MAX_OUTPUT_CYCLES] correctable || mask_written || resets
      );

      assert_error_register_correctable_again_reaches_output: assert property (
          unmasked_new_event && correctable_status[i] && correctable_clear[i] |->
            ##[0:MAX_OUTPUT_CYCLES] correctable || mask_written || resets
      );

      cover_error_register_correctable_shown: cover property (
          unmasked_new_event && !correctable_status[i] ##1 correctable
      );
    end
  end
  for (genvar k = 0; k < OUTPUT_KINDS; k++) begin : g_kind
    // Only a newly set bit reaches an output
    assert_error_register_output_only_for_unmasked: assert property (
        error_outputs[k] |->
            may_signal[k] || logged_signal[k] || recent_may_signal[k] ||
            recent_logged_signal[k]
    );

    assert_error_register_no_output_without_event: assert property (
        $rose(error_outputs[k]) && !mask_written && mask_written_q == '0 |->
            may_signal[k] || recent_may_signal[k]
    );

    // Two outputs are pulses, counted per rising edge by the receiver, so an
    // output that stays high would hide the next error
    if (k != FATAL_KIND) begin : g_pulse
      assert_error_register_one_pulse_per_event: assert property (
          newly_signaled[k] && mask_written_q == '0 && !recent_may_signal[k] &&
              !resets |->
            ##[0:MAX_OUTPUT_CYCLES] $rose(error_outputs[k]) || mask_written ||
                resets
      );

      cover_error_register_two_output_pulses: cover property (
          $rose(error_outputs[k]) ##[1:$] $rose(error_outputs[k])
      );
    end

    cover_error_register_output_raised: cover property (
        newly_signaled[k] && !mask_written
            ##[0:MAX_OUTPUT_CYCLES] error_outputs[k]
    );
  end

  // Pending errors survive a controller reset
  cover_error_register_errors_kept_over_controller_reset: cover property (
      |uncorrectable_status && |correctable_status && !resets ##1 resets
          ##[1:$] !resets ##[1:$]
        !resets && reads[UNCORRECTABLE_STATUS] &&
            |(uncorrectable_status & uncorrectable_known)
  );

  // PHY pulse of any length is one event
  assert_error_register_phy_pulse_counts_once: assert property (
      (phy_correctable && phy_correctable_q ||
       phy_nonfatal && phy_nonfatal_q) |-> resets
  );

  cover_error_register_two_phy_events: cover property (
      phy_correctable && !resets ##[2:$] phy_correctable && !resets
  );

  cover_error_register_masked_error: cover property (
      |(uncorrectable_newly_set & uncorrectable_mask)
  );

  // Adapter timeout, a Receiver overflow and an internal error "will bring
  // the Link Down", at any mask and severity, also while only RDI is up. The
  // limit of cycles is a choice of the design.
  localparam int MAX_LINK_DOWN_CYCLES = 16;
  wire rdi_up = is_link_up(rdi_sts);
  for (genvar i = int'(TIMEOUT); i <= int'(INTERNAL); i++) begin : g_down
    assert_error_register_link_goes_down: assert property (
        uncorrectable_event[i] && rdi_up |->
          ##[0:MAX_LINK_DOWN_CYCLES] lp_linkerror || !rdi_up || resets
    );

    cover_error_register_masked_error_takes_link_down: cover property (
        uncorrectable_event[i] && rdi_up && uncorrectable_mask == '1 &&
            severity == '0 && !resets
          ##[1:MAX_LINK_DOWN_CYCLES] lp_linkerror && rdi_up
    );
  end

  // Adapter and the Protocol Layer receive the values that the registers
  // hold
  assert_error_register_threshold_from_register: assert property (
      threshold_known |-> threshold == expected_threshold
  );

  assert_error_register_report_enables_from_register: assert property (
      reports_known |->
      {fatal_report, nonfatal_report, correctable_report} ==
        {expected_reports[4], expected_reports[2], expected_reports[0]}
  );

  ///////////////
  // Responses //
  ///////////////
  // The Adapter's completer relies on both bounds for its own timeout, for
  // requests of the remote and of the Protocol Layer and with any bus traffic
  localparam int WAIT_COUNT_WIDTH = $clog2(MAX_ANSWER_CYCLES + 1);
  localparam int PENDING_WIDTH = 3;
  logic [PENDING_WIDTH-1:0] remote_requests_pending;
  logic [WAIT_COUNT_WIDTH-1:0] cycles_remote_unaccepted, cycles_resp_pending;
  always_ff @(posedge clk) begin
    if (rst) begin
      {remote_requests_pending, cycles_remote_unaccepted,
      cycles_resp_pending} <= '0;
    end else begin
      remote_requests_pending <=
          remote_requests_pending + PENDING_WIDTH'(remote_valid &&
          remote_ready) -
        PENDING_WIDTH'(remote_answer && remote_answer_ready &&
            remote_requests_pending != '0);
      cycles_remote_unaccepted <= !remote_valid || remote_ready ||
          remote_requests_pending != '0 ?
        '0 : cycles_remote_unaccepted + 1'b1;
      cycles_resp_pending <= remote_requests_pending == '0 ||
          remote_answer ? '0 : cycles_resp_pending + 1'b1;
    end
  end

  assert_error_register_remote_request_accepted_in_time: assert property (
      cycles_remote_unaccepted < WAIT_COUNT_WIDTH'(MAX_ANSWER_CYCLES)
  );

  assert_error_register_remote_request_answered_in_time: assert property (
      cycles_resp_pending < WAIT_COUNT_WIDTH'(MAX_ANSWER_CYCLES)
  );

  // Response to a write of the log reports a refusal
  logic log_write_pending, pending_refused;
  always_ff @(posedge clk) begin
    if (rst) {log_write_pending, pending_refused} <= '0;
    else if (remote_valid && remote_ready) begin
      log_write_pending <= remote_writes && remote_addresses_log;
      pending_refused <= remote_write_refused;
    end else if (remote_answer &&
        remote_answer_ready) log_write_pending <= 1'b0;
  end

  assert_error_register_log_write_refusal_reported: assert property (
      remote_answer && log_write_pending |->
          remote_unsupported == pending_refused
  );

  cover_error_register_log_write_refused: cover property (
      remote_answer && log_write_pending && pending_refused &&
          phy_error_status != '0
  );

  cover_error_register_log_write_done: cover property (
      remote_answer && log_write_pending && !pending_refused &&
          phy_error_status != '0
  );

  // Also bounds the counter of pending requests
  assert_error_register_one_remote_request_pending: assert property (
      remote_requests_pending <= PENDING_WIDTH'(1)
  );

  assert_error_register_bus_request_accepted_in_time: assert property (
      a_valid && d_ready |->
          ##[0:MAX_ANSWER_CYCLES] a_ready || !a_valid || !d_ready
  );

  cover_error_register_bus_and_remote_together: cover property (
      a_valid && remote_valid
  );

  cover_error_register_bus_before_remote: cover property (
      remote_valid && !remote_ready && bus_accepted
          ##1 remote_valid && remote_ready
  );

  ////////////
  // Covers //
  ////////////
  // Each error from its cause to its status bit with no other error, without
  // cut points, to show that the Adapter's errors reach the registers
  typedef enum logic [4:0] {
    EXCHANGE_LATE, RESPONSE_LATE, ACTIVE_LATE, ACCESS_LATE, FDI_LOST, RDI_LOST,
    BAD_PARITY, ASTRAY, CHIP_LOST, PHY_FATAL, LINKERROR, FROM_FATAL,
    FROM_NONFATAL, PHY_NONFATAL, BAD_EXCHANGE, RETRAINS, PHY_CORRECTED,
    FROM_CORRECTABLE
  } cause_e;
  localparam int CAUSE_COUNT = 18;
  localparam logic [3:0] CODE_EXCHANGE = 4'b0001, CODE_ACTIVE = 4'b0011;
  logic [CAUSE_COUNT-1:0] causes;
  always_comb begin
    causes = '0;
    causes[EXCHANGE_LATE] = timeout_valid && timeout_code == CODE_EXCHANGE;
    causes[RESPONSE_LATE] = timeout_valid && timeout_code == CODE_RESPONSE;
    causes[ACTIVE_LATE] = timeout_valid && timeout_code == CODE_ACTIVE;
    causes[ACCESS_LATE] = access_timeout;
    causes[FDI_LOST] = fdi_queue_lost;
    causes[RDI_LOST] = rdi_queue_lost;
    causes[BAD_PARITY] = parity_error;
    causes[ASTRAY] = undeliverable;
    causes[CHIP_LOST] = chip_overflow;
    causes[PHY_FATAL] = phy_fatal && !phy_fatal_q;
    causes[LINKERROR] = linkerror && rdi_q != STS_LINKERROR;
    causes[FROM_FATAL] = message_fatal;
    causes[FROM_NONFATAL] = message_nonfatal;
    causes[PHY_NONFATAL] = phy_nonfatal && !phy_nonfatal_q;
    causes[BAD_EXCHANGE] = exchange_invalid;
    causes[RETRAINS] = correctable_event[RETRAINED];
    causes[PHY_CORRECTED] = phy_correctable && !phy_correctable_q;
    causes[FROM_CORRECTABLE] = message_correctable;
  end
  property uncorrectable_from(cause, status_bit);
    $onehot(causes) && causes[cause] && uncorrectable_newly_set[status_bit] ##1
      reads[UNCORRECTABLE_STATUS] && d_data[status_bit];
  endproperty
  property correctable_from(cause, status_bit);
    $onehot(causes) && causes[cause] && correctable_newly_set[status_bit] ##1
      reads[CORRECTABLE_STATUS] && d_data[status_bit];
  endproperty

  cover_error_register_from_exchange_late: cover property (
      uncorrectable_from(EXCHANGE_LATE, TIMEOUT)
  );

  cover_error_register_from_response_late: cover property (
      uncorrectable_from(RESPONSE_LATE, TIMEOUT)
  );

  cover_error_register_from_active_late: cover property (
      uncorrectable_from(ACTIVE_LATE, TIMEOUT)
  );

  cover_error_register_from_access_late: cover property (
      uncorrectable_from(ACCESS_LATE, TIMEOUT)
  );

  cover_error_register_from_fdi_queue: cover property (
      uncorrectable_from(FDI_LOST, OVERFLOW)
  );

  cover_error_register_from_rdi_queue: cover property (
      uncorrectable_from(RDI_LOST, OVERFLOW)
  );

  cover_error_register_from_parity: cover property (
      uncorrectable_from(BAD_PARITY, INTERNAL)
  );

  cover_error_register_from_astray: cover property (
      uncorrectable_from(ASTRAY, INTERNAL)
  );

  cover_error_register_from_chip_overflow: cover property (
      uncorrectable_from(CHIP_LOST, INTERNAL)
  );

  cover_error_register_from_phy_fatal: cover property (
      uncorrectable_from(PHY_FATAL, INTERNAL)
  );

  cover_error_register_from_linkerror: cover property (
      uncorrectable_from(LINKERROR, INTERNAL)
  );

  cover_error_register_from_fatal_message: cover property (
      uncorrectable_from(FROM_FATAL, MESSAGE_FATAL)
  );

  cover_error_register_from_nonfatal_message: cover property (
      uncorrectable_from(FROM_NONFATAL, MESSAGE_NONFATAL)
  );

  cover_error_register_from_phy_nonfatal: cover property (
      uncorrectable_from(PHY_NONFATAL, MESSAGE_NONFATAL)
  );

  cover_error_register_from_parameter_exchange: cover property (
      uncorrectable_from(BAD_EXCHANGE, EXCHANGE)
  );

  cover_error_register_from_retrain: cover property (
      correctable_from(RETRAINS, RETRAINED)
  );

  cover_error_register_from_phy_corrected: cover property (
      correctable_from(PHY_CORRECTED, CORRECTED)
  );

  cover_error_register_from_correctable_message: cover property (
      correctable_from(FROM_CORRECTABLE, MESSAGE_CORRECTABLE)
  );

  // adapter_flit_regs checks how these events leave the mainband
  if (HAS_FLITS) begin : g_flits
    wire [4:0] flit_causes =
      {flit_crc_error, flit_mended, flit_broken, flit_lost, link_test_error};

    cover_error_registers_flit_crc_error_logged: cover property (
        $onehot(flit_causes) && flit_crc_error && correctable_newly_set[CRC] ##1
        reads[CORRECTABLE_STATUS] && d_data[CRC]
    );

    cover_error_registers_corrected_flit_logged: cover property (
        $onehot(flit_causes) && flit_mended && causes == '0 &&
        correctable_newly_set[CORRECTED] ##1 reads[CORRECTABLE_STATUS] && d_data[CORRECTED]
    );

    cover_error_registers_retry_failure_logged: cover property (
        $onehot(flit_causes) && flit_broken && causes == '0 &&
        uncorrectable_newly_set[INTERNAL] ##1 reads[UNCORRECTABLE_STATUS] && d_data[INTERNAL]
    );

    cover_error_registers_lost_flit_logged: cover property (
        $onehot(flit_causes) && flit_lost && causes == '0 &&
        uncorrectable_newly_set[INTERNAL] ##1 reads[UNCORRECTABLE_STATUS] && d_data[INTERNAL]
    );

    cover_error_registers_parity_error_logged: cover property (
        $onehot(flit_causes) && link_test_error && correctable_newly_set[PARITY] ##1
        reads[CORRECTABLE_STATUS] && d_data[PARITY]
    );
  end

  for (genvar i = 0; i < UNCORRECTABLE_COUNT; i++) begin : g_unc
    cover_error_register_uncorrectable_set: cover property (
        uncorrectable_newly_set[i]
    );

    cover_error_register_uncorrectable_event_beats_clear: cover property (
        uncorrectable_event[i] && uncorrectable_clear[i]
    );
  end
  for (genvar i = 0; i < CORRECTABLE_COUNT; i++) begin : g_cor
    // CRC and parity errors belong to the flit formats
    if (HAS_FLITS || !(i inside {int'(CRC), int'(PARITY)})) begin : g_built
      cover_error_register_correctable_set: cover property (
          correctable_newly_set[i]
      );

      cover_error_register_correctable_event_beats_clear: cover property (
          correctable_event[i] && correctable_clear[i]
      );
    end
  end
  for (genvar i = 0; i < PHY_ERROR_COUNT; i++) begin : g_phy
    cover_error_register_phy_log_set: cover property (
        phy_error_event[i] && phy_error_known[i] && !phy_error_status[i]
    );

    cover_error_register_phy_event_beats_clear: cover property (
        phy_error_event[i] && phy_error_clear[i]
    );

    // Cleared, then set again by the next event
    cover_error_register_phy_log_set_again: cover property (
        phy_error_status[i] && phy_error_clear[i] && !phy_error_event[i] ##1
        reads[PHY_LOG_1] && phy_error_known[i] && !phy_error_status[i] ##[1:$]
        phy_error_event[i] ##1 reads[PHY_LOG_1]
    );
  end

  // Error is cleared while the Link is still in LinkError
  cover_error_register_phy_log_cleared_in_linkerror: cover property (
      phy_error_clear[PHY_INTERNAL] && phy_error_status[PHY_INTERNAL] &&
          training_fatal &&
      training_fatal_q && !resets
  );

  cover_error_register_cleared_by_remote: cover property (
      remote_writes && |(uncorrectable_clear & uncorrectable_status)
  );

  cover_error_register_kept_over_link_reset: cover property (
      link_rst && uncorrectable_status[TIMEOUT]
          ##1 !link_rst && uncorrectable_status[TIMEOUT]
  );

  cover_error_register_header_log_1_written: cover property (
      log_1_known && log_1 != '0
  );

  cover_error_register_link_goes_down: cover property (link_up_q && !link_up);

endmodule

// Runtime Link Test's register is at offset 1100h in the register block
bind D2DAdapterRegsView error_registers_fv #(
  .BLOCK_ADDRESS(15'(verif_cfg_pkg::LINK_TEST_BASE - 32'h1100)),
  .LINK_ADDRESS(15'h0),
  .MAILBOX_ADDRESS(15'(verif_cfg_pkg::MAILBOX_BASE)),
  .MAX_ANSWER_CYCLES(8),
  .MAX_OUTPUT_CYCLES(2),
`ifdef HAS_FLIT_FORMATS
  .HAS_FLITS(1'b1)
`else
  .HAS_FLITS(1'b0)
`endif
) u_errors (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset), .controller_rst,
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .a_mask(bus_a_bits_mask),
  .a_data(bus_a_bits_data), .d_valid(bus_d_valid), .d_ready(bus_d_ready),
  .d_data(bus_d_bits_data),
  .remote_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .remote_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .remote_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .remote_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .remote_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .remote_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .remote_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .remote_answer(dut.io_regs_sidebandRegTarget_resp_valid),
  .remote_answer_ready(dut.io_regs_sidebandRegTarget_resp_ready),
  .remote_unsupported(dut.io_regs_sidebandRegTarget_resp_bits_unsupported),
  .remote_rdata(dut.io_regs_sidebandRegTarget_resp_bits_rdata),
  .timeout_valid(dut.io_regs_adapterTimeout_valid),
  .timeout_code(dut.io_regs_adapterTimeout_bits_enc),
  .timeout_request(dut.io_regs_adapterTimeout_bits_lsmResponse),
  .access_timeout(dut.io_regs_remoteRegAccessTimeout),
  .fdi_queue_lost(dut.io_regs_sideband_fdiRxQueuesFull),
  .rdi_queue_lost(dut.io_regs_sideband_rdiRxQueuesFull),
  .parity_error(dut.io_regs_sideband_parityErrEvent),
  .undeliverable(dut.io_regs_sideband_invalidRoute),
  .message_fatal(dut.io_regs_sideband_errMsgFatal),
  .message_nonfatal(dut.io_regs_sideband_errMsgNonFatal),
  .message_correctable(dut.io_regs_sideband_errMsgCorrectable),
  .exchange_invalid(dut.io_regs_invalidParamExchange),
  .exchange_done(dut.io_regs_paramExchSuccess),
  .phy_fatal(dut.io_regs_phyFatalError),
  .phy_nonfatal(dut.io_regs_phyNonFatalError),
  .phy_correctable(dut.io_regs_phyCorrError),
  .fdi_sts(dut.io_regs_linkState), .proto_link_state(proto_status_linkState),
  .format_valid(proto_status_negotiatedProtocolValid),
  .link_format(proto_status_negotiatedFlitFormat),
  .rdi_sts(dut.io_regs_rdiState), .lt_state(phy_status_ltState),
  .training_fatal(phy_status_fatalTrainingError),
  .training_timeout(phy_status_fatalIsTimeout),
  .rdi_timeout(phy_status_sideband_rdiTimeoutEvent),
  .remote_link_error(phy_status_remoteLinkErrorRequest),
  .phy_internal(phy_status_sideband_sbErrorEvent),
  .phy_state(phy_status_currentState),
  .lanes_reversed(phy_status_doLaneReversal),
  .width_degraded(phy_status_widthDegraded),
  .chip_overflow(chip_rxOverflow),
  .mailbox_ends(dut.io_regs_mailboxSideband_resp_valid &&
                dut.io_regs_mailboxSideband_resp_ready),
  .mailbox_status(dut.io_regs_mailboxSideband_resp_bits_status),
  .mailbox_header_valid(dut.io_regs_mailboxSideband_resp_bits_headerValid),
  .mailbox_header(dut.io_regs_mailboxSideband_resp_bits_header),
  .lp_linkerror(rdi_lpLinkError),
`ifdef HAS_FLIT_FORMATS
  .flit_crc_error(dut.io_regs_flit_crcError),
  .flit_mended(dut.io_regs_flit_retryCorrected),
  .flit_broken(dut.io_regs_flit_retryBroken),
  .flit_lost(dut.io_regs_flit_lostFlit),
  .link_test_error(|dut.io_regs_flit_parityStatus_laneErrors),
`else
  .flit_crc_error(1'b0), .flit_mended(1'b0), .flit_broken(1'b0),
  .flit_lost(1'b0), .link_test_error(1'b0),
`endif
  .fatal(dut.io_regs_internalFatalError),
  .nonfatal(dut.io_regs_internalNonFatalError),
  .correctable(dut.io_regs_internalCorrError),
  .threshold(dut.io_regs_remoteRegAccessThreshold),
  .correctable_report(proto_ctrl_corrProtoReport),
  .nonfatal_report(proto_ctrl_nonFatalProtoReport),
  .fatal_report(proto_ctrl_fatalProtoReport));
