// Checks when the link's sideband node reports that everything is sent. The
// Track pattern begins on this report, so the report must not be given while a
// packet is pending or on the wire, and it has to be given once all have left.
// Also checks the report for each word of the Physical Layer.

module sideband_link_node_fv
  import sideband_packet_pkg::*;
#(
  parameter int PENDING_COUNT_WIDTH = 4
) (
  input logic clk,
  input logic rst,

  // High in PACKET mode, low in RAW mode
  input logic packet_mode,
  input logic freeze,
  input logic in_ready,
  input logic in_valid,
  input packet_t in_bits,

  // High in the first half of each UI that carries a bit
  input logic clock_pulse,
  input logic out_d0,
  input logic all_sent,
  input logic idle,

  // Word of our Physical Layer has just left
  input logic phy_word_sent,

  // Flush of all register accesses inside
  input logic flush_requested
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int MIN_LOW_UI = 32;
  localparam int LOW_COUNT_WIDTH = $clog2(MIN_LOW_UI + 4);
  localparam int BIT_INDEX_WIDTH = $clog2(SERIAL_BITS);

  wire packet_accepted = in_valid && in_ready;

  /////////////////////
  // Pending packets //
  /////////////////////
  // Bits of this serial packet that have left, 0 again after the last one
  logic [BIT_INDEX_WIDTH-1:0] bit_index;
  wire last_bit = clock_pulse && bit_index == '1;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) bit_index <= '0;
    else bit_index <= bit_index + BIT_INDEX_WIDTH'(clock_pulse);
  end

  // Serial packets that were accepted and whose last bit has not left. A packet
  // with data counts as two, and a RAW word as one, whatever its bits are.
  wire offered_has_data = packet_mode && has_data(opcode(in_bits));
  logic [PENDING_COUNT_WIDTH-1:0] serial_packets_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      serial_packets_pending <= '0;
    end else begin
      serial_packets_pending <= serial_packets_pending + PENDING_COUNT_WIDTH'(packet_accepted) +
        PENDING_COUNT_WIDTH'(packet_accepted && offered_has_data) - PENDING_COUNT_WIDTH'(last_bit);
    end
  end

  // At least one of them has not started
  wire packet_is_waiting = serial_packets_pending > PENDING_COUNT_WIDTH'(bit_index != '0);

  // Mode rises once after a reset. No word of RAW mode is pending then
  // except the one on the wire, as the training pattern would be decoded as a
  // packet.
  assume_link_node_packet_mode_stays_on: assume property (packet_mode |=> packet_mode);

  assume_link_node_packet_mode_only_without_waiting_words: assume property (
      packet_is_waiting && !packet_mode |=> !packet_mode
  );

  assume_link_node_opcode_supported: assume property (
      in_valid && packet_mode |-> is_known_opcode(opcode(in_bits))
  );

  // Count is only valid if it never wraps
  assert_link_node_pending_count_no_overflow: assert property (
      serial_packets_pending <= PENDING_COUNT_WIDTH'('1) - PENDING_COUNT_WIDTH'(3)
  );

  assert_link_node_no_unrequested_packet: assert property (
      clock_pulse |-> serial_packets_pending != '0 || packet_accepted
  );

  //////////
  // Idle //
  //////////
  assert_link_node_not_idle_while_pending: assert property (serial_packets_pending != '0 |-> !idle);

  assert_link_node_no_clock_while_idle: assert property (idle && !packet_accepted |-> !clock_pulse);

  assert_link_node_idle_held_until_next_word: assert property (
      idle && !packet_accepted |=> idle || packet_accepted
  );
  logic [LOW_COUNT_WIDTH-1:0] cycles_since_last_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_last_pending <= '1;
    else if (packet_accepted || serial_packets_pending != '0) begin
      cycles_since_last_pending <= '0;
    end else begin
      cycles_since_last_pending <=
        cycles_since_last_pending + LOW_COUNT_WIDTH'(cycles_since_last_pending != '1);
    end
  end

  assert_link_node_idle_after_min_low_time: assert property (
      cycles_since_last_pending >= LOW_COUNT_WIDTH'(MIN_LOW_UI) && serial_packets_pending == '0 &&
        !packet_accepted |-> idle
  );

  // Each serial packet ends whatever follows it, so no word is stuck
  assert_link_node_pending_packet_ends: assert property (
      serial_packets_pending != '0 |-> s_eventually last_bit
  );

  assert_link_node_idle_after_last_packet: assert property (
      serial_packets_pending != '0 |-> s_eventually (idle || packet_accepted)
  );

  assert_link_node_all_sent_when_idle_and_frozen: assert property (all_sent == (idle && freeze));

  assert_link_node_not_ready_when_frozen: assert property (freeze |-> !in_ready);

  /////////////////////////////
  // Order of accepted words //
  /////////////////////////////
  typedef enum logic [1:0] {
    KIND_NONE, KIND_RAW, KIND_HEADER, KIND_DATA
  } word_kind_e;
  word_kind_e last_word_kind;
  logic accepted_back_to_back, accepted_in_low_time;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      last_word_kind <= KIND_NONE;
      accepted_back_to_back <= 1'b0;
      accepted_in_low_time <= 1'b0;
    end else if (packet_accepted) begin
      last_word_kind <= !packet_mode ? KIND_RAW : offered_has_data ? KIND_DATA : KIND_HEADER;
      accepted_back_to_back <= serial_packets_pending != '0;
      accepted_in_low_time <= serial_packets_pending == '0 && !idle;
    end
  end

  cover_link_node_idle_after_raw_word: cover property (
      !idle ##1 idle && last_word_kind == KIND_RAW && !packet_mode && !accepted_back_to_back
  );

  cover_link_node_idle_after_packet_without_data: cover property (
      !idle ##1 idle && last_word_kind == KIND_HEADER && !accepted_back_to_back
  );

  cover_link_node_idle_after_packet_with_data: cover property (
      !idle ##1 idle && last_word_kind == KIND_DATA && !accepted_back_to_back
  );

  cover_link_node_idle_after_back_to_back_raw_words: cover property (
      !idle ##1 idle && last_word_kind == KIND_RAW && !packet_mode && accepted_back_to_back
  );

  cover_link_node_idle_after_back_to_back_packets: cover property (
      !idle ##1 idle && last_word_kind == KIND_DATA && accepted_back_to_back
  );

  cover_link_node_idle_after_word_accepted_in_low_time: cover property (
      !idle ##1 idle && accepted_in_low_time
  );

  cover_link_node_mode_change_during_raw_word: cover property (
      serial_packets_pending != '0 && !packet_mode ##1 serial_packets_pending != '0 && packet_mode
  );

  cover_link_node_all_sent_after_freeze: cover property (
      freeze && serial_packets_pending != '0 ##[1:$] all_sent
  );

  ////////////////////////////////
  // Physical Layer word report //
  ////////////////////////////////
  // RDI enters Active only after the answer to the remote has left, so the
  // Physical Layer needs a pulse for each word of its own. The srcid names the
  // sender of a packet, and in RAW mode every word is the Physical Layer's.
  wire offered_is_from_phy = packet_accepted && (!packet_mode || srcid(in_bits) == ID_PHY);

  // For each pending serial packet, whether a word of the Physical Layer ends
  // with it. Bit 0 is the next one to leave.
  logic [2**PENDING_COUNT_WIDTH-1:0] packet_ends_phy_word, packet_ends_phy_word_next;
  wire [PENDING_COUNT_WIDTH-1:0] accepted_position =
    serial_packets_pending - PENDING_COUNT_WIDTH'(last_bit);
  always_comb begin
    packet_ends_phy_word_next = packet_ends_phy_word >> last_bit;
    if (packet_accepted) begin
      packet_ends_phy_word_next[accepted_position] = offered_is_from_phy && !offered_has_data;
      if (offered_has_data) begin
        packet_ends_phy_word_next[accepted_position + 1'b1] = offered_is_from_phy;
      end
    end
  end
  logic phy_word_end_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      packet_ends_phy_word <= '0;
      phy_word_end_q <= 1'b0;
    end else begin
      packet_ends_phy_word <= packet_ends_phy_word_next;
      phy_word_end_q <= last_bit && packet_ends_phy_word[0];
    end
  end

  assert_link_node_phy_sent_pulse_after_last_bit: assert property (phy_word_sent == phy_word_end_q);

  // Pulse occurs regardless of what is accepted after the word
  logic [PENDING_COUNT_WIDTH-1:0] phy_words_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      phy_words_pending <= '0;
    end else begin
      phy_words_pending <=
        phy_words_pending + PENDING_COUNT_WIDTH'(offered_is_from_phy) -
          PENDING_COUNT_WIDTH'(phy_word_sent);
    end
  end

  assert_link_node_phy_sent_pulse_has_pending_word: assert property (
      phy_words_pending <= serial_packets_pending + PENDING_COUNT_WIDTH'(phy_word_end_q) &&
        (!phy_word_sent || phy_words_pending != '0)
  );

  assert_link_node_phy_word_count_matches_pending: assert property (
      phy_words_pending == PENDING_COUNT_WIDTH'($countones(packet_ends_phy_word)) +
        PENDING_COUNT_WIDTH'(phy_word_end_q) &&
          (packet_ends_phy_word >> serial_packets_pending) == '0
  );

  assert_link_node_phy_sent_pulse_for_each_word: assert property (
      phy_words_pending != '0 |-> s_eventually phy_word_sent
  );

  cover_link_node_phy_raw_word_sent: cover property (phy_word_sent && !packet_mode);

  cover_link_node_phy_raw_word_sent_after_mode_change: cover property (
      serial_packets_pending != '0 && !packet_mode ##1 packet_mode ##[1:$] phy_word_sent &&
        last_word_kind == KIND_RAW
  );

  cover_link_node_phy_packet_without_data_sent: cover property (
      phy_word_sent && last_word_kind == KIND_HEADER && !accepted_back_to_back
  );

  cover_link_node_phy_packet_with_data_sent: cover property (
      phy_word_sent && last_word_kind == KIND_DATA && !accepted_back_to_back
  );

  // Word follows a packet of the Adapter, precedes one, or is alone
  cover_link_node_phy_word_sent_after_adapter_packet: cover property (
      last_bit && !packet_ends_phy_word[0] && phy_words_pending != '0 &&
        serial_packets_pending == 4'd2 ##[1:$] phy_word_sent
  );

  cover_link_node_phy_word_sent_before_adapter_packet: cover property (
      phy_word_sent && serial_packets_pending != '0 && phy_words_pending == 4'd1
  );

  cover_link_node_no_pulse_for_adapter_packet: cover property (
      last_bit && serial_packets_pending == 4'd1 && !packet_ends_phy_word[0] ##1 !phy_word_sent
  );

  cover_link_node_phy_word_sent_before_phy_word: cover property (
      phy_words_pending == 4'd2 && phy_word_sent
  );

  // Node never flushes its deserializer, so the flush state inside is
  // constant on the chip
  assert_link_node_no_flush_requested: assert property (
      disable iff (1'b0) !flush_requested
  );

endmodule

bind SidebandLinkNode sideband_link_node_fv u_fv (
  .clk(clock), .rst(reset), .packet_mode(io_ctrl_txMode),
  .freeze(io_ctrl_freezeAcceptingPackets), .in_ready(io_txIn_ready),
  .in_valid(io_txIn_valid), .in_bits(io_txIn_bits), .clock_pulse(io_txOut_fwClockD0),
  .out_d0(io_txOut_d0), .all_sent(io_ctrl_allPacketsSent),
  .idle(io_ctrl_txIdle), .phy_word_sent(io_ctrl_phyTxLeft),
  .flush_requested(io_flushRegAccess));
