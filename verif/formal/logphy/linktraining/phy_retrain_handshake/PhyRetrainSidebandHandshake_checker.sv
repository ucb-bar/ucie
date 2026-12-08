// Checks the PHYRETRAIN retrain start handshake and how the two sides'
// retrain encodings resolve, over any number of retrains between resets

module PhyRetrainSidebandHandshake_checker (
  input logic clk,
  input logic rst,
  input logic enter,
  input logic abort,
  input logic in_retrain,
  input logic busy,
  input logic repair_needed,
  input logic repair_available,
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
  input logic done,
  input logic [2:0] local_encoding,
  input logic resolved_valid,
  input logic [2:0] resolved_encoding,
  input logic remote_req_valid,
  input logic [2:0] remote_req_encoding,
  input logic remote_resp_valid,
  input logic [2:0] remote_resp_encoding
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // ==========================================================================
  // Encodings and messages
  // ==========================================================================
  // Retrain encodings, named for the state each retrain exits to
  localparam logic [2:0] TXSELFCAL = 3'b001, SPEEDIDLE = 3'b010,
                         REPAIR = 3'b100;

  function automatic logic defined(logic [2:0] e);
    return e == TXSELFCAL || e == SPEEDIDLE || e == REPAIR;
  endfunction

  // Exit state resolution picks the more drastic of the two encodings
  function automatic logic [2:0] resolve(logic [2:0] a, logic [2:0] b);
    if (a == SPEEDIDLE || b == SPEEDIDLE) return SPEEDIDLE;
    if (a == REPAIR || b == REPAIR) return REPAIR;
    return TXSELFCAL;
  endfunction

  // The local encoding the Runtime Link Test Status register calls for
  logic [2:0] local_spec;
  assign local_spec = !busy || !repair_needed ? TXSELFCAL :
                      repair_available ? REPAIR : SPEEDIDLE;

  localparam logic [4:0] OP_MSG_NO_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;
  localparam logic [7:0] START_REQ_CODE = 8'hC5, START_RESP_CODE = 8'hCA;
  localparam logic [7:0] START_SUB = 8'h01;

  function automatic logic is_msg(logic [127:0] w, logic [7:0] code);
    return w[4:0] == OP_MSG_NO_DATA && w[21:14] == code &&
           w[39:32] == START_SUB;
  endfunction

  // Matches every header field except CP and DP, with retrain encoding e
  function automatic logic sent_msg(logic [127:0] w, logic [7:0] code,
                                    logic [2:0] e);
    return is_msg(w, code) && w[13:5] == '0 && w[28:22] == '0 &&
           w[31:29] == SRCID_PHY && w[55:40] == {13'b0, e} &&
           w[58:56] == DSTID_REMOTE_PHY && w[61:59] == '0;
  endfunction

  logic rx_req, rx_resp, req_fire, resp_fire;
  assign rx_req = rx_valid && in_retrain && is_msg(rx_data, START_REQ_CODE);
  assign rx_resp = rx_valid && in_retrain && is_msg(rx_data, START_RESP_CODE);
  assign req_fire = req_tx_valid && req_tx_ready;
  assign resp_fire = resp_tx_valid && resp_tx_ready;

  // ==========================================================================
  // Progress of the current retrain
  // ==========================================================================
  logic req_sent, resp_got, req_heard, resp_sent, aborted;
  logic [2:0] resp_got_enc, req_heard_enc;
  logic [1:0] heard_age;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      req_sent <= 1'b0;
      resp_got <= 1'b0;
      req_heard <= 1'b0;
      resp_sent <= 1'b0;
      resp_got_enc <= '0;
      req_heard_enc <= '0;
      heard_age <= '0;
      aborted <= 1'b0;
    end else if (!in_retrain) begin
      req_sent <= 1'b0;
      resp_got <= 1'b0;
      req_heard <= 1'b0;
      resp_sent <= 1'b0;
      heard_age <= '0;
    end else begin
      if (req_fire) req_sent <= 1'b1;
      if (resp_fire) resp_sent <= 1'b1;
      if (rx_resp && req_sent && !resp_got) begin
        resp_got <= 1'b1;
        resp_got_enc <= rx_data[42:40];
      end
      if (rx_req && !req_heard) begin
        req_heard <= 1'b1;
        req_heard_enc <= rx_data[42:40];
      end
      if (req_heard && heard_age != 2'd2) heard_age <= heard_age + 2'd1;
      if (abort) aborted <= 1'b1;
    end

  // What the module must answer with
  logic [2:0] answer;
  assign answer = resolve(local_spec, req_heard_enc);

  // ==========================================================================
  // Assume, the LTSM
  // ==========================================================================
  // The LTSM holds our encoding from PHYRETRAIN entry, whatever software
  // writes, as link_training_sm proves (`assert_lt_retrain_enc_held`). Holding
  // the fields it comes from gives the module the same.
  assume_prt_regs_hold: assume property (
    in_retrain && !$rose(in_retrain) |->
    $stable({busy, repair_needed, repair_available}));
  // After an abort the LTSM goes through RESET, which resets the module
  assume_prt_no_reentry: assume property (aborted |-> !enter);

  // ==========================================================================
  // Assert, the requester
  // ==========================================================================
  // The local encoding follows the Runtime Link Test Status register
  assert_prt_local: assert property (local_encoding == local_spec);

  // One retrain start req per retrain, with the local encoding
  assert_prt_req_word: assert property (
    req_fire |-> sent_msg(req_tx_data, START_REQ_CODE, local_spec));
  assert_prt_req_once: assert property (req_fire |-> !req_sent);
  assert_prt_req_sent: assert property (
    in_retrain && !req_sent |-> req_tx_valid);

  // Only a resp after the req counts, and its encoding is passed on
  assert_prt_resp_got: assert property (
    in_retrain |-> remote_resp_valid == resp_got &&
                   (!resp_got || remote_resp_encoding == resp_got_enc));
  assert_prt_req_takes: assert property (
    req_rx_ready == (rx_resp && req_sent && !resp_got));

  // ==========================================================================
  // Assert, the responder
  // ==========================================================================
  // The first retrain start req is heard, with its encoding
  assert_prt_req_heard: assert property (
    in_retrain |-> remote_req_valid == req_heard &&
                   (!req_heard || remote_req_encoding == req_heard_enc));
  assert_prt_resp_takes: assert property (
    resp_rx_ready == (rx_req && !req_heard));

  // The answer resolves both encodings, and a reserved remote encoding
  // still gets a defined answer
  assert_prt_resolved: assert property (
    resolved_valid && in_retrain |->
    (defined(req_heard_enc) ? resolved_encoding == answer
                            : defined(resolved_encoding)));

  // One retrain start resp, only to a req, with the resolved encoding
  assert_prt_resp_word: assert property (
    resp_fire |-> req_heard && !resp_sent && (defined(req_heard_enc)
      ? sent_msg(resp_tx_data, START_RESP_CODE, answer)
      : sent_msg(resp_tx_data, START_RESP_CODE, resp_tx_data[42:40]) &&
        defined(resp_tx_data[42:40])));
  assert_prt_resp_once: assert property (resp_fire |-> !resp_sent);
  // The resp is offered once the resolution has had a cycle to settle
  assert_prt_resp_sent: assert property (
    in_retrain && heard_age == 2'd2 && !resp_sent |-> resp_tx_valid);

  // ==========================================================================
  // Assert, exit
  // ==========================================================================
  // The module exits only once our resp has gone out and the remote's has
  // come in
  assert_prt_done_only: assert property (
    done && in_retrain |-> resp_got && resp_sent);
  assert_prt_done_exit: assert property (
    in_retrain && resp_got && resp_sent |-> done);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A retrain ends in each exit state
  cover_prt_txselfcal: cover property (
    done && in_retrain && resolved_encoding == TXSELFCAL);
  cover_prt_speedidle: cover property (
    done && in_retrain && resolved_encoding == SPEEDIDLE &&
    local_spec == REPAIR);
  cover_prt_repair: cover property (
    done && in_retrain && resolved_encoding == REPAIR &&
    local_spec == TXSELFCAL);
  // A second retrain completes without a reset in between
  cover_prt_again: cover property (
    done && in_retrain ##[1:$] done && in_retrain);
  // The remote's req comes before the module's own goes out
  cover_prt_req_late: cover property (req_heard && !req_sent ##[1:$] done);
  // A reserved encoding from the remote is answered
  cover_prt_reserved: cover property (
    resp_fire && !defined(req_heard_enc));
  // The timer ends a retrain part way
  cover_prt_abort: cover property (in_retrain && req_sent && abort);

endmodule

bind PhyRetrainView PhyRetrainSidebandHandshake_checker u_checker (.*);
