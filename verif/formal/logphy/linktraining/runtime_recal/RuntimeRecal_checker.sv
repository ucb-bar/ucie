// Checks the remote initiated Runtime Recalibration flow from the side that
// sends the Track pattern, over any number of flows and exits from Active

module RuntimeRecal_checker (
  input logic clk,
  input logic rst,
  input logic in_active,
  input logic recal_in_progress,
  input logic rx_valid,
  input logic [127:0] rx_data,
  input logic pattern_rx_ready,
  input logic adjust_rx_ready,
  input logic pattern_tx_valid,
  input logic pattern_tx_ready,
  input logic [127:0] pattern_tx_data,
  input logic adjust_tx_valid,
  input logic adjust_tx_ready,
  input logic [127:0] adjust_tx_data
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // ==========================================================================
  // Messages
  // ==========================================================================
  localparam logic [4:0] OP_MSG_NO_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;
  localparam logic [7:0] TRACK_REQ_CODE = 8'hD5, TRACK_RESP_CODE = 8'hDA;
  localparam logic [7:0] INIT_SUB = 8'h00, DONE_SUB = 8'h01;
  localparam logic [7:0] ADJUST_REQ_CODE = 8'hB5, ADJUST_RESP_CODE = 8'hBA;
  localparam logic [7:0] ADJUST_SUB = 8'h22;

  function automatic logic is_msg(logic [127:0] w, logic [7:0] code,
                                  logic [7:0] sub);
    return w[4:0] == OP_MSG_NO_DATA && w[21:14] == code && w[39:32] == sub;
  endfunction

  // Matches every header field except CP and DP. Only the MsgInfo bits set
  // in info_mask must be 0.
  function automatic logic sent_msg(logic [127:0] w, logic [7:0] code,
                                    logic [7:0] sub, logic [15:0] info_mask);
    return is_msg(w, code, sub) && w[13:5] == '0 && w[28:22] == '0 &&
           w[31:29] == SRCID_PHY && (w[55:40] & info_mask) == '0 &&
           w[58:56] == DSTID_REMOTE_PHY && w[61:59] == '0;
  endfunction

  logic rx_init, rx_done, rx_adjust;
  assign rx_init = rx_valid && is_msg(rx_data, TRACK_REQ_CODE, INIT_SUB);
  assign rx_done = rx_valid && is_msg(rx_data, TRACK_REQ_CODE, DONE_SUB);
  assign rx_adjust = rx_valid && is_msg(rx_data, ADJUST_REQ_CODE, ADJUST_SUB);

  logic pattern_fire, adjust_fire, tx_init_resp, tx_done_resp, tx_adjust_resp;
  assign pattern_fire = pattern_tx_valid && pattern_tx_ready;
  assign adjust_fire = adjust_tx_valid && adjust_tx_ready;
  assign tx_init_resp = pattern_fire &&
    sent_msg(pattern_tx_data, TRACK_RESP_CODE, INIT_SUB, '1);
  assign tx_done_resp = pattern_fire &&
    sent_msg(pattern_tx_data, TRACK_RESP_CODE, DONE_SUB, '1);
  // Status 00b is reserved
  assign tx_adjust_resp = adjust_fire &&
    sent_msg(adjust_tx_data, ADJUST_RESP_CODE, ADJUST_SUB, 16'hFFFC) &&
    adjust_tx_data[41:40] != 2'b00;

  // ==========================================================================
  // The flow
  // ==========================================================================
  logic active_q, left_active;
  assign left_active = active_q && !in_active;

  // An init req is taken only in ACTIVE with no flow running
  logic init_owed, tracking, finishing, done_heard, adjust_owed;
  logic idle;
  assign idle = !init_owed && !tracking && !finishing;

  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      active_q <= 1'b0;
      init_owed <= 1'b0;
      tracking <= 1'b0;
      finishing <= 1'b0;
      done_heard <= 1'b0;
      adjust_owed <= 1'b0;
    end else begin
      active_q <= in_active;
      if (tx_init_resp || left_active) init_owed <= 1'b0;
      else if (rx_init && in_active && idle) init_owed <= 1'b1;

      if (tx_done_resp || left_active) tracking <= 1'b0;
      else if (tx_init_resp) tracking <= 1'b1;

      // A flow cut by an exit from ACTIVE still gets its done resp
      if (left_active && tracking) finishing <= 1'b1;
      else if (tx_done_resp || in_active) finishing <= 1'b0;

      if (tx_done_resp) done_heard <= 1'b0;
      else if (rx_done && (tracking || finishing)) done_heard <= 1'b1;

      if (adjust_fire || left_active || done_heard || rx_done && tracking)
        adjust_owed <= 1'b0;
      else if (rx_adjust && tracking && in_active && !adjust_owed)
        adjust_owed <= 1'b1;
    end

  // ==========================================================================
  // Assume, the remote and the LTSM
  // ==========================================================================
  // Cycles since the module last answered, saturating at 2
  logic [1:0] answer_age;
  always_ff @(posedge clk or posedge rst)
    if (rst) answer_age <= 2'd2;
    else if (pattern_fire || adjust_fire) answer_age <= '0;
    else if (answer_age != 2'd2) answer_age <= answer_age + 2'd1;

  // The remote's next request follows the module's last answer, which
  // takes 64 UI to cross the sideband
  assume_rr_remote: assume property (
    rx_init || rx_done || rx_adjust |-> answer_age == 2'd2);
  // The remote asks for done only in a flow, once it has the init resp
  assume_rr_done_in_flow: assume property (rx_done |-> tracking || finishing);
  // ACTIVE comes back only through a retrain and an RDI handshake, long
  // after any done resp, so no req lands in its first cycle
  assume_rr_return: assume property (
    in_active && !active_q |-> !done_heard && !rx_done && !rx_init &&
                               !rx_adjust);

  // ==========================================================================
  // Assert, the pattern lane
  // ==========================================================================
  // Only init resp and done resp go out on it
  assert_rr_pattern_lane: assert property (
    pattern_fire |-> tx_init_resp || tx_done_resp);

  // One init resp to an init req taken in ACTIVE
  assert_rr_init_word: assert property (
    tx_init_resp |-> init_owed && in_active);
  assert_rr_init_sent: assert property (
    init_owed && in_active |-> pattern_tx_valid);

  // One done resp to a done req, in ACTIVE or after leaving it
  assert_rr_done_word: assert property (tx_done_resp |-> done_heard);
  assert_rr_done_sent: assert property (
    done_heard && !left_active |-> pattern_tx_valid);

  // ==========================================================================
  // Assert, the Track pattern
  // ==========================================================================
  // It runs from the cycle after the init resp, in ACTIVE, until a done req
  assert_rr_track_on: assert property (
    tracking && $past(tracking) && in_active && !done_heard
    |-> recal_in_progress);
  // It runs at no other time. It stops on the done req, so before the done
  // resp goes out, and one cycle after an exit from ACTIVE.
  assert_rr_track_only: assert property (
    recal_in_progress |-> $past(tracking && in_active) && !done_heard);

  // ==========================================================================
  // Assert, the adjust lane
  // ==========================================================================
  // Each tx adjust req gets a resp with a defined status
  assert_rr_adjust_word: assert property (
    adjust_fire |-> tx_adjust_resp && adjust_owed && in_active &&
                    !done_heard);
  assert_rr_adjust_sent: assert property (
    adjust_owed && in_active && !done_heard |-> adjust_tx_valid);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A whole flow, with a tx adjust exchange in it
  cover_rr_flow: cover property (tx_init_resp ##[1:$] tx_done_resp);
  cover_rr_adjust: cover property (
    tx_adjust_resp ##[1:$] tx_adjust_resp ##[1:$] tx_done_resp);
  // A done req while an adjust resp waits, which then never goes out
  cover_rr_adjust_cut: cover property (adjust_owed && rx_done);
  // ACTIVE ends a flow, and the done req is answered after it
  cover_rr_exit: cover property (
    tracking && left_active ##[1:$] tx_done_resp && !in_active);
  // Two flows in one ACTIVE
  cover_rr_twice: cover property (
    tx_done_resp ##[1:$] tx_init_resp && in_active);

endmodule

bind RuntimeRecalView RuntimeRecal_checker u_checker (.*);
