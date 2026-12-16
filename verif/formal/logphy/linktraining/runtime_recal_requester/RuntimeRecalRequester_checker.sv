// Checks the Runtime Recalibration flow our Receiver starts, from software's
// start to the remote's done resp, over any number of flows and exits from
// Active. The 8 ms adjust timeout is TIMEOUT cycles here.

module RuntimeRecalRequester_checker #(
  parameter int TIMEOUT = 6
) (
  input logic clk,
  input logic rst,
  input logic in_active,
  input logic tarr,
  input logic sw_enable,
  input logic sw_start,
  input logic sw_adjust_valid,
  input logic [8:0] sw_adjust_bits,
  input logic sw_finish,
  input logic st_busy,
  input logic st_tracking,
  input logic st_adjust_pending,
  input logic [1:0] st_last_status,
  input logic st_timed_out,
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
  localparam logic [1:0] STALL = 2'b11;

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

  logic rx_init_resp, rx_done_resp, rx_adj_resp;
  logic [1:0] rx_status;
  assign rx_init_resp = rx_valid && is_msg(rx_data, TRACK_RESP_CODE, INIT_SUB);
  assign rx_done_resp = rx_valid && is_msg(rx_data, TRACK_RESP_CODE, DONE_SUB);
  assign rx_adj_resp =
    rx_valid && is_msg(rx_data, ADJUST_RESP_CODE, ADJUST_SUB);
  assign rx_status = rx_data[41:40];

  logic pattern_fire, adjust_fire, tx_init_req, tx_done_req, tx_adj_req;
  assign pattern_fire = pattern_tx_valid && pattern_tx_ready;
  assign adjust_fire = adjust_tx_valid && adjust_tx_ready;
  assign tx_init_req = pattern_fire &&
    sent_msg(pattern_tx_data, TRACK_REQ_CODE, INIT_SUB, '1);
  assign tx_done_req = pattern_fire &&
    sent_msg(pattern_tx_data, TRACK_REQ_CODE, DONE_SUB, '1);
  // MsgInfo[15:9] is reserved
  assign tx_adj_req = adjust_fire &&
    sent_msg(adjust_tx_data, ADJUST_REQ_CODE, ADJUST_SUB, 16'hFE00);

  // ==========================================================================
  // The flow, as the spec runs it
  // ==========================================================================
  logic active_q, left_active, entered_active;
  assign left_active = active_q && !in_active;
  assign entered_active = !active_q && in_active;

  // start_owed means software asked and the init req has not gone out yet.
  // init_out means the init req went out and its resp has not come. tracking
  // means the remote is sending the pattern. done_owed means the flow must
  // finish and the done req has not gone out. done_out means it went out and
  // its resp has not come.
  logic start_owed, init_out, tracking, done_owed, done_out;
  // adj_owed means software asked for an adjust req not yet sent, adj_out that
  // one is out with no final resp, and adj_flight that the remote may still
  // answer one
  logic adj_owed, adj_out, adj_flight;
  logic [8:0] adj_bits;
  logic [7:0] adj_age;
  logic idle;
  assign idle = !start_owed && !init_out && !tracking && !done_owed &&
                !done_out;

  // Software works through the status. It starts a flow when none is busy,
  // and asks for an adjust req or a finish while tracking.
  logic sw_go, sw_adj, sw_fin;
  assign sw_go = sw_start && sw_enable && in_active && !st_busy;
  assign sw_adj = sw_adjust_valid && st_tracking && !st_adjust_pending &&
                  !sw_finish && !left_active;
  assign sw_fin = sw_finish && st_tracking;

  // The flow must finish on a final adjust resp, an adjust timeout, an exit
  // from ACTIVE or software's finish
  logic final_resp, timed_out, must_finish;
  assign final_resp = adj_out && rx_adj_resp && rx_status != STALL;
  assign timed_out = adj_out && adj_age == 8'(TIMEOUT) && !rx_adj_resp;
  assign must_finish = tracking && !done_owed &&
    (final_resp || timed_out || left_active || sw_fin);

  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      active_q <= 1'b0;
      start_owed <= 1'b0;
      init_out <= 1'b0;
      tracking <= 1'b0;
      done_owed <= 1'b0;
      done_out <= 1'b0;
      adj_owed <= 1'b0;
      adj_out <= 1'b0;
      adj_flight <= 1'b0;
      adj_bits <= '0;
      adj_age <= '0;
    end else if (entered_active) begin
      // A flow does not outlive a retrain on either side
      active_q <= 1'b1;
      start_owed <= sw_go;
      init_out <= 1'b0;
      tracking <= 1'b0;
      done_owed <= 1'b0;
      done_out <= 1'b0;
      adj_owed <= 1'b0;
      adj_out <= 1'b0;
      adj_flight <= 1'b0;
    end else begin
      active_q <= in_active;

      if (tx_init_req || left_active) start_owed <= 1'b0;
      else if (sw_go && idle) start_owed <= 1'b1;

      // An init req out when ACTIVE ends still gets a done req, as the
      // remote may have started the pattern
      if (rx_init_resp || left_active) init_out <= 1'b0;
      else if (tx_init_req) init_out <= 1'b1;

      if (tx_done_req) tracking <= 1'b0;
      else if (rx_init_resp && init_out ||
               left_active && init_out) tracking <= 1'b1;

      if (tx_done_req) done_owed <= 1'b0;
      else if (must_finish || left_active && init_out) done_owed <= 1'b1;

      if (rx_done_resp) done_out <= 1'b0;
      else if (tx_done_req) done_out <= 1'b1;

      if (adjust_fire || done_owed || must_finish || !tracking)
        adj_owed <= 1'b0;
      else if (sw_adj && tarr && in_active && !adj_owed && !adj_out) begin
        adj_owed <= 1'b1;
        adj_bits <= sw_adjust_bits;
      end

      if (tx_adj_req) adj_out <= 1'b1;
      else if (final_resp || must_finish || done_owed) adj_out <= 1'b0;

      if (tx_adj_req) adj_flight <= 1'b1;
      else if (rx_adj_resp && rx_status != STALL || rx_done_resp)
        adj_flight <= 1'b0;

      if (tx_adj_req || adj_out && rx_adj_resp) adj_age <= '0;
      else if (adj_out && adj_age != 8'hFF) adj_age <= adj_age + 8'd1;
    end

  // ==========================================================================
  // Assume, the remote
  // ==========================================================================
  // It answers only what we sent, in order. An adjust resp may trail our
  // decision to finish, but none follows its done resp.
  assume_rq_remote_init: assume property (rx_init_resp |-> init_out);
  assume_rq_remote_done: assume property (rx_done_resp |-> done_out);
  assume_rq_remote_adjust: assume property (rx_adj_resp |-> adj_flight);
  // ACTIVE comes back only through a retrain, long after any resp
  assume_rq_return: assume property (
    entered_active |-> !rx_init_resp && !rx_done_resp && !rx_adj_resp);

  // ==========================================================================
  // Assert, starting
  // ==========================================================================
  // Only init req and done req go out on the pattern lane
  assert_rq_pattern_lane: assert property (
    pattern_fire |-> tx_init_req || tx_done_req);
  // The init req goes out only once software starts an enabled flow in
  // ACTIVE, with none running
  assert_rq_init_req: assert property (
    tx_init_req |-> start_owed && in_active);
  assert_rq_init_sent: assert property (
    start_owed && $past(start_owed) && in_active |-> pattern_tx_valid);
  // Its resp is taken
  assert_rq_init_taken: assert property (
    rx_init_resp && init_out && in_active |-> pattern_rx_ready);

  // ==========================================================================
  // Assert, adjusting
  // ==========================================================================
  // An adjust req goes out only with TARR, in the pattern, as software asked,
  // one at a time and never once the flow is finishing
  assert_rq_adjust_req: assert property (
    adjust_fire |-> tx_adj_req && tracking && in_active && adj_owed &&
                    !adj_out && !done_owed &&
                    adjust_tx_data[48:40] == adj_bits);
  // An adjust req not yet out is dropped once the flow must finish
  assert_rq_adjust_sent: assert property (
    adj_owed && $past(adj_owed) && in_active && !must_finish |->
      adjust_tx_valid);
  // Every adjust resp is taken, after the decision to finish too
  assert_rq_adjust_taken: assert property (
    rx_adj_resp |-> adjust_rx_ready);

  // ==========================================================================
  // Assert, finishing
  // ==========================================================================
  // The done req goes out only once the flow must finish, and then it does
  assert_rq_done_req: assert property (tx_done_req |-> done_owed);
  assert_rq_done_sent: assert property (
    done_owed && $past(done_owed) && !entered_active |-> pattern_tx_valid);
  // Its resp is taken, and ends the flow
  assert_rq_done_taken: assert property (
    rx_done_resp && done_out |-> pattern_rx_ready);

  // ==========================================================================
  // Assert, status
  // ==========================================================================
  // Busy through a flow, and idle soon after it ends
  assert_rq_st_busy: assert property (
    (!idle |-> st_busy) and (idle && $past(idle) |-> !st_busy));
  // Tracking only while the remote sends the pattern and the flow is not
  // finishing, and soon after the init resp
  assert_rq_st_tracking: assert property (
    (st_tracking |-> tracking && !done_owed) and
    ($past(tracking && !done_owed) && tracking && !done_owed |->
       st_tracking));
  assert_rq_st_adjust: assert property (
    (adj_out |-> st_adjust_pending) and
    (st_adjust_pending |-> adj_owed || adj_out));
  assert_rq_st_last: assert property (
    adj_out && rx_adj_resp |=> st_last_status == $past(rx_status));
  assert_rq_st_timeout: assert property (
    timed_out && !done_owed |=> st_timed_out);

  // ==========================================================================
  // Cover
  // ==========================================================================
  cover_rq_flow: cover property (tx_init_req ##[1:$] tx_done_req ##[1:$]
                                 rx_done_resp);
  cover_rq_stall: cover property (
    adj_out && rx_adj_resp && rx_status == STALL ##[1:$] final_resp);
  cover_rq_timeout: cover property (timed_out ##[1:$] tx_done_req);
  cover_rq_late_resp: cover property (done_owed && rx_adj_resp);
  cover_rq_exit: cover property (
    tracking && left_active ##[1:$] tx_done_req && !in_active);
  cover_rq_twice: cover property (
    rx_done_resp ##[1:$] tx_init_req && in_active);

endmodule

bind RuntimeRecalRequesterView RuntimeRecalRequester_checker
  #(.TIMEOUT(6)) u_checker (.*);
