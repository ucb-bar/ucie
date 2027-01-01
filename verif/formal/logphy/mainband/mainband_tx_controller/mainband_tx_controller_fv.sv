// Checks the mainband transmit path by tracking one byte of one transfer from
// RDI to the lanes

module mainband_tx_controller_fv
  import verif_cfg_pkg::*;
#(
  localparam int GROUPS = SER_RATIO / 8,
  localparam int BYTE_INDEX_WIDTH = $clog2(N_BYTES),
  localparam int LANE_INDEX_WIDTH = $clog2(N_LANES)
) (
  input logic clk,
  input logic rst,
  input logic lp_irdy,
  input logic lp_valid,
  input logic [N_BYTES*8-1:0] lp_data,
  input logic pl_trdy,
  input logic lanes_valid,
  input logic lanes_ready,
  input logic [N_LANES*SER_RATIO-1:0] lane_data,
  input logic [SER_RATIO-1:0] lane_vld,
  input logic [SER_RATIO-1:0] lane_clkp,
  input logic [SER_RATIO-1:0] lane_clkn,
  input logic [SER_RATIO-1:0] lane_trk,
  input logic tx_track_pattern,
  input logic tx_track_level,
  input logic clear,
  input logic [2:0] local_tx_functional_lanes,
  input logic negotiated_by8,
  input logic [N_LANES*SER_RATIO-1:0] lfsr,
  input logic mainband_active,
  input logic quarter_rate,
  input logic lane_reversal,
  input logic pattern_selected,
  input logic [N_LANES*SER_RATIO-1:0] pattern_data,
  input logic park_active,
  input logic [N_LANES-1:0] park_level,
  input logic [N_LANES-1:0] stuck_at_lane_mask,
  input logic remote_rx_terminated,
  input logic [N_LANES-1:0] tx_last_bit,

  // Left unconnected, so the drivers may be off at any time, and any transfer
  // and byte may be tracked
  input logic drivers_off,
  input logic start_tracking,
  input logic [BYTE_INDEX_WIDTH-1:0] tracked_byte_index
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [2:0] lane_map;
  logic [2:0] log2_width;
  logic [LANE_INDEX_WIDTH-1:0] base_lane;
  assign lane_map = local_tx_functional_lanes;
  always_comb begin
    case (lane_map)
      3'b001: {log2_width, base_lane} = {3'd3, LANE_INDEX_WIDTH'(0)};
      3'b010: {log2_width, base_lane} = {3'd3, LANE_INDEX_WIDTH'(8)};
      3'b100: {log2_width, base_lane} = {3'd2, LANE_INDEX_WIDTH'(0)};
      3'b101: {log2_width, base_lane} = {3'd2, LANE_INDEX_WIDTH'(4)};

      // 011b (all lanes) and undefined codes
      default: {log2_width, base_lane} = {3'd4, LANE_INDEX_WIDTH'(0)};
    endcase
  end

  // Reversal mirrors the data lanes within the module, or within the lower 8
  // for a x8 link. Mirroring is its own inverse.
  function automatic logic [LANE_INDEX_WIDTH-1:0] reversed_lane(
      logic [LANE_INDEX_WIDTH-1:0] lane_index, logic is_reversed,
          logic is_x8_link);
    int reversal_width;
    reversal_width = is_x8_link ? 8 : N_LANES;
    return (is_reversed &&
        int'(lane_index) < reversal_width) ?
        LANE_INDEX_WIDTH'(reversal_width - 1 - int'(lane_index)) : lane_index;
  endfunction

  // Adapter holds an offer until it is accepted, so its bytes may be sent
  // before that. Counting starts in the first cycle of an offer. The upstream
  // gate may close for LinkError, which drops the pending groups of the offer.
  logic offer, offer_seen_q, new_offer, word_accepted, offer_withdrawn,
      transfer_dropped;
  assign offer = lp_irdy && lp_valid;
  assign new_offer = offer && !offer_seen_q;
  assign word_accepted = lanes_valid && lanes_ready;
  assign offer_withdrawn = offer_seen_q && !offer;
  assign transfer_dropped = clear || drivers_off || offer_withdrawn;
  always_ff @(posedge clk) begin
    offer_seen_q <= !rst && !clear && !drivers_off && offer && !pl_trdy;
  end

  // Valid byte of a data group is 0x0F, that of an empty group 0x00
  logic [GROUPS-1:0] group_has_data;
  logic valid_framing_correct;
  always_comb begin
    valid_framing_correct = 1'b1;
    for (int g = 0; g < GROUPS; g++) begin
      group_has_data[g] = word_accepted && lane_vld[8*g +: 8] == 8'h0F;
      if (lane_vld[8*g +: 8] != 8'h0F && lane_vld[8*g +: 8] != 8'h00) begin
        valid_framing_correct = 1'b0;
      end
    end
  end

  logic [15:0] groups_pending_q, groups_pending, groups_per_transfer;
  logic [$clog2(GROUPS+1)-1:0] data_groups_sent;
  assign groups_per_transfer = 16'(N_BYTES) >> log2_width;
  assign data_groups_sent = $countones(group_has_data);
  assign groups_pending = groups_pending_q + (new_offer ?
      groups_per_transfer : 16'd0);
  always_ff @(posedge clk) begin
    groups_pending_q <= rst ||
        transfer_dropped ? 16'd0 : groups_pending - data_groups_sent;
  end

  // `groups_ahead` counts the data groups that are sent before the tracked byte
  logic tracking_q, tracked_byte_sent_q, tracking_starts, tracking;
  logic [15:0] groups_ahead_q, groups_ahead;
  logic [7:0] tracked_byte_q, tracked_byte;
  assign tracking_starts = !tracking_q && !tracked_byte_sent_q &&
      start_tracking && new_offer;
  assign tracking = tracking_q || tracking_starts;
  assign groups_ahead = tracking_q ?
      groups_ahead_q : groups_pending_q + 16'(tracked_byte_index >> log2_width);
  assign tracked_byte = tracking_q ?
      tracked_byte_q : lp_data[8*tracked_byte_index +: 8];

  logic [LANE_INDEX_WIDTH-1:0] logical_lane, physical_lane;
  logic tracked_byte_on_lane;
  logic [7:0] sent_byte, scrambler_byte;
  assign logical_lane =
      base_lane + LANE_INDEX_WIDTH'(tracked_byte_index &
      ((1 << log2_width) - 1));
  assign physical_lane = reversed_lane(logical_lane, lane_reversal,
      negotiated_by8);
  always_comb begin
    tracked_byte_on_lane = 1'b0;
    sent_byte = 8'h00;
    scrambler_byte = 8'h00;
    for (int g = 0; g < GROUPS; g++) begin
      if (group_has_data[g] &&
          $countones(group_has_data & GROUPS'((1 << g) - 1)) == groups_ahead)
      begin
        tracked_byte_on_lane = 1'b1;
        sent_byte = lane_data[physical_lane*SER_RATIO + 8*g +: 8];
        scrambler_byte = lfsr[logical_lane*SER_RATIO + 8*g +: 8];
      end
    end
  end

  // If a transfer is dropped, the next one may be tracked instead
  always_ff @(posedge clk) begin
    if (rst) begin
      tracking_q <= 1'b0;
      tracked_byte_sent_q <= 1'b0;
    end else if (transfer_dropped) begin
      tracking_q <= 1'b0;
    end else if (tracking) begin
      tracking_q <= !tracked_byte_on_lane;
      tracked_byte_sent_q <= tracked_byte_on_lane;
      groups_ahead_q <= groups_ahead - data_groups_sent;
      tracked_byte_q <= tracked_byte;
    end
  end

  // Once data flows while the Adapter offers data and the serializer is ready,
  // no gap is allowed
  logic data_flowing;
  always_ff @(posedge clk) begin
    if (rst || transfer_dropped || !(offer && lanes_ready)) begin
      data_flowing <= 1'b0;
    end else if (|group_has_data) data_flowing <= 1'b1;
  end

  /////////////////
  // Assumptions //
  /////////////////
  // x8 uses 001b, 100b or 101b, and x16 uses 001b, 010b or 011b. The LTSM holds
  // a legal code from LINKINIT until it turns the drivers off, and clear is
  // high until Active.
  assume_mainband_tx_controller_lane_map_legal: assume property (
      !clear && !drivers_off |->
      (negotiated_by8 ? lane_map inside {3'b001, 3'b100, 3'b101}
                      : lane_map inside {3'b001, 3'b010, 3'b011})
  );

  // Target of the Adapter proves that the Adapter holds an offer and its
  // data until pl_trdy. The upstream gate may close at any time.
  adapter_to_rdi_tx_props #(.ADAPTER_IS_DUT(1'b0), .W(N_BYTES*8)) u_adapter (
    .clk, .rst, .lp_irdy, .lp_valid, .lp_data, .pl_trdy,
    .clear(clear || !offer));

  assume_mainband_tx_controller_lanes_ready_eventually: assume property (
      s_eventually lanes_ready
  );

  assume_mainband_tx_controller_tracked_byte_index_fixed: assume property (
      $stable(tracked_byte_index)
  );

  // mainband_tx_domain and mainband_tx_domain_training prove these rules. The
  // scrambler holds while a word is stalled, clear is high exactly outside
  // Active, a park is an idle word in Active, and no offer passes while clear
  // is high or after a change of the Lane map.
  tx_domain_to_controller_props #(.DOMAIN_IS_DUT(1'b0),
    .LFSR_WIDTH(N_LANES*SER_RATIO), .LANE_MAP_WIDTH(N_LANES + 6)) u_domain (
    .clk, .rst, .valid(lanes_valid), .ready(lanes_ready), .lfsr,
    .clear, .active(mainband_active), .park(park_active), .offer,
    .map({lane_map, negotiated_by8, lane_reversal, quarter_rate,
      stuck_at_lane_mask}), .drivers_off);

  ////////////////
  // Assertions //
  ////////////////
  // Every Valid group is 0x0F or 0x00
  assert_mainband_tx_controller_valid_framing_correct: assert property (
      word_accepted |-> valid_framing_correct
  );

  assert_mainband_tx_controller_byte_on_its_lane: assert property (
      tracking && tracked_byte_on_lane && !drivers_off &&
          !stuck_at_lane_mask[physical_lane] |->
        (sent_byte ^ scrambler_byte) == tracked_byte
  );

  assert_mainband_tx_controller_no_unrequested_group: assert property (
      !drivers_off |-> data_groups_sent <= groups_pending
  );

  assert_mainband_tx_controller_offered_byte_sent: assert property (
      tracking_q |-> s_eventually (tracked_byte_sent_q || transfer_dropped)
  );

  // After a change of the Lane map only idle words follow, until Active has
  // ended in this block as well
  logic lane_map_changed;
  assign lane_map_changed = u_domain.lane_map_changed;

  assert_mainband_tx_controller_idle_after_map_change: assert property (
      lane_map_changed && !drivers_off |-> !lanes_valid && lane_vld == '0
  );

  // This also holds if the previous transfer stopped at any other beat
  assert_mainband_tx_controller_beat_count_restarts: assert property (
      clear || !offer |=> dut.txBeatCtr == '0
  );

  assert_mainband_tx_controller_stalled_word_held: assert property (
      lanes_valid && !lanes_ready |=> clear || drivers_off || !offer ||
        lanes_valid && $stable({lane_vld, lane_clkp, lane_clkn}) &&
        (park_active || $past(park_active) || $stable(lane_data))
  );

  assert_mainband_tx_controller_offer_accepted: assert property (
      offer |-> s_eventually (pl_trdy || transfer_dropped)
  );

  // "It is permitted to use lp_irdy as an early indication that the valid data
  // will be resuming imminently, and the Physical Layer needs to ungate clocks
  // and assert pl_trdy when it is ready to receive data." So pl_trdy is
  // asserted without an offered word too, at any width. With separate clocks
  // the Adapter cannot assert lp_irdy after a stall, so pl_trdy is asserted
  // without lp_irdy as well.
  assert_mainband_tx_controller_trdy_without_offer: assert property (
      !offer |-> s_eventually (pl_trdy || offer || clear || drivers_off)
  );

  cover_mainband_tx_controller_trdy_without_offer: cover property (
      !offer && pl_trdy && log2_width < 3'd4 ##1 new_offer && !pl_trdy
  );

  // 1010 at half rate and 1100 at quarter rate, starting high
  assert_mainband_tx_controller_track_pattern: assert property (
      tx_track_pattern |->
        lane_trk == (quarter_rate ? {SER_RATIO/4{4'b0011}}
                                  : {SER_RATIO/2{2'b01}})
  );

  assert_mainband_tx_controller_track_level_held: assert property (
      !tx_track_pattern |-> lane_trk == {SER_RATIO{tx_track_level}}
  );

  assert_mainband_tx_controller_quiet_in_clear: assert property (
      clear |-> !lanes_valid && !pl_trdy
  );

  for (genvar p = 0; p < N_LANES; p++) begin : g_lane
    logic [LANE_INDEX_WIDTH-1:0] source_lane;
    logic [SER_RATIO-1:0] lane_word;
    assign source_lane = reversed_lane(LANE_INDEX_WIDTH'(p), lane_reversal,
        negotiated_by8);
    assign lane_word = lane_data[p*SER_RATIO +: SER_RATIO];

    assert_mainband_tx_controller_stuck_at_lane_low: assert property (
        stuck_at_lane_mask[p] |-> lane_word == '0
    );

    // Idle lanes hold their last bit, except lanes in use to a terminated
    // remote. These toggle and end on that bit, so the next word starts from
    // the same level.
    wire lane_in_use = source_lane >= base_lane &&
      int'(source_lane) < int'(base_lane) + (1 << log2_width);
    wire must_toggle = remote_rx_terminated && lane_in_use;

    assert_mainband_tx_controller_parked_lane_holds_level: assert property (
        park_active && !stuck_at_lane_mask[p] && !must_toggle |->
          lane_word == {SER_RATIO{park_level[p]}}
    );

    assert_mainband_tx_controller_parked_lane_toggles: assert property (
        park_active && !stuck_at_lane_mask[p] && must_toggle && !drivers_off |->
          lane_word[SER_RATIO-1] == park_level[p] &&
          lane_word != {SER_RATIO{park_level[p]}}
    );

    assert_mainband_tx_controller_pattern_on_its_lane: assert property (
        !mainband_active && pattern_selected && !stuck_at_lane_mask[p] |->
          lane_word == pattern_data[source_lane*SER_RATIO +: SER_RATIO]
    );

    assert_mainband_tx_controller_lanes_low_in_training: assert property (
        !mainband_active && !pattern_selected |-> lane_word == '0
    );

    assert_mainband_tx_controller_last_bit_matches_word: assert property (
        tx_last_bit[p] == lane_word[SER_RATIO-1]
    );
  end

  assert_mainband_tx_controller_no_gap_in_stream: assert property (
      data_flowing && offer && lanes_ready && !drivers_off |->
          lanes_valid && &group_has_data
  );

  ////////////
  // Covers //
  ////////////
  // A byte sent at each width and half of the link
  cover_mainband_tx_controller_x16_byte: cover property (
      tracking && tracked_byte_on_lane && lane_map == 3'b011
  );

  cover_mainband_tx_controller_x8_lower_byte: cover property (
      tracking && tracked_byte_on_lane && lane_map == 3'b001
  );

  cover_mainband_tx_controller_x8_upper_byte: cover property (
      tracking && tracked_byte_on_lane && lane_map == 3'b010
  );

  cover_mainband_tx_controller_x4_lower_byte: cover property (
      tracking && tracked_byte_on_lane && lane_map == 3'b100
  );

  cover_mainband_tx_controller_x4_upper_byte: cover property (
      tracking && tracked_byte_on_lane && lane_map == 3'b101
  );

  // Zero byte still counts as data
  cover_mainband_tx_controller_zero_byte: cover property (
      tracking && tracked_byte_on_lane && tracked_byte == 8'h00
  );

  cover_mainband_tx_controller_last_byte: cover property (
      tracking && tracked_byte_on_lane &&
          tracked_byte_index == BYTE_INDEX_WIDTH'(N_BYTES - 1)
  );

  cover_mainband_tx_controller_full_words_back_to_back: cover property (
      word_accepted && &group_has_data ##1 word_accepted && &group_has_data
  );

  cover_mainband_tx_controller_idle_word_between_data: cover property (
      |group_has_data ##1 !(|group_has_data) ##1 |group_has_data
  );

  cover_mainband_tx_controller_byte_scrambled: cover property (
      tracking && tracked_byte_on_lane && scrambler_byte != 8'h00
  );

  cover_mainband_tx_controller_stall_with_data_pending: cover property (
      lanes_valid && !lanes_ready && groups_pending_q != 0
  );

  cover_mainband_tx_controller_x16_reversed: cover property (
      tracking && tracked_byte_on_lane && lane_reversal && !negotiated_by8 &&
          lane_map == 3'b011
  );

  cover_mainband_tx_controller_x8_link_reversed: cover property (
      tracking && tracked_byte_on_lane && lane_reversal && negotiated_by8 &&
          lane_map == 3'b101
  );

  cover_mainband_tx_controller_degraded_link_reversed: cover property (
      tracking && tracked_byte_on_lane && lane_reversal && lane_map == 3'b010
  );

  cover_mainband_tx_controller_clear_during_transfer: cover property (
      tracking_q ##1 clear
  );

  cover_mainband_tx_controller_new_width_after_clear: cover property (
      clear ##[1:$] tracking && tracked_byte_on_lane && lane_map == 3'b100
  );

  // Gate closes after a beat was sent, and the next transfer is complete
  cover_mainband_tx_controller_transfer_after_withdrawal: cover property (
      offer_withdrawn && $past(dut.txBeatCtr) != '0
          ##[1:$] tracking && tracked_byte_on_lane
  );

  // Map changes before Active ends, idle words follow, and a byte is sent
  // on the new map in the next Active
  cover_mainband_tx_controller_byte_after_map_change: cover property (
      lane_map_changed && !drivers_off && park_active ##[1:$] clear
          ##[1:$] tracking && tracked_byte_on_lane
  );

  // With the drivers off, the beat count can exceed the last beat of any map,
  // and the next Active still starts at the first beat
  cover_mainband_tx_controller_beat_count_beyond_map: cover property (
      dut.txBeatCtr > 3'd3 ##[1:$] clear
          ##[1:$] !clear && !drivers_off && tracking &&
        tracked_byte_on_lane
  );

  cover_mainband_tx_controller_park_reversed: cover property (
      park_active && lane_reversal
  );

  cover_mainband_tx_controller_quarter_rate_track: cover property (
      tx_track_pattern && quarter_rate
  );

  cover_mainband_tx_controller_x8_pattern_reversed: cover property (
      !mainband_active && pattern_selected && lane_reversal && negotiated_by8
  );

endmodule

bind MainbandTxView mainband_tx_controller_fv u_fv (
  .drivers_off(), .start_tracking(), .tracked_byte_index(), .*);
