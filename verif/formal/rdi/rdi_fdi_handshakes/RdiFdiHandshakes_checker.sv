// Checks the req/ack handshake modules RDI and FDI share, and the Physical
// Layer's side of the RDI wake and clock handshakes

module RdiFdiHandshakes_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic reqt_start,
  input logic reqt_release,
  input logic reqt_done,
  input logic reqt_idle,
  input logic reqt_timed_out,
  input logic reqt_req,
  input logic reqt_ack,
  input logic reqn_start,
  input logic reqn_release,
  input logic reqn_done,
  input logic reqn_idle,
  input logic reqn_timed_out,
  input logic reqn_req,
  input logic reqn_ack,
  input logic resp_req,
  input logic resp_ack,
  input logic resp_ungate,
  input logic resp_clocks_ok,
  input logic rdi_lp_wake_req,
  input logic rdi_pl_wake_ack,
  input logic rdi_pl_clk_req,
  input logic rdi_lp_clk_ack
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // ==========================================================================
  // The shared modules
  // ==========================================================================
  ReqAckHandshake_props #(.REQUESTER_IS_DUT(1'b1)) u_reqt_hs (
    .clk, .rst, .req(reqt_req), .ack(reqt_ack));
  ReqAckRequester_props #(.TIMEOUT(HS_TIMEOUT)) u_reqt (
    .clk, .rst, .start(reqt_start), .release_req(reqt_release),
    .done(reqt_done), .idle(reqt_idle), .timed_out(reqt_timed_out),
    .req(reqt_req), .ack(reqt_ack));

  ReqAckHandshake_props #(.REQUESTER_IS_DUT(1'b1)) u_reqn_hs (
    .clk, .rst, .req(reqn_req), .ack(reqn_ack));
  ReqAckRequester_props #(.TIMEOUT(0)) u_reqn (
    .clk, .rst, .start(reqn_start), .release_req(reqn_release),
    .done(reqn_done), .idle(reqn_idle), .timed_out(reqn_timed_out),
    .req(reqn_req), .ack(reqn_ack));

  ReqAckHandshake_props #(.REQUESTER_IS_DUT(1'b0)) u_resp_hs (
    .clk, .rst, .req(resp_req), .ack(resp_ack));

  // The caller's clocks come up eventually
  assume_hsr_clocks_fair: assume property (s_eventually resp_clocks_ok);

  // The acknowledge waits for the caller's clocks, which stay requested
  // while it is up and are let go once the handshake is down
  assert_hsr_clocks: assert property (
    $rose(resp_ack) |-> $past(resp_clocks_ok));
  assert_hsr_ungate_ack: assert property (resp_ack |-> resp_ungate);
  assert_hsr_ungate_live: assert property (
    resp_req |-> s_eventually resp_ungate);
  assert_hsr_ungate_off: assert property (
    !resp_req && !resp_ack && $past(!resp_req && !resp_ack) |-> !resp_ungate);
  cover_hsr_wait_clocks: cover property (
    resp_req && !resp_ack && !resp_clocks_ok ##1 resp_req && !resp_ack);

  // ==========================================================================
  // RDI, the Physical Layer side
  // ==========================================================================
  // The Physical Layer answers lp_wake_req and drives pl_clk_req
  ReqAckHandshake_props #(.REQUESTER_IS_DUT(1'b0)) u_rdi_wake (
    .clk, .rst, .req(rdi_lp_wake_req), .ack(rdi_pl_wake_ack));
  ReqAckHandshake_props #(.REQUESTER_IS_DUT(1'b1)) u_rdi_clk (
    .clk, .rst, .req(rdi_pl_clk_req), .ack(rdi_lp_clk_ack));

  // Our Physical Layer never gates lclk, so it only stages lp_wake_req and
  // turns it around, within three cycles even right after the last drop
  assert_rdi_wake_bound: assert property (
    rdi_lp_wake_req |-> ##[0:3] rdi_pl_wake_ack);

endmodule

bind RdiFdiHandshakesView RdiFdiHandshakes_checker u_checker (.*);
