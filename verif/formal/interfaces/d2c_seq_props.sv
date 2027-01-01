// Message order of one Data to Clock test from one engine's side. The engine's
// own messages are checked against this order, and the remote's are assumed to
// follow it. The LTSM offers every MBINIT and MBTRAIN packet to every client,
// so the engine must take only the message its step expects.
//
//   step  message          sent by
//   0     start req        the requester
//   1     start resp       the responder
//   2     LFSR clear req   the side whose Transmitter is tested
//   3     LFSR clear resp  the side whose Receiver is tested
//   4     stop req         the Transmitter side, results req or Tx count done
//   5     stop resp        the Receiver side
//   6     sweep done       the Transmitter side, Rx eye sweep only
//   7     End req          the requester
//   8     End resp         the responder
//
// Sweep goes back from step 6 to step 2 until it finishes. The Transmitter
// side sends the pattern between steps 3 and 4, and the Receiver side compares
// it in a window it opens at step 2 and closes at the stop req.

module d2c_seq_props #(
  // 0 Tx point test, 1 Tx eye sweep, 2 Rx point test, 3 Rx eye sweep
  parameter int TEST = 0,

  // This engine sends the start req
  parameter bit IS_REQUESTER = 1'b1,

  // This engine picks Repeat or Finish from a tuner decision
  parameter bit HAS_DECISION = 1'b0,

  // Dropped start ends a responder's test, as the remote may leave before the
  // test finishes
  parameter bit MAY_ABANDON_TEST = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic tx_valid,
  input logic tx_ready,
  input logic [127:0] tx_data,
  input logic rx_valid,
  input logic rx_ready,
  input logic [127:0] rx_data,

  // Pattern writer, used when the local Transmitter is tested
  input logic pw_req_valid,
  input logic pw_req_ready,
  input logic pw_complete,

  // Pattern reader, used when the local Receiver is tested
  input logic pr_req_valid,
  input logic pr_req_ready,
  input logic pr_done,
  input logic pr_resp_valid,
  input logic pr_resp_ready,
  input logic pr_resp_final,

  // Repeat is 0, Finish is 1
  input logic sweep_decision_valid,
  input logic sweep_decision_ready,
  input logic sweep_decision_bits
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam bit IS_TX_TEST = TEST < 2;
  localparam bit IS_SWEEP = TEST == 1 || TEST == 3;

  // Local Transmitter is the one tested
  localparam bit IS_TX_SIDE = IS_TX_TEST == IS_REQUESTER;
  localparam logic [7:0] REQ = 8'h85, RESP = 8'h8A, DONE_MSG = 8'h81;
  localparam logic [7:0] SUBCODE_START =
    TEST == 0 ? 8'h01 : TEST == 1 ? 8'h05 : TEST == 2 ? 8'h07 : 8'h0A;
  localparam logic [7:0] SUBCODE_STOP =
    IS_TX_TEST ? 8'h03 : TEST == 2 ? 8'h08 : 8'h0B;
  localparam logic [7:0] SUBCODE_END =
    TEST == 0 ? 8'h04 : TEST == 1 ? 8'h06 : TEST == 2 ? 8'h09 : 8'h0D;
  localparam logic [7:0] SUBCODE_CLEAR = 8'h02, SUBCODE_SWEEP_DONE = 8'h0C;

  // Stop resp carries the Receiver's results, except a Tx count done
  localparam bit STOP_HAS_RESULTS = TEST != 2;

  function automatic logic [7:0] msgcode_of(logic [127:0] d2c_message);
    return d2c_message[21:14];
  endfunction
  function automatic logic [7:0] subcode_of(logic [127:0] d2c_message);
    return d2c_message[39:32];
  endfunction
  function automatic logic is_d2c(logic [127:0] d2c_message);
    return msgcode_of(d2c_message) inside {REQ, RESP, DONE_MSG};
  endfunction
  function automatic logic is_message(
      logic [127:0] d2c_message, logic [7:0] c, logic [7:0] s);
    return msgcode_of(d2c_message) == c && subcode_of(d2c_message) == s;
  endfunction

  // Whether the message w may be sent at step s, by either side
  function automatic logic is_legal_at_step(
      logic [3:0] s, logic [127:0] d2c_message, logic is_local);
    logic sent_by_requester, sent_by_tx_side;
    sent_by_requester = is_local == IS_REQUESTER;
    sent_by_tx_side = is_local == IS_TX_SIDE;
    case (s)
      4'd0: begin
        return sent_by_requester &&
            is_message(d2c_message, REQ, SUBCODE_START);
      end
      4'd1: begin
        return !sent_by_requester &&
            is_message(d2c_message, RESP, SUBCODE_START);
      end
      4'd2: begin
        return sent_by_tx_side &&
            is_message(d2c_message, REQ, SUBCODE_CLEAR);
      end
      4'd3: begin
        return !sent_by_tx_side &&
            is_message(d2c_message, RESP, SUBCODE_CLEAR);
      end
      4'd4: begin
        return sent_by_tx_side &&
            is_message(d2c_message, REQ, SUBCODE_STOP);
      end
      4'd5: begin
        return !sent_by_tx_side &&
            is_message(d2c_message, RESP, SUBCODE_STOP);
      end
      4'd6: begin
        return sent_by_tx_side &&
            (is_message(d2c_message, REQ, SUBCODE_CLEAR) ||
                       TEST == 1 && is_message(d2c_message, REQ, SUBCODE_END) ||
                       TEST == 3 &&
                           is_message(d2c_message, DONE_MSG,
                           SUBCODE_SWEEP_DONE));
      end
      4'd7: begin
        return sent_by_requester &&
            is_message(d2c_message, REQ, SUBCODE_END);
      end
      4'd8: begin
        return !sent_by_requester &&
            is_message(d2c_message, RESP, SUBCODE_END);
      end
      default: return 1'b0;
    endcase
  endfunction

  // Message the remote sends in this test, at some step
  function automatic logic is_remote_message(logic [127:0] d2c_message);
    for (int s = 0; s <= 8; s++) begin
      if (is_legal_at_step(4'(s), d2c_message, 1'b0)) return 1'b1;
    end
    return 1'b0;
  endfunction

  // Step after a message legal at s
  function automatic logic [3:0] step_after(
      logic [3:0] s, logic [127:0] d2c_message);
    case (s)
      4'd5: return IS_SWEEP ? 4'd6 : 4'd7;
      4'd6: begin
        return is_message(d2c_message, REQ, SUBCODE_CLEAR) ? 4'd3 :
               is_message(d2c_message, REQ, SUBCODE_END) ? 4'd8 : 4'd7;
      end
      4'd8: return 4'd0;
      default: return s + 4'd1;
    endcase
  endfunction

  logic tx_accepted, rx_accepted, local_message_sent, remote_message_accepted;
  assign tx_accepted = tx_valid && tx_ready;
  assign rx_accepted = rx_valid && rx_ready;

  // D2C message taken or sent at its step. Both sides never send in one
  // step, so at most one of these is high.
  logic [3:0] step;
  assign local_message_sent = tx_accepted && is_d2c(tx_data) &&
      is_legal_at_step(step, tx_data, 1'b1);
  assign remote_message_accepted = rx_accepted && is_d2c(rx_data) &&
      is_legal_at_step(step, rx_data, 1'b0);

  // Both sides left this test, and the next one begins at its start req
  logic test_abandoned;
  assign test_abandoned = MAY_ABANDON_TEST && !start;

  // Requester's test is over from its End resp until it is done. A
  // responder's test ends with its End resp.
  logic end_resp_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      step <= 4'd0;
      end_resp_seen <= 1'b0;
    end else if (test_abandoned) begin
      step <= 4'd0;
      end_resp_seen <= 1'b0;
    end else begin
      if (local_message_sent) step <= step_after(step, tx_data);
      else if (remote_message_accepted) step <= step_after(step, rx_data);
      if (IS_REQUESTER ? done : remote_message_accepted) end_resp_seen <= 1'b0;
      else if (step == 4'd8 && (local_message_sent || remote_message_accepted)) begin
        end_resp_seen <= 1'b1;
      end
    end
  end

  ///////////////////
  // Message order //
  ///////////////////
  // The engine sends only the message that the step requires, and only in its
  // turn
  assert_d2c_sequence_sends_only_expected_message: assert property (
      tx_valid && is_d2c(tx_data) |-> is_legal_at_step(step, tx_data, 1'b1)
  );

  // Remote does the same, as the spec has it wait for each resp. Several
  // tests share the LFSR clear and Tx results messages, so before this test
  // opens they may belong to another engine. Once it is open, no other test of
  // this engine expects them.
  function automatic logic is_shared_message(logic [127:0] d2c_message);
    return subcode_of(d2c_message) == SUBCODE_CLEAR ||
        IS_TX_TEST && subcode_of(d2c_message) == SUBCODE_STOP;
  endfunction

  assume_d2c_sequence_remote_sends_expected_message: assume property (
      rx_valid && is_remote_message(rx_data) && (step != 4'd0 ||
          !is_shared_message(rx_data))
        |-> is_legal_at_step(step, rx_data, 1'b0)
  );

  // Engine takes only the message that its step expects and leaves the rest
  // to the other clients
  assert_d2c_sequence_accepts_only_expected_message: assert property (
      rx_valid && rx_ready |-> is_legal_at_step(step, rx_data, 1'b0)
  );

  cover_d2c_sequence_other_message_not_accepted: cover property (
      rx_valid && !rx_ready && !is_remote_message(rx_data) && step != 4'd0
  );

  // Start req, results resp or sweep done carries data, and every other
  // message has none and a zero MsgInfo
  function automatic logic has_legal_length(logic [127:0] d2c_message);
    logic with_data;
    with_data = msgcode_of(d2c_message) == REQ &&
        subcode_of(d2c_message) == SUBCODE_START ||
                msgcode_of(d2c_message) == RESP &&
                    subcode_of(d2c_message) == SUBCODE_STOP &&
                  STOP_HAS_RESULTS ||
                msgcode_of(d2c_message) == DONE_MSG;
    return with_data ? d2c_message[4:0] == 5'b11011 :
                       d2c_message[4:0] == 5'b10010 && d2c_message[55:40] == '0;
  endfunction

  // Messages of this engine also go from the local Physical Layer to the
  // remote's, with the reserved header bits zero. The link node fills in CP and
  // DP.
  function automatic logic has_legal_header(logic [127:0] d2c_message);
    return d2c_message[31:29] == 3'b010 && d2c_message[58:56] == 3'b110 &&
        d2c_message[13:5] == '0 &&
           d2c_message[28:22] == '0 && d2c_message[61:59] == '0;
  endfunction

  assert_d2c_sequence_message_format: assert property (
      tx_valid && is_d2c(tx_data) |->
          has_legal_length(tx_data) && has_legal_header(tx_data)
  );
  phy_message_props #(.HAS_RAW(1'b0)) u_message (
    .clk, .rst, .packet_mode(1'b1), .valid(tx_valid), .word(tx_data));

  // Remote messages are equally well formed
  assume_d2c_sequence_remote_message_format: assume property (
      rx_valid && is_remote_message(rx_data) |-> has_legal_length(rx_data)
  );

  if (IS_REQUESTER) begin : g_req
    // `done` means that the sequence completed, so the End resp was taken
    assert_d2c_sequence_done_only_after_end_resp: assert property (
        done |-> end_resp_seen
    );

    // No further message is sent before `done`
    assert_d2c_sequence_no_message_after_end_resp: assert property (
        end_resp_seen |-> !tx_valid
    );
  end else begin : g_resp
    assert_d2c_sequence_done_only_after_end_resp: assert property (
        done |-> end_resp_seen
    );
  end

  /////////////
  // Pattern //
  /////////////
  // Within one step, from the LFSR clear req
  logic pattern_requested, pattern_sent, window_requested, window_open, stopped,
      final_results_seen, comparison_ended;
  logic step_start, stop_req_transferred, comparison_ends,
      final_results_offered;
  logic stop_resp_offered, clear_resp_offered;
  assign stop_req_transferred = step == 4'd4 && (local_message_sent ||
      remote_message_accepted);

  // Comparison stopped and its final verdict offered, from the stop
  // req
  assign comparison_ends = (stopped || stop_req_transferred) && pr_done;
  assign final_results_offered = (stopped ||
      stop_req_transferred) && pr_resp_valid &&
                          pr_resp_final;
  assign step_start = (local_message_sent ||
      remote_message_accepted) && step inside {4'd2, 4'd6} &&
                      step_after(step,
                          (local_message_sent ? tx_data : rx_data)) == 4'd3;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      pattern_requested <= 1'b0;
      pattern_sent <= 1'b0;
      window_requested <= 1'b0;
      window_open <= 1'b0;
      stopped <= 1'b0;
      final_results_seen <= 1'b0;
      comparison_ended <= 1'b0;
    end else if (step_start || step == 4'd0) begin
      pattern_requested <= 1'b0;
      pattern_sent <= 1'b0;
      window_requested <= pr_req_valid && pr_req_ready;
      window_open <= pr_req_valid && pr_req_ready;
      stopped <= 1'b0;
      final_results_seen <= 1'b0;
      comparison_ended <= 1'b0;
    end else begin
      if (pw_req_valid && pw_req_ready) pattern_requested <= 1'b1;
      if (pattern_requested && pw_complete) pattern_sent <= 1'b1;
      if (pr_req_valid && pr_req_ready) begin
        window_requested <= 1'b1;
        window_open <= 1'b1;
      end else if (pr_resp_valid && pr_resp_ready) window_open <= 1'b0;
      if (stop_req_transferred) stopped <= 1'b1;
      if (comparison_ends) comparison_ended <= 1'b1;
      if (final_results_offered) final_results_seen <= 1'b1;
    end
  end

  assign stop_resp_offered =
    tx_valid && step == 4'd5 && is_message(tx_data, RESP, SUBCODE_STOP);
  assign clear_resp_offered =
    tx_valid && step == 4'd3 && is_message(tx_data, RESP, SUBCODE_CLEAR);

  if (IS_TX_SIDE) begin : g_writer
    // One pattern per step, sent after the LFSR clear resp
    assert_d2c_sequence_one_pattern_per_step: assert property (
        pw_req_valid |-> step == 4'd4 && !pattern_requested
    );

    // Pattern is sent in full before the stop req ends the comparison
    assert_d2c_sequence_stop_req_after_pattern: assert property (
        tx_valid && step == 4'd4 && is_message(tx_data, REQ, SUBCODE_STOP) |->
            pattern_sent
    );

    cover_d2c_sequence_pattern_then_stop_req: cover property (
        pattern_sent ##[1:$] stop_req_transferred
    );
  end else begin : g_reader
    // One compare window per step, opened from the LFSR clear req
    assert_d2c_sequence_one_window_per_step: assert property (
        pr_req_valid |-> (step == 4'd3 || step_start) && !window_requested
    );

    // Window is open when the LFSR clear resp allows the remote to send
    assert_d2c_sequence_window_open_before_clear_resp: assert property (
        clear_resp_offered |-> window_open
    );

    // Comparison runs until the stop req or until the test is abandoned
    assert_d2c_sequence_comparison_runs_until_stop: assert property (
        pr_done |-> stopped || stop_req_transferred || test_abandoned
    );

    // Comparison has stopped by the stop resp
    assert_d2c_sequence_comparison_ended_before_stop_resp: assert property (
        stop_resp_offered |-> comparison_ended || comparison_ends
    );
    if (STOP_HAS_RESULTS) begin : g_results
      // Results resps carry the window's final verdict
      assert_d2c_sequence_results_final_in_stop_resp: assert property (
          stop_resp_offered |-> final_results_seen || final_results_offered
      );
    end

    cover_d2c_sequence_window_then_stop_resp: cover property (
        window_open ##[1:$] stop_resp_offered
    );
  end

  ////////////////////
  // Sweep decision //
  ////////////////////
  if (HAS_DECISION) begin : g_dec
    logic decision_seen, sweep_decision_is_finish;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        decision_seen <= 1'b0;
        sweep_decision_is_finish <= 1'b0;
      end else if (step != 4'd6) decision_seen <= 1'b0;
      else if (sweep_decision_valid && sweep_decision_ready) begin
        decision_seen <= 1'b1;
        sweep_decision_is_finish <= sweep_decision_bits;
      end
    end

    // Decision is requested only between steps
    assert_d2c_sequence_decision_only_between_steps: assert property (
        sweep_decision_ready |-> step == 4'd6
    );

    // Repeat runs another step and a Finish ends the sweep
    assert_d2c_sequence_next_step_follows_decision: assert property (
        tx_valid && step == 4'd6 && is_d2c(tx_data) |->
          decision_seen &&
              sweep_decision_is_finish == !is_message(tx_data, REQ,
              SUBCODE_CLEAR)
    );

    cover_d2c_sequence_sweep_step_repeated: cover property (
        step == 4'd6 && local_message_sent &&
            is_message(tx_data, REQ, SUBCODE_CLEAR)
    );
  end

  //////////////
  // Progress //
  //////////////
  // Whether this side sends at step s
  function automatic logic local_side_sends_at(logic [3:0] s);
    case (s)
      4'd0, 4'd7: return IS_REQUESTER;
      4'd1, 4'd8: return !IS_REQUESTER;
      4'd2, 4'd4, 4'd6: return IS_TX_SIDE;
      default: return !IS_TX_SIDE;
    endcase
  endfunction

  // Requester's test runs from the rise of its start to its done. A start
  // held past done doesn't begin a test, as the host holds or pulses it.
  logic requester_test_active, start_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      requester_test_active <= 1'b0;
      start_q <= 1'b0;
    end else begin
      start_q <= start;
      if (requester_test_active) requester_test_active <= !done;
      else if (start && !start_q) requester_test_active <= 1'b1;
    end
  end

  logic local_side_sends_next, remote_side_sends_next;
  assign local_side_sends_next = step == 4'd0 ? IS_REQUESTER &&
      requester_test_active && !end_resp_seen : local_side_sends_at(step);
  assign remote_side_sends_next = step == 4'd0 ?
      !IS_REQUESTER : !local_side_sends_at(step);

  // The remote answers in its turn and holds each message until taken, and the
  // sideband accepts what this side offers. Another client takes any other
  // packet.
  assume_d2c_sequence_remote_message_eventually: assume property (
      remote_side_sends_next |->
          s_eventually (rx_valid && is_legal_at_step(step, rx_data, 1'b0))
  );

  // Responder's host drops start in the middle of a test only to end the
  // substate or to go to TRAINERROR, and the LTSM then resets the engines
  logic start_dropped;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) start_dropped <= 1'b0;
    else if (step == 4'd0) start_dropped <= 1'b0;
    else if (!start) start_dropped <= 1'b1;
  end

  // Logical PHY drops a message that no client takes in the clock in which
  // it is offered. So a message of this test is taken immediately, and no
  // earlier than one clock after the previous one. A serial packet lasts longer
  // than that.
  logic message_in_last_cycle;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) message_in_last_cycle <= 1'b0;
    else message_in_last_cycle <= tx_valid || rx_valid && rx_ready;
  end

  // Responder has to be started before the remote's start req arrives, which
  // its host ensures
  wire message_expected = IS_REQUESTER ||
      start && $past(start) && !start_dropped;

  assert_d2c_sequence_expected_message_accepted_at_once: assert property (
      rx_valid && is_legal_at_step(step, rx_data, 1'b0) && message_expected &&
          !message_in_last_cycle &&
      !test_abandoned |-> rx_ready
  );

  assume_d2c_sequence_tx_ready_eventually: assume property (
      tx_valid |-> s_eventually (tx_ready || !tx_valid)
  );

  // Pattern engines finish, and the tuner makes a decision
  if (IS_TX_SIDE) begin : g_pw_live
    logic pattern_writer_active;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) pattern_writer_active <= 1'b0;
      else if (pw_req_valid && pw_req_ready) pattern_writer_active <= 1'b1;
      else if (pw_complete) pattern_writer_active <= 1'b0;
    end

    assume_d2c_sequence_pattern_writer_completes: assume property (
        pattern_writer_active |-> s_eventually pw_complete
    );
  end else begin : g_pr_live
    assume_d2c_sequence_pattern_reader_responds: assume property (
        pr_done && window_open |->
          s_eventually (!pr_done || pr_resp_valid && pr_resp_final)
    );
  end

  // Sweep has a finite range, so the side that chooses the next step repeats
  // only a limited number of times
  if (HAS_DECISION) begin : g_dec_live
    assume_d2c_sequence_decision_eventually: assume property (
        sweep_decision_ready |->
            s_eventually (sweep_decision_valid || !sweep_decision_ready)
    );

    assume_d2c_sequence_sweep_decisions_end: assume property (
        s_eventually always !(sweep_decision_valid && sweep_decision_ready &&
            !sweep_decision_bits)
    );
  end else if (IS_SWEEP) begin : g_remote_ends
    assume_d2c_sequence_remote_sweep_ends: assume property (
        s_eventually always !(remote_message_accepted && step == 4'd6 &&
                              is_message(rx_data, REQ, SUBCODE_CLEAR))
    );
  end

  // So every message that this side has to send is sent and a requester's test
  // ends. A responder's host drops start when the substate ends.
  if (IS_REQUESTER) begin : g_req_live
    assert_d2c_sequence_message_sent_eventually: assert property (
        local_side_sends_next |-> s_eventually (tx_valid && is_d2c(tx_data))
    );

    assert_d2c_sequence_done_eventually: assert property (
        requester_test_active |-> s_eventually done
    );
  end else begin : g_resp_live
    assert_d2c_sequence_message_sent_eventually: assert property (
        local_side_sends_next |->
            s_eventually (tx_valid && is_d2c(tx_data) || start_dropped ||
                                   test_abandoned)
    );
  end

  ////////////
  // Covers //
  ////////////
  // A whole test, and for a sweep a second step
  cover_d2c_sequence_test_completed: cover property (
      step == 4'd8 && (local_message_sent || remote_message_accepted)
  );
  if (IS_SWEEP) begin : g_sweep
    cover_d2c_sequence_sweep_with_two_steps: cover property (
        step == 4'd6 && (local_message_sent ||
            remote_message_accepted) && step_after(step,
          (local_message_sent ? tx_data : rx_data)) == 4'd3 ##[1:$]
        step == 4'd8 && (local_message_sent || remote_message_accepted)
    );
  end

endmodule
