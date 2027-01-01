// Checks that the sideband link deserializer delivers every packet that the
// remote sends in PACKET mode completely and exactly once, and nothing else.
// sideband_link_deserializer_fv covers RAW mode. Here RAW mode comes first, as
// after each RESET, and PACKET mode may begin at any time.

module sideband_link_deserializer_packet_fv
  import verif_cfg_pkg::*;
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic rx_en_in,
  input logic rx_data_in,
  input logic rx_en,
  input logic rx_data,
  input logic rx_packet,
  input logic flush,
  input logic rx_valid,
  input logic rx_ready,
  input logic [127:0] rx_bits,
  input logic rx_invalid,
  input logic rx_out_packet,
  input logic rx_cp_err,
  input logic rx_packet_lost,
  input logic packet_mode_next,

  // Remote loses power or is reset from outside. The first ends the word on
  // the link immediately, the second falls between a header and its data.
  input logic remote_stops_in_word,
  input logic remote_restarts
);

  default disable iff (rst);

  localparam int WORD_UI = 64;
  localparam int MIN_GAP_UI = 32;

  // Upper limit of the cycles for which the consumer stalls a packet
  localparam int MAX_STALL_CYCLES = 4;

  // Upper limit of the clk cycles from the last UI of a packet to its output,
  // including the queue crossing and the consumer's stall
  localparam int MAX_DELIVERY_CYCLES = 16;

  // Lower limit of the clk cycles between two packets, including the drift of
  // the clocks
  localparam int MIN_PACKET_SPACING_CYCLES = 80;
`ifdef SLOW_CONSUMER

  // What logphy_sideband_channel assumes
  localparam int MIN_PORT_SPACING_CYCLES = 7;
`else
  localparam int MIN_PORT_SPACING_CYCLES = MIN_PACKET_SPACING_CYCLES;
`endif

  // After half of the remote's time in RESET, a word may be the first one of a
  // remote that started over. The receiver detects this after 16 clk cycles
  // until a gap is counted, plus the crossings.
  localparam int RESTART_DETECTION_CYCLES = 32;

  // Upper limit of the clk cycles until a lost packet is reported, which is
  // before the next word can end
  localparam int MAX_LOSS_REPORT_CYCLES = 32;

  ////////////
  // Clocks //
  ////////////
  logic [2:0] rises;
  logic clk_has_ticked, slip;
  logic [3:0] cycles_since_slip;
  logic [1:0] clk_rises_since_rx, rx_rises_since_clk;
  sideband_clocks_props u_clocks (
    .clk, .rx_clk, .rst, .rises, .clk_has_ticked, .slip, .cycles_since_slip,
        .clk_rises_since_rx,
    .rx_rises_since_clk);

  //////////////////
  // Remote model //
  //////////////////
  // Number of UI before this one at the same strobe level. It has no reset and
  // starts at any value, because the remote is not reset together with this
  // side.
  logic [7:0] ui_since_strobe_change;
  always_ff @(posedge rx_clk) begin
    ui_since_strobe_change <=
      rx_en_in != rx_en ?
          '0 : ui_since_strobe_change + (ui_since_strobe_change != 8'hff);
  end

  // Remote that enters RESET by itself first completes its packet, header and
  // data. One that is stopped from outside ends a word early, and so may the
  // SBINIT pattern at the end of its time.
  assume_link_deserializer_word_continues_unless_stopped: assume property (
    @(posedge rx_clk)
    rx_en && ui_since_strobe_change < 8'(WORD_UI - 1) &&
        !remote_stops_in_word |-> rx_en_in);

  assume_link_deserializer_word_ends_after_64_ui: assume property (
    @(posedge rx_clk)
    rx_en && ui_since_strobe_change >= 8'(WORD_UI - 1) |-> !rx_en_in);

  assume_link_deserializer_min_gap_between_words: assume property (
    @(posedge rx_clk)
    !rx_en && ui_since_strobe_change < 8'(MIN_GAP_UI - 1) |-> !rx_en_in);

  assume_link_deserializer_data_low_without_strobe: assume property (
    @(posedge rx_clk)
    !rx_en_in |-> !rx_data_in);

  // Set once a bad header has arrived since the last reset. That is a header
  // with a wrong CP or with an opcode that the table does not have
  logic contained;

  // Physical Layer does not use a flush on this side
  assume_link_deserializer_no_flush_requested: assume property (
    @(posedge clk) !flush);

  // Consumer takes a packet within a few cycles, except in the target where
  // it may stall one for any time
  logic [2:0] stall_cycles;
  always_ff @(posedge clk or posedge rst)
    if (rst) stall_cycles <= '0;
    else stall_cycles <= rx_valid && !rx_ready ? stall_cycles + 3'd1 : '0;
`ifndef SLOW_CONSUMER
  assume_link_deserializer_consumer_accepts_in_time: assume property (
    @(posedge clk)
    stall_cycles >= 3'(MAX_STALL_CYCLES) |-> rx_ready);
`endif

  // Bits of this word on the link so far
  logic [63:0] lane_word;
  wire [5:0] next_bit_index = rx_en ? ui_since_strobe_change[5:0] + 6'd1 : 6'd0;
  always_ff @(posedge rx_clk) if (rx_en_in) lane_word[next_bit_index] <=
      rx_data_in;

  // Recorded bits have no reset either. The current one is among them, also
  // when the word began before the first cycle.
  always_comb
    assume_link_deserializer_recorded_word_matches_lane: assume (!rx_en ||
      lane_word[ui_since_strobe_change[5:0]] == rx_data);

  // This gap has been in RAW mode since the last UI of the word before it
  logic gap_in_raw_mode;
  wire clear_gap_in_raw_mode = rst || rx_packet;
  always_ff @(negedge rx_clk or posedge clear_gap_in_raw_mode) begin
    if (clear_gap_in_raw_mode) gap_in_raw_mode <= 1'b0;
    else gap_in_raw_mode <= rx_en || gap_in_raw_mode;
  end

  // Header with a good CP is waiting for its data, and the remote has ended
  // that wait
  logic waiting, remote_restarted;

  // Word counts only if its first UI was received out of reset. Its mode is
  // the one that the receiver sees with that UI. After a bad header it is
  // unknown whether the next word is its data or another header, so each later
  // word is judged on its own.
  logic word_start_captured, word_in_packet_mode, word_after_bad_header;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      word_start_captured <= 1'b0;
      word_in_packet_mode <= 1'b0;
      word_after_bad_header <= 1'b0;
    end else if (rx_en && ui_since_strobe_change == '0) begin
      word_start_captured <= 1'b1;
      word_in_packet_mode <= rx_packet;
      word_after_bad_header <= contained;
    end
  end

  // Mode is a flop on clk that starts in RAW mode at the reset. SBINIT ends
  // with the remote's answer, which arrives in RAW mode, so PACKET mode begins
  // only after a complete word of the remote has been delivered. The checks
  // hold for any later start of PACKET mode.
  logic raw_word_received, expected_packet_mode;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      raw_word_received <= 1'b0;
      expected_packet_mode <= 1'b0;
    end else begin
      if (rx_valid && rx_ready && !rx_out_packet) raw_word_received <= 1'b1;
      expected_packet_mode <=
        packet_mode_next && (expected_packet_mode ||
            raw_word_received && word_start_captured);
    end
  end

  // Flop falls one clk edge after the reset begins
  always_comb assume_link_deserializer_mode_input_matches_model: assume (rst ||
    rx_packet == expected_packet_mode);

  // Training logic returns to RAW mode only with that reset
  assume_link_deserializer_raw_mode_only_after_reset: assume property (
      @(posedge clk) expected_packet_mode |-> packet_mode_next
  );

  // In PACKET mode a header comes first, and its opcode determines whether a
  // data word follows. In RAW mode every word stands alone.
  logic is_data_word_q;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) is_data_word_q <= 1'b0;
    else if (rx_en && ui_since_strobe_change == '0) is_data_word_q <= waiting;
  end
  wire is_data_word =
    rx_en && ui_since_strobe_change == '0 && rx_clk ? waiting : is_data_word_q;
  logic [63:0] header_word;
  function automatic logic has_good_parity(logic [63:0] bits);
    return bits[CP_BIT] == ^bits[CP_BIT-1:0];
  endfunction
  wire is_header_word = word_in_packet_mode && !word_after_bad_header &&
      !is_data_word;
  wire data_word_follows =
    is_header_word && has_good_parity(lane_word) &&
        has_data(opcode(packet_t'(lane_word)));

  // SBINIT pattern is not a packet. A remote may send it while this side is
  // still in PACKET mode, because this side may take longer than the remote to
  // return to RESET. Read as a header it has a good CP and a reserved opcode.
  wire is_sbinit_pattern = is_header_word && lane_word == SBINIT_PATTERN;

  // Opcode that the table does not have is an error like a wrong CP, because
  // the length of the packet is unknown. The same holds for an opcode that both
  // sides must negotiate first, which this design never does.
  wire has_reserved_opcode =
    is_header_word && !is_sbinit_pattern &&
        !is_known_opcode(opcode(packet_t'(lane_word)));
  wire is_bad_header = is_header_word && !has_good_parity(lane_word) ||
      has_reserved_opcode;

  // What is accepted of the words that are judged on their own. While the Link
  // goes down the remote's responses have to get through, and these are
  // messages without data for the local Physical Layer.
  wire is_phy_message = has_good_parity(lane_word) &&
    opcode(packet_t'(lane_word)) == OP_MESSAGE &&
    dstid(packet_t'(lane_word)) == ID_REMOTE_PHY;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      waiting <= 1'b0;
      header_word <= '0;
    end else if (rx_en && !rx_en_in &&
        ui_since_strobe_change < 8'(WORD_UI - 1)) begin
      // It was cut, so its packet is over and the next word is a header
      waiting <= 1'b0;
    end else if (rx_en && !rx_en_in) begin
      waiting <= data_word_follows;
      if (is_header_word) header_word <= lane_word;
    end
  end

  // Word before this gap was cut, and a packet was lost with it. The
  // captured part may also be the SBINIT pattern, which can end anywhere.
  wire cut_word_fits_pattern =
    ((lane_word ^ SBINIT_PATTERN) << (6'd63 - ui_since_strobe_change[5:0])) ==
        '0;
  logic gap_after_cut_word, cut_lost_packet;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      gap_after_cut_word <= 1'b0;
      cut_lost_packet <= 1'b0;
    end else if (rx_en && !rx_en_in) begin
      gap_after_cut_word <= ui_since_strobe_change < 8'(WORD_UI - 1);
      cut_lost_packet <= word_in_packet_mode && (is_data_word ||
          !cut_word_fits_pattern);
    end else if (rx_en_in) gap_after_cut_word <= 1'b0;
  end

  // Number of clk cycles since the last UI on the link. A word may be cut after
  // so few UI that no clk edge falls into it, and that restarts the count too.
  logic [31:0] silent_cycles;
  wire clear_silent_cycles = rst || rx_en;
  always_ff @(posedge clk or posedge clear_silent_cycles) begin
    if (clear_silent_cycles) silent_cycles <= '0;
    else silent_cycles <= silent_cycles + 32'(silent_cycles != '1);
  end

  // Half of the minimum time that a remote stays in RESET, which is
  // REMOTE_RESET clk cycles in this build
  localparam logic [31:0] MIN_RESTART_SILENT_CYCLES = 32'(REMOTE_RESET / 2);

  // Remote was reset while a header waited for its data
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) remote_restarted <= 1'b0;
    else if (rx_en && !rx_en_in) remote_restarted <= 1'b0;
    else remote_restarted <= remote_restarted ||
        remote_restarts && waiting && !rx_en && !rx_en_in;
  end

  // It stays in RESET first and sends nothing. That lasts almost twice as long
  // as assumed here. Then it begins with the SBINIT pattern.
  assume_link_deserializer_restarted_remote_silent_in_reset: assume property (
    @(posedge rx_clk)
    remote_restarted && !rx_en &&
      silent_cycles < MIN_RESTART_SILENT_CYCLES +
          32'(RESTART_DETECTION_CYCLES) |-> !rx_en_in);

  assume_link_deserializer_restarted_remote_sends_pattern: assume property (
    @(posedge rx_clk)
    remote_restarted && rx_en_in |->
        rx_data_in == SBINIT_PATTERN[next_bit_index]);
  wire is_restart_pattern = is_data_word && remote_restarted;

  // Remote that is still active may take any time before the data. After such
  // a long pause only data that equals the pattern bit for bit is taken as a
  // new start. Waiting for the word behind it would let a remote that is reset
  // twice deliver the pattern.
  logic [31:0] silent_cycles_before_word;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) silent_cycles_before_word <= '0;
    else if (rx_en_in && !rx_en) silent_cycles_before_word <= silent_cycles;
  end
  wire [63:0] word_with_next_bit = {rx_data_in, lane_word[62:0]};

  assume_link_deserializer_late_data_is_not_pattern: assume property (
    @(posedge rx_clk)
    rx_en && rx_en_in && ui_since_strobe_change == 8'(WORD_UI - 2) &&
        is_data_word &&
      !remote_restarted &&
          silent_cycles_before_word >= MIN_RESTART_SILENT_CYCLES |->
        word_with_next_bit != SBINIT_PATTERN);

  /////////////////////
  // Packet delivery //
  /////////////////////
  // A bad header is reported and not delivered, and after it only messages for
  // the local Physical Layer are delivered.
  wire at_last_ui = rx_en && ui_since_strobe_change == 8'(WORD_UI - 1) &&
      word_start_captured;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) contained <= 1'b0;
    else if (at_last_ui && is_bad_header) contained <= 1'b1;
  end
  wire packet_completes = at_last_ui &&
    (word_after_bad_header ? is_phy_message :
      !is_bad_header && !data_word_follows && !is_sbinit_pattern &&
          !is_restart_pattern);
  logic [127:0] last_sent_bits;
  logic last_sent_is_packet, last_sent_after_bad_header, sent_toggle,
      bad_header_toggle;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      last_sent_bits <= '0;
      last_sent_is_packet <= 1'b0;
      last_sent_after_bad_header <= 1'b0;
      sent_toggle <= 1'b0;
      bad_header_toggle <= 1'b0;
    end else begin
      if (at_last_ui && is_bad_header) bad_header_toggle <= !bad_header_toggle;
      if (packet_completes) begin
        last_sent_bits <= is_data_word ?
            {lane_word, header_word} : {64'd0, lane_word};
        last_sent_is_packet <= word_in_packet_mode;
        last_sent_after_bad_header <= word_after_bad_header;
        sent_toggle <= !sent_toggle;
      end
    end
  end

  // Received payload compared with the expected one
  logic received_toggle, offer_is_stalled, error_report_toggle;
  wire new_packet_offered = rx_valid && !offer_is_stalled;
`ifdef SLOW_CONSUMER

  // Receiver has space for two packets. A packet that ends while there is
  // none is lost, and slow_consumer_loss_only_without_room states when that may
  // happen.
  typedef struct packed {
    logic after_bad_header;
    logic is_packet;
    logic [127:0] bits;
  } queued_packet_t;
  queued_packet_t queued_packets [2];
  logic [1:0] queued_write_index, queued_read_index;
  wire [1:0] queued_packet_count = queued_write_index - queued_read_index;
  wire queue_has_space = des.rxQueue.io_enq_ready;
  wire packet_is_lost = packet_completes && !queue_has_space;

  // There was space when the last word of the packet began
  logic had_space_at_word_start;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      queued_write_index <= '0;
      had_space_at_word_start <= 1'b0;
    end else begin
      if (packet_completes && queue_has_space)
        queued_write_index <= queued_write_index + 2'd1;
      if (rx_en && ui_since_strobe_change == '0) begin
        had_space_at_word_start <= queued_packet_count < 2'd2;
      end
    end
  end
  always_ff @(negedge rx_clk) begin
    if (packet_completes && queue_has_space) begin
      queued_packets[queued_write_index[0]] <=
        '{word_after_bad_header, word_in_packet_mode,
          is_data_word ? {lane_word, header_word} : {64'd0, lane_word}};
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) queued_read_index <= '0;
    else if (rx_valid && rx_ready)
      queued_read_index <= queued_read_index + 2'd1;
  end
  wire queued_packet_t next_queued_packet =
      queued_packets[queued_read_index[0]];

  // Consumer has stalled a packet since this word began, which the channel
  // reports
  logic word_toggle, word_toggle_q, stall_seen_in_word;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) word_toggle <= 1'b0;
    else if (rx_en && ui_since_strobe_change == '0) word_toggle <= !word_toggle;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      word_toggle_q <= 1'b0;
      stall_seen_in_word <= 1'b0;
    end else begin
      word_toggle_q <= word_toggle;
      stall_seen_in_word <= rx_valid && !rx_ready ||
        stall_seen_in_word && word_toggle_q == word_toggle;
    end
  end
  wire packet_pending = queued_packet_count != '0;
`else
  wire packet_pending = sent_toggle != received_toggle;
`endif
  wire error_report_pending = bad_header_toggle != error_report_toggle;
  logic [5:0] packet_pending_cycles, error_report_pending_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      received_toggle <= 1'b0;
      error_report_toggle <= 1'b0;
      offer_is_stalled <= 1'b0;
      packet_pending_cycles <= '0;
      error_report_pending_cycles <= '0;
    end else begin
      if (new_packet_offered) received_toggle <= !received_toggle;
      if (rx_cp_err) error_report_toggle <= !error_report_toggle;
      offer_is_stalled <= rx_valid && !rx_ready;
      packet_pending_cycles <=
        packet_pending && !new_packet_offered ?
          packet_pending_cycles + 6'(packet_pending_cycles != '1) : '0;
      error_report_pending_cycles <=
        error_report_pending && !rx_cp_err ?
          error_report_pending_cycles + 6'(error_report_pending_cycles != '1) :
              '0;
    end
  end

  // Upper half counts only for a packet with data
  function automatic logic payload_matches(logic is_packet, packet_t actual,
      packet_t expected);
    return actual[SERIAL_BITS-1:0] == expected[SERIAL_BITS-1:0] &&
      (!(is_packet && has_data(opcode(expected))) || actual == expected);
  endfunction
