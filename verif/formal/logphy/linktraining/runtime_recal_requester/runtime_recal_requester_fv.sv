// Checks the Runtime Recalibration flow that the local Receiver starts, from
// the software start to the remote done resp, over any number of flows and
// exits from Active, with any software timeout, changed at any time

module runtime_recal_requester_fv (
  input logic clk,
  input logic rst,
  input logic in_active,
  input logic tarr,
  input logic sw_enable,
  input logic sw_start,
  input logic sw_adjust_valid,
  input logic [8:0] sw_adjust_bits,
  input logic sw_finish,
  input logic [23:0] sw_timeout,
  input logic [2:0] tx_count_taken,
  input logic [2:0] tx_count_left,
  input logic st_busy,
  input logic st_tracking,
  input logic st_adjust_pending,
  input logic [1:0] st_last_status,
  input logic st_timed_out,
  input logic pattern_timed_out,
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

  //////////////
  // Messages //
  //////////////
  localparam logic [4:0] OPCODE_MSG_WITHOUT_DATA = 5'b10010;
  localparam logic [2:0] SRCID_PHY = 3'b010;
  localparam logic [2:0] DSTID_REMOTE_PHY = 3'b110;
  localparam logic [7:0] TRACK_REQ_CODE = 8'hD5, TRACK_RESP_CODE = 8'hDA;
  localparam logic [7:0] INIT_SUBCODE = 8'h00, DONE_SUBCODE = 8'h01;
  localparam logic [7:0] ADJUST_REQ_CODE = 8'hB5, ADJUST_RESP_CODE = 8'hBA;
  localparam logic [7:0] ADJUST_SUBCODE = 8'h22;
  localparam logic [1:0] STATUS_STALL = 2'b11;

  function automatic logic is_msg(
      logic [127:0] packet_bits, logic [7:0] code, logic [7:0] msg_subcode);
    return packet_bits[4:0] == OPCODE_MSG_WITHOUT_DATA &&
        packet_bits[21:14] == code && packet_bits[39:32] == msg_subcode;
  endfunction

  // Matches every header field except CP and DP. Only the MsgInfo bits set in
  // info_mask must be 0.
  function automatic logic sent_msg(
      logic [127:0] packet_bits, logic [7:0] code, logic [7:0] msg_subcode,
      logic [15:0] info_mask);
    return is_msg(packet_bits, code, msg_subcode) && packet_bits[13:5] == '0 &&
        packet_bits[28:22] == '0 &&
           packet_bits[31:29] == SRCID_PHY &&
               (packet_bits[55:40] & info_mask) == '0 &&
           packet_bits[58:56] == DSTID_REMOTE_PHY && packet_bits[61:59] == '0;
  endfunction

  logic rx_init_resp, rx_done_resp, rx_adjust_resp;
  logic [1:0] rx_adjust_status;
  assign rx_init_resp = rx_valid &&
      is_msg(rx_data, TRACK_RESP_CODE, INIT_SUBCODE);
  assign rx_done_resp = rx_valid &&
      is_msg(rx_data, TRACK_RESP_CODE, DONE_SUBCODE);
  assign rx_adjust_resp =
    rx_valid && is_msg(rx_data, ADJUST_RESP_CODE, ADJUST_SUBCODE);
  assign rx_adjust_status = rx_data[41:40];

  // LTSM is offered no resp with the undefined status
  assume_runtime_recal_requester_status_defined: assume property (
      rx_adjust_resp |-> rx_adjust_status != 2'b00
  );

  logic pattern_accepted, adjust_accepted, tx_init_req, tx_done_req,
      tx_adjust_req;
  assign pattern_accepted = pattern_tx_valid && pattern_tx_ready;
  assign adjust_accepted = adjust_tx_valid && adjust_tx_ready;
  assign tx_init_req = pattern_accepted &&
    sent_msg(pattern_tx_data, TRACK_REQ_CODE, INIT_SUBCODE, '1);
  assign tx_done_req = pattern_accepted &&
    sent_msg(pattern_tx_data, TRACK_REQ_CODE, DONE_SUBCODE, '1);

  // MsgInfo[15:9] is reserved
  assign tx_adjust_req = adjust_accepted &&
    sent_msg(adjust_tx_data, ADJUST_REQ_CODE, ADJUST_SUBCODE, 16'hFE00);

  ////////////////
  // Flow model //
  ////////////////
  logic in_active_q, active_exited, active_entered;
  assign active_exited = in_active_q && !in_active;
  assign active_entered = !in_active_q && in_active;

  // Steps of the flow, each with its own flag:
  // - `init_req_pending`, software has started a flow and the init req has not
  //   been sent
  // - `init_resp_pending`, the init req was sent and its resp has not arrived
  // - `tracking`, the remote die sends the pattern
  // - `done_req_pending`, the flow must finish and the done req has not been
  //   sent
  // - `done_resp_pending`, the done req was sent and its resp has not arrived
  logic init_req_pending, init_resp_pending, tracking, done_req_pending,
      done_resp_pending;

  // High while the init resp may still arrive, also after the LTSM has left
  // ACTIVE
  logic init_resp_possible;

  // Steps of an adjust:
  // - `adjust_req_pending`, software has requested an adjust req that has not
  //   been sent
  // - `adjust_resp_pending`, a req was sent and has no final resp
  // - `adjust_resp_possible`, the remote die may still answer a req
  logic adjust_req_pending, adjust_resp_pending, adjust_resp_possible;
  logic [8:0] adjust_bits;
  logic [23:0] cycles_since_adjust_req;

  // Time of the remote die starts when the last bit of a req has left the
  // local die
  logic req_in_transit, adjust_in_transit;
  sideband_tx_way_model u_req_way (
    .clk, .rst, .gives(pattern_accepted), .taken(tx_count_taken),
    .left(tx_count_left), .word_pending(req_in_transit));
  sideband_tx_way_model u_adj_way (
    .clk, .rst, .gives(adjust_accepted), .taken(tx_count_taken),
    .left(tx_count_left), .word_pending(adjust_in_transit));

  // Cycles since the last init req or done req was sent
  logic [23:0] cycles_since_req;
  always_ff @(posedge clk) begin
    if (rst || pattern_accepted || req_in_transit) cycles_since_req <= '0;
    else if (cycles_since_req != '1) begin
      cycles_since_req <= cycles_since_req + 24'd1;
    end
  end
  logic flow_idle;
  assign flow_idle = !init_req_pending && !init_resp_pending && !tracking &&
      !done_req_pending &&
                     !done_resp_pending;

  // Software acts on the status. It starts a flow when none is busy, and
  // requests an adjust or a finish while tracking.
  logic sw_start_accepted, sw_adjust_accepted, sw_finish_accepted;
  assign sw_start_accepted = sw_start && sw_enable && in_active && !st_busy;
  assign sw_adjust_accepted = sw_adjust_valid && st_tracking &&
      !st_adjust_pending &&
                              !sw_finish && !active_exited;
  assign sw_finish_accepted = sw_finish && st_tracking;

  // Flow must finish on a final adjust resp, an adjust timeout, an exit
  // from ACTIVE or a software finish
  logic final_adjust_resp, adjust_timed_out, must_finish;
  assign final_adjust_resp = adjust_resp_pending && rx_adjust_resp &&
      rx_adjust_status != STATUS_STALL;
  assign adjust_timed_out = adjust_resp_pending && sw_timeout != '0 &&
    cycles_since_adjust_req >= sw_timeout && !rx_adjust_resp;
  assign must_finish = tracking && !done_req_pending &&
    (final_adjust_resp || adjust_timed_out || active_exited ||
        sw_finish_accepted);

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      in_active_q <= 1'b0;
      init_req_pending <= 1'b0;
      init_resp_pending <= 1'b0;
      init_resp_possible <= 1'b0;
      tracking <= 1'b0;
      done_req_pending <= 1'b0;
      done_resp_pending <= 1'b0;
      adjust_req_pending <= 1'b0;
      adjust_resp_pending <= 1'b0;
      adjust_resp_possible <= 1'b0;
      adjust_bits <= '0;
      cycles_since_adjust_req <= '0;
    end else if (active_entered) begin
      // Retrain ends the flow on both dies
      in_active_q <= 1'b1;
      init_req_pending <= sw_start_accepted;
      init_resp_pending <= 1'b0;
      init_resp_possible <= 1'b0;
      tracking <= 1'b0;
      done_req_pending <= 1'b0;
      done_resp_pending <= 1'b0;
      adjust_req_pending <= 1'b0;
      adjust_resp_pending <= 1'b0;
      adjust_resp_possible <= 1'b0;
    end else begin
      in_active_q <= in_active;

      if (tx_init_req || active_exited) init_req_pending <= 1'b0;
      else if (sw_start_accepted && flow_idle) init_req_pending <= 1'b1;

      // Init req that has no resp when ACTIVE ends still requires a done
      // req, because the remote die may have started the pattern
      if (rx_init_resp || active_exited) init_resp_pending <= 1'b0;
      else if (tx_init_req) init_resp_pending <= 1'b1;

      if (rx_init_resp || rx_done_resp) init_resp_possible <= 1'b0;
      else if (tx_init_req) init_resp_possible <= 1'b1;

      if (tx_done_req) tracking <= 1'b0;
      else if (rx_init_resp && init_resp_pending ||
               active_exited && init_resp_pending) tracking <= 1'b1;

      if (tx_done_req) done_req_pending <= 1'b0;
      else if (must_finish || active_exited && init_resp_pending) begin
        done_req_pending <= 1'b1;
      end

      if (rx_done_resp) done_resp_pending <= 1'b0;
      else if (tx_done_req) done_resp_pending <= 1'b1;

      if (adjust_accepted || done_req_pending || must_finish || !tracking) begin
        adjust_req_pending <= 1'b0;
      end else if (sw_adjust_accepted && tarr && in_active && !adjust_req_pending &&
          !adjust_resp_pending) begin
        adjust_req_pending <= 1'b1;
        adjust_bits <= sw_adjust_bits;
      end

      if (tx_adjust_req) adjust_resp_pending <= 1'b1;
      else if (final_adjust_resp || must_finish || done_req_pending) begin
        adjust_resp_pending <= 1'b0;
      end

      if (tx_adjust_req) adjust_resp_possible <= 1'b1;
      else if (rx_adjust_resp && rx_adjust_status != STATUS_STALL ||
          rx_done_resp) begin
        adjust_resp_possible <= 1'b0;
      end

      if (tx_adjust_req || adjust_in_transit ||
          adjust_resp_pending && rx_adjust_resp) begin
        cycles_since_adjust_req <= '0;
      end else if (adjust_resp_pending && cycles_since_adjust_req != '1) begin
        cycles_since_adjust_req <= cycles_since_adjust_req + 24'd1;
      end
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  assume_runtime_recal_requester_one_word_at_a_time: assume property (
      !(pattern_accepted && adjust_accepted)
  );
  sideband_tx_count_props #(.COUNTER_IS_DUT(1'b0)) u_tx_count (
    .clk, .rst, .takes(pattern_accepted || adjust_accepted), .leaves(1'b0),
    .taken(tx_count_taken), .left(tx_count_left));

  // Remote die answers only what was sent, in order. An adjust resp may
  // follow the local decision to finish, but none follows the done resp.
  assume_runtime_recal_requester_init_resp_only_when_due: assume property (
      rx_init_resp |-> init_resp_possible
  );

  assume_runtime_recal_requester_done_resp_only_when_due: assume property (
      rx_done_resp |-> done_resp_pending
  );

  assume_runtime_recal_requester_adjust_resp_only_when_due: assume property (
      rx_adjust_resp |-> adjust_resp_possible
  );

  // ACTIVE returns only through a retrain, long after any resp
  assume_runtime_recal_requester_no_resp_on_active_reentry: assume property (
      active_entered |-> !rx_init_resp && !rx_done_resp && !rx_adjust_resp
  );

  //////////////////////
  // Start assertions //
  //////////////////////
  assert_runtime_recal_requester_only_track_reqs_sent: assert property (
      pattern_accepted |-> tx_init_req || tx_done_req
  );

  // Init req is sent only after software starts an enabled flow in ACTIVE,
  // with no other flow running
  assert_runtime_recal_requester_init_req_when_started: assert property (
      tx_init_req |-> init_req_pending && in_active
  );

  assert_runtime_recal_requester_init_req_offered: assert property (
      init_req_pending && $past(init_req_pending) && in_active |->
          pattern_tx_valid
  );

  // Init resp is accepted, also when ACTIVE has ended and the done req has
  // been sent
  assert_runtime_recal_requester_init_resp_claimed: assert property (
      rx_init_resp |-> pattern_rx_ready
  );

  ///////////////////////
  // Adjust assertions //
  ///////////////////////
  // An adjust req is sent only with TARR, during the pattern, as software
  // requested, one at a time and never once the flow is finishing
  assert_runtime_recal_requester_adjust_req_legal: assert property (
      adjust_accepted |->
          tx_adjust_req && tracking && in_active && adjust_req_pending &&
                      !adjust_resp_pending && !done_req_pending &&
                      adjust_tx_data[48:40] == adjust_bits
  );

  // Adjust req that has not been sent is dropped once the flow must finish
  assert_runtime_recal_requester_adjust_req_offered: assert property (
      adjust_req_pending && $past(adjust_req_pending) && in_active &&
          !must_finish |->
        adjust_tx_valid
  );

  // Every adjust resp is accepted, also after the decision to finish
  assert_runtime_recal_requester_adjust_resp_claimed: assert property (
      rx_adjust_resp |-> adjust_rx_ready
  );

  ///////////////////////
  // Finish assertions //
  ///////////////////////
  // The done req is sent only once the flow must finish, and is then always
  // sent
  assert_runtime_recal_requester_done_req_when_finishing: assert property (
      tx_done_req |-> done_req_pending
  );

  assert_runtime_recal_requester_done_req_offered: assert property (
      done_req_pending && $past(done_req_pending) && !active_entered |->
          pattern_tx_valid
  );

  // Done resp is accepted and ends the flow
  assert_runtime_recal_requester_done_resp_claimed: assert property (
      rx_done_resp && done_resp_pending |-> pattern_rx_ready
  );

  // Remote die has to answer an init req or a done req within the timeout.
  // An unanswered one is reported as an error on the Link, never earlier and
  // not with a timeout of 0. An unanswered adjust req is not an error.
  assert_runtime_recal_requester_timeout_on_unanswered_req: assert property (
      pattern_timed_out == ((init_resp_pending ||
          done_resp_pending) && sw_timeout != '0 &&
                            cycles_since_req >= sw_timeout)
  );

  ///////////////////////
  // Status assertions //
  ///////////////////////
  // Busy throughout a flow, and idle soon after its end
  assert_runtime_recal_requester_busy_status: assert property (
      (!flow_idle |-> st_busy) and (flow_idle && $past(flow_idle) |-> !st_busy)
  );

  // Tracking only while the remote die sends the pattern and the flow is not
  // finishing, and soon after the init resp
  assert_runtime_recal_requester_tracking_status: assert property (
      (st_tracking |-> tracking && !done_req_pending) and
      ($past(tracking && !done_req_pending) && tracking && !done_req_pending |->
         st_tracking)
  );

  assert_runtime_recal_requester_adjust_pending_status: assert property (
      (adjust_resp_pending |-> st_adjust_pending) and
      (st_adjust_pending |-> adjust_req_pending || adjust_resp_pending)
  );

  assert_runtime_recal_requester_last_status: assert property (
      adjust_resp_pending && rx_adjust_resp |=>
          st_last_status == $past(rx_adjust_status)
  );

  assert_runtime_recal_requester_timeout_status: assert property (
      adjust_timed_out && !done_req_pending |=> st_timed_out
  );

  ////////////
  // Covers //
  ////////////
  cover_runtime_recal_requester_whole_flow: cover property (
      tx_init_req ##[1:$] tx_done_req ##[1:$]
                                                              rx_done_resp
  );

  cover_runtime_recal_requester_stall_then_final_resp: cover property (
      adjust_resp_pending && rx_adjust_resp && rx_adjust_status == STATUS_STALL
          ##[1:$] final_adjust_resp
  );

  cover_runtime_recal_requester_adjust_timeout: cover property (
      adjust_timed_out ##[1:$] tx_done_req
  );

  cover_runtime_recal_requester_zero_timeout_waits: cover property (
      adjust_resp_pending && sw_timeout == '0 &&
          cycles_since_adjust_req == 24'd8
  );

  cover_runtime_recal_requester_init_req_timeout: cover property (
      init_resp_pending && in_active && pattern_timed_out && sw_timeout > 24'd2
  );

  cover_runtime_recal_requester_done_req_timeout: cover property (
      done_resp_pending && in_active && pattern_timed_out && sw_timeout > 24'd2
  );

  cover_runtime_recal_requester_resp_in_last_cycle: cover property (
      rx_done_resp && sw_timeout > 24'd2 &&
          cycles_since_req == sw_timeout - 24'd1
  );

  cover_runtime_recal_requester_adjust_resp_while_finishing: cover property (
      done_req_pending && rx_adjust_resp
  );

  cover_runtime_recal_requester_init_resp_after_done_req: cover property (
      done_resp_pending && rx_init_resp ##[1:$] rx_done_resp
  );

  cover_runtime_recal_requester_exit_from_active_mid_flow: cover property (
      tracking && active_exited ##[1:$] tx_done_req && !in_active
  );

  cover_runtime_recal_requester_two_flows: cover property (
      rx_done_resp ##[1:$] tx_init_req && in_active
  );

endmodule

bind RuntimeRecalRequesterView runtime_recal_requester_fv u_fv (.*);
