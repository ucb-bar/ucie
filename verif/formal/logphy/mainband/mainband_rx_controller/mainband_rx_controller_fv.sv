// Checks the mainband receive path by tracking one byte of each transfer from
// the lanes to RDI

module mainband_rx_controller_fv
  import verif_cfg_pkg::*;
#(
  localparam int GROUPS = SER_RATIO / 8,
  localparam int BYTE_INDEX_WIDTH = $clog2(N_BYTES),
  localparam int LANE_INDEX_WIDTH = $clog2(N_LANES)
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

  // Left unconnected, so any byte may be tracked
  input logic [BYTE_INDEX_WIDTH-1:0] tracked_byte_index
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [2:0] lane_map;
  logic [2:0] log2_width;
  logic [LANE_INDEX_WIDTH-1:0] base_lane;
  assign lane_map = local_rx_functional_lanes;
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

  // Bit i of a lane word is UI i, so the Valid byte of a data group is 0x0F and
  // that of an empty group 0x00. Any other value is a framing error.
  logic word_accepted, word_has_framing_error, word_all_data, word_all_idle;
  always_comb begin
    word_has_framing_error = 1'b0;
    word_all_data = 1'b1;
    word_all_idle = 1'b1;
    for (int g = 0; g < GROUPS; g++) begin
      if (lane_vld[8*g +: 8] != 8'h0F && lane_vld[8*g +: 8] != 8'h00) begin
        word_has_framing_error = 1'b1;
      end
      if (lane_vld[8*g +: 8] != 8'h0F) word_all_data = 1'b0;
      if (lane_vld[8*g +: 8] != 8'h00) word_all_idle = 1'b0;
    end
  end
  assign word_accepted = lanes_valid && lanes_ready;

  // Transfer can end within a word, and the next one can start in the same
  // word
  localparam int GROUP_COUNT_WIDTH = BYTE_INDEX_WIDTH + 1;
  logic [GROUPS-1:0] group_has_data;
  logic [GROUP_COUNT_WIDTH-1:0] groups_per_transfer, groups_received,
      groups_received_next;
  logic [GROUP_COUNT_WIDTH-1:0] group_position[GROUPS];
  logic transfer_complete;
  assign groups_per_transfer = GROUP_COUNT_WIDTH'(N_BYTES >> log2_width);
  always_comb begin
    transfer_complete = 1'b0;
    for (int g = 0; g < GROUPS; g++) begin
      group_has_data[g] = word_accepted && !clear &&
          lane_vld[8*g +: 8] == 8'h0F;
      group_position[g] =
        groups_received + GROUP_COUNT_WIDTH'($countones(group_has_data &
            GROUPS'((1 << g) - 1)));
      if (group_has_data[g] && group_position[g] == groups_per_transfer - 1) begin
        transfer_complete = 1'b1;
      end
    end
  end
  assign groups_received_next =
      groups_received + GROUP_COUNT_WIDTH'($countones(group_has_data));
  always_ff @(posedge clk) begin
    if (rst || clear) groups_received <= '0;
    else if (groups_received_next >= groups_per_transfer) begin
      groups_received <= groups_received_next - groups_per_transfer;
    end else begin
      groups_received <= groups_received_next;
    end
  end

  // Data checks stop at a framing error, because the PHY retrains after one
  logic no_framing_error_seen;
  always_ff @(posedge clk) begin
    if (rst || clear) no_framing_error_seen <= 1'b1;
    else if (word_accepted && word_has_framing_error) begin
      no_framing_error_seen <= 1'b0;
    end
  end

  // Byte k is on active lane k mod width, in group k / width. A group behind
  // the end of this transfer holds the same byte of the next transfer.
  logic [GROUP_COUNT_WIDTH-1:0] tracked_group_index;
  logic [LANE_INDEX_WIDTH-1:0] tracked_lane;
  logic current_byte_received, next_byte_received;
  logic [7:0] current_byte, next_transfer_byte, current_byte_q, expected_byte;
  assign tracked_group_index =
      GROUP_COUNT_WIDTH'(tracked_byte_index >> log2_width);
  assign tracked_lane =
      base_lane + LANE_INDEX_WIDTH'(tracked_byte_index &
      ((1 << log2_width) - 1));
  always_comb begin
    current_byte_received = 1'b0;
    next_byte_received = 1'b0;
    current_byte = 8'h00;
    next_transfer_byte = 8'h00;
    for (int g = 0; g < GROUPS; g++) begin
      if (group_has_data[g] && group_position[g] == tracked_group_index) begin
        current_byte_received = 1'b1;
        current_byte = lane_data[tracked_lane*SER_RATIO + 8*g +: 8];
      end
      if (group_has_data[g] &&
          group_position[g] == tracked_group_index + groups_per_transfer) begin
        next_byte_received = 1'b1;
        next_transfer_byte = lane_data[tracked_lane*SER_RATIO + 8*g +: 8];
      end
    end
  end
  assign expected_byte = current_byte_received ? current_byte : current_byte_q;
  always_ff @(posedge clk) begin
    if (current_byte_received) current_byte_q <= current_byte;
    else if (next_byte_received) current_byte_q <= next_transfer_byte;
  end

  logic framing_error_seen;
  always_ff @(posedge clk) begin
    if (rst) framing_error_seen <= 1'b0;
    else if (framing_error_event) framing_error_seen <= 1'b1;
    else if (clear_framing_history) framing_error_seen <= 1'b0;
  end

  /////////////////
  // Assumptions //
  /////////////////
  // The lane map is one of the five Logical Lane Map codes outside clear.
  // Its synchronizer reads 000 from reset, while the controller is cleared.
  assume_mainband_rx_controller_lane_map_legal: assume property (
      !clear |-> lane_map inside {3'b001, 3'b010, 3'b011, 3'b100, 3'b101}
  );

  assume_mainband_rx_controller_lane_map_stable: assume property (
      !clear |-> $stable(lane_map)
  );

  assume_mainband_rx_controller_tracked_byte_index_fixed: assume property (
      $stable(tracked_byte_index)
  );

  // History is cleared in LINKINIT without traffic, so a clear never
  // coincides with an error
  if (ASYNC_CLEAR) begin : g_async
    assume_mainband_rx_controller_no_error_in_history_clear: assume property (
        clear_framing_history |-> !(lanes_valid && word_has_framing_error)
    );
  end

  ////////////////
  // Assertions //
  ////////////////
  // Each byte reaches RDI from its own lane and group, as the Logical Lane
  // Map lays them out
  assert_mainband_rx_controller_byte_from_its_lane: assert property (
      no_framing_error_seen && pl_valid |->
          pl_data[8*tracked_byte_index +: 8] == expected_byte
  );

  // Last group has one byte per Lane in use and completes the transfer. It
  // is therefore forwarded in the word that contains it, and a stored byte is
  // never used in its place. A framing error does not change that, because
  // transfers continue until the retrain starts.
  assert_mainband_rx_controller_last_group_not_stored: assert property (
      pl_valid && tracked_group_index == groups_per_transfer - 1 |->
        current_byte_received &&
            pl_data[8*tracked_byte_index +: 8] == current_byte
  );

  assert_mainband_rx_controller_valid_when_complete: assert property (
      no_framing_error_seen |->
          pl_valid == (transfer_complete && !word_has_framing_error)
  );

  assert_mainband_rx_controller_valid_only_with_data: assert property (
      pl_valid |-> word_accepted && |group_has_data && !word_has_framing_error
  );

  assert_mainband_rx_controller_no_valid_in_clear: assert property (
      clear |-> !pl_valid
  );

  assert_mainband_rx_controller_lanes_always_ready: assert property (
      lanes_ready
  );

  assert_mainband_rx_controller_framing_error_reported: assert property (
      lanes_valid && word_has_framing_error && !clear |-> framing_error_event
  );

  assert_mainband_rx_controller_framing_error_has_cause: assert property (
      framing_error_event |-> lanes_valid && word_has_framing_error
  );
  if (ASYNC_CLEAR) begin : g_hist_async
    // Clear takes effect in the same cycle
    assert_mainband_rx_controller_framing_error_history: assert property (
        valid_framing_error == (framing_error_seen && !clear_framing_history)
    );
  end else begin : g_hist_sync
    // History includes an error of the same cycle
    assert_mainband_rx_controller_framing_error_history: assert property (
        valid_framing_error == (framing_error_seen || framing_error_event)
    );
  end

  ////////////
  // Covers //
  ////////////
  // A byte received at each width and half of the link
  cover_mainband_rx_controller_x16_transfer: cover property (
      no_framing_error_seen && pl_valid && lane_map == 3'b011
  );

  cover_mainband_rx_controller_x8_lower_transfer: cover property (
      no_framing_error_seen && pl_valid && lane_map == 3'b001
  );

  cover_mainband_rx_controller_x8_upper_transfer: cover property (
      no_framing_error_seen && pl_valid && lane_map == 3'b010
  );

  cover_mainband_rx_controller_x4_lower_transfer: cover property (
      no_framing_error_seen && pl_valid && lane_map == 3'b100
  );

  cover_mainband_rx_controller_x4_upper_transfer: cover property (
      no_framing_error_seen && pl_valid && lane_map == 3'b101
  );

  cover_mainband_rx_controller_last_byte: cover property (
      no_framing_error_seen && pl_valid &&
          tracked_byte_index == BYTE_INDEX_WIDTH'(N_BYTES - 1)
  );

  cover_mainband_rx_controller_transfer_after_error: cover property (
      !no_framing_error_seen && pl_valid &&
          tracked_group_index == groups_per_transfer - 1
  );

  cover_mainband_rx_controller_back_to_back_transfers: cover property (
      pl_valid ##1 pl_valid
  );

  // RDI allows gaps within a received transfer
  cover_mainband_rx_controller_gap_in_transfer: cover property (
      no_framing_error_seen && groups_received != 0 && lanes_valid &&
          word_all_idle ##1 transfer_complete
  );

  cover_mainband_rx_controller_transfer_ends_in_word: cover property (
      no_framing_error_seen && pl_valid && !word_all_data &&
          group_has_data[GROUPS-1]
  );

  cover_mainband_rx_controller_short_burst: cover property (
      no_framing_error_seen && pl_valid && lane_vld == SER_RATIO'(16'h0F0F)
  );

  cover_mainband_rx_controller_clear_during_transfer: cover property (
      groups_received != 0 && clear ##[1:$] no_framing_error_seen && pl_valid
  );

  cover_mainband_rx_controller_error_during_transfer: cover property (
      framing_error_event && groups_received != 0
  );

  cover_mainband_rx_controller_history_cleared: cover property (
      valid_framing_error ##[1:$] !valid_framing_error ##[1:$] pl_valid
  );

endmodule

bind MainbandRxView mainband_rx_controller_fv u_fv (.tracked_byte_index(), .*);
