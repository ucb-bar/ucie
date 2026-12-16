// Checks the mainband TX path by tracking one byte of one transfer from RDI
// to the lanes

module MainbandTxController_checker
  import verif_cfg_pkg::*;
#(
  localparam int GROUPS = SER_RATIO / 8,
  localparam int IDX_W = $clog2(N_BYTES),
  localparam int LANE_W = $clog2(N_LANES)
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
  input logic [N_LANES-1:0] tx_last_bit,
  // Left unconnected, so the formal tool may track any transfer and byte
  input logic pick,
  input logic [IDX_W-1:0] idx
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Active lanes for each code of the Standard Package Logical Lane Map
  logic [2:0] lane_map;
  logic [2:0] log2_width;
  logic [LANE_W-1:0] base_lane;
  assign lane_map = local_tx_functional_lanes;
  always_comb
    case (lane_map)
      3'b001: {log2_width, base_lane} = {3'd3, LANE_W'(0)};
      3'b010: {log2_width, base_lane} = {3'd3, LANE_W'(8)};
      3'b100: {log2_width, base_lane} = {3'd2, LANE_W'(0)};
      3'b101: {log2_width, base_lane} = {3'd2, LANE_W'(4)};
      // 011b (all lanes) and illegal codes
      default: {log2_width, base_lane} = {3'd4, LANE_W'(0)};
    endcase

  // Reversal mirrors data lanes within the module, or within the lower 8 for
  // a x8 link. Mirroring is its own inverse.
  function automatic logic [LANE_W-1:0] mirror(
      logic [LANE_W-1:0] l, logic rev, logic by8);
    int span;
    span = by8 ? 8 : N_LANES;
    return (rev && int'(l) < span) ? LANE_W'(span - 1 - int'(l)) : l;
  endfunction

  // The adapter holds an offer until it is taken, so its bytes may leave
  // early. Counting starts when an offer first shows up.
  logic offer, offer_waiting, new_offer, word_sent;
  assign offer = lp_irdy && lp_valid;
  assign new_offer = offer && !offer_waiting;
  assign word_sent = lanes_valid && lanes_ready;
  always_ff @(posedge clk)
    offer_waiting <= !rst && !clear && offer && !pl_trdy;

  // A data group's valid byte is 0x0F and an empty group's is 0x00
  logic [GROUPS-1:0] grp_data;
  logic vld_shape_ok;
  always_comb begin
    vld_shape_ok = 1'b1;
    for (int g = 0; g < GROUPS; g++) begin
      grp_data[g] = word_sent && lane_vld[8*g +: 8] == 8'h0F;
      if (lane_vld[8*g +: 8] != 8'h0F && lane_vld[8*g +: 8] != 8'h00)
        vld_shape_ok = 1'b0;
    end
  end

  // Data groups owed by offered transfers and not yet sent
  logic [15:0] grps_owed, grps_owed_now, grps_per_xfer;
  logic [$clog2(GROUPS+1)-1:0] data_grp_count;
  assign grps_per_xfer = 16'(N_BYTES) >> log2_width;
  assign data_grp_count = $countones(grp_data);
  assign grps_owed_now = grps_owed + (new_offer ? grps_per_xfer : 16'd0);
  always_ff @(posedge clk)
    grps_owed <= rst || clear ? 16'd0 : grps_owed_now - data_grp_count;

  // The tracked byte. skip counts the data groups that go out before it.
  logic armed, done, arm_now, tracking;
  logic [15:0] skip, cur_skip;
  logic [7:0] want, cur_want;
  assign arm_now = !armed && !done && pick && new_offer;
  assign tracking = armed || arm_now;
  assign cur_skip = armed ? skip : grps_owed + 16'(idx >> log2_width);
  assign cur_want = armed ? want : lp_data[8*idx +: 8];

  // Byte k rides active logical lane k mod width
  logic [LANE_W-1:0] lane, phys;
  logic hit;
  logic [7:0] got, mask;
  assign lane = base_lane + LANE_W'(idx & ((1 << log2_width) - 1));
  assign phys = mirror(lane, lane_reversal, negotiated_by8);
  always_comb begin
    hit = 1'b0;
    got = 8'h00;
    mask = 8'h00;
    for (int g = 0; g < GROUPS; g++)
      if (grp_data[g] &&
          $countones(grp_data & GROUPS'((1 << g) - 1)) == cur_skip)
      begin
        hit = 1'b1;
        got = lane_data[phys*SER_RATIO + 8*g +: 8];
        mask = lfsr[lane*SER_RATIO + 8*g +: 8];
      end
  end

  // A clear drops the transfer, so tracking just stops
  always_ff @(posedge clk)
    if (rst) begin
      armed <= 1'b0;
      done <= 1'b0;
    end else if (clear) begin
      armed <= 1'b0;
    end else if (tracking) begin
      armed <= !hit;
      done <= hit;
      skip <= cur_skip - data_grp_count;
      want <= cur_want;
    end

  // Once data flows with the adapter offering and the serializer ready, a gap
  // is a bubble
  logic streaming;
  always_ff @(posedge clk)
    if (rst || clear || !(offer && lanes_ready)) streaming <= 1'b0;
    else if (|grp_data) streaming <= 1'b1;

  // ==========================================================================
  // Assume
  // ==========================================================================
  // x8 uses 001b, 100b or 101b, and x16 uses 001b, 010b or 011b
  assume_mbtx_code_legal: assume property (
    negotiated_by8 ? lane_map inside {3'b001, 3'b100, 3'b101}
                   : lane_map inside {3'b001, 3'b010, 3'b011});
  // Lane map, width, reversal, rate and stuck-at change only under clear
  assume_mbtx_code_stable: assume property (
    !clear |-> $stable({lane_map, negotiated_by8, lane_reversal, quarter_rate,
                         stuck_at_lane_mask}));
  // The adapter holds an offer and its data until pl_trdy, which the adapter's
  // own target will owe
  AdapterToRdiTx_props #(.ADAPTER_IS_DUT(1'b0), .W(N_BYTES*8)) u_adapter (
    .clk, .rst, .lp_irdy, .lp_valid, .lp_data, .pl_trdy, .clear);
  // The serializer keeps taking words
  assume_mbtx_ready_fair: assume property (s_eventually lanes_ready);
  // The tracked byte is fixed per run
  assume_mbtx_idx_fixed: assume property ($stable(idx));
  // The TX domain, as mainband_tx_domain and mainband_tx_domain_training
  // prove it. The scrambler holds while a word is stalled, clear is high
  // exactly outside Active, a park is an idle word in Active, and no offer
  // gets in under clear.
  TxDomainToController_props #(.DOMAIN_IS_DUT(1'b0),
    .LFSR_W(N_LANES*SER_RATIO)) u_domain (
    .clk, .rst, .valid(lanes_valid), .ready(lanes_ready), .lfsr,
    .clear, .active(mainband_active), .park(park_active), .offer);

  // ==========================================================================
  // Assert
  // ==========================================================================
  // Every Valid group is 0x0F or 0x00
  assert_valid_frame_shape: assert property (word_sent |-> vld_shape_ok);
  // Each byte leaves on its lane and group, scrambled by that lane's LFSR
  assert_lanemap_byte_on_lane: assert property (
    tracking && hit && !stuck_at_lane_mask[phys] |-> (got ^ mask) == cur_want);
  // No data group leaves that no transfer owes
  assert_lanemap_no_extra_data: assert property (
    data_grp_count <= grps_owed_now);
  // The tracked byte always leaves, unless a clear drops it
  assert_lanemap_byte_arrives: assert property (
    armed |-> s_eventually (done || clear));
  // A stalled word holds, apart from track and an idle park
  assert_mbtx_hold_stalled: assert property (
    lanes_valid && !lanes_ready |=> clear ||
      lanes_valid && $stable({lane_vld, lane_clkp, lane_clkn}) &&
      (park_active || $past(park_active) || $stable(lane_data)));
  // Every offer is taken, unless a clear drops it
  assert_mbtx_trdy_eventually: assert property (
    offer |-> s_eventually (pl_trdy || clear));

  // Track is 1010 at half rate and 1100 at quarter rate, starting high
  assert_track_pattern: assert property (
    tx_track_pattern |->
      lane_trk == (quarter_rate ? {SER_RATIO/4{4'b0011}}
                                : {SER_RATIO/2{2'b01}}));
  // Outside the pattern, track holds the level it is given
  assert_track_level: assert property (
    !tx_track_pattern |-> lane_trk == {SER_RATIO{tx_track_level}});

  // Nothing leaves or completes while cleared
  assert_mbtx_clear_quiet: assert property (clear |-> !lanes_valid && !pl_trdy);

  // Per physical lane
  for (genvar p = 0; p < N_LANES; p++) begin : g_lane
    logic [LANE_W-1:0] logical;
    logic [SER_RATIO-1:0] word;
    assign logical = mirror(LANE_W'(p), lane_reversal, negotiated_by8);
    assign word = lane_data[p*SER_RATIO +: SER_RATIO];

    // A stuck-at lane sends 0 whatever its source
    assert_mbtx_stuck_zero: assert property (
      stuck_at_lane_mask[p] |-> word == '0);
    // Idle lanes hold their own last bit
    assert_park_lane_holds: assert property (
      park_active && !stuck_at_lane_mask[p] |->
        word == {SER_RATIO{park_level[p]}});
    // Patterns go out unscrambled and reversed like data
    assert_pattern_on_lane: assert property (
      !mainband_active && pattern_selected && !stuck_at_lane_mask[p] |->
        word == pattern_data[logical*SER_RATIO +: SER_RATIO]);
    // Training holds data lanes low between patterns
    assert_training_lanes_low: assert property (
      !mainband_active && !pattern_selected |-> word == '0);
    // tx_last_bit is each lane's last UI
    assert_mbtx_last_bit: assert property (tx_last_bit[p] == word[SER_RATIO-1]);
  end
  // No bubbles while the adapter streams
  assert_mbtx_no_bubble: assert property (
    streaming && offer && lanes_ready |-> lanes_valid && &grp_data);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A byte sent at each width and half of the link
  cover_lanemap_x16: cover property (tracking && hit && lane_map == 3'b011);
  cover_lanemap_x8_lo: cover property (tracking && hit && lane_map == 3'b001);
  cover_lanemap_x8_hi: cover property (tracking && hit && lane_map == 3'b010);
  cover_lanemap_x4_lo: cover property (tracking && hit && lane_map == 3'b100);
  cover_lanemap_x4_hi: cover property (tracking && hit && lane_map == 3'b101);
  // A zero byte, which must still count as data
  cover_lanemap_zero_byte: cover property (
    tracking && hit && cur_want == 8'h00);
  // The last byte of a transfer
  cover_lanemap_last_byte: cover property (
    tracking && hit && idx == IDX_W'(N_BYTES - 1));
  // Two full data words back to back
  cover_valid_back_to_back: cover property (
    word_sent && &grp_data ##1 word_sent && &grp_data);
  // Data, an idle word, then data again
  cover_valid_gap: cover property (|grp_data ##1 !(|grp_data) ##1 |grp_data);
  // A byte under a nonzero scrambler mask
  cover_scramble_masked: cover property (tracking && hit && mask != 8'h00);
  // A stall with data still owed
  cover_mbtx_stalled: cover property (
    lanes_valid && !lanes_ready && grps_owed != 0);
  // Lane reversal at x16, on an x8 link, and on x8 within x16
  cover_lanemap_reversed_x16: cover property (
    tracking && hit && lane_reversal && !negotiated_by8 && lane_map == 3'b011);
  cover_lanemap_reversed_by8: cover property (
    tracking && hit && lane_reversal && negotiated_by8 && lane_map == 3'b101);
  cover_lanemap_reversed_degraded: cover property (
    tracking && hit && lane_reversal && lane_map == 3'b010);
  // A clear while a byte is still owed
  cover_mbtx_clear_mid_transfer: cover property (armed ##1 clear);
  // Data again after a clear, at a new width
  cover_mbtx_after_clear: cover property (
    clear ##[1:$] tracking && hit && lane_map == 3'b100);
  // Park with lane reversal
  cover_park_reversed: cover property (park_active && lane_reversal);
  // The track pattern at quarter rate
  cover_track_quarter: cover property (tx_track_pattern && quarter_rate);
  // A training pattern reversed on an x8 link
  cover_pattern_reversed: cover property (
    !mainband_active && pattern_selected && lane_reversal && negotiated_by8);

endmodule

bind MainbandTxView MainbandTxController_checker u_checker (
  .pick(), .idx(), .*);