`ifdef SLOW_CONSUMER
  assert_link_deserializer_slow_consumer_packets_in_order: assert property (
    @(posedge clk)
    rx_valid |->
        packet_pending && !rx_invalid &&
        rx_out_packet == next_queued_packet.is_packet &&
      payload_matches(next_queued_packet.is_packet, rx_bits,
          next_queued_packet.bits));

  assert_link_deserializer_slow_consumer_at_most_two_pending: assert property (
    @(negedge rx_clk)
    packet_completes && queue_has_space |-> queued_packet_count < 2'd2);
  logic [5:0] next_packet_wait_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      next_packet_wait_cycles <= '0;
    end else begin
      next_packet_wait_cycles <=
        packet_pending &&
            !rx_valid ?
            next_packet_wait_cycles + 6'(next_packet_wait_cycles != '1) :
          '0;
    end
  end

  assert_link_deserializer_slow_consumer_next_packet_in_time: assert property (
    @(posedge clk)
    next_packet_wait_cycles < 6'(MAX_DELIVERY_CYCLES));

  // With space at the start of its last word no packet is lost, so the first
  // complete packet after the consumer has caught up is received again
  assert_link_deserializer_slow_consumer_loss_only_without_room: assert property (
    @(negedge rx_clk)
    packet_is_lost |-> !had_space_at_word_start);

  // Consumer stalled another packet, and the channel reports that
  assert_link_deserializer_slow_consumer_loss_only_after_stall: assert property (
    @(negedge rx_clk)
    packet_is_lost |-> stall_seen_in_word);

  cover_link_deserializer_slow_consumer_packet_lost: cover property (
      @(negedge rx_clk) packet_is_lost
  );
  logic loss_seen;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) loss_seen <= 1'b0;
    else loss_seen <= loss_seen || packet_is_lost;
  end

  cover_link_deserializer_slow_consumer_packet_after_loss: cover property (
    @(negedge rx_clk)
    loss_seen && packet_completes && queue_has_space &&
        queued_packet_count == '0);
  wire next_is_after_bad_header = next_queued_packet.after_bad_header;
`else
  assert_link_deserializer_packet_received: assert property (@(posedge clk)
    rx_valid |->
      (packet_pending ||
          offer_is_stalled) && rx_out_packet == last_sent_is_packet &&
        payload_matches(last_sent_is_packet, rx_bits, last_sent_bits) &&
            !rx_invalid);

  assert_link_deserializer_packet_received_in_time: assert property (
    @(posedge clk)
    !last_sent_after_bad_header |->
        packet_pending_cycles < 6'(MAX_DELIVERY_CYCLES));

  // Each complete message for the local Physical Layer is delivered after a bad
  // header too
  assert_link_deserializer_message_after_bad_header_in_time: assert property (
    @(posedge clk)
    last_sent_after_bad_header |->
        packet_pending_cycles < 6'(MAX_DELIVERY_CYCLES));
  wire next_is_after_bad_header = last_sent_after_bad_header;
`endif

  cover_link_deserializer_message_after_bad_header: cover property (
    @(posedge clk)
    new_packet_offered && packet_pending && last_sent_after_bad_header);

  assert_link_deserializer_bad_header_reported_in_time: assert property (
    @(posedge clk)
    error_report_pending_cycles < 6'(MAX_DELIVERY_CYCLES));

  assert_link_deserializer_bad_header_report_has_cause: assert property (
    @(posedge clk)
    rx_cp_err |-> error_report_pending);

  // Words that are dropped after it, followed by a message
  logic second_bad_header_seen, dropped_packet_seen, cut_word_after_error_seen;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      second_bad_header_seen <= 1'b0;
      dropped_packet_seen <= 1'b0;
      cut_word_after_error_seen <= 1'b0;
    end else begin
      if (at_last_ui && word_after_bad_header) begin
        second_bad_header_seen <= second_bad_header_seen ||
            !has_good_parity(lane_word);
        dropped_packet_seen <= dropped_packet_seen ||
            has_good_parity(lane_word) && !is_phy_message;
      end
      cut_word_after_error_seen <=
        cut_word_after_error_seen ||
            gap_after_cut_word && word_after_bad_header;
    end
  end

  // Word that began after a bad header may be its data, so it is offered only
  // if it is one of those messages. This holds from the very first one on, also
  // while packets from before the header are still queued. Whatever did not
  // arrive before the header counts, including what the remote never expected.
  wire sent_before_bad_header = packet_pending && !next_is_after_bad_header;

  assert_link_deserializer_only_phy_messages_after_bad_header: assert property (
    @(posedge clk)
    new_packet_offered && contained && !sent_before_bad_header |->
      rx_out_packet && opcode(rx_bits) == OP_MESSAGE &&
        dstid(rx_bits) == ID_REMOTE_PHY);
`ifdef SLOW_CONSUMER

  // How many packets were queued at the report, and the first message after
  // that. A word that is not a message was dropped before it.
  logic [1:0] queued_at_error_report;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) queued_at_error_report <= '0;
    else if (rx_cp_err) queued_at_error_report <= queued_packet_count;
  end
  wire message_after_drop =
    new_packet_offered && packet_pending && next_is_after_bad_header &&
        dropped_packet_seen;

  cover_link_deserializer_slow_consumer_bad_header_behind_one: cover property (
    @(posedge clk)
    message_after_drop && queued_at_error_report == 2'd1);

  cover_link_deserializer_slow_consumer_bad_header_behind_two: cover property (
    @(posedge clk)
    message_after_drop && queued_at_error_report == 2'd2);
`endif
  wire message_after_error_offered =
    new_packet_offered && packet_pending && last_sent_after_bad_header;

  cover_link_deserializer_message_after_second_bad_header: cover property (
    @(posedge clk)
    message_after_error_offered && second_bad_header_seen);

  cover_link_deserializer_message_after_dropped_packet: cover property (
    @(posedge clk)
    message_after_error_offered && dropped_packet_seen);

  cover_link_deserializer_message_after_cut_word: cover property (@(posedge clk)
    message_after_error_offered && cut_word_after_error_seen);

  cover_link_deserializer_packet_without_data_received: cover property (
    @(posedge clk)
    new_packet_offered && rx_out_packet && !has_data(opcode(rx_bits)));

  cover_link_deserializer_packet_with_data_received: cover property (
    @(posedge clk)
    new_packet_offered && rx_out_packet && has_data(opcode(rx_bits)));

  cover_link_deserializer_raw_word_received_before_packets: cover property (
    @(posedge clk)
    new_packet_offered && !rx_out_packet);

  cover_link_deserializer_bad_header_report_seen: cover property (
    @(posedge clk) rx_cp_err);

  // Packet with a reserved opcode and a good CP is reported just as fast and
  // is never delivered. The time runs from the header on the link to the first
  // report at the port, so this does not depend on error_report_pending.
  logic last_word_has_reserved_opcode, reserved_opcode_seen;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      last_word_has_reserved_opcode <= 1'b0;
      reserved_opcode_seen <= 1'b0;
    end else if (at_last_ui) begin
      last_word_has_reserved_opcode <= has_reserved_opcode;
      reserved_opcode_seen <=
        reserved_opcode_seen ||
            has_reserved_opcode && has_good_parity(lane_word);
    end
  end
  logic error_report_seen;
  logic [5:0] reserved_opcode_pending_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      error_report_seen <= 1'b0;
      reserved_opcode_pending_cycles <= '0;
    end else begin
      error_report_seen <= error_report_seen || rx_cp_err;
      reserved_opcode_pending_cycles <= reserved_opcode_seen &&
          !error_report_seen && !rx_cp_err ?
        reserved_opcode_pending_cycles + 6'(reserved_opcode_pending_cycles !=
            '1) : '0;
    end
  end

  assert_link_deserializer_reserved_opcode_reported_in_time: assert property (
    @(posedge clk)
    reserved_opcode_pending_cycles < 6'(MAX_DELIVERY_CYCLES));

  assert_link_deserializer_reserved_opcode_not_delivered: assert property (
    @(posedge clk)
    last_word_has_reserved_opcode && !packet_pending |-> !new_packet_offered);

  cover_link_deserializer_reserved_opcode_reported: cover property (
    @(posedge clk)
    reserved_opcode_seen && rx_cp_err);

  // Message for the local Physical Layer still gets through after it
  cover_link_deserializer_message_after_reserved_opcode: cover property (
    @(posedge clk)
    reserved_opcode_seen && new_packet_offered && packet_pending &&
        next_is_after_bad_header);

  // SBINIT pattern is never delivered and raises no error. What comes after
  // it is complete, as the rules above state.
  logic last_word_is_pattern;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) last_word_is_pattern <= 1'b0;
    else if (at_last_ui) last_word_is_pattern <= is_sbinit_pattern;
  end

  assert_link_deserializer_sbinit_pattern_dropped_silently: assert property (
    @(posedge clk)
    last_word_is_pattern && !packet_pending && !error_report_pending |->
      !new_packet_offered && !rx_cp_err);

  cover_link_deserializer_sbinit_pattern_dropped: cover property (@(posedge clk)
    last_word_is_pattern && !packet_pending && !error_report_pending);

  cover_link_deserializer_packet_after_sbinit_pattern: cover property (
    @(negedge rx_clk)
    last_word_is_pattern && packet_completes);

  cover_link_deserializer_sbinit_pattern: cover property (@(negedge rx_clk)
    last_word_is_pattern && at_last_ui && is_sbinit_pattern);

  // Word that was cut is never delivered, neither by itself nor merged with
  // later bits. The next one is complete again, as the rules above state.
  logic last_word_was_cut;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) last_word_was_cut <= 1'b0;
    else if (at_last_ui) last_word_was_cut <= 1'b0;
    else if (gap_after_cut_word) last_word_was_cut <= 1'b1;
  end

  assert_link_deserializer_cut_word_not_delivered: assert property (
    @(posedge clk)
    last_word_was_cut && !packet_pending && !error_report_pending |->
      !new_packet_offered && !rx_cp_err);

  // Each packet whose rest never arrives is reported once. This is a word of
  // PACKET mode that was cut, or a header whose remote started over before the
  // data. A pause before the data is no fault, however long, and neither is the
  // SBINIT pattern or a word of RAW mode that ends anywhere.
  logic cut_loss_toggle, cut_loss_toggle_reported, restart_toggle,
      restart_toggle_reported;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) cut_loss_toggle <= 1'b0;
    else if (rx_en && !rx_en_in && ui_since_strobe_change < 8'(WORD_UI - 1) &&
      word_in_packet_mode && (is_data_word || !cut_word_fits_pattern)) begin
      cut_loss_toggle <=
          !cut_loss_toggle;
    end
  end
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) restart_toggle <= 1'b0;
    else if (at_last_ui && is_restart_pattern)
      restart_toggle <= !restart_toggle;
  end
  wire cut_loss_pending = cut_loss_toggle != cut_loss_toggle_reported;
  wire restart_loss_pending = restart_toggle != restart_toggle_reported;
  logic [5:0] loss_report_pending_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cut_loss_toggle_reported <= 1'b0;
      restart_toggle_reported <= 1'b0;
      loss_report_pending_cycles <= '0;
    end else begin
      if (rx_packet_lost) begin
        {cut_loss_toggle_reported, restart_toggle_reported} <= {cut_loss_toggle,
            restart_toggle};
      end
      loss_report_pending_cycles <= (cut_loss_pending ||
          restart_loss_pending) && !rx_packet_lost ?
        loss_report_pending_cycles + 6'(loss_report_pending_cycles != '1) : '0;
    end
  end

  assert_link_deserializer_loss_report_has_cause: assert property (
    @(posedge clk)
    rx_packet_lost |-> cut_loss_pending || restart_loss_pending);

  assert_link_deserializer_loss_reported_in_time: assert property (
    @(posedge clk)
    loss_report_pending_cycles < 6'(MAX_LOSS_REPORT_CYCLES));

  cover_link_deserializer_loss_reported_after_bad_header: cover property (
    @(posedge clk)
    contained && rx_packet_lost);

  cover_link_deserializer_loss_reported_twice: cover property (@(posedge clk)
    rx_packet_lost ##1 (!rx_packet_lost) [*1:$]
        ##1 rx_packet_lost && cut_loss_pending);

  cover_link_deserializer_loss_reported_after_remote_restart: cover property (
    @(posedge clk)
    rx_packet_lost && restart_loss_pending);

  cover_link_deserializer_cut_sbinit_pattern_not_reported: cover property (
    @(posedge clk)
    gap_after_cut_word && word_in_packet_mode && !cut_lost_packet &&
      silent_cycles == 32'(MIN_GAP_UI - 2));

  // Each kind of cut with a good packet after it
  typedef enum logic [1:0] {
    CUT_NONE, CUT_HEADER, CUT_DATA, CUT_BETWEEN
  } cut_kind_e;
  cut_kind_e cut_kind, last_sent_after_cut;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      cut_kind <= CUT_NONE;
      last_sent_after_cut <= CUT_NONE;
    end else if (at_last_ui && !is_restart_pattern) begin
      cut_kind <= CUT_NONE;
      last_sent_after_cut <= cut_kind;
    end else if (rx_en && ui_since_strobe_change == '0 && waiting &&
        remote_restarted) begin
      cut_kind <= CUT_BETWEEN;
    end else if (gap_after_cut_word && word_in_packet_mode && !contained) begin
      cut_kind <= is_data_word_q ? CUT_DATA : CUT_HEADER;
    end
  end
  wire packet_offered_without_error =
    new_packet_offered && rx_out_packet && packet_pending &&
        !last_sent_after_bad_header;

  cover_link_deserializer_packet_after_cut_header: cover property (
    @(posedge clk)
    packet_offered_without_error && last_sent_after_cut == CUT_HEADER);

  cover_link_deserializer_packet_after_cut_data: cover property (@(posedge clk)
    packet_offered_without_error && last_sent_after_cut == CUT_DATA);

  cover_link_deserializer_packet_after_remote_restart: cover property (
    @(posedge clk)
    packet_offered_without_error && last_sent_after_cut == CUT_BETWEEN);

  // Data that arrives after a long pause and is still accepted
  logic is_late_data, last_sent_had_late_data, word_starts_late;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) word_starts_late <= 1'b0;
    else if (!rx_en) begin
      word_starts_late <= rx_en_in &&
        silent_cycles > MIN_RESTART_SILENT_CYCLES +
            32'(2 * RESTART_DETECTION_CYCLES);
    end
  end
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      is_late_data <= 1'b0;
      last_sent_had_late_data <= 1'b0;
    end else if (rx_en && ui_since_strobe_change == '0) begin
      is_late_data <= is_data_word && word_starts_late;
    end else if (at_last_ui) last_sent_had_late_data <= is_late_data;
  end

  cover_link_deserializer_late_data_accepted: cover property (
      @(posedge clk) packet_offered_without_error && last_sent_had_late_data
  );

  // Word that was cut in RAW mode, with PACKET mode after it
  logic raw_word_cut_seen;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) raw_word_cut_seen <= 1'b0;
    else if (gap_after_cut_word && word_start_captured &&
        !word_in_packet_mode) begin
      raw_word_cut_seen <= 1'b1;
    end
  end

  cover_link_deserializer_packet_after_cut_raw_word: cover property (
      @(posedge clk) packet_offered_without_error && raw_word_cut_seen
  );

  // No word is marked as a packet before PACKET mode has been on, so only RAW
  // words arrive after the local reset. The channel depends on this.
  logic packet_mode_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) packet_mode_seen <= 1'b0;
    else packet_mode_seen <= packet_mode_seen || rx_packet;
  end

  assert_link_deserializer_packets_only_after_packet_mode: assert property (
    @(posedge clk)
    rx_valid && rx_out_packet |-> packet_mode_seen);

  // Rules at the port to the channel
  sideband_link_deserializer_props #(
    .DESERIALIZER_IS_DUT(1'b1), .MIN_PACKET_SPACING(MIN_PORT_SPACING_CYCLES),
    .HAS_FLUSH(1'b0)) u_out (
    .clk, .rst, .clear(1'b0), .raw_mode(!rx_packet),
    .valid(rx_valid), .ready(rx_ready), .bits(rx_bits), .invalid(rx_invalid),
    .packet_mode(rx_out_packet), .control_parity_error(rx_cp_err));

  // Helpers that relate the remote's position in its words to the capture of
  // the deserializer. They are proven like the rules.
  // Captures and clk rises since reset, saturating at 63
  logic [5:0] captures_since_reset, clk_cycles_since_reset;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) captures_since_reset <= '0;
    else if (rx_en && captures_since_reset != 6'h3f) begin
      captures_since_reset <= captures_since_reset + 6'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) clk_cycles_since_reset <= '0;
    else if (clk_cycles_since_reset != 6'h3f) begin
      clk_cycles_since_reset <= clk_cycles_since_reset + 6'd1;
    end
  end

  // Bits captured since reset, on the falling edge of the strobe
  logic bit_capture_seen;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) bit_capture_seen <= 1'b0;
    else if (rx_en) bit_capture_seen <= 1'b1;
  end

  // Word started after the local reset, or its first bit was captured after
  // it. So every word since then is complete on this side.
  logic word_rise_seen;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) word_rise_seen <= 1'b0;
    else if (rx_en_in && !rx_en) word_rise_seen <= 1'b1;
  end
  wire word_start_seen = word_rise_seen || word_start_captured;

  // Capture index continues from the header to its data
  wire [6:0] capture_index = des.framingArmed ? 7'd0 : des.counter;
  wire [6:0] captured_bit_count = 7'(6'(ui_since_strobe_change + !rx_clk));

  // First UI of a word, before its capture
  wire is_first_ui = rx_en && ui_since_strobe_change == '0 && rx_clk;

  // With the last bit of a word the index stays up only if a data word follows
  wire word_is_captured = ui_since_strobe_change == 8'(WORD_UI - 1) && !rx_clk;
  wire [6:0] expected_capture_index =
    captured_bit_count +
      ((word_is_captured ? data_word_follows : is_data_word) ?
          7'(WORD_UI) : 7'd0);

  // Within a word an activity bit changes in every UI, so the gap count stays
  // low, or expired since the gap before the word. This is shown in three
  // steps. The count of the captured bits changes in nearly every clk cycle, so
  // once a change has arrived, the stages of the synchronizer and the sample
  // after them never all agree. Then the gap count cannot exceed two.
  wire [2:0] activity_stage_1 = {des.activitySync_REG_6, des.activitySync_REG_3,
                      des.activitySync_REG};
  wire [2:0] activity_stage_2 = {des.activitySync_REG_7, des.activitySync_REG_4,
                      des.activitySync_REG_1};
  wire activity_change_after_stage_1 = activity_stage_1 != activity_stage_2;
  wire activity_change_after_stage_2 = activity_stage_2 != des.activitySync;
  wire activity_change_after_stage_3 = des.activitySync != des.activityPrev;

  // Count at the last five clk edges. It runs through six codes.
  logic [4:0][2:0] activity_history;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) activity_history <= '0;
    else activity_history <= {activity_history[3:0], des.rxActivity};
  end
  function automatic logic [2:0] gray_code_position(logic [2:0] gray_code);
    case (gray_code)
      3'b000: return 3'd0;
      3'b001: return 3'd1;
      3'b011: return 3'd2;
      3'b111: return 3'd3;
      3'b110: return 3'd4;
      3'b100: return 3'd5;
      default: return 3'd7;
    endcase
  endfunction
  logic [3:0] activity_step_is_one, activity_step_is_legal;
  for (genvar i = 0; i < 4; i++) begin : g_activity_step
    wire [2:0] previous_position = gray_code_position(activity_history[i+1]),
        current_position =
      gray_code_position(activity_history[i]);
    wire [2:0] position_step =
      current_position >= previous_position ?
          current_position - previous_position :
        current_position + 3'd6 - previous_position;
    assign activity_step_is_one[i] = position_step == 3'd1;
    assign activity_step_is_legal[i] =
      previous_position != 3'd7 && current_position != 3'd7 &&
          position_step <= 3'd2;
  end
  function automatic logic is_bitwise_between(logic [2:0] operand,
      logic [2:0] first_bound,
                                       logic [2:0] second_bound);
    return ((operand ^ first_bound) & (operand ^ second_bound)) == '0;
  endfunction

  // Count is ahead of the last clk edge by the captures since then, which
  // are too few for a full round
  logic [2:0] capture_count, capture_count_q;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) capture_count <= '0;
    else if (rx_en) capture_count <= capture_count + 3'd1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) capture_count_q <= '0;
    else capture_count_q <= capture_count;
  end
  wire [2:0] activity_position = gray_code_position(des.rxActivity),
      activity_position_q =
    gray_code_position(activity_history[0]);
  wire [2:0] activity_steps_since_clk =
    activity_position >= activity_position_q ?
        activity_position - activity_position_q :
      activity_position + 3'd6 - activity_position_q;
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_activity_ahead_of_clk_bounded: assert (
        activity_position != 3'd7 && activity_position_q != 3'd7 &&
          activity_steps_since_clk == capture_count - capture_count_q &&
              activity_steps_since_clk <=
            3'd3 && 6'(activity_steps_since_clk) <=
              captures_since_reset &&
                (activity_steps_since_clk == 3'd0 ||
                  9'(activity_steps_since_clk) + (rx_en ?
                      9'd0 : 9'(ui_since_strobe_change)) <=
                    9'(rx_rises_since_clk) + 9'(rx_en && !rx_clk)));
    end
  end

  // clk edges until the next slip, with at least eight between two slips
  wire [3:0] cycles_until_slip_allowed = cycles_since_slip > 4'd8 ?
      4'd8 : cycles_since_slip;

  // Gap count expired one cycle ago
  logic [4:0] gap_count_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) gap_count_q <= 5'd16;
    else gap_count_q <= des.gapCounter;
  end
  wire gap_count_expired_q = gap_count_q == 5'd15;

  // clk edges since the count last changed. The stages settle within four, and
  // the gap count follows from there.
  logic [7:0] cycles_since_activity_change;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_activity_change <= '1;
    else if (des.rxActivity != activity_history[0])
      cycles_since_activity_change <= '0;
    else if (cycles_since_activity_change != '1) begin
      cycles_since_activity_change <= cycles_since_activity_change + 8'd1;
    end
  end

  // Once the stages have settled, the last change has restarted the gap count.
  // The count cannot expire again without the pulse that makes the next word
  // start at bit 0.
  wire activity_is_settled =
    bit_capture_seen && des.rxActivity == activity_history[0] &&
      cycles_since_activity_change >= 8'd5;

  // Design keeps a flag that the last capture was within a word, and three
  // flops take it into clk. It changes only with a capture, so it is stable for
  // as long as the count of the captures is.
  logic [4:0] inside_flag_history, loss_flag_history;
  logic loss_flag_sync_q, inside_flag_sync_q, packet_mode_input_q,
      restart_event_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inside_flag_history <= '0;
      loss_flag_history <= '0;
      loss_flag_sync_q <= 1'b0;
      restart_event_q <= 1'b0;
      inside_flag_sync_q <= 1'b0;
      packet_mode_input_q <= 1'b0;
    end else begin
      inside_flag_history <= {inside_flag_history[3:0], des.insideWordOut};
      loss_flag_history <= {loss_flag_history[3:0], des.lostIfCutOut};
      loss_flag_sync_q <= des.io_ctrl_packetLost_REG_2;
      restart_event_q <= des.restartEvent;
      inside_flag_sync_q <= des.stoppedInside;
      packet_mode_input_q <= rx_packet;
    end
  end
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_inside_flag_changes_with_capture: assert (
        des.rxActivity != activity_history[0] ||
            des.insideWordOut == inside_flag_history[0]);

      assert_link_deserializer_inv_inside_flag_history_stable: assert (
         (cycles_since_activity_change < 8'd1 ||
           inside_flag_history[1] == inside_flag_history[0]) &&
             (cycles_since_activity_change < 8'd2 ||
               inside_flag_history[2] == inside_flag_history[0]) &&
                 (cycles_since_activity_change < 8'd3 ||
                   inside_flag_history[3] == inside_flag_history[0]) &&
                     (cycles_since_activity_change < 8'd4 ||
                       inside_flag_history[4] == inside_flag_history[0]));

      assert_link_deserializer_inv_inside_flag_stages_in_order: assert (
         des.stoppedInside_REG inside {inside_flag_history[0],
             inside_flag_history[1]} &&
           des.stoppedInside_REG_1 inside {inside_flag_history[1],
               inside_flag_history[2]} &&
           des.stoppedInside inside {inside_flag_history[2],
               inside_flag_history[3]} &&
           inside_flag_sync_q inside {inside_flag_history[3],
               inside_flag_history[4]});

      // Flag that a cut would lose a packet crosses in the same way
      assert_link_deserializer_inv_loss_flag_changes_with_capture: assert (
        des.rxActivity != activity_history[0] ||
            des.lostIfCutOut == loss_flag_history[0]);

      assert_link_deserializer_inv_loss_flag_history_stable: assert (
         (cycles_since_activity_change < 8'd1 ||
             loss_flag_history[1] == loss_flag_history[0]) &&
           (cycles_since_activity_change < 8'd2 ||
               loss_flag_history[2] == loss_flag_history[0]) &&
           (cycles_since_activity_change < 8'd3 ||
               loss_flag_history[3] == loss_flag_history[0]) &&
           (cycles_since_activity_change < 8'd4 ||
               loss_flag_history[4] == loss_flag_history[0]));

      assert_link_deserializer_inv_loss_flag_stages_in_order: assert (
         des.io_ctrl_packetLost_REG inside {loss_flag_history[0],
             loss_flag_history[1]} &&
           des.io_ctrl_packetLost_REG_1 inside {loss_flag_history[1],
               loss_flag_history[2]} &&
           des.io_ctrl_packetLost_REG_2 inside {loss_flag_history[2],
               loss_flag_history[3]} &&
           loss_flag_sync_q inside {loss_flag_history[3],
               loss_flag_history[4]});

      // Only a word of PACKET mode sets it, and the reset clears it
      assert_link_deserializer_inv_loss_flag_zero_in_raw_mode: assert (
        rx_packet ||
            !des.packetMode && !des.lostIfCutOut && loss_flag_history == '0 &&
          !loss_flag_sync_q && !des.io_ctrl_packetLost_REG &&
              !des.io_ctrl_packetLost_REG_1 &&
          !des.io_ctrl_packetLost_REG_2);

      // Next word starts at bit 0 after a gap in RAW mode and after a cut
      // word, and no capture is open then
      assert_link_deserializer_inv_framing_pulse_after_gap: assert (
        des.framingPulse == (gap_count_expired_q && (!packet_mode_input_q ||
            inside_flag_sync_q)));

      assert_link_deserializer_inv_loss_report_after_gap_or_restart: assert (
        rx_packet_lost ==
          (gap_count_expired_q && inside_flag_sync_q && loss_flag_sync_q ||
              restart_event_q));
    end
  end

  // Toggle of the report and the end of the silence as they cross into clk.
  // The first flop may take either one an edge late, like the pointer above.
  wire error_toggle_sync_1 = des.headerCpErrSync_REG, error_toggle_sync_2 =
    des.headerCpErrSync_REG_1;
  logic bad_header_toggle_q, bad_header_toggle_q2, idle_status_q,
      idle_status_q2;
  always_ff @(posedge clk or posedge rst) begin
    // Link counts as silent out of a reset
    if (rst) begin
      {bad_header_toggle_q, bad_header_toggle_q2, idle_status_q,
          idle_status_q2} <= 4'b0011;
    end else begin
      {bad_header_toggle_q, bad_header_toggle_q2} <= {bad_header_toggle,
          bad_header_toggle_q};
      {idle_status_q, idle_status_q2} <= {des.idleStatus, idle_status_q};
    end
  end

  // Silence as counted from the captures, with the width of the design's
  // own counter. The design sees a change some cycles later and continues the
  // old silence until then, so this also keeps the length of the previous
  // silence, the count of the captures during it, and the clk edges since.
  logic [31:0] activity_silent_cycles, previous_silent_cycles;
  logic [2:0] activity_before_change;
  logic [3:0] cycles_since_silence_end;

  // clk edges since the receiver last became busy
  logic [3:0] busy_cycles;

  // clk edges since it last became idle
  logic [3:0] idle_cycles;
  logic open_in_silence_q, open_in_silence_q2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      activity_silent_cycles <= '1;
      previous_silent_cycles <= '0;
      activity_before_change <= '0;
      cycles_since_silence_end <= '1;
      busy_cycles <= '0;
      idle_cycles <= '0;
      open_in_silence_q <= 1'b0;
      open_in_silence_q2 <= 1'b0;
    end else begin
      if (des.rxActivity != activity_history[0]) begin
        activity_silent_cycles <= '0;
        if (activity_silent_cycles >= 32'd5) begin
          previous_silent_cycles <= activity_silent_cycles;
          activity_before_change <= activity_history[0];
        end
      end else begin
        activity_silent_cycles <=
            activity_silent_cycles + 32'(activity_silent_cycles != '1);
      end
      cycles_since_silence_end <=
        des.rxActivity != activity_history[0] &&
            activity_silent_cycles >= 32'd5 ? '0 :
          cycles_since_silence_end + 4'(cycles_since_silence_end != '1);
      busy_cycles <= des.idleStatus ? '0 : busy_cycles + 4'(busy_cycles != '1);
      idle_cycles <= des.idleStatus ? idle_cycles + 4'(idle_cycles != '1) : '0;
      open_in_silence_q <= des.openInSilence;
      open_in_silence_q2 <= open_in_silence_q;
    end
  end

  // This word is not the first one after the local reset
  logic is_later_word;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) is_later_word <= 1'b0;
    else if (rx_en_in && !rx_en) is_later_word <= bit_capture_seen;
  end

  // Receiver has ended the packet in this gap
  logic packet_end_seen_q;
  always_ff @(posedge clk or posedge clear_silent_cycles) begin
    if (clear_silent_cycles) packet_end_seen_q <= 1'b0;
    else packet_end_seen_q <= packet_end_seen_q || des.framingPulse;
  end
  wire packet_end_seen = packet_end_seen_q || des.framingPulse && !rx_en;
  wire [31:0] design_silent_cycles = 32'(des.silentCycles);

  // Also in a word that the local reset cut, from its first capture on
  wire is_in_word = rx_en && (word_start_seen || bit_capture_seen);
  logic [4:0] activity_equals_before_change;
  for (genvar i = 0; i < 5; i++) begin : g_before_change
    assign activity_equals_before_change[i] = activity_history[i] ==
        activity_before_change;
  end
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_silence_open_only_after_gap: assert (
         (!des.openInSilence || des.gapCounter == 5'd16) &&
           (!open_in_silence_q || gap_count_q == 5'd16));

      // Both counts of the gap end at 16, and the previous one follows the
      // captures as closely as the current one
      assert_link_deserializer_inv_silence_gap_count_bounded: assert (
        des.gapCounter <=
          5'd16 &&
            (des.gapCounter == 5'd16 ||
              8'(des.gapCounter) + 8'd5 >= cycles_since_activity_change) &&
                (gap_count_q == 5'd16 ||
                  gap_count_q < 5'd16 &&
                      8'(gap_count_q) + 8'd6 >= cycles_since_activity_change));

      // Count of the captures changed right before the edges for which it
      // is stable
      assert_link_deserializer_inv_silence_history_consistent: assert (
         (cycles_since_activity_change < 8'd1 ||
             activity_history[1] == activity_history[0]) &&
           (cycles_since_activity_change < 8'd2 ||
               activity_history[2] == activity_history[0]) &&
           (cycles_since_activity_change < 8'd3 ||
               activity_history[3] == activity_history[0]) &&
           (cycles_since_activity_change < 8'd4 ||
               activity_history[4] == activity_history[0]) &&
           (cycles_since_activity_change != 8'd0 ||
               activity_history[1] != activity_history[0]) &&
           (cycles_since_activity_change != 8'd1 ||
               activity_history[2] != activity_history[0]) &&
           (cycles_since_activity_change != 8'd2 ||
               activity_history[3] != activity_history[0]) &&
           (cycles_since_activity_change != 8'd3 ||
               activity_history[4] != activity_history[0]));

      // Slip costs one local cycle and the next one is eight away, so a gap
      // of the remote lasts almost as long here
      assert_link_deserializer_inv_silence_covers_remote_gap: assert (
        !bit_capture_seen || rx_en || cycles_since_activity_change == '1 ||
          des.rxActivity != activity_history[0] ||
          {1'b0, ui_since_strobe_change,
              3'd0} + 12'(cycles_until_slip_allowed) <=
            {1'b0, cycles_since_activity_change,
                3'd0} + 12'(cycles_since_activity_change) +
              {6'd0, rises, 3'd0} + 12'd16);

      assert_link_deserializer_inv_silence_idle_only_at_packet_start: assert (
        !des.idleStatus || capture_index == '0);

      assert_link_deserializer_inv_silence_counts_equal: assert (
        cycles_since_activity_change == '1 ?
          activity_silent_cycles >= 32'(cycles_since_activity_change) :
          activity_silent_cycles == 32'(cycles_since_activity_change));

      // Right after a change the gap count is low, or still expired from before
      // it. No local count has changed until clk sees the first capture.
      assert_link_deserializer_inv_silence_gap_count_after_change: assert (
        captures_since_reset != 6'(activity_steps_since_clk) ?
            des.gapCounter == 5'd16 ||
          (des.rxActivity != activity_history[0] ?
            cycles_since_activity_change <= 8'd1 && des.gapCounter <=
              5'd2 : cycles_since_activity_change >= 8'd5 ||
                  des.gapCounter <= 5'd2) :
                activity_silent_cycles == '1 && des.gapCounter == 5'd16 &&
                  !(des.openInSilence || open_in_silence_q ||
                      open_in_silence_q2) &&
                  (bit_capture_seen || des.rxActivity == '0) &&
                  {activity_history, activity_stage_1, activity_stage_2,
                      des.activitySync,
                    des.activityPrev} == '0);

      // First captures since the reset count up from zero, and there are no
      // more of them than UI in a word that the reset cut
      assert_link_deserializer_inv_silence_first_captures_counted: assert (
         (captures_since_reset >= 6'd6 ||
           6'(activity_position) == captures_since_reset &&
             activity_position >= activity_position_q &&
             activity_position_q >= gray_code_position(activity_history[1]) &&
             gray_code_position(activity_history[1]) >=
                 gray_code_position(activity_history[2]) &&
             gray_code_position(activity_history[2]) >=
                 gray_code_position(activity_history[3]) &&
             gray_code_position(activity_history[3]) >=
                 gray_code_position(activity_history[4])) &&
               (clk_cycles_since_reset != '0 ||
                 activity_history == '0 && capture_count_q == '0 &&
                   6'(capture_count) == captures_since_reset &&
                       captures_since_reset <=
                     6'(u_clocks.falls_in_cycle)) &&
                       (!rx_en || word_start_seen ||
                         9'(captures_since_reset) <=
                             9'(ui_since_strobe_change) + 9'(!rx_clk)));

      // Within a word there is always a change in flight
      assert_link_deserializer_inv_silence_activity_changes_in_word: assert (
         !(bit_capture_seen && rx_en && des.gapCounter != 5'd16) ||
           (activity_change_after_stage_1 || activity_change_after_stage_2 ||
             activity_change_after_stage_3) &&
               des.gapCounter + 5'(!activity_change_after_stage_3) +
                 5'(!activity_change_after_stage_3 &&
                     !activity_change_after_stage_2) <= 5'd2);

      // After the word the last change stays in flight for three more edges,
      // and the gap count starts from zero after it
      assert_link_deserializer_inv_silence_gap_count_after_word: assert (
        !bit_capture_seen ||
          (cycles_since_activity_change > 8'd2 &&
              des.rxActivity == activity_history[0] ||
            des.gapCounter == 5'd16 ||
              (activity_change_after_stage_1 || activity_change_after_stage_2 ||
                activity_change_after_stage_3) &&
                  des.gapCounter + 5'(!activity_change_after_stage_3) +
                    5'(!activity_change_after_stage_3 &&
                        !activity_change_after_stage_2) <= 5'd2) &&
                      (des.rxActivity != activity_history[0] ||
                        (cycles_since_activity_change != 8'd3 ||
                            activity_change_after_stage_3 ||
                        des.gapCounter == '0) &&
                          (cycles_since_activity_change != 8'd4 ||
                              des.gapCounter <= 5'd1)));

      // At most two UI pass in a clk cycle, so by its middle the word has
      // lasted long enough for the end of the previous silence to arrive
      assert_link_deserializer_inv_silence_ended_by_mid_word: assert (
         (!(rx_en && word_start_seen && !is_first_ui) ||
             cycles_since_silence_end == '1 ||
           9'(ui_since_strobe_change) <= 9'({cycles_since_silence_end,
               1'b0}) + 9'(rises) + 9'd4) &&

        // First captures of a word end the silence, until clk sees them
        (!(rx_en && word_start_seen && des.rxActivity != activity_history[0] &&
          cycles_since_activity_change >= 8'd5) ||
            captured_bit_count == 7'(activity_steps_since_clk)) &&
        (!(rx_en && !word_start_seen && des.rxActivity != activity_history[0] &&
          cycles_since_activity_change >= 8'd5) ||
            captures_since_reset == 6'(activity_steps_since_clk)) &&
        (!(rx_en && word_start_seen && ui_since_strobe_change >= 8'd40) ||
          cycles_since_silence_end == '1 &&
              cycles_since_activity_change < 8'd5) &&
        (!(waiting && !rx_en) || cycles_since_silence_end == '1 &&
          (des.rxActivity == activity_history[0] ||
              cycles_since_activity_change < 8'd5)));

      // End of a packet takes four edges into clk, and then nothing is open
      assert_link_deserializer_inv_silence_idle_stages_in_order: assert (
         (idle_cycles < 4'd1 || idle_status_q) &&
           (idle_cycles < 4'd2 || idle_status_q2 && des.idleStatusSync_REG) &&
           (idle_cycles < 4'd3 || des.idleStatusSync_REG_1) &&
           (idle_cycles < 4'd4 || des.idleStatusSync) &&
           (idle_cycles < 4'd5 || !des.openInSilence) &&
           (idle_cycles < 4'd6 || !open_in_silence_q) &&
           (idle_cycles < 4'd7 || !open_in_silence_q2));

      // In RAW mode a word that is not complete was cut, so nothing is waiting
      assert_link_deserializer_inv_silence_open_raw_word_was_cut: assert (
         packet_mode_input_q || des.idleStatus || des.insideWordOut);

      assert_link_deserializer_inv_silence_not_counted_in_raw_mode: assert (
        packet_mode_input_q ||
            !des.openInSilence && !open_in_silence_q && des.silentCycles == '0);

      // End of a complete word leaves nothing open except for data still to
      // come
      assert_link_deserializer_inv_silence_busy_only_in_packet: assert (
        des.idleStatus ||
          bit_capture_seen &&
            (!word_start_seen ||
              (rx_en ? !word_is_captured || data_word_follows : waiting ||
                  gap_after_cut_word)));

      assert_link_deserializer_inv_silence_idle_time_covers_gap: assert (
        idle_cycles == '1 || rx_en ||
          bit_capture_seen && (!word_start_seen || waiting ||
              gap_after_cut_word) ||
          32'(idle_cycles) + 32'd1 >= silent_cycles);

      assert_link_deserializer_inv_silence_not_open_in_raw_mode: assert (
        des.rxContainedReset_REG == !packet_mode_input_q &&
          (!packet_mode_input_q || rx_packet && packet_mode_seen));

      // In PACKET mode nothing ends the wait of a header
      assert_link_deserializer_inv_silence_header_wait_not_ended: assert (
         !((waiting ||
             gap_after_cut_word && word_in_packet_mode) && !rx_en &&
             rx_packet) ||
           (!waiting ||
               packet_mode_input_q) &&
               !(packet_end_seen && !gap_after_cut_word));

      // Change that ended the last long silence. The captures were stable
      // before it, and it takes a few clk edges until the gap count sees it.
      assert_link_deserializer_inv_silence_last_change_consistent: assert (
         (cycles_since_silence_end == '1 ||
           8'(cycles_since_silence_end) >= cycles_since_activity_change) &&
             &(activity_equals_before_change |
                 (5'd2 << cycles_since_silence_end) - 5'd1) &&
               (cycles_since_silence_end > 4'd4 ||
                 !activity_equals_before_change[cycles_since_silence_end[2:0]])
                     &&
                   (cycles_since_silence_end > 4'd2 ||
                       des.gapCounter == 5'd16) &&
                     (gap_count_q != 5'd16 ||
                         cycles_since_activity_change >= 8'd5 ||
                       cycles_since_silence_end <= 4'd4) &&
                         (!open_in_silence_q2 ||
                             cycles_since_activity_change >= 8'd5 ||
                           cycles_since_silence_end <= 4'd5) &&
                             (des.gapCounter != 5'd16 ||
                                 cycles_since_activity_change >= 8'd5 ||
                               cycles_since_silence_end <=
                                 4'd3 &&
                                     des.activityPrev ==
                                     activity_before_change));

      // Silence that a change ends is the one before its word
      assert_link_deserializer_inv_silence_before_word_matches: assert (
        (!word_in_packet_mode || is_later_word) &&
          (!(rx_en && is_first_ui) || is_later_word == bit_capture_seen) &&
          (!is_later_word ||
            bit_capture_seen &&
              (!(rx_en && is_first_ui ||
                des.rxActivity != activity_history[0] &&
                    cycles_since_activity_change >= 8'd5) ||
                  33'(activity_silent_cycles) <=
                    33'(silent_cycles_before_word) +
                      (rx_en &&
                          is_first_ui ?
                          33'd3 + 33'(clk_rises_since_rx) : 33'd5) &&
                        33'(silent_cycles_before_word) <=
                            33'(activity_silent_cycles) + 33'd3) &&
                          (cycles_since_silence_end > 4'd6 ||
                            33'(previous_silent_cycles) <=
                              33'(silent_cycles_before_word) + 33'd5 &&
                                33'(silent_cycles_before_word) <=
                                  33'(previous_silent_cycles) + 33'd3)));

      // Silence before the first word is not one within a packet
      assert_link_deserializer_inv_silence_closed_before_first_word: assert (
        is_later_word || !des.openInSilence ||
          cycles_since_silence_end > 4'd6 && !(rx_en && is_first_ui) &&
            !(des.rxActivity != activity_history[0] &&
                cycles_since_activity_change >= 8'd5));

      // Within a word it advances by one in every clk cycle except for a slip
      assert_link_deserializer_inv_silence_activity_steps_in_word: assert (
         !(is_in_word || des.rxActivity != activity_history[0]) ||
           cycles_since_activity_change >= 8'd5 ||
           &(activity_step_is_one | 4'd1 << cycles_since_slip |
             ~((4'd1 << cycles_since_silence_end) - 4'd1)));

      // Same after the word, except for the edges since
      assert_link_deserializer_inv_silence_activity_steps_after_word: assert (
        !bit_capture_seen || cycles_since_activity_change >= 8'd5 ||
          &(activity_step_is_one | 4'd1 << cycles_since_slip |
            ~((4'd1 << cycles_since_silence_end) - 4'd1) |
            (4'd1 << cycles_since_activity_change) - 4'd1));

      // Every falling edge of rx_clk in it is a capture
      assert_link_deserializer_inv_silence_all_falls_captured: assert (
        activity_steps_since_clk <=
          u_clocks.falls_in_cycle &&
            (!is_in_word || cycles_since_activity_change >= 8'd5 ||
              activity_steps_since_clk == u_clocks.falls_in_cycle));

      assert_link_deserializer_inv_silence_activity_stages_in_order: assert (
        &activity_step_is_legal &&
          is_bitwise_between(activity_stage_1, activity_history[0],
              activity_history[1]) &&
          is_bitwise_between(activity_stage_2, activity_history[1],
              activity_history[2]) &&
          is_bitwise_between(des.activitySync, activity_history[2],
              activity_history[3]) &&
          is_bitwise_between(des.activityPrev, activity_history[3],
              activity_history[4]));

      // Design's count starts when its gap count expires
      assert_link_deserializer_inv_silence_count_matches_gap: assert (
         !des.openInSilence && des.silentCycles == '0 ||
           (cycles_since_activity_change >= 8'd5 ?
             design_silent_cycles + 32'd18 <=
               activity_silent_cycles &&
                 (activity_silent_cycles <= design_silent_cycles + 32'd23 ||
                   des.silentCycles == '1) :
                     design_silent_cycles + 32'd16 -
                         32'(cycles_since_silence_end) <=
                       previous_silent_cycles &&
                         (33'(previous_silent_cycles) <=
                             33'(design_silent_cycles) + 33'd22 ||
                           des.silentCycles == '1) &&
                             (des.openInSilence ?
                               cycles_since_silence_end <=
                                 4'd3 &&
                                     des.activityPrev ==
                                     activity_before_change :
                                   cycles_since_silence_end <= 4'd4)));

      assert_link_deserializer_inv_silence_matches_remote_gap: assert (
        !bit_capture_seen || rx_en ||
          (des.rxActivity != activity_history[0] ? silent_cycles == '0 :
            33'(silent_cycles) <=
              33'(activity_silent_cycles) + 33'd1 &&
                  33'(activity_silent_cycles) <=
                33'(silent_cycles) + 33'd2));

      assert_link_deserializer_inv_silence_count_zero_unless_open: assert (
         (des.silentCycles == '0 || open_in_silence_q) &&
           (!des.openInSilence || open_in_silence_q ||
             gap_count_expired_q && !open_in_silence_q2) &&
               (des.openInSilence ||
                   !open_in_silence_q && !open_in_silence_q2 ||
                 des.gapCounter <= 5'(!open_in_silence_q) ||
                     des.gapCounter == 5'd16));

      // Busy since the first capture at least, and that has arrived by now
      assert_link_deserializer_inv_silence_busy_since_first_capture: assert (
        des.idleStatus || des.rxActivity != activity_history[0] ||
            busy_cycles == '1 ||
          32'(busy_cycles) >= activity_silent_cycles);

      assert_link_deserializer_inv_silence_busy_stages_in_order: assert (
         (busy_cycles < 4'd1 || !idle_status_q) &&
           (busy_cycles < 4'd2 || !idle_status_q2 && !des.idleStatusSync_REG) &&
           (busy_cycles < 4'd3 || !des.idleStatusSync_REG_1) &&
           (busy_cycles < 4'd4 || !des.idleStatusSync));

      // Whatever is still open when the gap count expires is given up in time
      assert_link_deserializer_inv_silence_open_after_gap_expiry: assert (
        des.idleStatus || !activity_is_settled || des.gapCounter != 5'd16 ||
            des.openInSilence);

      assert_link_deserializer_inv_silence_idle_after_packet_end: assert (
        !packet_end_seen || des.idleStatus);
    end
  end

  // Captured bits of this word have matched the SBINIT pattern so far. The
  // design keeps the same flag, and derives from it whether a cut at this point
  // loses a packet.
  logic [63:0] captured_word_mask;
  always_comb begin
    for (int i = 0; i < WORD_UI; i++) captured_word_mask[i] =
        7'(i) < captured_bit_count;
  end
  wire captured_bits_fit_pattern =
      ((lane_word ^ SBINIT_PATTERN) & captured_word_mask) == '0;

  // Captures since the design's mark of a long silence last changed, which it
  // takes into the clock of the capture
  logic restart_mark_q;
  logic [2:0] captures_since_mark_change;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) begin
      restart_mark_q <= 1'b0;
      captures_since_mark_change <= '1;
    end else if (rx_en) begin
      restart_mark_q <= des.mayRestart;
      captures_since_mark_change <= des.mayRestart != restart_mark_q ? '0 :
        captures_since_mark_change + 3'(captures_since_mark_change != '1);
    end
  end
  wire [2:0] restart_mark_stages = {des.remoteRestarted_REG,
    des.remoteRestarted_REG_1, des.remoteRestarted_REG_2};

  // Report of a restart as it crosses into clk. Its first flop may be an
  // edge late as well, so each stage has one of two values.
  logic [5:0] restart_toggle_history;
  logic restart_event_sync_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      restart_toggle_history <= '0;
      restart_event_sync_q <= 1'b0;
    end else begin
      restart_toggle_history <= {restart_toggle_history[4:0], restart_toggle};
      restart_event_sync_q <= des.restartEvent_REG;
    end
  end
  wire [6:0] restart_toggle_path = {restart_toggle_history, restart_toggle};

  // At most one place where neighbors differ
  wire [5:0] restart_toggle_changes =
      restart_toggle_path[6:1] ^ restart_toggle_path[5:0];
  wire restart_toggle_changes_once =
    (restart_toggle_changes & (restart_toggle_changes - 6'd1)) == '0;
  logic [31:0] cycles_since_restart_toggle;
  always_comb begin
    cycles_since_restart_toggle = '0;
    for (int i =
        0; i < 6; i++) if (
        restart_toggle_changes[i]) cycles_since_restart_toggle = 32'(i);
  end
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_restart_pattern_flag_matches_word: assert (
         !(word_start_seen && rx_en && captured_bit_count != 7'd0) ||
           des.fitsPattern == captured_bits_fit_pattern &&
             des.lostIfCutOut ==
               (word_in_packet_mode && (is_data_word ||
                   !captured_bits_fit_pattern)));

      // Mark records whether the last silence in an open packet has lasted
      // for half of the remote's RESET
      assert_link_deserializer_inv_restart_open_in_header_wait: assert (
         !(!rx_en && waiting && ui_since_strobe_change >= 8'(MIN_GAP_UI - 1)) ||
             open_in_silence_q);

      assert_link_deserializer_inv_restart_mark_after_half_reset: assert (
         !open_in_silence_q ||
           des.mayRestart ==
               (design_silent_cycles > MIN_RESTART_SILENT_CYCLES));

      // It holds for the data behind that silence. A remote that started over
      // was silent for longer, by at least the delay of the crossings.
      assert_link_deserializer_inv_restart_mark_matches_silence: assert (
        !(rx_en && is_data_word) ||
          (!des.mayRestart ||
              silent_cycles_before_word >= MIN_RESTART_SILENT_CYCLES) &&
            (silent_cycles_before_word < MIN_RESTART_SILENT_CYCLES +
              32'(RESTART_DETECTION_CYCLES) || des.mayRestart));

      // It arrives well before the data ends
      assert_link_deserializer_inv_restart_mark_stable_in_data: assert (
        !(rx_en && is_data_word) ||
          (captures_since_mark_change >= 3'd5 ||
            9'(captured_bit_count) <= 9'(captures_since_mark_change) + 9'd24) &&
              (captured_bit_count <= 7'd20 ||
                  restart_mark_q == des.mayRestart));

      assert_link_deserializer_inv_restart_data_is_pattern: assert (
        !(rx_en && remote_restarted) ||
          is_data_word && cut_word_fits_pattern &&
            silent_cycles_before_word >=
                MIN_RESTART_SILENT_CYCLES + 32'(RESTART_DETECTION_CYCLES));

      assert_link_deserializer_inv_restart_late_data_is_not_pattern: assert (
         !(at_last_ui && is_data_word && !remote_restarted &&
           silent_cycles_before_word >= MIN_RESTART_SILENT_CYCLES) ||
               lane_word != SBINIT_PATTERN);

      assert_link_deserializer_inv_restart_mark_stages_in_order: assert (
         (captures_since_mark_change < 3'd2 ||
             restart_mark_stages[2] == restart_mark_q) &&
           (captures_since_mark_change < 3'd3 ||
               restart_mark_stages[1] == restart_mark_q) &&
           (captures_since_mark_change < 3'd4 ||
               restart_mark_stages[0] == restart_mark_q));

      assert_link_deserializer_inv_restart_detected_at_word_end: assert (
        !(at_last_ui && is_data_word) || word_is_captured ||
          des.remoteRestarted == remote_restarted);

      assert_link_deserializer_inv_restart_toggle_matches_model: assert (
        des.restartOut == restart_toggle);

      assert_link_deserializer_inv_restart_toggle_stages_in_order: assert (
         des.restartSeen_REG inside {restart_toggle_history[0],
             restart_toggle_history[1]} &&
           des.restartSeen_REG_1 inside {restart_toggle_history[1],
               restart_toggle_history[2]} &&
           des.restartSeen inside {restart_toggle_history[2],
               restart_toggle_history[3]} &&
           des.restartEvent_REG inside {restart_toggle_history[3],
               restart_toggle_history[4]} &&
           restart_event_sync_q inside {restart_toggle_history[4],
               restart_toggle_history[5]} &&
           restart_event_q == (des.restartEvent_REG != restart_event_sync_q));

      // One report arrives long before the next
      assert_link_deserializer_inv_restart_toggle_changes_once: assert (
        restart_toggle_changes_once &&
          (restart_toggle_changes == '0 ||
            bit_capture_seen &&
              (rx_en ? word_is_captured && is_data_word :
                !gap_after_cut_word &&
                    silent_cycles <= cycles_since_restart_toggle)));
    end
  end

  // What a cut loses is held through its gap, and its report comes when the gap
  // count expires
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_loss_flag_held_in_cut_gap: assert (
        !gap_after_cut_word || !word_start_seen ||
            des.lostIfCutOut == cut_lost_packet);

      assert_link_deserializer_inv_loss_pending_only_in_cut_gap: assert (
        !cut_loss_pending || gap_after_cut_word && cut_lost_packet);

      assert_link_deserializer_inv_restart_report_matches_event: assert (
        restart_toggle_reported == restart_event_sync_q);

      // Word of a packet has bits, though a word may end before its first one
      assert_link_deserializer_inv_loss_only_after_capture: assert (
        bit_capture_seen ||
          !(gap_after_cut_word && cut_lost_packet) &&
              !(rx_en && !rx_clk && word_in_packet_mode));

      // Pending report is no older than the event it reports
      assert_link_deserializer_inv_loss_report_age_bounded: assert (
         cut_loss_pending ? 33'(loss_report_pending_cycles) <=
           33'(silent_cycles) + 33'd2 : restart_loss_pending ?
               32'(loss_report_pending_cycles) <=
             cycles_since_restart_toggle : loss_report_pending_cycles == '0);

      assert_link_deserializer_inv_loss_pending_until_gap_expiry: assert (
        !(gap_after_cut_word && cut_lost_packet) ||
          cut_loss_pending ==
            (!activity_is_settled || des.gapCounter != 5'd16 ||
                gap_count_expired_q));
    end
  end

  // In PACKET mode no gap does that, because the data of a header comes after
  // one. So the mode must have been RAW at least since the last change.
  logic stable_since_raw_mode;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      stable_since_raw_mode <= 1'b1;
    end else begin
      stable_since_raw_mode <=
        !rx_packet && (stable_since_raw_mode ||
            des.rxActivity != activity_history[0]);
    end
  end
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_stable_in_raw_mode: assert (
         (!(gap_in_raw_mode && des.rxActivity == activity_history[0]) ||
             stable_since_raw_mode) &&
           !(stable_since_raw_mode && packet_mode_input_q) &&
           (word_start_captured ||
               stable_since_raw_mode && !packet_mode_input_q));

      assert_link_deserializer_inv_stable_framing_armed: assert (
         !(!rx_packet && stable_since_raw_mode && activity_is_settled &&
             des.gapCounter == 5'd16 &&
           !gap_count_expired_q) || des.framingArmed);

      // Same count at every time step
      assert_link_deserializer_inv_capture_stable_gap_count_bounded: assert (
        !(activity_is_settled && cycles_since_activity_change < 8'd19) ||
          8'(des.gapCounter) + 8'd3 <= cycles_since_activity_change);

      // Gap count exceeds two only once the last capture has arrived, and
      // it has expired when a word starts
      assert_link_deserializer_inv_capture_gap_counts_when_stable: assert (
         (!(word_start_seen && des.gapCounter > 5'd2 &&
             des.gapCounter < 5'd16) ||
           activity_is_settled &&
               8'(des.gapCounter) + 8'd3 <= cycles_since_activity_change) &&
             (!(is_first_ui && bit_capture_seen) ||
               des.gapCounter == 5'd16 && activity_is_settled));

      // Within a word it is never stable, because there is a capture in every
      // UI
      assert_link_deserializer_inv_capture_stable_time_short_in_word: assert (
        (clk_cycles_since_reset != '0 || cycles_since_activity_change == '1) &&
          (!(rx_en && !is_first_ui && bit_capture_seen) ||
              des.rxActivity != activity_history[0] ||
            cycles_since_activity_change <= 8'(clk_rises_since_rx) + (rx_clk ?
                8'd2 : 8'd0)));
    end
  end

  // Gap count expires well within the 32 UI, so no pulse is left to re-arm
  // the next word. At most three UI begin from one clk edge on.
  always_comb begin
    if (!rst) begin
      assert_link_deserializer_inv_capture_gap_expired_before_word: assert (
         (!(!rx_en && bit_capture_seen &&
           9'(ui_since_strobe_change) >= 9'(MIN_GAP_UI - 4) + 9'(rises)) ||
             des.rxActivity == activity_history[0] &&
                 cycles_since_activity_change >= 8'd22) &&
               (!(!rx_en && ui_since_strobe_change >= 8'(MIN_GAP_UI - 1) &&
                   bit_capture_seen) ||
                 des.gapCounter == 5'd16 && !gap_count_expired_q));
    end
  end

  // What is captured so far is what the remote sent, with the header below its
  // data. This is checked at every time step, as every capture falls between
  // clk edges.
  wire [127:0] expected_capture_data = is_data_word ?
      {lane_word, header_word} : {64'd0, lane_word};
  logic [127:0] captured_bits_mask;
  always_comb begin
    for (int i = 0; i < 128; i++) captured_bits_mask[i] =
        7'(i) < expected_capture_index;
  end
  always_comb
    if (!rst) begin
      // Count is in step with the words
      assert_link_deserializer_inv_capture_index_matches_word: assert (
        !word_start_seen ||
          (!rx_en ? gap_in_raw_mode || gap_after_cut_word ||
              capture_index[5:0] == '0 :
            is_first_ui ? capture_index[5:0] == '0 :
              capture_index[5:0] == captured_bit_count[5:0]));

      assert_link_deserializer_inv_capture_counter_matches_ui: assert (
        !(word_start_seen && rx_en) || capture_index == expected_capture_index);

      // Flag is down only at the end of a word, and a cut leaves it up
      assert_link_deserializer_inv_capture_inside_flag_matches_word: assert (
        !word_start_seen || is_first_ui ||
          des.insideWordOut == (rx_en ?
              captured_bit_count[5:0] != '0 : gap_after_cut_word));

      assert_link_deserializer_inv_capture_index_in_gap: assert (
        !(word_start_seen && !rx_en) ||
          capture_index == (waiting && !packet_end_seen ? 7'(WORD_UI) : 7'd0) ||
          gap_after_cut_word && ui_since_strobe_change < 8'(MIN_GAP_UI - 1));

      assert_link_deserializer_inv_capture_containment_matches_model: assert (
        contained == des.rxContained);

      // Which values the model's own flops can have together
      assert_link_deserializer_inv_capture_model_flags_consistent: assert (
         (!rx_packet || word_start_captured) && (!word_start_captured ||
             bit_capture_seen) &&
           (!(rx_en && word_start_seen) || is_first_ui ||
               word_start_captured) &&
           (rx_packet || !word_in_packet_mode) && (!contained || rx_packet) &&
           (!word_after_bad_header || contained) && (word_start_captured ||
               !word_in_packet_mode) &&
           (!is_data_word_q || word_in_packet_mode && !word_after_bad_header) &&
           (!waiting || word_in_packet_mode && !gap_after_cut_word &&
             (!contained || rx_en && word_is_captured && is_bad_header)) &&
               (!gap_after_cut_word || !rx_en) && (!remote_restarted ||
                   waiting) &&
                 (!contained ||
                   word_in_packet_mode &&
                     (word_after_bad_header || !rx_en || is_first_ui ||
                       word_is_captured && is_bad_header)) &&
                         (!(word_start_seen && rx_en) ||
                           ui_since_strobe_change <= 8'(WORD_UI - 1)) &&
                             (!rx_en || is_data_word == waiting) &&
                               (!(word_start_captured && rx_en &&
                                   word_is_captured &&
                                 is_bad_header) || contained) &&
                                   (!(rx_en && ui_since_strobe_change == '0 &&
                                       rx_clk &&
                                     bit_capture_seen) || word_rise_seen));

      assert_link_deserializer_inv_capture_mode_seen_before_packet: assert (
        packet_mode_seen ||
          !last_sent_is_packet &&
            (!word_in_packet_mode ||
              rx_packet && ui_since_strobe_change <= 8'(rx_rises_since_clk)));

      // After a bad header only messages were expected
`ifndef SLOW_CONSUMER
      assert_link_deserializer_inv_capture_only_messages_after_error: assert (
        last_sent_after_bad_header ?
          contained && last_sent_is_packet &&
              opcode(packet_t'(last_sent_bits)) == OP_MESSAGE &&
            dstid(packet_t'(last_sent_bits)) == ID_REMOTE_PHY : !(contained &&
                packet_pending));
`endif

      assert_link_deserializer_inv_capture_port_model_matches: assert (
        bad_header_toggle == contained && (!error_report_toggle ||
            bad_header_toggle) &&
          (!u_out.contained ||
              contained) && u_out.offer_pending == offer_is_stalled);

      // Pulse at the end of a gap is over before the next word
      assert_link_deserializer_inv_capture_pulse_over_before_word: assert (
         !(!rx_en && ui_since_strobe_change >= 8'(MIN_GAP_UI - 1) &&
             bit_capture_seen) ||
           !gap_count_expired_q && !des.framingPulse);

      assert_link_deserializer_inv_capture_no_gap_pulse_in_word: assert (
        !(word_start_seen && rx_en) ||
          !gap_count_expired_q && !des.framingPulse &&
            (des.gapCounter <= 5'd8 || des.gapCounter == 5'd16));

      // Word that was cut leaves the flag up, and then the pulse re-arms the
      // next word in PACKET mode too. Its index is back in time.
      assert_link_deserializer_inv_capture_framing_armed_after_cut: assert (
         !(word_start_seen && gap_after_cut_word && activity_is_settled &&
           des.gapCounter == 5'd16 && !gap_count_expired_q) ||
               des.framingArmed);

      assert_link_deserializer_inv_capture_index_zero_after_cut: assert (
         !(!rx_en && ui_since_strobe_change >= 8'(MIN_GAP_UI - 1) &&
             gap_after_cut_word) ||
           capture_index == 7'd0);

      // Gap in RAW mode clears the index
      assert_link_deserializer_inv_capture_index_zero_after_raw_gap: assert (
         !(!rx_en && ui_since_strobe_change >= 8'(MIN_GAP_UI - 1) &&
           (!word_start_captured || gap_in_raw_mode)) || capture_index == 7'd0);

      // Containment is held clear in RAW mode and for one more clk edge,
      // which is over well before a header ends
      assert_link_deserializer_inv_capture_containment_reset_short: assert (
         !(rx_packet && word_in_packet_mode && des.rxContainedReset_REG) ||
           (rx_en ? ui_since_strobe_change <= 8'(rx_rises_since_clk) :
             gap_after_cut_word &&
                 ui_since_strobe_change < 8'(rx_rises_since_clk)));

      assert_link_deserializer_inv_capture_containment_reset_over: assert (
         !(rx_packet && word_in_packet_mode &&
           (!rx_en && !gap_after_cut_word || ui_since_strobe_change >= 8'd4)) ||
             !des.rxContainedReset_REG);

      assert_link_deserializer_inv_capture_packet_mode_matches_word: assert (
         !(word_start_seen && rx_en && (captured_bit_count > 7'd0 ||
             word_is_captured)) ||
           des.packetMode == word_in_packet_mode);

      assert_link_deserializer_inv_capture_packet_length_legal: assert (
         (des.maxBits == 7'd63 || des.maxBits == 7'd127) &&
           (capture_index <= des.maxBits || capture_index <= 7'd5) &&
           (des.packetMode ||
             capture_index <= 7'd63 && (capture_index <= 7'd5 ||
                 des.maxBits == 7'd63)));

      // Length is set by the opcode and is kept for the data
      assert_link_deserializer_inv_capture_length_matches_opcode: assert (
         !(word_start_seen && rx_en &&
           (is_data_word || captured_bit_count > 7'd5 ||
             word_is_captured && !is_bad_header && !word_after_bad_header)) ||
               des.maxBits ==
                 (is_data_word ||
                   word_in_packet_mode && !word_after_bad_header &&
                     has_data(opcode(packet_t'(lane_word))) ? 7'd127 : 7'd63));

      assert_link_deserializer_inv_capture_data_matches_word: assert (
        !(word_start_seen && rx_en) ||
          (des.dataReg & captured_bits_mask) ==
              (expected_capture_data & captured_bits_mask));

      assert_link_deserializer_inv_capture_header_held_for_data: assert (
         !(word_start_seen && !rx_en && waiting) ||
             des.dataReg[63:0] == header_word);

      // With its last bit on the link the word is complete on both sides, and
      // so are the checks of its CP and its opcode
      assert_link_deserializer_inv_capture_complete_word_matches: assert (
        !at_last_ui || word_is_captured ||
          des.completeWord[63:0] == (is_data_word ? header_word : lane_word) &&
            (!is_data_word || des.completeWord[127:64] == lane_word));

      assert_link_deserializer_inv_capture_header_checks_match: assert (
         !at_last_ui || word_is_captured || !word_in_packet_mode ||
             is_data_word ||
           des.headerCpBad == !has_good_parity(lane_word) &&
             des.opcodeBad ==
               (lane_word != SBINIT_PATTERN &&
                   !is_known_opcode(opcode(packet_t'(lane_word)))));

      // Data word comes only after a header of PACKET mode that asked for it
      assert_link_deserializer_inv_capture_data_only_after_header: assert (
         !(rx_en ? is_data_word : waiting) ||
           word_in_packet_mode && des.packetMode &&
               has_good_parity(header_word) &&
             has_data(opcode(packet_t'(header_word))) && des.maxBits == 7'd127);
    end

  ////////////////////////////
  // Crossing queue helpers //
  ////////////////////////////
  wire queue_source_is_up = des.rxQueue.source.io_async_safe_widx_valid;
  wire queue_sink_is_up = des.rxQueue.sink.io_async_safe_ridx_valid;
  wire queue_source_is_ready = des.rxQueue.source.sink_ready;
  wire queue_sink_is_ready = des.rxQueue.sink.source_ready;
  wire [1:0] queue_write_index = des.rxQueue.source.widx_widx_bin;
  wire [1:0] queue_read_index = des.rxQueue.sink.ridx_ridx_bin;
  wire [1:0] queue_entry_count = queue_write_index - queue_read_index;

  // Captures since the other side came out of reset, and clk edges since this
  // side did
  logic [5:0] captures_since_sink_up, clk_cycles_since_source_up;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) captures_since_sink_up <= '0;
    else if (rx_en && queue_sink_is_up && captures_since_sink_up != 6'h3f) begin
      captures_since_sink_up <= captures_since_sink_up + 6'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) clk_cycles_since_source_up <= '0;
    else if (queue_source_is_up && clk_cycles_since_source_up != 6'h3f) begin
      clk_cycles_since_source_up <= clk_cycles_since_source_up + 6'd1;
    end
  end
  wire [128:0] expected_packet =
    {word_in_packet_mode, is_data_word ?
        {lane_word, header_word} : {64'd0, lane_word}};

  // Above the packet are its mode and two bits that mark it as invalid
  wire enqueue_matches_packet = des.rxQueue.io_enq_bits[130:128] == {2'b00,
      word_in_packet_mode} &&
    payload_matches(word_in_packet_mode, des.rxQueue.io_enq_bits[127:0],
        expected_packet[127:0]);

  ////////////////////////
  // Queue path helpers //
  ////////////////////////
  // The strobe stops with a word, so the source side of the queue is stable
  // while the word crosses, and the word has left long before the next one
  // ends. This is checked at every time step, like the captures.
  wire queue_is_operational =
    queue_source_is_up && queue_sink_is_up && queue_source_is_ready &&
        queue_sink_is_ready;

  // Each side signals to the other that it is out of reset over four chains of
  // flops, two on its own clock and two on the other. Here they are listed from
  // the last flop to the first, with what the first of each may still take. A
  // one moves along them and none goes back.
  wire [19:0] source_ready_chain = {
    des.rxQueue.sink.source_valid.io_out_source_valid_0.output_chain.sync_0,
    des.rxQueue.sink.source_valid.io_out_source_valid_0.output_chain.sync_1,
    des.rxQueue.sink.source_valid.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.sink.source_valid.io_out_source_valid_0.output_chain.sync_2,
    des.rxQueue.sink.source_valid.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q,
    des.rxQueue.sink.source_extend.io_out_source_valid_0.output_chain.sync_0,
    des.rxQueue.sink.source_extend.io_out_source_valid_0.output_chain.sync_1,
    des.rxQueue.sink.source_extend.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.sink.source_extend.io_out_source_valid_0.output_chain.sync_2,
    des.rxQueue.sink.source_extend.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q,
    des.rxQueue.source.source_valid_1.io_out_source_valid_0.output_chain
      .sync_0,
    des.rxQueue.source.source_valid_1.io_out_source_valid_0.output_chain
      .sync_1,
    des.rxQueue.source.source_valid_1.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.source.source_valid_1.io_out_source_valid_0.output_chain
      .sync_2,
    des.rxQueue.source.source_valid_1.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q,
    des.rxQueue.source.source_valid_0.io_out_source_valid_0.output_chain
      .sync_0,
    des.rxQueue.source.source_valid_0.io_out_source_valid_0.output_chain
      .sync_1,
    des.rxQueue.source.source_valid_0.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.source.source_valid_0.io_out_source_valid_0.output_chain
      .sync_2,
    des.rxQueue.source.source_valid_0.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q};
  wire [19:0] sink_ready_chain = {
    des.rxQueue.source.sink_valid.io_out_source_valid_0.output_chain.sync_0,
    des.rxQueue.source.sink_valid.io_out_source_valid_0.output_chain.sync_1,
    des.rxQueue.source.sink_valid.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.source.sink_valid.io_out_source_valid_0.output_chain.sync_2,
    des.rxQueue.source.sink_valid.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q,
    des.rxQueue.source.sink_extend.io_out_source_valid_0.output_chain.sync_0,
    des.rxQueue.source.sink_extend.io_out_source_valid_0.output_chain.sync_1,
    des.rxQueue.source.sink_extend.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.source.sink_extend.io_out_source_valid_0.output_chain.sync_2,
    des.rxQueue.source.sink_extend.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q,
    des.rxQueue.sink.sink_valid_1.io_out_source_valid_0.output_chain.sync_0,
    des.rxQueue.sink.sink_valid_1.io_out_source_valid_0.output_chain.sync_1,
    des.rxQueue.sink.sink_valid_1.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.sink.sink_valid_1.io_out_source_valid_0.output_chain.sync_2,
    des.rxQueue.sink.sink_valid_1.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q,
    des.rxQueue.sink.sink_valid_0.io_out_source_valid_0.output_chain.sync_0,
    des.rxQueue.sink.sink_valid_0.io_out_source_valid_0.output_chain.sync_1,
    des.rxQueue.sink.sink_valid_0.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q2,
    des.rxQueue.sink.sink_valid_0.io_out_source_valid_0.output_chain.sync_2,
    des.rxQueue.sink.sink_valid_0.io_out_source_valid_0.output_chain
      .u_past_sync_2.d_q};

  // Two chains on one clock take eight edges, and this is by when each flop of
  // them is set
  localparam logic [9:0][3:0] CHAIN_READY_EDGES = {4'd8, 4'd7, 4'd6, 4'd6, 4'd5,
      4'd4, 4'd3,
                                     4'd2, 4'd2, 4'd1};
  logic [39:0] chain_stage_is_late;
  for (genvar i = 0; i < 10; i++) begin : g_chain_stage
    assign chain_stage_is_late[i] =
      captures_since_reset >= 6'(CHAIN_READY_EDGES[i]) &&
          !source_ready_chain[i];
    assign chain_stage_is_late[10 + i] =
      clk_cycles_since_source_up >= 6'(CHAIN_READY_EDGES[i]) &&
          !source_ready_chain[10 + i];
    assign chain_stage_is_late[20 + i] =
      clk_cycles_since_reset >= 6'(CHAIN_READY_EDGES[i]) &&
          !sink_ready_chain[i];
    assign chain_stage_is_late[30 + i] =
      captures_since_sink_up >= 6'(CHAIN_READY_EDGES[i]) &&
          !sink_ready_chain[10 + i];
  end
  wire queue_word_accepted = rx_en && des.rxQueue.io_enq_valid &&
      des.rxQueue.io_enq_ready;

  // State at the last clk edge, as both sides stay out of reset
  logic queue_is_operational_q;
  logic [5:0] captures_since_reset_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      queue_is_operational_q <= 1'b0;
      captures_since_reset_q <= '0;
    end else begin
      queue_is_operational_q <= queue_is_operational;
      captures_since_reset_q <= captures_since_reset;
    end
  end

  // clk rises since the queue last took a word
  logic enqueue_toggle, enqueue_toggle_q;
  logic [4:0] cycles_since_enqueue_q;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) enqueue_toggle <= 1'b0;
    else if (queue_word_accepted) enqueue_toggle <= !enqueue_toggle;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      enqueue_toggle_q <= 1'b0;
      cycles_since_enqueue_q <= 5'h1f;
    end else begin
      enqueue_toggle_q <= enqueue_toggle;
      cycles_since_enqueue_q <=
        enqueue_toggle != enqueue_toggle_q ? 5'd1 :
          cycles_since_enqueue_q + 5'(cycles_since_enqueue_q != 5'h1f);
    end
  end
  wire [4:0] cycles_since_enqueue =
    enqueue_toggle != enqueue_toggle_q ? 5'd0 : cycles_since_enqueue_q;

  // Write pointer as it crosses into clk. The first flop may take it one
  // edge late, so it holds the pointer of one or two edges ago.
  wire [1:0] write_gray = des.rxQueue.source.widx_gray;
  wire [1:0] read_gray = des.rxQueue.sink.ridx_gray;
  logic [1:0] write_gray_q, write_gray_q2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      write_gray_q <= '0;
      write_gray_q2 <= '0;
    end else begin
      write_gray_q <= write_gray;
      write_gray_q2 <= write_gray_q;
    end
  end
  wire [1:0] write_gray_sync_2 =
      {des.rxQueue.sink.widx_widx_gray.output_chain_1.sync_2,
                   des.rxQueue.sink.widx_widx_gray.output_chain.sync_2};
  wire [1:0] write_gray_sync_1 =
      {des.rxQueue.sink.widx_widx_gray.output_chain_1.sync_1,
                   des.rxQueue.sink.widx_widx_gray.output_chain.sync_1};
  wire [1:0] write_gray_sync_0 =
      {des.rxQueue.sink.widx_widx_gray.output_chain_1.sync_0,
                   des.rxQueue.sink.widx_widx_gray.output_chain.sync_0};

  // Read pointer as it crosses back
  wire [1:0] read_gray_sync_2 =
      {des.rxQueue.source.ridx_ridx_gray.output_chain_1.sync_2,
                   des.rxQueue.source.ridx_ridx_gray.output_chain.sync_2};
  wire [1:0] read_gray_sync_1 =
      {des.rxQueue.source.ridx_ridx_gray.output_chain_1.sync_1,
                   des.rxQueue.source.ridx_ridx_gray.output_chain.sync_1};
  wire [1:0] read_gray_sync_0 =
      {des.rxQueue.source.ridx_ridx_gray.output_chain_1.sync_0,
                   des.rxQueue.source.ridx_ridx_gray.output_chain.sync_0};

  // What its first flop may still take, one and two edges ago
  wire [1:0] read_gray_q = {
    des.rxQueue.source.ridx_ridx_gray.output_chain_1.u_past_sync_2.d_q,
    des.rxQueue.source.ridx_ridx_gray.output_chain.u_past_sync_2.d_q};
  wire [1:0] read_gray_q2 = {
    des.rxQueue.source.ridx_ridx_gray.output_chain_1.u_past_sync_2.d_q2,
    des.rxQueue.source.ridx_ridx_gray.output_chain.u_past_sync_2.d_q2};
  wire queue_has_word = queue_entry_count != 2'd0;
  wire queue_output_valid = des.rxQueue.sink.valid_reg;
  wire [130:0] queue_output_entry = ^read_gray ? des.rxQueue.source.mem_1
                              : des.rxQueue.source.mem_0;

  // Strobe is idle after a word for longer than the word takes to cross
  wire strobe_idle_covers_crossing =
    !rx_en ? 9'(ui_since_strobe_change) + 9'd1 <=
      {3'd0, cycles_since_enqueue, 1'b0} + 9'(rx_rises_since_clk) :
        ui_since_strobe_change == 8'd63 && !rx_clk && cycles_since_enqueue <=
          5'(clk_rises_since_rx);

  // Pointer moves up one flop per edge, and never back
  wire write_gray_crosses_in_order =
    write_gray_q == (cycles_since_enqueue < 5'd1 ? read_gray : write_gray) &&
      write_gray_q2 == (cycles_since_enqueue < 5'd2 ? read_gray : write_gray) &&
    (write_gray_sync_2 == write_gray_q || write_gray_sync_2 == write_gray_q2) &&
    (write_gray_sync_1 == write_gray_sync_2 ||
      (write_gray_sync_1 == read_gray && cycles_since_enqueue < 5'd3)) &&
    (write_gray_sync_1 == write_gray || write_gray_sync_1 == read_gray) &&
      (write_gray_sync_1 == read_gray || cycles_since_enqueue >= 5'd2) &&
    (write_gray_sync_0 == write_gray_sync_1 ||
      (write_gray_sync_0 == read_gray && cycles_since_enqueue < 5'd4)) &&
    (write_gray_sync_0 == read_gray || cycles_since_enqueue >= 5'd3);

  // Word is offered one edge after its pointer arrives, and stays until it
  // is taken
  wire queue_output_on_time =
    queue_output_valid ?
      write_gray_sync_0 == write_gray && cycles_since_enqueue >= 5'd4 &&
          cycles_since_enqueue <=
        5'd5 + 5'(stall_cycles) : cycles_since_enqueue < 5'd5 &&
            stall_cycles == '0;

  // Remote UI and clk edges since the queue last took a packet, saturating at
  // 127. Next one is at least 96 UI away, and a slip costs one cycle in
  // nine.
  logic [6:0] ui_since_enqueue_q, clk_edges_since_enqueue_q;
  logic enqueue_toggle_rx_q;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) begin
      enqueue_toggle_rx_q <= 1'b0;
      ui_since_enqueue_q <= '1;
    end else begin
      enqueue_toggle_rx_q <= enqueue_toggle;
      ui_since_enqueue_q <=
        enqueue_toggle != enqueue_toggle_rx_q ? 7'd1 :
          ui_since_enqueue_q + 7'(ui_since_enqueue_q != '1);
    end
  end
  wire [6:0] ui_since_enqueue = enqueue_toggle != enqueue_toggle_rx_q ?
      7'd0 : ui_since_enqueue_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      clk_edges_since_enqueue_q <= '1;
    end else begin
      clk_edges_since_enqueue_q <= enqueue_toggle != enqueue_toggle_q ? 7'd1 :
        clk_edges_since_enqueue_q + 7'(clk_edges_since_enqueue_q != '1);
    end
  end
  wire [6:0] clk_edges_since_enqueue =
    enqueue_toggle != enqueue_toggle_q ? 7'd0 : clk_edges_since_enqueue_q;

  // Rises minus falls of rx_clk since the reset, as if it were low now, and at
  // the last clk edge
  wire [2:0] rx_level_count =
      u_clocks.rx_clk_rises - u_clocks.rx_clk_falls - 3'(rx_clk);
  wire [2:0] rx_level_count_q =
      u_clocks.rx_clk_rises_q - u_clocks.rx_clk_falls_q;

  // Counts between the clocks start at any value, until a clk edge has come
  // after the first rise of rx_clk
  logic rx_rise_seen_by_clk;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_rise_seen_by_clk <= 1'b0;
    else rx_rise_seen_by_clk <= rx_rise_seen_by_clk ||
        u_clocks.rx_clk_rise_seen;
  end

  // clk rises since the last rx_clk rise, including one at the same time
  wire [2:0] clk_rises_since_rx_rise =
      u_clocks.clk_rise_count - u_clocks.clk_rise_count_at_rx_clk;

  // Both in eighths of a cycle, with what is left until the next slip. There is
  // no product here, because the tool leaves its value free.
  wire [11:0] enqueue_distance_from_ui = {ui_since_enqueue,
      3'd0} + 12'(cycles_until_slip_allowed);
  wire [11:0] enqueue_distance_limit_from_clk =
    {clk_edges_since_enqueue, 3'd0} + 12'(clk_edges_since_enqueue) + {rises,
        3'd0} + 12'd8;

  // clk edges between the last two packets that the queue took
  logic [6:0] previous_enqueue_distance;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) previous_enqueue_distance <= '1;
    else if (enqueue_toggle != enqueue_toggle_q) begin
      previous_enqueue_distance <= clk_edges_since_enqueue_q;
    end
  end
  wire [6:0] enqueue_distance =
    enqueue_toggle != enqueue_toggle_q ?
        clk_edges_since_enqueue_q : previous_enqueue_distance;
  logic [128:0] output_bits_q;
  always_ff @(posedge clk) output_bits_q <= {rx_out_packet, rx_bits};

`ifdef SLOW_CONSUMER

  //////////////////////////////
  // Two packet queue helpers //
  //////////////////////////////
  // A packet takes the remote so long that only the last one can still be
  // crossing into clk. The read pointer may move twice at once, though.
  wire [1:0] previous_write_index = queue_write_index - 2'd1;
  wire [1:0] previous_write_gray = {previous_write_index[1],
      ^previous_write_index};
  wire write_pointer_crosses_in_order =
    write_gray_q == (cycles_since_enqueue < 5'd1 ?
        previous_write_gray : write_gray) &&
    write_gray_q2 == (cycles_since_enqueue < 5'd2 ?
        previous_write_gray : write_gray) &&
      (write_gray_sync_2 == write_gray_q ||
          write_gray_sync_2 == write_gray_q2) &&
    (write_gray_sync_1 == write_gray_sync_2 ||
      (write_gray_sync_1 == previous_write_gray &&
          cycles_since_enqueue < 5'd3)) &&
    (write_gray_sync_1 == write_gray ||
        write_gray_sync_1 == previous_write_gray) &&
      (write_gray_sync_1 == previous_write_gray ||
          cycles_since_enqueue >= 5'd2) &&
    (write_gray_sync_0 == write_gray_sync_1 ||
      (write_gray_sync_0 == previous_write_gray &&
          cycles_since_enqueue < 5'd4)) &&
    (write_gray_sync_0 == previous_write_gray || cycles_since_enqueue >= 5'd3);

  // Number of entries left as seen with this read pointer. It is 3 where a flop
  // took one bit of two moves and not yet the other. That does no harm, because
  // the queue is empty then.
  function automatic logic [1:0] entries_left(logic [1:0] gray_pointer);
    return queue_write_index - {gray_pointer[1], ^gray_pointer};
  endfunction
  wire [1:0] entries_left_sync_0 = entries_left(read_gray_sync_0);
  wire [1:0] entries_left_sync_1 = entries_left(read_gray_sync_1);
  wire [1:0] entries_left_sync_2 = entries_left(read_gray_sync_2);
  wire [1:0] entries_left_q = entries_left(read_gray_q);
  wire [1:0] entries_left_q2 = entries_left(read_gray_q2);

  // Captures of this word since the queue has had space, saturating at 15
  logic [3:0] captures_with_space;
  always_ff @(negedge rx_clk or posedge rst) begin
    if (rst) captures_with_space <= '0;
    else if (!rx_en || queue_word_accepted || queue_entry_count == 2'd2)
      captures_with_space <= '0;
    else captures_with_space <= captures_with_space + 4'(captures_with_space !=
        '1);
  end
  wire is_in_captured_word = word_start_seen && rx_en &&
      captured_bit_count != '0 &&
    !(ui_since_strobe_change == 8'd63 && !rx_clk);

  // Slip since the last arrival gives the remote one more capture. There is
  // at most one until that arrival is MIN_PORT_SPACING_CYCLES ago.
  wire [5:0] slip_since_arrival =
      6'(u_clocks.cycles_since_slip < 4'(u_out.cycles_since_packet));
  wire [5:0] cycles_since_arrival = 6'(u_out.cycles_since_packet);

  // Captures since the last clk edge, up to the one that filled the queue
  wire [5:0] falls_until_word_end =
    6'(u_clocks.falls_in_cycle) - (rx_en ?
        6'd0 : 6'(ui_since_strobe_change) + 6'(!rx_clk));

  // Both were expected before a bad header
  wire first_is_before_error =
    queue_entry_count != 2'd0 &&
        !queued_packets[queue_read_index[0]].after_bad_header;
  wire second_is_before_error =
    queue_entry_count == 2'd2 &&
        !queued_packets[!queue_read_index[0]].after_bad_header;
  wire [1:0][130:0] queue_entries = {des.rxQueue.source.mem_1,
                             des.rxQueue.source.mem_0};
  logic [1:0] entry_is_used, entry_matches_sent, entry_is_valid,
      entry_is_allowed_after_error;
  for (genvar i = 0; i < 2; i++) begin : g_queue_entry
    assign entry_is_used[i] =
      queue_entry_count == 2'd2 ||
          queue_entry_count == 2'd1 && queue_read_index[0] == 1'(i);
    assign entry_matches_sent[i] =
      queue_entries[i][130:128] == {2'b00, queued_packets[i].is_packet} &&
        payload_matches(queued_packets[i].is_packet, queue_entries[i][127:0],
          queued_packets[i].bits);
    assign entry_is_valid[i] =
      !queued_packets[i].is_packet ||
        has_good_parity(queued_packets[i].bits[63:0]) &&
          is_known_opcode(opcode(packet_t'(queued_packets[i].bits)));

    // One that came after a bad header
    assign entry_is_allowed_after_error[i] =
      !queued_packets[i].after_bad_header ||
        contained && queued_packets[i].is_packet &&
          opcode(packet_t'(queued_packets[i].bits)) == OP_MESSAGE &&
          dstid(packet_t'(queued_packets[i].bits)) == ID_REMOTE_PHY;
  end
`endif

  always_comb
    if (!rst) begin
      // Counts are arbitrary until each clock has risen once
      assert_link_deserializer_inv_crossing_clock_ratio_bounded: assert (
        (!u_clocks.rx_clk_rise_seen || rx_rises_since_clk <= 2'd2) &&
          (clk_cycles_since_reset == '0 || clk_rises_since_rx <= 2'd2));

      // At most two rises after the clk edge and one together with it, and the
      // same in the other direction
      assert_link_deserializer_inv_crossing_edge_counts_bounded: assert (
         (u_clocks.rx_clk_rise_seen || captures_since_reset == '0 ||
           captures_since_reset == 6'd1 && !rx_clk) &&
             (!u_clocks.rx_clk_rise_seen ||
               clk_rises_since_rx_rise <= 3'd3 && clk_rises_since_rx_rise <=
                 3'(clk_rises_since_rx) + 3'd1) &&
                   (clk_cycles_since_reset == '0 ||
                       u_clocks.rx_clk_rise_count -
                       u_clocks.rx_clk_rise_count_at_clk == rises));

      // Until a clk edge comes after the first rise, all captures are since the
      // last one, and there are too few for a full round. rx_clk rises at most
      // twice before clk does, also from the local reset on.
      assert_link_deserializer_inv_crossing_at_most_two_rx_rises: assert (
        u_clocks.rx_clk_rise_seen ? rx_rises_since_clk != 2'd3 : rx_en ||
            !bit_capture_seen);

      assert_link_deserializer_inv_crossing_few_edges_before_clk: assert (
        rx_rise_seen_by_clk ?
            u_clocks.rx_clk_rise_seen : captures_since_reset_q <=
          6'd1 && u_clocks.rx_clk_rises_q == '0 &&
              u_clocks.rx_clk_rise_seen == (u_clocks.rx_clk_rises != '0) &&
            u_clocks.rx_clk_falls <= 3'd4 &&
                captures_since_reset <= 6'(u_clocks.rx_clk_falls));

      assert_link_deserializer_inv_crossing_rx_rises_match_level: assert (
         4'(rises) + 4'(rx_level_count_q != rx_level_count) >= 4'(rx_clk) &&
           4'(rises) + 4'(rx_level_count_q != rx_level_count) <=
             4'd3 && 4'(rises) + 4'(rx_level_count_q != rx_level_count) <=
               4'(rx_rises_since_clk) + 4'd1);

      // Rises and falls alternate, and one that coincides with a clk edge
      // counts for the period after it
      assert_link_deserializer_inv_crossing_edges_alternate: assert (
        clk_has_ticked == (clk_cycles_since_reset != '0) &&
          (!rx_rise_seen_by_clk ||
              rises - 3'(rx_rises_since_clk) inside {3'd0, 3'd1}) &&
          rx_level_count inside {3'd0, 3'd7} &&
          rx_level_count_q - rx_level_count inside {3'd0, 3'd1});

      assert_link_deserializer_inv_crossing_ready_chain_monotonic: assert (
        (source_ready_chain[19:1] & ~source_ready_chain[18:0]) == '0 &&
          (sink_ready_chain[19:1] & ~sink_ready_chain[18:0]) == '0);

      assert_link_deserializer_inv_crossing_ready_chain_in_time: assert (
          chain_stage_is_late == '0);

      // So neither side is far ahead of the other
      assert_link_deserializer_inv_crossing_sides_in_step: assert (
        captures_since_reset == 6'h3f || captures_since_sink_up <=
          captures_since_reset && clk_cycles_since_source_up <=
            clk_cycles_since_reset && 8'(captures_since_reset) <=
              8'(captures_since_sink_up) + 8'd22 && 8'(captures_since_reset) <=
                {1'b0, clk_cycles_since_source_up,
                    1'b0} + 8'd8 + 8'(u_clocks.falls_in_cycle));

      assert_link_deserializer_inv_crossing_operational_state_kept: assert (
        (!queue_is_operational_q || queue_is_operational) &&
          (captures_since_reset_q <= captures_since_reset) &&
          (captures_since_reset_q < 6'd30 || queue_is_operational_q) &&
          (captures_since_reset == 6'h3f ||
            captures_since_reset ==
                captures_since_reset_q + 6'(activity_steps_since_clk)));

      assert_link_deserializer_inv_crossing_queue_operational: assert (
        captures_since_reset < 6'd30 || queue_is_operational);

      assert_link_deserializer_inv_crossing_min_clk_cycles: assert (
        (captures_since_reset < 6'd40 || clk_cycles_since_reset >= 6'd10) &&
          (captures_since_reset == 6'h3f ||
            8'(captures_since_reset) <= 8'({clk_cycles_since_reset,
                1'b0}) + 8'(u_clocks.falls_in_cycle)));

      // Only the last capture of a packet can put one in the queue
      assert_link_deserializer_inv_crossing_capture_index_bounded: assert (
        bit_capture_seen == (captures_since_reset != '0) &&
          (captures_since_reset == 6'h3f ||
              capture_index <= 7'(captures_since_reset)));

      // Every bit of a complete word was captured
      assert_link_deserializer_inv_crossing_every_bit_captured: assert (
        !word_start_seen || captures_since_reset == 6'h3f ||
          (rx_en ? !word_is_captured &&
              captures_since_reset >= 6'(captured_bit_count) :
            gap_after_cut_word));

      // Word that the local reset cut has lost at least one bit
      assert_link_deserializer_inv_crossing_index_in_cut_word: assert (
        !(rx_en && !word_start_seen) ||
          (ui_since_strobe_change > 8'd63 ?
              captures_since_reset <= 6'(!rx_clk) :
            !bit_capture_seen ||
                8'(capture_index) + 8'd1 <=
                ui_since_strobe_change + 8'(!rx_clk)));

      assert_link_deserializer_inv_crossing_enqueue_only_at_word_end: assert (
         !(rx_en && rx_clk && des.rxQueue.io_enq_valid) ||
           (ui_since_strobe_change == 8'd63 && captures_since_reset >= 6'd63 &&
               packet_completes));

      assert_link_deserializer_inv_crossing_pointers_gray_coded: assert (
        write_gray == {queue_write_index[1], ^queue_write_index} &&
          read_gray == {queue_read_index[1], ^queue_read_index});

      // Nothing is written before the first word has ended
      assert_link_deserializer_inv_crossing_empty_before_first_word: assert (
        captures_since_reset == 6'h3f ||
          queue_write_index == '0 && queue_read_index == '0 &&
              !queue_output_valid);

      // Nothing is ever flushed, so no packet is marked for it
      assert_link_deserializer_inv_crossing_never_flushed: assert (
        !des.flushPending && !des.regAccessEpoch && !des.flushRegAccessPrev &&
            !des.epochSync &&
          !des.epochSync_REG && !des.epochSync_REG_1 && !des.packetEpoch &&
              !des.flushSync &&
          !des.flushSync_REG && !des.flushSync_REG_1 && !des.flushObserved &&
          !des.flushObservedSync && !des.flushObservedSync_REG &&
              !des.flushObservedSync_REG_1 &&
          !des.u_past_flushObservedSync_REG.d_q &&
              !des.u_past_flushObservedSync_REG.d_q2 &&
          !des.u_past_epochSync_REG.d_q && !des.u_past_epochSync_REG.d_q2 &&
          !des.u_past_flushSync_REG.d_q && !des.u_past_flushSync_REG.d_q2 &&
              !des.packetInvalid);

      assert_link_deserializer_inv_crossing_sent_packet_valid: assert (
        !last_sent_is_packet ||
          has_good_parity(last_sent_bits[63:0]) &&
            is_known_opcode(opcode(packet_t'(last_sent_bits))));

      assert_link_deserializer_inv_crossing_no_data_bits_zero: assert (
         last_sent_is_packet && has_data(opcode(packet_t'(last_sent_bits))) ||
           last_sent_bits[127:64] == '0);

      // Copies are the first two flops of the synchronizer's model
      assert_link_deserializer_inv_report_copies_match_synchronizer: assert (
         bad_header_toggle_q == des.u_past_headerCpErrSync_REG.d_q &&
           bad_header_toggle_q2 == des.u_past_headerCpErrSync_REG.d_q2 &&
           idle_status_q == des.u_past_idleStatusSync_REG.d_q &&
           idle_status_q2 == des.u_past_idleStatusSync_REG.d_q2);

      // Report of a bad header takes three flops into clk, each no sooner
      // than the one before. The next report cannot come until it has arrived.
      assert_link_deserializer_inv_report_stages_in_order: assert (
        des.headerCpErrToggleReg == bad_header_toggle &&
          (error_toggle_sync_1 == bad_header_toggle ||
              error_toggle_sync_2 != bad_header_toggle) &&
          (error_toggle_sync_2 == bad_header_toggle ||
              des.headerCpErrSync != bad_header_toggle) &&
          (des.headerCpErrSync == bad_header_toggle ||
              error_report_toggle != bad_header_toggle) &&
          error_report_toggle == des.headerCpErrSyncPrev &&
          (error_toggle_sync_1 == bad_header_toggle_q ||
            error_toggle_sync_1 == bad_header_toggle_q2) &&
              (bad_header_toggle_q == bad_header_toggle ||
                bad_header_toggle_q2 != bad_header_toggle) &&
                  (bad_header_toggle_q2 == bad_header_toggle ||
                    error_toggle_sync_2 != bad_header_toggle));

      assert_link_deserializer_inv_report_idle_covers_crossing: assert (
        !error_report_pending ||
          captures_since_reset == 6'h3f &&
            (!rx_en ? 9'(ui_since_strobe_change) + 9'd1 <=
              {2'd0, error_report_pending_cycles,
                  1'b0} + 9'(rx_rises_since_clk) :
                ui_since_strobe_change == 8'd63 && !rx_clk &&
                    error_report_pending_cycles <=
                  6'(clk_rises_since_rx)));

      // Time since a reserved opcode is the time since the bad header
      assert_link_deserializer_inv_report_age_from_reserved_opcode: assert (
        error_report_seen == error_report_toggle && (!reserved_opcode_seen ||
            contained) &&
          reserved_opcode_pending_cycles ==
            (reserved_opcode_seen ? error_report_pending_cycles : '0));

      assert_link_deserializer_inv_report_age_matches_stages: assert (
        !error_report_pending ? error_report_pending_cycles == '0 :
          (error_report_pending_cycles < 6'd1 ||
              bad_header_toggle_q == bad_header_toggle) &&
            (error_report_pending_cycles < 6'd2 ||
              bad_header_toggle_q2 == bad_header_toggle &&
                error_toggle_sync_1 == bad_header_toggle) &&
                  (error_report_pending_cycles < 6'd3 ||
                    error_toggle_sync_2 == bad_header_toggle) &&
                      (error_report_pending_cycles < 6'd4 ||
                        des.headerCpErrSync == bad_header_toggle) &&
                          error_report_pending_cycles < 6'd6);

      // clk and rx_clk run at the same rate, so a gap is about as long in both
      assert_link_deserializer_inv_report_gap_length_consistent: assert (
         (clk_has_ticked ? clk_rises_since_rx != 2'd3 : silent_cycles == '0) &&
           (rx_en || ui_since_strobe_change == '1 ||
             silent_cycles < 32'd400 &&
               (!bit_capture_seen ||
                 {4'd0, ui_since_strobe_change,
                     3'd0} + 15'(cycles_until_slip_allowed) <=
                   {silent_cycles[11:0],
                       3'd0} + 15'(silent_cycles[11:0]) + {9'd0, rises, 3'd0} +
                     15'd8) &&
                         {silent_cycles[11:0],
                         3'd0} + 15'(cycles_until_slip_allowed) <=
                       {4'd0, ui_since_strobe_change,
                           3'd0} + 15'(ui_since_strobe_change) +
                         (clk_rises_since_rx == '0 ? 15'd24 : 15'd33)));

      // Each takes as long to leave the queue as the last one, within one edge
      assert_link_deserializer_inv_crossing_packet_distance_matches: assert (
        (!rx_clk || enqueue_toggle_rx_q == enqueue_toggle) &&
          (ui_since_enqueue == '1 && clk_edges_since_enqueue == '1 ||
            captures_since_reset == 6'h3f) &&
              enqueue_distance_from_ui <= enqueue_distance_limit_from_clk);

      // At least a gap and a word lie between two that the queue takes
      assert_link_deserializer_inv_crossing_min_ui_between_packets: assert (
        ui_since_enqueue == '1 ||
          (!rx_en ? 9'(ui_since_enqueue) >= 9'(ui_since_strobe_change) + 9'd1 :
            ui_since_enqueue == '0 ? ui_since_strobe_change == 8'd63 &&
                !rx_clk :
              9'(ui_since_enqueue) >= 9'(ui_since_strobe_change) + 9'd33));
`ifdef SLOW_CONSUMER
      assert_link_deserializer_inv_slow_queue_counts_match: assert (
        queued_write_index == queue_write_index &&
            queued_read_index == queue_read_index);

      assert_link_deserializer_inv_slow_queue_at_most_two: assert (
          queue_entry_count <= 2'd2);

      // Write has arrived long before the next one
      assert_link_deserializer_inv_slow_queue_idle_covers_crossing: assert (
        cycles_since_enqueue >= 5'd8 || strobe_idle_covers_crossing);

      assert_link_deserializer_inv_slow_queue_write_pointer_in_order: assert (
        write_pointer_crosses_in_order);

      // First one waits at the port, except for the few edges that a packet
      // takes into an empty queue. None is taken before it is offered.
      assert_link_deserializer_inv_slow_queue_output_valid_when_due: assert (
        queue_output_valid ? queue_entry_count == 2'd2 ||
          queue_entry_count == 2'd1 && write_gray_sync_0 == write_gray &&
            cycles_since_enqueue >= 5'd4 : queue_entry_count == 2'd0 ?
              write_gray_sync_0 == write_gray && cycles_since_enqueue >= 5'd5 :
              queue_entry_count == 2'd1 && cycles_since_enqueue < 5'd5);

      // Each flop on the return path is as new as the one after it
      assert_link_deserializer_inv_slow_queue_read_pointer_in_order: assert (
         entries_left_sync_0 == 2'd3 ?
           {entries_left_sync_1, entries_left_q2, entries_left_sync_2,
               entries_left_q,
             queue_entry_count} == '0 : entries_left_sync_1 == 2'd3 ?
               entries_left_sync_0 == 2'd2 &&
                 {entries_left_q2, entries_left_sync_2, entries_left_q,
                     queue_entry_count} == '0 :
                   entries_left_sync_2 == 2'd3 ?
                   entries_left_sync_0 == 2'd2 && entries_left_sync_1 == 2'd2 &&
                     entries_left_q2 == 2'd2 &&
                         {entries_left_q, queue_entry_count} == '0 :
                       entries_left_sync_0 >= entries_left_sync_1 &&
                         entries_left_sync_1 >= entries_left_q2 &&
                         entries_left_q2 >= entries_left_sync_2 &&
                         entries_left_sync_2 >= entries_left_q &&
                         entries_left_q >= queue_entry_count);

      assert_link_deserializer_inv_slow_queue_ready_only_with_room: assert (
         !des.rxQueue.source.ready_reg || entries_left_sync_0 <= 2'd1);

      assert_link_deserializer_inv_slow_queue_room_seen_in_time: assert (
        6'(captures_with_space) <=
          captures_since_reset &&
            (captures_since_reset == 6'h3f ||
              {read_gray_q, read_gray_q2, read_gray_sync_2, read_gray_sync_1,
                  read_gray_sync_0} ==
                '0) &&
                  (captures_with_space < 4'd1 ||
                    queue_entry_count <= 2'd1 && entries_left_q <= 2'd1) &&
                      (captures_with_space < 4'd2 ||
                        entries_left_q2 <= 2'd1 &&
                            entries_left_sync_2 <= 2'd1) &&
                          (captures_with_space < 4'd3 ||
                              entries_left_sync_1 <= 2'd1) &&
                            (captures_with_space < 4'd4 ||
                                entries_left_sync_0 <= 2'd1) &&
                            (captures_with_space < 4'd5 ||
                                captures_since_reset < 6'd31 ||
                              des.rxQueue.source.ready_reg) &&

        // It restarts with a word, and when a packet enters
        (rx_en || ui_since_strobe_change == '0 && rx_clk ||
            captures_with_space == '0) &&
        (queue_entry_count != 2'd1 || queue_output_valid ||
            captures_with_space == '0));

      assert_link_deserializer_inv_slow_queue_accepts_with_room: assert (
         !(word_start_seen && rx_en && captured_bit_count >= 7'd41 &&
           captures_with_space >= 4'd5) || des.rxQueue.io_enq_ready);

      // Space at its start stays, and otherwise the first clk edge in the word
      // takes a packet or stalls it
      assert_link_deserializer_inv_slow_queue_word_start_room_kept: assert (
        !is_in_captured_word || !had_space_at_word_start ||
            captures_with_space == '1 ||
          captured_bit_count <= 7'(captures_with_space));

      assert_link_deserializer_inv_slow_queue_word_toggle_crosses: assert (
        word_toggle_q == word_toggle ||
          (rx_en ? captured_bit_count != '0 &&
            captured_bit_count <=
              7'(rx_rises_since_clk) + 7'(!rx_clk) :
                ui_since_strobe_change < 8'(rx_rises_since_clk)));

      assert_link_deserializer_inv_slow_queue_room_or_stall_in_word: assert (
        !is_in_captured_word || had_space_at_word_start || stall_seen_in_word ||
          word_toggle_q != word_toggle || queue_entry_count <=
            2'd1 &&
              (captures_with_space == '1 ||
                  captured_bit_count <= 7'(captures_with_space) + 7'd4));

      // None is written before the read pointer has shown that there is space
      assert_link_deserializer_inv_slow_queue_waits_for_room: assert (
        !is_in_captured_word || captured_bit_count <=
          7'(captures_with_space) ||
            (captures_with_space >= 4'd1 ||
              entries_left_q == 2'd2 && entries_left_sync_2 == 2'd2) &&
                (captures_with_space >= 4'd2 ||
                  entries_left_q2 == 2'd2 && entries_left_sync_1 == 2'd2) &&
                    (captures_with_space >= 4'd3 ||
                        entries_left_sync_0 == 2'd2) &&
                      (captures_with_space >= 4'd4 ||
                          !des.rxQueue.source.ready_reg));

      // The one that arrived last was behind the one that made space, so there
      // are hardly more captures since then than cycles since its arrival
      assert_link_deserializer_inv_slow_queue_room_follows_arrival: assert (
        cycles_since_arrival != '0 &&
          (clk_has_ticked ||
              cycles_since_arrival == 6'(MIN_PORT_SPACING_CYCLES)) &&
          (queue_output_valid &&
              !offer_is_stalled ?
              6'(captures_with_space) <= 6'(u_clocks.falls_in_cycle) :
            cycles_since_arrival == 6'(MIN_PORT_SPACING_CYCLES) ||
                6'(captures_with_space) <=
              cycles_since_arrival + 6'(u_clocks.falls_in_cycle) +
                  slip_since_arrival));

      // At least five captures before the next one is in, and four edges after.
      // The first of two has arrived before.
      assert_link_deserializer_inv_slow_queue_min_arrival_cycles: assert (
        (queue_entry_count != 2'd2 || offer_is_stalled) &&
          (queue_entry_count == 2'd0 ||
              queue_entry_count == 2'd1 && offer_is_stalled ||
            cycles_since_arrival == 6'(MIN_PORT_SPACING_CYCLES) ||
              (cycles_since_enqueue == '0 ?
                cycles_since_arrival + falls_until_word_end +
                    slip_since_arrival >= 6'd5 :
                  cycles_since_arrival >= 6'(cycles_since_enqueue) + 6'd3)));

      assert_link_deserializer_inv_slow_queue_packet_offered_at_end: assert (
        !(packet_completes && rx_clk) ||
          rx_en && des.rxQueue.io_enq_valid && enqueue_matches_packet);

      assert_link_deserializer_inv_slow_queue_entries_match_sent: assert (
        (entry_is_used & ~entry_matches_sent) == '0);

      assert_link_deserializer_inv_slow_queue_entries_valid: assert (
        (entry_is_used & ~entry_is_valid) == '0);

      assert_link_deserializer_inv_slow_queue_messages_after_error: assert (
        (entry_is_used & ~entry_is_allowed_after_error) == '0);

      // By the end of such a header all packets from before it have arrived and
      // the first one is offered, so at most the second one can still arrive
      assert_link_deserializer_inv_slow_queue_order_after_bad_header: assert (
         (!contained || cycles_since_enqueue >= 5'd8 ||
           queued_packets[!queue_write_index[0]].after_bad_header) &&
             (!contained || !first_is_before_error || queue_output_valid) &&
               (!u_out.contained ||
                 (!second_is_before_error ||
                     offer_is_stalled && u_out.packet_ahead_of_error) &&
                   (!first_is_before_error || offer_is_stalled ||
                       u_out.packet_ahead_of_error)));

      assert_link_deserializer_inv_slow_queue_output_matches_entry: assert (
        !queue_output_valid ||
          {rx_out_packet, rx_bits} == queue_output_entry[128:0] &&
            (!rx_invalid || flush || queue_output_entry[130:129] != '0));

      assert_link_deserializer_inv_slow_queue_stalled_packet_stable: assert (
         !offer_is_stalled ||
             queue_output_valid && output_bits_q == queue_output_entry[128:0]);

      assert_link_deserializer_inv_slow_queue_ages_consistent: assert (
        cycles_since_enqueue == '1 ? clk_edges_since_enqueue >= 7'd31 :
          clk_edges_since_enqueue == 7'(cycles_since_enqueue));

      assert_link_deserializer_inv_slow_queue_next_age_bounded: assert (
         next_packet_wait_cycles == '0 || next_packet_wait_cycles <=
           6'(cycles_since_enqueue) && cycles_since_enqueue < 5'd6);
`else
      assert_link_deserializer_inv_crossing_stall_bounded: assert (
        stall_cycles <= 3'(MAX_STALL_CYCLES));

      // Queue is empty, or holds one packet that is about to leave
      assert_link_deserializer_inv_crossing_steps_in_order: assert (
        !queue_has_word ?
          write_gray_q == write_gray && write_gray_q2 == write_gray &&
            write_gray_sync_2 == write_gray &&
                write_gray_sync_1 == write_gray &&
            write_gray_sync_0 == write_gray && !queue_output_valid &&
                stall_cycles == '0 &&
            enqueue_toggle == enqueue_toggle_q :
              queue_entry_count == 2'd1 && captures_since_reset == 6'h3f &&
                strobe_idle_covers_crossing && write_gray_crosses_in_order &&
                    queue_output_on_time);

      assert_link_deserializer_inv_crossing_output_matches_entry: assert (
        !(queue_has_word && queue_output_valid) ||
          {rx_out_packet, rx_bits} == queue_output_entry[128:0] &&
            (!rx_invalid || flush || queue_output_entry[130:129] != '0));

      // Nothing is read from the queue within a word, so the read pointer is
      // back within four captures. The queue then has space by the 41st.
      assert_link_deserializer_inv_crossing_read_pointer_returned: assert (
        !(word_start_seen && rx_en) ||
          ((captured_bit_count < 7'd1 || read_gray_q == read_gray) &&
            (captured_bit_count < 7'd2 || read_gray_q2 == read_gray) &&
              (captured_bit_count < 7'd2 || read_gray_sync_2 == read_gray) &&
              (captured_bit_count < 7'd3 || read_gray_sync_1 == read_gray) &&
              (captured_bit_count < 7'd4 || read_gray_sync_0 == read_gray)));

      assert_link_deserializer_inv_crossing_queue_has_room: assert (
        !(word_start_seen && rx_en && captured_bit_count >= 7'd41) ||
            des.rxQueue.io_enq_ready);

      // End of a word finds space, at every time step and not only at a clk
      // edge
      assert_link_deserializer_inv_crossing_ready_before_word_end: assert (
         !(word_start_seen && rx_en && captured_bit_count >= 7'd48) ||
           (!queue_has_word && des.rxQueue.source.ready_reg));

      assert_link_deserializer_inv_crossing_tracked_word_offered: assert (
         !(packet_completes && rx_clk) ||
             (queue_word_accepted && enqueue_matches_packet));

      // The one in the queue is the last one the remote sent, and it is pending
      // until it is offered
      assert_link_deserializer_inv_crossing_entry_is_tracked_word: assert (
         !queue_has_word ||
           queue_output_entry[130:128] == {2'b00, last_sent_is_packet} &&
             payload_matches(last_sent_is_packet, queue_output_entry[127:0],
                 last_sent_bits));

      assert_link_deserializer_inv_crossing_pending_while_in_queue: assert (
        packet_pending == (queue_has_word && !offer_is_stalled));

      assert_link_deserializer_inv_crossing_stall_matches_port: assert (
         offer_is_stalled == (stall_cycles != '0) &&
           (!offer_is_stalled || queue_has_word && queue_output_valid));

      assert_link_deserializer_inv_crossing_ages_consistent: assert (
        packet_pending ? packet_pending_cycles <=
          6'(cycles_since_enqueue) : packet_pending_cycles == '0);

      // They take four or five edges to leave, so their spacing there matches
      // within one cycle
      assert_link_deserializer_inv_crossing_min_output_spacing: assert (
        (!packet_pending ||
            enqueue_distance >= 7'd82) && u_out.cycles_since_packet <=
          7'(MIN_PACKET_SPACING_CYCLES) &&
            (cycles_since_enqueue == '1 ? clk_edges_since_enqueue >= 7'd31 :
              clk_edges_since_enqueue == 7'(cycles_since_enqueue)) &&
                (u_out.cycles_since_packet == 7'(MIN_PACKET_SPACING_CYCLES) ||
                  8'(u_out.cycles_since_packet) + 8'd5 >=
                    (packet_pending ?
                        8'(enqueue_distance) + 8'(cycles_since_enqueue) :
                      8'(clk_edges_since_enqueue))));

      // One that waits is still in its entry
      assert_link_deserializer_inv_crossing_stalled_packet_stable: assert (
        !offer_is_stalled || output_bits_q == queue_output_entry[128:0]);
`endif
    end

  // Fixed walks of the remote, which only prove.tcl uses
  wire walk_strobe, walk_data, walk_packet_mode, walk_remote_stops,
      walk_remote_restarts;
  sideband_link_walk_model u_walk (
    .rx_clk, .rst, .rx_en, .rx_en_in, .walk(),
    .next_strobe(walk_strobe), .next_data(walk_data),
    .packet_mode_next(walk_packet_mode),
    .remote_stops_in_word(walk_remote_stops),
    .remote_restarts(walk_remote_restarts));

endmodule

bind SidebandLinkDeserializerView sideband_link_deserializer_packet_fv
  u_fv (.packet_mode_next(), .remote_stops_in_word(), .remote_restarts(), .*);
