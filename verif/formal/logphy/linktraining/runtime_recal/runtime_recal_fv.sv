// Checks the Runtime Recalibration flows that the remote die starts, from the
// side that sends the Track pattern, over any number of flows and exits from
// ACTIVE

module runtime_recal_fv (
  input logic clk,
  input logic rst,
  input logic in_active,
  input logic sideband_up,
  input logic [2:0] tx_count_taken,
  input logic [2:0] tx_count_left,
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

  logic rx_init_req, rx_done_req, rx_adjust_req;

  // Raw word is not a message, whatever its bits
  wire rx_packet = rx_valid && sideband_up;
  assign rx_init_req = rx_packet &&
      is_msg(rx_data, TRACK_REQ_CODE, INIT_SUBCODE);
  assign rx_done_req = rx_packet &&
      is_msg(rx_data, TRACK_REQ_CODE, DONE_SUBCODE);
  assign rx_adjust_req = rx_packet &&
      is_msg(rx_data, ADJUST_REQ_CODE, ADJUST_SUBCODE);

  logic pattern_accepted, adjust_accepted, tx_init_resp, tx_done_resp,
      tx_adjust_resp;
  assign pattern_accepted = pattern_tx_valid && pattern_tx_ready;
  assign adjust_accepted = adjust_tx_valid && adjust_tx_ready;
  assign tx_init_resp = pattern_accepted &&
    sent_msg(pattern_tx_data, TRACK_RESP_CODE, INIT_SUBCODE, '1);
  assign tx_done_resp = pattern_accepted &&
    sent_msg(pattern_tx_data, TRACK_RESP_CODE, DONE_SUBCODE, '1);

  // Local Transmitter never adjusts, so the status is always 10b (not
  // compensated). 01b would report an adjustment, and Stall would announce one.
  assign tx_adjust_resp = adjust_accepted &&
    sent_msg(adjust_tx_data, ADJUST_RESP_CODE, ADJUST_SUBCODE, 16'hFFFC) &&
    adjust_tx_data[41:40] == 2'b10;

  ////////////////
  // Flow model //
  ////////////////
  // Only the pattern depends on ACTIVE. A req requires an answer in any Link
  // state, from its arrival until the sideband goes down. tracking starts one
  // cycle after the init resp is accepted, and init_resp_left_die is set once
  // the last bit of the resp has left the die, whatever is queued after it.
  logic init_resp_pending, done_resp_pending, adjust_resp_pending,
      init_resp_sent_q, tracking, init_resp_left_die;
  logic init_resp_in_transit;
  sideband_tx_way_model u_resp_way (
    .clk, .rst, .gives(tx_init_resp), .taken(tx_count_taken),
    .left(tx_count_left), .word_pending(init_resp_in_transit));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      init_resp_left_die <= 1'b0;
    end else begin
      init_resp_left_die <= tracking && (init_resp_left_die ||
          !init_resp_in_transit);
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst || !sideband_up) begin
      {init_resp_pending, done_resp_pending, adjust_resp_pending,
          init_resp_sent_q, tracking} <= '0;
    end else begin
      if (rx_init_req) init_resp_pending <= 1'b1;
      else if (tx_init_resp) init_resp_pending <= 1'b0;

      if (rx_done_req) done_resp_pending <= 1'b1;
      else if (tx_done_resp) done_resp_pending <= 1'b0;

      // Done req ends an adjustment, which then gets no answer
      if (rx_done_req || done_resp_pending) adjust_resp_pending <= 1'b0;
      else if (rx_adjust_req) adjust_resp_pending <= 1'b1;
      else if (adjust_accepted) adjust_resp_pending <= 1'b0;

      init_resp_sent_q <= tx_init_resp;
      if (!in_active || tx_done_resp) tracking <= 1'b0;
      else if (init_resp_sent_q) tracking <= 1'b1;
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  // Cycles since the last answer of each kind, saturating at 2
  logic [1:0] cycles_since_init_resp, cycles_since_done_resp,
      cycles_since_adjust_resp;
  function automatic logic [1:0] saturating_age(
      logic [1:0] cycles_so_far, logic is_answered);
    return is_answered ? 2'd0 : cycles_so_far != 2'd2 ?
        cycles_so_far + 2'd1 : cycles_so_far;
  endfunction
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {cycles_since_init_resp, cycles_since_done_resp,
      cycles_since_adjust_resp} <= {3{2'd2}};
    end else begin
      cycles_since_init_resp <= saturating_age(cycles_since_init_resp,
          tx_init_resp);
      cycles_since_done_resp <= saturating_age(cycles_since_done_resp,
          tx_done_resp);
      cycles_since_adjust_resp <= saturating_age(cycles_since_adjust_resp,
          adjust_accepted);
    end
  end

  // Remote die waits for the answer before sending the same req again, and
  // the answer takes 64 UI to arrive. The remote die may finish at any time,
  // even before receiving the init resp, because its Link may leave ACTIVE
  // immediately after the init req. Only then does it start or adjust again.
  assume_runtime_recal_init_req_after_resp: assume property (
      rx_init_req |->
          !init_resp_pending && cycles_since_init_resp == 2'd2 &&
          !done_resp_pending &&
                  cycles_since_done_resp == 2'd2
  );

  assume_runtime_recal_done_req_after_resp: assume property (
      rx_done_req |-> !done_resp_pending && cycles_since_done_resp == 2'd2
  );

  assume_runtime_recal_adjust_req_after_resp: assume property (
      rx_adjust_req |->
          !init_resp_pending && !adjust_resp_pending &&
          cycles_since_adjust_resp == 2'd2 &&
                    !done_resp_pending && cycles_since_done_resp == 2'd2
  );

  // LTSM sends one word at a time, and each is counted
  assume_runtime_recal_one_word_at_a_time: assume property (
      !(pattern_accepted && adjust_accepted)
  );
  sideband_tx_count_props #(.COUNTER_IS_DUT(1'b0)) u_tx_count (
    .clk, .rst, .takes(pattern_accepted || adjust_accepted), .leaves(1'b0),
    .taken(tx_count_taken), .left(tx_count_left));

  // LTSM is in ACTIVE only with the sideband up
  assume_runtime_recal_active_has_sideband: assume property (
      in_active |-> sideband_up
  );

  /////////////////////////////
  // Pattern lane assertions //
  /////////////////////////////
  assert_runtime_recal_pattern_lane_sends_track_resps: assert property (
      pattern_accepted |-> tx_init_resp || tx_done_resp
  );

  assert_runtime_recal_init_resp_only_to_init_req: assert property (
      tx_init_resp |-> init_resp_pending
  );

  assert_runtime_recal_init_resp_offered: assert property (
      init_resp_pending && sideband_up |-> pattern_tx_valid
  );

  // Done resp follows the init resp if both are pending
  assert_runtime_recal_done_resp_after_init_resp: assert property (
      tx_done_resp |-> done_resp_pending && !init_resp_pending
  );

  assert_runtime_recal_done_resp_offered: assert property (
      done_resp_pending && !init_resp_pending && !init_resp_sent_q &&
          sideband_up |->
        pattern_tx_valid
  );

  //////////////////////////////
  // Track pattern assertions //
  //////////////////////////////
  // The Track pattern runs after the init resp has left, in ACTIVE, until a
  // done req
  assert_runtime_recal_track_on_after_init_resp: assert property (
      tracking && init_resp_left_die && !done_resp_pending |-> recal_in_progress
  );

  // Track pattern runs at no other time. It stops on the done req, before
  // the done resp is sent, and one cycle after an exit from ACTIVE.
  assert_runtime_recal_track_only_during_flow: assert property (
      recal_in_progress |->
        tracking && init_resp_left_die && !done_resp_pending && $past(in_active)
  );

  cover_runtime_recal_track_waits_for_resp: cover property (
      tracking && !init_resp_left_die [*3] ##1 recal_in_progress
  );

  // Remote die may finish before the pattern starts
  cover_runtime_recal_done_before_track: cover property (
      tracking && !init_resp_left_die && rx_done_req
  );

  ////////////////////////////
  // Adjust lane assertions //
  ////////////////////////////
  assert_runtime_recal_adjust_resp_not_compensated: assert property (
      adjust_accepted |->
          tx_adjust_resp && adjust_resp_pending && !done_resp_pending
  );

  assert_runtime_recal_adjust_resp_offered: assert property (
      adjust_resp_pending && !done_resp_pending && sideband_up |->
          adjust_tx_valid
  );

  //////////////////////
  // Claim assertions //
  //////////////////////
  // The LTSM logs a message that no client claims as unhandled, so each lane
  // claims all of its own reqs and nothing else
  assert_runtime_recal_track_reqs_claimed: assert property (
      rx_init_req || rx_done_req |-> pattern_rx_ready
  );

  assert_runtime_recal_adjust_req_claimed: assert property (
      rx_adjust_req |-> adjust_rx_ready
  );

  // Nothing is sent or claimed while the sideband is down
  assert_runtime_recal_idle_with_sideband_down: assert property (
      !sideband_up |-> !pattern_tx_valid && !adjust_tx_valid &&
                       !pattern_rx_ready && !adjust_rx_ready
  );

  assert_runtime_recal_only_own_reqs_claimed: assert property (
      rx_valid |-> (!pattern_rx_ready || rx_init_req || rx_done_req) &&
                   (!adjust_rx_ready || rx_adjust_req)
  );

  ////////////
  // Covers //
  ////////////
  cover_runtime_recal_whole_flow: cover property (
      tx_init_resp ##[1:$] tx_done_resp
  );

  cover_runtime_recal_two_adjusts: cover property (
      tx_adjust_resp ##[1:$] tx_adjust_resp ##[1:$] tx_done_resp
  );

  // Done req arrives while an adjust resp is pending, which is then never
  // sent
  cover_runtime_recal_done_req_cancels_adjust: cover property (
      adjust_resp_pending && rx_done_req
  );

  // LTSM leaves ACTIVE during a flow, and the done req is answered
  // afterwards
  cover_runtime_recal_exit_from_active_mid_flow: cover property (
      tracking && !in_active ##[1:$] tx_done_resp && !in_active
  );

  // Sideband goes down with an answer pending
  cover_runtime_recal_sideband_down_with_resp_pending: cover property (
      init_resp_pending && !sideband_up
  );

  // Remote die is still in ACTIVE after the local die has left
  cover_runtime_recal_init_resp_after_active: cover property (
      tx_init_resp && !in_active
  );

  cover_runtime_recal_adjust_resp_after_active: cover property (
      tx_adjust_resp && !in_active
  );

  // Remote die finishes before receiving the init resp
  cover_runtime_recal_done_req_before_init_resp: cover property (
      rx_done_req && init_resp_pending
  );

  cover_runtime_recal_two_flows_in_active: cover property (
      tx_done_resp ##[1:$] tx_init_resp && in_active
  );

endmodule

bind RuntimeRecalView runtime_recal_fv u_fv (.*);
