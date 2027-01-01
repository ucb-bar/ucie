// Checks the Physical Layer's sideband between RDI, the training logic and the
// link. The serializer and the deserializer are cut out, so the link is
// observed where whole packets enter and leave them.

module logphy_sideband_channel_fv
  import verif_cfg_pkg::*, sideband_packet_pkg::*;
#(
  // Register requests a side may have open with the remote
  parameter int MAX_REMOTE_REQUESTS = 4,

  // Number of messages for the Adapter that fit inside the channel
  parameter int MAX_ADAPTER_MESSAGES = CREDITS,

  // Minimum time for which the remote stays unreachable. The real time is far
  // longer.
  parameter int MIN_UNREACHABLE_CYCLES = 2 * CREDITS + 8,

  // Cycles in which a message that is arriving may still miss the drop
  parameter int MAX_DROP_DELAY_CYCLES = 8
) (
  input logic clk,
  input logic rst,
  input logic linkReset,
  input logic urRegAccess,
  input logic rdi_in_valid,
  input logic [NC_W-1:0] rdi_in_bits,
  input logic rdi_out_valid,
  input logic [NC_W-1:0] rdi_out_bits,
  input logic rdi_txCreditReturn,
  input logic rdi_rxCreditReturn,
  input logic rdi_activity,
  input logic rdi_txHold,
  input logic layer_in_ready,
  input logic layer_in_valid,
  input logic [MSG_W-1:0] layer_in_bits,
  input logic layer_out_ready,
  input logic layer_out_valid,
  input logic [MSG_W-1:0] layer_out_bits_data,
  input logic layer_out_bits_isRaw,
  input logic layer_status_sbParityErr,
  input logic layer_status_sbParityErrEvent,
  input logic layer_status_rxPriorityQueuesFull,
  input logic layer_status_packetLost,
  input logic layer_status_invalidRouteUpper,
  input logic layer_status_invalidRouteCurr,
  input logic layer_status_invalidRouteLower,
  input logic layer_txLeft,
  input logic link_in_bits,
  input logic link_in_fwClock,
  input logic link_out_clk,
  input logic link_out_d0,
  input logic link_out_d1,
  input logic link_out_fwClockD0,
  input logic link_out_fwClockD1,
  input logic link_ctrl_txMode,
  input logic link_ctrl_rxMode,
  input logic link_ctrl_freezeAcceptingPackets,
  input logic link_ctrl_allPacketsSent,
  input logic link_ctrl_txIdle,

  // Pins of the two blocks cut out
  input logic serializer_mode,
  input logic serializer_ready,
  input logic serializer_valid,
  input packet_t serializer_bits,
  input logic serializer_sending,
  input logic deserializer_ready,
  input logic deserializer_valid,
  input packet_t deserializer_bits,
  input logic deserializer_invalid,
  input logic deserializer_packet_mode,
  input logic deserializer_control_parity_error,
  input logic [3:0] serializer_link_pins,
  input logic [1:0] deserializer_link_pins,
  input logic deserializer_mode,
  input logic deserializer_packet_lost,

  // Idle flag of the link's node, which has a target of its own
  input logic link_node_idle,
  input logic serializer_reset,
  input logic deserializer_reset,
  input logic start_tracking_lp_message,
  input logic start_tracking_pl_message,
  input logic start_tracking_pl_stall,
  input logic start_tracking_ltsm_tx,
  input logic start_tracking_ltsm_rx,
  input logic [4:0] tracked_local_tag,
  input logic [4:0] tracked_remote_tag,
  input logic request_abandoned,
  input logic adapter_keeps_credits,
  input logic remote_exceeds_request_limit,

  // Packets arrive no closer together than the link can bring them. When off,
  // they may arrive much closer together, which is harder for the channel and
  // keeps the covers short.
  input logic link_spacing_enforced,

  // Adapter's clocks may take arbitrarily long to start
  input logic tx_hold_unbounded,

  // Remote has no more requests open than leave a credit for its messages
  input logic remote_requests_limited,

  // Remote sends nothing more for the tracked request once it has reported
  // that it isn't ready. So what holds for an answer holds for a Stall too.
  input logic stall_ends_response,

  // Our Adapter begins no register request once RDI has gone down
  input logic requests_stop_with_rdi,

  // State of RDI, which the channel doesn't observe
  input logic [3:0] rdi_sts,

  // Link or its training is present, as pl_inband_pres and pl_phyinrecenter
  // indicate
  input logic link_present,

  // RAW mode lasts long enough to empty the channel. When off, it may end soon,
  // which keeps the covers short.
  input logic raw_mode_lasts,

  // Returned credit belongs to a message. This net stays free, with nothing
  // assumed of it alone. The Adapter proves its rules for one assignment of its
  // own, and a free net includes that one among all others.
  // message_credit_props and answer_credit_props both take this net, so they
  // never see two assignments.
  input logic credit_for_message,

  // Messages of our Adapter and of our training logic pause occasionally
  input logic traffic_pauses_enabled,

  // Remote sends its register requests one at a time
  input logic remote_sends_one_request,

  // Next message for the training logic answers the message that it hands
  // over now
  input logic next_ltsm_message_is_response,

  // Adapter sends requests to this die's own Physical Layer only
  // occasionally
  input logic loopback_requests_limited
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int COUNT_WIDTH = $clog2(CREDITS) + 3;

  // Includes requests to a management spoke
  function automatic logic is_any_request(opcode_t op);
    return is_request(op) || is_dms(op);
  endfunction

  // Possible senders of a message or a completion that goes from die to die
  function automatic logic has_defined_source(packet_t p);
    return srcid(p) inside {ID_ADAPTER, ID_PHY, ID_MANAGEMENT};
  endfunction

  // "Completer must send a Stall once every 4ms if it is not ready to respond",
  // so the request stays open
  function automatic logic is_stall_completion(packet_t p);
    return is_completion(opcode(p)) && status(p) == STATUS_STALL;
  endfunction

  ////////////////////////////
  // RDI cfg bus directions //
  ////////////////////////////
  logic pl_cfg_first_phase, pl_cfg_last_phase, pl_cfg_packet_open,
      lp_cfg_first_phase,
    lp_cfg_last_phase, lp_cfg_packet_open;
  opcode_t pl_cfg_opcode, lp_cfg_opcode;
  packet_t pl_cfg_packet, lp_cfg_packet;
  logic [$clog2(CREDITS + 1):0] pl_cfg_credits_available,
      lp_cfg_credits_available;
  sideband_bus_props #(.SENDER_IS_DUT(1'b1), .WIDTH(NC_W), .CREDITS(CREDITS))
    u_pl_cfg_bus (
      .clk, .rst, .valid(rdi_out_valid), .bits(rdi_out_bits),
      .credit_return(rdi_txCreditReturn), .first(pl_cfg_first_phase),
          .last(pl_cfg_last_phase),
      .packet(pl_cfg_packet), .opcode(pl_cfg_opcode),
          .inside_packet(pl_cfg_packet_open),
      .credits(pl_cfg_credits_available));
  sideband_bus_props #(.SENDER_IS_DUT(1'b0), .WIDTH(NC_W), .CREDITS(CREDITS))
    u_lp_cfg_bus (
      .clk, .rst, .valid(rdi_in_valid), .bits(rdi_in_bits),
      .credit_return(rdi_rxCreditReturn), .first(lp_cfg_first_phase),
      .last(lp_cfg_last_phase), .packet(lp_cfg_packet), .opcode(lp_cfg_opcode),
      .inside_packet(lp_cfg_packet_open), .credits(lp_cfg_credits_available));
  wire lp_cfg_good_packet = lp_cfg_last_phase && parity_good(lp_cfg_packet);

  // Wrong CP is detected as soon as the header has arrived, and a wrong DP at
  // the end
  wire lp_cfg_bad_control_parity = rdi_in_valid &&
    u_lp_cfg_bus.phase == $bits(u_lp_cfg_bus.phase)'(SERIAL_BITS / NC_W - 1) &&
    lp_cfg_packet[CP_BIT] != control_parity(lp_cfg_packet);
  wire lp_cfg_bad_parity =
    lp_cfg_bad_control_parity ||
      lp_cfg_last_phase && !parity_good(lp_cfg_packet) &&
        lp_cfg_packet[CP_BIT] == control_parity(lp_cfg_packet);

  // Request may be for this die's own registers. The other ids of this die
  // are reserved, and so is any of them on a message or a completion. Those two
  // also name who sent them.
  wire lp_cfg_remote_packet = lp_cfg_good_packet &&
      dstid(lp_cfg_packet) >= ID_REMOTE_REQUEST &&
    (is_any_request(lp_cfg_opcode) || has_defined_source(lp_cfg_packet));
  wire lp_cfg_loopback_request = lp_cfg_good_packet &&
      is_any_request(lp_cfg_opcode) &&
    dstid(lp_cfg_packet) == ID_PHY;
  wire lp_cfg_reserved_packet =
    lp_cfg_good_packet && !lp_cfg_remote_packet && !lp_cfg_loopback_request;
  wire lp_cfg_message = lp_cfg_remote_packet && is_message(lp_cfg_opcode);
  wire lp_cfg_remote_request = lp_cfg_remote_packet &&
      is_any_request(lp_cfg_opcode);
  wire lp_cfg_completion = lp_cfg_remote_packet && is_completion(lp_cfg_opcode);
  wire pl_cfg_message = pl_cfg_last_phase && is_message(pl_cfg_opcode);
  wire pl_cfg_request = pl_cfg_last_phase && is_any_request(pl_cfg_opcode);
  wire pl_cfg_completion = pl_cfg_last_phase && is_completion(pl_cfg_opcode);

  // Request to a management spoke never goes to the remote die
  assume_sideband_channel_no_management_request_to_remote: assume property (
      lp_cfg_remote_request |-> !is_dms(lp_cfg_opcode)
  );

  // Helpers on the position of each waiting packet don't handle the
  // reserved ids. So reserved ids are free only in the target with the rules on
  // them.
`ifndef RESERVED_IDS
  assume_sideband_channel_no_reserved_packet_from_adapter: assume property (
      !lp_cfg_reserved_packet
  );
`endif

  // On the RDI the srcid of the Physical Layer is a reserved one, and our
  // Adapter gives every packet its own
  assume_sideband_channel_adapter_uses_its_own_source: assume property (
      lp_cfg_remote_packet |-> srcid(lp_cfg_packet) != ID_PHY
  );

  // Its messages and completions are for the remote's Adapter
  assume_sideband_channel_messages_target_remote_adapter: assume property (
      lp_cfg_message || lp_cfg_completion |->
        dstid(lp_cfg_packet) == ID_REMOTE_ADAPTER
  );

  ////////////////////
  // Adapter clocks //
  ////////////////////
  // The clocks stay on while the channel indicates that it needs them, and they
  // start
  assume_sideband_channel_tx_hold_stays_low_while_active: assume property (
      !rdi_txHold && rdi_activity |=> !rdi_txHold
  );

  // Adapter acknowledges the clock request within a few cycles, so the hold
  // is far shorter than a packet on the link. This keeps packets from the link
  // from accumulating here, as nothing can stop the remote. With
  // tx_hold_unbounded on there is no bound, and only the rules that need a
  // bound exclude that case.
  localparam int MAX_TX_HOLD_CYCLES = 8;
  logic [$clog2(MAX_TX_HOLD_CYCLES + 1)-1:0] tx_hold_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) tx_hold_cycles <= '0;
    else if (!rdi_txHold || !rdi_activity) tx_hold_cycles <= '0;
    else if (tx_hold_cycles != $bits(tx_hold_cycles)'(MAX_TX_HOLD_CYCLES)) begin
      tx_hold_cycles <= tx_hold_cycles + 1'b1;
    end
  end

  assume_sideband_channel_tx_hold_bounded: assume property (
      !tx_hold_unbounded && rdi_txHold && rdi_activity |->
        tx_hold_cycles != $bits(tx_hold_cycles)'(MAX_TX_HOLD_CYCLES)
  );

  assert_sideband_channel_phases_only_with_rdi_clock: assert property (
      rdi_out_valid |-> !rdi_txHold
  );

  assert_sideband_channel_pl_cfg_changes_only_with_rdi_clock: assert property (
      disable iff (rst || $past(rst))
      !$stable({rdi_out_valid, rdi_out_bits}) |-> !rdi_txHold
  );

  assert_sideband_channel_credits_only_with_rdi_clock: assert property (
      rdi_rxCreditReturn |-> !rdi_txHold
  );

  cover_sideband_channel_packet_sent_after_tx_hold: cover property (
      rdi_txHold && rdi_activity ##[1:$] pl_cfg_first_phase
  );

  //////////////////////////////
  // Training logic interface //
  //////////////////////////////
  wire ltsm_tx_accepted = layer_in_valid && layer_in_ready;
  wire ltsm_rx_accepted = layer_out_valid && layer_out_ready;
  wire serializer_accepted = serializer_valid && serializer_ready;
  wire serializer_has_pattern = serializer_bits[SERIAL_BITS-1:0] ==
      SBINIT_PATTERN;

  // Offer may be withdrawn or change until it is taken, so nothing is
  // assumed about a word that waits. A word that is taken is a message for the
  // remote's Physical Layer, or the SBINIT pattern in RAW mode, where no
  // message has data.
  phy_message_props #(.SENDER_IS_DUT(1'b0)) u_ltsm_message (
    .clk, .rst, .packet_mode(link_ctrl_txMode), .valid(ltsm_tx_accepted),
    .word(layer_in_bits));

  // Nothing new is offered while the sideband is frozen
  assume_sideband_channel_no_new_ltsm_word_when_frozen: assume property (
      link_ctrl_freezeAcceptingPackets && (!layer_in_valid ||
          ltsm_tx_accepted) |=>
        !layer_in_valid
  );

  // RAW mode lasts from RESET to the end of SBINIT, and for that time the
  // remote is unreachable
  assume_sideband_channel_remote_unreachable_in_raw_mode: assume property (
      urRegAccess == !link_ctrl_txMode
  );

  // No Adapter packet starts on the link then, nor during a freeze
  wire adapter_tx_blocked = link_ctrl_freezeAcceptingPackets ||
      !link_ctrl_txMode;
  wire adapter_tx_allowed = !adapter_tx_blocked && !urRegAccess;
  localparam packet_t SBINIT_PATTERN_WORD = PACKET_BITS'(SBINIT_PATTERN);
  logic [COUNT_WIDTH-1:0] pattern_words_pending, ltsm_tx_words_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      pattern_words_pending <= '0;
    end else begin
      pattern_words_pending <= pattern_words_pending +
        COUNT_WIDTH'(ltsm_tx_accepted && layer_in_bits == SBINIT_PATTERN_WORD) -
        COUNT_WIDTH'(serializer_accepted && serializer_has_pattern);
    end
  end

  // Last words before PACKET mode are messages, as many as may wait here.
  // So every pattern word has been sent by then.
  phy_pattern_end_props #(.SENDER_IS_DUT(1'b0)) u_pattern_exit (
    .clk, .rst, .packet_mode(link_ctrl_txMode), .taken(ltsm_tx_accepted),
    .word(layer_in_bits));

  assert_sideband_channel_ltsm_words_at_mode_change_bounded: assert property (
      ltsm_tx_words_pending <= COUNT_WIDTH'(u_pattern_exit.MAX_WORDS_HELD)
  );

  cover_sideband_channel_max_ltsm_words_held: cover property (
      ltsm_tx_words_pending == COUNT_WIDTH'(u_pattern_exit.MAX_WORDS_HELD)
  );

  assert_sideband_channel_no_pattern_word_in_packet_mode: assert property (
      link_ctrl_txMode |-> pattern_words_pending == '0
  );

  cover_sideband_channel_packet_mode_after_pattern_words: cover property (
      pattern_words_pending != '0 ##[1:$] !link_ctrl_txMode ##1 link_ctrl_txMode
  );
  logic all_packets_sent_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) all_packets_sent_q <= 1'b0;
    else all_packets_sent_q <= link_ctrl_allPacketsSent;
  end

  // Training logic enters RESET only once all is sent, and has nothing to
  // send there
  assume_sideband_channel_link_reset_only_when_idle: assume property (
      linkReset |-> !layer_in_valid && !link_ctrl_txMode &&
        link_ctrl_freezeAcceptingPackets && urRegAccess
  );

  assume_sideband_channel_link_reset_after_all_packets_sent: assume property (
      !linkReset ##1 linkReset |-> all_packets_sent_q
  );

  // RAW mode begins with linkReset, which lasts one cycle. The other direction
  // follows a cycle later, so with linkReset it still reports PACKET.
  logic tx_packet_mode_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) tx_packet_mode_q <= 1'b0;
    else tx_packet_mode_q <= link_ctrl_txMode;
  end

  assume_sideband_channel_raw_mode_starts_with_link_reset: assume property (
      tx_packet_mode_q && !link_ctrl_txMode |-> linkReset
  );

  assume_sideband_channel_link_reset_lasts_one_cycle: assume property (
    linkReset |=> !linkReset);

  assume_sideband_channel_rx_mode_follows_tx_mode: assume property (
      link_ctrl_rxMode == tx_packet_mode_q
  );
  phy_taken_props #(.RECEIVER_IS_DUT(1'b0)) u_ltsm_rx_handshake (
    .clk, .rst, .valid(layer_out_valid), .ready(layer_out_ready));

  // Remote becomes unreachable only in RESET, once all is sent, and stays
  // so for long
  assume_sideband_channel_unreachable_only_after_all_sent: assume property (
      !urRegAccess ##1 urRegAccess |->
        all_packets_sent_q && link_ctrl_freezeAcceptingPackets
  );

  // Cycles for which the remote has been unreachable, still held in the cycle
  // after. It counts beyond the time in which the queue of messages empties.
  localparam int MESSAGE_DRAIN_CYCLES = 2 * CREDITS + 3;
  localparam int MAX_UNREACHABLE_COUNT =
      MIN_UNREACHABLE_CYCLES > MESSAGE_DRAIN_CYCLES ?
    MIN_UNREACHABLE_CYCLES : MESSAGE_DRAIN_CYCLES;
  logic [$clog2(MAX_UNREACHABLE_COUNT):0] cycles_unreachable;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_unreachable <= '0;
    else if (!urRegAccess) cycles_unreachable <= '0;
    else if (cycles_unreachable != '1) begin
      cycles_unreachable <= cycles_unreachable + 1'b1;
    end
  end

  assume_sideband_channel_min_unreachable_time: assume property (
      !urRegAccess && cycles_unreachable != '0 |->
        cycles_unreachable >= $bits(cycles_unreachable)'(MIN_UNREACHABLE_CYCLES)
  );

  //////////////////////
  // Serializer input //
  //////////////////////
  wire packet_mode = serializer_mode;
  sideband_link_serializer_props #(.SERIALIZER_IS_DUT(1'b0)) u_serializer_pins (
    .clk, .rst, .packet_mode, .valid(serializer_valid),
    .ready(serializer_ready), .bits(serializer_bits),
    .sending(serializer_sending));
  wire serializer_accepted_ltsm_word = serializer_accepted &&
      (serializer_has_pattern ||
    is_message(opcode(serializer_bits)) &&
    dstid(serializer_bits) == ID_REMOTE_PHY);
  wire serializer_accepted_message = serializer_accepted &&
      !serializer_has_pattern &&
    is_message(opcode(serializer_bits)) &&
    dstid(serializer_bits) != ID_REMOTE_PHY;
  wire serializer_accepted_request = serializer_accepted &&
      !serializer_has_pattern &&
    is_any_request(opcode(serializer_bits));
  wire serializer_accepted_completion = serializer_accepted &&
      !serializer_has_pattern &&
    is_completion(opcode(serializer_bits));

  assert_sideband_channel_link_control_parity_correct: assert property (
      serializer_valid |->
        serializer_bits[CP_BIT] == ^serializer_bits[CP_BIT-1:0]
  );

  assert_sideband_channel_link_data_parity_correct: assert property (
      serializer_valid |-> serializer_bits[DP_BIT] ==
        (has_data(opcode(serializer_bits)) &&
         ^serializer_bits[PACKET_BITS-1:SERIAL_BITS])
  );

  assert_sideband_channel_link_short_data_padded_with_zeros: assert property (
      serializer_valid && has_data_32(opcode(serializer_bits)) |->
        serializer_bits[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0
  );

  assert_sideband_channel_link_packets_target_remote_die: assert property (
      serializer_valid && !serializer_has_pattern |->
        dstid(serializer_bits) >= ID_REMOTE_REQUEST
  );

  // Every pin of the link belongs to the serializer or the deserializer
  assert_sideband_channel_tx_pins_driven_by_serializer: assert property (
      {link_out_clk, link_out_d0, link_out_d1, link_out_fwClockD0} ==
        serializer_link_pins && !link_out_fwClockD1
  );

  assert_sideband_channel_rx_pins_drive_deserializer: assert property (
      deserializer_link_pins == {link_in_bits, link_in_fwClock}
  );

  assert_sideband_channel_deserializer_control_connected: assert property (
      deserializer_mode == link_ctrl_rxMode &&
        layer_status_packetLost == deserializer_packet_lost
  );

  // PACKET mode may start later than requested, as words offered in RAW mode
  // are sent in RAW mode. RAW mode sends no data, so no packet with data may
  // use it.
  assert_sideband_channel_serializer_packet_mode_only_when_asked: assert
      property (
      serializer_mode |-> link_ctrl_txMode
  );

  assert_sideband_channel_serializer_mode_change_delayed_by_word: assert
      property (
      link_ctrl_txMode && !serializer_mode |->
        !serializer_ready || serializer_valid
  );

  assert_sideband_channel_packets_with_data_only_in_packet_mode: assert property
      (
      serializer_valid && !serializer_has_pattern &&
          has_data(opcode(serializer_bits)) |->
        serializer_mode
  );

  cover_sideband_channel_packet_mode_starts_later_than_asked: cover property (
      link_ctrl_txMode && !serializer_mode && serializer_accepted
  );

  // Both restart with the link side, and for no other reason
  assert_sideband_channel_link_blocks_reset_by_link_reset_only: assert property
      (
      disable iff (1'b0)
      serializer_reset == (rst || linkReset) &&
        deserializer_reset == (rst || linkReset)
  );

  // Adapter's packets wait for the end of the pattern
  assert_sideband_channel_only_ltsm_words_in_raw_mode: assert property (
      serializer_accepted && !packet_mode |-> serializer_accepted_ltsm_word
  );

  cover_sideband_channel_raw_word_sent: cover property (
    serializer_accepted && !packet_mode);

  // While the remote is unreachable only the training logic sends, messages
  // included
  assert_sideband_channel_only_ltsm_sends_when_unreachable: assert property (
      urRegAccess && serializer_valid |-> serializer_has_pattern ||
        is_message(opcode(serializer_bits)) &&
      dstid(serializer_bits) == ID_REMOTE_PHY
  );

  cover_sideband_channel_ltsm_message_when_unreachable: cover property (
      urRegAccess && serializer_accepted_ltsm_word && !serializer_has_pattern
  );

  ///////////////////////
  // Idle before RESET //
  ///////////////////////
  // The Track pattern starts once our answer has been sent, and txIdle reports
  // when that is. txIdle is low from the cycle after a word is taken until the
  // serializer has the word. From then on the link's node keeps it low until
  // the last bit, which that target proves, so there is no gap between the two.
  assert_sideband_channel_not_idle_with_ltsm_word_pending: assert property (
      ltsm_tx_words_pending != '0 |-> !link_ctrl_txIdle
  );

  assert_sideband_channel_idle_only_when_link_node_idle: assert property (
      link_ctrl_txIdle |-> link_node_idle
  );

  cover_sideband_channel_idle_again_after_ltsm_word: cover property (
      link_ctrl_txIdle ##[2:4] ltsm_tx_words_pending != '0
          ##[1:16] link_ctrl_txIdle
  );

  // RDI goes to Active only once our answer to the remote has been sent. So the
  // training logic gets a pulse for each word it gave, RAW words included, in
  // the cycle after the last bit, whatever the Adapter has queued before or
  // after it. The serializer's own target proves that sending falls with the
  // last bit.
  logic last_sent_is_ltsm_word, serializer_sending_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {last_sent_is_ltsm_word, serializer_sending_q} <= '0;
    else if (linkReset) begin
      {last_sent_is_ltsm_word, serializer_sending_q} <= '0;
    end else begin
      if (serializer_accepted)
        last_sent_is_ltsm_word <= serializer_accepted_ltsm_word;
      serializer_sending_q <= serializer_sending;
    end
  end

  // Last word that the serializer took was the training logic's, and it has
  // no pulse yet
  wire ltsm_word_leaving = last_sent_is_ltsm_word && (serializer_sending ||
      serializer_sending_q);

  // Words leave in the order they came, so this assigns each word its own
  // pulse
  assert_sideband_channel_tx_left_pulses_with_last_bit: assert property (
      layer_txLeft == (ltsm_word_leaving && !serializer_sending)
  );

  // Words that were taken and have no pulse yet are still inside, at most one
  // in each of the three places
  localparam int MAX_LTSM_TX_WORDS = 3;
  logic [COUNT_WIDTH-1:0] ltsm_tx_words_not_reported;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      ltsm_tx_words_not_reported <= '0;
    end else begin
      ltsm_tx_words_not_reported <=
          ltsm_tx_words_not_reported + COUNT_WIDTH'(ltsm_tx_accepted) -
        COUNT_WIDTH'(layer_txLeft);
    end
  end

  assert_sideband_channel_unreported_ltsm_words_match_pending: assert property (
      ltsm_tx_words_not_reported ==
          ltsm_tx_words_pending + COUNT_WIDTH'(ltsm_word_leaving)
  );

  assert_sideband_channel_tx_left_only_with_ltsm_word_pending: assert property (
      layer_txLeft |-> ltsm_tx_words_not_reported != '0
  );

  assert_sideband_channel_unreported_ltsm_words_bounded: assert property (
      ltsm_tx_words_not_reported <= COUNT_WIDTH'(MAX_LTSM_TX_WORDS)
  );

  assert_sideband_channel_ltsm_word_accepted_only_with_room: assert property (
      ltsm_tx_accepted |->
        ltsm_tx_words_not_reported < COUNT_WIDTH'(MAX_LTSM_TX_WORDS) ||
            layer_txLeft
  );

  // No word is pending once all is sent. RESET begins only then, so it cuts
  // none off.
  assert_sideband_channel_all_sent_means_all_words_reported: assert property (
      link_ctrl_allPacketsSent |-> ltsm_tx_words_not_reported == '0
  );

  assert_sideband_channel_no_unreported_word_at_link_reset: assert property (
      linkReset |-> ltsm_tx_words_not_reported == '0
  );

  // Pulse eventually occurs, whatever is sent after the word. It depends on
  // assume_link_serializer_input_ready_eventually.
  assert_sideband_channel_ltsm_word_eventually_reported: assert property (
      ltsm_tx_words_not_reported != '0 |-> s_eventually layer_txLeft
  );

  cover_sideband_channel_tx_left_with_max_words_pending: cover property (
      ltsm_tx_words_not_reported == COUNT_WIDTH'(MAX_LTSM_TX_WORDS) &&
          layer_txLeft
  );

  cover_sideband_channel_ltsm_word_left_behind_adapter_packet: cover property (
      ltsm_tx_accepted && serializer_sending && !last_sent_is_ltsm_word &&
        ltsm_tx_words_not_reported == '0 ##[1:$] layer_txLeft
  );

  cover_sideband_channel_ltsm_word_left_before_adapter_packet: cover property (
      layer_txLeft && serializer_valid && !serializer_accepted_ltsm_word &&
        ltsm_tx_words_not_reported == 1
  );

  cover_sideband_channel_adapter_packet_left: cover property (
      serializer_sending_q && !serializer_sending && !last_sent_is_ltsm_word
  );

  cover_sideband_channel_raw_word_left: cover property (
    layer_txLeft && !link_ctrl_txMode);

  cover_sideband_channel_word_left_at_packet_mode_start: cover property (
      ltsm_word_leaving && !link_ctrl_txMode
          ##1 link_ctrl_txMode && layer_txLeft
  );

  assert_sideband_channel_all_sent_only_when_frozen: assert property (
      link_ctrl_allPacketsSent |-> link_ctrl_freezeAcceptingPackets
  );

  assert_sideband_channel_all_sent_without_ltsm_word_offered: assert property (
      link_ctrl_allPacketsSent |-> !layer_in_valid
  );

  assert_sideband_channel_all_sent_means_serializer_empty: assert property (
      link_ctrl_allPacketsSent |-> serializer_ready && !serializer_valid
  );

  assert_sideband_channel_all_sent_means_no_ltsm_word_pending: assert property (
      link_ctrl_allPacketsSent |-> ltsm_tx_words_pending == '0
  );

  assert_sideband_channel_serializer_idle_while_frozen: assert property (
      link_ctrl_allPacketsSent ##1 link_ctrl_freezeAcceptingPackets |->
        !serializer_valid
  );

  assert_sideband_channel_all_eventually_sent_when_frozen: assert property (
      link_ctrl_freezeAcceptingPackets |->
        s_eventually (link_ctrl_allPacketsSent ||
                      !link_ctrl_freezeAcceptingPackets)
  );

  /////////////////////////
  // Deserializer output //
  /////////////////////////
  wire deserializer_accepted = deserializer_valid && deserializer_ready &&
    !deserializer_invalid && !linkReset;
  sideband_link_deserializer_props #(.DESERIALIZER_IS_DUT(1'b0))
    u_deserializer_pins (
      .clk, .rst, .clear(linkReset),
      .raw_mode(!deserializer_mode),
      .valid(deserializer_valid), .ready(deserializer_ready),
      .bits(deserializer_bits), .invalid(deserializer_invalid),
      .packet_mode(deserializer_packet_mode),
      .control_parity_error(deserializer_control_parity_error));

  // Packet offered to the Adapter that arrived in PACKET mode. The reset
  // clears it
  logic packet_mode_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) packet_mode_seen <= 1'b0;
    else packet_mode_seen <= !linkReset && (packet_mode_seen ||
        deserializer_mode);
  end

  assume_sideband_channel_packets_only_after_packet_mode: assume property (
      deserializer_valid && deserializer_packet_mode |-> packet_mode_seen
  );
  wire deserializer_parity_good = parity_good(deserializer_bits);

  // Part of a packet that came over the link. The other half may hold
  // anything for a RAW word or a packet without data, so it is not checked
  // where it is delivered to a consumer.
  function automatic packet_t lower_half(packet_t p);
    return packet_t'(p[SERIAL_BITS-1:0]);
  endfunction
  wire packet_t received_link_packet = deserializer_packet_mode ?
    sent_part(deserializer_bits) : lower_half(deserializer_bits);
  wire packet_t ltsm_rx_packet = layer_out_bits_isRaw ?
    lower_half(layer_out_bits_data) : sent_part(layer_out_bits_data);
  wire received_raw_word = deserializer_accepted && !deserializer_packet_mode;
  wire received_good_packet =
    deserializer_accepted && deserializer_packet_mode &&
        deserializer_parity_good;
  wire received_bad_packet =
    deserializer_accepted && deserializer_packet_mode &&
        !deserializer_parity_good;

  // dstid determines where a packet goes. In a request its lower bits are
  // reserved and the Adapter answers every one, also those of a kind that never
  // crosses the link. A completion has only one id, that of the Adapter. A
  // message or a completion with an id that the tables don't define is an error
  // of the remote, and so is a message for the Management Port Gateway, as we
  // never agree to management. The same applies to one from a sender that the
  // tables don't define. A request gets its answer regardless of its sender.
  wire received_message =
    received_good_packet && is_message(opcode(deserializer_bits));
  wire received_source_is_defined = has_defined_source(deserializer_bits);
  wire received_ltsm_message =
    received_message && received_source_is_defined &&
    dstid(deserializer_bits) == ID_REMOTE_PHY;
  wire received_adapter_message =
    received_message && received_source_is_defined &&
    dstid(deserializer_bits) == ID_REMOTE_ADAPTER;
  wire received_management_message =
    received_message && dstid(deserializer_bits) == ID_MANAGEMENT_GATEWAY;
  wire received_request = received_good_packet &&
      is_any_request(opcode(deserializer_bits));
  wire received_completion = received_good_packet &&
    is_completion(opcode(deserializer_bits)) && received_source_is_defined &&
    dstid(deserializer_bits) == ID_REMOTE_ADAPTER;
  wire received_stall = received_completion &&
      is_stall_completion(received_link_packet);
  wire received_unroutable_packet =
    received_message && !received_ltsm_message && !received_adapter_message ||
      received_good_packet && is_completion(opcode(deserializer_bits)) &&
          !received_completion;

  // Packet takes 64 UI on the wire and 32 UI of idle, and one UI is a cycle.
  // A few cycles are subtracted for the two clocks, which don't run at exactly
  // the same rate.
  localparam int MIN_LINK_SPACING_CYCLES = 80;
  logic [$clog2(MIN_LINK_SPACING_CYCLES + 1)-1:0] cycles_since_link_arrival;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_link_arrival <=
          $bits(cycles_since_link_arrival)'(MIN_LINK_SPACING_CYCLES);
    end else if (
        u_deserializer_pins.packet_arrives) cycles_since_link_arrival <= 1'b1;
    else if (cycles_since_link_arrival !=
      $bits(cycles_since_link_arrival)'(MIN_LINK_SPACING_CYCLES)) begin
      cycles_since_link_arrival <= cycles_since_link_arrival + 1'b1;
    end
  end

  assume_sideband_channel_min_link_spacing: assume property (
      link_spacing_enforced && u_deserializer_pins.packet_arrives |->
        cycles_since_link_arrival ==
            $bits(cycles_since_link_arrival)'(MIN_LINK_SPACING_CYCLES)
  );

  // Bits above short data are zero, though the parity can't detect it
  assume_sideband_channel_remote_pads_short_data_with_zeros: assume property (
      deserializer_valid && deserializer_packet_mode &&
          deserializer_parity_good &&
        has_data_32(opcode(deserializer_bits)) |->
        deserializer_bits[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0
  );

  assert_sideband_channel_invalid_packet_accepted_at_once: assert property (
      deserializer_valid && deserializer_invalid |-> deserializer_ready
  );

  // Link can't wait, so each packet is taken before the next can arrive
  assert_sideband_channel_link_blocked_only_when_queues_full: assert property (
      deserializer_valid && !deserializer_ready |->
        layer_status_rxPriorityQueuesFull
  );

  ////////////////////////////////
  // Message delivery and order //
  ////////////////////////////////
  logic [COUNT_WIDTH-1:0] lp_messages_pending, pl_messages_pending,
      ltsm_rx_messages_pending;
  logic [COUNT_WIDTH-1:0] ltsm_rx_raw_words_pending;

  // While the remote is unreachable the Adapter's messages are dropped. One
  // that arrives just as that ends may or may not be dropped.
  logic [MAX_DROP_DELAY_CYCLES-1:0] lp_message_history;
  logic lp_message_drop_unknown_q;
  wire lp_message_drop_unknown = !urRegAccess && lp_message_drop_unknown_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      lp_message_history <= '0;
      lp_message_drop_unknown_q <= 1'b0;
    end else begin
      lp_message_history <= {lp_message_history[MAX_DROP_DELAY_CYCLES-2:0],
          lp_cfg_message};
      if (urRegAccess)
        lp_message_drop_unknown_q <= lp_cfg_message || lp_message_history != '0;
    end
  end
  packet_path_props #(.WIDTH(MSG_W), .PACKET_COUNT_WIDTH(COUNT_WIDTH))
    u_lp_message_path (
      .clk, .rst, .drop(urRegAccess), .unsure(lp_message_drop_unknown),
      .enter(lp_cfg_message), .enter_bits(lp_cfg_packet),
      .leave(serializer_accepted_message),
          .leave_bits(sent_part(serializer_bits)),
      .pick(start_tracking_lp_message), .held(lp_messages_pending),
          .followed());

  cover_sideband_channel_message_dropped_when_unreachable: cover property (
      lp_messages_pending != '0 && !lp_message_drop_unknown ##1 urRegAccess
          ##[1:$]
        !urRegAccess && !lp_message_drop_unknown
            ##[1:$] serializer_accepted_message
  );

  // Reset of the link side may or may not drop what came from the link,
  // depending on whether it had left that side. All of that has arrived once
  // nothing more arrives for a while in which it could. If the link delivers
  // more before that, the status stays unknown until the next such reset.
  localparam int IDLE_CYCLES_TO_SETTLE = 4;
  logic [$clog2(IDLE_CYCLES_TO_SETTLE):0] pl_idle_cycles, ltsm_rx_idle_cycles;
  logic none_received_since_reset;
  logic pl_messages_unknown, ltsm_rx_messages_unknown,
      ltsm_rx_raw_words_unknown;
  wire pl_path_empty = none_received_since_reset && !deserializer_accepted &&
      !rdi_out_valid &&
    pl_idle_cycles == $bits(pl_idle_cycles)'(IDLE_CYCLES_TO_SETTLE);
  wire ltsm_rx_path_empty = none_received_since_reset &&
      !deserializer_accepted &&
    !layer_out_valid &&
    ltsm_rx_idle_cycles == $bits(ltsm_rx_idle_cycles)'(IDLE_CYCLES_TO_SETTLE);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      none_received_since_reset <= 1'b0;
      pl_idle_cycles <= '0;
      ltsm_rx_idle_cycles <= '0;
      pl_messages_unknown <= 1'b0;
      ltsm_rx_messages_unknown <= 1'b0;
      ltsm_rx_raw_words_unknown <= 1'b0;
    end else begin
      none_received_since_reset <= linkReset ||
          none_received_since_reset && !deserializer_accepted;
      if (rdi_out_valid || rdi_txHold || pl_cfg_credits_available == '0 ||
          linkReset) begin
        pl_idle_cycles <= '0;
      end else if (pl_idle_cycles !=
          $bits(pl_idle_cycles)'(IDLE_CYCLES_TO_SETTLE)) begin
        pl_idle_cycles <= pl_idle_cycles + 1'b1;
      end
      if (layer_out_valid || linkReset) ltsm_rx_idle_cycles <= '0;
      else if (ltsm_rx_idle_cycles !=
          $bits(ltsm_rx_idle_cycles)'(IDLE_CYCLES_TO_SETTLE)) begin
        ltsm_rx_idle_cycles <= ltsm_rx_idle_cycles + 1'b1;
      end
      if (linkReset && pl_messages_pending != '0) pl_messages_unknown <= 1'b1;
      else if (pl_path_empty) pl_messages_unknown <= 1'b0;
      if (linkReset && ltsm_rx_messages_pending != '0)
        ltsm_rx_messages_unknown <= 1'b1;
      else if (ltsm_rx_path_empty) ltsm_rx_messages_unknown <= 1'b0;
      if (linkReset && ltsm_rx_raw_words_pending != '0)
        ltsm_rx_raw_words_unknown <= 1'b1;
      else if (ltsm_rx_path_empty) ltsm_rx_raw_words_unknown <= 1'b0;
    end
  end
  packet_path_props #(.WIDTH(MSG_W), .PACKET_COUNT_WIDTH(COUNT_WIDTH))
    u_pl_message_path (
      .clk, .rst, .drop(pl_messages_unknown && pl_path_empty),
      .unsure(pl_messages_unknown),
      .enter(received_adapter_message), .enter_bits(received_link_packet),
      .leave(pl_cfg_message), .leave_bits(pl_cfg_packet),
      .pick(start_tracking_pl_message), .held(pl_messages_pending),
          .followed());

  // Remote may report any number of times that it isn't ready before it
  // answers. Each of those reports is sent to the Adapter unchanged. A Link
  // that goes down may drop them.
  wire pl_cfg_stall = pl_cfg_completion && is_stall_completion(pl_cfg_packet);

  // Space for two queues of completions and the bus, however few credits there
  // are
  localparam int STALL_COUNT_WIDTH = $clog2(CPL_DEPTH) + 2;
  typedef logic [STALL_COUNT_WIDTH-1:0] stall_count_t;
  stall_count_t pl_stalls_pending;
  logic pl_stalls_unknown;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) pl_stalls_unknown <= 1'b0;
    else if (pl_path_empty) pl_stalls_unknown <= 1'b0;
    else if ((linkReset || urRegAccess) && (pl_stalls_pending != '0 ||
        received_stall)) begin
      pl_stalls_unknown <= 1'b1;
    end
  end
  packet_path_props #(.WIDTH(MSG_W),
      .PACKET_COUNT_WIDTH(STALL_COUNT_WIDTH)) u_pl_stall_path (
    .clk, .rst, .drop(pl_stalls_unknown && pl_path_empty),
    .unsure(pl_stalls_unknown),
    .enter(received_stall), .enter_bits(received_link_packet),
    .leave(pl_cfg_stall), .leave_bits(pl_cfg_packet),
    .pick(start_tracking_pl_stall), .held(pl_stalls_pending), .followed());
  packet_path_props #(.WIDTH(MSG_W), .PACKET_COUNT_WIDTH(COUNT_WIDTH))
    u_ltsm_tx_path (
      .clk, .rst, .drop(1'b0), .unsure(1'b0),
      .enter(ltsm_tx_accepted), .enter_bits(as_sent(layer_in_bits)),
      .leave(serializer_accepted_ltsm_word),
          .leave_bits(sent_part(serializer_bits)),
      .pick(start_tracking_ltsm_tx), .held(ltsm_tx_words_pending), .followed());

  // RAW word and a packet may swap order when the mode changes, as no rule
  // specifies which one the training logic has to receive first
  wire ltsm_message_accepted = ltsm_rx_accepted && !layer_out_bits_isRaw;
  packet_path_props #(.WIDTH(MSG_W), .PACKET_COUNT_WIDTH(COUNT_WIDTH))
    u_ltsm_rx_path (
      .clk, .rst, .drop(ltsm_rx_messages_unknown && ltsm_rx_path_empty),
      .unsure(ltsm_rx_messages_unknown), .enter(received_ltsm_message),
      .enter_bits(received_link_packet), .leave(ltsm_message_accepted),
      .leave_bits(ltsm_rx_packet), .pick(start_tracking_ltsm_rx),
      .held(ltsm_rx_messages_pending), .followed());
  packet_path_props #(.WIDTH(MSG_W), .PACKET_COUNT_WIDTH(COUNT_WIDTH),
                     .ONE_AT_A_TIME(1'b1))
    u_ltsm_rx_raw_path (
      .clk, .rst, .drop(ltsm_rx_raw_words_unknown && ltsm_rx_path_empty),
      .unsure(ltsm_rx_raw_words_unknown), .enter(received_raw_word),
      .enter_bits(received_link_packet),
      .leave(ltsm_rx_accepted && layer_out_bits_isRaw),
      .leave_bits(ltsm_rx_packet), .pick(start_tracking_ltsm_rx),
      .held(ltsm_rx_raw_words_pending), .followed());

  // SBINIT ends with a RAW word, and the remote's first packet may follow it
  // after the shortest gap. So the word has to be delivered quickly, otherwise
  // PACKET mode starts too late for that packet. The preceding word has been
  // delivered long before.
  localparam int MAX_RAW_WORD_DELAY_CYCLES = 3;
  wire ltsm_rx_idle = !layer_out_valid &&
    ltsm_rx_idle_cycles == $bits(ltsm_rx_idle_cycles)'(IDLE_CYCLES_TO_SETTLE);
  logic [$clog2(MAX_RAW_WORD_DELAY_CYCLES + 1)-1:0] raw_word_delay_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) raw_word_delay_cycles <= '0;
    else if (linkReset) raw_word_delay_cycles <= '0;
    else if (received_raw_word && !link_ctrl_rxMode && ltsm_rx_idle)
      raw_word_delay_cycles <= 1;
    else if (ltsm_rx_accepted && layer_out_bits_isRaw)
      raw_word_delay_cycles <= '0;
    else if (raw_word_delay_cycles != '0 &&
             raw_word_delay_cycles !=
                 $bits(raw_word_delay_cycles)'(MAX_RAW_WORD_DELAY_CYCLES)) begin
      raw_word_delay_cycles <= raw_word_delay_cycles + 1'b1;
    end
  end

  assert_sideband_channel_raw_word_delivered_in_time: assert property (
      raw_word_delay_cycles ==
          $bits(raw_word_delay_cycles)'(MAX_RAW_WORD_DELAY_CYCLES) |->
        ltsm_rx_accepted && layer_out_bits_isRaw || linkReset
  );

  // Receiver of the link holds a RAW word for a few cycles at most. It
  // relies on the training logic, which accepts what it is offered.
  localparam int MAX_RAW_STALL_CYCLES = 4;
  logic [$clog2(MAX_RAW_STALL_CYCLES + 1)-1:0] raw_stall_cycles;
  wire raw_word_offered = deserializer_valid && !deserializer_packet_mode;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      raw_stall_cycles <= '0;
    end else begin
      raw_stall_cycles <= raw_word_offered && !deserializer_ready ?
        raw_stall_cycles + (raw_stall_cycles !=
            $bits(raw_stall_cycles)'(MAX_RAW_STALL_CYCLES)) : '0;
    end
  end

  assert_sideband_channel_bounded_raw_word_stall: assert property (
      raw_word_offered |-> deserializer_ready ||
        raw_stall_cycles < $bits(raw_stall_cycles)'(MAX_RAW_STALL_CYCLES)
  );

  cover_sideband_channel_raw_word_accepted: cover property (
    raw_word_offered && deserializer_ready);

  // Message without data arrives here with its header unchanged, whatever is
  // in the other half
  cover_sideband_channel_ltsm_message_with_unused_upper_half: cover property (
      ltsm_message_accepted && !has_data(opcode(layer_out_bits_data)) &&
        layer_out_bits_data[PACKET_BITS-1:SERIAL_BITS] != '0
  );

  // The remote answers a message of the training logic only once it has
  // received all of it, so not before the 64 UI of its transmission are over.
  // The receiver needs as long again for the answer, which this bound omits. So
  // where the next message is such an answer, none appears here within that
  // time after ours is taken. One of ours may still wait in here for the
  // previous one.
  localparam int MIN_RESPONSE_DELAY_CYCLES = 64;
  logic response_awaited, request_word_left;
  logic [COUNT_WIDTH-1:0] words_ahead_of_request;
  logic [$clog2(MIN_RESPONSE_DELAY_CYCLES + 1)-1:0] cycles_since_request_left,
    cycles_since_request_accepted;
  wire completion_starts = next_ltsm_message_is_response && !response_awaited &&
      ltsm_tx_accepted &&
    ltsm_rx_messages_pending == '0 && !ltsm_rx_messages_unknown &&
        !received_ltsm_message;
  wire request_word_leaves = serializer_accepted_ltsm_word &&
    (completion_starts ? ltsm_tx_words_pending == '0 :
     response_awaited && !request_word_left && words_ahead_of_request == '0);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      response_awaited <= 1'b0;
      request_word_left <= 1'b0;
      words_ahead_of_request <= '0;
      cycles_since_request_left <= '0;
      cycles_since_request_accepted <= '0;
    end else begin
      if (linkReset) response_awaited <= 1'b0;
      else if (completion_starts) response_awaited <= 1'b1;
      else if (cycles_since_request_left ==
        $bits(cycles_since_request_left)'(
            MIN_RESPONSE_DELAY_CYCLES)) response_awaited <= 1'b0;
      if (request_word_leaves) request_word_left <= 1'b1;
      else if (completion_starts) request_word_left <= 1'b0;
      if (request_word_leaves) words_ahead_of_request <= '0;
      else if (completion_starts) begin
        words_ahead_of_request <=
          ltsm_tx_words_pending - COUNT_WIDTH'(serializer_accepted_ltsm_word);
      end else if (serializer_accepted_ltsm_word &&
          words_ahead_of_request != '0) begin
        words_ahead_of_request <= words_ahead_of_request - 1'b1;
      end
      if (completion_starts || !response_awaited)
        cycles_since_request_left <= '0;
      else if (request_word_left)
        cycles_since_request_left <= cycles_since_request_left + 1'b1;
      if (completion_starts) cycles_since_request_accepted <= '0;
      else if (cycles_since_request_accepted !=
        $bits(cycles_since_request_accepted)'(MIN_RESPONSE_DELAY_CYCLES)) begin
        cycles_since_request_accepted <= cycles_since_request_accepted + 1'b1;
      end
    end
  end

  assume_sideband_channel_no_response_before_request_left: assume property (
      completion_starts || response_awaited |-> !received_ltsm_message
  );

  assert_sideband_channel_no_ltsm_message_before_response_time: assert property
      (
      completion_starts || response_awaited |->
          !layer_out_valid || layer_out_bits_isRaw
  );

  assert_sideband_channel_response_window_lasts_long_enough: assert property (
      response_awaited ##1 !response_awaited && !$past(linkReset) |->
        cycles_since_request_accepted ==
          $bits(cycles_since_request_accepted)'(MIN_RESPONSE_DELAY_CYCLES)
  );

  cover_sideband_channel_ltsm_response_delivered: cover property (
      $fell(response_awaited) && !linkReset ##[1:$] ltsm_message_accepted
  );

  // Only a message for the Physical Layer goes to the training logic, and only
  // one for the Adapter is sent to the Adapter, both from a sender that the
  // tables define
  assert_sideband_channel_only_ltsm_messages_to_ltsm: assert property (
      layer_out_valid && !layer_out_bits_isRaw |->
        is_message(opcode(layer_out_bits_data)) &&
        has_defined_source(layer_out_bits_data) &&
        dstid(layer_out_bits_data) == ID_REMOTE_PHY
  );

  assert_sideband_channel_only_adapter_messages_to_adapter: assert property (
      pl_cfg_message |-> dstid(pl_cfg_packet) == ID_REMOTE_ADAPTER &&
        has_defined_source(pl_cfg_packet)
  );

  // Message with other ids is dropped and flagged, each with its own flag. By
  // the rules above it appears on neither output, so it takes no credit. The
  // rules on the space in here hold for any number of them. It may have to wait
  // behind others, so all have been flagged once nothing has moved for as long
  // as the queues are deep, although everything could move. A reset of the link
  // side drops them.
  localparam int MAX_CYCLES_TO_FLAG_ROUTE = CREDITS + CPL_DEPTH + 8;
  typedef logic [$clog2(MAX_CYCLES_TO_FLAG_ROUTE + 1):0] flag_count_t;
  flag_count_t route_flags_pending, all_paths_idle_cycles;
  wire any_path_active = deserializer_accepted || rdi_out_valid ||
      layer_out_valid ||
    rdi_in_valid || rdi_txHold || pl_cfg_credits_available == '0 || linkReset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      route_flags_pending <= '0;
      all_paths_idle_cycles <= '0;
    end else begin
      if (linkReset) begin
        route_flags_pending <= '0;
      end else begin
        route_flags_pending <=
            route_flags_pending + flag_count_t'(received_unroutable_packet) -
          flag_count_t'(layer_status_invalidRouteLower);
      end
      if (any_path_active) all_paths_idle_cycles <= '0;
      else if (all_paths_idle_cycles !=
          flag_count_t'(MAX_CYCLES_TO_FLAG_ROUTE)) begin
        all_paths_idle_cycles <= all_paths_idle_cycles + 1'b1;
      end
    end
  end

  assert_sideband_channel_unroutable_packets_flagged_in_time: assert property (
      all_paths_idle_cycles == flag_count_t'(MAX_CYCLES_TO_FLAG_ROUTE) |->
          route_flags_pending == '0
  );

  assert_sideband_channel_route_flag_only_for_unroutable_packet: assert property
      (
      layer_status_invalidRouteLower |->
          received_unroutable_packet || route_flags_pending != '0
  );

  // Two messages of the remote reach the training logic nearly as far apart as
  // they arrive from the link, so the training logic has finished one before
  // the next arrives. The rule assumes no limit on the requests, and none on
  // when the Adapter's clocks start or its credits return. It stops holding
  // only where a queue ran full. The messages may then arrive back to back,
  // until all have left and the last one is long enough ago.
  localparam int MAX_LTSM_RX_DELAY_CYCLES = 8;
  localparam int MIN_LTSM_RX_SPACING_CYCLES =
      MIN_LINK_SPACING_CYCLES - MAX_LTSM_RX_DELAY_CYCLES;
  logic [$clog2(MIN_LTSM_RX_SPACING_CYCLES + 1)-1:0] cycles_since_ltsm_message;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_ltsm_message <=
          $bits(cycles_since_ltsm_message)'(MIN_LTSM_RX_SPACING_CYCLES);
    end else if (ltsm_message_accepted) cycles_since_ltsm_message <= 1;
    else if (cycles_since_ltsm_message !=
      $bits(cycles_since_ltsm_message)'(MIN_LTSM_RX_SPACING_CYCLES)) begin
      cycles_since_ltsm_message <= cycles_since_ltsm_message + 1'b1;
    end
  end

  // Packets that a reset of the link side dropped have to settle too.
  wire pl_message_queue_full =
    !pl_messages_unknown && pl_messages_pending >= COUNT_WIDTH'(CREDITS);
  wire deserializer_blocked =
    deserializer_valid && deserializer_packet_mode && !deserializer_ready;
  wire any_rx_queue_full = pl_message_queue_full || deserializer_blocked ||
    pl_messages_unknown || ltsm_rx_messages_unknown ||
        ltsm_rx_raw_words_unknown;
  logic rx_queue_full_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rx_queue_full_seen <= 1'b0;
    end else begin
      rx_queue_full_seen <=
        any_rx_queue_full ||
          rx_queue_full_seen &&
            !(pl_messages_pending == '0 && ltsm_rx_messages_pending == '0 &&
              ltsm_rx_raw_words_pending == '0 && route_flags_pending == '0 &&
                !deserializer_accepted && !ltsm_message_accepted &&
                cycles_since_ltsm_message ==
                  $bits(cycles_since_ltsm_message)'(
                      MIN_LTSM_RX_SPACING_CYCLES));
    end
  end
  wire rx_queues_never_full = link_spacing_enforced && !any_rx_queue_full &&
      !rx_queue_full_seen;

  assert_sideband_channel_min_ltsm_message_spacing: assert property (
      rx_queues_never_full && ltsm_message_accepted |->
        cycles_since_ltsm_message ==
            $bits(cycles_since_ltsm_message)'(MIN_LTSM_RX_SPACING_CYCLES)
  );

  cover_sideband_channel_two_spaced_ltsm_messages: cover property (
      rx_queues_never_full && ltsm_message_accepted
          ##1 !ltsm_message_accepted [*1:$] ##1
        rx_queues_never_full && ltsm_message_accepted
  );

  cover_sideband_channel_recovery_from_full_queue: cover property (
      rx_queue_full_seen ##1 !rx_queue_full_seen
  );

  cover_sideband_channel_message_after_unroutable_packet: cover property (
      received_unroutable_packet ##[1:$] pl_cfg_message
  );

  cover_sideband_channel_completion_after_unroutable_completion: cover property
      (
      received_unroutable_packet && is_completion(opcode(deserializer_bits))
          ##[1:$]
        pl_cfg_completion
  );

  cover_sideband_channel_undefined_source_flagged: cover property (
      received_message && !received_source_is_defined &&
        dstid(deserializer_bits) inside {ID_REMOTE_ADAPTER, ID_REMOTE_PHY}
        ##[1:3] layer_status_invalidRouteLower
  );

  cover_sideband_channel_management_message_flagged: cover property (
      received_management_message ##[0:3] layer_status_invalidRouteLower
  );

  ////////////////////////////
  // Local Adapter requests //
  ////////////////////////////
  // One arbitrary tag represents all of them
  assume_sideband_channel_tracking_choices_stable: assume property (
      ##1 $stable({
        tracked_local_tag, tracked_remote_tag, adapter_keeps_credits,
            remote_exceeds_request_limit,
        link_spacing_enforced, tx_hold_unbounded, remote_requests_limited,
            requests_stop_with_rdi,
        raw_mode_lasts, stall_ends_response, traffic_pauses_enabled,
            remote_sends_one_request,
        next_ltsm_message_is_response, loopback_requests_limited
      })
  );
  typedef enum logic [1:0] {
    REQUEST_IDLE, REQUEST_QUEUED, RESPONSE_AWAITED, RESPONSE_QUEUED
  } request_state_e;
  request_state_e local_request_state;
  packet_t tracked_local_packet;

  // Request that this die has to answer is tracked in the same way
  logic local_request_is_loopback_q;
  wire local_request_accepted =
    (lp_cfg_remote_request ||
        lp_cfg_loopback_request) && tag(lp_cfg_packet) == tracked_local_tag;
  wire local_request_is_loopback =
    local_request_accepted ?
        lp_cfg_loopback_request : local_request_is_loopback_q;
  wire local_request_sent =
    serializer_accepted_request && tag(serializer_bits) == tracked_local_tag;
  function automatic logic ends_local_request(packet_t p);
    return tag(p) == tracked_local_tag && (stall_ends_response ||
        !is_stall_completion(p));
  endfunction
  wire local_response_received = received_completion &&
      ends_local_request(received_link_packet);
  wire local_stall_received = received_stall &&
      tag(received_link_packet) == tracked_local_tag;
  wire local_response_delivered = pl_cfg_completion &&
      ends_local_request(pl_cfg_packet);
  wire local_request_queued = local_request_state == REQUEST_QUEUED ||
      local_request_accepted;
  wire local_response_queued = local_request_state == RESPONSE_QUEUED ||
      local_response_received;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_request_state <= REQUEST_IDLE;
      tracked_local_packet <= '0;
      local_request_is_loopback_q <= 1'b0;
    end else begin
      local_request_is_loopback_q <= local_request_is_loopback;
      if (local_request_accepted) tracked_local_packet <= lp_cfg_packet;
      else if (local_response_received)
        tracked_local_packet <= received_link_packet;
      if (local_response_delivered) local_request_state <= REQUEST_IDLE;
      else if (local_request_sent) local_request_state <= RESPONSE_AWAITED;
      else if (local_request_accepted) local_request_state <= REQUEST_QUEUED;
      else if (local_response_received) local_request_state <= RESPONSE_QUEUED;
      else if (request_abandoned && (local_request_state == RESPONSE_AWAITED ||
                          local_request_state == RESPONSE_QUEUED &&
                              pl_path_empty)) begin
        local_request_state <= REQUEST_IDLE;
      end
    end
  end
  logic local_request_unreachable;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_request_unreachable <= 1'b0;
    end else begin
      local_request_unreachable <=
        local_request_queued && !local_request_sent &&
            !local_response_delivered &&
          (local_request_unreachable || urRegAccess ||
              local_request_is_loopback);
    end
  end

  logic local_response_unreachable;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_response_unreachable <= 1'b0;
    end else begin
      local_response_unreachable <= local_response_queued &&
          !local_response_delivered &&
        (local_response_unreachable || urRegAccess);
    end
  end

  // Adapter gives each open request a tag of its own, and the remote
  // answers only requests that it received
  assume_sideband_channel_local_tag_unique: assume property (
      local_request_accepted |-> local_request_state == REQUEST_IDLE
  );

  assume_sideband_channel_remote_completes_only_sent_requests: assume property (
      local_response_received || local_stall_received |->
          local_request_state == RESPONSE_AWAITED
  );
  wire [PACKET_BITS-1:0] expected_local_packet =
    local_request_accepted ? lp_cfg_packet : tracked_local_packet;

  // Packet without data has no upper half on the wire, so none is compared
  assert_sideband_channel_local_request_sent_unchanged: assert property (
      local_request_sent |->
          local_request_queued && !local_request_is_loopback &&
        sent_part(serializer_bits) == expected_local_packet
  );

  assert_sideband_channel_completion_only_for_open_request: assert property (
      local_response_delivered |-> local_request_queued || local_response_queued
  );

  assert_sideband_channel_completion_delivered_unchanged: assert property (
      local_response_delivered && local_response_queued |->
        pl_cfg_packet == (local_response_received ?
            received_link_packet : tracked_local_packet)
  );

  // Only while the remote is unreachable, or for a request to this die, which
  // has no register that the Adapter could access this way
  assert_sideband_channel_unsupported_only_when_unreachable: assert property (
      local_response_delivered && local_request_queued |->
        local_request_unreachable || urRegAccess || local_request_is_loopback
  );

  assert_sideband_channel_unsupported_status_reported: assert property (
      local_response_delivered && local_request_queued |->
        status(pl_cfg_packet) == STATUS_UNSUPPORTED
  );

  // End-to-end credit belongs to the remote, so an answer of this die has
  // none
  assert_sideband_channel_unsupported_credit_bit_correct: assert property (
      local_response_delivered && local_request_queued |->
        credit_return(pl_cfg_packet) == !local_request_is_loopback
  );

  // Its data is the header of the request that it answers
  assert_sideband_channel_unsupported_returns_request_header: assert property (
      local_response_delivered && local_request_queued |->
          pl_cfg_opcode == OP_COMPLETION_64 &&
        !poison(pl_cfg_packet) &&
            data(pl_cfg_packet) == expected_local_packet[SERIAL_BITS-1:0] &&
        byte_enables(pl_cfg_packet) == byte_enables(expected_local_packet)
  );

  // All bits of the header that are no field of a completion are reserved
  assert_sideband_channel_unsupported_reserved_bits_zero: assert property (
      local_response_delivered && local_request_queued |->
        {pl_cfg_packet[60:59], pl_cfg_packet[55:35], pl_cfg_packet[28:27],
            pl_cfg_packet[13:6]} ==
          '0
  );

  // It takes the place of the remote Adapter's answer to ours
  assert_sideband_channel_unsupported_ids_of_remote_completion: assert property
      (
      local_response_delivered && local_request_queued &&
          !local_request_is_loopback |->
        srcid(pl_cfg_packet) == ID_ADAPTER &&
          dstid(pl_cfg_packet) == ID_REMOTE_ADAPTER
  );

  assert_sideband_channel_loopback_completion_ids_zero: assert property (
      local_response_delivered && local_request_queued &&
          local_request_is_loopback |->
        srcid(pl_cfg_packet) == '0 && dstid(pl_cfg_packet) == '0
  );

  cover_sideband_channel_loopback_request_answered_with_link: cover property (
      local_response_delivered && local_request_queued &&
          local_request_is_loopback && !urRegAccess
  );

  cover_sideband_channel_loopback_request_answered_in_reset: cover property (
      local_response_delivered && local_request_queued &&
          local_request_is_loopback && urRegAccess
  );

  // Loopback request waits behind a packet that the link doesn't accept
  cover_sideband_channel_loopback_request_behind_blocked_packet: cover property
      (
      (local_request_queued && local_request_is_loopback &&
          !adapter_tx_blocked &&
        !serializer_ready) [*20]
  );

  cover_sideband_channel_local_request_sent: cover property (
    local_request_sent);

  cover_sideband_channel_local_completion_delivered: cover property (
      local_response_delivered && local_response_queued
  );

  cover_sideband_channel_unsupported_completion_delivered: cover property (
      local_response_delivered && local_request_queued
  );

  // Our Adapter would apply a Stall that arrives after the answer to the next
  // request with that tag
  assert_sideband_channel_stalls_delivered_before_completion: assert property (
      local_response_delivered && local_response_queued &&
          !is_stall_completion(pl_cfg_packet) &&
        u_pl_stall_path.followed && !pl_stalls_unknown |->
          tag(u_pl_stall_path.expected_q) != tracked_local_tag
  );
  logic [1:0] local_stall_count;
  logic other_stall_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_stall_count <= '0;
      other_stall_seen <= 1'b0;
    end else if (local_request_state != RESPONSE_AWAITED) begin
      if (local_request_state != RESPONSE_QUEUED) begin
        local_stall_count <= '0;
        other_stall_seen <= 1'b0;
      end
    end else begin
      if (local_stall_received && local_stall_count != '1) begin
        local_stall_count <= local_stall_count + 1'b1;
      end
      other_stall_seen <= other_stall_seen ||
        received_stall && !local_stall_received && local_stall_count != '0;
    end
  end

  cover_sideband_channel_completion_after_stall_once: cover property (
      local_response_delivered && local_response_queued &&
          !is_stall_completion(pl_cfg_packet) &&
        local_stall_count == 2'd1
  );

  cover_sideband_channel_completion_after_stall_twice: cover property (
      local_response_delivered && local_response_queued &&
          !is_stall_completion(pl_cfg_packet) &&
        local_stall_count == 2'd2
  );

  cover_sideband_channel_completion_after_stall_two_requests: cover property (
      local_response_delivered && local_response_queued &&
          !is_stall_completion(pl_cfg_packet) &&
        other_stall_seen
  );

  /////////////////////
  // Remote requests //
  /////////////////////
  request_state_e remote_request_state;
  packet_t tracked_remote_packet;
  wire remote_request_received = received_request &&
      tag(deserializer_bits) == tracked_remote_tag;
  wire remote_request_delivered = pl_cfg_request &&
      tag(pl_cfg_packet) == tracked_remote_tag;
  wire remote_response_accepted = lp_cfg_completion &&
      tag(lp_cfg_packet) == tracked_remote_tag;
  wire remote_response_sent =
    serializer_accepted_completion &&
        tag(serializer_bits) == tracked_remote_tag;
  wire remote_request_queued = remote_request_state == REQUEST_QUEUED ||
      remote_request_received;
  wire remote_response_queued = remote_request_state == RESPONSE_QUEUED ||
      remote_response_accepted;
  logic [$clog2(IDLE_CYCLES_TO_SETTLE):0] lp_unreachable_idle_cycles;
  wire lp_path_empty = !lp_cfg_completion &&
    lp_unreachable_idle_cycles ==
        $bits(lp_unreachable_idle_cycles)'(IDLE_CYCLES_TO_SETTLE);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_request_state <= REQUEST_IDLE;
      tracked_remote_packet <= '0;
    end else begin
      if (remote_request_received)
        tracked_remote_packet <= received_link_packet;
      else if (remote_response_accepted) tracked_remote_packet <= lp_cfg_packet;
      if (remote_response_sent) remote_request_state <= REQUEST_IDLE;
      else if (remote_request_delivered)
        remote_request_state <= RESPONSE_AWAITED;
      else if (remote_request_received) remote_request_state <= REQUEST_QUEUED;
      else if (remote_response_accepted)
        remote_request_state <= RESPONSE_QUEUED;

      // Remote restarts after a RESET, once nothing old is left
      else if (request_abandoned && urRegAccess &&
          (remote_request_state == RESPONSE_AWAITED ||
                 remote_request_state == REQUEST_QUEUED && pl_path_empty ||
                 remote_request_state == RESPONSE_QUEUED &&
                     lp_path_empty)) begin
        remote_request_state <= REQUEST_IDLE;
      end
    end
  end

  // While the remote is unreachable a completion for it is dropped immediately
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lp_unreachable_idle_cycles <= '0;
    else if (!urRegAccess || lp_cfg_completion)
      lp_unreachable_idle_cycles <= '0;
    else if (lp_unreachable_idle_cycles !=
      $bits(lp_unreachable_idle_cycles)'(IDLE_CYCLES_TO_SETTLE)) begin
      lp_unreachable_idle_cycles <= lp_unreachable_idle_cycles + 1'b1;
    end
  end

  // Remote was unreachable at some point while the Adapter's packet was
  // arriving
  logic lp_packet_unreachable_q;
  wire lp_packet_unreachable =
    urRegAccess || lp_cfg_packet_open && lp_packet_unreachable_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lp_packet_unreachable_q <= 1'b0;
    else lp_packet_unreachable_q <= lp_packet_unreachable;
  end

  // Remote became unreachable meanwhile, so the packet may be dropped
  logic remote_transfer_unreachable;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_transfer_unreachable <= 1'b0;
    end else begin
      remote_transfer_unreachable <= (remote_request_queued &&
          !remote_request_delivered ||
        remote_response_queued && !remote_response_sent) &&
        (remote_transfer_unreachable || urRegAccess ||
         remote_response_accepted && lp_packet_unreachable);
    end
  end

  assume_sideband_channel_remote_tag_unique: assume property (
      remote_request_received |-> remote_request_state == REQUEST_IDLE
  );

  assume_sideband_channel_adapter_completes_only_open_requests: assume property
      (
      remote_response_accepted |-> remote_request_state == RESPONSE_AWAITED
  );

  // Our Adapter is always ready to answer, so it sends no Stall. The remote may
  // send any number of them.
  assume_sideband_channel_adapter_sends_no_stall: assume property (
      lp_cfg_last_phase && is_completion(lp_cfg_opcode) |->
          status(lp_cfg_packet) inside
        {STATUS_SUCCESS, STATUS_UNSUPPORTED, STATUS_ABORT}
  );

  assert_sideband_channel_remote_request_delivered_unchanged: assert property (
      remote_request_delivered |-> remote_request_queued &&
        pl_cfg_packet == (remote_request_received ?
            received_link_packet : tracked_remote_packet)
  );

  assert_sideband_channel_remote_completion_sent_unchanged: assert property (
      remote_response_sent |-> remote_response_queued &&
        sent_part(serializer_bits) ==
          (remote_response_accepted ? lp_cfg_packet : tracked_remote_packet)
  );

  // Every kind of request is sent to the Adapter, with any dstid
  localparam int DESTINATION_COUNT = 8;
  localparam opcode_t REMOTE_OPCODES[12] = '{
    OP_MEM_READ_32, OP_MEM_WRITE_32, OP_CFG_READ_32, OP_CFG_WRITE_32,
    OP_MEM_READ_64, OP_MEM_WRITE_64, OP_CFG_READ_64, OP_CFG_WRITE_64,
    OP_DMS_READ_32, OP_DMS_WRITE_32, OP_DMS_READ_64, OP_DMS_WRITE_64};
  for (genvar kind = 0; kind < $size(REMOTE_OPCODES); kind++) begin : g_kind
    for (genvar id = 0; id < DESTINATION_COUNT; id++) begin : g_dstid
      cover_sideband_channel_remote_request_delivered: cover property (
        remote_request_delivered &&
        pl_cfg_opcode == REMOTE_OPCODES[kind] &&
        dstid(pl_cfg_packet) == 3'(id));
    end
  end

  cover_sideband_channel_remote_completion_sent: cover property (
    remote_response_sent);

  ///////////////////////////////////
  // Open requests and completions //
  ///////////////////////////////////
  // The link going down or coming up restarts the counts. The Adapter may still
  // answer requests that it received before.
  logic [COUNT_WIDTH-1:0] local_requests_at_remote, remote_requests_at_adapter,
    local_requests_pending, remote_requests_pending;
  logic remote_unreachable_q;

  // Answers to this die's own requests name no sender, which every other
  // completion does. The counts below exclude them.
  wire pl_loopback_completion = pl_cfg_completion &&
      !has_defined_source(pl_cfg_packet);
  logic [31:0] loopback_tags_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      loopback_tags_pending <= '0;
    end else begin
      for (int t = 0; t < 32; t++) begin
        if (lp_cfg_loopback_request && tag(lp_cfg_packet) == 5'(t))
          loopback_tags_pending[t] <= 1'b1;
        else if (pl_cfg_completion && tag(pl_cfg_packet) == 5'(t))
          loopback_tags_pending[t] <= 1'b0;
    end
    end
  end

  assume_sideband_channel_loopback_tag_unique: assume property (
      lp_cfg_loopback_request || lp_cfg_remote_request |->
        !loopback_tags_pending[tag(lp_cfg_packet)]
  );
  wire local_request_closed = pl_cfg_completion && !pl_loopback_completion &&
      !pl_cfg_stall;

  // Any number of these may be open. They go ahead of the remote's requests
  // toward the Adapter, so a rule that needs them to end has
  // loopback_requests_limited on. Then there are few, and only as many again
  // arrive while another packet waits.
  localparam int MAX_LOOPBACK_REQUESTS = 4;
  typedef logic [6:0] loopback_count_t;
  loopback_count_t loopback_requests_pending, loopback_requests_past_response,
    loopback_requests_past_request;

  // Link and the Adapter keep their guarantees in the direction toward the
  // Adapter, and each RESET lasts. Then a RESET leaves no request of the remote
  // inside and no credit of one outstanding. Without that the requests may
  // accumulate, and there is no room for that many answers.
  wire pl_traffic_bounded =
    link_spacing_enforced && !tx_hold_unbounded && remote_requests_limited &&
      requests_stop_with_rdi && raw_mode_lasts;
  wire bounded_response_queued =
    pl_traffic_bounded && local_response_queued && !local_response_unreachable;
  wire bounded_request_queued =
    pl_traffic_bounded && remote_request_queued &&
        !remote_transfer_unreachable && !urRegAccess;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      loopback_requests_pending <= '0;
      loopback_requests_past_response <= '0;
      loopback_requests_past_request <= '0;
    end else begin
      loopback_requests_pending <=
        loopback_requests_pending + loopback_count_t'(lp_cfg_loopback_request) -
          loopback_count_t'(pl_loopback_completion);
      if (!bounded_response_queued || local_response_delivered) begin
        loopback_requests_past_response <= '0;
      end else if (loopback_requests_past_response !=
          loopback_count_t'(MAX_LOOPBACK_REQUESTS)) begin
        loopback_requests_past_response <=
          loopback_requests_past_response +
              loopback_count_t'(lp_cfg_loopback_request);
      end
      if (!bounded_request_queued || remote_request_delivered)
        loopback_requests_past_request <= '0;
      else if (loopback_requests_past_request !=
          loopback_count_t'(MAX_LOOPBACK_REQUESTS)) begin
        loopback_requests_past_request <=
          loopback_requests_past_request +
              loopback_count_t'(lp_cfg_loopback_request);
      end
    end
  end

  assume_sideband_channel_loopback_requests_bounded: assume property (
      loopback_requests_limited && lp_cfg_loopback_request |->
        loopback_requests_pending < loopback_count_t'(MAX_LOOPBACK_REQUESTS)
  );

  assume_sideband_channel_loopback_requests_pause: assume property (
      loopback_requests_limited && lp_cfg_loopback_request |->
        loopback_requests_past_response < loopback_count_t'(
            MAX_LOOPBACK_REQUESTS) &&
        loopback_requests_past_request < loopback_count_t'(
            MAX_LOOPBACK_REQUESTS)
  );

  // Completion with a reserved id also answers a request of the remote
  wire lp_completion_accepted = lp_cfg_good_packet &&
      is_completion(lp_cfg_opcode);

  // RESET lasts at least 4 ms, which is far more cycles than this at any clock
  // that the RDI may have
  localparam int MIN_RAW_MODE_CYCLES = 1024;
  typedef logic [$clog2(MIN_RAW_MODE_CYCLES + 1)-1:0] raw_mode_cycle_t;
  raw_mode_cycle_t cycles_in_raw_mode;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_in_raw_mode <= '0;
    else if (link_ctrl_txMode || linkReset) cycles_in_raw_mode <= '0;
    else if (cycles_in_raw_mode != raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES)) begin
      cycles_in_raw_mode <= cycles_in_raw_mode + 1'b1;
    end
  end

  // Our Adapter answers what came before a RESET soon after RESET began or not
  // at all, which assert_d2d_adapter_no_late_answer shows. By then the last old
  // request has arrived too, and the answers still inside have time to leave
  // before RESET ends. The checks of these two are below.
  localparam int MAX_CYCLES_TO_RESPOND_IN_RESET = 860;
  wire old_requests_expired =
    remote_sends_one_request &&
      cycles_in_raw_mode ==
          raw_mode_cycle_t'(MAX_CYCLES_TO_RESPOND_IN_RESET - 1);

  // Request that is answered may be from before a RESET, and isn't counted
  // then
  wire [COUNT_WIDTH-1:0] remote_requests_closed =
      COUNT_WIDTH'(serializer_accepted_completion);
  wire reachability_changed = urRegAccess != remote_unreachable_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_unreachable_q <= 1'b0;
      local_requests_at_remote <= '0;
      remote_requests_at_adapter <= '0;
      local_requests_pending <= '0;
      remote_requests_pending <= '0;
    end else begin
      remote_unreachable_q <= urRegAccess;
      if (urRegAccess) begin
        local_requests_at_remote <= '0;
      end else begin
        local_requests_at_remote <=
          local_requests_at_remote + COUNT_WIDTH'(serializer_accepted_request) -
            COUNT_WIDTH'(received_completion && !received_stall);
      end
      if (old_requests_expired)
        remote_requests_at_adapter <= COUNT_WIDTH'(pl_cfg_request);
      else if (urRegAccess &&
          remote_requests_at_adapter > COUNT_WIDTH'(MAX_REMOTE_REQUESTS)) begin
        remote_requests_at_adapter <= COUNT_WIDTH'(MAX_REMOTE_REQUESTS);
      end else begin
        remote_requests_at_adapter <=
            remote_requests_at_adapter + COUNT_WIDTH'(pl_cfg_request) -
          COUNT_WIDTH'(lp_completion_accepted);
      end
      if (reachability_changed)
        local_requests_pending <= COUNT_WIDTH'(lp_cfg_remote_request);
      else if (!local_request_closed || local_requests_pending != '0) begin
        local_requests_pending <=
            local_requests_pending + COUNT_WIDTH'(lp_cfg_remote_request) -
          COUNT_WIDTH'(local_request_closed);
      end else begin
        local_requests_pending <= COUNT_WIDTH'(lp_cfg_remote_request);
      end
      if (urRegAccess) remote_requests_pending <= '0;
      else if (remote_requests_pending >= remote_requests_closed) begin
        remote_requests_pending <=
            remote_requests_pending + COUNT_WIDTH'(received_request) -
          remote_requests_closed;
      end else begin
        remote_requests_pending <= COUNT_WIDTH'(received_request);
      end
    end
  end

  assume_sideband_channel_remote_completion_needs_request: assume property (
      received_completion |-> local_requests_at_remote != '0
  );

  assume_sideband_channel_adapter_completion_needs_request: assume property (
      lp_completion_accepted |-> remote_requests_at_adapter != '0
  );

  assume_sideband_channel_local_requests_pending_bounded: assume property (
      lp_cfg_remote_request |->
          local_requests_pending < COUNT_WIDTH'(MAX_REMOTE_REQUESTS)
  );

  assume_sideband_channel_remote_requests_pending_bounded: assume property (
      received_request && !remote_exceeds_request_limit |->
        remote_requests_pending < COUNT_WIDTH'(MAX_REMOTE_REQUESTS)
  );

  ///////////////////
  // Parity errors //
  ///////////////////
  // The required delay is not specified, so this leaves room for a few flops
  localparam int MAX_ERROR_DELAY_CYCLES = 3;

  // Status need not reflect a reset of the link side in the same cycle
  wire deserializer_offers_bad_parity = deserializer_valid &&
      deserializer_packet_mode &&
    !deserializer_invalid && !deserializer_parity_good;
  wire parity_error_found = deserializer_offers_bad_parity ||
      deserializer_control_parity_error ||
    lp_cfg_bad_parity;
  logic [MAX_ERROR_DELAY_CYCLES-1:0] parity_error_history;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      parity_error_history <= '0;
    end else begin
      parity_error_history <=
        {parity_error_history[MAX_ERROR_DELAY_CYCLES-2:0], parity_error_found};
    end
  end

  assert_sideband_channel_link_bad_parity_reported: assert property (
      received_bad_packet |->
          ##[0:MAX_ERROR_DELAY_CYCLES] layer_status_sbParityErrEvent
  );

  assert_sideband_channel_link_bad_control_parity_reported: assert property (
      deserializer_control_parity_error && !linkReset |->
        ##[0:MAX_ERROR_DELAY_CYCLES] layer_status_sbParityErrEvent
  );

  assert_sideband_channel_lp_cfg_bad_parity_reported: assert property (
      lp_cfg_bad_parity |->
          ##[0:MAX_ERROR_DELAY_CYCLES] layer_status_sbParityErrEvent
  );

  assert_sideband_channel_parity_error_only_when_found: assert property (
      layer_status_sbParityErrEvent |->
          parity_error_found || parity_error_history != '0
  );

  assert_sideband_channel_parity_error_stays_until_link_reset: assert property (
      (layer_status_sbParityErrEvent || layer_status_sbParityErr) &&
        !linkReset |=> layer_status_sbParityErr
  );

  ////////////
  // Status //
  ////////////
`ifndef RESERVED_IDS
  assert_sideband_channel_no_invalid_route_from_adapter: assert property (
      !layer_status_invalidRouteUpper
  );
`else
  // Spec has no answer to a packet of our Adapter with a reserved id. The
  // rules above keep it off the link, off the training logic's side and off the
  // RDI, and its credit is returned like any other. Here it raises the flag for
  // an invalid route once. While the remote is unreachable a message or a
  // completion may be dropped without the flag.
  logic [COUNT_WIDTH:0] max_reserved_pending, min_reserved_pending;

  // Completion may be dropped if any part of it arrived then, or if more
  // requests are open than the remote may have, as there is room for no more
  // answers than that.
  wire reserved_packet_must_be_flagged = lp_cfg_reserved_packet &&
      (is_any_request(lp_cfg_opcode) ||
    !urRegAccess && !reachability_changed && !(is_completion(lp_cfg_opcode) &&
      (lp_packet_unreachable || !pl_traffic_bounded)));
  wire reserved_packet_flagged = layer_status_invalidRouteUpper;
  localparam int MAX_CYCLES_TO_FLAG_RESERVED = CREDITS + CPL_DEPTH + 8;
  logic [$clog2(MAX_CYCLES_TO_FLAG_RESERVED + 1)-1:0] reserved_idle_cycles;
  wire reserved_packets_only = !rdi_in_valid && !serializer_valid &&
      !rdi_out_valid &&
    !rdi_txHold && (urRegAccess ||
      link_ctrl_txMode && !link_ctrl_freezeAcceptingPackets);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      max_reserved_pending <= '0;
      min_reserved_pending <= '0;
      reserved_idle_cycles <= '0;
    end else begin
      // Packet may be dropped without the flag, and then the count is too
      // high from then on. It saturates at its maximum, as it would otherwise
      // wrap to 0.
      if (max_reserved_pending != '1 || reserved_packet_flagged) begin
        max_reserved_pending <=
            max_reserved_pending + (COUNT_WIDTH + 1)'(lp_cfg_reserved_packet) -
          (COUNT_WIDTH + 1)'(reserved_packet_flagged);
      end
      if (reachability_changed) min_reserved_pending <= '0;
      else if (min_reserved_pending != '0 || !reserved_packet_flagged) begin
        min_reserved_pending <= min_reserved_pending +
          (COUNT_WIDTH + 1)'(reserved_packet_must_be_flagged) -
          (COUNT_WIDTH + 1)'(reserved_packet_flagged);
      end
      if (!reserved_packets_only) reserved_idle_cycles <= '0;
      else if (reserved_idle_cycles !=
          $bits(reserved_idle_cycles)'(MAX_CYCLES_TO_FLAG_RESERVED)) begin
        reserved_idle_cycles <= reserved_idle_cycles + 1'b1;
      end
    end
  end

  assert_sideband_channel_reserved_packets_flagged_in_time: assert property (
      reserved_idle_cycles ==
          $bits(reserved_idle_cycles)'(MAX_CYCLES_TO_FLAG_RESERVED) |->
        min_reserved_pending == '0
  );

  assert_sideband_channel_route_flag_only_for_reserved_packet: assert property (
      reserved_packet_flagged |->
          lp_cfg_reserved_packet || max_reserved_pending != '0
  );

  // Its credit is returned too. By the time nothing has moved for so long, no
  // other packet of the Adapter is inside.
  assert_sideband_channel_credits_returned_for_reserved_packets: assert property
      (
      reserved_idle_cycles ==
          $bits(reserved_idle_cycles)'(MAX_CYCLES_TO_FLAG_RESERVED) |->
        lp_cfg_credits_available == $bits(lp_cfg_credits_available)'(CREDITS)
  );

  // Packet for the remote die with a reserved sender isn't sent there either
  assert_sideband_channel_reserved_source_not_sent: assert property (
      serializer_valid && !serializer_has_pattern &&
          !is_any_request(opcode(serializer_bits))
        |-> has_defined_source(serializer_bits)
  );

  cover_sideband_channel_reserved_source_flagged: cover property (
      lp_cfg_reserved_packet && dstid(lp_cfg_packet) >= ID_REMOTE_REQUEST
        ##[1:8] reserved_packet_flagged
  );
  for (genvar id = 0; id < 4; id++) begin : g_reserved
    cover_sideband_channel_reserved_message_flagged: cover property (
        lp_cfg_reserved_packet && is_message(lp_cfg_opcode) &&
          dstid(lp_cfg_packet) == 3'(id) ##[1:8] reserved_packet_flagged
    );

    cover_sideband_channel_reserved_completion_flagged: cover property (
        lp_cfg_reserved_packet && is_completion(lp_cfg_opcode) &&
          dstid(lp_cfg_packet) == 3'(id) ##[1:8] reserved_packet_flagged
    );
    if (id != 2) begin : g_request
      cover_sideband_channel_reserved_request_flagged: cover property (
          lp_cfg_reserved_packet && is_any_request(lp_cfg_opcode) &&
            dstid(lp_cfg_packet) == 3'(id) ##[1:8] reserved_packet_flagged
      );
    end
  end
`endif

  // Training logic's packets are all for the remote's Physical Layer
  assert_sideband_channel_no_invalid_route_from_ltsm: assert property (
      !layer_status_invalidRouteCurr
  );

  // No limit is assumed on the remote's messages. The link is slow enough and
  // the Adapter quick enough that they never accumulate.
  assert_sideband_channel_link_messages_always_accepted: assert property (
      pl_traffic_bounded && deserializer_valid &&
        (!deserializer_packet_mode ||
         is_message(opcode(deserializer_bits))) |-> deserializer_ready
  );

  // Requests do not accumulate either, and there are at most as many
  // completions as our Adapter may have open requests. What was open as RAW
  // mode began has drained when RAW mode ends, if it lasts long enough and the
  // Adapter stops.
  wire link_traffic_bounded = pl_traffic_bounded && loopback_requests_limited;

  assert_sideband_channel_rx_queues_never_reported_full: assert property (
      link_traffic_bounded && !remote_exceeds_request_limit |->
          !layer_status_rxPriorityQueuesFull
  );

  // So no queue ever runs full, however many messages the remote sends. Each
  // message reaches the Adapter before the link can deliver the next.
  assert_sideband_channel_rx_queues_never_block_link: assert property (
      link_traffic_bounded && !remote_exceeds_request_limit |->
        !pl_message_queue_full && !deserializer_blocked
  );

  cover_sideband_channel_completion_in_bounded_traffic: cover property (
      link_traffic_bounded && !remote_exceeds_request_limit &&
          received_completion
  );

  cover_sideband_channel_link_blocked_by_full_queue: cover property (
      layer_status_rxPriorityQueuesFull && deserializer_valid &&
        !deserializer_ready
  );

  //////////////////////////
  // Credits and progress //
  //////////////////////////
  // The Adapter gives a message's credit back in time, whatever it does with a
  // request
  message_credit_props #(.ADAPTER_IS_DUT(1'b0), .CREDITS(CREDITS))
    u_message_credit (
      .clk, .rst, .message(pl_cfg_first_phase && is_message(pl_cfg_opcode)),
      .credit_return(rdi_txCreditReturn), .credit_for_message);

  // Any other credit belongs to a request, and it is returned before the answer
  // is sent
  wire pl_request_first_phase = pl_cfg_first_phase &&
      is_any_request(pl_cfg_opcode);
  logic link_present_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) link_present_q <= 1'b0;
    else link_present_q <= link_present;
  end

  // Adapter restarts this count at each rise of link_present. Here only the
  // rise at the end of a RESET counts, with all credits returned. That requires
  // less of the Adapter, as FewerLinks_fv shows.
  logic reset_credits_returned;
  wire link_starts_with_all_credits =
    link_present && !link_present_q && reset_credits_returned &&
        pl_traffic_bounded &&
      u_answer_credit.credits_pending_now == '0;
  answer_credit_props #(.ADAPTER_IS_DUT(1'b0), .CREDITS(CREDITS))
    u_answer_credit (
      .clk, .rst,
      .link_starts(link_starts_with_all_credits),
      .request_starts(pl_request_first_phase),
      .credit_return(rdi_txCreditReturn), .credit_for_message,
      .completion_starts(lp_cfg_first_phase && is_completion(lp_cfg_opcode)),
      .request_completed(lp_cfg_last_phase && is_completion(lp_cfg_opcode) &&
                    !is_stall_completion(lp_cfg_packet)));

  // Answer from before that rise is off the bus when a new request is sent
  // to the Adapter
  wire completion_on_lp_cfg = lp_cfg_first_phase &&
      is_completion(lp_cfg_opcode) ||
    lp_cfg_packet_open && is_completion(lp_cfg_opcode);
  logic previous_link_completion_on_lp_cfg;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      previous_link_completion_on_lp_cfg <= 1'b0;
    end else begin
      previous_link_completion_on_lp_cfg <= completion_on_lp_cfg &&
          !lp_cfg_last_phase &&
        (link_starts_with_all_credits || previous_link_completion_on_lp_cfg);
    end
  end

  assert_sideband_channel_old_completion_ends_before_new_request: assert
      property (
      previous_link_completion_on_lp_cfg ||
          link_starts_with_all_credits && completion_on_lp_cfg |->
        !pl_request_first_phase
  );

  // The two rules together leave room for each kind of credit
  cover_sideband_channel_credit_returned_for_request: cover property (
    u_answer_credit.request_credit_returned);

  cover_sideband_channel_credit_returned_for_message: cover property (
    u_message_credit.message_credit_returned);

  cover_sideband_channel_credit_returned_for_message_soon: cover property (
      u_answer_credit.request_credit_returned
          ##[1:4] u_message_credit.message_credit_returned
  );

  cover_sideband_channel_credit_returned_for_request_soon: cover property (
      u_message_credit.message_credit_returned
          ##[1:4] u_answer_credit.request_credit_returned
  );

  // Without a Link all credits are returned within a few cycles. The last
  // requests of a RESET have been sent to the Adapter before the first of these
  // two, and RESET lasts past the second.
  localparam int IDLE_COUNT_START_CYCLE = MIN_RAW_MODE_CYCLES - 64;
  reset_credits_props #(.ADAPTER_IS_DUT(1'b0), .CREDITS(CREDITS))
    u_reset_credits (
      .clk, .rst, .no_link(!u_request_stop.is_link_up && !link_present),
      .packet_starts(pl_cfg_first_phase && !is_completion(pl_cfg_opcode)),
      .request_starts(pl_request_first_phase),
      .credit_return(rdi_txCreditReturn),
      .restart_count(cycles_in_raw_mode ==
          raw_mode_cycle_t'(IDLE_COUNT_START_CYCLE)));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) reset_credits_returned <= 1'b0;
    else if (link_ctrl_txMode || linkReset) begin
      reset_credits_returned <= 1'b0;
    end else begin
      reset_credits_returned <= reset_credits_returned ||
        cycles_in_raw_mode > raw_mode_cycle_t'(IDLE_COUNT_START_CYCLE) &&
            u_reset_credits.no_link &&
          u_reset_credits.cycles_without_link ==
              $bits(u_reset_credits.cycles_without_link)'(
            u_reset_credits.MAX_CYCLES_TO_RETURN);
    end
  end

  // The PHY reports neither a Link nor training until the end of a RESET, and
  // one of them from SBINIT on, that is before PACKET mode begins
  assume_sideband_channel_link_present_before_packet_mode: assume property (
      raw_mode_lasts && !tx_packet_mode_q && link_ctrl_txMode |->
        reset_credits_returned && link_present_q
  );
  localparam int CREDIT_COUNT_WIDTH = $clog2(CREDITS + 2);
  wire [CREDIT_COUNT_WIDTH-1:0] request_credits_in_use =
      u_answer_credit.credits_pending;
  logic [COUNT_WIDTH-1:0] requests_inside_channel;

  // Long enough RESET has ended, and no request remains in the design
  logic no_request_left;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) requests_inside_channel <= '0;

    // Reset of the link side may have dropped some of them
    else if (pl_path_empty || no_request_left) begin
      requests_inside_channel <= '0;
    end else begin
      requests_inside_channel <=
          requests_inside_channel + COUNT_WIDTH'(received_request) -
        COUNT_WIDTH'(pl_request_first_phase);
    end
  end

  // Remote may have four requests open, and a request holds a credit no
  // longer than it is open. With the 32 credits of the chip that leaves some
  // for its messages. A build with 4 credits gets a remote that has fewer
  // requests open, and exists only because it proves faster.
  localparam int MAX_LIMITED_REQUESTS =
    CREDITS - 1 < MAX_REMOTE_REQUESTS ? CREDITS - 1 : MAX_REMOTE_REQUESTS;

  assume_sideband_channel_remote_leaves_credit_for_messages: assume property (
      remote_requests_limited && received_request |->
        remote_requests_pending < COUNT_WIDTH'(MAX_LIMITED_REQUESTS)
  );

  assert_sideband_channel_one_credit_left_for_messages: assert property (
      pl_traffic_bounded |-> COUNT_WIDTH'(requests_inside_channel) +
        COUNT_WIDTH'(request_credits_in_use) < COUNT_WIDTH'(CREDITS)
  );

  // Node of the RDI relies on this. It has room for every completion that
  // arrives while no more than these are waiting.
  typedef logic [$clog2(CPL_DEPTH) + 1:0] node_completion_count_t;
  node_completion_count_t node_completions_held;
  wire node_completion_forwarded = dut.rdiIntfNode.io_rxOut_valid &&
    dut.rdiIntfNode.io_rxOut_ready &&
    is_completion(opcode(packet_t'(dut.rdiIntfNode.io_rxOut_bits)));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) node_completions_held <= '0;
    else if (urRegAccess) begin
      node_completions_held <= '0;
    end else begin
      node_completions_held <= node_completions_held +
        node_completion_count_t'(lp_completion_accepted &&
            !lp_packet_unreachable) -
        node_completion_count_t'(node_completion_forwarded);
    end
  end

  assert_sideband_channel_completions_fit_into_rdi_node: assert property (
      pl_traffic_bounded && lp_cfg_first_phase &&
          is_completion(lp_cfg_opcode) |->
        node_completions_held < node_completion_count_t'(CPL_DEPTH)
  );

  // It eventually returns the other credits, unless it is stuck
  assume_sideband_channel_adapter_eventually_returns_credits: assume property (
      !adapter_keeps_credits |->
        s_eventually (rdi_txCreditReturn ||
          pl_cfg_credits_available ==
              $bits(pl_cfg_credits_available)'( CREDITS))
  );

  /////////////////
  // Arbitration //
  /////////////////
  wire lp_message_waiting = lp_messages_pending != '0 &&
      !lp_message_drop_unknown;

  // Answers to too many requests may not all fit
  wire remote_response_waiting = remote_response_queued && pl_traffic_bounded &&
    !remote_transfer_unreachable && !(remote_response_accepted &&
        lp_packet_unreachable);
  wire local_request_waiting =
    local_request_queued && !local_request_unreachable &&
        !local_request_is_loopback;

  // Message never waits for register accesses, except for one that is already
  // being sent
  packet_turn_props u_message_arbitration (
    .clk, .rst, .is_waiting(adapter_tx_allowed && lp_message_waiting),
      .granted(serializer_accepted_message),
    .other_granted(serializer_accepted_completion ||
        serializer_accepted_request));
  packet_turn_props u_completion_arbitration (
    .clk, .rst, .is_waiting(adapter_tx_allowed && remote_response_waiting),
      .granted(remote_response_sent),
    .other_granted(serializer_accepted_request));

  // Training logic and the Adapter take turns. A request behind one for
  // this die waits for that one first, which needs no turn on the link.
  packet_turn_props u_adapter_arbitration (
    .clk, .rst,
    .is_waiting(adapter_tx_allowed && (lp_message_waiting ||
        remote_response_waiting ||
                         local_request_waiting &&
                             loopback_requests_pending == '0)),
    .granted(serializer_accepted_message || serializer_accepted_completion ||
      serializer_accepted_request),
    .other_granted(serializer_accepted_ltsm_word));
  packet_turn_props u_ltsm_arbitration (
    .clk, .rst, .is_waiting(ltsm_tx_words_pending != '0),
        .granted(serializer_accepted_ltsm_word),
    .other_granted(serializer_accepted_message ||
        serializer_accepted_completion ||
      serializer_accepted_request));

  // Completion needs no credit, so it may pass a message that has none
  packet_turn_props #(.IDLE_CYCLES_TO_SETTLE(4)) u_pl_message_arbitration (
    .clk, .rst,
    .is_waiting(pl_traffic_bounded && pl_messages_pending != '0 &&
        !pl_messages_unknown &&
      pl_cfg_credits_available != '0),
    .granted(pl_cfg_message), .other_granted(pl_cfg_completion ||
        pl_cfg_request));
  packet_turn_props #(.OTHER_GRANT_KNOWN(1'b0), .IDLE_CYCLES_TO_SETTLE(4))
    u_pl_completion_arbitration (
    .clk, .rst,
    .is_waiting(pl_traffic_bounded && local_response_queued &&
        !local_response_unreachable),
    .granted(local_response_delivered), .other_granted(pl_cfg_request));

  // RAW mode clears what came from the link and brings no new packet, so the
  // requests of the old Link drain. The answers to our Adapter's own requests
  // go first and may hold one back for as long as the Adapter sends more. So
  // the phases of an answer and the cycle after it are not counted, which
  // covers all that one answer can add. Depends on the bounds in
  // assume_sideband_channel_tx_hold_bounded,
  // assume_message_credit_returned_within_limit and the rules on the credits of
  // requests.
  localparam int MAX_REQUEST_DRAIN_CYCLES = 136 + 6 * CREDITS;
  typedef logic [$clog2(MAX_REQUEST_DRAIN_CYCLES +
      1)-1:0] request_drain_cycle_t;
  wire raw_mode = !link_ctrl_txMode && !link_ctrl_rxMode && !linkReset;
  wire pl_completion_on_bus = rdi_out_valid && is_completion(pl_cfg_opcode);
  request_drain_cycle_t raw_mode_cycles_without_completion;
  logic pl_completion_absent_q;
  wire raw_mode_cycle_counts =
    pl_completion_absent_q && !(pl_cfg_first_phase && pl_completion_on_bus);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      raw_mode_cycles_without_completion <= '0;
      pl_completion_absent_q <= 1'b0;
    end else if (!raw_mode) begin
      raw_mode_cycles_without_completion <= '0;
      pl_completion_absent_q <= 1'b0;
    end else begin
      pl_completion_absent_q <= !pl_completion_on_bus;
      if (raw_mode_cycle_counts &&
        raw_mode_cycles_without_completion !=
          request_drain_cycle_t'(MAX_REQUEST_DRAIN_CYCLES)) begin
        raw_mode_cycles_without_completion <=
              raw_mode_cycles_without_completion + 1'b1;
      end
    end
  end

  assert_sideband_channel_no_old_request_after_drain_time: assert property (
      pl_traffic_bounded && raw_mode &&
        raw_mode_cycles_without_completion ==
            request_drain_cycle_t'(MAX_REQUEST_DRAIN_CYCLES) |->
          !pl_request_first_phase
  );

  cover_sideband_channel_request_delivered_in_raw_mode: cover property (
      pl_traffic_bounded && raw_mode &&
          raw_mode_cycles_without_completion != '0 &&
        pl_request_first_phase
  );

  // Our Adapter sends requests only while RDI is up, so it stops as RAW mode
  // begins. This number includes a margin. Then the answers that are still sent
  // are those inside, so their number is known. Counted from linkReset, no
  // phase of a request is on the bus after this many cycles.
  localparam int MAX_REQUEST_STOP_CYCLES = 64;
  localparam int RDI_PHASES = PACKET_BITS / NC_W;
  localparam int PHASES_PER_COMPLETION = RDI_PHASES + 1;
  localparam int MAX_COMPLETIONS_INSIDE = CPL_DEPTH + CREDITS + 2;
  localparam int MAX_RAW_DRAIN_CYCLES =
      MAX_REQUEST_DRAIN_CYCLES + MAX_REQUEST_STOP_CYCLES +
    PHASES_PER_COMPLETION * MAX_COMPLETIONS_INSIDE + RDI_PHASES;

  assume_sideband_channel_min_raw_mode_time: assume property (
      raw_mode_lasts && !tx_packet_mode_q && link_ctrl_txMode |->
        cycles_in_raw_mode == raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES)
  );

  // RDI isn't up in RAW mode, which stops them
  request_stop_props #(.ADAPTER_IS_DUT(1'b0)) u_request_stop (
    .clk, .rst, .rdi_sts,
    .request_starts(requests_stop_with_rdi && lp_cfg_first_phase &&
      is_any_request(lp_cfg_opcode)));

  assume_sideband_channel_rdi_down_in_raw_mode: assume property (
      !link_ctrl_txMode |-> !u_request_stop.is_link_up
  );

  assert_sideband_channel_inv_rdi_down_in_raw_mode: assert property (
      cycles_in_raw_mode == '0 || !u_request_stop.was_link_up
  );

  assert_sideband_channel_no_adapter_request_late_in_reset: assert property (
      requests_stop_with_rdi && !link_ctrl_txMode && !linkReset &&
        cycles_in_raw_mode >= raw_mode_cycle_t'(MAX_REQUEST_STOP_CYCLES) &&
            lp_cfg_first_phase |->
          !is_any_request(lp_cfg_opcode)
  );

  assert_sideband_channel_old_requests_drained_in_reset: assert property (
      pl_traffic_bounded && !link_ctrl_txMode &&
        cycles_in_raw_mode >= raw_mode_cycle_t'(MAX_RAW_DRAIN_CYCLES) |->
          !(rdi_out_valid && is_any_request(pl_cfg_opcode))
  );

  // Our Adapter relies on three guarantees as it leaves RESET. No request of
  // the old Link is sent to the Adapter in the last cycles before a new Link
  // appears, which is after the end of RESET at the earliest.
  localparam int MIN_REQUEST_GAP_CYCLES = 40;
  if (MAX_RAW_DRAIN_CYCLES + MIN_REQUEST_GAP_CYCLES > MIN_RAW_MODE_CYCLES ||
      MAX_RAW_DRAIN_CYCLES > IDLE_COUNT_START_CYCLE) begin : g_reset_too_short
    $fatal(1, "RESET is too short to send the old requests");
  end

  // Both queues are full of packets to drop, and one more is arriving
  localparam int MAX_COMPLETION_DROP_CYCLES =
      2 * (CREDITS + CPL_DEPTH) + RDI_PHASES;
  if (MAX_RAW_DRAIN_CYCLES > MAX_CYCLES_TO_RESPOND_IN_RESET ||
      MAX_CYCLES_TO_RESPOND_IN_RESET +
          MAX_COMPLETION_DROP_CYCLES > MIN_RAW_MODE_CYCLES) begin :
        g_answers_late
    $fatal(1, "The answers to old requests don't fit into RESET");
  end

  // Some bounds are fixed numbers that include the time that a packet of four
  // phases takes on lp_cfg or pl_cfg
  if (RDI_PHASES != 4) begin : g_other_width
    $fatal(1, "These bounds are only right for a 32 bit lp_cfg. ",
      "Work out anew CYCLES_PER_PACKET, CYCLES_FOR_INTERLEAVED_MESSAGE, ",
      "MAX_CYCLES_PER_PL_PACKET, MAX_CYCLES_TO_CLOCK_REQUEST, ",
      "MAX_CYCLES_TO_PL_CFG, MAX_MESSAGE_DELIVERY_CYCLES, ",
      "MAX_REQUEST_DRAIN_CYCLES and MAX_CYCLES_TO_RESPOND_IN_RESET.");
  end

  assert_sideband_channel_no_request_delivered_at_reset_end: assert property (
      link_traffic_bounded && !link_ctrl_txMode &&
        cycles_in_raw_mode >=
            raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES - MIN_REQUEST_GAP_CYCLES) |->
          !(rdi_out_valid && is_any_request(pl_cfg_opcode))
  );

  // All of the Adapter's credits are returned once it has sent nothing for a
  // while. It sends no request in RESET, and the credit of an older one is
  // returned with the answer. So the time is counted from when the requests
  // have stopped.
  localparam int MAX_CREDIT_RETURN_IN_RESET_CYCLES =
      MIN_RAW_MODE_CYCLES - MAX_REQUEST_STOP_CYCLES;
  raw_mode_cycle_t lp_cfg_idle_cycles;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lp_cfg_idle_cycles <= '0;
    else if (link_ctrl_txMode || linkReset || rdi_in_valid)
      lp_cfg_idle_cycles <= '0;
    else if (cycles_in_raw_mode >= raw_mode_cycle_t'(MAX_REQUEST_STOP_CYCLES) &&
             lp_cfg_idle_cycles !=
                 raw_mode_cycle_t'(MAX_CREDIT_RETURN_IN_RESET_CYCLES)) begin
      lp_cfg_idle_cycles <= lp_cfg_idle_cycles + 1'b1;
    end
  end

  assert_sideband_channel_reset_returns_credits: assert property (
      link_traffic_bounded &&
        lp_cfg_idle_cycles ==
            raw_mode_cycle_t'(MAX_CREDIT_RETURN_IN_RESET_CYCLES) |->
          lp_cfg_credits_available == $bits(lp_cfg_credits_available)'(CREDITS)
  );

  // Adapter may reuse every tag in the new Link. So a request that was
  // waiting when RESET began, or arrived after that, has its answer by the end
  // of RESET. It can't go to the link later either, as
  // assert_sideband_channel_local_request_sent_unchanged allows only waiting
  // requests to be sent.
  assert_sideband_channel_queued_requests_answered_in_reset: assert property (
      link_traffic_bounded && remote_unreachable_q && !urRegAccess |->
        local_request_state != REQUEST_QUEUED
  );

  // Answer of the old Link that is still inside is also delivered before
  // that or never, so it isn't mistaken for the answer to a new request
  assert_sideband_channel_no_old_completion_in_next_link: assert property (
      !urRegAccess && local_response_unreachable |->
        !link_traffic_bounded || !local_response_delivered
  );

  // Request arrives and is answered in RESET, and the next Link uses its tag
  // again. The time before the first Link looks the same and is not counted.
  logic link_end_seen, local_request_open_in_reset, answered_in_reset_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      link_end_seen <= 1'b0;
      local_request_open_in_reset <= 1'b0;
      answered_in_reset_seen <= 1'b0;
    end else begin
      link_end_seen <= link_end_seen || tx_packet_mode_q && linkReset;
      local_request_open_in_reset <= urRegAccess && !local_response_delivered &&
        (local_request_open_in_reset ||
          link_end_seen && local_request_accepted &&
              !local_request_is_loopback);
      answered_in_reset_seen <=
        answered_in_reset_seen ||
            local_request_open_in_reset && local_response_delivered;
    end
  end

  cover_sideband_channel_request_answered_in_reset: cover property (
      link_traffic_bounded && urRegAccess && local_request_open_in_reset &&
          local_response_delivered
  );

  cover_sideband_channel_tag_reused_after_reset: cover property (
      link_traffic_bounded && !urRegAccess && answered_in_reset_seen &&
          local_request_accepted
  );

  // Adapter has a credit available in at least this many cycles of each
  // RESET, whatever it sends, so what it still has for the old Link can be
  // sent. With the 32 credits of the chip, requests waiting for an answer can't
  // take them all. With 4 they could for most of a RESET, so that build isn't
  // covered here.
  localparam int MIN_CREDITED_CYCLES_IN_RESET = 40;
  localparam bit HAS_SPARE_CREDITS = CREDITS > 4 * MAX_REMOTE_REQUESTS;
  logic [$clog2(MIN_CREDITED_CYCLES_IN_RESET + 1)-1:0] credited_cycles_in_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) credited_cycles_in_reset <= '0;
    else if (link_ctrl_txMode || linkReset) credited_cycles_in_reset <= '0;
    else if (lp_cfg_credits_available != '0 &&
             credited_cycles_in_reset !=
               $bits(credited_cycles_in_reset)'(
                   MIN_CREDITED_CYCLES_IN_RESET)) begin
      credited_cycles_in_reset <= credited_cycles_in_reset + 1'b1;
    end
  end
  if (HAS_SPARE_CREDITS) begin : g_moves
    assert_sideband_channel_reset_allows_moves: assert property (
        link_traffic_bounded &&
            cycles_in_raw_mode == raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES) |->
          credited_cycles_in_reset ==
              $bits(credited_cycles_in_reset)'(MIN_CREDITED_CYCLES_IN_RESET)
    );
  end

  // Last word of the old Link is offered in the cycle of linkReset, still
  // as a packet. It counts as dropped, so the paths above fail if it is output.
  cover_sideband_channel_packet_offered_at_link_reset: cover property (
      linkReset && link_ctrl_rxMode && deserializer_valid &&
        deserializer_packet_mode && deserializer_ready
  );

  assert_sideband_channel_no_packet_received_in_raw_mode: assert property (
      raw_mode |-> !received_good_packet && !received_bad_packet
  );

  // Messages have priority over completions and completions over requests. So
  // one kind may wait for as long as the kinds before it keep arriving, and
  // only for them. Our own side occasionally sends no message for a while. This
  // is a condition on the traffic for the rules below, not a requirement on the
  // Adapter. The rules above state the priority without it. Each packet that is
  // inside as a pause begins takes two turns of the link at most, as the
  // training logic may have every other one. The queues of the messages and the
  // completions may be full, with our requests behind them.
  localparam int MESSAGE_PAUSE_SLOTS =
    2 * (CREDITS + CPL_DEPTH + MAX_REMOTE_REQUESTS) + 16;
  logic message_traffic_paused, request_traffic_paused;
  traffic_pause_props #(.PAUSE_SLOTS(MESSAGE_PAUSE_SLOTS),
      .SENT_WITHIN_PAUSE(1'b1))
    u_message_pause (
    .clk, .rst, .enable(traffic_pauses_enabled), .traffic_bounded(1'b1),
    .is_waiting(adapter_tx_allowed && remote_response_waiting),
    .new_packet_starts(lp_cfg_first_phase && is_message(lp_cfg_opcode)),
      .slot_available(serializer_ready),
    .pause_complete(message_traffic_paused));

  // Completions that we owe the remote go before our requests, and they
  // arrive as fast as the remote sends requests. Its mailbox has one request
  // open at a time, and more only after a timeout. That timeout is counted here
  // in packets that the link could take, and far more of those fit in it. The
  // remote receives the last answer only when all of it has been sent, which is
  // once the serializer is ready again.
  localparam int REMOTE_TIMEOUT_SLOTS = 2 * CREDITS + 64;
  logic completion_leaving;
  logic [$clog2(REMOTE_TIMEOUT_SLOTS + 1)-1:0] slots_since_remote_request;
  wire remote_request_timer_expired =
    slots_since_remote_request ==
        $bits(slots_since_remote_request)'(REMOTE_TIMEOUT_SLOTS);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      completion_leaving <= 1'b0;
      slots_since_remote_request <= '0;
    end else begin
      completion_leaving <=
        serializer_accepted_completion ||
            completion_leaving && !serializer_ready;
      if (received_request) slots_since_remote_request <= '0;
      else if (serializer_ready && !remote_request_timer_expired) begin
        slots_since_remote_request <= slots_since_remote_request + 1'b1;
      end
    end
  end

  assume_sideband_channel_remote_keeps_one_request_open: assume property (
      remote_sends_one_request && received_request |->
        remote_requests_pending == '0 && !completion_leaving ||
            remote_request_timer_expired
  );

  // So a request of ours only waits for our own messages, those of the training
  // logic included
  wire remote_has_one_request =
    remote_sends_one_request && link_traffic_bounded &&
        !remote_exceeds_request_limit;
  traffic_pause_props #(.PAUSE_SLOTS(REMOTE_TIMEOUT_SLOTS),
      .SENT_WITHIN_PAUSE(1'b1))
    u_request_pause (
    .clk, .rst, .enable(traffic_pauses_enabled),
        .traffic_bounded(remote_has_one_request),
    .is_waiting(adapter_tx_allowed && local_request_waiting),
    .new_packet_starts(ltsm_tx_accepted ||
        lp_cfg_first_phase && is_message(lp_cfg_opcode)),
    .slot_available(serializer_ready), .pause_complete(request_traffic_paused));

  // Once the Adapter pauses, all of its credits are returned, those of packets
  // with a wrong parity too. A request for this die that waits for its answer
  // is covered by assert_sideband_channel_loopback_request_eventually_answered,
  // and this rule applies from then on. It depends on
  // assume_link_serializer_input_ready_eventually and
  // assume_sideband_channel_tx_hold_bounded. A new RESET restarts the count, so
  // the credits are owed from the last RESET on.
  assert_sideband_channel_lp_cfg_credits_eventually_returned: assert property (
      !tx_hold_unbounded |->
        s_eventually (lp_cfg_credits_available ==
            $bits(lp_cfg_credits_available)'(CREDITS) ||
                      rdi_in_valid || adapter_tx_blocked && !urRegAccess ||
                      !urRegAccess && loopback_requests_pending != '0 ||
                          linkReset)
  );

  // Depends on assume_link_serializer_input_ready_eventually
  assert_sideband_channel_message_eventually_sent: assert property (
      adapter_tx_allowed && lp_message_waiting |->
        s_eventually (serializer_accepted_message || !adapter_tx_allowed)
  );

  // Depends on assume_link_serializer_input_ready_eventually and
  // assume_traffic_pause_comes
  assert_sideband_channel_request_eventually_sent: assert property (
      traffic_pauses_enabled && remote_has_one_request && adapter_tx_allowed &&
        local_request_waiting |->
            s_eventually (local_request_sent || !adapter_tx_allowed)
  );

  assert_sideband_channel_completion_eventually_sent: assert property (
      traffic_pauses_enabled && adapter_tx_allowed &&
          remote_response_waiting |->
        s_eventually (remote_response_sent || !adapter_tx_allowed)
  );

  // Depends on assume_link_serializer_input_ready_eventually
  assert_sideband_channel_ltsm_word_eventually_accepted: assert property (
      layer_in_valid |-> s_eventually (layer_in_ready || linkReset)
  );

  // Word is sent even if nothing follows it, as the training logic may have
  // to wait for the answer first. Depends on
  // assume_link_serializer_input_ready_eventually.
  assert_sideband_channel_ltsm_word_eventually_sent: assert property (
      ltsm_tx_words_pending != '0 |->
          s_eventually (serializer_accepted_ltsm_word || linkReset)
  );

  // Node of the RDI relies on this for every packet that it offers the
  // switch. While the remote is reachable the link eventually takes it,
  // otherwise it is dropped or answered. It depends on
  // assume_link_serializer_input_ready_eventually for the link, and on the
  // bound in assume_sideband_channel_tx_hold_bounded for the answers.
  wire node_packet_valid = dut.rdiIntfNode.io_rxOut_valid;
  wire node_packet_ready = dut.rdiIntfNode.io_rxOut_ready;

  assert_sideband_channel_node_packet_eventually_accepted: assert property (
      adapter_tx_allowed && node_packet_valid |->
        s_eventually (node_packet_ready || !node_packet_valid ||
            !adapter_tx_allowed)
  );

  assert_sideband_channel_node_packet_eventually_dropped: assert property (
      !tx_hold_unbounded && urRegAccess && node_packet_valid |->
        s_eventually (node_packet_ready || !node_packet_valid || !urRegAccess)
  );

  // Link closes before the remote becomes unreachable
  assert_sideband_channel_link_blocked_before_unreachable: assert property (
      adapter_tx_allowed |=> !urRegAccess
  );

  // None of these packets is for this die, so none continues without the link
  assert_sideband_channel_node_packets_target_remote_die: assert property (
      node_packet_valid |->
          dstid(dut.rdiIntfNode.io_rxOut_bits) >= ID_REMOTE_REQUEST
  );

  // Node of the RDI relies on these two as well, and the link's receiver
  // also relies on the last
  assert_sideband_channel_node_opcode_supported: assert property (
      dut.rdiIntfNode.io_txIn_valid |->
        is_known_opcode(opcode(dut.rdiIntfNode.io_txIn_bits))
  );

  assert_sideband_channel_flush_inputs_tied_low: assert property (
      !dut.rdiIntfNode.io_flushRequesterRegAccess &&
        !dut.rdiIntfNode.io_flushCompleterRegAccess &&
        !dut.rdiIntfNode.io_flushTxMessages && !dut.linkNode.io_flushRegAccess
  );

  // In the direction toward the Adapter no pause is needed, as the packets of
  // the link are far enough apart. The next three don't depend on any
  // eventuality, only on the bounds in
  // assume_sideband_channel_min_link_spacing,
  // assume_sideband_channel_tx_hold_bounded and
  // assume_message_credit_returned_within_limit. An Adapter that keeps the
  // credits of the requests can't stop them.
  assert_sideband_channel_message_eventually_delivered: assert property (
      pl_traffic_bounded && pl_messages_pending != '0 &&
          !pl_messages_unknown |->
        s_eventually (pl_cfg_message || pl_messages_unknown)
  );

  assert_sideband_channel_request_eventually_delivered: assert property (
      pl_traffic_bounded && loopback_requests_limited &&
          remote_request_queued &&
        !remote_transfer_unreachable |->
            s_eventually (remote_request_delivered || urRegAccess)
  );

  assert_sideband_channel_completion_eventually_delivered: assert property (
      pl_traffic_bounded && loopback_requests_limited &&
          local_response_queued &&
        !local_response_unreachable |->
            s_eventually (local_response_delivered || urRegAccess)
  );

  // Depends on no eventuality, only on the bound in
  // assume_sideband_channel_tx_hold_bounded
  assert_sideband_channel_unsupported_eventually_delivered: assert property (
      !tx_hold_unbounded && local_request_queued && urRegAccess |->
        s_eventually (local_response_delivered || local_request_sent ||
            !urRegAccess)
  );

  // Same while the remote is reachable, once the Adapter pauses. It may
  // wait behind a packet for the link, so it depends on
  // assume_link_serializer_input_ready_eventually too.
  assert_sideband_channel_loopback_request_eventually_answered: assert property
      (
      pl_traffic_bounded && local_request_queued &&
          local_request_is_loopback |->
        s_eventually (local_response_delivered || rdi_in_valid ||
          adapter_tx_blocked && !urRegAccess || linkReset)
  );

  // Message from the link for the training logic is offered soon. Depends on
  // no eventuality.
  assert_sideband_channel_ltsm_message_eventually_offered: assert property (
      pl_traffic_bounded && (ltsm_rx_messages_pending != '0 &&
          !ltsm_rx_messages_unknown ||
                  ltsm_rx_raw_words_pending != '0 &&
                      !ltsm_rx_raw_words_unknown) |->
        s_eventually (layer_out_valid || linkReset)
  );

  /////////////////////
  // Storage helpers //
  /////////////////////
  // These make the proofs above converge. Each one is proven by itself, and no
  // rule, assumption or cover uses one.
  typedef logic [$clog2(CPL_DEPTH):0] completion_level_t;

  // Only one target lets our Adapter use an id that is reserved
`ifdef RESERVED_IDS
  localparam bit RESERVED_ALLOWED = 1'b1;
`else
  localparam bit RESERVED_ALLOWED = 1'b0;
`endif

  // Whether the packet's id is one of the reserved ones, as in
  // lp_cfg_reserved_packet
  function automatic logic inv_has_reserved_id(packet_t packet);
    return is_any_request(opcode(packet)) ?
      dstid(packet) < ID_REMOTE_REQUEST && dstid(packet) != ID_PHY :
      dstid(packet) < ID_REMOTE_REQUEST || !has_defined_source(packet);
  endfunction
  logic [CREDITS-1:0] inv_message_is_reserved;
  for (genvar entry = 0; entry < CREDITS; entry++) begin : g_reserved_messages
    assign inv_message_is_reserved[entry] = RESERVED_ALLOWED &&
        inv_has_reserved_id(
      dut.rdiIntfNode.priorityQueue.queues_0.ram_ext.Memory[entry]);
  end
  logic [CPL_DEPTH-1:0] inv_completion_is_reserved;
  for (genvar entry = 0; entry < CPL_DEPTH; entry++)
  begin : g_reserved_completions
    assign inv_completion_is_reserved[entry] = RESERVED_ALLOWED &&
        inv_has_reserved_id(
      dut.rdiIntfNode.priorityQueue.queues_1.ram_ext.Memory[entry]);
  end
  logic [CREDITS-1:0] inv_request_is_reserved;
  for (genvar entry = 0; entry < CREDITS; entry++) begin : g_reserved_requests
    assign inv_request_is_reserved[entry] = RESERVED_ALLOWED &&
        inv_has_reserved_id(
      dut.rdiIntfNode.priorityQueue.queues_2.ram_ext.Memory[entry]);
  end

  // Packets from the RDI that wait for the switch, one queue for each kind
  logic [$clog2(CREDITS):0] inv_messages_from_rdi;
  logic [CREDITS-1:0] inv_message_from_rdi_valid;
  sideband_queue_inv #(.DEPTH(CREDITS), .HOLDS_MESSAGES(1'b1),
      .FROM_ADAPTER(1'b1))
    u_inv_from_rdi_messages (
    .clk, .rst, .reserved(inv_message_is_reserved),
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_0.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_0.deq_ptr_value),
    .maybe_full(dut.rdiIntfNode.priorityQueue.queues_0.maybe_full),
    .memory(dut.rdiIntfNode.priorityQueue.queues_0.ram_ext.Memory),
    .waiting(inv_messages_from_rdi),
    .slot_filled(inv_message_from_rdi_valid));
  logic [$clog2(CPL_DEPTH):0] inv_completions_from_rdi;
  logic [CPL_DEPTH-1:0] inv_completion_from_rdi_valid;
  sideband_queue_inv #(.DEPTH(CPL_DEPTH), .HOLDS_COMPLETIONS(1'b1),
    .FROM_ADAPTER(1'b1)) u_inv_from_rdi_completions (
    .clk, .rst, .reserved(inv_completion_is_reserved),
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_1.deq_ptr_value),
    .maybe_full(dut.rdiIntfNode.priorityQueue.queues_1.maybe_full),
    .memory(dut.rdiIntfNode.priorityQueue.queues_1.ram_ext.Memory),
    .waiting(inv_completions_from_rdi),
    .slot_filled(inv_completion_from_rdi_valid));
  logic [$clog2(CREDITS):0] inv_requests_from_rdi;
  logic [CREDITS-1:0] inv_request_from_rdi_valid;
  sideband_queue_inv #(.DEPTH(CREDITS), .HOLDS_REQUESTS(1'b1),
      .FROM_ADAPTER(1'b1))
    u_inv_from_rdi_requests (
    .clk, .rst, .reserved(inv_request_is_reserved),
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.deq_ptr_value),
    .maybe_full(dut.rdiIntfNode.priorityQueue.queues_2.maybe_full),
    .memory(dut.rdiIntfNode.priorityQueue.queues_2.ram_ext.Memory),
    .waiting(inv_requests_from_rdi), .slot_filled(inv_request_from_rdi_valid));
  logic [$clog2(CREDITS):0] inv_messages_to_rdi;
  logic [CREDITS-1:0] inv_message_to_rdi_valid;
  sideband_queue_inv #(.DEPTH(CREDITS),
      .HOLDS_MESSAGES(1'b1)) u_inv_to_rdi_messages (
    .clk, .rst, .enq_pointer(dut.rdiIntfNode.txQueues_0.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.txQueues_0.deq_ptr_value),
    .maybe_full(dut.rdiIntfNode.txQueues_0.maybe_full),
    .memory(dut.rdiIntfNode.txQueues_0.ram_ext.Memory),
    .waiting(inv_messages_to_rdi),
    .slot_filled(inv_message_to_rdi_valid));
  logic [$clog2(CPL_DEPTH):0] inv_completions_to_rdi;
  logic [CPL_DEPTH-1:0] inv_completion_to_rdi_valid;
  sideband_queue_inv #(.DEPTH(CPL_DEPTH), .HOLDS_COMPLETIONS(1'b1),
    .HOLDS_LOCAL_COMPLETIONS(1'b1)) u_inv_to_rdi_completions (
    .clk, .rst, .enq_pointer(dut.rdiIntfNode.txQueues_1.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.txQueues_1.deq_ptr_value),
    .maybe_full(dut.rdiIntfNode.txQueues_1.maybe_full),
    .memory(dut.rdiIntfNode.txQueues_1.ram_ext.Memory),
    .waiting(inv_completions_to_rdi),
        .slot_filled(inv_completion_to_rdi_valid));
  logic [$clog2(CREDITS):0] inv_requests_to_rdi;
  logic [CREDITS-1:0] inv_request_to_rdi_valid;
  sideband_queue_inv #(.DEPTH(CREDITS), .HOLDS_REQUESTS(1'b1),
    .ALLOWS_ANY_DESTINATION(1'b1)) u_inv_to_rdi_requests (
    .clk, .rst, .enq_pointer(dut.rdiIntfNode.txQueues_2.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.txQueues_2.deq_ptr_value),
    .maybe_full(dut.rdiIntfNode.txQueues_2.maybe_full),
    .memory(dut.rdiIntfNode.txQueues_2.ram_ext.Memory),
    .waiting(inv_requests_to_rdi), .slot_filled(inv_request_to_rdi_valid));
  logic [$clog2(CREDITS):0] inv_messages_from_link;
  logic [CREDITS-1:0] inv_message_from_link_valid;
  sideband_queue_inv #(.DEPTH(CREDITS), .HOLDS_MESSAGES(1'b1),
    .ALLOWS_ANY_DESTINATION(1'b1)) u_inv_from_link_messages (
    .clk, .rst, .enq_pointer(dut.linkNode.priorityQueue.queues_0.enq_ptr_value),
    .deq_pointer(dut.linkNode.priorityQueue.queues_0.deq_ptr_value),
    .maybe_full(dut.linkNode.priorityQueue.queues_0.maybe_full),
    .memory(dut.linkNode.priorityQueue.queues_0.ram_ext.Memory),
    .waiting(inv_messages_from_link),
    .slot_filled(inv_message_from_link_valid));
  logic [$clog2(CPL_DEPTH):0] inv_completions_from_link;
  logic [CPL_DEPTH-1:0] inv_completion_from_link_valid;
  sideband_queue_inv #(.DEPTH(CPL_DEPTH), .HOLDS_COMPLETIONS(1'b1),
    .ALLOWS_ANY_DESTINATION(1'b1)) u_inv_from_link_completions (
    .clk, .rst, .enq_pointer(dut.linkNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_pointer(dut.linkNode.priorityQueue.queues_1.deq_ptr_value),
    .maybe_full(dut.linkNode.priorityQueue.queues_1.maybe_full),
    .memory(dut.linkNode.priorityQueue.queues_1.ram_ext.Memory),
    .waiting(inv_completions_from_link),
    .slot_filled(inv_completion_from_link_valid));
  logic [$clog2(CPL_DEPTH):0] inv_undefined_completions_from_link;
  wire [$clog2(CPL_DEPTH):0] inv_routable_completions_from_link =
    inv_completions_from_link - inv_undefined_completions_from_link;
  logic [$clog2(CREDITS):0] inv_requests_from_link;
  logic [CREDITS-1:0] inv_request_from_link_valid;
  sideband_queue_inv #(.DEPTH(CREDITS), .HOLDS_REQUESTS(1'b1),
    .ALLOWS_ANY_DESTINATION(1'b1)) u_inv_from_link_requests (
    .clk, .rst, .enq_pointer(dut.linkNode.priorityQueue.queues_2.enq_ptr_value),
    .deq_pointer(dut.linkNode.priorityQueue.queues_2.deq_ptr_value),
    .maybe_full(dut.linkNode.priorityQueue.queues_2.maybe_full),
    .memory(dut.linkNode.priorityQueue.queues_2.ram_ext.Memory),
    .waiting(inv_requests_from_link),
        .slot_filled(inv_request_from_link_valid));

  // Queues for a fourth kind stay empty
  assert_sideband_channel_inv_fourth_rdi_queue_unused: assert property (
      !dut.rdiIntfNode.priorityQueue.queues_3.maybe_full &&
      dut.rdiIntfNode.priorityQueue.queues_3.enq_ptr_value ==
        dut.rdiIntfNode.priorityQueue.queues_3.deq_ptr_value
  );

  assert_sideband_channel_inv_fourth_pl_queue_unused: assert property (
      !dut.rdiIntfNode.txQueues_3.maybe_full &&
      dut.rdiIntfNode.txQueues_3.enq_ptr_value ==
        dut.rdiIntfNode.txQueues_3.deq_ptr_value
  );

  assert_sideband_channel_inv_fourth_link_queue_unused: assert property (
      !dut.linkNode.priorityQueue.queues_3.maybe_full &&
      dut.linkNode.priorityQueue.queues_3.enq_ptr_value ==
        dut.linkNode.priorityQueue.queues_3.deq_ptr_value
  );

  // Packet that arrives on the RDI, assembled phase by phase, and complete
  // in the cycle after its last phase
  packet_t inv_collector_bits;
  assign inv_collector_bits = {
    dut.rdiIntfNode.deserializer.dataReg_3,
    dut.rdiIntfNode.deserializer.dataReg_2,
    dut.rdiIntfNode.deserializer.dataReg_1,
    dut.rdiIntfNode.deserializer.dataReg_0};
  logic inv_packet_collected;
  packet_t inv_collected_packet;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) inv_packet_collected <= 1'b0;
    else inv_packet_collected <= lp_cfg_last_phase;
  end
  always_ff @(posedge clk) inv_collected_packet <= lp_cfg_packet;

  assert_sideband_channel_inv_collector_active_with_packet: assert property (
      dut.rdiIntfNode.deserializer.inProgress == (lp_cfg_packet_open ||
          inv_packet_collected)
  );

  assert_sideband_channel_inv_collector_length_not_zero: assert property (
      dut.rdiIntfNode.deserializer.lastBeat != '0
  );

  assert_sideband_channel_inv_collector_phase_matches: assert property (
      dut.rdiIntfNode.deserializer.beatCounter == u_lp_cfg_bus.phase
  );
  for (genvar phase = 0; phase < PACKET_BITS / NC_W; phase++) begin : g_phase
    assert_sideband_channel_inv_collector_bits_match: assert property (
        u_lp_cfg_bus.phase <= $bits(u_lp_cfg_bus.phase)'(phase) ||
          inv_collector_bits[phase * NC_W +: NC_W] ==
          u_lp_cfg_bus.packet_q[phase * NC_W +: NC_W]
    );

    // Phases that haven't arrived are clear in the packet that the checker
    // collects
    assert_sideband_channel_inv_collector_unused_phases_zero: assert property (
        u_lp_cfg_bus.phase > $bits(u_lp_cfg_bus.phase)'(phase) ||
          u_lp_cfg_bus.packet_q[phase * NC_W +: NC_W] == '0
    );
  end

  assert_sideband_channel_inv_collector_opcode_matches: assert property (
      !lp_cfg_packet_open || is_known_opcode(u_lp_cfg_bus.opcode_q) &&
        u_lp_cfg_bus.opcode_q == opcode(u_lp_cfg_bus.packet_q)
  );

  assert_sideband_channel_inv_collector_header_only_length: assert property (
      u_lp_cfg_bus.phase < $bits(u_lp_cfg_bus.phase)'(SERIAL_BITS / NC_W) ||
        has_data(u_lp_cfg_bus.opcode_q)
  );

  assert_sideband_channel_inv_collector_length_matches_opcode: assert property (
      !(lp_cfg_packet_open || inv_packet_collected) ||
        dut.rdiIntfNode.deserializer.lastBeat ==
          (has_data(inv_packet_collected ? opcode(inv_collected_packet) :
                    u_lp_cfg_bus.opcode_q) ? '1 :
           $bits(u_lp_cfg_bus.phase)'(SERIAL_BITS / NC_W - 1))
  );

  // What the assumptions state about the packet as it arrived
  wire opcode_t inv_collected_opcode = opcode(inv_collected_packet);

  assert_sideband_channel_inv_collected_packet_legal: assert property (
      !inv_packet_collected || is_known_opcode(inv_collected_opcode) &&
        (!parity_good(inv_collected_packet) ||
         (inv_has_reserved_id(inv_collected_packet) ? RESERVED_ALLOWED :
          is_any_request(inv_collected_opcode) ?
            !is_dms(inv_collected_opcode) ||
                dstid(inv_collected_packet) == ID_PHY :
            dstid(inv_collected_packet) == ID_REMOTE_ADAPTER) &&
         (!has_data_32(inv_collected_opcode) ||
          inv_collected_packet[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0))
  );

  assert_sideband_channel_inv_collected_source_not_phy: assert property (
      !inv_packet_collected || !parity_good(inv_collected_packet) ||
        dstid(inv_collected_packet) < ID_REMOTE_REQUEST ||
        srcid(inv_collected_packet) != ID_PHY
  );

  assert_sideband_channel_inv_collected_packet_not_overlapped: assert property (
      !inv_packet_collected || !lp_cfg_packet_open
  );

  assert_sideband_channel_inv_collected_packet_matches: assert property (
      !inv_packet_collected ||
          sent_part(inv_collector_bits) == inv_collected_packet
  );

  // Only a completion that arrived while the remote was unreachable is
  // discarded, and its mark is cleared with it
  logic inv_collected_when_unreachable;
  always_ff @(posedge clk) inv_collected_when_unreachable <=
      lp_packet_unreachable;

  assert_sideband_channel_inv_collector_invalid_flag_reason: assert property (
      !dut.rdiIntfNode.deserializer.invalidatePacket ||
        inv_packet_collected && is_completion(inv_collected_opcode) &&
          inv_collected_when_unreachable ||
        lp_cfg_packet_open && is_completion(u_lp_cfg_bus.opcode_q) &&
            lp_packet_unreachable
  );

  assert_sideband_channel_inv_collector_invalid_flag_set: assert property (
      dut.rdiIntfNode.deserializer.invalidatePacket ||
        !(inv_packet_collected && is_completion(inv_collected_opcode) &&
          inv_collected_when_unreachable) &&
        !(lp_cfg_packet_open && is_completion(u_lp_cfg_bus.opcode_q) &&
            lp_packet_unreachable_q)
  );

  // Node counts the requests in its queue
  assert_sideband_channel_inv_req_count_matches_queue: assert property (
      dut.rdiIntfNode.queuedRegRequestCount == inv_requests_from_rdi
  );

  // Packet that is sent on the RDI. The serializer keeps only the part
  // still to be sent, so this holds all of it.
  packet_t inv_outgoing_packet_q;
  always_ff @(posedge clk) begin
    if (pl_cfg_first_phase)
      inv_outgoing_packet_q <= dut.rdiIntfNode.serializer.dataReg;
  end
  wire packet_t inv_outgoing_packet =
    pl_cfg_packet_open ?
        inv_outgoing_packet_q : dut.rdiIntfNode.serializer.dataReg;
  wire opcode_t inv_outgoing_opcode = opcode(inv_outgoing_packet);

  assert_sideband_channel_inv_outgoing_active_with_valid: assert property (
      dut.rdiIntfNode.serializer.inProgress == rdi_out_valid
  );

  assert_sideband_channel_inv_outgoing_phase_zero_when_idle: assert property (
      rdi_out_valid || u_pl_cfg_bus.phase == '0
  );

  assert_sideband_channel_inv_outgoing_checker_idle_state: assert property (
      pl_cfg_packet_open || u_pl_cfg_bus.packet_q == '0
  );

  assert_sideband_channel_inv_outgoing_header_only_length: assert property (
      u_pl_cfg_bus.phase < $bits(u_pl_cfg_bus.phase)'(SERIAL_BITS / NC_W) ||
        has_data(inv_outgoing_opcode)
  );

  assert_sideband_channel_inv_outgoing_phase_matches: assert property (
      dut.rdiIntfNode.serializer.beatCounter == u_pl_cfg_bus.phase
  );

  assert_sideband_channel_inv_outgoing_bits_match: assert property (
      !rdi_out_valid || rdi_out_bits ==
        dut.rdiIntfNode.serializer.dataReg[NC_W-1:0]
  );
  for (genvar phase = 1; phase < PACKET_BITS / NC_W; phase++) begin : g_left
    localparam int LEFT = PACKET_BITS - phase * NC_W;

    assert_sideband_channel_inv_outgoing_remaining_phases_match: assert property
        (
        u_pl_cfg_bus.phase != $bits(u_pl_cfg_bus.phase)'(phase) ||
          dut.rdiIntfNode.serializer.dataReg[LEFT-1:0] ==
            inv_outgoing_packet_q[PACKET_BITS-1 -: LEFT]
    );

    assert_sideband_channel_inv_outgoing_sent_phases_match: assert property (
        u_pl_cfg_bus.phase != $bits(u_pl_cfg_bus.phase)'(phase) ||
          u_pl_cfg_bus.packet_q ==
              packet_t'(inv_outgoing_packet_q[phase*NC_W-1:0])
    );
  end

  assert_sideband_channel_inv_outgoing_opcode_matches: assert property (
      !pl_cfg_packet_open || u_pl_cfg_bus.opcode_q == inv_outgoing_opcode
  );

  assert_sideband_channel_inv_outgoing_opcode_supported: assert property (
      !rdi_out_valid || is_known_opcode(inv_outgoing_opcode)
  );

  assert_sideband_channel_inv_outgoing_length_matches_opcode: assert property (
      !rdi_out_valid || dut.rdiIntfNode.serializer.lastBeat ==
        (has_data(inv_outgoing_opcode) ? '1 :
         $bits(u_pl_cfg_bus.phase)'(SERIAL_BITS / NC_W - 1))
  );

  assert_sideband_channel_inv_outgoing_control_parity_correct: assert property (
      !rdi_out_valid ||
          inv_outgoing_packet[CP_BIT] == ^inv_outgoing_packet[CP_BIT-1:0]
  );

  assert_sideband_channel_inv_outgoing_data_parity_correct: assert property (
      !rdi_out_valid ||
          inv_outgoing_packet[DP_BIT] == (has_data(inv_outgoing_opcode) &&
        ^inv_outgoing_packet[PACKET_BITS-1:SERIAL_BITS])
  );

  assert_sideband_channel_inv_outgoing_short_data_padded: assert property (
      !rdi_out_valid || !has_data_32(inv_outgoing_opcode) ||
        inv_outgoing_packet[PACKET_BITS-1 -: SHORT_DATA_BITS] == '0
  );

  assert_sideband_channel_inv_outgoing_message_ids_legal: assert property (
      !rdi_out_valid || !is_message(inv_outgoing_opcode) ||
        dstid(inv_outgoing_packet) == ID_REMOTE_ADAPTER &&
            has_defined_source(inv_outgoing_packet)
  );

  // Credit is spent as the packet is loaded, a cycle before its first phase
  assert_sideband_channel_inv_outgoing_credit_count_matches: assert property (
      COUNT_WIDTH'(dut.rdiIntfNode.txCreditCounter) ==
        COUNT_WIDTH'(pl_cfg_credits_available) -
        COUNT_WIDTH'(pl_cfg_first_phase && !is_completion(pl_cfg_opcode))
  );

  assert_sideband_channel_inv_pl_cfg_credits_bounded: assert property (
      pl_cfg_credits_available <= $bits(pl_cfg_credits_available)'(CREDITS)
  );

  // Adapter's credits are held by the Adapter, in flight back to it, or
  // attached to a packet. A header with a wrong CP returns its credit in the
  // next cycle, before the data.
  logic inv_bad_header_parity_q, inv_credit_returned_early;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inv_bad_header_parity_q <= 1'b0;
      inv_credit_returned_early <= 1'b0;
    end else begin
      inv_bad_header_parity_q <= lp_cfg_bad_control_parity &&
          !lp_cfg_last_phase;
      inv_credit_returned_early <= inv_bad_header_parity_q ||
        inv_credit_returned_early && !inv_packet_collected;
    end
  end
  wire packet_t inv_collected_header =
    inv_packet_collected ? inv_collected_packet : u_lp_cfg_bus.packet_q;

  assert_sideband_channel_inv_bad_header_after_header_phases: assert property (
      !inv_bad_header_parity_q || !inv_packet_collected && lp_cfg_packet_open &&
        u_lp_cfg_bus.phase == $bits(u_lp_cfg_bus.phase)'(SERIAL_BITS / NC_W)
  );

  assert_sideband_channel_inv_early_credit_reason: assert property (
      (inv_bad_header_parity_q ||
          inv_credit_returned_early) == ((inv_packet_collected ||
          u_lp_cfg_bus.phase >=
              $bits(u_lp_cfg_bus.phase)'(SERIAL_BITS / NC_W)) &&
        has_data(opcode(inv_collected_header)) &&
        inv_collected_header[CP_BIT] != control_parity(inv_collected_header))
  );

  // Node checks the CP in the clock after the header's last phase, and
  // holds a wrong result until the packet is over
  logic inv_last_header_phase_q;
  always_ff @(posedge clk) begin
    inv_last_header_phase_q <= !rst && rdi_in_valid &&
      u_lp_cfg_bus.phase == $bits(u_lp_cfg_bus.phase)'(SERIAL_BITS / NC_W - 1);
  end

  assert_sideband_channel_inv_header_phase_position: assert property (
      !inv_last_header_phase_q ||
          (inv_packet_collected ? !has_data(opcode(inv_collected_packet)) :
        lp_cfg_packet_open &&
          u_lp_cfg_bus.phase == $bits(u_lp_cfg_bus.phase)'(SERIAL_BITS / NC_W))
  );

  assert_sideband_channel_inv_early_credit_after_header: assert property (
      (!inv_bad_header_parity_q || inv_last_header_phase_q) &&
        (!inv_credit_returned_early || !inv_last_header_phase_q)
  );

  assert_sideband_channel_inv_node_header_state_matches: assert property (
      dut.rdiIntfNode.deserializer.headerIn == inv_last_header_phase_q &&
        (!lp_cfg_packet_open && !inv_packet_collected ||
         dut.rdiIntfNode.deserializer.headerBad == inv_credit_returned_early)
  );
  wire inv_collected_packet_holds_credit = inv_packet_collected &&
      !inv_credit_returned_early &&
    !is_completion(opcode(inv_collected_packet));
  wire inv_open_packet_holds_credit = lp_cfg_packet_open &&
      !inv_credit_returned_early &&
    !is_completion(lp_cfg_opcode);

  assert_sideband_channel_inv_lp_cfg_credits_conserved: assert property (
      COUNT_WIDTH'(CREDITS) == COUNT_WIDTH'(lp_cfg_credits_available) +
        COUNT_WIDTH'(dut.rdiIntfNode.rxCreditsPending) +
        COUNT_WIDTH'(inv_messages_from_rdi) +
        COUNT_WIDTH'(inv_requests_from_rdi) +
        COUNT_WIDTH'(inv_collected_packet_holds_credit) +
            COUNT_WIDTH'(inv_open_packet_holds_credit)
  );

  // Where the messages of each path are
  wire inv_skid_buffer_full = !dut.linkNode.skidBuffer.bypassReg;
  packet_t inv_skid_buffer_packet;
  assign inv_skid_buffer_packet =
      dut.linkNode.skidBuffer.dataReg[PACKET_BITS-1:0];
  wire inv_skid_buffer_has_message = inv_skid_buffer_full &&
    is_message(opcode(inv_skid_buffer_packet)) &&
    dstid(inv_skid_buffer_packet) == ID_REMOTE_ADAPTER;
  wire inv_message_collected = inv_packet_collected &&
      parity_good(inv_collected_packet) &&
    is_message(opcode(inv_collected_packet));

  assert_sideband_channel_inv_message_history_matches: assert property (
      lp_message_history[0] == inv_message_collected
  );

  // Packet has two phases at least
  assert_sideband_channel_inv_message_history_spacing: assert property (
      (lp_message_history & (lp_message_history >> 1)) == '0
  );

  assert_sideband_channel_inv_unknown_drop_only_with_recent_message: assert
      property (
      cycles_unreachable == '0 || lp_message_drop_unknown_q ||
          lp_message_history == '0
  );

  // While the remote is unreachable a message leaves the queue in each cycle,
  // and at most one arrives every other cycle. So the queue empties.
  localparam int MIN_DRAIN_CYCLES = 3;
  wire [COUNT_WIDTH-1:0] inv_message_drain_cycles_remaining =
    {inv_messages_from_rdi + 3'(lp_message_history[0]), !lp_message_history[0]};

  assert_sideband_channel_inv_message_queue_drains_in_time: assert property (
      !urRegAccess ||
          inv_message_drain_cycles_remaining <=
          COUNT_WIDTH'(MIN_DRAIN_CYCLES) ||
        (COUNT_WIDTH + 1)'(inv_message_drain_cycles_remaining) +
            (COUNT_WIDTH + 1)'(
          cycles_unreachable) <= (COUNT_WIDTH + 1)'(MESSAGE_DRAIN_CYCLES + 1)
  );

  assert_sideband_channel_inv_messages_dropped_when_unreachable: assert property
      (
      cycles_unreachable <= $bits(cycles_unreachable)'(MESSAGE_DRAIN_CYCLES) ||
        inv_messages_from_rdi <= $bits(inv_messages_from_rdi)'(
          lp_message_history[1])
  );

  // When idle the link side is empty, and while the remote is unreachable only
  // the training logic fills it again
  assert_sideband_channel_inv_skid_buffer_when_unreachable: assert property (
      !urRegAccess || !inv_skid_buffer_full ||
          inv_skid_buffer_packet == SBINIT_PATTERN_WORD ||
        is_message(opcode(inv_skid_buffer_packet)) &&
        dstid(inv_skid_buffer_packet) == ID_REMOTE_PHY
  );

  wire inv_ltsm_tx_buffer_full = !dut.layerInBuffer.bypassReg;
  packet_t inv_ltsm_tx_buffer_word;
  assign inv_ltsm_tx_buffer_word = dut.layerInBuffer.dataReg[PACKET_BITS-1:0];

  assert_sideband_channel_inv_ltsm_tx_buffer_word_legal: assert property (
      !inv_ltsm_tx_buffer_full ||
          inv_ltsm_tx_buffer_word == SBINIT_PATTERN_WORD ||
        is_message(opcode(inv_ltsm_tx_buffer_word)) &&
        dstid(inv_ltsm_tx_buffer_word) == ID_REMOTE_PHY
  );

  assert_sideband_channel_inv_skid_buffer_packet_legal: assert property (
      !inv_skid_buffer_full || inv_skid_buffer_packet == SBINIT_PATTERN_WORD ||
        is_known_opcode(opcode(inv_skid_buffer_packet)) &&
        dstid(inv_skid_buffer_packet) >= ID_REMOTE_REQUEST &&
        (is_any_request(opcode(inv_skid_buffer_packet)) ||
         dstid(inv_skid_buffer_packet) == ID_REMOTE_ADAPTER ||
         is_message(opcode(inv_skid_buffer_packet)) &&
         dstid(inv_skid_buffer_packet) == ID_REMOTE_PHY)
  );

  // Switch drops a packet whose sender is a reserved id
  assert_sideband_channel_inv_skid_buffer_source_defined: assert property (
      !inv_skid_buffer_full || inv_skid_buffer_packet == SBINIT_PATTERN_WORD ||
        is_any_request(opcode(inv_skid_buffer_packet)) ||
            has_defined_source(inv_skid_buffer_packet)
  );

  assert_sideband_channel_inv_skid_buffer_ltsm_word_legal: assert property (
      !inv_skid_buffer_full || inv_skid_buffer_packet == SBINIT_PATTERN_WORD ||
        (srcid(inv_skid_buffer_packet) == ID_PHY) ==
          (is_message(opcode(inv_skid_buffer_packet)) &&
            dstid(inv_skid_buffer_packet) == ID_REMOTE_PHY)
  );

  // Word that waits in RAW mode belongs to the training logic, as the
  // Adapter's words wait for the end of that mode
  assert_sideband_channel_inv_skid_buffer_raw_mode_word: assert property (
      !inv_skid_buffer_full || serializer_mode ||
          inv_skid_buffer_packet == SBINIT_PATTERN_WORD ||
        srcid(inv_skid_buffer_packet) == ID_PHY
  );

  // Origin of the word on the link
  assert_sideband_channel_inv_serializer_word_origin_known: assert property (
      !serializer_sending ||
          dut.linkNode.sendingFromPhy_r == last_sent_is_ltsm_word
  );

  assert_sideband_channel_inv_serializer_sending_history: assert property (
      dut.linkNode.io_ctrl_phyTxLeft_REG == (serializer_sending_q &&
          last_sent_is_ltsm_word)
  );

  assert_sideband_channel_inv_ltsm_tx_source_is_phy: assert property (
      !inv_ltsm_tx_buffer_full ||
          inv_ltsm_tx_buffer_word == SBINIT_PATTERN_WORD ||
        srcid(inv_ltsm_tx_buffer_word) == ID_PHY
  );

  assert_sideband_channel_inv_link_side_empty_when_all_sent: assert property (
      !all_packets_sent_q || !link_ctrl_freezeAcceptingPackets ||
        !inv_skid_buffer_full && !inv_ltsm_tx_buffer_full && !layer_in_valid
  );

  // RESET begins once all is sent, and nothing more arrives. In RAW mode the
  // reset has cleared what came from the link, and no packet follows
  assert_sideband_channel_inv_raw_mode_word_only_in_raw_mode: assert property (
      deserializer_mode == link_ctrl_rxMode
  );

  assert_sideband_channel_inv_raw_mode_word_arrival_known: assert property (
      !packet_mode_seen || link_ctrl_rxMode
  );

  assert_sideband_channel_inv_raw_mode_link_queues_empty: assert property (
      packet_mode_seen || inv_messages_from_link == '0 &&
        inv_requests_from_link == '0 && inv_completions_from_link == '0
  );

  assert_sideband_channel_inv_no_ltsm_word_leaves_at_reset: assert property (
      !linkReset || !inv_skid_buffer_full && !inv_ltsm_tx_buffer_full
  );

  assert_sideband_channel_inv_pattern_words_match_buffers: assert property (
      pattern_words_pending ==
        COUNT_WIDTH'(inv_skid_buffer_full &&
            inv_skid_buffer_packet == SBINIT_PATTERN_WORD) +
        COUNT_WIDTH'(inv_ltsm_tx_buffer_full &&
            inv_ltsm_tx_buffer_word == SBINIT_PATTERN_WORD)
  );

  assert_sideband_channel_inv_pattern_words_before_messages: assert property (
      (!inv_ltsm_tx_buffer_full ||
          inv_ltsm_tx_buffer_word != SBINIT_PATTERN_WORD ||
       u_pattern_exit.was_pattern[0]) &&
        (!inv_skid_buffer_full ||
            inv_skid_buffer_packet != SBINIT_PATTERN_WORD ||
         u_pattern_exit.was_pattern[inv_ltsm_tx_buffer_full])
  );

  // Messages from the link wait in one queue, whether for the Adapter, for
  // the training logic, or with an id of no layer
  localparam int PACKET_TARGETS = 3;
  typedef logic [COUNT_WIDTH-1:0] slot_count_t;
  slot_count_t inv_packets_ahead_by_target [PACKET_TARGETS][CREDITS];
  slot_count_t inv_packets_by_target [PACKET_TARGETS];

  // Position of the tracked packet of each kind, which is assigned further
  // down
  logic [PACKET_TARGETS-1:0] inv_tracked_packet_in_link_queue;
  logic [$clog2(CREDITS)-1:0] inv_tracked_link_queue_slot [PACKET_TARGETS];
  for (genvar target = 0; target < PACKET_TARGETS; target++) begin : g_target
    function automatic logic is_packet_for_target(packet_t packet);
      automatic logic known = has_defined_source(packet);
      return target == 0 ? known && dstid(packet) == ID_REMOTE_ADAPTER :
        target == 1 ? known && dstid(packet) == ID_REMOTE_PHY :
        !known || !(dstid(packet) inside {ID_REMOTE_ADAPTER, ID_REMOTE_PHY});
    endfunction
    logic [CREDITS-1:0] packet_is_for_target;
    for (genvar entry = 0; entry < CREDITS; entry++) begin : g_entry
      assign packet_is_for_target[entry] = is_packet_for_target(
        dut.linkNode.priorityQueue.queues_0.ram_ext.Memory[entry]);
    end
    queue_order_inv #(.DEPTH(CREDITS), .NUMBER_WIDTH(COUNT_WIDTH)) u_inv_order (
      .clk, .rst,
      .enq_pointer(dut.linkNode.priorityQueue.queues_0.enq_ptr_value),
      .deq_pointer(dut.linkNode.priorityQueue.queues_0.deq_ptr_value),
      .waiting(inv_messages_from_link),
      .clear(dut.linkNode.priorityQueue.queues_0.reset),
      .enter(dut.linkNode.priorityQueue.queues_0.io_enq_valid &&
             dut.linkNode.priorityQueue.queues_0.io_enq_ready),
      .entering_is_kind(is_packet_for_target(
        dut.linkNode.priorityQueue.queues_0.io_enq_bits)),
      .leave(dut.linkNode.priorityQueue.queues_0.io_deq_valid &&
             dut.linkNode.priorityQueue.queues_0.io_deq_ready),
      .leaving_is_kind(is_packet_for_target(
        dut.linkNode.priorityQueue.queues_0.io_deq_bits)),
      .kind(packet_is_for_target),
        .tracked_packet_present(inv_tracked_packet_in_link_queue[target]),
      .tracked_slot(inv_tracked_link_queue_slot[target]),
      .older_count(inv_packets_ahead_by_target[target]),
      .total_count(inv_packets_by_target[target]));
  end

  function automatic logic inv_is_unroutable_completion(packet_t packet);
    return dstid(packet) != ID_REMOTE_ADAPTER || !has_defined_source(packet);
  endfunction
  logic [CPL_DEPTH-1:0] inv_completion_is_unroutable;
  for (genvar entry = 0; entry < CPL_DEPTH; entry++) begin : g_completion
    assign inv_completion_is_unroutable[entry] =
        inv_is_unroutable_completion(packet_t'(
      dut.linkNode.priorityQueue.queues_1.ram_ext.Memory[entry]));
  end
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH($clog2(CPL_DEPTH) + 1))
    u_inv_completion_order (
    .clk, .rst,
    .enq_pointer(dut.linkNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_pointer(dut.linkNode.priorityQueue.queues_1.deq_ptr_value),
    .waiting(inv_completions_from_link),
    .clear(dut.linkNode.priorityQueue.queues_1.reset),
    .enter(dut.linkNode.priorityQueue.queues_1.io_enq_valid &&
           dut.linkNode.priorityQueue.queues_1.io_enq_ready),
    .entering_is_kind(inv_is_unroutable_completion(packet_t'(
      dut.linkNode.priorityQueue.queues_1.io_enq_bits))),
    .leave(dut.linkNode.priorityQueue.queues_1.io_deq_valid &&
           dut.linkNode.priorityQueue.queues_1.io_deq_ready),
    .leaving_is_kind(inv_is_unroutable_completion(packet_t'(
      dut.linkNode.priorityQueue.queues_1.io_deq_bits))),
    .kind(inv_completion_is_unroutable), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_undefined_completions_from_link));

  // Stalls for our Adapter are in the same queue and then in the RDI queue,
  // together with the answers
  function automatic logic inv_is_stall_for_adapter(packet_t packet);
    return is_stall_completion(packet) && !inv_is_unroutable_completion(packet);
  endfunction
  logic [CPL_DEPTH-1:0] inv_link_slot_has_stall, inv_rdi_slot_has_stall;
  stall_count_t inv_stalls_ahead_in_link_queue [CPL_DEPTH];
  stall_count_t inv_stalls_ahead_in_rdi_queue [CPL_DEPTH];
  stall_count_t inv_stalls_from_link, inv_stalls_to_rdi;
  logic inv_tracked_stall_in_link_queue, inv_tracked_stall_in_rdi_queue;
  logic [$clog2(CPL_DEPTH)-1:0] inv_tracked_stall_link_slot,
      inv_tracked_stall_rdi_slot;
  for (genvar entry = 0; entry < CPL_DEPTH; entry++) begin : g_stall
    assign inv_link_slot_has_stall[entry] = inv_is_stall_for_adapter(packet_t'(
      dut.linkNode.priorityQueue.queues_1.ram_ext.Memory[entry]));
    assign inv_rdi_slot_has_stall[entry] = is_stall_completion(packet_t'(
      dut.rdiIntfNode.txQueues_1.ram_ext.Memory[entry]));
  end
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH(STALL_COUNT_WIDTH))
    u_inv_link_stall_order (
    .clk, .rst,
    .enq_pointer(dut.linkNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_pointer(dut.linkNode.priorityQueue.queues_1.deq_ptr_value),
    .waiting(inv_completions_from_link),
    .clear(dut.linkNode.priorityQueue.queues_1.reset),
    .enter(dut.linkNode.priorityQueue.queues_1.io_enq_valid &&
           dut.linkNode.priorityQueue.queues_1.io_enq_ready),
    .entering_is_kind(inv_is_stall_for_adapter(packet_t'(
      dut.linkNode.priorityQueue.queues_1.io_enq_bits))),
    .leave(dut.linkNode.priorityQueue.queues_1.io_deq_valid &&
           dut.linkNode.priorityQueue.queues_1.io_deq_ready),
    .leaving_is_kind(inv_is_stall_for_adapter(packet_t'(
      dut.linkNode.priorityQueue.queues_1.io_deq_bits))),
    .kind(inv_link_slot_has_stall),
    .tracked_packet_present(inv_tracked_stall_in_link_queue &&
        !pl_stalls_unknown),
    .tracked_slot(inv_tracked_stall_link_slot),
    .older_count(inv_stalls_ahead_in_link_queue),
        .total_count(inv_stalls_from_link));
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH(STALL_COUNT_WIDTH))
    u_inv_rdi_stall_order (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.txQueues_1.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.txQueues_1.deq_ptr_value),
    .waiting(inv_completions_to_rdi), .clear(1'b0),
    .enter(dut.rdiIntfNode.txQueues_1.io_enq_valid &&
           dut.rdiIntfNode.txQueues_1.io_enq_ready),
    .entering_is_kind(is_stall_completion(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_enq_bits))),
    .leave(dut.rdiIntfNode.txQueues_1.io_deq_valid &&
           dut.rdiIntfNode.txQueues_1.io_deq_ready),
    .leaving_is_kind(is_stall_completion(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_deq_bits))),
    .kind(inv_rdi_slot_has_stall),
    .tracked_packet_present(inv_tracked_stall_in_rdi_queue &&
        !pl_stalls_unknown),
    .tracked_slot(inv_tracked_stall_rdi_slot),
    .older_count(inv_stalls_ahead_in_rdi_queue),
        .total_count(inv_stalls_to_rdi));

  // Answers among them have a count of their own, as a difference of two
  // counts is hard on the solver
  function automatic logic inv_is_response_for_adapter(packet_t packet);
    return !is_stall_completion(packet) &&
        !inv_is_unroutable_completion(packet);
  endfunction
  logic [CPL_DEPTH-1:0] inv_link_slot_has_response, inv_rdi_slot_has_response;
  stall_count_t inv_responses_from_link, inv_responses_to_rdi;
  for (genvar entry = 0; entry < CPL_DEPTH; entry++) begin : g_up_answer
    assign inv_link_slot_has_response[entry] =
        inv_is_response_for_adapter(packet_t'(
      dut.linkNode.priorityQueue.queues_1.ram_ext.Memory[entry]));
    assign inv_rdi_slot_has_response[entry] = !inv_rdi_slot_has_stall[entry];
  end
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH(STALL_COUNT_WIDTH))
    u_inv_link_answer_order (
    .clk, .rst,
    .enq_pointer(dut.linkNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_pointer(dut.linkNode.priorityQueue.queues_1.deq_ptr_value),
    .waiting(inv_completions_from_link),
    .clear(dut.linkNode.priorityQueue.queues_1.reset),
    .enter(dut.linkNode.priorityQueue.queues_1.io_enq_valid &&
           dut.linkNode.priorityQueue.queues_1.io_enq_ready),
    .entering_is_kind(inv_is_response_for_adapter(packet_t'(
      dut.linkNode.priorityQueue.queues_1.io_enq_bits))),
    .leave(dut.linkNode.priorityQueue.queues_1.io_deq_valid &&
           dut.linkNode.priorityQueue.queues_1.io_deq_ready),
    .leaving_is_kind(inv_is_response_for_adapter(packet_t'(
      dut.linkNode.priorityQueue.queues_1.io_deq_bits))),
    .kind(inv_link_slot_has_response), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_responses_from_link));
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH(STALL_COUNT_WIDTH))
    u_inv_rdi_answer_order (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.txQueues_1.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.txQueues_1.deq_ptr_value),
    .waiting(inv_completions_to_rdi), .clear(1'b0),
    .enter(dut.rdiIntfNode.txQueues_1.io_enq_valid &&
           dut.rdiIntfNode.txQueues_1.io_enq_ready),
    .entering_is_kind(!is_stall_completion(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_enq_bits))),
    .leave(dut.rdiIntfNode.txQueues_1.io_deq_valid &&
           dut.rdiIntfNode.txQueues_1.io_deq_ready),
    .leaving_is_kind(!is_stall_completion(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_deq_bits))),
    .kind(inv_rdi_slot_has_response), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_responses_to_rdi));
  wire inv_stall_on_pl_cfg = rdi_out_valid &&
      is_stall_completion(inv_outgoing_packet);

  // Channel's own answers are not Stalls, and they name no sender
  for (genvar entry = 0; entry < CPL_DEPTH; entry++) begin : g_stall_sender
    assert_sideband_channel_inv_stall_has_defined_source: assert property (
        !inv_completion_to_rdi_valid[entry] || !inv_rdi_slot_has_stall[entry] ||
          has_defined_source(packet_t'(
            dut.rdiIntfNode.txQueues_1.ram_ext.Memory[entry]))
    );
  end

  assert_sideband_channel_inv_stall_on_pl_cfg_has_defined_source: assert
      property (
      !inv_stall_on_pl_cfg || has_defined_source(inv_outgoing_packet)
  );
  wire stall_count_t inv_stalls_ahead_of_link_queue =
    stall_count_t'(inv_stall_on_pl_cfg) + inv_stalls_to_rdi;

  // Positions of each path. Positions in a queue are its entries unchanged,
  // as each position records how many packets of the path are ahead of it.
  localparam int LP_MESSAGE_SLOTS = CREDITS + 2;
  logic [LP_MESSAGE_SLOTS-1:0] inv_lp_slot_valid;
  packet_t inv_lp_slot_packet [LP_MESSAGE_SLOTS];
  localparam int PL_MESSAGE_SLOTS = 2 * CREDITS + 1;
  logic [PL_MESSAGE_SLOTS-1:0] inv_pl_slot_valid;
  packet_t inv_pl_slot_packet [PL_MESSAGE_SLOTS];
  localparam int LTSM_RX_BUFFER_DEPTH = 2;
  localparam int LTSM_RX_SLOTS = LTSM_RX_BUFFER_DEPTH + CREDITS;
  logic [LTSM_RX_SLOTS-1:0] inv_ltsm_rx_slot_valid;
  logic [LTSM_RX_BUFFER_DEPTH-1:0] inv_ltsm_rx_buffer_valid;
  packet_t inv_ltsm_rx_slot_packet [LTSM_RX_SLOTS];
  localparam int RAW_WORD_SLOTS = LTSM_RX_BUFFER_DEPTH + 1;
  logic [RAW_WORD_SLOTS-1:0] inv_raw_word_slot_valid;
  packet_t inv_raw_word_slot_bits [RAW_WORD_SLOTS];
  logic [LTSM_RX_BUFFER_DEPTH-1:0] inv_ltsm_rx_buffer_is_raw;
  localparam int LTSM_TX_SLOTS = 2;
  logic [LTSM_TX_SLOTS-1:0] inv_ltsm_tx_slot_valid;
  packet_t inv_ltsm_tx_slot_word [LTSM_TX_SLOTS];

  // Packets of the path ahead of each position, and the total
  slot_count_t inv_lp_messages_ahead [LP_MESSAGE_SLOTS];
  slot_count_t inv_pl_messages_ahead [PL_MESSAGE_SLOTS];
  slot_count_t inv_ltsm_messages_ahead [LTSM_RX_SLOTS];
  slot_count_t inv_raw_words_ahead [RAW_WORD_SLOTS];
  slot_count_t inv_ltsm_tx_words_ahead [LTSM_TX_SLOTS];
  wire slot_count_t inv_lp_messages_queued =
      slot_count_t'(inv_lp_slot_valid[0]) +
    slot_count_t'(inv_messages_from_rdi);
  wire slot_count_t inv_lp_messages_inside =
    inv_lp_messages_queued + slot_count_t'(inv_message_collected);
  wire slot_count_t inv_pl_messages_queued =
      slot_count_t'(inv_pl_slot_valid[0]) +
    slot_count_t'(inv_messages_to_rdi);
  wire slot_count_t inv_pl_messages_inside =
      inv_pl_messages_queued + inv_packets_by_target[0];
  wire slot_count_t inv_ltsm_messages_buffered =
    slot_count_t'(inv_ltsm_rx_slot_valid[0]) +
      slot_count_t'(inv_ltsm_rx_slot_valid[1]);
  wire slot_count_t inv_ltsm_messages_inside =
    inv_ltsm_messages_buffered + inv_packets_by_target[1];
  wire slot_count_t inv_raw_words_inside =
    inv_raw_words_ahead[LTSM_RX_BUFFER_DEPTH] +
      slot_count_t'(inv_raw_word_slot_valid[LTSM_RX_BUFFER_DEPTH]);
  wire slot_count_t inv_ltsm_tx_words_inside =
    inv_ltsm_tx_words_ahead[1] + slot_count_t'(inv_ltsm_tx_slot_valid[1]);
  assign inv_lp_messages_ahead[0] = '0;
  assign inv_lp_messages_ahead[LP_MESSAGE_SLOTS-1] = inv_lp_messages_queued;
  assign inv_pl_messages_ahead[0] = '0;
  assign inv_ltsm_messages_ahead[0] = '0;
  assign inv_ltsm_messages_ahead[1] = slot_count_t'(inv_ltsm_rx_slot_valid[0]);
  assign inv_raw_words_ahead[0] = '0;
  assign inv_raw_words_ahead[1] = slot_count_t'(inv_raw_word_slot_valid[0]);
  assign inv_raw_words_ahead[LTSM_RX_BUFFER_DEPTH] = inv_raw_words_ahead[1] +
    slot_count_t'(inv_raw_word_slot_valid[1]);
  assign inv_ltsm_tx_words_ahead[0] = '0;
  assign inv_ltsm_tx_words_ahead[1] = slot_count_t'(inv_ltsm_tx_slot_valid[0]);
  for (genvar entry = 0; entry < CREDITS; entry++) begin : g_before
    wire [$clog2(CREDITS)-1:0] lp_queue_distance = $clog2(CREDITS)'(entry) -
      dut.rdiIntfNode.priorityQueue.queues_0.deq_ptr_value;
    wire [$clog2(CREDITS)-1:0] pl_queue_distance = $clog2(CREDITS)'(entry) -
      dut.rdiIntfNode.txQueues_0.deq_ptr_value;
    assign inv_lp_messages_ahead[1 + entry] =
      slot_count_t'(inv_lp_slot_valid[0]) + slot_count_t'(lp_queue_distance);
    assign inv_pl_messages_ahead[1 + entry] =
      slot_count_t'(inv_pl_slot_valid[0]) + slot_count_t'(pl_queue_distance);
    assign inv_pl_messages_ahead[1 + CREDITS + entry] =
      inv_pl_messages_queued + inv_packets_ahead_by_target[0][entry];
    assign inv_ltsm_messages_ahead[LTSM_RX_BUFFER_DEPTH + entry] =
      inv_ltsm_messages_buffered + inv_packets_ahead_by_target[1][entry];
  end
  always_comb begin
    inv_lp_slot_valid[0] = inv_skid_buffer_has_message;
    inv_lp_slot_packet[0] = sent_part(inv_skid_buffer_packet);
    inv_lp_slot_valid[LP_MESSAGE_SLOTS-1] = inv_message_collected;
    inv_lp_slot_packet[LP_MESSAGE_SLOTS-1] = inv_collected_packet;
    inv_pl_slot_valid[0] = rdi_out_valid && is_message(inv_outgoing_opcode);
    inv_pl_slot_packet[0] = sent_part(inv_outgoing_packet);
    inv_ltsm_tx_slot_valid[0] =
      inv_skid_buffer_full &&
        (inv_skid_buffer_packet == SBINIT_PATTERN_WORD ||
          is_message(opcode(inv_skid_buffer_packet)) &&
            dstid(inv_skid_buffer_packet) == ID_REMOTE_PHY);
    inv_ltsm_tx_slot_word[0] = as_sent(inv_skid_buffer_packet);
    inv_ltsm_tx_slot_valid[1] = inv_ltsm_tx_buffer_full;
    inv_ltsm_tx_slot_word[1] = as_sent(inv_ltsm_tx_buffer_word);
    for (int slot = 0; slot < LTSM_RX_BUFFER_DEPTH; slot++) begin
      inv_ltsm_rx_buffer_valid[slot] = 2'(slot) <
        {dut.layerOutBuffer.maybe_full && dut.layerOutBuffer.enq_ptr_value ==
           dut.layerOutBuffer.deq_ptr_value,
         dut.layerOutBuffer.enq_ptr_value ^ dut.layerOutBuffer.deq_ptr_value};
      {inv_ltsm_rx_slot_packet[slot], inv_ltsm_rx_buffer_is_raw[slot]} =
        dut.layerOutBuffer.ram_ext.Memory[
          dut.layerOutBuffer.deq_ptr_value ^ 1'(slot)];
      inv_raw_word_slot_bits[slot] = lower_half(inv_ltsm_rx_slot_packet[slot]);
      inv_ltsm_rx_slot_packet[slot] = sent_part(inv_ltsm_rx_slot_packet[slot]);
      inv_raw_word_slot_valid[slot] =
        inv_ltsm_rx_buffer_valid[slot] && inv_ltsm_rx_buffer_is_raw[slot];
      inv_ltsm_rx_slot_valid[slot] = inv_ltsm_rx_buffer_valid[slot] &&
        !inv_ltsm_rx_buffer_is_raw[slot];
    end
    inv_raw_word_slot_valid[LTSM_RX_BUFFER_DEPTH] = dut.linkNode.rawValid;
    inv_raw_word_slot_bits[LTSM_RX_BUFFER_DEPTH] =
        packet_t'(dut.linkNode.rawData);
    for (int entry = 0; entry < CREDITS; entry++) begin
      automatic packet_t packet;
      inv_lp_slot_valid[1 + entry] = inv_message_from_rdi_valid[entry];
      inv_lp_slot_packet[1 + entry] = sent_part(
        dut.rdiIntfNode.priorityQueue.queues_0.ram_ext.Memory[entry]);
      inv_pl_slot_valid[1 + entry] = inv_message_to_rdi_valid[entry];
      inv_pl_slot_packet[1 + entry] = sent_part(
        dut.rdiIntfNode.txQueues_0.ram_ext.Memory[entry]);
      packet = dut.linkNode.priorityQueue.queues_0.ram_ext.Memory[entry];
      inv_pl_slot_valid[1 + CREDITS + entry] =
          inv_message_from_link_valid[entry] &&
        has_defined_source(packet) && dstid(packet) == ID_REMOTE_ADAPTER;
      inv_pl_slot_packet[1 + CREDITS + entry] = sent_part(packet);
      inv_ltsm_rx_slot_valid[LTSM_RX_BUFFER_DEPTH + entry] =
        inv_message_from_link_valid[entry] && has_defined_source(packet) &&
          dstid(packet) == ID_REMOTE_PHY;
      inv_ltsm_rx_slot_packet[LTSM_RX_BUFFER_DEPTH + entry] = sent_part(packet);
    end
  end
  for (genvar slot = 0; slot < LTSM_RX_BUFFER_DEPTH; slot++) begin : g_out
    assert_sideband_channel_inv_ltsm_rx_buffer_kind_legal: assert property (
        !inv_ltsm_rx_buffer_valid[slot] || inv_ltsm_rx_buffer_is_raw[slot] ||
          dstid(inv_ltsm_rx_slot_packet[slot]) == ID_REMOTE_PHY &&
          has_defined_source(inv_ltsm_rx_slot_packet[slot]) &&
          is_message(opcode(inv_ltsm_rx_slot_packet[slot]))
    );
  end

  // Reset clears the queues from the link. What had left them advances in
  // each cycle, so a quiet output means that nothing is left.
  assert_sideband_channel_inv_link_queues_cleared_in_reset: assert property (
      !none_received_since_reset || inv_messages_from_link == '0 &&
        inv_requests_from_link == '0 && inv_completions_from_link == '0 &&
        !dut.linkNode.rawValid
  );

  // Packet that owes a flag is still in a queue from the link, and once
  // nothing else moves one leaves those queues in each cycle
  assert_sideband_channel_inv_route_flags_match_packets: assert property (
      route_flags_pending ==
          flag_count_t'(inv_undefined_completions_from_link) +
        flag_count_t'(inv_packets_by_target[2])
  );

  assert_sideband_channel_inv_route_flags_cleared: assert property (
      all_paths_idle_cycles < flag_count_t'(2) || rdi_out_valid ||
          layer_out_valid ||
        inv_ltsm_rx_buffer_valid == '0 &&
        flag_count_t'(inv_messages_to_rdi) +
          flag_count_t'(inv_requests_to_rdi) +
          flag_count_t'(inv_completions_to_rdi) <= flag_count_t'(2)
  );

  // Answer to a request for this die goes first and costs one cycle. It is
  // on the RDI in the next one, or the clocks stop, and the count restarts.
  assert_sideband_channel_inv_route_flag_follows_packet: assert property (
      inv_messages_from_link == '0 && inv_completions_from_link == '0 ||
        rdi_out_valid || layer_out_valid ||
        all_paths_idle_cycles + flag_count_t'(inv_messages_from_link) +
          flag_count_t'(inv_completions_from_link) <
            flag_count_t'(MAX_CYCLES_TO_FLAG_ROUTE - 2) +
              flag_count_t'(inv_completions_to_rdi != '0)
  );

  assert_sideband_channel_inv_pl_path_empty_after_idle: assert property (
      !none_received_since_reset || pl_idle_cycles == '0 || rdi_out_valid ||
        inv_messages_to_rdi == '0 && inv_requests_to_rdi == '0
  );

  assert_sideband_channel_inv_ltsm_rx_path_empty_after_idle: assert property (
      !none_received_since_reset || ltsm_rx_idle_cycles == '0 ||
          layer_out_valid ||
        inv_ltsm_rx_buffer_valid == '0
  );

  // In RAW mode no packet arrives after that reset, so only RAW words move
  assert_sideband_channel_inv_raw_mode_no_word_waits: assert property (
      link_ctrl_rxMode || inv_messages_from_link == '0 &&
        inv_requests_from_link == '0 && inv_completions_from_link == '0
  );

  assert_sideband_channel_inv_raw_mode_idle_state: assert property (
      link_ctrl_rxMode || ltsm_rx_idle_cycles == '0 || layer_out_valid ||
        inv_ltsm_rx_buffer_valid == '0
  );

  assert_sideband_channel_inv_raw_mode_word_wait_consistent: assert property (
      raw_word_delay_cycles == '0 || (raw_word_delay_cycles == 1 ?
        dut.linkNode.rawValid && inv_ltsm_rx_buffer_valid == '0 &&
          inv_messages_from_link == '0 && inv_requests_from_link == '0 &&
          inv_completions_from_link == '0 :
        inv_ltsm_rx_buffer_valid[0] && inv_ltsm_rx_buffer_is_raw[0])
  );

  // RAW word frees its slot before the link can deliver the next one, as it
  // goes before the packets that wait and the training logic is quick
  localparam int MAX_RAW_WORD_CYCLES_IN_SLOT = 3;

  assert_sideband_channel_inv_raw_mode_word_wait_bounded: assert property (
      32'(u_ltsm_rx_handshake.wait_cycles) <=
          u_ltsm_rx_handshake.MAX_WAIT_CYCLES
  );

  assert_sideband_channel_inv_raw_mode_word_not_stalled: assert property (
      !u_deserializer_pins.offer_pending || deserializer_packet_mode
  );

  assert_sideband_channel_inv_raw_mode_words_move: assert property (
      !dut.linkNode.rawValid || 32'(u_deserializer_pins.cycles_since_packet) +
        (&inv_ltsm_rx_buffer_valid ?
            (u_ltsm_rx_handshake.wait_cycles == '0 ? 2 : 1) : 0) <=
          MAX_RAW_WORD_CYCLES_IN_SLOT
  );

  // Each word in the buffer leaves after at most two cycles, the RAW word as
  // well as the one before it. So it has left before the link delivers the next
  // word.
  for (genvar slot = 0; slot < LTSM_RX_BUFFER_DEPTH; slot++) begin : g_raw_gone
    assert_sideband_channel_inv_raw_mode_word_leaves_in_time: assert property (
        !inv_raw_word_slot_valid[slot] ||
            32'(u_deserializer_pins.cycles_since_packet) +
          (slot + 1) * (u_ltsm_rx_handshake.MAX_WAIT_CYCLES + 1) <=
            u_deserializer_pins.MIN_PACKET_SPACING +
                32'(u_ltsm_rx_handshake.wait_cycles)
    );
  end
  packet_places_inv #(.SLOTS(LP_MESSAGE_SLOTS), .WIDTH(MSG_W),
    .PACKET_COUNT_WIDTH(COUNT_WIDTH), .CHECK_CONTENT(1'b0)) u_inv_down_message (
    .clk, .rst, .path_in_sync(!urRegAccess && !lp_message_drop_unknown),
    .slot_has_path_packet(inv_lp_slot_valid), .bits(inv_lp_slot_packet),
    .older_count(inv_lp_messages_ahead), .total_count(inv_lp_messages_inside),
    .held(u_lp_message_path.held),
    .followed(u_lp_message_path.followed), .ahead(u_lp_message_path.ahead_q),
    .expected(u_lp_message_path.expected_q));
  packet_places_inv #(.SLOTS(PL_MESSAGE_SLOTS), .WIDTH(MSG_W),
    .PACKET_COUNT_WIDTH(COUNT_WIDTH), .CHECK_CONTENT(1'b0)) u_inv_up_message (
    .clk, .rst, .path_in_sync(!pl_messages_unknown),
        .slot_has_path_packet(inv_pl_slot_valid),
    .bits(inv_pl_slot_packet),
    .older_count(inv_pl_messages_ahead), .total_count(inv_pl_messages_inside),
    .held(u_pl_message_path.held), .followed(u_pl_message_path.followed),
    .ahead(u_pl_message_path.ahead_q), .expected(u_pl_message_path.expected_q));
  packet_places_inv #(.SLOTS(LTSM_TX_SLOTS), .WIDTH(MSG_W),
    .PACKET_COUNT_WIDTH(COUNT_WIDTH)) u_inv_layer_in (
    .clk, .rst, .path_in_sync(1'b1),
        .slot_has_path_packet(inv_ltsm_tx_slot_valid),
    .bits(inv_ltsm_tx_slot_word),
    .older_count(inv_ltsm_tx_words_ahead),
        .total_count(inv_ltsm_tx_words_inside),
    .held(u_ltsm_tx_path.held),
    .followed(u_ltsm_tx_path.followed), .ahead(u_ltsm_tx_path.ahead_q),
    .expected(u_ltsm_tx_path.expected_q));
  packet_places_inv #(.SLOTS(LTSM_RX_SLOTS), .WIDTH(MSG_W),
    .PACKET_COUNT_WIDTH(COUNT_WIDTH), .CHECK_CONTENT(1'b0)) u_inv_layer_out (
    .clk, .rst, .path_in_sync(!ltsm_rx_messages_unknown),
      .slot_has_path_packet(inv_ltsm_rx_slot_valid),
    .bits(inv_ltsm_rx_slot_packet),
    .older_count(inv_ltsm_messages_ahead),
        .total_count(inv_ltsm_messages_inside),
    .held(u_ltsm_rx_path.held),
    .followed(u_ltsm_rx_path.followed), .ahead(u_ltsm_rx_path.ahead_q),
    .expected(u_ltsm_rx_path.expected_q));
  packet_places_inv #(.SLOTS(RAW_WORD_SLOTS), .WIDTH(MSG_W),
    .PACKET_COUNT_WIDTH(COUNT_WIDTH)) u_inv_layer_raw (
    .clk, .rst, .path_in_sync(!ltsm_rx_raw_words_unknown),
      .slot_has_path_packet(inv_raw_word_slot_valid),
    .bits(inv_raw_word_slot_bits),
    .older_count(inv_raw_words_ahead), .total_count(inv_raw_words_inside),
    .held(u_ltsm_rx_raw_path.held),
    .followed(u_ltsm_rx_raw_path.followed), .ahead(u_ltsm_rx_raw_path.ahead_q),
    .expected(u_ltsm_rx_raw_path.expected_q));

  // Picked packet of each long path, tracked from position to position. A
  // message of the Adapter is complete, then in a queue, then in the skid
  // buffer
  wire inv_lp_tracking_enabled = !urRegAccess && !lp_message_drop_unknown;
  wire inv_tracked_lp_message_received =
    inv_lp_tracking_enabled && lp_cfg_message && start_tracking_lp_message &&
      !u_lp_message_path.followed;
  logic inv_tracked_lp_message_collected, inv_tracked_lp_message_in_skid_buffer;
  logic inv_tracked_lp_message_in_queue, inv_tracked_lp_message_leaves_queue;
  logic [$clog2(CREDITS)-1:0] inv_tracked_lp_message_slot;
  always_ff @(posedge clk or posedge rst) begin
    if (rst || !inv_lp_tracking_enabled) begin
      inv_tracked_lp_message_collected <= 1'b0;
      inv_tracked_lp_message_in_skid_buffer <= 1'b0;
    end else begin
      inv_tracked_lp_message_collected <= inv_tracked_lp_message_received;
      inv_tracked_lp_message_in_skid_buffer <=
        inv_tracked_lp_message_leaves_queue ? inv_skid_buffer_has_message ||
          !serializer_accepted_message :
          inv_tracked_lp_message_in_skid_buffer && !serializer_accepted_message;
    end
  end
  followed_packet_inv #(.DEPTH(CREDITS)) u_inv_down_follow (
    .clk, .rst, .clear(!inv_lp_tracking_enabled),
        .enter(inv_tracked_lp_message_collected),
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_0.enq_ptr_value),
    .deq(dut.rdiIntfNode.priorityQueue.queues_0.io_deq_valid &&
         dut.rdiIntfNode.priorityQueue.queues_0.io_deq_ready),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_0.deq_ptr_value),
    .memory(dut.rdiIntfNode.priorityQueue.queues_0.ram_ext.Memory),
    .slot_has_path_packet(inv_message_from_rdi_valid),
    .expected(u_lp_message_path.expected_q),
        .is_waiting(inv_tracked_lp_message_in_queue),
    .slot(inv_tracked_lp_message_slot),
        .leaves_queue(inv_tracked_lp_message_leaves_queue));

  assert_sideband_channel_inv_position_lp_message_unique: assert property (
      !inv_lp_tracking_enabled ||
        $onehot0({inv_tracked_lp_message_collected,
            inv_tracked_lp_message_in_queue,
          inv_tracked_lp_message_in_skid_buffer}) &&
            u_lp_message_path.followed ==
              (inv_tracked_lp_message_collected ||
                  inv_tracked_lp_message_in_queue ||
                inv_tracked_lp_message_in_skid_buffer)
  );

  assert_sideband_channel_inv_position_lp_message_collected: assert property (
      !inv_lp_tracking_enabled || !inv_tracked_lp_message_collected ||
        inv_lp_slot_valid[LP_MESSAGE_SLOTS-1] &&
          inv_lp_slot_packet[LP_MESSAGE_SLOTS-1] == u_lp_message_path.expected_q
  );

  assert_sideband_channel_inv_position_lp_message_in_skid_buffer: assert
      property (
      !inv_lp_tracking_enabled || !inv_tracked_lp_message_in_skid_buffer ||
          inv_lp_slot_valid[0] &&
        inv_lp_slot_packet[0] == u_lp_message_path.expected_q
  );

  // As many packets are ahead of it as ahead of its position
  assert_sideband_channel_inv_position_lp_message_ahead: assert property (
      !inv_lp_tracking_enabled || !u_lp_message_path.followed ||
          u_lp_message_path.ahead_q ==
        (inv_tracked_lp_message_in_skid_buffer ?
            '0 : inv_tracked_lp_message_collected ?
          inv_lp_messages_queued :
              inv_lp_messages_ahead[1 + 32'(inv_tracked_lp_message_slot)])
  );

  // Message for the Adapter goes from the link queue to the RDI queue and
  // then out, phase by phase
  wire inv_tracked_pl_message_received = !pl_messages_unknown &&
      received_adapter_message &&
    start_tracking_pl_message && !u_pl_message_path.followed;
  logic inv_tracked_pl_message_in_link_queue,
      inv_tracked_pl_message_leaves_link_queue;
  logic inv_tracked_pl_message_in_rdi_queue,
      inv_tracked_pl_message_leaves_rdi_queue,
    inv_tracked_pl_message_on_pl_cfg;
  logic [$clog2(CREDITS)-1:0] inv_tracked_pl_message_link_slot,
      inv_tracked_pl_message_rdi_slot;
  always_ff @(posedge clk or posedge rst) begin
    if (rst || pl_messages_unknown) begin
      inv_tracked_pl_message_on_pl_cfg <= 1'b0;
    end else begin
      inv_tracked_pl_message_on_pl_cfg <=
        inv_tracked_pl_message_leaves_rdi_queue ||
          inv_tracked_pl_message_on_pl_cfg && !pl_cfg_message;
    end
  end
  followed_packet_inv #(.DEPTH(CREDITS)) u_inv_up_link_follow (
    .clk, .rst, .clear(pl_messages_unknown),
        .enter(inv_tracked_pl_message_received),
    .enq_pointer(dut.linkNode.priorityQueue.queues_0.enq_ptr_value),
    .deq(dut.linkNode.priorityQueue.queues_0.io_deq_valid &&
         dut.linkNode.priorityQueue.queues_0.io_deq_ready),
    .deq_pointer(dut.linkNode.priorityQueue.queues_0.deq_ptr_value),
    .memory(dut.linkNode.priorityQueue.queues_0.ram_ext.Memory),
    .slot_has_path_packet(inv_pl_slot_valid[1 + CREDITS +: CREDITS]),
    .expected(u_pl_message_path.expected_q),
        .is_waiting(inv_tracked_pl_message_in_link_queue),
    .slot(inv_tracked_pl_message_link_slot),
      .leaves_queue(inv_tracked_pl_message_leaves_link_queue));
  followed_packet_inv #(.DEPTH(CREDITS)) u_inv_up_rdi_follow (
    .clk, .rst, .clear(pl_messages_unknown),
        .enter(inv_tracked_pl_message_leaves_link_queue),
    .enq_pointer(dut.rdiIntfNode.txQueues_0.enq_ptr_value),
    .deq(dut.rdiIntfNode.txQueues_0.io_deq_valid &&
         dut.rdiIntfNode.txQueues_0.io_deq_ready),
    .deq_pointer(dut.rdiIntfNode.txQueues_0.deq_ptr_value),
    .memory(dut.rdiIntfNode.txQueues_0.ram_ext.Memory),
    .slot_has_path_packet(inv_pl_slot_valid[1 +: CREDITS]),
    .expected(u_pl_message_path.expected_q),
        .is_waiting(inv_tracked_pl_message_in_rdi_queue),
    .slot(inv_tracked_pl_message_rdi_slot),
        .leaves_queue(inv_tracked_pl_message_leaves_rdi_queue));
  assign inv_tracked_packet_in_link_queue[0] =
    inv_tracked_pl_message_in_link_queue && !pl_messages_unknown;
  assign inv_tracked_link_queue_slot[0] = inv_tracked_pl_message_link_slot;

  assert_sideband_channel_inv_position_pl_message_unique: assert property (
    pl_messages_unknown ||
    $onehot0({inv_tracked_pl_message_in_link_queue,
        inv_tracked_pl_message_in_rdi_queue,
      inv_tracked_pl_message_on_pl_cfg}) &&
        u_pl_message_path.followed ==
          (inv_tracked_pl_message_in_link_queue ||
              inv_tracked_pl_message_in_rdi_queue ||
            inv_tracked_pl_message_on_pl_cfg));

  assert_sideband_channel_inv_position_pl_message_on_pl_cfg: assert property (
      pl_messages_unknown || !inv_tracked_pl_message_on_pl_cfg ||
        inv_pl_slot_valid[0] &&
            inv_pl_slot_packet[0] == u_pl_message_path.expected_q
  );

  // One property for each position, as the induction step is slow for an
  // arbitrary position
  assert_sideband_channel_inv_position_pl_message_ahead_on_pl_cfg: assert
      property (
      pl_messages_unknown || !u_pl_message_path.followed ||
          !inv_tracked_pl_message_on_pl_cfg ||
        u_pl_message_path.ahead_q == '0
  );
  for (genvar entry = 0; entry < CREDITS; entry++) begin : g_up_place
    assert_sideband_channel_inv_position_pl_message_ahead_in_rdi_queue: assert
        property (
        pl_messages_unknown || !u_pl_message_path.followed ||
            inv_tracked_pl_message_on_pl_cfg ||
          !inv_tracked_pl_message_in_rdi_queue ||
            inv_tracked_pl_message_rdi_slot != $clog2(CREDITS)'(entry) ||
          u_pl_message_path.ahead_q == inv_pl_messages_ahead[1 + entry]
    );

    assert_sideband_channel_inv_position_pl_message_ahead_in_link_queue: assert
        property (
        pl_messages_unknown || !u_pl_message_path.followed ||
            inv_tracked_pl_message_on_pl_cfg ||
          inv_tracked_pl_message_in_rdi_queue ||
            inv_tracked_pl_message_link_slot != $clog2(CREDITS)'(entry) ||
          u_pl_message_path.ahead_q ==
              inv_pl_messages_ahead[1 + CREDITS + entry]
    );
  end

  // Stall goes the same way through the completion queues
  packet_places_inv #(.WIDTH(MSG_W), .PACKET_COUNT_WIDTH(STALL_COUNT_WIDTH),
      .CHECK_CONTENT(1'b0))
    u_inv_up_stall (
    .clk, .rst, .path_in_sync(!pl_stalls_unknown), .slot_has_path_packet('0),
        .bits('{default: '0}),
    .older_count('{default: '0}),
    .total_count(inv_stalls_ahead_of_link_queue + inv_stalls_from_link),
    .held(u_pl_stall_path.held), .followed(u_pl_stall_path.followed),
    .ahead(u_pl_stall_path.ahead_q), .expected(u_pl_stall_path.expected_q));
  wire inv_tracked_stall_received =
    !pl_stalls_unknown && received_stall && start_tracking_pl_stall &&
        !u_pl_stall_path.followed;
  logic inv_tracked_stall_leaves_link_queue, inv_tracked_stall_leaves_rdi_queue,
    inv_tracked_stall_on_pl_cfg;
  always_ff @(posedge clk or posedge rst) begin
    if (rst || pl_stalls_unknown) begin
      inv_tracked_stall_on_pl_cfg <= 1'b0;
    end else begin
      inv_tracked_stall_on_pl_cfg <= inv_tracked_stall_leaves_rdi_queue ||
        inv_tracked_stall_on_pl_cfg && !pl_cfg_stall;
    end
  end
  followed_packet_inv #(.DEPTH(CPL_DEPTH)) u_inv_stall_link_follow (
    .clk, .rst, .clear(pl_stalls_unknown), .enter(inv_tracked_stall_received),
    .enq_pointer(dut.linkNode.priorityQueue.queues_1.enq_ptr_value),
    .deq(dut.linkNode.priorityQueue.queues_1.io_deq_valid &&
         dut.linkNode.priorityQueue.queues_1.io_deq_ready),
    .deq_pointer(dut.linkNode.priorityQueue.queues_1.deq_ptr_value),
    .memory(dut.linkNode.priorityQueue.queues_1.ram_ext.Memory),
    .slot_has_path_packet(inv_completion_from_link_valid &
        inv_link_slot_has_stall),
    .expected(u_pl_stall_path.expected_q),
        .is_waiting(inv_tracked_stall_in_link_queue),
    .slot(inv_tracked_stall_link_slot),
        .leaves_queue(inv_tracked_stall_leaves_link_queue));
  followed_packet_inv #(.DEPTH(CPL_DEPTH)) u_inv_stall_rdi_follow (
    .clk, .rst, .clear(pl_stalls_unknown),
        .enter(inv_tracked_stall_leaves_link_queue),
    .enq_pointer(dut.rdiIntfNode.txQueues_1.enq_ptr_value),
    .deq(dut.rdiIntfNode.txQueues_1.io_deq_valid &&
         dut.rdiIntfNode.txQueues_1.io_deq_ready),
    .deq_pointer(dut.rdiIntfNode.txQueues_1.deq_ptr_value),
    .memory(dut.rdiIntfNode.txQueues_1.ram_ext.Memory),
    .slot_has_path_packet(inv_completion_to_rdi_valid & inv_rdi_slot_has_stall),
    .expected(u_pl_stall_path.expected_q),
        .is_waiting(inv_tracked_stall_in_rdi_queue),
    .slot(inv_tracked_stall_rdi_slot),
        .leaves_queue(inv_tracked_stall_leaves_rdi_queue));

  assert_sideband_channel_inv_position_stall_unique: assert property (
    pl_stalls_unknown ||
    $onehot0({inv_tracked_stall_in_link_queue, inv_tracked_stall_in_rdi_queue,
      inv_tracked_stall_on_pl_cfg}) &&
        u_pl_stall_path.followed ==
          (inv_tracked_stall_in_link_queue || inv_tracked_stall_in_rdi_queue ||
            inv_tracked_stall_on_pl_cfg));

  assert_sideband_channel_inv_position_stall_on_pl_cfg: assert property (
      pl_stalls_unknown || !inv_tracked_stall_on_pl_cfg ||
        inv_stall_on_pl_cfg &&
            sent_part(inv_outgoing_packet) == u_pl_stall_path.expected_q
  );

  assert_sideband_channel_inv_position_stall_parity_good: assert property (
      pl_stalls_unknown || !u_pl_stall_path.followed ||
        u_pl_stall_path.expected_q == as_sent(u_pl_stall_path.expected_q)
  );

  assert_sideband_channel_inv_position_stall_ahead_on_pl_cfg: assert property (
      pl_stalls_unknown || !u_pl_stall_path.followed ||
          !inv_tracked_stall_on_pl_cfg ||
        u_pl_stall_path.ahead_q == '0
  );
  for (genvar entry = 0; entry < CPL_DEPTH; entry++) begin : g_stall_place
    assert_sideband_channel_inv_position_stall_ahead_in_rdi_queue: assert
        property (
        pl_stalls_unknown || !u_pl_stall_path.followed ||
            inv_tracked_stall_on_pl_cfg ||
          !inv_tracked_stall_in_rdi_queue ||
          inv_tracked_stall_rdi_slot != $clog2(CPL_DEPTH)'(entry) ||
          u_pl_stall_path.ahead_q ==
            stall_count_t'(inv_stall_on_pl_cfg) +
                inv_stalls_ahead_in_rdi_queue[entry]
    );

    assert_sideband_channel_inv_position_stall_ahead_in_link_queue: assert
        property (
        pl_stalls_unknown || !u_pl_stall_path.followed ||
            inv_tracked_stall_on_pl_cfg ||
          inv_tracked_stall_in_rdi_queue ||
          inv_tracked_stall_link_slot != $clog2(CPL_DEPTH)'(entry) ||
          u_pl_stall_path.ahead_q ==
            inv_stalls_ahead_of_link_queue +
                inv_stalls_ahead_in_link_queue[entry]
    );
  end

  // Message for the training logic goes from the same queue into a small
  // buffer
  wire inv_tracked_ltsm_message_received =
    !ltsm_rx_messages_unknown && received_ltsm_message &&
        start_tracking_ltsm_rx &&
      !u_ltsm_rx_path.followed;
  logic inv_tracked_ltsm_message_in_link_queue,
      inv_tracked_ltsm_message_leaves_link_queue;
  logic inv_tracked_ltsm_message_in_buffer;
  logic [$clog2(CREDITS)-1:0] inv_tracked_ltsm_message_link_slot;
  logic inv_tracked_ltsm_message_buffer_slot;
  packet_t inv_ltsm_rx_buffer_packet [LTSM_RX_BUFFER_DEPTH];
  logic [LTSM_RX_BUFFER_DEPTH-1:0] inv_ltsm_rx_buffer_has_message;
  for (genvar entry = 0; entry < LTSM_RX_BUFFER_DEPTH; entry++) begin : g_buffer
    wire slot = 1'(entry) ^ dut.layerOutBuffer.deq_ptr_value;
    assign inv_ltsm_rx_buffer_packet[entry] =
      dut.layerOutBuffer.ram_ext.Memory[entry][PACKET_BITS:1];
    assign inv_ltsm_rx_buffer_has_message[entry] = inv_ltsm_rx_slot_valid[slot];
  end
  followed_packet_inv #(.DEPTH(CREDITS)) u_inv_layer_link_follow (
    .clk, .rst, .clear(ltsm_rx_messages_unknown),
        .enter(inv_tracked_ltsm_message_received),
    .enq_pointer(dut.linkNode.priorityQueue.queues_0.enq_ptr_value),
    .deq(dut.linkNode.priorityQueue.queues_0.io_deq_valid &&
         dut.linkNode.priorityQueue.queues_0.io_deq_ready),
    .deq_pointer(dut.linkNode.priorityQueue.queues_0.deq_ptr_value),
    .memory(dut.linkNode.priorityQueue.queues_0.ram_ext.Memory),
    .slot_has_path_packet(
        inv_ltsm_rx_slot_valid[LTSM_RX_BUFFER_DEPTH +: CREDITS]),
    .expected(u_ltsm_rx_path.expected_q),
        .is_waiting(inv_tracked_ltsm_message_in_link_queue),
    .slot(inv_tracked_ltsm_message_link_slot),
      .leaves_queue(inv_tracked_ltsm_message_leaves_link_queue));
  followed_packet_inv #(
      .DEPTH(LTSM_RX_BUFFER_DEPTH)) u_inv_layer_buffer_follow (
    .clk, .rst, .clear(ltsm_rx_messages_unknown),
      .enter(inv_tracked_ltsm_message_leaves_link_queue),
    .enq_pointer(dut.layerOutBuffer.enq_ptr_value),
    .deq(ltsm_rx_accepted), .deq_pointer(dut.layerOutBuffer.deq_ptr_value),
    .memory(inv_ltsm_rx_buffer_packet),
        .slot_has_path_packet(inv_ltsm_rx_buffer_has_message),
    .expected(u_ltsm_rx_path.expected_q),
        .is_waiting(inv_tracked_ltsm_message_in_buffer),
    .slot(inv_tracked_ltsm_message_buffer_slot), .leaves_queue());
  assign inv_tracked_packet_in_link_queue[1] =
    inv_tracked_ltsm_message_in_link_queue && !ltsm_rx_messages_unknown;
  assign inv_tracked_link_queue_slot[1] = inv_tracked_ltsm_message_link_slot;
  assign inv_tracked_packet_in_link_queue[2] = 1'b0;
  assign inv_tracked_link_queue_slot[2] = '0;

  assert_sideband_channel_inv_position_ltsm_message_unique: assert property (
      ltsm_rx_messages_unknown ||
        !(inv_tracked_ltsm_message_in_link_queue &&
            inv_tracked_ltsm_message_in_buffer) &&
          u_ltsm_rx_path.followed ==
            (inv_tracked_ltsm_message_in_link_queue ||
                inv_tracked_ltsm_message_in_buffer)
  );

  assert_sideband_channel_inv_position_ltsm_ahead_in_buffer: assert property (
      ltsm_rx_messages_unknown || !u_ltsm_rx_path.followed ||
        !inv_tracked_ltsm_message_in_buffer || u_ltsm_rx_path.ahead_q ==
          inv_ltsm_messages_ahead[32'(inv_tracked_ltsm_message_buffer_slot ^
                                   dut.layerOutBuffer.deq_ptr_value)]
  );
  for (genvar entry = 0; entry < CREDITS; entry++) begin : g_layer_place
    assert_sideband_channel_inv_position_ltsm_ahead_in_link_queue: assert
        property (
        ltsm_rx_messages_unknown || !u_ltsm_rx_path.followed ||
          inv_tracked_ltsm_message_in_buffer ||
          inv_tracked_ltsm_message_link_slot != $clog2(CREDITS)'(entry) ||
          u_ltsm_rx_path.ahead_q ==
            inv_ltsm_messages_ahead[LTSM_RX_BUFFER_DEPTH + entry]
    );
  end

  // What the Adapter sends has a good parity, so sending it changes nothing
  assert_sideband_channel_inv_position_lp_message_parity_good: assert property (
      !u_lp_message_path.followed ||
        u_lp_message_path.expected_q == as_sent(u_lp_message_path.expected_q)
  );

  /////////////////////////////
  // Tracked request helpers //
  /////////////////////////////
  // One tag is tracked on each side, and at most one place holds its packet
  function automatic logic inv_has_tracked_tag(packet_t packet,
      logic [4:0] followed);
    return tag(packet) == followed;
  endfunction
  function automatic logic inv_is_unsupported_completion(packet_t packet);
    return status(packet) == STATUS_UNSUPPORTED &&
      credit_return(packet) == !local_request_is_loopback_q &&
      opcode(packet) == OP_COMPLETION_64 && !poison(packet) &&
      data(packet) == tracked_local_packet[SERIAL_BITS-1:0] &&
      byte_enables(packet) == byte_enables(tracked_local_packet) &&
      srcid(packet) == (local_request_is_loopback_q ? '0 : ID_ADAPTER) &&
      dstid(packet) == (local_request_is_loopback_q ? '0 : ID_REMOTE_ADAPTER) &&
      {packet[60:59], packet[55:35], packet[28:27], packet[13:6]} == '0;
  endfunction

  // Our request in flight to the link
  logic inv_local_request_in_queue;
  packet_t inv_local_request_queue_packet;
  logic [$clog2(CREDITS)-1:0] inv_requests_ahead_of_local_request;
  tagged_packet_inv #(.DEPTH(CREDITS)) u_inv_our_request (
    .clk, .rst, .clear(1'b0), .followed(tracked_local_tag),
    .ignore_stalls(1'b0),
    .enq_valid(dut.rdiIntfNode.priorityQueue.queues_2.io_enq_valid),
    .enq_ready(dut.rdiIntfNode.priorityQueue.queues_2.io_enq_ready),
    .enq_bits(dut.rdiIntfNode.priorityQueue.queues_2.io_enq_bits),
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.enq_ptr_value),
    .deq_valid(dut.rdiIntfNode.priorityQueue.queues_2.io_deq_valid),
    .deq_ready(dut.rdiIntfNode.priorityQueue.queues_2.io_deq_ready),
    .deq_bits(dut.rdiIntfNode.priorityQueue.queues_2.io_deq_bits),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.deq_ptr_value),
    .memory(dut.rdiIntfNode.priorityQueue.queues_2.ram_ext.Memory),
    .slot_filled(inv_request_from_rdi_valid),
    .is_waiting(inv_local_request_in_queue),
        .packet(inv_local_request_queue_packet),
    .ahead(inv_requests_ahead_of_local_request));
  wire inv_local_request_collected = inv_packet_collected &&
      parity_good(inv_collected_packet) &&
    is_any_request(inv_collected_opcode) &&
      inv_has_tracked_tag(inv_collected_packet, tracked_local_tag);
  wire inv_local_request_in_skid_buffer =
    inv_skid_buffer_full && inv_skid_buffer_packet != SBINIT_PATTERN_WORD &&
      is_any_request(opcode(inv_skid_buffer_packet)) &&
      inv_has_tracked_tag(inv_skid_buffer_packet, tracked_local_tag);
  logic inv_local_response_in_link_queue;
  packet_t inv_local_response_link_queue_packet;
  logic [$clog2(CPL_DEPTH)-1:0] inv_completions_ahead_in_link_queue;
  tagged_packet_inv #(.DEPTH(CPL_DEPTH), .ONLY_FOR_ADAPTER(1'b1))
    u_inv_our_from_link (
    .clk, .rst, .clear(linkReset ||
      dut.linkNode.priorityQueue.queues_1.io_flush),
          .followed(tracked_local_tag),
    .ignore_stalls(!stall_ends_response),
    .enq_valid(dut.linkNode.priorityQueue.queues_1.io_enq_valid),
    .enq_ready(dut.linkNode.priorityQueue.queues_1.io_enq_ready),
    .enq_bits(dut.linkNode.priorityQueue.queues_1.io_enq_bits),
    .enq_pointer(dut.linkNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_valid(dut.linkNode.priorityQueue.queues_1.io_deq_valid),
    .deq_ready(dut.linkNode.priorityQueue.queues_1.io_deq_ready),
    .deq_bits(dut.linkNode.priorityQueue.queues_1.io_deq_bits),
    .deq_pointer(dut.linkNode.priorityQueue.queues_1.deq_ptr_value),
    .memory(dut.linkNode.priorityQueue.queues_1.ram_ext.Memory),
    .slot_filled(inv_completion_from_link_valid),
    .is_waiting(inv_local_response_in_link_queue),
        .packet(inv_local_response_link_queue_packet),
    .ahead(inv_completions_ahead_in_link_queue));
  logic inv_local_response_in_rdi_queue;
  packet_t inv_local_response_rdi_queue_packet;
  logic [$clog2(CPL_DEPTH)-1:0] inv_completions_ahead_in_rdi_queue;
  tagged_packet_inv #(.DEPTH(CPL_DEPTH)) u_inv_our_to_rdi (
    .clk, .rst, .clear(dut.rdiIntfNode.txQueues_1.io_flush),
        .followed(tracked_local_tag),
    .ignore_stalls(!stall_ends_response),
    .enq_valid(dut.rdiIntfNode.txQueues_1.io_enq_valid),
    .enq_ready(dut.rdiIntfNode.txQueues_1.io_enq_ready),
    .enq_bits(dut.rdiIntfNode.txQueues_1.io_enq_bits),
    .enq_pointer(dut.rdiIntfNode.txQueues_1.enq_ptr_value),
    .deq_valid(dut.rdiIntfNode.txQueues_1.io_deq_valid),
    .deq_ready(dut.rdiIntfNode.txQueues_1.io_deq_ready),
    .deq_bits(dut.rdiIntfNode.txQueues_1.io_deq_bits),
    .deq_pointer(dut.rdiIntfNode.txQueues_1.deq_ptr_value),
    .memory(dut.rdiIntfNode.txQueues_1.ram_ext.Memory),
    .slot_filled(inv_completion_to_rdi_valid),
    .is_waiting(inv_local_response_in_rdi_queue),
        .packet(inv_local_response_rdi_queue_packet),
    .ahead(inv_completions_ahead_in_rdi_queue));
  wire inv_local_response_on_pl_cfg = rdi_out_valid &&
      is_completion(inv_outgoing_opcode) &&
    ends_local_request(inv_outgoing_packet);
  logic inv_remote_request_in_link_queue;
  packet_t inv_remote_request_link_queue_packet;
  logic [$clog2(CREDITS)-1:0] inv_requests_ahead_in_link_queue;
  tagged_packet_inv #(.DEPTH(CREDITS)) u_inv_remote_from_link (
    .clk, .rst, .clear(linkReset ||
      dut.linkNode.priorityQueue.queues_2.io_flush),
          .followed(tracked_remote_tag),
    .ignore_stalls(1'b0),
    .enq_valid(dut.linkNode.priorityQueue.queues_2.io_enq_valid),
    .enq_ready(dut.linkNode.priorityQueue.queues_2.io_enq_ready),
    .enq_bits(dut.linkNode.priorityQueue.queues_2.io_enq_bits),
    .enq_pointer(dut.linkNode.priorityQueue.queues_2.enq_ptr_value),
    .deq_valid(dut.linkNode.priorityQueue.queues_2.io_deq_valid),
    .deq_ready(dut.linkNode.priorityQueue.queues_2.io_deq_ready),
    .deq_bits(dut.linkNode.priorityQueue.queues_2.io_deq_bits),
    .deq_pointer(dut.linkNode.priorityQueue.queues_2.deq_ptr_value),
    .memory(dut.linkNode.priorityQueue.queues_2.ram_ext.Memory),
    .slot_filled(inv_request_from_link_valid),
    .is_waiting(inv_remote_request_in_link_queue),
        .packet(inv_remote_request_link_queue_packet),
    .ahead(inv_requests_ahead_in_link_queue));
  logic inv_remote_request_in_rdi_queue;
  packet_t inv_remote_request_rdi_queue_packet;
  logic [$clog2(CREDITS)-1:0] inv_requests_ahead_in_rdi_queue;
  tagged_packet_inv #(.DEPTH(CREDITS)) u_inv_remote_to_rdi (
    .clk, .rst, .clear(1'b0), .followed(tracked_remote_tag),
    .ignore_stalls(1'b0),
    .enq_valid(dut.rdiIntfNode.txQueues_2.io_enq_valid),
    .enq_ready(dut.rdiIntfNode.txQueues_2.io_enq_ready),
    .enq_bits(dut.rdiIntfNode.txQueues_2.io_enq_bits),
    .enq_pointer(dut.rdiIntfNode.txQueues_2.enq_ptr_value),
    .deq_valid(dut.rdiIntfNode.txQueues_2.io_deq_valid),
    .deq_ready(dut.rdiIntfNode.txQueues_2.io_deq_ready),
    .deq_bits(dut.rdiIntfNode.txQueues_2.io_deq_bits),
    .deq_pointer(dut.rdiIntfNode.txQueues_2.deq_ptr_value),
    .memory(dut.rdiIntfNode.txQueues_2.ram_ext.Memory),
    .slot_filled(inv_request_to_rdi_valid),
    .is_waiting(inv_remote_request_in_rdi_queue),
        .packet(inv_remote_request_rdi_queue_packet),
    .ahead(inv_requests_ahead_in_rdi_queue));
  wire inv_remote_request_on_pl_cfg = rdi_out_valid &&
      is_any_request(inv_outgoing_opcode) &&
    inv_has_tracked_tag(inv_outgoing_packet, tracked_remote_tag);
  logic inv_remote_response_in_queue;
  packet_t inv_remote_response_queue_packet;
  logic [$clog2(CPL_DEPTH)-1:0] inv_completions_ahead_of_remote_response;
  tagged_packet_inv #(.DEPTH(CPL_DEPTH)) u_inv_remote_from_rdi (
    .clk, .rst, .clear(dut.rdiIntfNode.priorityQueue.queues_1.io_flush),
    .followed(tracked_remote_tag),
    .ignore_stalls(1'b0),
    .enq_valid(dut.rdiIntfNode.priorityQueue.queues_1.io_enq_valid),
    .enq_ready(dut.rdiIntfNode.priorityQueue.queues_1.io_enq_ready),
    .enq_bits(dut.rdiIntfNode.priorityQueue.queues_1.io_enq_bits),
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_valid(dut.rdiIntfNode.priorityQueue.queues_1.io_deq_valid),
    .deq_ready(dut.rdiIntfNode.priorityQueue.queues_1.io_deq_ready),
    .deq_bits(dut.rdiIntfNode.priorityQueue.queues_1.io_deq_bits),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_1.deq_ptr_value),
    .memory(dut.rdiIntfNode.priorityQueue.queues_1.ram_ext.Memory),
    .slot_filled(inv_completion_from_rdi_valid),
    .is_waiting(inv_remote_response_in_queue),
        .packet(inv_remote_response_queue_packet),
    .ahead(inv_completions_ahead_of_remote_response));
  wire inv_remote_response_collected = inv_packet_collected &&
      parity_good(inv_collected_packet) &&
    is_completion(inv_collected_opcode) &&
    inv_has_tracked_tag(inv_collected_packet, tracked_remote_tag);
  wire inv_remote_response_in_skid_buffer =
    inv_skid_buffer_full && inv_skid_buffer_packet != SBINIT_PATTERN_WORD &&
      is_completion(opcode(inv_skid_buffer_packet)) &&
      inv_has_tracked_tag(inv_skid_buffer_packet, tracked_remote_tag);

  wire inv_local_response_inside =
    inv_local_response_in_link_queue || inv_local_response_in_rdi_queue ||
      inv_local_response_on_pl_cfg;

  assert_sideband_channel_inv_tag_local_packet_unique: assert property (
      $onehot0({inv_local_request_in_queue, inv_local_request_collected,
        inv_local_request_in_skid_buffer, inv_local_response_in_link_queue,
          inv_local_response_in_rdi_queue, inv_local_response_on_pl_cfg})
  );

  assert_sideband_channel_inv_tag_loopback_resp_matches: assert property (
      !local_request_is_loopback_q || local_request_state != REQUEST_QUEUED ||
        local_request_unreachable
  );

  assert_sideband_channel_inv_tag_loopback_never_in_skid_buffer: assert property
      (
      !inv_local_request_in_skid_buffer || !local_request_is_loopback_q
  );

  assert_sideband_channel_inv_tag_loopback_state_known: assert property (
      local_request_state != REQUEST_QUEUED ||
        local_request_is_loopback_q == (dstid(tracked_local_packet) == ID_PHY)
  );

  assert_sideband_channel_inv_tag_local_req_matches: assert property (
      !inv_local_request_in_queue && !inv_local_request_collected &&
        !inv_local_request_in_skid_buffer ||
            local_request_state == REQUEST_QUEUED
  );

  assert_sideband_channel_inv_tag_local_resp_matches: assert property (
      !inv_local_response_in_rdi_queue && !inv_local_response_on_pl_cfg ||
        local_request_state == REQUEST_QUEUED ||
            local_request_state == RESPONSE_QUEUED
  );

  assert_sideband_channel_inv_tag_local_resp_from_link: assert property (
      !inv_local_response_in_link_queue ||
          local_request_state == RESPONSE_QUEUED
  );

  assert_sideband_channel_inv_tag_local_req_stable: assert property (
      !inv_local_request_in_queue ||
        sent_part(inv_local_request_queue_packet) == tracked_local_packet
  );

  assert_sideband_channel_inv_tag_local_req_stable_when_collected: assert
      property (
      !inv_local_request_collected ||
          inv_collected_packet == tracked_local_packet
  );

  assert_sideband_channel_inv_tag_local_req_stable_in_skid_buffer: assert
      property (
      !inv_local_request_in_skid_buffer ||
          sent_part(inv_skid_buffer_packet) == tracked_local_packet
  );

  assert_sideband_channel_inv_tag_local_resp_stable_in_link_queue: assert
      property (
      !inv_local_response_in_link_queue ||
        sent_part(inv_local_response_link_queue_packet) == tracked_local_packet
  );

  // While the request waits, this is the channel's own answer to it. Two
  // sources share the queue, so it is handled one part of the packet at a time
  wire packet_t inv_local_response_rdi_queue_sent_part =
    sent_part(inv_local_response_rdi_queue_packet);
  for (genvar part = 0; part < 16; part++) begin : g_our_part
    assert_sideband_channel_inv_tag_local_resp_stable_in_rdi_queue: assert
        property (
        !inv_local_response_in_rdi_queue ||
            local_request_state != RESPONSE_QUEUED ||
          inv_local_response_rdi_queue_sent_part[8 * part +: 8] ==
            tracked_local_packet[8 * part +: 8]
    );
  end

  assert_sideband_channel_inv_tag_local_unsupported_in_rdi_queue: assert
      property (
      !inv_local_response_in_rdi_queue ||
          local_request_state == RESPONSE_QUEUED ||
        local_request_unreachable &&
          inv_is_unsupported_completion(inv_local_response_rdi_queue_packet)
  );

  assert_sideband_channel_inv_tag_local_resp_stable_on_pl_cfg: assert property (
      !inv_local_response_on_pl_cfg || local_request_state != RESPONSE_QUEUED ||
        sent_part(inv_outgoing_packet) == tracked_local_packet
  );

  assert_sideband_channel_inv_tag_local_unsupported_on_pl_cfg: assert property (
      !inv_local_response_on_pl_cfg || local_request_state == RESPONSE_QUEUED ||
        local_request_unreachable &&
            inv_is_unsupported_completion(inv_outgoing_packet)
  );

  assert_sideband_channel_inv_tag_remote_packet_unique: assert property (
      $onehot0({inv_remote_request_in_link_queue,
          inv_remote_request_in_rdi_queue,
        inv_remote_request_on_pl_cfg, inv_remote_response_in_queue,
            inv_remote_response_collected,
          inv_remote_response_in_skid_buffer})
  );

  assert_sideband_channel_inv_tag_remote_req_matches: assert property (
      !inv_remote_request_in_link_queue && !inv_remote_request_in_rdi_queue &&
        !inv_remote_request_on_pl_cfg || remote_request_state == REQUEST_QUEUED
  );

  assert_sideband_channel_inv_tag_remote_resp_matches: assert property (
      !inv_remote_response_in_queue && !inv_remote_response_collected &&
        !inv_remote_response_in_skid_buffer ||
            remote_request_state == RESPONSE_QUEUED
  );

  assert_sideband_channel_inv_tag_remote_req_stable_in_link_queue: assert
      property (
      !inv_remote_request_in_link_queue ||
        sent_part(inv_remote_request_link_queue_packet) == tracked_remote_packet
  );

  assert_sideband_channel_inv_tag_remote_req_stable_in_rdi_queue: assert
      property (
      !inv_remote_request_in_rdi_queue ||
        sent_part(inv_remote_request_rdi_queue_packet) == tracked_remote_packet
  );

  assert_sideband_channel_inv_tag_remote_req_stable_on_pl_cfg: assert property (
      !inv_remote_request_on_pl_cfg ||
          sent_part(inv_outgoing_packet) == tracked_remote_packet
  );

  assert_sideband_channel_inv_tag_remote_resp_stable_in_queue: assert property (
      !inv_remote_response_in_queue ||
        sent_part(inv_remote_response_queue_packet) == tracked_remote_packet
  );

  assert_sideband_channel_inv_tag_remote_resp_stable_when_collected: assert
      property (
      !inv_remote_response_collected ||
          inv_collected_packet == tracked_remote_packet
  );

  assert_sideband_channel_inv_tag_remote_resp_stable_in_skid_buffer: assert
      property (
      !inv_remote_response_in_skid_buffer ||
        sent_part(inv_skid_buffer_packet) == tracked_remote_packet
  );

  assert_sideband_channel_inv_tag_local_packet_legal: assert property (
      local_request_state inside {REQUEST_IDLE, RESPONSE_AWAITED} ||
        tracked_local_packet == as_sent(tracked_local_packet)
  );

  assert_sideband_channel_inv_tag_remote_packet_legal: assert property (
      remote_request_state inside {REQUEST_IDLE, RESPONSE_AWAITED} ||
        tracked_remote_packet == as_sent(tracked_remote_packet)
  );

  // Waiting packet is in one of the positions, unless the remote became
  // unreachable meanwhile
  assert_sideband_channel_inv_tag_local_req_located: assert property (
      local_request_state != REQUEST_QUEUED || local_request_unreachable ||
        inv_local_request_in_queue || inv_local_request_collected ||
        inv_local_request_in_skid_buffer
  );

  // While the remote is unreachable the channel's own answer replaces it
  assert_sideband_channel_inv_tag_local_unsupported_located: assert property (
      local_request_state != REQUEST_QUEUED || inv_local_request_in_queue ||
        inv_local_request_collected || inv_local_request_in_skid_buffer ||
        inv_local_response_in_rdi_queue || inv_local_response_on_pl_cfg
  );

  assert_sideband_channel_inv_tag_local_resp_located: assert property (
      local_request_state != RESPONSE_QUEUED || local_response_unreachable ||
        inv_local_response_inside
  );

  assert_sideband_channel_inv_tag_remote_req_located: assert property (
      remote_request_state != REQUEST_QUEUED || remote_transfer_unreachable ||
        inv_remote_request_in_link_queue || inv_remote_request_in_rdi_queue ||
          inv_remote_request_on_pl_cfg
  );

  assert_sideband_channel_inv_tag_remote_resp_unreachable_state: assert property
      (
      !inv_remote_response_collected || !inv_collected_when_unreachable ||
        remote_transfer_unreachable
  );

  // Remote has a limited number of requests open. Some more may remain from
  // before a RESET. So there is always room for the answers.
  localparam int MAX_OLD_REQUESTS = 20;
  localparam int SUM_WIDTH = COUNT_WIDTH + 3;
  wire [SUM_WIDTH-1:0] inv_remote_requests_inside =
    SUM_WIDTH'(inv_requests_from_link) + SUM_WIDTH'(inv_requests_to_rdi) +
    SUM_WIDTH'(rdi_out_valid && is_any_request(inv_outgoing_opcode));
  wire [SUM_WIDTH-1:0] inv_remote_responses_inside =
    SUM_WIDTH'(inv_completions_from_rdi) +
    SUM_WIDTH'(inv_packet_collected && parity_good(inv_collected_packet) &&
      is_completion(inv_collected_opcode)) +
    SUM_WIDTH'(inv_skid_buffer_full &&
        inv_skid_buffer_packet != SBINIT_PATTERN_WORD &&
      is_completion(opcode(inv_skid_buffer_packet)));
  assign no_request_left = raw_mode && inv_remote_requests_inside == '0 &&
    cycles_in_raw_mode == raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES - 1);

  // Rules count a request until its first phase has been sent to the
  // Adapter. What a reset of the link side has dropped counts too, until all is
  // quiet.
  wire [SUM_WIDTH-1:0] inv_remote_requests_accounted =
      SUM_WIDTH'(requests_inside_channel) +
    SUM_WIDTH'(rdi_out_valid && pl_cfg_packet_open &&
        is_any_request(inv_outgoing_opcode));

  assert_sideband_channel_inv_tag_reqs_count_known: assert property (
      !pl_traffic_bounded ||
          inv_remote_requests_inside <= inv_remote_requests_accounted
  );

  assert_sideband_channel_inv_tag_reqs_bounded: assert property (
      !pl_traffic_bounded ||
          requests_inside_channel <= COUNT_WIDTH'(MAX_REMOTE_REQUESTS)
  );

  assert_sideband_channel_inv_tag_reqs_old_bounded: assert property (
      !remote_unreachable_q || inv_completions_from_rdi <= 1 &&
        remote_requests_at_adapter <= COUNT_WIDTH'(MAX_REMOTE_REQUESTS) + 1'b1
  );

  assert_sideband_channel_inv_tag_remote_resp_has_room: assert property (
      !pl_traffic_bounded || urRegAccess ||
        inv_remote_requests_accounted + SUM_WIDTH'(remote_requests_at_adapter) +
          inv_remote_responses_inside <=
            SUM_WIDTH'(remote_requests_pending) + SUM_WIDTH'(MAX_OLD_REQUESTS)
  );

  assert_sideband_channel_inv_tag_resps_in_node_counted: assert property (
      !pl_traffic_bounded || urRegAccess || SUM_WIDTH'(node_completions_held) ==
        SUM_WIDTH'(inv_completions_from_rdi) +
        SUM_WIDTH'(inv_packet_collected && parity_good(inv_collected_packet) &&
          is_completion(inv_collected_opcode) &&
              !inv_collected_when_unreachable)
  );

  assert_sideband_channel_inv_tag_remote_open_count_consistent: assert property
      (
      remote_exceeds_request_limit && !remote_requests_limited ||
        remote_requests_pending <= COUNT_WIDTH'(MAX_REMOTE_REQUESTS)
  );

  assert_sideband_channel_inv_tag_remote_resp_located: assert property (
      remote_request_state != RESPONSE_QUEUED || remote_transfer_unreachable ||
          !pl_traffic_bounded ||
        inv_remote_response_in_queue || inv_remote_response_collected ||
          inv_remote_response_in_skid_buffer
  );

  // Answer waits behind each Stall for the same request
  wire [$clog2(CPL_DEPTH)-1:0] inv_responses_ahead_of_stall_in_link_queue =
    inv_tracked_stall_link_slot -
        dut.linkNode.priorityQueue.queues_1.deq_ptr_value;
  wire [$clog2(CPL_DEPTH)-1:0] inv_responses_ahead_of_stall_in_rdi_queue =
    inv_tracked_stall_rdi_slot - dut.rdiIntfNode.txQueues_1.deq_ptr_value;

  assert_sideband_channel_inv_tag_stall_before_resp: assert property (
      stall_ends_response || pl_stalls_unknown || !u_pl_stall_path.followed ||
        tag(u_pl_stall_path.expected_q) != tracked_local_tag ||
          local_request_state != RESPONSE_QUEUED ||
        !inv_local_response_on_pl_cfg &&
          (!inv_local_response_in_rdi_queue || inv_tracked_stall_on_pl_cfg ||
            inv_tracked_stall_in_rdi_queue &&
              inv_responses_ahead_of_stall_in_rdi_queue <
                  inv_completions_ahead_in_rdi_queue) &&
          (!inv_local_response_in_link_queue ||
              !inv_tracked_stall_in_link_queue ||
             inv_responses_ahead_of_stall_in_link_queue <
                 inv_completions_ahead_in_link_queue)
  );

  assert_sideband_channel_inv_order_stall_path_empty_after_idle: assert property
      (
      !none_received_since_reset || pl_idle_cycles == '0 || rdi_out_valid ||
        inv_stalls_from_link == '0 && inv_stalls_to_rdi == '0
  );

  // Meaning of the settled marks
  assert_sideband_channel_inv_tag_local_path_empty_after_idle: assert property (
      !none_received_since_reset || pl_idle_cycles == '0 || rdi_out_valid ||
        local_request_state != RESPONSE_QUEUED || !inv_local_response_inside
  );

  assert_sideband_channel_inv_lp_path_empty_after_idle: assert property (
      lp_unreachable_idle_cycles == '0 || inv_completions_from_rdi == '0
  );

  logic [CREDITS-1:0] inv_slot_has_loopback_request;
  logic [COUNT_WIDTH-1:0] inv_loopback_requests_queued;
  for (genvar entry = 0; entry < CREDITS; entry++) begin : g_local
    assign inv_slot_has_loopback_request[entry] = dstid(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_2.ram_ext.Memory[entry])) == ID_PHY;
  end
  queue_order_inv #(.DEPTH(CREDITS), .NUMBER_WIDTH(COUNT_WIDTH))
    u_inv_local_order (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.deq_ptr_value),
    .waiting(inv_requests_from_rdi), .clear(1'b0),
    .enter(dut.rdiIntfNode.priorityQueue.queues_2.io_enq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_2.io_enq_ready),
    .entering_is_kind(dstid(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_2.io_enq_bits)) == ID_PHY),
    .leave(dut.rdiIntfNode.priorityQueue.queues_2.io_deq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_2.io_deq_ready),
    .leaving_is_kind(dstid(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_2.io_deq_bits)) == ID_PHY),
    .kind(inv_slot_has_loopback_request), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_loopback_requests_queued));

  /////////////////////////
  // Arbitration helpers //
  /////////////////////////
  // The switch remembers which side it granted last, the training logic or the
  // Adapter
  localparam logic LTSM_GRANTED_LAST = 1'b1;
  wire inv_arbiter_last_granted =
    dut.switch.arbiterToLowerLayer.ctrl_validMask_grantMask_lastGrant;
  wire inv_skid_buffer_has_ltsm_word = inv_ltsm_tx_slot_valid[0];
  wire inv_skid_buffer_has_request = inv_skid_buffer_full &&
      !inv_skid_buffer_has_ltsm_word &&
    is_any_request(opcode(inv_skid_buffer_packet));
  wire inv_skid_buffer_has_completion = inv_skid_buffer_full &&
      !inv_skid_buffer_has_ltsm_word &&
    is_completion(opcode(inv_skid_buffer_packet));
  wire inv_has_packet_from_rdi = inv_messages_from_rdi != '0 ||
    inv_completions_from_rdi != '0 || inv_requests_from_rdi != '0;

  assert_sideband_channel_inv_turns_last_grant_known: assert property (
      !inv_skid_buffer_full ||
        (inv_arbiter_last_granted == LTSM_GRANTED_LAST) ==
            inv_skid_buffer_has_ltsm_word
  );

  assert_sideband_channel_inv_turns_message_next: assert property (
      u_message_arbitration.waited == '0 || inv_skid_buffer_has_message ||
        inv_messages_from_rdi != '0
  );

  assert_sideband_channel_inv_turns_message_grant_count: assert property (
      u_message_arbitration.other_grant_count == '0 ||
          u_message_arbitration.arbitration_settled &&
        !inv_skid_buffer_has_request && !inv_skid_buffer_has_completion
  );

  assert_sideband_channel_inv_turns_completion_next: assert property (
      u_completion_arbitration.waited == '0 ||
          inv_remote_response_in_skid_buffer ||
        inv_remote_response_in_queue ||
        !u_completion_arbitration.arbitration_settled &&
            inv_remote_response_collected
  );

  assert_sideband_channel_inv_turns_completion_grant_count: assert property (
      u_completion_arbitration.other_grant_count == '0 ||
        u_completion_arbitration.arbitration_settled &&
            !inv_skid_buffer_has_request
  );

  // Packet behind a request for this die doesn't count
  wire inv_has_remote_packet_from_rdi = inv_messages_from_rdi != '0 ||
    inv_completions_from_rdi != '0 ||
    inv_requests_from_rdi != '0 && inv_loopback_requests_queued == '0;

  assert_sideband_channel_inv_turns_adapter_next: assert property (
      u_adapter_arbitration.waited == '0 || inv_has_remote_packet_from_rdi ||
        inv_skid_buffer_full && !inv_skid_buffer_has_ltsm_word ||
          !u_adapter_arbitration.arbitration_settled &&
            (inv_message_collected || inv_remote_response_collected ||
                inv_local_request_collected)
  );

  assert_sideband_channel_inv_turns_adapter_grant_count: assert property (
      u_adapter_arbitration.other_grant_count == '0 ||
          u_adapter_arbitration.arbitration_settled &&
        !inv_skid_buffer_has_ltsm_word &&
          (inv_skid_buffer_full ||
              inv_arbiter_last_granted == LTSM_GRANTED_LAST)
  );

  assert_sideband_channel_inv_turns_loopback_count_bounded: assert property (
      loopback_requests_past_response <=
          loopback_count_t'(MAX_LOOPBACK_REQUESTS) &&
        loopback_requests_past_request <=
            loopback_count_t'(MAX_LOOPBACK_REQUESTS)
  );

  assert_sideband_channel_inv_turns_ltsm_next: assert property (
      u_ltsm_arbitration.waited == '0 || inv_ltsm_tx_slot_valid != '0
  );

  assert_sideband_channel_inv_turns_ltsm_grant_count: assert property (
      u_ltsm_arbitration.other_grant_count == '0 ||
          u_ltsm_arbitration.arbitration_settled &&
        (!inv_skid_buffer_full || inv_skid_buffer_has_ltsm_word) &&
          inv_arbiter_last_granted != LTSM_GRANTED_LAST ||
        inv_skid_buffer_has_ltsm_word
  );

  // Toward the Adapter a message has left before the next packet arrives. Each
  // step has a latest cycle, counted from the packet's arrival. The credit of
  // the previous message may take a while, and the clocks stop meanwhile.
  localparam int MAX_CYCLES_IN_LINK_QUEUE = 4;
  localparam int MAX_CYCLES_TO_CLOCK_REQUEST = 28;
  localparam int MAX_CYCLES_TO_PL_CFG = 40;
  localparam int CYCLE_COUNT_WIDTH = $bits(cycles_since_link_arrival) + 1;
  typedef logic [CYCLE_COUNT_WIDTH-1:0] cycle_count_t;
  wire cycle_count_t inv_cycles_since_link_packet =
      cycle_count_t'(cycles_since_link_arrival);

  assert_sideband_channel_inv_bounded_counters_consistent: assert property (
      cycles_since_link_arrival != '0 && inv_cycles_since_link_packet <=
        cycle_count_t'(MIN_LINK_SPACING_CYCLES) && tx_hold_cycles <=
          $bits(tx_hold_cycles)'(MAX_TX_HOLD_CYCLES) &&
              cycle_count_t'(u_message_credit.cycles_since_credit) <=
            cycle_count_t'(u_message_credit.MAX_CREDIT_RETURN_CYCLES)
  );

  // Only a request or a completion ever has to wait outside
  assert_sideband_channel_inv_bounded_link_packet_accepted: assert property (
      !pl_traffic_bounded || !deserializer_valid ||
          u_deserializer_pins.packet_arrives ||
        deserializer_packet_mode && !is_message(opcode(deserializer_bits))
  );
  logic inv_ltsm_rx_buffer_blocks_link;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) inv_ltsm_rx_buffer_blocks_link <= 1'b0;
    else inv_ltsm_rx_buffer_blocks_link <= layer_out_valid && !layer_out_ready;
  end

  assert_sideband_channel_inv_bounded_link_never_blocked: assert property (
      !inv_ltsm_rx_buffer_blocks_link || layer_out_ready
  );
  wire cycle_count_t inv_cycles_until_ltsm_rx_buffer_free =
    cycle_count_t'(!(&inv_ltsm_rx_buffer_valid) ?
        0 : inv_ltsm_rx_buffer_blocks_link ? 1 : 2);
  wire inv_message_on_pl_cfg =
    rdi_out_valid && is_message(inv_outgoing_opcode);
  wire [COUNT_WIDTH-1:0] inv_pl_messages_in_line =
    COUNT_WIDTH'(inv_messages_from_link) + COUNT_WIDTH'(inv_messages_to_rdi) +
    COUNT_WIDTH'(dut.linkNode.rawValid) + COUNT_WIDTH'(inv_message_on_pl_cfg);
  wire inv_message_in_link_node = inv_messages_from_link != '0 ||
      dut.linkNode.rawValid;

  assert_sideband_channel_inv_bounded_one_message: assert property (
      !pl_traffic_bounded || inv_pl_messages_in_line <= COUNT_WIDTH'(1)
  );

  assert_sideband_channel_inv_bounded_message_moves_in_time: assert property (
      !pl_traffic_bounded || !inv_message_in_link_node ||
        inv_cycles_since_link_packet + inv_cycles_until_ltsm_rx_buffer_free <=
          cycle_count_t'(MAX_CYCLES_IN_LINK_QUEUE)
  );
  wire inv_message_waits_for_rdi = inv_messages_to_rdi != '0;
  wire inv_node_has_credit = dut.rdiIntfNode.txCreditCounter != '0;

  // Message for the training logic is in the buffer soon after it arrived,
  // and the previous one was taken as soon after its own arrival, as long as no
  // queue ran full
  wire inv_ltsm_rx_buffer_not_empty = inv_ltsm_rx_buffer_valid != '0;

  assert_sideband_channel_inv_bounded_ltsm_buffer_has_room: assert property (
      any_rx_queue_full ||
          COUNT_WIDTH'(inv_messages_to_rdi) < COUNT_WIDTH'(CREDITS)
  );

  assert_sideband_channel_inv_bounded_ltsm_message_accepted_in_time: assert
      property (
      !rx_queues_never_full || !deserializer_valid ||
          u_deserializer_pins.packet_arrives
  );

  assert_sideband_channel_inv_bounded_one_ltsm_message: assert property (
      !rx_queues_never_full ||
          COUNT_WIDTH'($countones(inv_ltsm_rx_buffer_valid)) +
        COUNT_WIDTH'(inv_messages_from_link) +
        COUNT_WIDTH'(dut.linkNode.rawValid) <= COUNT_WIDTH'(1)
  );

  assert_sideband_channel_inv_bounded_ltsm_message_moves_in_time: assert
      property (
      !rx_queues_never_full || !inv_message_in_link_node ||
        inv_cycles_since_link_packet + inv_cycles_until_ltsm_rx_buffer_free <=
          cycle_count_t'(MAX_CYCLES_IN_LINK_QUEUE)
  );

  assert_sideband_channel_inv_bounded_ltsm_message_timing: assert property (
      !rx_queues_never_full || !inv_ltsm_rx_buffer_not_empty ||
        inv_cycles_since_link_packet +
          cycle_count_t'(layer_out_valid ?
              (u_ltsm_rx_handshake.wait_cycles == '0 ? 1 : 0) :
            2) < cycle_count_t'(MAX_LTSM_RX_DELAY_CYCLES)
  );

  // No message for the training logic is inside while an answer is due
  assert_sideband_channel_inv_bounded_no_ltsm_message_before_resp: assert
      property (
      !response_awaited ||
          ltsm_rx_messages_pending == '0 && !ltsm_rx_messages_unknown &&
        words_ahead_of_request <= COUNT_WIDTH'(1) &&
        (request_word_left || ltsm_tx_words_pending > words_ahead_of_request) &&
        cycles_since_request_left <=
            $bits(cycles_since_request_left)'(MIN_RESPONSE_DELAY_CYCLES) &&
        cycles_since_request_accepted <=
          $bits(cycles_since_request_accepted)'(MIN_RESPONSE_DELAY_CYCLES) &&
        (request_word_left || cycles_since_request_left == '0) &&
          cycles_since_request_accepted >= cycles_since_request_left
  );

  assert_sideband_channel_inv_bounded_ltsm_messages_limited: assert property (
      cycles_since_ltsm_message <=
          $bits(cycles_since_ltsm_message)'(MIN_LTSM_RX_SPACING_CYCLES)
  );

  assert_sideband_channel_inv_bounded_ltsm_message_spacing: assert property (
      !rx_queues_never_full ||
        cycles_since_ltsm_message ==
            $bits(cycles_since_ltsm_message)'(MIN_LTSM_RX_SPACING_CYCLES) ||
        !inv_message_in_link_node && !inv_ltsm_rx_buffer_not_empty &&
          cycle_count_t'(cycles_since_ltsm_message) +
              cycle_count_t'(MAX_LTSM_RX_DELAY_CYCLES) >=
            inv_cycles_since_link_packet
  );

  assert_sideband_channel_inv_bounded_clock_requested_in_time: assert property (
      !pl_traffic_bounded || !inv_message_waits_for_rdi || rdi_activity ||
          !inv_node_has_credit ||
        inv_cycles_since_link_packet <=
            cycle_count_t'(MAX_CYCLES_TO_CLOCK_REQUEST)
  );

  assert_sideband_channel_inv_bounded_tx_hold_ends_in_time: assert property (
      !pl_traffic_bounded || !inv_message_waits_for_rdi || !rdi_txHold ||
          !rdi_activity ||
        inv_cycles_since_link_packet <=
          cycle_count_t'(MAX_CYCLES_TO_CLOCK_REQUEST) +
              cycle_count_t'(tx_hold_cycles)
  );
  wire [$bits(u_pl_cfg_bus.phase)-1:0] inv_phases_remaining =
    dut.rdiIntfNode.serializer.lastBeat - u_pl_cfg_bus.phase;

  assert_sideband_channel_inv_bounded_message_on_pl_cfg_in_time: assert property
      (
      !pl_traffic_bounded || !inv_message_waits_for_rdi ||
        inv_cycles_since_link_packet + cycle_count_t'(rdi_out_valid ?
            inv_phases_remaining : '0) <=
          cycle_count_t'(MAX_CYCLES_TO_PL_CFG)
  );

  assert_sideband_channel_inv_bounded_message_delivered_in_time: assert property
      (
      !pl_traffic_bounded || !inv_message_on_pl_cfg ||
        inv_cycles_since_link_packet <=
          cycle_count_t'(MAX_CYCLES_TO_PL_CFG + 1) +
              cycle_count_t'(u_pl_cfg_bus.phase)
  );

  // Credit of the previous message is returned early enough
  wire inv_pl_message_pending = inv_message_in_link_node ||
      inv_message_waits_for_rdi ||
    inv_message_on_pl_cfg && !pl_cfg_packet_open;

  assert_sideband_channel_inv_bounded_message_credits_limited: assert property (
      !pl_traffic_bounded || u_message_credit.credits_pending <= 2
  );

  assert_sideband_channel_inv_bounded_credit_age_consistent: assert property (
      !pl_traffic_bounded || u_message_credit.credits_pending == '0 ||
        cycle_count_t'(u_message_credit.cycles_since_credit) +
            cycle_count_t'(MAX_CYCLES_TO_PL_CFG + 2) >=
          inv_cycles_since_link_packet +
            cycle_count_t'(inv_pl_message_pending ?
                MIN_LINK_SPACING_CYCLES : 0) +
              cycle_count_t'(u_message_credit.credits_pending == 2 ?
                  MIN_LINK_SPACING_CYCLES : 0)
  );

  assert_sideband_channel_inv_bounded_credits_available: assert property (
      COUNT_WIDTH'(CREDITS) == COUNT_WIDTH'(pl_cfg_credits_available) +
        COUNT_WIDTH'(u_message_credit.credits_pending) +
            COUNT_WIDTH'(request_credits_in_use)
  );
  wire inv_request_starts_on_pl_cfg =
    rdi_out_valid && !pl_cfg_packet_open && is_any_request(inv_outgoing_opcode);

  assert_sideband_channel_inv_bounded_reqs_to_rdi_limited: assert property (
      !pl_traffic_bounded ||
          request_credits_in_use + $bits(request_credits_in_use)'(
        inv_request_starts_on_pl_cfg) < $bits(request_credits_in_use)'(CREDITS)
  );

  assert_sideband_channel_inv_bounded_reqs_inside_limited: assert property (
      !pl_traffic_bounded || SUM_WIDTH'(requests_inside_channel) >=
        SUM_WIDTH'(inv_requests_to_rdi) +
            SUM_WIDTH'(inv_request_starts_on_pl_cfg) +
        SUM_WIDTH'(inv_requests_from_link)
  );

  assert_sideband_channel_inv_bounded_reqs_from_link_limited: assert property (
      !pl_traffic_bounded ||
          SUM_WIDTH'(requests_inside_channel) <= SUM_WIDTH'(MAX_REMOTE_REQUESTS)
  );

  assert_sideband_channel_inv_bounded_all_reqs_limited: assert property (
      !pl_traffic_bounded || SUM_WIDTH'(requests_inside_channel) +
        SUM_WIDTH'(request_credits_in_use) < SUM_WIDTH'(CREDITS)
  );

  assert_sideband_channel_inv_turns_pl_message_next: assert property (
      !u_pl_message_arbitration.arbitration_settled || inv_message_on_pl_cfg ||
        inv_message_waits_for_rdi
  );

  assert_sideband_channel_inv_turns_pl_message_grant_count: assert property (
      u_pl_message_arbitration.other_grant_count == '0 ||
        u_pl_message_arbitration.arbitration_settled && (!rdi_out_valid ||
            inv_message_on_pl_cfg)
  );

  assert_sideband_channel_inv_turns_wait_count_bounded: assert property (
      u_message_arbitration.waited <= 2 &&
          u_completion_arbitration.waited <= 2 &&
        u_adapter_arbitration.waited <= 2 && u_ltsm_arbitration.waited <= 2 &&
        u_pl_message_arbitration.waited <= 4 &&
            u_pl_completion_arbitration.waited <= 4
  );

  // Completion from the link advances immediately, unless the RDI queue is
  // full or receives one of our own. In both cases that queue fills up while a
  // completion waits here, as one enters each cycle and one leaves every other
  // cycle. Only a message may interrupt that for a few cycles.
  localparam int RDI_QUEUE_REFILL_LEVEL = 2 * (CPL_DEPTH - 2);

  assert_sideband_channel_inv_bounded_only_register_access_blocked: assert
      property (
      !pl_traffic_bounded || !deserializer_valid ||
          u_deserializer_pins.packet_arrives ||
        !is_completion(opcode(deserializer_bits)) || linkReset ||
        inv_completions_from_link >= $bits(inv_completions_from_link)'(
          CPL_DEPTH - 1)
  );
  wire cycle_count_t inv_rdi_queue_refill_level =
      cycle_count_t'({inv_completions_to_rdi, 1'b0}) +
    cycle_count_t'(rdi_out_valid && u_pl_cfg_bus.phase == '0);
  wire cycle_count_t inv_completions_from_link_with_blocked =
    cycle_count_t'(inv_completions_from_link) +
      cycle_count_t'(deserializer_valid &&
          !u_deserializer_pins.packet_arrives && !linkReset &&
        is_completion(opcode(deserializer_bits)));

  // Completion with an undefined id is dropped here and adds nothing to that
  // queue. But each cycle takes one from here or adds one there, so the count
  // there stays ahead of the count here by this much, once that queue was full.
  localparam int MIN_QUEUE_LEAD = RDI_QUEUE_REFILL_LEVEL + 1 - CPL_DEPTH;

  // Arriving packet, or a message that goes first, costs a few
  localparam int MAX_QUEUE_LEAD_LOSS = MAX_CYCLES_IN_LINK_QUEUE + 2;
  wire inv_rdi_queue_ahead_of_link_queue =
    inv_rdi_queue_refill_level >= inv_completions_from_link_with_blocked +
      cycle_count_t'(MIN_QUEUE_LEAD);
  wire inv_rdi_queue_nearly_ahead =
    inv_rdi_queue_refill_level >= inv_completions_from_link_with_blocked +
      cycle_count_t'(MIN_QUEUE_LEAD - MAX_QUEUE_LEAD_LOSS) &&
    inv_rdi_queue_refill_level +
      cycle_count_t'(CPL_DEPTH + 1 + MAX_QUEUE_LEAD_LOSS +
          MAX_CYCLES_IN_LINK_QUEUE) >=
        {inv_completions_from_link_with_blocked, 1'b0} +
          (CYCLE_COUNT_WIDTH + 1)'(inv_cycles_since_link_packet) +
            (CYCLE_COUNT_WIDTH + 1)'(MIN_QUEUE_LEAD - MAX_QUEUE_LEAD_LOSS);

  assert_sideband_channel_inv_bounded_completions_limited: assert property (
      !pl_traffic_bounded || inv_completions_from_link == '0 ||
          inv_rdi_queue_ahead_of_link_queue ||
        inv_rdi_queue_nearly_ahead && (!inv_message_in_link_node ||
          inv_rdi_queue_refill_level + inv_cycles_since_link_packet + 1'b1 >=
            inv_completions_from_link_with_blocked +
                cycle_count_t'(MIN_QUEUE_LEAD)) ||
        inv_completions_from_link == 1 && !inv_message_in_link_node &&
          inv_rdi_queue_refill_level + 1'b1 >= inv_cycles_since_link_packet
  );

  assert_sideband_channel_inv_turns_pl_completion_wait_bounded: assert property
      (
      u_pl_completion_arbitration.waited == '0 ||
          local_request_state == RESPONSE_QUEUED &&
        (!inv_local_response_in_link_queue || inv_completions_to_rdi != '0 ||
         cycle_count_t'(u_pl_completion_arbitration.waited) <=
             inv_cycles_since_link_packet)
  );

  assert_sideband_channel_inv_turns_pl_completion_next: assert property (
      !u_pl_completion_arbitration.arbitration_settled ||
          inv_local_response_on_pl_cfg ||
        inv_local_response_in_rdi_queue || local_response_unreachable ||
        inv_local_response_in_link_queue && inv_completions_to_rdi != '0
  );

  assert_sideband_channel_inv_turns_pl_completion_grant_count: assert property (
      u_pl_completion_arbitration.other_grant_count == '0 ||
        u_pl_completion_arbitration.arbitration_settled &&
          !(rdi_out_valid && is_any_request(inv_outgoing_opcode))
  );

  //////////////////////
  // Progress helpers //
  //////////////////////
  // Number of packets that the link takes before one that is first in its queue
  localparam int MAX_GRANTS_TO_WAIT = 8;
  typedef logic [$clog2(MAX_GRANTS_TO_WAIT + 1)-1:0] grant_count_t;
  wire grant_count_t inv_grants_until_message_sent =
    !u_message_arbitration.arbitration_settled ?
        grant_count_t'(MAX_GRANTS_TO_WAIT) -
      grant_count_t'(u_message_arbitration.waited) :
    inv_skid_buffer_has_message ? 1 : inv_skid_buffer_has_ltsm_word ?
        2 : inv_skid_buffer_full ? 3 :
    inv_arbiter_last_granted == LTSM_GRANTED_LAST ? 1 : 2;
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_GRANTS_TO_WAIT)) u_inv_live_message (
    .clk, .rst, .is_waiting(adapter_tx_allowed && lp_message_waiting),
      .granted(serializer_accepted_message),
    .wait_canceled(!adapter_tx_allowed), .slot_available(serializer_ready),
      .left(inv_grants_until_message_sent));
  wire grant_count_t inv_grants_until_ltsm_word_accepted =
    inv_skid_buffer_has_ltsm_word ? 3 : inv_skid_buffer_full ? 2 :
    inv_arbiter_last_granted == LTSM_GRANTED_LAST ? 2 : 1;
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_GRANTS_TO_WAIT)) u_inv_live_layer (
    .clk, .rst, .is_waiting(!layer_in_ready), .granted(1'b0),
    .wait_canceled(layer_in_ready ||
        linkReset), .slot_available(serializer_ready),
    .left(inv_grants_until_ltsm_word_accepted));

  // Word inside is sent after the words ahead of it, and the Adapter may
  // have one turn of its own
  wire grant_count_t inv_grants_until_ltsm_word_sent =
      inv_skid_buffer_has_ltsm_word ? 1 :
    1 + grant_count_t'(inv_skid_buffer_full) +
      grant_count_t'(inv_arbiter_last_granted == LTSM_GRANTED_LAST);
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_GRANTS_TO_WAIT)) u_inv_live_layer_sent (
    .clk, .rst, .is_waiting(ltsm_tx_words_pending != '0),
        .granted(serializer_accepted_ltsm_word),
    .wait_canceled(linkReset), .slot_available(serializer_ready),
      .left(inv_grants_until_ltsm_word_sent));

  // Word with the serializer has been sent by the time the serializer is
  // ready again
  wire grant_count_t inv_grants_until_ltsm_word_reported =
    ltsm_word_leaving ? 1 : 1 + inv_grants_until_ltsm_word_sent;
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_GRANTS_TO_WAIT)) u_inv_live_left (
    .clk, .rst, .is_waiting(ltsm_tx_words_not_reported != '0),
        .granted(layer_txLeft),
      .wait_canceled(1'b0),
    .slot_available(serializer_ready),
        .left(inv_grants_until_ltsm_word_reported));

  // What the node of the RDI offers goes into the link's buffer, one packet
  // before it is sent. While the remote is unreachable it only waits for room
  // in the RDI queue, which frees a place with each packet that leaves.
  wire inv_node_packet_waiting = adapter_tx_allowed && node_packet_valid;
  wire grant_count_t inv_grants_until_node_packet_accepted =
    inv_skid_buffer_has_ltsm_word ? 2 : inv_skid_buffer_full ? 3 :
    inv_arbiter_last_granted == LTSM_GRANTED_LAST ? 1 : 2;
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_GRANTS_TO_WAIT)) u_inv_live_node_taken (
    .clk, .rst, .is_waiting(inv_node_packet_waiting),
        .granted(node_packet_ready),
    .wait_canceled(!adapter_tx_allowed ||
        !node_packet_valid), .slot_available(serializer_ready),
    .left(inv_grants_until_node_packet_accepted));

  // Packets inside are sent before RESET. The Adapter still gets its turn
  // while the training logic has something to send.
  wire grant_count_t inv_ltsm_tx_words_waiting =
    grant_count_t'(inv_ltsm_tx_buffer_full) + grant_count_t'(layer_in_valid);
  wire grant_count_t inv_grants_until_all_sent =
      1 + grant_count_t'(inv_skid_buffer_full) +
    2 * inv_ltsm_tx_words_waiting -
    grant_count_t'(inv_ltsm_tx_words_waiting != '0 &&
      inv_arbiter_last_granted != LTSM_GRANTED_LAST);
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_GRANTS_TO_WAIT)) u_inv_live_sent (
    .clk, .rst, .is_waiting(link_ctrl_freezeAcceptingPackets),
    .granted(link_ctrl_allPacketsSent),
    .wait_canceled(!link_ctrl_freezeAcceptingPackets),
        .slot_available(serializer_ready),
    .left(inv_grants_until_all_sent));

  // In each pause the messages run out and at least one completion is sent.
  // This is how many packets the link takes until then.
  typedef logic [$clog2(MESSAGE_PAUSE_SLOTS):0] slot_total_t;
  wire slot_total_t inv_messages_from_rdi_remaining =
    slot_total_t'(inv_messages_from_rdi) +
        slot_total_t'(inv_message_collected) +
    slot_total_t'(lp_cfg_packet_open && is_message(lp_cfg_opcode));
  wire slot_total_t inv_slots_until_messages_drained =
      inv_skid_buffer_has_completion ? 1 :
    1 + slot_total_t'(inv_skid_buffer_full) +
        2 * inv_messages_from_rdi_remaining +
      slot_total_t'(inv_arbiter_last_granted != LTSM_GRANTED_LAST);
  logic inv_completion_sent_since_pause;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inv_completion_sent_since_pause <= 1'b0;
    end else begin
      inv_completion_sent_since_pause <= u_message_pause.is_waiting &&
          !message_traffic_paused &&
        (inv_completion_sent_since_pause || serializer_accepted_completion);
    end
  end

  assert_sideband_channel_inv_progress_messages_drain_in_pause: assert property
      (
      !u_completion_arbitration.arbitration_settled ||
          inv_completion_sent_since_pause ||
        slot_total_t'(u_message_pause.quiet_slots) +
            inv_slots_until_messages_drained <=
          slot_total_t'(MESSAGE_PAUSE_SLOTS)
  );

  assert_sideband_channel_inv_progress_pause_starts_with_completion: assert
      property (
      u_completion_arbitration.arbitration_settled ||
          !u_message_pause.is_waiting ||
        u_message_pause.quiet_slots <= $bits(u_message_pause.quiet_slots)'(
          u_completion_arbitration.waited)
  );

  // All of those go before the completion, so it is sent before the pause is
  // over
  wire slot_total_t inv_slots_until_remote_response_sent =
      inv_remote_response_in_skid_buffer ? 1 :
    1 + slot_total_t'(inv_skid_buffer_full) +
        2 * (inv_messages_from_rdi_remaining +
      slot_total_t'(inv_remote_response_in_queue ?
          inv_completions_ahead_of_remote_response :
        inv_completions_from_rdi)) + slot_total_t'(inv_arbiter_last_granted !=
            LTSM_GRANTED_LAST);

  assert_sideband_channel_inv_progress_completion_within_pause: assert property
      (
      !u_message_pause.is_waiting ||
          !u_completion_arbitration.arbitration_settled ||
        slot_total_t'(u_message_pause.quiet_slots) +
            inv_slots_until_remote_response_sent <
          slot_total_t'(MESSAGE_PAUSE_SLOTS)
  );
  localparam int MAX_COMPLETIONS_TO_WAIT = 40;
  typedef logic [$clog2(MAX_COMPLETIONS_TO_WAIT + 1)-1:0] completion_count_t;
  wire completion_count_t inv_completions_until_remote_response_sent =
    completion_count_t'(inv_completion_sent_since_pause) + 1 +
    (inv_remote_response_in_skid_buffer ?
        '0 : completion_count_t'(inv_skid_buffer_has_completion) +
      (inv_remote_response_in_queue ?
        completion_count_t'(inv_completions_ahead_of_remote_response) :
          completion_count_t'(inv_completions_from_rdi) + 1));
  progress_inv #(.MAX_SLOTS_TO_WAIT(
      MAX_COMPLETIONS_TO_WAIT)) u_inv_live_completion (
    .clk, .rst, .is_waiting(u_message_pause.is_waiting),
        .granted(remote_response_sent),
    .wait_canceled(!adapter_tx_allowed),
        .slot_available(message_traffic_paused),
      .left(inv_completions_until_remote_response_sent));

  // While the remote is unreachable each packet from the Adapter leaves its
  // queue soon, as only the answers to its requests have to wait for the RDI.
  // These are cycles, and the costs are the most that a packet can take.
  localparam int MAX_CYCLES_PER_PL_PACKET = 16;
  localparam int MAX_CYCLES_TO_WAIT = 256 * CREDITS - 1;
  typedef logic [$clog2(MAX_CYCLES_TO_WAIT + 1)-1:0] wait_cycles_t;

  // Each request costs four more than its answer. It is written as two
  // products, as the tool would cut out a product with 20.
  function automatic wait_cycles_t cycles_for_requests(wait_cycles_t requests);
    return MAX_CYCLES_PER_PL_PACKET * requests + 4 * requests;
  endfunction
  wire inv_request_collected = inv_packet_collected &&
      is_any_request(inv_collected_opcode);
  wire inv_request_being_collected = lp_cfg_packet_open &&
      is_any_request(lp_cfg_opcode);

  // Packet arrives in two phases, and one leaves in each cycle. While the
  // answers fill their queue, the requests wait and this may continue.
  localparam int MIN_DROP_CYCLES = 3;
  wire wait_cycles_t inv_cycles_to_drop_packets =
    2 * (wait_cycles_t'(inv_messages_from_rdi) +
         wait_cycles_t'(inv_completions_from_rdi)) +
    (inv_packet_collected && !inv_request_collected ? 2 : 0) +
    wait_cycles_t'(lp_cfg_packet_open && !inv_request_being_collected);
  wire wait_cycles_t inv_cycles_until_packets_dropped =
    inv_completions_to_rdi == $bits(inv_completions_to_rdi)'(CPL_DEPTH) &&
      inv_cycles_to_drop_packets < wait_cycles_t'(MIN_DROP_CYCLES) ?
        wait_cycles_t'(MIN_DROP_CYCLES) :
      inv_cycles_to_drop_packets;

  // For a request the messages go first, alternating with those of the training
  // logic
  localparam int MAX_PRIORITY_SLOTS = 2 * CREDITS + 16;
  wire inv_skid_buffer_has_priority_packet =
    inv_skid_buffer_full && !inv_skid_buffer_has_completion &&
        !inv_skid_buffer_has_request;
  wire inv_priority_packets_present =
    inv_messages_from_rdi_remaining != '0 || inv_ltsm_tx_buffer_full ||
      inv_skid_buffer_has_priority_packet;

  // Message that is still arriving may be passed until it has fully arrived
  wire slot_total_t inv_phases_until_message_collected =
    lp_cfg_packet_open && is_message(lp_cfg_opcode) ?
      slot_total_t'(RDI_PHASES + 1) - slot_total_t'(u_lp_cfg_bus.phase) :
      slot_total_t'(inv_message_collected);
  wire slot_total_t inv_slots_until_priority_packets_sent =
    1 + slot_total_t'(inv_skid_buffer_full) +
        2 * inv_messages_from_rdi_remaining +
      inv_phases_until_message_collected +
        (!inv_ltsm_tx_buffer_full ?
            0 : inv_arbiter_last_granted == LTSM_GRANTED_LAST ? 3 : 1);

  assert_sideband_channel_inv_progress_req_pause_bounded: assert property (
      slot_total_t'(u_request_pause.quiet_slots) < slot_total_t'(
          REMOTE_TIMEOUT_SLOTS)
  );
  wire inv_local_request_not_queued_yet =
    !inv_local_request_in_queue && !inv_local_request_in_skid_buffer;

  assert_sideband_channel_inv_progress_pause_starts_with_req: assert property (
      !u_request_pause.is_waiting || !inv_local_request_not_queued_yet ||
        u_request_pause.quiet_slots <=
            slot_total_t'(local_request_state == REQUEST_QUEUED)
  );

  // It waits until it is sent, and no answer to it comes before that
  logic inv_local_request_waiting_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inv_local_request_waiting_q <= 1'b0;
    end else begin
      inv_local_request_waiting_q <=
        adapter_tx_allowed && local_request_waiting && !local_request_sent;
    end
  end

  assert_sideband_channel_inv_progress_waiting_req_stable: assert property (
      !inv_local_request_waiting_q || local_request_waiting ||
          !adapter_tx_allowed
  );

  assert_sideband_channel_inv_progress_priority_packets_bounded: assert property
      (
      !u_request_pause.is_waiting || inv_local_request_not_queued_yet ||
        !inv_priority_packets_present ||
        slot_total_t'(u_request_pause.quiet_slots) +
            inv_slots_until_priority_packets_sent <=
          slot_total_t'(MAX_PRIORITY_SLOTS)
  );

  // Each request that the remote has open still owes an answer, wherever it is.
  // After the old Link there is none left that the remote doesn't count.
  wire [SUM_WIDTH-1:0] inv_remote_requests_unanswered =
    inv_remote_requests_inside + SUM_WIDTH'(remote_requests_at_adapter) +
      inv_remote_responses_inside;

  assert_sideband_channel_inv_progress_resps_bounded: assert property (
      !remote_has_one_request || urRegAccess ||
        inv_remote_requests_unanswered <= SUM_WIDTH'(remote_requests_pending)
  );

  // Adapter has answered by then, and RAW mode drops the answers
  assert_sideband_channel_inv_progress_old_reqs_expired: assert property (
      !remote_has_one_request ||
        cycles_in_raw_mode < raw_mode_cycle_t'(
            MAX_CYCLES_TO_RESPOND_IN_RESET) ||
        remote_requests_at_adapter == '0
  );

  assert_sideband_channel_inv_progress_no_completion_in_raw_mode: assert
      property (
      !raw_mode || !inv_skid_buffer_has_completion
  );

  assert_sideband_channel_inv_progress_resps_drain_in_reset: assert property (
      !remote_has_one_request || !raw_mode ||
          inv_remote_responses_inside == '0 ||
        cycles_in_raw_mode <=
            raw_mode_cycle_t'(MAX_CYCLES_TO_RESPOND_IN_RESET) ||
        wait_cycles_t'(cycles_in_raw_mode) + inv_cycles_until_packets_dropped +
            1 <=
          wait_cycles_t'(MIN_RAW_MODE_CYCLES)
  );

  assert_sideband_channel_inv_progress_resps_gone_after_reset: assert property (
      !remote_has_one_request ||
          cycles_in_raw_mode != raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES) ||
        inv_remote_requests_unanswered == '0
  );

  // Then at most one completion gets between two of our requests. One more may
  // arrive after a timeout. The remote's next one is counted from when it may
  // arrive, and by then a request of ours is in flight to the serializer.
  logic inv_remote_request_since_pause;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inv_remote_request_since_pause <= 1'b0;
    end else begin
      inv_remote_request_since_pause <= u_request_pause.is_waiting &&
        !u_request_pause.new_packet_starts && !request_traffic_paused &&
        (inv_remote_request_since_pause || received_request);
    end
  end

  assert_sideband_channel_inv_progress_remote_req_count_bounded: assert property
      (
      !inv_remote_request_since_pause ||
        slot_total_t'(slots_since_remote_request) <=
            slot_total_t'(u_request_pause.quiet_slots)
  );
  wire inv_next_remote_request_counts =
    remote_requests_pending == '0 && (!completion_leaving ||
        inv_skid_buffer_has_request);
  wire slot_total_t inv_completions_ahead_of_local_request =
    slot_total_t'(inv_remote_requests_unanswered) -
        slot_total_t'(inv_skid_buffer_has_completion);
  wire slot_total_t inv_slots_until_local_request_sent =
      inv_local_request_in_skid_buffer ? 1 :
    1 + slot_total_t'(inv_skid_buffer_full) +
        2 * (inv_completions_ahead_of_local_request +
      slot_total_t'(!inv_remote_request_since_pause) +
        slot_total_t'(inv_next_remote_request_counts)) +
    4 * (1 + slot_total_t'(inv_local_request_in_queue ?
        inv_requests_ahead_of_local_request :
      inv_requests_from_rdi));
  wire slot_total_t inv_request_pause_slots =
    slot_total_t'(u_request_pause.quiet_slots) > slot_total_t'(
        MAX_PRIORITY_SLOTS) ?
      slot_total_t'(u_request_pause.quiet_slots) :
          slot_total_t'(MAX_PRIORITY_SLOTS);

  assert_sideband_channel_inv_progress_req_within_pause: assert property (
      !remote_has_one_request || !u_request_pause.is_waiting ||
          inv_local_request_not_queued_yet ||
        inv_priority_packets_present && !inv_local_request_in_skid_buffer ||
        (inv_local_request_in_skid_buffer ?
            slot_total_t'(u_request_pause.quiet_slots) :
           inv_request_pause_slots) +
             inv_slots_until_local_request_sent < slot_total_t'(
                 REMOTE_TIMEOUT_SLOTS)
  );

  localparam int MAX_CYCLES_TO_RDI = 64;
  localparam int MAX_MESSAGE_DELIVERY_CYCLES = 48;
  typedef logic [$clog2(MAX_CYCLES_TO_RDI + 1)-1:0] cycles_to_rdi_t;
  wire inv_pl_message_waiting =
    pl_traffic_bounded && pl_messages_pending != '0 && !pl_messages_unknown;
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_CYCLES_TO_RDI)) u_inv_live_up_message (
    .clk, .rst, .is_waiting(inv_pl_message_waiting), .granted(pl_cfg_message),
    .wait_canceled(pl_messages_unknown), .slot_available(1'b1),
    .left(cycles_to_rdi_t'(MAX_MESSAGE_DELIVERY_CYCLES) -
      cycles_to_rdi_t'(inv_cycles_since_link_packet)));

  // Cycles until the next completion is at the Adapter. A message may go before
  // it, and one more may arrive from the link meanwhile.
  typedef logic [8:0] cycles_needed_t;
  localparam int CYCLES_PER_PACKET = 5;
  localparam int CYCLES_FROM_LINK_TO_RDI = 6;
  localparam int CYCLES_FOR_INTERLEAVED_MESSAGE = 56;
  wire inv_message_pending_for_rdi = inv_message_in_link_node ||
      inv_message_waits_for_rdi;
  wire inv_completion_on_pl_cfg =
    rdi_out_valid && is_completion(inv_outgoing_opcode);
  wire cycles_needed_t inv_pl_cfg_busy_cycles =
    rdi_out_valid ? cycles_needed_t'(inv_phases_remaining) + 1 : '0;

  // Clocks stay up as long as something can be sent
  wire inv_pl_packet_can_start = inv_completions_to_rdi != '0 ||
    pl_cfg_credits_available != '0 && (inv_message_waits_for_rdi ||
        inv_requests_to_rdi != '0);
  wire cycles_needed_t inv_tx_hold_cycles_remaining =
      cycles_needed_t'(MAX_TX_HOLD_CYCLES + 1) -
    cycles_needed_t'(!rdi_activity || !inv_pl_packet_can_start ? 0 :
      rdi_txHold ? tx_hold_cycles : MAX_TX_HOLD_CYCLES + 1);
  wire cycles_needed_t inv_cycles_until_message_sent =
      inv_message_pending_for_rdi ?
    cycles_needed_t'(MAX_CYCLES_TO_PL_CFG + CYCLES_PER_PACKET + 1) -
      cycles_needed_t'(inv_cycles_since_link_packet) :
    inv_pl_cfg_busy_cycles + inv_tx_hold_cycles_remaining;
  wire cycles_needed_t inv_cycles_until_next_completion =
    inv_completion_on_pl_cfg ? inv_pl_cfg_busy_cycles :
      inv_cycles_until_message_sent + CYCLES_PER_PACKET +
        (inv_completions_to_rdi == '0 ?
            cycles_needed_t'(CYCLES_FROM_LINK_TO_RDI) : '0);
  wire cycles_needed_t inv_cycles_until_next_completion_with_packet =
    inv_cycles_until_next_completion +
      (cycles_needed_t'(inv_cycles_since_link_packet) +
          inv_cycles_until_next_completion >=
        cycles_needed_t'(MIN_LINK_SPACING_CYCLES) ?
          cycles_needed_t'(CYCLES_FOR_INTERLEAVED_MESSAGE) : '0);
  localparam int MAX_PACKET_WINDOWS = 80 + CREDITS;
  typedef logic [$clog2(MAX_PACKET_WINDOWS + 1)-1:0] window_count_t;

  // This die's own requests are sent to the Adapter as completions too, which
  // includes those that wait and as many as may still arrive
  wire window_count_t inv_loopback_requests_waiting =
    window_count_t'(inv_loopback_requests_queued) +
      window_count_t'(inv_request_collected &&
          parity_good(inv_collected_packet) &&
        dstid(inv_collected_packet) == ID_PHY);
  wire window_count_t inv_completions_until_local_response = 1 +
    (inv_local_response_on_pl_cfg ?
        '0 : window_count_t'(inv_completion_on_pl_cfg) +
      (inv_local_response_in_rdi_queue ?
          window_count_t'(inv_completions_ahead_in_rdi_queue) :
       window_count_t'(inv_completions_to_rdi) + inv_loopback_requests_waiting +
         window_count_t'(MAX_LOOPBACK_REQUESTS) -
             window_count_t'(loopback_requests_past_response) +
         (inv_local_response_in_link_queue ?
             window_count_t'(inv_completions_ahead_in_link_queue) :
          window_count_t'(inv_completions_from_link))));

  // Answer to a request for this die is in the same queue
  wire inv_loopback_completion_leaving =
    pl_traffic_bounded && local_request_state == REQUEST_QUEUED &&
        local_request_is_loopback_q &&
      (inv_local_response_in_rdi_queue || inv_local_response_on_pl_cfg);
  progress_window_inv #(.MAX_WINDOWS_TO_WAIT(
      MAX_PACKET_WINDOWS)) u_inv_live_up_completion (
    .clk, .rst,
      .is_waiting(bounded_response_queued && loopback_requests_limited ||
        inv_loopback_completion_leaving),
    .granted(local_response_delivered),
    .wait_canceled(local_response_unreachable),
        .earlier_packet_sent(pl_cfg_completion),
    .cycles_to_next_packet(inv_cycles_until_next_completion_with_packet),
      .left(inv_completions_until_local_response));

  // Request also waits for the completions, and those keep arriving. But for
  // each one that arrives two packets leave, and the first of the two is
  // spared. A word with a bad access is dropped, so it is never counted here,
  // and neither is a completion with an undefined id.
  wire inv_packet_blocked_at_link = deserializer_valid &&
      !u_deserializer_pins.packet_arrives &&
    deserializer_packet_mode && deserializer_parity_good &&
        !deserializer_invalid;
  wire inv_completion_blocked_at_link =
    inv_packet_blocked_at_link && is_completion(opcode(deserializer_bits)) &&
    !inv_is_unroutable_completion(deserializer_bits);
  wire inv_routable_completion_arrives = u_deserializer_pins.packet_arrives &&
    deserializer_packet_mode && deserializer_parity_good &&
        !deserializer_invalid &&
    is_completion(opcode(deserializer_bits)) &&
    !inv_is_unroutable_completion(deserializer_bits);
  wire inv_register_access_delivered = pl_cfg_completion || pl_cfg_request;
  wire inv_remote_request_waiting_for_rdi = bounded_request_queued &&
      loopback_requests_limited;
  logic inv_next_completion_excused;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inv_next_completion_excused <= 1'b1;
    end else begin
      inv_next_completion_excused <=
        !inv_routable_completion_arrives &&
          (inv_next_completion_excused || inv_register_access_delivered ||
            !inv_remote_request_waiting_for_rdi);
    end
  end
  localparam int CYCLES_PER_REQUEST_MOVE = 4;
  localparam int REQUEST_WINDOW_CYCLES = 256;
  localparam int CYCLES_FOR_INTERLEAVED_PACKET = 80;
  wire inv_no_completion_for_rdi = inv_completions_to_rdi == '0 &&
    inv_routable_completions_from_link == '0 && !inv_completion_blocked_at_link;

  // Loaded packet takes its credit in its first phase
  wire inv_outgoing_packet_takes_credit = rdi_out_valid &&
      !pl_cfg_packet_open &&
    !is_completion(inv_outgoing_opcode);
  wire cycles_needed_t inv_cycles_until_credit =
    pl_cfg_credits_available !=
        $bits(pl_cfg_credits_available)'(inv_outgoing_packet_takes_credit) ?
      '0 :
    cycles_needed_t'(u_message_credit.MAX_CREDIT_RETURN_CYCLES +
        MAX_TX_HOLD_CYCLES + 2) -
      cycles_needed_t'(u_message_credit.cycles_since_credit);

  // Where a request isn't spared, one of the two packets is a completion, which
  // takes no credit. So the second needs none if a completion is still to come
  // after the loaded packet. A waiting message takes a credit before it.
  wire inv_second_packet_is_completion =
    rdi_out_valid && !inv_message_on_pl_cfg && !inv_no_completion_for_rdi;
  wire cycles_needed_t inv_cycles_until_second_credit =
      inv_second_packet_is_completion ||
    pl_cfg_credits_available > $bits(pl_cfg_credits_available)'(
        inv_outgoing_packet_takes_credit) +
      $bits(pl_cfg_credits_available)'(inv_message_pending_for_rdi) ? '0 :
    cycles_needed_t'(u_message_credit.MAX_CREDIT_RETURN_CYCLES +
        MAX_TX_HOLD_CYCLES + 2) -
      cycles_needed_t'(u_message_credit.cycles_since_credit);

  // Message that goes first takes a credit too
  wire cycles_needed_t inv_cycles_until_credit_after_message =
    pl_cfg_credits_available > $bits(pl_cfg_credits_available)'(1) +
      $bits(pl_cfg_credits_available)'(inv_outgoing_packet_takes_credit) ? '0 :
        cycles_needed_t'(u_message_credit.MAX_CREDIT_RETURN_CYCLES +
            MAX_TX_HOLD_CYCLES + 2) -
          cycles_needed_t'(u_message_credit.cycles_since_credit);
  function automatic cycles_needed_t larger_of(cycles_needed_t one,
      cycles_needed_t other);
    return one > other ? one : other;
  endfunction

  // Request in the queue from the link advances within a few cycles, and an
  // undefined completion there is dropped first
  wire cycles_needed_t inv_cycles_until_link_packet_moves =
    cycles_needed_t'(CYCLES_FROM_LINK_TO_RDI) +
      cycles_needed_t'(inv_cycles_until_ltsm_rx_buffer_free) +
        cycles_needed_t'(CYCLES_PER_REQUEST_MOVE) * cycles_needed_t'(
            inv_requests_from_link) +
          cycles_needed_t'(inv_completions_from_link -
              inv_routable_completions_from_link) +
            (inv_packet_blocked_at_link ?
                cycles_needed_t'(CYCLES_PER_REQUEST_MOVE + 1) : '0);
  wire inv_request_to_rdi_present = inv_requests_to_rdi != '0;

  // Credit may arrive and the queue may advance at the same time, and also
  // while the previous packet is being sent
  wire cycles_needed_t inv_cycles_until_first_request =
      inv_request_to_rdi_present ?
    inv_pl_cfg_busy_cycles + larger_of(inv_cycles_until_credit,
        inv_tx_hold_cycles_remaining) :
    larger_of(inv_pl_cfg_busy_cycles + inv_cycles_until_credit,
      larger_of(inv_pl_cfg_busy_cycles, inv_cycles_until_link_packet_moves) +
        cycles_needed_t'(MAX_TX_HOLD_CYCLES + 1));
  wire cycles_needed_t inv_cycles_until_first_packet_sent =
    rdi_out_valid && !inv_message_on_pl_cfg ? inv_pl_cfg_busy_cycles :
    CYCLES_PER_PACKET + (!inv_no_completion_for_rdi ?
        inv_cycles_until_message_sent +
        (inv_completions_to_rdi != '0 ?
            '0 : cycles_needed_t'(CYCLES_FROM_LINK_TO_RDI)) :
      inv_message_pending_for_rdi ?
        larger_of(inv_cycles_until_credit_after_message,
          inv_request_to_rdi_present ? inv_cycles_until_message_sent :
            larger_of(inv_cycles_until_message_sent,
                inv_cycles_until_link_packet_moves) +
              cycles_needed_t'(MAX_TX_HOLD_CYCLES + 1)) :
      inv_cycles_until_first_request);

  // With two completions close to the RDI the second no longer has to come from
  // the link, however many undefined ones wait there
  wire inv_second_completion_present =
      cycles_needed_t'(inv_completions_to_rdi) +
    cycles_needed_t'(inv_completion_on_pl_cfg) >= cycles_needed_t'(2);
  wire cycles_needed_t inv_cycles_until_next_request =
    inv_remote_request_on_pl_cfg ?
        inv_pl_cfg_busy_cycles : inv_cycles_until_first_packet_sent +
    (inv_next_completion_excused ? '0 :
      cycles_needed_t'(CYCLES_PER_PACKET) +
        (inv_second_completion_present ?
            cycles_needed_t'(MAX_TX_HOLD_CYCLES + 1) :
          larger_of(inv_cycles_until_second_credit,
            cycles_needed_t'(MAX_TX_HOLD_CYCLES + 1) +
                inv_cycles_until_link_packet_moves)));
  wire cycles_needed_t inv_cycles_until_next_request_with_packet =
      inv_cycles_until_next_request +
    (cycles_needed_t'(inv_cycles_since_link_packet) +
        inv_cycles_until_next_request >=
      cycles_needed_t'(MIN_LINK_SPACING_CYCLES) ?
          cycles_needed_t'(CYCLES_FOR_INTERLEAVED_PACKET) :
        '0);

  assert_sideband_channel_inv_progress_unexcused_completion_inside: assert
      property (
      !inv_remote_request_waiting_for_rdi || inv_next_completion_excused ||
        !inv_no_completion_for_rdi ||
            rdi_out_valid && is_completion(inv_outgoing_opcode)
  );

  assert_sideband_channel_inv_progress_completion_excuse_condition: assert
      property (
      !inv_remote_request_waiting_for_rdi || inv_next_completion_excused ||
        !inv_message_pending_for_rdi && !inv_message_on_pl_cfg &&
          cycles_needed_t'(inv_cycles_since_link_packet) +
            inv_cycles_until_next_request < cycles_needed_t'(
                MIN_LINK_SPACING_CYCLES)
  );
  wire inv_request_on_pl_cfg =
    rdi_out_valid && is_any_request(inv_outgoing_opcode);
  wire window_count_t inv_packets_until_remote_request =
    1 + window_count_t'(inv_next_completion_excused) +
      (inv_remote_request_on_pl_cfg ? '0 :
        window_count_t'(inv_request_on_pl_cfg) +
            window_count_t'(inv_completion_on_pl_cfg) +
          window_count_t'(inv_completions_to_rdi) +
            window_count_t'(inv_routable_completions_from_link) +
              window_count_t'(inv_completion_blocked_at_link) +
                  inv_loopback_requests_waiting +
                window_count_t'(MAX_LOOPBACK_REQUESTS) -
                  window_count_t'(loopback_requests_past_request) +
                    (inv_remote_request_in_rdi_queue ?
                      window_count_t'(inv_requests_ahead_in_rdi_queue) :
                        window_count_t'(inv_requests_to_rdi) +
                          (inv_remote_request_in_link_queue ?
                            window_count_t'(inv_requests_ahead_in_link_queue) :
                              window_count_t'(inv_requests_from_link))));
  progress_window_inv #(.WINDOW_CYCLES(REQUEST_WINDOW_CYCLES),
                       .MAX_WINDOWS_TO_WAIT(MAX_PACKET_WINDOWS +
                           16)) u_inv_live_up_request (
    .clk, .rst, .is_waiting(inv_remote_request_waiting_for_rdi),
        .granted(remote_request_delivered),
    .wait_canceled(remote_transfer_unreachable || urRegAccess),
    .earlier_packet_sent(inv_next_completion_excused &&
        inv_register_access_delivered),
    .cycles_to_next_packet(inv_cycles_until_next_request_with_packet),
      .left(inv_packets_until_remote_request));

  // Cycles until the last request of the old Link has begun, excluding the
  // cycles that the answers to our own requests take
  wire inv_old_request_present = inv_request_to_rdi_present ||
      inv_request_starts_on_pl_cfg;
  wire inv_message_starts_on_pl_cfg = inv_message_on_pl_cfg &&
      !pl_cfg_packet_open;
  wire cycles_needed_t inv_cycles_until_credit_for_old_request =
    u_message_credit.credits_pending +
        $bits(u_message_credit.credits_pending)'(inv_message_waits_for_rdi) +
      $bits(u_message_credit.credits_pending)'(
          inv_message_starts_on_pl_cfg) < 2 ? '0 :
    cycles_needed_t'(u_message_credit.MAX_CREDIT_RETURN_CYCLES +
        MAX_TX_HOLD_CYCLES + 2) -
      cycles_needed_t'(u_message_credit.cycles_since_credit);
  wire cycles_needed_t inv_tx_hold_cycles_for_old_request =
    (inv_message_waits_for_rdi || inv_request_to_rdi_present) &&
      pl_cfg_credits_available >
        $bits(pl_cfg_credits_available)'(inv_outgoing_packet_takes_credit) ?
      inv_tx_hold_cycles_remaining : '0;
  wire cycles_needed_t inv_cycles_until_old_requests_sent = 1 +
    (inv_completion_on_pl_cfg ? '0 : inv_pl_cfg_busy_cycles) +
    (inv_message_waits_for_rdi ?
        cycles_needed_t'(MAX_CYCLES_TO_PL_CFG + CYCLES_PER_PACKET + 1) -
      cycles_needed_t'(inv_cycles_since_link_packet) : '0) +
        larger_of(inv_tx_hold_cycles_for_old_request,
            inv_cycles_until_credit_for_old_request) +
    4 * cycles_needed_t'(inv_requests_to_rdi) +
        2 * cycles_needed_t'(inv_requests_to_rdi);

  // Wide enough for the cycles of all the answers in the build
  typedef logic [11:0] raw_cycle_total_t;

  assert_sideband_channel_inv_raw_mode_reqs_drain_in_time: assert property (
      !pl_traffic_bounded || !raw_mode || !inv_old_request_present ||
        raw_cycle_total_t'(raw_mode_cycles_without_completion) +
          raw_cycle_total_t'(raw_mode_cycle_counts) +
            raw_cycle_total_t'(inv_cycles_until_old_requests_sent) <=
              raw_cycle_total_t'(MAX_REQUEST_DRAIN_CYCLES)
  );

  // Answers of ours that still have to be sent to the Adapter, and the cycles
  // they take. A request in the queues counts too, as RAW mode answers it.
  wire raw_cycle_total_t inv_local_responses_pending =
      raw_cycle_total_t'(inv_requests_from_rdi) +
    raw_cycle_total_t'(inv_request_collected || inv_request_being_collected) +
    raw_cycle_total_t'(inv_completions_to_rdi);
  wire raw_cycle_total_t inv_local_response_cycles =
    4 * inv_local_responses_pending + inv_local_responses_pending +
    (pl_completion_on_bus ? raw_cycle_total_t'(inv_pl_cfg_busy_cycles) + 1 :
      raw_cycle_total_t'(!pl_completion_absent_q));

  // From the stop on each cycle is counted above or belongs to one of them
  assert_sideband_channel_inv_raw_mode_cycles: assert property (
      !requests_stop_with_rdi || !raw_mode ||
        raw_mode_cycles_without_completion ==
            request_drain_cycle_t'(MAX_REQUEST_DRAIN_CYCLES) ||
        raw_cycle_total_t'(cycles_in_raw_mode) + inv_local_response_cycles <=
          raw_cycle_total_t'(MAX_REQUEST_STOP_CYCLES +
            PHASES_PER_COMPLETION * MAX_COMPLETIONS_INSIDE) +
              raw_cycle_total_t'(raw_mode_cycles_without_completion)
  );

  assert_sideband_channel_inv_raw_mode_resps_bounded: assert property (
      inv_local_responses_pending < raw_cycle_total_t'(MAX_COMPLETIONS_INSIDE)
  );

  assert_sideband_channel_inv_raw_mode_last_req_in_time: assert property (
      !pl_traffic_bounded || !raw_mode || !rdi_out_valid ||
        !is_any_request(pl_cfg_opcode) ||
        raw_cycle_total_t'(cycles_in_raw_mode) +
            raw_cycle_total_t'(inv_pl_cfg_busy_cycles) <=
          raw_cycle_total_t'(MAX_RAW_DRAIN_CYCLES)
  );

  // Credits of the requests. All of them are returned by the time a new
  // Link appears, and within it no request has its credit out that the remote
  // doesn't count.
  assert_sideband_channel_inv_raw_mode_owed_sum_matches: assert property (
      $bits(u_reset_credits.credits_pending)'(
          u_message_credit.credits_pending) +
        request_credits_in_use == u_reset_credits.credits_pending
  );

  // Waiting training word takes no credit
  wire inv_message_needs_credit = inv_messages_from_link != '0 ||
      inv_message_waits_for_rdi ||
    inv_message_on_pl_cfg && !pl_cfg_packet_open;

  assert_sideband_channel_inv_raw_mode_owed_message_age_bounded: assert property
      (
      !pl_traffic_bounded || !inv_message_needs_credit ||
        raw_cycle_total_t'(cycles_in_raw_mode) <=
          raw_cycle_total_t'(inv_cycles_since_link_packet) + 2
  );

  assert_sideband_channel_inv_raw_mode_owed_only_old_ones_left: assert property
      (
      !pl_traffic_bounded ||
          cycles_in_raw_mode <= raw_mode_cycle_t'(IDLE_COUNT_START_CYCLE) ||
        u_reset_credits.old_credits_pending == u_reset_credits.credits_pending
  );

  assert_sideband_channel_inv_raw_mode_owed_all_returned: assert property (
      !pl_traffic_bounded || !reset_credits_returned ||
          u_reset_credits.credits_pending == '0
  );

  assert_sideband_channel_inv_raw_mode_owed_none_open_at_link_start: assert
      property (
      !pl_traffic_bounded || !reset_credits_returned || !link_present_q ||
        u_answer_credit.completions_pending == '0
  );

  // Link appears one cycle before PACKET mode begins, and the receiver
  // follows one cycle later. A request that arrives immediately is still in the
  // first queue when the last part of the old answer arrives.
  localparam int PHASES_OF_COMPLETION_WITH_DATA = 2 * SERIAL_BITS / NC_W;
  wire [31:0] inv_completion_phases_remaining =
    32'(PHASES_OF_COMPLETION_WITH_DATA) - 32'(u_lp_cfg_bus.phase);

  assert_sideband_channel_inv_raw_mode_owed_old_completion_state: assert
      property (
      !previous_link_completion_on_lp_cfg ||
        pl_traffic_bounded && lp_cfg_packet_open && lp_packet_unreachable_q &&
          is_completion(lp_cfg_opcode) &&
              u_answer_credit.completions_pending == '0
  );

  assert_sideband_channel_inv_raw_mode_owed_old_completion_ends: assert property
      (
      !previous_link_completion_on_lp_cfg || !tx_packet_mode_q ||
          inv_completion_phases_remaining <=
        32'd2
  );

  assert_sideband_channel_inv_raw_mode_owed_old_completion_first: assert
      property (
      !previous_link_completion_on_lp_cfg || inv_remote_requests_inside == '0 ||
        tx_packet_mode_q && inv_completion_phases_remaining == 32'd1 &&
          inv_remote_requests_inside == SUM_WIDTH'(inv_requests_from_link)
  );

  // Request that is being answered has had its credit returned
  wire inv_remote_request_being_completed =
    lp_cfg_packet_open && is_completion(lp_cfg_opcode) &&
        !previous_link_completion_on_lp_cfg;

  assert_sideband_channel_inv_raw_mode_owed_within_open_reqs: assert property (
      (CREDIT_COUNT_WIDTH + 1)'(request_credits_in_use) +
        (CREDIT_COUNT_WIDTH + 1)'(inv_remote_request_being_completed) <=
          (CREDIT_COUNT_WIDTH + 1)'(u_answer_credit.completions_pending)
  );

  assert_sideband_channel_inv_raw_mode_owed_mode_consistent: assert property (
      (remote_unreachable_q && !tx_packet_mode_q || cycles_in_raw_mode == '0) &&
        (!reset_credits_returned ||
            cycles_in_raw_mode > raw_mode_cycle_t'(IDLE_COUNT_START_CYCLE))
  );

  assert_sideband_channel_inv_raw_mode_owed_no_req_when_unreachable: assert
      property (
      !remote_unreachable_q || remote_requests_pending == '0
  );

  // Count of requests is clear once RAW mode has lasted long enough
  assert_sideband_channel_inv_raw_mode_owed_req_count_cleared: assert property (
      !pl_traffic_bounded ||
          cycles_in_raw_mode < raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES) ||
        requests_inside_channel == '0
  );
  wire [SUM_WIDTH-1:0] inv_remote_requests_open_inside =
      SUM_WIDTH'(requests_inside_channel) +
    SUM_WIDTH'(u_answer_credit.completions_pending) +
        inv_remote_responses_inside -
    SUM_WIDTH'(inv_collected_when_unreachable && inv_packet_collected &&
      parity_good(inv_collected_packet) && is_completion(inv_collected_opcode));

  assert_sideband_channel_inv_raw_mode_owed_reqs_match_remote: assert property (
      !pl_traffic_bounded || urRegAccess || inv_remote_requests_open_inside <=
        SUM_WIDTH'(remote_requests_pending)
  );

  // So they have all been sent by then, and none of them remains in a new Link
  assert_sideband_channel_inv_raw_mode_reqs_gone: assert property (
      !pl_traffic_bounded ||
          cycles_in_raw_mode < raw_mode_cycle_t'(MAX_RAW_DRAIN_CYCLES) ||
        inv_remote_requests_inside == '0
  );

  assert_sideband_channel_no_remote_request_left_after_reset: assert property (
      pl_traffic_bounded && remote_unreachable_q && !urRegAccess |->
        inv_remote_requests_inside == '0
  );

  assert_sideband_channel_inv_raw_mode_drain_count_bounded: assert property (
      raw_mode_cycles_without_completion <=
          request_drain_cycle_t'(MAX_REQUEST_DRAIN_CYCLES)
  );

  localparam int MAX_CYCLES_TO_LTSM = 8;
  typedef logic [$clog2(MAX_CYCLES_TO_LTSM + 1)-1:0] cycles_to_ltsm_t;
  wire inv_ltsm_rx_word_awaited = pl_traffic_bounded && !layer_out_valid &&
      !linkReset &&
    (ltsm_rx_messages_pending != '0 && !ltsm_rx_messages_unknown ||
     ltsm_rx_raw_words_pending != '0 && !ltsm_rx_raw_words_unknown);
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_CYCLES_TO_LTSM)) u_inv_live_layer_out (
    .clk, .rst, .is_waiting(inv_ltsm_rx_word_awaited), .granted(1'b0),
    .wait_canceled(layer_out_valid || linkReset), .slot_available(1'b1),
    .left(cycles_to_ltsm_t'(MAX_CYCLES_IN_LINK_QUEUE + 2) -
      cycles_to_ltsm_t'(inv_cycles_since_link_packet)));

  // Clocks may stop after the last credit is taken
  wire inv_pl_traffic_continues = inv_completions_to_rdi != '0 ||
    pl_cfg_credits_available !=
      $bits(pl_cfg_credits_available)'(inv_outgoing_packet_takes_credit) &&
        (inv_message_waits_for_rdi || inv_requests_to_rdi != '0);
  wire wait_cycles_t inv_cycles_until_responses_sent =
      wait_cycles_t'(inv_pl_cfg_busy_cycles) +
    (inv_pl_traffic_continues ? wait_cycles_t'(inv_tx_hold_cycles_remaining) :
      wait_cycles_t'(MAX_TX_HOLD_CYCLES + 1)) +
    MAX_CYCLES_PER_PL_PACKET * wait_cycles_t'(inv_messages_to_rdi);

  // Answer from before RESET has left by the end of RESET
  assert_sideband_channel_inv_raw_mode_local_old_resp_state: assert property (
      !local_response_unreachable ||
        local_request_state == REQUEST_IDLE && !inv_local_response_inside ||
        local_request_state == RESPONSE_QUEUED &&
          (!link_traffic_bounded || urRegAccess || !inv_local_response_inside)
  );

  // Our Adapter's requests and their completions, wherever they are. While the
  // remote is reachable there are no more than the Adapter may have open. RAW
  // mode restarts that count with the old ones still inside, and then all of
  // them leave. One with a wrong parity is dropped and was never counted.
  wire raw_cycle_total_t inv_local_requests_inside =
      raw_cycle_total_t'(inv_requests_from_rdi) +
    raw_cycle_total_t'(inv_request_collected &&
        parity_good(inv_collected_packet)) +
    raw_cycle_total_t'(inv_skid_buffer_has_request) +
    raw_cycle_total_t'(inv_responses_to_rdi) +
    raw_cycle_total_t'(inv_completion_on_pl_cfg && !inv_stall_on_pl_cfg) +
    raw_cycle_total_t'(inv_responses_from_link);

  // Stall takes as long to send as an answer, so it is counted here
  wire inv_local_requests_present = inv_requests_from_rdi != '0 ||
    inv_request_collected && parity_good(inv_collected_packet) ||
        inv_skid_buffer_has_request ||
    inv_completion_on_pl_cfg || inv_completions_to_rdi != '0 ||
    inv_routable_completions_from_link != '0;
  wire raw_cycle_total_t inv_local_requests_total =
    inv_local_requests_inside + raw_cycle_total_t'(local_requests_at_remote);

  // Only a request in the Adapter's queue has to wait for the other packets
  // there
  wire inv_local_request_in_rdi_node = inv_requests_from_rdi != '0 ||
      inv_request_collected;
  wire wait_cycles_t inv_cycles_until_local_requests_done =
      2 + inv_cycles_until_responses_sent +
    MAX_CYCLES_PER_PL_PACKET * (wait_cycles_t'(inv_completions_to_rdi) +
               wait_cycles_t'(inv_requests_to_rdi)) +
    (inv_local_request_in_rdi_node ?
        inv_cycles_until_packets_dropped + cycles_for_requests(
      wait_cycles_t'(inv_requests_from_rdi) +
        wait_cycles_t'(inv_request_collected)) + (inv_request_collected ?
            2 : 0) : '0);

  assert_sideband_channel_inv_raw_mode_local_reach_state_consistent: assert
      property (
      !remote_unreachable_q ||
          !tx_packet_mode_q && local_requests_at_remote == '0
  );

  assert_sideband_channel_inv_raw_mode_local_open_counts_bounded: assert
      property (
      local_requests_pending <= COUNT_WIDTH'(MAX_REMOTE_REQUESTS) &&
        (!loopback_requests_limited ||
          loopback_requests_pending <=
              loopback_count_t'(MAX_LOOPBACK_REQUESTS)) &&
        cycles_in_raw_mode <= raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES)
  );

  // Where the packets for this die are, until they are answered
  logic [CPL_DEPTH-1:0] inv_slot_has_loopback_completion;
  logic [$clog2(CPL_DEPTH):0] inv_loopback_completions_to_rdi;
  for (genvar entry = 0; entry < CPL_DEPTH; entry++) begin : g_local_answer
    assign inv_slot_has_loopback_completion[entry] =
        !has_defined_source(packet_t'(
      dut.rdiIntfNode.txQueues_1.ram_ext.Memory[entry]));
  end
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH($clog2(CPL_DEPTH) + 1))
    u_inv_local_answer_order (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.txQueues_1.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.txQueues_1.deq_ptr_value),
    .waiting(inv_completions_to_rdi), .clear(1'b0),
    .enter(dut.rdiIntfNode.txQueues_1.io_enq_valid &&
           dut.rdiIntfNode.txQueues_1.io_enq_ready),
    .entering_is_kind(!has_defined_source(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_enq_bits))),
    .leave(dut.rdiIntfNode.txQueues_1.io_deq_valid &&
           dut.rdiIntfNode.txQueues_1.io_deq_ready),
    .leaving_is_kind(!has_defined_source(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_deq_bits))),
    .kind(inv_slot_has_loopback_completion), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_loopback_completions_to_rdi));

  assert_sideband_channel_inv_raw_mode_local_loopback_count_matches: assert
      property (
      loopback_requests_pending ==
          loopback_count_t'(inv_loopback_requests_waiting) +
        loopback_count_t'(inv_loopback_completions_to_rdi) +
        loopback_count_t'(inv_completion_on_pl_cfg &&
            !has_defined_source(inv_outgoing_packet))
  );

  assert_sideband_channel_inv_raw_mode_local_reqs_bounded: assert property (
      !link_traffic_bounded || inv_local_requests_total <=
        raw_cycle_total_t'(local_requests_pending) +
            raw_cycle_total_t'(loopback_requests_pending) +
          raw_cycle_total_t'(remote_unreachable_q ? MAX_REMOTE_REQUESTS : 0)
  );

  assert_sideband_channel_inv_raw_mode_local_req_starts_early: assert property (
      !requests_stop_with_rdi || link_ctrl_txMode ||
          !inv_request_being_collected ||
        raw_cycle_total_t'(cycles_in_raw_mode) <
          raw_cycle_total_t'(MAX_REQUEST_STOP_CYCLES) +
              raw_cycle_total_t'(u_lp_cfg_bus.phase)
  );

  assert_sideband_channel_inv_raw_mode_local_reqs_drain: assert property (
      !link_traffic_bounded || !raw_mode || !inv_local_requests_present ||
        cycles_in_raw_mode <=
            raw_mode_cycle_t'(MAX_REQUEST_STOP_CYCLES + RDI_PHASES) ||
        raw_cycle_total_t'(cycles_in_raw_mode) +
          raw_cycle_total_t'(inv_cycles_until_local_requests_done) <=
            raw_cycle_total_t'(MIN_RAW_MODE_CYCLES)
  );

  assert_sideband_channel_inv_raw_mode_local_reqs_gone: assert property (
      !link_traffic_bounded ||
          cycles_in_raw_mode != raw_mode_cycle_t'(MIN_RAW_MODE_CYCLES) ||
        !inv_local_requests_present
  );

  // Stalls have no limit in number, so only time bounds the completions from
  // the link. Each one reaches the Adapter before the link can deliver the next
  // packet, even behind as many answers to local requests as may be open. There
  // are none when RAW mode begins or ends.
  wire inv_bounded_traffic_outside_reset =
    link_traffic_bounded && (link_ctrl_txMode || link_ctrl_rxMode);

  // Spec has no such number. It follows from how this channel is built and
  // from MAX_LOOPBACK_REQUESTS. Each answer ahead takes its own cycles toward
  // the Adapter and may delay the completion for two more before it is in that
  // queue. Then come its own cycles, the cycles to move there, the cycles until
  // the clocks are up, and a packet that is being sent both while it waits and
  // while it enters.
  localparam int MAX_COMPLETION_DELIVERY_CYCLES =
      MAX_LOOPBACK_REQUESTS * (CYCLES_PER_PACKET + 2) +
    CYCLES_PER_PACKET + MAX_CYCLES_IN_LINK_QUEUE + MAX_TX_HOLD_CYCLES + 2 +
        2 * CYCLES_PER_PACKET;
  if (MAX_COMPLETION_DELIVERY_CYCLES >= MIN_LINK_SPACING_CYCLES)
    begin : g_completions_pile
    $fatal(1, "A completion may still be waiting when the link delivers the next one");
  end
  if (MAX_LOOPBACK_REQUESTS + 1 >= CPL_DEPTH) begin : g_completions_deep
    $fatal(1, "The answers to local requests leave no slot for a completion");
  end

  // Cycles that so many packets take toward the Adapter, added up by the
  // bits of the count, as the tool leaves a product open
  function automatic cycles_needed_t pl_cfg_cycles_for(
      input logic [$clog2(CPL_DEPTH):0] count);
    pl_cfg_cycles_for = '0;
    for (int b = 0; b <= $clog2(CPL_DEPTH); b++) begin
      if (count[b])
        pl_cfg_cycles_for += cycles_needed_t'(CYCLES_PER_PACKET << b);
    end
  endfunction
  logic [$clog2(CPL_DEPTH):0] inv_remote_completions_to_rdi;
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH($clog2(CPL_DEPTH) + 1))
    u_inv_link_completion_order (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.txQueues_1.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.txQueues_1.deq_ptr_value),
    .waiting(inv_completions_to_rdi), .clear(1'b0),
    .enter(dut.rdiIntfNode.txQueues_1.io_enq_valid &&
           dut.rdiIntfNode.txQueues_1.io_enq_ready),
    .entering_is_kind(has_defined_source(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_enq_bits))),
    .leave(dut.rdiIntfNode.txQueues_1.io_deq_valid &&
           dut.rdiIntfNode.txQueues_1.io_deq_ready),
    .leaving_is_kind(has_defined_source(packet_t'(
      dut.rdiIntfNode.txQueues_1.io_deq_bits))),
    .kind(~inv_slot_has_loopback_completion), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_remote_completions_to_rdi));
  wire inv_remote_completion_on_pl_cfg =
    inv_completion_on_pl_cfg && has_defined_source(inv_outgoing_packet);

  assert_sideband_channel_inv_bounded_one_completion: assert property (
      !inv_bounded_traffic_outside_reset ||
          cycles_needed_t'(inv_completions_from_link) +
        cycles_needed_t'(inv_remote_completions_to_rdi) +
          cycles_needed_t'(inv_remote_completion_on_pl_cfg) +
        cycles_needed_t'(inv_pl_messages_in_line) <= cycles_needed_t'(1)
  );

  // Each answer to a local request that goes into the queue costs the
  // completion a cycle and makes the queue longer, which gets shorter far more
  // slowly
  assert_sideband_channel_inv_bounded_completion_moves_in_time: assert property
      (
      !link_traffic_bounded || !link_ctrl_txMode ||
          inv_completions_from_link == '0 ||
        cycles_needed_t'(inv_cycles_since_link_packet) <=
          cycles_needed_t'(MAX_CYCLES_IN_LINK_QUEUE) + inv_pl_cfg_busy_cycles +
            2 * cycles_needed_t'(inv_completions_to_rdi)
  );

  // Clocks are requested in the cycle after a packet arrives
  wire cycles_needed_t inv_cycles_until_pl_cfg_free =
    inv_pl_cfg_busy_cycles + inv_tx_hold_cycles_remaining +
        cycles_needed_t'(!rdi_activity);
  for (genvar entry = 0; entry < CPL_DEPTH; entry++) begin : g_completion_goes
    wire [$clog2(CPL_DEPTH)-1:0] slot = $clog2(CPL_DEPTH)'(entry) -
      dut.rdiIntfNode.txQueues_1.deq_ptr_value;
    wire [$clog2(CPL_DEPTH):0] position_in_queue = {1'b0, slot} + 1'b1;

    assert_sideband_channel_inv_bounded_completion_leaves_in_time: assert
        property (
        !inv_bounded_traffic_outside_reset ||
            !inv_completion_to_rdi_valid[entry] ||
          inv_slot_has_loopback_completion[entry] ||
          cycles_needed_t'(inv_cycles_since_link_packet) +
              inv_cycles_until_pl_cfg_free +
            pl_cfg_cycles_for(position_in_queue) <=
                cycles_needed_t'(MAX_COMPLETION_DELIVERY_CYCLES)
    );
  end

  assert_sideband_channel_inv_bounded_completion_delivered_in_time: assert
      property (
      !inv_bounded_traffic_outside_reset || !inv_remote_completion_on_pl_cfg ||
        cycles_needed_t'(inv_cycles_since_link_packet) +
            inv_pl_cfg_busy_cycles <=
          cycles_needed_t'(MAX_COMPLETION_DELIVERY_CYCLES)
  );

  // First cycle of RAW mode still has what came from the link
  wire inv_rdi_node_in_raw_mode = urRegAccess && !packet_mode_seen;
  wire inv_unsupported_response_awaited =
    !tx_hold_unbounded && local_request_state == REQUEST_QUEUED &&
        inv_rdi_node_in_raw_mode;
  wire wait_cycles_t inv_cycles_until_unsupported_response =
      2 + inv_cycles_until_responses_sent +
    (inv_local_response_on_pl_cfg ? '0 :
     inv_local_response_in_rdi_queue ?
       MAX_CYCLES_PER_PL_PACKET * (wait_cycles_t'(
           inv_completions_ahead_in_rdi_queue) + 1) :
     inv_cycles_until_packets_dropped +
       MAX_CYCLES_PER_PL_PACKET * (wait_cycles_t'(inv_completions_to_rdi) +
         wait_cycles_t'(inv_requests_to_rdi)) +
           (inv_local_request_in_queue ?
             cycles_for_requests(wait_cycles_t'(
                 inv_requests_ahead_of_local_request) + 1) :
               cycles_for_requests(wait_cycles_t'(inv_requests_from_rdi) + 1) +
                   2));
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_CYCLES_TO_WAIT), .PROVE_BITWISE(1'b1))
    u_inv_live_unsupported (
    .clk, .rst, .is_waiting(inv_unsupported_response_awaited),
      .granted(local_response_delivered || local_request_sent),
    .wait_canceled(!urRegAccess), .slot_available(1'b1),
      .left(inv_cycles_until_unsupported_response));

  // While the remote is unreachable no packet has to wait, as there is always
  // room for the answers
  assert_sideband_channel_inv_progress_unreachable_packet_dropped: assert
      property (
      !tx_hold_unbounded && urRegAccess && node_packet_valid |->
          node_packet_ready
  );

  // Once the Adapter pauses, its credits are held by packets that are leaving,
  // or are in flight back. While the remote is reachable each packet needs a
  // turn on the link, otherwise a few cycles. The link is closed for a while
  // between the two, so each case has its own count.
  wire inv_lp_cfg_credits_outstanding = !tx_hold_unbounded && !rdi_in_valid &&
    lp_cfg_credits_available != $bits(lp_cfg_credits_available)'(CREDITS);
  wire inv_credits_returning_with_link =
    inv_lp_cfg_credits_outstanding && adapter_tx_allowed &&
        loopback_requests_pending == '0;
  wire inv_credits_returning_in_raw_mode =
    inv_lp_cfg_credits_outstanding && inv_rdi_node_in_raw_mode;
  wire wait_cycles_t inv_lp_cfg_credits_to_return =
    wait_cycles_t'(dut.rdiIntfNode.rxCreditsPending);
  wire wait_cycles_t inv_packets_from_rdi =
    wait_cycles_t'(inv_messages_from_rdi) +
    wait_cycles_t'(inv_completions_from_rdi) +
    wait_cycles_t'(inv_requests_from_rdi);

  // Training logic's turn is counted only while the Adapter's packets wait
  wire inv_rdi_node_has_packet = inv_has_packet_from_rdi ||
      inv_packet_collected;

  // Credits need the clocks too, and those may stop until the last one
  wire wait_cycles_t inv_cycles_until_credit_return = inv_rdi_node_has_packet ||
      !rdi_activity ?
    wait_cycles_t'(MAX_TX_HOLD_CYCLES + 2) :
    rdi_txHold ?
        wait_cycles_t'(MAX_TX_HOLD_CYCLES + 1) -
        wait_cycles_t'(tx_hold_cycles) :
    '0;
  wire wait_cycles_t inv_slots_until_credits_returned =
    1 + inv_lp_cfg_credits_to_return + inv_cycles_until_credit_return +
      wait_cycles_t'(inv_rdi_node_has_packet && inv_skid_buffer_full) +
        wait_cycles_t'(inv_rdi_node_has_packet &&
            inv_arbiter_last_granted != LTSM_GRANTED_LAST) +
          2 * inv_packets_from_rdi + inv_packets_from_rdi +
              (inv_packet_collected ? 4 : 0);

  // The same in cycles with the remote unreachable, where each packet that
  // leaves its queue has its credit in flight in the next cycle
  wire wait_cycles_t inv_cycles_until_credits_returned =
      2 + inv_lp_cfg_credits_to_return +
    inv_cycles_until_credit_return + inv_packets_from_rdi +
        (inv_packet_collected ? 2 : 0) +
    inv_cycles_until_packets_dropped + inv_cycles_until_responses_sent +
    MAX_CYCLES_PER_PL_PACKET * (wait_cycles_t'(inv_completions_to_rdi) +
               wait_cycles_t'(inv_requests_to_rdi)) +
    cycles_for_requests(wait_cycles_t'(inv_requests_from_rdi) +
                 wait_cycles_t'(inv_request_collected));

  assert_sideband_channel_inv_raw_mode_credits_node_state: assert property (
      cycles_in_raw_mode < 2 || link_ctrl_txMode ||
        inv_rdi_node_in_raw_mode && !link_ctrl_rxMode
  );

  assert_sideband_channel_inv_raw_mode_credits_idle_count_consistent: assert
      property (
      lp_cfg_idle_cycles == '0 || raw_cycle_total_t'(lp_cfg_idle_cycles) +
        raw_cycle_total_t'(MAX_REQUEST_STOP_CYCLES) <=
            raw_cycle_total_t'(cycles_in_raw_mode)
  );

  // Remaining count decreases in each cycle in which the Adapter sends
  // nothing, and it never exceeds what fits into RESET. With 32 credits the sum
  // is too large for one step that has to show both, so each is proven on its
  // own first.
  wire inv_credit_return_monitored = link_traffic_bounded &&
      inv_rdi_node_in_raw_mode && raw_mode &&
    cycles_in_raw_mode >= raw_mode_cycle_t'(MAX_REQUEST_STOP_CYCLES) &&
    lp_cfg_credits_available != $bits(lp_cfg_credits_available)'(CREDITS);
  logic inv_credit_return_monitored_q;
  wait_cycles_t inv_cycles_until_credits_returned_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inv_credit_return_monitored_q <= 1'b0;
      inv_cycles_until_credits_returned_q <= '0;
    end else begin
      inv_credit_return_monitored_q <= inv_credit_return_monitored &&
          !linkReset && !rdi_in_valid;
      inv_cycles_until_credits_returned_q <= inv_cycles_until_credits_returned;
    end
  end

  assert_sideband_channel_inv_raw_mode_credit_wait_decreases: assert property (
      !inv_credit_return_monitored_q || !inv_credit_return_monitored ||
        inv_cycles_until_credits_returned < inv_cycles_until_credits_returned_q
  );

  assert_sideband_channel_inv_raw_mode_credit_wait_bounded: assert property (
      !inv_credit_return_monitored || 32'(inv_cycles_until_credits_returned) <=
        32'(MAX_CREDIT_RETURN_IN_RESET_CYCLES)
  );

  assert_sideband_channel_inv_raw_mode_credits_returned_in_time: assert property
      (
      !link_traffic_bounded || !inv_rdi_node_in_raw_mode || !raw_mode ||
        cycles_in_raw_mode < raw_mode_cycle_t'(MAX_REQUEST_STOP_CYCLES) ||
        lp_cfg_credits_available == $bits(lp_cfg_credits_available)'(CREDITS) ||
        32'(lp_cfg_idle_cycles) + 32'(inv_cycles_until_credits_returned) <=
          32'(MAX_CREDIT_RETURN_IN_RESET_CYCLES)
  );
  logic inv_credits_returning_in_raw_mode_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) inv_credits_returning_in_raw_mode_q <= 1'b0;
    else inv_credits_returning_in_raw_mode_q <=
        inv_credits_returning_in_raw_mode;
  end

  assert_sideband_channel_inv_raw_mode_credit_sum_decreases: assert property (
      !inv_credits_returning_in_raw_mode_q ||
          !inv_credits_returning_in_raw_mode ||
        inv_cycles_until_credits_returned < inv_cycles_until_credits_returned_q
  );

  // With many credits the requests can't hold them all, so a credit is returned
  // a few cycles after the last one was used
  if (HAS_SPARE_CREDITS) begin : g_moves_left
    localparam int MAX_CYCLES_WITHOUT_CREDIT = 16;
    logic [$clog2(MAX_CYCLES_WITHOUT_CREDIT + 1)-1:0] cycles_without_credit;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) cycles_without_credit <= '0;
      else if (link_ctrl_txMode || linkReset ||
          lp_cfg_credits_available != '0) begin
        cycles_without_credit <= '0;
      end else if (cycles_without_credit !=
          $bits(cycles_without_credit)'(MAX_CYCLES_WITHOUT_CREDIT)) begin
        cycles_without_credit <= cycles_without_credit + 1'b1;
      end
    end
    wire raw_cycle_total_t hold_cycles_remaining =
      !rdi_activity ? raw_cycle_total_t'(MAX_TX_HOLD_CYCLES + 2) : rdi_txHold ?
        raw_cycle_total_t'(MAX_TX_HOLD_CYCLES + 1) -
            raw_cycle_total_t'(tx_hold_cycles) : '0;
    wire raw_cycle_total_t cycles_to_next_credit =
      inv_lp_cfg_credits_to_return != '0 ? hold_cycles_remaining + 1 :
        raw_cycle_total_t'(MAX_TX_HOLD_CYCLES + 5);

    assert_sideband_channel_inv_raw_mode_moves_bounded: assert property (
        credited_cycles_in_reset <=
            $bits(credited_cycles_in_reset)'(MIN_CREDITED_CYCLES_IN_RESET) &&
          cycles_without_credit <=
              $bits(cycles_without_credit)'(MAX_CYCLES_WITHOUT_CREDIT)
    );

    assert_sideband_channel_inv_raw_mode_moves_soon: assert property (
        !link_traffic_bounded || !raw_mode || !inv_rdi_node_in_raw_mode ||
          lp_cfg_credits_available != '0 ||
          raw_cycle_total_t'(cycles_without_credit) + cycles_to_next_credit <=
            raw_cycle_total_t'(MAX_CYCLES_WITHOUT_CREDIT)
    );

    assert_sideband_channel_inv_raw_mode_moves_sufficient: assert property (
        !link_traffic_bounded || !raw_mode ||
          credited_cycles_in_reset ==
            $bits(credited_cycles_in_reset)'(MIN_CREDITED_CYCLES_IN_RESET) ||
          raw_cycle_total_t'(cycles_in_raw_mode) <=
            16 * raw_cycle_total_t'(credited_cycles_in_reset) +
              raw_cycle_total_t'(credited_cycles_in_reset) +
                raw_cycle_total_t'(cycles_without_credit) + 2
    );
  end
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_CYCLES_TO_WAIT), .PROVE_BITWISE(1'b1))
    u_inv_live_credits (
    .clk, .rst, .is_waiting(inv_credits_returning_with_link), .granted(1'b0),
    .wait_canceled(!inv_credits_returning_with_link),
        .slot_available(serializer_ready),
    .left(inv_slots_until_credits_returned));
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_CYCLES_TO_WAIT), .PROVE_BITWISE(1'b1))
    u_inv_live_credits_raw (
    .clk, .rst, .is_waiting(inv_credits_returning_in_raw_mode), .granted(1'b0),
    .wait_canceled(!inv_credits_returning_in_raw_mode), .slot_available(1'b1),
    .left(inv_cycles_until_credits_returned));

  // Once the Adapter pauses, a request for this die enters the completion
  // queue. Those before it need a turn of the link each, or a place in that
  // queue, which is freed as soon as the next completion is loaded.
  localparam int MAX_LOOPBACK_SLOTS = 256 * CREDITS - 1;
  typedef logic [$clog2(MAX_LOOPBACK_SLOTS + 1)-1:0] loopback_slot_count_t;
  localparam int MAX_CYCLES_TO_NEXT_COMPLETION = 80;
  localparam int SLOTS_PER_LOOPBACK_REQUEST = 128;
  wire inv_rdi_completion_queue_full =
    inv_completions_to_rdi == $bits(inv_completions_to_rdi)'(CPL_DEPTH);
  wire cycles_needed_t inv_cycles_until_rdi_queue_moves =
      inv_completion_on_pl_cfg ?
    inv_pl_cfg_busy_cycles + cycles_needed_t'(MAX_CYCLES_TO_NEXT_COMPLETION) :
      inv_cycles_until_next_completion_with_packet;
  wire inv_loopback_request_at_queue_head = dut.rdiIntfNode.urEnq_valid &&
    (!inv_packet_collected || inv_request_collected);
  wire inv_loopback_request_progressing =
    pl_traffic_bounded && adapter_tx_allowed && !rdi_in_valid &&
      local_request_state == REQUEST_QUEUED && local_request_is_loopback_q &&
      (inv_local_request_in_queue || inv_local_request_collected);
  wire loopback_slot_count_t inv_slots_until_loopback_completion = 1 +
    loopback_slot_count_t'(inv_skid_buffer_full) +
      loopback_slot_count_t'(inv_arbiter_last_granted != LTSM_GRANTED_LAST) +
    2 * loopback_slot_count_t'(inv_packets_from_rdi) +
      loopback_slot_count_t'(inv_packets_from_rdi) +
    (inv_packet_collected ? 4 : 0) +
      SLOTS_PER_LOOPBACK_REQUEST * loopback_slot_count_t'(
          inv_loopback_requests_waiting) -
    (inv_loopback_request_at_queue_head ? SLOTS_PER_LOOPBACK_REQUEST : 0) +
    (!inv_loopback_request_at_queue_head ? '0 : inv_rdi_completion_queue_full ?
      loopback_slot_count_t'(inv_cycles_until_rdi_queue_moves) : 1);

  assert_sideband_channel_inv_progress_loopback_slot_bounded: assert property (
      !pl_traffic_bounded ||
        inv_cycles_until_rdi_queue_moves < cycles_needed_t'(
            SLOTS_PER_LOOPBACK_REQUEST)
  );

  assert_sideband_channel_inv_progress_loopback_req_located: assert property (
      !pl_traffic_bounded || local_request_state != REQUEST_QUEUED ||
          !local_request_is_loopback_q ||
        inv_local_request_in_queue || inv_local_request_collected ||
        inv_local_response_in_rdi_queue || inv_local_response_on_pl_cfg
  );
  progress_inv #(.MAX_SLOTS_TO_WAIT(MAX_LOOPBACK_SLOTS),
      .PROVE_BITWISE(1'b1)) u_inv_live_local (
    .clk, .rst, .is_waiting(inv_loopback_request_progressing), .granted(1'b0),
    .wait_canceled(!adapter_tx_allowed || rdi_in_valid ||
        inv_local_response_in_rdi_queue),
    .slot_available(serializer_ready),
        .left(inv_slots_until_loopback_completion));

`ifdef RESERVED_IDS

  /////////////////////////
  // Reserved id helpers //
  /////////////////////////
  logic [COUNT_WIDTH-1:0] inv_reserved_messages_from_rdi,
    inv_reserved_requests_from_rdi;
  logic [$clog2(CPL_DEPTH):0] inv_reserved_completions_from_rdi;
  queue_order_inv #(.DEPTH(CREDITS), .NUMBER_WIDTH(COUNT_WIDTH))
    u_inv_reserved_messages (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_0.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_0.deq_ptr_value),
    .waiting(inv_messages_from_rdi), .clear(1'b0),
    .enter(dut.rdiIntfNode.priorityQueue.queues_0.io_enq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_0.io_enq_ready),
    .entering_is_kind(inv_has_reserved_id(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_0.io_enq_bits))),
    .leave(dut.rdiIntfNode.priorityQueue.queues_0.io_deq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_0.io_deq_ready),
    .leaving_is_kind(inv_has_reserved_id(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_0.io_deq_bits))),
    .kind(inv_message_is_reserved), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_reserved_messages_from_rdi));

  // This queue is cleared when the remote becomes unreachable
  queue_order_inv #(.DEPTH(CPL_DEPTH), .NUMBER_WIDTH($clog2(CPL_DEPTH) + 1))
    u_inv_reserved_completions (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_1.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_1.deq_ptr_value),
    .waiting(inv_completions_from_rdi), .clear(urRegAccess),
    .enter(dut.rdiIntfNode.priorityQueue.queues_1.io_enq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_1.io_enq_ready),
    .entering_is_kind(inv_has_reserved_id(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_1.io_enq_bits))),
    .leave(dut.rdiIntfNode.priorityQueue.queues_1.io_deq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_1.io_deq_ready),
    .leaving_is_kind(inv_has_reserved_id(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_1.io_deq_bits))),
    .kind(inv_completion_is_reserved), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_reserved_completions_from_rdi));
  queue_order_inv #(.DEPTH(CREDITS), .NUMBER_WIDTH(COUNT_WIDTH))
    u_inv_reserved_requests (
    .clk, .rst,
    .enq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.enq_ptr_value),
    .deq_pointer(dut.rdiIntfNode.priorityQueue.queues_2.deq_ptr_value),
    .waiting(inv_requests_from_rdi), .clear(1'b0),
    .enter(dut.rdiIntfNode.priorityQueue.queues_2.io_enq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_2.io_enq_ready),
    .entering_is_kind(inv_has_reserved_id(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_2.io_enq_bits))),
    .leave(dut.rdiIntfNode.priorityQueue.queues_2.io_deq_valid &&
           dut.rdiIntfNode.priorityQueue.queues_2.io_deq_ready),
    .leaving_is_kind(inv_has_reserved_id(packet_t'(
      dut.rdiIntfNode.priorityQueue.queues_2.io_deq_bits))),
    .kind(inv_request_is_reserved), .tracked_packet_present(1'b0),
        .tracked_slot('0),
    .older_count(), .total_count(inv_reserved_requests_from_rdi));
  typedef logic [COUNT_WIDTH+1:0] reserved_total_t;
  wire inv_reserved_packet_collected = inv_packet_collected &&
      parity_good(inv_collected_packet) &&
    inv_has_reserved_id(inv_collected_packet) &&
        !(is_completion(inv_collected_opcode) &&
      dut.rdiIntfNode.deserializer.invalidatePacket);
  wire reserved_total_t inv_reserved_packets_inside =
    reserved_total_t'(inv_reserved_messages_from_rdi) +
    reserved_total_t'(inv_reserved_completions_from_rdi) +
    reserved_total_t'(inv_reserved_requests_from_rdi) +
    reserved_total_t'(inv_reserved_packet_collected);

  // One count is never below what is inside, and the other never above it.
  // While the remote is unreachable only the requests are counted there, and
  // completions only while pl_traffic_bounded is on, as in
  // reserved_packet_must_be_flagged.
  assert_sideband_channel_inv_order_max_reserved_covers_inside: assert property
      (
      reserved_total_t'(max_reserved_pending) >= inv_reserved_packets_inside ||
        max_reserved_pending == '1
  );
  wire reserved_total_t inv_reserved_packets_to_flag =
    reserved_total_t'(inv_reserved_requests_from_rdi) +
    reserved_total_t'(inv_reserved_packet_collected &&
        is_any_request(inv_collected_opcode)) +
    (remote_unreachable_q ?
        '0 : reserved_total_t'(inv_reserved_messages_from_rdi) +
      reserved_total_t'(inv_reserved_packet_collected &&
          is_message(inv_collected_opcode))) +
    (remote_unreachable_q || !pl_traffic_bounded ? '0 :
      reserved_total_t'(inv_reserved_completions_from_rdi) +
      reserved_total_t'(inv_reserved_packet_collected &&
          is_completion(inv_collected_opcode)));

  assert_sideband_channel_inv_tag_min_reserved_within_inside: assert property (
      reserved_total_t'(min_reserved_pending) <= inv_reserved_packets_to_flag
  );

  // Completion always finds a place, as in
  // assert_sideband_channel_inv_tag_remote_resp_has_room. Here only the
  // requests that are really in the queues are counted. With 4 credits those
  // are few enough after a RESET too, whatever it left of them.
  assert_sideband_channel_inv_tag_completion_has_room_with_reserved: assert
      property (
      !pl_traffic_bounded || urRegAccess ||
        inv_remote_requests_inside + SUM_WIDTH'(remote_requests_at_adapter) +
          inv_remote_responses_inside <=
            SUM_WIDTH'(remote_requests_pending) + SUM_WIDTH'(MAX_OLD_REQUESTS)
  );

  // When idle, each cycle takes a packet from the queues, and its credit is
  // returned while the next one leaves. A packet that has just arrived enters
  // its queue first. So nothing remains when the rules are checked.
  wire reserved_total_t inv_packets_with_credit_from_rdi =
    reserved_total_t'(inv_messages_from_rdi) +
    reserved_total_t'(inv_requests_from_rdi);
  wire reserved_total_t inv_cycles_until_reserved_packets_flagged =
    inv_packets_with_credit_from_rdi +
        reserved_total_t'(inv_completions_from_rdi) +
      (inv_packet_collected ? reserved_total_t'(3) : '0) +
        (dut.rdiIntfNode.rxCreditsPending != '0 ?
          reserved_total_t'(dut.rdiIntfNode.rxCreditsPending) :
            reserved_total_t'(inv_packets_with_credit_from_rdi != '0));

  // Answer of this die is sent in the cycle after it arrived. A request that
  // comes next may wait for it once, and then the count restarts.
  logic inv_completion_waited_for_rdi;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) inv_completion_waited_for_rdi <= 1'b0;
    else inv_completion_waited_for_rdi <= inv_completions_to_rdi != '0 &&
        !rdi_out_valid;
  end

  assert_sideband_channel_inv_order_loopback_completion_leaves: assert property
      (
      !inv_completion_waited_for_rdi || reserved_idle_cycles == '0 ||
          rdi_out_valid
  );

  assert_sideband_channel_inv_order_reserved_drained_when_idle: assert property
      (
      inv_cycles_until_reserved_packets_flagged == '0 ||
          reserved_total_t'(reserved_idle_cycles) +
        inv_cycles_until_reserved_packets_flagged < reserved_total_t'(
            MAX_CYCLES_TO_FLAG_RESERVED) +
          reserved_total_t'(rdi_out_valid)
  );
`endif

endmodule

bind LogPhySidebandChannelView logphy_sideband_channel_fv u_fv (
  .serializer_mode(dut.linkNode.serializer.io_ctrl_txMode),
  .serializer_ready(dut.linkNode.serializer.io_in_ready),
  .serializer_valid(dut.linkNode.serializer.io_in_valid),
  .serializer_bits(dut.linkNode.serializer.io_in_bits),
  .serializer_sending(dut.linkNode.serializer.io_ctrl_sending),
  .deserializer_ready(dut.linkNode.deserializer.io_out_ready),
  .deserializer_valid(dut.linkNode.deserializer.io_out_valid),
  .deserializer_bits(dut.linkNode.deserializer.io_out_bits),
  .deserializer_invalid(dut.linkNode.deserializer.io_outInvalid),
  .deserializer_packet_mode(dut.linkNode.deserializer.io_outPacketMode),
  .deserializer_control_parity_error(
    dut.linkNode.deserializer.io_headerCpErrEvent),
  .serializer_link_pins({
    dut.linkNode.serializer.io_out_clk, dut.linkNode.serializer.io_out_d0,
    dut.linkNode.serializer.io_out_d1,
    dut.linkNode.serializer.io_out_fwClockD0}),
  .deserializer_link_pins({dut.linkNode.deserializer.io_in_bits,
    dut.linkNode.deserializer.io_in_fwClock}),
  .deserializer_mode(dut.linkNode.deserializer.io_ctrl_rxMode),
  .deserializer_packet_lost(dut.linkNode.deserializer.io_ctrl_packetLost),
  .link_node_idle(dut.linkNode.io_ctrl_txIdle),
  .serializer_reset(dut.linkNode.serializer.reset),
  .deserializer_reset(dut.linkNode.deserializer.reset),
  .start_tracking_lp_message(), .start_tracking_pl_message(),
      .start_tracking_pl_stall(),
  .start_tracking_ltsm_tx(),
  .start_tracking_ltsm_rx(), .tracked_local_tag(), .tracked_remote_tag(),
      .request_abandoned(),
    .adapter_keeps_credits(),
  .remote_exceeds_request_limit(), .link_spacing_enforced(),
      .tx_hold_unbounded(),
  .remote_requests_limited(), .stall_ends_response(), .requests_stop_with_rdi(),
      .rdi_sts(),
  .link_present(), .raw_mode_lasts(),
  .credit_for_message(),
  .traffic_pauses_enabled(), .remote_sends_one_request(),
      .next_ltsm_message_is_response(),
  .loopback_requests_limited(),
  .*);
