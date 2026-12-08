// Checks the per lane results the receiving side sends back in a Transmitter
// initiated D2C point test

module TxD2CResponder_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic start,
  input logic [1:0] pattern_type,
  input logic done,
  input logic [N_LANES-1:0] rx_lane_mask,
  input logic tx_valid,
  input logic tx_ready,
  input logic [127:0] tx_data,
  input logic rx_valid,
  input logic [127:0] rx_data,
  input logic rx_ready,
  input logic pr_req_valid,
  input logic pr_req_ready,
  input logic pr_req_aggregate,
  input logic pr_done,
  input logic pr_resp_valid,
  input logic pr_resp_ready,
  input logic [N_LANES-1:0] pr_resp_lanes,
  input logic pr_resp_aggregate,
  input logic pr_verdict_final
);
  default clocking @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] VALTRAIN = 2'd1;

  // ==========================================================================
  // Environment
  // ==========================================================================
  // The LTSM holds start and the pattern for the whole test
  assume_start_hold: assume property (start && !done |=> start);
  assume_pattern_hold: assume property (
    start && $past(start) |-> $stable(pattern_type));

  // The width only changes in an apply degrade step, never during a test
  assume_mask_hold: assume property (start && $past(start) |->
                                 $stable(rx_lane_mask));

  // The reader crossing host, as pattern_reader_cross proves it. The host
  // sees no LTSM reset here, as the responder is reset with the LTSM.
  PatternReaderHost_props #(.HOST_IS_DUT(1'b0), .N_LANES(N_LANES)) u_pr_host (
    .clk, .rst, .ltsm_in_reset(1'b0), .req_valid(pr_req_valid),
    .req_ready(pr_req_ready), .done(pr_done), .resp_valid(pr_resp_valid),
    .resp_ready(pr_resp_ready), .resp_lanes(pr_resp_lanes),
    .resp_aggregate(pr_resp_aggregate), .verdict_final(pr_verdict_final));

  // ==========================================================================
  // Results resp
  // ==========================================================================
  logic result_fire;
  assign result_fire = tx_valid && tx_ready && tx_data[4:0] == 5'b11011 &&
                       tx_data[21:14] == 8'h8A && tx_data[39:32] == 8'h03;

  // A Lane whose Receiver is off never saw the pattern, so it must report a
  // fail. Otherwise the remote would keep treating it as a working Lane
  // after a width degrade.
  assert_d2c_result_lanes: assert property (
    result_fire && pattern_type != VALTRAIN |->
      tx_data[64 +: N_LANES] == (pr_resp_lanes & rx_lane_mask) &&
      tx_data[127:64+N_LANES] == '0);

  // VALTRAIN only tests the Valid Lane, so every data Lane reports a pass
  assert_d2c_result_valtrain: assert property (
    result_fire && pattern_type == VALTRAIN |->
      &tx_data[64 +: N_LANES] && tx_data[127:64+N_LANES] == '0);
  // The Valid Lane result is the reader's only in VALTRAIN. Other patterns
  // never compare Valid, so it reports a pass.
  assert_d2c_result_valid: assert property (
    result_fire |-> tx_data[45] ==
      (pattern_type == VALTRAIN ? pr_resp_lanes[0] : 1'b1));
  // The cumulative result is the reader's, and the redundant Lane bits are
  // reserved on a standard package
  assert_d2c_result_cumulative: assert property (
    result_fire |-> tx_data[44] == pr_resp_aggregate &&
      tx_data[55:46] == '0 && tx_data[43:40] == '0);

  // A Lane passes at the reader but is reported failed, as its Receiver is
  // off
  cover_d2c_result_masked: cover property (
    result_fire && pattern_type != VALTRAIN &&
      |(pr_resp_lanes & ~rx_lane_mask));
  // Valid fails a VALTRAIN test
  cover_d2c_result_valid_fail: cover property (
    result_fire && pattern_type == VALTRAIN && !tx_data[45]);
  // The cumulative result is a fail
  cover_d2c_result_cumulative_fail: cover property (
    result_fire && !tx_data[44]);
endmodule

bind TxD2CResponderView TxD2CResponder_checker u_checker (.*);
