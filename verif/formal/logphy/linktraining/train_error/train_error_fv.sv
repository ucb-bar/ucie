// Checks both sides of the TRAINERROR entry handshake. An Entry req that
// arrives while `wake_up` is high is accepted at once and moves the LTSM to
// TRAINERROR. The 8 ms timer is in the LTSM and left out, because send_req may
// be deasserted in any cycle.

module train_error_fv (
  input logic clk,
  input logic rst,
  input logic send_req,
  input logic wake_up,
  input logic send_resp,
  input logic rx_valid,
  input logic [127:0] rx_data,
  input logic req_rx_ready,
  input logic resp_rx_ready,
  input logic req_tx_valid,
  input logic req_tx_ready,
  input logic [127:0] req_tx_data,
  input logic resp_tx_valid,
  input logic resp_tx_ready,
  input logic [127:0] resp_tx_data,
  input logic req_sent,
  input logic req_done,
  input logic remote_requesting,
  input logic resp_done
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  //////////////
  // Messages //
  //////////////
  localparam logic [4:0] OPCODE_MSG_WITHOUT_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;
  localparam logic [7:0] ENTRY_REQ_CODE = 8'hE5, ENTRY_RESP_CODE = 8'hEA;
  localparam logic [7:0] ENTRY_SUBCODE = 8'h00;

  function automatic logic is_msg(logic [127:0] packet_bits, logic [7:0] code);
    return packet_bits[4:0] == OPCODE_MSG_WITHOUT_DATA &&
        packet_bits[21:14] == code &&
           packet_bits[39:32] == ENTRY_SUBCODE;
  endfunction

  // Matches every header field except CP and DP, which the link node fills in
  function automatic logic sent_msg(
      logic [127:0] packet_bits, logic [7:0] code);
    return is_msg(packet_bits, code) && packet_bits[13:5] == '0 &&
        packet_bits[28:22] == '0 &&
           packet_bits[31:29] == SRCID_PHY && packet_bits[55:40] == '0 &&
           packet_bits[58:56] == DSTID_REMOTE_PHY && packet_bits[61:59] == '0;
  endfunction

  logic rx_entry_req, rx_entry_resp;
  assign rx_entry_req = rx_valid && is_msg(rx_data, ENTRY_REQ_CODE);
  assign rx_entry_resp = rx_valid && is_msg(rx_data, ENTRY_RESP_CODE);

  logic req_accepted, resp_accepted;
  assign req_accepted = req_tx_valid && req_tx_ready;
  assign resp_accepted = resp_tx_valid && resp_tx_ready;

  ///////////////
  // Requester //
  ///////////////
  logic req_accepted_seen, resp_received;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      req_accepted_seen <= 1'b0;
      resp_received <= 1'b0;
    end else begin
      if (req_accepted) req_accepted_seen <= 1'b1;
      if (req_accepted_seen && rx_entry_resp) resp_received <= 1'b1;
    end
  end

  assert_train_error_req_well_formed: assert property (
      req_accepted |-> sent_msg(req_tx_data, ENTRY_REQ_CODE)
  );

  assert_train_error_req_sent_once: assert property (
      req_accepted |-> !req_accepted_seen
  );

  assert_train_error_req_only_when_asked: assert property (
      req_tx_valid |-> send_req
  );

  // Req is offered for as long as the LTSM requests it
  assert_train_error_req_offered_while_asked: assert property (
      send_req && !req_accepted_seen |-> req_tx_valid
  );

  // LTSM times its wait for the response from req_sent, so req_sent must
  // state when the req was sent, not when it was requested
  assert_train_error_req_sent_flag: assert property (
      req_sent == req_accepted_seen
  );

  // Done means that the local req was sent and its response received
  assert_train_error_done_after_resp_to_req: assert property (
      req_done == (req_accepted_seen && resp_received)
  );

  assert_train_error_resp_claimed: assert property (
      req_accepted_seen && !resp_received && rx_entry_resp |-> req_rx_ready
  );

  assert_train_error_only_resp_claimed: assert property (
      req_rx_ready |-> rx_entry_resp && req_accepted_seen && !resp_received
  );

  ///////////////
  // Responder //
  ///////////////
  logic remote_req_seen, resp_sent;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      remote_req_seen <= 1'b0;
      resp_sent <= 1'b0;
    end else begin
      if (wake_up && rx_entry_req) remote_req_seen <= 1'b1;
      if (resp_accepted) resp_sent <= 1'b1;
    end
  end

  assert_train_error_remote_req_flag: assert property (
      remote_requesting == remote_req_seen
  );

  assert_train_error_remote_req_claimed: assert property (
      wake_up && !remote_req_seen && rx_entry_req |-> resp_rx_ready
  );

  assert_train_error_only_remote_req_claimed: assert property (
      resp_rx_ready |-> rx_entry_req && wake_up && !remote_req_seen
  );

  // One Entry resp is sent, only after a req and only when the LTSM allows it
  assert_train_error_resp_well_formed: assert property (
      resp_accepted |-> sent_msg(resp_tx_data, ENTRY_RESP_CODE)
  );

  assert_train_error_resp_sent_once: assert property (
      resp_accepted |-> !resp_sent
  );

  assert_train_error_resp_only_when_allowed: assert property (
      resp_tx_valid |-> send_resp && remote_req_seen
  );

  assert_train_error_resp_offered_while_allowed: assert property (
      send_resp && remote_req_seen && !resp_sent |-> resp_tx_valid
  );

  assert_train_error_resp_done_flag: assert property (resp_done == resp_sent);

  ////////////
  // Covers //
  ////////////
  // Each side completes alone, and both complete in one trace, in which both
  // dies send a req and each answers the other
  cover_train_error_requester_done: cover property (req_done);

  cover_train_error_responder_done: cover property (resp_done);

  cover_train_error_both_sides_cross: cover property (req_done && resp_done);

  // Reset interrupts a handshake, and the next one completes
  cover_train_error_done_after_reset_mid_handshake: cover property (
      disable iff (1'b0) req_accepted_seen && !req_done ##1 rst ##[1:$] req_done
  );

  // LTSM withdraws its request before the req is sent
  cover_train_error_ltsm_gives_up_before_send: cover property (
      send_req && !req_tx_ready ##1 !send_req ##1 !req_accepted_seen
  );

  // Response that arrives before the local req was sent has no effect
  cover_train_error_early_resp_ignored: cover property (
      rx_entry_resp && !req_accepted_seen
          ##[1:$] req_accepted_seen && !resp_received
  );

endmodule

bind TrainErrorView train_error_fv u_fv (.*);
