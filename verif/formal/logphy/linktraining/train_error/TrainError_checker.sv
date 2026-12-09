// Checks both sides of the TRAINERROR entry handshake. The 8 ms timer lives
// in the LTSM and is left out, since send_req may drop on any cycle.

module TrainError_checker (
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
  input logic req_done,
  input logic remote_requesting,
  input logic resp_done
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // ==========================================================================
  // Messages
  // ==========================================================================
  localparam logic [4:0] OP_MSG_NO_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;
  localparam logic [7:0] ENTRY_REQ_CODE = 8'hE5, ENTRY_RESP_CODE = 8'hEA;
  localparam logic [7:0] ENTRY_SUB = 8'h00;

  function automatic logic is_msg(logic [127:0] w, logic [7:0] code);
    return w[4:0] == OP_MSG_NO_DATA && w[21:14] == code &&
           w[39:32] == ENTRY_SUB;
  endfunction

  // Matches every header field except CP and DP, which the link node fills
  // in
  function automatic logic sent_msg(logic [127:0] w, logic [7:0] code);
    return is_msg(w, code) && w[13:5] == '0 && w[28:22] == '0 &&
           w[31:29] == SRCID_PHY && w[55:40] == '0 &&
           w[58:56] == DSTID_REMOTE_PHY && w[61:59] == '0;
  endfunction

  logic rx_entry_req, rx_entry_resp;
  assign rx_entry_req = rx_valid && is_msg(rx_data, ENTRY_REQ_CODE);
  assign rx_entry_resp = rx_valid && is_msg(rx_data, ENTRY_RESP_CODE);

  logic req_fire, resp_fire;
  assign req_fire = req_tx_valid && req_tx_ready;
  assign resp_fire = resp_tx_valid && resp_tx_ready;

  // ==========================================================================
  // Requester
  // ==========================================================================
  logic req_sent, resp_seen;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      req_sent <= 1'b0;
      resp_seen <= 1'b0;
    end else begin
      if (req_fire) req_sent <= 1'b1;
      if (req_sent && rx_entry_resp) resp_seen <= 1'b1;
    end

  // Only the Entry req goes out, once, and only while the LTSM asks
  assert_te_req_word: assert property (
    req_fire |-> sent_msg(req_tx_data, ENTRY_REQ_CODE));
  assert_te_req_once: assert property (req_fire |-> !req_sent);
  assert_te_req_asked: assert property (req_tx_valid |-> send_req);
  // It is offered for as long as the LTSM asks
  assert_te_req_offered: assert property (
    send_req && !req_sent |-> req_tx_valid);

  // Done means our request went out and its response came back
  assert_te_req_done: assert property (req_done == (req_sent && resp_seen));
  assert_te_resp_taken: assert property (
    req_sent && !resp_seen && rx_entry_resp |-> req_rx_ready);
  // Nothing else is taken
  assert_te_req_takes: assert property (
    req_rx_ready |-> rx_entry_resp && req_sent && !resp_seen);

  // ==========================================================================
  // Responder
  // ==========================================================================
  logic remote_seen, resp_sent;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      remote_seen <= 1'b0;
      resp_sent <= 1'b0;
    end else begin
      if (wake_up && rx_entry_req) remote_seen <= 1'b1;
      if (resp_fire) resp_sent <= 1'b1;
    end

  // An Entry req that arrives while awake is what sends the LTSM to
  // TRAINERROR, and it is taken at once
  assert_te_remote: assert property (remote_requesting == remote_seen);
  assert_te_req_taken: assert property (
    wake_up && !remote_seen && rx_entry_req |-> resp_rx_ready);
  assert_te_resp_takes: assert property (
    resp_rx_ready |-> rx_entry_req && wake_up && !remote_seen);

  // One Entry resp goes out, only after a request and only when the LTSM
  // allows it
  assert_te_resp_word: assert property (
    resp_fire |-> sent_msg(resp_tx_data, ENTRY_RESP_CODE));
  assert_te_resp_once: assert property (resp_fire |-> !resp_sent);
  assert_te_resp_asked: assert property (
    resp_tx_valid |-> send_resp && remote_seen);
  assert_te_resp_offered: assert property (
    send_resp && remote_seen && !resp_sent |-> resp_tx_valid);
  assert_te_resp_done: assert property (resp_done == resp_sent);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // Each side completes
  cover_te_req_done: cover property (req_done);
  cover_te_resp_done: cover property (resp_done);
  // Both sides ask at once, and each answers the other
  cover_te_cross: cover property (req_done && resp_done);
  // The LTSM gives up before the request goes out
  cover_te_abandon: cover property (
    send_req && !req_tx_ready ##1 !send_req ##1 !req_sent);
  // A response that comes before the request is ignored
  cover_te_early_resp: cover property (
    rx_entry_resp && !req_sent ##[1:$] req_sent && !resp_seen);

endmodule

bind TrainErrorView TrainError_checker u_checker (.*);
