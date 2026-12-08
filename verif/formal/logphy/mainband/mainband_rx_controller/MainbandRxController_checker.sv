// Checks the mainband RX path by tracking one byte of each transfer from the
// lanes to RDI

module MainbandRxController_checker
  import verif_cfg_pkg::*;
#(
  localparam int GROUPS = SER_RATIO / 8,
  localparam int IDX_W = $clog2(N_BYTES),
  localparam int LANE_W = $clog2(N_LANES)
) (
  input logic clk,
  input logic rst,
  input logic pl_valid,
  input logic [N_BYTES*8-1:0] pl_data,
  input logic lanes_valid,
  input logic lanes_ready,
  input logic [N_LANES*SER_RATIO-1:0] lane_data,
  input logic [SER_RATIO-1:0] lane_vld,
  input logic clear,
  input logic clear_framing_history,
  input logic [2:0] local_rx_functional_lanes,
  input logic valid_framing_error,
  input logic framing_error_event,
  // Left unconnected, so the formal tool may track any byte
  input logic [IDX_W-1:0] idx
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Active lanes for each code of the Standard Package Logical Lane Map
  logic [2:0] lane_map;
  logic [2:0] log2_width;
  logic [LANE_W-1:0] base_lane;
  assign lane_map = local_rx_functional_lanes;
  always_comb
    case (lane_map)
      3'b001: {log2_width, base_lane} = {3'd3, LANE_W'(0)};
      3'b010: {log2_width, base_lane} = {3'd3, LANE_W'(8)};
      3'b100: {log2_width, base_lane} = {3'd2, LANE_W'(0)};
      3'b101: {log2_width, base_lane} = {3'd2, LANE_W'(4)};
      // 011b (all lanes) and illegal codes
      default: {log2_width, base_lane} = {3'd4, LANE_W'(0)};
    endcase

  // Bit i of a lane word is UI i, so a data group's valid byte is 0x0F and
  // an empty group's is 0x00. Anything else is a framing error.
  logic word_taken, framing_err, all_data, all_idle;
  always_comb begin
    framing_err = 1'b0;
    all_data = 1'b1;
    all_idle = 1'b1;
    for (int g = 0; g < GROUPS; g++) begin
      if (lane_vld[8*g +: 8] != 8'h0F && lane_vld[8*g +: 8] != 8'h00)
        framing_err = 1'b1;
      if (lane_vld[8*g +: 8] != 8'h0F) all_data = 1'b0;
      if (lane_vld[8*g +: 8] != 8'h00) all_idle = 1'b0;
    end
  end
  assign word_taken = lanes_valid && lanes_ready;

  // Data groups so far. A transfer can end mid word and the next start there.
  localparam int CNT_W = IDX_W + 1;
  logic [GROUPS-1:0] grp_data;
  logic [CNT_W-1:0] grps_per_xfer, grp_count, grp_count_next;
  logic [CNT_W-1:0] slot_index [GROUPS];
  logic last_grp;
  assign grps_per_xfer = CNT_W'(N_BYTES >> log2_width);
  always_comb begin
    last_grp = 1'b0;
    for (int g = 0; g < GROUPS; g++) begin
      grp_data[g] = word_taken && !clear && lane_vld[8*g +: 8] == 8'h0F;
      slot_index[g] =
        grp_count + CNT_W'($countones(grp_data & GROUPS'((1 << g) - 1)));
      if (grp_data[g] && slot_index[g] == grps_per_xfer - 1) last_grp = 1'b1;
    end
  end
  assign grp_count_next = grp_count + CNT_W'($countones(grp_data));
  always_ff @(posedge clk)
    if (rst || clear) grp_count <= '0;
    else if (grp_count_next >= grps_per_xfer)
      grp_count <= grp_count_next - grps_per_xfer;
    else grp_count <= grp_count_next;

  // Data checks stop at a framing error, since the PHY retrains after one
  logic clean;
  always_ff @(posedge clk)
    if (rst || clear) clean <= 1'b1;
    else if (word_taken && framing_err) clean <= 1'b0;

  // Byte k is on active lane k mod width, in group k / width. A group past
  // the end of this transfer holds the same byte of the next one.
  logic [CNT_W-1:0] grp_index;
  logic [LANE_W-1:0] lane;
  logic here_hit, next_hit;
  logic [7:0] here_byte, next_byte, byte_saved, want;
  assign grp_index = CNT_W'(idx >> log2_width);
  assign lane = base_lane + LANE_W'(idx & ((1 << log2_width) - 1));
  always_comb begin
    here_hit = 1'b0;
    next_hit = 1'b0;
    here_byte = 8'h00;
    next_byte = 8'h00;
    for (int g = 0; g < GROUPS; g++) begin
      if (grp_data[g] && slot_index[g] == grp_index) begin
        here_hit = 1'b1;
        here_byte = lane_data[lane*SER_RATIO + 8*g +: 8];
      end
      if (grp_data[g] && slot_index[g] == grp_index + grps_per_xfer) begin
        next_hit = 1'b1;
        next_byte = lane_data[lane*SER_RATIO + 8*g +: 8];
      end
    end
  end
  assign want = here_hit ? here_byte : byte_saved;
  always_ff @(posedge clk)
    if (here_hit) byte_saved <= here_byte;
    else if (next_hit) byte_saved <= next_byte;

  // Framing errors seen since the last history clear
  logic err_history;
  always_ff @(posedge clk)
    if (rst) err_history <= 1'b0;
    else if (framing_error_event) err_history <= 1'b1;
    else if (clear_framing_history) err_history <= 1'b0;

  // ==========================================================================
  // Assume
  // ==========================================================================
  // The lane map is one of the five Logical Lane Map codes outside clear.
  // Its synchronizer reads 000 from reset, while the controller is cleared.
  assume_mbrx_code_legal: assume property (
    !clear |-> lane_map inside {3'b001, 3'b010, 3'b011, 3'b100, 3'b101});
  // It changes only under clear
  assume_mbrx_code_stable: assume property (!clear |-> $stable(lane_map));
  // The tracked byte is fixed per run
  assume_mbrx_idx_fixed: assume property ($stable(idx));
  // Cleared in LINKINIT with no traffic, so a clear never races an error
  if (ASYNC_CLEAR) begin : g_async
    assume_mbrx_no_error_in_clear: assume property (
      clear_framing_history |-> !(lanes_valid && framing_err));
  end

  // ==========================================================================
  // Assert
  // ==========================================================================
  // Each byte reaches RDI from its own lane and group, as the Logical Lane
  // Map lays them out
  assert_lanemap_rx_byte: assert property (
    clean && pl_valid |-> pl_data[8*idx +: 8] == want);
  // A transfer goes to RDI exactly when its last group is in
  assert_lanemap_rx_complete: assert property (
    clean |-> pl_valid == (last_grp && !framing_err));
  // pl_valid comes only from a clean word with data in it
  assert_mbrx_valid_from_data: assert property (
    pl_valid |-> word_taken && |grp_data && !framing_err);
  // Nothing reaches RDI under clear
  assert_mbrx_no_valid_in_clear: assert property (clear |-> !pl_valid);
  // The lanes are never stalled
  assert_mbrx_always_ready: assert property (lanes_ready);
  // Bad Valid framing outside clear is a framing error
  assert_valid_error_flagged: assert property (
    lanes_valid && framing_err && !clear |-> framing_error_event);
  // Nothing but bad framing is flagged
  assert_valid_error_only_bad: assert property (
    framing_error_event |-> lanes_valid && framing_err);
  if (ASYNC_CLEAR) begin : g_hist_async
    // The error history, registered and dropped as soon as clear rises
    assert_valid_error_history: assert property (
      valid_framing_error == (err_history && !clear_framing_history));
  end else begin : g_hist_sync
    // The error history, including this cycle's error
    assert_valid_error_history: assert property (
      valid_framing_error == (err_history || framing_error_event));
  end

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A byte received at each width and half of the link
  cover_lanemap_rx_x16: cover property (
    clean && pl_valid && lane_map == 3'b011);
  cover_lanemap_rx_x8_lo: cover property (
    clean && pl_valid && lane_map == 3'b001);
  cover_lanemap_rx_x8_hi: cover property (
    clean && pl_valid && lane_map == 3'b010);
  cover_lanemap_rx_x4_lo: cover property (
    clean && pl_valid && lane_map == 3'b100);
  cover_lanemap_rx_x4_hi: cover property (
    clean && pl_valid && lane_map == 3'b101);
  // The last byte of a transfer
  cover_lanemap_rx_last_byte: cover property (
    clean && pl_valid && idx == IDX_W'(N_BYTES - 1));
  // Transfers on back to back cycles
  cover_mbrx_back_to_back: cover property (pl_valid ##1 pl_valid);
  // RDI allows gaps in the middle of a received transfer
  cover_mbrx_gap_mid_transfer: cover property (
    clean && grp_count != 0 && lanes_valid && all_idle ##1 last_grp);
  // A transfer ends mid word and the next starts in the same word
  cover_mbrx_xfer_ends_mid_word: cover property (
    clean && pl_valid && !all_data && grp_data[GROUPS-1]);
  // A short burst, two data groups in one word
  cover_mbrx_short_burst: cover property (
    clean && pl_valid && lane_vld == SER_RATIO'(16'h0F0F));
  // A clear mid transfer, then clean data again
  cover_mbrx_clear_mid_transfer: cover property (
    grp_count != 0 && clear ##[1:$] clean && pl_valid);
  // A framing error part way through a transfer
  cover_valid_error_mid_transfer: cover property (
    framing_error_event && grp_count != 0);
  // The history clears and data flows again
  cover_valid_error_history_cleared: cover property (
    valid_framing_error ##[1:$] !valid_framing_error ##[1:$] pl_valid);

endmodule

bind MainbandRxView MainbandRxController_checker u_checker (.idx(), .*);
