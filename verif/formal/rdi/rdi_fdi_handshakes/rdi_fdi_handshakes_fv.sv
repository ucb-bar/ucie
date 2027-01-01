// Checks the req/ack handshake modules that RDI and FDI share. rdi_controller
// checks the wake and clock handshakes of the Physical Layer.

module rdi_fdi_handshakes_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic reqt_start,
  input logic reqt_release,
  input logic reqt_done,
  input logic reqt_timed_out,
  input logic reqt_req,
  input logic reqt_ack,
  input logic [23:0] reqt_timeout,
  input logic reqn_start,
  input logic reqn_release,
  input logic reqn_done,
  input logic reqn_timed_out,
  input logic reqn_req,
  input logic reqn_ack,
  input logic resp_req,
  input logic resp_ack,
  input logic resp_ungate,
  input logic resp_clocks_ok
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  ////////////////////
  // Shared modules //
  ////////////////////
  req_ack_handshake_props #(.REQUESTER_IS_DUT(1'b1)) u_reqt_hs (
    .clk, .rst, .req(reqt_req), .ack(reqt_ack));
  req_ack_requester_props #(.HAS_TIMEOUT(1'b1)) u_reqt (
    .clk, .rst, .start(reqt_start), .release_req(reqt_release),
    .done(reqt_done), .timed_out(reqt_timed_out),
    .timeout(reqt_timeout), .req(reqt_req), .ack(reqt_ack));

  req_ack_handshake_props #(.REQUESTER_IS_DUT(1'b1)) u_reqn_hs (
    .clk, .rst, .req(reqn_req), .ack(reqn_ack));
  req_ack_requester_props #(.HAS_TIMEOUT(1'b0)) u_reqn (
    .clk, .rst, .start(reqn_start), .release_req(reqn_release),
    .done(reqn_done), .timed_out(reqn_timed_out),
    .timeout('0), .req(reqn_req), .ack(reqn_ack));

  req_ack_handshake_props #(
    .REQUESTER_IS_DUT(1'b0), .REQ_MAY_BE_TIED(1'b1)
  ) u_resp_hs (
    .clk, .rst, .req(resp_req), .ack(resp_ack));

  // Caller's clocks eventually start
  assume_handshake_responder_clocks_ok_eventually: assume property (
      s_eventually resp_clocks_ok
  );

  req_ack_responder_props u_resp (
    .clk, .rst, .req(resp_req), .ack(resp_ack), .ungate(resp_ungate),
    .clocks_ok(resp_clocks_ok));

  cover_handshake_responder_waits_for_clocks: cover property (
      resp_req && !resp_ack && !resp_clocks_ok ##1 resp_req && !resp_ack
  );

endmodule

bind RdiFdiHandshakesView rdi_fdi_handshakes_fv u_fv (.*);
