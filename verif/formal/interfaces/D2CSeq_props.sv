// The message order of one Data to Clock test, as one engine sees it. The
// engine's own messages are checked against this order, and the remote's are
// assumed to follow it. The LTSM offers every MBINIT and MBTRAIN packet to
// every client, so the engine must take only the message its step waits for.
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
// A sweep goes back from step 6 to step 2 until it finishes. The Transmitter
// side sends the pattern between steps 3 and 4, and the Receiver side compares
// it in a window it opens at step 2 and closes at the stop req.

module D2CSeq_props #(
  // 0 Tx point test, 1 Tx eye sweep, 2 Rx point test, 3 Rx eye sweep
  parameter int TEST = 0,
  // This engine sends the start req
  parameter bit REQUESTER = 1'b1,
  // This engine picks Repeat or Finish from a tuner decision
  parameter bit HAS_DECISION = 1'b0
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
  // The pattern writer, when our Transmitter is tested
  input logic pw_req_valid,
  input logic pw_req_ready,
  input logic pw_complete,
  // The pattern reader, when our Receiver is tested
  input logic pr_req_valid,
  input logic pr_req_ready,
  input logic pr_done,
  input logic pr_resp_valid,
  input logic pr_resp_ready,
  input logic pr_final,
  // Repeat is 0, Finish is 1
  input logic dec_valid,
  input logic dec_ready,
  input logic dec_bits
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam bit TX_TEST = TEST < 2;
  localparam bit SWEEP = TEST == 1 || TEST == 3;
  // Our Transmitter is the one tested
  localparam bit TX_SIDE = TX_TEST == REQUESTER;
  localparam logic [7:0] REQ = 8'h85, RESP = 8'h8A, DONE_MSG = 8'h81;
  localparam logic [7:0] SUB_START =
    TEST == 0 ? 8'h01 : TEST == 1 ? 8'h05 : TEST == 2 ? 8'h07 : 8'h0A;
  localparam logic [7:0] SUB_STOP =
    TX_TEST ? 8'h03 : TEST == 2 ? 8'h08 : 8'h0B;
  localparam logic [7:0] SUB_END =
    TEST == 0 ? 8'h04 : TEST == 1 ? 8'h06 : TEST == 2 ? 8'h09 : 8'h0D;
  localparam logic [7:0] SUB_CLEAR = 8'h02, SUB_SWEEP_DONE = 8'h0C;
  // The stop resp carries the Receiver's results, except a Tx count done
  localparam bit STOP_HAS_RESULTS = TEST != 2;

  function automatic logic [7:0] code_of(logic [127:0] w);
    return w[21:14];
  endfunction
  function automatic logic [7:0] sub_of(logic [127:0] w);
    return w[39:32];
  endfunction
  function automatic logic is_d2c(logic [127:0] w);
    return code_of(w) inside {REQ, RESP, DONE_MSG};
  endfunction
  function automatic logic is(logic [127:0] w, logic [7:0] c, logic [7:0] s);
    return code_of(w) == c && sub_of(w) == s;
  endfunction

  // Whether the message w may be sent at step s, by us or by the remote
  function automatic logic legal(logic [3:0] s, logic [127:0] w, logic us);
    logic init, txs;
    init = us == REQUESTER;
    txs = us == TX_SIDE;
    case (s)
      4'd0: return init && is(w, REQ, SUB_START);
      4'd1: return !init && is(w, RESP, SUB_START);
      4'd2: return txs && is(w, REQ, SUB_CLEAR);
      4'd3: return !txs && is(w, RESP, SUB_CLEAR);
      4'd4: return txs && is(w, REQ, SUB_STOP);
      4'd5: return !txs && is(w, RESP, SUB_STOP);
      4'd6:
        return txs && (is(w, REQ, SUB_CLEAR) ||
                       TEST == 1 && is(w, REQ, SUB_END) ||
                       TEST == 3 && is(w, DONE_MSG, SUB_SWEEP_DONE));
      4'd7: return init && is(w, REQ, SUB_END);
      4'd8: return !init && is(w, RESP, SUB_END);
      default: return 1'b0;
    endcase
  endfunction

  // A message the remote sends in this test, at some step
  function automatic logic theirs_kind(logic [127:0] w);
    for (int s = 0; s <= 8; s++)
      if (legal(4'(s), w, 1'b0)) return 1'b1;
    return 1'b0;
  endfunction

  // The step after a message legal at s
  function automatic logic [3:0] next(logic [3:0] s, logic [127:0] w);
    case (s)
      4'd5: return SWEEP ? 4'd6 : 4'd7;
      4'd6:
        return is(w, REQ, SUB_CLEAR) ? 4'd3 :
               is(w, REQ, SUB_END) ? 4'd8 : 4'd7;
      4'd8: return 4'd0;
      default: return s + 4'd1;
    endcase
  endfunction

  logic tx_fire, rx_fire, mine, theirs;
  assign tx_fire = tx_valid && tx_ready;
  assign rx_fire = rx_valid && rx_ready;
  // A D2C message taken or sent at its step. Both sides never send in one
  // step, so at most one of these is high.
  logic [3:0] step;
  assign mine = tx_fire && is_d2c(tx_data) && legal(step, tx_data, 1'b1);
  assign theirs = rx_fire && is_d2c(rx_data) && legal(step, rx_data, 1'b0);

  // A requester's test is over once its End resp is in, until it is done.
  // A responder's ends with its End resp.
  logic fin;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      step <= 4'd0;
      fin <= 1'b0;
    end else begin
      if (mine) step <= next(step, tx_data);
      else if (theirs) step <= next(step, rx_data);
      if (REQUESTER ? done : theirs) fin <= 1'b0;
      else if (step == 4'd8 && (mine || theirs)) fin <= 1'b1;
    end

  // ==========================================================================
  // Order
  // ==========================================================================
  // We send only the message the step calls for, and only in our turn
  assert_seq_send: assert property (
    tx_valid && is_d2c(tx_data) |-> legal(step, tx_data, 1'b1));
  // The remote does the same, since the spec has it wait for each resp. LFSR
  // clear and Tx results messages are shared by several tests, so before our
  // test opens they may be another engine's. Once open no other test of ours
  // waits for them.
  function automatic logic shared(logic [127:0] w);
    return sub_of(w) == SUB_CLEAR || TX_TEST && sub_of(w) == SUB_STOP;
  endfunction
  assume_seq_remote: assume property (
    rx_valid && theirs_kind(rx_data) && (step != 4'd0 || !shared(rx_data))
      |-> legal(step, rx_data, 1'b0));
  // We take only the message our step waits for, and leave the rest to the
  // other clients
  assert_seq_claim: assert property (
    rx_valid && rx_ready |-> legal(step, rx_data, 1'b0));
  cover_seq_other: cover property (
    rx_valid && !rx_ready && !theirs_kind(rx_data) && step != 4'd0);

  // A start req, results resp or sweep done carries data, and every other
  // message has none and a zero MsgInfo
  function automatic logic format_ok(logic [127:0] w);
    logic with_data;
    with_data = code_of(w) == REQ && sub_of(w) == SUB_START ||
                code_of(w) == RESP && sub_of(w) == SUB_STOP &&
                  STOP_HAS_RESULTS ||
                code_of(w) == DONE_MSG;
    return with_data ? w[4:0] == 5'b11011 :
                       w[4:0] == 5'b10010 && w[55:40] == '0;
  endfunction
  assert_seq_format: assert property (
    tx_valid && is_d2c(tx_data) |-> format_ok(tx_data));
  // The remote's messages are as well formed
  assume_seq_remote_format: assume property (
    rx_valid && theirs_kind(rx_data) |-> format_ok(rx_data));

  if (REQUESTER) begin : g_req
    // Done says the sequence completed, which is the End resp taken
    assert_seq_done_at_end: assert property (done |-> fin);
    // And nothing more is sent before it
    assert_seq_quiet_at_end: assert property (fin |-> !tx_valid);
  end else begin : g_resp
    assert_seq_done_at_end: assert property (done |-> fin);
  end

  // ==========================================================================
  // Pattern
  // ==========================================================================
  // Within one step, from the LFSR clear req
  logic pat_asked, pat_sent, win, win_open, stopped, read_final, cmp_done;
  logic step_start, stop_req_now, cmp_done_now, read_final_now;
  logic stop_resp_offer, clear_resp_offer;
  assign stop_req_now = step == 4'd4 && (mine || theirs);
  // The comparison stopped and its final verdict offered, from the stop
  // req
  assign cmp_done_now = (stopped || stop_req_now) && pr_done;
  assign read_final_now = (stopped || stop_req_now) && pr_resp_valid &&
                          pr_final;
  assign step_start = (mine || theirs) && step inside {4'd2, 4'd6} &&
                      next(step, (mine ? tx_data : rx_data)) == 4'd3;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      pat_asked <= 1'b0;
      pat_sent <= 1'b0;
      win <= 1'b0;
      win_open <= 1'b0;
      stopped <= 1'b0;
      read_final <= 1'b0;
      cmp_done <= 1'b0;
    end else if (step_start || step == 4'd0) begin
      pat_asked <= 1'b0;
      pat_sent <= 1'b0;
      win <= pr_req_valid && pr_req_ready;
      win_open <= pr_req_valid && pr_req_ready;
      stopped <= 1'b0;
      read_final <= 1'b0;
      cmp_done <= 1'b0;
    end else begin
      if (pw_req_valid && pw_req_ready) pat_asked <= 1'b1;
      if (pat_asked && pw_complete) pat_sent <= 1'b1;
      if (pr_req_valid && pr_req_ready) begin
        win <= 1'b1;
        win_open <= 1'b1;
      end else if (pr_resp_valid && pr_resp_ready) win_open <= 1'b0;
      if (stop_req_now) stopped <= 1'b1;
      if (cmp_done_now) cmp_done <= 1'b1;
      if (read_final_now) read_final <= 1'b1;
    end

  assign stop_resp_offer =
    tx_valid && step == 4'd5 && is(tx_data, RESP, SUB_STOP);
  assign clear_resp_offer =
    tx_valid && step == 4'd3 && is(tx_data, RESP, SUB_CLEAR);

  if (TX_SIDE) begin : g_writer
    // One pattern per step, sent after the LFSR clear resp
    assert_seq_pattern_in_step: assert property (
      pw_req_valid |-> step == 4'd4 && !pat_asked);
    // And sent out in full before the stop req ends the comparison
    assert_seq_stop_after_pattern: assert property (
      tx_valid && step == 4'd4 && is(tx_data, REQ, SUB_STOP) |-> pat_sent);
    cover_seq_pattern: cover property (pat_sent ##[1:$] stop_req_now);
  end else begin : g_reader
    // One compare window per step, opened from the LFSR clear req
    assert_seq_window_in_step: assert property (
      pr_req_valid |-> (step == 4'd3 || step_start) && !win);
    // and open when the LFSR clear resp lets the remote send
    assert_seq_window_before_clear_resp: assert property (
      clear_resp_offer |-> win_open);
    // It compares until the stop req
    assert_seq_compare_until_stop: assert property (
      pr_done |-> stopped || stop_req_now);
    // and has stopped by the stop resp
    assert_seq_stopped_at_resp: assert property (
      stop_resp_offer |-> cmp_done || cmp_done_now);
    if (STOP_HAS_RESULTS) begin : g_results
      // Results resps carry the window's final verdict
      assert_seq_results_final: assert property (
        stop_resp_offer |-> read_final || read_final_now);
    end
    cover_seq_compare: cover property (win_open ##[1:$] stop_resp_offer);
  end

  // ==========================================================================
  // Sweep decision
  // ==========================================================================
  if (HAS_DECISION) begin : g_dec
    logic dec_seen, dec_finish;
    always_ff @(posedge clk or posedge rst)
      if (rst) begin
        dec_seen <= 1'b0;
        dec_finish <= 1'b0;
      end else if (step != 4'd6) dec_seen <= 1'b0;
      else if (dec_valid && dec_ready) begin
        dec_seen <= 1'b1;
        dec_finish <= dec_bits;
      end
    // The tuner is asked only between steps
    assert_seq_decision_in_gap: assert property (dec_ready |-> step == 4'd6);
    // A Repeat runs another step and a Finish ends the sweep
    assert_seq_follows_decision: assert property (
      tx_valid && step == 4'd6 && is_d2c(tx_data) |->
        dec_seen && dec_finish == !is(tx_data, REQ, SUB_CLEAR));
    cover_seq_repeat: cover property (
      step == 4'd6 && mine && is(tx_data, REQ, SUB_CLEAR));
  end

  // ==========================================================================
  // Progress
  // ==========================================================================
  // Whether we send at step s
  function automatic logic us_at(logic [3:0] s);
    case (s)
      4'd0, 4'd7: return REQUESTER;
      4'd1, 4'd8: return !REQUESTER;
      4'd2, 4'd4, 4'd6: return TX_SIDE;
      default: return !TX_SIDE;
    endcase
  endfunction

  // A requester's test runs from the rise of its start to its done. A
  // start held past done begins nothing, as the host holds or pulses it.
  logic busy, start_q;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      busy <= 1'b0;
      start_q <= 1'b0;
    end else begin
      start_q <= start;
      if (busy) busy <= !done;
      else if (start && !start_q) busy <= 1'b1;
    end

  logic our_turn, their_turn;
  assign our_turn = step == 4'd0 ? REQUESTER && busy && !fin : us_at(step);
  assign their_turn = step == 4'd0 ? !REQUESTER : !us_at(step);

  // The remote answers in its turn and holds what it offers until taken, and
  // the sideband takes what we offer. Another client takes any other packet.
  assume_seq_remote_live: assume property (
    their_turn |-> s_eventually (rx_valid && legal(step, rx_data, 1'b0)));
  logic rx_waiting;
  always_ff @(posedge clk or posedge rst)
    if (rst) rx_waiting <= 1'b0;
    else rx_waiting <= rx_valid && !rx_ready && legal(step, rx_data, 1'b0);
  assume_seq_remote_hold: assume property (
    !rx_waiting || rx_valid && $stable(rx_data));
  assume_seq_tx_live: assume property (tx_valid |-> s_eventually tx_ready);
  // The pattern engines finish, and the tuner decides
  if (TX_SIDE) begin : g_pw_live
    logic pw_open;
    always_ff @(posedge clk or posedge rst)
      if (rst) pw_open <= 1'b0;
      else if (pw_req_valid && pw_req_ready) pw_open <= 1'b1;
      else if (pw_complete) pw_open <= 1'b0;
    assume_seq_pw_live: assume property (
      pw_open |-> s_eventually pw_complete);
  end else begin : g_pr_live
    assume_seq_pr_live: assume property (
      pr_done && win_open |->
        s_eventually (!pr_done || pr_resp_valid && pr_final));
  end
  // A sweep's range is finite, so whoever picks the next step repeats only so
  // often
  if (HAS_DECISION) begin : g_dec_live
    assume_seq_dec_live: assume property (
      dec_ready |-> s_eventually (dec_valid || !dec_ready));
    assume_seq_dec_ends: assume property (
      s_eventually always !(dec_valid && dec_ready && !dec_bits));
  end else if (SWEEP) begin : g_remote_ends
    assume_seq_remote_ends: assume property (
      s_eventually always !(theirs && step == 4'd6 &&
                            is(rx_data, REQ, SUB_CLEAR)));
  end

  // So each step we owe comes and a requester's test ends. A responder's host
  // drops start when the sub-state ends.
  if (REQUESTER) begin : g_req_live
    assert_seq_live: assert property (
      our_turn |-> s_eventually (tx_valid && is_d2c(tx_data)));
    assert_seq_done_live: assert property (busy |-> s_eventually done);
  end else begin : g_resp_live
    // Unless its host drops start mid test, which ends the sub-state or goes to
    // TRAINERROR, and the LTSM then resets the engines
    logic dropped;
    always_ff @(posedge clk or posedge rst)
      if (rst) dropped <= 1'b0;
      else if (step == 4'd0) dropped <= 1'b0;
      else if (!start) dropped <= 1'b1;
    assert_seq_live: assert property (
      our_turn |-> s_eventually (tx_valid && is_d2c(tx_data) || dropped));
  end

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A whole test, and for a sweep a second step
  cover_seq_complete: cover property (step == 4'd8 && (mine || theirs));
  if (SWEEP) begin : g_sweep
    cover_seq_two_steps: cover property (
      step == 4'd6 && (mine || theirs) && next(step,
        (mine ? tx_data : rx_data)) == 4'd3 ##[1:$]
      step == 4'd8 && (mine || theirs));
  end

endmodule
